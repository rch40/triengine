variable "region" {
  description = "Home region for TriEngine. Accounts made with the new AWS sign-up (projects) get one fixed region; for US contact addresses it is us-east-2 (Ohio)."
  type        = string
  default     = "us-east-2"
}

variable "alert_emails" {
  description = "Email addresses that receive budget and billing alerts."
  type        = list(string)

  validation {
    condition     = length(var.alert_emails) > 0
    error_message = "Give at least one email address for cost alerts."
  }
}

variable "monthly_budget_usd" {
  description = "Monthly cost budget in USD. Alerts fire at 50% and 100% of actual spend and at 100% of forecast."
  type        = number
  default     = 10
}

variable "billing_alarm_threshold_usd" {
  description = "CloudWatch billing alarm threshold in USD (month-to-date estimated charges)."
  type        = number
  default     = 5
}

variable "enable_billing_alarm" {
  description = "Create the classic CloudWatch billing alarm in us-east-1. Leave false on accounts made with the new AWS sign-up (projects): they can't create resources outside their home region, and billing preferences are managed in AWS Settings."
  type        = bool
  default     = false
}
