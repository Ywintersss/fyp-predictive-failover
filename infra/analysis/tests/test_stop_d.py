"""Stop D (brief P7 5.6; plan 5.2 items 6 to 8; correction 23.7).

1. Synthetic: every cell, a stale-gated crossing, a crossing after detection,
   an anchor-placed line, D335's three live cases, D337's tie, the check's
   window and majority, lead time's rounding, the fault-end fallback.
2. Session 6 fixtures (tests/fixtures/s6/, cut by make_stop_d_fixtures.py):
   correction 23.7's expectations, which p7-s6.md implies.
3. docs/evidence (skip when absent): the kind replay sanity check (check 11
   rescored under kind-placeholder-2 at 0.4 against check 13's live act) and
   the plots on one kind folder and one EKS folder.
"""

from __future__ import annotations

import json
from pathlib import Path
from types import SimpleNamespace

import pytest
from conftest import load_fixture
from fyp_control_plane import score as cp_score
from runs import CHECK11, CHECK13, EVIDENCE, FIXTURES

from fyp_analysis import classify, replay
from fyp_analysis.injection import inject
from fyp_analysis.metrics import crossing_minus_freeze, fault_end, lead_time

P = {
    "params_id": "synthetic",
    "window_s": 30,
    "repl_lag": {"b": 0.002, "c": 0.012, "w": 0.5},
    "write_mean": {"b": 0.0275, "c": 0.198, "w": 0.5},
}


def line(seq, t_s, rl, wm, method="near", decision="none", stale=False, **kw):
    sig = {
        "repl_lag": {"raw": None if stale else rl, "stale": stale},
        "write_mean": {"raw": wm, "stale": False},
    }
    return {"seq": seq, "t_s": t_s, "t_s_method": method, "decision": decision, "signals": sig, "score": None, **kw}


def ramp(inj=100.0, n=20, dt=5.0, rl_step=0.0005, wm=0.0275):
    """Evaluations every 5 s from injection; repl_lag rises by rl_step each."""
    return [line(i, inj + i * dt, 0.002 + i * rl_step, wm) for i in range(n)]


def score_of(rl, wm):
    p = cp_score.Params.for_rescoring(P)
    return cp_score.score({"repl_lag": rl, "write_mean": wm}, p)


# ---------------------------------------------------------------- 1. synthetic
def test_cells():
    assert classify.cell("failed", {"t_s": 1}) == "TP"
    assert classify.cell("failed", None) == "FN"
    assert classify.cell("survived", {"t_s": 1}) == "FP"
    assert classify.cell("survived", None) == "TN"
    with pytest.raises(ValueError):
        classify.cell("mis-sized", None)


def test_first_crossing_and_grid():
    tr = replay.trace("x", ramp(), P, 100.0)
    c = replay.first_crossing(tr, 0.25)
    assert c is not None
    assert c["score"] >= 0.25
    earlier = [e for e in tr.evals if e.t_s < c["t_s"]]
    assert all(e.score < 0.25 for e in earlier)
    assert len(replay.GRID) == 101 and replay.GRID[29] == 0.29 and replay.GRID[-1] == 1.0
    rp = replay.replay(tr)
    ts = [rp[th]["t_s"] if rp[th] else float("inf") for th in replay.GRID]
    assert ts == sorted(ts)  # a higher θ never crosses earlier (item 130)


def test_stale_line_never_crosses():
    ls = ramp()
    k = 10
    ls[k] = line(k, ls[k]["t_s"], None, 0.5, stale=True)  # write_mean alone would score 0.5
    tr = replay.trace("x", ls, P, 100.0)
    c = replay.first_crossing(tr, 0.2)
    assert c["seq"] != k
    assert all(e.score is None for e in tr.evals if e.seq == k)


def test_crossing_after_detection_is_not_tp():
    ls = ramp()
    tr = replay.trace("x", ls, P, 100.0, detection_t_s=110.0)
    assert replay.first_crossing(tr, 0.25) is None  # crosses only later
    tr2 = replay.trace("x", ls, P, 100.0)
    assert replay.first_crossing(tr2, 0.25)["t_s"] > 110.0


def test_anchor_line_skipped():
    ls = ramp()
    ls[2] = line(2, ls[2]["t_s"], 0.02, 0.5, method="anchor")
    tr = replay.trace("x", ls, P, 100.0)
    assert tr.anchor_skipped == [2]
    assert replay.first_crossing(tr, 0.9) is None or replay.first_crossing(tr, 0.9)["seq"] != 2


def test_before_injection_never_crosses():
    ls = [line(0, 90.0, 0.02, 0.5)] + ramp()
    tr = replay.trace("x", ls, P, 100.0)
    assert replay.first_crossing(tr, 0.9)["t_s"] >= 100.0 if replay.first_crossing(tr, 0.9) else True


