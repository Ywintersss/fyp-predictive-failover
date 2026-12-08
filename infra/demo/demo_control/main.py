"""Entry point: `demo-control` (the image's command) or `python -m demo_control.main`."""

import asyncio
import contextlib
import logging
import sys
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

import httpx2
import uvicorn
from fastapi import FastAPI

from demo_control.app import create_app
from demo_control.keyguard import KeyGuard
from demo_control.portforward import PortForward
from demo_control.recovery import RecoveryCheck
from demo_control.runner import Controller
from demo_control.settings import Settings, SettingsError


def build(settings: Settings) -> FastAPI:
    # trust_env=False: never route the Load Generator reads through a proxy from the environment.
    http = httpx2.AsyncClient(trust_env=False)
    guard = KeyGuard(settings.key_file)
    ctl = Controller(settings, http, RecoveryCheck(settings, http), guard.configured)
    pf = PortForward(settings) if settings.laptop else None

    @asynccontextmanager
    async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
        pf_task = asyncio.create_task(pf.run_forever(), name="port-forward") if pf else None
        # Nothing waits on the startup check (ruling of 8 Dec, item 6): the phase is
        # blocked with "Startup check in progress" until its first round ends.
        ctl.start_background()
        try:
            yield
        finally:
            await ctl.shutdown()
            if pf_task is not None:
                pf_task.cancel()
                with contextlib.suppress(asyncio.CancelledError):
                    await pf_task
            await http.aclose()

    return create_app(ctl, guard, lifespan)


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s", stream=sys.stderr)
    try:
        settings = Settings.from_env()
    except SettingsError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        sys.exit(2)
    logging.getLogger("demo_control").info(
        "target %s, bind %s:%d, repo %s, evidence %s, loadgen %s, key file %s",
        settings.target, settings.bind, settings.port, settings.repo_root, settings.evidence_root,
        settings.loadgen_url, settings.key_file,
    )
    uvicorn.run(build(settings), host=settings.bind, port=settings.port, log_level="info",
                timeout_graceful_shutdown=40)


if __name__ == "__main__":
    main()
