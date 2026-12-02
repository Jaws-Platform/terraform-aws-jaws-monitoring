# guardrails

Part of [`Jaws-Platform/jaws-monitoring/aws`](https://registry.terraform.io/modules/Jaws-Platform/jaws-monitoring/aws/latest) · [Registry](https://registry.terraform.io/modules/Jaws-Platform/jaws-monitoring/aws/latest/submodules/guardrails) · [Source](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/tree/main/modules/guardrails)

Spending guardrails that AWS itself runs, so they work while the monitoring
node is off and whatever started an instance. The node's cost alerts read the
billing export, where a day is complete about 48 hours after it ends. These
are hours or minutes. None of them should fire in normal use: a full-size
test run is not an incident. Each is off unless set.

What it creates:

- **`budget`**: the AWS Budget `<name>-aws-monthly` on the account's monthly
  cost, emailing `emails` on actual spend at `warning_percent` and
  `critical_percent`, and on the month-end forecast at `forecast_percent`
  (`forecast = false` turns that one off). Alerts only: no budget action,
  so nothing is ever stopped.
- **`daily_budget`**: the AWS Budget `<name>-aws-daily`, for a spike a monthly
  budget hides: a day at ten times the usual spend can stay under a monthly
  budget for a week. Actual spend only. Set it above a day with one
  full-length task run.
- **`anomaly`**: the Cost Anomaly Detection monitor `<name>-aws-services`
  over the account's AWS services, and a daily email summary
  (`<name>-aws-daily-summary`) of every anomaly whose total impact is at least
  `floor_usd`. An account can have only one AWS services monitor: if it
  already has one, leave `anomaly` out.
- **the guard** `<name>-guardrails`: a Lambda EventBridge Scheduler runs every
  5 minutes, with its role, log group and schedule, on when any of the three
  checks below is set. It keeps its state in the SSM parameter
  `/<name>/guardrails/state`, which it creates.

## The guard's checks

- **`task_sweep`**: every task instance (tag `Purpose = task_purpose`, any
  state but terminated) older than its `MaxLifetimeHours` tag plus
  `setup_hours` is terminated, gets a `swept` record in `records` (the runs-1
  record `task sweep` writes, with the attribute `swept_by = guardrails`), and
  is posted to the pipeline route. An instance without a usable
  `MaxLifetimeHours` is held to `default_max_hours`. The guard may terminate
  task instances only.
- **`unaccounted_instances`**: a running instance that no stack and no
  `task run` started is a critical alert on the host route, within 10
  minutes. A task instance is accounted for when its run's `started` record
  is in `records` (the one `task run` writes the moment it launches); any
  other instance when it carries every key of `accounted_tags` with one of
  its values, such as the platform's `ManagedBy` and its known `Project`s.
  Instances younger than `grace_minutes` are not judged yet. Tags are
  set by whoever launches an instance, so the check catches a launch outside
  the normal path, not one that copies a stack's tags.
- **`sustained_vcpus`**: more than `vcpus` running continuously for more than
  `hours`, whatever runs them, is a critical alert on the host route: a
  backstop for anything the other checks miss.

An alert posts once, again every 4 hours while it lasts, and once when it
resolves, like the watchdog's. The state is saved only after every post went
through, so a failed post is retried on the next run. A sweep's post is an
event: it is posted once, and a failed post or record write fails the run,
which shows in the function's error metric. Without `slack` the guard still
sweeps, and posts nothing.

## Usage

```hcl
module "guardrails" {
  source  = "Jaws-Platform/jaws-monitoring/aws//modules/guardrails"
  version = "0.12.0" # x-release-please-version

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
```

The root module composes it as its `guardrails` input, with the node's
`slack` and the billing bucket's run records.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.11 |
| archive | ~> 2.7 |
| aws | ~> 6.0 |

## Providers

| Name | Version |
| ---- | ------- |
| archive | ~> 2.7 |
| aws | ~> 6.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_budgets_budget.daily](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/budgets_budget) | resource |
| [aws_budgets_budget.monthly](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/budgets_budget) | resource |
| [aws_ce_anomaly_monitor.services](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ce_anomaly_monitor) | resource |
| [aws_ce_anomaly_subscription.daily](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ce_anomaly_subscription) | resource |
| [aws_cloudwatch_log_group.guard](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_iam_role.guard](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.guard_schedule](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.guard](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.guard_schedule](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_lambda_function.guard](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function) | resource |
| [aws_scheduler_schedule.guard](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/scheduler_schedule) | resource |
| [archive_file.guard](https://registry.terraform.io/providers/hashicorp/archive/latest/docs/data-sources/file) | data source |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| name | Name prefix of everything the module creates: the budgets `<name>-aws-monthly` and `<name>-aws-daily`, the anomaly monitor `<name>-aws-services`, and the guard function, role, schedule and state parameter `<name>-guardrails`. | `string` | n/a | yes |
| anomaly | AWS Cost Anomaly Detection: one monitor over the account's AWS services, and a daily email summary of every anomaly whose total impact is at least `floor_usd`. An account can have only one AWS services monitor. null for none. | <pre>object({<br/>    floor_usd = number<br/>  })</pre> | `null` | no |
| budget | The account's monthly AWS Budget: `amount_usd`, and the alert levels in percent of it, `warning_percent` (80) and `critical_percent` (100) on actual spend, and `forecast_percent` (100) on the month-end forecast, which `forecast = false` turns off. Alerts only: nothing is stopped. null for no monthly budget. | <pre>object({<br/>    amount_usd       = number<br/>    warning_percent  = optional(number, 80)<br/>    critical_percent = optional(number, 100)<br/>    forecast_percent = optional(number, 100)<br/>    forecast         = optional(bool, true)<br/>  })</pre> | `null` | no |
| daily\_budget | A daily AWS Budget, for a spike a monthly budget hides: `amount_usd`, alerting on actual spend at `warning_percent` (80) and `critical_percent` (100) of it. Set it above a day with one full-length task run. null for none. | <pre>object({<br/>    amount_usd       = number<br/>    warning_percent  = optional(number, 80)<br/>    critical_percent = optional(number, 100)<br/>  })</pre> | `null` | no |
| emails | Where AWS sends the budget and anomaly alerts: 1 to 10 email addresses. Required when `budget`, `daily_budget` or `anomaly` is set. | `list(string)` | `[]` | no |
| log\_retention\_days | Days the guard's log group keeps its logs. | `number` | `30` | no |
| records | Where task runs' records live (runs-1): the bucket's name and the key prefix, without a leading or trailing slash. The sweep writes each terminated instance's `swept` record there, and the unaccounted-instance check reads each task instance's `started` record. Required for `unaccounted_instances`. | <pre>object({<br/>    bucket = string<br/>    prefix = string<br/>  })</pre> | `null` | no |
| slack | Where the guard posts, as the monitoring node's `slack` input: channels (name => the SSM SecureString parameter holding its incoming-webhook URL) and routes (area => channel). The unaccounted-instance and sustained-vCPU alerts go to the host route, the sweep's posts to the pipeline route (host without one). null: the guard still sweeps, and posts nothing. | <pre>object({<br/>    channels = map(string)<br/>    routes   = map(string)<br/>  })</pre> | `null` | no |
| sustained\_vcpus | Alert when more than `vcpus` run continuously for longer than `hours`, whatever runs them: a backstop for what the other checks miss. null for no check. | <pre>object({<br/>    vcpus = number<br/>    hours = number<br/>  })</pre> | `null` | no |
| task\_purpose | The `Purpose` tag value of a task instance, which `task run` sets and the task launch policy requires. | `string` | `"ci-task"` | no |
| task\_sweep | Terminate task instances past their lifetime, every 5 minutes: older than their `MaxLifetimeHours` tag (or `default_max_hours` without a usable one) plus `setup_hours` (1). Each gets a `swept` record and a post. null for no sweep. | <pre>object({<br/>    default_max_hours = number<br/>    setup_hours       = optional(number, 1)<br/>  })</pre> | `null` | no |
| unaccounted\_instances | Alert on a running instance that no stack or `task run` started, within 10 minutes. A task instance (tag `Purpose = task_purpose`) is accounted for when its run's `started` record exists in `records`; any other instance when it carries every key of `accounted_tags` with one of its values. Instances younger than `grace_minutes` (5) are not judged yet. null for no check. | <pre>object({<br/>    accounted_tags = map(list(string))<br/>    grace_minutes  = optional(number, 5)<br/>  })</pre> | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| anomaly\_monitor\_arn | The ARN of the Cost Anomaly Detection monitor, or null without `anomaly`. |
| budget\_names | The names of the AWS Budgets created: `monthly` and `daily`, each null when not set. |
| guard\_config\_json | The guard's configuration, as the function reads it (its CONFIG environment variable), or null when no check is on. |
| guard\_function\_name | The guard Lambda's name, or null when no check is on. |
| guard\_state\_parameter | The SSM parameter the guard keeps its state in (it creates it on its first run), or null when no check is on. |
<!-- END_TF_DOCS -->