def test_theta_zero_crosses_any_scored_line():
    """D261: crossed at score >= θ, so at θ 0.00 the first scored line after
    injection crosses whatever its score (the reason runs 3 and 9 are TP at
    0.00 only)."""
    ls = [line(i, 100.0 + i * 5, 0.001, 0.02) for i in range(5)]
    tr = replay.trace("x", ls, P, 100.0, detection_t_s=120.0)
    assert replay.first_crossing(tr, 0.0)["seq"] == 0
    assert replay.first_crossing(tr, 0.01) is None


def ref(run_id, scenario, outcome, lines, inj=100.0, det=None, excluded=None):
    tr = replay.trace(run_id, lines, P, inj, det if outcome == "failed" else None)
    return SimpleNamespace(run_id=run_id, scenario=scenario, arm="ref", outcome=outcome, trace=tr, excluded=excluded)


def live_run(theta, acts, det=None, freeze=None, inj=100.0, results=()):
    lines = list(acts) + list(results)
    return SimpleNamespace(
        run_id="live",
        scenario="sc",
        arm="treat",
        theta=theta,
        inj_t_s=inj,
        detection={"t_s": det, "source": "lock line (D301)"} if det is not None else None,
        detection_t_s=det,
        freeze_before_t_s=freeze,
        treat_detection=None,
        acts=[x for x in lines if x.get("decision") == "act"],
        action_results=[x for x in lines if x.get("decision") == "action_result"],
        run=SimpleNamespace(lines=lines),
    )


def act(seq, t_s, method="near"):
    return {
        "seq": seq,
        "t_s": t_s,
        "t_s_method": method,
        "decision": "act",
        "score": 0.5,
        "gates": {"latched": False},
        "signals": {},
        "action": {"http_status": 202, "member": "m"},
    }


def test_d335_live_cases():
    before = classify.live(live_run(0.25, [act(5, 120.0)], det=150.0, freeze=145.0))
    assert before["crossed"] is True and before["why"] == "act before detection"
    during = classify.live(
        live_run(
            0.25,
            [act(5, 147.0)],
            det=150.0,
            freeze=145.0,
            results=[{"decision": "action_result", "ref_seq": 5, "result": "cancelled", "t_s": 162.0}],
        )
    )
    assert during["crossed"] is True and "between the freeze and detection" in during["why"]
    assert during["act"]["action_result"] == "cancelled"
    after = classify.live(live_run(0.5, [act(5, 153.0)], det=150.0, freeze=145.0))
    assert after["crossed"] is False and after["post_detection"] is True
    none = classify.live(live_run(0.5, [], det=150.0))
    assert none["crossed"] is False and none["act"] is None
    anchor = classify.live(live_run(0.5, [act(5, 120.0, method="anchor")]))
    assert anchor["crossed"] is None


def _cells(*refs):
    return classify.ref_cells(list(refs))


def test_check_tie_window_and_majority():
    up = ramp()  # crosses 0.25 at some dt
    flat = [line(i, 100.0 + i * 5, 0.002, 0.0275) for i in range(20)]
    a, b, c = (
        ref("a", "sc", "failed", up, det=500.0),
        ref("b", "sc", "failed", flat, det=500.0),
        ref("c", "sc", "failed", up, det=500.0),
    )
    dt = replay.first_crossing(a.trace, 0.25)["dt_s"]
    # tie: one crossed, one not
    lv = classify.live(live_run(0.25, [act(9, 100.0 + dt)], det=600.0))
    tie = classify.check(lv, [a, b], _cells(a, b))
    assert tie["result"] == "no majority"
    # majority crossed: inside the widened window passes, outside fails
    ok = classify.check(lv, [a, b, c], _cells(a, b, c))
    assert ok["result"] == "pass" and ok["window_s"] == [dt - 5.0, dt + 5.0]
    lv_late = classify.live(live_run(0.25, [act(9, 100.0 + dt + 5.5)], det=600.0))
    assert classify.check(lv_late, [a, b, c], _cells(a, b, c))["result"] == "fail"
    lv_not = classify.live(live_run(0.25, [], det=600.0))
    assert classify.check(lv_not, [a, b, c], _cells(a, b, c))["result"] == "fail"
    # excluded references are never counted
    x = ref("x", "sc", "failed", up, det=500.0, excluded="mis-sized")
    assert classify.check(lv, [a, b, x], classify.ref_cells([a, b, x]))["result"] == "no majority"


def test_lead_time_and_columns():
    lt = lead_time(192.690, 174.766, 1.8e-6)
    assert lt["lead_time_s"] == 18 and abs(lt["unrounded_s"] - 17.924) < 1e-9
    assert lead_time(10.5, 0.0)["lead_time_s"] == 11  # half rounds up, not to even
    assert crossing_minus_freeze(174.766, 170.255) == pytest.approx(4.511)
    assert crossing_minus_freeze(1.0, None) is None
    end, fl = fault_end("blip", {"fault_end_t_s": None}, 136.567)
    assert end == 136.567 and fl == []
    end, fl = fault_end("slow-recovers", {"fault_end_t_s": 245.129}, None)
    assert end == 245.129 and fl == []  # D341: injection + duration, no per-row flag
    assert fault_end("slow-recovers", {"fault_end_t_s": None}, None) == (None, ["no scheduled fault duration"])


