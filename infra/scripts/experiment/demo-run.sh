#!/usr/bin/env bash
# One run of the live demo console (demo console plan Sections 5.3 and 6;
# package A4; D361 to D363, D369, D371). The Experiment Control API starts it
# as a child in its own process group; on EKS from the laptop it runs through
# eks-run.sh. It calls the leaf scripts, never scenario-run.sh or
# loadgen-run.sh.
#
#   demo-run.sh --arm reactive|proactive|recommend --scenario slow-then-crash|slow-recovers
#               --dir <repo root>/docs/evidence/demo/<folder>
#               [--designated patroni-N] [--fault-timeout-s 30..180]
#
# Environment: FYP_TARGET=incluster|eks|kind (required). incluster also needs
# FYP_CLUSTER=kind|eks (set by the demo-control chart), which picks the value
# file and the parameter set; FYP_VALUES is ignored. FYP_REPO_ROOT, when set,
# is the repository root (the image's /opt/fyp), and is passed to every leaf.
#
# stdout carries only JSON lines (plan 5.3 item 1), one per line, written at
# once: run_id, phase, milestone, injection, recommendation, report, error. Everything else
# goes to stderr; the leaf scripts' outputs go to files in --dir.
#
# Steps (plan Section 6):
#   preparing    gate 1.1 to 1.3 as scenario-run.sh makes them (no
#                NetworkChaos; no frozen cgroup and no netem on any member;
#                control plane idle in log 1.0 with the target's parameter
#                set; three members, two streaming, no scheduled switchover);
#                1.4 the designated member leads (switchback, then 1.1 to 1.3
#                again); the target is the leader; 1.6 60 s of quiet;
#                db-reset.sh; pre-run-gate.sh; cp-ctl.sh config for the arm
#                (proactive act 0.25, reactive log 1.0, recommend log 0.25). The designated member
#                is the Patroni pod on the us-east-1b node on eks, patroni-0 on
#                kind; --designated overrides. Any failure here: exit 2.
#   warming_up   loadgen start --mode demo --seconds 420 with the scenario
#                file's rate and seed; run_id; cp-ctl.sh arm <run_id>;
#                load_started; then cp-ctl.sh status every 5 s until 6
#                non-stale evaluations since the arm (at most 90 s from the
#                load start).
#   fault_armed  fault_ready; <dir>/inject polled every 0.2 s; none after
#                --fault-timeout-s (default 180): abort, exit 3.
#   observing    fault_pressed; the issuer on the target (freeze-kill.sh
#                --watch-freeze <target> --delay 45 --kill-delay <ttl + 10>,
#                or --watch, --timeout 60), confirmed started; netchaos.sh
#                apply 5 <180|120> (EV_TAG=demo, EV_DIR_NAME=demo/<folder>);
#                injection at the issuer's netem-seen stamp; Patroni /cluster
#                every 1 s through the pods proxy: promotion at the time a new
#                leader is seen.
#   reporting    at injection + 83.041 s: window_closed; loadgen stop
#                (load_stopped); netchaos.sh delete and check; cp-ctl.sh
#                disarm and config log 1.0; the issuer's result
#                (primary_frozen at freeze_wall_ns_before); cp-ctl.sh fetch and
#                the act line (act); patronictl history (promotion again, from
#                the history row); loadgen summary (first_failed_write,
#                first_ack_after_promotion); the outcome (D300); report.
#   resetting    a killed member streams again; switchback to the designated
#                member; 60 s of quiet; exit 0.
#
# The recommend arm (D608 to D611). The control plane only logs, at 0.25. In
# observing, its latest evaluation is read once a second (cp-ctl.sh status, in
# the background); the first one at or after the injection with decision
# would_act raises one recommendation (milestone recommended, at its wall_ns).
# Seen before injection + 35 s it is offered until min(offered + 15 s,
# injection + 35 s); later it is too_late. The API writes approve or decline to
# <dir>/decision, polled every 0.2 s and read once more at the deadline + 0.3 s;
# no file by then: expired, nothing done. approve runs switchover.sh in the
# background under timeout 60, so in its own process group: the API's SIGTERM
# to this group does not reach it. Act is the switchover's own issue time.
# A failed switchover never changes the exit code. The report waits for a
# running switchover, then carries the final recommendation (or null).
#
# Abort (SIGTERM or SIGINT, or the fault timeout): send a pending
# recommendation as expired and wait for a running approved switchover, then
# stop the load, delete the
# NetworkChaos (this run's, then any other demo-delay-* in data; any other
# NetworkChaos is reported and left alone), disarm and config log 1.0, then
# the issuer: freeze-kill.sh cannot cancel a watcher, so the issuer starts
# only just before the apply; after an apply this waits for the freeze and
# the kill. Never a thaw. Then the reset, then exit 3. Each step runs even if
# an earlier one failed; each failure goes to stderr and to an error line.
# A signal while the abort or the reset runs is logged and ignored.
#
# Exit: 0 completed; 1 error (bad arguments included); 2 gate failed;
# 3 aborted.
# Functions run from traps and from the reset (SC2317).
# shellcheck disable=SC2317
set -uo pipefail

MEMBERS="patroni-0 patroni-1 patroni-2"
WINDOW_S="83.041"            # D254, D300: the outcome window
WINDOW_NS=83041000000
LOAD_SECONDS=420             # plan 5.3 item 5: the load stops by itself
QUIET_S=60                   # D312 item 6, correction 3
ISSUER_TIMEOUT_S=60          # the watcher's own limit from the apply
WARMUP_MAX_S=90              # from the load start; 90 + 180 + 60 + 83 < 420
READY_EVALS=6                # D371
EVAL_POLL_S=5
NETEM_WAIT_S=90              # after the apply starts: the netem-seen stamp
ISSUER_END_WAIT_S=120        # after the kill is due: the issuer's exit_code
REJOIN_WAIT_S=150            # a killed member back to streaming
DRAIN_WAIT_S=60              # after loadgen stop: the run idle, its acks on disk (A2: drain up to 45 s)
DESIGNATED_ZONE="us-east-1b" # correction 49.1.3
REC_WINDOW_S=15              # D609: the decision window
REC_LIMIT_S=35               # D609: no offer, and no open window, from injection + this
SWITCH_CAP_S=60              # an approved switchover.sh is ended after this
T=20
# The run ID pattern of cp-ctl.sh:41 (the contract's, events.py:40).
RUN_ID_RE='^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$'

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/.." && pwd)"
SCEN_PY="${HERE}/lib/scenario.py"

# The JSON channel is fd 3; fd 1 goes to stderr, so nothing else reaches stdout.
# SIGPIPE is ignored: if the API dies, a write fails and the run, its cleanup
# and its reset go on (plan 5.3 item 5) instead of the script dying mid-run.
exec 3>&1 1>&2
trap '' PIPE

# ---------------------------------------------------------------- output
now_ns() { date +%s%N; }
iso_ms() { local n="$1"; date -u -d "@${n:0:${#n}-9}.${n:${#n}-9}" +%Y-%m-%dT%H:%M:%S.%3NZ; }
iso_us() { local n="$1"; date -u -d "@${n:0:${#n}-9}.${n:${#n}-9}" +%Y-%m-%dT%H:%M:%S.%6NZ; }
log()    { printf 'demo-run %s %s\n' "$(iso_ms "$(now_ns)")" "$*" >&2; }
emit()   { printf '%s\n' "$1" >&3 2>/dev/null || true; }
emit_phase()     { PHASE="$1"; log "phase ${1}: ${2:-}"; emit "$(jq -cn --arg p "$1" --arg at "$(iso_ms "$(now_ns)")" --arg m "${2:-}" '{type: "phase", phase: $p, at: $at, message: $m}')"; }
emit_milestone() { log "milestone ${1} at ${2}"; emit "$(jq -cn --arg k "$1" --arg at "$2" '{type: "milestone", kind: $k, at: $at}')"; }
emit_error()     { log "ERROR: $*"; emit "$(jq -cn --arg m "$*" '{type: "error", message: $m}')"; }
usage_error()    { emit_error "usage: $* (demo-run.sh --arm reactive|proactive|recommend --scenario slow-then-crash|slow-recovers --dir <repo>/docs/evidence/demo/<folder> [--designated patroni-N] [--fault-timeout-s 30..180])"; exit 1; }

