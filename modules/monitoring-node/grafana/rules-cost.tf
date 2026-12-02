# The cost rules (area = cost): SQL on the cost database, in table form, so
# each row is one alert instance labelled by its string columns. They read the
# cost model (cost-sync's views) and link the Cost · Overview panels. With no
# cost, none is rendered and all are deleted. The budget rules fire per budget
# (labelled scope and name: provider/aws, total/total, project/web) at the
# budget_spent_percent and budget_forecast_percent levels.

locals {
  anomaly_floor = local.cost_on ? var.cost.anomaly_floor_usd : 0

  cost_rule_specs = [
    { key = "budget-forecast", title = "Budget: month-end forecast", source = "postgres", query = "SELECT scope, name, forecast_percent FROM cost.month_to_date WHERE budget IS NOT NULL", op = "gt", warning = local.t.budget_forecast_percent.warning, critical = null, offset = 0, for = "2m", panel = 32, needed = local.cost_on, summary = "The month-end forecast is over %v %% of a budget: the month's complete days, plus the last 7 complete days' average for every day to come." },
    { key = "budget-spent", title = "Budget: month to date", source = "postgres", query = "SELECT scope, name, used_percent FROM cost.month_to_date WHERE budget IS NOT NULL", op = "gt", warning = local.t.budget_spent_percent.warning, critical = local.t.budget_spent_percent.critical, offset = 0, for = "2m", panel = 32, needed = local.cost_on, summary = "This month's spend is already over %v %% of a budget." },
    { key = "anomaly", title = "Daily spend anomaly", source = "postgres", query = "SELECT kind, name, day::text AS day, ratio FROM cost.anomalies WHERE kind IN ('total', 'project') AND excess > ${local.anomaly_floor} AND ratio IS NOT NULL", op = "gt", warning = local.t.anomaly_ratio.warning, critical = local.t.anomaly_ratio.critical, offset = 0, for = "2m", panel = 42, needed = local.cost_on, summary = "A day's spend (one of the last three with data; its day is a label) is over %vx the median of the 14 complete days before it, and more than USD ${local.anomaly_floor} above it. Planning an expensive run? Silence this rule first." },
    { key = "untagged-new", title = "New untagged spend", source = "postgres", query = "SELECT account_name, service, spend FROM cost.untagged_new WHERE is_new", op = "gt", warning = local.t.untagged_daily_usd.warning, critical = null, offset = 0, for = "2m", panel = 53, needed = local.cost_on, summary = "An account and service with no untagged spend in the 14 days before has spent over USD %v untagged since it started, on the newest day or the day before. Tag what it is, or, if AWS can't tag it, it won't alert again." },
  ]
}
