# Demo 1: a Bedrock AgentCore harness agent, deployed and destroyed from CI.
#
# Bedrock Agents (now "Agents Classic") is closed to accounts without prior use
# since July 30, 2026, so this demo runs on AgentCore's managed harness.
#
# State lives in the S3 bucket created by bootstrap/. Bucket and key are passed
# at init time (see Makefile and the workflows) so no account IDs are committed.

terraform {
  required_version = ">= 1.10"

  backend "s3" {}

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.73"
    }
  }
}

provider "aws" {
  region = var.region
  # null in CI (credentials come from OIDC); PROFILE from local.mk for local runs.
  profile             = var.aws_profile
  allowed_account_ids = [var.expected_account_id]

  default_tags {
    tags = {
      Project   = "z2h-demo-infra"
      Demo      = "bedrock-agent"
      ManagedBy = "terraform"
      Owner     = "zero2heroai"
      Teardown  = "nightly"
      Customer  = var.customer
    }
  }
}

module "agent" {
  source           = "../../modules/agentcore-harness"
  demo_name        = "bedrock-agent"
  foundation_model = var.foundation_model

  input_price_per_mtok_usd  = var.input_price_per_mtok_usd
  output_price_per_mtok_usd = var.output_price_per_mtok_usd
  hourly_cost_alarm_usd     = var.hourly_cost_alarm_usd
  alarm_topic_arn           = var.alarm_topic_arn
}
