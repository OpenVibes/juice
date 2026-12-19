"""The FastAPI app: REST under /api/v1, web app at /app/, landing page at /, MCP at /mcp, reporter at /reporter.py."""

from __future__ import annotations

import asyncio
import time
from contextlib import AsyncExitStack, asynccontextmanager
from pathlib import Path
from typing import AsyncIterator, Callable

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import HTMLResponse, JSONResponse, PlainTextResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles
from starlette.exceptions import HTTPException as StarletteHTTPException
from starlette.routing import Mount, Route

from . import __version__
from .auth import Auth
from .bus import Bus
from .config import Config
from .db import DB, JuiceError
from .guard import Guard
from .mcp_tools import create_mcp
from .routes_api import router as api_router
from .routes_auth import router as auth_router
from .service import JuiceService

HERE = Path(__file__).parent
WEB = HERE / "web"
HTML_CSP = (
    "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; script-src 'self'; "
    "connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
)
PLACEHOLDER = """<!doctype html><meta charset="utf-8"><title>Juice</title>
<body style="background:#120E10;color:#F4EDEF;font:16px system-ui;margin:12vh auto;max-width:34rem;padding:0 1rem">
<h1 style="color:#FF6F91">Juice</h1><p>The web app isn't in this build. The API is at <a href="/api/docs" style="color:#7FE0C4">/api/docs</a>.</p>"""


class AsgiEndpoint:
    def __init__(self, app) -> None:  # type: ignore[no-untyped-def]
        self.app = app

    async def __call__(self, scope, receive, send) -> None:  # type: ignore[no-untyped-def]
        await self.app(scope, receive, send)


class Site(StaticFiles):
    def __init__(self, directory: Path, spa: bool = False) -> None:
        super().__init__(directory=directory, html=True, check_dir=False)
        self.root, self.spa = Path(directory), spa

    async def get_response(self, path: str, scope):  # type: ignore[no-untyped-def]
        if not (self.root / "index.html").is_file():
            return HTMLResponse(PLACEHOLDER)
        try:
            return await super().get_response(path, scope)
        except StarletteHTTPException as e:
            if e.status_code == 404 and self.spa and "." not in path.rsplit("/", 1)[-1]:
                return await super().get_response("index.html", scope)
            raise


def create_app(config: Config | None = None, now: Callable[[], float] = time.time) -> FastAPI:
    config = config or Config.from_env()
    config.data.mkdir(parents=True, exist_ok=True)
    db = DB(config.data / "juice.sqlite")
    bus = Bus()
    auth = Auth(db, registration=config.registration, session_days=config.session_days, now=now)
    svc = JuiceService(db, config, bus, now=now)

    @asynccontextmanager
    async def lifespan(a: FastAPI) -> AsyncIterator[None]:
        bus.bind(asyncio.get_running_loop())
        ticker = None
        if config.demo:
            from .demo import DemoTicker, seed_demo  # noqa: PLC0415

            uid = seed_demo(auth, svc)
            if config.demo_tick:
                ticker = DemoTicker(svc, uid)
                ticker.start()
        if config.run_background:
            svc.start()
        try:
            async with AsyncExitStack() as stack:
                for srv in a.state.mcp.values():
                    await stack.enter_async_context(srv.session_manager.run())
                yield
        finally:
            if ticker is not None:
                ticker.stop()
            await asyncio.to_thread(svc.stop)

    app = FastAPI(
        title="Juice",
        version=__version__,
        docs_url="/api/docs",
        redoc_url=None,
        swagger_ui_oauth2_redirect_url=None,
        openapi_url="/api/openapi.json",
        lifespan=lifespan,
    )
    app.state.config = config
    app.state.db = db
    app.state.bus = bus
    app.state.auth = auth
    app.state.svc = svc

    app.include_router(auth_router)
    app.include_router(api_router)

    app.state.mcp, mcp_asgi = create_mcp(app)
    for path in ("/mcp", "/mcp/"):
        app.router.routes.append(
            Route(path, endpoint=AsgiEndpoint(mcp_asgi), methods=["GET", "POST", "DELETE"], include_in_schema=False)
        )

    @app.exception_handler(JuiceError)
    async def _err(_: Request, e: JuiceError) -> JSONResponse:
        return JSONResponse({"detail": e.detail}, status_code=e.status)

    @app.exception_handler(RequestValidationError)
    async def _invalid(_: Request, e: RequestValidationError) -> JSONResponse:
        first = e.errors()[0] if e.errors() else {}
        where = ".".join(str(x) for x in first.get("loc", ())[1:])
        return JSONResponse(
            {"detail": f"{where + ': ' if where else ''}{first.get('msg', 'Invalid request.')}"},
            status_code=422,
        )

    @app.exception_handler(StarletteHTTPException)
    async def _http(_: Request, e: StarletteHTTPException) -> JSONResponse:
        return JSONResponse(
            {"detail": e.detail if isinstance(e.detail, str) else "Error."},
            status_code=e.status_code,
            headers=getattr(e, "headers", None),
        )

    app.add_middleware(Guard, fastapi_app=app)

    @app.middleware("http")
    async def _headers(request: Request, call_next):  # type: ignore[no-untyped-def]
        r = await call_next(request)
        r.headers.setdefault("X-Content-Type-Options", "nosniff")
        r.headers.setdefault("Referrer-Policy", "no-referrer")
        if not request.url.path.startswith("/api/"):
            r.headers.setdefault("Cache-Control", "no-cache")
        if (r.headers.get("content-type") or "").lower().startswith("text/html") and not request.url.path.startswith(
            "/api/docs"
        ):
            r.headers.setdefault("Content-Security-Policy", HTML_CSP)
        return r

    @app.get("/api/v1/health")
    def health() -> dict[str, object]:
        return {"app": "juice", "version": __version__, "ok": True}

    @app.get("/reporter.py", include_in_schema=False)
    def reporter_source() -> PlainTextResponse:
        return PlainTextResponse((HERE / "reporter.py").read_text(encoding="utf-8"), media_type="text/x-python")

    @app.get("/app", include_in_schema=False)
    def app_redirect() -> RedirectResponse:
        return RedirectResponse("/app/", status_code=307)

    app.router.routes.append(Mount("/app", app=Site(WEB / "app", spa=True), name="web"))
    app.router.routes.append(Mount("/", app=Site(WEB / "landing"), name="landing"))
    return app
