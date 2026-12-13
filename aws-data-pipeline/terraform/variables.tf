variable "aws_region" {
  description = "AWS region to deploy the pipeline into."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Short name used as a prefix for every resource."
  type        = string
  default     = "orders-pipeline"
}

variable "environment" {
  description = "Deployment environment (dev, stage, prod)."
  type        = string
  default     = "dev"
}

variable "schedule_cron" {
  description = "Glue trigger schedule (AWS cron syntax, UTC). Default: daily at 02:00 UTC."
  type        = string
  default     = "cron(0 2 * * ? *)"
}

variable "enable_schedule" {
  description = "Whether the scheduled trigger starts enabled."
  type        = bool
  default     = true
}

variable "glue_version" {
  description = "AWS Glue version for the ETL job."
  type        = string
  default     = "4.0"
}

variable "glue_worker_type" {
  description = "Glue worker type (G.1X, G.2X, ...)."
  type        = string
  default     = "G.1X"
}

variable "glue_number_of_workers" {
  description = "Number of Glue workers for the ETL job."
  type        = number
  default     = 2
}

variable "athena_bytes_scanned_cutoff" {
  description = "Per-query bytes-scanned limit for the Athena workgroup (cost guardrail). Default 10 GB."
  type        = number
  default     = 10737418240
}

variable "data_retention_days_raw" {
  description = "Days before raw objects transition to Glacier Instant Retrieval."
  type        = number
  default     = 90
}

variable "athena_results_retention_days" {
  description = "Days to keep Athena query results."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Extra tags applied to all resources."
  type        = map(string)
  default     = {}
}
