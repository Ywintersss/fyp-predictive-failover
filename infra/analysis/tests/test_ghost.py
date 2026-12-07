"""fyp-analysis ghost (demo console plan Section 12, package C1): bucket edges,
milestone signs, a run with no promotion, a run with no act, the pack
cross-check and the refusals. The synthetic tests need no evidence; the four
recorded runs are read from docs/evidence (FYP_EVIDENCE) and skip when absent."""

from __future__ import annotations

import copy
import hashlib
import json
from types import SimpleNamespace

import pytest
from conftest import wall_at  # noqa: E402
from runs import EVIDENCE, REPO  # noqa: E402

from fyp_analysis import ghost
from fyp_analysis.cli import main
from fyp_analysis.injection import inject
from fyp_analysis.load import load_run
from fyp_analysis.metrics import metrics
from fyp_analysis.outcome import outcome

PACK = REPO / "docs" / "writeup" / "results-pack.md"
PACK_TEXT = PACK.read_text(encoding="utf-8")


def _cp_lines(s, acts: tuple[float, ...] = (), other: tuple[float, ...] = (100.0, 130.0, 140.0)) -> None:
    """control-plane.jsonl with wall_ns, so load_run places each line on t_s."""
    rows = [(t, "none") for t in other] + [(t, "act") for t in acts]
    rows.sort()
    with open(s.dir / "control-plane.jsonl", "w") as fh:
        for i, (t, d) in enumerate(rows, 1):
            fh.write(json.dumps({"seq": i, "wall_ns": wall_at(t), "decision": d}) + "\n")


def _parts(s):
    run = load_run(s.dir)
    inj = inject(run)
    out = outcome(run, inj)
    met = metrics(run, inj, out)
    return run, inj, out, met


# ---------------------------------------------------------------- buckets


def test_bucket_edges(synth):
    # 20 transfers a second at t = i/20, each done 10 ms later.
    s = synth(fail=((130.0, 132.0),))
    run = load_run(s.dir)
    inj = 120.01  # the transfer sent at 120.0 is done exactly at injection
    secs = ghost.seconds(run, inj)
    assert len(secs) == 151
    assert [x["t_inj_s"] for x in secs] == list(range(-60, 91))
    by = {x["t_inj_s"]: x for x in secs}
    # done at exactly inj + k falls in bucket k, not k - 1: every bucket holds 20
    assert all(x["transfers_ok"] + x["transfers_failed"] == 20 for x in secs)
    assert sum(x["transfers_ok"] + x["transfers_failed"] for x in secs) == 151 * 20
    # failures sent in [130, 132) are done in [130.01, 132.01): buckets 10 and 11 exactly
    assert {k for k, x in by.items() if x["transfers_failed"]} == {10, 11}
    assert by[10] == {"t_inj_s": 10, "transfers_ok": 0, "transfers_failed": 20}
    assert by[9]["transfers_failed"] == 0 and by[12]["transfers_failed"] == 0


def test_buckets_past_the_load_are_empty(synth):
    s = synth()
    secs = ghost.seconds(load_run(s.dir), 250.01)
    by = {x["t_inj_s"]: x for x in secs}
    assert by[49]["transfers_ok"] == 20  # last transfer sent at 299.95, done 299.96
    assert all(by[k]["transfers_ok"] == by[k]["transfers_failed"] == 0 for k in range(50, 91))


