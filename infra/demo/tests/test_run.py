"""Scripted runs through the fake demo-run.sh (plan 5.3)."""

import json
import os
from datetime import datetime, timedelta

from conftest import RUN_ID, Harness, assert_envelope, emit, iso, now_plus, write_plan

REPORT = {
    "run_id": RUN_ID,
    "arm": "proactive",
    "scenario": "slow-then-crash",
    "theta": 0.25,
    "outcome": "failover",
    "injected_at": "2026-12-08T02:03:00Z",
    "window_s": 83.041,
    "failed_transfers": 107,
    "first_failed_at": "2026-12-08T02:03:16.435Z",
    "first_ack_after_promotion_at": "2026-12-08T02:03:19.520Z",
    "mttr_estimate_s": 3.085,
    "promoted_member": "patroni-1",
    "basis": "live_estimate",
}


def full_plan(tmp_path):
    """preparing (before the run ID) .. fault_armed, wait for inject, observing .. resetting, exit 0."""
    t = {k: now_plus(v) for k, v in {"prep": -5, "warm": -4, "load": -3.5, "armed": -2, "ready": -1.9}.items()}
    inj = now_plus(5)
    times = {
        "t": t,
        "inj": inj,
        "act": inj + timedelta(seconds=14.29),
        "promo1": inj + timedelta(seconds=18.5),
        "promo2": inj + timedelta(seconds=17.81),
    }
    plan = [
        emit({"type": "phase", "phase": "preparing", "at": iso(t["prep"]), "message": "pre-run gate"}),
        "stderr gate details on stderr",
        emit({"type": "run_id", "run_id": RUN_ID}),
        emit({"type": "phase", "phase": "warming_up", "at": iso(t["warm"])}),
        emit({"type": "milestone", "kind": "load_started", "at": iso(t["load"])}),
        emit({"type": "phase", "phase": "fault_armed", "at": iso(t["armed"])}),
        emit({"type": "milestone", "kind": "fault_ready", "at": iso(t["ready"])}),
        "wait_inject",
        emit({"type": "milestone", "kind": "fault_pressed", "at": iso(now_plus(0))}),
        emit({"type": "phase", "phase": "observing", "at": iso(now_plus(0))}),
        "sleep 0.3",
        emit({"type": "milestone", "kind": "act", "at": iso(times["act"])}),
        "sleep 0.3",
        emit({"type": "injection", "at": iso(inj)}),
        emit({"type": "milestone", "kind": "promotion", "at": iso(times["promo1"])}),
        "sleep 0.3",
        emit({"type": "milestone", "kind": "promotion", "at": iso(times["promo2"])}),
        emit({"type": "phase", "phase": "reporting", "at": iso(now_plus(0))}),
        emit({"type": "report", "report": REPORT}),
        "sleep 0.2",
        emit({"type": "phase", "phase": "resetting", "at": iso(now_plus(0))}),
        "sleep 0.2",
        "exit 0",
    ]
    return write_plan(tmp_path / "plan.txt", plan), times


def ms(status: dict) -> dict:
    return {m["kind"]: m for m in status["milestones"]}