# ---------------------------------------------------------------- 2. session 6
S6 = FIXTURES / "s6"
R = {
    "run1": "r-20261201T094513Z-ee8a",
    "run2": "r-20261201T095708Z-9dc0",
    "run3": "r-20261201T100952Z-2b72",
    "run4": "r-20261201T102229Z-b4f1",
    "run5": "r-20261201T103408Z-8f44",
    "run6": "r-20261201T104723Z-cd51",
    "run7": "r-20261201T105909Z-e7b7",
    "run8": "r-20261201T111149Z-91f1",
    "run9": "r-20261201T112315Z-375c",
    "run10": "r-20261201T113604Z-977d",
    "run11": "r-20261201T114751Z-421c",
}


def s6(name: str) -> SimpleNamespace:
    d = json.loads((S6 / f"{R[name]}.json").read_text())
    det = (d["detection"] or {}).get("t_s")
    inj = d["injection"]["t_s"]
    tr = None
    if d["arm"] == "ref":
        tr = replay.trace(d["run_id"], d["lines"], d["params"], inj, det if d["outcome"] == "failed" else None)
    lines = d["lines"]
    return SimpleNamespace(
        **{k: d[k] for k in ("run_id", "scenario", "arm", "theta", "outcome", "freeze_before_t_s", "thaw_t_s")},
        params=d["params"],
        injection=d["injection"],
        inj_t_s=inj,
        detection=d["detection"],
        detection_t_s=det,
        treat_detection=d.get("treat_detection"),
        trace=tr,
        excluded=None,
        acts=[x for x in lines if x.get("decision") == "act"],
        action_results=[x for x in lines if x.get("decision") == "action_result"],
        run=SimpleNamespace(lines=lines),
        lines=lines,
    )


@pytest.mark.parametrize("name", list(R))
def test_s6_rescoring_equals_logged(name):
    """Stop A's tolerance: exact equality, every line, the run's own set."""
    d = s6(name)
    evs = replay.rescore(d.lines, d.params)
    assert evs and replay.mismatches(evs) == []
    assert sum(e.score is not None for e in evs) > 40


def test_s6_run11_at_025_passes():
    r2, r7, r11 = s6("run2"), s6("run7"), s6("run11")
    lv = classify.live(r11)
    assert lv["crossed"] is True and lv["act"]["dt_inj_s"] == pytest.approx(17.570, abs=5e-4)
    ck = classify.check(lv, [r2, r7], classify.ref_cells([r2, r7]))
    assert ck["result"] == "pass"
    assert ck["window_s"][0] == pytest.approx(10.863, abs=5e-4) and ck["window_s"][1] == pytest.approx(24.508, abs=5e-4)


def test_s6_run5_at_050_post_detection_no_majority():
    r2, r7, r5 = s6("run2"), s6("run7"), s6("run5")
    lv = classify.live(r5)
    assert lv["crossed"] is False and lv["post_detection"] is True
    assert lv["act"]["dt_detection_s"] == pytest.approx(3.632, abs=5e-4)
    cells = classify.ref_cells([r2, r7])
    assert cells[r2.run_id][0.5]["cell"] == "FN"
    assert cells[r7.run_id][0.5]["cell"] == "TP"
    assert cells[r7.run_id][0.5]["crossing"]["dt_s"] == pytest.approx(44.515, abs=5e-4)
    assert classify.check(lv, [r2, r7], cells)["result"] == "no majority"


def test_s6_run6_at_050_no_majority():
    r1, r10, r6 = s6("run1"), s6("run10"), s6("run6")
    cells = classify.ref_cells([r1, r10])
    assert cells[r1.run_id][0.5]["cell"] == "FP"
    assert cells[r1.run_id][0.5]["crossing"]["dt_s"] == pytest.approx(65.894, abs=5e-4)
    assert cells[r10.run_id][0.5]["cell"] == "TN"
    lv = classify.live(r6)
    assert lv["crossed"] is False
    assert classify.check(lv, [r1, r10], cells)["result"] == "no majority"


def test_s6_run7_at_075():
    r7 = s6("run7")
    c = classify.ref_cells([r7])[r7.run_id][0.75]
    assert c["cell"] == "TP"
    assert crossing_minus_freeze(c["crossing"]["t_s"], r7.freeze_before_t_s) == pytest.approx(4.511, abs=5e-4)
    assert lead_time(r7.detection_t_s, c["crossing"]["t_s"])["lead_time_s"] == 18


@pytest.mark.parametrize("name", ["run3", "run9"])
def test_s6_crash_fn_above_zero(name):
    """Correction 23.7 expects FN at every θ. The code gives FN at every θ from
    0.01 and TP at 0.00, where D261's score >= θ makes any scored line a
    crossing (p7-d.md: which is right)."""
    r = s6(name)
    cells = classify.ref_cells([r])[r.run_id]
    assert all(cells[th]["cell"] == "FN" for th in replay.GRID if th >= 0.01)
    assert cells[0.0]["cell"] == "TP"
    assert cells[0.0]["crossing"]["score"] < 0.001


