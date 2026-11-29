output "harness_arn" {
  value = aws_bedrockagentcore_harness.this.arn
}

output "harness_id" {
  value = aws_bedrockagentcore_harness.this.harness_id
}

output "harness_name" {
  value = aws_bedrockagentcore_harness.this.harness_name
}

output "execution_role_arn" {
  value = aws_iam_role.agent.arn
}

output "inference_profile_arn" {
  description = "Tagged application inference profile the harness calls (null when disabled)."
  value       = try(aws_bedrock_inference_profile.this[0].arn, null)
}

output "runtime_log_group" {
  value = aws_cloudwatch_log_group.runtime.name
}

output "cost_dashboard_url" {
  value = "https://${local.region}.console.aws.amazon.com/cloudwatch/home?region=${local.region}#dashboards/dashboard/${local.dashboard_name}"
}
