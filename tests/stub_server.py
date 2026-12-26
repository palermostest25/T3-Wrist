#!/usr/bin/env python3
"""A stand-in for a T3 Code server, for UI tests only. It never ships in the apps.

It speaks the same HTTP as T3 Code 0.1.18: the MCP sign-in (OAuth metadata, registration, PKCE,
revocation) and the tools the apps call, with made-up threads. Answers arrive after two seconds.

    python3 tests/stub_server.py [port]
"""
import base64
import hashlib
import html
import json
import secrets
import sys
import threading
import time
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlsplit

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8787
ORIGIN = f"http://127.0.0.1:{PORT}"
lock = threading.RLock()
tokens = {"ui-test"}
codes = {}
sent = {}


def stamp(minutes=0):
    return (datetime.now(timezone.utc) - timedelta(minutes=minutes)).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def message(role, text, minutes=0):
    return {"type": role + "_message", "text": text, "updatedAt": stamp(minutes)}


def thread(title, project, provider, model, status, minutes, items, **extra):
    return {
        "title": title, "projectId": project, "providerInstanceId": provider, "model": model, "status": status,
        "runtimeMode": "full-access", "updatedAt": stamp(minutes), "items": items, "questions": {}, "approvals": 0, **extra,
    }


threads = {
    "login": thread("Fix the login redirect", "web", "codex", "gpt-6.1", "completed", 4, [
        message("user", "Signing in sends people back to /login. Can you find out why?", 9),
        message("assistant", "The session cookie was set with `SameSite=Strict`, so it was missing on the way back from the "
                "provider.\n\n**Changed**\n- Cookie is now `Lax`\n- Added a test for the round trip\n\n```ts\ncookie.sameSite = \"lax\";\n```\n\n"
                "All 214 tests pass.", 4),
    ]),
    "deploy": thread("Choose a deploy target", "api", "claudeAgent", "claude-opus-5-6", "waiting", 1, [
        message("user", "Deploy the API", 3),
        message("assistant", "The build is ready. I need to know where it should go.", 1),
    ], questions={"q1": [{
        "id": "target", "header": "Target", "question": "Where should I deploy this build?", "multiSelect": False,
        "options": [{"label": "Staging", "description": "Safe to break"}, {"label": "Production", "description": "Live traffic"}],
    }]}),
    "migrate": thread("Migrate the orders table", "api", "claudeAgent", "claude-opus-5-6", "waiting", 12, [
        message("user", "Run the migration on the dev database", 14),
    ], approvals=1, runtimeMode="approval-required"),
    "search": thread("Speed up search", "web", "codex", "gpt-6.1", "running", 0, [
        message("user", "Search takes three seconds on big workspaces", 6),
        message("assistant", "I’m measuring where the time goes.", 5),
    ]),
    "notes": thread("Draft the release notes", "docs", "claudeAgent", "claude-sonnet-5-5", "completed", 190, [
        message("user", "Write release notes from the last ten commits", 200),
        message("assistant", "Done. They’re in `CHANGELOG.md`, grouped by feature and fix.", 190),
    ]),
}
projects = [{"id": "web", "title": "storefront"}, {"id": "api", "title": "orders-api"}, {"id": "docs", "title": "handbook"}]


class Refusal(Exception):
    def __init__(self, code, text):
        self.body = {"_tag": "OrchestratorMcpError", "code": code, "message": text}


def summary(id, t):
    keys = ("title", "projectId", "providerInstanceId", "model", "status", "runtimeMode", "updatedAt")
    waiting = bool(t["questions"] or t["approvals"])
    return {"threadId": id, **{k: t[k] for k in keys}, "settled": False, "snoozed": False, "pinned": False,
            "waitingForInput": waiting, "readOnly": False, "latestRunId": "run-1"}


def find(args):
    if args.get("threadId") not in threads:
        raise Refusal("thread_not_found", "Thread not found.")
    return threads[args["threadId"]]


