"""The image's repository subset is one list (selfcheck.REQUIRED_FILES), kept in
step with the Dockerfile's COPY lines, the Dockerfile's dockerignore allow-list,
and the workflow's push paths and change-filter INPUTS (conflict note 1, P4)."""

import os
import re
from pathlib import Path

import pytest
import yaml

from demo_control.selfcheck import REQUIRED_FILES, TOOLS

DEMO = Path(__file__).resolve().parents[1]
REPO = DEMO.parents[1]
DOCKERFILE = DEMO / "Dockerfile"
IGNORE = DEMO / "Dockerfile.dockerignore"
WORKFLOW = REPO / ".github/workflows/demo-control-image.yml"
WORKFLOW_REL = ".github/workflows/demo-control-image.yml"
REQUIRED = [p for p, _ in REQUIRED_FILES]
# The API's own files: copied too, but not part of the self-check list.
OWN = ["infra/demo/pyproject.toml", "infra/demo/uv.lock", "infra/demo/demo_control/"]
# A4's file reaches demo/a5 with the merge of main (ruling P10).
ARRIVES_WITH_MAIN = {"infra/scripts/experiment/demo-run.sh"}


def copy_sources() -> list[str]:
    """Source paths of the final stage's COPY lines (no --from), in order."""
    text = DOCKERFILE.read_text().replace("\\\n", " ")
    final = text.split("AS final", 1)[1] if "AS final" in text else text.rsplit("\nFROM ", 1)[1]
    out: list[str] = []
    for line in final.splitlines():
        words = line.split()
        if not words or words[0] != "COPY" or any(w.startswith("--from") for w in words):
            continue
        out.extend(w for w in words[1:-1] if not w.startswith("--"))
    return out


def test_required_list_has_no_duplicates() -> None:
    assert len(REQUIRED) == len(set(REQUIRED))


def test_dockerfile_final_stage_copies_exactly_the_list() -> None:
    assert copy_sources() == REQUIRED + OWN


def test_dockerfile_keeps_the_layout_under_opt_fyp() -> None:
    text = DOCKERFILE.read_text().replace("\\\n", " ")
    for line in text.splitlines():
        words = line.split()
        if words[:1] != ["COPY"] or any(w.startswith("--") for w in words):
            continue
        srcs, dest = words[1:-1], words[-1]
        if not dest.startswith("/opt/fyp/"):
            continue
        for s in srcs:
            want = "/opt/fyp/" + (s if s.endswith("/") else s.rsplit("/", 1)[0] + "/")
            assert dest == want, (s, dest)


def test_dockerignore_allows_exactly_the_list() -> None:
    allowed = [ln[1:] for ln in IGNORE.read_text().splitlines() if ln.startswith("!")]
    assert allowed == REQUIRED + [
        "infra/demo/pyproject.toml",
        "infra/demo/uv.lock",
        "infra/demo/.python-version",
        "infra/demo/github_known_hosts",
        "infra/demo/demo_control",
    ]
    lines = [ln for ln in IGNORE.read_text().splitlines() if ln and not ln.startswith("#")]
    assert lines[0] == "*"


def test_workflow_push_paths_and_inputs_match_the_list() -> None:
    wf = yaml.safe_load(WORKFLOW.read_text())
    on = wf[True] if True in wf else wf["on"]  # PyYAML reads the key `on` as True
    assert on["push"]["paths"] == ["infra/demo/**", *REQUIRED, WORKFLOW_REL]
    inputs = [ln for ln in wf["env"]["INPUTS"].splitlines() if ln.strip()]
    assert inputs == ["infra/demo", *REQUIRED, WORKFLOW_REL]


def test_workflow_self_check_conditions() -> None:
    text = WORKFLOW.read_text()
    for cond in (
        '.wallet_contract == "0.6.0"',
        '.kubectl == "v1.36.4"',
        ".uid == 10001",
        ".files_missing == []",
        ".fyp_image_rev == env.GITHUB_SHA",
        ".ok == true",
    ):
        assert cond in text, cond


def test_kubectl_pin_matches_the_self_check_condition() -> None:
    assert re.search(r"dl\.k8s\.io/release/v1\.36\.4/bin/linux/amd64/kubectl", DOCKERFILE.read_text())
    assert re.search(r"dl\.k8s\.io/release/v1\.36\.4/bin/linux/arm64/kubectl", DOCKERFILE.read_text())
    assert DOCKERFILE.read_text().count("ADD --checksum=sha256:") == 2


def test_tools_cover_demo_a4_section_5() -> None:
    for t in ("bash", "date", "timeout", "kubectl", "jq", "python3", "tar"):
        assert t in TOOLS


@pytest.mark.parametrize(("path", "executable"), REQUIRED_FILES)
def test_required_file_exists_in_the_repo(path: str, executable: bool) -> None:
    p = REPO / path
    if not p.exists() and path in ARRIVES_WITH_MAIN:
        pytest.skip(f"{path} arrives with the merge of main (ruling P10)")
    assert p.is_file(), path
    if executable:
        assert os.access(p, os.X_OK), f"{path} must be executable (the image keeps the mode)"
