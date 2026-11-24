#!/usr/bin/env bash
# One profile of the slow-link rehearsal (brief P5-S3 Section 10 correction
# 35.5), against a kind sandbox whose `kubectl proxy` already listens on
# 127.0.0.1:PROXY_PORT. Never against fyp or EKS.
#
#   1. starts linksim.py with the profile on 127.0.0.1:SIM_PORT (upstream the
#      proxy) and records its pid; a simulator from an earlier profile is
#      stopped first by its recorded pid (never by a pattern);
#   2. link-probe.sh through the simulator;
#   3. copy-harness.sh old, then new, for the steady folder and the crash
#      folder (old capped at CAP_S, default 900 s);
#   4. on profile slow, the new code again with COPY_WORKERS=4 and =6;
#   5. stops the simulator by its pid.
# Every output goes to OUT/<profile>/; the HARNESS lines are gathered in
# OUT/<profile>/summary.txt.
#
# Environment: SIM_KUBECONFIG (server http://127.0.0.1:SIM_PORT, no
# credentials), SIM_PORT, PROXY_PORT, KUBECACHEDIR, STEADY_ID, CRASH_ID,
# RUNS_SRC (the folder holding both run folders).
#
# Usage: rehearse.sh 21nov|slow|worst OUT
set -uo pipefail

[[ $# -eq 2 ]] || { echo "usage: $0 21nov|slow|worst OUT" >&2; exit 2; }
PROFILE="$1" OUT="$2/$1"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
: "${SIM_KUBECONFIG:?}" "${SIM_PORT:?}" "${PROXY_PORT:?}" "${STEADY_ID:?}" "${CRASH_ID:?}" "${RUNS_SRC:?}" "${KUBECACHEDIR:?}"
export KUBECACHEDIR
mkdir -p "${OUT}"
PIDFILE="$2/linksim.pid"

stop_sim() {
  if [[ -s "${PIDFILE}" ]]; then
    local pid; pid="$(cat "${PIDFILE}")"
    if kill -0 "${pid}" 2>/dev/null; then kill "${pid}"; wait "${pid}" 2>/dev/null || sleep 1; fi
    rm -f "${PIDFILE}"
  fi
}
stop_sim
python3 -I "${HERE}/linksim.py" --listen "${SIM_PORT}" --upstream "127.0.0.1:${PROXY_PORT}" \
  --profile "${PROFILE}" --log "${OUT}/linksim.log" &
echo $! > "${PIDFILE}"
sleep 1
kill -0 "$(cat "${PIDFILE}")" || { echo "linksim did not start" >&2; exit 1; }
echo "profile ${PROFILE}: linksim pid $(cat "${PIDFILE}") on ${SIM_PORT}"

export KUBECONFIG="${SIM_KUBECONFIG}"
EV_DIR_NAME="p5-s3/c2-link/${PROFILE}" "${SCRIPTS}/link-probe.sh" > "${OUT}/probe.txt" 2>&1
grep -E '^(LINK PROBE|COPY-OUT ESTIMATE|TOOLS|   stream)' "${OUT}/probe.txt"

: > "${OUT}/summary.txt"
copy() { # label code run-id [env...]
  local label="$1" code="$2" id="$3"; shift 3
  rm -rf "${OUT}/dest-${label}"
  env "$@" "${HERE}/copy-harness.sh" "${code}" "${id}" "${OUT}/dest-${label}" "${RUNS_SRC}/${id}" > "${OUT}/copy-${label}.txt" 2>&1
  printf '%s %s\n' "${label}" "$(grep '^HARNESS:' "${OUT}/copy-${label}.txt")" | tee -a "${OUT}/summary.txt"
  rm -rf "${OUT}/dest-${label}"
}
copy old-steady old "${STEADY_ID}" "CAP_S=${CAP_S:-900}"
copy old-crash  old "${CRASH_ID}"  "CAP_S=${CAP_S:-900}"
if [[ "${PROFILE}" == slow ]]; then
  copy new-steady-w4 new "${STEADY_ID}" COPY_WORKERS=4 CAP_S=3600
  copy new-crash-w4  new "${CRASH_ID}"  COPY_WORKERS=4 CAP_S=3600
  copy new-steady-w6 new "${STEADY_ID}" COPY_WORKERS=6 CAP_S=3600
  copy new-crash-w6  new "${CRASH_ID}"  COPY_WORKERS=6 CAP_S=3600
else
  copy new-steady new "${STEADY_ID}" CAP_S=3600
  copy new-crash  new "${CRASH_ID}"  CAP_S=3600
fi
stop_sim
echo "profile ${PROFILE}: done; linksim stopped"
