############################################
# S3 data lake buckets
############################################

resource "aws_s3_bucket" "raw" {
  bucket        = local.raw_bucket
  force_destroy = var.environment != "prod"
}

resource "aws_s3_bucket" "curated" {
  bucket        = local.curated_bucket
  force_destroy = var.environment != "prod"
}

resource "aws_s3_bucket" "scripts" {
  bucket        = local.scripts_bucket
  force_destroy = true
}

resource "aws_s3_bucket" "athena_results" {
  bucket        = local.athena_bucket
  force_destroy = true
}

locals {
  all_buckets = {
    raw            = aws_s3_bucket.raw.id
    curated        = aws_s3_bucket.curated.id
    scripts        = aws_s3_bucket.scripts.id
    athena_results = aws_s3_bucket.athena_results.id
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each = local.all_buckets
  bucket   = each.value

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = local.all_buckets
  bucket   = each.value

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "raw" {
  bucket = aws_s3_bucket.raw.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "raw" {
  bucket = aws_s3_bucket.raw.id

  rule {
    id     = "raw-to-glacier-ir"
    status = "Enabled"
    filter {}

    transition {
      days          = var.data_retention_days_raw
      storage_class = "GLACIER_IR"
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id

  rule {
    id     = "expire-query-results"
    status = "Enabled"
    filter {}

    expiration {
      days = var.athena_results_retention_days
    }
  }
}

# Upload the Glue ETL script so the job can reference it.
resource "aws_s3_object" "etl_script" {
  bucket = aws_s3_bucket.scripts.id
  key    = "glue_jobs/raw_to_curated.py"
  source = "${path.module}/../glue_jobs/raw_to_curated.py"
  etag   = filemd5("${path.module}/../glue_jobs/raw_to_curated.py")
}
