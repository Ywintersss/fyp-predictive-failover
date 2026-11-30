"""Brief P7 2.3.1: synthetic runs. Each outcome; a promotion just inside and
just outside the window; an unchanged-leader history row; a lock line before
injection; a missing lock line; an anchor-only stamp; no watcher stamp."""

from __future__ import annotations

import pytest
from conftest import wall_at  # noqa: E402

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


PARAMS = {
    "params_id": "synthetic",
    "window_s": 30,
    "repl_lag": {"b": 0.01, "c": 0.11, "w": 0.5},
    "write_mean": {"b": 0.02, "c": 0.12, "w": 0.5},
}


def _lines(write_s: float, stale_at: int | None = None, anchor_at: int | None = None):
    """24 evaluations, 5 s apart; repl_lag at s 0.05, write_mean at s = write_s (b 0.02, c 0.12)."""
    out = []
    for i in range(24):
        sig = {
            "repl_lag": {"raw": 0.015, "stale": False},
            "write_mean": {"raw": 0.02 + write_s * 0.1, "stale": False},
        }
        if i == stale_at:
            sig["write_mean"] = {"raw": None, "stale": True}
        out.append({"seq": i, "t_s": 5.0 * i, "t_s_method": "anchor" if i == anchor_at else "near", "signals": sig})
    return out


INJ_AFTER_23 = 23 * 5.0 + 1


def test_validity_ceiling_009_is_valid():
    r = validity.check(_lines(0.09), INJ_AFTER_23, PARAMS)
    assert r["pass"] and r["seqs"] == [18, 19, 20, 21, 22, 23] and r["ceiling"] == 0.1
    assert r["signals"]["write_mean"]["scaled"] == pytest.approx([0.09] * 6)
    assert r["signals"]["repl_lag"]["scaled"] == pytest.approx([0.05] * 6)


def test_validity_ceiling_011_is_invalid():
    r = validity.check(_lines(0.11), INJ_AFTER_23, PARAMS)
    assert not r["pass"] and not r["signals"]["write_mean"]["pass"] and r["signals"]["repl_lag"]["pass"]
    assert "above the ceiling" in r["signals"]["write_mean"]["reason"]


def test_validity_stale_signal_is_invalid():
    r = validity.check(_lines(0.0, stale_at=21), INJ_AFTER_23, PARAMS)
    assert not r["pass"] and "stale" in r["signals"]["write_mean"]["reason"]


def test_validity_has_no_lower_bound_and_leaves_anchor_lines_out():
    lines = _lines(0.0)
    for x in lines:
        x["signals"]["repl_lag"]["raw"] = 0.0  # far below b: s clamps to 0, still valid
    lines[22]["t_s_method"] = "anchor"
    r = validity.check(lines, INJ_AFTER_23, PARAMS)
    assert r["pass"] and r["seqs"] == [17, 18, 19, 20, 21, 23] and r["anchor_seqs_left_out"] == [22]
    assert not validity.check(_lines(0.0), 3 * 5.0 + 1, PARAMS)["pass"]  # fewer than 6 before


def test_harness_files_and_kind_mono_cross_check(synth):
    """Stop B's run-folder names (scenario.yaml, run-record.json,
    netem-seen.txt from freeze-kill.sh --result) and, on kind, the watcher's
    monotonic stamp beside the wall-clock one."""
    import json

    from conftest import MONO0, wall_at

    s = synth()
    man = json.loads((s.dir / "manifest.json").read_text())
    man["provenance"]["meta"]["environment"] = "kind"
    (s.dir / "manifest.json").write_text(json.dumps(man))
    s.netchaos(leader="patroni-1", event_t_s=120.0, netem_t_s=None)
    (s.dir / "netem-seen.txt").write_text(
        "# freeze-kill.sh --result w-x patroni-0\ntarget_pod=patroni-0\n"
        f"netem_seen_wall_ns={wall_at(120.3)}\nnetem_seen_mono_ns={MONO0 + 120_250_000_000}\n"
        "mono_source=timer_list\nexit_code=0\n"
    )
    (s.dir / "scenario.yaml").write_text("name: slow-recovers\nlength_s: 300\n")
    (s.dir / "run-record.json").write_text(json.dumps({"target": {"pod": "patroni-0", "node": "n", "zone": None}}))
    run = load_run(s.dir)
    assert run.scenario["name"] == "slow-recovers"
    inj = inject(run)
    assert inj.source.startswith("netem-seen") and inj.t_s == pytest.approx(120.3, abs=1e-6)
    assert inj.cross_check["netem_seen_mono_t_s"] == pytest.approx(120.25, abs=1e-9)
    assert inj.cross_check["wall_minus_mono_s"] == pytest.approx(0.05, abs=1e-6)
    from fyp_analysis.outcome import leader_at_injection

    assert leader_at_injection(run, inj) == "patroni-0"  # the recorded target wins over netchaos's leader=


