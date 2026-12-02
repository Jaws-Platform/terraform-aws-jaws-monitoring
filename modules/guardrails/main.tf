# The AWS-side spending guardrails: alerts and checks that AWS runs, so they
# work while the monitoring node is off and whatever started an instance.
#
#   budgets     <name>-aws-monthly and <name>-aws-daily: AWS Budgets on the
#               account's spend, emailing `emails`; alerts only, no budget
#               action
#   anomaly     <name>-aws-services: Cost Anomaly Detection over the account's
#               AWS services, with a daily email summary above a floor
#   guard       <name>-guardrails (guard.tf): every 5 minutes, sweep task
#               instances past their lifetime, and alert on unaccounted
#               instances and sustained vCPUs

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region

  # Each level is a notification; AWS allows one per type, comparison and threshold.
  monthly_levels = var.budget == null ? [] : concat(
    [for p in distinct([var.budget.warning_percent, var.budget.critical_percent]) : { type = "ACTUAL", percent = p }],
    !var.budget.forecast ? [] : [{ type = "FORECASTED", percent = var.budget.forecast_percent }],
  )
  daily_levels = var.daily_budget == null ? [] : [
    for p in distinct([var.daily_budget.warning_percent, var.daily_budget.critical_percent]) : { type = "ACTUAL", percent = p }
  ]
}

resource "aws_budgets_budget" "monthly" {
  count = var.budget == null ? 0 : 1

  name         = "${var.name}-aws-monthly"
  budget_type  = "COST"
  limit_amount = format("%.2f", var.budget.amount_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = local.monthly_levels
    content {
      notification_type          = notification.value.type
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.percent
      threshold_type             = "PERCENTAGE"
      subscriber_email_addresses = var.emails
    }
  }

  tags = { Component = "guardrails" }
}

resource "aws_budgets_budget" "daily" {
  count = var.daily_budget == null ? 0 : 1

  name         = "${var.name}-aws-daily"
  budget_type  = "COST"
  limit_amount = format("%.2f", var.daily_budget.amount_usd)
  limit_unit   = "USD"
  time_unit    = "DAILY"

  dynamic "notification" {
    for_each = local.daily_levels
    content {
      notification_type          = notification.value.type
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.percent
      threshold_type             = "PERCENTAGE"
      subscriber_email_addresses = var.emails
    }
  }

  tags = { Component = "guardrails" }
}

resource "aws_ce_anomaly_monitor" "services" {
  count = var.anomaly == null ? 0 : 1

  name              = "${var.name}-aws-services"
  monitor_type      = "DIMENSIONAL"
  monitor_dimension = "SERVICE"

  tags = { Component = "guardrails" }
}

resource "aws_ce_anomaly_subscription" "daily" {
  count = var.anomaly == null ? 0 : 1

  name             = "${var.name}-aws-daily-summary"
  frequency        = "DAILY"
  monitor_arn_list = [aws_ce_anomaly_monitor.services[0].arn]

  dynamic "subscriber" {
    for_each = var.emails
    content {
      type    = "EMAIL"
      address = subscriber.value
    }
  }

  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      match_options = ["GREATER_THAN_OR_EQUAL"]
      values        = [tostring(var.anomaly.floor_usd)]
    }
  }

  tags = { Component = "guardrails" }
}
