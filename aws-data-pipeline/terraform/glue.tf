############################################
# Glue Data Catalog
############################################

resource "aws_glue_catalog_database" "raw" {
  name        = local.db_raw
  description = "Raw zone: data as landed in S3 (CSV)."
}

resource "aws_glue_catalog_database" "curated" {
  name        = local.db_curated
  description = "Curated zone: cleaned, typed, partitioned Parquet for Athena."
}

############################################
# Crawlers
############################################

resource "aws_glue_crawler" "raw" {
  name          = "${local.name_prefix}-raw-crawler"
  role          = aws_iam_role.glue.arn
  database_name = aws_glue_catalog_database.raw.name
  description   = "Discovers schema of raw orders data."

  s3_target {
    path = "s3://${aws_s3_bucket.raw.id}/orders/"
  }

  schema_change_policy {
    update_behavior = "UPDATE_IN_DATABASE"
    delete_behavior = "LOG"
  }

  recrawl_policy {
    recrawl_behavior = "CRAWL_NEW_FOLDERS_ONLY"
  }

  configuration = jsonencode({
    Version = 1.0
    Grouping = {
      TableGroupingPolicy = "CombineCompatibleSchemas"
    }
  })
}

resource "aws_glue_crawler" "curated" {
  name          = "${local.name_prefix}-curated-crawler"
  role          = aws_iam_role.glue.arn
  database_name = aws_glue_catalog_database.curated.name
  description   = "Registers new partitions of curated Parquet orders."

  s3_target {
    path = "s3://${aws_s3_bucket.curated.id}/orders/"
  }

  schema_change_policy {
    update_behavior = "UPDATE_IN_DATABASE"
    delete_behavior = "LOG"
  }

  configuration = jsonencode({
    Version = 1.0
    CrawlerOutput = {
      Partitions = { AddOrUpdateBehavior = "InheritFromTable" }
    }
  })
}

############################################
# ETL job: raw (CSV) -> curated (Parquet)
############################################

resource "aws_cloudwatch_log_group" "glue_job" {
  name              = "/aws-glue/jobs/${local.name_prefix}-raw-to-curated"
  retention_in_days = 30
}

resource "aws_glue_job" "raw_to_curated" {
  name              = "${local.name_prefix}-raw-to-curated"
  role_arn          = aws_iam_role.glue.arn
  glue_version      = var.glue_version
  worker_type       = var.glue_worker_type
  number_of_workers = var.glue_number_of_workers
  timeout           = 60
  max_retries       = 1
  description       = "Cleans, types and partitions raw orders into Parquet."

  command {
    name            = "glueetl"
    script_location = "s3://${aws_s3_bucket.scripts.id}/${aws_s3_object.etl_script.key}"
    python_version  = "3"
  }

  default_arguments = {
    "--job-language"                     = "python"
    "--job-bookmark-option"              = "job-bookmark-enable"
    "--enable-metrics"                   = "true"
    "--enable-continuous-cloudwatch-log" = "true"
    "--continuous-log-logGroup"          = aws_cloudwatch_log_group.glue_job.name
    "--enable-glue-datacatalog"          = "true"
    "--TempDir"                          = "s3://${aws_s3_bucket.scripts.id}/temp/"
    "--spark-event-logs-path"            = "s3://${aws_s3_bucket.scripts.id}/spark-logs/"
    "--enable-spark-ui"                  = "true"

    # Job-specific parameters consumed by raw_to_curated.py
    "--SOURCE_DATABASE" = aws_glue_catalog_database.raw.name
    "--SOURCE_TABLE"    = "orders"
    "--TARGET_PATH"     = "s3://${aws_s3_bucket.curated.id}/orders/"
  }

  execution_property {
    max_concurrent_runs = 1
  }
}

############################################
# Orchestration: Glue Workflow + triggers
#   schedule -> raw crawler -> ETL job -> curated crawler
############################################

resource "aws_glue_workflow" "pipeline" {
  name        = "${local.name_prefix}-workflow"
  description = "Raw crawl -> ETL to Parquet -> curated crawl."
}

resource "aws_glue_trigger" "start" {
  name              = "${local.name_prefix}-start"
  type              = "SCHEDULED"
  schedule          = var.schedule_cron
  workflow_name     = aws_glue_workflow.pipeline.name
  enabled           = var.enable_schedule
  start_on_creation = var.enable_schedule

  actions {
    crawler_name = aws_glue_crawler.raw.name
  }
}

resource "aws_glue_trigger" "after_raw_crawl" {
  name          = "${local.name_prefix}-after-raw-crawl"
  type          = "CONDITIONAL"
  workflow_name = aws_glue_workflow.pipeline.name

  predicate {
    conditions {
      crawler_name = aws_glue_crawler.raw.name
      crawl_state  = "SUCCEEDED"
    }
  }

  actions {
    job_name = aws_glue_job.raw_to_curated.name
  }
}

resource "aws_glue_trigger" "after_etl" {
  name          = "${local.name_prefix}-after-etl"
  type          = "CONDITIONAL"
  workflow_name = aws_glue_workflow.pipeline.name

  predicate {
    conditions {
      job_name = aws_glue_job.raw_to_curated.name
      state    = "SUCCEEDED"
    }
  }

  actions {
    crawler_name = aws_glue_crawler.curated.name
  }
}
