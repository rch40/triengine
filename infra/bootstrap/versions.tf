terraform {
  # 1.11+ is needed for S3-native state locking (use_lockfile) without DynamoDB.
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}
