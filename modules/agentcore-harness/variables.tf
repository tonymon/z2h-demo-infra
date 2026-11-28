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
  description = "System prompt for the agent."
  type        = string
  default     = "You are the First Meeting Agent for a small business. Greet visitors politely, ask what they need, collect their name, contact details and a short description of the request, and say a human will follow up. Never invent prices, promises or availability. Reply in the language the visitor writes in (English or Spanish)."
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