def test_full_run_start_to_idle(tmp_path, run_async, monkeypatch):
    plan, times = full_plan(tmp_path)
    monkeypatch.setenv("FAKE_PLAN", str(plan))

    async def go():
        h = Harness(tmp_path, FYP_CLUSTER="kind")
        await h.ready()
        try:
            r = await h.start()
            assert r.status_code == 202, r.text
            s = r.json()
            assert s["phase"] == "preparing" and s["arm"] == "proactive" and s["theta"] == 0.25
            assert s["scenario"] == "slow-then-crash" and s["run_id"] is None and s["report"] is None

            # Phase lines before the run ID are taken.
            await h.wait_for(lambda: h.ctl.phase == "fault_armed" and "fault_ready" in h.ctl.milestones,
                             what="fault_armed")
            s = (await h.client.get("/api/demo/status")).json()
            assert s["run_id"] == RUN_ID
            assert s["fault_enabled"] is True
            ready = datetime.fromisoformat(ms(s)["fault_ready"]["at"])
            assert datetime.fromisoformat(s["fault_deadline"]) == ready + timedelta(seconds=180)
            assert all(m["t_inj_s"] is None for m in s["milestones"])  # injection not known yet
            assert s["message"] == "pre-run gate"

            # A second Start while busy.
            assert_envelope(await h.start(), 409, "DEMO_BUSY")

            r = await h.post("/api/demo/runs/current/fault")
            assert r.status_code == 202
            assert r.json()["fault_enabled"] is False
            assert_envelope(await h.post("/api/demo/runs/current/fault"), 409, "DEMO_WRONG_PHASE")
            assert (h.ctl.run_dir / "inject").exists()

            await h.wait_for(lambda: "act" in h.ctl.milestones, what="act")
            s = (await h.client.get("/api/demo/status")).json()
            assert ms(s)["act"]["t_inj_s"] is None  # still before the injection line

            await h.wait_for(lambda: h.ctl.injection is not None, what="injection")
            s = (await h.client.get("/api/demo/status")).json()
            m = ms(s)
            assert m["fault_injected"]["t_inj_s"] == 0.0
            assert m["act"]["t_inj_s"] == 14.29  # anchored after the fact
            assert m["load_started"]["t_inj_s"] < 0
            assert m["fault_ready"]["t_inj_s"] < 0

            await h.wait_idle()
            s = (await h.client.get("/api/demo/status")).json()
            assert s["phase"] == "idle" and s["end_reason"] == "completed"
            m = ms(s)
            assert m["promotion"]["t_inj_s"] == 17.81  # the later line replaced the earlier
            assert [x["kind"] for x in s["milestones"]].count("promotion") == 1
            ats = [x["at"] for x in s["milestones"]]
            assert ats == sorted(ats, key=datetime.fromisoformat)
            assert s["report"]["failed_transfers"] == 107 and s["report"]["basis"] == "live_estimate"
            assert s["run_id"] == RUN_ID
            assert h.recovery.calls == 1  # the startup check only: exit 0 runs none

            # Folder, arguments, environment, stderr log.
            run_dir = h.ctl.run_dir
            assert run_dir.parent == h.settings.evidence_root / "demo"
            stamp, hex4 = run_dir.name.rsplit("-", 1)
            datetime.strptime(stamp, "%Y%m%dT%H%M%SZ")
            assert len(hex4) == 4 and int(hex4, 16) >= 0
            args = (run_dir / "args.txt").read_text()
            assert (f"args=--arm proactive --scenario slow-then-crash --dir {run_dir} --fault-timeout-s 180"
                    in args)
            assert "FYP_TARGET=incluster" in args and "FYP_CLUSTER=kind" in args
            assert f"FYP_REPO_ROOT={h.settings.repo_root}" in args
            assert f"cwd={h.settings.repo_root}" in args
            log = (run_dir / "demo-run.log").read_text()
            assert "gate details on stderr" in log and "demo-run.sh exit 0: completed" in log

            # The report stays until the next Start, which clears it.
            write_plan(plan, ["sleep 0.2", "exit 0"])
            r = await h.start(arm="reactive", scenario="slow-recovers")
            s = r.json()
            assert s["report"] is None and s["milestones"] == [] and s["run_id"] is None
            assert s["end_reason"] is None and s["theta"] is None and s["arm"] == "reactive"
            assert h.ctl.run_dir != run_dir
            await h.wait_idle()
        finally:
            await h.close()

    run_async(go())


def test_fault_before_fault_armed_and_abort_when_idle(tmp_path, run_async, monkeypatch):
    plan = write_plan(tmp_path / "plan.txt", [
        emit({"type": "phase", "phase": "preparing", "at": iso(now_plus(0)), "message": "trap set"}),
        "sleep 30",
    ])
    monkeypatch.setenv("FAKE_PLAN", str(plan))

    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            assert_envelope(await h.post("/api/demo/runs/current/abort"), 409, "DEMO_NOT_RUNNING")
            assert (await h.start()).status_code == 202
            await h.wait_for(lambda: h.ctl.message == "trap set", what="the script's first line")
            err = assert_envelope(await h.post("/api/demo/runs/current/fault"), 409, "DEMO_WRONG_PHASE")
            assert "preparing" in err["message"]
            assert not (h.ctl.run_dir / "inject").exists()
            assert (await h.post("/api/demo/runs/current/abort")).status_code == 202
            await h.wait_idle()
            assert h.ctl.end_reason == "aborted"
        finally:
            await h.close()

    run_async(go())


