#!/usr/bin/env bash
# NetworkChaos delay faults on the Patroni leader, and the reads around them
# (brief P6 Section 10 correction 25; EKS session 4, D278).
#
#   netchaos.sh kernel-check <node>
#       Read-only (Q1). One exec into the chaos-daemon on <node>:
#       `grep sch_netem /proc/modules; cat /proc/sys/kernel/modprobe;
#       nsenter -t 1 -m -- modprobe -n -v sch_netem`. Prints all three with
#       their exit codes; never loads anything (-n is modprobe's dry run).
#   netchaos.sh apply <latency_ms> <duration_s>
#       Refuses unless 1 <= latency_ms <= 50, 30 <= duration_s <= 300 (whole
#       numbers) and no NetworkChaos exists in any namespace. The leader comes
#       from Patroni /cluster through the pod proxy, the way freeze-kill.sh's
#       leader() reads it (freeze-kill.sh:394-403): the first member that
#       answers, exactly one member with role leader. The manifest has check
#       11's shape (docs/evidence/p6/b-check11-20ms-networkchaos.yaml: action
#       delay, direction to, no target, the leader pod alone) with mode one
#       (check 11 had mode all; one pod is selected either way), named
#       <EV_TAG>-delay-<ms>ms-<utc>, written to
#       docs/evidence/<EV_DIR_NAME>/<name>.yaml, and created once with
#       `kubectl create` (an existing name fails, never modified). wall_ns and
#       monotonic ns are stamped before and after the call. If the call fails
#       or times out, the object is read back before anything else, and the
#       call is never made a second time. Then the object's creationTimestamp
#       and the injection time: the timestamp of the event with operation
#       Apply and type Succeeded in status.experiment.containerRecords[].events
#       (Chaos Mesh 2.8.8 CRD, chart chaos-mesh-2.8.8.tgz,
#       crds/chaos-mesh.org_networkchaos.yaml:467-494; the operation and type
#       values are the API's Apply/Recover and Succeeded/Failed). Read every
#       2 s for up to 30 s; every event is printed, with its message.
#       Output also to docs/evidence/<EV_DIR_NAME>/<name>-apply.txt.
#   netchaos.sh qdisc <pod>
#       Read-only. The read check 11 used (docs/evidence/p6/
#       b-check11-01-qdisc-before.txt, b-check11-20ms-fault.txt): one exec
#       into the chaos-daemon on data/<pod>'s node; the PID 1 of container
#       patroni (the process whose cgroup holds the container ID and whose
#       parent is containerd-shim, as freeze-kill.sh finds it), then
#       `nsenter -t <pid> -n tc qdisc show dev eth0`. Prints the pod line, the
#       pid1 line and the qdisc line, then netem=yes|no.
#   netchaos.sh delete <name>
#       Reads the object's target pod, deletes it (--wait=false), stamps both
#       clocks before and after, waits up to 60 s (every 2 s) until the object
#       is gone, then runs qdisc on its target. Exit 0 only if the object is
#       gone and the qdisc shows no netem. Output also to
#       docs/evidence/<EV_DIR_NAME>/<name>-delete.txt.
#   netchaos.sh check
#       Read-only. Lists every NetworkChaos in every namespace. Exit 0 only if
#       there are none.
#
# Every kubectl call is short and under `timeout 20`. Reads retry up to 3
# times, 10 s apart (item 97: exec setup on the link takes 4 to 14 s); the
# create and the delete are never retried.
#
# EV_TAG and EV_DIR_NAME come from eks-run.sh on EKS (lib/aws-lab.sh,
# FYP_EV_STEP); on kind the defaults are p6kind and p6.
#
# Exit: 0 done (see each mode); 1 refused or failed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS run it only through eks-run.sh (FYP_TARGET=eks).
# FYP_TARGET=incluster: inside a pod, through its ServiceAccount (lib/target.sh;
# demo console plan Section 8), with EKS's create flags. apply and delete then
# refuse unless EV_TAG and EV_DIR_NAME are both given (no p6kind default).
# FYP_REPO_ROOT, when set, is the repository root.
set -euo pipefail

