"""Local web UI for the z2h demo agent.

A small bridge on 127.0.0.1 that serves one chat page and relays each message to the
AgentCore harness, streaming the reply back as Server-Sent Events. Your own AWS SSO
profile signs the call, so nothing new is exposed to the internet and no AWS resource is
created.

    make ui PROFILE=z2h                       # from the repo root (checks the account first)
    uv run python server.py --profile z2h     # from ui/local

The harness is found by name on every request, so the page works across demo-up and
demo-down without a restart and without copying a harness ID by hand.
"""

from __future__ import annotations

import argparse
import json
import re
import time
from collections.abc import Iterator
from pathlib import Path

import boto3
import uvicorn
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError
from markdown_it import MarkdownIt
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import FileResponse, JSONResponse, StreamingResponse
from starlette.routing import Route

from harness_stream import Rates, translate

HERE = Path(__file__).parent
DEFAULT_HARNESS_NAME = "z2h_demo_bedrock_agent"  # modules/agentcore-harness: <name_prefix>_<demo_name>
MAX_MESSAGE_CHARS = 2000
SESSION_ID = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9_-]{32,99}$")  # InvokeHarness runtimeSessionId rules

# Raw HTML in model output is escaped, not rendered; commonmark also refuses javascript: links.
_md = MarkdownIt("commonmark", {"html": False}).enable("table")

CONFIG: dict = {}


def _sse(event: dict) -> str:
    return f"data: {json.dumps(event)}\n\n"


def find_harness(control, name: str) -> dict | None:
    """Return the harness summary with this name, or None when the demo is down."""
    token = None
    while True:
        page = control.list_harnesses(**({"nextToken": token} if token else {}))
        for h in page.get("harnesses", []):
            if h.get("harnessName") == name:
                return h
        token = page.get("nextToken")
        if not token:
            return None


def _allowed_request(request: Request) -> bool:
    """Only the page this bridge serves may call it.

    A site open in another tab could otherwise post to 127.0.0.1 and spend tokens on your
    account. Checking Host also blocks DNS-rebinding tricks.
    """
    port = CONFIG["port"]
    hosts = {f"127.0.0.1:{port}", f"localhost:{port}"}
    if request.headers.get("host") not in hosts:
        return False
    origin = request.headers.get("origin")
    if origin and origin not in {f"http://{h}" for h in hosts}:
        return False
    return request.headers.get("content-type", "").startswith("application/json")


def _harness_events(arn: str, session_id: str, message: str) -> Iterator[str]:
    started = time.monotonic()
    text = []
    try:
        resp = CONFIG["runtime"].invoke_harness(
            harnessArn=arn,
            runtimeSessionId=session_id,
            # Only the new user message. The harness keeps the conversation for this
            # session. Never pass model, systemPrompt, tools or allowedTools here: the
            # agent's definition lives in Terraform, not in the page.
            messages=[{"role": "user", "content": [{"text": message}]}],
        )
        for event in translate(resp["stream"], CONFIG["rates"]):
            if event["type"] == "text":
                text.append(event["text"])
            if event["type"] == "final":
                event["html"] = _md.render("".join(text))
                event["latency_ms"] = int((time.monotonic() - started) * 1000)
            yield _sse(event)
    except (ClientError, BotoCoreError) as e:
        CONFIG["harness"] = None  # look the harness up again next time
        yield _sse({"type": "error", "message": f"{type(e).__name__}: {e}"})


def _current_harness() -> dict | None:
    cached = CONFIG.get("harness")
    if cached and time.monotonic() - CONFIG.get("harness_at", 0) < 60:
        return cached
    try:
        h = find_harness(CONFIG["control"], CONFIG["harness_name"])
    except (ClientError, BotoCoreError):
        h = None
    CONFIG["harness"], CONFIG["harness_at"] = h, time.monotonic()
    return h


async def ask(request: Request):
    if not _allowed_request(request):
        return JSONResponse({"error": "not allowed"}, status_code=403)
    body = await request.json()
    message = (body.get("message") or "").strip()
    session_id = body.get("session_id") or ""
    if not message:
        return JSONResponse({"error": "empty message"}, status_code=400)
    if len(message) > MAX_MESSAGE_CHARS:
        return JSONResponse({"error": f"keep messages under {MAX_MESSAGE_CHARS} characters"}, status_code=400)
    if not SESSION_ID.match(session_id):
        return JSONResponse({"error": "bad session_id"}, status_code=400)
    harness = _current_harness()
    if not harness or harness.get("status") != "READY":
        return JSONResponse({"error": "The demo agent is not running. Run demo-up, then try again."}, status_code=503)
    return StreamingResponse(
        _harness_events(harness["arn"], session_id, message),  # sync; Starlette runs it in a thread
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache"},
    )


async def info(_: Request):
    h = _current_harness()
    return JSONResponse(
        {
            "profile": CONFIG["profile"],
            "region": CONFIG["region"],
            "harness_name": CONFIG["harness_name"],
            "status": (h or {}).get("status", "OFFLINE"),
            "harness_id": (h or {}).get("harnessId", ""),
            "rates": CONFIG["rates"].__dict__,
        }
    )


async def page(_: Request):
    return FileResponse(HERE / "static" / "index.html")


def build_app() -> Starlette:
    return Starlette(
        routes=[
            Route("/", page),
            Route("/api/info", info),
            Route("/api/ask", ask, methods=["POST"]),
        ]
    )


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--profile", required=True, help="named AWS CLI profile for the demo account, e.g. z2h")
    p.add_argument("--region", default="us-east-1")
    p.add_argument("--harness-name", default=DEFAULT_HARNESS_NAME)
    p.add_argument("--port", type=int, default=8765)
    args = p.parse_args()

    session = boto3.Session(profile_name=args.profile, region_name=args.region)
    CONFIG.update(
        profile=args.profile,
        region=args.region,
        harness_name=args.harness_name,
        port=args.port,
        rates=Rates.from_env(),
        control=session.client("bedrock-agentcore-control"),
        # A turn can run up to the harness timeout (120 s by default); don't time out first.
        runtime=session.client("bedrock-agentcore", config=Config(read_timeout=300, retries={"max_attempts": 1})),
    )
    print(f"z2h demo UI: http://127.0.0.1:{args.port}  (profile {args.profile}, harness {args.harness_name})")
    print("Ctrl+C to stop. Nothing listens beyond this machine.")
    uvicorn.run(build_app(), host="127.0.0.1", port=args.port, log_level="warning")


if __name__ == "__main__":
    main()
