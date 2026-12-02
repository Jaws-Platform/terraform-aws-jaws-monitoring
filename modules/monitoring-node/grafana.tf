# Host monitoring: the Grafana config module renders every file under grafana/
# in the bundle (data sources, dashboards, alert rules, Slack routing).

module "grafana" {
  source = "./grafana"

  region            = local.region
  instance_id       = aws_instance.this.id
  instance_type     = var.instance_type
  domain            = var.domain
  thresholds        = var.thresholds
  alerts            = var.alerts
  slack             = var.slack
  schedule          = var.schedule
  cost              = var.cost == null ? null : { providers = var.cost.providers, anomaly_floor_usd = var.cost.anomaly_floor_usd, databricks_workspace_tag = var.cost.databricks_workspace_tag, budgets = local.budget_keys }
  extra_dashboards  = var.extra_dashboards
  extra_alert_rules = var.extra_alert_rules
}

locals {
  cost_on = var.cost != null

  # The rules the alerts input can turn off: every rule key of the grafana
  # module, in snake case (a test checks the two lists agree).
  alert_names = [
    "cpu", "cpu_credits", "memory", "swap", "oom_kill", "disk", "disk_full", "inodes", "prometheus_history", "target_down",
    "container_restarts", "tls_expiry", "rule_eval_failures", "os_release",
    "cost_sync_late", "normalizer_late", "normalizer_failed", "aws_charges_stale", "databricks_stale", "task_run_overdue", "task_run_over_ceiling",
    "budget_forecast", "budget_spent", "anomaly", "untagged_new",
  ]

  # The total budget: as given, or else the providers' sum when they have
  # budgets; with neither, there is none.
  budget_total = !local.cost_on ? null : (
    var.cost.budgets.total != null ? var.cost.budgets.total : (length(var.cost.budgets.providers) > 0 ? sum(values(var.cost.budgets.providers)) : null)
  )

  # Every budget as "<scope>/<name>", the key its alert instance and charts carry.
  budget_keys = !local.cost_on ? [] : concat(
    local.budget_total == null ? [] : ["total/total"],
    [for name in sort(keys(var.cost.budgets.providers)) : "provider/${name}"],
    [for name in sort(keys(var.cost.budgets.projects)) : "project/${name}"],
    [for name in sort(keys(var.cost.budgets.accounts)) : "account/${name}"],
  )

  # cost-sync's files, in the bundle: its config and the script itself, so a
  # change to either never replaces the instance (user data only has its units).
  cost_sync_files = local.cost_on ? {
    "cost-sync/config.json" = jsonencode({
      bucket                   = var.cost.bucket
      prefix                   = var.cost.normalized_prefix
      providers                = sort(tolist(var.cost.providers))
      run_join_tags            = var.cost.run_join_tags
      databricks_workspace_tag = var.cost.databricks_workspace_tag
      budgets = {
        total     = local.budget_total
        providers = var.cost.budgets.providers
        projects  = var.cost.budgets.projects
        accounts  = var.cost.budgets.accounts
      }
    })
    "cost-sync/monitoring-cost-sync.py" = file("${path.module}/files/monitoring-cost-sync.py")
  } : {}

  # Each Slack channel's webhook: the reconciler reads its parameter into the
  # variable Grafana's contact point expands (variable name => parameter).
  slack_channels = var.slack == null ? {} : var.slack.channels
  slack_secrets  = { for channel, env in module.grafana.webhook_env : env => local.slack_channels[channel] }
}
