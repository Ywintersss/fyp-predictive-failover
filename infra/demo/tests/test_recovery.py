"""Recovery on start (plan 5.2 rule 5), through fake A3 scripts and a mocked L1."""

import asyncio

import httpx2
import pytest
from conftest import KEY, assert_envelope, make_settings

from demo_control.app import create_app
from demo_control.keyguard import KeyGuard
from demo_control.recovery import RecoveryCheck
from demo_control.runner import Controller

IDLE_L1 = {"state": "idle", "run_id": None, "ends_at": None, "checked_at": "2026-12-08T02:00:00Z", "mode": None}
RUNNING_L1 = {"state": "running", "run_id": "r-20261208T015900Z-0f0f", "ends_at": "2026-12-08T02:07:00Z",
              "checked_at": "2026-12-08T02:00:00Z", "mode": "evaluation"}


def l1_handler(state: dict):
    def handler(req: httpx2.Request) -> httpx2.Response:
        assert req.url.path == "/api/loadgen/status"
        if state.get("fail"):
            return httpx2.Response(500, json={"error": "boom"})
        return httpx2.Response(200, json=state["body"])

    return handler


def findings(tmp_path, monkeypatch, env: dict[str, str], l1=None, target="incluster"):
    for k in ("FAKE_NETCHAOS", "FAKE_FROZEN", "FAKE_FREEZE_FAIL", "FAKE_CP"):
        monkeypatch.delenv(k, raising=False)
    for k, v in env.items():
        monkeypatch.setenv(k, v)
    calls = tmp_path / "calls.txt"
    monkeypatch.setenv("FAKE_CALLS", str(calls))
    s = make_settings(tmp_path, target=target)
    state = l1 if l1 is not None else {"body": IDLE_L1}

    async def go():
        async with httpx2.AsyncClient(transport=httpx2.MockTransport(l1_handler(state)), trust_env=False) as http:
            return await RecoveryCheck(s, http).findings()

    out = asyncio.run(go())
    return out, (calls.read_text() if calls.exists() else "")


def test_all_clear(tmp_path, monkeypatch):
    out, calls = findings(tmp_path, monkeypatch, {})
    assert out == []
    for c in ("netchaos.sh check", "freeze-kill.sh --check patroni-0", "freeze-kill.sh --check patroni-1",
              "freeze-kill.sh --check patroni-2", "cp-ctl.sh status"):
        assert f"call {c} FYP_TARGET=incluster" in calls
    assert "eks-run.sh" not in calls


@pytest.mark.parametrize(
    "env,l1,expect",
    [
        ({"FAKE_NETCHAOS": "found"}, None, "NetworkChaos found"),
        ({"FAKE_FROZEN": "patroni-2"}, None, "patroni-2: CHECK: FAIL target cgroup.events shows frozen 1"),
        ({}, {"body": RUNNING_L1}, "Load Generator is running (run r-20261208T015900Z-0f0f, mode evaluation)"),
        ({"FAKE_CP": "armed"}, None, "control plane is armed (run r-20261208T010000Z-abcd)"),
    ],
    ids=["networkchaos", "frozen", "loadgen-running", "cp-armed"],
)
def test_each_finding(tmp_path, monkeypatch, env, l1, expect):
    out, _ = findings(tmp_path, monkeypatch, env, l1)
    assert len(out) == 1 and expect in out[0], out


@pytest.mark.parametrize(
    "env,l1,expect",
    [
        ({"FAKE_NETCHAOS": "fail"}, None, "could not list NetworkChaos"),
        ({"FAKE_FREEZE_FAIL": "1"}, None, "freeze check failed (exit 1)"),
        ({}, {"fail": True}, "Load Generator status could not be read"),
        ({"FAKE_CP": "fail"}, None, "control plane status could not be read"),
    ],
    ids=["netchaos-error", "freeze-error", "l1-error", "cp-error"],
)
def test_check_errors_are_findings(tmp_path, monkeypatch, env, l1, expect):
    out, _ = findings(tmp_path, monkeypatch, env, l1)
    assert any(expect in f for f in out), out


def test_missing_script_is_a_finding(tmp_path, monkeypatch):
    s = make_settings(tmp_path)
    (s.scripts_dir / "cp-ctl.sh").unlink()
    out, _ = findings(tmp_path, monkeypatch, {})
    assert len(out) == 1 and "control plane status could not be read" in out[0]


def test_eks_goes_through_eks_run(tmp_path, monkeypatch):
    out, calls = findings(tmp_path, monkeypatch, {}, target="eks")
    assert out == []  # cp-ctl's JSON is found after eks-run.sh's header lines
    assert calls.count("call eks-run.sh") == 5
    assert "call cp-ctl.sh status FYP_TARGET=eks" in calls


def test_controller_blocks_and_unblocks(tmp_path, monkeypatch):
    for k in ("FAKE_NETCHAOS", "FAKE_FROZEN", "FAKE_FREEZE_FAIL", "FAKE_CP"):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv("FAKE_CP", "armed")
    s = make_settings(tmp_path)
    state = {"body": IDLE_L1}

    async def go():
        http = httpx2.AsyncClient(transport=httpx2.MockTransport(l1_handler(state)), trust_env=False)
        guard = KeyGuard(s.key_file)
        ctl = Controller(s, http, RecoveryCheck(s, http), guard.configured, recheck_s=0.1)
        app = create_app(ctl, guard)
        client = httpx2.AsyncClient(transport=httpx2.ASGITransport(app=app), base_url="http://demo")
        try:
            assert (await client.get("/api/demo/status")).json()["message"] == "Startup check in progress"
            ctl.start_background()
            for _ in range(200):
                st = (await client.get("/api/demo/status")).json()
                if st["message"] != "Startup check in progress":
                    break
                await asyncio.sleep(0.02)
            assert st["phase"] == "blocked" and "control plane is armed" in st["message"]
            r = await client.post("/api/demo/runs", headers={"X-Demo-Key": KEY},
                                  json={"arm": "reactive", "scenario": "slow-recovers"})
            assert "control plane is armed" in assert_envelope(r, 503, "DEMO_BLOCKED")["message"]
            # Leftover cleared by the user: the next 30 s round (0.1 s here) unblocks.
            monkeypatch.setenv("FAKE_CP", "idle")
            for _ in range(200):
                st = (await client.get("/api/demo/status")).json()
                if st["phase"] == "idle":
                    break
                await asyncio.sleep(0.02)
            assert st["phase"] == "idle" and st["message"] is None
        finally:
            await ctl.shutdown()
            await client.aclose()
            await http.aclose()

    asyncio.run(go())


def test_recovery_exception_blocks(tmp_path):
    from conftest import Harness

    async def go():
        h = Harness(tmp_path)
        h.recovery.raise_exc = RuntimeError("kaboom")
        try:
            await h.ready()
            st = (await h.client.get("/api/demo/status")).json()
            assert st["phase"] == "blocked" and "recovery check error: RuntimeError: kaboom" in st["message"]
        finally:
            await h.close()

    asyncio.run(go())


def test_nothing_thaws_or_deletes():
    # The checks call only the read-only modes.
    import inspect

    from demo_control import recovery

    src = inspect.getsource(recovery)
    for word in ("--kill-frozen", "delete", "disarm\"", "apply", "--run", "--watch"):
        assert f'"{word}' not in src and f"'{word}" not in src
