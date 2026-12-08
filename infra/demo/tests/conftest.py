"""Shared fixtures: settings in a temporary tree, a fake recovery check, the app over ASGI."""

import asyncio
import json
import shutil
from datetime import UTC, datetime, timedelta
from pathlib import Path

import httpx2
import pytest

from demo_control.app import create_app
from demo_control.keyguard import KeyGuard
from demo_control.runner import Controller
from demo_control.settings import Settings

HERE = Path(__file__).resolve().parent
FAKE_RUN = HERE / "fake-demo-run.sh"
KEY = "abcd-efgh-ijkl"
RUN_ID = "r-20261208T020000Z-1a2b"


class FakeClock:
    def __init__(self) -> None:
        self.t = 1000.0

    def __call__(self) -> float:
        return self.t


class FakeRecovery:
    def __init__(self, findings: list[str] | None = None) -> None:
        self.next = list(findings or [])
        self.calls = 0
        self.raise_exc: Exception | None = None

    async def findings(self) -> list[str]:
        self.calls += 1
        if self.raise_exc is not None:
            raise self.raise_exc
        return list(self.next)


def iso(dt: datetime) -> str:
    return dt.astimezone(UTC).isoformat().replace("+00:00", "Z")


def make_settings(tmp: Path, target: str = "incluster", **extra: str) -> Settings:
    repo = tmp / "repo"
    scripts = repo / "infra" / "scripts"
    if not scripts.exists():
        shutil.copytree(HERE / "fake-scripts", scripts)
    (tmp / "key").write_text(KEY + "\n")
    env = {
        "DEMO_TARGET": target,
        "FYP_REPO_ROOT": str(repo),
        "DEMO_EVIDENCE_ROOT": str(tmp / "evidence"),
        "DEMO_RUN_SCRIPT": str(FAKE_RUN),
        "DEMO_KEY_FILE": str(tmp / "key"),
        "DEMO_LOADGEN_URL": "http://loadgen.test:8080",
        "HOME": str(tmp / "home"),
        **extra,
    }
    return Settings.from_env(env)


class Harness:
    """A controller with a fake recovery check and fake clock, and an ASGI client."""

    def __init__(self, tmp: Path, findings: list[str] | None = None, loadgen=None, **settings_extra: str) -> None:
        self.tmp = tmp
        self.settings = make_settings(tmp, **settings_extra)
        self.clock = FakeClock()
        self.guard = KeyGuard(self.settings.key_file, clock=self.clock)
        self.recovery = FakeRecovery(findings)
        handler = loadgen or (lambda req: httpx2.Response(404))
        self.lg_http = httpx2.AsyncClient(transport=httpx2.MockTransport(handler), trust_env=False)
        self.ctl = Controller(self.settings, self.lg_http, self.recovery, self.guard.configured,
                              recheck_s=0.05, live_period_s=0.05)
        self.app = create_app(self.ctl, self.guard)
        self.client = httpx2.AsyncClient(transport=httpx2.ASGITransport(app=self.app), base_url="http://demo")

    async def ready(self) -> None:
        """Run the startup check once (all clear unless findings were given)."""
        await self.ctl.check_once()
        self.ctl._rest_phase()

    async def get(self, path: str, key: str | None = None, **kw):
        headers = {"X-Demo-Key": key} if key is not None else {}
        return await self.client.get(path, headers=headers, **kw)

    async def post(self, path: str, key: str | None = KEY, json_body=None):
        headers = {"X-Demo-Key": key} if key is not None else {}
        return await self.client.post(path, headers=headers, json=json_body)

    async def start(self, arm: str = "proactive", scenario: str = "slow-then-crash"):
        return await self.post("/api/demo/runs", json_body={"arm": arm, "scenario": scenario})

    async def wait_for(self, pred, timeout: float = 10.0, what: str = "condition") -> None:
        loop = asyncio.get_running_loop()
        end = loop.time() + timeout
        while not pred():
            if loop.time() > end:
                raise AssertionError(f"timed out waiting for {what}; phase {self.ctl.phase}")
            await asyncio.sleep(0.02)

    async def wait_idle(self, timeout: float = 15.0) -> None:
        await self.wait_for(lambda: not self.ctl.busy, timeout, "the run to end")

    async def close(self) -> None:
        await self.ctl.shutdown()
        await self.client.aclose()
        await self.lg_http.aclose()


def write_plan(path: Path, lines: list[str]) -> Path:
    path.write_text("\n".join(lines) + "\n")
    return path


def emit(obj: dict) -> str:
    return "emit " + json.dumps(obj)


def now_plus(seconds: float) -> datetime:
    return datetime.now(UTC) + timedelta(seconds=seconds)


@pytest.fixture
def run_async():
    def runner(coro):
        return asyncio.run(coro)

    return runner


def assert_envelope(resp, status: int, code: str) -> dict:
    assert resp.status_code == status, resp.text
    body = resp.json()
    assert set(body) == {"error"}
    err = body["error"]
    assert set(err) == {"code", "message", "retryable", "request_id"}
    assert err["code"] == code
    import uuid

    uuid.UUID(err["request_id"])
    return err
