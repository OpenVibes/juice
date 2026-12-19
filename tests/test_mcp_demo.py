"""MCP streamable HTTP tools (read vs full, NOT DONE/FAILED text) and demo seeding/ticker."""

from __future__ import annotations

import json
from pathlib import Path

from fastapi.testclient import TestClient

from juice_server.demo import EMAIL, PASSWORD, DemoTicker, seed_demo

from .conftest import Clock, bearer, make_app, make_key, post_report, register


def _mcp_rpc(client: TestClient, token: str, method: str, params: dict | None = None, req_id: int = 1) -> dict:
    body = {"jsonrpc": "2.0", "id": req_id, "method": method}
    if params is not None:
        body["params"] = params
    r = client.post(
        "/mcp",
        json=body,
        headers={
            **bearer(token),
            "Accept": "application/json, text/event-stream",
            "Content-Type": "application/json",
        },
    )
    assert r.status_code == 200, r.text
    ctype = r.headers.get("content-type", "")
    if "text/event-stream" in ctype:
        for line in r.text.splitlines():
            if line.startswith("data:"):
                return json.loads(line[5:].strip())
        raise AssertionError(f"No data line in SSE reply: {r.text!r}")
    return r.json()


def test_mcp_auth_read_full_and_errors(client: TestClient, clock: Clock) -> None:
    u = register(client)
    tok = u["token"]
    k_read = make_key(client, tok, "ai-read", "read")["token"]
    k_full = make_key(client, tok, "ai-full", "full")["token"]
    k_rep = make_key(client, tok, "rep", "reporter")["token"]

    assert client.post("/mcp", json={}).status_code == 401
    assert client.post("/mcp", json={}, headers=bearer(tok)).status_code == 401  # session jus_ rejected
    assert client.post("/mcp", json={}, headers=bearer(k_rep)).status_code == 403

    cid = post_report(client, k_rep, "Studio Mac", [
        {
            "provider": {"id": "claude", "kind": "claude", "name": "Claude Code", "colors": ["#D97757"], "garnish": "citrusWheel"},
            "reading": {
                "windows": [
                    {"id": "five_hour", "title": "5 hours", "used_percent": 42.0, "resets_at": clock.iso(3600), "window_minutes": 300},
                ],
                "account": "maya@example.com", "plan": "Max", "source": "Anthropic usage API",
            },
        },
        {
            "provider": {"id": "codex", "kind": "codex", "name": "Codex", "colors": ["#10A37F"], "garnish": "mint"},
            "reading": {
                "windows": [
                    {"id": "short", "title": "5 hours", "used_percent": 15.0, "resets_at": clock.iso(7200), "window_minutes": 300},
                ],
                "account": "maya@example.com", "plan": "Pro", "source": "codex app-server",
            },
        },
    ])["computer_id"]

    # List tools: read hides refresh, full shows refresh
    read_tools = {t["name"] for t in _mcp_rpc(client, k_read, "tools/list")["result"]["tools"]}
    full_tools = {t["name"] for t in _mcp_rpc(client, k_full, "tools/list")["result"]["tools"]}
    assert read_tools == {"juice_left", "glass", "which_has_juice", "history"}
    assert full_tools == {"juice_left", "glass", "which_has_juice", "history", "refresh"}

    # Read tools
    jl = _mcp_rpc(client, k_read, "tools/call", {"name": "juice_left", "arguments": {}})["result"]
    text = jl["content"][0]["text"]
    assert "Studio Mac" in text and "58%" in text and "85%" in text

    gl = _mcp_rpc(client, k_read, "tools/call", {"name": "glass", "arguments": {"name_or_id": "claude", "computer": "Studio"}})["result"]
    assert "Claude Code" in gl["content"][0]["text"] and "5 hours" in gl["content"][0]["text"]

    wh = _mcp_rpc(client, k_read, "tools/call", {"name": "which_has_juice", "arguments": {}})["result"]["content"][0]["text"]
    lines = wh.splitlines()
    assert "Codex" in lines[0] and "Claude Code" in lines[1]

    hs = _mcp_rpc(client, k_read, "tools/call", {"name": "history", "arguments": {"name_or_id": f"{cid}:claude", "hours": 24}})["result"]
    assert "58%" in hs["content"][0]["text"]

    # Read key calling refresh -> NOT DONE:
    refused = _mcp_rpc(client, k_read, "tools/call", {"name": "refresh", "arguments": {}})["result"]
    assert refused.get("isError") is True
    assert refused["content"][0]["text"].startswith("NOT DONE:")

    # Unknown glass -> NOT DONE:
    missing = _mcp_rpc(client, k_read, "tools/call", {"name": "glass", "arguments": {"name_or_id": "does-not-exist"}})["result"]
    assert missing.get("isError") is True
    assert missing["content"][0]["text"].startswith("NOT DONE:")

    # Unexpected exception -> FAILED:
    orig = client.app.state.svc.shelf
    def boom(_uid):
        raise RuntimeError("disk exploded")
    client.app.state.svc.shelf = boom
    try:
        broken = _mcp_rpc(client, k_read, "tools/call", {"name": "juice_left", "arguments": {}})["result"]
        assert broken.get("isError") is True
        assert broken["content"][0]["text"].startswith("FAILED:")
    finally:
        client.app.state.svc.shelf = orig

    # Simulate immediate report so full refresh test doesn't wait 20s
    # Call refresh on non-existent computer -> NOT DONE:
    bad_comp = _mcp_rpc(client, k_full, "tools/call", {"name": "refresh", "arguments": {"computer": "ghost"}})["result"]
    assert bad_comp.get("isError") is True
    assert bad_comp["content"][0]["text"].startswith("NOT DONE:")

    # Test Tools.refresh directly when no computers exist? Or with activity check via request_refresh:
    app = client.app
    # Advance report time immediately in background thread so MCP refresh returns fast
    import threading, time
    def respond() -> None:
        time.sleep(0.2)
        app.state.db.x("UPDATE computers SET last_report=? WHERE id=?", (clock() + 10, cid))
    t = threading.Thread(target=respond)
    t.start()
    ok_ref = _mcp_rpc(client, k_full, "tools/call", {"name": "refresh", "arguments": {"computer": "Studio Mac"}})["result"]
    t.join(timeout=2)
    assert "Studio Mac" in ok_ref["content"][0]["text"]
    acts = client.get("/api/v1/activity", headers=bearer(tok)).json()
    assert any(a["via"] == "mcp" and a["action"] == "refresh" for a in acts)


