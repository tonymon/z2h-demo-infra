from harness_stream import Rates, translate


def _stream():
    return [
        {"messageStart": {"role": "assistant"}},
        {"contentBlockStart": {"contentBlockIndex": 0, "start": {"toolUse": {"toolUseId": "t1", "name": "todo_write"}}}},
        {"contentBlockStop": {"contentBlockIndex": 0}},
        {"messageStop": {"stopReason": "tool_use"}},
        {"metadata": {"usage": {"inputTokens": 50, "outputTokens": 20, "totalTokens": 70,
                                "cacheReadInputTokens": 1500, "cacheWriteInputTokens": 0},
                      "metrics": {"latencyMs": 900}}},
        # Tool results come back on a user-role message and must not be shown.
        {"messageStart": {"role": "user"}},
        {"contentBlockDelta": {"contentBlockIndex": 0, "delta": {"text": "internal tool output"}}},
        {"messageStart": {"role": "assistant"}},
        {"contentBlockDelta": {"contentBlockIndex": 0, "delta": {"text": "Thanks for "}}},
        {"contentBlockDelta": {"contentBlockIndex": 0, "delta": {"text": "reaching out."}}},
        {"messageStop": {"stopReason": "end_turn"}},
        {"metadata": {"usage": {"inputTokens": 60, "outputTokens": 30, "totalTokens": 90,
                                "cacheReadInputTokens": 1500},
                      "metrics": {"latencyMs": 700}}},
    ]


def test_shows_only_assistant_text_and_tool_names():
    events = list(translate(_stream(), Rates()))
    assert [e["text"] for e in events if e["type"] == "text"] == ["Thanks for ", "reaching out."]
    assert [e["name"] for e in events if e["type"] == "tool"] == ["todo_write"]


def test_sums_usage_across_model_calls_and_prices_it():
    final = list(translate(_stream(), Rates()))[-1]
    assert final["type"] == "final"
    assert final["stop_reason"] == "end_turn"
    assert final["usage"] == {"input_tokens": 110, "output_tokens": 50, "cache_read_tokens": 3000,
                              "cache_write_tokens": 0, "model_calls": 2}
    # 110 * 3 + 50 * 15 + 3000 * 0.30 = 1980 per million
    assert final["cost_usd"] == 0.00198


def test_reports_harness_errors():
    events = list(translate([{"validationException": {"message": "bad input", "reason": "x"}}], Rates()))
    assert events[0] == {"type": "error", "message": "bad input"}
    assert events[-1]["type"] == "final"


def test_rates_from_env(monkeypatch):
    monkeypatch.setenv("Z2H_PRICE_INPUT", "3.3")
    monkeypatch.setenv("Z2H_PRICE_OUTPUT", "16.5")
    r = Rates.from_env()
    assert (r.input, r.output, r.cache_read) == (3.3, 16.5, 0.30)