# x OUT script args...: a leaf script with stdout and stderr to <dir>/OUT.
x() { local out="$1"; shift; log "+ ${*} > ${out}"; "${SCRIPTS}/$1" "${@:2}" > "${DIR}/${out}" 2>&1; }
# xg: as x, but only for `xg ... &`: under timeout, in a process group of its
# own, with the JSON channel closed.
xg() { local out="$1"; shift; log "+ ${*} > ${out} (background, at most ${SWITCH_CAP_S} s)"; exec timeout -k 5 "${SWITCH_CAP_S}" "${SCRIPTS}/$1" "${@:2}" > "${DIR}/${out}" 2>&1 3>&-; }
k() { timeout "${T}" kubectl "$@"; }
kv() { [[ -f "$2" ]] || return 0; sed -n "s/^$1=//p" "$2" | tail -n 1; }
# zzz s: sleep that a trapped signal interrupts at once.
zzz() { sleep "$1" & wait $! 2>/dev/null; return 0; }
sleep_until_ns() { local r; r=$(( $1 - $(now_ns) )); (( r > 0 )) || return 0; zzz "$(( r / 1000000000 )).$(printf '%09d' $(( r % 1000000000 )))"; }

# The first TERM/INT trap, set before anything can be written to fd 3 (A5's
# report 4 item 5: a signal before the trap kills bash with no line). Until
# preparing nothing has been started, so it only says so and exits 3; the
# full trap (on_signal, below) replaces it before the preparing line.
early_signal() { emit_phase resetting "aborted: $1 before preparing: nothing started, nothing to reset"; log "exit 3"; exit 3; }
trap 'early_signal SIGTERM' TERM
trap 'early_signal SIGINT' INT

# ---------------------------------------------------------------- arguments
ARM=""; SCEN=""; DIR_ARG=""; DESIGNATED=""; FAULT_TIMEOUT_S=180
while [[ $# -gt 0 ]]; do
  case "$1" in
    --arm|--scenario|--dir|--designated|--fault-timeout-s)
      [[ $# -ge 2 ]] || usage_error "$1 needs a value"
      case "$1" in
        --arm) ARM="$2" ;; --scenario) SCEN="$2" ;; --dir) DIR_ARG="$2" ;;
        --designated) DESIGNATED="$2" ;; --fault-timeout-s) FAULT_TIMEOUT_S="$2" ;;
      esac
      shift 2 ;;
    *) usage_error "unknown argument '$1'" ;;
  esac
done
case "${ARM}" in
  reactive)  MODE=log; THETA=1.0;  THETA_JSON=null ;;
  proactive) MODE=act; THETA=0.25; THETA_JSON=0.25 ;;
  recommend) MODE=log; THETA=0.25; THETA_JSON=0.25 ;;
  *) usage_error "--arm must be reactive or proactive, or recommend" ;;
esac
case "${SCEN}" in slow-then-crash|slow-recovers) ;; *) usage_error "--scenario must be slow-then-crash or slow-recovers" ;; esac
[[ -z "${DESIGNATED}" || " ${MEMBERS} " == *" ${DESIGNATED} "* ]] || usage_error "--designated must be one of ${MEMBERS}"
if ! [[ "${FAULT_TIMEOUT_S}" =~ ^[1-9][0-9]{0,3}$ ]] || (( FAULT_TIMEOUT_S < 30 || FAULT_TIMEOUT_S > 180 )); then
  usage_error "--fault-timeout-s must be a whole number from 30 to 180"
fi
[[ -n "${DIR_ARG}" ]] || usage_error "--dir is required"
for tool in kubectl jq python3 timeout; do command -v "${tool}" >/dev/null || { emit_error "${tool} not found on PATH"; exit 1; }; done

if [[ -n "${FYP_REPO_ROOT:-}" ]]; then
  REPO_ROOT="$(cd "${FYP_REPO_ROOT}" 2>/dev/null && pwd -P)" || { emit_error "FYP_REPO_ROOT ${FYP_REPO_ROOT} is not a folder"; exit 1; }
else
  REPO_ROOT="$(cd "${SCRIPTS}/../.." && pwd -P)"
fi
export FYP_REPO_ROOT="${REPO_ROOT}"
# --dir: an existing folder directly under <repo root>/docs/evidence/demo/.
DEMO_ROOT="${REPO_ROOT}/docs/evidence/demo"
DIR="$(cd "${DIR_ARG}" 2>/dev/null && pwd -P)" || usage_error "--dir ${DIR_ARG} is not an existing folder"
FOLDER="${DIR##*/}"
[[ -d "${DEMO_ROOT}" && "$(cd "${DIR}/.." && pwd -P)" == "$(cd "${DEMO_ROOT}" && pwd -P)" ]] \
  || usage_error "--dir must be a folder directly under ${DEMO_ROOT}/"
[[ "${FOLDER}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || usage_error "--dir's folder name '${FOLDER}' has characters outside A-Z a-z 0-9 . _ -"
[[ ! -e "${DIR}/inject" ]] || usage_error "${DIR}/inject exists before the run: use a fresh folder"
[[ ! -e "${DIR}/decision" ]] || usage_error "${DIR}/decision exists before the run: use a fresh folder"
export EV_TAG=demo EV_DIR_NAME="demo/${FOLDER}"

# ---------------------------------------------------------------- target
TARGET_ENV="${FYP_TARGET:-}"
case "${TARGET_ENV}" in
  incluster)
    # shellcheck source=SCRIPTDIR/../lib/target.sh
    source "${SCRIPTS}/lib/target.sh"
    fyp_incluster_check || { emit_error "FYP_TARGET=incluster refused (see stderr)"; exit 1; }
    case "${FYP_CLUSTER:-}" in kind|eks) CLUSTER_KIND="${FYP_CLUSTER}" ;;
      *) emit_error "FYP_TARGET=incluster needs FYP_CLUSTER=kind or eks, got '${FYP_CLUSTER:-}'"; exit 1 ;; esac ;;
  eks)  CLUSTER_KIND=eks ;;
  kind) CLUSTER_KIND=kind ;;
  *) emit_error "FYP_TARGET must be incluster, eks or kind, got '${TARGET_ENV}'"; exit 1 ;;