CLUSTER="fyp"
NS="data"
CM_NS="chaos-mesh"
DAEMON_LABEL="app.kubernetes.io/component=chaos-daemon"
DAEMON_CONTAINER="chaos-daemon"
MEMBERS="patroni-0 patroni-1 patroni-2"
T=20
READ_TRIES=3
READ_GAP_S=10
POLL_S=2
INJECT_POLLS=15     # 30 s
GONE_POLLS=30       # 60 s
MIN_MS=1; MAX_MS=50
MIN_S=30; MAX_S=300
REPO_ROOT="${FYP_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
EV_GIVEN=false; [[ -n "${EV_TAG:-}" && -n "${EV_DIR_NAME:-}" ]] && EV_GIVEN=true
EV_TAG="${EV_TAG:-p6kind}"
EV_DIR="${REPO_ROOT}/docs/evidence/${EV_DIR_NAME:-p6}"

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() {
  cat >&2 <<EOF
usage: $0 kernel-check <node>
       $0 apply <latency_ms> <duration_s>
       $0 qdisc <pod>
       $0 delete <name>
       $0 check
EOF
  exit 2
}

# ---------------------------------------------------------------- arguments
MODE="${1:-}"; [[ $# -ge 1 ]] && shift
case "${MODE}" in
  kernel-check)
    [[ $# -eq 1 ]] || usage; NODE_ARG="$1"
    [[ "${NODE_ARG}" =~ ^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$ ]] || die "not a node name: '${NODE_ARG}'; nothing done" ;;
  apply)
    [[ $# -eq 2 ]] || usage; LAT_MS="$1"; DUR_S="$2"
    if ! [[ "${LAT_MS}" =~ ^[1-9][0-9]*$ ]] || (( LAT_MS < MIN_MS || LAT_MS > MAX_MS )); then
      die "latency ${LAT_MS} ms: must be a whole number from ${MIN_MS} to ${MAX_MS}; nothing applied"
    fi
    if ! [[ "${DUR_S}" =~ ^[1-9][0-9]*$ ]] || (( DUR_S < MIN_S || DUR_S > MAX_S )); then
      die "duration ${DUR_S} s: must be a whole number from ${MIN_S} to ${MAX_S}; nothing applied"
    fi ;;
  qdisc)
    [[ $# -eq 1 ]] || usage; POD_ARG="$1"
    [[ "${POD_ARG}" =~ ^patroni-[0-9]+$ ]] || die "the target must be a pod data/patroni-<n>, got '${POD_ARG}'; nothing done" ;;
  delete)
    [[ $# -eq 1 ]] || usage; NAME_ARG="$1"
    [[ "${NAME_ARG}" =~ ^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$ ]] || die "not a NetworkChaos name: '${NAME_ARG}'; nothing done" ;;
  check)
    [[ $# -eq 0 ]] || usage ;;
  *) usage ;;
esac
[[ "${EV_TAG}" =~ ^[a-z0-9]+$ ]] || die "EV_TAG must be lower-case letters and digits, got '${EV_TAG}'"

for tool in kubectl jq python3 timeout; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done

# ---------------------------------------------------------------- platform switch (D225)
EKS=false; [[ "${FYP_TARGET:-}" == eks ]] && EKS=true
TARGET_NAME=kind; [[ "${EKS}" == true ]] && TARGET_NAME=eks
INCLUSTER=false
if [[ "${FYP_TARGET:-}" == incluster ]]; then
  # shellcheck source=SCRIPTDIR/lib/target.sh
  source "$(dirname "${BASH_SOURCE[0]}")/lib/target.sh"
  fyp_incluster_check || exit 1
  INCLUSTER=true; TARGET_NAME=incluster
  if [[ "${MODE}" == apply || "${MODE}" == delete ]]; then
    [[ "${EV_GIVEN}" == true ]] \
      || die "FYP_TARGET=incluster: ${MODE} needs EV_TAG and EV_DIR_NAME (no default evidence folder); nothing done"
  fi
fi
WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ "${INCLUSTER}" == true ]]; then
  CONTEXT="${FYP_CONTEXT_LABEL}"; SERVER=""   # no context; the API server is a service IP
  VALIDATE=(--validate=false)                 # as on EKS
elif [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
if [[ "${INCLUSTER}" == false ]]; then
  CONTEXT="$(timeout "${T}" kubectl config current-context)" || CONTEXT=""
  SERVER="$(timeout "${T}" kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
fi
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [[ "${INCLUSTER}" == true ]]; then
  :   # the *.eks.amazonaws.com check does not apply in a pod
elif [[ "${EKS}" == true ]]; then
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "FYP_TARGET=eks but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint; nothing done"
  VALIDATE=(--validate=false)
else
  [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "context '${CONTEXT}' points at an EKS endpoint (${SERVER}): run this through eks-run.sh; nothing done"
  VALIDATE=()
fi

# ---------------------------------------------------------------- helpers
utc()    { date -u +%FT%T.%NZ; }
stamp()  { printf '%s %s\n' "$1" "$(python3 -I -c 'import time; print(f"wall_ns={time.time_ns()} mono_ns={time.monotonic_ns()}")')"; }

# A read: up to READ_TRIES tries, READ_GAP_S apart. Stdout into $1.
rread() { # out_file kubectl-args...
  local out="$1" i; shift
  for (( i = 1; i <= READ_TRIES; i++ )); do
    if timeout "${T}" kubectl "$@" > "${out}" 2> "${out}.err"; then return 0; fi
    printf 'read failed (try %s of %s): kubectl %s: %s\n' "${i}" "${READ_TRIES}" "$*" \
      "$(head -c 300 "${out}.err" | tr '\n' ' ')" >&2
    if (( i < READ_TRIES )); then sleep "${READ_GAP_S}"; fi
  done
  return 1
}

# Every NetworkChaos in every namespace into $1 (JSON list).
list_all() { rread "$1" get networkchaos -A -o json; }

print_list() { # json
  jq -r '.items | length as $n | "networkchaos_count=\($n)",
    (.[] | "  \(.metadata.namespace)/\(.metadata.name) action \(.spec.action // "-") latency \(.spec.delay.latency // "-") duration \(.spec.duration // "-") pods \(.spec.selector.pods // {} | tostring)")' "$1"
}

# Sets DAEMON to the one Running chaos-daemon pod on node $1.
daemon_on() {
  rread "${WORK}/daemon.txt" -n "${CM_NS}" get pods -l "${DAEMON_LABEL}" \
    --field-selector "spec.nodeName=$1,status.phase=Running" \
    -o go-template='{{range .items}}{{.metadata.name}}{{"\n"}}{{end}}' || die "could not list chaos-daemon pods on node $1"
  [[ "$(grep -c . "${WORK}/daemon.txt")" -eq 1 ]] \
    || die "expected exactly one Running chaos-daemon pod on node $1, found: $(tr '\n' ' ' < "${WORK}/daemon.txt")"
  DAEMON="$(head -n 1 "${WORK}/daemon.txt")"
}

# Sets NODE and CID for data/$1 (container patroni).
target_info() {
  rread "${WORK}/pod.json" -n "${NS}" get pod "$1" -o json || die "could not read pod ${NS}/$1"
  NODE="$(jq -r '.spec.nodeName // ""' "${WORK}/pod.json")"
  CID="$(jq -r '[.status.containerStatuses[]? | select(.name == "patroni") | .containerID // ""][0] // "" | sub("^containerd://"; "")' "${WORK}/pod.json")"
  [[ -n "${NODE}" ]] || die "pod ${NS}/$1 has no node"
  [[ "${CID}" =~ ^[0-9a-f]{64}$ ]] || die "pod ${NS}/$1: container patroni has no containerd ID (got '${CID}')"
}

# The leader from Patroni /cluster, as freeze-kill.sh:394-403 (first member
# that answers), read up to READ_TRIES rounds. Prints the name; empty when
# /cluster does not show exactly one leader.
leader() {
  local m i
  for (( i = 1; i <= READ_TRIES; i++ )); do
    for m in ${MEMBERS}; do
      if timeout "${T}" kubectl get --raw "/api/v1/namespaces/${NS}/pods/${m}:8008/proxy/cluster" > "${WORK}/cluster.json" 2>/dev/null; then
        jq -r '[.members[] | select(.role == "leader") | .name] | if length == 1 then .[0] else "" end' "${WORK}/cluster.json"
        return 0
      fi
    done
    echo "read failed (try ${i} of ${READ_TRIES}): no Patroni member answered /cluster" >&2
    if (( i < READ_TRIES )); then sleep "${READ_GAP_S}"; fi
  done
  return 1
}

# In the daemon (POSIX sh, dash): sh -c "$IN_QDISC" fyp-nc <container id>.
# shellcheck disable=SC2016  # expanded by the shell in the pod
IN_QDISC='
cid=$1; pids=""
for f in /proc/[0-9]*/cgroup; do
  grep -q "$cid" "$f" 2>/dev/null || continue
  p=${f#/proc/}; p=${p%/cgroup}
  pp=$(sed -n "s/^PPid:[[:space:]]*//p" "/proc/$p/status" 2>/dev/null)
  [ -n "$pp" ] || continue
  case $(cat "/proc/$pp/comm" 2>/dev/null) in containerd-shim*) pids="$pids $p" ;; esac
done
set -- $pids
if [ $# -ne 1 ]; then echo "pid1_count=$#: want exactly one PID 1 for container $cid"; exit 3; fi
echo "pid1 $1 comm $(cat "/proc/$1/comm" 2>/dev/null)"
out=$(nsenter -t "$1" -n tc qdisc show dev eth0 2>&1); rc=$?
printf "%s\n" "$out"
exit $rc
'

# shellcheck disable=SC2016  # expanded by the shell in the pod
IN_KERNEL='
echo "$ grep sch_netem /proc/modules"
grep sch_netem /proc/modules; echo "rc=$?"
echo "$ cat /proc/sys/kernel/modprobe"
cat /proc/sys/kernel/modprobe; echo "rc=$?"
echo "$ nsenter -t 1 -m -- modprobe -n -v sch_netem"
nsenter -t 1 -m -- modprobe -n -v sch_netem 2>&1; echo "rc=$?"
echo "kernel=$(uname -r)"
'

qdisc_read() { # pod; prints the lines, sets NETEM=yes|no; returns non-zero if the read failed
  target_info "$1"
  daemon_on "${NODE}"
  echo "pod $1 node ${NODE} container ${CID:0:12} daemon ${DAEMON} at $(utc)"
  rread "${WORK}/qdisc.txt" -n "${CM_NS}" exec "${DAEMON}" -c "${DAEMON_CONTAINER}" -- sh -c "${IN_QDISC}" fyp-nc "${CID}" \
    || { cat "${WORK}/qdisc.txt"; echo "qdisc read failed"; return 1; }
  cat "${WORK}/qdisc.txt"
  NETEM=no; grep -q '^qdisc netem ' "${WORK}/qdisc.txt" && NETEM=yes
  grep -q '^qdisc ' "${WORK}/qdisc.txt" || { echo "no qdisc line in the read"; return 1; }
  echo "netem=${NETEM}"
}

# ---------------------------------------------------------------- modes
mode_kernel_check() {
  daemon_on "${NODE_ARG}"
  echo "# netchaos.sh kernel-check ${NODE_ARG}, daemon ${DAEMON}, $(utc), context ${CONTEXT}"
  rread "${WORK}/kernel.txt" -n "${CM_NS}" exec "${DAEMON}" -c "${DAEMON_CONTAINER}" -- sh -c "${IN_KERNEL}" fyp-nc \
    || { cat "${WORK}/kernel.txt"; die "the kernel-check exec failed"; }
  cat "${WORK}/kernel.txt"
}

mode_check() {
  list_all "${WORK}/all.json" || die "could not list NetworkChaos objects"
  print_list "${WORK}/all.json"
  [[ "$(jq '.items | length' "${WORK}/all.json")" -eq 0 ]]
}

mode_qdisc() { qdisc_read "${POD_ARG}"; }

# The object's creationTimestamp and events, read every POLL_S until the
# Apply/Succeeded event shows (INJECT_POLLS reads). Returns 0 once injected.
injection_record() { # name
  local i got=""
  for (( i = 1; i <= INJECT_POLLS; i++ )); do
    if timeout "${T}" kubectl -n "${NS}" get networkchaos "$1" -o json > "${WORK}/obj.json" 2> "${WORK}/obj.err"; then
      got="$(jq -r '[.status.experiment.containerRecords[]?.events[]? | select(.operation == "Apply" and .type == "Succeeded") | .timestamp][0] // ""' "${WORK}/obj.json")"
      [[ -n "${got}" ]] && break
      jq -e '[.status.experiment.containerRecords[]?.events[]? | select(.type == "Failed")] | length > 0' "${WORK}/obj.json" >/dev/null && break
    fi
    sleep "${POLL_S}"
  done
  [[ -s "${WORK}/obj.json" ]] || { echo "object not readable after the create"; return 1; }
  echo "creationTimestamp=$(jq -r '.metadata.creationTimestamp // "-"' "${WORK}/obj.json")"
  jq -r '.status.experiment.containerRecords[]? | "record \(.id) phase \(.phase) injectedCount \(.injectedCount) recoveredCount \(.recoveredCount)",
    (.events[]? | "event \(.timestamp) \(.operation) \(.type)\(if .message then " message: " + .message else "" end)")' "${WORK}/obj.json"
  jq -r '.status.conditions[]? | "condition \(.type)=\(.status)\(if .reason then " reason " + .reason else "" end)"' "${WORK}/obj.json"
  if [[ -n "${got}" ]]; then
    echo "injected_at=${got} (status.experiment.containerRecords[].events: Apply Succeeded)"
    return 0
  fi
  echo "injected_at=none: no Apply Succeeded event after $(( INJECT_POLLS * POLL_S )) s"
  return 1
}

mode_apply() {
  local leader_pod name manifest rc state
  list_all "${WORK}/all.json" || die "could not list NetworkChaos objects; nothing applied"
  if [[ "$(jq '.items | length' "${WORK}/all.json")" -ne 0 ]]; then
    print_list "${WORK}/all.json" >&2
    die "a NetworkChaos already exists (delete it first: netchaos.sh delete <name>); nothing applied"
  fi
  leader_pod="$(leader)" || die "Patroni /cluster not readable; nothing applied"
  [[ "${leader_pod}" =~ ^patroni-[0-9]+$ ]] || die "Patroni /cluster does not show exactly one leader; nothing applied"
  name="${EV_TAG}-delay-${LAT_MS}ms-$(date -u +%Y%m%dt%H%M%Sz)"
  mkdir -p "${EV_DIR}"
  manifest="${EV_DIR}/${name}.yaml"
  [[ ! -e "${manifest}" ]] || die "${manifest} already exists; nothing applied"
  cat > "${manifest}" <<EOF
# netchaos.sh apply ${LAT_MS} ${DUR_S} (brief P6 Section 10 correction 25): delay fault on the
# Patroni leader read from /cluster: ${leader_pod}. Egress delay, all of the pod's traffic
# (no target), for ${DUR_S} s; check 11's shape with mode one. Created once.
apiVersion: chaos-mesh.org/v1alpha1
kind: NetworkChaos
metadata:
  name: ${name}
  namespace: ${NS}
spec:
  action: delay
  mode: one
  selector:
    pods:
      ${NS}:
        - ${leader_pod}
  delay:
    latency: "${LAT_MS}ms"
  direction: to
  duration: "${DUR_S}s"
EOF
  {
    echo "# netchaos.sh apply ${LAT_MS} ${DUR_S}, $(utc), context ${CONTEXT}, ${TARGET_NAME}"
    echo "leader=${leader_pod}"
    echo "name=${name}"
    echo "manifest=${manifest#"${REPO_ROOT}/"}"
    stamp apply_before
    set +e
    timeout "${T}" kubectl create "${VALIDATE[@]}" -f "${manifest}" 2>&1
    rc=$?
    set -e
    stamp apply_after
    echo "apply_rc=${rc}"
    if [[ "${rc}" -ne 0 ]]; then
      # Read back first; never create a second time.
      if rread "${WORK}/back.txt" -n "${NS}" get networkchaos "${name}" --ignore-not-found -o name; then
        if [[ -s "${WORK}/back.txt" ]]; then state=exists; else state=absent; fi
      else
        state=unknown
      fi
      echo "readback=${state}"
      case "${state}" in
        absent)  echo "APPLY: FAILED (the create call failed and the object does not exist; nothing applied, not retried)"; return 1 ;;
        unknown) echo "APPLY: UNKNOWN (the create call failed and the object could not be read back; run netchaos.sh check, never apply again)"; return 1 ;;
      esac
      echo "the object exists: the fault is live although the call failed"
    fi
    if injection_record "${name}"; then
      if [[ "${rc}" -eq 0 ]]; then echo "APPLY: DONE ${name} on ${leader_pod}"; return 0; fi
      echo "APPLY: LIVE BUT THE CALL FAILED ${name} on ${leader_pod} (delete with: netchaos.sh delete ${name})"; return 1
    fi
    echo "APPLY: NOT INJECTED ${name} on ${leader_pod} (the object exists; delete with: netchaos.sh delete ${name})"
    return 1
  } 2>&1 | tee "${EV_DIR}/${name}-apply.txt"
  return "${PIPESTATUS[0]}"
}

mode_delete() {
  local target rc i gone=no
  rread "${WORK}/obj.json" -n "${NS}" get networkchaos "${NAME_ARG}" --ignore-not-found -o json \
    || die "could not read NetworkChaos ${NS}/${NAME_ARG}; nothing deleted"
  [[ -s "${WORK}/obj.json" ]] || die "no NetworkChaos ${NS}/${NAME_ARG}; nothing deleted (netchaos.sh check lists them)"
  target="$(jq -r '.spec.selector.pods["'"${NS}"'"][0] // ""' "${WORK}/obj.json")"
  [[ "${target}" =~ ^patroni-[0-9]+$ ]] || die "NetworkChaos ${NAME_ARG} has no data/patroni-<n> target (got '${target}'); nothing deleted"
  mkdir -p "${EV_DIR}"
  {
    echo "# netchaos.sh delete ${NAME_ARG}, $(utc), context ${CONTEXT}, ${TARGET_NAME}"
    echo "target=${target}"
    stamp delete_before
    set +e
    timeout "${T}" kubectl -n "${NS}" delete networkchaos "${NAME_ARG}" --wait=false 2>&1
    rc=$?
    set -e
    stamp delete_after
    echo "delete_rc=${rc}"
    for (( i = 1; i <= GONE_POLLS; i++ )); do
      if timeout "${T}" kubectl -n "${NS}" get networkchaos "${NAME_ARG}" --ignore-not-found -o name > "${WORK}/gone.txt" 2>/dev/null \
         && [[ ! -s "${WORK}/gone.txt" ]]; then
        gone=yes; break
      fi
      sleep "${POLL_S}"
    done
    stamp "gone=${gone}"
    if [[ "${gone}" != yes ]]; then
      echo "the object is still there after $(( GONE_POLLS * POLL_S )) s"
    fi
    echo "\$ qdisc on ${target} after the delete"
    if ! qdisc_read "${target}"; then echo "DELETE: QDISC UNREAD"; return 1; fi
    if [[ "${gone}" == yes && "${NETEM}" == no ]]; then echo "DELETE: CLEAN"; return 0; fi
    echo "DELETE: NOT CLEAN (gone=${gone}, netem=${NETEM})"
    return 1
  } 2>&1 | tee "${EV_DIR}/${NAME_ARG}-delete.txt"
  return "${PIPESTATUS[0]}"
}

case "${MODE}" in
  kernel-check) mode_kernel_check ;;
  apply)        mode_apply ;;
  qdisc)        mode_qdisc ;;
  delete)       mode_delete ;;
  check)        mode_check ;;
esac
