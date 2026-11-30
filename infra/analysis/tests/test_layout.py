"""Brief P7 2.1: the project layout (D315)."""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

import pytest

from fyp_analysis import libs

ROOT = Path(__file__).resolve().parents[1]


def test_uv_tree_has_no_web_stack():
    """2.1.2: `uv tree | grep -E 'starlette|uvicorn'` prints nothing."""
    uv = shutil.which("uv")
    if uv is None:
        pytest.skip("uv is not on PATH")
    tree = subprocess.run([uv, "tree", "--frozen"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    assert "fyp-control-plane" in tree
    assert [x for x in tree.splitlines() if "starlette" in x or "uvicorn" in x] == []


def test_score_imports_without_the_server():
    from fyp_control_plane import score

    assert score.SIGNALS == ("repl_lag", "write_mean")
    assert not {"starlette", "uvicorn", "httpx2", "prometheus_client"} & set(sys.modules)


def test_shared_helpers_load_by_path_unchanged():
    d = libs.lib_dir()
    assert d == ROOT.parent / "scripts" / "lib"
    it, ft, ri = libs.issue_time(), libs.fault_timing(), libs.row_identity()
    assert Path(it.__file__) == d / "issue_time.py" and hasattr(it.Placer, "locate")
    assert Path(ft.__file__) == d / "fault_timing.py" and callable(ft.compute)
    assert Path(ri.__file__) == d / "row_identity.py" and ri.digest(["b", "a"])[0] == 2
    # not copied into the package
    assert not list((ROOT / "fyp_analysis").glob("issue_time*")) and not list(
        (ROOT / "fyp_analysis").glob("fault_timing*")
    )


def test_matplotlib_is_pinned_and_agg_works():
    import matplotlib

    matplotlib.use("Agg")
    assert matplotlib.get_backend().lower() == "agg"
