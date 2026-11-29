# Cost visibility for the harness, in three layers:
#
# 1. Attribution: a tagged application inference profile. On-demand Bedrock
#    token spend is not tied to the caller's resource tags; spend through an
#    application inference profile is, so Cost Explorer, CUR 2.0 and a
#    tag-filtered budget can show what this demo (or this customer) cost.
# 2. Leading indicator: AWS/Bedrock token metrics for that profile, priced with
#    metric math into an estimated USD/hour series, with an alarm. Billing data
#    lags by about a day; this lags by minutes.
# 3. Per conversation: spans in the aws/spans log group (X-Ray Transaction
#    Search, enabled account-wide in bootstrap), queried on the dashboard.
#
# The runtime log group is created here rather than by the service, so
# `terraform destroy` removes it and retention is not "never expire".

locals {
  # A cross-region (system) inference profile ID starts with a geography
  # prefix; anything else is treated as a foundation model ID. A full ARN is
  # passed through unchanged.
  system_profile_prefixes = ["us.", "eu.", "apac.", "jp.", "au.", "ca.", "global."]
  is_system_profile       = anytrue([for p in local.system_profile_prefixes : startswith(var.foundation_model, p)])
  model_source_arn = (
    startswith(var.foundation_model, "arn:") ? var.foundation_model :
    local.is_system_profile ? "arn:${local.partition}:bedrock:${local.region}:${local.account_id}:inference-profile/${var.foundation_model}" :
    "arn:${local.partition}:bedrock:${local.region}::foundation-model/${var.foundation_model}"
  )

  # What the harness calls, and the ModelId dimension its metrics carry.
  harness_model_id = var.use_application_inference_profile ? aws_bedrock_inference_profile.this[0].arn : var.foundation_model
  metric_model_id  = local.harness_model_id

  input_price  = try(tonumber(var.input_price_per_mtok_usd), null)
  output_price = try(tonumber(var.output_price_per_mtok_usd), null)
  priced       = local.input_price != null && local.output_price != null

  runtime_id     = aws_bedrockagentcore_harness.this.environment_actual[0].agentcore_runtime_environment[0].agent_runtime_id
  log_group_name = "/aws/bedrock-agentcore/runtimes/${local.runtime_id}-DEFAULT"

  dashboard_name = "${var.name_prefix}-${var.demo_name}"
}

resource "aws_bedrock_inference_profile" "this" {
  count       = var.use_application_inference_profile ? 1 : 0
  name        = "${var.name_prefix}-${var.demo_name}"
  description = "Cost-attribution profile for the ${var.demo_name} demo harness."

  model_source {
    copy_from = local.model_source_arn
  }
}

resource "aws_cloudwatch_log_group" "runtime" {
  name              = local.log_group_name
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_metric_alarm" "hourly_cost" {
  count               = local.priced ? 1 : 0
  alarm_name          = "${var.name_prefix}-${var.demo_name}-hourly-model-cost"
  alarm_description   = "Estimated Bedrock token spend for ${var.demo_name} exceeded ${var.hourly_cost_alarm_usd} USD in one hour. Estimate = tokens x configured price; the bill is the source of truth."
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.hourly_cost_alarm_usd
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.alarm_topic_arn == "" ? [] : [var.alarm_topic_arn]

  metric_query {
    id          = "cost"
    expression  = "(FILL(inp, 0) * ${local.input_price} + FILL(out, 0) * ${local.output_price}) / 1000000"
    label       = "Estimated USD per hour"
    return_data = true
  }

  metric_query {
    id = "inp"
    metric {
      namespace   = "AWS/Bedrock"
      metric_name = "InputTokenCount"
      dimensions  = { ModelId = local.metric_model_id }
      period      = 3600
      stat        = "Sum"
    }
  }

  metric_query {
    id = "out"
    metric {
      namespace   = "AWS/Bedrock"
      metric_name = "OutputTokenCount"
      dimensions  = { ModelId = local.metric_model_id }
      period      = 3600
      stat        = "Sum"
    }
  }
}

resource "aws_cloudwatch_dashboard" "cost" {
  dashboard_name = local.dashboard_name
  dashboard_body = jsonencode({
    widgets = concat(
      local.priced ? [{
        type = "metric", x = 0, y = 0, width = 12, height = 6
        properties = {
          title  = "Estimated model spend (USD per hour)"
          region = local.region
          view   = "timeSeries"
          stat   = "Sum"
          period = 3600
          metrics = [
            [{ expression = "(FILL(inp, 0) * ${local.input_price} + FILL(out, 0) * ${local.output_price}) / 1000000", label = "USD/hour (estimate)", id = "cost" }],
            ["AWS/Bedrock", "InputTokenCount", "ModelId", local.metric_model_id, { id = "inp", visible = false }],
            ["AWS/Bedrock", "OutputTokenCount", "ModelId", local.metric_model_id, { id = "out", visible = false }],
          ]
          annotations = { horizontal = [{ label = "Alarm", value = var.hourly_cost_alarm_usd }] }
        }
      }] : [],
      [
        {
          type = "metric", x = 12, y = 0, width = 12, height = 6
          properties = {
            title  = "Tokens (sum per 5 min)"
            region = local.region
            view   = "timeSeries"
            stat   = "Sum"
            period = 300
            metrics = [
              ["AWS/Bedrock", "InputTokenCount", "ModelId", local.metric_model_id, { label = "Input" }],
              ["AWS/Bedrock", "OutputTokenCount", "ModelId", local.metric_model_id, { label = "Output" }],
            ]
          }
        },
        {
          type = "metric", x = 0, y = 6, width = 12, height = 6
          properties = {
            title  = "Model calls, throttles and errors"
            region = local.region
            view   = "timeSeries"
            stat   = "Sum"
            period = 300
            metrics = [
              ["AWS/Bedrock", "Invocations", "ModelId", local.metric_model_id],
              ["AWS/Bedrock", "InvocationThrottles", "ModelId", local.metric_model_id],
              ["AWS/Bedrock", "InvocationClientErrors", "ModelId", local.metric_model_id],
              ["AWS/Bedrock", "InvocationServerErrors", "ModelId", local.metric_model_id],
            ]
          }
        },
        {
          type = "metric", x = 12, y = 6, width = 12, height = 6
          properties = {
            title  = "Model latency (ms)"
            region = local.region
            view   = "timeSeries"
            period = 300
            metrics = [
              ["AWS/Bedrock", "InvocationLatency", "ModelId", local.metric_model_id, { stat = "p50", label = "p50" }],
              ["AWS/Bedrock", "InvocationLatency", "ModelId", local.metric_model_id, { stat = "p90", label = "p90" }],
            ]
          }
        },
        {
          type = "log", x = 0, y = 12, width = 24, height = 6
          properties = {
            title  = "Tokens per conversation (Transaction Search spans)"
            region = local.region
            view   = "table"
            query  = <<-EOQ
              SOURCE 'aws/spans'
              | fields attributes.session.id as session,
                       attributes.gen_ai.usage.input_tokens as input_tokens,
                       attributes.gen_ai.usage.output_tokens as output_tokens
              | filter ispresent(input_tokens)
              | stats sum(input_tokens) as input, sum(output_tokens) as output, count(*) as model_calls by session
              | sort input desc
              | limit 20
            EOQ
          }
        },
      ],
    )
  })
}
