variable "aws_profile" {
  description = "Named AWS CLI profile. Always pass this explicitly; never rely on the default profile."
  type        = string
  default     = "personal"
}

variable "expected_account_id" {
  description = "The provider refuses to run against any other account. Set via local.mk / TF_VAR_expected_account_id; no default so no account ID is committed."
  type        = string
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "github_oidc_repo" {
  description = "Repo part of the OIDC sub claim GitHub sends for this repo, in its ID form: owner@owner_id/name@repo_id. Pinning the IDs means a renamed or recreated repo with the same name cannot assume the CI roles."
  type        = string
  default     = "tonymon@8713186/z2h-demo-infra@1459180567"
}

variable "monthly_budget_usd" {
  description = "Monthly spend that triggers the alarm emails."
  type        = string
  default     = "10"
}

variable "budget_email" {
  description = "Where budget alarms are sent."
  type        = string
}
