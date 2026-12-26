#!/usr/bin/env python3
"""model_fixture.py - a scripted model for the real agent CLIs, on loopback only.

The real CLI runs; only the model's reasoning is replaced. It speaks the OpenAI
chat-completions protocol (streamed or not), so any CLI that accepts a custom
OpenAI-compatible endpoint can be pointed at it. What it answers is decided by
markers in the task the CLI was given - the last user message - the way
test/stubs/ decide by markers in their arguments:

  FX_WRITE:<relpath>:<base64>  call the CLI's own `write` tool on
                               <working directory>/<relpath>, then say it is done.
                               The working directory is the one the CLI states in
                               its system prompt ("working directory: X", or pi's
                               <cwd>X</cwd>); a CLI that states none, as kilo,
                               gets the relative path and resolves it itself.
                               Either way the file lands where the CLI really
                               works, so one that ran somewhere other than where
                               it was told writes there, and the test sees it.
                               The path argument takes the name the CLI's own
                               write tool gives it (filePath, file_path, path).
  FX_ASK                       ask instead of doing the task (---QUESTION---).
  FX_429 / FX_401 / FX_500     answer with that HTTP error and a provider-style
                               body, so the test sees what the CLI prints for it.
                               FX_429 says Retry-After: 0; FX_429_BARE says
                               nothing, as a provider that sets no header.
  (none)                       say the work is done.

A request with no tools (a CLI's own side call, such as a session title) gets a
short text, and so does any GET - a model list, or fa's network check
(NETCHECK_URL). Every request is kept, as req-NNN.json in the log directory, for
the test to check what the CLI actually sent.

Usage: model_fixture.py LOG_DIR PORT_FILE   (binds 127.0.0.1 on a free port,
writes the port to PORT_FILE once it listens)
"""
import base64
import json
import os
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOG_DIR, PORT_FILE = sys.argv[1], sys.argv[2]
os.makedirs(LOG_DIR, exist_ok=True)
COUNT = [0]
LOCK = threading.Lock()  # a CLI sends its side calls (a title) alongside the task

ERRORS = {  # FX_429_BARE first: its name holds FX_429
    "FX_429_BARE": (429, {"error": {"message": "Rate limit exceeded: free-models-per-day. Add 10 credits to unlock 1000 free model requests per day",
                                    "code": 429}}),
    "FX_429": (429, {"error": {"message": "Rate limit exceeded: free-models-per-day. Add 10 credits to unlock 1000 free model requests per day",
                               "code": 429}}),
    "FX_401": (401, {"error": {"message": "Invalid API Key", "code": 401}}),
    "FX_500": (500, {"error": {"message": "Internal Server Error", "code": 500}}),
}


def text_of(message):
    content = message.get("content")
    if isinstance(content, list):
        return " ".join(part.get("text", "") for part in content if isinstance(part, dict))
    return content or ""


def write_path_key(tools):
    """The name the CLI's own write tool gives its path argument."""
    for t in tools:
        fn = t.get("function", t)
        if fn.get("name") == "write":
            props = (fn.get("parameters") or {}).get("properties") or {}
            for key in ("filePath", "file_path", "path"):
                if key in props:
                    return key
    return "filePath"


def chunk(delta, finish=None):
    return {"id": "fx", "object": "chat.completion.chunk", "created": int(time.time()),
            "model": "fixture", "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def send_json(self, code, payload, retry_now=False):
        data = json.dumps(payload).encode()
        self.send_response(code)
        if retry_now:  # what is under test is what the CLI says at the end, not its wait
            self.send_header("Retry-After", "0")
            self.send_header("retry-after-ms", "1")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):  # a model list, for a CLI that asks the endpoint for one
        self.send_json(200, {"object": "list", "data": [{"id": "fixture", "object": "model"}]})

    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        try:
            body = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            body = {}
        with LOCK:
            COUNT[0] += 1
            n = COUNT[0]
        with open(os.path.join(LOG_DIR, "req-%03d.json" % n), "w") as f:
            json.dump({"path": self.path, "body": body}, f, indent=1)

        messages = body.get("messages") or []
        tools = body.get("tools") or []
        task = next((text_of(m) for m in reversed(messages) if m.get("role") == "user"), "")
        system = " ".join(text_of(m) for m in messages if m.get("role") == "system")
        tool_result = bool(messages) and messages[-1].get("role") == "tool"

        for marker, (code, payload) in ERRORS.items():
            if marker in task:
                self.send_json(code, payload, retry_now=(marker == "FX_429"))
                return

        if not tools:
            reply = {"content": "Fixture title"}
        elif tool_result:
            reply = {"content": "did the work"}
        elif "FX_ASK" in task:
            reply = {"content": "I cannot do this without a decision.\n---QUESTION---\nShould ids be uuid or int?"}
        elif "FX_WRITE:" in task:
            rel, b64 = re.search(r"FX_WRITE:([^:\s]+):([A-Za-z0-9+/=]+)", task).groups()
            where = (re.search(r"working directory:\s*(\S+)", system, re.I)
                     or re.search(r"<cwd>\s*(\S+?)\s*</cwd>", system))
            path = os.path.join(where.group(1).rstrip(".`'\"") if where else ".", rel)
            args = json.dumps({write_path_key(tools): path, "content": base64.b64decode(b64).decode()})
            reply = {"tool_calls": [{"index": 0, "id": "call_%d" % n, "type": "function",
                                     "function": {"name": "write", "arguments": args}}]}
        else:
            reply = {"content": "did the work"}

        finish = "tool_calls" if "tool_calls" in reply else "stop"
        if not body.get("stream"):
            message = {"role": "assistant", "content": reply.get("content")}
            if "tool_calls" in reply:
                message["tool_calls"] = [{k: v for k, v in c.items() if k != "index"} for c in reply["tool_calls"]]
            self.send_json(200, {"id": "fx", "object": "chat.completion", "created": int(time.time()),
                                 "model": "fixture", "choices": [{"index": 0, "message": message, "finish_reason": finish}],
                                 "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}})
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        for c in (chunk(dict(role="assistant", **reply)), chunk({}, finish)):
            self.wfile.write(b"data: " + json.dumps(c).encode() + b"\n\n")
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()
        self.close_connection = True


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(PORT_FILE + ".tmp", "w") as f:
    f.write(str(server.server_address[1]))
os.replace(PORT_FILE + ".tmp", PORT_FILE)
server.serve_forever()
