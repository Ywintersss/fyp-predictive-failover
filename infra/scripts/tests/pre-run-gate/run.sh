#!/usr/bin/env bash
# Runs pre-run-gate.sh against a fake kubectl, one scenario per directory under
# scenarios/ (brief P4-S7 4.3.5). Each scenario holds the data for the gate's
# polls (cluster.N.json, stats.N.csv, or cluster.fail / stats.fail) and an
# `expect` file: exit=<code>, args=<gate arguments>, text=<a line fragment the
# output must contain>.
#
# Every scenario is copied to a temporary directory first, so the fake's poll
# counter and the output never land in the repository. No cluster is touched:
# KUBECONFIG is /dev/null and kubectl is the fake on PATH.
#
# Exit: 0 every scenario passed; 1 any failed.
#
# Usage (from anywhere):
#   infra/scripts/tests/pre-run-gate/run.sh [-v] [SCENARIO...]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$(cd "${HERE}/../.." && pwd)/pre-run-gate.sh"
VERBOSE=0
if [[ "${1:-}" == "-v" ]]; then VERBOSE=1; shift; fi

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

if [[ $# -gt 0 ]]; then
  names=("$@")
else
  mapfile -t names < <(find "${HERE}/scenarios" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -n)
fi

failed=0
for name in "${names[@]}"; do
  src="${HERE}/scenarios/${name}"
  [[ -f "${src}/expect" ]] || { echo "${name}: no expect file" >&2; failed=1; continue; }
  want="$(sed -n 's/^exit=//p' "${src}/expect")"
  args="$(sed -n 's/^args=//p' "${src}/expect")"
  text="$(sed -n 's/^text=//p' "${src}/expect")"
  work="${TMP}/${name}"
  cp -r "${src}" "${work}"
  set +e
  # shellcheck disable=SC2086  # args is a word list on purpose (for example "--timeout 4")
  FAKE_DIR="${work}" KUBECONFIG=/dev/null PATH="${HERE}/fake-kubectl:${PATH}" \
    "${GATE}" ${args} > "${work}/out.txt" 2>&1
  rc=$?
  set -e
  verdict=PASS
  [[ "${rc}" -eq "${want}" ]] || verdict=FAIL
  grep -qF -- "${text}" "${work}/out.txt" || verdict=FAIL
  [[ "${verdict}" == PASS ]] || failed=1
  printf '%-26s %s  exit %s (want %s), expects "%s"\n' "${name}" "${verdict}" "${rc}" "${want}" "${text}"
  if [[ "${VERBOSE}" -eq 1 || "${verdict}" == FAIL ]]; then sed 's/^/    | /' "${work}/out.txt"; fi
done

if [[ "${failed}" -eq 0 ]]; then echo "all ${#names[@]} scenarios passed"; else echo "FAILED"; fi
exit "${failed}"
