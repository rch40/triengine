output "account_id" {
  value = data.aws_caller_identity.current.account_id
}

output "state_bucket" {
  description = "Bucket for every stack's state: backend.tf here, ci-access, and the TF_STATE_BUCKET variable on GitHub."
  value       = aws_s3_bucket.tfstate.bucket
}
