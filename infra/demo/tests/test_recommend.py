"""The recommend arm in the API: the decision route, the recommendation line, its life in X1 (R1; D608 to D611)."""

import os
import signal
from datetime import timedelta

import pytest
from conftest import KEY, RUN_ID, Harness, assert_envelope, emit, iso, now_plus, write_plan

PATH = "/api/demo/runs/current/decision"
NONE = "No recommendation is waiting for a decision."
SENT = "A decision was already sent."
CLOSED = "The decision window is closed."


def rec(state: str = "pending", left_s: float = 14.0, **kw) -> dict:
    offered = now_plus(left_s - 15)
    r = {"raised_at": iso(offered - timedelta(seconds=0.8)), "offered_at": iso(offered), "score": 0.2929, "theta": 0.25,
         "deadline": iso(offered + timedelta(seconds=15)), "state": state, "decided_at": None, "switchover": None}
    return r | kw


def line(r) -> str:
    return emit({"type": "recommendation", "recommendation": r})


def plan(tmp_path, *lines: str, end: str = "sleep 30"):
    return write_plan(tmp_path / "plan.txt", [
        emit({"type": "run_id", "run_id": RUN_ID}),
        emit({"type": "phase", "phase": "observing", "at": iso(now_plus(0)), "message": "observing"}),
        *lines, emit({"type": "milestone", "kind": "load_started", "at": iso(now_plus(0))}), end])


@pytest.fixture
def held(tmp_path, run_async, monkeypatch):
    """held(lines, test): a recommend run whose script has printed the lines, then the async test."""
    def go(lines, test, end="sleep 30"):
        monkeypatch.setenv("FAKE_PLAN", str(plan(tmp_path, *lines, end=end)))

        async def main():
            h = Harness(tmp_path)
            await h.ready()
            try:
                r = await h.start(arm="recommend")
                assert r.status_code == 202, r.text
                assert r.json()["arm"] == "recommend" and r.json()["theta"] == 0.25
                assert r.json()["recommendation"] is None
                await h.wait_for(lambda: "load_started" in h.ctl.milestones, what="the script's lines")
                await test(h)
            finally:
                await h.close()

        run_async(main())
    return go


async def decide(h: Harness, decision: str = "approve"):
    return await h.post(PATH, json_body={"decision": decision})


def refusal(resp) -> str:
    err = assert_envelope(resp, 409, "DEMO_WRONG_PHASE")
    assert err["retryable"] is False
    return err["message"]


@pytest.mark.parametrize(("decision", "message"), [
    ("approve", "Approval sent; the switchover starts in a moment."), ("decline", "Decline sent.")])
def test_a_decision_is_written_once(held, decision, message):
    async def test(h):
        assert "--arm recommend " in (h.ctl.run_dir / "args.txt").read_text()
        r = await decide(h, decision)
        assert r.status_code == 202, r.text
        s = r.json()
        # The script, not the API, changes the state.
        assert s["message"] == message and s["recommendation"]["state"] == "pending"
        assert (h.ctl.run_dir / "decision").read_text() == f"{decision}\n"
        for again in ("approve", "decline"):
            assert refusal(await decide(h, again)) == SENT
        # Also once the script has taken it, and after the deadline (ruling 10: the file comes first).
        assert h.ctl.handle_line(line(rec("approved", decided_at=iso(now_plus(0)))).removeprefix("emit "))
        assert refusal(await decide(h)) == SENT
        assert (h.ctl.run_dir / "decision").read_text() == f"{decision}\n"

    held([line(rec())], test)


def test_no_run_is_refused(tmp_path, run_async):
    async def go():
        h = Harness(tmp_path)
        await h.ready()
        try:
            assert refusal(await decide(h)) == NONE
        finally:
            await h.close()

    run_async(go())


def test_before_any_recommendation(held):
    async def test(h):
        assert refusal(await decide(h)) == NONE
        assert not (h.ctl.run_dir / "decision").exists()

    held([], test)


