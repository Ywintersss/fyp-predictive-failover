#!/usr/bin/env bash
# Tests cp_status_check in bootstrap-eks.sh (step 12; P6 readiness 7.4, brief
# P6 Section 10 correction 24.2) with a stub cp-ctl.sh and a fake sleep. No
# cluster and no AWS call. The block between the ">>> cp-status functions"
# and "<<< cp-status functions" markers is cut out of bootstrap-eks.sh and
# sourced after lib/aws-lab.sh's step and die, so the code under test is the
# script's own.
#
# The stub answers `status` from a list of outcomes, one per call: fail (exit
# 1, a timeout message), log or act (exit 0, that mode's JSON).
#
# Cases (outcomes, then what must happen):
#   first-log      log         exit 0, try 1 succeeded, 1 call, no sleep
#   fail-then-log  fail log    exit 0, try 2 succeeded, 2 calls, one sleep 10
#   fail-twice     fail fail   exit 1, "failed on both tries", 2 calls, one sleep 10
#   act            act         exit 1, "not in mode log", 1 call, no sleep
#   fail-then-act  fail act    exit 1, "not in mode log", 2 calls, one sleep 10
#
# Exit: 0 every case passed; 1 any failed.
# Usage: infra/scripts/tests/cp-status/run.sh [-v]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
VERBOSE=0
[[ "${1:-}" == "-v" ]] && VERBOSE=1

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

# The function under test, cut from the script itself.
sed -n '/^# >>> cp-status functions/,/^# <<< cp-status functions/p' \
  "${SCRIPTS}/bootstrap-eks.sh" > "${TMP}/functions.sh"
[[ "$(grep -c '^cp_status_check()' "${TMP}/functions.sh")" -eq 1 ]] \
  || { echo "FAIL: could not cut cp_status_check out of bootstrap-eks.sh" >&2; exit 1; }
# step and die exactly as lib/aws-lab.sh defines them (sourcing the whole
# library would read the lab settings and need aws).
grep -E '^(step|die)\(\) ' "${SCRIPTS}/lib/aws-lab.sh" > "${TMP}/lib.sh"
[[ "$(wc -l < "${TMP}/lib.sh")" -eq 2 ]] \
  || { echo "FAIL: could not cut step and die out of lib/aws-lab.sh" >&2; exit 1; }

# Stub cp-ctl.sh: the Nth call gives the Nth word of ${CASE_DIR}/outcomes.
cat > "${TMP}/cp-ctl.sh" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == status ]] || { echo "stub: unexpected $*" >&2; exit 2; }
echo call >> "${CASE_DIR}/calls"
n="$(wc -l < "${CASE_DIR}/calls")"
read -r -a outcomes < "${CASE_DIR}/outcomes"
case "${outcomes[$((n - 1))]:-none}" in
  fail) echo "error: timed out waiting for the exec to start" >&2; exit 1 ;;
  log|act)
    printf '{"http_status": 200, "body": {"mode": "%s", "threshold": 1.0, "armed": false, "params": {"params_id": "eks-placeholder-1"}}}\n' \
      "${outcomes[$((n - 1))]}" ;;
  *) echo "stub: no outcome for call ${n}" >&2; exit 2 ;;
esac
EOF
chmod +x "${TMP}/cp-ctl.sh"

# Fake sleep: records its argument and returns at once.
mkdir -p "${TMP}/bin"
cat > "${TMP}/bin/sleep" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "${CASE_DIR}/sleeps"
EOF
chmod +x "${TMP}/bin/sleep"

failed=0
run_case() { # name outcomes want_exit want_calls want_sleeps want_text...
  local name="$1" outcomes="$2" want_exit="$3" want_calls="$4" want_sleeps="$5"
  shift 5
  local dir="${TMP}/${name}" rc calls sleeps verdict=PASS t
  mkdir -p "${dir}"
  echo "${outcomes}" > "${dir}/outcomes"
  set +e
  # shellcheck disable=SC2016  # $1 to $3 expand in the child bash, not here
  env CASE_DIR="${dir}" PATH="${TMP}/bin:${PATH}" \
    bash -c 'set -euo pipefail; source "$1"; source "$2"; cp_status_check "$3"' _ \
    "${TMP}/lib.sh" "${TMP}/functions.sh" "${TMP}/cp-ctl.sh" > "${dir}/out.txt" 2>&1
  rc=$?
  set -e
  calls=0; [[ -f "${dir}/calls" ]] && calls="$(wc -l < "${dir}/calls")"
  sleeps="$( [[ -f "${dir}/sleeps" ]] && paste -sd, "${dir}/sleeps" || echo none)"
  [[ "${rc}" -eq "${want_exit}" ]] || verdict=FAIL
  [[ "${calls}" -eq "${want_calls}" ]] || verdict=FAIL
  [[ "${sleeps}" == "${want_sleeps}" ]] || verdict=FAIL
  for t in "$@"; do
    grep -qF -- "${t}" "${dir}/out.txt" || verdict=FAIL
  done
  [[ "${verdict}" == PASS ]] || failed=1
  printf '%-14s %s  exit %s (want %s), calls %s (want %s), sleeps %s (want %s)\n' \
    "${name}" "${verdict}" "${rc}" "${want_exit}" "${calls}" "${want_calls}" "${sleeps}" "${want_sleeps}"
  if [[ "${VERBOSE}" -eq 1 || "${verdict}" == FAIL ]]; then
    sed 's/^/    | /' "${dir}/out.txt"
  fi
}

run_case first-log     "log"       0 1 none "try 1 of 2 succeeded" '"mode":"log"'
run_case fail-then-log "fail log"  0 2 10   "try 1 of 2 failed (exit 1)" "waiting 10 s" "try 2 of 2 succeeded" '"mode":"log"'
run_case fail-twice    "fail fail" 1 2 10   "try 1 of 2 failed" "try 2 of 2 failed (exit 1)" "ERROR: cp-ctl.sh status failed on both tries (last exit 1)"
run_case act           "act"       1 1 none "try 1 of 2 succeeded" "ERROR: the control plane is not in mode log after the install"
run_case fail-then-act "fail act"  1 2 10   "try 2 of 2 succeeded" "ERROR: the control plane is not in mode log after the install"

if [[ "${failed}" -eq 0 ]]; then echo "cp-status: all cases PASS"; else echo "cp-status: FAIL"; fi
exit "${failed}"
