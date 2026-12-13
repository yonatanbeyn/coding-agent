#!/usr/bin/env bash
# Upload sample data to the raw bucket and start the Glue workflow on demand.
# Usage: ./scripts/run_pipeline.sh [path/to/file.csv]
set -euo pipefail

cd "$(dirname "$0")/../terraform"

RAW_BUCKET=$(terraform output -raw raw_bucket)
WORKFLOW=$(terraform output -raw glue_workflow_name)
FILE="${1:-../sample_data/orders.csv}"
KEY="orders/ingest_date=$(date -u +%Y-%m-%d)/$(basename "$FILE" .csv)_$(date -u +%H%M%S).csv"

echo "Uploading $FILE -> s3://$RAW_BUCKET/$KEY"
aws s3 cp "$FILE" "s3://$RAW_BUCKET/$KEY"

echo "Starting Glue workflow $WORKFLOW"
RUN_ID=$(aws glue start-workflow-run --name "$WORKFLOW" --query RunId --output text)
echo "Workflow run id: $RUN_ID"
echo "Check status: aws glue get-workflow-run --name $WORKFLOW --run-id $RUN_ID --query Run.Status"