def test_treatment_run_gets_no_d300_outcome(synth):
    """Found in the Stop B rehearsal (run 4): a treat run that acted has a
    promotion from its own switchover, and the new leader's lock line. Neither
    is a D300 failure nor D301 detection (rule 6.5); the promotion still ends
    the metrics."""
    import json

    s = synth(fail=((145.0, 148.0),))
    s.netchaos(leader="patroni-0", event_t_s=120.0)
    s.patroni([(16, "patroni-2", 147.0)], locks=[("patroni-2", 146.9)])
    (s.dir / "run-record.json").write_text(json.dumps({"arm": "treat", "target": {"pod": "patroni-0"}}))
    run = load_run(s.dir)
    inj = inject(run)
    out = outcome(run, inj)
    assert out["outcome"] is None and out["detection"] is None and out["arm"] == "treat"
    assert out["d300_if_read_as_reference"] == "failed" and out["promoted_member"] == "patroni-2"
    assert "reference runs only" in out["reason"]
    m = metrics(run, inj, out)
    assert m["method"].startswith("wrapped") and m["mttr_s"] == pytest.approx(148.01 - 145.01, abs=1e-6)


def test_blip_is_not_the_crash_method(synth):
    """A blip (freeze, thaw, no kill, no promotion): injection is freeze_before;
    the D254 crash method needs a kill, so there is no MTTR."""
    s = synth(fail=((120.0, 128.0),))
    (s.dir / "issuer.txt").write_text(
        f"kind=blip\ntarget_pod=patroni-0\nrole_at_freeze=primary\nfreeze_wall_ns_before={wall_at(120.0)}\n"
        f"freeze_confirmed_wall_ns={wall_at(120.004)}\nthaw_wall_ns_before={wall_at(128.0)}\n"
        f"thaw_confirmed_wall_ns={wall_at(128.01)}\nexit_code=0\n"
    )
    (s.dir / "scenario.yaml").write_text("name: blip\n")
    s.patroni([(5, "patroni-0", 60.0)])
    run = load_run(s.dir)
    inj = inject(run)
    assert inj.source.startswith("freeze_before") and "thaw_confirmed" in run.freeze
    out = outcome(run, inj)
    assert out["outcome"] == "mis-sized" and out["failed_transfers_in_window"] == 160  # 8 s x 20/s, floor 0
    m = metrics(run, inj, out)
    assert m["mttr_s"] is None and "no promotion" in m["reason"]


def test_slow_then_crash_injection_is_the_netem_stamp(synth):
    """D308: injection is the slow fault (netem-seen), not the freeze 45 s
    later; metrics go through the wrapper (the anchor is not a freeze)."""
    s = synth(fail=((168.0, 190.0),))
    s.netchaos(leader="patroni-0", event_t_s=120.0)
    stamps = (
        f"kind=watch-freeze\nnetem_seen_wall_ns={wall_at(120.3)}\nrole_at_freeze=primary\n"
        f"freeze_wall_ns_before={wall_at(165.3)}\nfreeze_confirmed_wall_ns={wall_at(165.304)}\n"
        f"kill_wall_ns_before={wall_at(195.3)}\nkill_rc=0\npid_gone_wall_ns={wall_at(195.5)}\nexit_code=0\n"
    )
    (s.dir / "issuer.txt").write_text(stamps)
    (s.dir / "netem-seen.txt").write_text(stamps)
    (s.dir / "scenario.yaml").write_text("name: slow-then-crash\n")
    s.patroni([(4, "patroni-1", 188.0)], locks=[("patroni-1", 187.97)])
    run = load_run(s.dir)
    inj = inject(run)
    assert inj.source.startswith("netem-seen") and inj.t_s == pytest.approx(120.3, abs=1e-6)
    assert "freeze_before" in run.freeze and "kill_before" in run.freeze
    out = outcome(run, inj)
    assert out["outcome"] == "failed" and out["promoted_member"] == "patroni-1"
    m = metrics(run, inj, out)
    assert m["method"].startswith("wrapped")
    assert m["first_failed_transfer"]["sent_t_s"] == pytest.approx(168.0, abs=1e-6)
    assert m["mttr_s"] == pytest.approx(190.01 - 168.01, abs=1e-6)


