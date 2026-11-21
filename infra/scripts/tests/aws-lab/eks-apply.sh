#!/usr/bin/env bash
# Tests eks_apply (infra/scripts/lib/aws-lab.sh, brief P5-S2 4.1 item 3)
# against a fake kubectl and a fake sleep. No cluster and no AWS call: the
# library is only sourced, and kubectl is the fake on PATH. Each case runs
# with a private, empty TMPDIR, and passes only if that TMPDIR is empty
# afterwards (the temporary file was removed) and the caller's EXIT trap
# still ran.
#
# Cases:
#   success          kubectl succeeds on attempt 1
#   retry-success    fails twice, succeeds on attempt 3
#   three-failures   fails 3 times: eks_apply returns the last exit code
#   stdin            input from a pipe (-)
#   missing-file     input file does not exist: non-zero, set -e ends the caller
#   caller-die       eks_apply succeeds, then the caller dies
#   interrupt        SIGINT to the process group during the sleep 10
#                    (as Ctrl-C does), after attempt 1 failed
#
# Exit: 0 every case passed; 1 any failed.
# Usage: infra/scripts/tests/aws-lab/eks-apply.sh [-v]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$(cd "${HERE}/../.." && pwd)/lib/aws-lab.sh"
VERBOSE=0
[[ "${1:-}" == "-v" ]] && VERBOSE=1

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
printf 'apiVersion: v1\nkind: Namespace\nmetadata:\n  name: t\n' > "${TMP}/ns.yaml"

failed=0
# case name, kubectl exit codes (one per call, space separated), want exit,
# want kubectl calls, body run after sourcing the library
run_case() { # name rcs want_rc want_calls body [timeout_s]
  local name="$1" rcs="$2" want_rc="$3" want_calls="$4" body="$5" tmo="${6:-}"
  local work="${TMP}/${name}" rc calls files sleeps verdict=PASS
  mkdir -p "${work}/tmpdir"
  tr ' ' '\n' <<< "${rcs}" > "${work}/kubectl-rcs"
  local cmd=(env TMPDIR="${work}/tmpdir" FAKE_DIR="${work}" PATH="${HERE}/fake-kubectl:${PATH}"
             HOME="${work}" bash -c "set -euo pipefail
trap 'echo caller-exit-trap-ran' EXIT
source \"\$1\"
${body}" _ "${LIB}")
  set +e
  if [[ -n "${tmo}" ]]; then
    # timeout sends the signal to its whole process group, like Ctrl-C does.
    FAKE_SLEEP_S=30 timeout -s INT "${tmo}" "${cmd[@]}" > "${work}/out.txt" 2>&1
  else
    "${cmd[@]}" > "${work}/out.txt" 2>&1
  fi
  rc=$?
  set -e
  calls=0; [[ -f "${work}/kubectl-calls" ]] && calls="$(wc -l < "${work}/kubectl-calls")"
  files="$(find "${work}/tmpdir" -mindepth 1 | wc -l)"
  sleeps="$(paste -sd, "${work}/sleeps" 2>/dev/null || echo none)"
  [[ "${rc}" -eq "${want_rc}" ]] || verdict=FAIL
  [[ "${calls}" -eq "${want_calls}" ]] || verdict=FAIL
  [[ "${files}" -eq 0 ]] || verdict=FAIL
  grep -qx 'caller-exit-trap-ran' "${work}/out.txt" || verdict=FAIL
  if [[ -f "${work}/kubectl-calls" ]] && grep -vq -- '^apply --server-side --field-manager=fyp-eks --force-conflicts --validate=false -f ' "${work}/kubectl-calls"; then
    verdict=FAIL
  fi
  [[ "${verdict}" == PASS ]] || failed=1
  printf '%-16s %s  exit %s (want %s), kubectl calls %s (want %s), sleeps %s, files left in TMPDIR %s\n' \
    "${name}" "${verdict}" "${rc}" "${want_rc}" "${calls}" "${want_calls}" "${sleeps}" "${files}"
  if [[ "${VERBOSE}" -eq 1 || "${verdict}" == FAIL ]]; then
    sed 's/^/    | /' "${work}/out.txt"
  fi
}

N="${TMP}/ns.yaml"
run_case success        "0"     0   1 "eks_apply '${N}'"
run_case retry-success  "1 1 0" 0   3 "eks_apply '${N}'"
run_case three-failures "1 1 7" 7   3 "eks_apply '${N}'"
run_case stdin          "0"     0   1 "cat '${N}' | eks_apply -"
run_case missing-file   "0"     1   0 "eks_apply '${TMP}/absent.yaml'; echo not-reached"
run_case caller-die     "0"     1   1 "eks_apply '${N}'; die 'caller died after eks_apply'"
# 124: timeout's own exit code once it has sent the signal.
run_case interrupt      "1"     124 1 "eks_apply '${N}'" 2

if [[ "${failed}" -eq 0 ]]; then echo "all 7 cases passed"; else echo "FAILED"; fi
exit "${failed}"