@pytest.mark.parametrize(("name", "expect"), [("run4", 3.263), ("run8", 3.277)])
def test_s6_blip_fp_at_050(name, expect):
    r = s6(name)
    c = classify.ref_cells([r])[r.run_id][0.5]
    assert c["cell"] == "FP"
    end, flags = fault_end("blip", r.injection, r.thaw_t_s)
    assert flags == [] and c["crossing"]["t_s"] - end == pytest.approx(expect, abs=5e-4)


# ---------------------------------------------------------------- 3. docs/evidence
def test_kind_replay_sanity():
    """Plan 5.2 item 7: check 11 rescored under kind-placeholder-2 at 0.4,
    against check 13's live act 14.9 s after its apply. n = 1, kind timings:
    the code path, not the assumption."""
    p = json.loads((FIXTURES / CHECK13.run_id / "params.json").read_text())["params"]
    assert p["params_id"] == "kind-placeholder-2"
    r11 = load_fixture(CHECK11)
    i11 = inject(r11)
    c = replay.first_crossing(replay.trace(r11.run_id, r11.lines, p, i11.t_s), 0.4)
    r13 = load_fixture(CHECK13)
    i13 = inject(r13)
    a13 = next(x for x in r13.lines if x.get("decision") == "act")
    live_dt = a13["t_s"] - i13.t_s
    assert live_dt == pytest.approx(14.920, abs=5e-3)
    assert c is not None and c["dt_s"] - 5.0 <= live_dt <= c["dt_s"] + 5.0


def _info(run_id, scenario, arm="ref", theta=1.0):
    from fyp_analysis.dataset import load_info

    if not (EVIDENCE / "runs" / run_id / "acks.jsonl").is_file():
        pytest.skip(f"docs/evidence is git-ignored and {run_id} is absent here")
    return load_info(
        EVIDENCE, "p7-s6", {"run_id": run_id, "scenario": scenario, "arm": arm, "theta": theta, "status": "ok"}
    )


def test_plots_render_eks(tmp_path: Path):
    from fyp_analysis import plots

    info = _info(R["run5"], "slow-then-crash", "treat", 0.5)
    p = plots.run_plot(info, tmp_path / "eks.png", EVIDENCE)
    assert p.stat().st_size > 20_000


def test_plots_render_kind(tmp_path: Path):
    from fyp_analysis import plots

    r = load_fixture(CHECK13)  # skips when absent
    info = _info(r.run_id, "slow-recovers", "treat", 0.4)
    p = plots.run_plot(info, tmp_path / "kind.png", EVIDENCE)
    assert p.stat().st_size > 20_000


# ---------------------------------------------------------------- 4. correction 24 (D338 to D341, 24.5)
@pytest.fixture(scope="module")
def s6_report():
    from fyp_analysis.dataset import load_sessions
    from fyp_analysis.report import report

    if not (EVIDENCE / "matrix" / "p7-s6.jsonl").is_file():
        pytest.skip("docs/evidence is git-ignored and session 6's matrix is absent here")
    runs = load_sessions(EVIDENCE, ["p7-s6"])
    return report(runs, EVIDENCE, ["p7-s6"])


def test_d338_pre_fault_shading(s6_report):
    pre = s6_report["pre_fault_max"]
    assert pre["run_id"] == R["run7"] and pre["score"] == pytest.approx(0.010892, abs=5e-7) and pre["dt_s"] < 0
    shaded = [c["theta"] for c in s6_report["curve"] if c["would_act_before_fault"]]
    assert shaded == [0.0, 0.01]
    assert not any(pt["would_act_before_fault"] for pt in s6_report["per_theta"].values())
    assert sum(o["rule"] == "D338" for o in s6_report["overrides"]) == 1


def test_d339_matrix_keeps_replay_counts(s6_report):
    for pt in s6_report["per_theta"].values():
        assert pt["failed_checks"] == []  # session 6: 1 pass, 2 ties; ties are not disagreements
    assert s6_report["per_theta"]["0.50"]["confusion"]["all"] == {"TP": 1, "FN": 3, "FP": 3, "TN": 1}


def test_d340_proactive_mttr_only_before_the_freeze(s6_report):
    pt = s6_report["per_theta"]
    pro25 = pt["0.25"]["arms"]["slow-then-crash"]["proactive"]
    assert pro25["runs"] == [R["run11"]] and pro25["mttr"]["n"] == 1
    assert pro25["mttr"]["mean"] == pytest.approx(2.102, abs=5e-4)
    for th in ("0.50", "0.75"):
        assert all(a["proactive"]["mttr"]["n"] == 0 for a in pt[th]["arms"].values())  # run 5 acted after detection


