output "raw_bucket" {
  description = "Landing bucket for raw source files."
  value       = aws_s3_bucket.raw.id
}

output "curated_bucket" {
  description = "Bucket holding curated Parquet data."
  value       = aws_s3_bucket.curated.id
}

output "athena_results_bucket" {
  value = aws_s3_bucket.athena_results.id
}

output "glue_raw_database" {
  value = aws_glue_catalog_database.raw.name
}

output "glue_curated_database" {
  value = aws_glue_catalog_database.curated.name
}

output "glue_workflow_name" {
  description = "Run on demand with: aws glue start-workflow-run --name <value>"
  value       = aws_glue_workflow.pipeline.name
}

output "glue_job_name" {
  value = aws_glue_job.raw_to_curated.name
}

output "athena_workgroup" {
  value = aws_athena_workgroup.pipeline.name
}
