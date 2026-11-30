#!/usr/bin/env bash
# Tests that prom-export.sh exports the control plane's own write_mean (brief
# P6 Section 10 correction 35.2; D305, corrections 32 and 34). No cluster, no
# Prometheus, no third-party import.
#
# Both expressions are read from the source, not retyped here:
#   - prom-export.sh: the Python between <<'PY' and the closing PY line,
#     parsed with ast; the queries.append(...) whose file is
#     signal-write_mean.json, fifth element, evaluated with that block's
#     WRITE_SEL;
#   - infra/control-plane/fyp_control_plane/signals.py, parsed with ast (not
#     imported: it needs the server extra); QUERIES["write_mean"]["value"],
#     evaluated with its WRITE_SEL.
# Compared as strings after collapsing whitespace.
#
# Cases:
#   same       the two expressions are equal
#   detects    a copy of prom-export's expression with [30s] changed to [60s]
#              compares unequal (the comparison is not vacuous)
#
# Exit: 0 every case passed; 1 any failed.
# Usage: infra/scripts/tests/prom-export/run.sh [-v]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
REPO="$(cd "${SCRIPTS}/../.." && pwd)"
VERBOSE=0
[[ "${1:-}" == "-v" ]] && VERBOSE=1

python3 -I - "${SCRIPTS}/prom-export.sh" "${REPO}/infra/control-plane/fyp_control_plane/signals.py" "${VERBOSE}" <<'PY'
import ast
import re
import sys

export_path, signals_path, verbose = sys.argv[1], sys.argv[2], sys.argv[3] == "1"


def const_str(tree, name):
    for node in ast.walk(tree):
        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == name for t in node.targets):
            if isinstance(node.value, ast.Constant) and isinstance(node.value.value, str):
                return node.value.value
    sys.exit(f"FAIL: no string constant {name}")


def render(node, sel):
    return eval(compile(ast.Expression(node), "<expr>", "eval"), {"__builtins__": {}}, {"WRITE_SEL": sel})


def collapse(s):
    return re.sub(r"\s+", " ", s).strip()


# prom-export.sh: the embedded Python.
src = open(export_path, encoding="utf-8").read()
m = re.search(r"<<'PY'\n(.*?)\nPY\n", src, re.S)
if not m:
    sys.exit("FAIL: could not cut the Python block out of prom-export.sh")
tree = ast.parse(m.group(1))
found = []
for node in ast.walk(tree):
    if (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr == "append"
            and node.args and isinstance(node.args[0], ast.Tuple) and len(node.args[0].elts) == 5):
        first = node.args[0].elts[0]
        if isinstance(first, ast.Constant) and first.value == "signal-write_mean.json":
            found.append(node.args[0].elts[4])
if len(found) != 1:
    sys.exit(f"FAIL: expected one signal-write_mean.json query in prom-export.sh, found {len(found)}")
exported = render(found[0], const_str(tree, "WRITE_SEL"))

# signals.py: QUERIES["write_mean"]["value"].
stree = ast.parse(open(signals_path, encoding="utf-8").read())
live = None
for node in ast.walk(stree):
    if isinstance(node, (ast.Assign, ast.AnnAssign)):
        target = node.targets[0] if isinstance(node, ast.Assign) else node.target
        if isinstance(target, ast.Name) and target.id == "QUERIES" and isinstance(node.value, ast.Dict):
            for k, v in zip(node.value.keys, node.value.values, strict=True):
                if isinstance(k, ast.Constant) and k.value == "write_mean" and isinstance(v, ast.Dict):
                    for k2, v2 in zip(v.keys, v.values, strict=True):
                        if isinstance(k2, ast.Constant) and k2.value == "value":
                            live = v2
if live is None:
    sys.exit('FAIL: no QUERIES["write_mean"]["value"] in signals.py')
live = render(live, const_str(stree, "WRITE_SEL"))

if verbose:
    print(f"prom-export.sh: {exported}\nsignals.py:     {live}")
fails = 0
for name, a, want in (("same", exported, True), ("detects", exported.replace("[30s]", "[60s]"), False)):
    ok = (collapse(a) == collapse(live)) == want and "wallet_request_seconds_sum" in a
    print(f"{name}: {'PASS' if ok else 'FAIL'}")
    fails += not ok
print("PROM-EXPORT WRITE_MEAN: ALL PASS" if not fails else f"PROM-EXPORT WRITE_MEAN: {fails} FAILED")
sys.exit(1 if fails else 0)
PY