@pytest.mark.parametrize("r", [
    rec("expired"), rec("too_late", offered_at=None, deadline=None), rec("pending", left_s=-0.1)],
    ids=["expired", "too_late", "pending past its deadline"])
def test_the_window_is_closed(held, r):
    async def test(h):
        assert refusal(await decide(h)) == CLOSED
        assert not (h.ctl.run_dir / "decision").exists()

    held([line(r)], test)


def test_the_deadline_itself_is_closed(held):
    async def test(h):
        deadline = h.ctl.recommendation.deadline
        h.ctl.now = lambda: deadline
        assert refusal(await decide(h)) == CLOSED
        h.ctl.now = lambda: deadline - timedelta(milliseconds=1)
        assert (await decide(h)).status_code == 202

    held([line(rec())], test)


def test_422_429_401_come_before_the_route(held):
    async def test(h):
        for body in (None, {}, {"decision": "maybe"}, {"decision": "approve", "theta": 0.1}):
            assert_envelope(await h.post(PATH, key="wrong", json_body=body), 422, "VALIDATION_ERROR")
        assert_envelope(await h.post(PATH, key=None, json_body={"decision": "approve"}), 422, "VALIDATION_ERROR")
        for _ in range(5):  # none of the 422s counted
            assert_envelope(await h.post(PATH, key="wrong", json_body={"decision": "approve"}), 401, "DEMO_BAD_KEY")
        assert_envelope(await h.post(PATH, key=KEY, json_body={"decision": "approve"}), 429, "DEMO_RATE_LIMITED")
        assert not (h.ctl.run_dir / "decision").exists()

    held([line(rec())], test)


def test_the_line_replaces_the_recommendation_and_bad_ones_are_ignored(held):
    bad = [rec("maybe"), rec(score=None), rec() | {"raised_at": "2026-12-12T02:00:00"}, None, "pending"]
    good = rec("approved", decided_at=iso(now_plus(0)), switchover="ok")

    async def test(h):
        s = (await h.get("/api/demo/status")).json()
        assert s["recommendation"]["state"] == "approved" and s["recommendation"]["switchover"] == "ok"
        assert "recommended" in [m["kind"] for m in s["milestones"]]
        assert h.ctl.ignored_lines == len(bad)
        assert (h.ctl.run_dir / "demo-run.log").read_text().count("ignored stdout line") == len(bad)

    held([emit({"type": "milestone", "kind": "recommended", "at": iso(now_plus(0))}), line(rec()), line(good),
          *[line(b) for b in bad]], test)


def test_kept_after_the_run_and_cleared_by_the_next_start(held, tmp_path):
    async def test(h):
        await h.wait_idle()
        s = (await h.get("/api/demo/status")).json()
        assert s["phase"] == "idle" and s["recommendation"]["state"] == "declined"
        # The run has ended: nothing to decide, whatever X1 still shows.
        assert refusal(await decide(h)) == NONE
        plan(tmp_path, end="sleep 0.1")
        assert (await h.start(arm="reactive")).json()["recommendation"] is None
        await h.wait_idle()

    held([line(rec("declined", decided_at=iso(now_plus(0))))], test, end="exit 0")


@pytest.mark.parametrize("how", ["exit", "SIGKILL"])
def test_a_script_that_ends_while_pending_leaves_it_expired(held, how):
    async def test(h):
        if how == "SIGKILL":
            os.killpg(h.ctl.proc.pid, signal.SIGKILL)
        await h.wait_idle()
        r = (await h.get("/api/demo/status")).json()["recommendation"]
        assert r["state"] == "expired" and r["decided_at"] is None and r["deadline"] is not None
        assert "marked expired" in (h.ctl.run_dir / "demo-run.log").read_text()
        assert refusal(await decide(h)) == NONE

    held([line(rec())], test, end="exit 1" if how == "exit" else "sleep 30")
