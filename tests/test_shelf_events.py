"""Shelf rules, history points/cleanup, events with injectable clock, refresh/wait, SSE, activity undo."""

from __future__ import annotations

import asyncio
import json
import threading
import time
from pathlib import Path

from fastapi.testclient import TestClient

from juice_server.db import Actor

from .conftest import Clock, bearer, make_app, make_key, post_report, register


def _prov(pid: str = "claude", kind: str = "claude", name: str = "Claude Code"):
    return {"id": pid, "kind": kind, "name": name, "colors": ["#D97757"], "garnish": "citrusWheel"}


def _win(wid: str, title: str, used: float, resets_at: str | None = None, mins: int | None = None):
    return {"id": wid, "title": title, "used_percent": used, "resets_at": resets_at, "window_minutes": mins}


def test_cup_choices_fresh_reset_limit_reached_stale_missing(client: TestClient, clock: Clock) -> None:
    u = register(client)
    tok = u["token"]
    rk = make_key(client, tok, "mac", "reporter")["token"]

    res = post_report(client, rk, "Studio Mac", [
        {
            "provider": _prov("claude", "claude", "Claude Code"),
            "reading": {
                "windows": [
                    _win("five_hour", "5 hours", 30.0, clock.iso(7200), 300),   # 70% left
                    _win("seven_day", "Week", 85.0, clock.iso(86400 * 3), 10080),  # 15% left (tightest)
                ],
                "installed": True,
                "fetched_at": clock.iso(600),  # future -> clamped to now
            },
        },
        {
            "provider": _prov("codex", "codex", "Codex"),
            "reading": {
                "windows": [
                    _win("short", "5 hours", 80.0, clock.iso(-60), 300),  # reset in past -> 100% left
                    _win("week", "Week", 40.0, clock.iso(86400 * 2), 10080),  # 60% left
                ],
                "installed": True,
                "limit_reached": True,
            },
        },
        {
            "provider": _prov("opencode", "opencode", "OpenCode"),
            "reading": {"windows": [], "installed": False},
        },
        {
            "provider": _prov("agy", "antigravity", "Antigravity"),
            "reading": {"windows": [], "installed": True, "error": "agy usage: not signed in"},
        },
    ])
    cid = res["computer_id"]
    shelf = client.get("/api/v1/shelf", headers=bearer(tok)).json()
    by_id = {g["id"]: g for g in shelf["computers"][0]["glasses"]}

    # Future fetched_at clamped to now
    claude = by_id[f"{cid}:claude"]
    assert claude["fetched_at"] == clock.iso(0)
    assert claude["cup"] == "tightest"
    assert claude["percent_left"] == 15.0
    assert claude["cup_window"] == "seven_day"
    assert claude["state"] == "low"

    # Switch cup to short
    g_short = client.patch(f"/api/v1/glasses/{cid}:claude", json={"cup": "short"}, headers=bearer(tok)).json()
    assert g_short["percent_left"] == 70.0
    assert g_short["cup_window"] == "five_hour"
    assert g_short["state"] == "ok"

    # Switch cup to week
    g_week = client.patch(f"/api/v1/glasses/{cid}:claude", json={"cup": "week"}, headers=bearer(tok)).json()
    assert g_week["percent_left"] == 15.0
    assert g_week["cup_window"] == "seven_day"

    # Past reset = fresh 100% left; limit_reached with tightest forces 0%
    codex = by_id[f"{cid}:codex"]
    assert codex["windows"][0]["percent_left"] == 100.0
    assert codex["windows"][0]["used_percent"] == 0.0
    assert codex["percent_left"] == 0.0
    assert codex["state"] == "empty"
    # With week cup, limit_reached doesn't force 0
    codex_week = client.patch(f"/api/v1/glasses/{cid}:codex", json={"cup": "week"}, headers=bearer(tok)).json()
    assert codex_week["percent_left"] == 60.0

    # Missing and error
    assert by_id[f"{cid}:opencode"]["state"] == "missing"
    assert by_id[f"{cid}:agy"]["state"] == "error"
    assert by_id[f"{cid}:agy"]["error"] == "agy usage: not signed in"

    # Report error with no windows on Claude keeps old windows -> stale
    post_report(client, rk, "Studio Mac", [{
        "provider": _prov("claude", "claude", "Claude Code"),
        "reading": {"windows": [], "installed": True, "error": "timeout"},
    }])
    cl_stale = client.get(f"/api/v1/glasses/{cid}:claude", headers=bearer(tok)).json()
    assert cl_stale["state"] == "stale"
    assert cl_stale["error"] == "timeout"
    assert len(cl_stale["windows"]) == 2
    # Missing providers (codex, opencode, agy) are NOT deleted
    shelf2 = client.get("/api/v1/shelf", headers=bearer(tok)).json()
    assert len(shelf2["computers"][0]["glasses"]) == 4


