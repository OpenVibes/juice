"""MCP over streamable HTTP at /mcp with a Bearer juk_ key.

Read keys get read tools; full keys also get refresh(). Errors are returned as plain text starting with
`NOT DONE:` (refused) or `FAILED:` (broken).
"""

from __future__ import annotations

import asyncio
import contextvars
import time
from typing import Any, Optional

from mcp import types
from mcp.server.fastmcp import FastMCP
from mcp.server.transport_security import TransportSecuritySettings
from pydantic import BaseModel, ConfigDict, ValidationError
from starlette.requests import Request
from starlette.responses import JSONResponse

from .db import Actor, Forbidden, JuiceError, parse_iso
from .rules import fmt_pct, format_refill
from .service import JuiceService

INSTRUCTIONS = """Juice shows how much usage is left on every AI coding CLI across your computers.
- `juice_left()` lists every visible glass, one line each.
- `glass(name_or_id, computer?)` shows every window and refill time for one glass.
- `which_has_juice(kind?)` sorts glasses by percent left so you can pick where to run.
- `history(name_or_id, hours=24)` shows recent percent-left points as compact text.
- `refresh(computer?)` (full key only) asks computers to report now and waits up to 20 s."""


class In(BaseModel):
    model_config = ConfigDict(extra="forbid")


class GlassArgs(In):
    name_or_id: str
    computer: Optional[str] = None


class WhichArgs(In):
    kind: Optional[str] = None


class HistoryArgs(In):
    name_or_id: str
    hours: int = 24


class RefreshArgs(In):
    computer: Optional[str] = None


READ: dict[str, tuple[type[In], str]] = {
    "juice_left": (In, "Every visible glass, one line each: computer, name, account, percent left, cup window, refill time."),
    "glass": (GlassArgs, "One glass with every window and its reset time."),
    "which_has_juice": (WhichArgs, "Glasses of a kind (or all) sorted by percent left descending."),
    "history": (HistoryArgs, "History points for a glass as compact text."),
}
WRITE: dict[str, tuple[type[In], str]] = {
    "refresh": (RefreshArgs, "Ask computers to read now, wait up to 20 s for reports, then return juice_left()."),
}

caller: contextvars.ContextVar[dict[str, Any]] = contextvars.ContextVar("juice_caller")


class Tools:
    def __init__(self, app: Any) -> None:
        self.app = app

    @property
    def svc(self) -> JuiceService:
        return self.app.state.svc

    def call(self, ctx: dict[str, Any], name: str, arguments: dict[str, Any] | None) -> str:
        if name in WRITE and ctx["scope"] != "full":
            raise Forbidden("This API key is read-only. Use a full key to refresh.")
        spec = READ.get(name) or WRITE.get(name)
        if not spec:
            raise Forbidden(f"Unknown tool: {name}.")
        try:
            args = spec[0].model_validate(arguments or {}).model_dump(exclude_unset=True)
        except ValidationError as exc:
            first = exc.errors()[0] if exc.errors() else {}
            raise Forbidden(first.get("msg", "Invalid arguments.")) from None
        actor = Actor(ctx.get("name") or "API key", "mcp")
        return getattr(self, name)(ctx["user_id"], actor, **args)

    def juice_left(self, user_id: int, actor: Actor) -> str:
        shelf = self.svc.shelf(user_id)
        now = self.svc.now()
        lines: list[str] = []
        for comp in shelf["computers"]:
            for g in comp["glasses"]:
                if g["hidden"]:
                    continue
                lines.append(self.svc.format_glass_line(g, comp["name"], now))
        return "\n".join(lines) if lines else "No glasses reported yet."

    def glass(self, user_id: int, actor: Actor, name_or_id: str, computer: str | None = None) -> str:
        g = self.svc.find_glass(user_id, name_or_id, computer)
        now = self.svc.now()
        comp_name = g["computer"]["name"]
        label = g["custom_name"] or g["name"]
        lines = [f"{label} on {comp_name} ({g['id']}) · state: {g['state']}"]
        if g.get("account"):
            plan = f" · {g['plan']}" if g.get("plan") else ""
            lines.append(f"Account: {g['account']}{plan}")
        if g.get("source"):
            lines.append(f"Source: {g['source']}")
        if g.get("error"):
            lines.append(f"Error: {g['error']}")
        if not g["windows"]:
            lines.append("No usage windows.")
        else:
            for w in g["windows"]:
                marker = " [cup]" if w["id"] == g.get("cup_window") else ""
                refill = format_refill(parse_iso(w.get("resets_at")), now, self.svc.config.tz)
                rtext = f" · {refill}" if refill else ""
                lines.append(f"- {w['title']}{marker}: {fmt_pct(w['percent_left'])} left{rtext}")
        return "\n".join(lines)

    def which_has_juice(self, user_id: int, actor: Actor, kind: str | None = None) -> str:
        shelf = self.svc.shelf(user_id)
        now = self.svc.now()
        want = (kind or "").strip().lower()
        items: list[tuple[float, str]] = []
        for comp in shelf["computers"]:
            for g in comp["glasses"]:
                if g["hidden"] or not g["installed"]:
                    continue
                if want and g["kind"].lower() != want and g["provider_id"].lower() != want:
                    continue
                pct = g.get("percent_left")
                score = float(pct) if pct is not None and g["state"] != "error" else -1.0
                items.append((score, self.svc.format_glass_line(g, comp["name"], now)))
        items.sort(key=lambda x: x[0], reverse=True)
        return "\n".join(line for _, line in items) if items else "No matching glasses found."

    def history(self, user_id: int, actor: Actor, name_or_id: str, hours: int = 24) -> str:
        g = self.svc.find_glass(user_id, name_or_id)
        hist = self.svc.glass_history(user_id, g["id"], hours=hours)
        label = g["custom_name"] or g["name"]
        lines = [f"{label} on {g['computer']['name']} (last {max(1, min(720, int(hours)))} h)"]
        if not hist["windows"]:
            lines.append("No history points.")
            return "\n".join(lines)
        for w in hist["windows"]:
            pts = ", ".join(f"{p['at']} {fmt_pct(p['percent_left'])}" for p in w["points"][-40:])
            lines.append(f"{w['title']}: {pts}")
        return "\n".join(lines)

    def refresh(self, user_id: int, actor: Actor, computer: str | None = None) -> str:
        target_id: int | None = None
        if computer:
            needle = computer.strip().lower()
            comps = self.svc.db.q(
                "SELECT * FROM computers WHERE user_id=? AND deleted_at IS NULL",
                (user_id,),
            )
            match = [c for c in comps if c["name"].lower() == needle or str(c["id"]) == needle]
            if not match:
                match = [c for c in comps if needle in c["name"].lower()]
            if not match:
                raise Forbidden(f"No computer matching “{computer}”.")
            if len(match) > 1:
                raise Forbidden(f"More than one computer matched “{computer}”.")
            target_id = match[0]["id"]
        asked_at = self.svc.now()
        asked = self.svc.request_refresh(user_id, actor, target_id)
        if not asked:
            return self.juice_left(user_id, actor)
        deadline = time.monotonic() + 20.0
        while time.monotonic() < deadline:
            rows = self.svc.db.q(
                f"SELECT id, last_report FROM computers WHERE id IN ({','.join('?' for _ in asked)})",
                tuple(asked),
            )
            if all(r["last_report"] is not None and r["last_report"] >= asked_at for r in rows):
                break
            time.sleep(0.25)
        return self.juice_left(user_id, actor)


