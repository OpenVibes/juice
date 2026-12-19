"""Core server state and operations: reporting, shelf, history, events, watcher, cleanup, settings, activity."""

from __future__ import annotations

import logging
import threading
import time
from typing import Any, Callable

from .bus import Bus
from .config import Config
from .db import DB, SYSTEM, Actor, Conflict, Invalid, NotFound, iso, jdump, jload, parse_iso
from .rules import (
    DEFAULT_NOTIFY,
    DEFAULT_SETTINGS,
    ERROR_EVENT_SECONDS,
    HISTORY_MAX_GAP,
    HISTORY_MIN_DELTA,
    ONLINE_SECONDS,
    VALID_CUPS,
    VALID_GARNISHES,
    VALID_KINDS,
    VALID_OS,
    clamp_pct,
    compute_state,
    compute_windows,
    event_copy,
    fmt_pct,
    format_refill,
    normalize_colors,
    normalize_windows,
    pick_cup,
)

log = logging.getLogger("juice")

MAX_READINGS = 40
SOFT_DELETE_DAYS = 30


class JuiceService:
    def __init__(
        self,
        db: DB,
        config: Config,
        bus: Bus,
        now: Callable[[], float] = time.time,
    ) -> None:
        self.db = db
        self.config = config
        self.bus = bus
        self.now = now
        self._stop = threading.Event()
        self._threads: list[threading.Thread] = []

    # ------------------------------------------------------------------ lifecycle

    def start(self) -> None:
        if self._threads:
            return
        self._stop.clear()
        for name, fn, interval in (
            ("juice-watcher", self.watch_once, self.config.watch_interval),
            ("juice-cleanup", self.cleanup_once, self.config.cleanup_interval),
        ):
            t = threading.Thread(target=self._loop, args=(name, fn, interval), daemon=True, name=name)
            t.start()
            self._threads.append(t)

    def stop(self) -> None:
        self._stop.set()
        for t in self._threads:
            t.join(timeout=2.0)
        self._threads.clear()

    def _loop(self, name: str, fn: Callable[[], None], interval: float) -> None:
        while not self._stop.wait(interval):
            try:
                fn()
            except Exception:
                log.exception("background task %s failed", name)

    # ------------------------------------------------------------------ settings

    def get_settings(self, user_id: int) -> dict[str, Any]:
        row = self.db.one("SELECT * FROM settings WHERE user_id=?", (user_id,))
        if not row:
            return {
                "low_percent": DEFAULT_SETTINGS["low_percent"],
                "empty_text": DEFAULT_SETTINGS["empty_text"],
                "default_cup": DEFAULT_SETTINGS["default_cup"],
                "show_accounts": DEFAULT_SETTINGS["show_accounts"],
                "notify": dict(DEFAULT_NOTIFY),
            }
        notify = dict(DEFAULT_NOTIFY)
        stored = jload(row["notify"], {})
        if isinstance(stored, dict):
            for k in DEFAULT_NOTIFY:
                if k in stored:
                    notify[k] = bool(stored[k])
        return {
            "low_percent": float(row["low_percent"]),
            "empty_text": str(row["empty_text"]),
            "default_cup": row["default_cup"] if row["default_cup"] in VALID_CUPS else "tightest",
            "show_accounts": bool(row["show_accounts"]),
            "notify": notify,
        }

    def patch_settings(self, user_id: int, actor: Actor, patch: dict[str, Any]) -> dict[str, Any]:
        before = self.get_settings(user_id)
        after = {
            "low_percent": before["low_percent"],
            "empty_text": before["empty_text"],
            "default_cup": before["default_cup"],
            "show_accounts": before["show_accounts"],
            "notify": dict(before["notify"]),
        }
        changed: list[str] = []
        if "low_percent" in patch and patch["low_percent"] is not None:
            v = float(patch["low_percent"])
            if not 1 <= v <= 90:
                raise Invalid("low_percent must be between 1 and 90.")
            after["low_percent"] = v
            changed.append(f"low threshold {fmt_pct(v)}")
        if "empty_text" in patch and patch["empty_text"] is not None:
            t = str(patch["empty_text"]).strip()
            if not t or len(t) > 60:
                raise Invalid("empty_text must be 1 to 60 characters.")
            after["empty_text"] = t
            changed.append(f"empty text “{t}”")
        if "default_cup" in patch and patch["default_cup"] is not None:
            c = str(patch["default_cup"]).strip()
            if c not in VALID_CUPS:
                raise Invalid("default_cup must be tightest, short or week.")
            after["default_cup"] = c
            changed.append(f"default cup {c}")
        if "show_accounts" in patch and patch["show_accounts"] is not None:
            after["show_accounts"] = bool(patch["show_accounts"])
            changed.append("show accounts " + ("on" if after["show_accounts"] else "off"))
        if "notify" in patch and patch["notify"] is not None:
            if not isinstance(patch["notify"], dict):
                raise Invalid("notify must be an object.")
            for k, v in patch["notify"].items():
                if k in DEFAULT_NOTIFY:
                    after["notify"][k] = bool(v)
            changed.append("notification preferences")
        self._save_settings(user_id, after)
        if changed:
            self._log_activity(
                user_id,
                actor,
                "settings.update",
                "Changed " + ", ".join(changed),
                {"kind": "settings", "before": before},
            )
            self._publish_shelf(user_id, None)
        return after

    def _save_settings(self, user_id: int, s: dict[str, Any]) -> None:
        self.db.x(
            "INSERT INTO settings(user_id,low_percent,empty_text,default_cup,show_accounts,notify) "
            "VALUES(?,?,?,?,?,?) ON CONFLICT(user_id) DO UPDATE SET "
            "low_percent=excluded.low_percent, empty_text=excluded.empty_text, "
            "default_cup=excluded.default_cup, show_accounts=excluded.show_accounts, notify=excluded.notify",
            (user_id, s["low_percent"], s["empty_text"], s["default_cup"], int(s["show_accounts"]), jdump(s["notify"])),
        )

    # ------------------------------------------------------------------ serialization

    def _computer_out(self, row: dict[str, Any], now: float) -> dict[str, Any]:
        last_seen = row["last_seen"]
        online = bool(last_seen is not None and (now - last_seen) <= ONLINE_SECONDS)
        return {
            "id": row["id"],
            "name": row["name"],
            "os": row["os"],
            "client": row["client"],
            "last_seen": iso(last_seen),
            "online": online,
            "key_name": row["key_name"],
        }

    def _glass_out(self, row: dict[str, Any], settings: dict[str, Any], now: float) -> dict[str, Any]:
        raw_windows = jload(row["windows"], [])
        windows = compute_windows(raw_windows, now)
        cup = row["cup"] if row["cup"] in VALID_CUPS else settings["default_cup"]
        limit_reached = bool(row["limit_reached"])
        pct, cup_win = pick_cup(windows, cup, limit_reached)
        installed = bool(row["installed"])
        has_ever = bool(row["has_ever_had_windows"])
        error = row["last_error"]
        fetched_at = row["fetched_at"]
        state = compute_state(
            installed=installed,
            has_ever_had_windows=has_ever,
            error=error,
            fetched_at=fetched_at,
            percent_left=pct,
            low_percent=settings["low_percent"],
            now=now,
        )
        return {
            "id": row["id"],
            "computer_id": row["computer_id"],
            "provider_id": row["provider_id"],
            "kind": row["kind"],
            "name": row["name"],
            "colors": jload(row["colors"], ["#FF6F91"]),
            "garnish": row["garnish"],
            "account": row["account"],
            "plan": row["plan"],
            "windows": windows,
            "cup": cup,
            "percent_left": pct,
            "cup_window": cup_win["id"] if cup_win else None,
            "resets_at": cup_win["resets_at"] if cup_win else None,
            "state": state,
            "error": error,
            "source": row["source"],
            "from_last_session": bool(row["from_last_session"]),
            "limit_reached": limit_reached,
            "installed": installed,
            "fetched_at": iso(fetched_at),
            "hidden": bool(row["hidden"]),
            "order": int(row["sort_order"]),
            "custom_name": row["custom_name"],
        }

    def _event_out(self, row: dict[str, Any]) -> dict[str, Any]:
        return {
            "id": row["id"],
            "at": iso(row["at"]),
            "type": row["type"],
            "glass_id": row["glass_id"],
            "computer_id": row["computer_id"],
            "title": row["title"],
            "body": row["body"],
            "percent_left": row["percent_left"],
            "resets_at": iso(row["resets_at"]),
        }

    # ------------------------------------------------------------------ bus helpers

    def _publish_shelf(self, user_id: int, computer_id: int | None) -> None:
        self.bus.publish({"event": "shelf", "user_id": user_id, "data": {"computer_id": computer_id}})

    def _publish_feed(self, user_id: int, event_out: dict[str, Any]) -> None:
        self.bus.publish({"event": "feed", "user_id": user_id, "data": event_out})

    def _emit_event(
        self,
        *,
        user_id: int,
        event_type: str,
        at: float,
        glass_id: str | None,
        computer_id: int | None,
        title: str,
        body: str,
        percent_left: float | None = None,
        resets_at: float | None = None,
    ) -> dict[str, Any]:
        eid = self.db.x(
            "INSERT INTO events(user_id,at,type,glass_id,computer_id,title,body,percent_left,resets_at) "
            "VALUES(?,?,?,?,?,?,?,?,?)",
            (user_id, at, event_type, glass_id, computer_id, title, body, percent_left, resets_at),
        ).lastrowid
        row = {
            "id": eid,
            "at": at,
            "type": event_type,
            "glass_id": glass_id,
            "computer_id": computer_id,
            "title": title,
            "body": body,
            "percent_left": percent_left,
            "resets_at": resets_at,
        }
        out = self._event_out(row)
        self._publish_feed(user_id, out)
        return out

    # ------------------------------------------------------------------ reporting

    def report(
        self,
        *,
        user_id: int,
        key_id: int | None,
        key_name: str,
        payload: dict[str, Any],
    ) -> dict[str, Any]:
        comp_in = payload.get("computer")
        if not isinstance(comp_in, dict):
            raise Invalid("Missing computer object.")
        reported_name = str(comp_in.get("name") or "").strip()[:80]
        if not reported_name:
            raise Invalid("computer.name is required.")
        os_name = str(comp_in.get("os") or "linux").strip().lower()
        if os_name not in VALID_OS:
            os_name = "linux"
        client = str(comp_in.get("client") or "").strip()[:80]

        readings = payload.get("readings")
        if not isinstance(readings, list):
            raise Invalid("readings must be a list.")
        if len(readings) > MAX_READINGS:
            raise Invalid(f"At most {MAX_READINGS} readings per report.")

        now = self.now()
        settings = self.get_settings(user_id)
        came_online_comp: dict[str, Any] | None = None
        new_events: list[dict[str, Any]] = []

        with self.db.tx():
            comp = self.db.one(
                "SELECT * FROM computers WHERE user_id=? AND key_id IS ? AND reported_name=? AND deleted_at IS NULL",
                (user_id, key_id, reported_name),
            )
            if comp is None:
                cid = self.db.x(
                    "INSERT INTO computers(user_id,key_id,key_name,reported_name,name,os,client,"
                    "last_seen,last_report,online_state,created_at) VALUES(?,?,?,?,?,?,?,?,?,1,?)",
                    (user_id, key_id, key_name, reported_name, reported_name, os_name, client, now, now, now),
                ).lastrowid
                comp = self.db.one("SELECT * FROM computers WHERE id=?", (cid,))
            else:
                was_offline = not bool(comp["online_state"])
                self.db.x(
                    "UPDATE computers SET os=?, client=?, key_name=?, last_seen=?, last_report=?, online_state=1 "
                    "WHERE id=?",
                    (os_name, client, key_name, now, now, comp["id"]),
                )
                comp = self.db.one("SELECT * FROM computers WHERE id=?", (comp["id"],))
                if was_offline:
                    came_online_comp = comp

            assert comp is not None
            cid = comp["id"]
            if came_online_comp is not None:
                t, b = event_copy(
                    "computer_online",
                    glass_name="",
                    computer_name=comp["name"],
                    cup_title=None,
                    percent_left=None,
                    resets_at=None,
                    error=None,
                    now=now,
                    tz_name=self.config.tz,
                )
                new_events.append(self._insert_event_in_tx(user_id, "computer_online", now, None, cid, t, b, None, None))

            for item in readings:
                if not isinstance(item, dict):
                    continue
                ev = self._apply_reading(user_id, comp, item, settings, now)
                new_events.extend(ev)

            read_now_pending = bool(
                comp["refresh_requested_at"] is not None
                and comp["last_report"] is not None
                and comp["refresh_requested_at"] > comp["last_report"]
            )

        self._publish_shelf(user_id, cid)
        for ev in new_events:
            self._publish_feed(user_id, ev)
        return {"ok": True, "computer_id": cid, "read_now_pending": read_now_pending}

    def _insert_event_in_tx(
        self,
        user_id: int,
        event_type: str,
        at: float,
        glass_id: str | None,
        computer_id: int | None,
        title: str,
        body: str,
        percent_left: float | None,
        resets_at: float | None,
    ) -> dict[str, Any]:
        eid = self.db.x(
            "INSERT INTO events(user_id,at,type,glass_id,computer_id,title,body,percent_left,resets_at) "
            "VALUES(?,?,?,?,?,?,?,?,?)",
            (user_id, at, event_type, glass_id, computer_id, title, body, percent_left, resets_at),
        ).lastrowid
        return self._event_out({
            "id": eid,
            "at": at,
            "type": event_type,
            "glass_id": glass_id,
            "computer_id": computer_id,
            "title": title,
            "body": body,
            "percent_left": percent_left,
            "resets_at": resets_at,
        })

    def _apply_reading(
        self,
        user_id: int,
        comp: dict[str, Any],
        item: dict[str, Any],
        settings: dict[str, Any],
        now: float,
    ) -> list[dict[str, Any]]:
        prov = item.get("provider") or {}
        rd = item.get("reading") or {}
        if not isinstance(prov, dict) or not isinstance(rd, dict):
            return []
        pid = str(prov.get("id") or "").strip()[:64]
        if not pid:
            return []
        kind = str(prov.get("kind") or "custom").strip().lower()
        if kind not in VALID_KINDS:
            kind = "custom"
        pname = str(prov.get("name") or pid).strip()[:80]
        colors = normalize_colors(prov.get("colors"))
        garnish = str(prov.get("garnish") or "none").strip()
        if garnish not in VALID_GARNISHES:
            garnish = "none"

        installed = bool(rd.get("installed", True))
        raw_windows = normalize_windows(rd.get("windows"))
        error_raw = rd.get("error")
        error = str(error_raw).strip()[:400] if error_raw else None
        source = str(rd.get("source") or "").strip()[:120]
        account = str(rd.get("account")).strip()[:160] if rd.get("account") else None
        plan = str(rd.get("plan")).strip()[:80] if rd.get("plan") else None
        from_last_session = bool(rd.get("from_last_session", False))
        limit_reached = bool(rd.get("limit_reached", False))
        fetched_ts = parse_iso(rd.get("fetched_at"))
        if fetched_ts is None or fetched_ts > now:
            fetched_ts = now

        gid = f"{comp['id']}:{pid}"
        existing = self.db.one("SELECT * FROM glasses WHERE id=?", (gid,))

        if existing is None:
            has_ever = len(raw_windows) > 0
            stored_windows = raw_windows
            stored_fetched = fetched_ts if (has_ever or not error) else fetched_ts
            error_since = None
            error_notified = 0
            if has_ever and error:
                error_since = now
            self.db.x(
                "INSERT INTO glasses(id,user_id,computer_id,provider_id,kind,name,colors,garnish,"
                "account,plan,windows,source,from_last_session,limit_reached,installed,fetched_at,"
                "last_error,has_ever_had_windows,error_since,error_notified,hidden,sort_order,cup,"
                "custom_name,last_state,last_event_type,was_empty,low_armed) "
                "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0,0,NULL,NULL,NULL,NULL,0,1)",
                (
                    gid, user_id, comp["id"], pid, kind, pname, jdump(colors), garnish,
                    account, plan, jdump(stored_windows), source, int(from_last_session),
                    int(limit_reached), int(installed), stored_fetched, error,
                    int(has_ever), error_since, error_notified,
                ),
            )
            row = self.db.one("SELECT * FROM glasses WHERE id=?", (gid,))
            assert row is not None
            prev_state = None
            prev_event_type = None
            was_empty = False
            low_armed = True
        else:
            prev_state = existing["last_state"]
            prev_event_type = existing["last_event_type"]
            was_empty = bool(existing["was_empty"])
            low_armed = bool(existing["low_armed"])
            has_ever = bool(existing["has_ever_had_windows"])
            error_notified = int(existing["error_notified"])
            error_since = existing["error_since"]

            keep_old_windows = bool(error) and len(raw_windows) == 0 and has_ever
            if keep_old_windows:
                stored_windows = jload(existing["windows"], [])
                stored_fetched = existing["fetched_at"]
                account = account if account is not None else existing["account"]
                plan = plan if plan is not None else existing["plan"]
                source = existing["source"] or source
                limit_reached = bool(existing["limit_reached"])
                from_last_session = bool(existing["from_last_session"])
            else:
                stored_windows = raw_windows
                if len(raw_windows) > 0:
                    has_ever = True
                stored_fetched = fetched_ts

            if not installed:
                error_since = None
            elif has_ever and error:
                if error_since is None:
                    error_since = now
            else:
                error_since = None

            self.db.x(
                "UPDATE glasses SET kind=?, name=?, colors=?, garnish=?, account=?, plan=?, windows=?, "
                "source=?, from_last_session=?, limit_reached=?, installed=?, fetched_at=?, last_error=?, "
                "has_ever_had_windows=?, error_since=? WHERE id=?",
                (
                    kind, pname, jdump(colors), garnish, account, plan, jdump(stored_windows),
                    source, int(from_last_session), int(limit_reached), int(installed),
                    stored_fetched, error, int(has_ever), error_since, gid,
                ),
            )
            row = self.db.one("SELECT * FROM glasses WHERE id=?", (gid,))
            assert row is not None

        # Record history points only for windows actually reported (not kept stale errors).
        if raw_windows and installed:
            computed_reported = compute_windows(raw_windows, fetched_ts)
            for w in computed_reported:
                self._maybe_record_history(user_id, gid, w["id"], w["title"], fetched_ts, w["percent_left"])

        # Evaluate state and events.
        windows = compute_windows(jload(row["windows"], []), now)
        cup = row["cup"] if row["cup"] in VALID_CUPS else settings["default_cup"]
        pct, cup_win = pick_cup(windows, cup, bool(row["limit_reached"]))
        state = compute_state(
            installed=bool(row["installed"]),
            has_ever_had_windows=bool(row["has_ever_had_windows"]),
            error=row["last_error"],
            fetched_at=row["fetched_at"],
            percent_left=pct,
            low_percent=settings["low_percent"],
            now=now,
        )
        display_name = row["custom_name"] or row["name"]
        cup_title = cup_win["title"] if cup_win else None
        resets_ts = parse_iso(cup_win["resets_at"]) if cup_win else None

        events: list[dict[str, Any]] = []
        low_pct = settings["low_percent"]

        def emit(ev_type: str) -> None:
            nonlocal prev_event_type
            if ev_type == prev_event_type:
                return
            t, b = event_copy(
                ev_type,
                glass_name=display_name,
                computer_name=comp["name"],
                cup_title=cup_title,
                percent_left=pct,
                resets_at=resets_ts,
                error=row["last_error"],
                now=now,
                tz_name=self.config.tz,
            )
            events.append(self._insert_event_in_tx(user_id, ev_type, now, gid, comp["id"], t, b, pct, resets_ts))
            prev_event_type = ev_type

        if bool(row["installed"]) and bool(row["has_ever_had_windows"]):
            # Recovered from a prolonged error (>30 min)
            if error is None and error_notified:
                emit("recovered")
                error_notified = 0
            elif error is not None and row["error_since"] is not None and (now - row["error_since"]) > ERROR_EVENT_SECONDS and not error_notified:
                emit("error")
                error_notified = 1

            # Refill / empty / low transitions
            if state == "empty":
                if prev_state is not None and prev_state != "empty":
                    emit("empty")
                was_empty = True
                low_armed = False
            elif pct is not None and pct >= low_pct and was_empty:
                emit("refilled")
                was_empty = False
                low_armed = True
            elif state == "low":
                if low_armed and prev_state is not None:
                    emit("low")
                    low_armed = False
            elif state == "ok":
                low_armed = True
        elif not bool(row["installed"]):
            error_notified = 0

        self.db.x(
            "UPDATE glasses SET last_state=?, last_event_type=?, was_empty=?, low_armed=?, error_notified=? WHERE id=?",
            (state, prev_event_type, int(was_empty), int(low_armed), int(error_notified), gid),
        )
        return events

    def _maybe_record_history(
        self, user_id: int, glass_id: str, window_id: str, window_title: str, at: float, percent_left: float
    ) -> None:
        last = self.db.one(
            "SELECT at, percent_left FROM history WHERE glass_id=? AND window_id=? ORDER BY at DESC, id DESC LIMIT 1",
            (glass_id, window_id),
        )
        if last is None:
            should_store = True
        else:
            delta = abs(percent_left - float(last["percent_left"]))
            gap = at - float(last["at"])
            should_store = delta >= HISTORY_MIN_DELTA or gap >= HISTORY_MAX_GAP
        if should_store:
            self.db.x(
                "INSERT INTO history(user_id,glass_id,window_id,window_title,at,percent_left) VALUES(?,?,?,?,?,?)",
                (user_id, glass_id, window_id, window_title, at, clamp_pct(percent_left)),
            )

    # ------------------------------------------------------------------ watcher & cleanup

    def watch_once(self) -> int:
        """Turn elapsed time into events (offline, reset refill, >30m error). Returns count emitted."""
        now = self.now()
        emitted: list[tuple[int, dict[str, Any]]] = []
        with self.db.tx():
            # Computers going offline
            comps = self.db.q("SELECT * FROM computers WHERE deleted_at IS NULL")
            comp_map = {c["id"]: c for c in comps}
            for c in comps:
                if c["online_state"] and c["last_seen"] is not None and (now - c["last_seen"]) > ONLINE_SECONDS:
                    self.db.x("UPDATE computers SET online_state=0 WHERE id=?", (c["id"],))
                    t, b = event_copy(
                        "computer_offline",
                        glass_name="",
                        computer_name=c["name"],
                        cup_title=None,
                        percent_left=None,
                        resets_at=None,
                        error=None,
                        now=now,
                        tz_name=self.config.tz,
                    )
                    ev = self._insert_event_in_tx(c["user_id"], "computer_offline", now, None, c["id"], t, b, None, None)
                    emitted.append((c["user_id"], ev))

            # Glasses: reset-based refills and >30m errors
            glasses = self.db.q(
                "SELECT g.* FROM glasses g JOIN computers c ON g.computer_id=c.id "
                "WHERE c.deleted_at IS NULL AND g.installed=1 AND g.has_ever_had_windows=1"
            )
            settings_cache: dict[int, dict[str, Any]] = {}
            for g in glasses:
                uid = g["user_id"]
                if uid not in settings_cache:
                    settings_cache[uid] = self.get_settings(uid)
                settings = settings_cache[uid]
                comp = comp_map.get(g["computer_id"])
                if not comp:
                    continue
                windows = compute_windows(jload(g["windows"], []), now)
                cup = g["cup"] if g["cup"] in VALID_CUPS else settings["default_cup"]
                pct, cup_win = pick_cup(windows, cup, bool(g["limit_reached"]))
                display_name = g["custom_name"] or g["name"]
                cup_title = cup_win["title"] if cup_win else None
                resets_ts = parse_iso(cup_win["resets_at"]) if cup_win else None
                prev_event_type = g["last_event_type"]
                was_empty = bool(g["was_empty"])
                low_armed = bool(g["low_armed"])
                error_notified = int(g["error_notified"])
                changed = False

                def emit_g(ev_type: str) -> None:
                    nonlocal prev_event_type, changed
                    if ev_type == prev_event_type:
                        return
                    t, b = event_copy(
                        ev_type,
                        glass_name=display_name,
                        computer_name=comp["name"],
                        cup_title=cup_title,
                        percent_left=pct,
                        resets_at=resets_ts,
                        error=g["last_error"],
                        now=now,
                        tz_name=self.config.tz,
                    )
                    ev = self._insert_event_in_tx(uid, ev_type, now, g["id"], comp["id"], t, b, pct, resets_ts)
                    emitted.append((uid, ev))
                    prev_event_type = ev_type
                    changed = True

                # Reset passed while empty -> refilled without a new report
                if was_empty and pct is not None and pct >= settings["low_percent"]:
                    emit_g("refilled")
                    was_empty = False
                    low_armed = True
                    changed = True

                # Failing for > 30 minutes -> error event
                if (
                    g["last_error"]
                    and g["error_since"] is not None
                    and (now - g["error_since"]) > ERROR_EVENT_SECONDS
                    and not error_notified
                ):
                    emit_g("error")
                    error_notified = 1
                    changed = True

                if changed:
                    self.db.x(
                        "UPDATE glasses SET last_event_type=?, was_empty=?, low_armed=?, error_notified=? WHERE id=?",
                        (prev_event_type, int(was_empty), int(low_armed), int(error_notified), g["id"]),
                    )

        for uid, ev in emitted:
            self._publish_feed(uid, ev)
        return len(emitted)

    def cleanup_once(self) -> dict[str, int]:
        now = self.now()
        hist_cutoff = now - self.config.history_days * 86400
        del_cutoff = now - SOFT_DELETE_DAYS * 86400
        with self.db.tx():
            h = self.db.x("DELETE FROM history WHERE at < ?", (hist_cutoff,)).rowcount
            c = self.db.x("DELETE FROM computers WHERE deleted_at IS NOT NULL AND deleted_at < ?", (del_cutoff,)).rowcount
            t = self.db.x("DELETE FROM tokens WHERE expires_at IS NOT NULL AND expires_at < ?", (now,)).rowcount
        return {"history": h, "computers": c, "tokens": t}

    # ------------------------------------------------------------------ reporter wait / refresh

    def record_poll(self, user_id: int, key_id: int | None, computer_name: str) -> dict[str, Any] | None:
        """Update last_seen/last_poll for a polling computer and return its row (if known)."""
        now = self.now()
        with self.db.tx():
            comp = self.db.one(
                "SELECT * FROM computers WHERE user_id=? AND key_id IS ? AND reported_name=? AND deleted_at IS NULL",
                (user_id, key_id, computer_name),
            )
            if comp is None:
                return None
            was_offline = not bool(comp["online_state"])
            self.db.x(
                "UPDATE computers SET last_seen=?, last_poll=?, online_state=1 WHERE id=?",
                (now, now, comp["id"]),
            )
            comp = self.db.one("SELECT * FROM computers WHERE id=?", (comp["id"],))
            ev = None
            if was_offline and comp is not None:
                t, b = event_copy(
                    "computer_online",
                    glass_name="",
                    computer_name=comp["name"],
                    cup_title=None,
                    percent_left=None,
                    resets_at=None,
                    error=None,
                    now=now,
                    tz_name=self.config.tz,
                )
                ev = self._insert_event_in_tx(user_id, "computer_online", now, None, comp["id"], t, b, None, None)
        if ev is not None:
            self._publish_feed(user_id, ev)
        return comp

    def is_read_now_pending(self, comp: dict[str, Any] | None) -> bool:
        if comp is None or comp["refresh_requested_at"] is None:
            return False
        if comp["last_report"] is None:
            return True
        return float(comp["refresh_requested_at"]) > float(comp["last_report"])

    def request_refresh(self, user_id: int, actor: Actor, computer_id: int | None = None) -> list[int]:
        now = self.now()
        if computer_id is not None:
            comp = self.db.one(
                "SELECT * FROM computers WHERE id=? AND user_id=? AND deleted_at IS NULL",
                (computer_id, user_id),
            )
            if not comp:
                raise NotFound("No such computer.")
            targets = [comp]
        else:
            targets = self.db.q(
                "SELECT * FROM computers WHERE user_id=? AND deleted_at IS NULL ORDER BY name",
                (user_id,),
            )
        asked: list[int] = []
        with self.db.tx():
            for c in targets:
                self.db.x("UPDATE computers SET refresh_requested_at=? WHERE id=?", (now, c["id"]))
                asked.append(c["id"])
        if asked:
            label = targets[0]["name"] if len(targets) == 1 else f"{len(asked)} computers"
            self._log_activity(user_id, actor, "refresh", f"Requested refresh for {label}", None)
            self.bus.publish({"event": "refresh", "user_id": user_id, "data": {"asked": asked}})
        return asked

    # ------------------------------------------------------------------ reads

    def shelf(self, user_id: int) -> dict[str, Any]:
        now = self.now()
        settings = self.get_settings(user_id)
        comps = self.db.q(
            "SELECT * FROM computers WHERE user_id=? AND deleted_at IS NULL ORDER BY LOWER(name), id",
            (user_id,),
        )
        glasses = self.db.q(
            "SELECT g.* FROM glasses g JOIN computers c ON g.computer_id=c.id "
            "WHERE g.user_id=? AND c.deleted_at IS NULL ORDER BY g.sort_order, LOWER(COALESCE(g.custom_name, g.name)), g.id",
            (user_id,),
        )
        by_comp: dict[int, list[dict[str, Any]]] = {}
        for g in glasses:
            by_comp.setdefault(g["computer_id"], []).append(self._glass_out(g, settings, now))
        out_comps = []
        for c in comps:
            co = self._computer_out(c, now)
            co["glasses"] = by_comp.get(c["id"], [])
            out_comps.append(co)
        return {"computers": out_comps, "settings": settings, "now": iso(now)}

    def get_glass(self, user_id: int, glass_id: str) -> dict[str, Any]:
        now = self.now()
        row = self.db.one(
            "SELECT g.* FROM glasses g JOIN computers c ON g.computer_id=c.id "
            "WHERE g.id=? AND g.user_id=? AND c.deleted_at IS NULL",
            (glass_id, user_id),
        )
        if not row:
            raise NotFound("No such glass.")
        comp = self.db.one("SELECT * FROM computers WHERE id=?", (row["computer_id"],))
        assert comp is not None
        out = self._glass_out(row, self.get_settings(user_id), now)
        out["computer"] = self._computer_out(comp, now)
        return out

    def glass_history(self, user_id: int, glass_id: str, hours: int = 24) -> dict[str, Any]:
        row = self.db.one(
            "SELECT g.* FROM glasses g JOIN computers c ON g.computer_id=c.id "
            "WHERE g.id=? AND g.user_id=? AND c.deleted_at IS NULL",
            (glass_id, user_id),
        )
        if not row:
            raise NotFound("No such glass.")
        hours = max(1, min(720, int(hours)))
        cutoff = self.now() - hours * 3600
        pts = self.db.q(
            "SELECT window_id, window_title, at, percent_left FROM history "
            "WHERE glass_id=? AND user_id=? AND at>=? ORDER BY at ASC, id ASC",
            (glass_id, user_id, cutoff),
        )
        grouped: dict[str, dict[str, Any]] = {}
        for p in pts:
            wid = p["window_id"]
            if wid not in grouped:
                grouped[wid] = {"id": wid, "title": p["window_title"], "points": []}
            grouped[wid]["points"].append({"at": iso(p["at"]), "percent_left": float(p["percent_left"])})
        return {"windows": list(grouped.values())}

    def feed(self, user_id: int, since: int | None = None, limit: int = 50) -> dict[str, Any]:
        limit = max(1, min(200, int(limit)))
        if since is None:
            rows = self.db.q(
                "SELECT * FROM events WHERE user_id=? ORDER BY id DESC LIMIT ?",
                (user_id, limit),
            )
            rows.reverse()
            cursor = rows[-1]["id"] if rows else int(self.db.val("SELECT MAX(id) FROM events WHERE user_id=?", (user_id,), default=0))
        else:
            rows = self.db.q(
                "SELECT * FROM events WHERE user_id=? AND id>? ORDER BY id ASC LIMIT ?",
                (user_id, int(since), limit),
            )
            cursor = rows[-1]["id"] if rows else int(since)
        return {"events": [self._event_out(r) for r in rows], "cursor": cursor}

    # ------------------------------------------------------------------ mutations

    def patch_glass(self, user_id: int, actor: Actor, glass_id: str, patch: dict[str, Any]) -> dict[str, Any]:
        row = self.db.one(
            "SELECT g.* FROM glasses g JOIN computers c ON g.computer_id=c.id "
            "WHERE g.id=? AND g.user_id=? AND c.deleted_at IS NULL",
            (glass_id, user_id),
        )
        if not row:
            raise NotFound("No such glass.")
        before = {
            "hidden": int(row["hidden"]),
            "sort_order": int(row["sort_order"]),
            "cup": row["cup"],
            "custom_name": row["custom_name"],
        }
        new_hidden = before["hidden"]
        new_order = before["sort_order"]
        new_cup = before["cup"]
        new_custom = before["custom_name"]
        notes: list[str] = []

        if "hidden" in patch and patch["hidden"] is not None:
            new_hidden = int(bool(patch["hidden"]))
            notes.append("hidden" if new_hidden else "shown")
        if "order" in patch and patch["order"] is not None:
            new_order = int(patch["order"])
            notes.append(f"order {new_order}")
        if "cup" in patch:
            c = patch["cup"]
            if c is None:
                new_cup = None
                notes.append("cup reset to default")
            elif c in VALID_CUPS:
                new_cup = c
                notes.append(f"cup {c}")
            else:
                raise Invalid("cup must be tightest, short or week.")
        if "custom_name" in patch:
            cn = patch["custom_name"]
            if cn is None or str(cn).strip() == "":
                new_custom = None
                notes.append("name reset")
            else:
                new_custom = str(cn).strip()[:80]
                notes.append(f"renamed to {new_custom}")

        self.db.x(
            "UPDATE glasses SET hidden=?, sort_order=?, cup=?, custom_name=? WHERE id=?",
            (new_hidden, new_order, new_cup, new_custom, glass_id),
        )
        if notes:
            self._log_activity(
                user_id,
                actor,
                "glass.update",
                f"Updated {row['custom_name'] or row['name']}: " + ", ".join(notes),
                {"kind": "glass", "glass_id": glass_id, "before": before},
            )
            self._publish_shelf(user_id, row["computer_id"])
        updated = self.db.one("SELECT * FROM glasses WHERE id=?", (glass_id,))
        assert updated is not None
        return self._glass_out(updated, self.get_settings(user_id), self.now())

    def patch_computer(self, user_id: int, actor: Actor, computer_id: int, name: str) -> dict[str, Any]:
        comp = self.db.one(
            "SELECT * FROM computers WHERE id=? AND user_id=? AND deleted_at IS NULL",
            (computer_id, user_id),
        )
        if not comp:
            raise NotFound("No such computer.")
        new_name = (name or "").strip()[:80]
        if not new_name:
            raise Invalid("Enter a name for the computer.")
        old_name = comp["name"]
        self.db.x("UPDATE computers SET name=? WHERE id=?", (new_name, computer_id))
        if new_name != old_name:
            self._log_activity(
                user_id,
                actor,
                "computer.rename",
                f"Renamed computer {old_name} to {new_name}",
                {"kind": "computer_rename", "computer_id": computer_id, "before_name": old_name},
            )
            self._publish_shelf(user_id, computer_id)
        updated = self.db.one("SELECT * FROM computers WHERE id=?", (computer_id,))
        assert updated is not None
        return self._computer_out(updated, self.now())

    def delete_computer(self, user_id: int, actor: Actor, computer_id: int) -> None:
        comp = self.db.one(
            "SELECT * FROM computers WHERE id=? AND user_id=? AND deleted_at IS NULL",
            (computer_id, user_id),
        )
        if not comp:
            raise NotFound("No such computer.")
        self.db.x("UPDATE computers SET deleted_at=? WHERE id=?", (self.now(), computer_id))
        self._log_activity(
            user_id,
            actor,
            "computer.delete",
            f"Removed computer {comp['name']}",
            {"kind": "computer_delete", "computer_id": computer_id},
        )
        self._publish_shelf(user_id, computer_id)

    # ------------------------------------------------------------------ activity & undo

    def _log_activity(
        self,
        user_id: int,
        actor: Actor,
        action: str,
        summary: str,
        undo: dict[str, Any] | None,
    ) -> int:
        return int(
            self.db.x(
                "INSERT INTO activity(user_id,at,who,via,action,summary,undo,undone) VALUES(?,?,?,?,?,?,?,0)",
                (user_id, self.now(), actor.who, actor.via, action, summary, jdump(undo) if undo else None),
            ).lastrowid
        )

    def activity(self, user_id: int, limit: int = 50) -> list[dict[str, Any]]:
        limit = max(1, min(200, int(limit)))
        rows = self.db.q(
            "SELECT * FROM activity WHERE user_id=? ORDER BY id DESC LIMIT ?",
            (user_id, limit),
        )
        return [
            {
                "id": r["id"],
                "at": iso(r["at"]),
                "who": r["who"],
                "via": r["via"],
                "action": r["action"],
                "summary": r["summary"],
                "undoable": bool(r["undo"] and not r["undone"]),
            }
            for r in rows
        ]

    def undo(self, user_id: int, actor: Actor, activity_id: int) -> dict[str, Any]:
        row = self.db.one("SELECT * FROM activity WHERE id=? AND user_id=?", (activity_id, user_id))
        if not row:
            raise NotFound("No such activity entry.")
        if row["undone"]:
            raise Conflict("That change was already undone.")
        payload = jload(row["undo"])
        if not payload:
            raise Invalid("That change can't be undone.")
        kind = payload.get("kind")
        comp_id: int | None = None
        if kind == "glass":
            gid = payload["glass_id"]
            b = payload["before"]
            g = self.db.one("SELECT * FROM glasses WHERE id=? AND user_id=?", (gid, user_id))
            if not g:
                raise NotFound("That glass no longer exists.")
            self.db.x(
                "UPDATE glasses SET hidden=?, sort_order=?, cup=?, custom_name=? WHERE id=?",
                (b["hidden"], b["sort_order"], b["cup"], b["custom_name"], gid),
            )
            comp_id = g["computer_id"]
        elif kind == "computer_rename":
            cid = payload["computer_id"]
            c = self.db.one("SELECT * FROM computers WHERE id=? AND user_id=? AND deleted_at IS NULL", (cid, user_id))
            if not c:
                raise NotFound("That computer no longer exists.")
            self.db.x("UPDATE computers SET name=? WHERE id=?", (payload["before_name"], cid))
            comp_id = cid
        elif kind == "computer_delete":
            cid = payload["computer_id"]
            c = self.db.one("SELECT * FROM computers WHERE id=? AND user_id=?", (cid, user_id))
            if not c:
                raise NotFound("That computer is no longer recoverable.")
            self.db.x("UPDATE computers SET deleted_at=NULL WHERE id=?", (cid,))
            comp_id = cid
        elif kind == "settings":
            self._save_settings(user_id, payload["before"])
        else:
            raise Invalid("That change can't be undone.")

        self.db.x("UPDATE activity SET undone=1 WHERE id=?", (activity_id,))
        self._log_activity(user_id, actor, "undo", f"Undid: {row['summary']}", None)
        self._publish_shelf(user_id, comp_id)
        return {"ok": True}

    # ------------------------------------------------------------------ helper for MCP / formatting

    def find_glass(self, user_id: int, name_or_id: str, computer: str | None = None) -> dict[str, Any]:
        needle = (name_or_id or "").strip()
        if not needle:
            raise Invalid("Give a glass name or id.")
        shelf = self.shelf(user_id)
        comp_filter = (computer or "").strip().lower()
        matches: list[tuple[dict[str, Any], dict[str, Any]]] = []
        for c in shelf["computers"]:
            if comp_filter and comp_filter not in c["name"].lower() and str(c["id"]) != comp_filter:
                continue
            for g in c["glasses"]:
                if g["id"] == needle:
                    out = dict(g)
                    out["computer"] = {k: v for k, v in c.items() if k != "glasses"}
                    return out
                label = (g["custom_name"] or g["name"]).lower()
                if label == needle.lower() or g["provider_id"].lower() == needle.lower() or g["kind"].lower() == needle.lower():
                    matches.append((c, g))
        if not matches:
            for c in shelf["computers"]:
                if comp_filter and comp_filter not in c["name"].lower():
                    continue
                for g in c["glasses"]:
                    label = (g["custom_name"] or g["name"]).lower()
                    if needle.lower() in label or needle.lower() in g["id"].lower():
                        matches.append((c, g))
        if not matches:
            raise NotFound(f"No glass matching “{needle}”.")
        if len(matches) > 1:
            names = ", ".join(f"{g['custom_name'] or g['name']} on {c['name']} ({g['id']})" for c, g in matches[:5])
            raise Invalid(f"More than one glass matched “{needle}”: {names}. Pass computer or id.")
        c, g = matches[0]
        out = dict(g)
        out["computer"] = {k: v for k, v in c.items() if k != "glasses"}
        return out

    def format_glass_line(self, g: dict[str, Any], comp_name: str, now: float) -> str:
        name = g["custom_name"] or g["name"]
        acct = f" ({g['account']})" if g.get("account") else ""
        if g["state"] == "missing":
            return f"{comp_name} · {name}{acct}: not installed"
        if g["state"] == "error":
            return f"{comp_name} · {name}{acct}: error ({g.get('error') or 'unknown'})"
        pct = fmt_pct(g.get("percent_left"))
        win_title = next((w["title"] for w in g["windows"] if w["id"] == g.get("cup_window")), g.get("cup_window") or "")
        refill = format_refill(parse_iso(g.get("resets_at")), now, self.config.tz)
        parts = [f"{comp_name} · {name}{acct}: {pct} left"]
        if win_title:
            parts.append(win_title)
        if refill:
            parts.append(refill)
        if g["state"] == "stale":
            parts.append("stale")
        return " · ".join(parts)
