"""Seam test (ruling P11): A4's golden demo-run.sh stdout through the API's parser.

infra/scripts/tests/demo-run/golden/*.jsonl are written by A4's suite (F6) and
read here only. Each file is checked twice:
  1. line by line through Controller.handle_line: no line refused, and the
     phase sequence as the table lists;
  2. end to end: Start through the API with the fake demo-run.sh replaying the
     file as the child's stdout, then exiting with the case's exit code (A4's
     report: 0 completed, 3 aborted). Then: no line ignored, the milestones as
     listed, t_inj_s = milestone.at - injection.at from the file's own times,
     the last recommendation line's object in X1 (R1), the report validated as
     DemoReport (or absent), and the end reason.
"""

import json
from datetime import datetime
from pathlib import Path

import pytest
from conftest import Harness, write_plan
from wallet_contract.models.demo import DemoReport, Recommendation

from demo_control.runner import Controller, parse_at

REPO = Path(__file__).resolve().parents[3]
GOLDEN = REPO / "infra/scripts/tests/demo-run/golden"

FULL = ("preparing", "warming_up", "fault_armed", "observing", "reporting", "resetting")
CASES = {
    # file: (exit code, arm, phases in order, milestone kinds at the end, report, end reason, last message)
    "a1": (0, "proactive", FULL,
           {"load_started", "fault_ready", "fault_pressed", "fault_injected", "promotion", "window_closed",
            "load_stopped", "primary_frozen", "act", "first_failed_write", "first_ack_after_promotion"},
           True, "completed", "killed member back, switchback to patroni-0, 60 s of quiet"),
    "a2": (0, "reactive", FULL,
           {"load_started", "fault_ready", "fault_pressed", "fault_injected", "window_closed", "load_stopped"},
           True, "completed", "killed member back, switchback to patroni-1, 60 s of quiet"),
    "a3": (0, "proactive", FULL,
           {"load_started", "fault_ready", "fault_pressed", "fault_injected", "promotion", "window_closed",
            "load_stopped", "act", "first_failed_write", "first_ack_after_promotion"},
           True, "completed", "killed member back, switchback to patroni-0, 60 s of quiet"),
    "b-fault-timeout": (3, "reactive", ("preparing", "warming_up", "fault_armed", "resetting"),
                        {"load_started", "fault_ready", "load_stopped"},
                        False, "aborted", "aborted: Inject fault not pressed within 30 s"),
    "incluster-kind": (0, "proactive", FULL,
                       {"load_started", "fault_ready", "fault_pressed", "fault_injected", "promotion",
                        "window_closed", "load_stopped", "act", "first_failed_write", "first_ack_after_promotion"},
                       True, "completed", "killed member back, switchback to patroni-0, 60 s of quiet"),
    "sigterm-observing-after-freeze": (
        3, "reactive", ("preparing", "warming_up", "fault_armed", "observing", "resetting"),
        {"load_started", "fault_ready", "fault_pressed", "fault_injected", "load_stopped", "primary_frozen"},
        False, "aborted", "a NetworkChaos remains (see netchaos-check-final.txt)"),
}
# R1: the recommend arm. ALWAYS are the kinds of every run that reaches its report.
ALWAYS = {"load_started", "fault_ready", "fault_pressed", "fault_injected", "window_closed", "load_stopped"}
MOVED = {"promotion", "first_failed_write", "first_ack_after_promotion"}
BACK = "killed member back, switchback to patroni-0, 60 s of quiet"
ABORTED = ("preparing", "warming_up", "fault_armed", "observing", "resetting")
CASES |= {
    "recommend-approve": (0, "recommend", FULL, ALWAYS | MOVED | {"recommended", "act", "primary_frozen"},
                          True, "completed", BACK),
    "recommend-approve-slow-recovers": (0, "recommend", FULL, ALWAYS | MOVED | {"recommended", "act"},
                                        True, "completed", BACK),
    "recommend-decline": (0, "recommend", FULL, ALWAYS | {"recommended"}, True, "completed", BACK),
    "recommend-expired": (0, "recommend", FULL, ALWAYS | MOVED | {"recommended", "primary_frozen"},
                          True, "completed", BACK),
    "recommend-too-late": (0, "recommend", FULL, ALWAYS | MOVED | {"recommended", "primary_frozen"},
                           True, "completed", BACK),
    "recommend-none": (0, "recommend", FULL, ALWAYS, True, "completed", BACK),
    "recommend-switchover-failed": (0, "recommend", FULL, ALWAYS | MOVED | {"recommended", "act", "primary_frozen"},
                                    True, "completed", BACK),
    "recommend-leader-moved": (0, "recommend", FULL, ALWAYS | MOVED | {"recommended"}, True, "completed", BACK),
    "recommend-abort-pending": (
        3, "recommend", ABORTED, (ALWAYS - {"window_closed"}) | {"recommended", "primary_frozen"},
        False, "aborted", "aborted: SIGTERM in phase observing"),
    "recommend-abort-switching": (
        3, "recommend", ABORTED, (ALWAYS - {"window_closed"}) | {"recommended", "act", "promotion", "primary_frozen"},
        False, "aborted", "aborted: SIGTERM in phase observing"),
}
# The states each file sends, in order, as state or state:switchover.
STATES = {
    "recommend-approve": ["pending", "approved", "approved:ok"],
    "recommend-approve-slow-recovers": ["pending", "approved", "approved:ok"],
    "recommend-decline": ["pending", "declined"],
    "recommend-expired": ["pending", "expired"],
    "recommend-too-late": ["too_late"],
    "recommend-none": [],
    "recommend-switchover-failed": ["pending", "approved", "approved:failed"],
    "recommend-leader-moved": ["pending", "approved", "approved:failed"],
    "recommend-abort-pending": ["pending", "expired"],
    "recommend-abort-switching": ["pending", "approved", "approved:ok"],
}


