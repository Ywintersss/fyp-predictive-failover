#!/usr/bin/env bash
# Operator script for the control plane (plan Section 3; brief P6 4.6 item 2).
#
#   cp-ctl.sh status
#   cp-ctl.sh config <log|act> <threshold>
#   cp-ctl.sh arm <run_id>
#   cp-ctl.sh disarm
#   cp-ctl.sh fetch <run_id> [dest]
#
# Each control call is one short `kubectl exec` into experiment/control-plane-0
# (container control-plane) running `fyp-cp ctl ...`, under `timeout 20`, and
# prints the JSON it gets: {"http_status": ..., "body": ...}. The control
# routes answer only 127.0.0.1 inside the pod, so the exec is the only way in.
#
# disarm runs under `timeout 45` instead (correction 14): on EKS one exec can
# take 4 to 14 s to start, and a disarm after an act waits in the pod for a
# pending confirm, up to about 16 s (Stop 1 decision 4). If that exec times
# out on the laptop, one status read follows: a pod that shows idle is
# reported as "disarm unconfirmed" (exit 0), anything else as a failed
# disarm (exit 1).
#
# fetch copies /data/evals/<run_id>.jsonl out with lib/copy_out.py (D247: the
# chunked copy-out, size and sha256 checked against the pod), then checks the
# line count, into docs/evidence/runs/<run_id>/control-plane.jsonl by default
# (dest: a file path). While status still reports that run armed it retries
# up to 3 times, 10 s apart, then refuses (correction 14). It also refuses
# when dest already exists with other content; an identical dest is left alone.
#
# Exit: 0 done (a 2xx from the control plane, or a disarm unconfirmed with the
# pod idle); 1 refused or failed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS run it only through eks-run.sh (FYP_TARGET=eks).
# FYP_TARGET=incluster: inside a pod, through its ServiceAccount (lib/target.sh;
# demo console plan Section 8). fetch then needs an explicit dest.
# FYP_REPO_ROOT, when set, is the repository root (git is then not needed).
set -euo pipefail

