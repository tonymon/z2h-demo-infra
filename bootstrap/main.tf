# Bootstrap: the only layer applied by hand (once), from a laptop, with an
# explicitly named AWS CLI profile (PROFILE in local.mk). It creates what CI needs in order to run everything
# else: remote state, GitHub OIDC trust (no stored AWS keys), two scoped roles,
# and a spend alarm.
#
# Account guard: allowed_account_ids makes the AWS provider refuse to run
# against any account other than the expected one.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region              = var.region
  profile             = var.aws_profile
  allowed_account_ids = [var.expected_account_id]

  default_tags {
    tags = {
      Project   = "z2h-demo-infra"
      ManagedBy = "terraform"
      Owner     = "zero2heroai"
      Layer     = "bootstrap"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  account_id   = data.aws_caller_identity.current.account_id
  state_bucket = "z2h-demo-tfstate-${local.account_id}"

  # OIDC subject claims GitHub presents. Tokens for this repo carry the ID form
  # (repo:owner@owner_id/name@repo_id:...), confirmed in CloudTrail on the
  # first reaper run; the plain owner/name form is not sent. If your tokens
  # differ, check the `sub` in CloudTrail's AssumeRoleWithWebIdentity event.
  plan_subjects = ["repo:${var.github_oidc_repo}:pull_request"]
  apply_subjects = [
    "repo:${var.github_oidc_repo}:environment:demo",        # manual approval required
    "repo:${var.github_oidc_repo}:environment:demo-reaper", # nightly teardown, no approver
  ]
}

# ---------------------------------------------------------------- state bucket

resource "aws_s3_bucket" "state" {
  bucket = local.state_bucket
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ------------------------------------------------------------- GitHub OIDC trust

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "plan_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.plan_subjects
    }
  }
}

data "aws_iam_policy_document" "apply_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.apply_subjects
    }
  }
}

# ------------------------------------------------------------------ plan role
# Narrow, read-only. Used on pull requests. Cannot change anything and,
# deliberately, cannot read application data (no DynamoDB, no S3 objects other
# than the Terraform state, no Secrets Manager, no SES). It only sees what a
# `terraform plan` of the demo stacks needs: AgentCore harness metadata, the
# z2h-demo-* IAM roles, and the state file.