def test_abort_kills_the_whole_group(tmp_path, run_async, monkeypatch):
    plan = write_plan(tmp_path / "plan.txt", [
        emit({"type": "run_id", "run_id": RUN_ID}),
        emit({"type": "phase", "phase": "warming_up", "at": iso(now_plus(0))}),
        "child",
        "sleep 60",
    ])
    monkeypatch.setenv("FAKE_PLAN", str(plan))

    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            await h.start()
            pidfile = lambda: h.ctl.run_dir / "child.pid"  # noqa: E731
            await h.wait_for(lambda: pidfile().exists() and pidfile().read_text().strip(), what="grandchild")
            child = int(pidfile().read_text())
            os.kill(child, 0)  # alive
            r = await h.post("/api/demo/runs/current/abort")
            assert r.status_code == 202 and r.json()["phase"] == "warming_up"  # stays as the script reports
            await h.wait_idle()
            assert h.ctl.end_reason == "aborted" and h.ctl.phase == "idle"
            assert h.recovery.calls == 2  # startup + the check after exit 3

            def gone() -> bool:
                try:
                    os.kill(child, 0)
                except ProcessLookupError:
                    return True
                # A zombie is gone too: its parent (the fake) has exited, init reaps it.
                with open(f"/proc/{child}/stat") as fh:
                    return fh.read().split()[2] == "Z"

            await h.wait_for(gone, 5, "the grandchild to end")
            # Abort in resetting (the trap printed resetting before exit): now idle, so 409.
            assert_envelope(await h.post("/api/demo/runs/current/abort"), 409, "DEMO_NOT_RUNNING")
        finally:
            await h.close()

    run_async(go())


def test_abort_refused_while_resetting(tmp_path, run_async, monkeypatch):
    plan = write_plan(tmp_path / "plan.txt", [
        emit({"type": "phase", "phase": "resetting", "at": iso(now_plus(0))}),
        "sleep 1",
        "exit 0",
    ])
    monkeypatch.setenv("FAKE_PLAN", str(plan))

    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            await h.start()
            await h.wait_for(lambda: h.ctl.phase == "resetting", what="resetting")
            assert_envelope(await h.post("/api/demo/runs/current/abort"), 409, "DEMO_NOT_RUNNING")
            await h.wait_idle()
            assert h.ctl.end_reason == "completed"
        finally:
            await h.close()

    run_async(go())


def test_fault_deadline(tmp_path, run_async, monkeypatch):
    plan = write_plan(tmp_path / "plan.txt", [
        emit({"type": "phase", "phase": "fault_armed", "at": iso(now_plus(-181))}),
        emit({"type": "milestone", "kind": "fault_ready", "at": iso(now_plus(-180.5))}),
        "sleep 30",
    ])
    monkeypatch.setenv("FAKE_PLAN", str(plan))

    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            await h.start()
            await h.wait_for(lambda: h.ctl.fault_deadline is not None, what="fault_ready")
            s = (await h.client.get("/api/demo/status")).json()
            assert s["phase"] == "fault_armed" and s["fault_enabled"] is False
            err = assert_envelope(await h.post("/api/demo/runs/current/fault"), 409, "DEMO_WRONG_PHASE")
            assert "deadline" in err["message"]
            assert not (h.ctl.run_dir / "inject").exists()
            await h.post("/api/demo/runs/current/abort")
            await h.wait_idle()
        finally:
            await h.close()

    run_async(go())


def run_exit(tmp_path, run_async, monkeypatch, rc: int, lines=None, findings=None):
    plan = write_plan(tmp_path / "plan.txt", [
        emit({"type": "run_id", "run_id": RUN_ID}),
        emit({"type": "phase", "phase": "preparing", "at": iso(now_plus(0))}),
        *(lines or []),
        f"exit {rc}",
    ])
    monkeypatch.setenv("FAKE_PLAN", str(plan))
    out = {}

    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            h.recovery.next = list(findings or [])
            await h.start()
            await h.wait_idle()
            out["status"] = (await h.client.get("/api/demo/status")).json()
            out["calls"] = h.recovery.calls
            out["log"] = (h.ctl.run_dir / "demo-run.log").read_text()
            out["ignored"] = h.ctl.ignored_lines
            if findings:
                out["start"] = await h.start()
        finally:
            await h.close()

    run_async(go())
    return out


