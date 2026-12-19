"""Server configuration from JUICE_* environment variables."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path


@dataclass
class Config:
    data: Path = Path("/data")
    host: str = "0.0.0.0"
    port: int = 8980
    tz: str = "UTC"
    registration: str = "closed"
    public_url: str = ""
    history_days: int = 30
    session_days: int = 30
    # Knobs for tests and demo (not read from env).
    run_background: bool = True
    watch_interval: float = 60.0
    cleanup_interval: float = 3600.0
    sse_ping: float = 20.0
    demo: bool = False
    demo_tick: bool = True

    @classmethod
    def from_env(cls) -> "Config":
        cfg = cls()
        for name in ("data", "host", "port", "tz", "registration", "public_url", "history_days", "session_days"):
            raw = os.getenv("JUICE_" + name.upper())
            if raw is not None and raw != "":
                setattr(cfg, name, type(getattr(cfg, name))(raw))
        cfg.registration = cfg.registration.lower()
        return cfg
