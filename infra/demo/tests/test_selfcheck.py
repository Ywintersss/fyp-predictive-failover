"""`demo-control self-check` (rulings P4, P5, P9), against a scratch repository
root and a fake kubectl on PATH; the image runs the same code for real."""

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from demo_control import selfcheck
from demo_control.selfcheck import REQUIRED_FILES

pytestmark = pytest.mark.skipif(os.getuid() == 0, reason="the check refuses uid 0")

FAKE_KUBECTL = """#!/usr/bin/env bash
[[ "$*" == "version --client -o json" ]] || exit 9
echo '{"clientVersion":{"gitVersion":"v1.36.4"}}'
"""


@pytest.fixture
def tree(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> dict[str, str]:
    root = tmp_path / "opt-fyp"
    for rel, exe in REQUIRED_FILES:
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text("# fake\n")
        p.chmod(0o755 if exe else 0o644)
    home = tmp_path / "home"
    home.mkdir()
    tmp = tmp_path / "tmp"
    tmp.mkdir()
    bin_ = tmp_path / "bin"
    bin_.mkdir()
    k = bin_ / "kubectl"
    k.write_text(FAKE_KUBECTL)
    k.chmod(0o755)
    monkeypatch.setenv("PATH", f"{bin_}:{os.environ['PATH']}")
    return {
        "FYP_REPO_ROOT": str(root),
        "HOME": str(home),
        "TMPDIR": str(tmp),
        "FYP_TARGET": "incluster",
        "DEMO_TARGET": "incluster",
        "FYP_IMAGE_REV": "0123abc",
    }


def test_all_present_passes(tree: dict[str, str]) -> None:
    ok, rep = selfcheck.report(tree)
    assert ok, rep
    assert rep["files_missing"] == []
    assert rep["files_checked"] == len(REQUIRED_FILES)
    assert rep["kubectl"] == "v1.36.4"
    assert rep["wallet_contract"] == "0.6.0"
    assert rep["date_ns_digits"] is True
    assert rep["fyp_image_rev"] == "0123abc"
    assert rep["home_kube_config"] is False
    assert rep["kubeconfig_set"] is False


@pytest.mark.parametrize("rel", ["infra/scripts/experiment/demo-run.sh", "infra/scripts/experiment/lib/scenario.py"])
def test_a_missing_demo_a4_file_fails(tree: dict[str, str], rel: str) -> None:
    (Path(tree["FYP_REPO_ROOT"]) / rel).unlink()
    ok, rep = selfcheck.report(tree)
    assert not ok
    assert rep["files_missing"] == [rel]


def test_a_script_without_the_execute_bit_fails(tree: dict[str, str]) -> None:
    (Path(tree["FYP_REPO_ROOT"]) / "infra/scripts/netchaos.sh").chmod(0o644)
    ok, rep = selfcheck.report(tree)
    assert not ok
    assert rep["files_missing"] == ["infra/scripts/netchaos.sh"]


def test_a_kube_config_in_home_fails(tree: dict[str, str]) -> None:
    kube = Path(tree["HOME"]) / ".kube"
    kube.mkdir()
    (kube / "config").write_text("apiVersion: v1\n")
    ok, rep = selfcheck.report(tree)
    assert not ok
    assert rep["home_kube_config"] is True


@pytest.mark.parametrize(
    ("key", "value"),
    [("KUBECONFIG", "/x/config"), ("FYP_TARGET", "kind"), ("DEMO_TARGET", "eks")],
)
def test_wrong_environment_fails(tree: dict[str, str], key: str, value: str) -> None:
    ok, _ = selfcheck.report({**tree, key: value})
    assert not ok


def test_read_only_home_fails(tree: dict[str, str]) -> None:
    Path(tree["HOME"]).chmod(0o555)
    try:
        ok, rep = selfcheck.report(tree)
    finally:
        Path(tree["HOME"]).chmod(0o755)
    assert not ok
    assert rep["home_writable"] is False


def test_no_kubectl_version_fails(tree: dict[str, str], tmp_path: Path) -> None:
    (tmp_path / "bin" / "kubectl").write_text("#!/usr/bin/env bash\nexit 1\n")
    ok, rep = selfcheck.report(tree)
    assert not ok
    assert rep["kubectl"] is None


def test_cli_prints_one_json_object_and_exit_code(tree: dict[str, str]) -> None:
    env = {**os.environ, **tree}
    env.pop("KUBECONFIG", None)
    code = "import sys; sys.argv=['demo-control','self-check']; from demo_control.main import main; main()"
    r = subprocess.run([sys.executable, "-c", code], env=env, capture_output=True, text=True, check=False)
    assert r.returncode == 0, r.stdout + r.stderr
    assert json.loads(r.stdout)["ok"] is True
    (Path(tree["FYP_REPO_ROOT"]) / "infra/scripts/db-reset.sh").unlink()
    r = subprocess.run([sys.executable, "-c", code], env=env, capture_output=True, text=True, check=False)
    assert r.returncode == 1
    assert json.loads(r.stdout)["files_missing"] == ["infra/scripts/db-reset.sh"]


def test_cli_unknown_argument_is_usage(tree: dict[str, str]) -> None:
    code = "import sys; sys.argv=['demo-control','serve']; from demo_control.main import main; main()"
    r = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, check=False)
    assert r.returncode == 2
    assert "usage: demo-control [self-check]" in r.stderr
