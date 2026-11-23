#!/usr/bin/env bash
# Offline test of the describe-nodegroup line in eks-up.sh (brief P5-S3 4.1,
# OQ61). No AWS call: each fixture is a saved `aws eks describe-nodegroup`
# JSON (the field names of the step 2 read in docs/evidence/p5-s2/b-c6-up.txt).
#
# The query and the awk program are taken from eks-up.sh as committed. The
# query's JMESPath list is applied to the fixture in python and printed the
# way `--output text` prints a list of scalars (tab-separated, null as
# "None"), then piped through the awk program.
#
# Cases: both releaseVersion and amiType set; releaseVersion missing (must
# print releaseVersion=-, never an empty value); the text form of an older
# CLI that omits a trailing field entirely (amiType=-).
#
# Exit: 0 all cases pass; 1 a case failed; 2 the line could not be extracted.
# Usage: infra/scripts/tests/eks-up/run.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${HERE}/../../eks-up.sh"
QUERY_LINE="$(grep -n "describe-nodegroup" -A1 "${SRC}" | grep -- "--query" || true)"
FIELDS="$(sed -n "s/.*--query 'nodegroup\.\[\([A-Za-z,]*\)\]'.*/\1/p" <<< "${QUERY_LINE}")"
AWK_PROG="$(grep -E "awk '.*releaseVersion=%s amiType=%s" "${SRC}" | sed -n "s/^[^']*awk '\(.*\)'[[:space:]]*$/\1/p")"
[[ -n "${FIELDS}" && -n "${AWK_PROG}" ]] || { echo "could not extract the query or the awk program from eks-up.sh" >&2; exit 2; }
echo "query fields: ${FIELDS}"
echo "awk program:  ${AWK_PROG}"

as_text() { # fixture fields -> one line as `--output text` prints the list
  python3 -I -c 'import json, sys
ng = json.load(open(sys.argv[1], encoding="utf-8"))["nodegroup"]
vals = [ng.get(f) for f in sys.argv[2].split(",")]
print("\t".join("None" if v is None else str(v) for v in vals))' "$1" "$2"
}

fail=0
check() { # name input-line expected
  local got
  got="$(printf '%s\n' "$2" | awk "${AWK_PROG}")"
  if [[ "${got}" == "$3" ]]; then
    echo "PASS ${1}: ${got}"
  else
    echo "FAIL ${1}:"; echo "  got  ${got}"; echo "  want $3"; fail=1
  fi
  if grep -qE '=( |$)' <<< "${got}"; then echo "FAIL ${1}: an empty value"; fail=1; fi
}

check "both fields set" "$(as_text "${HERE}/nodegroup-full.json" "${FIELDS}")" \
  "nodegroup db-a createdAt=2026-11-21T16:58:02.123000+00:00 modifiedAt=2026-11-21T17:00:01.456000+00:00 status=ACTIVE releaseVersion=1.36.5-20261119 amiType=AL2023_ARM_64_STANDARD"
check "releaseVersion missing (None)" "$(as_text "${HERE}/nodegroup-no-release.json" "${FIELDS}")" \
  "nodegroup workload createdAt=2026-11-21T16:58:02.123000+00:00 modifiedAt=2026-11-21T17:00:01.456000+00:00 status=ACTIVE releaseVersion=- amiType=AL2023_ARM_64_STANDARD"
check "trailing field absent" "$(printf 'db-b\t2026-11-21T16:58:02Z\t2026-11-21T17:00:01Z\tACTIVE\t1.36.5-20261119')" \
  "nodegroup db-b createdAt=2026-11-21T16:58:02Z modifiedAt=2026-11-21T17:00:01Z status=ACTIVE releaseVersion=1.36.5-20261119 amiType=-"
if [[ "${fail}" -eq 0 ]]; then echo "EKS-UP NODEGROUP LINE: ALL PASS"; else echo "EKS-UP NODEGROUP LINE: FAIL"; fi
exit "${fail}"
