"""Reporter tests with fake HOME, fake CLIs, local fake HTTP APIs, and end-to-end against a live server."""

from __future__ import annotations

import json
import os
import socket
import stat
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

import pytest
import uvicorn

from juice_server import reporter
from juice_server.app import create_app
from juice_server.config import Config


def _write_exe(path: Path, content: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return path


def _free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def _start_fake_api() -> tuple[HTTPServer, str]:
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format, *args):  # noqa: A002
            return

        def do_GET(self):
            if self.path == "/api/oauth/usage":
                if self.headers.get("anthropic-beta") != "oauth-2025-04-20":
                    self.send_response(400)
                    self.end_headers()
                    return
                body = {
                    "five_hour": {"utilization": 42.0, "resets_at": "2026-12-20T15:00:00Z"},
                    "seven_day": {"utilization_precise": 31.5, "resets_at": "2026-12-24T00:00:00Z"},
                    "seven_day_sonnet": {"utilization": 20.0, "resets_at": "2026-12-24T00:00:00Z"},
                }
                self._json(200, body)
                return
            self._json(404, {"error": "not found"})

        def do_POST(self):
            length = int(self.headers.get("Content-Length", "0"))
            _ = self.rfile.read(length)
            if self.path.endswith(":loadCodeAssist"):
                self._json(200, {"cloudaicompanionProject": {"id": "proj-1"}, "currentTier": {"name": "Standard"}})
                return
            if self.path.endswith(":retrieveUserQuota"):
                self._json(200, {
                    "buckets": [
                        {"modelId": "gemini-2.5-pro", "remainingFraction": 0.65, "resetTime": "2026-12-20T18:00:00Z"},
                        {"modelId": "gemini-2.5-flash", "remainingFraction": 0.9, "resetTime": "2026-12-20T18:00:00Z"},
                    ]
                })
                return
            self._json(404, {"error": "not found"})

        def _json(self, code: int, obj: dict) -> None:
            data = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    srv = HTTPServer(("127.0.0.1", 0), Handler)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    return srv, f"http://127.0.0.1:{srv.server_address[1]}"


