"""The EKS parameter set eks-cal-1 (P6 brief correction 36, D329).

values-eks.yaml's params block is read with the harness's own parser
(infra/scripts/experiment/lib/scenario.py values_params, loaded by path, as
the gate reads it), then loaded through Params.from_dict. b and c must equal
the session 5 calibration file's floats exactly. That file is under the
git-ignored docs/evidence, so its comparison skips with a reason when it is
absent; the same floats are also pinned here, so the check runs everywhere.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import sys
from pathlib import Path

import pytest

from fyp_control_plane.score import Params

REPO = Path(__file__).resolve().parents[3]
VALUES_EKS = REPO / "infra/charts/control-plane/values-eks.yaml"
SCENARIO_PY = REPO / "infra/scripts/experiment/lib/scenario.py"
CALIBRATION = REPO / "docs/evidence/p7/s5-calibration.json"

# docs/evidence/p7/s5-calibration.json, "params" (EKS session 5, 1 Dec 2026).
PINNED = {
    "repl_lag": {"b": 0.002002916666666667, "c": 0.0119685},
    "write_mean": {"b": 0.027495812987516154, "c": 0.1980861755144348},
}
# The set's sha256 as the session gate computes it from `cp-ctl.sh status`
# (scenario.py status-params: canonical JSON, sorted keys, no spaces).
SET_SHA256 = "f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b"


def _values_params() -> dict:
    spec = importlib.util.spec_from_file_location("fyp_scenario", SCENARIO_PY)
    mod = importlib.util.module_from_spec(spec)
    old = sys.dont_write_bytecode
    sys.dont_write_bytecode = True  # nothing written into infra/scripts
    try:
        spec.loader.exec_module(mod)
    finally:
        sys.dont_write_bytecode = old
    return mod.values_params(str(VALUES_EKS))


def _loaded() -> Params:
    return Params.from_dict(_values_params())


def test_values_eks_is_eks_cal_1_with_the_pinned_floats():
    p = _loaded()
    assert p.params_id == "eks-cal-1"
    assert p.window_s == 30
    assert set(p.names) == {"repl_lag", "write_mean"}
    for name, want in PINNED.items():
        s = p.signals[name]
        assert s.b == want["b"]
        assert s.c == want["c"]
        assert s.w == 0.5


def test_values_eks_equals_the_calibration_file_exactly():
    if not CALIBRATION.is_file():
        pytest.skip(f"docs/evidence is git-ignored and {CALIBRATION.relative_to(REPO)} is absent here")
    cal = json.loads(CALIBRATION.read_text())
    p = _loaded()
    for name in ("repl_lag", "write_mean"):
        assert p.signals[name].b == cal["params"][name]["b"] == cal["signals"][name]["b"]["value"]
        assert p.signals[name].c == cal["params"][name]["c"] == cal["signals"][name]["c"]["value"]
        assert p.signals[name].w == cal["params"][name]["w"] == 0.5


def test_set_hash_as_the_gate_reads_it_from_the_status():
    """The live status carries Params.to_dict(); the gate hashes it canonically."""
    d = _loaded().to_dict()
    got = hashlib.sha256(json.dumps(d, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    assert got == SET_SHA256
