#!/usr/bin/env bash
# Reruns the issue-time block of loadgen-run.sh (section "6. issue time on
# t_s", brief P5-S2 Section 8 correction 12) on a finished switchover run and
# checks issue_t_s against an expected value. No cluster: the block is
# extracted from loadgen-run.sh as committed and run on the evidence files.
#
# Default case: the kind rehearsal of 21 Nov 2026 (run
# r-20261121T162641Z-daec). Its ground truth, from the host's clockwatch on
# the same kernel clocks, is 120.497 s; the start-anchor conversion gave
# 120.993 s (p5-s2-a.md section 4). The evidence is git-ignored, so this test
# runs only on a machine that has it.
#
# Exit: 0 within tolerance; 1 not; 2 usage or missing files.
# Usage: infra/scripts/tests/issue-time/run.sh [EV_PREFIX RUN_DIR EXPECTED_S [TOL_MS]]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "${HERE}/../../../.." && pwd)"
EV="${1:-${REPO}/docs/evidence/20261121-162628-p5s2kind-loadgen-switchover}"
RUN="${2:-${REPO}/docs/evidence/runs/r-20261121T162641Z-daec}"
WANT="${3:-120.497}"
TOL_MS="${4:-1}"
for f in "${EV}.switchover.txt" "${RUN}/manifest.json" "${RUN}/acks.jsonl"; do
  [[ -f "${f}" ]] || { echo "missing ${f#"${REPO}/"} (git-ignored evidence)" >&2; exit 2; }
done

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
# The python between the block's `<<'PY'` line and its closing `PY`.
awk '/issue-time.txt" <<.PY./ {f = 1; next} f && /^PY$/ {exit} f' \
  "${REPO}/infra/scripts/loadgen-run.sh" > "${TMP}/issue_time.py"
[[ -s "${TMP}/issue_time.py" ]] || { echo "could not extract the issue-time block from loadgen-run.sh" >&2; exit 2; }

python3 -I "${TMP}/issue_time.py" "${EV}.switchover.txt" "${RUN}/manifest.json" "${RUN}/acks.jsonl" | tee "${TMP}/out.txt"
got="$(sed -n 's/^issue_t_s = \([0-9.]*\) s.*/\1/p' "${TMP}/out.txt")"
[[ -n "${got}" ]] || { echo "FAIL: no issue_t_s line"; exit 1; }
python3 -I -c 'import sys
got, want, tol = float(sys.argv[1]), float(sys.argv[2]), float(sys.argv[3])
d = (got - want) * 1000
verdict = "PASS" if abs(d) <= tol else "FAIL"
print(f"issue_t_s {got:.3f} s, expected {want:.3f} s, difference {d:+.3f} ms (tolerance {tol} ms): {verdict}")
sys.exit(0 if abs(d) <= tol else 1)' "${got}" "${WANT}" "${TOL_MS}"
