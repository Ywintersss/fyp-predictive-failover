"""Brief P7 2.3.1: synthetic runs. Each outcome; a promotion just inside and
just outside the window; an unchanged-leader history row; a lock line before
injection; a missing lock line; an anchor-only stamp; no watcher stamp."""

from __future__ import annotations

import pytest

from fyp_analysis import validity
from fyp_analysis.injection import inject
from fyp_analysis.load import load_run
from fyp_analysis.metrics import metrics
from fyp_analysis.outcome import WINDOW_S, Lock, Row, decide, outcome

INJ = 120.0


def test_failed_promotion_inside_window():
    r = decide(INJ, "patroni-0", [Row(INJ + 22.6, "patroni-1", 3)], [Lock(INJ + 22.58, "patroni-1")], [INJ + 1])
    assert r["outcome"] == "failed"
    assert r["promoted_member"] == "patroni-1" and r["leader_at_injection"] == "patroni-0"
    assert r["detection"]["source"] == "lock line (D301)" and r["detection"]["t_s"] == INJ + 22.58


def test_promotion_just_inside_and_just_outside():
    inside = decide(INJ, "patroni-0", [Row(INJ + WINDOW_S, "patroni-1")], [], [])
    assert inside["outcome"] == "failed"
    outside = decide(INJ, "patroni-0", [Row(INJ + WINDOW_S + 0.001, "patroni-1")], [], [])
    assert outside["outcome"] == "survived"
    assert outside["promotions_outside_window"][0]["new_leader"] == "patroni-1"
    before = decide(INJ, "patroni-0", [Row(INJ - 0.001, "patroni-1")], [], [])
    assert before["outcome"] == "survived"


def test_survived_and_mis_sized_against_the_floor():
    fails = [INJ + 10 + i * 0.1 for i in range(5)]
    assert decide(INJ, "patroni-0", [], [], fails, floor=5)["outcome"] == "survived"
    r = decide(INJ, "patroni-0", [], [], fails, floor=4)
    assert r["outcome"] == "mis-sized" and r["failed_transfers_in_window"] == 5
    assert decide(INJ, "patroni-0", [], [], [], floor=0)["outcome"] == "survived"
    # failures outside the window do not count
    assert decide(INJ, "patroni-0", [], [], [INJ - 1, INJ + WINDOW_S + 1])["outcome"] == "survived"


def test_unchanged_leader_row_is_ignored():
    r = decide(INJ, "patroni-0", [Row(INJ + 5, "patroni-0", 14)], [], [])
    assert r["outcome"] == "survived"
    assert r["ignored_rows"][0]["why"].startswith("unchanged leader")


def test_lock_line_before_injection_and_from_the_old_leader_are_ignored():
    locks = [Lock(INJ - 30, "patroni-1"), Lock(INJ + 1, "patroni-0"), Lock(INJ + 22.5, "patroni-1")]
    r = decide(INJ, "patroni-0", [Row(INJ + 22.52, "patroni-1")], locks, [])
    assert r["detection"]["t_s"] == INJ + 22.5
    whys = sorted(x["why"] for x in r["ignored_lock_lines"])
    assert whys[0] == "before injection" and whys[1].startswith("not the promoted member")


def test_missing_lock_line_falls_back_to_the_row_and_flags():
    r = decide(INJ, "patroni-0", [Row(INJ + 22.6, "patroni-1")], [Lock(INJ - 30, "patroni-1")], [])
    assert r["outcome"] == "failed"
    assert r["detection"]["t_s"] == INJ + 22.6
    assert r["detection"]["source"].startswith("history row") and r["detection"]["flags"]


# ---------------------------------------------------------------- end to end, synthetic folders


def test_no_watcher_falls_back_to_the_event_and_flags(synth):
    s = synth()
    s.netchaos(event_t_s=120.0, netem_t_s=None)
    s.patroni([(1, "patroni-0", -3600.0)])
    run = load_run(s.dir)
    inj = inject(run)
    assert inj.source.startswith("Chaos Mesh event only") and inj.judged
    assert inj.t_s == pytest.approx(120.0, abs=1e-6)
    assert any("event only" in f for f in inj.flags)
    assert inj.fault_end_t_s == pytest.approx(240.0, abs=1e-6)
    out = outcome(run, inj)
    assert out["outcome"] == "survived"  # the old row is from before the run: outside every window


def test_watcher_stamp_wins_and_is_cross_checked(synth):
    s = synth()
    s.netchaos(event_t_s=120.0, netem_t_s=120.4)
    run = load_run(s.dir)
    inj = inject(run)
    assert inj.source.startswith("netem-seen") and inj.t_s == pytest.approx(120.4, abs=1e-6)
    assert inj.cross_check["netem_seen_minus_event_s"] == pytest.approx(0.4, abs=1e-6)
    assert not any("apart" in f for f in inj.flags)
    s2 = synth(run_id="r-synthetic-2")
    s2.netchaos(event_t_s=120.0, netem_t_s=122.0)
    inj2 = inject(load_run(s2.dir))
    assert any("apart" in f for f in inj2.flags)


