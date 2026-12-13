# AWS Data Pipeline — S3 · Glue · Data Catalog · Athena

A serverless batch data pipeline, written in Terraform. It takes raw order files (CSV) from S3, catalogs them with **AWS Glue Crawlers**, cleans and converts them to partitioned **Parquet** with a **Glue ETL (PySpark) job**, registers the result in the **Glue Data Catalog**, and makes it queryable with **Amazon Athena**.

---

## 1. Architecture overview

```mermaid
flowchart LR
    subgraph SRC[Data producers]
        P[Source systems / uploads]
    end

    subgraph S3RAW[S3 · Raw zone]
        R[(raw bucket<br/>orders/ingest_date=YYYY-MM-DD/*.csv)]
    end

    subgraph GLUE[AWS Glue]
        direction TB
        T0[[Scheduled trigger<br/>cron 02:00 UTC]]
        C1[Raw crawler]
        J[ETL job<br/>raw_to_curated.py<br/>PySpark + bookmarks]
        C2[Curated crawler]
        T0 --> C1 -- SUCCEEDED --> J -- SUCCEEDED --> C2
    end

    subgraph CAT[Glue Data Catalog]
        DB1[(raw DB<br/>table: orders)]
        DB2[(curated DB<br/>table: orders<br/>partitions: year, month)]
    end

    subgraph S3CUR[S3 · Curated zone]
        CU[(curated bucket<br/>orders/year=YYYY/month=MM/*.parquet)]
    end

    subgraph ATH[Amazon Athena]
        WG[Workgroup + named queries]
        AR[(athena-results bucket)]
    end

    BI[Analysts / BI tools<br/>QuickSight, JDBC/ODBC]

    P --> R
    C1 -. infer schema .-> R
    C1 --> DB1
    J -- read via catalog --> DB1
    J -- write Parquet --> CU
    C2 -. scan partitions .-> CU
    C2 --> DB2
    WG -- metadata --> DB2
    WG -- scan data --> CU
    WG --> AR
    BI --> WG
```

### Step-by-step flow

| # | Stage | Service | What happens |
|---|-------|---------|--------------|
| 1 | **Ingest** | S3 (raw bucket) | Source files land under `s3://<raw>/orders/ingest_date=YYYY-MM-DD/`. The bucket is versioned, encrypted and private. After 90 days objects move to Glacier Instant Retrieval. |
| 2 | **Trigger** | Glue Workflow | A `SCHEDULED` trigger (by default daily at 02:00 UTC) starts the workflow. You can also run it yourself with `aws glue start-workflow-run`. |
| 3 | **Discover** | Glue Crawler (raw) | Infers the CSV schema and creates or updates the `orders` table in the **raw** Catalog database. It crawls new folders only, so runs stay cheap. |
| 4 | **Transform** | Glue ETL job (PySpark) | Runs only if the raw crawl **SUCCEEDED**. It reads the raw table from the Catalog and normalizes column names and types. It drops bad rows (missing keys, unparseable timestamps, quantity ≤ 0), removes duplicate order lines and adds `total_amount`, `order_date` and `ingested_at`. **Job bookmarks** mean each run processes only files it hasn't seen. |
| 5 | **Load** | S3 (curated bucket) | Writes Snappy-compressed **Parquet**, partitioned by `year/month`. |
| 6 | **Catalog** | Glue Crawler (curated) | Runs only if the ETL job **SUCCEEDED**. It registers new partitions and schema in the **curated** Catalog database. |
| 7 | **Query** | Athena | The dedicated workgroup uses engine v3, enforced settings, a cap on bytes scanned per query, encrypted results with 30-day expiry and CloudWatch metrics. It also has saved queries: `daily_revenue`, `top_products` and `revenue_by_country`. |
| 8 | **Consume** | BI / SQL clients | QuickSight, notebooks or JDBC/ODBC tools query the curated tables through Athena. |

### Why this design

- **Fully serverless:** there are no clusters to manage, and you pay per crawl, per job DPU-minute and per TB scanned.
- **Separate raw and curated zones:** raw data stays unchanged, so you can rerun the ETL from it. Curated data is optimized for analytics.
- **Parquet + partitioning:** columnar storage plus partition pruning (`WHERE year=… AND month=…`) can cut Athena scan cost and time by 10–100× compared with CSV.
- **Glue Data Catalog as the single metastore:** Athena, Glue, EMR, Redshift Spectrum and Lake Formation all read the same table definitions.
- **Incremental processing:** job bookmarks and crawl-new-folders-only keep each run proportional to new data.

---

## 2. Repository layout

```
aws-data-pipeline/
├── README.md                    # this file
├── terraform/
│   ├── versions.tf              # Terraform + provider versions, (optional) S3 backend
│   ├── variables.tf             # all tunables (region, schedule, worker sizing, limits…)
│   ├── locals.tf                # naming, tags, unique suffix
│   ├── s3.tf                    # raw / curated / scripts / athena-results buckets
│   ├── iam.tf                   # Glue service role, least-privilege S3 policy
│   ├── glue.tf                  # Catalog DBs, crawlers, ETL job, workflow + triggers
│   ├── athena.tf                # workgroup + named queries
│   ├── outputs.tf
│   └── terraform.tfvars.example
├── glue_jobs/
│   └── raw_to_curated.py        # PySpark ETL script (uploaded to S3 by Terraform)
├── sample_data/
│   └── orders.csv               # sample input, including some bad and duplicate rows
├── athena/
│   └── queries.sql              # example analytics queries
└── scripts/
    └── run_pipeline.sh          # upload data + start the workflow on demand
```

