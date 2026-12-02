# The account's AWS-side spending guardrails: a monthly and a daily budget, an
# anomaly monitor, and the guard that sweeps task instances past their
# lifetime and alerts on unaccounted instances. Set the webhook parameter
# (SecureString) before the first apply.

provider "aws" {
  region = "us-east-1"
}

module "guardrails" {
  source = "../.."

  name   = "acme-monitoring"
  emails = ["billing@example.com"]

  budget       = { amount_usd = 250 }
  daily_budget = { amount_usd = 60 }
  anomaly      = { floor_usd = 2 }

  slack = {
    channels = { platform = "/acme/monitoring/slack/platform" }
    routes   = { host = "platform", pipeline = "platform" }
  }

  records = {
    bucket = "acme-billing-123456789012"
    prefix = "raw/provider=jaws/source=task-runs"
  }
  task_sweep = { default_max_hours = 6 }
  unaccounted_instances = {
    accounted_tags = { ManagedBy = ["ACME"], Project = ["monitoring", "chess-bot"] }
  }
  sustained_vcpus = { vcpus = 64, hours = 8 }
}