def reply_later(id, text):
    def work():
        time.sleep(2)
        with lock:
            t = threads[id]
            t["items"].append(message("assistant", text))
            t.update(status="completed", updatedAt=stamp())
    threads[id].update(status="running", updatedAt=stamp())
    threading.Thread(target=work, daemon=True).start()


def read(args):
    id, t = args["threadId"], find(args)
    items = [{"position": n, "itemId": f"{id}-{n}", "status": "completed", "runId": "run-1", **item} for n, item in enumerate(t["items"])]
    if args.get("view") == "activity":
        items.append({"position": len(items), "itemId": f"{id}-tool", "type": "command_execution", "status": "completed",
                      "title": "pnpm test", "text": "214 passed", "updatedAt": stamp()})
    detail = {k: v for k, v in summary(id, t).items() if k not in ("waitingForInput", "settled", "snoozed", "pinned", "latestRunId")}
    detail.update(branch="main", activeRunId="run-1" if t["status"] in ("running", "waiting") else None,
                  pendingRequestCount=len(t["questions"]) + t["approvals"], pendingQuestionRequestIds=list(t["questions"]))
    return {"thread": detail, "items": items, "hasMore": False, "earlierPosition": None}


def send(args):
    t = find(args)
    key = args["clientRequestId"]
    if key not in sent:
        t["items"].append(message("user", args["message"]))
        reply_later(args["threadId"], f"On it. You said “{args['message']}”.")
        sent[key] = {"threadId": args["threadId"], "messageId": key, "runId": "run-2", "status": "running", "delivery": "started"}
    return sent[key]


def launch(args):
    key = args["clientRequestId"]
    if key not in sent:
        id = "new-" + secrets.token_hex(4)
        model = args.get("modelSelection") or {"instanceId": "codex", "model": "gpt-6.1"}
        threads[id] = thread(args["title"], args["projectId"], model["instanceId"], model["model"], "running", 0,
                             [message("user", args["message"])])
        reply_later(id, "The new thread works.")
        sent[key] = {"threadId": id, "projectId": args["projectId"], "runId": "run-1", "status": "running"}
    return sent[key]


def interrupt(args):
    find(args)["status"] = "interrupted"
    return {"threadId": args["threadId"], "status": "interrupt_requested"}


def pending(args):
    t = find(args)
    if args["requestId"] not in t["questions"]:
        raise Refusal("request_not_pending", "This request is no longer pending.")
    if args["action"] == "read":
        return {"requestId": args["requestId"], "questions": t["questions"][args["requestId"]]}
    t["questions"].pop(args["requestId"])
    reply_later(args["threadId"], f"Deploying to {', '.join(map(str, args['answers'].values()))}.")
    return {"requestId": args["requestId"], "status": "answered"}