### Resources created

| Category | Resource | Name pattern |
|----------|----------|--------------|
| S3 | 4 buckets (raw, curated, scripts, athena-results) | `<project>-<env>-<zone>-<random>` |
| IAM | Glue role + inline S3 policy | `<project>-<env>-glue-role` |
| Glue Catalog | 2 databases | `<project>_<env>_raw`, `<project>_<env>_curated` |
| Glue | 2 crawlers, 1 ETL job, 1 workflow, 3 triggers | `<project>-<env>-…` |
| Athena | 1 workgroup, 3 named queries | `<project>-<env>-wg` |
| CloudWatch | Log group for the ETL job (30-day retention) | `/aws-glue/jobs/<project>-<env>-raw-to-curated` |

---

## 3. Data model

**Input (raw CSV):**
`order_id, customer_id, product_id, product_name, category, quantity, unit_price, country, order_timestamp`

**Output (curated Parquet table `orders`):**

| Column | Type | Notes |
|--------|------|-------|
| order_id, customer_id, product_id | string | |
| product_name | string | trimmed |
| category | string | Title-cased |
| quantity | int | must be > 0 |
| unit_price | decimal(12,2) | must be ≥ 0 |
| country | string | upper-cased ISO code |
| order_ts | timestamp | parsed from `order_timestamp` |
| total_amount | decimal(14,2) | `quantity * unit_price` |
| order_date | date | |
| ingested_at | timestamp | ETL run time |
| year, month | string | **partition keys** |

The sample file includes a zero-quantity row, a row with no customer, an unparseable timestamp and a duplicate line. The job filters or de-duplicates all of these, so you can see the quality rules work.

---

## 4. Deploy

### Prerequisites
- Terraform ≥ 1.5
- AWS CLI v2 with credentials that can create S3, IAM, Glue, Athena and CloudWatch resources
- (Optional) An existing S3 bucket and DynamoDB table for remote state (see `versions.tf`)

### Steps

```bash
cd aws-data-pipeline/terraform
cp terraform.tfvars.example terraform.tfvars   # edit as needed
terraform init
terraform plan -out tfplan
terraform apply tfplan
```

### Run the pipeline

```bash
# Upload the sample CSV to the raw zone and start the workflow now
../scripts/run_pipeline.sh                # or: ../scripts/run_pipeline.sh /path/to/your.csv

# Watch progress
aws glue get-workflow-run --name "$(terraform output -raw glue_workflow_name)" \
    --run-id <RUN_ID> --query 'Run.{Status:Status,Stats:Statistics}'
```

### Query with Athena

In the Athena console, choose the workgroup `<project>-<env>-wg` and the database `<project>_<env>_curated`. Then open **Saved queries** or run anything from `athena/queries.sql`:

```sql
SELECT order_date, COUNT(DISTINCT order_id) AS orders, ROUND(SUM(total_amount),2) AS revenue
FROM orders GROUP BY order_date ORDER BY order_date;
```

From the CLI:

```bash
aws athena start-query-execution \
  --work-group "$(terraform output -raw athena_workgroup)" \
  --query-execution-context Database="$(terraform output -raw glue_curated_database)" \
  --query-string "SELECT * FROM orders LIMIT 10"
```

### Tear down

```bash
terraform destroy
```

Buckets in non-`prod` environments use `force_destroy`, so `destroy` also deletes their data.

---

## 5. Configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `aws_region` | `us-east-1` | Deployment region |
| `project_name` | `orders-pipeline` | Resource name prefix |
| `environment` | `dev` | `dev` / `stage` / `prod` |
| `schedule_cron` | `cron(0 2 * * ? *)` | Workflow schedule (UTC) |
| `enable_schedule` | `true` | Turns the scheduled trigger on or off |
| `glue_version` | `4.0` | Glue runtime |
| `glue_worker_type` / `glue_number_of_workers` | `G.1X` / `2` | ETL job capacity |
| `athena_bytes_scanned_cutoff` | 10 GB | Per-query cost guardrail |
| `data_retention_days_raw` | `90` | Days until raw data moves to Glacier IR |
| `athena_results_retention_days` | `30` | Days until query results expire |

---

## 6. Security and operations

- **Encryption:** SSE-S3 on all buckets, and Athena query results are encrypted.
- **No public access:** every bucket has a full public-access block.
- **Least privilege:** the Glue role can only read raw and script data and write the curated, temp and log prefixes.
- **Observability:** the ETL job sends continuous CloudWatch logs and job metrics, and the Spark UI event logs go to S3. The Athena workgroup publishes CloudWatch metrics.
- **Cost controls:** the Athena scan cutoff, Parquet + partitions, incremental crawls and bookmarks, lifecycle rules, and `max_concurrent_runs = 1` on the job.

## 7. Possible extensions

- Start the workflow on new S3 objects with **EventBridge** instead of, or as well as, the cron schedule.
- Add **Lake Formation** for column- and row-level access control on the Catalog.
- Add a **gold/aggregate** layer, using Athena CTAS or a second Glue job, for BI-ready tables.
- Add **Glue Data Quality** rulesets and SNS alerts on workflow failure.
- Use **Apache Iceberg** tables for upserts, time travel and schema evolution.
- Build CI with `terraform fmt -check`, `terraform validate`, `tflint` and `checkov`.
