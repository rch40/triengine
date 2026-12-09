variable "region" {
  description = "Your project's selected Region. Free-plan projects can't use any other."
  type        = string
  default     = "us-east-2"
}

variable "name" {
  description = "Prefix for resource names."
  type        = string
  default     = "triengine"
}

variable "image_tag" {
  description = "Tag of the app image in ECR (scripts/build_and_push.sh prints it). Leave null only for the first, ECR-only apply."
  type        = string
  default     = null
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention. Logs kept forever are a slow, silent cost."
  type        = number
  default     = 14
}

variable "alarm_email" {
  description = "Email for CloudWatch alarm notifications. Null = alarms with no notification."
  type        = string
  default     = null
}

variable "worker_max_concurrency" {
  description = "Max concurrent worker invocations from SQS. Keeps us well under Strava's rate limit (2 is the lowest AWS allows)."
  type        = number
  default     = 2
}

variable "permissions_boundary_arn" {
  description = "Optional permissions boundary for the Lambda roles (triengine-workload-boundary once infra/ci-access exists)."
  type        = string
  default     = null
}