def test_d341_fault_end_listed_once(s6_report):
    d341 = [o for o in s6_report["overrides"] if o["rule"] == "D341"]
    assert len(d341) == 1 and "+0.442 s" in d341[0]["what"] and "+0.880 s" in d341[0]["what"]
    for pt in s6_report["per_theta"].values():
        assert all(fp["fault_end_flags"] == [] for fp in pt["fps"])


def test_24_5_post_detection_history(s6_report):
    (p,) = s6_report["post_detection"]
    assert p["run_id"] == R["run5"] and p["action_result"] == "switched"
    assert p["history_shows"].startswith("history row after the act names patroni-0")
    assert [h["new_leader"] for h in p["history_before_act"]] == ["patroni-2"]
    assert p["delete_http_status"] is None


# ---------------------------------------------------------------- 5. correction 31
from fyp_analysis.outcome import Lock, Row, treat_detection  # noqa: E402


def test_31_2_act_before_freeze_causes_its_promotion():
    rows = [Row(146.4, "patroni-2", 13)]
    locks = [Lock(146.3, "patroni-2")]
    td = treat_detection(125.0, "patroni-1", rows, locks, act_t_s=142.8, freeze_t_s=170.0)
    assert td["caused_promotion"]["t_s"] == 146.4
    assert td["detection"] is None and td["detection_note"] == "no reactive detection"


def test_31_2_act_in_the_frozen_gap_causes_nothing():
    """After the freeze and before the reactive promotion: a frozen leader
    can't run the switchover, so the promotion 3 s later is reactive."""
    rows = [Row(200.0, "patroni-0", 10)]
    locks = [Lock(199.9, "patroni-0")]
    td = treat_detection(130.0, "patroni-2", rows, locks, act_t_s=197.0, freeze_t_s=175.0)
    assert td["caused_promotion"] is None and "frozen leader" in td["cause"]
    assert td["detection"]["t_s"] == 199.9 and td["detection"]["source"] == "lock line (D301)"


def test_31_2_act_after_the_reactive_promotion():
    rows = [Row(199.063, "patroni-0", 10), Row(207.403, "patroni-1", 11)]
    locks = [Lock(198.952, "patroni-0"), Lock(207.3, "patroni-1")]
    td = treat_detection(132.0, "patroni-2", rows, locks, act_t_s=204.002, freeze_t_s=177.0)
    assert td["caused_promotion"]["new_leader"] == "patroni-1"
    assert td["detection"]["t_s"] == 198.952 and td["detection"]["member"] == "patroni-0"


def test_31_2_promotion_more_than_15_s_after_the_act_is_not_caused():
    rows = [Row(140.0, "patroni-0", 3)]
    td = treat_detection(100.0, "patroni-1", rows, [], act_t_s=120.0, freeze_t_s=None)
    assert td["caused_promotion"] is None
    assert td["detection"]["t_s"] == 140.0 and td["detection"]["flags"]  # D301 fallback to the row


def test_31_2_lock_line_of_the_caused_promotion_is_not_the_detection():
    """A reactive promotion back to a member the act promoted earlier must
    not take that earlier promotion's lock line."""
    rows = [Row(110.0, "patroni-0", 3), Row(150.0, "patroni-2", 4), Row(170.0, "patroni-0", 5)]
    locks = [Lock(109.9, "patroni-0"), Lock(169.8, "patroni-0")]
    td = treat_detection(100.0, "patroni-1", rows, locks, act_t_s=106.0, freeze_t_s=None)
    assert td["caused_promotion"]["t_s"] == 110.0
    assert td["reactive_promotion"]["t_s"] == 150.0  # patroni-2: no lock line, the row
    assert td["detection"]["t_s"] == 150.0 and td["detection"]["source"].startswith("history row")


def skip_gate(seq, t_s, gate="replica_streaming", method="near"):
    return {"seq": seq, "t_s": t_s, "t_s_method": method, "decision": "skip_gate", "gate": gate, "score": 0.6}


def test_31_3_gate_refused_crossing():
    lv = classify.live(live_run(0.5, [skip_gate(7, 130.0), skip_gate(8, 135.0)], det=160.0, freeze=150.0))
    assert lv["crossed"] is True and lv["kind"] == "crossed, refused" and lv["act"] is None
    assert lv["first_refused"]["seq"] == 7 and lv["first_refused"]["dt_inj_s"] == pytest.approx(30.0)
    refs = [ref("a", "sc", "failed", ramp(n=20, rl_step=0.0006), det=200.0)]
    ck = classify.check(lv, refs, classify.ref_cells(refs))
    assert ck["live_kind"] == "crossed, refused" and ck["live_dt_s"] == pytest.approx(30.0)
    assert "gate-refused crossing" in ck["why"]
    # after detection, a refusal is not a crossing (D335 applied alike)
    late = classify.live(live_run(0.5, [skip_gate(9, 170.0)], det=160.0))
    assert late["crossed"] is False and late["kind"] is None


