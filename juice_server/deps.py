"""Request dependencies: who is calling and what their key may do."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from fastapi import Request

from .db import Actor, Forbidden, Unauthorized

COOKIE = "jus"
CSRF_HEADER = "x-juice"
CLIENT_HEADER = "x-juice-client"
ALLOWED_CLIENTS = ("web", "android", "mac", "reporter", "mcp", "api")


@dataclass(frozen=True)
class Ctx:
    user: dict[str, Any]
    token: dict[str, Any]
    client: str | None = None

    @property
    def uid(self) -> int:
        return self.user["id"]

    @property
    def scope(self) -> str:
        return self.token["scope"] if self.token["kind"] == "key" else "full"

    @property
    def key_id(self) -> int | None:
        return self.token["id"] if self.token["kind"] == "key" else None

    @property
    def key_name(self) -> str:
        return self.token["name"] if self.token["kind"] == "key" else ""

    @property
    def actor(self) -> Actor:
        via = self.client if self.client in ALLOWED_CLIENTS else None
        if self.token["kind"] == "key":
            default_via = "reporter" if self.scope == "reporter" else "api"
            return Actor(self.token["name"] or "API key", via or default_via)
        return Actor(self.user.get("name") or self.user["email"].split("@")[0], via or "web")


def bearer(request: Request) -> str | None:
    h = request.headers.get("authorization") or ""
    if h.lower().startswith("bearer "):
        return h[7:].strip()
    return request.cookies.get(COOKIE)


def signed_in(request: Request) -> Ctx:
    cached = getattr(request.state, "ctx", None)
    if cached:
        return cached
    got = request.app.state.auth.check(bearer(request))
    if not got:
        raise Unauthorized("Sign in first.")
    client = (request.headers.get(CLIENT_HEADER) or "").strip().lower() or None
    request.state.ctx = Ctx(got[0], got[1], client)
    return request.state.ctx


def current(request: Request) -> Ctx:
    """Any session or key except reporter keys, which only reach /report, /reporter/wait and /health."""
    c = signed_in(request)
    if c.scope == "reporter":
        raise Forbidden("A reporter key can only report usage.")
    return c


def need_full(request: Request) -> Ctx:
    c = current(request)
    if c.scope != "full":
        raise Forbidden("This API key is read-only.")
    return c


def need_reporter(request: Request) -> Ctx:
    c = signed_in(request)
    if c.scope not in ("reporter", "full"):
        raise Forbidden("Use a reporter or full key.")
    return c
