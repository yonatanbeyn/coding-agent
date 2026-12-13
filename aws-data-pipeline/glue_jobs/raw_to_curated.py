"""
AWS Glue ETL job: raw orders (CSV, catalogued by the raw crawler)
-> curated orders (typed, de-duplicated, partitioned Parquet).

Job parameters (set in terraform/glue.tf):
  --SOURCE_DATABASE  Glue Catalog database of the raw zone
  --SOURCE_TABLE     Table created by the raw crawler (e.g. "orders")
  --TARGET_PATH      s3://<curated-bucket>/orders/

Job bookmarks are enabled, so each run processes only newly landed files.
"""
import sys

from awsglue.context import GlueContext
from awsglue.dynamicframe import DynamicFrame
from awsglue.job import Job
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext
from pyspark.sql import functions as F
from pyspark.sql.window import Window

args = getResolvedOptions(
    sys.argv, ["JOB_NAME", "SOURCE_DATABASE", "SOURCE_TABLE", "TARGET_PATH"]
)

sc = SparkContext.getOrCreate()
glue_context = GlueContext(sc)
spark = glue_context.spark_session
logger = glue_context.get_logger()

job = Job(glue_context)
job.init(args["JOB_NAME"], args)

# ---------------------------------------------------------------- Extract
source = glue_context.create_dynamic_frame.from_catalog(
    database=args["SOURCE_DATABASE"],
    table_name=args["SOURCE_TABLE"],
    transformation_ctx="source_orders",  # required for job bookmarks
)

if source.count() == 0:
    logger.info("No new raw data to process; exiting.")
    job.commit()
    sys.exit(0)

df = source.toDF()

# ---------------------------------------------------------------- Transform
# 1. Normalise column names and cast to proper types.
df = df.select([F.col(c).alias(c.strip().lower()) for c in df.columns])

df = (
    df.withColumn("order_id", F.col("order_id").cast("string"))
    .withColumn("customer_id", F.col("customer_id").cast("string"))
    .withColumn("product_id", F.col("product_id").cast("string"))
    .withColumn("product_name", F.trim(F.col("product_name")))
    .withColumn("category", F.initcap(F.trim(F.col("category"))))
    .withColumn("quantity", F.col("quantity").cast("int"))
    .withColumn("unit_price", F.col("unit_price").cast("decimal(12,2)"))
    .withColumn("country", F.upper(F.trim(F.col("country"))))
    .withColumn("order_ts", F.to_timestamp(F.col("order_timestamp")))
    .drop("order_timestamp")
)

# 2. Data-quality filters: drop rows missing keys or with invalid values.
df = df.filter(
    F.col("order_id").isNotNull()
    & F.col("order_ts").isNotNull()
    & (F.col("quantity") > 0)
    & (F.col("unit_price") >= 0)
)

# 3. De-duplicate: keep the latest record per order line.
w = Window.partitionBy("order_id", "product_id").orderBy(F.col("order_ts").desc())
df = df.withColumn("_rn", F.row_number().over(w)).filter("_rn = 1").drop("_rn")

# 4. Derived columns + partition keys.
df = (
    df.withColumn("total_amount", (F.col("quantity") * F.col("unit_price")).cast("decimal(14,2)"))
    .withColumn("order_date", F.to_date("order_ts"))
    .withColumn("year", F.date_format("order_ts", "yyyy"))
    .withColumn("month", F.date_format("order_ts", "MM"))
    .withColumn("ingested_at", F.current_timestamp())
)

# ---------------------------------------------------------------- Load
output = DynamicFrame.fromDF(df, glue_context, "curated_orders")

glue_context.write_dynamic_frame.from_options(
    frame=output,
    connection_type="s3",
    connection_options={
        "path": args["TARGET_PATH"],
        "partitionKeys": ["year", "month"],
    },
    format="glueparquet",
    format_options={"compression": "snappy"},
    transformation_ctx="sink_orders",
)

logger.info(f"Wrote {df.count()} curated rows to {args['TARGET_PATH']}")
job.commit()
