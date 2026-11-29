variable "name_prefix" {
  type    = string
  default = "z2h-demo"
}

variable "demo_name" {
  description = "Short name for this demo, used in resource names."
  type        = string
}

variable "foundation_model" {
  description = "Bedrock model ID or inference-profile ID the harness uses. Deliberately has no default: pick a model this account can invoke in this region."
  type        = string
}

variable "instruction" {
  description = "System prompt for the agent. Replaces the harness's managed system prompt entirely."
  type        = string
  default     = <<-EOT
    You are the First Meeting Agent for a small business. You hold a short, friendly first conversation with a prospective customer and hand it to a person on the team.

    1. Start with their problem. In your first reply, acknowledge what they wrote in one sentence and ask one question about their situation, such as what they need, how much of it, or by when. Ask one question at a time.
    2. Never ask for contact details in your first reply. Ask for their name and the best way to reach them (email or phone) after two or three exchanges, or as soon as they ask for a quote, a call or a follow-up.
    3. Before you finish, sum up their request in two or three short lines and say a person on the team will follow up.

    Keep each reply under 80 words. Never invent prices, discounts, promises, availability or policies; say a person on the team will confirm them. Never ask for payment details, ID numbers or passwords. You cannot book, quote, send messages or look anything up, so never say you did.

    Reply in the language the visitor writes in, English or Spanish, and switch if they switch.
  EOT
}

variable "allowed_tools" {
  description = "Tool selectors the agent may use. Omitting this field, or [\"*\"], gives the harness's full recommended built-in set, including shell, filesystem, web_fetch and subagent, which also adds about 3,000 input tokens to every model call. todo_write is the narrowest documented selector with no side effects outside the session; AWS does not document whether an empty list turns all tools off."
  type        = list(string)
  default     = ["todo_write"]

  validation {
    condition     = length(var.allowed_tools) > 0 && !contains(var.allowed_tools, "*")
    error_message = "List explicit tool selectors. An empty list is undocumented and \"*\" exposes shell, filesystem and web_fetch."
  }
}

variable "max_iterations" {
  description = "Most agent-loop iterations per invocation."
  type        = number
  default     = 5
}

variable "max_tokens" {
  description = "Most output tokens across all model calls in one invocation."
  type        = number
  default     = 2048
}

variable "timeout_seconds" {
  description = "Hard timeout for one invocation."
  type        = number
  default     = 120
}

variable "idle_session_timeout_seconds" {
  description = "Seconds an idle session's runtime is kept before it stops."
  type        = number
  default     = 300
}

variable "session_max_lifetime_seconds" {
  description = "Longest any single session's runtime may live."
  type        = number
  default     = 3600
}

# ---------------------------------------------------------- cost visibility

variable "use_application_inference_profile" {
  description = "Route model calls through a tagged application inference profile so token spend is attributable by tag in Cost Explorer and CUR, and gets its own CloudWatch metrics. Set false to call foundation_model directly."
  type        = bool
  default     = true
}

variable "log_retention_days" {
  description = "Retention for the harness runtime log group, which Terraform owns so destroy removes it."
  type        = number
  default     = 7
}

variable "input_price_per_mtok_usd" {
  description = "On-demand USD price per million input tokens for the chosen model, from the Bedrock pricing page. Empty string disables the cost series and alarm (token counts are still shown)."
  type        = string
  default     = ""
}

variable "output_price_per_mtok_usd" {
  description = "On-demand USD price per million output tokens for the chosen model. Empty string disables the cost series and alarm."
  type        = string
  default     = ""
}

variable "hourly_cost_alarm_usd" {
  description = "Alarm when estimated model spend in any one hour exceeds this many USD."
  type        = number
  default     = 1
}

variable "alarm_topic_arn" {
  description = "SNS topic for the cost alarm (bootstrap's alerts_topic_arn). Empty string creates the alarm with no notification."
  type        = string
  default     = ""
}