def _blip_run(synth, guard: str | None, run_id: str):
    """A synthetic blip: 8 s of 503s at 20/s (160), no promotion."""
    s = synth(run_id=run_id, fail=((120.0, 128.0),))
    (s.dir / "issuer.txt").write_text(
        f"kind=blip\ntarget_pod=patroni-0\nrole_at_freeze=primary\nfreeze_wall_ns_before={wall_at(120.0)}\n"
        f"freeze_confirmed_wall_ns={wall_at(120.004)}\nthaw_wall_ns_before={wall_at(128.0)}\n"
        f"thaw_confirmed_wall_ns={wall_at(128.01)}\nexit_code=0\n"
    )
    if guard is not None:
        (s.dir / "scenario.yaml").write_text(f"name: blip\nmis_size_guard: {guard}\n")
    s.patroni([(5, "patroni-0", 60.0)])
    run = load_run(s.dir)
    return run, inject(run)


def test_blip_guard_off_is_survived_with_its_cost(synth):
    """Brief correction 5.3: the guard off, failures and no promotion: survived,
    the failures reported as the fault's own cost."""
    run, inj = _blip_run(synth, "off", "r-blip-off")
    out = outcome(run, inj)
    assert out["outcome"] == "survived"
    assert out["mis_size_guard"] == {"on": False, "source": "the run's scenario.yaml (off)"}
    cost = out["fault_cost"]
    assert cost["count"] == 160 == out["failed_transfers_in_window"]
    assert cost["first_t_s"] == pytest.approx(120.01, abs=1e-6)
    assert cost["last_t_s"] == pytest.approx(127.96, abs=1e-6)
    assert cost["by_status_and_code"] == {"server_error 503 UPSTREAM_UNAVAILABLE": 160}
    assert "guard off" in out["reason"]


def test_blip_guard_on_is_mis_sized(synth):
    """Brief correction 5.3: the same run with the guard on: D300 unchanged."""
    run, inj = _blip_run(synth, "on", "r-blip-on")
    out = outcome(run, inj)
    assert out["outcome"] == "mis-sized" and "fault_cost" not in out
    assert out["mis_size_guard"]["on"] is True


def test_guard_defaults_on_and_override(synth):
    """No scenario file: on. A scenario.yaml that predates the key: on. An
    explicit override wins (the re-analysis of Stop C run 3)."""
    run, inj = _blip_run(synth, None, "r-blip-none")
    out = outcome(run, inj)
    assert out["outcome"] == "mis-sized" and out["mis_size_guard"]["source"] == "on: no scenario file"
    (run.run_dir / "scenario.yaml").write_text("name: blip\n")
    run2 = load_run(run.run_dir)
    out2 = outcome(run2, inject(run2))
    assert out2["outcome"] == "mis-sized" and "predates the key" in out2["mis_size_guard"]["source"]
    out3 = outcome(run2, inject(run2), mis_size_guard="off")
    assert out3["outcome"] == "survived" and out3["mis_size_guard"]["source"] == "override (off)"


def test_guard_off_never_hides_a_promotion():
    """With the guard off a promotion in the window is still failed."""
    r = decide(INJ, "patroni-0", [Row(INJ + 22.0, "patroni-1")], [], [INJ + 1.0], guard=False)
    assert r["outcome"] == "failed" and "fault_cost" not in r
    r = decide(INJ, "patroni-0", [], [], [INJ + 1.0, INJ + 2.0], guard=False)
    assert (
        r["outcome"] == "survived" and r["fault_cost"]["count"] == 2 and r["fault_cost"]["by_status_and_code"] is None
    )
