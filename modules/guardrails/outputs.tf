output "budget_names" {
  description = "The names of the AWS Budgets created: `monthly` and `daily`, each null when not set."
  value = {
    monthly = try(aws_budgets_budget.monthly[0].name, null)
    daily   = try(aws_budgets_budget.daily[0].name, null)
  }
}

output "anomaly_monitor_arn" {
  description = "The ARN of the Cost Anomaly Detection monitor, or null without `anomaly`."
  value       = try(aws_ce_anomaly_monitor.services[0].arn, null)
}

output "guard_function_name" {
  description = "The guard Lambda's name, or null when no check is on."
  value       = try(aws_lambda_function.guard[0].function_name, null)
}

output "guard_state_parameter" {
  description = "The SSM parameter the guard keeps its state in (it creates it on its first run), or null when no check is on."
  value       = local.guarded ? local.guard_state : null
}

output "guard_config_json" {
  description = "The guard's configuration, as the function reads it (its CONFIG environment variable), or null when no check is on."
  value       = local.guarded ? jsonencode(local.guard_config) : null
}
