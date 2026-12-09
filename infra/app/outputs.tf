output "webhook_url" {
  description = "Strava callback URL for the webhook subscription."
  value       = "${aws_apigatewayv2_stage.default.invoke_url}webhook"
}

output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "raw_bucket" {
  value = aws_s3_bucket.raw.bucket
}

output "activities_table" {
  value = aws_dynamodb_table.activities.name
}

output "webhook_secret_name" {
  value = aws_secretsmanager_secret.webhook.name
}

output "oauth_secret_name" {
  value = aws_secretsmanager_secret.oauth.name
}

output "events_queue_url" {
  value = aws_sqs_queue.events.url
}

output "events_dlq_url" {
  value = aws_sqs_queue.events_dlq.url
}