def test_claude_reader_live_expired_and_cache(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    srv, base = _start_fake_api()
    try:
        home = tmp_path / "home"
        (home / ".claude").mkdir(parents=True)
        (home / ".claude.json").write_text(json.dumps({
            "oauthAccount": {"emailAddress": "maya@example.com", "organizationType": "claude_max"}
        }))
        creds = home / ".claude" / ".credentials.json"
        creds.write_text(json.dumps({
            "claudeAiOauth": {
                "accessToken": "secret-tok-1",
                "expiresAt": int((time.time() + 3600) * 1000),
                "subscriptionType": "max",
            }
        }))
        monkeypatch.setenv("JUICE_CLAUDE_NO_KEYCHAIN", "1")
        monkeypatch.setenv("JUICE_ANTHROPIC_USAGE_URL", f"{base}/api/oauth/usage")

        r = reporter.read_claude(None, str(home))
        assert r["installed"] is True
        assert r["error"] is None
        assert r["account"] == "maya@example.com"
        assert r["plan"] == "Max"
        assert r["source"] == "Anthropic usage API"
        assert [w["id"] for w in r["windows"]] == ["short", "week", "week-sonnet"]
        assert r["windows"][0]["used_percent"] == 42.0
        assert r["windows"][1]["used_percent"] == 31.5
        assert "secret-tok-1" not in json.dumps(r)

        # Expired token -> clear message, no windows
        creds.write_text(json.dumps({
            "claudeAiOauth": {
                "accessToken": "expired-tok",
                "expiresAt": int((time.time() - 60) * 1000),
                "subscriptionType": "max",
            }
        }))
        rexp = reporter.read_claude(None, str(home))
        assert "Open Claude Code once" in (rexp["error"] or "")
        assert rexp["windows"] == []

        # With cached snapshot fallback
        (home / ".claude.json").write_text(json.dumps({
            "oauthAccount": {"emailAddress": "maya@example.com"},
            "cachedUsageUtilization": {
                "fetchedAtMs": int((time.time() - 120) * 1000),
                "utilization": {"five_hour": {"utilization": 55.0}},
            },
        }))
        rcache = reporter.read_claude(None, str(home))
        assert rcache["from_last_session"] is True
        assert rcache["windows"][0]["used_percent"] == 55.0
        assert rcache["error"] is not None
    finally:
        srv.shutdown()


def test_codex_reader_jsonrpc_and_fallback(tmp_path: Path) -> None:
    home = tmp_path / "home"
    home.mkdir()
    fake_codex = _write_exe(
        tmp_path / "bin" / "codex",
        f"""#!{sys.executable}
import json, sys
for line in sys.stdin:
    msg = json.loads(line)
    mid = msg.get("id")
    if mid == 1:
        print(json.dumps({{"jsonrpc":"2.0","id":1,"result":{{"serverInfo":{{"name":"fake"}}}}}}), flush=True)
    elif mid == 2:
        print(json.dumps({{"jsonrpc":"2.0","id":2,"result":{{
            "rateLimits":{{
                "limitId":"codex",
                "planType":"pro",
                "primary":{{"usedPercent":73,"windowDurationMins":300,"resetsAt":1800000000}},
                "secondary":{{"usedPercent":25,"windowDurationMins":10080,"resetsAt":1800500000}},
                "rateLimitReachedType":None
            }}
        }}}}), flush=True)
    elif mid == 3:
        print(json.dumps({{"jsonrpc":"2.0","id":3,"result":{{"account":{{"email":"you@example.com","planType":"pro"}}}}}}), flush=True)
""",
    )
    r = reporter.read_codex(str(fake_codex), str(home))
    assert r["error"] is None
    assert r["source"] == "codex app-server"
    assert r["account"] == "you@example.com"
    assert r["plan"] == "Pro"
    assert len(r["windows"]) == 2
    assert r["windows"][0]["used_percent"] == 73.0
    assert r["windows"][0]["window_minutes"] == 300

    # Fallback rollout JSONL when codex binary fails
    bad_codex = _write_exe(tmp_path / "bin" / "codex-bad", f"#!{sys.executable}\nimport sys; sys.stderr.write('boom\\n'); sys.exit(1)\n")
    sdir = home / ".codex" / "sessions" / "2026"
    sdir.mkdir(parents=True)
    (sdir / "rollout-1.jsonl").write_text(json.dumps({
        "payload": {
            "rate_limits": {
                "plan_type": "plus",
                "primary": {"used_percent": 61, "window_minutes": 300, "resets_at": 1800000000},
            }
        }
    }) + "\n")
    rfb = reporter.read_codex(str(bad_codex), str(home))
    assert rfb["from_last_session"] is True
    assert rfb["windows"][0]["used_percent"] == 61.0
    assert rfb["plan"] == "Plus"
    assert rfb["error"] is not None


def test_agy_reader_buckets_disabled_and_log_email(tmp_path: Path) -> None:
    home = tmp_path / "home"
    log_dir = home / ".gemini" / "antigravity-cli" / "log"
    log_dir.mkdir(parents=True)
    (log_dir / "session.log").write_text("info start\napplyAuthResult: email=maya@example.com, ok=true\n")

    fake_agy = _write_exe(
        tmp_path / "bin" / "agy",
        f"""#!{sys.executable}
import json
print("warming up...")
print(json.dumps({{
    "status": "SUCCESS",
    "command": {{
        "data": {{
            "groups": [
                {{
                    "name": "Claude and GPT models",
                    "buckets": [
                        {{"id": "b1", "window": "5h", "remaining_fraction": 0.4, "reset_time": "2026-12-20T14:00:00Z", "disabled": False}},
                        {{"id": "b2", "window": "weekly", "remaining_fraction": 0.0, "reset_time": "2026-12-25T00:00:00Z", "disabled": True}},
                    ]
                }}
            ]
        }}
    }}
}}))
""",
    )
    r = reporter.read_antigravity(str(fake_agy), str(home))
    assert r["error"] is None
    assert r["account"] == "maya@example.com"
    assert len(r["windows"]) == 1  # disabled bucket skipped
    assert r["windows"][0]["title"] == "Claude & GPT · 5 hours"
    assert r["windows"][0]["used_percent"] == pytest.approx(60.0)


def test_gemini_reader_live_and_expired(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    srv, base = _start_fake_api()
    try:
        home = tmp_path / "home"
        gdir = home / ".gemini"
        gdir.mkdir(parents=True)
        (gdir / "google_accounts.json").write_text(json.dumps({"active": "maya@example.com"}))
        creds = gdir / "oauth_creds.json"
        creds.write_text(json.dumps({
            "access_token": "gem-tok-secret",
            "expiry_date": int((time.time() + 3600) * 1000),
        }))
        monkeypatch.setenv("JUICE_GEMINI_BASE_URL", f"{base}/v1internal")

        r = reporter.read_gemini(None, str(home))
        assert r["installed"] is True
        assert r["error"] is None
        assert r["account"] == "maya@example.com"
        assert r["plan"] == "Standard"
        assert [w["title"] for w in r["windows"]] == ["Pro", "Flash"]
        assert r["windows"][0]["used_percent"] == pytest.approx(35.0)
        assert "gem-tok-secret" not in json.dumps(r)

        creds.write_text(json.dumps({
            "access_token": "old",
            "expiry_date": int((time.time() - 60) * 1000),
        }))
        rexp = reporter.read_gemini(None, str(home))
        assert "expired" in (rexp["error"] or "").lower()
    finally:
        srv.shutdown()


def test_missing_clis_and_custom_parsing(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    home = tmp_path / "empty-home"
    home.mkdir()
    monkeypatch.setenv("JUICE_CLAUDE_NO_KEYCHAIN", "1")
    monkeypatch.setenv("PATH", "")

    assert reporter.read_claude(None, str(home))["installed"] is False
    assert reporter.read_codex(None, str(home))["installed"] is False
    assert reporter.read_gemini(None, str(home))["installed"] is False
    assert reporter.read_antigravity(None, str(home))["installed"] is False

    # Custom parser cases
    assert reporter.parse_custom_output("37", means="left")["windows"][0]["used_percent"] == 63.0
    assert reporter.parse_custom_output("37%", means="used")["windows"][0]["used_percent"] == 37.0
    assert reporter.parse_custom_output("0.25", means="left")["windows"][0]["used_percent"] == 75.0
    assert reporter.parse_custom_output("remaining: 80% today", means="left")["windows"][0]["used_percent"] == 20.0
    parsed_json = reporter.parse_custom_output(json.dumps({
        "account": "you@example.com",
        "plan": "Pro",
        "windows": [
            {"title": "5 h", "left": 45, "resets_in": 3600, "window_minutes": 300},
            {"title": "Week", "used": 20, "resets_at": "2026-12-25T00:00:00Z", "window_minutes": 10080},
        ],
    }))
    assert parsed_json["account"] == "you@example.com"
    assert parsed_json["windows"][0]["id"] == "short"
    assert parsed_json["windows"][0]["used_percent"] == 55.0
    assert parsed_json["windows"][1]["id"] == "week"
    assert parsed_json["windows"][1]["used_percent"] == 20.0
    assert reporter.parse_custom_output("no numbers here") is None

    # read_custom failure
    bad = reporter.read_custom({"command": f"{sys.executable} -c 'import sys; sys.exit(2)'"}, str(home))
    assert bad["error"] is not None
    assert bad["windows"] == []


def test_config_permissions_status_and_install_service(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys) -> None:
    home = tmp_path / "home"
    home.mkdir()
    monkeypatch.setenv("HOME", str(home))
    secret_key = "juk_supersecretkeyvalue123456"
    assert reporter.main(["setup", "--server", "http://127.0.0.1:8980", "--key", secret_key, "--name", "Lab PC"]) == 0
    cfg_file = Path(reporter.config_path(str(home)))
    assert (cfg_file.stat().st_mode & 0o777) == 0o600

    capsys.readouterr()
    assert reporter.main(["status"]) == 0
    out = capsys.readouterr().out
    assert "Lab PC" in out
    assert secret_key not in out

    # Linux systemd unit dry-run
    lines = reporter.install_service(home=str(home), mac=False, execute=False, script="/tmp/juice-reporter")
    unit = Path(reporter.service_paths(str(home))["systemd"])
    assert unit.is_file()
    unit_text = unit.read_text()
    assert ".local/bin" in unit_text and ".gemini/bin" in unit_text and ".opencode/bin" in unit_text
    assert lines

    # macOS LaunchAgent plist dry-run
    lines_mac = reporter.install_service(home=str(home), mac=True, execute=False, script="/tmp/juice-reporter")
    plist = Path(reporter.service_paths(str(home))["launchd"])
    assert plist.is_file()
    assert "com.openvibes.juice.reporter" in plist.read_bytes().decode("utf-8")
    assert lines_mac


def test_end_to_end_reporter_once_to_live_server(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    port = _free_port()
    app = create_app(Config(data=tmp_path / "data", host="127.0.0.1", port=port, run_background=False))
    srv = uvicorn.Server(uvicorn.Config(app, host="127.0.0.1", port=port, log_level="warning"))
    t = threading.Thread(target=srv.run, daemon=True)
    t.start()
    try:
        base = f"http://127.0.0.1:{port}"
        for _ in range(50):
            try:
                st, _, _ = reporter.http_json("GET", f"{base}/api/v1/health", timeout=1.0)
                if st == 200:
                    break
            except Exception:
                pass
            time.sleep(0.05)

        st, reg, _ = reporter.http_json(
            "POST", f"{base}/api/v1/auth/register",
            body={"email": "e2e@example.com", "password": "e2e-password-1", "name": "E2E"},
        )
        assert st == 200 and reg
        tok = reg["token"]
        st, key_res, _ = reporter.http_json(
            "POST", f"{base}/api/v1/keys",
            headers={"Authorization": f"Bearer {tok}"},
            body={"name": "e2e-box", "scope": "reporter"},
        )
        assert st == 200 and key_res
        rep_key = key_res["token"]

        home = tmp_path / "home"
        home.mkdir()
        fake_codex = _write_exe(
            home / ".local" / "bin" / "codex",
            f"""#!{sys.executable}
import json, sys
for line in sys.stdin:
    m = json.loads(line)
    if m.get("id") == 1:
        print(json.dumps({{"jsonrpc":"2.0","id":1,"result":{{}}}}), flush=True)
    elif m.get("id") == 2:
        print(json.dumps({{"jsonrpc":"2.0","id":2,"result":{{"rateLimits":{{"primary":{{"usedPercent":33,"windowDurationMins":300}}}}}}}}), flush=True)
    elif m.get("id") == 3:
        print(json.dumps({{"jsonrpc":"2.0","id":3,"result":{{"account":{{"email":"e2e@example.com","planType":"plus"}}}}}}), flush=True)
""",
        )
        assert fake_codex.exists()
        monkeypatch.setenv("HOME", str(home))
        monkeypatch.setenv("PATH", "")
        monkeypatch.setenv("JUICE_CLAUDE_NO_KEYCHAIN", "1")
        assert reporter.main(["setup", "--server", base, "--key", rep_key, "--name", "E2E Box"]) == 0
        assert reporter.main(["once"]) == 0

        st, shelf, _ = reporter.http_json(
            "GET", f"{base}/api/v1/shelf", headers={"Authorization": f"Bearer {tok}"}
        )
        assert st == 200 and shelf
        assert len(shelf["computers"]) == 1
        assert shelf["computers"][0]["name"] == "E2E Box"
        by_id = {g["provider_id"]: g for g in shelf["computers"][0]["glasses"]}
        assert by_id["codex"]["percent_left"] == 67.0
        assert by_id["codex"]["account"] == "e2e@example.com"
        assert by_id["claude"]["state"] == "missing"
    finally:
        srv.should_exit = True
        t.join(timeout=3.0)
