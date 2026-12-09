# Dead-letter queue: messages land here after failing max_receive_count times
# (bad payload, a bug, Strava down for hours) instead of retrying forever.
resource "aws_sqs_queue" "events_dlq" {
  name                      = "${local.name}-events-dlq"
  message_retention_seconds = 1209600 # 14 days, the SQS maximum.
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "events" {
  name                      = "${local.name}-events"
  message_retention_seconds = 345600 # 4 days (default).
  receive_wait_time_seconds = 20     # Long polling: fewer empty receives.
  sqs_managed_sse_enabled   = true

  # AWS guidance: visibility timeout >= 6x the consumer Lambda's timeout, so a
  # message isn't handed to a second worker while the first still has it.
  visibility_timeout_seconds = 6 * local.worker_timeout

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.events_dlq.arn
    maxReceiveCount     = 5
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "events_dlq" {
  queue_url = aws_sqs_queue.events_dlq.id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.events.arn]
  })
}
