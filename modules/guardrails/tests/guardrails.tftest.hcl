mock_provider "aws" {
  override_during = plan

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_resource "aws_lambda_function" {
    defaults = {
      arn = "arn:aws:lambda:us-east-1:123456789012:function:acme-monitoring-guardrails"
    }
  }

  mock_resource "aws_ce_anomaly_monitor" {
    defaults = {
      arn = "arn:aws:ce::123456789012:anomalymonitor/00000000-0000-0000-0000-000000000000"
    }
  }
}

variables {
  name = "acme-monitoring"
}

run "nothing_without_a_guardrail" {
  command = plan

  assert {
    condition     = length(aws_budgets_budget.monthly) == 0 && length(aws_budgets_budget.daily) == 0 && length(aws_ce_anomaly_monitor.services) == 0 && length(aws_lambda_function.guard) == 0 && length(aws_scheduler_schedule.guard) == 0
    error_message = "every guardrail is off unless set"
  }
}

run "monthly_budget_alerts_at_the_levels" {
  command = plan

  variables {
    emails = ["billing@example.com"]
    budget = { amount_usd = 250 }
  }

  assert {
    condition     = aws_budgets_budget.monthly[0].name == "acme-monitoring-aws-monthly" && aws_budgets_budget.monthly[0].limit_amount == "250.00" && aws_budgets_budget.monthly[0].time_unit == "MONTHLY" && aws_budgets_budget.monthly[0].budget_type == "COST"
    error_message = "one monthly cost budget for the account, at amount_usd"
  }

  assert {
    condition = jsonencode(sort([for n in aws_budgets_budget.monthly[0].notification : "${n.notification_type}:${n.threshold}"])) == jsonencode(sort(["ACTUAL:80", "ACTUAL:100", "FORECASTED:100"])) && alltrue([
      for n in aws_budgets_budget.monthly[0].notification : length(n.subscriber_email_addresses) == 1 && contains(n.subscriber_email_addresses, "billing@example.com")
    ])
    error_message = "actual spend at 80% and 100%, the forecast at 100%, each emailed"
  }

  assert {
    condition     = length(aws_budgets_budget.daily) == 0 && length(aws_lambda_function.guard) == 0
    error_message = "no daily budget and no guard unless set"
  }
}

run "the_forecast_alert_can_be_turned_off" {
  command = plan

  variables {
    emails = ["billing@example.com"]
    budget = { amount_usd = 250, warning_percent = 90, critical_percent = 110, forecast = false }
  }

  assert {
    condition     = jsonencode(sort([for n in aws_budgets_budget.monthly[0].notification : "${n.notification_type}:${n.threshold}"])) == jsonencode(sort(["ACTUAL:90", "ACTUAL:110"]))
    error_message = "no forecast notification, and the levels as given"
  }
}

run "daily_budget" {
  command = plan

  variables {
    emails       = ["billing@example.com"]
    daily_budget = { amount_usd = 60 }
  }

  assert {
    condition     = aws_budgets_budget.daily[0].name == "acme-monitoring-aws-daily" && aws_budgets_budget.daily[0].time_unit == "DAILY" && aws_budgets_budget.daily[0].limit_amount == "60.00"
    error_message = "a daily budget at daily_usd"
  }

  assert {
    condition     = alltrue([for n in aws_budgets_budget.daily[0].notification : n.notification_type == "ACTUAL"])
    error_message = "a daily budget alerts on actual spend only"
  }
}

run "anomaly_monitor_and_daily_summary" {
  command = plan

  variables {
    emails  = ["billing@example.com", "ops@example.com"]
    anomaly = { floor_usd = 2 }
  }

  assert {
    condition     = aws_ce_anomaly_monitor.services[0].monitor_type == "DIMENSIONAL" && aws_ce_anomaly_monitor.services[0].monitor_dimension == "SERVICE"
    error_message = "one monitor over the account's services"
  }

  assert {
    condition     = aws_ce_anomaly_subscription.daily[0].frequency == "DAILY" && length(aws_ce_anomaly_subscription.daily[0].subscriber) == 2 && contains(flatten([for d in aws_ce_anomaly_subscription.daily[0].threshold_expression[0].dimension : d.values]), "2")
    error_message = "a daily email summary to every address, above the floor"
  }
}

