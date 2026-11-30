"""Correction 33.1: the running image loads only {repl_lag, write_mean};
kind-placeholder-1 and -2 (write_p95) stay for offline rescoring, which goes
through the score module (32.3's test)."""

import json
import math
from pathlib import Path

import pytest

from fyp_control_plane import score as sc
from fyp_control_plane.legacy_params import LEGACY_PARAMS
from fyp_control_plane.settings import Settings

FIXTURE = Path(__file__).parent / "fixtures" / "check13-r-20261127T070610Z-4df2.jsonl"


def test_live_load_refuses_a_write_p95_set():
    for d in LEGACY_PARAMS.values():
        with pytest.raises(sc.ParamsError, match="offline rescoring"):
            sc.Params.from_dict(d)


def test_config_load_refuses_a_write_p95_set(tmp_path):
    f = tmp_path / "params.json"
    f.write_text(json.dumps(LEGACY_PARAMS["kind-placeholder-2"]))
    with pytest.raises(sc.ParamsError, match="repl_lag', 'write_mean'"):
        Settings.from_env({"CP_PARAMS_FILE": str(f)})


def test_rescoring_accepts_both_sets_only():
    for d in LEGACY_PARAMS.values():
        assert sc.Params.for_rescoring(d).names == sc.LEGACY_SIGNALS
    with pytest.raises(sc.ParamsError):
        sc.Params.for_rescoring({"params_id": "x", "window_s": 30, "repl_lag": {"b": 0, "c": 1, "w": 0.5},
                                 "write_p50": {"b": 0, "c": 1, "w": 0.5}})


def test_check13_rescores_exactly_under_kind_placeholder_2():
    p = sc.Params.for_rescoring(LEGACY_PARAMS["kind-placeholder-2"])
    lines = [json.loads(x) for x in FIXTURE.read_text().splitlines()]
    scored = [r for r in lines if r["score"] is not None]
    assert len(lines) == 61 and len(scored) == 59
    for r in scored:
        assert r["params_id"] == "kind-placeholder-2"
        raw = {n: r["signals"][n]["raw"] for n in sc.LEGACY_SIGNALS}
        assert sc.score(raw, p) == r["score"], r["seq"]          # exact, not approx
        for n, v in sc.norms(raw, p).items():
            assert v == r["signals"][n]["norm"], (r["seq"], n)
    act = [r for r in scored if r["decision"] == "act"]
    assert len(act) == 1 and sc.crossed(act[0]["score"], act[0]["threshold"])
    assert not math.isnan(max(r["score"] for r in scored))