esac
WORK="$(umask 077 && mktemp -d)" || { emit_error "mktemp failed"; exit 1; }
trap 'rm -rf "${WORK}"' EXIT
if [[ "${TARGET_ENV}" != incluster ]]; then
  if [[ -z "${KUBECONFIG:-}" ]]; then
    [[ "${TARGET_ENV}" == kind ]] || { emit_error "FYP_TARGET=eks without KUBECONFIG: run this through eks-run.sh"; exit 1; }
    command -v kind >/dev/null || { emit_error "kind not found on PATH (or set KUBECONFIG)"; exit 1; }
    kind get kubeconfig --name fyp > "${WORK}/kubeconfig" || { emit_error "kind get kubeconfig failed"; exit 1; }
    export KUBECONFIG="${WORK}/kubeconfig"
  fi
  SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)" || SERVER=""
  EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
  if [[ "${TARGET_ENV}" == eks ]]; then
    [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || { emit_error "FYP_TARGET=eks but the API server (${SERVER:-none}) is not an EKS endpoint"; exit 1; }
  else
    [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || { emit_error "FYP_TARGET=kind but the context points at an EKS endpoint (${SERVER})"; exit 1; }
  fi
fi
if [[ "${CLUSTER_KIND}" == eks ]]; then VALUES="${REPO_ROOT}/infra/charts/control-plane/values-eks.yaml"
else VALUES="${REPO_ROOT}/infra/charts/control-plane/values-local.yaml"; fi

# The scenario file: the evaluation's numbers (Fe, its duration, the freeze
# delay, the Load Generator's rate and seed).
SC_VARS="$(python3 -I -B "${SCEN_PY}" shell "${HERE}/scenarios/${SCEN}.yaml")" || { emit_error "scenario file ${SCEN}.yaml refused"; exit 1; }
eval "${SC_VARS}"
LAT_MS="${SC_F1_LATENCY_MS}"; DUR_S="${SC_F1_DURATION_S}"
FREEZE_AFTER_S=""; [[ "${SC_F2_TYPE:-}" == freeze-after-netem ]] && FREEZE_AFTER_S="${SC_F2_AFTER_NETEM_S}"
EXP="$(python3 -I -B "${SCEN_PY}" expected-params "${VALUES}")" || { emit_error "could not read the params block of ${VALUES}"; exit 1; }
EXP_PID="$(sed -n 's/^params_id=//p' <<< "${EXP}")"; EXP_SHA="$(sed -n 's/^params_sha256=//p' <<< "${EXP}")"
log "demo-run.sh ${ARM} ${SCEN}, target ${TARGET_ENV} (${CLUSTER_KIND}), dir ${DIR}; Fe ${LAT_MS} ms for ${DUR_S} s; freeze after netem ${FREEZE_AFTER_S:-none}; rate ${SC_RATE} seed ${SC_SEED}; params ${EXP_PID} ${EXP_SHA}"

# ---------------------------------------------------------------- state
PHASE=""; RUN_ID=""; TARGET=""; LEADER=""; KILL_DELAY=""
CONFIG_SET=false; LOAD_MAYBE=false; LOAD_STOPPED=false; ARM_MAYBE=false
ISSUER_KIND=""; ISSUER_LABEL=""; APPLY_MAYBE=false; APPLY_PID=""; RES_PID=""
NC_NAME=""; NC_DONE=false; INJ_NS=""; KILLED=false; FROZEN_SENT=false; IN_CLEANUP=false
LOAD_START_NS=""; LOAD_STOP_NS=""; CLEAN_FAILED=false
PROMO_SEEN=""; PROMO_SEEN_NS=""
# The recommend arm: REC_STATE is empty until a recommendation is raised, then
# the contract's state; REC_SW its switchover field.
REC_STATE=""; REC_RAISED_NS=""; REC_OFFERED_NS=""; REC_DEADLINE_NS=""; REC_DECIDED_NS=""; REC_SCORE=""; REC_SW=""; REC_JSON=null
EVAL_PID=""; EVAL_SEQ=""; EVAL_READ=false
SW_TRIED=false; SW_PREV_PID=""; SW_PID=""; SW_START_NS=""; SW_ACT_SENT=false

# The quiet window's state (scenario.py state-set and quiet): this run's file
# in --dir, seeded from the newest earlier demo run's file (read only).
STATE="${DIR}/demo-run.state"
BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
mono_ns() { python3 -I -c 'import time; print(time.monotonic_ns())'; }
PREV_STATE=""
for f in "${DEMO_ROOT}"/*/demo-run.state; do
  [[ -f "${f}" && "${f}" != "${STATE}" ]] || continue
  [[ -z "${PREV_STATE}" || "${f}" -nt "${PREV_STATE}" ]] && PREV_STATE="${f}"
done
if [[ -n "${PREV_STATE}" && ! -e "${STATE}" ]]; then
  grep -v '^run_id=' "${PREV_STATE}" > "${STATE}" 2>/dev/null || true
  log "quiet window state seeded from ${PREV_STATE#"${REPO_ROOT}"/}"
fi
put_run_id() {
  [[ -n "${RUN_ID}" ]] || return 0
  { grep -v '^run_id=' "${STATE}" 2>/dev/null; echo "run_id=${RUN_ID}"; } > "${WORK}/state.new" && cp "${WORK}/state.new" "${STATE}"
}
mark_change() { # db|config what
  python3 -I -B "${SCEN_PY}" state-set "${STATE}" "$1" "$2" "$(mono_ns)" "$(iso_ms "$(now_ns)")" "${BOOT_ID}" || log "state-set failed"
  put_run_id
}

# ---------------------------------------------------------------- cluster reads
# cluster_read [first-to-skip]: /cluster through the pods proxy into
# ${WORK}/cluster.json, the first member that answers (scenario-run.sh:408-417);
# a member named in $1 is tried last (a frozen member answers nothing).
cluster_read() {
  local m order=""
  for m in ${MEMBERS}; do [[ "${m}" == "${1:-}" ]] || order+=" ${m}"; done
  [[ -z "${1:-}" ]] || order+=" $1"
  for m in ${order}; do
    if timeout "${2:-${T}}" kubectl get --raw "/api/v1/namespaces/data/pods/${m}:8008/proxy/cluster" > "${WORK}/cluster.json" 2>/dev/null \
       && jq -e '.members | type == "array"' "${WORK}/cluster.json" >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}
leader_of() { jq -r '[.members[] | select(.role == "leader") | .name] | if length == 1 then .[0] else "" end' "${WORK}/cluster.json"; }
# leader_watch: /cluster, the target asked last; promotion the first time
# another member leads.
leader_watch() {
  local l
  cluster_read "${TARGET}" 3 || return 0
  l="$(leader_of)"
  if [[ -z "${PROMO_SEEN}" && -n "${l}" && "${l}" != "${TARGET}" ]]; then
    PROMO_SEEN="${l}"; PROMO_SEEN_NS="$(now_ns)"; emit_milestone promotion "$(iso_ms "${PROMO_SEEN_NS}")"; log "/cluster: ${l} leads"
  fi
}
healthy() { # three members, two streaming, no scheduled switchover
  [[ "$(jq '.members | length' "${WORK}/cluster.json")" == 3 && "$(jq '[.members[] | select(.state == "streaming")] | length' "${WORK}/cluster.json")" == 2 \
     && "$(jq -c '.scheduled_switchover // null' "${WORK}/cluster.json")" == null ]]
}
member_back() { # pod: Ready, and streaming in /cluster (scenario-run.sh:651-655)
  [[ "$(k -n data get pod "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == True ]] || return 1
  cluster_read || return 1
  [[ "$(jq -r --arg m "$1" '[.members[] | select(.name == $m) | .state][0] // ""' "${WORK}/cluster.json")" == streaming ]]
}
# The age of the newest patronictl history row on the cluster's clock
# (scenario-run.sh:565-578); empty when unreadable.
history_age() {
  local m; for m in ${LEADER:-} ${MEMBERS}; do
    if k -n data exec "${m}" -c patroni -- sh -c 'date +%s%N; patronictl history -f json' > "${WORK}/hist0.txt" 2>/dev/null; then break; fi
  done
  python3 -I - "${WORK}/hist0.txt" <<'EOF'
import json, sys
from datetime import datetime
try:
    lines = open(sys.argv[1]).read().split("\n", 1)
    now = int(lines[0]); rows = json.loads(lines[1])
    ts = max(datetime.fromisoformat(r["Timestamp"]).timestamp() for r in rows)
    print(f"{now / 1e9 - ts:.1f}")
except Exception:
    print("")
EOF
}
quiet_wait() { # label: 60 s since the last database change (scenario.py quiet)
  local age w
  age="$(history_age)"
  python3 -I -B "${SCEN_PY}" quiet "${QUIET_S}" "${STATE}" "${BOOT_ID}" "$(mono_ns)" "${age}" > "${DIR}/quiet-$1.txt" 2>&1 || return 1
  w="$(kv wait_s "${DIR}/quiet-$1.txt")"; [[ -n "${w}" ]] || return 1
  log "quiet ($1): last database change $(kv db_age_s "${DIR}/quiet-$1.txt") s ago ($(kv db_what "${DIR}/quiet-$1.txt")), last history row $(kv history_age_s "${DIR}/quiet-$1.txt") s ago: wait ${w} s"
  zzz "${w}"
}

# >>> nonstale evaluations (tests/demo-run/run.sh extracts this block)
# The non-stale evaluations in a `cp-ctl.sh status` answer: the control
# plane's body.evaluations (fyp_control_plane/loop.py:77, 123, 141: a Counter
# of every line written, by decision, never reset) without skip_stale (a
# stale signal, D312: such a line is not one of the 6) and action_result (the
# confirm step's line, not an evaluation).
nonstale() { jq '[(.body.evaluations // {}) | to_entries[] | select(.key != "skip_stale" and .key != "action_result") | .value] | add // 0' "$1"; }
# <<< nonstale evaluations

# >>> act line (tests/demo-run/run.sh extracts this block)
# The act time (deviation, A4 conflict 4): the first line of the control
# plane's JSONL with decision "act" whose wall_ns lies between the load start
# and the load stop, timed at its wall_ns. Prints wall_ns, or nothing.
act_wall_ns() { # jsonl start_ns stop_ns
  jq -r --argjson a "$2" --argjson b "$3" 'select(.decision == "act" and (.wall_ns | type) == "number" and .wall_ns >= $a and .wall_ns <= $b) | .wall_ns' "$1" 2>/dev/null | head -n 1
}
# <<< act line

# ---------------------------------------------------------------- the recommend arm (D608 to D611)
rec_emit() { # one recommendation line: the contract's Recommendation as it stands now
  local o=null d=null c=null
  [[ -z "${REC_OFFERED_NS}" ]] || o="\"$(iso_ms "${REC_OFFERED_NS}")\""
  [[ -z "${REC_DEADLINE_NS}" ]] || d="\"$(iso_ms "${REC_DEADLINE_NS}")\""
  [[ -z "${REC_DECIDED_NS}" ]] || c="\"$(iso_ms "${REC_DECIDED_NS}")\""
  REC_JSON="$(jq -cn --arg r "$(iso_ms "${REC_RAISED_NS}")" --argjson o "${o}" --argjson s "${REC_SCORE}" --argjson th "${THETA_JSON}" \
    --argjson d "${d}" --arg st "${REC_STATE}" --argjson c "${c}" --arg sw "${REC_SW}" \
    '{raised_at: $r, offered_at: $o, score: $s, theta: $th, deadline: $d, state: $st, decided_at: $c, switchover: (if $sw == "" then null else $sw end)}')"
  log "recommendation: ${REC_JSON}"
  emit "$(jq -cn --argjson r "${REC_JSON}" '{type: "recommendation", recommendation: $r}')"
}
rec_watch() { # start one background read of the latest evaluation, until the first crossing
  [[ "${ARM}" == recommend && -z "${REC_STATE}" && -n "${INJ_NS}" && -z "${EVAL_PID}" ]] || return 0
  x cp-status-observing.json cp-ctl.sh status &
  EVAL_PID=$!
}
rec_evaluation() { # a finished read: is it the crossing?
  local e=() seq
  mapfile -t e < <(jq -r '.body.last_evaluation // empty | .run_id, .seq, .wall_ns, .decision, .score' "${DIR}/cp-status-observing.json" 2>/dev/null)
  [[ "${#e[@]}" -eq 5 && "${e[0]}" == "${RUN_ID}" && "${e[1]}" =~ ^[0-9]+$ && "${e[2]}" =~ ^[0-9]+$ ]] || { log "no evaluation of ${RUN_ID} in cp-status-observing.json"; return 0; }
  EVAL_READ=true; seq="${e[1]}"
  [[ -z "${EVAL_SEQ}" ]] || (( seq <= EVAL_SEQ + 1 )) || log "evaluations $(( EVAL_SEQ + 1 )) to $(( seq - 1 )) were not seen by the 1 s poll"
  [[ "${seq}" == "${EVAL_SEQ}" ]] || log "evaluation ${seq}: ${e[3]} score ${e[4]}"
  EVAL_SEQ="${seq}"
  # would_act: log mode, not stale, score >= threshold (loop.py:163-168).
  [[ "${e[3]}" == would_act ]] && (( e[2] >= INJ_NS )) || return 0
  local now limit=$(( INJ_NS + REC_LIMIT_S * 1000000000 )) dl
  now="$(now_ns)"; dl=$(( now + REC_WINDOW_S * 1000000000 ))
  REC_RAISED_NS="${e[2]}"; REC_SCORE="${e[4]}"
  if (( REC_RAISED_NS >= limit || now >= limit )); then
    REC_STATE=too_late
  else
    REC_OFFERED_NS="${now}"; REC_DEADLINE_NS=$(( dl < limit ? dl : limit )); REC_STATE=pending
  fi
  emit_milestone recommended "$(iso_ms "${REC_RAISED_NS}")"
  rec_emit
}
rec_decision() { # pending: the decision file, or the end of the window
  local n d=""
  n="$(now_ns)"          # before the read: the read at the limit is the last look
  [[ ! -e "${DIR}/decision" ]] || d="$(head -c 16 "${DIR}/decision" 2>/dev/null)"
  case "${d}" in
    approve) REC_DECIDED_NS="$(now_ns)"; REC_STATE=approved; rec_emit; sw_start ;;
    decline) REC_DECIDED_NS="$(now_ns)"; REC_STATE=declined; rec_emit ;;
    *) (( n >= REC_DEADLINE_NS + 300000000 )) || return 0
       [[ ! -e "${DIR}/decision" ]] || emit_error "the decision file holds neither approve nor decline: nothing done"
       REC_STATE=expired; rec_emit ;;
  esac
}
sw_failed() { REC_SW=failed; emit_error "$1"; rec_emit; }
sw_start() {
  # Not if the leader has already moved: a switchover could lead back to the target.
  leader_watch
  if [[ -n "${PROMO_SEEN}" ]]; then sw_failed "The leader had already changed; no switchover was sent."; return 0; fi
  SW_PREV_PID="$!"; SW_TRIED=true; SW_START_NS="$(now_ns)"
  xg switchover.txt switchover.sh &
  SW_PID=$!
}
sw_act() { # act: the moment switchover.sh sends the request (its host_wall_ns_issue)
  local t
  [[ "${SW_ACT_SENT}" == false ]] || return 0
  t="$(kv host_wall_ns_issue "${DIR}/switchover.txt")"
  [[ "${t}" =~ ^[0-9]{19}$ ]] || return 0
  SW_ACT_SENT=true; emit_milestone act "$(iso_ms "${t}")"
}
sw_step() { # a running approved switchover: its act, and its end
  local rc why=""
  if kill -0 "${SW_PID}" 2>/dev/null; then sw_act; return 0; fi
  wait "${SW_PID}" 2>/dev/null; rc=$?; SW_PID=""
  sw_act
  mark_change db "approved switchover (exit ${rc})"
  if [[ "${rc}" -eq 0 ]]; then
    why="switchover.sh exit 0"
  elif grep -qE '^patronictl returned at .*, exit 0, ' "${DIR}/switchover.txt" 2>/dev/null; then
    # It also waits for the old leader to stream, which a freeze can prevent.
    [[ -n "${PROMO_SEEN}" ]] || leader_watch
    if [[ -n "${PROMO_SEEN}" ]] && (( PROMO_SEEN_NS < SW_START_NS + SWITCH_CAP_S * 1000000000 )); then
      why="patronictl returned 0 and ${PROMO_SEEN} leads (switchover.sh exit ${rc})"
    fi
  fi
  if [[ -z "${why}" ]]; then sw_failed "the approved switchover failed: switchover.sh exit ${rc} (see switchover.txt)"; return 0; fi
  log "switchover ok: ${why}"
  REC_SW=ok; rec_emit
}
rec_step() {
  if [[ -n "${EVAL_PID}" ]] && ! kill -0 "${EVAL_PID}" 2>/dev/null; then
    wait "${EVAL_PID}" 2>/dev/null; EVAL_PID=""
    rec_evaluation
  fi
  [[ "${REC_STATE}" != pending ]] || rec_decision
  [[ -z "${SW_PID}" ]] || sw_step
}
rec_until() { # ns: instead of sleep_until_ns; steps every 0.2 s while something is open
  local n s
  while :; do
    rec_step
    n="$(now_ns)"; (( n < $1 )) || return 0
    s="$1"
    if [[ -n "${EVAL_PID}${SW_PID}" || "${REC_STATE}" == pending ]] && (( n + 200000000 < s )); then s=$(( n + 200000000 )); fi
    sleep_until_ns "${s}"
  done
}
rec_settle() { # before the history is read, and first in the cleanup: nothing left open
  [[ "${ARM}" == recommend ]] || return 0
  if [[ -n "${EVAL_PID}" ]]; then wait "${EVAL_PID}" 2>/dev/null; EVAL_PID=""; fi
  if [[ "${REC_STATE}" == pending ]]; then REC_STATE=expired; rec_emit; fi
  [[ "${REC_STATE}" == approved && -z "${REC_SW}" ]] || return 0
  # A signal between the start and SW_PID=$! leaves only $!.
  if [[ "${SW_TRIED}" == true && -z "${SW_PID}" && "$!" != "${SW_PREV_PID}" ]]; then SW_PID="$!"; fi
  if [[ -z "${SW_PID}" ]]; then sw_failed "the run stopped before the approved switchover was sent"; return 0; fi
  log "waiting for the approved switchover (at most ${SWITCH_CAP_S} s from its start)"
  local next=0
  while [[ -n "${SW_PID}" ]]; do
    if [[ -z "${PROMO_SEEN}" ]] && (( $(now_ns) >= next )); then leader_watch; next=$(( $(now_ns) + 1000000000 )); fi
    sw_step
    [[ -z "${SW_PID}" ]] || zzz 0.2
  done
}

# ---------------------------------------------------------------- cleanup steps
stop_load() {
  [[ "${LOAD_MAYBE}" == true && "${LOAD_STOPPED}" == false ]] || return 0
  log "+ kubectl -n experiment exec loadgen-0 -- loadgen stop"
  if k -n experiment exec loadgen-0 -- loadgen stop > "${DIR}/loadgen-stop.txt" 2>&1; then
    LOAD_STOPPED=true; LOAD_STOP_NS="$(now_ns)"; emit_milestone load_stopped "$(iso_ms "${LOAD_STOP_NS}")"; return 0
  fi
  if k -n experiment exec loadgen-0 -- loadgen status > "${DIR}/loadgen-status-after.json" 2>&1 \
     && [[ "$(jq -r '.state // ""' "${DIR}/loadgen-status-after.json" 2>/dev/null)" == idle ]]; then
    LOAD_STOPPED=true; LOAD_STOP_NS="$(now_ns)"; log "loadgen stop refused but the Load Generator is idle"; return 0
  fi
  emit_error "loadgen stop failed and the Load Generator is not idle (see loadgen-stop.txt); it stops by itself ${LOAD_SECONDS} s after its start"
  return 1
}
nc_clean() { # delete this run's NetworkChaos, then any other demo-delay-* in data; report the rest
  [[ "${APPLY_MAYBE}" == true && "${NC_DONE}" == false ]] || return 0
  local rc=0 line ns name
  [[ -n "${NC_NAME}" ]] || NC_NAME="$(kv name "${DIR}/fault-apply.txt")"
  if [[ -n "${NC_NAME}" ]]; then
    x fault-delete.txt netchaos.sh delete "${NC_NAME}"
    grep -q '^DELETE: CLEAN' "${DIR}/fault-delete.txt" || { emit_error "netchaos.sh delete ${NC_NAME} was not clean (see fault-delete.txt)"; rc=1; }
    mark_change db "fault delete"
  fi
  if ! x netchaos-check-after.txt netchaos.sh check; then
    while read -r line; do
      ns="${line%%/*}"; name="${line#*/}"; name="${name%% *}"
      if [[ "${ns}" == data && "${name}" == demo-delay-* ]]; then
        x "fault-delete-${name}.txt" netchaos.sh delete "${name}"
        grep -q '^DELETE: CLEAN' "${DIR}/fault-delete-${name}.txt" || { emit_error "netchaos.sh delete ${name} was not clean"; rc=1; }
        mark_change db "fault delete"
      else
        emit_error "NetworkChaos ${ns}/${name} is not a demo fault: left alone"; rc=1
      fi
    done < <(sed -n 's/^  \([a-z0-9-]*\/[^ ]*\) action .*/\1/p' "${DIR}/netchaos-check-after.txt")
    x netchaos-check-final.txt netchaos.sh check || { emit_error "a NetworkChaos remains (see netchaos-check-final.txt)"; rc=1; }
  fi
  NC_DONE=true
  return "${rc}"
}
cp_back() { # disarm, then log 1.0, read back
  local rc=0
  if [[ "${ARM_MAYBE}" == true ]]; then
    if ! x cp-disarm.json cp-ctl.sh disarm; then
      x cp-status-disarm.json cp-ctl.sh status
      [[ "$(jq -r '.body.armed' "${DIR}/cp-status-disarm.json" 2>/dev/null)" == false ]] || { emit_error "cp-ctl.sh disarm failed (see cp-disarm.json)"; rc=1; }
    fi
    ARM_MAYBE=false
  fi
  [[ "${CONFIG_SET}" == true ]] || return "${rc}"
  if x cp-config-after.json cp-ctl.sh config log 1.0 && x cp-status-after.json cp-ctl.sh status \
     && [[ "$(jq -r '.body.mode' "${DIR}/cp-status-after.json")" == log && "$(jq -r '.body.armed' "${DIR}/cp-status-after.json")" == false ]] \
     && python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == 1.0 else 1)' "$(jq -r '.body.threshold' "${DIR}/cp-status-after.json")" 2>/dev/null; then
    CONFIG_SET=false; mark_change config "config log 1.0"
  else
    emit_error "the control plane is not back in log 1.0 idle (see cp-config-after.json, cp-status-after.json)"; rc=1
  fi
  return "${rc}"
}
read_result() { x issuer.txt freeze-kill.sh --result "${ISSUER_LABEL}" "${TARGET}"; }
frozen_milestone() {
  local f; f="$(kv freeze_wall_ns_before "${DIR}/issuer.txt")"
  if [[ -n "${f}" && "${FROZEN_SENT}" == false ]]; then FROZEN_SENT=true; emit_milestone primary_frozen "$(iso_ms "${f}")"; fi
  [[ -z "$(kv kill_wall_ns_before "${DIR}/issuer.txt")" ]] || KILLED=true
}
issuer_settle() { # watch-freeze after an apply: wait for its exit_code (the freeze and the kill); never a thaw
  [[ -n "${ISSUER_KIND}" ]] || return 0
  if [[ "${ISSUER_KIND}" == watch || "${APPLY_MAYBE}" == false ]]; then
    read_result; return 0      # a plain watcher never freezes; with no apply, no netem: it times out
  fi
  local due end
  due="$(now_ns)"
  [[ -z "${INJ_NS}" ]] || due=$(( INJ_NS + (FREEZE_AFTER_S + KILL_DELAY) * 1000000000 ))
  end=$(( due + ISSUER_END_WAIT_S * 1000000000 ))
  [[ -n "${INJ_NS}" ]] || end=$(( $(now_ns) + (ISSUER_TIMEOUT_S + FREEZE_AFTER_S + KILL_DELAY + ISSUER_END_WAIT_S) * 1000000000 ))
  while :; do
    read_result
    frozen_milestone
    grep -q '^exit_code=' "${DIR}/issuer.txt" && break
    (( $(now_ns) < end )) || { emit_error "the issuer ${ISSUER_LABEL} has not finished (no exit_code=); never thawed: check freeze-kill.sh --result ${ISSUER_LABEL} ${TARGET}"; return 1; }
    zzz 5
  done
  log "issuer: $(grep -E '^(netem_seen_wall_ns|role_at_freeze|freeze_wall_ns_before|kill_wall_ns_before|freeze_skipped|exit_code)=' "${DIR}/issuer.txt" | tr '\n' ' ')"
  return 0
}
# The reset: a killed member streams again; three members, two streaming;
# switchback to the designated member; 60 s of quiet.
reset_steps() {
  local rc=0 end s
  if [[ "${KILLED}" == true && -n "${TARGET}" ]]; then
    end=$(( $(now_ns) + REJOIN_WAIT_S * 1000000000 ))
    until member_back "${TARGET}"; do
      (( $(now_ns) < end )) || { emit_error "${TARGET} not streaming ${REJOIN_WAIT_S} s after the kill"; rc=1; break; }
      zzz 5
    done
    [[ "${rc}" -ne 0 ]] || mark_change db "kill of ${TARGET} (back)"
  fi
  end=$(( $(now_ns) + REJOIN_WAIT_S * 1000000000 ))
  until cluster_read && healthy; do
    (( $(now_ns) < end )) || { emit_error "Patroni not three members with two streaming after ${REJOIN_WAIT_S} s"; return 1; }
    zzz 5
  done
  LEADER="$(leader_of)"
  if [[ -n "${DESIGNATED}" && "${LEADER}" != "${DESIGNATED}" ]]; then
    x reset-switchover.txt switchover.sh --candidate "${DESIGNATED}"; s=$?
    mark_change db "switchover to ${DESIGNATED}"
    [[ "${s}" -eq 0 ]] || { emit_error "switchback to ${DESIGNATED} failed (see reset-switchover.txt)"; rc=1; }
  fi
  quiet_wait reset || { emit_error "the quiet window could not be computed"; rc=1; }
  return "${rc}"
}
# cleanup_and_reset why exit_code: every step runs whatever the one before did.
cleanup_and_reset() {
  IN_CLEANUP=true
  # A background apply or result read is waited for, never killed: killing
  # the subshell would leave its netchaos.sh running beside the cleanup. Both
  # are bounded (kubectl under timeout 20; the apply's record poll 30 s).
  local p
  for p in ${APPLY_PID} ${RES_PID}; do wait "${p}" 2>/dev/null; done
  APPLY_PID=""; RES_PID=""
  emit_phase resetting "$1"
  rec_settle
  stop_load   || CLEAN_FAILED=true
  nc_clean    || CLEAN_FAILED=true
  cp_back     || CLEAN_FAILED=true
  issuer_settle || CLEAN_FAILED=true
  reset_steps || CLEAN_FAILED=true
  log "exit $2 ($1)"
  exit "$2"
}
abort_run() { log "ABORT: $*"; cleanup_and_reset "aborted: $*" 3; }
fail_run()  { emit_error "$*"; cleanup_and_reset "error: $*" 1; }
on_signal() {
  if [[ "${IN_CLEANUP}" == true ]]; then log "$1 received during the abort or the reset: ignored"; return 0; fi
  abort_run "$1 in phase ${PHASE:-start}"
}
trap 'on_signal SIGTERM' TERM
trap 'on_signal SIGINT' INT

