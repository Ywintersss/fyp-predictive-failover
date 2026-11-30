"""Tests on the real runs in docs/evidence (git-ignored). Each skips with a
reason when its run folder is absent. Brief P7 2.3.3 to 2.3.5 and 2.4."""

from __future__ import annotations

import json
import re

import pytest
from conftest import load_fixture, need_evidence
from runs import B602, CHECK11, CHECK13, CRASH, E9F0, EVIDENCE, F5, F10, R7B46, REPO, RUN_A, RUN_B, L

from fyp_analysis import cli, validity
from fyp_analysis.calibrate import calibrate
from fyp_analysis.injection import inject
from fyp_analysis.metrics import metrics
from fyp_analysis.outcome import outcome

D254 = {E9F0.run_id: (20.950, 22.988), B602.run_id: (20.688, 22.724), R7B46.run_id: (21.012, 23.070)}


@pytest.mark.parametrize("r", CRASH, ids=lambda r: r.label)
def test_d254_to_the_millisecond(r):
    """2.3.3: MTTR and disruption window as D254, data loss 0."""
    run = load_fixture(r)
    inj = inject(run)
    assert inj.source.startswith("freeze_before") and inj.judged
    out = outcome(run, inj)
    assert out["outcome"] == "failed"
    assert out["promoted_member"] != out["leader_at_injection"]
    assert out["detection"]["source"] == "lock line (D301)"
    m = metrics(run, inj, out)
    mttr, dw = D254[r.run_id]
    assert round(m["mttr_s"], 3) == mttr
    assert round(m["disruption_s"], 3) == dw
    assert m["data_loss"]["data_loss"] == 0
    # The issue dict equals what phase 5 saved, key for key.
    saved = json.loads((EVIDENCE / f"{r.ev}.issue-time.json").read_text())
    assert m["issue"] == saved


@pytest.mark.parametrize("r,expect", [(F5, 129.816), (F10, 132.469)], ids=["F5", "F10"])
def test_session4_injection_is_the_event_flagged(r, expect):
    """Context pass B.5 placed F5 at 129.816 and F10 at 132.469 (near)."""
    run = load_fixture(r)
    inj = inject(run)
    assert round(inj.t_s, 3) == expect and inj.method == "near"
    assert inj.source.startswith("Chaos Mesh event only")
    assert inj.duration_s == 120.0
    out = outcome(run, inj)
    assert out["outcome"] is None and "no patronictl history" in out["reason"]


@pytest.mark.parametrize("r,expect", [(CHECK11, 120.431), (CHECK13, 120.659)], ids=["check11", "check13"])
def test_kind_checks_without_an_event_use_apply_after(r, expect):
    """Context pass F.2: check 11's apply at t_s 120.431, check 13's at 120.659."""
    run = load_fixture(r)
    inj = inject(run)
    assert inj.source.startswith("netchaos apply_after") and inj.flags
    assert round(inj.t_s, 3) == expect


def _placeholder3() -> dict[str, dict[str, float]]:
    text = (REPO / "infra/charts/control-plane/values-local.yaml").read_text()
    assert "params_id: kind-placeholder-3" in text
    out = {}
    for name in ("repl_lag", "write_mean"):
        m = re.search(rf"^\s+{name}: {{b: ([0-9.e-]+), c: ([0-9.e-]+), w: ([0-9.]+)}}", text, re.M)
        out[name] = {"b": float(m.group(1)), "c": float(m.group(2)), "w": float(m.group(3))}
    return out