run "emails_are_required_with_a_budget" {
  command = plan

  variables {
    budget = { amount_usd = 250 }
  }

  expect_failures = [var.emails]
}

run "unaccounted_instances_need_records" {
  command = plan

  variables {
    unaccounted_instances = { accounted_tags = { ManagedBy = ["ACME"] } }
  }

  expect_failures = [var.unaccounted_instances]
}

run "the_guard" {
  command = plan

  variables {
    slack = {
      channels = { platform = "/acme/slack/platform", runs = "/acme/slack/runs" }
      routes   = { host = "platform", pipeline = "runs", cost = "platform" }
    }
    records               = { bucket = "acme-billing", prefix = "raw/provider=jaws/source=task-runs" }
    task_sweep            = { default_max_hours = 6 }
    unaccounted_instances = { accounted_tags = { ManagedBy = ["ACME"], Project = ["monitoring"] } }
    sustained_vcpus       = { vcpus = 64, hours = 8 }
  }

  assert {
    condition     = aws_lambda_function.guard[0].function_name == "acme-monitoring-guardrails" && aws_scheduler_schedule.guard[0].schedule_expression == "rate(5 minutes)"
    error_message = "the guard runs every 5 minutes"
  }

  assert {
    condition = jsonencode(jsondecode(aws_lambda_function.guard[0].environment[0].variables.CONFIG)) == jsonencode({
      records         = { bucket = "acme-billing", prefix = "raw/provider=jaws/source=task-runs" }
      sustained_vcpus = { hours = 8, vcpus = 64 }
      sweep           = { default_max_hours = 6, setup_hours = 1 }
      task_purpose    = "ci-task"
      unaccounted     = { accounted_tags = { ManagedBy = ["ACME"], Project = ["monitoring"] }, grace_minutes = 5 }
      webhooks        = { host = "/acme/slack/platform", pipeline = "/acme/slack/runs" }
    })
    error_message = "the guard's configuration carries every check and the host and pipeline webhooks"
  }

  assert {
    condition = jsonencode(one([for s in jsondecode(aws_iam_role_policy.guard[0].policy).Statement : s if s.Sid == "TerminateTaskInstances"])) == jsonencode({
      Action    = "ec2:TerminateInstances"
      Condition = { StringEquals = { "aws:ResourceTag/Purpose" = "ci-task" } }
      Effect    = "Allow"
      Resource  = "arn:aws:ec2:us-east-1:123456789012:instance/*"
      Sid       = "TerminateTaskInstances"
    })
    error_message = "the guard may terminate task instances only"
  }

  assert {
    condition     = one([for s in jsondecode(aws_iam_role_policy.guard[0].policy).Statement : s.Resource if s.Sid == "UseRunRecords"]) == "arn:aws:s3:::acme-billing/raw/provider=jaws/source=task-runs/*"
    error_message = "the guard reads and writes run records under their prefix only"
  }

  assert {
    condition     = one([for s in jsondecode(aws_iam_role_policy.guard[0].policy).Statement : s.Resource if s.Sid == "ReadWebhooks"]) == ["arn:aws:ssm:us-east-1:123456789012:parameter/acme/slack/platform", "arn:aws:ssm:us-east-1:123456789012:parameter/acme/slack/runs"]
    error_message = "the guard reads the host and pipeline webhooks only"
  }

  assert {
    condition     = length(aws_budgets_budget.monthly) == 0 && length(aws_ce_anomaly_monitor.services) == 0
    error_message = "the guard needs no budget"
  }
}

run "a_sustained_vcpu_check_alone_terminates_nothing" {
  command = plan

  variables {
    sustained_vcpus = { vcpus = 64, hours = 8 }
  }

  assert {
    condition     = !anytrue([for s in jsondecode(aws_iam_role_policy.guard[0].policy).Statement : s.Sid == "TerminateTaskInstances" || s.Sid == "ReadWebhooks"])
    error_message = "without the sweep the guard may terminate nothing, and without slack it reads no webhook"
  }

  assert {
    condition     = jsondecode(aws_lambda_function.guard[0].environment[0].variables.CONFIG).sweep == null
    error_message = "the sweep is off"
  }
}
