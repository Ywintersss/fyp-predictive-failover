#!/usr/bin/env bash
# Tests of loadgen-run.sh's correction 53.3 pieces (brief P5-S3 Section 10),
# cut out of the script as committed (between `# >>> correction 53.3` and
# `# <<< correction 53.3`). No cluster: a fake freeze-kill.sh answers
# --result from a list of answers, one per call.
#
#   issuer_record (after a failed `freeze-kill.sh --run` exec):
#     started       the first read shows the record (issuer_pid=): started, 1 read
#     missing       result=missing: missing, 1 read
#     late          two reads fail (exec errors), the third shows the record:
#                   started, 3 reads, 2 sleeps of 10 s
#     unknown       every read fails: unknown, 3 reads, 2 sleeps
#     appended      every read is appended to the fault file with its header
#   db_counts_retry (step 6a):
#     once-ok       db_counts works: 1 call, no sleep, exit 0
#     retry-ok      fails, then works: 2 calls, one sleep of 10, exit 0
#     retry-fails   fails twice: 2 calls, exit 1
#   the call sites: the crash branch calls issuer_record when --run fails and
#   judges on ISSUER_STATE; 6a calls db_counts_retry.
#
# Exit: 0 all pass; 1 a case failed; 2 the block could not be cut out.
# Usage: infra/scripts/tests/issuer-record/run.sh
# shellcheck disable=SC2016,SC2034,SC2317  # literal patterns; variables and fakes used by the sourced block
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${HERE}/../../loadgen-run.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

sed -n '/^# >>> correction 53.3$/,/^# <<< correction 53.3$/p' "${SRC}" > "${TMP}/block.sh"
if ! grep -q '^issuer_record()' "${TMP}/block.sh" || ! grep -q '^db_counts_retry()' "${TMP}/block.sh"; then
  echo "could not cut the correction 53.3 block out of loadgen-run.sh" >&2; exit 2
fi

# The fake issuer: answer N of $ANSWERS (|-separated): rec, missing, or err.
mkdir -p "${TMP}/scripts"
cat > "${TMP}/scripts/freeze-kill.sh" <<'F'
#!/usr/bin/env bash
n=$(( $(cat "${CALLS}" 2>/dev/null || echo 0) + 1 )); echo "${n}" > "${CALLS}"
IFS='|' read -r -a a <<< "${ANSWERS}"
case "${a[$((n - 1))]:-err}" in
  rec)     printf 'issuer_started_wall_ns=1795705000000000000\nissuer_pid=4242\nlabel=%s\n' "$2" ;;
  missing) echo "result=missing (/tmp/fyp-fk-$2.out)"; exit 1 ;;
  *)       echo "error: unable to upgrade connection: TLS handshake timeout" >&2; exit 1 ;;
esac
F
chmod +x "${TMP}/scripts/freeze-kill.sh"

fail=0
check() { # what got want
  if [[ "$2" == "$3" ]]; then echo "PASS ${CASE}: $1 $2"
  else echo "FAIL ${CASE}: $1 $2, want $3"; fail=1; fi
}

record_case() { # name answers -> sets GOT_STATE, GOT_CALLS, GOT_SLEEPS
  CASE="$1"
  local w="${TMP}/$1"; mkdir -p "${w}/work"; : > "${w}/sleeps"
  GOT_STATE="$(
    SCRIPTS="${TMP}/scripts" WORK="${w}/work" EV="${w}/ev" RUN_ID="r-20261127T000000Z-ab12" FAULT_LEADER=patroni-2
    export CALLS="${w}/calls" ANSWERS="$2"
    wall() { echo "2026-11-27T00:00:00.000Z"; }
    sleep() { echo "$1" >> "${w}/sleeps"; }
    # shellcheck source=/dev/null
    source "${TMP}/block.sh"
    issuer_record > "${w}/out"
    echo "${ISSUER_STATE}"
  )"
  GOT_CALLS="$(cat "${w}/calls")"
  GOT_SLEEPS="$(grep -c '^10$' "${w}/sleeps" 2>/dev/null || true)"
  W="${w}"
}

record_case started "rec"
check "state" "${GOT_STATE}" started
check "reads" "${GOT_CALLS}" 1
check "sleeps" "${GOT_SLEEPS}" 0

record_case missing "missing"
check "state" "${GOT_STATE}" missing
check "reads" "${GOT_CALLS}" 1

record_case late "err|err|rec"
check "state" "${GOT_STATE}" started
check "reads" "${GOT_CALLS}" 3
check "sleeps of 10 s" "${GOT_SLEEPS}" 2
check "failed reads printed" "$(grep -c 'issuer record read [12]/3 failed' "${W}/out" || true)" 2

record_case unknown "err|err|err"
check "state" "${GOT_STATE}" unknown
check "reads" "${GOT_CALLS}" 3
check "sleeps of 10 s" "${GOT_SLEEPS}" 2

CASE=appended
check "record headers in the fault file" "$(grep -c '^# freeze-kill.sh --result r-20261127T000000Z-ab12 patroni-2 (record read [123]/3)' "${TMP}/unknown/ev.fault.txt" || true)" 3
check "record lines kept" "$(grep -c '^issuer_pid=4242$' "${TMP}/late/ev.fault.txt" || true)" 1

retry_case() { # name rcs-of-db_counts
  CASE="$1"
  local w="${TMP}/$1"; mkdir -p "${w}"; : > "${w}/sleeps"
  set +e
  (
    export RCS="$2"
    db_counts() { local n; n=$(( $(cat "${w}/dbcalls" 2>/dev/null || echo 0) + 1 )); echo "${n}" > "${w}/dbcalls"
      local a; read -r -a a <<< "${RCS}"; return "${a[$((n - 1))]:-1}"; }
    sleep() { echo "$1" >> "${w}/sleeps"; }
    # shellcheck source=/dev/null
    source "${TMP}/block.sh"
    db_counts_retry "${w}/db-after.txt" > "${w}/out"
  )
  RC=$?
  set -e
  GOT_CALLS="$(cat "${w}/dbcalls")"
  GOT_SLEEPS="$(grep -c '^10$' "${w}/sleeps" 2>/dev/null || true)"
}

retry_case once-ok "0"
check "exit" "${RC}" 0; check "db_counts calls" "${GOT_CALLS}" 1; check "sleeps" "${GOT_SLEEPS}" 0
retry_case retry-ok "1 0"
check "exit" "${RC}" 0; check "db_counts calls" "${GOT_CALLS}" 2; check "sleeps of 10 s" "${GOT_SLEEPS}" 1
retry_case retry-fails "1 1"
check "exit" "${RC}" 1; check "db_counts calls" "${GOT_CALLS}" 2

CASE=call-sites
check "issuer_record called in the crash branch" "$(grep -c '^      issuer_record$' "${SRC}" || true)" 1
check "judged on ISSUER_STATE" "$(grep -c 'case "${ISSUER_STATE}" in' "${SRC}" || true)" 1
check "old 'no fault issued' on exec failure gone" "$(grep -c 'freeze-kill.sh --run exit ${START_RC}: no fault issued' "${SRC}" || true)" 0
check "6a uses db_counts_retry" "$(grep -c '^if db_counts_retry "${EV}.db-after.txt"; then$' "${SRC}" || true)" 1

if [[ "${fail}" -eq 0 ]]; then echo "ISSUER RECORD: ALL PASS"; else echo "ISSUER RECORD: FAIL"; fi
exit "${fail}"
