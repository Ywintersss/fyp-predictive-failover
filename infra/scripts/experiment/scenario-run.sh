#!/usr/bin/env bash
# One paired-run arm of one scenario (P7 brief Sections 3.2 and 4; plan 7.1,
# 7.2; D308, D309, D312, D313, D314; brief corrections 3).
#
#   scenario-run.sh [--dry-run] [--designated patroni-N] <scenario> ref
#   scenario-run.sh [--dry-run] [--designated patroni-N] <scenario> treat <theta>
#
# <scenario> is a name in infra/scripts/experiment/scenarios/ (or a path to
# one of its files). ref arms the control plane in log at 1.0; treat in act at
# theta (0 to 1, two decimals at most). Scenarios (experiment/lib/scenario.py
# checks the file): cal-steady, cal-fc, slow-recovers (Stop B); crash, blip,
# slow-then-crash (Stop C).
#
# How each fault is driven:
#   netchaos-delay       netchaos.sh apply at the offset after the run's start
#                        line; the watcher (freeze-kill.sh --watch) stamps it;
#   crash                loadgen-run.sh's own crash mode, unchanged
#                        (`loadgen-run.sh --cp-arm crash <length>`): phase 5's
#                        freeze path (loadgen-run.sh:616-662: sleep 120, read
#                        the leader, freeze-kill.sh --run, --result polls),
#                        so D254's figures reproduce. Its fault_leader must be
#                        the target, else the run is "aborted: target mismatch";
#   blip                 freeze-kill.sh --blip <target> --freeze <s>, issued as
#                        crash mode issues its freeze: <offset> s after the
#                        start, from the laptop, the freeze at once in the
#                        detached issuer (loadgen-run.sh:618 and :636);
#   freeze-after-netem   freeze-kill.sh --watch-freeze <target> --delay <after>
#                        --kill-delay <ttl + 10> in place of the watcher, started
#                        before the load: the freeze lands <after> s after the
#                        netem-seen stamp, on the target whatever its role then.
# ttl comes from Patroni's REST /config (as loadgen-run.sh step 1 reads it).
#
# Order:
#   1. Pre-run gate (D312). Abort, naming the item, unless:
#      1.1 netchaos.sh check exits 0; freeze-kill.sh --check passes on all
#          three members (no frozen cgroup on any db node); netchaos.sh qdisc
#          shows no netem on any member (brief 4.2 item 4: a qdisc a kill left
#          behind is caught here);
#      1.2 cp-ctl.sh status: idle, log 1.0, the expected params_id, and the
#          parameter set's sha256 (from the target's values file, or
#          EXPECTED_PARAMS_ID / EXPECTED_PARAMS_SHA256);
#      1.3 /cluster: three members, two streaming, no scheduled_switchover;
#      1.4 the leader is the designated member (--designated, else
#          DESIGNATED_LEADER, else patroni-0). If not: switchover.sh
#          --candidate <designated> while idle in log, then 1.1 to 1.3 again
#          and 1.4 once more (D309);
#   2. the target: the leader's pod, node, (EKS) zone and restartCounts;
#   3. cp-ctl.sh config log 1.0 (ref) or act <theta> (treat), while idle;
#      1.6 then the quiet window (correction 3): 60 s with no database change
#          before the start. Only a switchover (the harness's own, or a new
#          patronictl history row), a NetworkChaos apply or delete, and a
#          freeze, thaw or kill restart it. A control plane config change
#          while idle does not; it is logged with its time. Changes are kept
#          in docs/evidence/<EV_DIR_NAME>/scenario-run.state (scenario.py
#          state-set and quiet); the history row's age is read on the
#          cluster's clock;
#      1.5 pre-run-gate.sh (read-only);
#      One retry (brief correction 38.2): if a gate item (1.1 to 1.6) fails,
#      always before the run's start line, the control plane is put back to
#      log 1.0 if step 3 changed it, attempt 1's files move to attempt-1/ in
#      the harness folder, and after 30 s the whole gate runs once more (1.1a
#      to 1.6, and 1.1b to 1.3b after a switchback), with steps 2 and 3. If
#      attempt 2 fails too: the abort record (below), exit 1, and the session
#      stops under 14.4. Never a retry once loadgen-run.sh is launched (the
#      load, a fault or the arm). Other failures in steps 2 and 3 abort at
#      once, with a record too;
#      The abort record (correction 38.1): run-record.json in the harness
#      folder and one matrix line, run_id null, status "gate-abort: <item>"
#      (or "aborted: <why>" for an abort that is not a gate item), with
#      gate_attempts. Stop D counts no line without a run_id (not a run);
#   4. the watcher (netchaos-delay) or the watch-freeze issuer
#      (freeze-after-netem), --timeout <length + 240> (the launch margin);
#   5. loadgen-run.sh --cp-arm steady|crash <length> in the background (its own
#      db-reset, pre-run-gate, arm, copy-out and fetch, unchanged); the faults
#      at their offsets after its "4. run <id> started" line; the apply's
#      leader= must be the target (else delete at once, "aborted: target
#      mismatch"). After a kill: netchaos.sh qdisc <target>, then again once
#      the target is back (Ready, and streaming in /cluster), both recorded
#      (brief 4.2 item 4). After loadgen-run.sh's "6b. control plane disarm"
#      line: cp-ctl.sh config log 1.0 at once;
#   6. after the run, every time: config log 1.0 read back; netchaos.sh delete
#      and check if a fault was applied; the watcher's or issuer's result
#      (freeze-kill.sh --result; crash: loadgen-run.sh's ${EV}.fault.txt);
#      patronictl history and all three members' Patroni logs from 60 s
#      before the start, and --previous for a member whose restartCount rose
#      (as crash mode reads them, loadgen-run.sh:842-859; D314);
#   7. the record into the run folder: scenario.yaml, scenario.sha256,
#      run-record.json, gate.txt, fault-apply.txt, fault-delete.txt,
#      netem-seen.txt, issuer.txt, qdisc-after-kill.txt,
#      qdisc-after-rejoin.txt, patroni/; `fyp-analysis run` into analysis.json;
#      one line in docs/evidence/matrix/<SESSION>.jsonl;
#   8. a run that fails one of the harness's own verdicts is discarded, never
#      repaired: fault applied on the target, netem-seen stamp, delete clean
#      (NetworkChaos); issuer result present, freeze stamps, kill confirmed or
#      thaw confirmed, --previous logs for the killed member (freezes); copied
#      out, exit check 3, money conserved, JSONL fetched, history captured
#      (correction 15.1: the read exits 0 and gives a JSON array with a row,
#      or an empty one while /cluster reports timeline 1),
#      control plane back in log 1.0 (every run). loadgen-run.sh's other
#      verdicts are recorded: a run that fails over fails STABLE by design.
#
# --dry-run prints every command it would run, in order, and calls nothing.
# With FYP_TARGET=eks it shows the EKS path (inside eks-run.sh).
#
# Kind timings are not measurements (D59). On EKS run it only through
# eks-run.sh (FYP_TARGET=eks): `eks-run.sh experiment/scenario-run.sh ...`.
#
# Exit: 0 recorded and not discarded; 1 aborted, discarded or a step failed;
# 2 usage.
# SC_* come from scenario.py through eval (SC2153); cleanup runs from the trap (SC2317).
# shellcheck disable=SC2153,SC2317
set -euo pipefail

CLUSTER="fyp"
MEMBERS="patroni-0 patroni-1 patroni-2"
QUIET_S=60
LAUNCH_MARGIN_S=240
START_WAIT_S=400
RESULT_TRIES=12      # an issuer's result: every 5 s, up to 60 s
KILL_WAIT_S=120      # after the kill is due, how long to wait for its result
REJOIN_WAIT_S=150    # after the kill, how long to wait for the target to stream again
GATE_RETRY_S=30      # correction 38.2: the wait before the gate's one retry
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

