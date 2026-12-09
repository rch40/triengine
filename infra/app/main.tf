# TriEngine application stack (Phase 1: pipeline core).
#
#   Strava -> API Gateway (HTTP API) -> ingestion Lambda -> SQS (+ DLQ)
#          -> worker Lambda -> Strava API -> S3 (raw streams) + DynamoDB (summaries)
#
# No VPC on purpose: every service here is reached over AWS's public
# endpoints, so there's no NAT gateway (about $32/month) to pay for.

terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial backend config: bucket and region are passed at init time
  # (-backend-config=backend.hcl locally, flags in CI) so no account ID is
  # committed to the repo.
  backend "s3" {
    key          = "app/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "TriEngine"
      ManagedBy = "Terraform"
      Stack     = "app"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  name       = var.name
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
}
