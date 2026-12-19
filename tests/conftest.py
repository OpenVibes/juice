"""Shared fixtures for Juice server and reporter tests."""

from __future__ import annotations

from pathlib import Path
from typing import Any

import pytest
from fastapi.testclient import TestClient

from juice_server.app import create_app
from juice_server.config import Config
from juice_server.db import iso

CSRF = {"X-Juice": "1"}


class Clock:
    def __init__(self, start: float = 1_766_200_000.0) -> None:  # 2025-12-20T03:06:40Z
        self.t = float(start)

    def __call__(self) -> float:
        return self.t

    def advance(self, seconds: float) -> float:
        self.t += float(seconds)
        return self.t

    def iso(self, offset: float = 0.0) -> str:
        val = iso(self.t + offset)
        assert val is not None
        return val


@pytest.fixture
def clock() -> Clock:
    return Clock()


def make_app(tmp_path: Path, clock: Clock, **overrides: Any):
    cfg = Config(
        data=tmp_path / "data",
        run_background=False,
        sse_ping=0.2,
        **overrides,
    )
    return create_app(cfg, now=clock)


@pytest.fixture
def app(tmp_path: Path, clock: Clock):
    return make_app(tmp_path, clock)


@pytest.fixture
def client(app):
    with TestClient(app) as c:
        yield c


def register(client: TestClient, email: str = "maya@example.com", password: str = "strong-pass-1", name: str = "Maya") -> dict[str, Any]:
    r = client.post("/api/v1/auth/register", json={"email": email, "password": password, "name": name})
    assert r.status_code == 200, r.text
    return r.json()


def make_key(client: TestClient, token: str, name: str, scope: str) -> dict[str, Any]:
    r = client.post(
        "/api/v1/keys",
        json={"name": name, "scope": scope},
        headers={"Authorization": f"Bearer {token}"},
    )
    assert r.status_code == 200, r.text
    return r.json()


def bearer(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def post_report(client: TestClient, token: str, computer: str, readings: list[dict[str, Any]], os_name: str = "linux") -> dict[str, Any]:
    r = client.post(
        "/api/v1/report",
        json={"computer": {"name": computer, "os": os_name, "client": "test 0.2.0"}, "readings": readings},
        headers=bearer(token),
    )
    assert r.status_code == 200, r.text
    return r.json()
