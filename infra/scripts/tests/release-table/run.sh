#!/usr/bin/env bash
# Tests of release_table_check (lib/helm-release.sh), bootstrap-eks.sh's step
# 17 release check (brief P5-S3 Section 10 correction 53.2, D248). No cluster:
# the library is sourced in a subshell with a fake kubectl, sleep and helm
# first on PATH.
#
# Cases:
#   deployed       wallet revisions 1 (superseded) and 2 (deployed), chaos-mesh 1
#                  deployed: exit 0, "RELEASES: all 2 deployed", one read
#   failed         the highest wallet revision is failed: exit 1
#   pending        a release in pending-install: exit 1
#   reset-twice    the read fails twice, then works: 3 reads, 2 sleeps of 10, exit 0
#   read-fails     the read fails 3 times: exit 2, "RELEASES: UNKNOWN"
#   empty          no release Secrets: exit 2
# Every case: helm is never called. And bootstrap-eks.sh has no `helm list`,
# calls release_table_check in step 17 and exits with its code.
#
# Exit: 0 all pass; 1 a case failed.
# Usage: infra/scripts/tests/release-table/run.sh [-v]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
VERBOSE=0; [[ "${1:-}" == -v ]] && VERBOSE=1
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

fail=0
check() { # what got want
  if [[ "$2" == "$3" ]]; then echo "PASS ${CASE}: $1 $2"
  else echo "FAIL ${CASE}: $1 $2, want $3"; fail=1; fi
}
has() { # fragment
  if grep -qF -- "$1" "${OUT}"; then echo "PASS ${CASE}: \"$1\""
  else echo "FAIL ${CASE}: \"$1\" not in the output"; fail=1; fi
}
run_case() { # name table-lines rcs
  CASE="$1"
  local w="${TMP}/$1"
  mkdir -p "${w}"
  printf '%s' "$2" > "${w}/table.txt"
  : > "${w}/calls"; : > "${w}/sleeps"; : > "${w}/helm-calls"
  set +e
  # shellcheck disable=SC2016  # expanded by the inner bash
  env FAKE_DIR="${w}" RCS="$3" PATH="${HERE}/fake-bin:${PATH}" \
    bash -c 'set -euo pipefail; source "$1/lib/helm-release.sh"; release_table_check' sh "${SCRIPTS}" > "${w}/out" 2>&1
  RC=$?
  set -e
  OUT="${w}/out"; W="${w}"
  [[ "${VERBOSE}" -eq 1 ]] && sed 's/^/  | /' "${OUT}"
  check "helm calls" "$(grep -c . "${W}/helm-calls" || true)" 0
}
reads()  { grep -c '^get secrets -A -l owner=helm' "${W}/calls" || true; }
sleeps() { grep -c '^10$' "${W}/sleeps" || true; }

row() { printf '%-12s %-36s helm.sh/release.v1   1     1h    %-12s %-15s %s\n' "$1" "sh.helm.release.v1.$2.v$4" "$2" "$3" "$4"; }
GOOD="$(row wallet wallet superseded 1)
$(row wallet wallet deployed 2)
$(row chaos-mesh chaos-mesh deployed 1)
"

run_case deployed "${GOOD}" ""
check "exit" "${RC}" 0
check "table reads" "$(reads)" 1
has "RELEASES: all 2 deployed"
has "wallet/wallet"
has "revision 2"

run_case failed "$(row wallet wallet deployed 1)
$(row wallet wallet failed 2)
$(row chaos-mesh chaos-mesh deployed 1)
" ""
check "exit" "${RC}" 1
has "RELEASES: 1 of 2 not deployed"

run_case pending "${GOOD}$(row experiment control-plane pending-install 1)
" ""
check "exit" "${RC}" 1
has "pending-install"

run_case reset-twice "${GOOD}" "1 1 0"
check "exit" "${RC}" 0
check "table reads" "$(reads)" 3
check "sleeps of 10 s" "$(sleeps)" 2
has "release table read 1/3 failed: Unable to connect to the server: net/http: TLS handshake timeout"

run_case read-fails "${GOOD}" "1 1 1"
check "exit" "${RC}" 2
check "table reads" "$(reads)" 3
check "sleeps of 10 s" "$(sleeps)" 2
has "RELEASES: UNKNOWN (the label table could not be read in 3 tries)"

run_case empty "" ""
check "exit" "${RC}" 2
has "RELEASES: UNKNOWN (no release Secrets in the table)"

CASE=bootstrap-eks
B="${SCRIPTS}/bootstrap-eks.sh"
check "helm list calls in bootstrap-eks.sh" "$(grep -v '^[[:space:]]*#' "${B}" | grep -c 'helm list' || true)" 0
check "release_table_check calls" "$(grep -c '^release_table_check || RELEASES_RC=\$?$' "${B}" || true)" 1
# shellcheck disable=SC2016  # the literal last line
check "last line" "$(tail -n 1 "${B}")" 'exit "${RELEASES_RC}"'

if [[ "${fail}" -eq 0 ]]; then echo "RELEASE TABLE: ALL PASS"; else echo "RELEASE TABLE: FAIL"; fi
exit "${fail}"
