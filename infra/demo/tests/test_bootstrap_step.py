"""Step 14 of bootstrap-local.sh and bootstrap-eks.sh (ruling P1, conflict note 3).

The `# >>> demo-control functions` block is cut out of both scripts (it must be
the same in each) and run with the fake kubectl and helm from
tests/script-fakes/ and a stub needs_install. Both paths: the placeholder
digest (the exact SKIPPED line, nothing installed) and a pinned digest
(namespace-chaos-mesh.yaml applied, helm install, rollout wait)."""

import re
import shutil
import subprocess
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[3]
FAKES = Path(__file__).resolve().parent / "script-fakes"
SCRIPTS = {"local": REPO / "infra/scripts/bootstrap-local.sh", "eks": REPO / "infra/scripts/bootstrap-eks.sh"}
VALUES = {"local": "values-local.yaml", "eks": "values-eks.yaml"}
SKIP_LINE = "SKIPPED: demo-control image digest is the placeholder; pin it first"
PINNED = "sha256:" + "ab12" * 16


def block(text: str) -> str:
    m = re.search(r"^# >>> demo-control functions.*?^# <<< demo-control functions\n", text, re.S | re.M)
    assert m, "demo-control functions block not found"
    return m.group(0)


def test_the_block_is_the_same_in_both_scripts() -> None:
    assert block(SCRIPTS["local"].read_text()) == block(SCRIPTS["eks"].read_text())


def test_no_placeholder_block_is_left() -> None:
    for s in SCRIPTS.values():
        assert "PLACEHOLDER for package A5" not in s.read_text()


@pytest.mark.parametrize(
    ("which", "call"),
    [
        ("local", 'demo_control_step demo_control_kubectl_apply "${MANIFESTS}" '
                  '"${REPO_ROOT}/infra/charts/demo-control" \\\n'
                  '  "${REPO_ROOT}/infra/charts/demo-control/values-local.yaml" 300s --timeout 5m\n'),
        ("eks", 'demo_control_step eks_apply "${MANIFESTS}" "${CHARTS}/demo-control" '
                '"${CHARTS}/demo-control/values-eks.yaml" 600s \\\n  --timeout 10m --disable-openapi-validation\n'),
    ],
)
def test_step_14_calls_the_block_after_the_load_generator(which: str, call: str) -> None:
    text = SCRIPTS[which].read_text()
    assert text.count(call) == 1
    pos = text.index(call)
    step = "# " + "-" * 64 + " "
    heads = [text.index(step + h) for h in ("12. loadgen", "13. control plane", "14. demo-control")]
    assert heads == sorted(heads)
    assert text.index(step + "14. demo-control") < pos < text.index(step + "15.")


@pytest.mark.parametrize("which", ["local", "eks"])
def test_closing_summary_repeats_the_skip(which: str) -> None:
    text = SCRIPTS[which].read_text()
    line = '[[ -z "${DEMO_CONTROL_SKIPPED}" ]] || printf \'\\n%s\\n\' "${DEMO_CONTROL_SKIPPED}"\n'
    assert text.count(line) == 1
    assert text.index(line) > text.rindex("\nEOF\n")  # after the closing heredoc


def run_step(tmp: Path, which: str, digest: str, installed: bool = False, rollout_fail: bool = False):
    fake = tmp / "fake"
    fake.mkdir()
    (fake / "calls.log").touch()
    if rollout_fail:
        (fake / "rollout.fail").touch()
    chart = tmp / "chart"
    shutil.copytree(REPO / "infra/charts/demo-control", chart)
    values = chart / VALUES[which]
    text = values.read_text()
    values.write_text(re.sub(r"digest: sha256:[0-9a-f]{64}", f"digest: {digest}", text))
    apply_fn = "demo_control_kubectl_apply" if which == "local" else "fake_eks_apply"
    extra = "--timeout 5m" if which == "local" else "--timeout 10m --disable-openapi-validation"
    harness = f"""set -euo pipefail
needs_install() {{ echo "needs_install $*" >> "$FAKE_DIR/calls.log"; {"return 1" if installed else "return 0"}; }}
fake_eks_apply() {{ echo "eks_apply $*" >> "$FAKE_DIR/calls.log"; }}
{block(SCRIPTS[which].read_text())}
demo_control_step {apply_fn} {REPO}/infra/manifests {chart} {values} 300s {extra}
echo "summary:${{DEMO_CONTROL_SKIPPED}}"
"""
    r = subprocess.run(
        ["bash", "-c", harness], env={"PATH": f"{FAKES}:/usr/bin:/bin", "FAKE_DIR": str(fake), "HOME": str(tmp)},
        capture_output=True, text=True, check=False,
    )
    return r, (fake / "calls.log").read_text(), values


@pytest.mark.parametrize("which", ["local", "eks"])
def test_placeholder_skips_and_installs_nothing(tmp_path: Path, which: str) -> None:
    r, calls, _ = run_step(tmp_path, which, "sha256:" + "0" * 64)
    assert r.returncode == 0, r.stderr
    assert r.stdout.splitlines() == [SKIP_LINE, f"summary:{SKIP_LINE}"]
    assert calls == ""


@pytest.mark.parametrize("which", ["local", "eks"])
def test_pinned_installs_and_waits(tmp_path: Path, which: str) -> None:
    r, calls, values = run_step(tmp_path, which, PINNED)
    assert r.returncode == 0, r.stderr
    assert SKIP_LINE not in r.stdout
    assert r.stdout.splitlines()[-1] == "summary:"
    lines = calls.splitlines()
    ns_manifest = f"{REPO}/infra/manifests/namespace-chaos-mesh.yaml"
    if which == "local":
        assert lines[0] == f"kubectl none apply -f {ns_manifest}"
        helm = f"helm install demo-control {tmp_path}/chart -n experiment -f {values} --timeout 5m"
    else:
        assert lines[0] == f"eks_apply {ns_manifest}"
        helm = (
            f"helm install demo-control {tmp_path}/chart -n experiment -f {values}"
            " --timeout 10m --disable-openapi-validation"
        )
    assert lines[1:] == [
        "needs_install demo-control experiment",
        helm,
        "kubectl none -n experiment rollout status deployment/demo-control --timeout=300s",
    ]
    assert Path(ns_manifest).is_file()


def test_pinned_and_already_installed_only_waits(tmp_path: Path) -> None:
    r, calls, _ = run_step(tmp_path, "local", PINNED, installed=True)
    assert r.returncode == 0, r.stderr
    assert "helm " not in calls
    assert "rollout status deployment/demo-control" in calls


def test_a_failed_rollout_fails_the_step(tmp_path: Path) -> None:
    r, _, _ = run_step(tmp_path, "eks", PINNED, rollout_fail=True)
    assert r.returncode != 0
    assert "summary:" not in r.stdout