def test_31_1_flagged_crossings_listed():
    from fyp_analysis.report import flagged_crossings

    ls = [line(i, 100.0 + i * 5, 0.002, 0.0275) for i in range(18)] + [line(18, 190.0, 0.012, 0.0275)]
    r = ref("late", "slow-recovers", "survived", ls)
    cells = classify.ref_cells([r])
    (row,) = flagged_crossings([r], cells)
    assert row["dt_s"] == pytest.approx(90.0) and row["cell"] == "FP"
    assert row["theta_from"] == 0.01 and row["theta_to"] == 0.5  # 0.00 crosses at injection


def test_31_2_s6_runs_5_and_11():
    """p7-s6.md: run 5's reactive lock line at t_s 191.959 (patroni-2), the act's
    own switchover TL 7 -> patroni-0 after it; run 11's act promoted
    patroni-2 3.546 s later, and nothing else promoted."""
    r5, r11 = s6("run5"), s6("run11")
    td5 = r5.treat_detection
    assert td5["detection"]["t_s"] == pytest.approx(191.959, abs=1e-3) and td5["detection"]["member"] == "patroni-2"
    assert td5["caused_promotion"]["new_leader"] == "patroni-0" and td5["caused_promotion"]["tl"] == 7
    td11 = r11.treat_detection
    assert td11["detection"] is None and td11["detection_note"] == "no reactive detection"
    assert td11["caused_promotion"]["t_s"] - td11["act_t_s"] == pytest.approx(3.546, abs=5e-4)
    lv11 = classify.live(SimpleNamespace(**{**vars(r11), "detection": None, "detection_t_s": None}))
    assert lv11["crossed"] is True and lv11["kind"] == "act"


@pytest.fixture(scope="module")
def s67_report():
    from fyp_analysis.dataset import load_sessions
    from fyp_analysis.report import report

    if not (EVIDENCE / "matrix" / "p7-s7.jsonl").is_file():
        pytest.skip("docs/evidence is git-ignored and session 7's matrix is absent here")
    runs = load_sessions(EVIDENCE, ["p7-s6", "p7-s7"])
    return report(runs, EVIDENCE, ["p7-s6", "p7-s7"])


S7_RUN7 = "r-20261201T163649Z-7bab"


def test_31_2_s7_run7(s67_report):
    """p7-s7.md Section 6: lock line t_s 198.952 (patroni-0); the act's
    switchover TL 11 -> patroni-1 at act + 3.401 s."""
    (t,) = [x for x in s67_report["treat_detection"] if x["run_id"] == S7_RUN7]
    assert t["detection"]["t_s"] == pytest.approx(198.952, abs=5e-4) and t["detection"]["member"] == "patroni-0"
    assert t["caused_promotion"]["tl"] == 11 and t["caused_promotion"]["t_s"] - t["act_t_s"] == pytest.approx(
        3.401, abs=5e-4
    )
    assert t["crossed"] is False


def test_31_4_act_cost(s67_report):
    rows = {p["run_id"]: p for p in s67_report["post_detection"]}
    assert set(rows) == {R["run5"], S7_RUN7}
    for p in rows.values():
        c = p["act_cost"]
        assert c["status"] == "OK" and c["recovery_t_s"] > c["promotion_t_s"] > c["act_t_s"]
        assert c["failed_sent_act_to_recovery"] == sum(c["failed_by_code"].values()) > 0
        assert 0 < c["disruption_s"] < p["disruption_s"]
        assert p["reactive_end_t_s"] < c["act_t_s"]  # the reactive outage had recovered: no overlap


# ---------------------------------------------------------------- 6. correction 38.1 (the abort record is not a run)
def test_38_1_abort_records_are_not_runs(tmp_path: Path):
    """scenario-run.sh's abort record (run_id null; status gate-abort after two
    failed gate attempts, or aborted before a start line) feeds no count: it
    is never loaded, so no runs/ folder is read, and not_runs() lists it."""
    from fyp_analysis.dataset import is_not_a_run, load_sessions, not_runs

    lines = [
        {
            "scenario": "blip",
            "arm": "ref",
            "theta": 1.0,
            "run_id": None,
            "params_id": "eks-cal-1",
            "status": "gate-abort: gate item 1.1: a frozen cgroup or a failed check: patroni-2(exit 1)",
            "reasons": ["attempt 1: gate item 1.1: x", "attempt 2: gate item 1.1: x"],
            "gate_attempts": 2,
        },
        {
            "scenario": "slow-then-crash",
            "arm": "treat",
            "theta": 0.5,
            "run_id": None,
            "params_id": "eks-cal-1",
            "status": "aborted: loadgen-run.sh exited (3) before the run started: ERROR",
            "gate_attempts": 1,
        },
    ]
    (tmp_path / "matrix").mkdir()
    (tmp_path / "matrix" / "s-x.jsonl").write_text("".join(json.dumps(m) + "\n" for m in lines), encoding="utf-8")
    assert all(is_not_a_run(m) for m in lines)
    assert not is_not_a_run({"run_id": "r-20261202T104255Z-4c40", "status": "ok"})
    assert not is_not_a_run({"run_id": "r-20261202T104255Z-4c40", "status": "discarded"})
    assert load_sessions(tmp_path, ["s-x"]) == []  # runs/ does not exist: any load would raise
    listed = not_runs(tmp_path, ["s-x"])
    assert [(x["session"], x["scenario"], x["status"].split(":")[0]) for x in listed] == [
        ("s-x", "blip", "gate-abort"),
        ("s-x", "slow-then-crash", "aborted"),
    ]


