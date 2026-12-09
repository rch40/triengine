# After the FIRST successful apply (local state), copy this file to backend.tf,
# fill in the bucket name from `terraform output state_bucket`, then run:
#
#   terraform init -migrate-state
#
# Terraform copies the local terraform.tfstate into S3. Delete the local
# terraform.tfstate* files only after `terraform plan` shows no changes.

terraform {
  backend "s3" {
    bucket       = "triengine-tfstate-396054917977-us-east-2"
    key          = "bootstrap/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true # S3-native locking; no DynamoDB table needed.
  }
}