CLUSTER="fyp"
NS="experiment"
POD="control-plane-0"
CONTAINER="control-plane"
EVALS="/data/evals"
RUN_ID_RE='^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$'

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() {
  printf 'usage: %s status | config <log|act> <threshold> | arm <run_id> | disarm | fetch <run_id> [dest]\n' "$0" >&2
  exit 2
}
[[ $# -ge 1 ]] || usage
CMD="$1"; shift
case "${CMD}" in
  status|disarm) [[ $# -eq 0 ]] || usage ;;
  config) [[ $# -eq 2 ]] || usage ;;
  arm) [[ $# -eq 1 && "$1" =~ ${RUN_ID_RE} ]] || usage ;;
  fetch) [[ $# -ge 1 && $# -le 2 && "$1" =~ ${RUN_ID_RE} ]] || usage ;;
  *) usage ;;
esac

INCLUSTER=false
if [[ "${FYP_TARGET:-}" == incluster ]]; then
  # shellcheck source=SCRIPTDIR/lib/target.sh
  source "$(dirname "${BASH_SOURCE[0]}")/lib/target.sh"
  fyp_incluster_check || exit 1
  INCLUSTER=true
fi
TOOLS="kubectl python3 git jq"; [[ -z "${FYP_REPO_ROOT:-}" ]] || TOOLS="kubectl python3 jq"
for tool in ${TOOLS}; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
REPO_ROOT="${FYP_REPO_ROOT:-$(git rev-parse --show-toplevel)}"
SCRIPTS="${REPO_ROOT}/infra/scripts"
EKS=false; [[ "${FYP_TARGET:-}" == eks ]] && EKS=true

WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ "${INCLUSTER}" == false && -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [[ "${INCLUSTER}" == true ]]; then
  CONTEXT="${FYP_CONTEXT_LABEL}"; SERVER=""   # no context; the API server is a service IP
else
  CONTEXT="$(kubectl config current-context)" || CONTEXT=""
  SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
fi
if [[ "${INCLUSTER}" == true ]]; then
  :   # the *.eks.amazonaws.com check does not apply in a pod
elif [[ "${EKS}" == true ]]; then
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "FYP_TARGET=eks but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint"
else
  [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "context '${CONTEXT}' points at an EKS endpoint (${SERVER}): run this through eks-run.sh"
fi

CTL_TIMEOUT=20
DISARM_TIMEOUT=45
FETCH_RETRIES=3
FETCH_RETRY_GAP=10

ctl_t() { # seconds, fyp-cp ctl arguments...
  local secs="$1" rc=0; shift
  timeout "${secs}" kubectl -n "${NS}" exec "${POD}" -c "${CONTAINER}" -- fyp-cp ctl "$@" || rc=$?
  return "${rc}"
}
ctl() { ctl_t "${CTL_TIMEOUT}" "$@"; }

disarm() {
  local rc=0 st
  ctl_t "${DISARM_TIMEOUT}" disarm || rc=$?
  [[ "${rc}" -eq 124 ]] || return "${rc}"
  # Timed out here; the pod may still have finished the disarm.
  if st="$(ctl status 2>&1)" && [[ "$(jq -r '.body.armed' <<< "${st}" 2>/dev/null)" == false ]]; then
    echo "DISARM: unconfirmed: the exec timed out after ${DISARM_TIMEOUT} s; a status read then shows the pod idle" >&2
    printf '%s\n' "${st}"
    return 0
  fi
  printf 'ERROR: disarm failed: the exec timed out after %s s and the status read that followed does not show the pod idle: %s\n' \
    "${DISARM_TIMEOUT}" "${st:-none}" >&2
  return 1
}

case "${CMD}" in
  status) ctl status; exit $? ;;
  disarm) disarm; exit $? ;;
  config) ctl config "$1" "$2"; exit $? ;;
  arm) ctl arm "$1"; exit $? ;;
esac

# ---------------------------------------------------------------- fetch
RUN_ID="$1"
[[ "${INCLUSTER}" == false || $# -ge 2 ]] \
  || die "FYP_TARGET=incluster: fetch needs an explicit dest (no default under docs/evidence/runs/); nothing fetched"
DEST="${2:-${REPO_ROOT}/docs/evidence/runs/${RUN_ID}/control-plane.jsonl}"
still_armed() {
  ctl status > "${WORK}/status.json" || die "cp-ctl.sh status failed: $(cat "${WORK}/status.json")"
  [[ "$(jq -r '.body.run_id // ""' "${WORK}/status.json")" == "${RUN_ID}" ]]
}
tries=0
while still_armed; do
  [[ "${tries}" -lt "${FETCH_RETRIES}" ]] \
    || die "${RUN_ID} is still armed after ${FETCH_RETRIES} retries ${FETCH_RETRY_GAP} s apart: disarm it first (its file is still being written)"
  tries=$((tries + 1))
  echo "fetch: ${RUN_ID} still armed; retry ${tries} of ${FETCH_RETRIES} in ${FETCH_RETRY_GAP} s" >&2
  sleep "${FETCH_RETRY_GAP}"
done
echo "fetch ${NS}/${POD}:${EVALS}/${RUN_ID}.jsonl -> ${DEST#"${REPO_ROOT}"/}"
python3 -I "${SCRIPTS}/lib/copy_out.py" "${NS}" "${POD}" "${CONTAINER}" "${EVALS}" "${WORK}/copy" "${RUN_ID}.jsonl" \
  || die "copy-out failed; the file is still in the pod at ${EVALS}/${RUN_ID}.jsonl"
GOT="${WORK}/copy/${RUN_ID}.jsonl"
# shellcheck disable=SC2016  # $1 is expanded by the sh inside the pod
POD_LINES="$(timeout 20 kubectl -n "${NS}" exec "${POD}" -c "${CONTAINER}" -- sh -c 'wc -l < "$1"' sh "${EVALS}/${RUN_ID}.jsonl" 2>/dev/null | tr -d ' ')" || POD_LINES=""
LOCAL_LINES="$(wc -l < "${GOT}" | tr -d ' ')"
[[ -n "${POD_LINES}" && "${POD_LINES}" == "${LOCAL_LINES}" ]] \
  || die "line count: ${POD_LINES:-?} in the pod, ${LOCAL_LINES} in the copy"
SHA="$(sha256sum < "${GOT}" | cut -d' ' -f1)"
if [[ -e "${DEST}" ]]; then
  [[ "$(sha256sum < "${DEST}" | cut -d' ' -f1)" == "${SHA}" ]] \
    || die "${DEST#"${REPO_ROOT}"/} exists with other content; nothing written"
  echo "already there, identical: ${DEST#"${REPO_ROOT}"/}"
else
  mkdir -p "$(dirname "${DEST}")"
  cp "${GOT}" "${DEST}.part" && mv "${DEST}.part" "${DEST}"
fi
echo "FETCH: OK ${RUN_ID}.jsonl $(wc -c < "${DEST}" | tr -d ' ') bytes, ${LOCAL_LINES} lines, sha256 ${SHA:0:16}, size, sha256 and lines match the pod"