def test_history_sampling_and_cleanup(app, client: TestClient, clock: Clock) -> None:
    u = register(client)
    tok = u["token"]
    rk = make_key(client, tok, "box", "reporter")["token"]
    cid = post_report(client, rk, "Box", [{
        "provider": _prov(),
        "reading": {"windows": [_win("short", "5 hours", 50.0, None, 300)], "fetched_at": clock.iso()},
    }])["computer_id"]
    gid = f"{cid}:claude"

    # Delta < 1 and gap < 15 min -> NOT recorded
    clock.advance(300)
    post_report(client, rk, "Box", [{
        "provider": _prov(),
        "reading": {"windows": [_win("short", "5 hours", 50.5, None, 300)], "fetched_at": clock.iso()},
    }])
    # Delta >= 1 -> recorded
    clock.advance(60)
    post_report(client, rk, "Box", [{
        "provider": _prov(),
        "reading": {"windows": [_win("short", "5 hours", 52.0, None, 300)], "fetched_at": clock.iso()},
    }])
    # Same value after 16 min -> recorded
    clock.advance(960)
    post_report(client, rk, "Box", [{
        "provider": _prov(),
        "reading": {"windows": [_win("short", "5 hours", 52.0, None, 300)], "fetched_at": clock.iso()},
    }])

    hist = client.get(f"/api/v1/glasses/{gid}/history?hours=24", headers=bearer(tok)).json()
    pts = hist["windows"][0]["points"]
    assert len(pts) == 3
    assert [p["percent_left"] for p in pts] == [50.0, 48.0, 48.0]

    # Soft delete a second computer and advance 31 days -> cleanup trims history and purges deleted computer
    cid2 = post_report(client, rk, "OldPC", [{
        "provider": _prov(),
        "reading": {"windows": [_win("short", "5 hours", 10.0, None, 300)], "fetched_at": clock.iso()},
    }])["computer_id"]
    assert client.delete(f"/api/v1/computers/{cid2}", headers=bearer(tok)).status_code == 200
    clock.advance(31 * 86400)
    cleaned = app.state.svc.cleanup_once()
    assert cleaned["history"] >= 3
    assert cleaned["computers"] == 1
    assert app.state.db.one("SELECT id FROM computers WHERE id=?", (cid2,)) is None


