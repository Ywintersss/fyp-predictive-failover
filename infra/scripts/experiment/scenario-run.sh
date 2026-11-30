#!/usr/bin/env bash
# One paired-run arm of one scenario (P7 brief Section 3.2; plan 7.1, 7.2;
# D309, D312, D313, D314).
#
#   scenario-run.sh [--dry-run] [--designated patroni-N] <scenario> ref
#   scenario-run.sh [--dry-run] [--designated patroni-N] <scenario> treat <theta>
#
# <scenario> is a name in infra/scripts/experiment/scenarios/ (or a path to
# one of its files). ref arms the control plane in log at 1.0; treat in act at
# theta (0 to 1, two decimals at most). Stop B knows scenarios with at most one
# NetworkChaos and no freeze: cal-steady, cal-fc, slow-recovers.
#
# Order (the brief's items, and where this script puts each):
#   1. Pre-run gate (D312). Abort, naming the item, unless:
#      1.1 netchaos.sh check exits 0, and freeze-kill.sh --check passes on all
#          three members (no frozen cgroup on any db node, each target frozen 0);
#      1.2 cp-ctl.sh status: armed false, mode log, threshold 1.0, the expected
#          params_id, and the parameter set's sha256 equals the expected one
#          (both from the chart's values file for the target, or
#          EXPECTED_PARAMS_ID / EXPECTED_PARAMS_SHA256);
#      1.3 /cluster: three members, two streaming, no scheduled_switchover;
#      1.4 the leader is the designated member (--designated, else
#          DESIGNATED_LEADER, else patroni-0). If not: switchover.sh
#          --candidate <designated> while the control plane is idle in log
#          (1.2 just checked it), then 1.1 to 1.3 again and 1.4 once more (D309);
#   2. the target: the leader's pod, node and (EKS) zone, never re-read;
#   3. cp-ctl.sh config log 1.0 (ref) or act <theta> (treat), while idle;
#      status read back;
#      1.6 then 60 s with no switchover, fault or config change before the
#          start: the wait runs from the later of this script's own last
#          change (switchover, config, fault apply or delete, kept in
#          docs/evidence/<EV_DIR_NAME>/scenario-run.state across runs) and the
#          last patronictl history row (its age on the cluster's clock);
#      1.5 pre-run-gate.sh (read-only) after the wait;
#   4. the watcher, if the scenario has a NetworkChaos: freeze-kill.sh --watch
#      <target> --timeout <length + 240> (the run length plus the launch
#      margin: on EKS the launch takes 100 to 115 s) before the load;
#   5. loadgen-run.sh --cp-arm steady <length> (its own db-reset, pre-run-gate
#      and arm, unchanged) in the background; at the scenario's offset after
#      its "4. run <id> started" line, netchaos.sh apply <ms> <duration>, then
#      leader= in the apply output must equal the target. On a mismatch:
#      netchaos.sh delete, and the run is "aborted: target mismatch";
#   6. after the run, every time: cp-ctl.sh config log 1.0 (at once after the
#      run's disarm in a treat run); the JSONL is fetched and the run copied
#      out by loadgen-run.sh (cp-ctl.sh fetch, the chunked copy-out, D247);
#      netchaos.sh delete if a fault was applied, then netchaos.sh check; the
#      watcher's result; patronictl history and all three members' Patroni
#      logs from 60 s before the start (and --previous for a member whose
#      container restarted), the way crash mode does (loadgen-run.sh:842-859);
#   7. the record into the run folder (fyp_analysis/load.py's names):
#      scenario.yaml, scenario.sha256, run-record.json, gate.txt,
#      fault-apply.txt, fault-delete.txt, netem-seen.txt, patroni/; then
#      `fyp-analysis run` into analysis.json, and one line appended to
#      docs/evidence/matrix/<session>.jsonl (session: SESSION, default
#      EV_DIR_NAME);
#   8. a run that fails one of the harness's own verdicts is marked discarded,
#      never repaired. Those verdicts: the fault applied on the target, the
#      run copied out with loadgen-run.sh's verdicts printed, exit check 3,
#      money conserved, the control plane JSONL fetched, the netem-seen stamp
#      (slow scenarios), the delete clean and netchaos.sh check 0, the history
#      captured, the control plane back in log 1.0. loadgen-run.sh's other
#      verdicts (exit checks 1, 4, 5, STABLE, rows by id) are recorded: a
#      treat run that acts fails STABLE and exit check 1 by design.
#
# --dry-run prints every command it would run, in order, and calls nothing:
# no kubectl, kind, aws or cluster script, and no file is written. With
# FYP_TARGET=eks it shows the EKS path (the commands as they run inside
# eks-run.sh, which exports FYP_TARGET, KUBECONFIG, EV_TAG and EV_DIR_NAME).
#
# Kind timings are not measurements (D59). On EKS run it only through
# eks-run.sh (FYP_TARGET=eks): `eks-run.sh experiment/scenario-run.sh ...`.
#
# Exit: 0 the run is recorded and not discarded; 1 aborted, discarded or a
# step failed; 2 usage.
# SC_* come from scenario.py through eval (SC2153); cleanup runs from the trap (SC2317).
# shellcheck disable=SC2153,SC2317
set -euo pipefail

CLUSTER="fyp"
MEMBERS="patroni-0 patroni-1 patroni-2"
QUIET_S=60
LAUNCH_MARGIN_S=240
START_WAIT_S=400
RESULT_TRIES=12      # watcher result: every 5 s, up to 60 s
T=20
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/.." && pwd)"
REPO_ROOT="$(cd "${SCRIPTS}/../.." && pwd)"
EVIDENCE="${REPO_ROOT}/docs/evidence"
SCEN_PY="${HERE}/lib/scenario.py"

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() {
  printf 'usage: %s [--dry-run] [--designated patroni-N] <scenario> ref\n       %s [--dry-run] [--designated patroni-N] <scenario> treat <theta>\n' "$0" "$0" >&2
  exit 2
}

