############################################
# Athena workgroup + saved queries
############################################

resource "aws_athena_workgroup" "pipeline" {
  name          = "${local.name_prefix}-wg"
  force_destroy = true

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true
    bytes_scanned_cutoff_per_query     = var.athena_bytes_scanned_cutoff

    engine_version {
      selected_engine_version = "Athena engine version 3"
    }

    result_configuration {
      output_location = "s3://${aws_s3_bucket.athena_results.id}/results/"

      encryption_configuration {
        encryption_option = "SSE_S3"
      }
    }
  }
}

resource "aws_athena_named_query" "daily_revenue" {
  name        = "daily_revenue"
  workgroup   = aws_athena_workgroup.pipeline.id
  database    = aws_glue_catalog_database.curated.name
  description = "Revenue and order count per day."
  query       = <<-SQL
    SELECT order_date,
           COUNT(DISTINCT order_id) AS orders,
           ROUND(SUM(total_amount), 2) AS revenue
    FROM orders
    GROUP BY order_date
    ORDER BY order_date;
  SQL
}

resource "aws_athena_named_query" "top_products" {
  name        = "top_products"
  workgroup   = aws_athena_workgroup.pipeline.id
  database    = aws_glue_catalog_database.curated.name
  description = "Top 10 products by revenue."
  query       = <<-SQL
    SELECT product_id,
           product_name,
           SUM(quantity) AS units_sold,
           ROUND(SUM(total_amount), 2) AS revenue
    FROM orders
    GROUP BY product_id, product_name
    ORDER BY revenue DESC
    LIMIT 10;
  SQL
}

resource "aws_athena_named_query" "revenue_by_country" {
  name        = "revenue_by_country"
  workgroup   = aws_athena_workgroup.pipeline.id
  database    = aws_glue_catalog_database.curated.name
  description = "Revenue by customer country, using partition pruning on year/month."
  query       = <<-SQL
    SELECT country,
           ROUND(SUM(total_amount), 2) AS revenue
    FROM orders
    WHERE year = '2026' AND month = '12'
    GROUP BY country
    ORDER BY revenue DESC;
  SQL
}