def test_events_no_duplicates_watcher_and_tz(tmp_path: Path, clock: Clock) -> None:
    app = make_app(tmp_path, clock, tz="Asia/Kolkata")
    with TestClient(app) as c:
        u = register(c)
        tok = u["token"]
        rk = make_key(c, tok, "mac", "reporter")["token"]
        svc = app.state.svc

        # 1. Start ok (50% left)
        cid = post_report(c, rk, "Studio", [{
            "provider": _prov(),
            "reading": {"windows": [_win("short", "5 hours", 50.0, clock.iso(3600), 300)], "fetched_at": clock.iso()},
        }])["computer_id"]
        gid = f"{cid}:claude"
        assert c.get("/api/v1/feed", headers=bearer(tok)).json()["events"] == []

        # 2. Drop below 20% -> low (once)
        clock.advance(60)
        post_report(c, rk, "Studio", [{
            "provider": _prov(),
            "reading": {"windows": [_win("short", "5 hours", 85.0, clock.iso(3600), 300)], "fetched_at": clock.iso()},
        }])
        # Still low -> NO duplicate
        clock.advance(60)
        post_report(c, rk, "Studio", [{
            "provider": _prov(),
            "reading": {"windows": [_win("short", "5 hours", 88.0, clock.iso(3600), 300)], "fetched_at": clock.iso()},
        }])
        feed = c.get("/api/v1/feed", headers=bearer(tok)).json()
        assert [e["type"] for e in feed["events"]] == ["low"]
        assert "refills at" in feed["events"][0]["body"]

        # 3. Drop to 0% -> empty (with resets_at > 24h -> "in N days")
        clock.advance(60)
        post_report(c, rk, "Studio", [{
            "provider": _prov(),
            "reading": {"windows": [_win("short", "5 hours", 100.0, clock.iso(2 * 86400 + 600), 300)], "fetched_at": clock.iso()},
        }])
        feed = c.get("/api/v1/feed", headers=bearer(tok)).json()
        assert [e["type"] for e in feed["events"]] == ["low", "empty"]
        assert "in 2 days" in feed["events"][1]["body"]

        # 4. Advance past reset time -> watcher emits refilled WITHOUT a new report, AND computer_offline
        clock.advance(2 * 86400 + 700)
        svc.watch_once()
        feed = c.get("/api/v1/feed", headers=bearer(tok)).json()
        types = [e["type"] for e in feed["events"]]
        assert "computer_offline" in types
        assert "refilled" in types

        # Running watcher again emits no duplicates
        assert svc.watch_once() == 0

        # 5. Computer comes back with an error -> computer_online (no error event yet until >30 min)
        post_report(c, rk, "Studio", [{
            "provider": _prov(),
            "reading": {"windows": [], "installed": True, "error": "HTTP 503"},
        }])
        types = [e["type"] for e in c.get("/api/v1/feed", headers=bearer(tok)).json()["events"]]
        assert types[-1] == "computer_online"
        assert "error" not in types

        # 6. >30 min failing -> watcher emits error
        clock.advance(1801)
        svc.watch_once()
        types = [e["type"] for e in c.get("/api/v1/feed", headers=bearer(tok)).json()["events"]]
        assert "error" in types

        # 7. Report succeeds -> recovered
        post_report(c, rk, "Studio", [{
            "provider": _prov(),
            "reading": {"windows": [_win("short", "5 hours", 25.0, clock.iso(3600), 300)], "fetched_at": clock.iso()},
        }])
        feed_final = c.get("/api/v1/feed", headers=bearer(tok)).json()
        assert feed_final["events"][-1]["type"] == "recovered"

        # 8. Cursor filtering
        cursor_mid = feed_final["events"][1]["id"]
        since_res = c.get(f"/api/v1/feed?since={cursor_mid}&limit=50", headers=bearer(tok)).json()
        assert all(e["id"] > cursor_mid for e in since_res["events"])
        assert since_res["cursor"] == feed_final["cursor"]
        assert gid.endswith(":claude")