def test_kind_runs_a_and_b_reproduce_placeholder_3_exactly():
    """2.3.5: run a as steady, run b as the Fc stand-in."""
    res = calibrate([load_fixture(RUN_A)], [load_fixture(RUN_B)], params_id="dry-kind-ab")
    want = _placeholder3()
    for n in ("repl_lag", "write_mean"):
        assert res["signals"][n]["b"]["value"] == want[n]["b"], n
        assert res["signals"][n]["c"]["value"] == want[n]["c"], n
    assert res["signals"]["repl_lag"]["b"]["n"] == 60 and res["signals"]["write_mean"]["b"]["n"] == 59
    assert res["fc_runs"][0]["window_seqs"] == [31, 48] and res["fc_runs"][0]["same_as_30_s_reading"]
    assert res["floor"]["value"] == 0


def test_dry_calibration_on_eks_evidence(capsys):
    """2.3.4: L as steady, F10 as if it were Fc. Recorded, not asserted (beyond shape)."""
    res = calibrate([load_fixture(L)], [load_fixture(F10)], params_id="dry-eks-l-f10")
    assert set(res["signals"]) == {"repl_lag", "write_p95"}
    assert "buckets" in res["signals"]["write_p95"]
    with capsys.disabled():
        print("\nDRY CALIBRATION (L steady, F10 as Fc):")
        for n, s in res["signals"].items():
            print(
                f"  {n}: b {s['b']['value']!r} (n {s['b']['n']}), c {s['c']['value']!r} (n {s['c']['n']}), "
                f"band [{s['band']['min']!r}, {s['band']['max']!r}] {s.get('buckets', '')}"
            )
        print(
            f"  range [{res['range']['lo']['value']!r}, {res['range']['hi']['value']!r}]; "
            f"thresholds {[v['value'] for v in res['thresholds'].values()]}; floor {res['floor']['value']}"
        )


def test_validity_of_run_b_under_placeholder_3(capsys):
    """Brief correction 1.4: kind run b against kind-placeholder-3. Expected
    to pass; it does not (p7-b.md, correction 1): write_mean passes (max s
    0.096), repl_lag fails, because run b's pre-fault repl_lag (0.0134 to 0.0160
    at seq 19 and 20) is above kind-placeholder-3's c (0.0106). Recorded, not
    tuned away: the test pins the computed values, not the expectation."""
    b = load_fixture(RUN_B)
    params = {"params_id": "kind-placeholder-3", "window_s": 30, **_placeholder3()}
    r = validity.check(b.lines, inject(b).t_s, params)
    assert r["seqs"] == [19, 20, 21, 22, 23, 24]
    assert r["signals"]["write_mean"]["pass"]
    assert max(r["signals"]["write_mean"]["scaled"]) < 0.1
    assert r["signals"]["repl_lag"]["scaled"][:2] == [1.0, 1.0] and not r["pass"]
    with capsys.disabled():
        print("\nVALIDITY run b under kind-placeholder-3 (ceiling 0.1), seq", r["seqs"])
        for n, s in r["signals"].items():
            print(f"  {n}: scaled {[round(v, 4) for v in s['scaled']]}; raw {s['raw']}")


@pytest.mark.parametrize("r", [RUN_B, B602], ids=["kind run b", "EKS crash b602"])
def test_cli_run(r, capsys):
    """2.4: `fyp-analysis run` works on one kind folder and one EKS folder."""
    need_evidence(r)
    assert cli.main(["run", str(r.dir)]) == 0
    res = json.loads(capsys.readouterr().out)
    assert res["run_id"] == r.run_id and res["injection"] is not None
    assert res["metrics"]["data_loss"]["data_loss"] == 0


def test_cli_calibrate(tmp_path, capsys):
    need_evidence(RUN_A)
    need_evidence(RUN_B)
    out = tmp_path / "cal.json"
    assert cli.main(["calibrate", "--steady", str(RUN_A.dir), "--fc", str(RUN_B.dir), "--out", str(out)]) == 0
    capsys.readouterr()
    cal = json.loads(out.read_text())
    assert cal["params"]["params_id"] == "calibration-draft"
    assert cal["steady_runs"] == [RUN_A.run_id] and cal["fc_runs"][0]["run_id"] == RUN_B.run_id
