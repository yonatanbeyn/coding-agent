resource "random_id" "suffix" {
  byte_length = 4
}

data "aws_caller_identity" "current" {}

locals {
  name_prefix = "${var.project_name}-${var.environment}"
  suffix      = random_id.suffix.hex

  raw_bucket     = "${local.name_prefix}-raw-${local.suffix}"
  curated_bucket = "${local.name_prefix}-curated-${local.suffix}"
  scripts_bucket = "${local.name_prefix}-scripts-${local.suffix}"
  athena_bucket  = "${local.name_prefix}-athena-results-${local.suffix}"

  # Glue Catalog database names allow only lowercase letters, digits and underscores.
  db_raw     = replace("${var.project_name}_${var.environment}_raw", "-", "_")
  db_curated = replace("${var.project_name}_${var.environment}_curated", "-", "_")

  common_tags = merge({
    Project     = var.project_name
    Environment = var.environment
    ManagedBy   = "terraform"
  }, var.tags)
}
