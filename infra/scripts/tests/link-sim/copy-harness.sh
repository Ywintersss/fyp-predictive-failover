#!/usr/bin/env bash
# Runs loadgen-run.sh's copy-out (fetch_run) on its own, for the slow-link
# rehearsal (brief P5-S3 Section 10 correction 35). fetch_run is a function
# inside loadgen-run.sh, so it is cut out of the script (from `fetch_run() {`
# to the closing `}`), the way tests/wallet-hook cuts wallet_install:
#   old  from the tag p5-s3-a-code (32 KiB chunks, 4 workers, 25 s, 5 tries)
#   new  from the working tree (correction 34.1)
# It copies experiment/loadgen-0:/runs/RUN_ID to DEST through whatever
# KUBECONFIG points at (the simulator's), under a wall-clock cap (CAP_S,
# default 900 s = 15 min), then compares every copied file's sha256 with
# SOURCE_DIR (the run folder that was copied into the pod).
#
# Prints the copy's own output, then one line:
#   HARNESS: code=<old|new> run=<id> rc=<n> wall_s=<s> result=<PASS|FAIL|CAPPED>
#            retries=<n> final_chunk=<bytes> checksum=<match|mismatch|n/a>
#
# Usage: copy-harness.sh old|new RUN_ID DEST SOURCE_DIR
set -uo pipefail

[[ $# -eq 4 && ( "$1" == old || "$1" == new ) ]] || { echo "usage: $0 old|new RUN_ID DEST SOURCE_DIR" >&2; exit 2; }
CODE="$1" RUN_ID="$2" DEST="$3" SRC="$4"
REPO_ROOT="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
CAP_S="${CAP_S:-900}"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

if [[ "${CODE}" == old ]]; then
  git -C "${REPO_ROOT}" show p5-s3-a-code:infra/scripts/loadgen-run.sh > "${WORK}/loadgen-run.sh" || exit 1
else
  cp "${REPO_ROOT}/infra/scripts/loadgen-run.sh" "${WORK}/loadgen-run.sh"
fi
sed -n '/^fetch_run() {/,/^}/p' "${WORK}/loadgen-run.sh" > "${WORK}/fetch_run.sh"
grep -q '^fetch_run() {' "${WORK}/fetch_run.sh" || { echo "no fetch_run in the ${CODE} loadgen-run.sh" >&2; exit 1; }
[[ ! -e "${DEST}" ]] || { echo "${DEST} exists" >&2; exit 2; }
mkdir -p "$(dirname "${DEST}")"

# CLOCK_MONOTONIC is system-wide on Linux, so two processes can share it
# (the WSL wall clock steps).
t0="$(python3 -I -c 'import time; print(time.monotonic())')"
# shellcheck disable=SC2016  # expanded by the inner bash
NS=experiment POD=loadgen-0 timeout --signal=TERM --kill-after=10 "${CAP_S}" \
  bash -c 'source "$1"; fetch_run "$2" "$3"' harness "${WORK}/fetch_run.sh" "${RUN_ID}" "${DEST}" 2>&1 | tee "${WORK}/out"
rc="${PIPESTATUS[0]}"
wall="$(python3 -I -c 'import sys, time; print(f"{time.monotonic() - float(sys.argv[1]):.1f}")' "${t0}")"
rm -rf "${DEST}.fetching"

result=FAIL; [[ "${rc}" -eq 0 ]] && result=PASS; [[ "${rc}" -eq 124 || "${rc}" -eq 137 ]] && result=CAPPED
if [[ "${CODE}" == old ]]; then
  retries="$(grep -c '^   retry ' "${WORK}/out")"; final=32768
else
  retries="$(grep -c '^   retry ' "${WORK}/out")"
  final="$(sed -n 's/.*final chunk size \([0-9]*\) bytes.*/\1/p' "${WORK}/out")"
  [[ -n "${final}" ]] || final="$(sed -n 's/.*chunk size [0-9]* -> \([0-9]*\) bytes.*/\1/p' "${WORK}/out" | tail -n 1)"
  [[ -n "${final}" ]] || final=32768
fi
checksum=n/a
if [[ "${result}" == PASS ]]; then
  checksum=match
  for f in "${SRC}"/*; do
    [[ "$(sha256sum < "${f}")" == "$(sha256sum < "${DEST}/$(basename "${f}")" 2>/dev/null)" ]] || checksum=mismatch
  done
  [[ "$(find "${DEST}" -type f | wc -l)" -eq "$(find "${SRC}" -type f | wc -l)" ]] || checksum=mismatch
fi
echo "HARNESS: code=${CODE} run=${RUN_ID} rc=${rc} wall_s=${wall} result=${result} retries=${retries} final_chunk=${final} checksum=${checksum}"
