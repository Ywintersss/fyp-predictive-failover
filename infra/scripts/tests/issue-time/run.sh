#!/usr/bin/env bash
# Reruns the issue-time conversion (D224; brief P5-S2 Section 8 correction 12)
# on finished switchover runs. No cluster. Since P5-S3 (Section 10 correction
# 1) the conversion lives in infra/scripts/lib/issue_time.py, which
# loadgen-run.sh calls for switchover and crash runs; this test runs that
# file as committed.
#
# Case 1, by value: the kind rehearsal of 21 Nov 2026 (run
# r-20261121T162641Z-daec). Its ground truth, from the host's clockwatch on
# the same kernel clocks, is 120.497 s; the start-anchor conversion gave
# 120.993 s (p5-s2-a.md section 4). Its saved issue-time.txt predates
# correction 12, so only the value is compared.
# Case 2, byte for byte: the EKS switchover of 21 Nov 2026 (run
# r-20261121T181040Z-0e96, D133 test 2): the whole output must equal the
# saved ${EV}.issue-time.txt (issue_t_s 129.266 s, return_t_s 132.005 s,
# host_issue_t_s 126.075 s).
#
# The evidence is git-ignored, so this test runs only on a machine that has it.
#
# Case 3: the jsonl mode (brief P6 4.6 item 3) on a synthetic run folder with
# known answers, a +250 ms wall clock step included (jsonl_case.py).
#
# Exit: 0 every case passes; 1 not; 2 usage or missing files.
# Usage: infra/scripts/tests/issue-time/run.sh [EV_PREFIX RUN_DIR EXPECTED_S [TOL_MS]]
#        (the arguments replace case 1; case 2 always runs)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "${HERE}/../../../.." && pwd)"
LIB="${REPO}/infra/scripts/lib/issue_time.py"
EV="${1:-${REPO}/docs/evidence/20261121-162628-p5s2kind-loadgen-switchover}"
RUN="${2:-${REPO}/docs/evidence/runs/r-20261121T162641Z-daec}"
WANT="${3:-120.497}"
TOL_MS="${4:-1}"
EV2="${REPO}/docs/evidence/20261121-180807-p5s2-loadgen-switchover"
RUN2="${REPO}/docs/evidence/runs/r-20261121T181040Z-0e96"
for f in "${EV}.switchover.txt" "${RUN}/manifest.json" "${RUN}/acks.jsonl" \
         "${EV2}.switchover.txt" "${EV2}.issue-time.txt" "${RUN2}/manifest.json" "${RUN2}/acks.jsonl" "${LIB}"; do
  [[ -f "${f}" ]] || { echo "missing ${f#"${REPO}/"} (git-ignored evidence)" >&2; exit 2; }
done

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
rc=0

echo "== case 1: ${RUN##*/}, issue_t_s against ${WANT} s"
python3 -I "${LIB}" switchover "${EV}.switchover.txt" "${RUN}/manifest.json" "${RUN}/acks.jsonl" | tee "${TMP}/out.txt"
got="$(sed -n 's/^issue_t_s = \([0-9.]*\) s.*/\1/p' "${TMP}/out.txt")"
if [[ -z "${got}" ]]; then
  echo "FAIL: no issue_t_s line"; rc=1
else
  python3 -I -c 'import sys
got, want, tol = float(sys.argv[1]), float(sys.argv[2]), float(sys.argv[3])
d = (got - want) * 1000
verdict = "PASS" if abs(d) <= tol else "FAIL"
print(f"issue_t_s {got:.3f} s, expected {want:.3f} s, difference {d:+.3f} ms (tolerance {tol} ms): {verdict}")
sys.exit(0 if abs(d) <= tol else 1)' "${got}" "${WANT}" "${TOL_MS}" || rc=1
fi

echo
echo "== case 2: ${RUN2##*/}, the whole output against ${EV2##*/}.issue-time.txt"
python3 -I "${LIB}" switchover "${EV2}.switchover.txt" "${RUN2}/manifest.json" "${RUN2}/acks.jsonl" --json "${TMP}/v.json" > "${TMP}/out2.txt"
if cmp -s "${TMP}/out2.txt" "${EV2}.issue-time.txt"; then
  grep -E '^(issue_t_s|return_t_s|host_issue_t_s) =|^cluster minus host' "${TMP}/out2.txt" | cut -c1-60
  echo "identical to the saved file ($(wc -l < "${TMP}/out2.txt") lines): PASS"
else
  diff "${TMP}/out2.txt" "${EV2}.issue-time.txt" || true
  echo "differs from the saved file: FAIL"; rc=1
fi
python3 -I -c 'import json, sys
v = json.load(open(sys.argv[1]))
ok = round(v["issue_t_s"], 3) == 129.266 and round(v["return_t_s"], 3) == 132.005
i, r = v["issue_t_s"], v["return_t_s"]
print(f"--json: issue_t_s {i:.6f}, return_t_s {r:.6f}: " + ("PASS" if ok else "FAIL"))
sys.exit(0 if ok else 1)' "${TMP}/v.json" || rc=1

echo
echo "== case 3: the jsonl mode on a synthetic run (brief P6 4.6 item 3)"
mkdir -p "${TMP}/jsonl"
python3 -I "$(dirname "${LIB}")/../tests/issue-time/jsonl_case.py" "$(dirname "${LIB}")" "${TMP}/jsonl" || rc=1

echo
if [[ "${rc}" -eq 0 ]]; then echo "ISSUE-TIME TESTS: ALL PASS"; else echo "ISSUE-TIME TESTS: FAIL"; fi
exit "${rc}"