gate_fail() {
  emit_error "gate failed: $*"
  [[ "${CONFIG_SET}" == false ]] || cp_back || true
  log "exit 2"
  exit 2
}

# ---------------------------------------------------------------- 1. preparing
emit_phase preparing "gate, designated leader, quiet, reset, control plane ${MODE} ${THETA}"
# 1.1 to 1.3 (scenario-run.sh:419-468).
gate_items() { # pass
  local m rc bad="" netem="" st="${DIR}/gate-$1-cp-status.json" got armed mode thr pid sha why=""
  x "gate-$1-netchaos-check.txt" netchaos.sh check; rc=$?
  [[ "${rc}" -eq 0 ]] || gate_fail "1.1 netchaos.sh check exit ${rc} (a NetworkChaos exists or the read failed)"
  for m in ${MEMBERS}; do
    x "gate-$1-fk-check-${m}.txt" freeze-kill.sh --check "${m}"; rc=$?
    grep -qx 'CHECK: PASS' "${DIR}/gate-$1-fk-check-${m}.txt" || bad+=" ${m}($(grep -m1 '^CHECK: FAIL' "${DIR}/gate-$1-fk-check-${m}.txt" || echo "exit ${rc}"))"
    x "gate-$1-qdisc-${m}.txt" netchaos.sh qdisc "${m}"; rc=$?
    grep -qx 'netem=no' "${DIR}/gate-$1-qdisc-${m}.txt" || netem+=" ${m}($(grep -m1 '^netem=' "${DIR}/gate-$1-qdisc-${m}.txt" || echo "read exit ${rc}"))"
  done
  [[ -z "${bad}" ]] || gate_fail "1.1 a frozen cgroup or a failed check:${bad}"
  [[ -z "${netem}" ]] || gate_fail "1.1 netem left on a member:${netem}"
  x "gate-$1-cp-status.json" cp-ctl.sh status || gate_fail "1.2 cp-ctl.sh status failed"
  got="$(python3 -I -B "${SCEN_PY}" status-params "${st}")" || gate_fail "1.2 no params in the control plane status"
  armed="$(jq -r '.body.armed' "${st}")"; mode="$(jq -r '.body.mode' "${st}")"; thr="$(jq -r '.body.threshold' "${st}")"
  pid="$(sed -n 's/^params_id=//p' <<< "${got}")"; sha="$(sed -n 's/^params_sha256=//p' <<< "${got}")"
  [[ "${armed}" == false ]] || why+=" armed ${armed};"
  [[ "${mode}" == log ]] || why+=" mode ${mode};"
  python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == 1.0 else 1)' "${thr}" 2>/dev/null || why+=" threshold ${thr};"
  [[ "${pid}" == "${EXP_PID}" ]] || why+=" params_id ${pid} (want ${EXP_PID});"
  [[ "${sha}" == "${EXP_SHA}" ]] || why+=" params sha256 ${sha} (want ${EXP_SHA});"
  [[ -z "${why}" ]] || gate_fail "1.2${why}"
  cluster_read || gate_fail "1.3 no member answered /cluster"
  cp "${WORK}/cluster.json" "${DIR}/gate-$1-cluster.json"
  healthy || gate_fail "1.3 /cluster: $(jq -c '{members: (.members | length), streaming: ([.members[] | select(.state == "streaming")] | length), scheduled_switchover: (.scheduled_switchover // null)}' "${WORK}/cluster.json")"
  LEADER="$(leader_of)"
  log "gate $1: 1.1 to 1.3 PASS; leader ${LEADER:-none}"
}
gate_items a
# The designated member (plan 6 rule 1): --designated; else the member on the
# us-east-1b node on eks; patroni-0 on kind.
if [[ -z "${DESIGNATED}" ]]; then
  if [[ "${CLUSTER_KIND}" == eks ]]; then
    for m in ${MEMBERS}; do
      node="$(k -n data get pod "${m}" -o jsonpath='{.spec.nodeName}' 2>/dev/null)" || node=""
      zone=""; [[ -z "${node}" ]] || zone="$(k get node "${node}" -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}' 2>/dev/null)" || zone=""
      echo "${m} ${node:-?} ${zone:-?}"
    done > "${DIR}/designated.txt"
    DESIGNATED="$(awk -v z="${DESIGNATED_ZONE}" '$3 == z {print $1}' "${DIR}/designated.txt")"
    [[ "${DESIGNATED}" =~ ^patroni-[0-9]+$ ]] || gate_fail "no single Patroni member on a ${DESIGNATED_ZONE} node: $(tr '\n' ';' < "${DIR}/designated.txt")"
  else
    DESIGNATED=patroni-0
  fi
