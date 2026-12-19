"""Authentication, account profile and API key routes."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Request, Response
from pydantic import BaseModel

from .auth import Auth
from .db import Invalid, NotFound
from .deps import COOKIE, bearer, current, need_full

router = APIRouter(prefix="/api/v1")


class RegisterIn(BaseModel):
    email: str
    password: str
    name: str = ""


class LoginIn(BaseModel):
    email: str
    password: str


class MePatch(BaseModel):
    name: str | None = None
    password: str | None = None
    current_password: str | None = None


class KeyIn(BaseModel):
    name: str = ""
    scope: str = "full"


def _auth(request: Request) -> Auth:
    return request.app.state.auth


def _session(request: Request, response: Response, user: dict[str, Any]) -> dict[str, Any]:
    a = _auth(request)
    label = request.headers.get("user-agent", "")[:60] or "Browser"
    raw, _ = a.issue(user["id"], "session", label)
    response.set_cookie(
        COOKIE,
        raw,
        max_age=a.session_days * 86400,
        httponly=True,
        samesite="strict",
        path="/",
    )
    return {"token": raw, "user": Auth.user_out(user)}


@router.get("/auth/state")
def auth_state(request: Request) -> dict[str, Any]:
    a = _auth(request)
    signed = a.check(bearer(request)) is not None
    return {
        "has_owner": a.has_owner(),
        "registration_open": a.registration_open(),
        "signed_in": signed,
    }


@router.post("/auth/register")
def register(body: RegisterIn, request: Request, response: Response) -> dict[str, Any]:
    user = _auth(request).register(body.email, body.password, body.name)
    return _session(request, response, user)


@router.post("/auth/login")
def login(body: LoginIn, request: Request, response: Response) -> dict[str, Any]:
    ip = request.client.host if request.client else ""
    user = _auth(request).login(body.email, body.password, client_ip=ip)
    return _session(request, response, user)


@router.post("/auth/logout")
def logout(request: Request, response: Response) -> dict[str, Any]:
    c = current(request)
    if c.token["kind"] == "session":
        _auth(request).revoke(c.uid, c.token["id"])
    response.delete_cookie(COOKIE, path="/")
    return {"ok": True}


@router.post("/auth/logout-all")
def logout_all(request: Request, response: Response) -> dict[str, Any]:
    c = need_full(request)
    _auth(request).revoke_all(c.uid)
    response.delete_cookie(COOKIE, path="/")
    return {"ok": True}


@router.get("/me")
def get_me(request: Request) -> dict[str, Any]:
    return Auth.user_out(current(request).user)


@router.patch("/me")
def patch_me(body: MePatch, request: Request) -> dict[str, Any]:
    c = need_full(request)
    a = _auth(request)
    user = c.user
    if body.password is not None:
        if body.current_password is None:
            raise Invalid("Enter your current password.")
        keep = c.token["id"] if c.token["kind"] == "session" else None
        a.change_password(c.uid, body.current_password, body.password, keep)
    if body.name is not None:
        user = a.rename(c.uid, body.name)
    return Auth.user_out(user)


@router.get("/keys")
def list_keys(request: Request) -> list[dict[str, Any]]:
    c = current(request)
    return [Auth.key_out(t) for t in _auth(request).keys(c.uid)]


@router.post("/keys")
def create_key(body: KeyIn, request: Request) -> dict[str, Any]:
    c = need_full(request)
    raw, row = _auth(request).issue(c.uid, "key", body.name, body.scope)
    return {"key": Auth.key_out(row), "token": raw}


@router.delete("/keys/{key_id}")
def delete_key(key_id: int, request: Request) -> dict[str, Any]:
    c = need_full(request)
    if not _auth(request).revoke(c.uid, key_id, "key"):
        raise NotFound("No such key.")
    return {"ok": True}
