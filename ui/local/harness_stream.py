"""Turn an AgentCore InvokeHarness event stream into the few events the chat page needs.

Kept free of AWS and web imports so it can be tested with plain dicts.

Events produced (each a dict):
  {"type": "tool",  "name": "<tool>"}          the agent started a tool call
  {"type": "text",  "text": "<delta>"}         a piece of the agent's reply
  {"type": "error", "message": "<reason>"}     the harness reported an error
  {"type": "final", "usage": {...}, "cost_usd": float, "stop_reason": str | None}
"""

from __future__ import annotations

import os
from collections.abc import Iterable, Iterator
from dataclasses import dataclass


@dataclass(frozen=True)
class Rates:
    """Estimated USD per million tokens, used only for the receipt under each reply.

    The defaults are Anthropic's list prices for Claude Sonnet 4.6. A US cross-region
    inference profile on Bedrock can cost more, so treat the receipt as an estimate and
    Cost Explorer or AgentCore Observability as the bill. Override with environment
    variables when the model or the price changes.
    """

    input: float = 3.00
    output: float = 15.00
    cache_read: float = 0.30
    cache_write: float = 3.75

    @classmethod
    def from_env(cls) -> Rates:
        def rate(name: str, default: float) -> float:
            raw = os.environ.get(f"Z2H_PRICE_{name}")
            return float(raw) if raw else default

        d = cls()
        return cls(
            input=rate("INPUT", d.input),
            output=rate("OUTPUT", d.output),
            cache_read=rate("CACHE_READ", d.cache_read),
            cache_write=rate("CACHE_WRITE", d.cache_write),
        )

    def cost(self, usage: dict[str, int]) -> float:
        return (
            usage["input_tokens"] * self.input
            + usage["output_tokens"] * self.output
            + usage["cache_read_tokens"] * self.cache_read
            + usage["cache_write_tokens"] * self.cache_write
        ) / 1_000_000


_ERROR_KEYS = ("validationException", "internalServerException", "runtimeClientError")


def translate(stream: Iterable[dict], rates: Rates) -> Iterator[dict]:
    """Yield chat-page events for one InvokeHarness call, ending with one "final" event.

    The harness may call the model several times in one turn (tool loops), so token
    usage is summed across every metadata event. Only assistant text is shown; tool
    results the harness feeds back to the model are not.
    """
    usage = {"input_tokens": 0, "output_tokens": 0, "cache_read_tokens": 0, "cache_write_tokens": 0, "model_calls": 0}
    role = None
    stop_reason = None

    for event in stream:
        if "messageStart" in event:
            role = event["messageStart"].get("role")
        elif "contentBlockStart" in event:
            tool = event["contentBlockStart"].get("start", {}).get("toolUse")
            if tool:
                yield {"type": "tool", "name": tool.get("name", "tool")}
        elif "contentBlockDelta" in event:
            text = event["contentBlockDelta"].get("delta", {}).get("text")
            if text and role == "assistant":
                yield {"type": "text", "text": text}
        elif "messageStop" in event:
            stop_reason = event["messageStop"].get("stopReason")
        elif "metadata" in event:
            u = event["metadata"].get("usage", {})
            usage["input_tokens"] += u.get("inputTokens", 0)
            usage["output_tokens"] += u.get("outputTokens", 0)
            usage["cache_read_tokens"] += u.get("cacheReadInputTokens", 0) or 0
            usage["cache_write_tokens"] += u.get("cacheWriteInputTokens", 0) or 0
            usage["model_calls"] += 1
        else:
            for key in _ERROR_KEYS:
                if key in event:
                    yield {"type": "error", "message": event[key].get("message") or key}

    yield {"type": "final", "usage": usage, "cost_usd": round(rates.cost(usage), 6), "stop_reason": stop_reason}