fi
log "designated member ${DESIGNATED}"
# 1.4 (scenario-run.sh:489-501).
if [[ "${LEADER}" != "${DESIGNATED}" ]]; then
  x gate-switchover.txt switchover.sh --candidate "${DESIGNATED}"; rc=$?
  mark_change db "switchover to ${DESIGNATED}"
  [[ "${rc}" -eq 0 ]] || gate_fail "1.4 the switchover to ${DESIGNATED} failed (see gate-switchover.txt)"
  gate_items b
fi
[[ "${LEADER}" == "${DESIGNATED}" ]] || gate_fail "1.4 leader ${LEADER:-none}, want ${DESIGNATED}"
TARGET="${LEADER}"
# The kill delay (scenario-run.sh:524-534): ttl + 10 from Patroni /config.
if [[ -n "${FREEZE_AFTER_S}" ]]; then
  TTL=""
  for m in ${MEMBERS}; do
    if k get --raw "/api/v1/namespaces/data/pods/${m}:8008/proxy/config" > "${WORK}/pconfig.json" 2>/dev/null; then
      TTL="$(jq -r '.ttl // ""' "${WORK}/pconfig.json")"; break
    fi
  done
  [[ "${TTL}" =~ ^[0-9]+$ ]] || gate_fail "Patroni /config has no ttl (run patroni-config.sh)"
  KILL_DELAY=$(( TTL + 10 ))
