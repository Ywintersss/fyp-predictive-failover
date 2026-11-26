"""The HTTP interface (plan Section 4.7; brief 4.2 item 7), Starlette (P1).

  GET  /healthz   liveness and readiness; never depends on Prometheus or Patroni
  GET  /metrics   Prometheus text
  GET  /status    parameters, mode, threshold, armed run, latch, last evaluation,
                  overruns, last action
  PUT  /config    {"mode": "log"|"act", "threshold": 0..1}; 409 while armed
  POST /arm       {"run_id": "r-..."}; 409 if already armed
  POST /disarm    closes the run's file; 409 if not armed

The three writes answer only clients at 127.0.0.1, which is where
`kubectl exec control-plane-0 -- fyp-cp ctl ...` connects from (the Load
Generator's rule). /approve (recommend mode) is not built (D264 stretch).
"""

from __future__ import annotations

import asyncio
import logging
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Any

import httpx2
from prometheus_client import CONTENT_TYPE_LATEST, CollectorRegistry, generate_latest
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from fyp_control_plane.loop import Conflict, Controller
from fyp_control_plane.metrics import ControlPlaneCollector
from fyp_control_plane.patroni import Patroni
from fyp_control_plane.prom import Prometheus
from fyp_control_plane.records import Recorder
from fyp_control_plane.settings import LOCAL_CLIENTS, Settings, SettingsError

log = logging.getLogger("fyp_control_plane")


def create_app(settings: Settings | None = None, controller: Controller | None = None, *, run_loop: bool = True) -> Starlette:
    state: dict[str, Any] = {}

    @asynccontextmanager
    async def lifespan(app: Starlette) -> AsyncIterator[None]:
        client = None
        if controller is None:
            assert settings is not None
            client = httpx2.AsyncClient(trust_env=False)
            ctl = Controller(
                settings.params,
                Prometheus(settings.prometheus_url, client),
                Patroni(settings.patroni_members, settings.member_url, client),
                Recorder(settings.data_dir),
                mode=settings.startup_mode,
                threshold=settings.startup_threshold,
            )
        else:
            ctl = controller
        registry = CollectorRegistry()
        registry.register(ControlPlaneCollector(ctl))
        state.update(ctl=ctl, registry=registry)
        stop = asyncio.Event()
        task = asyncio.create_task(ctl.run(stop)) if run_loop else None
        try:
            yield
        finally:
            stop.set()
            if task is not None:
                task.cancel()
            if ctl.confirm_task is not None and not ctl.confirm_task.done():
                ctl.confirm_task.cancel()
            ctl.recorder.close()
            if client is not None:
                await client.aclose()

    def local_only(request: Request) -> JSONResponse | None:
        host = request.client.host if request.client else None
        if host not in LOCAL_CLIENTS:
            return JSONResponse({"error": "control routes answer 127.0.0.1 only"}, status_code=403)
        return None

    async def body(request: Request) -> dict[str, Any]:
        try:
            data = await request.json()
        except ValueError as exc:
            raise SettingsError("body must be JSON") from exc
        if not isinstance(data, dict):
            raise SettingsError("body must be a JSON object")
        return data

    async def healthz(_: Request) -> Response:
        return JSONResponse({"ok": True})

    async def metrics(_: Request) -> Response:
        return Response(generate_latest(state["registry"]), media_type=CONTENT_TYPE_LATEST)

    async def status(_: Request) -> Response:
        return JSONResponse(state["ctl"].status())

    async def config(request: Request) -> Response:
        if (r := local_only(request)) is not None:
            return r
        ctl: Controller = state["ctl"]
        try:
            data = await body(request)
            if set(data) != {"mode", "threshold"}:
                raise SettingsError("body must be exactly {mode, threshold}")
            ctl.set_config(data["mode"], data["threshold"])
        except Conflict as exc:
            return JSONResponse({"error": str(exc)}, status_code=409)
        except SettingsError as exc:
            return JSONResponse({"error": str(exc)}, status_code=422)
        return JSONResponse(ctl.status())

    async def arm(request: Request) -> Response:
        if (r := local_only(request)) is not None:
            return r
        ctl: Controller = state["ctl"]
        try:
            data = await body(request)
            if set(data) != {"run_id"}:
                raise SettingsError("body must be exactly {run_id}")
            path = ctl.arm(data["run_id"])
        except Conflict as exc:
            return JSONResponse({"error": str(exc)}, status_code=409)
        except SettingsError as exc:
            return JSONResponse({"error": str(exc)}, status_code=422)
        return JSONResponse({"armed": ctl.run_id, "path": path, "mode": ctl.mode, "threshold": ctl.threshold,
                             "params_id": ctl.params.params_id})

    async def disarm(request: Request) -> Response:
        if (r := local_only(request)) is not None:
            return r
        try:
            out = await state["ctl"].disarm()
        except Conflict as exc:
            return JSONResponse({"error": str(exc)}, status_code=409)
        return JSONResponse(out)

    return Starlette(
        routes=[
            Route("/healthz", healthz),
            Route("/metrics", metrics),
            Route("/status", status),
            Route("/config", config, methods=["PUT"]),
            Route("/arm", arm, methods=["POST"]),
            Route("/disarm", disarm, methods=["POST"]),
        ],
        lifespan=lifespan,
    )
