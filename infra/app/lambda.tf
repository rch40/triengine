locals {
  worker_timeout = 60
  image_uri      = var.image_tag == null ? null : "${aws_ecr_repository.app.repository_url}:${var.image_tag}"
}

# Log groups are created here, not by Lambda on first run, so Terraform owns
# the retention setting and deletes them on destroy.
resource "aws_cloudwatch_log_group" "ingestion" {
  name              = "/aws/lambda/${local.name}-ingestion"
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_log_group" "worker" {
  name              = "/aws/lambda/${local.name}-worker"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "ingestion" {
  function_name = "${local.name}-ingestion"
  role          = aws_iam_role.ingestion.arn
  package_type  = "Image"
  image_uri     = local.image_uri
  architectures = ["x86_64"]

  image_config {
    command = ["triengine.ingestion.handler"]
  }

  # Strava wants a 200 within 2 seconds. A small, short function keeps us
  # honest: the only slow thing allowed here is one SQS SendMessage.
  memory_size = 512 # More memory also means more CPU: faster cold starts.
  timeout     = 10

  environment {
    variables = {
      QUEUE_URL         = aws_sqs_queue.events.url
      WEBHOOK_SECRET_ID = aws_secretsmanager_secret.webhook.arn
    }
  }

  tracing_config {
    mode = "Active" # X-Ray traces for each invocation.
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.ingestion.name
  }

  lifecycle {
    precondition {
      condition     = var.image_tag != null
      error_message = "Set image_tag (run scripts/build_and_push.sh first). See docs/phase1-deploy.md."
    }
  }

  depends_on = [aws_iam_role_policy.ingestion]
}

resource "aws_lambda_function" "worker" {
  function_name = "${local.name}-worker"
  role          = aws_iam_role.worker.arn
  package_type  = "Image"
  image_uri     = local.image_uri
  architectures = ["x86_64"]

  image_config {
    command = ["triengine.worker.handler"]
  }

  memory_size = 512
  timeout     = local.worker_timeout

  environment {
    variables = {
      OAUTH_SECRET_ID = aws_secretsmanager_secret.oauth.arn
      RAW_BUCKET      = aws_s3_bucket.raw.bucket
      TABLE_NAME      = aws_dynamodb_table.activities.name
    }
  }

  tracing_config {
    mode = "Active"
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.worker.name
  }

  lifecycle {
    precondition {
      condition     = var.image_tag != null
      error_message = "Set image_tag (run scripts/build_and_push.sh first). See docs/phase1-deploy.md."
    }
  }

  depends_on = [aws_iam_role_policy.worker]
}

# SQS -> worker. Lambda polls the queue for you (an "event source mapping").
resource "aws_lambda_event_source_mapping" "worker" {
  event_source_arn = aws_sqs_queue.events.arn
  function_name    = aws_lambda_function.worker.arn
  batch_size       = 5

  # Return only failed message IDs, so successes in a batch aren't retried.
  function_response_types = ["ReportBatchItemFailures"]

  # Caps concurrency for this queue without reserved concurrency (which new
  # accounts often can't set because of their low account concurrency quota).
  scaling_config {
    maximum_concurrency = var.worker_max_concurrency
  }
}
