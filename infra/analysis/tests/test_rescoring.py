"""Brief P7 2.3.2: the recomputed score equals the logged score on every line
of every kind and EKS fixture, under that run's own parameter set (rule 6.4),
through Params.for_rescoring. Runs on the committed, trimmed fixtures, so it
needs no docs/evidence."""

from __future__ import annotations

import json

import pytest
from fyp_control_plane import score as cp_score
from runs import ARMED, FIXTURES

from fyp_analysis.load import signal_value


@pytest.mark.parametrize("r", ARMED, ids=lambda r: r.label)
def test_rescore_equals_logged(r):
    d = FIXTURES / r.run_id
    meta = json.loads((d / "params.json").read_text())
    params = cp_score.Params.for_rescoring(meta["params"])
    lines = [json.loads(x) for x in (d / "control-plane.jsonl").read_text().splitlines() if x.strip()]
    assert lines and all(x["run_id"] == r.run_id for x in lines)
    scored = 0
    for x in lines:
        assert x["params_id"] == params.params_id
        vals = {n: signal_value(x, n) for n in params.names}
        if any(v is None for v in vals.values()):
            assert x["score"] is None, f"seq {x['seq']}: a stale line with a logged score"
            continue
        assert cp_score.score(vals, params) == x["score"], f"seq {x['seq']}"
        scored += 1
    assert scored > 0


def test_params_id_eks_uncalibrated_names_two_sets():
    """Rule 6.4: session 4's eks-uncalibrated is a write_p95 set; HEAD's is write_mean."""
    s4 = json.loads((FIXTURES / ARMED[0].run_id / "params.json").read_text())["params"]
    assert s4["params_id"] == "eks-uncalibrated" and "write_p95" in s4
    with pytest.raises(cp_score.ParamsError):
        cp_score.Params.from_dict(s4)  # the live loader refuses it
    assert cp_score.Params.for_rescoring(s4).names == ("repl_lag", "write_p95")
