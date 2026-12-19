#!/usr/bin/env python3
"""Juice reporter: reads local AI coding CLI usage limits and reports them to a Juice server.

Single file, Python 3.9+, standard library only (Linux and macOS).
Never prints, logs or sends tokens, passwords or API keys.

Commands:
    juice-reporter setup --server URL --key juk_... [--name NAME] [--interval SEC]
    juice-reporter once
    juice-reporter run
    juice-reporter status
    juice-reporter print
    juice-reporter install-service [--no-start]
    juice-reporter uninstall-service [--no-stop]
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

VERSION = "0.2.0"
USER_AGENT = "Juice/" + VERSION
LAUNCHD_LABEL = "com.openvibes.juice.reporter"
SYSTEMD_UNIT = "juice-reporter.service"
DEFAULT_INTERVAL = 300
DEFAULT_PROVIDERS = {"claude": True, "codex": True, "gemini": True, "antigravity": True}

PROVIDER_META: Dict[str, Dict[str, Any]] = {
    "claude": {"id": "claude", "kind": "claude", "name": "Claude Code", "colors": ["#D97757"], "garnish": "citrusWheel"},
    "codex": {"id": "codex", "kind": "codex", "name": "Codex", "colors": ["#10A37F"], "garnish": "mint"},
    "gemini": {"id": "gemini", "kind": "gemini", "name": "Gemini CLI", "colors": ["#7B5CF0", "#4F8DF7"], "garnish": "berries"},
    "antigravity": {"id": "antigravity", "kind": "antigravity", "name": "Antigravity", "colors": ["#3D4FD1", "#3FA9F5"], "garnish": "starFruit"},
    "opencode": {"id": "opencode", "kind": "opencode", "name": "OpenCode", "colors": ["#9AA3AE"], "garnish": "cherry"},
    "custom": {"kind": "custom", "colors": ["#F2B84B"], "garnish": "lemonWedge"},
}

EXTRA_BIN_DIRS = (
    ".local/bin",
    ".gemini/bin",
    ".npm-global/bin",
    ".bun/bin",
    ".opencode/bin",
)


# ------------------------------------------------------------------ time & formatting


def now_ts() -> float:
    return time.time()


def iso_utc(ts: Optional[float]) -> Optional[str]:
    if ts is None:
        return None
    return datetime.fromtimestamp(float(ts), timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_iso(value: Any) -> Optional[float]:
    if not value or not isinstance(value, str):
        return None
    s = value.strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(s)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.timestamp()
    except ValueError:
        return None


def as_float(value: Any) -> Optional[float]:
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return float(value)
    if isinstance(value, str):
        try:
            return float(value.strip())
        except ValueError:
            return None
    return None


def title_case(s: str) -> str:
    return s if not s else s[0].upper() + s[1:]


def clamp_pct(v: float) -> float:
    return max(0.0, min(100.0, float(v)))


def window_title(minutes: int) -> str:
    if minutes == 300:
        return "5 hours"
    if minutes == 10080:
        return "Week"
    if minutes == 1440:
        return "Day"
    if minutes % 10080 == 0:
        return f"{minutes // 10080} weeks"
    if minutes % 1440 == 0:
        return f"{minutes // 1440} days"
    if minutes % 60 == 0:
        return "Hour" if minutes == 60 else f"{minutes // 60} hours"
    return f"{minutes} min"


def window_id(minutes: int, fallback: str) -> str:
    if minutes <= 720:
        return "short"
    if 5000 <= minutes <= 12000:
        return "week"
    return fallback


# ------------------------------------------------------------------ paths, config, processes


def home_dir() -> str:
    return os.environ.get("HOME") or os.path.expanduser("~")


def config_path(home: Optional[str] = None) -> str:
    return os.path.join(home or home_dir(), ".config", "juice", "reporter.json")


def extended_path(home: Optional[str] = None) -> str:
    h = home or home_dir()
    parts: List[str] = []
    seen = set()
    cur = os.environ.get("PATH", "")
    candidates = [p for p in cur.split(os.pathsep) if p]
    for rel in EXTRA_BIN_DIRS:
        candidates.append(os.path.join(h, rel))
    candidates.extend(["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"])
    for p in candidates:
        if p and p not in seen:
            seen.add(p)
            parts.append(p)
    return os.pathsep.join(parts)


def child_env(home: Optional[str] = None) -> Dict[str, str]:
    env = dict(os.environ)
    env["PATH"] = extended_path(home)
    return env


def find_binary(name: str, override: Optional[str] = None, home: Optional[str] = None) -> Optional[str]:
    if override:
        expanded = os.path.expanduser(override)
        if os.path.isfile(expanded) and os.access(expanded, os.X_OK):
            return expanded
        return None
    if not name:
        return None
    h = home or home_dir()
    if name == "agy":
        agy_home = os.path.join(h, ".gemini", "bin", "agy")
        if os.path.isfile(agy_home) and os.access(agy_home, os.X_OK):
            return agy_home
    return shutil.which(name, path=extended_path(h))


def read_json_file(path: str) -> Optional[Dict[str, Any]]:
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else None
    except (OSError, ValueError):
        return None


def load_config(home: Optional[str] = None) -> Dict[str, Any]:
    path = config_path(home)
    data = read_json_file(path)
    if data is None:
        raise RuntimeError(f"No config at {path}. Run `juice-reporter setup --server URL --key juk_...` first.")
    return data


def save_config(cfg: Dict[str, Any], home: Optional[str] = None) -> str:
    path = config_path(home)
    folder = os.path.dirname(path)
    os.makedirs(folder, mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".reporter-", suffix=".tmp", dir=folder)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(cfg, f, indent=2)
            f.write("\n")
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    return path


def _kill_group(proc: subprocess.Popen) -> None:
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except (OSError, ProcessLookupError):
        return
    try:
        proc.wait(timeout=1.5)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except (OSError, ProcessLookupError):
            pass
        try:
            proc.wait(timeout=1.0)
        except subprocess.TimeoutExpired:
            pass


def run_process(
    args: List[str],
    *,
    input_text: str = "",
    timeout: float = 20.0,
    env: Optional[Dict[str, str]] = None,
    shell: bool = False,
) -> Tuple[Optional[int], str, str, bool, Optional[str]]:
    """Run a command in its own process group with a timeout.
    Returns (returncode, stdout, stderr, timed_out, launch_error).
    """
    try:
        proc = subprocess.Popen(
            args[0] if shell else args,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
            shell=shell,
            text=True,
            encoding="utf-8",
            errors="replace",
            start_new_session=True,
        )
    except OSError as exc:
        return None, "", "", False, str(exc)
    try:
        out, err = proc.communicate(input=input_text, timeout=timeout)
        return proc.returncode, out or "", err or "", False, None
    except subprocess.TimeoutExpired:
        _kill_group(proc)
        return None, "", "", True, None


def os_name() -> str:
    if sys.platform == "darwin":
        return "macos"
    if sys.platform.startswith("win"):
        return "windows"
    return "linux"


def empty_reading(
    *,
    source: str = "",
    error: Optional[str] = None,
    installed: bool = True,
    account: Optional[str] = None,
    plan: Optional[str] = None,
    fetched_at: Optional[float] = None,
    from_last_session: bool = False,
    limit_reached: bool = False,
    windows: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    return {
        "windows": windows or [],
        "account": account,
        "plan": plan,
        "source": source,
        "fetched_at": iso_utc(fetched_at if fetched_at is not None else now_ts()),
        "error": error,
        "installed": installed,
        "limit_reached": limit_reached,
        "from_last_session": from_last_session,
    }


# ------------------------------------------------------------------ HTTP helpers (NoRedirect)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # type: ignore[override]
        return None


_OPENER = urllib.request.build_opener(NoRedirect())


def http_json(
    method: str,
    url: str,
    *,
    headers: Optional[Dict[str, str]] = None,
    body: Optional[Dict[str, Any]] = None,
    timeout: float = 15.0,
) -> Tuple[int, Optional[Dict[str, Any]], Optional[str]]:
    """Send an HTTP request without following redirects.
    Returns (status_code, json_dict_or_None, error_message_or_None).
    """
    hdrs = {"User-Agent": USER_AGENT}
    if headers:
        hdrs.update(headers)
    data: Optional[bytes] = None
    if body is not None:
        hdrs.setdefault("Content-Type", "application/json")
        data = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(url, data=data, headers=hdrs, method=method)
    try:
        with _OPENER.open(req, timeout=timeout) as resp:
            status = getattr(resp, "status", 200)
            raw = resp.read().decode("utf-8", errors="replace")
            try:
                parsed = json.loads(raw)
            except ValueError:
                return status, None, "reply wasn't JSON"
            return status, parsed if isinstance(parsed, dict) else None, None
    except urllib.error.HTTPError as e:
        try:
            detail_obj = json.loads(e.read().decode("utf-8", errors="replace"))
            detail = detail_obj.get("detail") if isinstance(detail_obj, dict) else None
        except (ValueError, OSError):
            detail = None
        return e.code, None, detail or e.reason or f"HTTP {e.code}"
    except (urllib.error.URLError, OSError, TimeoutError) as e:
        return 0, None, str(e)


class ApiError(Exception):
    def __init__(self, status: int, detail: str) -> None:
        super().__init__(f"HTTP {status}: {detail}" if status else detail)
        self.status = status
        self.detail = detail


class ApiClient:
    def __init__(self, server: str, key: str) -> None:
        self.server = server.rstrip("/")
        self.key = key

    def request(self, method: str, path: str, body: Optional[Dict[str, Any]] = None, timeout: float = 20.0) -> Dict[str, Any]:
        status, data, err = http_json(
            method,
            self.server + "/api/v1" + path,
            headers={"Authorization": "Bearer " + self.key, "X-Juice-Client": "reporter"},
            body=body,
            timeout=timeout,
        )
        if 200 <= status < 300 and isinstance(data, dict):
            return data
        raise ApiError(status, err or f"HTTP {status}")

    def report(self, payload: Dict[str, Any], timeout: float = 20.0) -> Dict[str, Any]:
        return self.request("POST", "/report", body=payload, timeout=timeout)

    def wait(self, computer: str, timeout: int = 25) -> bool:
        t = max(0, min(25, int(timeout)))
        q = urllib.parse.urlencode({"computer": computer, "timeout": str(t)})
        data = self.request("GET", "/reporter/wait?" + q, timeout=t + 15)
        return bool(data.get("read_now"))


# ------------------------------------------------------------------ Claude reader


def _claude_account_info(home: str) -> Tuple[Optional[str], Optional[str]]:
    cfg = read_json_file(os.path.join(home, ".claude.json"))
    oa = cfg.get("oauthAccount") if isinstance(cfg, dict) else None
    if not isinstance(oa, dict):
        return None, None
    plan: Optional[str] = None
    org_type = oa.get("organizationType")
    if isinstance(org_type, str) and org_type.strip():
        cleaned = org_type.replace("claude_", "").replace("_", " ")
        plan = " ".join(title_case(p) for p in cleaned.split())
    email = oa.get("emailAddress")
    return (email if isinstance(email, str) and email else None), plan


def _claude_windows(data: Dict[str, Any]) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []
    specs = (
        ("five_hour", "short", "5 hours", 300),
        ("seven_day", "week", "Week", 10080),
        ("seven_day_opus", "week-opus", "Week · Opus", 10080),
        ("seven_day_sonnet", "week-sonnet", "Week · Sonnet", 10080),
    )
    for key, wid, title, mins in specs:
        w = data.get(key)
        if not isinstance(w, dict):
            continue
        u = as_float(w.get("utilization_precise"))
        if u is None:
            u = as_float(w.get("utilization"))
        if u is None:
            continue
        out.append({
            "id": wid,
            "title": title,
            "used_percent": clamp_pct(u),
            "resets_at": iso_utc(parse_iso(w.get("resets_at"))),
            "window_minutes": mins,
        })
    return out


def _claude_credentials(home: str) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
    raw_obj: Optional[Dict[str, Any]] = None
    if sys.platform == "darwin" and os.environ.get("JUICE_CLAUDE_NO_KEYCHAIN") != "1":
        rc, out, _, timed_out, err = run_process(
            ["/usr/bin/security", "find-generic-password", "-s", "Claude Code-credentials", "-w"],
            timeout=10.0,
        )
        if not timed_out and err is None and rc == 0 and out.strip():
            try:
                parsed = json.loads(out.strip())
                if isinstance(parsed, dict):
                    raw_obj = parsed
            except ValueError:
                return None, "Claude Code's login has an unexpected shape"
    if raw_obj is None:
        creds_file = os.path.join(home, ".claude", ".credentials.json")
        if os.path.isfile(creds_file):
            raw_obj = read_json_file(creds_file)
            if raw_obj is None:
                return None, "Claude Code's login has an unexpected shape"
    if raw_obj is None:
        return None, None
    oauth = raw_obj.get("claudeAiOauth")
    if not isinstance(oauth, dict):
        return None, "Claude Code's login has an unexpected shape"
    token = oauth.get("accessToken")
    if not isinstance(token, str) or not token:
        return None, "Claude Code's login has an unexpected shape"
    return oauth, None


def _claude_from_cache(home: str) -> Optional[Dict[str, Any]]:
    cfg = read_json_file(os.path.join(home, ".claude.json"))
    cache = cfg.get("cachedUsageUtilization") if isinstance(cfg, dict) else None
    if not isinstance(cache, dict):
        return None
    util = cache.get("utilization")
    if not isinstance(util, dict):
        return None
    ws = _claude_windows(util)
    if not ws:
        return None
    fetched_ms = as_float(cache.get("fetchedAtMs"))
    fetched_at = fetched_ms / 1000.0 if fetched_ms is not None else now_ts()
    return empty_reading(
        source="Claude Code's saved snapshot",
        windows=ws,
        fetched_at=fetched_at,
        from_last_session=True,
    )


def read_claude(binary: Optional[str], home: str) -> Dict[str, Any]:
    email, acct_plan = _claude_account_info(home)
    creds_file = os.path.join(home, ".claude", ".credentials.json")
    has_creds_file = os.path.isfile(creds_file)
    has_keychain = sys.platform == "darwin" and os.environ.get("JUICE_CLAUDE_NO_KEYCHAIN") != "1"
    cached = _claude_from_cache(home)

    if not binary and not has_creds_file and not cached and not has_keychain:
        return empty_reading(installed=False, source="Claude Code", account=email, plan=acct_plan)

    oauth, cred_err = _claude_credentials(home)
    err_msg: Optional[str] = None
    if cred_err:
        err_msg = cred_err
    elif oauth is None:
        if not binary and cached is None:
            return empty_reading(installed=False, source="Claude Code", account=email, plan=acct_plan)
        err_msg = "No Claude Code login found. Open Claude Code once to refresh its login."
    else:
        sub = oauth.get("subscriptionType")
        sub_plan = title_case(sub) if isinstance(sub, str) and sub else acct_plan
        exp = as_float(oauth.get("expiresAt"))
        if exp is not None and exp / 1000.0 < now_ts():
            err_msg = "Open Claude Code once to refresh its login."
        else:
            url = os.environ.get("JUICE_ANTHROPIC_USAGE_URL") or "https://api.anthropic.com/api/oauth/usage"
            status, data, req_err = http_json(
                "GET",
                url,
                headers={
                    "Authorization": "Bearer " + oauth["accessToken"],
                    "anthropic-beta": "oauth-2025-04-20",
                },
                timeout=15.0,
            )
            if status == 401:
                err_msg = "The usage API rejected Claude Code's login (401). Open Claude Code once to refresh its login."
            elif not (200 <= status < 300):
                err_msg = f"The usage API answered HTTP {status}" if status else f"The usage API couldn't be reached: {req_err}"
            elif data is None:
                err_msg = "The usage API reply wasn't JSON."
            else:
                ws = _claude_windows(data)
                if not ws:
                    err_msg = "The usage API reply had no windows."
                else:
                    return empty_reading(
                        source="Anthropic usage API",
                        windows=ws,
                        account=email,
                        plan=sub_plan,
                        installed=True,
                    )

    if cached is not None:
        cached["account"] = email
        cached["plan"] = acct_plan
        cached["error"] = f"Couldn't read live usage ({err_msg}). Showing the snapshot Claude Code saved."
        return cached

    return empty_reading(
        source="Claude Code",
        error=err_msg or "Couldn't read Claude's usage.",
        installed=True,
        account=email,
        plan=acct_plan,
    )


# ------------------------------------------------------------------ Codex reader


def _codex_windows(result: Dict[str, Any]) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []

    def add_snap(snap: Dict[str, Any], limit_id: Optional[str], label: Optional[str]) -> None:
        for key in ("primary", "secondary"):
            w = snap.get(key)
            if not isinstance(w, dict):
                continue
            used = as_float(w.get("usedPercent"))
            if used is None:
                continue
            mins_f = as_float(w.get("windowDurationMins"))
            mins = int(mins_f) if mins_f is not None and mins_f > 0 else 0
            reset = as_float(w.get("resetsAt"))
            title = window_title(mins) if mins > 0 else ("Short" if key == "primary" else "Long")
            wid = window_id(mins, f"w{mins}") if mins > 0 else key
            if limit_id and label:
                title = f"{label} · {title}"
                wid = f"limit:{limit_id}:{key}"
            out.append({
                "id": wid,
                "title": title,
                "used_percent": clamp_pct(used),
                "resets_at": iso_utc(reset),
                "window_minutes": mins if mins > 0 else None,
            })

    main = result.get("rateLimits")
    main_id = main.get("limitId") if isinstance(main, dict) else None
    if isinstance(main, dict):
        add_snap(main, None, None)
    by_id = result.get("rateLimitsByLimitId")
    if isinstance(by_id, dict):
        for k in sorted(by_id.keys()):
            if k == main_id:
                continue
            snap = by_id[k]
            if not isinstance(snap, dict):
                continue
            label = snap.get("limitName") if isinstance(snap.get("limitName"), str) else str(k)
            add_snap(snap, str(k), label)
    return out


def _codex_app_server(binary: str, home: str) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
    reqs = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"clientInfo": {"name": "juice", "version": VERSION}}},
        {"jsonrpc": "2.0", "method": "initialized"},
        {"jsonrpc": "2.0", "id": 2, "method": "account/rateLimits/read"},
        {"jsonrpc": "2.0", "id": 3, "method": "account/read", "params": {"refreshToken": False}},
    ]
    try:
        proc = subprocess.Popen(
            [binary, "app-server"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=child_env(home),
            text=True,
            encoding="utf-8",
            errors="replace",
            start_new_session=True,
        )
    except OSError as exc:
        return None, str(exc)

    replies: Dict[int, Dict[str, Any]] = {}
    stderr_lines: List[str] = []
    lock = threading.Lock()
    done = threading.Event()

    def read_stdout() -> None:
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except ValueError:
                continue
            if isinstance(obj, dict) and isinstance(obj.get("id"), int):
                with lock:
                    replies[obj["id"]] = obj
                    if 2 in replies and 3 in replies:
                        done.set()

    def read_stderr() -> None:
        assert proc.stderr is not None
        for line in proc.stderr:
            if len(stderr_lines) < 5:
                s = line.strip()
                if s:
                    stderr_lines.append(s)

    t_out = threading.Thread(target=read_stdout, daemon=True)
    t_err = threading.Thread(target=read_stderr, daemon=True)
    t_out.start()
    t_err.start()

    try:
        assert proc.stdin is not None
        payload = "\n".join(json.dumps(r) for r in reqs) + "\n"
        proc.stdin.write(payload)
        proc.stdin.flush()
    except OSError:
        pass

    deadline = time.monotonic() + 20.0
    while time.monotonic() < deadline:
        if done.wait(timeout=0.15):
            break
        if proc.poll() is not None:
            t_out.join(timeout=0.5)
            break

    _kill_group(proc)
    t_out.join(timeout=0.5)
    t_err.join(timeout=0.5)

    with lock:
        limits_msg = replies.get(2)
        acct_msg = replies.get(3)

    if limits_msg is None:
        return None, (stderr_lines[0] if stderr_lines else "no reply within 20 s")
    err_obj = limits_msg.get("error")
    if isinstance(err_obj, dict):
        return None, str(err_obj.get("message") or "the server returned an error")
    result = limits_msg.get("result")
    if not isinstance(result, dict):
        return None, "unexpected reply to account/rateLimits/read"

    ws = _codex_windows(result)
    if not ws:
        return None, "the reply had no rate limit windows"

    limit_reached = False
    rl = result.get("rateLimits")
    if isinstance(rl, dict) and rl.get("rateLimitReachedType") is not None:
        limit_reached = True

    account: Optional[str] = None
    plan: Optional[str] = None
    if isinstance(acct_msg, dict):
        acct_res = acct_msg.get("result")
        acct = acct_res.get("account") if isinstance(acct_res, dict) else None
        if isinstance(acct, dict):
            if isinstance(acct.get("email"), str) and acct["email"]:
                account = acct["email"]
            if isinstance(acct.get("planType"), str) and acct["planType"]:
                plan = title_case(acct["planType"])
    if plan is None and isinstance(rl, dict) and isinstance(rl.get("planType"), str) and rl["planType"]:
        plan = title_case(rl["planType"])

    return empty_reading(
        source="codex app-server",
        windows=ws,
        account=account,
        plan=plan,
        limit_reached=limit_reached,
        installed=True,
    ), None


def _codex_from_last_session(home: str) -> Optional[Dict[str, Any]]:
    root = os.path.join(home, ".codex", "sessions")
    if not os.path.isdir(root):
        return None
    files: List[Tuple[float, str]] = []
    for dirpath, _, filenames in os.walk(root):
        for name in filenames:
            if name.startswith("rollout-") and name.endswith(".jsonl"):
                full = os.path.join(dirpath, name)
                try:
                    mtime = os.path.getmtime(full)
                except OSError:
                    continue
                files.append((mtime, full))
    files.sort(key=lambda x: x[0], reverse=True)
    for mtime, path in files[:6]:
        try:
            with open(path, "rb") as f:
                f.seek(0, os.SEEK_END)
                size = f.tell()
                chunk = 600_000
                f.seek(max(0, size - chunk))
                text = f.read().decode("utf-8", errors="replace")
        except OSError:
            continue
        for line in reversed(text.splitlines()):
            if '"rate_limits"' not in line:
                continue
            try:
                obj = json.loads(line)
            except ValueError:
                continue
            if not isinstance(obj, dict):
                continue
            payload = obj.get("payload") if isinstance(obj.get("payload"), dict) else obj
            rl = payload.get("rate_limits")
            if not isinstance(rl, dict):
                continue
            ws: List[Dict[str, Any]] = []
            for key in ("primary", "secondary"):
                w = rl.get(key)
                if not isinstance(w, dict):
                    continue
                used = as_float(w.get("used_percent"))
                if used is None:
                    continue
                mins_f = as_float(w.get("window_minutes"))
                mins = int(mins_f) if mins_f is not None and mins_f > 0 else 0
                reset = as_float(w.get("resets_at"))
                ws.append({
                    "id": window_id(mins, f"w{mins}") if mins > 0 else key,
                    "title": window_title(mins) if mins > 0 else title_case(key),
                    "used_percent": clamp_pct(used),
                    "resets_at": iso_utc(reset),
                    "window_minutes": mins if mins > 0 else None,
                })
            if not ws:
                continue
            plan_raw = rl.get("plan_type")
            plan = title_case(plan_raw) if isinstance(plan_raw, str) and plan_raw else None
            return empty_reading(
                source="from last session",
                windows=ws,
                plan=plan,
                fetched_at=mtime,
                from_last_session=True,
                installed=True,
            )
    return None


def read_codex(binary: Optional[str], home: str) -> Dict[str, Any]:
    if not binary:
        cached = _codex_from_last_session(home)
        if cached is None:
            return empty_reading(installed=False, source="codex app-server")
        cached["error"] = "codex was not found; showing the last session's numbers."
        return cached

    reading, app_err = _codex_app_server(binary, home)
    if reading is not None:
        return reading

    cached = _codex_from_last_session(home)
    if cached is not None:
        cached["error"] = f"codex app-server failed ({app_err or 'unknown'}); showing the last session's numbers."
        return cached

    return empty_reading(
        source="codex app-server",
        error=f"codex app-server failed: {app_err or 'unknown'}",
        installed=True,
    )


# ------------------------------------------------------------------ Gemini CLI reader


def _gemini_account(home: str) -> Optional[str]:
    obj = read_json_file(os.path.join(home, ".gemini", "google_accounts.json"))
    active = obj.get("active") if isinstance(obj, dict) else None
    return active if isinstance(active, str) and active else None


def read_gemini(binary: Optional[str], home: str) -> Dict[str, Any]:
    creds_path = os.path.join(home, ".gemini", "oauth_creds.json")
    has_creds = os.path.isfile(creds_path)
    if not binary and not has_creds:
        return empty_reading(installed=False, source="Gemini quota API")

    account = _gemini_account(home)
    creds = read_json_file(creds_path)
    if not creds:
        return empty_reading(
            source="Gemini quota API",
            error="No Gemini CLI login found. Open Gemini CLI once and sign in.",
            account=account,
            installed=True,
        )
    token = creds.get("access_token")
    if not isinstance(token, str) or not token:
        return empty_reading(
            source="Gemini quota API",
            error="Gemini CLI's login has no access token. Open Gemini CLI once.",
            account=account,
            installed=True,
        )
    exp = as_float(creds.get("expiry_date"))
    if exp is not None and exp / 1000.0 < now_ts() + 10.0:
        return empty_reading(
            source="Gemini quota API",
            error="Gemini CLI's login has expired. Open Gemini CLI once to refresh it.",
            account=account,
            installed=True,
        )

    base = (os.environ.get("JUICE_GEMINI_BASE_URL") or "https://cloudcode-pa.googleapis.com/v1internal").rstrip("/")
    hdrs = {"Authorization": "Bearer " + token}

    load_body = {"metadata": {"ideType": "IDE_UNSPECIFIED", "platform": "PLATFORM_UNSPECIFIED", "pluginType": "GEMINI"}}
    st, lj, err = http_json("POST", base + ":loadCodeAssist", headers=hdrs, body=load_body, timeout=15.0)
    if not (200 <= st < 300):
        hint = " (the login may have expired: open Gemini CLI once)" if st in (401, 403) else ""
        msg = f"HTTP {st}{hint}" if st else (err or "network error")
        return empty_reading(source="Gemini quota API", error=f"loadCodeAssist failed: {msg}", account=account)
    if lj is None:
        return empty_reading(source="Gemini quota API", error="loadCodeAssist returned something that isn't JSON", account=account)

    project: Optional[str] = None
    proj_raw = lj.get("cloudaicompanionProject")
    if isinstance(proj_raw, str) and proj_raw:
        project = proj_raw
    elif isinstance(proj_raw, dict) and isinstance(proj_raw.get("id"), str):
        project = proj_raw["id"]

    plan: Optional[str] = None
    tier = lj.get("currentTier")
    if isinstance(tier, dict):
        plan = tier.get("name") or tier.get("id")
        if not isinstance(plan, str):
            plan = None

    qbody: Dict[str, Any] = {"project": project} if project else {}
    st, qj, err = http_json("POST", base + ":retrieveUserQuota", headers=hdrs, body=qbody, timeout=15.0)
    if not (200 <= st < 300):
        hint = " (the login may have expired: open Gemini CLI once)" if st in (401, 403) else ""
        msg = f"HTTP {st}{hint}" if st else (err or "network error")
        return empty_reading(source="Gemini quota API", error=f"retrieveUserQuota failed: {msg}", account=account, plan=plan)
    buckets = qj.get("buckets") if isinstance(qj, dict) else None
    if not isinstance(buckets, list) or not buckets:
        return empty_reading(source="Gemini quota API", error="retrieveUserQuota returned no quota buckets", account=account, plan=plan)

    ws: List[Dict[str, Any]] = []
    seen = set()
    for b in buckets:
        if not isinstance(b, dict):
            continue
        frac = as_float(b.get("remainingFraction"))
        if frac is None:
            continue
        model = str(b.get("modelId") or "model")
        lm = model.lower()
        if "flash-lite" in lm:
            title = "Flash Lite"
        elif "flash" in lm:
            title = "Flash"
        elif "pro" in lm:
            title = "Pro"
        else:
            title = model
        wid = f"gemini:{model}"
        if wid in seen:
            wid = f"{wid}:{len(ws)}"
        seen.add(wid)
        ws.append({
            "id": wid,
            "title": title,
            "used_percent": clamp_pct((1.0 - frac) * 100.0),
            "resets_at": iso_utc(parse_iso(b.get("resetTime"))),
            "window_minutes": None,
        })
    if not ws:
        return empty_reading(source="Gemini quota API", error="no usable quota buckets in the reply", account=account, plan=plan)

    return empty_reading(source="Gemini quota API", windows=ws, account=account, plan=plan, installed=True)


# ------------------------------------------------------------------ Antigravity reader


def _agy_account(home: str) -> Optional[str]:
    log_dir = os.path.join(home, ".gemini", "antigravity-cli", "log")
    if not os.path.isdir(log_dir):
        return None
    files: List[Tuple[float, str]] = []
    try:
        names = os.listdir(log_dir)
    except OSError:
        return None
    for n in names:
        if n.endswith(".log"):
            full = os.path.join(log_dir, n)
            try:
                mtime = os.path.getmtime(full)
            except OSError:
                continue
            files.append((mtime, full))
    files.sort(key=lambda x: x[0], reverse=True)
    marker = "applyAuthResult: email="
    for _, path in files[:8]:
        try:
            with open(path, "r", encoding="utf-8", errors="replace") as f:
                lines = f.read().splitlines()
        except OSError:
            continue
        for line in reversed(lines):
            idx = line.find(marker)
            if idx == -1:
                continue
            rest = line[idx + len(marker):]
            email = rest.split(",", 1)[0].split()[0] if rest.strip() else ""
            if "@" in email:
                return email
    return None


def _agy_short_name(s: str) -> str:
    n = re.sub(r"\s+models\b", "", s, flags=re.IGNORECASE)
    n = n.replace(" and ", " & ")
    return n.strip()


def _extract_json_object(text: str) -> Optional[Dict[str, Any]]:
    start = text.find("{")
    end = text.rfind("}")
    if start == -1 or end <= start:
        return None
    try:
        obj = json.loads(text[start:end + 1])
        return obj if isinstance(obj, dict) else None
    except ValueError:
        return None


def read_antigravity(binary: Optional[str], home: str) -> Dict[str, Any]:
    agy_dir = os.path.join(home, ".gemini", "antigravity-cli")
    if not binary and not os.path.isdir(agy_dir):
        return empty_reading(installed=False, source="agy usage")
    if not binary:
        return empty_reading(
            source="agy usage",
            error="agy wasn't found. Set its path in the reporter config.",
            account=_agy_account(home),
            installed=True,
        )

    env = child_env(home)
    # agy keeps a sign-in made over SSH in a file and otherwise looks in the desktop keyring; it picks the place
    # by whether SSH_* is set. A service has neither, so point it at the file when there is one.
    if sys.platform.startswith("linux") and os.path.isfile(os.path.join(agy_dir, "antigravity-oauth-token-unified")) \
            and not any(env.get(v) for v in ("SSH_TTY", "SSH_CONNECTION", "SSH_CLIENT")):
        env["SSH_CONNECTION"] = "127.0.0.1 0 127.0.0.1 0"
    rc, stdout, stderr, timed_out, launch_err = run_process(
        [binary, "usage", "--json"],
        input_text="",
        timeout=30.0,
        env=env,
    )
    account = _agy_account(home)
    if launch_err:
        return empty_reading(source="agy usage", error=f"couldn't run agy: {launch_err}", account=account)
    if timed_out:
        return empty_reading(source="agy usage", error="agy usage took longer than 30 s and was stopped.", account=account)

    obj = _extract_json_object(stdout)
    if obj is None:
        first = ((stderr + "\n" + stdout).strip().splitlines() or ["no output"])[0]
        return empty_reading(source="agy usage", error=f"agy usage didn't return JSON: {first[:160]}", account=account)

    status = obj.get("status")
    if isinstance(status, str) and status != "SUCCESS":
        msg = str(obj.get("error") or obj.get("response") or status)[:160]
        lower = msg.lower()
        hint = " (run agy login)" if ("login" in lower or "sign" in lower) else ""
        return empty_reading(source="agy usage", error=f"agy usage: {msg}{hint}", account=account)

    cmd = obj.get("command")
    data = cmd.get("data") if isinstance(cmd, dict) else None
    groups = data.get("groups") if isinstance(data, dict) else None
    if not isinstance(groups, list):
        groups = []

    ws: List[Dict[str, Any]] = []
    for gi, g in enumerate(groups):
        if not isinstance(g, dict):
            continue
        group_name = _agy_short_name(str(g.get("name") or f"Group {gi + 1}"))
        buckets = g.get("buckets")
        if not isinstance(buckets, list):
            continue
        for bi, b in enumerate(buckets):
            if not isinstance(b, dict):
                continue
            if b.get("disabled") is True:
                continue
            left = as_float(b.get("remaining_fraction"))
            if left is None:
                continue
            win = str(b.get("window") or "").lower()
            mins: Optional[int] = 300 if win == "5h" else (10080 if win in ("weekly", "week") else None)
            label = window_title(mins) if mins is not None else str(b.get("name") or win)
            wid = str(b.get("id") or f"agy-{gi}-{bi}")
            ws.append({
                "id": wid,
                "title": f"{group_name} · {label}",
                "used_percent": clamp_pct((1.0 - left) * 100.0),
                "resets_at": iso_utc(parse_iso(b.get("reset_time"))),
                "window_minutes": mins,
            })

    if not ws:
        return empty_reading(source="agy usage", error="agy usage returned no limits.", account=account)

    limit_reached = any(w["used_percent"] >= 100.0 for w in ws)
    return empty_reading(source="agy usage", windows=ws, account=account, limit_reached=limit_reached, installed=True)


# ------------------------------------------------------------------ Custom command reader


def parse_custom_output(output: str, means: str = "left") -> Optional[Dict[str, Any]]:
    trimmed = (output or "").strip()
    if not trimmed:
        return None
    if trimmed.startswith("{"):
        try:
            obj = json.loads(trimmed)
        except ValueError:
            obj = None
        if isinstance(obj, dict):
            return _parse_custom_json(obj)

    first = next((ln.strip() for ln in trimmed.splitlines() if ln.strip()), "")
    if not first:
        return None
    val: Optional[float] = None
    m_bare = re.match(r"^(-?\d+(?:\.\d+)?)\s*(%?)$", first)
    if m_bare:
        num = float(m_bare.group(1))
        has_pct = m_bare.group(2) == "%"
        if not has_pct and "." in m_bare.group(1) and num <= 1.0:
            num *= 100.0
        val = num
    else:
        m_pct = re.search(r"(-?\d+(?:\.\d+)?)\s*%", first)
        if m_pct:
            val = float(m_pct.group(1))
    if val is None:
        return None
    used = (100.0 - val) if means == "left" else val
    return {
        "windows": [{"id": "usage", "title": "Usage", "used_percent": clamp_pct(used), "resets_at": None, "window_minutes": None}],
        "account": None,
        "plan": None,
    }


def _parse_custom_json(obj: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    ws: List[Dict[str, Any]] = []
    arr = obj.get("windows")
    if isinstance(arr, list):
        for i, w in enumerate(arr):
            if not isinstance(w, dict):
                continue
            title = str(w.get("title") or f"Window {i + 1}")
            used = as_float(w.get("used"))
            if used is None:
                left = as_float(w.get("left"))
                if left is not None:
                    used = 100.0 - left
            if used is None:
                continue
            reset_ts: Optional[float] = None
            raw_reset = w.get("resets_at")
            if isinstance(raw_reset, str):
                reset_ts = parse_iso(raw_reset)
                if reset_ts is None:
                    rn = as_float(raw_reset)
                    if rn is not None:
                        reset_ts = rn / 1000.0 if rn > 4_000_000_000 else rn
            else:
                rn = as_float(raw_reset)
                if rn is not None:
                    reset_ts = rn / 1000.0 if rn > 4_000_000_000 else rn
                else:
                    ri = as_float(w.get("resets_in"))
                    if ri is not None:
                        reset_ts = now_ts() + ri
            mins_f = as_float(w.get("window_minutes"))
            mins = int(mins_f) if mins_f is not None else None
            low = title.lower()
            wid = f"c{i}"
            if "5 h" in low or "5h" in low or "session" in low:
                wid = "short"
            elif low in ("week", "weekly"):
                wid = "week"
            ws.append({
                "id": wid,
                "title": title,
                "used_percent": clamp_pct(used),
                "resets_at": iso_utc(reset_ts),
                "window_minutes": mins,
            })
    else:
        left = as_float(obj.get("left"))
        used = as_float(obj.get("used"))
        if left is not None:
            ws = [{"id": "usage", "title": "Usage", "used_percent": clamp_pct(100.0 - left), "resets_at": None, "window_minutes": None}]
        elif used is not None:
            ws = [{"id": "usage", "title": "Usage", "used_percent": clamp_pct(used), "resets_at": None, "window_minutes": None}]
    if not ws:
        return None
    acct = obj.get("account") if isinstance(obj.get("account"), str) else None
    plan = obj.get("plan") if isinstance(obj.get("plan"), str) else None
    return {"windows": ws, "account": acct, "plan": plan}


def read_custom(spec: Dict[str, Any], home: str) -> Dict[str, Any]:
    cmd = str(spec.get("command") or "").strip()
    if not cmd:
        return empty_reading(source="command", error="No usage command set.")
    rc, stdout, stderr, timed_out, launch_err = run_process([cmd], shell=True, timeout=20.0, env=child_env(home))
    if launch_err:
        return empty_reading(source="command", error=f"couldn't run the command: {launch_err}")
    if timed_out:
        return empty_reading(source="command", error="the usage command took longer than 20 s and was stopped.")
    if rc != 0:
        first = (stderr.strip().splitlines() or [f"exit status {rc}"])[0]
        return empty_reading(source="command", error=f"the usage command failed: {first[:160]}")
    means = "used" if spec.get("means") == "used" else "left"
    parsed = parse_custom_output(stdout, means=means)
    if parsed is None:
        first = (stdout.strip().splitlines() or ["(no output)"])[0][:80]
        return empty_reading(source="command", error=f"couldn't read a percentage from the command's output: {first}")
    account = parsed.get("account")
    acct_cmd = str(spec.get("account_command") or "").strip()
    if acct_cmd:
        arc, aout, _, _, _ = run_process([acct_cmd], shell=True, timeout=10.0, env=child_env(home))
        if arc == 0 and aout.strip():
            account = aout.strip().splitlines()[0].strip()
    return empty_reading(
        source="command",
        windows=parsed["windows"],
        account=account,
        plan=parsed.get("plan"),
        installed=True,
    )


# ------------------------------------------------------------------ collect report


def collect_report(cfg: Dict[str, Any], home: Optional[str] = None) -> Dict[str, Any]:
    h = home or home_dir()
    enabled = cfg.get("providers")
    if not isinstance(enabled, dict):
        enabled = DEFAULT_PROVIDERS
    binaries = cfg.get("binaries") if isinstance(cfg.get("binaries"), dict) else {}
    comp_name = str(cfg.get("name") or "").strip() or (socket.gethostname().split(".")[0] or "This Computer")

    readings: List[Dict[str, Any]] = []
    if enabled.get("claude", True):
        b = find_binary("claude", binaries.get("claude"), h)
        readings.append({"provider": dict(PROVIDER_META["claude"]), "reading": read_claude(b, h)})
    if enabled.get("codex", True):
        b = find_binary("codex", binaries.get("codex"), h)
        readings.append({"provider": dict(PROVIDER_META["codex"]), "reading": read_codex(b, h)})
    if enabled.get("gemini", True):
        b = find_binary("gemini", binaries.get("gemini"), h)
        readings.append({"provider": dict(PROVIDER_META["gemini"]), "reading": read_gemini(b, h)})
    if enabled.get("antigravity", True):
        b = find_binary("agy", binaries.get("antigravity") or binaries.get("agy"), h)
        readings.append({"provider": dict(PROVIDER_META["antigravity"]), "reading": read_antigravity(b, h)})

    customs = cfg.get("custom")
    if isinstance(customs, list):
        for i, spec in enumerate(customs):
            if not isinstance(spec, dict):
                continue
            cid = str(spec.get("id") or f"custom-{i + 1}").strip()
            cname = str(spec.get("name") or cid).strip()
            colors = spec.get("colors") if isinstance(spec.get("colors"), list) and spec.get("colors") else ["#F2B84B"]
            garnish = str(spec.get("garnish") or "lemonWedge")
            readings.append({
                "provider": {"id": cid, "kind": "custom", "name": cname, "colors": colors[:2], "garnish": garnish},
                "reading": read_custom(spec, h),
            })

    return {
        "computer": {"name": comp_name, "os": os_name(), "client": f"juice-reporter {VERSION}"},
        "readings": readings,
    }


def format_summary_line(item: Dict[str, Any]) -> str:
    prov = item["provider"]
    rd = item["reading"]
    name = prov["name"]
    if not rd.get("installed", True):
        return f"{name}: not installed"
    ws = rd.get("windows") or []
    if not ws:
        return f"{name}: error ({rd.get('error') or 'no data'})"
    pct = min(100.0 - float(w["used_percent"]) for w in ws)
    note = f" (warning: {rd['error']})" if rd.get("error") else ""
    acct = f" [{rd['account']}]" if rd.get("account") else ""
    return f"{name}{acct}: {pct:.0f}% left{note}"


# ------------------------------------------------------------------ service install


def service_paths(home: Optional[str] = None) -> Dict[str, str]:
    h = home or home_dir()
    return {
        "systemd": os.path.join(h, ".config", "systemd", "user", SYSTEMD_UNIT),
        "launchd": os.path.join(h, "Library", "LaunchAgents", LAUNCHD_LABEL + ".plist"),
        "log": os.path.join(h, ".local", "state", "juice", "reporter.log"),
    }


def install_service(
    home: Optional[str] = None,
    mac: Optional[bool] = None,
    execute: bool = True,
    script: Optional[str] = None,
) -> List[str]:
    h = home or home_dir()
    is_mac = (sys.platform == "darwin") if mac is None else mac
    script_path = os.path.abspath(script or sys.argv[0] or __file__)
    path_env = extended_path(h)
    paths = service_paths(h)
    os.makedirs(os.path.dirname(paths["log"]), exist_ok=True)
    done: List[str] = []

    if is_mac:
        plist = {
            "Label": LAUNCHD_LABEL,
            "ProgramArguments": [sys.executable, script_path, "run"],
            "RunAtLoad": True,
            "KeepAlive": True,
            "StandardOutPath": paths["log"],
            "StandardErrorPath": paths["log"],
            "EnvironmentVariables": {"PATH": path_env, "PYTHONUNBUFFERED": "1"},
        }
        os.makedirs(os.path.dirname(paths["launchd"]), exist_ok=True)
        with open(paths["launchd"], "wb") as f:
            plistlib.dump(plist, f)
        done.append("wrote " + paths["launchd"])
        if execute:
            uid = str(os.getuid())
            run_process(["launchctl", "bootout", f"gui/{uid}/{LAUNCHD_LABEL}"], timeout=20.0)
            rc, _, _, _, _ = run_process(["launchctl", "bootstrap", f"gui/{uid}", paths["launchd"]], timeout=20.0)
            if rc != 0:
                rc, _, _, _, _ = run_process(["launchctl", "load", "-w", paths["launchd"]], timeout=20.0)
            done.append(
                "started it with launchctl"
                if rc == 0
                else "could not start it; run: launchctl load -w " + paths["launchd"]
            )
    else:
        unit = (
            "[Unit]\n"
            "Description=Juice reporter\n"
            "After=network-online.target\n\n"
            "[Service]\n"
            f"ExecStart={sys.executable} {script_path} run\n"
            "Restart=always\n"
            "RestartSec=10\n"
            "Environment=PYTHONUNBUFFERED=1\n"
            f'Environment="PATH={path_env}"\n\n'
            "[Install]\n"
            "WantedBy=default.target\n"
        )
        os.makedirs(os.path.dirname(paths["systemd"]), exist_ok=True)
        with open(paths["systemd"], "w", encoding="utf-8") as f:
            f.write(unit)
        done.append("wrote " + paths["systemd"])
        if execute:
            run_process(["systemctl", "--user", "daemon-reload"], timeout=30.0)
            rc, _, _, _, _ = run_process(["systemctl", "--user", "enable", "--now", SYSTEMD_UNIT], timeout=30.0)
            done.append(
                f"enabled and started {SYSTEMD_UNIT}"
                if rc == 0
                else f"could not start it; run: systemctl --user enable --now {SYSTEMD_UNIT}"
            )
            user = os.environ.get("USER", "")
            if user:
                lrc, _, _, _, _ = run_process(["loginctl", "enable-linger", user], timeout=20.0)
                if lrc == 0:
                    done.append("enabled lingering so it keeps running after you log out")
    return done


def uninstall_service(home: Optional[str] = None, mac: Optional[bool] = None, execute: bool = True) -> List[str]:
    h = home or home_dir()
    is_mac = (sys.platform == "darwin") if mac is None else mac
    paths = service_paths(h)
    done: List[str] = []
    if is_mac:
        if execute:
            run_process(["launchctl", "bootout", f"gui/{os.getuid()}/{LAUNCHD_LABEL}"], timeout=20.0)
        if os.path.exists(paths["launchd"]):
            os.unlink(paths["launchd"])
            done.append("removed " + paths["launchd"])
    else:
        if execute:
            run_process(["systemctl", "--user", "disable", "--now", SYSTEMD_UNIT], timeout=30.0)
        if os.path.exists(paths["systemd"]):
            os.unlink(paths["systemd"])
            done.append("removed " + paths["systemd"])
            if execute:
                run_process(["systemctl", "--user", "daemon-reload"], timeout=30.0)
    return done or ["nothing to remove"]


# ------------------------------------------------------------------ daemon loop


def run_loop(
    cfg: Dict[str, Any],
    *,
    home: Optional[str] = None,
    stop: Optional[threading.Event] = None,
    wait_timeout: int = 25,
    on_log: Optional[Callable[[str], None]] = None,
) -> None:
    def log(msg: str) -> None:
        if on_log:
            on_log(msg)
        else:
            print(msg, flush=True)

    stop = stop or threading.Event()
    api = ApiClient(cfg["server"], cfg["key"])
    interval = max(10, int(cfg.get("interval", DEFAULT_INTERVAL)))
    comp_name = str(cfg.get("name") or "").strip() or (socket.gethostname().split(".")[0] or "This Computer")
    backoff = 2.0

    log(f"juice-reporter {VERSION} reporting {comp_name} to {api.server} every {interval}s")
    while not stop.is_set():
        try:
            payload = collect_report(cfg, home=home)
            res = api.report(payload)
            backoff = 2.0
            if res.get("read_now_pending"):
                continue
        except ApiError as exc:
            log(f"report failed: {exc}")
            if stop.wait(min(60.0, backoff)):
                break
            backoff = min(60.0, backoff * 2.0)
            continue
        except Exception as exc:
            log(f"report error: {exc}")
            if stop.wait(min(60.0, backoff)):
                break
            backoff = min(60.0, backoff * 2.0)
            continue

        next_report = time.monotonic() + interval
        while not stop.is_set():
            remaining = next_report - time.monotonic()
            if remaining <= 0:
                break
            poll_s = min(wait_timeout, max(1, int(remaining)))
            try:
                if api.wait(comp_name, timeout=poll_s):
                    break
            except ApiError as exc:
                log(f"wait failed: {exc}")
                if stop.wait(min(30.0, remaining)):
                    break


# ------------------------------------------------------------------ CLI


def main(argv: Optional[List[str]] = None) -> int:
    p = argparse.ArgumentParser(prog="juice-reporter", description="Report coding CLI usage limits to a Juice server.")
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("setup", help="save server address, key and computer name")
    s.add_argument("--server", required=True)
    s.add_argument("--key", required=True)
    s.add_argument("--name", default="")
    s.add_argument("--interval", type=int, default=DEFAULT_INTERVAL)

    sub.add_parser("once", help="read all providers once and send the report")
    sub.add_parser("run", help="loop: report on interval and respond to refresh requests")
    sub.add_parser("status", help="show config and detected CLIs without printing the key")
    sub.add_parser("print", help="read all providers and print the JSON report without sending")

    ins = sub.add_parser("install-service", help="install as a user service (systemd or LaunchAgent)")
    ins.add_argument("--no-start", action="store_true")

    uni = sub.add_parser("uninstall-service", help="remove the user service")
    uni.add_argument("--no-stop", action="store_true")

    a = p.parse_args(argv)
    h = home_dir()

    if a.cmd == "setup":
        name = a.name.strip() or socket.gethostname().split(".")[0] or "This Computer"
        server = a.server.strip().rstrip("/")
        key = a.key.strip()
        if not key.startswith("juk_"):
            print("Warning: Juice API keys usually start with juk_.", file=sys.stderr)
        cfg = {
            "server": server,
            "key": key,
            "name": name,
            "interval": max(10, int(a.interval)),
            "providers": dict(DEFAULT_PROVIDERS),
            "custom": [],
            "binaries": {},
        }
        existing = read_json_file(config_path(h))
        if existing:
            for k in ("providers", "custom", "binaries"):
                if k in existing:
                    cfg[k] = existing[k]
        path = save_config(cfg, h)
        print(f"Saved {path} (mode 600) for {name} -> {server}")
        return 0

    if a.cmd == "install-service":
        for line in install_service(h, execute=not a.no_start):
            print(line)
        return 0

    if a.cmd == "uninstall-service":
        for line in uninstall_service(h, execute=not a.no_stop):
            print(line)
        return 0

    if a.cmd == "print":
        cfg = read_json_file(config_path(h)) or {"name": "", "providers": dict(DEFAULT_PROVIDERS), "custom": [], "binaries": {}}
        print(json.dumps(collect_report(cfg, h), indent=2))
        return 0

    if a.cmd == "status":
        cfg = load_config(h)
        key = str(cfg.get("key") or "")
        prefix = key[:8] + "…" if key else "(none)"
        print(f"Server:   {cfg.get('server')}")
        print(f"Computer: {cfg.get('name')}")
        print(f"Key:      {prefix}")
        print(f"Interval: {cfg.get('interval', DEFAULT_INTERVAL)}s")
        provs = cfg.get("providers") or DEFAULT_PROVIDERS
        bins = cfg.get("binaries") or {}
        for k, bname in (("claude", "claude"), ("codex", "codex"), ("gemini", "gemini"), ("antigravity", "agy")):
            on = "on" if provs.get(k, True) else "off"
            found = find_binary(bname, bins.get(k) or bins.get(bname), h) or "not found"
            print(f"  {k:12s} {on:3s}  {found}")
        customs = cfg.get("custom") or []
        if customs:
            print(f"  custom: {len(customs)} configured")
        return 0

    cfg = load_config(h)
    if a.cmd == "once":
        payload = collect_report(cfg, h)
        api = ApiClient(cfg["server"], cfg["key"])
        res = api.report(payload)
        for item in payload["readings"]:
            print(format_summary_line(item))
        print(f"Reported as computer {res.get('computer_id')} to {api.server}")
        return 0

    if a.cmd == "run":
        stop = threading.Event()

        def _handle(_signum, _frame):  # type: ignore[no-untyped-def]
            stop.set()

        signal.signal(signal.SIGINT, _handle)
        signal.signal(signal.SIGTERM, _handle)
        run_loop(cfg, home=h, stop=stop)
        return 0

    return 1


if __name__ == "__main__":
    sys.exit(main())