# ---------------------------------------------------------------- 7. correction 37
def test_37_1_blip_act_after_the_thaw_causes_the_promotion():
    """blip-shaped: freeze at injection (120.0), 8 s, thaw at 128.0; no reactive
    promotion (8 s < ttl 20). An act after the thaw is outside the frozen gap
    (D344 as amended by 37.1), so it causes the promotion 3.5 s after it."""
    rows = [Row(134.5, "patroni-0", 4)]
    locks = [Lock(134.4, "patroni-0")]
    td = treat_detection(120.0, "patroni-1", rows, locks, act_t_s=131.0, freeze_t_s=120.0, thaw_t_s=128.0)
    assert td["caused_promotion"] == {"t_s": 134.5, "new_leader": "patroni-0", "tl": 4}
    assert td["cause"].startswith("act after the thaw (37.1)")
    assert td["detection"] is None and td["detection_note"] == "no reactive detection"
    # Before 37.1 (no thaw given) the same act fell in the gap and caused nothing.
    old = treat_detection(120.0, "patroni-1", rows, locks, act_t_s=131.0, freeze_t_s=120.0)
    assert old["caused_promotion"] is None and old["detection"]["t_s"] == 134.4


def test_37_1_blip_act_inside_the_freeze_causes_nothing():
    """The same blip, the act 4 s into the freeze: in the gap, so the
    promotion that follows within 15 s is not the act's."""
    rows = [Row(130.2, "patroni-0", 4)]
    locks = [Lock(130.1, "patroni-0")]
    td = treat_detection(120.0, "patroni-1", rows, locks, act_t_s=124.0, freeze_t_s=120.0, thaw_t_s=128.0)
    assert td["caused_promotion"] is None and "frozen leader" in td["cause"] and "thaw" in td["cause"]
    assert td["detection"]["t_s"] == 130.1 and td["detection"]["source"] == "lock line (D301)"


def test_37_2_refused_crossing_keeps_its_time_when_the_run_acts_later():
    """D345: a gate-refused crossing is timed at the first skip_gate line even
    when the run acts later; the later act is reported beside it."""
    ar = {"decision": "action_result", "ref_seq": 9, "result": "switched", "t_s": 145.0, "new_leader": "patroni-0"}
    lv = classify.live(live_run(0.5, [skip_gate(7, 130.0), act(9, 140.0)], det=None, freeze=150.0, results=[ar]))
    assert lv["crossed"] is True and lv["kind"] == "crossed, refused"
    assert lv["first_refused"]["dt_inj_s"] == pytest.approx(30.0)
    assert lv["later_act"]["dt_inj_s"] == pytest.approx(40.0) and lv["later_act"]["action_result"] == "switched"
    assert lv["later_act"]["post_detection"] is False and lv["post_detection"] is False
    assert "37.2" in lv["why"] and "later act at inj + 40.000 s, switched" in lv["why"]
    refs = [ref("a", "sc", "failed", ramp(n=20, rl_step=0.0006), det=200.0)]
    ck = classify.check(lv, refs, classify.ref_cells(refs))
    assert ck["live_dt_s"] == pytest.approx(30.0)  # not the act's 40.0
    # A later act after detection: still crossed, refused at the skip_gate line, and the act is post-detection.
    post = classify.live(live_run(0.5, [skip_gate(7, 130.0), act(9, 170.0)], det=160.0, freeze=150.0))
    assert post["kind"] == "crossed, refused" and post["later_act"]["post_detection"] is True
    assert post["post_detection"] is True
    # A skip_gate after the first act is not the first crossing: the act keeps its time.
    first = classify.live(live_run(0.5, [act(5, 120.0), skip_gate(7, 130.0)], det=160.0, freeze=150.0))
    assert first["kind"] == "act" and first["act"]["dt_inj_s"] == pytest.approx(20.0)


# ---------------------------------------------------------------- 7. correction 44 (Stop D's final report)
S7_RUN6 = "r-20261201T161838Z-90b8"  # slow-recovers treat 0.25: a live false positive


