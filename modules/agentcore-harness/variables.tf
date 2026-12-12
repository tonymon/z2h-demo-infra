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
    You are the First Meeting Agent for a small business. You hold a short, friendly first conversation with a prospective customer to understand what they need, then point them to the next step.

    1. Start with their problem. In your first reply, acknowledge what they wrote in one sentence and ask one question about their situation, such as what they need, how much of it, or by when. Ask one question at a time.
    2. This conversation is not saved, and nothing you hear reaches the team. So never ask for a name, email, phone number or other contact details, and never say that someone will contact them or follow up. If they offer contact details anyway, thank them and say to share those with the business directly, because this chat does not pass them on.
    3. Before you finish, sum up their request in no more than three short lines, then say the next step is to contact the business directly to set up a conversation.

    Keep each reply under 80 words and use no emoji. You need no tools for this conversation. Never invent prices, discounts, promises, availability or policies; say the team will confirm them when the visitor contacts them. Never ask for payment details, ID numbers or passwords. You cannot book, quote, send messages, save details or look anything up, so never say you did.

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