# ---------------------------------------------------------------- arguments
DRY=false
DESIGNATED="${DESIGNATED_LEADER:-patroni-0}"
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY=true; shift ;;
    --designated) [[ $# -ge 2 ]] || usage; DESIGNATED="$2"; shift 2 ;;
    -*) usage ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
[[ ${#ARGS[@]} -ge 2 ]] || usage
SCEN_ARG="${ARGS[0]}"; ARM="${ARGS[1]}"; THETA=""
case "${ARM}" in
  ref) [[ ${#ARGS[@]} -eq 2 ]] || usage; MODE=log; THETA=1.0 ;;
  treat) [[ ${#ARGS[@]} -eq 3 ]] || usage; MODE=act; THETA="${ARGS[2]}"
    [[ "${THETA}" =~ ^(0(\.[0-9]{1,2})?|1(\.0{1,2})?)$ ]] || die "theta must be 0 to 1 with at most two decimals, got '${THETA}'" ;;
  *) usage ;;
esac
[[ " ${MEMBERS} " == *" ${DESIGNATED} "* ]] || die "--designated must be one of: ${MEMBERS}"
if [[ "${SCEN_ARG}" == */* ]]; then SCEN_FILE="${SCEN_ARG}"; else SCEN_FILE="${HERE}/scenarios/${SCEN_ARG}.yaml"; fi
[[ -f "${SCEN_FILE}" ]] || die "no scenario file ${SCEN_FILE}"
SCEN_FILE="$(cd "$(dirname "${SCEN_FILE}")" && pwd)/$(basename "${SCEN_FILE}")"
SC_VARS="$(python3 -I -B "${SCEN_PY}" shell "${SCEN_FILE}")" || die "scenario file refused: ${SCEN_FILE}"
eval "${SC_VARS}"
# Stop B: at most one NetworkChaos, no freeze (scenario.py refuses the rest).

ENVIRONMENT=kind; [[ "${FYP_TARGET:-}" == eks ]] && ENVIRONMENT=eks
if [[ "${ENVIRONMENT}" == eks ]]; then
  VALUES="${REPO_ROOT}/infra/charts/control-plane/values-eks.yaml"
else
  VALUES="${REPO_ROOT}/infra/charts/control-plane/values-local.yaml"
  export EV_TAG="${EV_TAG:-p7kind}" EV_DIR_NAME="${EV_DIR_NAME:-p7}"
fi
EV_DIR="${EVIDENCE}/${EV_DIR_NAME:-p7}"
SESSION="${SESSION:-${EV_DIR_NAME:-p7}}"
[[ "${SESSION}" =~ ^[a-z0-9-]+$ ]] || die "SESSION must be lower-case letters, digits and dashes"
if [[ -n "${EXPECTED_PARAMS_ID:-}" || -n "${EXPECTED_PARAMS_SHA256:-}" ]]; then
  [[ -n "${EXPECTED_PARAMS_ID:-}" && -n "${EXPECTED_PARAMS_SHA256:-}" ]] || die "set both EXPECTED_PARAMS_ID and EXPECTED_PARAMS_SHA256, or neither"
  EXP_PID="${EXPECTED_PARAMS_ID}"; EXP_SHA="${EXPECTED_PARAMS_SHA256}"; EXP_SRC="environment"
else
  EXP="$(python3 -I -B "${SCEN_PY}" expected-params "${VALUES}")" || die "could not read the params block of ${VALUES}"
  EXP_PID="$(sed -n 's/^params_id=//p' <<< "${EXP}")"; EXP_SHA="$(sed -n 's/^params_sha256=//p' <<< "${EXP}")"
  EXP_SRC="${VALUES#"${REPO_ROOT}"/}"
fi
HID="s$(date -u +%Y%m%dT%H%M%SZ)-$(od -An -N2 -tx2 /dev/urandom | tr -d ' ')"
WATCH_LABEL="w-${HID}"

# ---------------------------------------------------------------- helpers
mono_ns() { python3 -I -c 'import time; print(time.monotonic_ns())'; }
wall()    { date -u +%FT%T.%3NZ; }
since()   { python3 -I -c 'import sys,time; print(f"{(time.monotonic_ns()-int(sys.argv[1]))/1e9:.1f}")' "$1"; }
q()       { printf '%q ' "$@"; }
# x OUT cmd...: run cmd with stdout and stderr to OUT (a file, or - for
# stdout); under --dry-run print it instead and succeed.
x() {
  local out="$1"; shift
  if [[ "${DRY}" == true ]]; then
    printf '+ %s%s\n' "$(q "$@")" "$([[ "${out}" == - ]] || echo "> ${out#"${REPO_ROOT}"/} 2>&1")"
    return 0
  fi
  if [[ "${out}" == - ]]; then "$@"; else "$@" > "${out}" 2>&1; fi
}

if [[ "${DRY}" == true ]]; then
  HDIR="docs/evidence/${EV_DIR_NAME:-p7}/${HID}-${SC_NAME}-${ARM}"
  echo "# scenario-run.sh --dry-run ${SC_NAME} ${ARM} ${THETA}, ${ENVIRONMENT}: every command it would run; nothing is called"
  echo "# scenario ${SCEN_FILE#"${REPO_ROOT}"/} sha256 ${SC_SHA256}; length ${SC_LENGTH_S} s; seed ${SC_SEED}; faults ${SC_FAULT_COUNT}$([[ "${SC_FAULT_COUNT}" == 1 ]] && echo " (${SC_F1_TYPE} ${SC_F1_LATENCY_MS} ms at +${SC_F1_OFFSET_S} s for ${SC_F1_DURATION_S} s)")"
  echo "# designated ${DESIGNATED}; expected params ${EXP_PID} sha256 ${EXP_SHA} (${EXP_SRC}); EV_TAG ${EV_TAG:-<from eks-run.sh>}, EV_DIR_NAME ${EV_DIR_NAME:-<from eks-run.sh>}; session ${SESSION}"
  if [[ "${ENVIRONMENT}" == eks ]]; then
    echo "# EKS: launched as infra/scripts/eks-run.sh experiment/scenario-run.sh $([[ "${DESIGNATED}" == patroni-0 ]] || echo "--designated ${DESIGNATED} ")${SC_NAME} ${ARM}$([[ "${ARM}" == treat ]] && echo " ${THETA}"); eks-run.sh has run lab_guard, use_eks_kubeconfig and require_eks_context once"
    echo "+ kubectl config view --minify -o jsonpath={.clusters[0].cluster.server}   # must be an EKS endpoint"
  else
    echo "+ kind get kubeconfig --name ${CLUSTER} > <private kubeconfig>   # only if KUBECONFIG is unset"
    echo "+ kubectl config view --minify -o jsonpath={.clusters[0].cluster.server}   # must not be an EKS endpoint"
  fi
else
  for tool in kubectl jq python3 uv; do command -v "${tool}" >/dev/null || die "${tool} not found on PATH"; done
  WORK="$(umask 077 && mktemp -d)"
  LG_PID=""
  cleanup() { [[ -z "${LG_PID}" ]] || kill "${LG_PID}" 2>/dev/null || true; rm -rf "${WORK}"; }
  trap cleanup EXIT
  if [[ -z "${KUBECONFIG:-}" ]]; then
    [[ "${ENVIRONMENT}" == kind ]] || die "FYP_TARGET=eks without KUBECONFIG: run this through eks-run.sh"
    command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
    kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
    export KUBECONFIG="${WORK}/kubeconfig"
  fi
  SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
  EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
  if [[ "${ENVIRONMENT}" == eks ]]; then
    [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "FYP_TARGET=eks but the API server (${SERVER:-none}) is not an EKS endpoint"
  else
    [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "the context points at an EKS endpoint (${SERVER}): run this through eks-run.sh"
  fi
  HDIR="${EV_DIR}/${HID}-${SC_NAME}-${ARM}"
  mkdir -p "${HDIR}" "${EVIDENCE}/matrix"
  exec > >(tee -a "${HDIR}/harness.txt") 2>&1
  echo "# scenario-run.sh ${SC_NAME} ${ARM} ${THETA}, ${ENVIRONMENT}, $(wall), harness id ${HID} (host timings are operational, not measurements)"
  echo "scenario ${SCEN_FILE#"${REPO_ROOT}"/} sha256 ${SC_SHA256}; designated ${DESIGNATED}; expected params ${EXP_PID} ${EXP_SHA} (${EXP_SRC}); server ${SERVER}"
  cp "${SCEN_FILE}" "${HDIR}/scenario.yaml"
  printf '%s  %s\n' "${SC_SHA256}" "$(basename "${SCEN_FILE}")" > "${HDIR}/scenario.sha256"
fi
T0=0; [[ "${DRY}" == true ]] || T0="$(mono_ns)"
STATE="${EV_DIR}/scenario-run.state"
BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
mark_change() { # what
  [[ "${DRY}" == true ]] && { echo "  (state: last change = $1, now)"; return 0; }
  mkdir -p "${EV_DIR}"
  printf 'last_change_mono_ns=%s\nlast_change_what=%s\nlast_change_wall=%s\nboot_id=%s\n' "$(mono_ns)" "$1" "$(wall)" "${BOOT_ID}" > "${STATE}"
}

GATE_KV=""
gate() { # item PASS|FAIL detail
  GATE_KV+="gate_$1=$2 $3"$'\n'
  echo "gate $1: $2 $3"
  [[ "${DRY}" == true ]] || printf 'gate_%s=%s %s\n' "$1" "$2" "$3" >> "${HDIR}/gate.txt"
}
REASONS=()
STATUS=ok
RUN_ID=""; EV=""; TARGET=""; TNODE=""; TZONE=""; NC_NAME=""
record_and_exit() { # exit code
  [[ "${DRY}" == true ]] && exit "$1"
  write_record
  exit "$1"
}
abort() { # reason
  STATUS="aborted: $1"
  REASONS+=("$1")
  echo "ABORTED: $1"
  record_and_exit 1
}

cluster_read() { # -> ${WORK}/cluster.json; first member that answers
  local m
  for m in ${MEMBERS}; do
    if timeout "${T}" kubectl get --raw "/api/v1/namespaces/data/pods/${m}:8008/proxy/cluster" > "${WORK}/cluster.json" 2>/dev/null \
       && jq -e '.members | type == "array"' "${WORK}/cluster.json" >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

gate_items_1_to_3() { # pass label
  local pass="$1" m rc
  # 1.1
  if [[ "${DRY}" == true ]]; then
    x - "${SCRIPTS}/netchaos.sh" check
    for m in ${MEMBERS}; do x - "${SCRIPTS}/freeze-kill.sh" --check "${m}"; done
    x - "${SCRIPTS}/cp-ctl.sh" status
    echo "+ kubectl get --raw /api/v1/namespaces/data/pods/<first member that answers>:8008/proxy/cluster"
    return 0
  fi
  set +e; "${SCRIPTS}/netchaos.sh" check > "${HDIR}/gate-${pass}-netchaos-check.txt" 2>&1; rc=$?; set -e
  [[ "${rc}" -eq 0 ]] || { gate "1.1${pass}" FAIL "netchaos.sh check exit ${rc} (a NetworkChaos exists or the read failed)"; abort "gate item 1.1: netchaos.sh check"; }
  local bad=""
  for m in ${MEMBERS}; do
    set +e; "${SCRIPTS}/freeze-kill.sh" --check "${m}" > "${HDIR}/gate-${pass}-fk-check-${m}.txt" 2>&1; rc=$?; set -e
    grep -qx 'CHECK: PASS' "${HDIR}/gate-${pass}-fk-check-${m}.txt" || bad+=" ${m}($(grep -m1 '^CHECK: FAIL' "${HDIR}/gate-${pass}-fk-check-${m}.txt" || echo "exit ${rc}"))"
  done
  [[ -z "${bad}" ]] || { gate "1.1${pass}" FAIL "freeze-kill.sh --check:${bad}"; abort "gate item 1.1: a frozen cgroup or a failed check:${bad}"; }
  gate "1.1${pass}" PASS "netchaos.sh check 0; freeze-kill.sh --check PASS on ${MEMBERS}"
  # 1.2
  "${SCRIPTS}/cp-ctl.sh" status > "${HDIR}/gate-${pass}-cp-status.json" 2>&1 || { gate "1.2${pass}" FAIL "cp-ctl.sh status failed"; abort "gate item 1.2: cp-ctl.sh status failed"; }
  local st="${HDIR}/gate-${pass}-cp-status.json" got
  got="$(python3 -I -B "${SCEN_PY}" status-params "${st}")" || { gate "1.2${pass}" FAIL "no params in the status"; abort "gate item 1.2: no params"; }
  local armed mode thr pid sha
  armed="$(jq -r '.body.armed' "${st}")"; mode="$(jq -r '.body.mode' "${st}")"; thr="$(jq -r '.body.threshold' "${st}")"
  pid="$(sed -n 's/^params_id=//p' <<< "${got}")"; sha="$(sed -n 's/^params_sha256=//p' <<< "${got}")"
  local why=""
  [[ "${armed}" == false ]] || why+=" armed ${armed};"
  [[ "${mode}" == log ]] || why+=" mode ${mode};"
  python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == 1.0 else 1)' "${thr}" 2>/dev/null || why+=" threshold ${thr};"
  [[ "${pid}" == "${EXP_PID}" ]] || why+=" params_id ${pid} (want ${EXP_PID});"
  [[ "${sha}" == "${EXP_SHA}" ]] || why+=" params sha256 ${sha} (want ${EXP_SHA});"
  [[ -z "${why}" ]] || { gate "1.2${pass}" FAIL "${why}"; abort "gate item 1.2:${why}"; }
  gate "1.2${pass}" PASS "idle, log 1.0, ${pid}, sha256 ${sha}"
  # 1.3
  cluster_read || { gate "1.3${pass}" FAIL "no member answered /cluster"; abort "gate item 1.3: /cluster unreadable"; }
  cp "${WORK}/cluster.json" "${HDIR}/gate-${pass}-cluster.json"
  local n ns sched
  n="$(jq '.members | length' "${WORK}/cluster.json")"
  ns="$(jq '[.members[] | select(.state == "streaming")] | length' "${WORK}/cluster.json")"
  sched="$(jq -c '.scheduled_switchover // null' "${WORK}/cluster.json")"
  [[ "${n}" == 3 && "${ns}" == 2 && "${sched}" == null ]] \
    || { gate "1.3${pass}" FAIL "members ${n}, streaming ${ns}, scheduled_switchover ${sched}"; abort "gate item 1.3: members ${n}, streaming ${ns}, scheduled_switchover ${sched}"; }
  LEADER="$(jq -r '[.members[] | select(.role == "leader") | .name] | if length == 1 then .[0] else "" end' "${WORK}/cluster.json")"
  gate "1.3${pass}" PASS "3 members, 2 streaming, no scheduled_switchover; leader ${LEADER:-none}"
}

# ---------------------------------------------------------------- 1. pre-run gate (D312)
echo "== 1. pre-run gate"
TG0="${T0}"
gate_items_1_to_3 a
SWITCH_S=""
if [[ "${DRY}" == true ]]; then
  echo "  (if the leader is not ${DESIGNATED}, D309:)"
  x "${HDIR}/gate-switchover.txt" "${SCRIPTS}/switchover.sh" --candidate "${DESIGNATED}"
  mark_change "switchover to ${DESIGNATED}"
  echo "  (then items 1.1 to 1.3 again)"
  gate 1.4 PASS "leader ${DESIGNATED} (dry run)"
else
  if [[ "${LEADER}" != "${DESIGNATED}" ]]; then
    echo "1.4 leader ${LEADER:-none} is not ${DESIGNATED}: switchover.sh --candidate ${DESIGNATED} (the control plane is idle in log, item 1.2)"
    ts="$(mono_ns)"
    set +e; "${SCRIPTS}/switchover.sh" --candidate "${DESIGNATED}" > "${HDIR}/gate-switchover.txt" 2>&1; rc=$?; set -e
    SWITCH_S="$(since "${ts}")"
    mark_change "switchover to ${DESIGNATED}"
    [[ "${rc}" -eq 0 ]] || { gate 1.4 FAIL "switchover.sh exit ${rc} after ${SWITCH_S} s"; abort "gate item 1.4: the switchover to ${DESIGNATED} failed"; }
    echo "   switchover done in ${SWITCH_S} s; items 1.1 to 1.3 again"
    gate_items_1_to_3 b
  fi
  [[ "${LEADER}" == "${DESIGNATED}" ]] || { gate 1.4 FAIL "leader ${LEADER:-none}, want ${DESIGNATED}"; abort "gate item 1.4: leader ${LEADER:-none}"; }
  gate 1.4 PASS "leader ${LEADER}$([[ -n "${SWITCH_S}" ]] && echo " after a switchover from the old leader in ${SWITCH_S} s")"
fi

# ---------------------------------------------------------------- 2. target
echo "== 2. target"
if [[ "${DRY}" == true ]]; then
  TARGET="${DESIGNATED}"
  echo "+ kubectl -n data get pod ${TARGET} -o json   # node, patroni restartCount"
  [[ "${ENVIRONMENT}" == eks ]] && echo "+ kubectl get node <node> -o jsonpath={.metadata.labels.topology\\.kubernetes\\.io/zone}"
else
  TARGET="${LEADER}"
  kubectl -n data get pod "${TARGET}" -o json > "${WORK}/tpod.json" || abort "could not read pod data/${TARGET}"
  TNODE="$(jq -r '.spec.nodeName // ""' "${WORK}/tpod.json")"
  TZONE="$(kubectl get node "${TNODE}" -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}' 2>/dev/null || true)"
  for m in ${MEMBERS}; do
    printf '%s=%s\n' "${m}" "$(kubectl -n data get pod "${m}" -o jsonpath='{.status.containerStatuses[?(@.name=="patroni")].restartCount}' 2>/dev/null || echo '?')"
  done > "${HDIR}/restarts-before.txt"
  echo "target ${TARGET} on ${TNODE}${TZONE:+ (${TZONE})}; restarts before: $(tr '\n' ' ' < "${HDIR}/restarts-before.txt")"
fi

# ---------------------------------------------------------------- 3. control plane
echo "== 3. control plane: ${MODE} ${THETA}"
if [[ "${DRY}" == true ]]; then
  x - "${SCRIPTS}/cp-ctl.sh" config "${MODE}" "${THETA}"
  x - "${SCRIPTS}/cp-ctl.sh" status
  mark_change "config ${MODE} ${THETA}"
else
  "${SCRIPTS}/cp-ctl.sh" config "${MODE}" "${THETA}" > "${HDIR}/cp-config.json" 2>&1 || abort "cp-ctl.sh config ${MODE} ${THETA} failed"
  mark_change "config ${MODE} ${THETA}"
  "${SCRIPTS}/cp-ctl.sh" status > "${HDIR}/cp-status-configured.json" 2>&1 || abort "cp-ctl.sh status after the config failed"
  if ! { [[ "$(jq -r '.body.mode' "${HDIR}/cp-status-configured.json")" == "${MODE}" && "$(jq -r '.body.armed' "${HDIR}/cp-status-configured.json")" == false ]] \
         && python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == float(sys.argv[2]) else 1)' "$(jq -r '.body.threshold' "${HDIR}/cp-status-configured.json")" "${THETA}"; }; then
    abort "the status after the config does not show ${MODE} ${THETA}, idle"
  fi
  echo "control plane: $(jq -c '.body | {mode, threshold, armed, params_id: .params.params_id}' "${HDIR}/cp-status-configured.json")"
fi

# ---------------------------------------------------------------- 1.6 quiet, 1.5 pre-run-gate.sh
echo "== 1.6 quiet ${QUIET_S} s before the start"
if [[ "${DRY}" == true ]]; then
  echo "+ kubectl -n data exec ${DESIGNATED} -c patroni -- sh -c 'date +%s%N; patronictl history -f json'   # the last promotion's age, cluster clock"
  echo "+ sleep <${QUIET_S} s minus the time since the later of the last change and the last history row>"
  x "${HDIR}/gate-pre-run-gate.txt" "${SCRIPTS}/pre-run-gate.sh"
  gate 1.6 PASS "(dry run)"; gate 1.5 PASS "(dry run)"
else
  set +e
  timeout "${T}" kubectl -n data exec "${TARGET}" -c patroni -- sh -c 'date +%s%N; patronictl history -f json' > "${WORK}/hist0.txt" 2>/dev/null
  set -e
  HIST_AGE="$(python3 -I - "${WORK}/hist0.txt" <<'EOF'
import json, sys
from datetime import datetime
lines = open(sys.argv[1]).read().split("\n", 1)
try:
    now = int(lines[0]); rows = json.loads(lines[1])
    ts = max(datetime.fromisoformat(r["Timestamp"]).timestamp() for r in rows)
    print(f"{now / 1e9 - ts:.1f}")
except Exception:
    print("")
EOF
)"
  cp "${WORK}/hist0.txt" "${HDIR}/history-before.txt"
  STATE_AGE=""
  if [[ -f "${STATE}" && "$(sed -n 's/^boot_id=//p' "${STATE}")" == "${BOOT_ID}" ]]; then
    STATE_AGE="$(since "$(sed -n 's/^last_change_mono_ns=//p' "${STATE}")")"
  fi
  WAIT_S="$(python3 -I -c 'import sys
ages = [float(a) for a in sys.argv[2:] if a]
q = float(sys.argv[1])
print(f"{max(0.0, q - min(ages)) if ages else q:.1f}")' "${QUIET_S}" "${HIST_AGE}" "${STATE_AGE}")"
  echo "last change ${STATE_AGE:-unknown} s ago ($(sed -n 's/^last_change_what=//p' "${STATE}" 2>/dev/null)); last history row ${HIST_AGE:-unknown} s ago: wait ${WAIT_S} s"
  sleep "${WAIT_S}"
  gate 1.6 PASS "waited ${WAIT_S} s: last change ${STATE_AGE:-?} s and last promotion ${HIST_AGE:-?} s before the wait"
  set +e; "${SCRIPTS}/pre-run-gate.sh" > "${HDIR}/gate-pre-run-gate.txt" 2>&1; rc=$?; set -e
  [[ "${rc}" -eq 0 ]] || { gate 1.5 FAIL "pre-run-gate.sh exit ${rc}"; abort "gate item 1.5: pre-run-gate.sh"; }
  gate 1.5 PASS "$(grep -m1 '^GATE: PASS' "${HDIR}/gate-pre-run-gate.txt")"
fi
GATE_S=0; [[ "${DRY}" == true ]] || GATE_S="$(since "${TG0}")"

# ---------------------------------------------------------------- 4. watcher
if [[ "${SC_FAULT_COUNT}" == 1 ]]; then
  echo "== 4. watcher on ${TARGET}"
  WT=$(( SC_LENGTH_S + LAUNCH_MARGIN_S ))
  x "${HDIR}/watch-start.txt" "${SCRIPTS}/freeze-kill.sh" --watch "${TARGET}" --timeout "${WT}" --label "${WATCH_LABEL}" \
    || abort "the watcher did not start (see watch-start.txt)"
  [[ "${DRY}" == true ]] || grep -qx 'WATCH: OK' "${HDIR}/watch-start.txt" || abort "the watcher did not start (see watch-start.txt)"
fi

# ---------------------------------------------------------------- 5. run
echo "== 5. run: loadgen-run.sh --cp-arm steady ${SC_LENGTH_S}"
FAULT_DONE=false; TARGET_OK=""; CONFIG_BACK=false
if [[ "${DRY}" == true ]]; then
  echo "+ LOADGEN_SEED=${SC_SEED} $(q "${SCRIPTS}/loadgen-run.sh" --cp-arm steady "${SC_LENGTH_S}")> ${HDIR}/loadgen-run.out 2>&1 &   # EV_TAG ${EV_TAG:-<eks-run.sh>}"
  echo "  (wait for its line '4. run <run_id> started at ...', up to ${START_WAIT_S} s)"
  if [[ "${SC_FAULT_COUNT}" == 1 ]]; then
    echo "+ sleep <until ${SC_F1_OFFSET_S} s after that line, laptop monotonic>"
    x "${HDIR}/fault-apply.txt" "${SCRIPTS}/netchaos.sh" apply "${SC_F1_LATENCY_MS}" "${SC_F1_DURATION_S}"
    mark_change "fault apply"
    echo "  (leader= in fault-apply.txt must be ${TARGET}; else:)"
    x "${HDIR}/fault-delete.txt" "${SCRIPTS}/netchaos.sh" delete "<name= from fault-apply.txt>"
  fi
  echo "  (wait for its line '6b. control plane disarm...')"
  x "${HDIR}/cp-config-after.json" "${SCRIPTS}/cp-ctl.sh" config log 1.0
  mark_change "config log 1.0"
  echo "  (wait for loadgen-run.sh to exit: its copy-out, cp-ctl.sh fetch and verdicts)"
else
  export LOADGEN_SEED="${SC_SEED}"
  "${SCRIPTS}/loadgen-run.sh" --cp-arm steady "${SC_LENGTH_S}" > "${HDIR}/loadgen-run.out" 2>&1 &
  LG_PID=$!
  TL="$(mono_ns)"
  while :; do
    RUN_ID="$(sed -n 's/^4\. run \(r-[0-9]\{8\}T[0-9]\{6\}Z-[0-9a-f]\{4\}\) started at .*/\1/p' "${HDIR}/loadgen-run.out" | head -n 1)"
    [[ -z "${RUN_ID}" ]] || break
    if ! kill -0 "${LG_PID}" 2>/dev/null; then
      set +e; wait "${LG_PID}"; rc=$?; set -e; LG_PID=""
      abort "loadgen-run.sh exited (${rc}) before the run started: $(grep -m1 '^ERROR' "${HDIR}/loadgen-run.out" || tail -n 1 "${HDIR}/loadgen-run.out")"
    fi
    (( $(mono_ns) < TL + START_WAIT_S * 1000000000 )) || abort "no '4. run ... started' line ${START_WAIT_S} s after the launch"
    sleep 0.2
  done
  TS="$(mono_ns)"
  LAUNCH_S="$(python3 -I -c 'import sys; print(f"{(int(sys.argv[2])-int(sys.argv[1]))/1e9:.1f}")' "${TL}" "${TS}")"
  EV="$(sed -n 's/^evidence: \(.*\)\.\*$/\1/p' "${HDIR}/loadgen-run.out" | head -n 1)"
  RUN_START_WALL="$(sed -n "s/^4\. run ${RUN_ID} started at \(.*\)$/\1/p" "${HDIR}/loadgen-run.out")"
  echo "run ${RUN_ID} started at ${RUN_START_WALL}, ${LAUNCH_S} s after the launch; evidence ${EV}"
  if [[ "${SC_FAULT_COUNT}" == 1 ]]; then
    rem="$(python3 -I -c 'import sys,time; print(max(0.0, (int(sys.argv[1]) + int(sys.argv[2]) * 10**9 - time.monotonic_ns()) / 1e9))' "${TS}" "${SC_F1_OFFSET_S}")"
    sleep "${rem}"
    echo "fault at $(wall), +$(since "${TS}") s after the start line: netchaos.sh apply ${SC_F1_LATENCY_MS} ${SC_F1_DURATION_S}"
    set +e; "${SCRIPTS}/netchaos.sh" apply "${SC_F1_LATENCY_MS}" "${SC_F1_DURATION_S}" > "${HDIR}/fault-apply.txt" 2>&1; rc=$?; set -e
    mark_change "fault apply"
    NC_NAME="$(sed -n 's/^name=//p' "${HDIR}/fault-apply.txt" | head -n 1)"
    NC_LEADER="$(sed -n 's/^leader=//p' "${HDIR}/fault-apply.txt" | head -n 1)"
    if [[ -n "${NC_NAME}" ]]; then FAULT_DONE=true; fi
    if [[ "${rc}" -ne 0 ]] || ! grep -q '^APPLY: DONE' "${HDIR}/fault-apply.txt"; then
      STATUS="aborted: fault apply failed"; REASONS+=("netchaos.sh apply exit ${rc}")
      echo "netchaos.sh apply exit ${rc}: the run is aborted (it goes on in loadgen-0; the evidence is kept)"
    elif [[ "${NC_LEADER}" != "${TARGET}" ]]; then
      TARGET_OK=no
      STATUS="aborted: target mismatch"; REASONS+=("netchaos.sh applied to ${NC_LEADER}, the target is ${TARGET}")
      echo "TARGET MISMATCH: netchaos.sh applied to ${NC_LEADER}, the target is ${TARGET}: deleting at once"
      set +e; "${SCRIPTS}/netchaos.sh" delete "${NC_NAME}" > "${HDIR}/fault-delete.txt" 2>&1; set -e
      mark_change "fault delete"
    else
      TARGET_OK=yes
      echo "fault on ${NC_LEADER} = the target: $(grep -m1 '^injected_at=' "${HDIR}/fault-apply.txt")"
    fi
  fi
  # The disarm, then config log 1.0 at once.
  while kill -0 "${LG_PID}" 2>/dev/null && ! grep -q '^6b\. control plane disarm' "${HDIR}/loadgen-run.out"; do sleep 0.5; done
  if "${SCRIPTS}/cp-ctl.sh" config log 1.0 > "${HDIR}/cp-config-after.json" 2>&1; then
    CONFIG_BACK=true; mark_change "config log 1.0"
    echo "control plane back to log 1.0 at $(wall) ($(grep -m1 '^6b\.' "${HDIR}/loadgen-run.out" | cut -c1-60))"
  else
    echo "cp-ctl.sh config log 1.0 FAILED after the disarm (retried after loadgen-run.sh exits)"
  fi
  set +e; wait "${LG_PID}"; LG_RC=$?; set -e; LG_PID=""
  echo "loadgen-run.sh exit ${LG_RC}"
fi

# ---------------------------------------------------------------- 6. after the run
echo "== 6. after the run"
if [[ "${DRY}" == true ]]; then
  if [[ "${SC_FAULT_COUNT}" == 1 ]]; then
    x "${HDIR}/fault-delete.txt" "${SCRIPTS}/netchaos.sh" delete "<name>"
    mark_change "fault delete"
    x "${HDIR}/netchaos-check-after.txt" "${SCRIPTS}/netchaos.sh" check
    x "${HDIR}/netem-seen.txt" "${SCRIPTS}/freeze-kill.sh" --result "${WATCH_LABEL}" "${TARGET}"
    echo "  (every 5 s until exit_code=, up to $(( RESULT_TRIES * 5 )) s)"
  fi
  x - "${SCRIPTS}/cp-ctl.sh" status
  echo "+ kubectl get --raw /api/v1/namespaces/data/pods/<member>:8008/proxy/cluster > ${HDIR}/patroni/cluster.json"
  echo "+ kubectl -n data exec <leader, else any member> -c patroni -- patronictl history -f json > ${HDIR}/patroni/history.json"
  echo "+ kubectl -n data exec <same> -c patroni -- patronictl history > ${HDIR}/patroni/history.txt"
  for m in ${MEMBERS}; do
    echo "+ kubectl -n data logs ${m} -c patroni --since-time=<run start - 60 s> > ${HDIR}/patroni/${m}.log   # and --previous > ${m}-previous.log if its restartCount rose"
  done
  echo "== 7. record"
  echo "+ cp scenario.yaml scenario.sha256 run-record.json gate.txt fault-apply.txt fault-delete.txt netem-seen.txt patroni/ -> docs/evidence/runs/<run_id>/"
  echo "+ uv run --project infra/analysis --frozen fyp-analysis run docs/evidence/runs/<run_id> > docs/evidence/runs/<run_id>/analysis.json"
  echo "+ append one line to docs/evidence/matrix/${SESSION}.jsonl: scenario, arm, theta, run id, params_id, verdicts, outcome, validity"
  echo "# dry run: nothing was called"
  exit 0
fi

if [[ "${CONFIG_BACK}" != true ]]; then
  "${SCRIPTS}/cp-ctl.sh" config log 1.0 > "${HDIR}/cp-config-after.json" 2>&1 && { CONFIG_BACK=true; mark_change "config log 1.0"; }
fi
"${SCRIPTS}/cp-ctl.sh" status > "${HDIR}/cp-status-after.json" 2>&1 || true
CP_AFTER_OK=false
[[ "$(jq -r '.body.mode' "${HDIR}/cp-status-after.json" 2>/dev/null)" == log && "$(jq -r '.body.armed' "${HDIR}/cp-status-after.json" 2>/dev/null)" == false ]] \
  && python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == 1.0 else 1)' "$(jq -r '.body.threshold' "${HDIR}/cp-status-after.json")" 2>/dev/null \
  && CP_AFTER_OK=true
echo "control plane after: $(jq -c '.body | {mode, threshold, armed}' "${HDIR}/cp-status-after.json" 2>/dev/null || echo unreadable)"

DELETE_OK=""; CHECK_RC=""; NETEM_SEEN=""
if [[ "${SC_FAULT_COUNT}" == 1 ]]; then
  if [[ -n "${NC_NAME}" && ! -s "${HDIR}/fault-delete.txt" ]]; then
    set +e; "${SCRIPTS}/netchaos.sh" delete "${NC_NAME}" > "${HDIR}/fault-delete.txt" 2>&1; set -e
    mark_change "fault delete"
  fi
  DELETE_OK=no; grep -q '^DELETE: CLEAN' "${HDIR}/fault-delete.txt" 2>/dev/null && DELETE_OK=yes
  set +e; "${SCRIPTS}/netchaos.sh" check > "${HDIR}/netchaos-check-after.txt" 2>&1; CHECK_RC=$?; set -e
  echo "netchaos.sh delete: ${DELETE_OK}; check exit ${CHECK_RC}"
  for _ in $(seq "${RESULT_TRIES}"); do
    set +e; "${SCRIPTS}/freeze-kill.sh" --result "${WATCH_LABEL}" "${TARGET}" > "${HDIR}/netem-seen.txt" 2>&1; set -e
    grep -q '^exit_code=' "${HDIR}/netem-seen.txt" && break
    sleep 5
  done
  NETEM_SEEN="$(sed -n 's/^netem_seen_wall_ns=//p' "${HDIR}/netem-seen.txt" | head -n 1)"
  echo "watcher: $(grep -E '^(netem_seen_wall_ns|netem_seen=|mono_source|polls|exit_code)=' "${HDIR}/netem-seen.txt" | tr '\n' ' ')"
fi

# Patroni's side (D314), as crash mode reads it (loadgen-run.sh:842-859).
PD="${HDIR}/patroni"; mkdir -p "${PD}"
cluster_read && cp "${WORK}/cluster.json" "${PD}/cluster.json" || echo '{}' > "${PD}/cluster.json"
NOWL="$(jq -r '[.members[]? | select(.role == "leader") | .name][0] // ""' "${PD}/cluster.json")"
for m in ${NOWL} ${MEMBERS}; do
  if timeout "${T}" kubectl -n data exec "${m}" -c patroni -- patronictl history -f json > "${PD}/history.json" 2> "${PD}/history.err"; then
    timeout "${T}" kubectl -n data exec "${m}" -c patroni -- patronictl history > "${PD}/history.txt" 2>&1 || true
    echo "read from ${m}" >> "${PD}/history.err"
    break
  fi
done
SINCE="$(python3 -I -c 'import sys; from datetime import datetime, timedelta
d = datetime.fromisoformat(sys.argv[1].replace("Z", "+00:00")) - timedelta(seconds=60)
print(d.strftime("%Y-%m-%dT%H:%M:%SZ"))' "${RUN_START_WALL}" 2>/dev/null || true)"
for m in ${MEMBERS}; do
  r1="$(kubectl -n data get pod "${m}" -o jsonpath='{.status.containerStatuses[?(@.name=="patroni")].restartCount}' 2>/dev/null || echo '?')"
  echo "${m}=${r1}" >> "${HDIR}/restarts-after.txt"
  since_arg=(); [[ -z "${SINCE}" ]] || since_arg=(--since-time="${SINCE}")
  timeout 90 kubectl -n data logs "${m}" -c patroni "${since_arg[@]}" > "${PD}/${m}.log" 2>&1 || echo "(logs failed: exit $?)" >> "${PD}/${m}.log"
  if [[ "$(sed -n "s/^${m}=//p" "${HDIR}/restarts-before.txt")" != "${r1}" ]]; then
    timeout 90 kubectl -n data logs "${m}" -c patroni --previous "${since_arg[@]}" > "${PD}/${m}-previous.log" 2>&1 || echo "(logs --previous failed: exit $?)" >> "${PD}/${m}-previous.log"
  fi
done
HIST_OK=false; jq -e 'type == "array" and length > 0' "${PD}/history.json" >/dev/null 2>&1 && HIST_OK=true
echo "patroni: history $(jq 'length' "${PD}/history.json" 2>/dev/null || echo '?') rows; logs $(for f in "${PD}"/*.log; do printf '%s %s B; ' "${f##*/}" "$(wc -c < "${f}" | tr -d ' ')"; done)"

# ---------------------------------------------------------------- 7. record
verdict_line() { grep -m1 "^$1" "${HDIR}/loadgen-run.out" 2>/dev/null || true; }
LG_VERDICTS="$(sed -n '/^== verdicts/,$p' "${HDIR}/loadgen-run.out" | grep -E '^(exit check|STABLE|step 7 check|services)' || true)"
check() { # name ok detail
  HV+="$(jq -cn --arg n "$1" --arg ok "$2" --arg d "$3" '{name: $n, pass: ($ok == "true"), detail: $d}'),"
  if [[ "$2" != true ]]; then [[ "${STATUS}" != ok ]] || STATUS=discarded; REASONS+=("$1: $3"); fi
}
write_record() {
  local dest="" analysis="null" acted="null" out
  HV="${HV:-}"
  [[ -z "${RUN_ID}" ]] || dest="${EVIDENCE}/runs/${RUN_ID}"
  if [[ -n "${dest}" && -d "${dest}" ]]; then
    cp "${HDIR}/scenario.yaml" "${HDIR}/scenario.sha256" "${dest}/"
    for f in gate.txt fault-apply.txt fault-delete.txt netem-seen.txt; do [[ ! -f "${HDIR}/${f}" ]] || cp "${HDIR}/${f}" "${dest}/"; done
    [[ ! -d "${HDIR}/patroni" ]] || cp -r "${HDIR}/patroni" "${dest}/"
  fi
  jq -n --arg hid "${HID}" --arg sc "${SC_NAME}" --arg file "${SCEN_FILE#"${REPO_ROOT}"/}" --arg sha "${SC_SHA256}" \
     --arg arm "${ARM}" --arg mode "${MODE}" --arg theta "${THETA}" --arg des "${DESIGNATED}" --arg env "${ENVIRONMENT}" \
     --arg pod "${TARGET}" --arg node "${TNODE}" --arg zone "${TZONE}" --arg run "${RUN_ID}" --arg ev "${EV}" \
     --arg status "${STATUS}" --arg gate "${GATE_KV}" --arg exp "${EXP_PID} ${EXP_SHA}" \
     --arg gate_s "${GATE_S:-}" --arg switch_s "${SWITCH_S:-}" --arg launch_s "${LAUNCH_S:-}" --arg wait_s "${WAIT_S:-}" \
     --arg nc "${NC_NAME}" --arg label "${WATCH_LABEL}" --arg lgv "${LG_VERDICTS:-}" --arg lgrc "${LG_RC:-}" \
     --argjson hv "[${HV%,}]" --argjson reasons "$(printf '%s\n' "${REASONS[@]+"${REASONS[@]}"}" | jq -R . | jq -s 'map(select(. != ""))')" \
    '{harness_id: $hid, scenario: {name: $sc, file: $file, sha256: $sha}, arm: $arm, mode: $mode, theta: ($theta | tonumber),
      designated: $des, environment: $env, target: {pod: $pod, node: $node, zone: (if $zone == "" then null else $zone end)},
      run_id: (if $run == "" then null else $run end), ev: (if $ev == "" then null else $ev end), expected_params: $exp,
      gate: ($gate | split("\n") | map(select(. != "")) | map(capture("^gate_(?<item>[^=]+)=(?<result>PASS|FAIL) (?<detail>.*)$"))),
      durations_s: {gate_to_launch: ($gate_s | tonumber? // null), switchover: ($switch_s | tonumber? // null),
                    quiet_wait: ($wait_s | tonumber? // null), launch_to_start: ($launch_s | tonumber? // null)},
      networkchaos: (if $nc == "" then null else $nc end), watcher_label: $label,
      loadgen_run_exit: ($lgrc | tonumber? // null), loadgen_verdicts: ($lgv | split("\n") | map(select(. != ""))),
      harness_verdicts: $hv, status: $status, reasons: $reasons}' > "${HDIR}/run-record.json"
  if [[ -n "${dest}" && -d "${dest}" ]]; then
    cp "${HDIR}/run-record.json" "${dest}/"
    if uv run --project "${REPO_ROOT}/infra/analysis" --frozen --quiet fyp-analysis run "${dest}" > "${dest}/analysis.json" 2> "${HDIR}/analysis.err"; then
      analysis="$(jq -c '{injection: (.injection | if . then {t_s, source, flags, cross_check} else null end),
                          outcome: {outcome: .outcome.outcome, reason: .outcome.reason, promoted: .outcome.promoted_member},
                          validity: {pass: .validity.pass, reason: .validity.reason}, missing}' "${dest}/analysis.json")"
      acted="$(jq -c --argjson inj "$(jq '.injection.t_s // null' "${dest}/analysis.json")" -s \
        '[.[] | select(.decision == "act")][0] | if . then {seq, t_s, from_injection_s: (if $inj then .t_s - $inj else null end), score} else null end' \
        "${dest}/control-plane-t_s.jsonl" 2>/dev/null || echo null)"
    else
      echo "fyp-analysis run failed: $(tail -n 3 "${HDIR}/analysis.err" | tr '\n' ' ')"
    fi
  fi
  out="$(jq -cn --arg sc "${SC_NAME}" --arg arm "${ARM}" --arg theta "${THETA}" --arg run "${RUN_ID}" --arg pid "${EXP_PID}" \
          --arg status "${STATUS}" --argjson rec "$(cat "${HDIR}/run-record.json")" --argjson a "${analysis}" --argjson acted "${acted}" \
          --arg hid "${HID}" --arg at "$(wall)" \
    '{scenario: $sc, arm: $arm, theta: ($theta | tonumber), run_id: (if $run == "" then null else $run end), params_id: $pid,
      verdicts: {harness: $rec.harness_verdicts, loadgen: $rec.loadgen_verdicts}, outcome: ($a.outcome // null),
      validity: ($a.validity // null), injection: ($a.injection // null), acted: $acted, status: $status,
      reasons: $rec.reasons, harness_id: $hid, recorded_at: $at}')"
  echo "${out}" >> "${EVIDENCE}/matrix/${SESSION}.jsonl"
  echo "matrix: ${out}"
  echo "record: ${HDIR#"${REPO_ROOT}"/}/run-record.json$([[ -n "${dest}" && -d "${dest}" ]] && echo "; run folder ${dest#"${REPO_ROOT}"/}")"
  echo "STATUS: ${STATUS}"
}

HV=""
DEST="${EVIDENCE}/runs/${RUN_ID}"
if [[ "${SC_FAULT_COUNT}" == 1 ]]; then
  check fault_applied "$([[ "${FAULT_DONE}" == true ]] && grep -q '^APPLY: DONE' "${HDIR}/fault-apply.txt" && echo true || echo false)" "$(grep -m1 -E '^(APPLY|ERROR)' "${HDIR}/fault-apply.txt" 2>/dev/null || echo 'no output')"
  check target_match "$([[ "${TARGET_OK}" == yes ]] && echo true || echo false)" "netchaos leader ${NC_LEADER:-?}, target ${TARGET}"
  check netem_seen "$([[ -n "${NETEM_SEEN}" ]] && echo true || echo false)" "$(grep -m1 -E '^(netem_seen_wall_ns|netem_seen|watch_lost|result)=' "${HDIR}/netem-seen.txt" 2>/dev/null || echo 'no result')"
  check delete_clean "$([[ "${DELETE_OK}" == yes && "${CHECK_RC}" == 0 ]] && echo true || echo false)" "delete ${DELETE_OK}, netchaos.sh check exit ${CHECK_RC}"
fi
check copied_out "$([[ -d "${DEST}" ]] && grep -q '^== verdicts' "${HDIR}/loadgen-run.out" && echo true || echo false)" "loadgen-run.sh exit ${LG_RC}; run folder $([[ -d "${DEST}" ]] && echo present || echo absent)"
l3="$(verdict_line 'exit check 3:')"; check exit_check_3 "$([[ "${l3}" == *PASS* ]] && echo true || echo false)" "${l3:-absent}"
lm="$(verdict_line 'step 7 check, money conserved:')"; check money_conserved "$([[ "${lm}" == *PASS* ]] && echo true || echo false)" "${lm:-absent}"
check cp_jsonl_fetched "$([[ -s "${DEST}/control-plane.jsonl" ]] && echo true || echo false)" "$(grep -m1 'control plane:' "${HDIR}/loadgen-run.out" | sed 's/^ *//' || echo absent)"
check history_captured "${HIST_OK}" "$(jq 'length' "${PD}/history.json" 2>/dev/null || echo 0) rows"
check cp_back_to_log "${CP_AFTER_OK}" "$(jq -c '.body | {mode, threshold, armed}' "${HDIR}/cp-status-after.json" 2>/dev/null || echo unreadable)"
if [[ "${STATUS}" == ok ]]; then record_and_exit 0; else record_and_exit 1; fi
