terraform {
  # Bucket and region are passed at init:
  #   terraform init -backend-config="bucket=<state_bucket>" -backend-config="region=us-east-2"
  backend "s3" {
    key          = "ci-access/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
