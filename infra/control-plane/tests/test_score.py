import math
import os
import subprocess
import sys

import pytest

from fyp_control_plane import score as sc

GOOD = {"params_id": "p", "window_s": 30, "repl_lag": {"b": 0.01, "c": 0.2, "w": 0.5},
        "write_mean": {"b": 0.05, "c": 0.25, "w": 0.5}}


def with_(**changes):
    d = {k: (dict(v) if isinstance(v, dict) else v) for k, v in GOOD.items()}
    for path, v in changes.items():
        if "__" in path:
            a, b = path.split("__")
            if v is None:
                del d[a][b]
            else:
                d[a][b] = v
        elif v is None:
            del d[path]
        else:
            d[path] = v
    return d


def test_scale_edges():
    assert sc.scale(0.01, 0.01, 0.2) == 0.0       # at b
    assert sc.scale(0.2, 0.01, 0.2) == 1.0        # at c
    assert sc.scale(-5, 0.01, 0.2) == 0.0         # below b: clamped
    assert sc.scale(99, 0.01, 0.2) == 1.0         # above c: clamped
    assert sc.scale(0.105, 0.01, 0.2) == pytest.approx(0.5)
    with pytest.raises(sc.ParamsError):
        sc.scale(1, 0.2, 0.2)                     # c == b
    with pytest.raises(sc.ParamsError):
        sc.scale(1, 0.3, 0.2)                     # c < b
    with pytest.raises(ValueError):
        sc.scale(math.nan, 0.01, 0.2)


def test_params_accepts_and_round_trips():
    p = sc.Params.from_dict(GOOD)
    assert p.params_id == "p" and p.window_s == 30
    assert sc.Params.from_dict(p.to_dict()) == p


@pytest.mark.parametrize("bad", [
    with_(window_s=60), with_(window_s=True), with_(params_id=""), with_(params_id=None),
    with_(repl_lag__c=0.01), with_(repl_lag__c=0.001), with_(repl_lag__w=1.5), with_(repl_lag__w=-0.1),
    with_(repl_lag__w=0.6), with_(write_mean=None), with_(repl_lag__b=None), with_(repl_lag__b=math.inf),
    with_(repl_lag__b="0.01"), with_(extra={"b": 0, "c": 1, "w": 0}),
])
def test_params_refusals(bad):
    with pytest.raises(sc.ParamsError):
        sc.Params.from_dict(bad)


def test_weights_sum_within_tolerance():
    sc.Params.from_dict(with_(repl_lag__w=0.3, write_mean__w=0.7))
    sc.Params.from_dict(with_(repl_lag__w=0.1, write_mean__w=0.9 + 5e-10))
    with pytest.raises(sc.ParamsError):
        sc.Params.from_dict(with_(repl_lag__w=0.1, write_mean__w=0.9 + 2e-9))


def test_score_and_threshold_equality():
    p = sc.Params.from_dict(GOOD)
    assert sc.score({"repl_lag": 0.01, "write_mean": 0.05}, p) == 0.0
    assert sc.score({"repl_lag": 0.2, "write_mean": 0.25}, p) == 1.0
    half = sc.score({"repl_lag": 0.2, "write_mean": 0.0}, p)
    assert half == 0.5
    assert sc.crossed(half, 0.5)          # score >= threshold (D261)
    assert not sc.crossed(half, 0.5000001)
    assert sc.crossed(0.0, 0.0)
    assert sc.norms({"repl_lag": 0.105, "write_mean": 0.15}, p) == pytest.approx({"repl_lag": 0.5, "write_mean": 0.5})


def test_score_imports_without_the_server_extra():
    """-S: no site-packages at all, so any third-party import would fail (D261, D266)."""
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    code = ("import sys; sys.path.insert(0, sys.argv[1]); import fyp_control_plane.score as s; "
            "bad = [m for m in sys.modules if m.split('.')[0] in ('starlette', 'uvicorn', 'httpx2', 'prometheus_client')]; "
            "assert not bad, bad; print(s.SIGNALS)")
    r = subprocess.run([sys.executable, "-I", "-S", "-c", code, root], check=False, capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    assert "repl_lag" in r.stdout
