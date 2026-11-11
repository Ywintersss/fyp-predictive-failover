"""The long-lived server (D180).

GET /healthz never depends on a run. GET /metrics is the Prometheus text.
GET /api/loadgen/status is L1 (D201): the contract's LoadgenStatus, to any
client, so the wallet UI can read it through the Ingress. The run routes
answer only clients at 127.0.0.1, which is where
`kubectl exec loadgen-0 -- loadgen start ...` connects from:
  POST /runs                 start a run; 409 if one is active
  GET  /runs/current         RunStatus (the contract's LoadgenStatus plus progress)
  POST /runs/current/stop    ask the active run to stop; 409 if none
The server process owns the run, so a dropped terminal cannot end it.
"""

import asyncio
import logging
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from datetime import UTC, datetime
from typing import Annotated, Any, Literal

from fastapi import Depends, FastAPI, HTTPException, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest
from pydantic import BaseModel, ConfigDict, Field
from wallet_contract.models.loadgen import LoadgenStatus, RunState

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
        run = Run(RunParams(req.seconds, req.rate, req.seed, req.scenario, req.meta), self.cfg)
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
                started=run.started,
                finished=run.finished,
                in_flight=run.in_flight,
                **common,
            )
        return RunStatus(state=RunState.IDLE, run_id=None, ends_at=None, **common)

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

    @app.get("/healthz")
    async def healthz() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/metrics")
    async def prometheus() -> Response:
        return Response(generate_latest(metrics.REGISTRY), media_type=CONTENT_TYPE_LATEST)

    # L1 (D201). No Local dependency: any client may read it. Declaring the
    # parent model drops RunStatus's extra fields, so only the four contract
    # fields leave the pod.
    @app.get("/api/loadgen/status", response_model=LoadgenStatus)
    async def loadgen_status() -> RunStatus:
        return controller.status()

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