# What the scenario needs.
HAS_NC=false; HAS_WF=false; IS_CRASH=false; IS_BLIP=false
[[ "${SC_FAULT_COUNT}" -ge 1 && "${SC_F1_TYPE}" == netchaos-delay ]] && HAS_NC=true
[[ "${SC_FAULT_COUNT}" -ge 2 && "${SC_F2_TYPE:-}" == freeze-after-netem ]] && HAS_WF=true
[[ "${SC_FAULT_COUNT}" -ge 1 && "${SC_F1_TYPE}" == crash ]] && IS_CRASH=true
[[ "${SC_FAULT_COUNT}" -ge 1 && "${SC_F1_TYPE}" == blip ]] && IS_BLIP=true
HAS_KILL=false; { [[ "${IS_CRASH}" == true || "${HAS_WF}" == true ]]; } && HAS_KILL=true
HAS_FREEZE=false; { [[ "${HAS_KILL}" == true || "${IS_BLIP}" == true ]]; } && HAS_FREEZE=true
LG_MODE=steady; [[ "${IS_CRASH}" == true ]] && LG_MODE=crash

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
ISSUER_LABEL="f-${HID}"

# ---------------------------------------------------------------- helpers
mono_ns() { python3 -I -c 'import time; print(time.monotonic_ns())'; }
wall()    { date -u +%FT%T.%3NZ; }
since()   { python3 -I -c 'import sys,time; print(f"{(time.monotonic_ns()-int(sys.argv[1]))/1e9:.1f}")' "$1"; }
sleep_until_mono() { # mono_ns
  local r
  r="$(python3 -I -c 'import sys,time; print(max(0.0, (int(sys.argv[1]) - time.monotonic_ns()) / 1e9))' "$1")"
  sleep "${r}"
}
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
# kv KEY FILE: the last KEY= value in FILE; empty, and status 0, when the file
# is absent (under set -e and pipefail a failing sed would end the script).
kv() { [[ -f "$2" ]] || return 0; sed -n "s/^$1=//p" "$2" | tail -n 1; }

describe_faults() {
  local i t
  for i in $(seq 1 "${SC_FAULT_COUNT}"); do
    t="SC_F${i}_TYPE"
    case "${!t}" in
      netchaos-delay) printf ' [%s: %s ms at +%s s for %s s]' "${!t}" "$(eval echo "\${SC_F${i}_LATENCY_MS}")" "$(eval echo "\${SC_F${i}_OFFSET_S}")" "$(eval echo "\${SC_F${i}_DURATION_S}")" ;;
      crash) printf ' [crash: loadgen-run.sh crash mode, freeze at +%s s, kill ttl + 10 s after]' "$(eval echo "\${SC_F${i}_OFFSET_S}")" ;;
      blip) printf ' [blip: %s s freeze at +%s s]' "$(eval echo "\${SC_F${i}_FREEZE_S}")" "$(eval echo "\${SC_F${i}_OFFSET_S}")" ;;
      freeze-after-netem) printf ' [freeze-then-kill %s s after netem-seen, kill ttl + 10 s after]' "$(eval echo "\${SC_F${i}_AFTER_NETEM_S}")" ;;
    esac
  done
}

if [[ "${DRY}" == true ]]; then
  HDIR="docs/evidence/${EV_DIR_NAME:-p7}/${HID}-${SC_NAME}-${ARM}"
  echo "# scenario-run.sh --dry-run ${SC_NAME} ${ARM} ${THETA}, ${ENVIRONMENT}: every command it would run; nothing is called"
  echo "# scenario ${SCEN_FILE#"${REPO_ROOT}"/} sha256 ${SC_SHA256}; length ${SC_LENGTH_S} s; seed ${SC_SEED}; faults ${SC_FAULT_COUNT}$(describe_faults)"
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
  echo "scenario ${SCEN_FILE#"${REPO_ROOT}"/} sha256 ${SC_SHA256}$(describe_faults); designated ${DESIGNATED}; expected params ${EXP_PID} ${EXP_SHA} (${EXP_SRC}); server ${SERVER}"
  cp "${SCEN_FILE}" "${HDIR}/scenario.yaml"
  printf '%s  %s\n' "${SC_SHA256}" "$(basename "${SCEN_FILE}")" > "${HDIR}/scenario.sha256"
fi
T0=0; [[ "${DRY}" == true ]] || T0="$(mono_ns)"
STATE="${EV_DIR}/scenario-run.state"
BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
CHANGES=""
# mark_change db|config what: correction 3. Only db changes restart the quiet
# window; config changes are logged with their time.
mark_change() {
  CHANGES+="$(wall) $1 $2"$'\n'
  [[ "${DRY}" == true ]] && { echo "  (state: last $1 change = $2, now$([[ "$1" == config ]] && echo '; does not restart the quiet window'))"; return 0; }
  mkdir -p "${EV_DIR}"
  python3 -I -B "${SCEN_PY}" state-set "${STATE}" "$1" "$2" "$(mono_ns)" "$(wall)" "${BOOT_ID}"
}

GATE_KV=""
gate() { # item PASS|FAIL detail
  GATE_KV+="gate_$1=$2 $3"$'\n'
  echo "gate $1: $2 $3"
  [[ "${DRY}" == true ]] || printf 'gate_%s=%s %s\n' "$1" "$2" "$3" >> "${HDIR}/gate.txt"
}
REASONS=()
STATUS=ok
RUN_ID=""; EV=""; TARGET=""; TNODE=""; TZONE=""; NC_NAME=""; NC_LEADER=""
KILL_SEEN=""; REJOIN_S=""; QK_NETEM=""; QR_NETEM=""; ROLE_AT_FREEZE=""; FAULT_LEADER=""
KILL_DELAY=""
# The gate's attempts (correction 38.2): GATE_FAILED is the failed item's
# reason in this attempt, empty while it passes; GATE_KV_1 keeps attempt 1's
# items when there is a retry; CONFIG_SET says step 3 changed the config.
GATE_ATTEMPT=1; GATE_FAILED=""; GATE_KV_1=""; CONFIG_SET=false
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
# gate_fail reason: a gate item failed in this attempt. The caller returns at
# once; the retry, or after it the abort, is decided after the attempt.
gate_fail() { GATE_FAILED="$1"; echo "gate attempt ${GATE_ATTEMPT} failed: $1"; }
# config_back_idle file: before a retry or a gate abort, put the control plane
# back to log 1.0 if step 3 changed it (it is idle: nothing has been armed).
config_back_idle() {
  [[ "${CONFIG_SET}" == true ]] || return 0
  if "${SCRIPTS}/cp-ctl.sh" config log 1.0 > "${HDIR}/$1" 2>&1; then
    CONFIG_SET=false; mark_change config "config log 1.0"
    echo "control plane back to log 1.0 (idle) at $(wall)"
  else
    echo "cp-ctl.sh config log 1.0 FAILED (see $1)"
  fi
}
# gate_abort: attempt 2 failed too. The abort record, exit 1; no run started,
# and the session stops under 14.4 (correction 38.2).
gate_abort() {
  config_back_idle cp-config-gate-abort.json
  STATUS="gate-abort: ${GATE_FAILED}"
  REASONS+=("attempt ${GATE_ATTEMPT}: ${GATE_FAILED}")
  echo "ABORTED: the gate failed in both attempts (${GATE_FAILED}); no run started: stop under 14.4"
  record_and_exit 1
}

