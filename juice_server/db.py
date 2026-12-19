"""SQLite storage (WAL), schema version and migrations, errors and small helpers."""

from __future__ import annotations

import json
import sqlite3
import threading
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterator

SCHEMA_VERSION = 1

SCHEMA = """
CREATE TABLE IF NOT EXISTS schema_version(version INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);

CREATE TABLE IF NOT EXISTS users(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  email TEXT UNIQUE NOT NULL,
  name TEXT NOT NULL DEFAULT '',
  password TEXT,
  role TEXT NOT NULL DEFAULT 'member',
  created_at REAL NOT NULL
);

CREATE TABLE IF NOT EXISTS tokens(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,                  -- session | key
  name TEXT NOT NULL DEFAULT '',
  prefix TEXT NOT NULL,
  hash TEXT UNIQUE NOT NULL,
  scope TEXT NOT NULL DEFAULT 'full',  -- full | read | reporter
  created_at REAL NOT NULL,
  last_used_at REAL,
  expires_at REAL
);
CREATE INDEX IF NOT EXISTS tokens_user ON tokens(user_id, kind);

CREATE TABLE IF NOT EXISTS settings(
  user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  low_percent REAL NOT NULL DEFAULT 20.0,
  empty_text TEXT NOT NULL DEFAULT 'Juice is over',
  default_cup TEXT NOT NULL DEFAULT 'tightest',
  show_accounts INTEGER NOT NULL DEFAULT 1,
  notify TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS computers(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  key_id INTEGER,
  key_name TEXT NOT NULL DEFAULT '',
  reported_name TEXT NOT NULL,
  name TEXT NOT NULL,
  os TEXT NOT NULL DEFAULT 'linux',
  client TEXT NOT NULL DEFAULT '',
  last_seen REAL,
  last_poll REAL,
  last_report REAL,
  refresh_requested_at REAL,
  online_state INTEGER NOT NULL DEFAULT 1,
  created_at REAL NOT NULL,
  deleted_at REAL
);
CREATE INDEX IF NOT EXISTS computers_user ON computers(user_id, deleted_at);
CREATE INDEX IF NOT EXISTS computers_key_name ON computers(key_id, reported_name);

CREATE TABLE IF NOT EXISTS glasses(
  id TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  computer_id INTEGER NOT NULL REFERENCES computers(id) ON DELETE CASCADE,
  provider_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  name TEXT NOT NULL,
  colors TEXT NOT NULL,
  garnish TEXT NOT NULL,
  account TEXT,
  plan TEXT,
  windows TEXT NOT NULL DEFAULT '[]',
  source TEXT NOT NULL DEFAULT '',
  from_last_session INTEGER NOT NULL DEFAULT 0,
  limit_reached INTEGER NOT NULL DEFAULT 0,
  installed INTEGER NOT NULL DEFAULT 1,
  fetched_at REAL,
  last_error TEXT,
  has_ever_had_windows INTEGER NOT NULL DEFAULT 0,
  error_since REAL,
  error_notified INTEGER NOT NULL DEFAULT 0,
  hidden INTEGER NOT NULL DEFAULT 0,
  sort_order INTEGER NOT NULL DEFAULT 0,
  cup TEXT,
  custom_name TEXT,
  last_state TEXT,
  last_event_type TEXT,
  was_empty INTEGER NOT NULL DEFAULT 0,
  low_armed INTEGER NOT NULL DEFAULT 1
);
CREATE INDEX IF NOT EXISTS glasses_user ON glasses(user_id, computer_id);

CREATE TABLE IF NOT EXISTS history(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  glass_id TEXT NOT NULL REFERENCES glasses(id) ON DELETE CASCADE,
  window_id TEXT NOT NULL,
  window_title TEXT NOT NULL,
  at REAL NOT NULL,
  percent_left REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS history_glass ON history(glass_id, window_id, at);
CREATE INDEX IF NOT EXISTS history_at ON history(at);

CREATE TABLE IF NOT EXISTS events(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  at REAL NOT NULL,
  type TEXT NOT NULL,
  glass_id TEXT,
  computer_id INTEGER,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  percent_left REAL,
  resets_at REAL
);
CREATE INDEX IF NOT EXISTS events_user ON events(user_id, id);

CREATE TABLE IF NOT EXISTS activity(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  at REAL NOT NULL,
  who TEXT NOT NULL,
  via TEXT NOT NULL,
  action TEXT NOT NULL,
  summary TEXT NOT NULL,
  undo TEXT,
  undone INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS activity_user ON activity(user_id, id);
"""

