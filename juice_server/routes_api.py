"""REST and SSE routes for reporting, reading shelf/history/feed, and changing prefs/settings."""

from __future__ import annotations

import asyncio
import json
import time
from typing import Any, AsyncIterator

from fastapi import APIRouter, Query, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from .db import Invalid, jdump
from .deps import current, need_full, need_reporter
from .service import JuiceService

router = APIRouter(prefix="/api/v1")


class GlassPatch(BaseModel):
    hidden: bool | None = None
    order: int | None = None
    cup: str | None = None
    custom_name: str | None = None


class ComputerPatch(BaseModel):
    name: str


def _svc(request: Request) -> JuiceService:
    return request.app.state.svc


# ------------------------------------------------------------------ reporting


@router.post("/report")
async def report(request: Request) -> dict[str, Any]:
    c = need_reporter(request)
    try:
        payload = await request.json()
    except ValueError:
        raise Invalid("Body must be valid JSON.")
    if not isinstance(payload, dict):
        raise Invalid("Body must be a JSON object.")
    return _svc(request).report(
        user_id=c.uid,
        key_id=c.key_id,
        key_name=c.key_name,
        payload=payload,
    )


@router.get("/reporter/wait")
async def reporter_wait(
    request: Request,
    computer: str = Query(..., min_length=1, max_length=80),
    timeout: float = Query(25.0, ge=0.0, le=25.0),
) -> dict[str, bool]:
    c = need_reporter(request)
    svc = _svc(request)
    bus = request.app.state.bus
    name = computer.strip()
    comp = svc.record_poll(c.uid, c.key_id, name)
    if svc.is_read_now_pending(comp):
        return {"read_now": True}
    deadline = time.monotonic() + float(timeout)
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0 or await request.is_disconnected():
            return {"read_now": False}
        version = bus.version
        await bus.wait(version, min(remaining, 1.0))
        comp = svc.db.one(
            "SELECT * FROM computers WHERE user_id=? AND key_id IS ? AND reported_name=? AND deleted_at IS NULL",
            (c.uid, c.key_id, name),
        )
        if svc.is_read_now_pending(comp):
            return {"read_now": True}


# ------------------------------------------------------------------ reading


@router.get("/shelf")
def get_shelf(request: Request) -> dict[str, Any]:
    c = current(request)
    return _svc(request).shelf(c.uid)


@router.get("/glasses/{glass_id}")
def get_glass(glass_id: str, request: Request) -> dict[str, Any]:
    c = current(request)
    return _svc(request).get_glass(c.uid, glass_id)


@router.get("/glasses/{glass_id}/history")
def get_glass_history(
    glass_id: str,
    request: Request,
    hours: int = Query(24, ge=1, le=720),
) -> dict[str, Any]:
    c = current(request)
    return _svc(request).glass_history(c.uid, glass_id, hours)


@router.get("/feed")
def get_feed(
    request: Request,
    since: int | None = Query(None, ge=0),
    limit: int = Query(50, ge=1, le=200),
) -> dict[str, Any]:
    c = current(request)
    return _svc(request).feed(c.uid, since=since, limit=limit)


@router.get("/events/stream")
async def event_stream(request: Request) -> StreamingResponse:
    c = current(request)
    bus = request.app.state.bus
    ping_interval = float(request.app.state.config.sse_ping)
    q = bus.subscribe()

    async def gen() -> AsyncIterator[str]:
        try:
            while True:
                if await request.is_disconnected():
                    break
                try:
                    msg = await asyncio.wait_for(q.get(), timeout=ping_interval)
                except asyncio.TimeoutError:
                    yield ": ping\n\n"
                    continue
                if msg.get("user_id") != c.uid:
                    continue
                ev_type = msg.get("event")
                if ev_type in ("shelf", "feed"):
                    yield f"event: {ev_type}\ndata: {jdump(msg['data'])}\n\n"
        finally:
            bus.unsubscribe(q)

    return StreamingResponse(
        gen(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "X-Accel-Buffering": "no",
        },
    )


# ------------------------------------------------------------------ changing


@router.post("/refresh")
async def refresh(request: Request) -> dict[str, list[int]]:
    c = need_full(request)
    raw = await request.body()
    computer_id: int | None = None
    if raw.strip():
        try:
            data = json.loads(raw)
        except ValueError:
            raise Invalid("Body must be valid JSON.")
        if not isinstance(data, dict):
            raise Invalid("Body must be a JSON object.")
        if data.get("computer_id") is not None:
            try:
                computer_id = int(data["computer_id"])
            except (TypeError, ValueError):
                raise Invalid("computer_id must be an integer.")
    asked = _svc(request).request_refresh(c.uid, c.actor, computer_id)
    return {"asked": asked}


@router.patch("/glasses/{glass_id}")
def patch_glass(glass_id: str, body: GlassPatch, request: Request) -> dict[str, Any]:
    c = need_full(request)
    patch = body.model_dump(exclude_unset=True)
    return _svc(request).patch_glass(c.uid, c.actor, glass_id, patch)


@router.patch("/computers/{computer_id}")
def patch_computer(computer_id: int, body: ComputerPatch, request: Request) -> dict[str, Any]:
    c = need_full(request)
    return _svc(request).patch_computer(c.uid, c.actor, computer_id, body.name)


@router.delete("/computers/{computer_id}")
def delete_computer(computer_id: int, request: Request) -> dict[str, Any]:
    c = need_full(request)
    _svc(request).delete_computer(c.uid, c.actor, computer_id)
    return {"ok": True}


@router.get("/settings")
def get_settings(request: Request) -> dict[str, Any]:
    c = current(request)
    return _svc(request).get_settings(c.uid)


@router.patch("/settings")
async def patch_settings(request: Request) -> dict[str, Any]:
    c = need_full(request)
    try:
        patch = await request.json()
    except ValueError:
        raise Invalid("Body must be valid JSON.")
    if not isinstance(patch, dict):
        raise Invalid("Body must be a JSON object.")
    return _svc(request).patch_settings(c.uid, c.actor, patch)


@router.get("/activity")
def get_activity(request: Request, limit: int = Query(50, ge=1, le=200)) -> list[dict[str, Any]]:
    c = current(request)
    return _svc(request).activity(c.uid, limit=limit)


@router.post("/activity/{activity_id}/undo")
def undo_activity(activity_id: int, request: Request) -> dict[str, Any]:
    c = need_full(request)
    return _svc(request).undo(c.uid, c.actor, activity_id)