def test_demo_seed_and_ticker(tmp_path: Path, clock: Clock) -> None:
    app = make_app(tmp_path, clock, demo=True, demo_tick=False)
    with TestClient(app) as c:
        login = c.post("/api/v1/auth/login", json={"email": EMAIL, "password": PASSWORD})
        assert login.status_code == 200
        tok = login.json()["token"]
        shelf = c.get("/api/v1/shelf", headers=bearer(tok)).json()
        names = [comp["name"] for comp in shelf["computers"]]
        assert names == ["Home Server", "Studio Mac"]

        by_comp = {comp["name"]: {g["provider_id"]: g for g in comp["glasses"]} for comp in shelf["computers"]}
        assert by_comp["Studio Mac"]["claude"]["percent_left"] == 58.0
        assert by_comp["Studio Mac"]["codex"]["percent_left"] == 27.0
        assert by_comp["Studio Mac"]["gemini"]["state"] == "empty"
        assert by_comp["Studio Mac"]["antigravity"]["state"] == "error"
        assert "not signed in" in by_comp["Studio Mac"]["antigravity"]["error"]
        assert by_comp["Studio Mac"]["local-llm"]["percent_left"] == 91.0

        assert by_comp["Home Server"]["claude"]["percent_left"] == 74.0
        assert by_comp["Home Server"]["codex"]["state"] == "low"
        assert by_comp["Home Server"]["antigravity"]["percent_left"] == 63.0
        assert by_comp["Home Server"]["opencode"]["state"] == "missing"

        # 3 days of history
        gid = by_comp["Studio Mac"]["claude"]["id"]
        hist = c.get(f"/api/v1/glasses/{gid}/history?hours=72", headers=bearer(tok)).json()
        assert len(hist["windows"][0]["points"]) >= 100

        # Dozen past events
        feed = c.get("/api/v1/feed?limit=50", headers=bearer(tok)).json()
        assert len(feed["events"]) == 12

        # Ticker runs cleanly
        uid = login.json()["user"]["id"]
        ticker = DemoTicker(app.state.svc, uid)
        for _ in range(5):
            ticker.tick()