# Version n -> SQL that upgrades n-1 to n; each runs in one transaction.
MIGRATIONS: dict[int, str] = {}


class JuiceError(Exception):
    status = 400

    def __init__(self, detail: str):
        super().__init__(detail)
        self.detail = detail


class Invalid(JuiceError):
    status = 400


class Unauthorized(JuiceError):
    status = 401


class Forbidden(JuiceError):
    status = 403


class NotFound(JuiceError):
    status = 404


class Conflict(JuiceError):
    status = 409


class TooLarge(JuiceError):
    status = 413


class TooMany(JuiceError):
    status = 429


@dataclass(frozen=True)
class Actor:
    """Who made a change and how (web, android, mac, reporter, mcp, api, system)."""

    who: str
    via: str


SYSTEM = Actor("Juice", "system")


def iso(ts: float | None) -> str | None:
    if ts is None:
        return None
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_iso(value: str | float | int | None) -> float | None:
    if value is None or value == "":
        return None
    if isinstance(value, (int, float)):
        return float(value)
    s = str(value).strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(s)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.timestamp()
    except ValueError:
        return None


def jload(v: Any, default: Any = None) -> Any:
    if v is None or v == "":
        return default
    try:
        return json.loads(v)
    except (TypeError, ValueError):
        return default


def jdump(v: Any) -> str:
    return json.dumps(v, ensure_ascii=False, separators=(",", ":"))


class DB:
    def __init__(self, path: Path | str):
        self.path = str(path)
        self._local = threading.local()
        c = sqlite3.connect(self.path, timeout=30)
        c.execute("PRAGMA journal_mode=WAL")
        c.executescript(SCHEMA)
        row = c.execute("SELECT version FROM schema_version").fetchone()
        if row is None:
            c.execute("INSERT INTO schema_version(version) VALUES(1)")
            c.commit()
        for v in range((row[0] if row else 1) + 1, SCHEMA_VERSION + 1):
            c.executescript(f"BEGIN;\n{MIGRATIONS[v]}\nUPDATE schema_version SET version={v};\nCOMMIT;")
        c.close()

    def conn(self) -> sqlite3.Connection:
        c = getattr(self._local, "c", None)
        if c is None:
            c = sqlite3.connect(self.path, timeout=30, isolation_level=None, check_same_thread=False)
            c.row_factory = sqlite3.Row
            c.execute("PRAGMA foreign_keys=ON")
            c.execute("PRAGMA synchronous=NORMAL")
            c.execute("PRAGMA busy_timeout=30000")
            self._local.c = c
        return c

    def q(self, sql: str, args: tuple | list | dict = ()) -> list[dict[str, Any]]:
        return [dict(r) for r in self.conn().execute(sql, args).fetchall()]

    def one(self, sql: str, args: tuple | list | dict = ()) -> dict[str, Any] | None:
        r = self.conn().execute(sql, args).fetchone()
        return dict(r) if r else None

    def val(self, sql: str, args: tuple | list | dict = (), default: Any = None) -> Any:
        r = self.conn().execute(sql, args).fetchone()
        return r[0] if r and r[0] is not None else default

    def x(self, sql: str, args: tuple | list | dict = ()) -> sqlite3.Cursor:
        return self.conn().execute(sql, args)

    @contextmanager
    def tx(self) -> Iterator[sqlite3.Connection]:
        c = self.conn()
        if c.in_transaction:
            yield c
            return
        c.execute("BEGIN IMMEDIATE")
        try:
            yield c
            c.execute("COMMIT")
        except BaseException:
            c.execute("ROLLBACK")
            raise

    def meta(self, key: str, default: Any = None) -> Any:
        return jload(self.val("SELECT value FROM meta WHERE key=?", (key,)), default)

    def set_meta(self, key: str, value: Any) -> None:
        self.x(
            "INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            (key, jdump(value)),
        )