fi
log "target ${TARGET}; kill delay ${KILL_DELAY:-none}"
# 1.6 (scenario-run.sh:564-584), then db-reset.sh, pre-run-gate.sh (1.5).
quiet_wait gate || gate_fail "1.6 the quiet window could not be computed"
x db-reset.txt db-reset.sh || gate_fail "db-reset.sh failed (see db-reset.txt)"
x gate-pre-run-gate.txt pre-run-gate.sh || gate_fail "1.5 pre-run-gate.sh failed (see gate-pre-run-gate.txt)"
# Step 3 (scenario-run.sh:544-552): the arm's config, read back.
CONFIG_SET=true
x cp-config.json cp-ctl.sh config "${MODE}" "${THETA}" || fail_run "cp-ctl.sh config ${MODE} ${THETA} failed (see cp-config.json)"
mark_change config "config ${MODE} ${THETA}"
x cp-status-configured.json cp-ctl.sh status || fail_run "cp-ctl.sh status after the config failed"
if ! { [[ "$(jq -r '.body.mode' "${DIR}/cp-status-configured.json")" == "${MODE}" && "$(jq -r '.body.armed' "${DIR}/cp-status-configured.json")" == false ]] \
       && python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == float(sys.argv[2]) else 1)' "$(jq -r '.body.threshold' "${DIR}/cp-status-configured.json")" "${THETA}"; }; then
  fail_run "the control plane status after the config does not show ${MODE} ${THETA}, idle"
fi

# ---------------------------------------------------------------- 2. warming_up
emit_phase warming_up "loadgen start --mode demo --seconds ${LOAD_SECONDS}; arm; ${READY_EVALS} non-stale evaluations"
LOAD_MAYBE=true
LOAD_START_NS="$(now_ns)"
log "+ kubectl -n experiment exec loadgen-0 -- loadgen start --mode demo --seconds ${LOAD_SECONDS} --rate ${SC_RATE} --seed ${SC_SEED} --scenario steady"
k -n experiment exec loadgen-0 -- loadgen start --mode demo --seconds "${LOAD_SECONDS}" --rate "${SC_RATE}" --seed "${SC_SEED}" --scenario steady \
  > "${DIR}/loadgen-start.txt" 2> "${DIR}/loadgen-start.err" || fail_run "loadgen start failed: $(head -c 300 "${DIR}/loadgen-start.err")"
