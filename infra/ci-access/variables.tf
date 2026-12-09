variable "region" {
  description = "Same home region as bootstrap."
  type        = string
  default     = "us-east-2"
}

variable "state_bucket" {
  description = "State bucket name from `terraform output state_bucket` in infra/bootstrap."
  type        = string
}

variable "github_repo" {
  description = "GitHub repository as owner/name. Only workflows in this repo can assume the CI roles."
  type        = string
  default     = "rch40/triengine"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repo))
    error_message = "Use owner/name, such as 'rch40/triengine'."
  }
}

variable "deploy_environment" {
  description = "GitHub environment the apply job runs in. Only jobs in this environment can assume the apply role."
  type        = string
  default     = "production"
}

variable "workload_prefix" {
  description = "Name prefix for IAM roles and policies that the CI apply role may create (Lambda execution roles and so on)."
  type        = string
  default     = "triengine"
}