def test_reads_are_not_counted(synth):
    s = synth()
    rows = [json.loads(x) for x in (s.dir / "acks.jsonl").read_text().splitlines()]
    for r in rows[::2]:
        r["op"] = "balance_read"
    (s.dir / "acks.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
    secs = ghost.seconds(load_run(s.dir), 120.01)
    assert all(x["transfers_ok"] == 10 for x in secs)


# ---------------------------------------------------------------- milestones


def _failover(synth, acts=(140.0,)):
    s = synth(fail=((150.0, 186.0),))
    s.netchaos(netem_t_s=120.0, event_t_s=120.0)
    s.freeze(t_s=165.0)
    s.patroni([(2, "patroni-1", 185.0)], locks=[("patroni-1", 184.99)])
    _cp_lines(s, acts=acts)
    return s


def test_milestone_signs_and_order(synth):
    run, inj, out, met = _parts(_failover(synth))
    assert inj.judged and abs(inj.t_s - 120.0) < 1e-6
    ms = ghost.milestones(run, inj, out, met)
    kinds = [m["kind"] for m in ms["list"]]
    assert kinds == [
        "fault_injected",
        "act",
        "first_failed_write",
        "primary_frozen",
        "promotion",
        "first_ack_after_promotion",
    ]
    t = {m["kind"]: m["t_inj_s"] for m in ms["list"]}
    assert t["fault_injected"] == 0
    assert all(v > 0 for k, v in t.items() if k != "fault_injected")
    assert t["act"] == pytest.approx(20.0, abs=1e-3)
    assert t["first_failed_write"] == pytest.approx(30.01, abs=1e-3)  # done time, not sent
    assert t["primary_frozen"] == pytest.approx(45.0, abs=1e-3)
    assert t["promotion"] == pytest.approx(65.0, abs=1e-3)
    assert t["first_ack_after_promotion"] == pytest.approx(66.01, abs=1e-3)
    # the gap is the run's MTTR exactly
    gap = ms["t_s"]["first_ack_after_promotion"] - ms["t_s"]["first_failed_write"]
    assert gap == pytest.approx(met["mttr_s"], abs=1e-9)
    assert ms["notes"] == {}


def test_act_before_injection_is_negative(synth):
    run, inj, out, met = _parts(_failover(synth, acts=(100.5,)))
    t = {m["kind"]: m["t_inj_s"] for m in ghost.milestones(run, inj, out, met)["list"]}
    assert t["act"] == pytest.approx(-19.5, abs=1e-3)
    assert [m["kind"] for m in ghost.milestones(run, inj, out, met)["list"]][0] == "act"


def test_no_promotion(synth):
    s = synth()
    s.netchaos(netem_t_s=120.0, event_t_s=120.0)
    s.patroni([])
    _cp_lines(s, acts=(140.0,))
    run, inj, out, met = _parts(s)
    assert out["promotion_t_s"] is None and met["mttr_s"] is None
    ms = ghost.milestones(run, inj, out, met)
    assert [m["kind"] for m in ms["list"]] == ["fault_injected", "act"]
    assert set(ms["notes"]) == {"primary_frozen", "promotion", "first_failed_write", "first_ack_after_promotion"}


def test_no_promotion_but_failures_still_mark_the_first(synth):
    s = synth(fail=((150.0, 151.0),))
    s.netchaos(netem_t_s=120.0, event_t_s=120.0)
    s.patroni([])
    _cp_lines(s)
    run, inj, out, met = _parts(s)
    ms = ghost.milestones(run, inj, out, met)
    t = {m["kind"]: m["t_inj_s"] for m in ms["list"]}
    assert set(t) == {"fault_injected", "first_failed_write"}
    assert t["first_failed_write"] == pytest.approx(30.01, abs=1e-3)


def test_no_act(synth):
    s = _failover(synth, acts=())
    run, inj, out, met = _parts(s)
    ms = ghost.milestones(run, inj, out, met)
    assert "act" not in {m["kind"] for m in ms["list"]}
    assert ms["notes"]["act"] == "no act line"


def test_an_anchor_placed_act_gives_no_milestone():
    run = SimpleNamespace(
        lines=[
            {"seq": 1, "decision": "none", "t_s": 1.0, "t_s_method": "near"},
            {"seq": 2, "decision": "act", "t_s": 5.0, "t_s_method": "anchor"},
            {"seq": 3, "decision": "act", "t_s": 10.0, "t_s_method": "near"},
        ]
    )
    act, why = ghost.first_act(run)
    assert act is None and "anchor" in why and "seq 2" in why


# ---------------------------------------------------------------- the pack


@pytest.mark.parametrize("gid", sorted(ghost.PACK))
def test_pack_figures_found_in_the_pack(gid):
    figs = ghost.pack_figures(gid, PACK_TEXT)
    assert len(figs) == len(ghost.PACK[gid])
    for f in figs:
        assert set(f) == {"label", "value", "unit", "n", "stat", "source"}
        assert f["stat"] in ("mean", "median", "single_run", "count", "rate")
        assert f["source"].startswith("results pack Section ")
        assert f["stat"] != "single_run" or f["n"] == 1


def test_pack_mapping_as_answered():
    s = {g: [(f.label, f.value, f.stat, f.n) for f in fs] for g, fs in ghost.PACK.items()}
    assert ("MTTR, mean of 5 runs (19.228 to 20.234 s)", 19.460, "mean", 5) in s["slow-then-crash-reactive"]
    assert [x[1] for x in s["slow-then-crash-proactive"] if x[0].startswith("Failed")] == [76, 107, 124]
    assert any(x[2] == "rate" and x[1] == 0.5 and x[3] == 10 for x in s["slow-then-crash-proactive"])
    assert any(x[2] == "rate" and x[1] == 1.0 and x[3] == 10 for x in s["slow-recovers-proactive"])
    assert s["slow-recovers-reactive"] == [("Failed transfers in each of 5 runs", 0, "count", 5)]
    assert not any(x[2] == "rate" for g in ("slow-then-crash-reactive", "slow-recovers-reactive") for x in s[g])


def test_detection_figures_name_their_scenarios():
    # follow-up: the per-scenario crossings the pack states, and the mixed rates labelled
    figs = {g: ghost.pack_figures(g, PACK_TEXT) for g in ghost.PACK}
    stc = {f["label"]: f for f in figs["slow-then-crash-proactive"]}
    sr = {f["label"]: f for f in figs["slow-recovers-proactive"]}
    c = stc["Crossed 0.25: 5 of 5 slow-then-crash references"]
    assert (c["value"], c["n"], c["stat"], c["source"]) == (5, 5, "count", "results pack Section 3")
    c = sr["Crossed 0.25: 5 of 5 slow-recovers references"]
    assert (c["value"], c["n"], c["stat"], c["source"]) == (5, 5, "count", "results pack Section 3")
    r = stc["TP rate at 0.25, 5 of 10 failing references (5 slow-then-crash, 5 crash)"]
    assert (r["value"], r["n"], r["stat"]) == (0.5, 10, "rate")
    assert r["source"] == "results pack Section 3; scenarios, Section 1"
    r = sr["FP rate at 0.25, 10 of 10 surviving references (5 slow-recovers, 5 blip)"]
    assert (r["value"], r["n"], r["stat"]) == (1.0, 10, "rate")
    assert r["source"] == "results pack Section 3; scenarios, Section 1"
    # the reactive ghosts carry no detection figure
    for g in ("slow-then-crash-reactive", "slow-recovers-reactive"):
        assert not any(f["stat"] == "rate" or f["label"].startswith("Crossed") for f in figs[g])
    assert not any("Detection at threshold" in f["label"] for fs in figs.values() for f in fs)


def test_detection_figure_misses_refuse():
    for old, gid in (
        ("all 5 slow-then-crash references; crash 0 of 5", "slow-then-crash-proactive"),
        ("all 5 slow-recovers (inj", "slow-recovers-proactive"),
        ("| \u03b8 0.25 FPs | all 5 blips", "slow-recovers-proactive"),
        ("10: slow-then-crash 5, crash 5", "slow-then-crash-proactive"),
        ("10: slow-recovers 5, blip 5", "slow-recovers-proactive"),
    ):
        assert old in PACK_TEXT
        with pytest.raises(ghost.GhostError, match="is not in results pack Section"):
            ghost.pack_figures(gid, PACK_TEXT.replace(old, old.replace("5", "4", 1)))


def test_pack_miss_refuses():
    with pytest.raises(ghost.GhostError, match="not in results pack Section 2"):
        ghost.pack_figures("slow-then-crash-reactive", PACK_TEXT.replace("19.460 s (19.228", "19.461 s (19.228"))
    # the text in the wrong section is a miss
    moved = PACK_TEXT.replace("| Survival cost, slow-recovers references | 0 in each of 5 |", "")
    with pytest.raises(ghost.GhostError):
        ghost.pack_figures("slow-recovers-reactive", moved)
    with pytest.raises(ghost.GhostError, match="no pack figures"):
        ghost.pack_figures("crash-reactive", PACK_TEXT)


def test_pack_sections():
    secs = ghost.pack_sections("# t\n\n## 2. A\nx\n## 3. B\ny\n## Appendix\nz\n")
    assert secs == {2: "x", 3: "y"}


def test_out_inside_the_runs_folder_refuses(synth, tmp_path):
    s = synth()
    with pytest.raises(ghost.GhostError, match="never write into the run evidence"):
        ghost.write(s.dir, "slow-then-crash-reactive", s.dir.parent / "x.json")
    assert not (s.dir.parent / "x.json").exists()


# ---------------------------------------------------------------- the four recorded runs

RECORDED = {
    "slow-then-crash-reactive": "r-20261201T153113Z-038d",
    "slow-then-crash-proactive": "r-20261203T032753Z-a87c",
    "slow-recovers-proactive": "r-20261201T161838Z-90b8",
    "slow-recovers-reactive": "r-20261201T094513Z-ee8a",
}


def _dir(rid):
    d = EVIDENCE / "runs" / rid
    if not (d / "acks.jsonl").is_file():
        pytest.skip(f"docs/evidence is git-ignored and {rid} is absent here (set FYP_EVIDENCE)")
    return d


_built: dict[str, tuple[dict, dict]] = {}


def _build(gid):
    d = _dir(RECORDED[gid])
    if gid not in _built:
        _built[gid] = ghost.build(d, gid, PACK)
    return _built[gid]


@pytest.mark.parametrize("gid", sorted(RECORDED))
def test_recorded_run(gid):
    g, summ = _build(gid)
    d = _dir(RECORDED[gid])
    saved = json.loads((d / "analysis.json").read_bytes())
    assert list(g) == [
        "ghost_id",
        "source_run_id",
        "scenario",
        "arm",
        "theta",
        "params_id",
        "aligned_at",
        "seconds",
        "milestones",
        "run_figures",
        "pack_figures",
        "source_sha256",
    ]
    assert g["ghost_id"] == gid == f"{g['scenario']}-{g['arm']}"
    assert g["theta"] == (0.25 if g["arm"] == "proactive" else None)
    assert g["source_sha256"] == hashlib.sha256((d / "analysis.json").read_bytes()).hexdigest()
    assert len(g["seconds"]) == 151
    # the window's failures by done time bracket analysis.json's count
    failed = {s["t_inj_s"]: s["transfers_failed"] for s in g["seconds"]}
    n = saved["outcome"]["failed_transfers_in_window"]
    assert sum(failed[k] for k in range(0, 83)) <= n <= sum(failed[k] for k in range(0, 84))
    assert sum(failed[k] for k in range(-60, 0)) == 0
    ms = g["milestones"]
    assert ms[0] == {"kind": "fault_injected", "t_inj_s": 0.0} or ms[0]["t_inj_s"] < 0
    assert [m["t_inj_s"] for m in ms] == sorted(m["t_inj_s"] for m in ms)
    if summ["mttr_s"] is not None:
        assert summ["first_ack_minus_first_failed_s"] == pytest.approx(summ["mttr_s"], abs=1e-9)
    assert all(f["stat"] == "single_run" and f["n"] == 1 for f in g["run_figures"])


def test_recorded_acts_match_the_pack():
    # results pack Section 7: acts at inj + 14.290 s (a87c) and + 21.344 s (90b8)
    t = {gid: {m["kind"]: m["t_inj_s"] for m in _build(gid)[0]["milestones"]} for gid in RECORDED}
    assert round(t["slow-then-crash-proactive"]["act"], 3) == 14.290
    assert round(t["slow-recovers-proactive"]["act"], 3) == 21.344
    assert "act" not in t["slow-then-crash-reactive"] and "act" not in t["slow-recovers-reactive"]
    assert set(t["slow-recovers-reactive"]) == {"fault_injected"}


def test_wrong_ghost_id_refuses():
    d = _dir(RECORDED["slow-then-crash-proactive"])
    with pytest.raises(ghost.GhostError, match="is not this run's <scenario>-<arm>, slow-then-crash-proactive"):
        ghost.build(d, "slow-then-crash-reactive", PACK)


def test_a_difference_from_analysis_json_refuses():
    d = _dir(RECORDED["slow-then-crash-reactive"])
    saved = json.loads((d / "analysis.json").read_bytes())
    run = load_run(d)
    inj = inject(run)
    out = outcome(run, inj)
    met = metrics(run, inj, out)
    ms = ghost.milestones(run, inj, out, met)
    ghost.check_analysis(run.run_id, saved, inj, out, met, ms)  # equal: no refusal
    for path, v in (
        (("metrics", "mttr_s"), 19.0),
        (("outcome", "promotion_t_s"), 197.0),
        (("outcome", "failed_transfers_in_window"), 780),
        (("injection", "t_s"), 131.0),
    ):
        bad = copy.deepcopy(saved)
        bad[path[0]][path[1]] = v
        with pytest.raises(ghost.GhostError, match="differ"):
            ghost.check_analysis(run.run_id, bad, inj, out, met, ms)


def test_cli_refusal_writes_nothing(tmp_path, capsys):
    d = _dir(RECORDED["slow-recovers-reactive"])
    out = tmp_path / "g.json"
    assert main(["ghost", str(d), "--ghost-id", "slow-recovers-proactive", "--out", str(out)]) == 2
    assert not out.exists() and "refused" in capsys.readouterr().err
    assert main(["ghost", str(d), "--ghost-id", "slow-recovers-reactive", "--out", str(out)]) == 0
    assert json.loads(out.read_text())["ghost_id"] == "slow-recovers-reactive"
