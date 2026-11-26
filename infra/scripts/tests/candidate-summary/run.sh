#!/usr/bin/env bash
# Tests of candidate-summary.sh's fallback to the issuer's record (brief P5-S3
# Section 10 correction 53.4). No cluster: the script runs from a copy in a
# throwaway git repository with a fake kubectl (fake-bin/) and a fake
# freeze-kill.sh beside it that answers --result from records/<run_id>.txt.
#
# Evidence (EV_TAG t53), C3 applied at 2026-11-25T06:00:00Z:
#   run a  fault file with freeze_wall_ns_before (06:10:00Z)
#   run b  fault file with no freeze stamp; the issuer's record has one (06:38:45.051Z)
#   run c  fault file with no freeze stamp; the issuer's record is missing
# Cases:
#   explained   history changes 06:10:12Z and 06:39:05Z: both explained, the
#               first with "source: fault file", the second with "source:
#               issuer record"; run b's record printed; run c said and
#               ignored; SPURIOUS: 0, exit 0; --result called for b and c only
#   spurious    plus a change at 07:00:00Z: UNEXPLAINED, SPURIOUS: 1, exit 1
#
# Exit: 0 all pass; 1 a case failed.
# Usage: infra/scripts/tests/candidate-summary/run.sh [-v]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
VERBOSE=0; [[ "${1:-}" == -v ]] && VERBOSE=1
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

ns_of() { date -u -d "$1" +%s%N; }
fail=0
has() { if grep -qF -- "$1" "${OUT}"; then echo "PASS ${CASE}: \"$1\""; else echo "FAIL ${CASE}: \"$1\" not in the output"; fail=1; fi; }
check() { if [[ "$2" == "$3" ]]; then echo "PASS ${CASE}: $1 $2"; else echo "FAIL ${CASE}: $1 $2, want $3"; fail=1; fi; }

run_case() { # name history-json
  CASE="$1"
  local w="${TMP}/$1" r
  r="${w}/repo"
  mkdir -p "${r}/infra/scripts" "${r}/docs/evidence" "${w}/records"
  git -C "${r}" init -q
  cp "${SCRIPTS}/candidate-summary.sh" "${r}/infra/scripts/"
  cat > "${r}/infra/scripts/freeze-kill.sh" <<F
#!/usr/bin/env bash
echo "\$*" >> "${w}/fk-calls"
[[ "\$1" == --result ]] || exit 99
if [[ -f "${w}/records/\$2.txt" ]]; then cat "${w}/records/\$2.txt"; else echo "result=missing (/tmp/fyp-fk-\$2.out)"; exit 1; fi
F
  chmod +x "${r}/infra/scripts/freeze-kill.sh"
  local e="${r}/docs/evidence"
  # run a: the fault file has the stamp
  printf 'fault_leader=patroni-0\nfreeze_wall_ns_before=%s\nexit_code=0\n' "$(ns_of 2026-11-25T06:10:00Z)" > "${e}/20261125-060800-t53-loadgen-crash.fault.txt"
  echo '{"patroni_config": {"ttl": 20}}' > "${e}/20261125-060800-t53-loadgen-crash.meta.json"
  echo "4. run r-20261125T060800Z-aaaa started at 2026-11-25T06:08:00.000Z" > "${e}/20261125-060800-t53-loadgen-crash.txt"
  # run b: no stamp in the fault file; the record has it
  printf 'fault_leader=patroni-1\nfault_timeline=7\n' > "${e}/20261125-063645-t53-loadgen-crash.fault.txt"
  echo '{"patroni_config": {"ttl": 20}}' > "${e}/20261125-063645-t53-loadgen-crash.meta.json"
  echo "4. run r-20261125T063645Z-1b11 started at 2026-11-25T06:36:45.000Z" > "${e}/20261125-063645-t53-loadgen-crash.txt"
  printf 'issuer_pid=77\nlabel=r-20261125T063645Z-1b11\nfreeze_wall_ns_before=%s\nfreeze_confirmed_wall_ns=%s\nexit_code=0\n' \
    "$(ns_of 2026-11-25T06:38:45.051Z)" "$(ns_of 2026-11-25T06:38:45.060Z)" > "${w}/records/r-20261125T063645Z-1b11.txt"
  # run c: no stamp anywhere
  printf 'fault_leader=patroni-2\n' > "${e}/20261125-065000-t53-loadgen-crash.fault.txt"
  echo '{"patroni_config": {"ttl": 20}}' > "${e}/20261125-065000-t53-loadgen-crash.meta.json"
  echo "4. run r-20261125T065000Z-cccc started at 2026-11-25T06:50:00.000Z" > "${e}/20261125-065000-t53-loadgen-crash.txt"
  printf '%s\n' "$2" > "${w}/history.json"
  : > "${w}/kubectl-calls"; : > "${w}/fk-calls"; : > "${w}/kubeconfig"
  set +e
  ( cd "${r}" && env -u FYP_TARGET FAKE_DIR="${w}" KUBECONFIG="${w}/kubeconfig" EV_TAG=t53 EV_DIR_NAME=t53 \
      PATH="${HERE}/fake-bin:${PATH}" bash infra/scripts/candidate-summary.sh C3 2026-11-25T06:00:00Z ) > "${w}/out" 2>&1
  RC=$?
  set -e
  OUT="${w}/out"; W="${w}"
  [[ "${VERBOSE}" -eq 1 ]] && sed 's/^/  | /' "${OUT}"
  return 0
}

H='[{"TL": 7, "LSN": 100, "Reason": "no recovery target specified", "Timestamp": "2026-11-25T06:10:12.000000+00:00", "New Leader": "patroni-1"},
    {"TL": 8, "LSN": 200, "Reason": "no recovery target specified", "Timestamp": "2026-11-25T06:39:05.000000+00:00", "New Leader": "patroni-2"}'

run_case explained "${H}]"
check "exit" "${RC}" 0
has "SPURIOUS: 0"
has "2026-11-25T06:10:12.000000+00:00  timeline 7 -> 8  new leader patroni-1  explained: 12.000 s after the freeze of patroni-0"
has "20261125-060800-t53-loadgen-crash.fault.txt; source: fault file)"
has "explained: 19.949 s after the freeze of patroni-1"
has "20261125-063645-t53-loadgen-crash.fault.txt; source: issuer record)"
has "the issuer's record (freeze-kill.sh --result r-20261125T063645Z-1b11 patroni-1):"
has "  | freeze_wall_ns_before="
has "the issuer's record has none either (freeze-kill.sh --result r-20261125T065000Z-cccc patroni-2: result=missing"
has "crash runs with a freeze at or after 2026-11-25T06:00:00Z: 2"
check "--result calls" "$(grep -c '^--result ' "${W}/fk-calls" || true)" 2
check "--result for run a" "$(grep -c 'aaaa' "${W}/fk-calls" || true)" 0

run_case spurious "${H},
    {\"TL\": 9, \"LSN\": 300, \"Reason\": \"no recovery target specified\", \"Timestamp\": \"2026-11-25T07:00:00.000000+00:00\", \"New Leader\": \"patroni-0\"}]"
check "exit" "${RC}" 1
has "2026-11-25T07:00:00.000000+00:00  timeline 9 -> 10  new leader patroni-0  UNEXPLAINED"
has "SPURIOUS: 1 (2026-11-25T07:00:00.000000+00:00)"

if [[ "${fail}" -eq 0 ]]; then echo "CANDIDATE SUMMARY: ALL PASS"; else echo "CANDIDATE SUMMARY: FAIL"; fi
exit "${fail}"