# The record (step 7). Defined before the gate, so an abort there can write
# it (correction 38.1: it was defined after the run, and an abort exited 127).
verdict_line() { grep -m1 "^$1" "${HDIR}/loadgen-run.out" 2>/dev/null || true; }
check() { # name ok detail
  HV+="$(jq -cn --arg n "$1" --arg ok "$2" --arg d "$3" '{name: $n, pass: ($ok == "true"), detail: $d}'),"
  if [[ "$2" != true ]]; then [[ "${STATUS}" != ok ]] || STATUS=discarded; REASONS+=("$1: $3"); fi
}
write_record() {
  local dest="" analysis="null" acted="null" out f
  HV="${HV:-}"
  [[ -z "${RUN_ID}" ]] || dest="${EVIDENCE}/runs/${RUN_ID}"
  if [[ -n "${dest}" && -d "${dest}" ]]; then
    cp "${HDIR}/scenario.yaml" "${HDIR}/scenario.sha256" "${dest}/"
    for f in gate.txt fault-apply.txt fault-delete.txt netem-seen.txt issuer.txt qdisc-after-kill.txt qdisc-after-rejoin.txt; do
      [[ ! -f "${HDIR}/${f}" ]] || cp "${HDIR}/${f}" "${dest}/"
    done
    [[ ! -d "${HDIR}/patroni" ]] || cp -r "${HDIR}/patroni" "${dest}/"
  fi
  jq -n --arg hid "${HID}" --arg sc "${SC_NAME}" --arg file "${SCEN_FILE#"${REPO_ROOT}"/}" --arg sha "${SC_SHA256}" \
     --arg arm "${ARM}" --arg mode "${MODE}" --arg theta "${THETA}" --arg des "${DESIGNATED}" --arg env "${ENVIRONMENT}" \
     --arg pod "${TARGET}" --arg node "${TNODE}" --arg zone "${TZONE}" --arg run "${RUN_ID}" --arg ev "${EV}" \
     --arg status "${STATUS}" --arg gate "${GATE_KV}" --arg exp "${EXP_PID} ${EXP_SHA}" --arg changes "${CHANGES}" \
     --arg gate_s "${GATE_S:-}" --arg switch_s "${SWITCH_S:-}" --arg launch_s "${LAUNCH_S:-}" --arg wait_s "${WAIT_S:-}" \
     --arg nc "${NC_NAME}" --arg wlabel "${WATCH_LABEL}" --arg ilabel "${ISSUER_LABEL}" --arg lgv "${LG_VERDICTS:-}" --arg lgrc "${LG_RC:-}" \
     --arg lgmode "${LG_MODE}" --arg role "${ROLE_AT_FREEZE}" --arg kill "${KILL_SEEN}" --arg qk "${QK_NETEM}" --arg qr "${QR_NETEM}" \
     --arg rejoin "${REJOIN_S}" --arg fleader "${FAULT_LEADER}" --arg kdelay "${KILL_DELAY}" \
     --arg attempts "${GATE_ATTEMPT}" --arg gate1 "${GATE_KV_1}" --arg retry_s "${GATE_RETRY_WAIT_S:-}" \
     --argjson hv "[${HV%,}]" --argjson reasons "$(printf '%s\n' "${REASONS[@]+"${REASONS[@]}"}" | jq -R . | jq -s 'map(select(. != ""))')" \
    '{harness_id: $hid, scenario: {name: $sc, file: $file, sha256: $sha}, arm: $arm, mode: $mode, theta: ($theta | tonumber),
      designated: $des, environment: $env, target: {pod: $pod, node: $node, zone: (if $zone == "" then null else $zone end)},
      run_id: (if $run == "" then null else $run end), ev: (if $ev == "" then null else $ev end), expected_params: $exp,
      loadgen_mode: $lgmode,
      gate: ($gate | split("\n") | map(select(. != "")) | map(capture("^gate_(?<item>[^=]+)=(?<result>PASS|FAIL) (?<detail>.*)$"))),
      gate_attempts: ($attempts | tonumber),
      gate_attempt_1: (if $gate1 == "" then null else ($gate1 | split("\n") | map(select(. != "")) | map(capture("^gate_(?<item>[^=]+)=(?<result>PASS|FAIL) (?<detail>.*)$"))) end),
      durations_s: {gate_to_launch: ($gate_s | tonumber? // null), switchover: ($switch_s | tonumber? // null),
                    gate_retry_wait: ($retry_s | tonumber? // null),
                    quiet_wait: ($wait_s | tonumber? // null), launch_to_start: ($launch_s | tonumber? // null)},
      changes: ($changes | split("\n") | map(select(. != ""))),
      networkchaos: (if $nc == "" then null else $nc end), watcher_label: $wlabel, issuer_label: $ilabel,
      freeze: {role_at_freeze: (if $role == "" then null else $role end), kill_seen: ($kill == "yes"),
               kill_delay_s: ($kdelay | tonumber? // null), crash_fault_leader: (if $fleader == "" then null else $fleader end),
               qdisc_netem_after_kill: (if $qk == "" then null else $qk end),
               qdisc_netem_after_rejoin: (if $qr == "" then null else $qr end), rejoin_after_kill_s: ($rejoin | tonumber? // null)},
      loadgen_run_exit: ($lgrc | tonumber? // null), loadgen_verdicts: ($lgv | split("\n") | map(select(. != ""))),
      harness_verdicts: $hv, status: $status, reasons: $reasons}' > "${HDIR}/run-record.json"
  if [[ -n "${dest}" && -d "${dest}" ]]; then
    cp "${HDIR}/run-record.json" "${dest}/"
    if uv run --project "${REPO_ROOT}/infra/analysis" --frozen --quiet fyp-analysis run "${dest}" > "${dest}/analysis.json" 2> "${HDIR}/analysis.err"; then
      analysis="$(jq -c '{injection: (.injection | if . then {t_s, source, flags, cross_check} else null end),
                          outcome: {outcome: .outcome.outcome, reason: .outcome.reason, promoted: .outcome.promoted_member},
                          metrics: {mttr_s: .metrics.mttr_s, disruption_s: .metrics.disruption_s, method: .metrics.method,
                                    data_loss: .metrics.data_loss.data_loss},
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
      metrics: ($a.metrics // null), validity: ($a.validity // null), injection: ($a.injection // null), acted: $acted,
      freeze: $rec.freeze, durations_s: $rec.durations_s, gate_attempts: $rec.gate_attempts, status: $status, reasons: $rec.reasons, harness_id: $hid, recorded_at: $at}')"
  echo "${out}" >> "${EVIDENCE}/matrix/${SESSION}.jsonl"
  echo "matrix: ${out}"
  echo "record: ${HDIR#"${REPO_ROOT}"/}/run-record.json$([[ -n "${dest}" && -d "${dest}" ]] && echo "; run folder ${dest#"${REPO_ROOT}"/}")"
  echo "STATUS: ${STATUS}"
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
  if [[ "${DRY}" == true ]]; then
    x - "${SCRIPTS}/netchaos.sh" check
    for m in ${MEMBERS}; do x - "${SCRIPTS}/freeze-kill.sh" --check "${m}"; done
    for m in ${MEMBERS}; do x - "${SCRIPTS}/netchaos.sh" qdisc "${m}"; done
    x - "${SCRIPTS}/cp-ctl.sh" status
    echo "+ kubectl get --raw /api/v1/namespaces/data/pods/<first member that answers>:8008/proxy/cluster"
    return 0
  fi
  # 1.1
  set +e; "${SCRIPTS}/netchaos.sh" check > "${HDIR}/gate-${pass}-netchaos-check.txt" 2>&1; rc=$?; set -e
  [[ "${rc}" -eq 0 ]] || { gate "1.1${pass}" FAIL "netchaos.sh check exit ${rc} (a NetworkChaos exists or the read failed)"; gate_fail "gate item 1.1: netchaos.sh check"; return 0; }
  local bad="" netem=""
  for m in ${MEMBERS}; do
    set +e; "${SCRIPTS}/freeze-kill.sh" --check "${m}" > "${HDIR}/gate-${pass}-fk-check-${m}.txt" 2>&1; rc=$?; set -e
    grep -qx 'CHECK: PASS' "${HDIR}/gate-${pass}-fk-check-${m}.txt" || bad+=" ${m}($(grep -m1 '^CHECK: FAIL' "${HDIR}/gate-${pass}-fk-check-${m}.txt" || echo "exit ${rc}"))"
    set +e; "${SCRIPTS}/netchaos.sh" qdisc "${m}" > "${HDIR}/gate-${pass}-qdisc-${m}.txt" 2>&1; rc=$?; set -e
    grep -qx 'netem=no' "${HDIR}/gate-${pass}-qdisc-${m}.txt" || netem+=" ${m}($(grep -m1 '^netem=' "${HDIR}/gate-${pass}-qdisc-${m}.txt" || echo "read exit ${rc}"))"
  done
  [[ -z "${bad}" ]] || { gate "1.1${pass}" FAIL "freeze-kill.sh --check:${bad}"; gate_fail "gate item 1.1: a frozen cgroup or a failed check:${bad}"; return 0; }
  [[ -z "${netem}" ]] || { gate "1.1${pass}" FAIL "a netem qdisc or a failed read:${netem}"; gate_fail "gate item 1.1: netem left on a member:${netem}"; return 0; }
  gate "1.1${pass}" PASS "netchaos.sh check 0; freeze-kill.sh --check PASS and netem=no on ${MEMBERS}"
  # 1.2
  "${SCRIPTS}/cp-ctl.sh" status > "${HDIR}/gate-${pass}-cp-status.json" 2>&1 || { gate "1.2${pass}" FAIL "cp-ctl.sh status failed"; gate_fail "gate item 1.2: cp-ctl.sh status failed"; return 0; }
  local st="${HDIR}/gate-${pass}-cp-status.json" got
  got="$(python3 -I -B "${SCEN_PY}" status-params "${st}")" || { gate "1.2${pass}" FAIL "no params in the status"; gate_fail "gate item 1.2: no params"; return 0; }
  local armed mode thr pid sha
  armed="$(jq -r '.body.armed' "${st}")"; mode="$(jq -r '.body.mode' "${st}")"; thr="$(jq -r '.body.threshold' "${st}")"
  pid="$(sed -n 's/^params_id=//p' <<< "${got}")"; sha="$(sed -n 's/^params_sha256=//p' <<< "${got}")"
  local why=""
  [[ "${armed}" == false ]] || why+=" armed ${armed};"
  [[ "${mode}" == log ]] || why+=" mode ${mode};"
  python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == 1.0 else 1)' "${thr}" 2>/dev/null || why+=" threshold ${thr};"
  [[ "${pid}" == "${EXP_PID}" ]] || why+=" params_id ${pid} (want ${EXP_PID});"
  [[ "${sha}" == "${EXP_SHA}" ]] || why+=" params sha256 ${sha} (want ${EXP_SHA});"
  [[ -z "${why}" ]] || { gate "1.2${pass}" FAIL "${why}"; gate_fail "gate item 1.2:${why}"; return 0; }
  gate "1.2${pass}" PASS "idle, log 1.0, ${pid}, sha256 ${sha}"
  # 1.3
  cluster_read || { gate "1.3${pass}" FAIL "no member answered /cluster"; gate_fail "gate item 1.3: /cluster unreadable"; return 0; }
  cp "${WORK}/cluster.json" "${HDIR}/gate-${pass}-cluster.json"
  local n ns sched
  n="$(jq '.members | length' "${WORK}/cluster.json")"
  ns="$(jq '[.members[] | select(.state == "streaming")] | length' "${WORK}/cluster.json")"
  sched="$(jq -c '.scheduled_switchover // null' "${WORK}/cluster.json")"
  [[ "${n}" == 3 && "${ns}" == 2 && "${sched}" == null ]] \
    || { gate "1.3${pass}" FAIL "members ${n}, streaming ${ns}, scheduled_switchover ${sched}"; gate_fail "gate item 1.3: members ${n}, streaming ${ns}, scheduled_switchover ${sched}"; return 0; }
  LEADER="$(jq -r '[.members[] | select(.role == "leader") | .name] | if length == 1 then .[0] else "" end' "${WORK}/cluster.json")"
  gate "1.3${pass}" PASS "3 members, 2 streaming, no scheduled_switchover; leader ${LEADER:-none}"
}

# ---------------------------------------------------------------- 1. pre-run gate (D312)
TG0="${T0}"
SWITCH_S=""
# run_gate: one attempt of the whole gate (correction 38.2): items 1.1 to 1.4,
# steps 2 and 3, then items 1.6 and 1.5. A failed item sets GATE_FAILED and
# returns 0 (a function called as a condition would run without set -e);
# any other failure in steps 2 and 3 aborts at once, as before.
run_gate() {
echo "== 1. pre-run gate$([[ "${GATE_ATTEMPT}" -gt 1 ]] && echo ", attempt ${GATE_ATTEMPT} (the one retry)")"
local sw=""
gate_items_1_to_3 a
[[ -z "${GATE_FAILED}" ]] || return 0
if [[ "${DRY}" == true ]]; then
  echo "  (if the leader is not ${DESIGNATED}, D309:)"
  x "${HDIR}/gate-switchover.txt" "${SCRIPTS}/switchover.sh" --candidate "${DESIGNATED}"
  mark_change db "switchover to ${DESIGNATED}"
  echo "  (then items 1.1 to 1.3 again)"
  gate 1.4 PASS "leader ${DESIGNATED} (dry run)"
else
  if [[ "${LEADER}" != "${DESIGNATED}" ]]; then
    echo "1.4 leader ${LEADER:-none} is not ${DESIGNATED}: switchover.sh --candidate ${DESIGNATED} (the control plane is idle in log, item 1.2)"
    ts="$(mono_ns)"
    set +e; "${SCRIPTS}/switchover.sh" --candidate "${DESIGNATED}" > "${HDIR}/gate-switchover.txt" 2>&1; rc=$?; set -e
    SWITCH_S="$(since "${ts}")"; sw="${SWITCH_S}"
    mark_change db "switchover to ${DESIGNATED}"
    [[ "${rc}" -eq 0 ]] || { gate 1.4 FAIL "switchover.sh exit ${rc} after ${SWITCH_S} s"; gate_fail "gate item 1.4: the switchover to ${DESIGNATED} failed"; return 0; }
    echo "   switchover done in ${SWITCH_S} s; items 1.1 to 1.3 again"
    gate_items_1_to_3 b
    [[ -z "${GATE_FAILED}" ]] || return 0
  fi
  [[ "${LEADER}" == "${DESIGNATED}" ]] || { gate 1.4 FAIL "leader ${LEADER:-none}, want ${DESIGNATED}"; gate_fail "gate item 1.4: leader ${LEADER:-none}"; return 0; }
  gate 1.4 PASS "leader ${LEADER}$([[ -n "${sw}" ]] && echo " after a switchover from the old leader in ${sw} s")"
fi

# ---------------------------------------------------------------- 2. target
echo "== 2. target"
KILL_DELAY=""
if [[ "${DRY}" == true ]]; then
  TARGET="${DESIGNATED}"
  echo "+ kubectl -n data get pod ${TARGET} -o json   # node, patroni restartCount (and each member's)"
  [[ "${ENVIRONMENT}" == eks ]] && echo "+ kubectl get node <node> -o jsonpath={.metadata.labels.topology\\.kubernetes\\.io/zone}"
  if [[ "${HAS_WF}" == true ]]; then
    echo "+ kubectl get --raw /api/v1/namespaces/data/pods/<member>:8008/proxy/config   # ttl: the kill comes ttl + 10 s after the confirmed freeze (D237)"
    KILL_DELAY="<ttl+10>"
  fi
else
  TARGET="${LEADER}"
  kubectl -n data get pod "${TARGET}" -o json > "${WORK}/tpod.json" || abort "could not read pod data/${TARGET}"
  TNODE="$(jq -r '.spec.nodeName // ""' "${WORK}/tpod.json")"
  TZONE="$(kubectl get node "${TNODE}" -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}' 2>/dev/null || true)"
  for m in ${MEMBERS}; do
    printf '%s=%s\n' "${m}" "$(kubectl -n data get pod "${m}" -o jsonpath='{.status.containerStatuses[?(@.name=="patroni")].restartCount}' 2>/dev/null || echo '?')"
  done > "${HDIR}/restarts-before.txt"
  echo "target ${TARGET} on ${TNODE}${TZONE:+ (${TZONE})}; restarts before: $(tr '\n' ' ' < "${HDIR}/restarts-before.txt")"
  if [[ "${HAS_WF}" == true ]]; then
    TTL=""
    for m in ${MEMBERS}; do
      if timeout "${T}" kubectl get --raw "/api/v1/namespaces/data/pods/${m}:8008/proxy/config" > "${WORK}/pconfig.json" 2>/dev/null; then
        TTL="$(jq -r '.ttl // ""' "${WORK}/pconfig.json")"; break
      fi
    done
    [[ "${TTL}" =~ ^[0-9]+$ ]] || abort "Patroni /config has no ttl (run patroni-config.sh); no run started"
    KILL_DELAY=$(( TTL + 10 ))
    echo "ttl ${TTL}: the kill comes ${KILL_DELAY} s after the confirmed freeze (D237)"
  fi
fi

# ---------------------------------------------------------------- 3. control plane
echo "== 3. control plane: ${MODE} ${THETA}"
if [[ "${DRY}" == true ]]; then
  x - "${SCRIPTS}/cp-ctl.sh" config "${MODE}" "${THETA}"
  x - "${SCRIPTS}/cp-ctl.sh" status
  mark_change config "config ${MODE} ${THETA}"
else
  CONFIG_SET=true
  "${SCRIPTS}/cp-ctl.sh" config "${MODE}" "${THETA}" > "${HDIR}/cp-config.json" 2>&1 || abort "cp-ctl.sh config ${MODE} ${THETA} failed"
  mark_change config "config ${MODE} ${THETA}"
  "${SCRIPTS}/cp-ctl.sh" status > "${HDIR}/cp-status-configured.json" 2>&1 || abort "cp-ctl.sh status after the config failed"
  if ! { [[ "$(jq -r '.body.mode' "${HDIR}/cp-status-configured.json")" == "${MODE}" && "$(jq -r '.body.armed' "${HDIR}/cp-status-configured.json")" == false ]] \
         && python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == float(sys.argv[2]) else 1)' "$(jq -r '.body.threshold' "${HDIR}/cp-status-configured.json")" "${THETA}"; }; then
    abort "the status after the config does not show ${MODE} ${THETA}, idle"
  fi
  echo "control plane: $(jq -c '.body | {mode, threshold, armed, params_id: .params.params_id}' "${HDIR}/cp-status-configured.json")"
fi

# ---------------------------------------------------------------- 1.6 quiet, 1.5 pre-run-gate.sh
echo "== 1.6 quiet ${QUIET_S} s since the last database change (correction 3)"
if [[ "${DRY}" == true ]]; then
  echo "+ kubectl -n data exec ${DESIGNATED} -c patroni -- sh -c 'date +%s%N; patronictl history -f json'   # the last promotion's age, cluster clock"
  echo "+ python3 -I -B ${SCEN_PY#"${REPO_ROOT}"/} quiet ${QUIET_S} ${STATE#"${REPO_ROOT}"/} <boot id> <now> <history age>   # config changes do not count"
  echo "+ sleep <wait_s>"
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
  python3 -I -B "${SCEN_PY}" quiet "${QUIET_S}" "${STATE}" "${BOOT_ID}" "$(mono_ns)" "${HIST_AGE}" > "${HDIR}/quiet.txt"
  WAIT_S="$(kv wait_s "${HDIR}/quiet.txt")"
  echo "last database change $(kv db_age_s "${HDIR}/quiet.txt") s ago ($(kv db_what "${HDIR}/quiet.txt")); last history row $(kv history_age_s "${HDIR}/quiet.txt") s ago; last config change $(kv config_age_s "${HDIR}/quiet.txt") s ago ($(kv config_what "${HDIR}/quiet.txt"), not counted): wait ${WAIT_S} s"
  sleep "${WAIT_S}"
  gate 1.6 PASS "waited ${WAIT_S} s: last database change $(kv db_age_s "${HDIR}/quiet.txt") s and last promotion $(kv history_age_s "${HDIR}/quiet.txt") s before; config $(kv config_age_s "${HDIR}/quiet.txt") s before (not counted)"
  set +e; "${SCRIPTS}/pre-run-gate.sh" > "${HDIR}/gate-pre-run-gate.txt" 2>&1; rc=$?; set -e
  [[ "${rc}" -eq 0 ]] || { gate 1.5 FAIL "pre-run-gate.sh exit ${rc}"; gate_fail "gate item 1.5: pre-run-gate.sh"; return 0; }
  gate 1.5 PASS "$(grep -m1 '^GATE: PASS' "${HDIR}/gate-pre-run-gate.txt")"
fi
}

run_gate
if [[ "${DRY}" == true ]]; then
  echo "  (if a gate item fails, correction 38.2: config log 1.0 if step 3 changed it; attempt 1's files to attempt-1/;"
  echo "   sleep ${GATE_RETRY_S}; the whole gate once more; if it fails again: the abort record, exit 1, stop under 14.4)"
elif [[ -n "${GATE_FAILED}" ]]; then
  echo "== the gate's one retry (correction 38.2): attempt 1 failed before the start line: ${GATE_FAILED}"
  GATE_FAILED_1="${GATE_FAILED}"
  config_back_idle cp-config-gate-retry.json
  mkdir -p "${HDIR}/attempt-1"
  for f in "${HDIR}"/*; do
    case "${f##*/}" in harness.txt|scenario.yaml|scenario.sha256|attempt-1) ;; *) mv "${f}" "${HDIR}/attempt-1/" ;; esac
  done
  GATE_KV_1="${GATE_KV}"; GATE_KV=""
  echo "attempt 1's files are in ${HDIR#"${REPO_ROOT}"/}/attempt-1/; waiting ${GATE_RETRY_S} s"
  tr0="$(mono_ns)"; sleep "${GATE_RETRY_S}"; GATE_RETRY_WAIT_S="$(since "${tr0}")"
  GATE_ATTEMPT=2; GATE_FAILED=""
  run_gate
  if [[ -n "${GATE_FAILED}" ]]; then REASONS+=("attempt 1: ${GATE_FAILED_1}"); gate_abort; fi
  echo "the gate passed in attempt 2"
fi
GATE_S=0; [[ "${DRY}" == true ]] || GATE_S="$(since "${TG0}")"

# ---------------------------------------------------------------- 4. watcher or watch-freeze issuer
WT=$(( SC_LENGTH_S + LAUNCH_MARGIN_S ))
if [[ "${HAS_WF}" == true ]]; then
  echo "== 4. watch-freeze issuer on ${TARGET}: freeze ${SC_F2_AFTER_NETEM_S} s after netem-seen, kill ${KILL_DELAY} s after the confirmed freeze"
  x "${HDIR}/issuer-start.txt" "${SCRIPTS}/freeze-kill.sh" --watch-freeze "${TARGET}" --delay "${SC_F2_AFTER_NETEM_S}" --kill-delay "${KILL_DELAY}" \
    --timeout "${WT}" --label "${ISSUER_LABEL}" || abort "the watch-freeze issuer did not start (see issuer-start.txt)"
  [[ "${DRY}" == true ]] || grep -qx 'WATCH-FREEZE: OK' "${HDIR}/issuer-start.txt" || abort "the watch-freeze issuer did not start (see issuer-start.txt)"
elif [[ "${HAS_NC}" == true ]]; then
  echo "== 4. watcher on ${TARGET}"
  x "${HDIR}/watch-start.txt" "${SCRIPTS}/freeze-kill.sh" --watch "${TARGET}" --timeout "${WT}" --label "${WATCH_LABEL}" \
    || abort "the watcher did not start (see watch-start.txt)"
  [[ "${DRY}" == true ]] || grep -qx 'WATCH: OK' "${HDIR}/watch-start.txt" || abort "the watcher did not start (see watch-start.txt)"
fi

# ---------------------------------------------------------------- 5. run
echo "== 5. run: loadgen-run.sh --cp-arm ${LG_MODE} ${SC_LENGTH_S}"
FAULT_DONE=false; TARGET_OK=""; CONFIG_BACK=false
config_back_if_disarmed() { # at once after loadgen-run.sh's disarm line
  [[ "${CONFIG_BACK}" == true ]] && return 0
  grep -q '^6b\. control plane disarm' "${HDIR}/loadgen-run.out" || return 0
  if "${SCRIPTS}/cp-ctl.sh" config log 1.0 > "${HDIR}/cp-config-after.json" 2>&1; then
    CONFIG_BACK=true; mark_change config "config log 1.0"
    echo "control plane back to log 1.0 at $(wall) ($(grep -m1 '^6b\.' "${HDIR}/loadgen-run.out" | cut -c1-60))"
  else
    echo "cp-ctl.sh config log 1.0 FAILED after the disarm (retried later)"
  fi
}
# Waits up to $1 s while the run goes on, putting the control plane back the
# moment the run is disarmed. Returns early if loadgen-run.sh has exited.
wait_running() { # seconds
  local end
  end=$(( $(mono_ns) + $1 * 1000000000 ))
  while (( $(mono_ns) < end )); do
    config_back_if_disarmed
    kill -0 "${LG_PID}" 2>/dev/null || return 0
    sleep 1
  done
}
member_back() { # pod: Ready, and streaming in /cluster
  [[ "$(kubectl -n data get pod "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == True ]] || return 1
  cluster_read || return 1
  [[ "$(jq -r --arg m "$1" '[.members[] | select(.name == $m) | .state][0] // ""' "${WORK}/cluster.json")" == streaming ]]
}
after_kill() { # the qdisc after the kill, and again after the rejoin (brief 4.2 item 4)
  local tk
  tk="$(mono_ns)"
  mark_change db "kill of ${TARGET}"
  set +e; "${SCRIPTS}/netchaos.sh" qdisc "${TARGET}" > "${HDIR}/qdisc-after-kill.txt" 2>&1; set -e
  QK_NETEM="$(kv netem "${HDIR}/qdisc-after-kill.txt")"
  echo "qdisc on ${TARGET} after the kill: netem=${QK_NETEM:-unread} ($(grep -m1 '^qdisc ' "${HDIR}/qdisc-after-kill.txt" || echo 'no qdisc line'))"
  local end=$(( tk + REJOIN_WAIT_S * 1000000000 ))
  while (( $(mono_ns) < end )); do
    config_back_if_disarmed
    if member_back "${TARGET}"; then REJOIN_S="$(since "${tk}")"; break; fi
    sleep 5
  done
  if [[ -n "${REJOIN_S}" ]]; then
    set +e; "${SCRIPTS}/netchaos.sh" qdisc "${TARGET}" > "${HDIR}/qdisc-after-rejoin.txt" 2>&1; set -e
    QR_NETEM="$(kv netem "${HDIR}/qdisc-after-rejoin.txt")"
    echo "${TARGET} back (Ready, streaming) ${REJOIN_S} s after the kill was seen; qdisc: netem=${QR_NETEM:-unread} ($(grep -m1 '^qdisc ' "${HDIR}/qdisc-after-rejoin.txt" || echo 'no qdisc line'))"
  else
    echo "${TARGET} not back within ${REJOIN_WAIT_S} s of the kill: no qdisc read after a rejoin"
  fi
}

if [[ "${DRY}" == true ]]; then
  echo "+ LOADGEN_SEED=${SC_SEED} $(q "${SCRIPTS}/loadgen-run.sh" --cp-arm "${LG_MODE}" "${SC_LENGTH_S}")> ${HDIR}/loadgen-run.out 2>&1 &   # EV_TAG ${EV_TAG:-<eks-run.sh>}"
  echo "  (wait for its line '4. run <run_id> started at ...', up to ${START_WAIT_S} s)"
  if [[ "${HAS_NC}" == true ]]; then
    echo "+ sleep <until ${SC_F1_OFFSET_S} s after that line, laptop monotonic>"
    x "${HDIR}/fault-apply.txt" "${SCRIPTS}/netchaos.sh" apply "${SC_F1_LATENCY_MS}" "${SC_F1_DURATION_S}"
    mark_change db "fault apply"
    echo "  (leader= in fault-apply.txt must be ${TARGET}; else:)"
    x "${HDIR}/fault-delete.txt" "${SCRIPTS}/netchaos.sh" delete "<name= from fault-apply.txt>"
  fi
  if [[ "${IS_BLIP}" == true ]]; then
    echo "+ sleep <until ${SC_F1_OFFSET_S} s after that line, laptop monotonic: crash mode's timing, loadgen-run.sh:618>"
    x "${HDIR}/issuer-start.txt" "${SCRIPTS}/freeze-kill.sh" --blip "${TARGET}" --freeze "${SC_F1_FREEZE_S}" --label "${ISSUER_LABEL}"
    mark_change db "freeze and thaw (blip)"
  fi
  if [[ "${HAS_KILL}" == true ]]; then
    if [[ "${IS_CRASH}" == true ]]; then
      echo "  (loadgen-run.sh crash mode freezes the leader at +120 s and kills ttl + 10 s later; wait for exit_code= in its \${EV}.fault.txt)"
    else
      echo "  (from when the kill is due: every 5 s)"
      x "${HDIR}/issuer-result.txt" "${SCRIPTS}/freeze-kill.sh" --result "${ISSUER_LABEL}" "${TARGET}"
    fi
    mark_change db "kill of ${TARGET}"
    x "${HDIR}/qdisc-after-kill.txt" "${SCRIPTS}/netchaos.sh" qdisc "${TARGET}"
    echo "  (every 5 s, up to ${REJOIN_WAIT_S} s: ${TARGET} Ready and streaming in /cluster)"
    x "${HDIR}/qdisc-after-rejoin.txt" "${SCRIPTS}/netchaos.sh" qdisc "${TARGET}"
  fi
  echo "  (at its line '6b. control plane disarm...':)"
  x "${HDIR}/cp-config-after.json" "${SCRIPTS}/cp-ctl.sh" config log 1.0
  mark_change config "config log 1.0"
  echo "  (wait for loadgen-run.sh to exit: its copy-out, cp-ctl.sh fetch and verdicts)"
else
  export LOADGEN_SEED="${SC_SEED}"
  "${SCRIPTS}/loadgen-run.sh" --cp-arm "${LG_MODE}" "${SC_LENGTH_S}" > "${HDIR}/loadgen-run.out" 2>&1 &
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

  if [[ "${HAS_NC}" == true ]]; then
    sleep_until_mono $(( TS + SC_F1_OFFSET_S * 1000000000 ))
    echo "fault at $(wall), +$(since "${TS}") s after the start line: netchaos.sh apply ${SC_F1_LATENCY_MS} ${SC_F1_DURATION_S}"
    set +e; "${SCRIPTS}/netchaos.sh" apply "${SC_F1_LATENCY_MS}" "${SC_F1_DURATION_S}" > "${HDIR}/fault-apply.txt" 2>&1; rc=$?; set -e
    mark_change db "fault apply"
    NC_NAME="$(sed -n 's/^name=//p' "${HDIR}/fault-apply.txt" | head -n 1)"
    NC_LEADER="$(sed -n 's/^leader=//p' "${HDIR}/fault-apply.txt" | head -n 1)"
    [[ -z "${NC_NAME}" ]] || FAULT_DONE=true
    if [[ "${rc}" -ne 0 ]] || ! grep -q '^APPLY: DONE' "${HDIR}/fault-apply.txt"; then
      STATUS="aborted: fault apply failed"; REASONS+=("netchaos.sh apply exit ${rc}")
      echo "netchaos.sh apply exit ${rc}: the run is aborted (it goes on in loadgen-0; the evidence is kept)"
    elif [[ "${NC_LEADER}" != "${TARGET}" ]]; then
      TARGET_OK=no
      STATUS="aborted: target mismatch"; REASONS+=("netchaos.sh applied to ${NC_LEADER}, the target is ${TARGET}")
      echo "TARGET MISMATCH: netchaos.sh applied to ${NC_LEADER}, the target is ${TARGET}: deleting at once"
      set +e; "${SCRIPTS}/netchaos.sh" delete "${NC_NAME}" > "${HDIR}/fault-delete.txt" 2>&1; set -e
      mark_change db "fault delete"
    else
      TARGET_OK=yes
      echo "fault on ${NC_LEADER} = the target: $(grep -m1 '^injected_at=' "${HDIR}/fault-apply.txt")"
    fi
  fi

  if [[ "${IS_BLIP}" == true ]]; then
    # Crash mode's timing (loadgen-run.sh:618 and :636): <offset> s after the
    # start, from the laptop; the issuer freezes at once.
    sleep_until_mono $(( TS + SC_F1_OFFSET_S * 1000000000 ))
    echo "blip at $(wall), +$(since "${TS}") s after the start line: freeze-kill.sh --blip ${TARGET} --freeze ${SC_F1_FREEZE_S}"
    set +e; "${SCRIPTS}/freeze-kill.sh" --blip "${TARGET}" --freeze "${SC_F1_FREEZE_S}" --label "${ISSUER_LABEL}" > "${HDIR}/issuer-start.txt" 2>&1; rc=$?; set -e
    if [[ "${rc}" -eq 0 ]] && grep -qx 'BLIP: OK' "${HDIR}/issuer-start.txt"; then
      FAULT_DONE=true; TARGET_OK=yes
      mark_change db "freeze (blip)"
    else
      STATUS="aborted: blip not issued"; REASONS+=("freeze-kill.sh --blip exit ${rc}: $(grep -m1 '^ERROR' "${HDIR}/issuer-start.txt" || tail -n 1 "${HDIR}/issuer-start.txt")")
      grep -q 'is not the current leader' "${HDIR}/issuer-start.txt" && TARGET_OK=no
      echo "freeze-kill.sh --blip exit ${rc}: no freeze; the run goes on and is recorded as aborted"
    fi
  fi

  if [[ "${HAS_KILL}" == true ]]; then
    if [[ "${IS_CRASH}" == true ]]; then
      # loadgen-run.sh crash mode: the issuer's lines land in ${EV}.fault.txt.
      due=$(( TS + (SC_F1_OFFSET_S + 25) * 1000000000 ))
      wait_running $(( SC_F1_OFFSET_S + 25 ))
      end=$(( due + KILL_WAIT_S * 1000000000 ))
      while (( $(mono_ns) < end )) && ! grep -q '^exit_code=' "${REPO_ROOT}/${EV}.fault.txt" 2>/dev/null; do
        config_back_if_disarmed; sleep 2
      done
      FAULT_LEADER="$(kv fault_leader "${REPO_ROOT}/${EV}.fault.txt")"
      if grep -q '^kill_wall_ns_before=' "${REPO_ROOT}/${EV}.fault.txt" 2>/dev/null; then
        FAULT_DONE=true; KILL_SEEN=yes
        if [[ "${FAULT_LEADER}" == "${TARGET}" ]]; then TARGET_OK=yes; else
          TARGET_OK=no; STATUS="aborted: target mismatch"; REASONS+=("crash mode froze ${FAULT_LEADER:-?}, the target is ${TARGET}")
          echo "TARGET MISMATCH: crash mode froze ${FAULT_LEADER:-?}, the target is ${TARGET}"
        fi
        after_kill
      else
        echo "no kill in ${EV}.fault.txt within ${KILL_WAIT_S} s of when it was due"
      fi
    else
      # watch-freeze: the kill is due after the netem, the freeze delay and the kill delay.
      due=$(( TS + (SC_F1_OFFSET_S + SC_F2_AFTER_NETEM_S + KILL_DELAY) * 1000000000 ))
      wait_running $(( SC_F1_OFFSET_S + SC_F2_AFTER_NETEM_S + KILL_DELAY - $(( ( $(mono_ns) - TS ) / 1000000000 )) ))
      end=$(( due + KILL_WAIT_S * 1000000000 ))
      while (( $(mono_ns) < end )); do
        set +e; "${SCRIPTS}/freeze-kill.sh" --result "${ISSUER_LABEL}" "${TARGET}" > "${HDIR}/issuer-result.txt" 2>&1; set -e
        grep -q '^exit_code=' "${HDIR}/issuer-result.txt" && break
        config_back_if_disarmed; sleep 5
      done
      ROLE_AT_FREEZE="$(kv role_at_freeze "${HDIR}/issuer-result.txt")"
      if grep -q '^kill_wall_ns_before=' "${HDIR}/issuer-result.txt"; then
        KILL_SEEN=yes
        echo "watch-freeze: netem seen, frozen (role at freeze: ${ROLE_AT_FREEZE:-unknown}), killed: $(grep -E '^(exit_code)=' "${HDIR}/issuer-result.txt" | tr '\n' ' ')"
        after_kill
      else
        echo "watch-freeze: no kill in its result: $(grep -E '^(netem_seen|freeze_skipped|exit_code|result)=' "${HDIR}/issuer-result.txt" | tr '\n' ' ')"
      fi
    fi
  fi

  # The disarm, then config log 1.0 at once.
  while kill -0 "${LG_PID}" 2>/dev/null && ! grep -q '^6b\. control plane disarm' "${HDIR}/loadgen-run.out"; do sleep 0.5; done
  config_back_if_disarmed
  set +e; wait "${LG_PID}"; LG_RC=$?; set -e; LG_PID=""
  echo "loadgen-run.sh exit ${LG_RC}"
fi

# ---------------------------------------------------------------- 6. after the run
echo "== 6. after the run"
if [[ "${DRY}" == true ]]; then
  if [[ "${HAS_NC}" == true ]]; then
    x "${HDIR}/fault-delete.txt" "${SCRIPTS}/netchaos.sh" delete "<name>"
    mark_change db "fault delete"
    x "${HDIR}/netchaos-check-after.txt" "${SCRIPTS}/netchaos.sh" check
  fi
  if [[ "${HAS_WF}" == true || "${IS_BLIP}" == true ]]; then
    x "${HDIR}/issuer.txt" "${SCRIPTS}/freeze-kill.sh" --result "${ISSUER_LABEL}" "${TARGET}"
    echo "  (every 5 s until exit_code=, up to $(( RESULT_TRIES * 5 )) s$([[ "${HAS_WF}" == true ]] && echo '; also kept as netem-seen.txt'))"
  elif [[ "${HAS_NC}" == true ]]; then
    x "${HDIR}/netem-seen.txt" "${SCRIPTS}/freeze-kill.sh" --result "${WATCH_LABEL}" "${TARGET}"
    echo "  (every 5 s until exit_code=, up to $(( RESULT_TRIES * 5 )) s)"
  fi
  [[ "${IS_CRASH}" == true ]] && echo "+ cp <\${EV}.fault.txt> ${HDIR}/issuer.txt   # crash mode's issuer lines"
  x - "${SCRIPTS}/cp-ctl.sh" status
  echo "+ kubectl get --raw /api/v1/namespaces/data/pods/<member>:8008/proxy/cluster > ${HDIR}/patroni/cluster.json"
  echo "+ kubectl -n data exec <leader, else any member> -c patroni -- patronictl history -f json > ${HDIR}/patroni/history.json"
  echo "+ kubectl -n data exec <same> -c patroni -- patronictl history > ${HDIR}/patroni/history.txt"
  echo "+ python3 -I -B ${SCEN_PY#"${REPO_ROOT}"/} history-verdict ${HDIR}/patroni/history.json ${HDIR}/patroni/cluster.json <read exit>   # history_captured: rows, or 0 rows at timeline 1 (correction 15.1)"
  for m in ${MEMBERS}; do
    echo "+ kubectl -n data logs ${m} -c patroni --since-time=<run start - 60 s> > ${HDIR}/patroni/${m}.log   # and --previous > ${m}-previous.log if its restartCount rose"
  done
  echo "== 7. record"
  echo "+ cp scenario.yaml scenario.sha256 run-record.json gate.txt fault-apply.txt fault-delete.txt netem-seen.txt issuer.txt qdisc-after-kill.txt qdisc-after-rejoin.txt patroni/ -> docs/evidence/runs/<run_id>/"
  echo "+ uv run --project infra/analysis --frozen fyp-analysis run docs/evidence/runs/<run_id> > docs/evidence/runs/<run_id>/analysis.json"
  echo "+ append one line to docs/evidence/matrix/${SESSION}.jsonl: scenario, arm, theta, run id, params_id, verdicts, outcome, validity"
  echo "# dry run: nothing was called"
  exit 0
fi

if [[ "${CONFIG_BACK}" != true ]]; then
  "${SCRIPTS}/cp-ctl.sh" config log 1.0 > "${HDIR}/cp-config-after.json" 2>&1 && { CONFIG_BACK=true; mark_change config "config log 1.0"; }
fi
"${SCRIPTS}/cp-ctl.sh" status > "${HDIR}/cp-status-after.json" 2>&1 || true
CP_AFTER_OK=false
[[ "$(jq -r '.body.mode' "${HDIR}/cp-status-after.json" 2>/dev/null)" == log && "$(jq -r '.body.armed' "${HDIR}/cp-status-after.json" 2>/dev/null)" == false ]] \
  && python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) == 1.0 else 1)' "$(jq -r '.body.threshold' "${HDIR}/cp-status-after.json")" 2>/dev/null \
  && CP_AFTER_OK=true
echo "control plane after: $(jq -c '.body | {mode, threshold, armed}' "${HDIR}/cp-status-after.json" 2>/dev/null || echo unreadable)"

DELETE_OK=""; CHECK_RC=""; NETEM_SEEN=""
if [[ "${HAS_NC}" == true ]]; then
  if [[ -n "${NC_NAME}" && ! -s "${HDIR}/fault-delete.txt" ]]; then
    set +e; "${SCRIPTS}/netchaos.sh" delete "${NC_NAME}" > "${HDIR}/fault-delete.txt" 2>&1; set -e
    mark_change db "fault delete"
  fi
  DELETE_OK=no; grep -q '^DELETE: CLEAN' "${HDIR}/fault-delete.txt" 2>/dev/null && DELETE_OK=yes
  set +e; "${SCRIPTS}/netchaos.sh" check > "${HDIR}/netchaos-check-after.txt" 2>&1; CHECK_RC=$?; set -e
  echo "netchaos.sh delete: ${DELETE_OK}; check exit ${CHECK_RC}"
fi
# The watcher's or issuer's result.
RESULT_LABEL=""; RESULT_FILE=""
if [[ "${HAS_WF}" == true || "${IS_BLIP}" == true ]]; then RESULT_LABEL="${ISSUER_LABEL}"; RESULT_FILE="issuer.txt"
elif [[ "${HAS_NC}" == true ]]; then RESULT_LABEL="${WATCH_LABEL}"; RESULT_FILE="netem-seen.txt"; fi
if [[ -n "${RESULT_LABEL}" ]]; then
  for _ in $(seq "${RESULT_TRIES}"); do
    set +e; "${SCRIPTS}/freeze-kill.sh" --result "${RESULT_LABEL}" "${TARGET}" > "${HDIR}/${RESULT_FILE}" 2>&1; set -e
    grep -q '^exit_code=' "${HDIR}/${RESULT_FILE}" && break
    sleep 5
  done
  [[ "${HAS_WF}" == true ]] && cp "${HDIR}/issuer.txt" "${HDIR}/netem-seen.txt"
  [[ "${IS_BLIP}" == true ]] && grep -q '^thaw_confirmed_wall_ns=' "${HDIR}/issuer.txt" && mark_change db "thaw (blip)"
  echo "result (${RESULT_FILE}): $(grep -E '^(netem_seen_wall_ns|netem_seen=|role_at_freeze|freeze_confirmed_wall_ns|thaw_confirmed_wall_ns|kill_rc|exit_code)=' "${HDIR}/${RESULT_FILE}" | tr '\n' ' ')"
fi
if [[ "${IS_CRASH}" == true && -f "${REPO_ROOT}/${EV}.fault.txt" ]]; then
  cp "${REPO_ROOT}/${EV}.fault.txt" "${HDIR}/issuer.txt"
fi
[[ -z "${ROLE_AT_FREEZE}" && -f "${HDIR}/issuer.txt" ]] && ROLE_AT_FREEZE="$(kv role_at_freeze "${HDIR}/issuer.txt")"
NETEM_SEEN="$(kv netem_seen_wall_ns "${HDIR}/netem-seen.txt")"

# Patroni's side (D314), as crash mode reads it (loadgen-run.sh:842-859).
PD="${HDIR}/patroni"; mkdir -p "${PD}"
cluster_read && cp "${WORK}/cluster.json" "${PD}/cluster.json" || echo '{}' > "${PD}/cluster.json"
NOWL="$(jq -r '[.members[]? | select(.role == "leader") | .name][0] // ""' "${PD}/cluster.json")"
HIST_RC=1
for m in ${NOWL} ${MEMBERS}; do
  if timeout "${T}" kubectl -n data exec "${m}" -c patroni -- patronictl history -f json > "${PD}/history.json" 2> "${PD}/history.err"; then
    HIST_RC=0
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
# Brief correction 15.1: an empty history counts as captured only at timeline 1.
HV_OUT="$(python3 -I -B "${SCEN_PY}" history-verdict "${PD}/history.json" "${PD}/cluster.json" "${HIST_RC}" 2>/dev/null || true)"
HIST_OK="$(sed -n 's/^pass=//p' <<< "${HV_OUT}")"; [[ "${HIST_OK}" == true ]] || HIST_OK=false
HIST_DETAIL="$(sed -n 's/^detail=//p' <<< "${HV_OUT}")"; HIST_DETAIL="${HIST_DETAIL:-history verdict unreadable}"
echo "patroni: history $(jq 'length' "${PD}/history.json" 2>/dev/null || echo '?') rows (timeline $(sed -n 's/^timeline=//p' <<< "${HV_OUT}")); logs $(for f in "${PD}"/*.log; do printf '%s %s B; ' "${f##*/}" "$(wc -c < "${f}" | tr -d ' ')"; done)"

# ---------------------------------------------------------------- 7. record
LG_VERDICTS="$(sed -n '/^== verdicts/,$p' "${HDIR}/loadgen-run.out" | grep -E '^(exit check|STABLE|step 7 check|services|failover|old member|ENVELOPE|crash)' || true)"
HV=""
DEST="${EVIDENCE}/runs/${RUN_ID}"
if [[ "${HAS_NC}" == true ]]; then
  check fault_applied "$([[ "${FAULT_DONE}" == true ]] && grep -q '^APPLY: DONE' "${HDIR}/fault-apply.txt" && echo true || echo false)" "$(grep -m1 -E '^(APPLY|ERROR)' "${HDIR}/fault-apply.txt" 2>/dev/null || echo 'no output')"
  check target_match "$([[ "${TARGET_OK}" == yes ]] && echo true || echo false)" "netchaos leader ${NC_LEADER:-?}, target ${TARGET}"
  check netem_seen "$([[ -n "${NETEM_SEEN}" ]] && echo true || echo false)" "$(grep -m1 -E '^(netem_seen_wall_ns|netem_seen|watch_lost|result)=' "${HDIR}/netem-seen.txt" 2>/dev/null || echo 'no result')"
  check delete_clean "$([[ "${DELETE_OK}" == yes && "${CHECK_RC}" == 0 ]] && echo true || echo false)" "delete ${DELETE_OK}, netchaos.sh check exit ${CHECK_RC}"
fi
if [[ "${HAS_FREEZE}" == true ]]; then
  IF="${HDIR}/issuer.txt"
  [[ "${HAS_NC}" == true ]] || check target_match "$([[ "${TARGET_OK}" == yes ]] && echo true || echo false)" \
    "$([[ "${IS_CRASH}" == true ]] && echo "crash mode froze ${FAULT_LEADER:-?}" || echo "blip issued on ${TARGET}"), target ${TARGET}"
  check issuer_result "$(grep -q '^exit_code=0$' "${IF}" 2>/dev/null && echo true || echo false)" "$(grep -E '^(exit_code|result|freeze_skipped|refused)=' "${IF}" 2>/dev/null | tr '\n' ' ' || echo 'no result')"
  check freeze_stamps "$([[ -n "$(kv freeze_wall_ns_before "${IF}")" && -n "$(kv freeze_confirmed_wall_ns "${IF}")" ]] && echo true || echo false)" \
    "freeze_wall_ns_before $(kv freeze_wall_ns_before "${IF}"), freeze_confirmed_wall_ns $(kv freeze_confirmed_wall_ns "${IF}")"
  if [[ "${HAS_KILL}" == true ]]; then
    check kill_confirmed "$([[ "$(kv kill_rc "${IF}")" == 0 && -n "$(kv pid_gone_wall_ns "${IF}")" ]] && echo true || echo false)" \
      "kill_rc $(kv kill_rc "${IF}"), pid_gone_wall_ns $(kv pid_gone_wall_ns "${IF}")"
    PL="${PD}/${TARGET}-previous.log"
    check previous_logs "$([[ -s "${PL}" ]] && ! grep -q '^(logs --previous failed' "${PL}" && echo true || echo false)" \
      "$([[ -f "${PL}" ]] && echo "${TARGET}-previous.log $(wc -c < "${PL}" | tr -d ' ') B" || echo "no ${TARGET}-previous.log (restartCount unchanged?)")"
  else
    check thaw_confirmed "$([[ -n "$(kv thaw_confirmed_wall_ns "${IF}")" ]] && echo true || echo false)" "thaw_confirmed_wall_ns $(kv thaw_confirmed_wall_ns "${IF}")"
  fi
fi
check copied_out "$([[ -d "${DEST}" ]] && grep -q '^== verdicts' "${HDIR}/loadgen-run.out" && echo true || echo false)" "loadgen-run.sh exit ${LG_RC}; run folder $([[ -d "${DEST}" ]] && echo present || echo absent)"
l3="$(verdict_line 'exit check 3:')"; check exit_check_3 "$([[ "${l3}" == *PASS* ]] && echo true || echo false)" "${l3:-absent}"
lm="$(verdict_line 'step 7 check, money conserved:')"; check money_conserved "$([[ "${lm}" == *PASS* ]] && echo true || echo false)" "${lm:-absent}"
check cp_jsonl_fetched "$([[ -s "${DEST}/control-plane.jsonl" ]] && echo true || echo false)" "$(grep -m1 'control plane:' "${HDIR}/loadgen-run.out" | sed 's/^ *//' || echo absent)"
check history_captured "${HIST_OK}" "${HIST_DETAIL}"
check cp_back_to_log "${CP_AFTER_OK}" "$(jq -c '.body | {mode, threshold, armed}' "${HDIR}/cp-status-after.json" 2>/dev/null || echo unreadable)"
if [[ "${STATUS}" == ok ]]; then record_and_exit 0; else record_and_exit 1; fi
