"""Pure rules for window freshness, cup selection, glass state, and feed event text."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from .db import iso, parse_iso

VALID_CUPS = ("tightest", "short", "week")
VALID_GARNISHES = ("citrusWheel", "mint", "berries", "starFruit", "lemonWedge", "cherry", "none")
VALID_KINDS = ("claude", "codex", "gemini", "antigravity", "opencode", "custom")
VALID_OS = ("macos", "linux", "windows")

ONLINE_SECONDS = 15 * 60
STALE_SECONDS = 30 * 60
ERROR_EVENT_SECONDS = 30 * 60
HISTORY_MIN_DELTA = 1.0
HISTORY_MAX_GAP = 15 * 60

DEFAULT_NOTIFY = {
    "empty": True,
    "refilled": True,
    "low": False,
    "error": False,
    "offline": False,
}

DEFAULT_SETTINGS = {
    "low_percent": 20.0,
    "empty_text": "Juice is over",
    "default_cup": "tightest",
    "show_accounts": True,
    "notify": dict(DEFAULT_NOTIFY),
}


def clamp_pct(value: float) -> float:
    return max(0.0, min(100.0, float(value)))


def clean_color(c: str) -> str:
    s = (c or "").strip()
    if s.startswith("#") and len(s) in (4, 7):
        try:
            int(s[1:], 16)
            return s.upper()
        except ValueError:
            pass
    return "#FF6F91"


def normalize_colors(colors: list[str] | None) -> list[str]:
    cleaned = [clean_color(c) for c in (colors or []) if isinstance(c, str) and c.strip()][:2]
    return cleaned or ["#FF6F91"]


def normalize_windows(raw: list[dict[str, Any]] | None) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    for w in raw or []:
        if not isinstance(w, dict):
            continue
        wid = str(w.get("id") or "").strip()
        if not wid:
            continue
        title = str(w.get("title") or wid).strip()[:80]
        try:
            used = clamp_pct(float(w.get("used_percent", 0.0)))
        except (TypeError, ValueError):
            continue
        resets_ts = parse_iso(w.get("resets_at"))
        mins_raw = w.get("window_minutes")
        mins: int | None
        try:
            mins = int(mins_raw) if mins_raw is not None else None
        except (TypeError, ValueError):
            mins = None
        out.append({
            "id": wid,
            "title": title,
            "used_percent": used,
            "resets_at": iso(resets_ts) if resets_ts is not None else None,
            "window_minutes": mins,
        })
    return out


def compute_windows(raw_windows: list[dict[str, Any]], now: float) -> list[dict[str, Any]]:
    """Apply the freshness rule: a window whose resets_at is in the past counts as 100% left (0% used)."""
    out: list[dict[str, Any]] = []
    for w in raw_windows:
        reset_ts = parse_iso(w.get("resets_at"))
        if reset_ts is not None and reset_ts <= now:
            used = 0.0
        else:
            used = clamp_pct(float(w.get("used_percent", 0.0)))
        left = round(100.0 - used, 2)
        out.append({
            "id": w["id"],
            "title": w["title"],
            "used_percent": round(used, 2),
            "percent_left": left,
            "resets_at": iso(reset_ts) if reset_ts is not None else None,
            "window_minutes": w.get("window_minutes"),
        })
    return out


def pick_cup(
    windows: list[dict[str, Any]], cup: str, limit_reached: bool
) -> tuple[float | None, dict[str, Any] | None]:
    """Pick the window shown by the glass and return (percent_left, window)."""
    if not windows:
        return None, None
    if cup not in VALID_CUPS:
        cup = "tightest"
    tightest = min(windows, key=lambda w: w["percent_left"])
    picked: dict[str, Any] | None = None
    if cup == "short":
        picked = next(
            (w for w in windows if w["id"] == "short" or (w.get("window_minutes") is not None and w["window_minutes"] <= 720)),
            None,
        )
    elif cup == "week":
        picked = next((w for w in windows if w["id"] in ("week", "seven_day")), None)
        if picked is None:
            picked = next(
                (w for w in windows if w.get("window_minutes") is not None and w["window_minutes"] >= 5000),
                None,
            )
    chosen = picked or tightest
    pct = float(chosen["percent_left"])
    if limit_reached and cup == "tightest":
        pct = 0.0
    return clamp_pct(pct), chosen


def compute_state(
    *,
    installed: bool,
    has_ever_had_windows: bool,
    error: str | None,
    fetched_at: float | None,
    percent_left: float | None,
    low_percent: float,
    now: float,
) -> str:
    if not installed:
        return "missing"
    if not has_ever_had_windows:
        return "error"
    if (fetched_at is not None and now - fetched_at > STALE_SECONDS) or bool(error):
        return "stale"
    if percent_left is not None and percent_left <= 0.5:
        return "empty"
    if percent_left is not None and percent_left < low_percent:
        return "low"
    return "ok"


def _tz(name: str) -> timezone | ZoneInfo:
    try:
        return ZoneInfo(name or "UTC")
    except (ZoneInfoNotFoundError, KeyError, ValueError):
        return timezone.utc


def format_refill(resets_at: float | None, now: float, tz_name: str = "UTC") -> str | None:
    if resets_at is None:
        return None
    diff = resets_at - now
    if diff <= 0:
        return "refills now"
    if diff >= 86400:
        days = max(1, round(diff / 86400))
        return "refills in 1 day" if days == 1 else f"refills in {days} days"
    local = datetime.fromtimestamp(resets_at, _tz(tz_name))
    return f"refills at {local.strftime('%H:%M')}"


def fmt_pct(pct: float | None) -> str:
    if pct is None:
        return "—"
    if abs(pct - round(pct)) < 0.05:
        return f"{int(round(pct))}%"
    return f"{pct:.1f}%"


def event_copy(
    event_type: str,
    *,
    glass_name: str,
    computer_name: str,
    cup_title: str | None,
    percent_left: float | None,
    resets_at: float | None,
    error: str | None,
    now: float,
    tz_name: str = "UTC",
) -> tuple[str, str]:
    win = f"{cup_title} window" if cup_title else "Usage"
    refill = format_refill(resets_at, now, tz_name)
    if event_type == "empty":
        title = f"{glass_name} on {computer_name} is out of juice"
        body = f"{win} · {refill}" if refill else win
        return title, body
    if event_type == "refilled":
        title = f"{glass_name} on {computer_name} refilled"
        body = f"{win} · {fmt_pct(percent_left)} left"
        return title, body
    if event_type == "low":
        title = f"{glass_name} on {computer_name} is running low"
        parts = [win, f"{fmt_pct(percent_left)} left"]
        if refill:
            parts.append(refill)
        return title, " · ".join(parts)
    if event_type == "error":
        title = f"Can't read {glass_name} on {computer_name}"
        short = (error or "Latest read failed.").strip().splitlines()[0][:180]
        return title, short
    if event_type == "recovered":
        title = f"{glass_name} on {computer_name} is back"
        body = f"{win} · {fmt_pct(percent_left)} left"
        return title, body
    if event_type == "computer_offline":
        return f"{computer_name} went offline", "No report in 15 minutes"
    if event_type == "computer_online":
        return f"{computer_name} is back online", "Connected again"
    return f"{glass_name} on {computer_name}", event_type