RUN_ID="$(head -n 1 "${DIR}/loadgen-start.txt" | tr -d '[:space:]')"
[[ "${RUN_ID}" =~ ${RUN_ID_RE} ]] || fail_run "loadgen start gave an unexpected run ID: '${RUN_ID}'"
LOAD_UP_NS="$(now_ns)"
emit "$(jq -cn --arg r "${RUN_ID}" '{type: "run_id", run_id: $r}')"
put_run_id
ARM_MAYBE=true
x cp-arm.json cp-ctl.sh arm "${RUN_ID}" || fail_run "cp-ctl.sh arm ${RUN_ID} failed (see cp-arm.json)"
x cp-status-armed.json cp-ctl.sh status || fail_run "cp-ctl.sh status after the arm failed"
[[ "$(jq -r '.body.run_id' "${DIR}/cp-status-armed.json")" == "${RUN_ID}" && "$(jq -r '.body.armed' "${DIR}/cp-status-armed.json")" == true ]] \
  || fail_run "the status after the arm does not show ${RUN_ID} armed"
EV0="$(nonstale "${DIR}/cp-status-armed.json")"
emit_milestone load_started "$(iso_ms "${LOAD_UP_NS}")"
end=$(( LOAD_START_NS + WARMUP_MAX_S * 1000000000 ))
n=0
while :; do
  zzz "${EVAL_POLL_S}"
  if x cp-status-warmup.json cp-ctl.sh status; then
    [[ "$(jq -r '.body.run_id' "${DIR}/cp-status-warmup.json")" == "${RUN_ID}" ]] || fail_run "the control plane is no longer armed for ${RUN_ID}"
    n=$(( $(nonstale "${DIR}/cp-status-warmup.json") - EV0 ))
    log "warm-up: ${n} non-stale evaluations since the arm"
    (( n >= READY_EVALS )) && break
  fi
  (( $(now_ns) < end )) || fail_run "only ${n} non-stale evaluations ${WARMUP_MAX_S} s after the load start"
done

# ---------------------------------------------------------------- 3. fault_armed
emit_phase fault_armed "${n} non-stale evaluations since the arm; waiting for ${DIR#"${REPO_ROOT}"/}/inject, up to ${FAULT_TIMEOUT_S} s"
READY_NS="$(now_ns)"
emit_milestone fault_ready "$(iso_ms "${READY_NS}")"
deadline=$(( READY_NS + FAULT_TIMEOUT_S * 1000000000 ))
until [[ -e "${DIR}/inject" ]]; do
  if (( $(now_ns) >= deadline )); then
    # The API takes a press until its own fault_ready + timeout, so one can
    # land between the check above and this one: look once more.
    [[ -e "${DIR}/inject" ]] && { log "inject found at the deadline: pressed"; break; }
    abort_run "Inject fault not pressed within ${FAULT_TIMEOUT_S} s"
  fi
  zzz 0.2
done
PRESSED_NS="$(now_ns)"

# ---------------------------------------------------------------- 4. observing
emit_phase observing "issuer on ${TARGET}; Fe ${LAT_MS} ms for ${DUR_S} s; window ${WINDOW_S} s from netem-seen"
emit_milestone fault_pressed "$(iso_ms "${PRESSED_NS}")"
ISSUER_LABEL="d$(printf '%s' "${RUN_ID}" | tr -d 'rTZ-' | cut -c1-14)-${RUN_ID: -4}"
if [[ -n "${FREEZE_AFTER_S}" ]]; then
  ISSUER_KIND=watch-freeze
  x issuer-start.txt freeze-kill.sh --watch-freeze "${TARGET}" --delay "${FREEZE_AFTER_S}" --kill-delay "${KILL_DELAY}" \
    --timeout "${ISSUER_TIMEOUT_S}" --label "${ISSUER_LABEL}"
  grep -qx 'WATCH-FREEZE: OK' "${DIR}/issuer-start.txt" || fail_run "the watch-freeze issuer did not start (see issuer-start.txt); nothing applied"
else
  ISSUER_KIND=watch
  x issuer-start.txt freeze-kill.sh --watch "${TARGET}" --timeout "${ISSUER_TIMEOUT_S}" --label "${ISSUER_LABEL}"
  grep -qx 'WATCH: OK' "${DIR}/issuer-start.txt" || fail_run "the watcher did not start (see issuer-start.txt); nothing applied"
fi
APPLY_MAYBE=true
APPLY_NS="$(now_ns)"
x fault-apply.txt netchaos.sh apply "${LAT_MS}" "${DUR_S}" &
APPLY_PID=$!
mark_change db "fault apply"
APPLY_RC=""
while :; do
  tick="$(now_ns)"
  if [[ -n "${APPLY_PID}" ]] && ! kill -0 "${APPLY_PID}" 2>/dev/null; then
    wait "${APPLY_PID}"; APPLY_RC=$?; APPLY_PID=""
    NC_NAME="$(kv name "${DIR}/fault-apply.txt")"
    if [[ "${APPLY_RC}" -ne 0 ]] || ! grep -q '^APPLY: DONE' "${DIR}/fault-apply.txt"; then
      fail_run "netchaos.sh apply exit ${APPLY_RC} (see fault-apply.txt)"
    fi
    [[ "$(kv leader "${DIR}/fault-apply.txt")" == "${TARGET}" ]] || fail_run "netchaos.sh applied to $(kv leader "${DIR}/fault-apply.txt"), the target is ${TARGET}"
    log "fault on ${TARGET}: $(grep -m1 '^injected_at=' "${DIR}/fault-apply.txt")"
  fi
  if [[ -z "${INJ_NS}" ]]; then
    if [[ -n "${RES_PID}" ]] && ! kill -0 "${RES_PID}" 2>/dev/null; then
      wait "${RES_PID}" 2>/dev/null; RES_PID=""
      cp "${WORK}/result.txt" "${DIR}/issuer.txt" 2>/dev/null
      INJ_NS="$(kv netem_seen_wall_ns "${DIR}/issuer.txt")"
      if [[ -n "${INJ_NS}" ]]; then
        emit "$(jq -cn --arg at "$(iso_ms "${INJ_NS}")" '{type: "injection", at: $at}')"
        log "injection (netem-seen) $(iso_us "${INJ_NS}")"
      elif grep -q '^exit_code=' "${DIR}/issuer.txt"; then
        fail_run "the issuer ended without a netem-seen stamp: $(grep -E '^(netem_seen|watch_lost|freeze_skipped|exit_code)=' "${DIR}/issuer.txt" | tr '\n' ' ')"
      fi
    fi
    if [[ -z "${INJ_NS}" && -z "${RES_PID}" ]]; then
      log "+ freeze-kill.sh --result ${ISSUER_LABEL} ${TARGET} (background)"
      "${SCRIPTS}/freeze-kill.sh" --result "${ISSUER_LABEL}" "${TARGET}" > "${WORK}/result.txt" 2>&1 &
      RES_PID=$!
    fi
    (( tick < APPLY_NS + NETEM_WAIT_S * 1000000000 )) || fail_run "no netem-seen stamp ${NETEM_WAIT_S} s after the apply"
  fi
  rec_watch
  leader_watch
  if [[ -n "${INJ_NS}" && -z "${APPLY_PID}" ]] && (( $(now_ns) >= INJ_NS + WINDOW_NS )); then break; fi
  next=$(( tick + 1000000000 ))
  [[ -z "${INJ_NS}" ]] || (( next <= INJ_NS + WINDOW_NS )) || next=$(( INJ_NS + WINDOW_NS ))
  if [[ "${ARM}" == recommend ]]; then rec_until "${next}"; else sleep_until_ns "${next}"; fi
done

# ---------------------------------------------------------------- 5. reporting
emit_phase reporting "window closed; stopping the load; reading the evidence"
WIN_END_NS=$(( INJ_NS + WINDOW_NS ))
emit_milestone window_closed "$(iso_ms "${WIN_END_NS}")"
stop_load || CLEAN_FAILED=true
nc_clean || CLEAN_FAILED=true
cp_back || CLEAN_FAILED=true
issuer_settle || CLEAN_FAILED=true
[[ -n "${LOAD_STOP_NS}" ]] || LOAD_STOP_NS="$(now_ns)"
# The act (deviation, conflict 4): cp-ctl.sh fetch, then the first act line
# inside the load.
ACT_NS=""
if [[ "${ARM}" == recommend ]]; then
  # Log mode writes no act line: the act is the approved switchover's own. The
  # evaluations are fetched as evidence.
  x cp-fetch.txt cp-ctl.sh fetch "${RUN_ID}" "${DIR}/control-plane.jsonl" || emit_error "cp-ctl.sh fetch ${RUN_ID} failed (see cp-fetch.txt)"
  rec_settle
  [[ -n "${REC_STATE}" || "${EVAL_READ}" == true ]] || emit_error "no evaluation could be read in the window: no recommendation was possible"