def test_refresh_wait_and_activity_undo(client: TestClient, clock: Clock) -> None:
    u = register(client)
    tok = u["token"]
    rk = make_key(client, tok, "pc", "reporter")["token"]
    cid = post_report(client, rk, "MyPC", [{
        "provider": _prov(),
        "reading": {"windows": [_win("short", "5 hours", 40.0, None, 300)]},
    }])["computer_id"]
    gid = f"{cid}:claude"

    # Wait with no refresh returns false quickly
    r = client.get("/api/v1/reporter/wait?computer=MyPC&timeout=0", headers=bearer(rk))
    assert r.status_code == 200
    assert r.json() == {"read_now": False}

    # Refresh sets read_now true immediately
    clock.advance(5)
    asked = client.post("/api/v1/refresh", json={"computer_id": cid}, headers={**bearer(tok), "X-Juice-Client": "android"}).json()
    assert asked == {"asked": [cid]}
    assert client.get("/api/v1/reporter/wait?computer=MyPC&timeout=0", headers=bearer(rk)).json() == {"read_now": True}

    # Wait wakes up when refresh arrives during long-poll
    clock.advance(5)
    post_report(client, rk, "MyPC", [{"provider": _prov(), "reading": {"windows": [_win("short", "5 hours", 40.0, None, 300)]}}])
    result: dict[str, bool] = {}

    def poll() -> None:
        resp = client.get("/api/v1/reporter/wait?computer=MyPC&timeout=5", headers=bearer(rk))
        result.update(resp.json())

    t = threading.Thread(target=poll)
    t.start()
    time.sleep(0.25)
    clock.advance(2)
    client.post("/api/v1/refresh", json={}, headers=bearer(tok))
    t.join(timeout=3.0)
    assert result.get("read_now") is True

    # Activity + undo: glass prefs, computer rename, settings, computer delete
    client.patch(f"/api/v1/glasses/{gid}", json={"custom_name": "Work Claude", "hidden": True}, headers={**bearer(tok), "X-Juice-Client": "web"})
    client.patch(f"/api/v1/computers/{cid}", json={"name": "Desk PC"}, headers=bearer(tok))
    client.patch("/api/v1/settings", json={"empty_text": "Juice khatam", "low_percent": 30}, headers=bearer(tok))
    client.delete(f"/api/v1/computers/{cid}", headers=bearer(tok))

    acts = client.get("/api/v1/activity?limit=20", headers=bearer(tok)).json()
    assert any(a["via"] == "android" and a["action"] == "refresh" for a in acts)
    # Undo in reverse order: delete, settings, rename, glass
    for action in ("computer.delete", "settings.update", "computer.rename", "glass.update"):
        entry = next(a for a in acts if a["action"] == action and a["undoable"])
        assert client.post(f"/api/v1/activity/{entry['id']}/undo", headers=bearer(tok)).status_code == 200

    shelf = client.get("/api/v1/shelf", headers=bearer(tok)).json()
    assert len(shelf["computers"]) == 1
    assert shelf["computers"][0]["name"] == "MyPC"
    assert shelf["computers"][0]["glasses"][0]["custom_name"] is None
    assert shelf["computers"][0]["glasses"][0]["hidden"] is False
    assert shelf["settings"]["empty_text"] == "Juice is over"
    assert shelf["settings"]["low_percent"] == 20.0


def test_sse_stream_delivers_shelf_and_feed_per_user(tmp_path: Path, clock: Clock) -> None:
    app = make_app(tmp_path, clock, registration="open")

    async def run() -> None:
        bus = app.state.bus
        bus.bind(asyncio.get_running_loop())
        q = bus.subscribe()
        try:
            app.state.svc._publish_shelf(1, 3)
            app.state.svc._emit_event(
                user_id=1, event_type="empty", at=clock(), glass_id="3:claude",
                computer_id=3, title="Empty", body="5 hours", percent_left=0.0, resets_at=None,
            )
            await asyncio.sleep(0.05)
            msgs = []
            while not q.empty():
                msgs.append(q.get_nowait())
            assert [m["event"] for m in msgs] == ["shelf", "feed"]
            assert msgs[0]["data"] == {"computer_id": 3}
            assert msgs[1]["data"]["type"] == "empty"
        finally:
            bus.unsubscribe(q)

    with TestClient(app) as c:
        register(c)
        asyncio.run(run())
        # Verify SSE HTTP endpoint returns event-stream and comment ping when idle
        tok = c.post("/api/v1/auth/login", json={"email": "maya@example.com", "password": "strong-pass-1"}).json()["token"]
        with c.stream("GET", "/api/v1/events/stream", headers=bearer(tok)) as r:
            assert r.status_code == 200
            assert "text/event-stream" in r.headers["content-type"]
            chunk = next(r.iter_lines())
            assert chunk.startswith(": ping") or chunk.startswith("event:")
