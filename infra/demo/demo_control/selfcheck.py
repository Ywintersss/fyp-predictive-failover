"""`demo-control self-check`: what the image must hold (plan 9.1; rulings P4, P5, P9, item 6).

Prints one JSON object and exits 0 only when every check passes. CI runs it on
both platforms and also requires wallet_contract == "0.4.0".

REQUIRED_FILES is the one list of repository files the image copies under
FYP_REPO_ROOT: A3's (demo-a3.md 4.1) and A4's (demo-a4.md Section 5). The
Dockerfile, Dockerfile.dockerignore and the workflow's input paths are checked
against it by tests/test_image_files.py.
"""

import importlib.metadata
import json
import os
import platform
import re
import shutil
import subprocess
from pathlib import Path
from typing import Any

# (path, must be executable)
REQUIRED_FILES: tuple[tuple[str, bool], ...] = (
    # A3: the six in-cluster capable scripts and what they read.
    ("infra/scripts/cp-ctl.sh", True),
    ("infra/scripts/netchaos.sh", True),
    ("infra/scripts/freeze-kill.sh", True),
    ("infra/scripts/switchover.sh", True),
    ("infra/scripts/pre-run-gate.sh", True),
    ("infra/scripts/db-reset.sh", True),
    ("infra/scripts/lib/target.sh", False),
    ("infra/scripts/lib/copy_out.py", False),
    # A4: demo-run.sh and what it reads.
    ("infra/scripts/experiment/demo-run.sh", True),
    ("infra/scripts/experiment/lib/scenario.py", False),
    ("infra/scripts/experiment/scenarios/slow-then-crash.yaml", False),
    ("infra/scripts/experiment/scenarios/slow-recovers.yaml", False),
    ("infra/charts/control-plane/values-eks.yaml", False),
    ("infra/charts/control-plane/values-local.yaml", False),
)
TOOLS = ("bash", "kubectl", "jq", "python3", "date", "timeout", "sed", "grep", "awk", "mktemp", "tee", "tar", "ls")


def _run(argv: list[str]) -> str:
    try:
        return subprocess.run(argv, capture_output=True, text=True, timeout=20, check=False).stdout.strip()
    except OSError:
        return ""


def report(env: dict[str, str] | None = None) -> tuple[bool, dict[str, Any]]:
    e = dict(os.environ if env is None else env)
    root = Path(e.get("FYP_REPO_ROOT", "/opt/fyp"))
    home = Path(e.get("HOME", "/nonexistent"))
    files = {}
    for rel, exe in REQUIRED_FILES:
        p = root / rel
        files[rel] = p.is_file() and (not exe or os.access(p, os.X_OK))
    missing = sorted(k for k, v in files.items() if not v)
    tools = {t: shutil.which(t) is not None for t in TOOLS}
    try:
        kubectl = json.loads(_run(["kubectl", "version", "--client", "-o", "json"]) or "{}")
        kubectl_v = kubectl.get("clientVersion", {}).get("gitVersion")
    except ValueError:
        kubectl_v = None
    date_ns = _run(["date", "+%N"])
    tmp = Path(e.get("TMPDIR", "/tmp"))
    rep: dict[str, Any] = {
        "python": platform.python_version(),
        "wallet_contract": importlib.metadata.version("wallet-contract"),
        "demo_control": importlib.metadata.version("fyp-demo-control"),
        "kubectl": kubectl_v,
        "jq": _run(["jq", "--version"]) or None,
        "date_ns_digits": bool(re.fullmatch(r"[0-9]{9}", date_ns)),
        "uid": os.getuid(),
        "fyp_target": e.get("FYP_TARGET"),
        "demo_target": e.get("DEMO_TARGET"),
        "fyp_repo_root": str(root),
        "fyp_image_rev": e.get("FYP_IMAGE_REV"),
        "kubeconfig_set": bool(e.get("KUBECONFIG")),
        "home_kube_config": (home / ".kube" / "config").exists(),
        "home_writable": os.access(home, os.W_OK),
        "tmp_writable": os.access(tmp, os.W_OK),
        "tools_missing": sorted(t for t, ok in tools.items() if not ok),
        "files_missing": missing,
        "files_checked": len(files),
    }
    ok = (
        not missing
        and not rep["tools_missing"]
        and rep["uid"] != 0
        and rep["fyp_target"] == "incluster"
        and rep["demo_target"] == "incluster"
        and not rep["kubeconfig_set"]
        and not rep["home_kube_config"]
        and rep["home_writable"]
        and rep["tmp_writable"]
        and rep["date_ns_digits"]
        and bool(kubectl_v)
    )
    rep["ok"] = ok
    return ok, rep


def main() -> int:
    ok, rep = report()
    print(json.dumps(rep, sort_keys=True))
    return 0 if ok else 1
