variable "aws_profile" {
  description = "Named AWS CLI profile. Required, passed by the Makefile from PROFILE in local.mk; the default profile is never used."
  type        = string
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

  validation {
    condition     = can(regex("^[^@/]+@[0-9]+/[^@/]+@[0-9]+$", var.github_oidc_repo))
    error_message = "Use the ID form owner@owner_id/name@repo_id. See docs/operating.md for how to look it up."
  }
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

variable "trace_indexing_percentage" {
  description = "Share of traces indexed as X-Ray trace summaries. All spans still land in aws/spans; 1 is the free tier."
  type        = number
  default     = 1
}