def test_exit_1_error_with_message_and_recovery_check(tmp_path, run_async, monkeypatch):
    out = run_exit(tmp_path, run_async, monkeypatch, 1, [emit({"type": "error", "message": "netchaos apply failed"})])
    s = out["status"]
    assert s["end_reason"] == "error" and s["phase"] == "idle" and s["message"] == "netchaos apply failed"
    assert out["calls"] == 2


def test_exit_1_with_a_finding_blocks(tmp_path, run_async, monkeypatch):
    out = run_exit(tmp_path, run_async, monkeypatch, 1, findings=["patroni-1: CHECK: FAIL frozen 1"])
    s = out["status"]
    assert s["phase"] == "blocked" and "patroni-1" in s["message"] and s["end_reason"] == "error"
    err = assert_envelope(out["start"], 503, "DEMO_BLOCKED")
    assert "patroni-1" in err["message"]


def test_exit_2_gate_failed_no_recovery_check(tmp_path, run_async, monkeypatch):
    out = run_exit(tmp_path, run_async, monkeypatch, 2)
    assert out["status"]["end_reason"] == "gate_failed" and out["status"]["phase"] == "idle"
    assert out["calls"] == 1


def test_unknown_exit_code_is_error(tmp_path, run_async, monkeypatch):
    out = run_exit(tmp_path, run_async, monkeypatch, 7)
    s = out["status"]
    assert s["end_reason"] == "error" and "exit 7" in s["message"]
    assert out["calls"] == 2


def test_malformed_lines_are_logged_and_skipped(tmp_path, run_async, monkeypatch, caplog):
    junk = [
        "emit this is not json",
        "emit [1, 2]",
        'emit {"type": "bogus"}',
        'emit {"type": "milestone", "kind": "teleport", "at": "2026-12-08T02:00:00Z"}',
        'emit {"type": "phase", "phase": "observing", "at": "yesterday"}',
        'emit {"type": "phase", "phase": "blocked", "at": "2026-12-08T02:00:00Z"}',
        'emit {"type": "milestone", "kind": "act", "at": "2026-12-08T02:00:00"}',
        'emit {"type": "run_id", "run_id": "demo-1234"}',
        'emit {"type": "report", "report": {"run_id": "x"}}',
        emit({"type": "milestone", "kind": "act", "at": "2026-12-08T02:00:00Z"}),
    ]
    out = run_exit(tmp_path, run_async, monkeypatch, 0, junk)
    s = out["status"]
    assert out["ignored"] == 9
    assert s["end_reason"] == "completed" and s["report"] is None
    assert [m["kind"] for m in s["milestones"]] == ["act"]
    assert out["log"].count("demo-control: ignored stdout line:") == 9
    assert "this is not json" in out["log"]
    assert "ignored a demo-run.sh stdout line" in caplog.text


def test_script_cannot_start(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path, DEMO_RUN_SCRIPT=str(tmp_path / "missing.sh"))
        await h.ready()
        try:
            err = assert_envelope(await h.start(), 500, "INTERNAL_ERROR")
            assert "could not be started" in err["message"]
            s = (await h.client.get("/api/demo/status")).json()
            assert s["phase"] == "idle" and s["end_reason"] == "error"
            assert not h.ctl.busy
        finally:
            await h.close()

    run_async(go())


def test_shutdown_sends_sigterm_and_waits(tmp_path, run_async, monkeypatch):
    plan = write_plan(tmp_path / "plan.txt", [
        emit({"type": "phase", "phase": "warming_up", "at": iso(now_plus(0))}),
        "sleep 60",
    ])
    monkeypatch.setenv("FAKE_PLAN", str(plan))

    async def go():
        h = Harness(tmp_path)
        await h.ready()
        await h.start()
        await h.wait_for(lambda: h.ctl.phase == "warming_up", what="warming_up")
        proc = h.ctl.proc
        await h.close()
        assert proc.returncode == 3  # the trap's exit: SIGTERM, not SIGKILL

    run_async(go())


def test_report_line_round_trip():
    # The fixture report is a valid DemoReport (guards the tests above).
    from wallet_contract.models.demo import DemoReport

    DemoReport.model_validate(json.loads(json.dumps(REPORT)))
