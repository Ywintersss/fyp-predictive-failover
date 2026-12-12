"""The routes (plan 5.2), with the contract's models and its standard error envelope.

The decorators copy the contract's stub routes (wallet_contract/app.py,
contract-v0.6.0), so this API's openapi.json describes the demo routes exactly
as the contract does; tests/test_openapi.py checks it path by path.
"""

import logging
from collections.abc import AsyncIterator, Callable
from contextlib import AbstractAsyncContextManager, asynccontextmanager
from typing import Annotated

from fastapi import FastAPI, Header, Query, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse, Response
from wallet_contract.errors import ErrorCode, make_error
from wallet_contract.models.demo import DemoDecisionRequest, DemoStartRequest, DemoStatus
from wallet_contract.models.live import LiveFeed
from wallet_contract.responses import error_responses

from demo_control.keyguard import KeyGuard, Verdict
from demo_control.runner import Controller, DemoError

log = logging.getLogger("demo_control.app")
E = ErrorCode

# The key travels only in this header, never in a URL (plan 5.2 rule 1).
DemoKey = Annotated[str, Header(alias="X-Demo-Key", description="Demo key. Compared in constant time.")]

_KEYED_ERRORS: dict[int, list[ErrorCode]] = {
    401: [E.DEMO_BAD_KEY],
    422: [E.VALIDATION_ERROR],
    429: [E.DEMO_RATE_LIMITED],
}


def error(code: ErrorCode, status: int, message: str) -> JSONResponse:
    """Every error goes through make_error: the standard envelope with a fresh request_id."""
    return JSONResponse(status_code=status, content=make_error(code, message).model_dump(mode="json"))


def create_app(
    ctl: Controller,
    guard: KeyGuard,
    lifespan: Callable[[FastAPI], AbstractAsyncContextManager[None]] | None = None,
) -> FastAPI:
    if lifespan is None:
        @asynccontextmanager
        async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
            yield

    app = FastAPI(title="Experiment Control API", version="0.2.0", lifespan=lifespan)
    app.state.ctl = ctl
    app.state.guard = guard

    @app.exception_handler(RequestValidationError)
    async def validation_error_handler(_request: Request, exc: RequestValidationError) -> JSONResponse:
        # As the contract's app: the shared envelope instead of FastAPI's {"detail": [...]}.
        # The message names the field, never its value, so a key never reaches a body or a log.
        message = "; ".join(f"{'.'.join(str(part) for part in err['loc'])}: {err['msg']}" for err in exc.errors())
        return error(E.VALIDATION_ERROR, 422, message or "Request validation failed.")

    @app.exception_handler(Exception)
    async def internal_error_handler(_request: Request, exc: Exception) -> JSONResponse:
        log.exception("unhandled error")
        return error(E.INTERNAL_ERROR, 500, "Internal error.")

    def keyed(given: str) -> JSONResponse | None:
        verdict = guard.check(given)
        if verdict is Verdict.OK:
            return None
        if verdict is Verdict.LOCKED:
            return error(E.DEMO_RATE_LIMITED, 429, "Too many wrong demo keys; the controls are locked for 60 s.")
        if verdict is Verdict.NO_KEY:
            return error(E.DEMO_BAD_KEY, 401, "No demo key is configured on the server.")
        log.warning("wrong demo key")
        return error(E.DEMO_BAD_KEY, 401, "Wrong demo key.")

    async def act(given: str, fn: Callable) -> JSONResponse:
        refused = keyed(given)
        if refused is not None:
            return refused
        try:
            status = await fn()
        except DemoError as exc:
            return error(exc.code, exc.status, exc.message)
        return JSONResponse(status_code=202, content=status.model_dump(mode="json"))

    @app.get("/healthz", include_in_schema=False)
    async def healthz() -> Response:
        return Response(status_code=200, content="ok", media_type="text/plain")

    @app.get(
        "/api/demo/status",
        response_model=DemoStatus,
        description="Phase, milestones and the last report. No key. Polled every second by /demo.",
        responses=error_responses({}),
        tags=["demo"],
    )
    async def demo_status() -> JSONResponse:
        return JSONResponse(content=ctl.status().model_dump(mode="json"))

    @app.get(
        "/api/demo/live",
        response_model=LiveFeed,
        description=(
            "Live feed from the API's cache. Seconds with t_s greater than after_s; without after_s, every "
            "second so far. 404 DEMO_NOT_RUNNING unless a demo run is between warming_up and reporting."
        ),
        responses=error_responses({404: [E.DEMO_NOT_RUNNING], 422: [E.VALIDATION_ERROR]}),
        tags=["demo"],
    )
    async def demo_live(after_s: Annotated[int | None, Query()] = None) -> JSONResponse:
        feed = ctl.live_view(after_s)
        if feed is None:
            return error(E.DEMO_NOT_RUNNING, 404, "No live feed: no demo run is between warming_up and reporting.")
        return JSONResponse(content=feed.model_dump(mode="json"))

    @app.get(
        "/api/demo/auth",
        status_code=204,
        response_class=Response,
        description="Checks the demo key. 204 when it is right.",
        responses=error_responses(_KEYED_ERRORS),
        tags=["demo"],
    )
    async def demo_auth(x_demo_key: DemoKey) -> Response:
        refused = keyed(x_demo_key)
        return refused if refused is not None else Response(status_code=204)

    @app.post(
        "/api/demo/runs",
        status_code=202,
        response_model=DemoStatus,
        description="Starts a demo run. One at a time; the arm is fixed here.",
        responses=error_responses({**_KEYED_ERRORS, 409: [E.DEMO_BUSY], 503: [E.DEMO_BLOCKED]}),
        tags=["demo"],
    )
    async def demo_start(body: DemoStartRequest, x_demo_key: DemoKey) -> JSONResponse:
        return await act(x_demo_key, lambda: ctl.start(body.arm, body.scenario))

    @app.post(
        "/api/demo/runs/current/fault",
        status_code=202,
        response_model=DemoStatus,
        description="Injects the fault. Works once, only in fault_armed.",
        responses=error_responses({**_KEYED_ERRORS, 409: [E.DEMO_WRONG_PHASE]}),
        tags=["demo"],
    )
    async def demo_fault(x_demo_key: DemoKey) -> JSONResponse:
        return await act(x_demo_key, ctl.fault)

    @app.post(
        "/api/demo/runs/current/decision",
        status_code=202,
        response_model=DemoStatus,
        description=(
            "Approves or declines the recommend arm's pending recommendation (D608, D609). Works once, "
            "only while a recommendation is pending and before its deadline; else 409 DEMO_WRONG_PHASE."
        ),
        responses=error_responses({**_KEYED_ERRORS, 409: [E.DEMO_WRONG_PHASE]}),
        tags=["demo"],
    )
    async def demo_decision(body: DemoDecisionRequest, x_demo_key: DemoKey) -> JSONResponse:
        return await act(x_demo_key, lambda: ctl.decide(body.decision))

    @app.post(
        "/api/demo/runs/current/abort",
        status_code=202,
        response_model=DemoStatus,
        description="Aborts the run. 409 DEMO_NOT_RUNNING when idle, blocked or already resetting.",
        responses=error_responses({**_KEYED_ERRORS, 409: [E.DEMO_NOT_RUNNING]}),
        tags=["demo"],
    )
    async def demo_abort(x_demo_key: DemoKey) -> JSONResponse:
        return await act(x_demo_key, ctl.abort)

    return app
