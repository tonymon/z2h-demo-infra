variable "region" {
  type    = string
  default = "us-east-1"
}

variable "aws_profile" {
  description = "Local runs only: the named profile (the Makefile passes PROFILE). Leave null in CI."
  type        = string
  default     = null
}

variable "expected_account_id" {
  description = "Provider refuses to run against any other account. Set via local.mk (local) or the AWS_ACCOUNT_ID secret (CI); no default so no account ID is committed."
  type        = string
}

variable "foundation_model" {
  description = "Model or inference-profile ID for the agent. No default on purpose."
  type        = string
}

variable "customer" {
  description = "Value of the Customer cost-allocation tag on every resource. One value per customer when you run demos for several from one account."
  type        = string
  default     = "zero2heroai"
}

# Set in CI from repository variables (empty when unset); see docs/operating.md.
variable "input_price_per_mtok_usd" {
  type    = string
  default = ""
}

variable "output_price_per_mtok_usd" {
  type    = string
  default = ""
}

variable "hourly_cost_alarm_usd" {
  type    = number
  default = 1
}

variable "alarm_topic_arn" {
  type    = string
  default = ""
}