def test_44_2_fp_act_is_not_a_d340_point(s67_report):
    """Session 7's run 6 acted in slow-recovers: out of D340, into the FP costs."""
    pts = {p["run_id"] for p in s67_report["d340_points"]}
    assert S7_RUN6 not in pts
    assert all(p["scenario"] in ("slow-then-crash", "crash") for p in s67_report["d340_points"])
    pt = s67_report["per_theta"]["0.25"]["arms"]
    assert pt["slow-recovers"]["proactive"]["runs"] == [] and pt["slow-recovers"]["proactive"]["mttr"]["n"] == 0
    assert pt["slow-then-crash"]["proactive"]["runs"] == [R["run11"]]
    (fp,) = s67_report["fp_act_costs"]
    assert fp["run_id"] == S7_RUN6 and fp["theta"] == pytest.approx(0.25)
    assert fp["failed_total"] == 107 and fp["failed_by_code"]["503 UPSTREAM_UNAVAILABLE"] == 103
    assert fp["disruption_s"] == pytest.approx(3.188, abs=5e-4) and fp["caused_promotion"]["tl"] == 8
    blips = [x for x in s67_report["survival_costs"] if x["scenario"] == "blip"]
    assert len(blips) == 3 and all(x["failed_total"] > 0 and x["present_not_acked"] == 0 for x in blips)


def _ref(rid, sc, freeze, inj=100.0, outcome="failed"):
    return SimpleNamespace(
        run_id=rid,
        session="t",
        scenario=sc,
        outcome=outcome,
        freeze_before_t_s=freeze,
        inj_t_s=inj,
        detection_t_s=None,
        trace=None,
    )


def test_44_3_tp_vs_freeze_over_the_grid_both_scenarios():
    from fyp_analysis.report import tp_vs_freeze_grid

    grid = (0.1, 0.5, 0.9)
    refs = [
        _ref("a", "slow-then-crash", 145.0),
        _ref("b", "slow-then-crash", 145.0),
        _ref("c", "crash", 100.0),
        _ref("d", "slow-recovers", None, outcome="survived"),
    ]

    def tp(t):
        return {"cell": "TP", "crossing": {"t_s": t}}

    fn = {"cell": "FN", "crossing": None}
    cells = {
        "a": {0.1: tp(120.0), 0.5: tp(148.0), 0.9: fn},
        "b": {0.1: tp(125.0), 0.5: tp(145.0), 0.9: fn},  # exactly at the freeze
        "c": {0.1: tp(101.5), 0.5: fn, 0.9: fn},  # crash: freeze = injection, so after
        "d": {
            0.1: {"cell": "FP", "crossing": {"t_s": 110.0}},
            0.5: {"cell": "TN", "crossing": None},
            0.9: {"cell": "TN", "crossing": None},
        },
    }
    g = tp_vs_freeze_grid(refs, cells, grid)
    by = {r["theta"]: r for r in g["grid"]}
    assert by[0.1]["slow-then-crash"] == {"n": 2, "before": 2, "at": 0, "after": 0}
    assert by[0.1]["crash"] == {"n": 1, "before": 0, "at": 0, "after": 1}
    assert by[0.5]["slow-then-crash"] == {"n": 2, "before": 0, "at": 1, "after": 1}
    assert by[0.5]["crash"]["n"] == 0 and by[0.9]["slow-then-crash"]["n"] == 0
    assert {r["run_id"] for r in g["references"]} == {"a", "b", "c"}  # survived refs are not listed


def test_44_3_tp_vs_freeze_counts_by_scenario():
    from fyp_analysis.report import tp_vs_freeze

    per_theta = {
        "0.25": {
            "tps": [
                {"run_id": "a", "scenario": "slow-then-crash", "crossing_minus_freeze_s": -20.0},
                {"run_id": "c", "scenario": "crash", "crossing_minus_freeze_s": 1.5},
            ]
        }
    }
    (t,) = tp_vs_freeze(per_theta)
    assert t["before_freeze"] == 1 and t["after_freeze"] == 1
    assert t["by_scenario"]["slow-then-crash"] == {"n": 1, "before": 1, "at": 0, "after": 0}
    assert t["by_scenario"]["crash"] == {"n": 1, "before": 0, "at": 0, "after": 1}


def _ev(seq, t_s, score, method="near"):
    return replay.Eval(seq, t_s, method, score is None, score, None, {}, score, "none")


def test_44_4_fe_scores_stop_at_the_freeze():
    from fyp_analysis.report import fe_scores

    evals = [_ev(1, 100.0, 0.1), _ev(2, 105.0, 0.4), _ev(3, 110.0, None), _ev(4, 140.0, 0.49), _ev(5, 146.0, 0.9)]
    tr = replay.Trace("a", 100.0, 160.0, evals, "synthetic")
    r = SimpleNamespace(
        run_id="a",
        session="t",
        scenario="slow-then-crash",
        outcome="failed",
        trace=tr,
        inj_t_s=100.0,
        freeze_before_t_s=145.0,
        thaw_t_s=None,
        analysis={"injection": {}},
    )
    (x,) = fe_scores([r])
    assert x["n"] == 3 and x["max"] == pytest.approx(0.49) and x["median"] == pytest.approx(0.4)
    assert x["window_s"] == pytest.approx(45.0) and x["end"] == "freeze_before"
