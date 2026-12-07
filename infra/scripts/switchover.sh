#!/usr/bin/env bash
# One planned Patroni switchover, the step 1 and step 4 method made a script (D179, D184).
#
#   1. Reads Patroni's /cluster through the API server's pod proxy (any member answers).
#      leader    = the member with role "leader"
#      candidate = the first member (in /cluster order) with state "streaming",
#                  unless --candidate names one; it must be a streaming replica
#      runner    = the third member, neither leader nor candidate; patronictl runs there
#      It refuses unless there are exactly three members and one leader, or if no
#      streaming replica exists.
#   2. --dry-run prints leader, candidate and runner and exits 0.
#   3. Otherwise: kubectl exec <runner> -c patroni -- patronictl switchover
#      --leader <leader> --candidate <candidate> --force, then polls /cluster every
#      0.5 s until the candidate is "leader" AND the old leader is "streaming".
#      The limit is 60 s from the moment the command was issued.
#
# Elapsed times are on the monotonic clock (D178): CLOCK_MONOTONIC read through
# python3, never arithmetic on `date`. The wall time of each event is printed
# only so it can be lined up with other evidence.
#
# For loadgen-run.sh (D224) it also prints, one per line: exec_pod= and
# exec_node= (the runner and its node), host_wall_ns_issue= (the host's wall
# clock at the issue, a cross-check only), and cluster_wall_ns_before= and
# cluster_wall_ns_after= (the runner container's wall clock just before and
# just after patronictl). /cluster lines show lag, receive_lag and replay_lag,
# with "-" for a field Patroni leaves out.
#
# Exit: 0 switchover complete; 1 refused, patronictl failed, or the 60 s limit
# passed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`, so it never touches another context.
# FYP_TARGET=incluster: inside a pod, through its ServiceAccount (lib/target.sh;
# demo console plan Section 8); prints "Kubernetes context: in-cluster".
#
# Usage (from anywhere):
#   infra/scripts/switchover.sh [--dry-run] [--candidate patroni-N]
set -euo pipefail

CLUSTER="fyp"
NS="data"
MEMBERS="patroni-0 patroni-1 patroni-2"
LIMIT_S=60
POLL_S=0.5

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s [--dry-run] [--candidate patroni-N]\n' "$0" >&2; exit 2; }

