# Two independent cost alarms. Budgets is the modern, recommended tool;
# the CloudWatch billing alarm is the classic one the exams still ask about.

resource "aws_budgets_budget" "monthly" {
  name         = "triengine-monthly-cost"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # By default a cost budget subtracts credits, so on a free-plan account
  # spend would read $0 while your $100-$200 of credits quietly burn down.
  # Excluding credits makes the budget track real gross usage.
  cost_types {
    include_credit = false
    include_refund = false
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.alert_emails
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.alert_emails
  }

  # Forecast alerts warn you mid-month, before the money is spent.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.alert_emails
  }
}

# --- Classic CloudWatch billing alarm (us-east-1 only) ---

resource "aws_sns_topic" "billing_alerts" {
  count    = var.enable_billing_alarm ? 1 : 0
  provider = aws.billing
  name     = "triengine-billing-alerts"
}

# Each address gets a confirmation email. Alerts are not delivered until
# you click "Confirm subscription".
resource "aws_sns_topic_subscription" "billing_email" {
  for_each  = var.enable_billing_alarm ? toset(var.alert_emails) : toset([])
  provider  = aws.billing
  topic_arn = aws_sns_topic.billing_alerts[0].arn
  protocol  = "email"
  endpoint  = each.value
}

resource "aws_cloudwatch_metric_alarm" "estimated_charges" {
  count    = var.enable_billing_alarm ? 1 : 0
  provider = aws.billing

  alarm_name          = "triengine-estimated-charges"
  alarm_description   = "Month-to-date estimated AWS charges exceeded ${var.billing_alarm_threshold_usd} USD."
  namespace           = "AWS/Billing"
  metric_name         = "EstimatedCharges"
  dimensions          = { Currency = "USD" }
  statistic           = "Maximum"
  period              = 21600 # Billing metrics update about every 6 hours.
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.billing_alarm_threshold_usd
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.billing_alerts[0].arn]
}