def test_anchor_only_stamp_is_flagged_never_judged(synth):
    s = synth(gap=(112.0, 128.0))  # no send within 5 s of the stamp: issue_time places it by the anchor
    s.netchaos(event_t_s=120.0)
    s.patroni([(2, "patroni-1", 140.0)])
    run = load_run(s.dir)
    inj = inject(run)
    assert inj.method == "anchor" and not inj.judged
    assert any("anchor" in f for f in inj.flags)
    out = outcome(run, inj)
    assert out["outcome"] is None and "anchor" in out["reason"]
    assert metrics(run, inj, out)["mttr_s"] is None


def test_crash_end_to_end_and_unchanged_row(synth):
    s = synth(fail=((120.0, 143.0),))
    s.freeze(leader="patroni-0", t_s=120.0)
    s.patroni(
        [(5, "patroni-0", 60.0), (6, "patroni-0", 125.0), (6, "patroni-2", 142.0)],
        locks=[("patroni-2", 141.975), ("patroni-2", 30.0)],
    )
    run = load_run(s.dir)
    inj = inject(run)
    assert inj.source.startswith("freeze_before") and inj.t_s == pytest.approx(120.0, abs=1e-6)
    out = outcome(run, inj)
    assert out["outcome"] == "failed" and out["promoted_member"] == "patroni-2"
    assert out["ignored_rows"] and out["ignored_rows"][0]["new_leader"] == "patroni-0"
    assert out["detection"]["source"] == "lock line (D301)"
    assert out["detection"]["t_s"] == pytest.approx(141.975, abs=1e-6)
    m = metrics(run, inj, out)
    assert m["method"].startswith("crash")
    # first non-ack sent at 120.0 (done 120.01); first ack sent after freeze_confirmed is at 143.0 (done 143.01)
    assert m["mttr_s"] == pytest.approx(23.0, abs=1e-6)
    # last ack done before 120.0 is the one sent at 119.95 (done 119.96)
    assert m["disruption_s"] == pytest.approx(143.01 - 119.96, abs=1e-6)


def test_slow_fault_metrics_use_the_wrapper(synth):
    # A slow fault at 120 s whose failures start only at 150 s; promotion at 165 s.
    s = synth(fail=((150.0, 166.0),))
    s.netchaos(leader="patroni-0", event_t_s=120.0)
    s.patroni([(3, "patroni-1", 165.0)], locks=[("patroni-1", 164.98)])
    run = load_run(s.dir)
    inj = inject(run)
    out = outcome(run, inj)
    assert out["outcome"] == "failed"
    m = metrics(run, inj, out)
    assert m["method"].startswith("wrapped")
    assert m["first_failed_transfer"]["sent_t_s"] == pytest.approx(150.0, abs=1e-6)
    # end: first ack sent after the promotion row (165 s) is at 166.0, done 166.01
    assert m["mttr_s"] == pytest.approx(166.01 - 150.01, abs=1e-6)
    # start: the last ack done before the first failure was sent (149.95 -> done 149.96), not before injection
    assert m["disruption_s"] == pytest.approx(166.01 - 149.96, abs=1e-6)


def test_no_history_gives_no_outcome(synth):
    s = synth()
    s.netchaos()
    run = load_run(s.dir)
    out = outcome(run, inject(run))
    assert out["outcome"] is None and "no patronictl history" in out["reason"]
    assert "patronictl history and Patroni logs" in run.missing


def test_validity_band_and_margin():
    lines = [
        {
            "seq": i,
            "t_s": 5.0 * i,
            "t_s_method": "near",
            "signals": {"repl_lag": {"raw": 0.002, "stale": False}, "write_mean": {"raw": v, "stale": False}},
        }
        for i, v in enumerate([0.012] * 20 + [0.0156] + [0.012] * 3)
    ]
    band = {"repl_lag": (0.001, 0.003), "write_mean": (0.0115, 0.0152)}
    # injection after seq 23: the 6 before are seq 18 to 23; seq 20 is 0.0156, inside 0.0152 + 0.2 x 0.0037
    r = validity.check(lines, 23 * 5.0 + 1, band)
    assert r["seqs"] == [18, 19, 20, 21, 22, 23] and r["pass"]
    r = validity.check(lines, 23 * 5.0 + 1, band, margin=0.0)
    assert not r["signals"]["write_mean"]["pass"] and r["signals"]["repl_lag"]["pass"]
    lines[22]["signals"]["repl_lag"] = {"raw": None, "stale": True}
    assert not validity.check(lines, 23 * 5.0 + 1, band)["signals"]["repl_lag"]["pass"]
    assert not validity.check(lines, 3 * 5.0 + 1, band)["pass"]  # fewer than 6 before
