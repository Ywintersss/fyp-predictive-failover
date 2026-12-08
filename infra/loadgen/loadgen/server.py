"""The long-lived server (D180).

GET /healthz never depends on a run. GET /metrics is the Prometheus text.
GET /api/loadgen/status is L1 (D201): the contract's LoadgenStatus, to any
client, so the wallet UI can read it through the Ingress. The run routes
answer only clients at 127.0.0.1, which is where
`kubectl exec loadgen-0 -- loadgen start ...` connects from:
  POST /runs                 start a run; 409 if one is active
  GET  /runs/current         RunStatus (the contract's LoadgenStatus plus progress)
  POST /runs/current/stop    ask the active run to stop; 409 if none
GET /api/loadgen/live is the live feed of a demo run (0.3.0, D372): the
contract's LiveFeed to any client in the cluster (the Control API reads it
over the loadgen Service), and 404 DEMO_NOT_RUNNING in the contract's error
envelope unless a run with mode demo is active. No Ingress rule routes it.
The server process owns the run, so a dropped terminal cannot end it.
"""

import asyncio
import importlib.metadata
import logging
import time
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from datetime import UTC, datetime
from typing import Annotated, Any, Literal

from fastapi import Depends, FastAPI, HTTPException, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest
from pydantic import BaseModel, ConfigDict, Field
from wallet_contract.errors import ErrorCode, make_error
from wallet_contract.models.live import LiveFeed
from wallet_contract.models.loadgen import LoadgenStatus, RunMode, RunState

from loadgen import metrics
from loadgen.records import wall_from_ns
from loadgen.run import Run, RunParams
from loadgen.settings import Settings

log = logging.getLogger("loadgen")
LOCAL = "127.0.0.1"
# On SIGTERM the active run is stopped and given this long to write its final
# manifest (the pod's default grace period is 30 s).
SHUTDOWN_WAIT_S = 20.0


class StartRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    seconds: int = Field(gt=0, le=86_400)
    rate: int = Field(gt=0, le=10_000)
    seed: int
    scenario: Literal["steady", "switchover"]
    meta: dict[str, Any] | None = None
    # 0.3.0 (D368). Declared because extra fields are forbidden; a 0.2.0 body
    # without it starts an evaluation run, as before.
    mode: RunMode = RunMode.EVALUATION


class StartResponse(BaseModel):
    run_id: str


class RunStatus(LoadgenStatus):
    """L1's LoadgenStatus, plus progress and the last run's ending, for the scripts."""

    started: int | None = None
    finished: int | None = None
    in_flight: int | None = None
    last_run_id: str | None = None
    last_end_reason: str | None = None


class Controller:
    def __init__(self, cfg: Settings) -> None:
        self.cfg = cfg
        self.run: Run | None = None
        self.task: asyncio.Task[None] | None = None
        self.last: Run | None = None

    @property
    def active(self) -> bool:
        return self.task is not None and not self.task.done()

    def start(self, req: StartRequest) -> Run:
        if self.active:
            raise HTTPException(status_code=409, detail="a run is active")
        run = Run(RunParams(req.seconds, req.rate, req.seed, req.scenario, req.meta, req.mode), self.cfg)
        self.run = run
        self.task = asyncio.create_task(self._own(run), name=f"run-{run.run_id}")
        return run

    async def _own(self, run: Run) -> None:
        try:
            reason = await run.execute()
            log.warning("run %s ended: %s", run.run_id, reason)
        except Exception:
            log.exception("run %s failed before its first manifest", run.run_id)
            run.end_reason = "error"
        finally:
            self.last = run

    def status(self) -> RunStatus:
        now = datetime.now(UTC)
        last = self.last
        common = {
            "checked_at": now,
            "last_run_id": last.run_id if last else None,
            "last_end_reason": last.end_reason if last else None,
        }
        run = self.run
        if self.active and run is not None:
            return RunStatus(
                state=RunState.RUNNING,
                run_id=run.run_id,
                ends_at=wall_from_ns(run.ends_at_wall_ns) if run.ends_at_wall_ns else None,
                mode=run.params.mode,
                started=run.started,
                finished=run.finished,
                in_flight=run.in_flight,
                **common,
            )
        return RunStatus(state=RunState.IDLE, run_id=None, ends_at=None, mode=None, **common)

    def live_run(self) -> Run | None:
        """The active run if it is a demo run, else None."""
        run = self.run
        if self.active and run is not None and run.live is not None:
            return run
        return None

    def stop(self) -> Run:
        if not self.active or self.run is None:
            raise HTTPException(status_code=409, detail="no active run")
        self.run.stop()
        return self.run

    async def shutdown(self) -> None:
        if self.active and self.run is not None and self.task is not None:
            self.run.stop()
            await asyncio.wait({self.task}, timeout=SHUTDOWN_WAIT_S)


def local_only(request: Request) -> None:
    host = request.client.host if request.client else None
    if host != LOCAL:
        raise HTTPException(status_code=403, detail="run control is local to the pod")


def create_app(cfg: Settings) -> FastAPI:
    controller = Controller(cfg)

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        yield
        await controller.shutdown()

    app = FastAPI(title="fyp-loadgen", lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
    app.state.controller = controller
    Local = Annotated[None, Depends(local_only)]
    version = importlib.metadata.version("fyp-loadgen")

    @app.get("/healthz")
    async def healthz() -> dict[str, str]:
        return {"status": "ok", "version": version}

    @app.get("/metrics")
    async def prometheus() -> Response:
        return Response(generate_latest(metrics.REGISTRY), media_type=CONTENT_TYPE_LATEST)

    # L1 (D201). No Local dependency: any client may read it. Declaring the
    # parent model drops RunStatus's extra fields, so only the four contract
    # fields leave the pod.
    @app.get("/api/loadgen/status", response_model=LoadgenStatus)
    async def loadgen_status() -> RunStatus:
        return controller.status()

    # The live feed (D372). No Local dependency: the Control API reads it over
    # the loadgen Service. Synchronous work only, so no lock is needed.
    @app.get("/api/loadgen/live", response_model=LiveFeed, responses={404: {}})
    async def loadgen_live(after_s: int | None = None) -> LiveFeed | JSONResponse:
        run = controller.live_run()
        if run is None or run.live is None:
            body = make_error(ErrorCode.DEMO_NOT_RUNNING, "no demo run is active")
            return JSONResponse(status_code=404, content=body.model_dump(mode="json"))
        return run.live.feed(run.run_id, after_s, time.monotonic_ns())

    @app.post("/runs", status_code=201)
    async def start(req: StartRequest, _: Local) -> StartResponse:
        return StartResponse(run_id=controller.start(req).run_id)

    @app.get("/runs/current")
    async def current(_: Local) -> RunStatus:
        return controller.status()

    @app.post("/runs/current/stop", status_code=202)
    async def stop(_: Local) -> StartResponse:
        return StartResponse(run_id=controller.stop().run_id)

    return app