TOOLS = {
    "orchestrator_capabilities": lambda a: {"runtimeMode": "full-access", "providers": [
        {"providerInstanceId": "codex", "driverKind": "codex", "displayName": "Codex", "models": [{"id": "gpt-6.1", "label": "GPT-6.1"}]},
        {"providerInstanceId": "claudeAgent", "driverKind": "claudeAgent", "displayName": "Claude", "models": [
            {"id": "claude-opus-5-6", "label": "Opus 5.6"}, {"id": "claude-sonnet-5-5", "label": "Sonnet 5.5"}]},
    ]},
    "t3_environment_links": lambda a: {"environmentId": "stub", "links": []},
    "t3_project_list": lambda a: {"projects": projects, "nextCursor": None},
    "t3_thread_list": lambda a: {"threads": sorted((summary(i, t) for i, t in threads.items()), key=lambda t: t["updatedAt"], reverse=True),
                                 "nextCursor": None, "total": len(threads)},
    "t3_thread_read": read, "t3_thread_send": send, "t3_thread_launch": launch, "t3_thread_interrupt": interrupt, "t3_pending_request": pending,
}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, status, body=None, headers=None, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode() if body is not None else b""
        self.send_response(status)
        for name, value in {"Content-Type": kind, "Content-Length": str(len(data)), **(headers or {})}.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/.well-known/t3/environment":
            return self.reply(200, {"environmentId": "stub", "label": "Studio", "serverVersion": "0.1.18", "capabilities": {"mcpHostedApproval": True}})
        if url.path == "/.well-known/oauth-protected-resource/mcp":
            return self.reply(200, {"resource": ORIGIN + "/mcp", "authorization_servers": [ORIGIN]})
        if url.path == "/.well-known/oauth-authorization-server":
            return self.reply(200, {
                "issuer": ORIGIN, "authorization_endpoint": ORIGIN + "/oauth/mcp/authorize", "token_endpoint": ORIGIN + "/oauth/mcp/token",
                "registration_endpoint": ORIGIN + "/oauth/mcp/register", "revocation_endpoint": ORIGIN + "/oauth/mcp/revoke",
                "code_challenge_methods_supported": ["S256"]})
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/oauth/mcp/authorize":
            page = "<meta name=viewport content='width=device-width'><h1>Approve access</h1>" \
                   f"<a href='/approve?{html.escape(url.query)}' role=button style='font-size:24px'>Approve</a>"
            return self.reply(200, page.encode(), kind="text/html")
        if url.path == "/approve":
            code = secrets.token_urlsafe()
            codes[code] = query
            answer = urlencode({"code": code, "state": query["state"], "iss": ORIGIN})
            return self.reply(302, headers={"Location": f"{query['redirect_uri']}?{answer}"})
        self.reply(404, {})

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        path = urlsplit(self.path).path
        if path == "/oauth/mcp/register":
            return self.reply(201, {"client_id": "client"})
        form = {k: v[0] for k, v in parse_qs(body).items()}
        if path == "/oauth/mcp/token":
            grant = codes.pop(form.get("code"), None)
            challenge = base64.urlsafe_b64encode(hashlib.sha256(form.get("code_verifier", "").encode()).digest()).rstrip(b"=").decode()
            if not grant or grant["code_challenge"] != challenge or grant["redirect_uri"] != form.get("redirect_uri"):
                return self.reply(400, {"error": "invalid_grant", "error_description": "The code is not valid."})
            token = secrets.token_urlsafe()
            tokens.add(token)
            return self.reply(200, {"access_token": token, "token_type": "Bearer", "expires_in": 2592000,
                                    "scope": "orchestration:read orchestration:operate"})
        if path == "/oauth/mcp/revoke":
            tokens.discard(form.get("token"))
            return self.reply(200, {})
        if path == "/mcp":
            return self.mcp(json.loads(body))
        self.reply(404, {})

    def mcp(self, call):
        if self.headers.get("Authorization", "").removeprefix("Bearer ") not in tokens:
            return self.reply(401, {"error": "invalid_token"})
        method, params = call["method"], call.get("params", {})
        if method == "tools/list":
            result = {"tools": [{"name": name} for name in TOOLS]}
        elif method == "events/poll":
            result = {"events": [], "cursor": "0", "truncated": False, "nextPollMs": 30000}
        elif method == "tools/call" and params["name"] in TOOLS:
            try:
                with lock:
                    value = TOOLS[params["name"]](params["arguments"])
                    text = json.dumps(value)
                result = {"content": [{"type": "text", "text": text}], "structuredContent": json.loads(text)}
            except Refusal as refusal:
                result = {"content": [{"type": "text", "text": json.dumps(refusal.body)}], "isError": True}
        else:
            return self.reply(200, {"jsonrpc": "2.0", "id": call["id"], "error": {"code": -32601, "message": "Method not found"}})
        self.reply(200, {"jsonrpc": "2.0", "id": call["id"], "result": result})


print(f"Stub T3 Code server on {ORIGIN}", flush=True)
ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
