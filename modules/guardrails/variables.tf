variable "name" {
  description = "Name prefix of everything the module creates: the budgets `<name>-aws-monthly` and `<name>-aws-daily`, the anomaly monitor `<name>-aws-services`, and the guard function, role, schedule and state parameter `<name>-guardrails`."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.name)) && length(var.name) <= 40
    error_message = "name must be kebab-case (lowercase letters, digits and single hyphens), at most 40 characters."
  }
}

variable "emails" {
  description = "Where AWS sends the budget and anomaly alerts: 1 to 10 email addresses. Required when `budget`, `daily_budget` or `anomaly` is set."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.emails) <= 10 && alltrue([for e in var.emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))])
    error_message = "emails takes at most 10 email addresses."
  }

  validation {
    condition     = length(var.emails) > 0 || (var.budget == null && var.daily_budget == null && var.anomaly == null)
    error_message = "emails is required with budget, daily_budget or anomaly: AWS sends their alerts by email."
  }
}

variable "budget" {
  description = "The account's monthly AWS Budget: `amount_usd`, and the alert levels in percent of it, `warning_percent` (80) and `critical_percent` (100) on actual spend, and `forecast_percent` (100) on the month-end forecast, which `forecast = false` turns off. Alerts only: nothing is stopped. null for no monthly budget."
  type = object({
    amount_usd       = number
    warning_percent  = optional(number, 80)
    critical_percent = optional(number, 100)
    forecast_percent = optional(number, 100)
    forecast         = optional(bool, true)
  })
  default = null

  validation {
    condition     = var.budget == null ? true : var.budget.amount_usd > 0 && var.budget.warning_percent > 0 && var.budget.critical_percent >= var.budget.warning_percent && var.budget.forecast_percent > 0
    error_message = "budget.amount_usd must be positive, and its percents positive with critical_percent at least warning_percent."
  }
}

variable "daily_budget" {
  description = "A daily AWS Budget, for a spike a monthly budget hides: `amount_usd`, alerting on actual spend at `warning_percent` (80) and `critical_percent` (100) of it. Set it above a day with one full-length task run. null for none."
  type = object({
    amount_usd       = number
    warning_percent  = optional(number, 80)
    critical_percent = optional(number, 100)
  })
  default = null

  validation {
    condition     = var.daily_budget == null ? true : var.daily_budget.amount_usd > 0 && var.daily_budget.warning_percent > 0 && var.daily_budget.critical_percent >= var.daily_budget.warning_percent
    error_message = "daily_budget.amount_usd must be positive, and its percents positive with critical_percent at least warning_percent."
  }
}

variable "anomaly" {
  description = "AWS Cost Anomaly Detection: one monitor over the account's AWS services, and a daily email summary of every anomaly whose total impact is at least `floor_usd`. An account can have only one AWS services monitor. null for none."
  type = object({
    floor_usd = number
  })
  default = null

  validation {
    condition     = var.anomaly == null ? true : var.anomaly.floor_usd >= 0
    error_message = "anomaly.floor_usd must be zero or more."
  }
}

variable "slack" {
  description = "Where the guard posts, as the monitoring node's `slack` input: channels (name => the SSM SecureString parameter holding its incoming-webhook URL) and routes (area => channel). The unaccounted-instance and sustained-vCPU alerts go to the host route, the sweep's posts to the pipeline route (host without one). null: the guard still sweeps, and posts nothing."
  type = object({
    channels = map(string)
    routes   = map(string)
  })
  default = null

  validation {
    condition     = var.slack == null ? true : contains(keys(var.slack.routes), "host") && alltrue([for c in values(var.slack.routes) : contains(keys(var.slack.channels), c)])
    error_message = "slack.routes must route host, and every route must name one of slack.channels."
  }

  validation {
    condition     = var.slack == null ? true : alltrue([for p in values(var.slack.channels) : startswith(p, "/")])
    error_message = "Each slack channel's value is the full name of its SSM parameter, starting with /."
  }
}

variable "task_purpose" {
  description = "The `Purpose` tag value of a task instance, which `task run` sets and the task launch policy requires."
  type        = string
  default     = "ci-task"
}

variable "records" {
  description = "Where task runs' records live (runs-1): the bucket's name and the key prefix, without a leading or trailing slash. The sweep writes each terminated instance's `swept` record there, and the unaccounted-instance check reads each task instance's `started` record. Required for `unaccounted_instances`."
  type = object({
    bucket = string
    prefix = string
  })
  default = null

  validation {
    condition     = var.records == null ? true : !startswith(var.records.prefix, "/") && !endswith(var.records.prefix, "/")
    error_message = "records.prefix has no leading or trailing slash."
  }
}

variable "task_sweep" {
  description = "Terminate task instances past their lifetime, every 5 minutes: older than their `MaxLifetimeHours` tag (or `default_max_hours` without a usable one) plus `setup_hours` (1). Each gets a `swept` record and a post. null for no sweep."
  type = object({
    default_max_hours = number
    setup_hours       = optional(number, 1)
  })
  default = null

  validation {
    condition     = var.task_sweep == null ? true : var.task_sweep.default_max_hours >= 1 && var.task_sweep.setup_hours >= 0
    error_message = "task_sweep.default_max_hours must be at least 1 and setup_hours zero or more."
  }
}

variable "unaccounted_instances" {
  description = "Alert on a running instance that no stack or `task run` started, within 10 minutes. A task instance (tag `Purpose = task_purpose`) is accounted for when its run's `started` record exists in `records`; any other instance when it carries every key of `accounted_tags` with one of its values. Instances younger than `grace_minutes` (5) are not judged yet. null for no check."
  type = object({
    accounted_tags = map(list(string))
    grace_minutes  = optional(number, 5)
  })
  default = null

  validation {
    condition     = var.unaccounted_instances == null ? true : length(var.unaccounted_instances.accounted_tags) > 0 && alltrue([for v in values(var.unaccounted_instances.accounted_tags) : length(v) > 0]) && var.unaccounted_instances.grace_minutes >= 0
    error_message = "unaccounted_instances.accounted_tags needs at least one key, each with at least one value."
  }

  validation {
    condition     = var.unaccounted_instances == null || var.records != null
    error_message = "unaccounted_instances needs records: a task instance is accounted for by its run's started record."
  }
}

variable "sustained_vcpus" {
  description = "Alert when more than `vcpus` run continuously for longer than `hours`, whatever runs them: a backstop for what the other checks miss. null for no check."
  type = object({
    vcpus = number
    hours = number
  })
  default = null

  validation {
    condition     = var.sustained_vcpus == null ? true : var.sustained_vcpus.vcpus >= 1 && var.sustained_vcpus.hours > 0
    error_message = "sustained_vcpus.vcpus must be at least 1 and hours positive."
  }
}

variable "log_retention_days" {
  description = "Days the guard's log group keeps its logs."
  type        = number
  default     = 30
}
