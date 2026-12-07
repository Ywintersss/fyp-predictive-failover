#!/usr/bin/env bash
# Resets the wallet database to its fresh seed (D190, D205), from the
# suspended CronJob wallet/db-reset. The only way that CronJob ever runs.
#
#   1. Refuses, creating nothing, unless the Load Generator reports `idle`
#      (`loadgen status` in experiment/loadgen-0) and no db-reset Job is still
#      unfinished. A reset never overlaps a run (D118).
#   2. Creates Job db-reset-<UTC yyyymmddthhmmssz> with
#      `kubectl -n wallet create job --from=cronjob/db-reset`. The stamp is
#      lowercased (20261114t120000z): object names must be lowercase (RFC 1123).
#   3. Waits up to 150 s (monotonic clock, D178) for Complete or Failed.
#   4. Prints the reset.completed or reset.failed event from the Job's log.
#   5. Keeps the five newest db-reset-* Jobs and deletes older ones. The
#      CronJob's own history limits (5 and 5) may already have pruned them;
#      this is the fallback.
#
# Exit 0 only when the Job is Complete and its log has reset.completed;
# 1 otherwise, 2 when it refuses.
#
# Wiring this into loadgen-run.sh waits for step 7 (D205). Do not work around
# the idle check: a reset during a run wipes the rows the run is writing.
#
# Kubeconfig (D144 item 7): uses KUBECONFIG if set, otherwise a private
# kubeconfig for kind cluster `fyp`, so it never touches another context.
# FYP_TARGET=incluster: inside a pod, through its ServiceAccount (lib/target.sh;
# demo console plan Section 8); prints "Kubernetes context: in-cluster".
#
# Usage (from anywhere inside the repo):
#   infra/scripts/db-reset.sh
set -euo pipefail

CLUSTER="fyp"
WALLET_NS="wallet"
LOADGEN_NS="experiment"
LOADGEN_POD="loadgen-0"
CRONJOB="db-reset"
SELECTOR="app.kubernetes.io/name=db-reset"
WAIT_S=150
KEEP=5

die()    { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
refuse() { printf 'REFUSED: %s\nNothing was created.\n' "$*" >&2; exit 2; }

[[ $# -eq 0 ]] || die "usage: $0 (no arguments)"
for tool in kubectl jq python3; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done

# ---------------------------------------------------------------- kubeconfig
INCLUSTER=false
if [[ "${FYP_TARGET:-}" == incluster ]]; then
  # shellcheck source=SCRIPTDIR/lib/target.sh
  source "$(dirname "${BASH_SOURCE[0]}")/lib/target.sh"
  fyp_incluster_check || exit 1
  INCLUSTER=true
fi
WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ "${INCLUSTER}" == false && -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
if [[ "${INCLUSTER}" == true ]]; then
  echo "Kubernetes context: ${FYP_CONTEXT_LABEL}"
else
  echo "Kubernetes context: $(kubectl config current-context)"
fi

mono_ns() { python3 -I -c 'import time; print(time.monotonic_ns())'; }

# Prints the names of db-reset Jobs with no Complete or Failed condition.
unfinished_jobs() {
  kubectl -n "${WALLET_NS}" get jobs -l "${SELECTOR}" -o json \
    | jq -r '.items[]
        | select([.status.conditions[]? | select((.type == "Complete" or .type == "Failed") and .status == "True")] | length == 0)
        | .metadata.name'
}

# ---------------------------------------------------------------- 1. refusals
# The Load Generator must say idle. Any failure to ask counts as "not idle".
if ! status="$(kubectl -n "${LOADGEN_NS}" exec "${LOADGEN_POD}" -- loadgen status 2>"${WORK}/status.err")"; then
  refuse "could not read the Load Generator's state (${LOADGEN_NS}/${LOADGEN_POD}): $(cat "${WORK}/status.err") ${status}"
fi
state="$(jq -r '.state // empty' <<< "${status}" 2>/dev/null || true)"
[[ "${state}" == "idle" ]] || refuse "the Load Generator is not idle (state '${state:-unknown}'): ${status}"
echo "Load Generator: idle."

kubectl -n "${WALLET_NS}" get cronjob "${CRONJOB}" >/dev/null || die "CronJob ${WALLET_NS}/${CRONJOB} not found"
busy="$(unfinished_jobs)"
[[ -z "${busy}" ]] || refuse "a db-reset Job has not finished: ${busy//$'\n'/ }"

# ---------------------------------------------------------------- 2. create
JOB="db-reset-$(date -u +%Y%m%dt%H%M%Sz)"
kubectl -n "${WALLET_NS}" create job "${JOB}" --from="cronjob/${CRONJOB}"
owner="$(kubectl -n "${WALLET_NS}" get job "${JOB}" -o json \
  | jq -r '[.metadata.ownerReferences[]? | "\(.kind)/\(.name) controller=\(.controller // false)"] | join(", ")')"
echo "Job ${JOB} owner references: ${owner:-none}"

# ---------------------------------------------------------------- 3. wait
start_ns="$(mono_ns)"
deadline_ns=$(( start_ns + WAIT_S * 1000000000 ))
result=""
while :; do
  result="$(kubectl -n "${WALLET_NS}" get job "${JOB}" -o json \
    | jq -r '[.status.conditions[]? | select((.type == "Complete" or .type == "Failed") and .status == "True") | .type] | first // empty')"
  [[ -n "${result}" ]] && break
  now_ns="$(mono_ns)"
  (( now_ns < deadline_ns )) || break
  sleep 1
done
elapsed_ms=$(( ($(mono_ns) - start_ns) / 1000000 ))
echo "Job ${JOB}: ${result:-not finished after ${WAIT_S} s} (${elapsed_ms} ms, monotonic; a kind timing, not a measurement, D59)"

# ---------------------------------------------------------------- 4. event
logs="$(kubectl -n "${WALLET_NS}" logs "job/${JOB}" 2>&1 || true)"
event="$(jq -R -c 'fromjson? | select(.event_type == "reset.completed" or .event_type == "reset.failed")' <<< "${logs}" | tail -n 1)"
if [[ -n "${event}" ]]; then
  echo "${event}"
else
  echo "No reset.completed or reset.failed line in the Job's log. Last lines:"
  tail -n 5 <<< "${logs}"
fi

# ---------------------------------------------------------------- 5. prune
# Newest first by creation time; names other than db-reset-* are never touched.
mapfile -t old < <(kubectl -n "${WALLET_NS}" get jobs -l "${SELECTOR}" -o json \
  | jq -r '.items | sort_by(.metadata.creationTimestamp) | reverse | .[].metadata.name | select(startswith("db-reset-"))' \
  | tail -n +$(( KEEP + 1 )))
if (( ${#old[@]} > 0 )); then
  echo "Deleting ${#old[@]} older db-reset Job(s): ${old[*]}"
  kubectl -n "${WALLET_NS}" delete job "${old[@]}" --ignore-not-found
fi

if [[ "${result}" == "Complete" && "$(jq -r '.event_type // empty' <<< "${event}")" == "reset.completed" ]]; then
  echo "db-reset: PASS"
  exit 0
fi
echo "db-reset: FAIL"
exit 1