elif x cp-fetch.txt cp-ctl.sh fetch "${RUN_ID}" "${DIR}/control-plane.jsonl"; then
  ACT_NS="$(act_wall_ns "${DIR}/control-plane.jsonl" "${LOAD_START_NS}" "${LOAD_STOP_NS}")"
  [[ -z "${ACT_NS}" ]] || emit_milestone act "$(iso_ms "${ACT_NS}")"
else
  emit_error "cp-ctl.sh fetch ${RUN_ID} failed (see cp-fetch.txt): no act time"
fi
# The promotion (D300): the first patronictl history row inside
# [injection, injection + 83.041 s] whose new leader is not the target.
HIST_OK=false
cluster_read && LEADER="$(leader_of)"
for m in ${LEADER:-} ${MEMBERS}; do
  if k -n data exec "${m}" -c patroni -- patronictl history -f json > "${DIR}/history.json" 2> "${DIR}/history.err"; then HIST_OK=true; break; fi
done
PROMO_NS=""; PROMOTED=""
if [[ "${HIST_OK}" == true ]]; then
  read -r PROMO_NS PROMOTED < <(python3 -I - "${DIR}/history.json" "${INJ_NS}" "${WINDOW_NS}" "${TARGET}" <<'EOF'
import json, sys
from datetime import datetime
rows = json.load(open(sys.argv[1]))
lo = int(sys.argv[2]); hi = lo + int(sys.argv[3]); lead = sys.argv[4]
found = []
for r in rows if isinstance(rows, list) else []:
    ts, nl = r.get("Timestamp"), r.get("New Leader")
    if not ts or not nl or nl == lead:
        continue
    ns = round(datetime.fromisoformat(ts).timestamp() * 1e6) * 1000
    if lo <= ns <= hi:
        found.append((ns, nl))
if found:
    ns, nl = min(found)
    print(ns, nl)
EOF
  ) || true
else
  emit_error "patronictl history unreadable on every member: the promotion comes from /cluster (${PROMO_SEEN:-none})"
  PROMOTED="${PROMO_SEEN}"
fi
[[ -z "${PROMO_NS}" ]] || emit_milestone promotion "$(iso_ms "${PROMO_NS}")"
# The live estimate: loadgen summary inside the pod (plan 7 item 3), once
# the run has ended: after loadgen stop the open requests drain (up to 45 s,
# A2's report 4.1) and summary counts only what is on disk.
end=$(( $(now_ns) + DRAIN_WAIT_S * 1000000000 ))
until k -n experiment exec loadgen-0 -- loadgen status > "${DIR}/loadgen-status-end.json" 2>/dev/null \
      && [[ "$(jq -r '.state // ""' "${DIR}/loadgen-status-end.json")" == idle && "$(jq -r '.last_run_id // ""' "${DIR}/loadgen-status-end.json")" == "${RUN_ID}" ]]; do
  (( $(now_ns) < end )) || { emit_error "run ${RUN_ID} not ended ${DRAIN_WAIT_S} s after loadgen stop: summary counts only the acks on disk"; break; }
  zzz 2
done
PROMO_ARG=none; [[ -z "${PROMO_NS}" ]] || PROMO_ARG="$(iso_us "${PROMO_NS}")"
log "+ kubectl -n experiment exec loadgen-0 -- loadgen summary --run ${RUN_ID} --from $(iso_us "${INJ_NS}") --promotion ${PROMO_ARG}"
if ! k -n experiment exec loadgen-0 -- loadgen summary --run "${RUN_ID}" --from "$(iso_us "${INJ_NS}")" --promotion "${PROMO_ARG}" \
       > "${DIR}/summary.json" 2> "${DIR}/summary.err" \
   || ! jq -e '.failed_transfers | type == "number"' "${DIR}/summary.json" >/dev/null 2>&1; then
  fail_run "loadgen summary failed (see summary.json, summary.err)"
fi
norm() { # an ISO time or null -> ISO with milliseconds, or null
  python3 -I -c 'import sys
from datetime import datetime, timezone
v = sys.argv[1]
if v in ("", "null"): print("null"); sys.exit()
d = datetime.fromisoformat(v).astimezone(timezone.utc)
print(d.strftime("%Y-%m-%dT%H:%M:%S.") + f"{d.microsecond // 1000:03d}Z")' "$1"
}
FF="$(norm "$(jq -r '.first_failed_at // "null"' "${DIR}/summary.json")")" || fail_run "summary first_failed_at unreadable"
FA="$(norm "$(jq -r '.first_ack_after_promotion_at // "null"' "${DIR}/summary.json")")" || fail_run "summary first_ack_after_promotion_at unreadable"
# A2's report 3 item 3: summary copies the analysis, so first_failed_at can be
# a run-end cancellation (loadgen stop at injection + 83.041 s) and
# mttr_estimate_s null or negative. The two milestones go out only with an
# MTTR >= 0 (as C1's ghosts); otherwise first_failed_at only when transfers
# failed, mttr null, first_ack_after_promotion_at as summary gives it.
MTTR="$(jq -c 'if (.mttr_estimate_s | type) == "number" and .mttr_estimate_s >= 0 then .mttr_estimate_s else null end' "${DIR}/summary.json")"
NFAIL="$(jq -r '.failed_transfers' "${DIR}/summary.json")"
if [[ "${MTTR}" != null ]]; then
  [[ "${FF}" == null ]] || emit_milestone first_failed_write "${FF}"
  [[ "${FA}" == null ]] || emit_milestone first_ack_after_promotion "${FA}"
else
  log "summary: no MTTR (mttr_estimate_s $(jq -c '.mttr_estimate_s' "${DIR}/summary.json"), failed_transfers ${NFAIL}): no first_failed_write or first_ack_after_promotion milestone$( (( NFAIL > 0 )) || echo "; first_failed_at ${FF} left out (no failed transfer)")"
  (( NFAIL > 0 )) || FF=null
fi
if [[ -n "${PROMOTED}" ]]; then
  OUTCOME=failover; [[ "${SCEN}" == slow-recovers ]] && OUTCOME=false_failover
else
  OUTCOME=no_failover
fi
REPORT="$(jq -cn --arg run "${RUN_ID}" --arg arm "${ARM}" --arg sc "${SCEN}" --argjson theta "${THETA_JSON}" --arg out "${OUTCOME}" \
  --arg inj "$(iso_ms "${INJ_NS}")" --argjson w "${WINDOW_S}" --slurpfile s "${DIR}/summary.json" --arg ff "${FF}" --arg fa "${FA}" --arg pm "${PROMOTED}" --argjson mttr "${MTTR}" \
  '{run_id: $run, arm: $arm, scenario: $sc, theta: $theta, outcome: $out, injected_at: $inj, window_s: $w,
    failed_transfers: $s[0].failed_transfers, first_failed_at: (if $ff == "null" then null else $ff end),
    first_ack_after_promotion_at: (if $fa == "null" then null else $fa end), mttr_estimate_s: $mttr,
    promoted_member: (if $pm == "" then null else $pm end), basis: "live_estimate"}')" || fail_run "the report could not be built"
[[ "${ARM}" != recommend ]] || REPORT="$(jq -c --argjson r "${REC_JSON}" '. + {recommendation: $r}' <<< "${REPORT}")" || fail_run "the report could not be built"
printf '%s\n' "${REPORT}" > "${DIR}/report.json"
emit "$(jq -cn --argjson r "${REPORT}" '{type: "report", report: $r}')"

# ---------------------------------------------------------------- 6. resetting
IN_CLEANUP=true
emit_phase resetting "killed member back, switchback to ${DESIGNATED}, ${QUIET_S} s of quiet"
reset_steps || CLEAN_FAILED=true
if [[ "${CLEAN_FAILED}" == true ]]; then log "exit 1: a cleanup or reset step failed (see the error lines)"; exit 1; fi
log "exit 0"
exit 0
