#!/usr/bin/env bash
# Tests of two small pieces of loadgen-run.sh, cut out of the script as
# committed (brief P5-S3 Section 10 corrections 46 and 47.1). No cluster.
#
#   print_report (between `# >>> report print` and `# <<< report print`):
#     crash       the exit check 1 line reads "n/a, steady runs only", its
#                 criteria lines are left out, every other line is unchanged,
#                 and the report file itself is unchanged
#     steady      printed byte for byte, FAIL line and criteria included
#     switchover  printed byte for byte
#   COPY_WORKERS (the ENVIRONMENT line and the `if` after it):
#     FYP_TARGET=eks, unset    -> 6
#     FYP_TARGET unset         -> unset (fetch_run's own default, 4)
#     FYP_TARGET=eks, preset 3 -> 3
#
# Exit: 0 all pass; 1 a case failed; 2 a piece could not be cut out.
# Usage: infra/scripts/tests/report-print/run.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${HERE}/../../loadgen-run.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

sed -n '/^# >>> report print$/,/^# <<< report print$/p' "${SRC}" > "${TMP}/print.sh"
grep -q '^print_report()' "${TMP}/print.sh" || { echo "could not cut print_report out of loadgen-run.sh" >&2; exit 2; }
# shellcheck disable=SC2016  # ${ENVIRONMENT} is text to match, not to expand
sed -n '/^ENVIRONMENT=kind; /p; /^if \[\[ "\${ENVIRONMENT}" == eks \]\]; then export COPY_WORKERS=/p' "${SRC}" > "${TMP}/workers.sh"
[[ "$(wc -l < "${TMP}/workers.sh")" -eq 2 ]] || { echo "could not cut the COPY_WORKERS lines out of loadgen-run.sh" >&2; exit 2; }

# The tail of a report as loadgen's render() prints it (report.py), check 1 failing.
cat > "${TMP}/report.txt" <<'R'
run 20261125T010000Z-ab12  scenario switchover  end_reason completed
validation errors: 0
1. rows
   rows 15000, seq 0..14999, contiguous True
7. clocks (wall minus monotonic)
   start 1 ns, end 1 ns, change 0.0 ms
   largest jump between consecutive sends: 0.1 ms (seq [1, 2], at 0.0 s)
exit check 1 (rate and lag): FAIL
   ok   rows match manifest
   FAIL lag p99 under 50 ms
   FAIL zero unexpected exceptions
R
cp "${TMP}/report.txt" "${TMP}/report.orig"

fail=0
pass() { echo "PASS $1"; }
bad()  { echo "FAIL $1"; fail=1; }
check() { # name command...
  local name="$1"; shift
  if "$@"; then pass "${name}"; else bad "${name}"; fi
}

# shellcheck source=/dev/null
source "${TMP}/print.sh"

got="$(print_report crash "${TMP}/report.txt")"
want="$(head -n 7 "${TMP}/report.orig"; echo 'exit check 1 (rate and lag): n/a, steady runs only')"
if [[ "${got}" == "${want}" ]]; then
  pass "crash: n/a line, criteria left out, other lines unchanged"
else
  bad "crash"; diff <(echo "${want}") <(echo "${got}") || true
fi
if grep -q FAIL <<< "${got}"; then bad "crash: a FAIL is still printed"; else pass "crash: no FAIL printed"; fi
check "crash: report file unchanged" cmp -s "${TMP}/report.txt" "${TMP}/report.orig"

for mode in steady switchover; do
  if cmp -s <(print_report "${mode}" "${TMP}/report.txt") "${TMP}/report.orig"; then
    pass "${mode}: printed unchanged"
  else
    bad "${mode}: printed text differs"
  fi
done

workers() { # FYP_TARGET preset -> prints COPY_WORKERS or "unset"
  # shellcheck disable=SC2016  # $1 expands in the child bash
  env -u COPY_WORKERS -u FYP_TARGET ${1:+FYP_TARGET=$1} ${2:+COPY_WORKERS=$2} \
    bash -c 'source "$1"; echo "${COPY_WORKERS:-unset}"' _ "${TMP}/workers.sh"
}
check "eks: COPY_WORKERS 6 ($(workers eks ""))" test "$(workers eks "")" = 6
check "kind: COPY_WORKERS left to fetch_run, default 4 ($(workers "" ""))" test "$(workers "" "")" = unset
check "eks: a preset COPY_WORKERS wins ($(workers eks 3))" test "$(workers eks 3)" = 3
# Since P6 the copy-out lives in lib/copy_out.py (brief P6 4.6 item 1).
check "fetch_run default still 4" grep -q 'os.environ.get("COPY_WORKERS", "4")' "$(dirname "${SRC}")/lib/copy_out.py"

if [[ "${fail}" -eq 0 ]]; then echo "REPORT PRINT AND WORKERS: ALL PASS"; else echo "REPORT PRINT AND WORKERS: FAIL"; fi
exit "${fail}"