def _server(tools: Tools, scope: str) -> FastMCP:
    m = FastMCP(
        "Juice",
        instructions=INSTRUCTIONS,
        stateless_http=True,
        streamable_http_path="/",
        transport_security=TransportSecuritySettings(enable_dns_rebinding_protection=False),
    )
    specs = READ | WRITE if scope == "full" else READ

    @m._mcp_server.list_tools()
    async def list_tools() -> list[types.Tool]:
        return [
            types.Tool(name=name, description=desc, inputSchema=cls.model_json_schema())
            for name, (cls, desc) in specs.items()
        ]

    @m._mcp_server.call_tool()
    async def call_tool(name: str, arguments: dict[str, Any]) -> Any:
        try:
            text = await asyncio.to_thread(tools.call, caller.get(), name, arguments)
            return [types.TextContent(type="text", text=text)]
        except JuiceError as e:
            return types.CallToolResult(
                content=[types.TextContent(type="text", text=f"NOT DONE: {e.detail}")],
                isError=True,
            )
        except Exception as e:
            return types.CallToolResult(
                content=[types.TextContent(type="text", text=f"FAILED: {e}")],
                isError=True,
            )

    return m


def create_mcp(app: Any) -> tuple[dict[str, FastMCP], Any]:
    tools = Tools(app)
    servers = {s: _server(tools, s) for s in ("full", "read")}
    targets = {s: m.streamable_http_app() for s, m in servers.items()}

    async def asgi(scope, receive, send):  # type: ignore[no-untyped-def]
        r = Request(scope)
        auth = r.headers.get("authorization", "")
        got = app.state.auth.check(auth[7:].strip()) if auth.lower().startswith("bearer juk_") else None
        if not got or got[1]["scope"] not in targets:
            detail = "Use a full or read juk_ key." if got else "Send a Bearer juk_ key."
            await JSONResponse({"detail": detail}, status_code=403 if got else 401)(scope, receive, send)
            return
        ctx = {"user_id": got[0]["id"], "name": got[1]["name"], "scope": got[1]["scope"]}
        reset = caller.set(ctx)
        try:
            await targets[got[1]["scope"]](dict(scope, path="/", raw_path=b"/", root_path=""), receive, send)
        finally:
            caller.reset(reset)

    return servers, asgi
