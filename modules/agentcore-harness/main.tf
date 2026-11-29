terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.73"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
  partition  = data.aws_partition.current.partition

  # Harness names allow letters, digits and underscores only (max 40).
  harness_name = replace("${var.name_prefix}_${var.demo_name}", "-", "_")
}

# Execution role the harness runs as. Only AgentCore in this account may assume
# it (confused-deputy protection).
data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["bedrock-agentcore.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${local.partition}:bedrock-agentcore:${local.region}:${local.account_id}:*"]
    }
  }
}

# What the harness needs at run time, following the AgentCore harness execution
# role guidance, minus browser, code interpreter and memory (not used here).
data "aws_iam_policy_document" "execution" {
  statement {
    sid     = "ModelInvoke"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    # A cross-region inference profile routes to the model in several regions,
    # so the foundation-model ARN needs a region wildcard.
    resources = [
      "arn:${local.partition}:bedrock:*::foundation-model/*",
      "arn:${local.partition}:bedrock:${local.region}:${local.account_id}:inference-profile/*",
      "arn:${local.partition}:bedrock:${local.region}:${local.account_id}:application-inference-profile/*",
    ]
  }

  # Pulling the AWS-managed harness runtime image.
  statement {
    sid = "RuntimeImagePull"
    actions = [
      "ecr-public:GetAuthorizationToken",
      "sts:GetServiceBearerToken",
      "ecr:GetAuthorizationToken",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
    ]
    resources = ["*"]
  }

  # No logs:CreateLogGroup: Terraform creates the runtime log group (cost.tf)
  # so destroy removes it. If the service could create it, a group would be
  # left behind after every demo with never-expire retention.
  statement {
    sid       = "LogsGroup"
    actions   = ["logs:DescribeLogStreams"]
    resources = ["arn:${local.partition}:logs:${local.region}:${local.account_id}:log-group:/aws/bedrock-agentcore/runtimes/*"]
  }
  statement {
    sid       = "LogsDescribeGroups"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["arn:${local.partition}:logs:${local.region}:${local.account_id}:log-group:*"]
  }
  statement {
    sid       = "LogsStream"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:${local.partition}:logs:${local.region}:${local.account_id}:log-group:/aws/bedrock-agentcore/runtimes/*:log-stream:*"]
  }

  statement {
    sid = "Tracing"
    actions = [
      "xray:PutTraceSegments",
      "xray:PutTelemetryRecords",
      "xray:GetSamplingRules",
      "xray:GetSamplingTargets",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "Metrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["bedrock-agentcore"]
    }
  }

  statement {
    sid = "WorkloadIdentity"
    actions = [
      "bedrock-agentcore:GetWorkloadAccessToken",
      "bedrock-agentcore:GetWorkloadAccessTokenForJWT",
    ]
    resources = [
      "arn:${local.partition}:bedrock-agentcore:${local.region}:${local.account_id}:workload-identity-directory/default",
      "arn:${local.partition}:bedrock-agentcore:${local.region}:${local.account_id}:workload-identity-directory/default/workload-identity/harness_${local.harness_name}-*",
    ]
  }
}

resource "aws_iam_role" "agent" {
  name               = "z2h-demo-${var.demo_name}-agent"
  assume_role_policy = data.aws_iam_policy_document.trust.json
}

resource "aws_iam_role_policy" "agent" {
  name   = "harness-execution"
  role   = aws_iam_role.agent.id
  policy = data.aws_iam_policy_document.execution.json
}

# The agent itself: AgentCore's managed agent loop. No code to deploy; the
# model, prompt and limits below are the whole definition.
resource "aws_bedrockagentcore_harness" "this" {
  harness_name       = local.harness_name
  execution_role_arn = aws_iam_role.agent.arn

  model {
    bedrock_model_config {
      model_id = local.harness_model_id
    }
  }

  system_prompt {
    text = var.instruction
  }

  # Without this, the harness gets its full recommended built-in tool set,
  # including shell, filesystem, web_fetch and subagent. An intake agent needs
  # none of them, and a public visitor could steer web_fetch at any URL.
  allowed_tools = var.allowed_tools

  # Cost and blast-radius caps for a public demo.
  max_iterations  = var.max_iterations
  max_tokens      = var.max_tokens
  timeout_seconds = var.timeout_seconds

  truncation {
    strategy = "sliding_window"
    config {
      sliding_window {
        messages_count = 30
      }
    }
  }

  # No long-term memory: nothing a visitor says outlives the demo, and there
  # is no memory resource to pay for or clean up.
  memory {
    disabled {}
  }

  environment {
    agentcore_runtime_environment {
      network_configuration {
        network_mode = "PUBLIC"
      }
      lifecycle_configuration {
        idle_runtime_session_timeout = var.idle_session_timeout_seconds
        max_lifetime                 = var.session_max_lifetime_seconds
      }
    }
  }

  depends_on = [aws_iam_role_policy.agent]
}