DRY_RUN=0
WANT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)   DRY_RUN=1; shift ;;
    --candidate) [[ $# -ge 2 ]] || usage; WANT="$2"; shift 2 ;;
    *) usage ;;
  esac
done
if [[ -n "${WANT}" && ! " ${MEMBERS} " == *" ${WANT} "* ]]; then
  die "--candidate must be one of: ${MEMBERS}"
fi

for tool in kubectl jq python3; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done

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
wall()    { date -u +%FT%T.%3NZ; }   # labels only
secs()    { python3 -I -c 'import sys; print(f"{(int(sys.argv[2]) - int(sys.argv[1])) / 1e9:.3f}")' "$1" "$2"; }

# One line per member. lag, receive_lag and replay_lag as Patroni reports them;
# a field Patroni leaves out prints "-", never 0 (item 84.3).
# shellcheck disable=SC2016  # jq program, not shell
MEMBER_LINE='.members[] | "  \(.name)  role=\(.role)  state=\(.state)  timeline=\(.timeline // "-")  lag=\(.lag // "-")  receive_lag=\(.receive_lag // "-")  replay_lag=\(.replay_lag // "-")"'

# /cluster from the first member that answers.
cluster() {
  local pod
  for pod in ${MEMBERS}; do
    if kubectl get --raw "/api/v1/namespaces/${NS}/pods/${pod}:8008/proxy/cluster" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

cluster > "${WORK}/before.json" || die "no Patroni member answered /cluster"
echo "-- /cluster before ($(wall))"
jq -r "${MEMBER_LINE}" "${WORK}/before.json"

[[ "$(jq '.members | length' "${WORK}/before.json")" -eq 3 ]] || die "expected exactly three members"
[[ "$(jq '[.members[] | select(.role == "leader")] | length' "${WORK}/before.json")" -eq 1 ]] \
  || die "expected exactly one leader"
LEADER="$(jq -r '.members[] | select(.role == "leader") | .name' "${WORK}/before.json")"
STREAMING="$(jq -r '.members[] | select(.role != "leader" and .state == "streaming") | .name' "${WORK}/before.json")"
[[ -n "${STREAMING}" ]] || die "no streaming replica: refusing to switch over"
if [[ -n "${WANT}" ]]; then
  grep -qx "${WANT}" <<< "${STREAMING}" || die "${WANT} is not a streaming replica (leader is ${LEADER})"
  CANDIDATE="${WANT}"
else
  CANDIDATE="$(awk 'NR == 1' <<< "${STREAMING}")"
fi
RUNNER="$(jq -r --arg l "${LEADER}" --arg c "${CANDIDATE}" \
  '.members[] | select(.name != $l and .name != $c) | .name' "${WORK}/before.json")"
[[ -n "${RUNNER}" ]] || die "could not find a third member to run patronictl"

echo "leader ${LEADER}, candidate ${CANDIDATE}, runner ${RUNNER}"
EXEC_NODE="$(kubectl -n "${NS}" get pod "${RUNNER}" -o jsonpath='{.spec.nodeName}' 2>/dev/null)" || EXEC_NODE=""
echo "exec_pod=${RUNNER}"
echo "exec_node=${EXEC_NODE:--}"
# The issue time on the cluster's wall clock (D224): the shell in the Patroni
# container prints the container's wall clock in nanoseconds (GNU date
# +%s%N, coreutils 9.7 in the Patroni image, checked 21 Nov 2026) just before
# patronictl and just after it, then exits with patronictl's exit code.
# shellcheck disable=SC2016  # expanded by the shell in the container
PATRONI_SH='echo "cluster_wall_ns_before=$(date +%s%N)"
patronictl switchover --leader "$1" --candidate "$2" --force
rc=$?
echo "cluster_wall_ns_after=$(date +%s%N)"
exit "$rc"'
CMD=(kubectl -n "${NS}" exec "${RUNNER}" -c patroni -- sh -c "${PATRONI_SH}" sh "${LEADER}" "${CANDIDATE}")
echo "command: kubectl -n ${NS} exec ${RUNNER} -c patroni -- sh -c '<date; patronictl switchover --leader ${LEADER} --candidate ${CANDIDATE} --force; date>'"
if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "dry run: no switchover issued"
  exit 0
fi

# ---------------------------------------------------------------- switchover
t0="$(mono_ns)"; w0="$(wall)"; hw0="$(date +%s%N)"
echo "switchover issued at ${w0}"
# Host wall clock at the issue, in ns: the cross-check of D224 (host clock).
echo "host_wall_ns_issue=${hw0}"
set +e
"${CMD[@]}" > "${WORK}/patronictl.out" 2>&1
rc=$?
set -e
t1="$(mono_ns)"; w1="$(wall)"
grep -E '^cluster_wall_ns_(before|after)=[0-9]+$' "${WORK}/patronictl.out" || echo "cluster wall clock: not printed by the container"
grep -vE '^cluster_wall_ns_(before|after)=' "${WORK}/patronictl.out" | sed 's/^/  patronictl: /' || true
echo "patronictl returned at ${w1}, exit ${rc}, +$(secs "${t0}" "${t1}") s after issue (monotonic)"
[[ "${rc}" -eq 0 ]] || die "patronictl switchover failed (exit ${rc})"

# ---------------------------------------------------------------- completion
deadline=$(( t0 + LIMIT_S * 1000000000 ))
last=""
while :; do
  now="$(mono_ns)"
  if cluster > "${WORK}/now.json"; then
    state="$(jq -r --arg c "${CANDIDATE}" --arg l "${LEADER}" \
      '[(.members[] | select(.name == $c) | .role), (.members[] | select(.name == $l) | .state)] | join(" ")' \
      "${WORK}/now.json")"
  else
    state="(no member answered)"
  fi
  if [[ "${state}" != "${last}" ]]; then
    echo "  +$(secs "${t0}" "${now}") s  $(wall)  ${CANDIDATE} role / ${LEADER} state: ${state}"
    last="${state}"
  fi
  if [[ "${state}" == "leader streaming" ]]; then
    t2="${now}"; w2="$(wall)"
    break
  fi
  if (( now >= deadline )); then
    echo "-- /cluster at the limit"
    jq -r '.members[] | "  \(.name)  role=\(.role)  state=\(.state)"' "${WORK}/now.json" 2>/dev/null || true
    die "not complete ${LIMIT_S} s after issue: ${CANDIDATE} must be leader and ${LEADER} streaming"
  fi
  sleep "${POLL_S}"
done

echo "-- /cluster after (${w2})"
jq -r "${MEMBER_LINE}" "${WORK}/now.json"
echo "switchover complete: ${LEADER} -> ${CANDIDATE}"
echo "  issued              ${w0}"
echo "  patronictl returned ${w1}  +$(secs "${t0}" "${t1}") s"
echo "  complete            ${w2}  +$(secs "${t0}" "${t2}") s (candidate leader, old leader streaming)"
echo "  (monotonic elapsed on the host; wall times for alignment only; host timings are operational, not measurements)"