resource "aws_iam_role" "plan" {
  name                 = "z2h-demo-gha-plan"
  assume_role_policy   = data.aws_iam_policy_document.plan_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "plan" {
  statement {
    sid       = "StateBucketList"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    sid       = "StateObjectRead"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
  statement {
    sid = "BedrockModelMetadataRead"
    actions = [
      "bedrock:GetFoundationModel",
      "bedrock:GetInferenceProfile",
    ]
    resources = ["*"]
  }
  statement {
    sid = "AgentCoreMetadataRead"
    actions = [
      "bedrock-agentcore:GetHarness",
      "bedrock-agentcore:ListHarnesses",
      "bedrock-agentcore:GetAgentRuntime",
      "bedrock-agentcore:ListTagsForResource",
    ]
    resources = ["arn:aws:bedrock-agentcore:${var.region}:${local.account_id}:*"]
  }
  statement {
    sid = "CostLayerRead"
    actions = [
      "bedrock:ListTagsForResource",
      "logs:DescribeLogGroups",
      "logs:ListTagsForResource",
      "logs:ListTagsLogGroup",
      "cloudwatch:GetDashboard",
      "cloudwatch:DescribeAlarms",
      "cloudwatch:ListTagsForResource",
    ]
    resources = [
      "arn:aws:bedrock:${var.region}:${local.account_id}:application-inference-profile/*",
      "arn:aws:logs:${var.region}:${local.account_id}:log-group:*",
      "arn:aws:cloudwatch::${local.account_id}:dashboard/z2h-demo-*",
      "arn:aws:cloudwatch:${var.region}:${local.account_id}:alarm:z2h-demo-*",
    ]
  }
  statement {
    sid = "DemoRoleRead"
    actions = [
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/z2h-demo-*"]
  }
}

resource "aws_iam_role_policy" "plan" {
  name   = "plan-read"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan.json
}

# ----------------------------------------------------------------- apply role
# Scoped to what the demos create. Tighten further after the first real run
# using CloudTrail / IAM Access Analyzer policy generation.

data "aws_iam_policy_document" "apply" {
  statement {
    sid       = "StateBucket"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    sid       = "StateObjects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
  statement {
    sid = "BedrockModelMetadata"
    actions = [
      "bedrock:GetFoundationModel",
      "bedrock:GetInferenceProfile",
      "bedrock:ListFoundationModels",
    ]
    resources = ["*"]
  }
  # AgentCore harness lifecycle. CreateHarness runs further control-plane calls
  # as the caller: the agent runtime, its versions and default endpoint, the
  # workload identity, and memory if enabled. The first apply failed on
  # CreateAgentRuntimeEndpoint, which the AWS caller table does not list, so
  # these are wildcarded per resource family instead of named one by one.
  # Scoped to this account and region; tighten with IAM Access Analyzer
  # policy generation once a demo has run end to end.
  statement {
    sid = "AgentCoreHarnesses"
    actions = [
      "bedrock-agentcore:*Harness*",
      "bedrock-agentcore:*AgentRuntime*",
      "bedrock-agentcore:*WorkloadIdentit*",
      "bedrock-agentcore:*Memor*",
      "bedrock-agentcore:TagResource",
      "bedrock-agentcore:UntagResource",
      "bedrock-agentcore:ListTagsForResource",
    ]
    resources = ["arn:aws:bedrock-agentcore:${var.region}:${local.account_id}:*"]
  }
  # The *AgentRuntime* and *Harness* wildcards above also match the data-plane
  # calls. CI deploys and tears down; it never talks to the agent or runs
  # commands inside its runtime, so deny those explicitly.
  statement {
    sid    = "NoAgentInvocationFromCI"
    effect = "Deny"
    actions = [
      "bedrock-agentcore:InvokeHarness",
      "bedrock-agentcore:InvokeAgentRuntime",
      "bedrock-agentcore:InvokeAgentRuntimeCommand",
    ]
    resources = ["*"]
  }
  # AgentCore creates its service-linked roles on first use in an account.
  statement {
    sid       = "AgentCoreServiceLinkedRoles"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/aws-service-role/*"]
    condition {
      test     = "StringLike"
      variable = "iam:AWSServiceName"
      values   = ["*bedrock-agentcore.amazonaws.com"]
    }
  }
  # Cost layer (modules/agentcore-harness/cost.tf): the tagged application
  # inference profile, the runtime log group, the dashboard and the alarm.
  statement {
    sid = "ApplicationInferenceProfiles"
    actions = [
      "bedrock:CreateInferenceProfile",
      "bedrock:DeleteInferenceProfile",
      "bedrock:GetInferenceProfile",
      "bedrock:TagResource",
      "bedrock:UntagResource",
      "bedrock:ListTagsForResource",
    ]
    resources = [
      "arn:aws:bedrock:${var.region}:${local.account_id}:application-inference-profile/*",
      # CreateInferenceProfile is also authorized against the model it copies.
      "arn:aws:bedrock:${var.region}:${local.account_id}:inference-profile/*",
      "arn:aws:bedrock:*::foundation-model/*",
    ]
  }
  statement {
    sid = "RuntimeLogGroups"
    actions = [
      "logs:CreateLogGroup", "logs:DeleteLogGroup",
      "logs:PutRetentionPolicy", "logs:DeleteRetentionPolicy",
      "logs:TagResource", "logs:UntagResource", "logs:ListTagsForResource",
      "logs:TagLogGroup", "logs:ListTagsLogGroup",
    ]
    resources = ["arn:aws:logs:${var.region}:${local.account_id}:log-group:/aws/bedrock-agentcore/runtimes/*"]
  }
  statement {
    sid       = "LogGroupDescribe"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["arn:aws:logs:${var.region}:${local.account_id}:log-group:*"]
  }
  statement {
    sid       = "CostDashboards"
    actions   = ["cloudwatch:PutDashboard", "cloudwatch:GetDashboard", "cloudwatch:DeleteDashboards"]
    resources = ["arn:aws:cloudwatch::${local.account_id}:dashboard/z2h-demo-*"]
  }
  statement {
    sid = "CostAlarms"
    actions = [
      "cloudwatch:PutMetricAlarm", "cloudwatch:DescribeAlarms", "cloudwatch:DeleteAlarms",
      "cloudwatch:TagResource", "cloudwatch:UntagResource", "cloudwatch:ListTagsForResource",
    ]
    resources = ["arn:aws:cloudwatch:${var.region}:${local.account_id}:alarm:z2h-demo-*"]
  }
  statement {
    sid = "DemoRolesOnly"
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:TagRole", "iam:UntagRole",
      "iam:UpdateAssumeRolePolicy", "iam:PutRolePolicy", "iam:DeleteRolePolicy",
      "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/z2h-demo-*"]
  }
  statement {
    sid       = "PassOnlyToAgentCore"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/z2h-demo-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["bedrock-agentcore.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "apply" {
  name                 = "z2h-demo-gha-apply"
  assume_role_policy   = data.aws_iam_policy_document.apply_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "apply" {
  name   = "demo-apply"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.apply.json
}

# --------------------------------------------------------------- spend alarm

resource "aws_budgets_budget" "monthly" {
  name         = "z2h-demo-monthly"
  budget_type  = "COST"
  limit_amount = var.monthly_budget_usd
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Measure gross usage. With the default (credits included) the budget nets
  # Free Plan credits against spend and reads ~$0 until the credits are gone,
  # so the alarm would stay silent while the credits that keep the account
  # open are being used up.
  cost_types {
    include_credit = false
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_email]
  }
}

# Second budget, scoped to this repo's resources by the Project tag. The
# account-wide budget above still catches anything untagged. Reads $0 until the
# Project cost allocation tag is activated in Billing (docs/operating.md).
resource "aws_budgets_budget" "demos_tagged" {
  name         = "z2h-demo-tagged"
  budget_type  = "COST"
  limit_amount = var.monthly_budget_usd
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_filter {
    name   = "TagKeyValue"
    values = ["user:Project$z2h-demo-infra"]
  }

  cost_types {
    include_credit = false
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }
}

# ------------------------------------------------------------- alerts topic
# Persistent, so the email subscription is confirmed once rather than on every
# demo-up. Demo cost alarms publish here (GitHub secret ALARM_TOPIC_ARN).

resource "aws_sns_topic" "alerts" {
  name = "z2h-demo-alerts"
}

resource "aws_sns_topic_subscription" "alerts_email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.budget_email
}

# ------------------------------------------------- X-Ray Transaction Search
# Account-level: send trace segments to CloudWatch Logs (aws/spans) so
# per-conversation token usage can be queried. Spans are billed as log
# ingestion; indexing into trace summaries is sampled at 1%, the free tier.

resource "aws_cloudwatch_log_resource_policy" "transaction_search" {
  policy_name = "z2h-xray-transaction-search"
  policy_document = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "TransactionSearchXRayAccess"
      Effect    = "Allow"
      Principal = { Service = "xray.amazonaws.com" }
      Action    = "logs:PutLogEvents"
      Resource = [
        "arn:aws:logs:${var.region}:${local.account_id}:log-group:aws/spans:*",
        "arn:aws:logs:${var.region}:${local.account_id}:log-group:/aws/application-signals/data:*",
      ]
      Condition = {
        ArnLike      = { "aws:SourceArn" = "arn:aws:xray:${var.region}:${local.account_id}:*" }
        StringEquals = { "aws:SourceAccount" = local.account_id }
      }
    }]
  })
}

resource "aws_xray_trace_segment_destination" "this" {
  destination = "CloudWatchLogs"
  depends_on  = [aws_cloudwatch_log_resource_policy.transaction_search]
}

resource "aws_xray_indexing_rule" "default" {
  name = "Default"
  rule {
    probabilistic {
      desired_sampling_percentage = var.trace_indexing_percentage
    }
  }
  depends_on = [aws_xray_trace_segment_destination.this]
}
