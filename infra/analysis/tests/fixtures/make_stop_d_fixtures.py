"""Cuts Stop D's fixtures from EKS session 6's runs (P7 correction 23.7).

For each run in docs/evidence/matrix/p7-s6.jsonl, writes
tests/fixtures/s6/<run_id>.json with what replay and classify read:
the run's own parameter set, its injection, outcome, detection, freeze,
thaw and promotion times, and its control plane lines trimmed to the fields
replay and the live checks use (signals' raw, stale and norm; score; decision;
gates; action; the action_result fields). Re-run it only to rebuild them:

    cd infra/analysis && uv run python tests/fixtures/make_stop_d_fixtures.py
"""

from __future__ import annotations

import json
from pathlib import Path

from fyp_analysis.dataset import load_sessions

HERE = Path(__file__).resolve().parent
EVIDENCE = HERE.parents[3] / "docs" / "evidence"
KEEP = ("seq", "t_s", "t_s_method", "decision", "score", "gates", "gate", "ref_seq", "result", "new_leader", "timeline")


def trim(x: dict) -> dict:
    out = {k: x.get(k) for k in KEEP if k in x}
    out["signals"] = {n: {k: s.get(k) for k in ("raw", "stale", "norm")} for n, s in (x.get("signals") or {}).items()}
    if x.get("action"):
        a = x["action"]
        out["action"] = {k: a.get(k) for k in ("http_status", "member", "body", "body_text", "outcome")}
    return out


def main() -> None:
    out_dir = HERE / "s6"
    out_dir.mkdir(exist_ok=True)
    for r in load_sessions(EVIDENCE, ["p7-s6"]):
        o = r.analysis.get("outcome") or {}
        inj = r.analysis["injection"]
        meta = {
            "run_id": r.run_id,
            "session": r.session,
            "scenario": r.scenario,
            "arm": r.arm,
            "theta": r.theta,
            "params": r.run.params,
            "injection": {k: inj.get(k) for k in ("t_s", "source", "method", "judged", "duration_s", "fault_end_t_s")},
            "outcome": r.outcome,
            "detection": r.detection,
            "treat_detection": r.treat_detection,
            "promotion_t_s": o.get("promotion_t_s"),
            "freeze_before_t_s": r.freeze_before_t_s,
            "thaw_t_s": r.thaw_t_s,
            "valid": r.valid,
            "lines": [trim(x) for x in r.run.lines],
        }
        (out_dir / f"{r.run_id}.json").write_text(json.dumps(meta, indent=None, sort_keys=True) + "\n")
        print(r.run_id, r.scenario, r.arm, r.theta)


if __name__ == "__main__":
    main()
