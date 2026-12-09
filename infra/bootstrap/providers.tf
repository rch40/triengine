locals {
  common_tags = {
    Project   = "TriEngine"
    ManagedBy = "Terraform"
    Stack     = "bootstrap"
  }
}

provider "aws" {
  region = var.region

  # default_tags puts these tags on every taggable resource. Tags are how
  # Cost Explorer and Budgets can later filter spend by project.
  default_tags {
    tags = local.common_tags
  }
}

# Billing metrics (AWS/Billing EstimatedCharges) exist only in us-east-1,
# whatever region the rest of the project runs in. This alias lets the
# billing alarm live there even if var.region is something else.
provider "aws" {
  alias  = "billing"
  region = "us-east-1"

  default_tags {
    tags = local.common_tags
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
