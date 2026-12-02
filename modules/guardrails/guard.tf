# The guard (files/guard/): a Lambda EventBridge Scheduler runs every 5
# minutes, on whenever the sweep, the unaccounted-instance check or the
# sustained-vCPU check is. It posts through the monitoring node's Slack
# webhooks, and keeps its state in one SSM parameter.

locals {
  guarded    = var.task_sweep != null || var.unaccounted_instances != null || var.sustained_vcpus != null
  guard_name = "${var.name}-guardrails"
  guard_log  = "arn:aws:logs:${local.region}:${local.account_id}:log-group:/aws/lambda/${local.guard_name}"
  # Under /<name>/, the monitoring stack's own parameters.
  guard_state   = "/${var.name}/guardrails/state"
  parameter_arn = "arn:aws:ssm:${local.region}:${local.account_id}:parameter"

  webhooks = var.slack == null ? null : {
    for area in ["host", "pipeline"] : area => var.slack.channels[var.slack.routes[area]] if contains(keys(var.slack.routes), area)
  }

  guard_config = {
    task_purpose    = var.task_purpose
    records         = var.records
    webhooks        = local.webhooks
    sweep           = var.task_sweep
    unaccounted     = var.unaccounted_instances
    sustained_vcpus = var.sustained_vcpus
  }

  # Each statement as JSON, since the optional ones differ in shape.
  guard_statements = concat(
    [
      jsonencode({ Sid = "ListInstances", Effect = "Allow", Action = "ec2:DescribeInstances", Resource = "*" }), # Describe* takes no resource
      jsonencode({ Sid = "KeepState", Effect = "Allow", Action = ["ssm:GetParameter", "ssm:PutParameter"], Resource = "${local.parameter_arn}${local.guard_state}" }),
      jsonencode({ Sid = "Log", Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${local.guard_log}:*" }),
    ],
    local.webhooks == null ? [] : [
      jsonencode({ Sid = "ReadWebhooks", Effect = "Allow", Action = "ssm:GetParameter", Resource = [for p in distinct(values(local.webhooks)) : "${local.parameter_arn}${p}"] }),
    ],
    var.task_sweep == null ? [] : [
      jsonencode({
        Sid       = "TerminateTaskInstances"
        Effect    = "Allow"
        Action    = "ec2:TerminateInstances"
        Resource  = "arn:aws:ec2:${local.region}:${local.account_id}:instance/*"
        Condition = { StringEquals = { "aws:ResourceTag/Purpose" = var.task_purpose } }
      }),
    ],
    var.records == null ? [] : [
      jsonencode({
        # Head the started records (unaccounted_instances), put the swept ones (task_sweep).
        Sid      = "UseRunRecords"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "arn:aws:s3:::${var.records.bucket}/${var.records.prefix}/*"
      }),
      jsonencode({
        # So a missing record reads as 404, not 403.
        Sid       = "ListRunRecords"
        Effect    = "Allow"
        Action    = "s3:ListBucket"
        Resource  = "arn:aws:s3:::${var.records.bucket}"
        Condition = { StringLike = { "s3:prefix" = "${var.records.prefix}/*" } }
      }),
    ],
  )
}

data "archive_file" "guard" {
  count = local.guarded ? 1 : 0

  type        = "zip"
  source_dir  = "${path.module}/files/guard"
  output_path = "${path.module}/.build/guard.zip"
  excludes    = ["__pycache__"]
}

resource "aws_cloudwatch_log_group" "guard" {
  count = local.guarded ? 1 : 0

  name              = "/aws/lambda/${local.guard_name}"
  retention_in_days = var.log_retention_days
  tags              = { Component = "guardrails" }
}

resource "aws_iam_role" "guard" {
  count = local.guarded ? 1 : 0

  name        = local.guard_name
  description = "The guardrails' guard Lambda for ${var.name}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
  tags = { Component = "guardrails" }
}

resource "aws_iam_role_policy" "guard" {
  count = local.guarded ? 1 : 0

  name   = "guard"
  role   = aws_iam_role.guard[0].id
  policy = "{\"Version\":\"2012-10-17\",\"Statement\":[${join(",", local.guard_statements)}]}"
}

resource "aws_lambda_function" "guard" {
  count = local.guarded ? 1 : 0

  function_name    = local.guard_name
  description      = "Sweeps task instances past their lifetime and alerts on unaccounted instances and sustained vCPUs"
  role             = aws_iam_role.guard[0].arn
  runtime          = "python3.13"
  handler          = "guard.handler"
  architectures    = ["arm64"]
  memory_size      = 128
  timeout          = 60
  filename         = data.archive_file.guard[0].output_path
  source_code_hash = data.archive_file.guard[0].output_base64sha256

  environment {
    variables = {
      CONFIG          = jsonencode(local.guard_config)
      STATE_PARAMETER = local.guard_state
    }
  }

  depends_on = [aws_cloudwatch_log_group.guard]
  tags       = { Component = "guardrails" }
}

resource "aws_iam_role" "guard_schedule" {
  count = local.guarded ? 1 : 0

  name        = "${local.guard_name}-schedule"
  description = "EventBridge Scheduler: run the guardrails' guard for ${var.name} every 5 minutes"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = local.account_id } }
    }]
  })
  tags = { Component = "guardrails" }
}

resource "aws_iam_role_policy" "guard_schedule" {
  count = local.guarded ? 1 : 0

  name = "invoke"
  role = aws_iam_role.guard_schedule[0].id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "lambda:InvokeFunction", Resource = aws_lambda_function.guard[0].arn }]
  })
}

resource "aws_scheduler_schedule" "guard" {
  count = local.guarded ? 1 : 0

  name                = local.guard_name
  description         = "Run the guardrails' guard for ${var.name}"
  schedule_expression = "rate(5 minutes)"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.guard[0].arn
    role_arn = aws_iam_role.guard_schedule[0].arn
  }
}
