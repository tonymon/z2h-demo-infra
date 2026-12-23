from starlette.testclient import TestClient

import server
from harness_stream import Rates

SESSION = "a" * 36


class FakeControl:
    def __init__(self, harnesses):
        self.harnesses = harnesses

    def list_harnesses(self, **_):
        return {"harnesses": self.harnesses}


class FakeRuntime:
    def __init__(self):
        self.calls = []

    def invoke_harness(self, **kwargs):
        self.calls.append(kwargs)
        return {"stream": [
            {"messageStart": {"role": "assistant"}},
            {"contentBlockDelta": {"contentBlockIndex": 0, "delta": {"text": "**Hello** <script>x</script>"}}},
            {"metadata": {"usage": {"inputTokens": 10, "outputTokens": 5, "totalTokens": 15}, "metrics": {"latencyMs": 1}}},
        ]}


def _client(harnesses):
    runtime = FakeRuntime()
    server.CONFIG.clear()
    server.CONFIG.update(profile="z2h", region="us-east-1", harness_name="z2h_demo_bedrock_agent", port=8765,
                         rates=Rates(), control=FakeControl(harnesses), runtime=runtime)
    return TestClient(server.build_app(), base_url="http://127.0.0.1:8765"), runtime


READY = [{"harnessName": "z2h_demo_bedrock_agent", "harnessId": "h-1", "arn": "arn:aws:x:harness/h-1", "status": "READY"}]


def test_streams_reply_and_sends_only_the_message():
    client, runtime = _client(READY)
    r = client.post("/api/ask", json={"message": "hi", "session_id": SESSION})
    assert r.status_code == 200
    assert '"type": "final"' in r.text
    assert "<strong>Hello</strong>" in r.text
    assert "<script>" not in r.text.split('"html"')[1]  # raw HTML from the model is escaped
    call = runtime.calls[0]
    assert set(call) == {"harnessArn", "runtimeSessionId", "messages"}  # no prompt or model overrides


def test_offline_when_no_harness():
    client, _ = _client([])
    r = client.post("/api/ask", json={"message": "hi", "session_id": SESSION})
    assert r.status_code == 503
    assert client.get("/api/info").json()["status"] == "OFFLINE"


def test_rejects_other_origins_and_bad_input():
    client, runtime = _client(READY)
    assert client.post("/api/ask", json={"message": "hi", "session_id": SESSION},
                       headers={"Origin": "https://evil.example"}).status_code == 403
    assert client.post("/api/ask", content="hi", headers={"Content-Type": "text/plain"}).status_code == 403
    assert client.post("/api/ask", json={"message": "hi", "session_id": "short"}).status_code == 400
    assert client.post("/api/ask", json={"message": "x" * 2001, "session_id": SESSION}).status_code == 400
    assert runtime.calls == []


def test_serves_the_page():
    client, _ = _client(READY)
    r = client.get("/")
    assert r.status_code == 200
    assert "Zero2HeroAI demo agent" in r.text
