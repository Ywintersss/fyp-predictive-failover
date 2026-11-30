"""The three shared helpers of infra/scripts/lib, loaded by path, unchanged
(brief P7 2.1.3; context pass E.2 and decision 1(a)). They are not a package,
so they are never copied into this one and never edited from here.

- issue_time.py: Placer(manifest_path, acks_path).locate(wall_ns) puts a
  cluster wall-clock stamp on t_s ("near" first, "anchor" otherwise).
- fault_timing.py: compute(rows, manifest, issue, fault) is phase 5's crash
  envelope, MTTR and disruption window (D239, D254); read_kv(path) reads a
  KEY=value stamp file (last value wins).
- row_identity.py: digest(ids) is the D241 matcher's count and md5 of sorted
  ids. Its main() needs a live database exec and is never called here.

Bytecode writing is switched off while they load, as loadgen-run.sh does
(loadgen-run.sh:1309-1310), so nothing is written into infra/scripts/lib.
FYP_SCRIPTS_LIB overrides the directory (tests only).
"""

from __future__ import annotations

import importlib.util
import os
import sys
from functools import cache
from pathlib import Path
from types import ModuleType


def lib_dir() -> Path:
    env = os.environ.get("FYP_SCRIPTS_LIB")
    if env:
        return Path(env)
    # infra/analysis/fyp_analysis/libs.py -> infra/scripts/lib
    return Path(__file__).resolve().parents[2] / "scripts" / "lib"


@cache
def _load(name: str) -> ModuleType:
    path = lib_dir() / f"{name}.py"
    if not path.is_file():
        raise FileNotFoundError(f"{path}: the shared helper is missing")
    spec = importlib.util.spec_from_file_location(f"fyp_scripts_lib_{name}", path)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    old = sys.dont_write_bytecode
    sys.dont_write_bytecode = True
    try:
        spec.loader.exec_module(mod)
    finally:
        sys.dont_write_bytecode = old
    return mod


def issue_time() -> ModuleType:
    return _load("issue_time")


def fault_timing() -> ModuleType:
    return _load("fault_timing")


def row_identity() -> ModuleType:
    return _load("row_identity")
