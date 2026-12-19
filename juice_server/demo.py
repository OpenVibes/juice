"""`juice demo`: a throwaway server with two computers, nine glasses, 3 days of saw-tooth history,
a dozen past events, and a ticker that drains and refills glasses every 20 seconds."""

from __future__ import annotations

import logging
import os
import random
import tempfile
import threading
import time
from typing import Any

from .auth import Auth
from .config import Config
from .db import Actor, iso, jdump, jload, parse_iso
from .rules import compute_windows, event_copy, format_refill, pick_cup
from .service import JuiceService

log = logging.getLogger("juice.demo")

EMAIL = "demo@example.com"
PASSWORD = "demo-password-1"


def seed_demo(auth: Auth, svc: JuiceService) -> int:
    """Seed the demo account, computers, glasses, 3 days of history and 12 events. Returns user_id."""
    if auth.has_owner():
        u = auth.find_user(EMAIL)
        return u["id"] if u else 1

    now = svc.now()
    user = auth.register(EMAIL, PASSWORD, "Maya")
    uid = user["id"]
    _, key_mac = auth.issue(uid, "key", "mac", "reporter")
    _, key_srv = auth.issue(uid, "key", "server", "reporter")

    def r_iso(delta_s: float) -> str:
        return iso(now + delta_s) or ""

    mac_payload = {
        "computer": {"name": "Studio Mac", "os": "macos", "client": "Juice.app 0.2.0"},
        "readings": [
            {
                "provider": {"id": "claude", "kind": "claude", "name": "Claude Code",
                             "colors": ["#D97757"], "garnish": "citrusWheel"},
                "reading": {
                    "windows": [
                        {"id": "five_hour", "title": "5 hours", "used_percent": 42.0,
                         "resets_at": r_iso(2 * 3600 + 13 * 60), "window_minutes": 300},
                        {"id": "seven_day", "title": "Week", "used_percent": 29.0,
                         "resets_at": r_iso(4 * 86400 + 5 * 3600), "window_minutes": 10080},
                    ],
                    "account": "maya@example.com", "plan": "Max",
                    "source": "Anthropic usage API", "fetched_at": r_iso(-120),
                    "error": None, "installed": True, "limit_reached": False, "from_last_session": False,
                },
            },
            {
                "provider": {"id": "codex", "kind": "codex", "name": "Codex",
                             "colors": ["#10A37F"], "garnish": "mint"},
                "reading": {
                    "windows": [
                        {"id": "short", "title": "5 hours", "used_percent": 73.0,
                         "resets_at": r_iso(1 * 3600 + 42 * 60), "window_minutes": 300},
                        {"id": "week", "title": "Week", "used_percent": 36.0,
                         "resets_at": r_iso(3 * 86400 + 8 * 3600), "window_minutes": 10080},
                    ],
                    "account": "maya@example.com", "plan": "Pro",
                    "source": "codex app-server", "fetched_at": r_iso(-95),
                    "error": None, "installed": True, "limit_reached": False, "from_last_session": False,
                },
            },
            {
                "provider": {"id": "gemini", "kind": "gemini", "name": "Gemini CLI",
                             "colors": ["#7B5CF0", "#4F8DF7"], "garnish": "berries"},
                "reading": {
                    "windows": [
                        {"id": "gemini:gemini-2.5-pro", "title": "Pro", "used_percent": 100.0,
                         "resets_at": r_iso(52 * 60), "window_minutes": 300},
                        {"id": "gemini:gemini-2.5-flash", "title": "Flash", "used_percent": 54.0,
                         "resets_at": r_iso(3 * 3600 + 10 * 60), "window_minutes": 300},
                    ],
                    "account": "maya@example.com", "plan": "Code Assist",
                    "source": "Gemini quota API", "fetched_at": r_iso(-60),
                    "error": None, "installed": True, "limit_reached": True, "from_last_session": False,
                },
            },
            {
                "provider": {"id": "antigravity", "kind": "antigravity", "name": "Antigravity",
                             "colors": ["#3D4FD1", "#3FA9F5"], "garnish": "starFruit"},
                "reading": {
                    "windows": [],
                    "account": "maya@example.com", "plan": None,
                    "source": "agy usage", "fetched_at": r_iso(-150),
                    "error": "agy usage: not signed in", "installed": True,
                    "limit_reached": False, "from_last_session": False,
                },
            },
            {
                "provider": {"id": "local-llm", "kind": "custom", "name": "Local LLM",
                             "colors": ["#F2B84B"], "garnish": "cherry"},
                "reading": {
                    "windows": [
                        {"id": "usage", "title": "Usage", "used_percent": 9.0,
                         "resets_at": r_iso(6 * 3600), "window_minutes": 360},
                    ],
                    "account": None, "plan": "Self-hosted",
                    "source": "command", "fetched_at": r_iso(-45),
                    "error": None, "installed": True, "limit_reached": False, "from_last_session": False,
                },
            },
        ],
    }

    srv_payload = {
        "computer": {"name": "Home Server", "os": "linux", "client": "juice-reporter 0.2.0"},
        "readings": [
            {
                "provider": {"id": "claude", "kind": "claude", "name": "Claude Code",
                             "colors": ["#D97757"], "garnish": "citrusWheel"},
                "reading": {
                    "windows": [
                        {"id": "five_hour", "title": "5 hours", "used_percent": 26.0,
                         "resets_at": r_iso(3 * 3600 + 25 * 60), "window_minutes": 300},
                        {"id": "seven_day", "title": "Week", "used_percent": 21.0,
                         "resets_at": r_iso(5 * 86400), "window_minutes": 10080},
                    ],
                    "account": "sam@example.com", "plan": "Team",
                    "source": "Anthropic usage API", "fetched_at": r_iso(-80),
                    "error": None, "installed": True, "limit_reached": False, "from_last_session": False,
                },
            },
            {
                "provider": {"id": "codex", "kind": "codex", "name": "Codex",
                             "colors": ["#10A37F"], "garnish": "mint"},
                "reading": {
                    "windows": [
                        {"id": "short", "title": "5 hours", "used_percent": 88.0,
                         "resets_at": r_iso(41 * 60), "window_minutes": 300},
                        {"id": "week", "title": "Week", "used_percent": 55.0,
                         "resets_at": r_iso(2 * 86400 + 11 * 3600), "window_minutes": 10080},
                    ],
                    "account": "sam@example.com", "plan": "Plus",
                    "source": "codex app-server", "fetched_at": r_iso(-70),
                    "error": None, "installed": True, "limit_reached": False, "from_last_session": False,
                },
            },
            {
                "provider": {"id": "antigravity", "kind": "antigravity", "name": "Antigravity",
                             "colors": ["#3D4FD1", "#3FA9F5"], "garnish": "starFruit"},
                "reading": {
                    "windows": [
                        {"id": "agy-0-0", "title": "Gemini · 5 hours", "used_percent": 37.0,
                         "resets_at": r_iso(2 * 3600 + 50 * 60), "window_minutes": 300},
                        {"id": "agy-0-1", "title": "Claude & GPT · Week", "used_percent": 22.0,
                         "resets_at": r_iso(4 * 86400), "window_minutes": 10080},
                    ],
                    "account": "sam@example.com", "plan": None,
                    "source": "agy usage", "fetched_at": r_iso(-110),
                    "error": None, "installed": True, "limit_reached": False, "from_last_session": False,
                },
            },
            {
                "provider": {"id": "opencode", "kind": "opencode", "name": "OpenCode",
                             "colors": ["#9AA3AE"], "garnish": "cherry"},
                "reading": {
                    "windows": [],
                    "account": None, "plan": None,
                    "source": "", "fetched_at": r_iso(-110),
                    "error": None, "installed": False, "limit_reached": False, "from_last_session": False,
                },
            },
        ],
    }

    r_mac = svc.report(user_id=uid, key_id=key_mac["id"], key_name="mac", payload=mac_payload)
    r_srv = svc.report(user_id=uid, key_id=key_srv["id"], key_name="server", payload=srv_payload)
    mac_id = r_mac["computer_id"]
    srv_id = r_srv["computer_id"]

    # Replace initial single history points with 3 days of saw-tooth refills.
    svc.db.x("DELETE FROM history WHERE user_id=?", (uid,))
    rng = random.Random(42)
    glasses = svc.db.q("SELECT * FROM glasses WHERE user_id=? AND installed=1 AND has_ever_had_windows=1", (uid,))
    step = 1800  # every 30 min across 72 hours = 144 points
    start = now - 3 * 86400
    for g in glasses:
        wins = jload(g["windows"], [])
        for w in wins:
            wid = w["id"]
            title = w["title"]
            mins = w.get("window_minutes") or 300
            target_left = round(100.0 - float(w["used_percent"]), 1)
            cycle = 5 * 3600 if mins <= 720 else 48 * 3600
            val = rng.uniform(55.0, 95.0)
            t = start
            while t < now - step:
                if int((t - start) // cycle) != int(((t - step) - start) // cycle) and t > start:
                    val = 100.0
                else:
                    drain = rng.uniform(3.0, 11.0) if mins <= 720 else rng.uniform(0.4, 2.0)
                    val = max(0.0, val - drain)
                svc.db.x(
                    "INSERT INTO history(user_id,glass_id,window_id,window_title,at,percent_left) VALUES(?,?,?,?,?,?)",
                    (uid, g["id"], wid, title, t, round(val, 1)),
                )
                t += step
            svc.db.x(
                "INSERT INTO history(user_id,glass_id,window_id,window_title,at,percent_left) VALUES(?,?,?,?,?,?)",
                (uid, g["id"], wid, title, now - 60, target_left),
            )

    # Seed 12 past events oldest to newest.
    seed_events = [
        (now - 68 * 3600, "low", f"{mac_id}:claude", mac_id, "Claude Code on Studio Mac is running low", "5 hours window · 17% left", 17.0, now - 66 * 3600),
        (now - 66 * 3600, "empty", f"{mac_id}:claude", mac_id, "Claude Code on Studio Mac is out of juice", "5 hours window · refills at 09:00", 0.0, now - 65 * 3600),
        (now - 65 * 3600, "refilled", f"{mac_id}:claude", mac_id, "Claude Code on Studio Mac refilled", "5 hours window · 100% left", 100.0, now - 60 * 3600),
        (now - 52 * 3600, "computer_offline", None, srv_id, "Home Server went offline", "No report in 15 minutes", None, None),
        (now - 51 * 3600, "computer_online", None, srv_id, "Home Server is back online", "Connected again", None, None),
        (now - 40 * 3600, "low", f"{srv_id}:codex", srv_id, "Codex on Home Server is running low", "5 hours window · 14% left", 14.0, now - 38 * 3600),
        (now - 38 * 3600, "empty", f"{srv_id}:codex", srv_id, "Codex on Home Server is out of juice", "5 hours window · refills at 14:30", 0.0, now - 37 * 3600),
        (now - 37 * 3600, "refilled", f"{srv_id}:codex", srv_id, "Codex on Home Server refilled", "5 hours window · 100% left", 100.0, now - 32 * 3600),
        (now - 22 * 3600, "error", f"{mac_id}:antigravity", mac_id, "Can't read Antigravity on Studio Mac", "agy usage: not signed in", None, None),
        (now - 10 * 3600, "refilled", f"{mac_id}:gemini", mac_id, "Gemini CLI on Studio Mac refilled", "Pro window · 100% left", 100.0, now - 5 * 3600),
        (now - 45 * 60, "low", f"{srv_id}:codex", srv_id, "Codex on Home Server is running low", "5 hours window · 12% left", 12.0, now + 41 * 60),
        (now - 15 * 60, "empty", f"{mac_id}:gemini", mac_id, "Gemini CLI on Studio Mac is out of juice", "Pro window · refills in 52 min", 0.0, now + 52 * 60),
    ]
    for at, etype, gid, cid, title, body, pct, rst in seed_events:
        svc.db.x(
            "INSERT INTO events(user_id,at,type,glass_id,computer_id,title,body,percent_left,resets_at) "
            "VALUES(?,?,?,?,?,?,?,?,?)",
            (uid, at, etype, gid, cid, title, body, pct, rst),
        )

    # Mark gemini as was_empty so the ticker or reset handles it naturally.
    svc.db.x("UPDATE glasses SET last_state='empty', last_event_type='empty', was_empty=1 WHERE id=?", (f"{mac_id}:gemini",))
    svc.db.x("UPDATE glasses SET last_state='low', last_event_type='low', low_armed=0 WHERE id=?", (f"{srv_id}:codex",))
    svc.db.x("UPDATE glasses SET last_state='error', last_event_type='error' WHERE id=?", (f"{mac_id}:antigravity",))

    # One sample activity entry
    svc._log_activity(uid, Actor("Maya", "web"), "settings.update", "Changed low threshold 20%", None)
    return uid


class DemoTicker:
    """Every 20 seconds, drains one healthy glass slightly and refills one that hits zero."""

    def __init__(self, svc: JuiceService, user_id: int, interval: float = 20.0) -> None:
        self.svc = svc
        self.user_id = user_id
        self.interval = interval
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._rng = random.Random()

    def start(self) -> None:
        if self._thread is not None:
            return
        self._thread = threading.Thread(target=self._run, daemon=True, name="juice-demo-ticker")
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        if self._thread is not None:
            self._thread.join(timeout=2.0)
            self._thread = None

    def _run(self) -> None:
        while not self._stop.wait(self.interval):
            try:
                self.tick()
            except Exception:
                log.exception("demo ticker failed")

    def tick(self) -> None:
        now = self.svc.now()
        settings = self.svc.get_settings(self.user_id)
        rows = self.svc.db.q(
            "SELECT g.*, c.name AS comp_name FROM glasses g JOIN computers c ON g.computer_id=c.id "
            "WHERE g.user_id=? AND c.deleted_at IS NULL AND g.installed=1 AND g.has_ever_had_windows=1 "
            "AND g.last_error IS NULL",
            (self.user_id,),
        )
        if not rows:
            return
        pick = self._rng.choice(rows)
        wins = jload(pick["windows"], [])
        if not wins:
            return
        target = wins[0]
        used = float(target["used_percent"])
        new_used = 0.0 if used >= 99.5 else min(100.0, used + self._rng.uniform(4.0, 9.0))
        target["used_percent"] = round(new_used, 1)
        limit_reached = new_used >= 99.5
        if new_used == 0.0:
            target["resets_at"] = iso(now + 5 * 3600)
        self.svc.db.x(
            "UPDATE glasses SET windows=?, fetched_at=?, limit_reached=? WHERE id=?",
            (jdump(wins), now, int(limit_reached), pick["id"]),
        )
        self.svc.db.x(
            "UPDATE computers SET last_seen=?, last_report=?, online_state=1 WHERE id=?",
            (now, now, pick["computer_id"]),
        )
        comp_wins = compute_windows(wins, now)
        pct, cup_win = pick_cup(comp_wins, pick["cup"] or settings["default_cup"], limit_reached)
        if cup_win is not None:
            self.svc._maybe_record_history(self.user_id, pick["id"], cup_win["id"], cup_win["title"], now, cup_win["percent_left"])
        self.svc._publish_shelf(self.user_id, pick["computer_id"])

        prev_event = pick["last_event_type"]
        ev_type = None
        if pct is not None and pct <= 0.5 and prev_event != "empty":
            ev_type = "empty"
        elif new_used == 0.0 and prev_event != "refilled":
            ev_type = "refilled"
        elif pct is not None and 0.5 < pct < settings["low_percent"] and prev_event not in ("low", "empty"):
            ev_type = "low"
        if ev_type:
            t, b = event_copy(
                ev_type,
                glass_name=pick["custom_name"] or pick["name"],
                computer_name=pick["comp_name"],
                cup_title=cup_win["title"] if cup_win else None,
                percent_left=pct,
                resets_at=parse_iso(cup_win["resets_at"]) if cup_win else None,
                error=None,
                now=now,
                tz_name=self.svc.config.tz,
            )
            self.svc._emit_event(
                user_id=self.user_id,
                event_type=ev_type,
                at=now,
                glass_id=pick["id"],
                computer_id=pick["computer_id"],
                title=t,
                body=b,
                percent_left=pct,
                resets_at=parse_iso(cup_win["resets_at"]) if cup_win else None,
            )
            self.svc.db.x("UPDATE glasses SET last_event_type=? WHERE id=?", (ev_type, pick["id"]))


def run_demo(host: str = "127.0.0.1", port: int = 8981) -> int:
    import uvicorn

    from .app import create_app

    tick_enabled = os.getenv("JUICE_DEMO_TICK", "1") != "0"
    with tempfile.TemporaryDirectory(prefix="juice-demo-") as tmp:
        cfg = Config(
            data=__import__("pathlib").Path(tmp),
            host=host,
            port=port,
            demo=True,
            demo_tick=tick_enabled,
            tz=os.getenv("JUICE_TZ", "UTC"),
        )
        print(f"Juice demo at http://{host}:{port}/app/")
        print(f"Sign in: {EMAIL} / {PASSWORD}")
        uvicorn.run(create_app(cfg), host=host, port=port, proxy_headers=False, timeout_keep_alive=60)
    return 0
