terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "TriEngine"
      ManagedBy = "Terraform"
      Stack     = "ci-access"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