def recommendations(name: str) -> list[Recommendation]:
    objs = [json.loads(ln) for ln in lines_of(name)]
    return [Recommendation.model_validate(o["recommendation"]) for o in objs if o["type"] == "recommendation"]


@pytest.mark.parametrize("name", sorted(CASES))
def test_recommendation_lines_are_the_contracts(name: str) -> None:
    recs = recommendations(name)
    assert [r.state + (f":{r.switchover}" if r.switchover else "") for r in recs] == STATES.get(name, [])


def test_the_table_covers_every_golden_file() -> None:
    assert sorted(p.stem for p in GOLDEN.glob("*.jsonl")) == sorted(CASES)


def lines_of(name: str) -> list[str]:
    return [ln for ln in (GOLDEN / f"{name}.jsonl").read_text().splitlines() if ln.strip()]


def expected_from_file(name: str) -> tuple[str, dict[str, datetime], datetime | None, dict | None]:
    """Run ID, last time per milestone kind, injection time and report, read straight from the file."""
    run_id, ms, inj, report = None, {}, None, None
    for ln in lines_of(name):
        o = json.loads(ln)
        if o["type"] == "run_id":
            run_id = o["run_id"]
        elif o["type"] == "milestone":
            ms[o["kind"]] = datetime.fromisoformat(o["at"].replace("Z", "+00:00"))
        elif o["type"] == "injection":
            inj = datetime.fromisoformat(o["at"].replace("Z", "+00:00"))
            ms["fault_injected"] = inj
        elif o["type"] == "report":
            report = o["report"]
    return run_id, ms, inj, report


@pytest.mark.parametrize("name", sorted(CASES))
def test_line_by_line_through_the_parser(name: str, tmp_path: Path) -> None:
    h = Harness(tmp_path)
    ctl: Controller = h.ctl
    phases = []
    for ln in lines_of(name):
        assert ctl.handle_line(ln), f"refused: {ln}"
        o = json.loads(ln)
        if o["type"] == "phase":
            assert ctl.phase == o["phase"]
            assert ctl.phase_since == parse_at(o["at"])
            phases.append(o["phase"])
    assert ctl.ignored_lines == 0
    assert tuple(phases) == CASES[name][2]


@pytest.mark.parametrize("name", sorted(CASES))
def test_end_to_end_through_start(name: str, tmp_path: Path, run_async, monkeypatch) -> None:
    rc, arm, _, kinds, has_report, end_reason, last_message = CASES[name]
    plan = write_plan(tmp_path / "plan.txt", [f"emit {ln}" for ln in lines_of(name)] + [f"exit {rc}"])
    monkeypatch.setenv("FAKE_PLAN", str(plan))
    run_id, file_ms, inj, file_report = expected_from_file(name)

    async def go():
        h = Harness(tmp_path, FYP_CLUSTER="kind")
        await h.ready()
        try:
            r = await h.start(arm=arm)
            assert r.status_code == 202, r.text
            await h.wait_idle()
            return h.ctl, (await h.client.get("/api/demo/status")).json()
        finally:
            await h.close()

    ctl, s = run_async(go())
    assert ctl.ignored_lines == 0
    assert ctl.exit_code == rc
    log = (ctl.run_dir / "demo-run.log").read_text() if ctl.run_dir else ""
    assert "ignored stdout line" not in log
    assert s["phase"] == "idle"
    assert s["end_reason"] == end_reason
    assert s["run_id"] == run_id
    assert s["message"] == last_message
    recs = recommendations(name)
    last = recs[-1].model_dump(mode="json") if recs else None
    assert s["recommendation"] == last
    assert s["theta"] == (None if arm == "reactive" else 0.25)
    if has_report:
        assert s["report"]["recommendation"] == last

    got = {m["kind"]: m for m in s["milestones"]}
    assert set(got) == kinds
    assert set(file_ms) == kinds
    for kind, at in file_ms.items():
        assert datetime.fromisoformat(got[kind]["at"]) == at, kind
        want = None if inj is None else round((at - inj).total_seconds(), 3)
        assert got[kind]["t_inj_s"] == want, kind
    if inj is not None:
        assert got["fault_injected"]["t_inj_s"] == 0.0
    else:
        assert all(m["t_inj_s"] is None for m in s["milestones"])
    # The fault deadline is fault_ready + 180 s, whatever --fault-timeout-s the script was given.
    ready = datetime.fromisoformat(got["fault_ready"]["at"])
    assert (datetime.fromisoformat(s["fault_deadline"]) - ready).total_seconds() == 180

    if has_report:
        assert file_report is not None
        DemoReport.model_validate(file_report)
        assert s["report"] is not None
        assert DemoReport.model_validate(s["report"]) == DemoReport.model_validate(file_report)
        assert s["report"]["run_id"] == run_id
    else:
        assert file_report is None
        assert s["report"] is None
