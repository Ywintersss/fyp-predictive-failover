#!/usr/bin/env bash
# The step 3 fault issuer: freeze a Patroni container's cgroup, never thaw,
# SIGKILL its PID 1 after a fixed delay (brief P5-S3 4.4; D232, D233, D237,
# P1; Section 10 correction 6).
#
# Every call is one short `kubectl exec` into the chaos-daemon pod on the
# target's node (container chaos-daemon; the pod found by label
# app.kubernetes.io/component=chaos-daemon and spec.nodeName, both checked in
# chaos-mesh-install.sh's render check). The in-container script is passed
# through `sh -c` as an argument; nothing is copied into the pod. chaos-daemon
# is privileged with hostPID, so it sees the node's processes and, under
# /host-sys/fs/cgroup, the node's cgroup v2 tree.
#
# Target, for every mode: a pod data/patroni-<n>; its node and the container
# ID of container patroni (containerd:// stripped) from the pod status. In the
# daemon: the process whose /proc/<pid>/cgroup contains the container ID and
# whose parent's comm is containerd-shim is the container's PID 1; its cgroup
# directory is /host-sys/fs/cgroup plus the 0:: path of that file.
#
#   --check <pod>        preflight, freezes nothing. Asserts: /host-sys/fs/cgroup
#                        is cgroup2fs; exactly one PID 1, comm patroni; the
#                        daemon's own 0:: path is a full path (host cgroup
#                        namespace); cgroup.freeze and cgroup.events exist and
#                        show frozen 0; no cgroup.events on the node shows
#                        frozen 1; date +%s%N gives 19 digits, setsid and nohup
#                        exist, sleep takes a fraction, /tmp is writable.
#                        Also prints the node's kernel and cgroup layout.
#                        CHECK: PASS or CHECK: FAIL <first failure>.
#   --run <pod> --delay <s> --label <id>
#                        refuses unless <pod> is the current leader (Patroni
#                        /cluster through the pod proxy), 1 <= delay < 50
#                        (whole seconds; the liveness probe can restart a
#                        frozen container from about 55 s) and the --check
#                        assertions pass in the same exec. Then starts a
#                        detached process, `setsid nohup sh -c ... </dev/null
#                        >/tmp/fyp-fk-<id>.out 2>&1 &`, and returns at once.
#   --result <label> <pod>
#                        one exec that prints /tmp/fyp-fk-<label>.out on the
#                        pod's node.
#   --drill <pod>        a real freeze on a replica (correction 6): refuses the
#                        current leader; starts the same detached process with
#                        delay 5; reads the result every 2 s until exit_code=
#                        (up to 65 s); then waits up to 120 s until the
#                        container has restarted, the pod is Ready and /cluster
#                        shows it streaming; then a --check on it (no frozen 1
#                        left on the node). DRILL: PASS or DRILL: FAIL. The
#                        replica's restartCount goes up by 1: expected.
#   --watch <pod> --timeout <s> --label <id>
#                        the qdisc watcher (P7 brief Section 6 item 1, D313).
#                        Refuses unless <pod> is the current leader and the
#                        --check assertions pass in the same exec. Starts a
#                        detached process the same way as --run (setsid nohup,
#                        /tmp/fyp-fk-<id>.out, read back with --result) and
#                        returns. The process polls the target's qdisc
#                        (`nsenter -t <pid1> -n tc qdisc show dev eth0`, as
#                        netchaos.sh qdisc) every 0.2 s until a netem qdisc
#                        appears, writes one stamp, netem_seen_wall_ns and
#                        netem_seen_mono_ns (the node's wall and monotonic
#                        clocks; monotonic from /proc/timer_list's "now at",
#                        else /proc/uptime, named by mono_source=), and exits.
#                        Timeout: <s> (the run length, 30 to 3600 s), then
#                        netem_seen=no and exit_code=8. It never freezes and
#                        writes nothing to any cgroup file.
#   --watch-freeze <pod> --delay <s> --kill-delay <s> --timeout <s> --label <id>
#                        slow-then-crash (P7 brief Section 6 item 2, D308): the
#                        --watch poll, then the --run issuer's own
#                        freeze-then-kill <delay> s after the netem-seen stamp,
#                        killing <kill-delay> s after the confirmed freeze
#                        (1 to 49 s, as --run). The leader check runs at start
#                        only: if the target no longer leads when the freeze is
#                        due (a treatment run that switched over), the freeze
#                        still lands on that pod, now a replica (plan 3.1 item
#                        3, the prevented failure). role_at_freeze= records its
#                        role, read 1.5 s before the freeze from its own
#                        Patroni REST /patroni (bash /dev/tcp in its network
#                        namespace; the daemon has no HTTP client). No netem
#                        within the timeout: no freeze, exit_code=8.
#   --blip <pod> --freeze <s> --label <id>
#                        a freeze of <s> s (1 to 49), then a thaw, no kill
#                        (P7 brief Section 6 item 2). Refuses unless <pod> is
#                        the current leader; the freeze starts at once, like
#                        --run's. Records role_at_freeze=, the --run freeze
#                        stamps (freeze_wall_ns_before, freeze_confirmed_wall_ns)
#                        and thaw_wall_ns_before and thaw_confirmed_wall_ns
#                        (cgroup.events frozen 0 seen, polled every 10 ms for up
#                        to 2 s).
#   --kill-frozen <pod>  recovery only: if the target's cgroup shows frozen 1
#                        and no issuer is running for it (an issuer is running
#                        when a /tmp/fyp-fk-*.out names this container, has no
#                        exit_code= line, and its issuer_pid is alive),
#                        SIGKILLs its PID 1 and prints the kill lines.
#
# The detached process, in order: re-reads the PID's cgroup line and refuses
# if it no longer holds the container ID; freeze_wall_ns_before, then
# `echo 1 > <dir>/cgroup.freeze`; polls cgroup.events every 10 ms for up to
# 2 s and stamps freeze_confirmed_wall_ns on frozen 1 (else
# freeze_confirmed=no, and it still kills at the deadline, never thaws: the
# run is invalid); sleeps until <delay> s after the confirmed stamp (the first
# stamp if unconfirmed); checks again that the PID is the container's;
# kill_wall_ns_before, kill -KILL <pid>, kill_rc, kill_wall_ns_after; waits up
# to 5 s for /proc/<pid> and the cgroup directory to disappear
# (pid_gone_wall_ns=); prints exit_code=<n> last, 0 only if every step
# succeeded. Every line is key=value. Stamps are the node's wall clock in ns
# (D224: loadgen-run.sh places them on t_s).
#
# Nothing here writes 0 to any cgroup.freeze (brief 0 item 13): a frozen
# container is ended only by SIGKILL. The one exception, by name, is mode
# --blip (P7 brief Section 6 item 2): its thaw writes 0 to the cgroup it froze
# itself. Every other mode keeps the rule; tests/freeze-kill/run.sh section C
# checks that the only 0 written is inside the blip issuer.
#
# Exit: 0 done (CHECK: PASS, started, result printed with exit_code=0,
# DRILL: PASS, killed); 1 refused or failed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS run it only through eks-run.sh (FYP_TARGET=eks) or
# bootstrap-eks.sh. FYP_TARGET=incluster: inside a pod, through its
# ServiceAccount (lib/target.sh; demo console plan Section 8).
#
# Usage:
#   infra/scripts/freeze-kill.sh --check <pod>
#   infra/scripts/freeze-kill.sh --run <pod> --delay <s> --label <id>
#   infra/scripts/freeze-kill.sh --result <label> <pod>
#   infra/scripts/freeze-kill.sh --drill <pod>
#   infra/scripts/freeze-kill.sh --watch <pod> --timeout <s> --label <id>
#   infra/scripts/freeze-kill.sh --watch-freeze <pod> --delay <s> --kill-delay <s> --timeout <s> --label <id>
#   infra/scripts/freeze-kill.sh --blip <pod> --freeze <s> --label <id>
#   infra/scripts/freeze-kill.sh --kill-frozen <pod>
set -euo pipefail

CLUSTER="fyp"
NS="data"
CM_NS="chaos-mesh"
DAEMON_LABEL="app.kubernetes.io/component=chaos-daemon"
DAEMON_CONTAINER="chaos-daemon"
MEMBERS="patroni-0 patroni-1 patroni-2"
MAX_DELAY_S=49
MIN_WATCH_S=30
MAX_WATCH_S=3600
DRILL_DELAY_S=5
DRILL_STREAM_S=120
T=20s

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() {
  cat >&2 <<EOF
usage: $0 --check <pod>
       $0 --run <pod> --delay <s> --label <id>
       $0 --result <label> <pod>
       $0 --drill <pod>
       $0 --watch <pod> --timeout <s> --label <id>
       $0 --watch-freeze <pod> --delay <s> --kill-delay <s> --timeout <s> --label <id>
       $0 --blip <pod> --freeze <s> --label <id>
       $0 --kill-frozen <pod>
EOF
  exit 2
}

MODE="${1:-}"; [[ $# -ge 1 ]] && shift
POD=""; DELAY=""; LABEL=""; TIMEOUT=""; KDELAY=""; HOLD=""
whole() { [[ "$2" =~ ^[1-9][0-9]*$ ]] || die "$1 must be a whole number of seconds, got '$2'"; }
case "${MODE}" in
  --check|--drill|--kill-frozen)
    [[ $# -eq 1 ]] || usage; POD="$1" ;;
  --result)
    [[ $# -eq 2 ]] || usage; LABEL="$1"; POD="$2" ;;
  --run)
    [[ $# -ge 1 ]] || usage; POD="$1"; shift
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --delay) [[ $# -ge 2 ]] || usage; DELAY="$2"; shift 2 ;;
        --label) [[ $# -ge 2 ]] || usage; LABEL="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [[ -n "${DELAY}" && -n "${LABEL}" ]] || usage
    [[ "${DELAY}" =~ ^[1-9][0-9]*$ ]] || die "--delay must be a whole number of seconds, got '${DELAY}'"
    (( DELAY <= MAX_DELAY_S )) || die "--delay ${DELAY} s: must be below 50 s (the liveness probe can restart a frozen container from about 55 s); nothing done" ;;
  --watch)
    [[ $# -ge 1 ]] || usage; POD="$1"; shift
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --timeout) [[ $# -ge 2 ]] || usage; TIMEOUT="$2"; shift 2 ;;
        --label) [[ $# -ge 2 ]] || usage; LABEL="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [[ -n "${TIMEOUT}" && -n "${LABEL}" ]] || usage
    [[ "${TIMEOUT}" =~ ^[1-9][0-9]*$ ]] || die "--timeout must be a whole number of seconds, got '${TIMEOUT}'"
    (( TIMEOUT >= MIN_WATCH_S && TIMEOUT <= MAX_WATCH_S )) || die "--timeout ${TIMEOUT} s: must be ${MIN_WATCH_S} to ${MAX_WATCH_S} s; nothing done" ;;
  --watch-freeze)
    [[ $# -ge 1 ]] || usage; POD="$1"; shift
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --delay) [[ $# -ge 2 ]] || usage; DELAY="$2"; shift 2 ;;
        --kill-delay) [[ $# -ge 2 ]] || usage; KDELAY="$2"; shift 2 ;;
        --timeout) [[ $# -ge 2 ]] || usage; TIMEOUT="$2"; shift 2 ;;
        --label) [[ $# -ge 2 ]] || usage; LABEL="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [[ -n "${DELAY}" && -n "${KDELAY}" && -n "${TIMEOUT}" && -n "${LABEL}" ]] || usage
    whole --delay "${DELAY}"; whole --kill-delay "${KDELAY}"; whole --timeout "${TIMEOUT}"
    (( TIMEOUT >= MIN_WATCH_S && TIMEOUT <= MAX_WATCH_S )) || die "--timeout ${TIMEOUT} s: must be ${MIN_WATCH_S} to ${MAX_WATCH_S} s; nothing done"
    (( DELAY < TIMEOUT )) || die "--delay ${DELAY} s must be below --timeout ${TIMEOUT} s; nothing done"
    (( KDELAY <= MAX_DELAY_S )) || die "--kill-delay ${KDELAY} s: must be below 50 s (the liveness probe can restart a frozen container from about 55 s); nothing done" ;;
  --blip)
    [[ $# -ge 1 ]] || usage; POD="$1"; shift
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --freeze) [[ $# -ge 2 ]] || usage; HOLD="$2"; shift 2 ;;
        --label) [[ $# -ge 2 ]] || usage; LABEL="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [[ -n "${HOLD}" && -n "${LABEL}" ]] || usage
    whole --freeze "${HOLD}"
    (( HOLD <= MAX_DELAY_S )) || die "--freeze ${HOLD} s: must be below 50 s (the liveness probe can restart a frozen container from about 55 s); nothing done" ;;
  *) usage ;;
esac
[[ "${POD}" =~ ^patroni-[0-9]+$ ]] || die "the target must be a pod data/patroni-<n>, got '${POD}'; nothing done"
[[ -z "${LABEL}" || "${LABEL}" =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,63}$ ]] || die "--label must be letters, digits and dashes, got '${LABEL}'"

for tool in kubectl jq python3; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
EKS=false; [[ "${FYP_TARGET:-}" == eks ]] && EKS=true
TARGET_NAME=kind; [[ "${EKS}" == true ]] && TARGET_NAME=eks
INCLUSTER=false
if [[ "${FYP_TARGET:-}" == incluster ]]; then
  # shellcheck source=SCRIPTDIR/lib/target.sh
  source "$(dirname "${BASH_SOURCE[0]}")/lib/target.sh"
  fyp_incluster_check || exit 1
  INCLUSTER=true; TARGET_NAME=incluster
fi

WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ "${INCLUSTER}" == false && -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
if [[ "${INCLUSTER}" == true ]]; then
  CONTEXT="${FYP_CONTEXT_LABEL}"; SERVER=""   # no context; the API server is a service IP
else
  CONTEXT="$(kubectl config current-context)" || CONTEXT=""
  SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
fi
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [[ "${INCLUSTER}" == true ]]; then
  :   # the *.eks.amazonaws.com check does not apply in a pod
elif [[ "${EKS}" == true ]]; then
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "FYP_TARGET=eks but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint"
else
  [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "context '${CONTEXT}' points at an EKS endpoint (${SERVER}): run this through eks-run.sh"
fi

# ---------------------------------------------------------------- in-container script
# POSIX sh (the daemon's sh is dash). Called as:
#   sh -c "$IN" fyp-fk "$IN" <mode> <args...>
# $1 is the script itself, so the start mode can hand it to the detached
# process without copying anything into the pod. FK_PROC and FK_CG exist only
# for the offline test (tests/freeze-kill/); kubectl exec passes no
# environment, so in the pod they are always /proc and /host-sys/fs/cgroup.
# shellcheck disable=SC2016  # expanded by the shell in the pod
IN='
self=$1; mode=$2; shift 2
P=${FK_PROC:-/proc}
CG=${FK_CG:-/host-sys/fs/cgroup}
now() { date +%s%N; }
# The node monotonic clock in ns: ktime_get() from /proc/timer_list ("now
# at <ns> nsecs"; root, which the daemon is), else /proc/uptime (10 ms).
# Sets MONO and MONO_SRC (not in a subshell, so both survive).
mono() {
  MONO=$(sed -n "/^now at /{s/^now at \([0-9]*\) nsecs.*/\1/p;q;}" "$P/timer_list" 2>/dev/null)
  if [ -n "$MONO" ]; then MONO_SRC=timer_list; return; fi
  _u=$(cut -d" " -f1 "$P/uptime" 2>/dev/null)
  MONO_SRC=uptime; MONO="${_u%.*}${_u#*.}0000000"
}

# Sets PID, CGPATH and DIR for container id $1; NPID is the count found.
find_target() {
  _cid=$1; _pids=""
  for _f in "$P"/[0-9]*/cgroup; do
    grep -q "$_cid" "$_f" 2>/dev/null || continue
    _p=${_f#"$P"/}; _p=${_p%/cgroup}
    _pp=$(sed -n "s/^PPid:[[:space:]]*//p" "$P/$_p/status" 2>/dev/null)
    [ -n "$_pp" ] || continue
    _pc=$(cat "$P/$_pp/comm" 2>/dev/null)
    case $_pc in containerd-shim*) _pids="$_pids $_p" ;; esac
  done
  set -- $_pids
  NPID=$#
  PID=${1:-}
  CGPATH=""; DIR=""
  if [ "$NPID" -eq 1 ]; then
    CGPATH=$(sed -n "s/^0:://p" "$P/$PID/cgroup" 2>/dev/null)
    DIR="$CG$CGPATH"
  fi
}

# The --check assertions for container id $1. Prints key=value lines, then
# CHECK: PASS or CHECK: FAIL <reason>; returns 0 only on PASS.
check() {
  _bad=""
  fail() { [ -n "$_bad" ] || _bad="$*"; }
  fstype=$(stat -fc %T "$CG" 2>/dev/null)
  echo "cgroup_fs=$fstype"
  [ "$fstype" = cgroup2fs ] || fail "$CG is ${fstype:-unreadable}, not cgroup2fs"
  find_target "$1"
  echo "container_id=$1"
  echo "pid1_count=$NPID"
  if [ "$NPID" -eq 1 ]; then
    _comm=$(cat "$P/$PID/comm" 2>/dev/null)
    echo "pid=$PID"
    echo "pid_comm=$_comm"
    echo "pid_ppid_comm=$(cat "$P/$(sed -n "s/^PPid:[[:space:]]*//p" "$P/$PID/status")/comm" 2>/dev/null)"
    echo "cgroup_path=$CGPATH"
    echo "cgroup_dir=$DIR"
    [ "$_comm" = patroni ] || fail "PID $PID has comm ${_comm:-unreadable}, not patroni"
    case $CGPATH in /?*) ;; *) fail "PID $PID has 0:: path \"$CGPATH\", not a full path" ;; esac
    if [ -f "$DIR/cgroup.freeze" ] && [ -f "$DIR/cgroup.events" ]; then
      _fz=$(sed -n "s/^frozen //p" "$DIR/cgroup.events")
      echo "target_frozen=$_fz"
      [ "$_fz" = 0 ] || fail "target cgroup.events shows frozen ${_fz:-?}"
    else
      fail "no cgroup.freeze or cgroup.events in $DIR"
    fi
  else
    fail "found $NPID PID 1 candidates for container $1, want exactly 1"
  fi
  _self=$(sed -n "s/^0:://p" "$P/self/cgroup" 2>/dev/null)
  echo "daemon_cgroup_path=$_self"
  case $_self in /?*) [ -d "$CG$_self" ] || fail "the daemon 0:: path $_self is not under $CG" ;;
    *) fail "the daemon 0:: path \"$_self\" is not a full path: not in the host cgroup namespace" ;; esac
  _frozen=$(grep -rl --include=cgroup.events "^frozen 1" "$CG" 2>/dev/null | head -n 5 | tr "\n" " ")
  echo "node_frozen_cgroups=${_frozen:-none}"
  [ -z "$_frozen" ] || fail "cgroup.events shows frozen 1 on this node: $_frozen"
  _d=$(date +%s%N 2>/dev/null)
  echo "date_ns=$_d"
  case $_d in *[!0-9]*|"") fail "date +%s%N gave \"$_d\"" ;; *) [ ${#_d} -eq 19 ] || fail "date +%s%N gave ${#_d} digits" ;; esac
  for _t in setsid nohup sleep kill grep sed stat; do
    if command -v "$_t" >/dev/null 2>&1; then echo "tool_$_t=$(command -v "$_t")"; else fail "no $_t"; fi
  done
  sleep 0.01 2>/dev/null && echo "sleep_fraction=yes" || fail "sleep 0.01 failed"
  _tmp=$(mktemp /tmp/fyp-fk-check.XXXXXX 2>/dev/null) && rm -f "$_tmp" && echo "tmp_writable=yes" || fail "/tmp is not writable"
  echo "kernel=$(uname -r)"
  _top=${CGPATH#/}; _top=${_top%%/*}
  echo "cgroup_top=${_top:-?}"
  case $CGPATH in *.slice/*) echo "cgroup_driver=systemd (slice path)" ;; ?*) echo "cgroup_driver=cgroupfs (no slice in path)" ;; esac
  if [ -z "$_bad" ]; then echo "CHECK: PASS"; return 0; fi
  echo "CHECK: FAIL $_bad"
  return 1
}

# Sleeps until wall ns $1 (no sleep if it has passed).
sleep_until() {
  _rem=$(( $1 - $(now) ))
  if [ "$_rem" -gt 0 ]; then
    sleep "$(( _rem / 1000000000 )).$(printf %09d $(( _rem % 1000000000 )))"
  fi
}

# Sets ROLE (primary, replica, ... or unknown) and ROLE_W: the target Patroni
# REST /patroni, read from inside its network namespace with bash /dev/tcp
# (the daemon has no HTTP client), under timeout 2.
role_now() {
  ROLE_W=$(now)
  _j=$(nsenter -t "$PID" -n timeout 2 bash -c "exec 3<>/dev/tcp/127.0.0.1/8008; printf \"GET /patroni HTTP/1.0\\r\\nHost: x\\r\\n\\r\\n\" >&3; cat <&3" 2>/dev/null | tail -n 1)
  ROLE=$(printf "%s" "$_j" | sed -n "s/.*\"role\": *\"\([a-z_]*\)\".*/\1/p")
  [ -n "$ROLE" ] || ROLE=unknown
}

# The --run issuer freeze and its confirmation (moved here unchanged, so
# --watch-freeze and --blip run the same steps). Uses PID DIR; sets b, c,
# base and rc.
freeze_now() {
  b=$(now)
  echo "freeze_wall_ns_before=$b"
  echo 1 > "$DIR/cgroup.freeze"
  _wrc=$?
  echo "freeze_write_rc=$_wrc"
  [ "$_wrc" -eq 0 ] || rc=4
  c=""
  _end=$(( b + 2000000000 ))
  while [ "$(now)" -lt "$_end" ]; do
    if grep -q "^frozen 1" "$DIR/cgroup.events" 2>/dev/null; then c=$(now); break; fi
    sleep 0.01
  done
  if [ -n "$c" ]; then
    echo "freeze_confirmed_wall_ns=$c"
    base=$c
  else
    echo "freeze_confirmed=no"
    base=$b
    rc=4
  fi
}

# The --run issuer freeze-then-kill: freeze, wait <delay> s from the confirmed
# stamp (the first if unconfirmed), check the PID, kill. Uses PID DIR cid.
freeze_then_kill() { # delay_s
  freeze_now
  sleep_until $(( base + $1 * 1000000000 ))
  case $(sed -n "s/^0:://p" "$P/$PID/cgroup" 2>/dev/null) in
    *"$cid"*) kill_and_wait ;;
    *) echo "kill_skipped=the cgroup line of pid $PID no longer holds the container id"; rc=5 ;;
  esac
}

# The --watch poll, shared by --watch and --watch-freeze. Prints its lines
# (not exit_code=), sets NETEM_W, returns 0 seen, 8 timeout, 9 target lost.
watch_loop() { # timeout_s
  s0=$(now)
  echo "watch_started_wall_ns=$s0"
  _wend=$(( s0 + $1 * 1000000000 ))
  polls=0; errs=0; last_clean=""
  while [ "$(now)" -lt "$_wend" ]; do
    case $(sed -n "s/^0:://p" "$P/$PID/cgroup" 2>/dev/null) in
      *"$cid"*) ;;
      *) echo "watch_lost=the cgroup line of pid $PID no longer holds the container id"; echo "polls=$polls"
         return 9 ;;
    esac
    _tb=$(now)
    _q=$(nsenter -t "$PID" -n tc qdisc show dev eth0 2>&1); _qrc=$?
    polls=$(( polls + 1 ))
    if [ "$_qrc" -eq 0 ] && printf "%s\n" "$_q" | grep -q "^qdisc netem "; then
      NETEM_W=$(now); mono
      echo "netem_seen_wall_ns=$NETEM_W"
      echo "netem_seen_mono_ns=$MONO"
      echo "mono_source=$MONO_SRC"
      echo "detecting_poll_wall_ns_before=$_tb"
      echo "last_clean_poll_wall_ns_before=${last_clean:-none}"
      echo "qdisc_line=$(printf "%s\n" "$_q" | grep -m1 "^qdisc netem " | tr -s " ")"
      echo "polls=$polls"
      echo "read_errors=$errs"
      return 0
    fi
    if [ "$_qrc" -ne 0 ]; then
      errs=$(( errs + 1 ))
      [ "$errs" -gt 1 ] || echo "read_error_first=rc $_qrc: $(printf "%s" "$_q" | head -n 1)"
    else
      last_clean=$_tb
    fi
    sleep 0.2
  done
  echo "netem_seen=no"
  echo "last_clean_poll_wall_ns_before=${last_clean:-none}"
  echo "polls=$polls"
  echo "read_errors=$errs"
  return 8
}

# The kill and the wait, shared by the detached process and --kill-frozen.
# Uses PID, DIR, cid; sets rc.
kill_and_wait() {
  echo "kill_wall_ns_before=$(now)"
  kill -KILL "$PID"
  _krc=$?
  echo "kill_wall_ns_after=$(now)"
  echo "kill_rc=$_krc"
  [ "$_krc" -eq 0 ] || rc=6
  _end=$(( $(now) + 5000000000 ))
  while [ -e "$P/$PID" ] || [ -d "$DIR" ]; do
    [ "$(now)" -lt "$_end" ] || break
    sleep 0.05
  done
  if [ -e "$P/$PID" ] || [ -d "$DIR" ]; then
    echo "pid_gone=no"
    [ -e "$P/$PID" ] && echo "pid_still_present=$PID"
    [ -d "$DIR" ] && echo "cgroup_dir_still_present=$DIR"
    rc=7
  else
    echo "pid_gone_wall_ns=$(now)"
  fi
}

case $mode in
check)
  check "$1"
  ;;
start)
  # args: cid delay label target_pod target_node daemon_pod kind
  cid=$1; delay=$2; label=$3
  out=/tmp/fyp-fk-$label.out
  check "$cid" || { echo "START: REFUSED (check failed)"; exit 1; }
  [ ! -e "$out" ] || { echo "START: REFUSED ($out exists: label already used)"; exit 1; }
  setsid nohup sh -c "$self" fyp-fk-issuer "$self" detached "$cid" "$PID" "$DIR" "$delay" "$label" "$4" "$5" "$6" "$7" </dev/null >"$out" 2>&1 &
  echo "issuer_started_wall_ns=$(now)"
  echo "issuer_out=$out"
  echo "START: OK"
  ;;
detached)
  # args: cid pid dir delay label target_pod target_node daemon_pod kind
  cid=$1; PID=$2; DIR=$3; delay=$4
  rc=0
  echo "issuer_pid=$$"
  echo "label=$5"
  echo "kind=$9"
  echo "target_pod=$6"
  echo "target_node=$7"
  echo "daemon_pod=$8"
  echo "container_id=$cid"
  echo "pid=$PID"
  echo "cgroup_dir=$DIR"
  echo "delay_s=$delay"
  case $(sed -n "s/^0:://p" "$P/$PID/cgroup" 2>/dev/null) in
    *"$cid"*) ;;
    *) echo "refused=the cgroup line of pid $PID no longer holds the container id"; echo "exit_code=3"; exit 3 ;;
  esac
  freeze_then_kill "$delay"
  echo "exit_code=$rc"
  exit "$rc"
  ;;
watch)
  # args: cid timeout label target_pod target_node daemon_pod
  cid=$1; label=$3
  out=/tmp/fyp-fk-$label.out
  check "$cid" || { echo "WATCH: REFUSED (check failed)"; exit 1; }
  [ ! -e "$out" ] || { echo "WATCH: REFUSED ($out exists: label already used)"; exit 1; }
  setsid nohup sh -c "$self" fyp-fk-watcher "$self" watcher "$cid" "$PID" "$2" "$label" "$4" "$5" "$6" </dev/null >"$out" 2>&1 &
  echo "watcher_started_wall_ns=$(now)"
  echo "watcher_out=$out"
  echo "WATCH: OK"
  ;;
watcher)
  # args: cid pid timeout label target_pod target_node daemon_pod
  # Polls only: no write to any cgroup file, no signal to any process.
  cid=$1; PID=$2; timeout_s=$3
  echo "watcher_pid=$$"
  echo "label=$4"
  echo "kind=watch"
  echo "target_pod=$5"
  echo "target_node=$6"
  echo "daemon_pod=$7"
  echo "container_id=$cid"
  echo "pid=$PID"
  echo "timeout_s=$timeout_s"
  echo "poll_interval_s=0.2"
  watch_loop "$timeout_s"; _wl=$?
  echo "exit_code=$_wl"
  exit "$_wl"
  ;;
watchfreeze)
  # args: cid timeout label target_pod target_node daemon_pod delay_s kill_delay_s
  cid=$1; label=$3
  out=/tmp/fyp-fk-$label.out
  check "$cid" || { echo "WATCH-FREEZE: REFUSED (check failed)"; exit 1; }
  [ ! -e "$out" ] || { echo "WATCH-FREEZE: REFUSED ($out exists: label already used)"; exit 1; }
  setsid nohup sh -c "$self" fyp-fk-issuer "$self" wfissuer "$cid" "$PID" "$DIR" "$2" "$label" "$4" "$5" "$6" "$7" "$8" </dev/null >"$out" 2>&1 &
  echo "issuer_started_wall_ns=$(now)"
  echo "issuer_out=$out"
  echo "WATCH-FREEZE: OK"
  ;;
wfissuer)
  # args: cid pid dir timeout label target_pod target_node daemon_pod delay_s kill_delay_s
  cid=$1; PID=$2; DIR=$3; timeout_s=$4
  rc=0
  echo "issuer_pid=$$"
  echo "label=$5"
  echo "kind=watch-freeze"
  echo "target_pod=$6"
  echo "target_node=$7"
  echo "daemon_pod=$8"
  echo "container_id=$cid"
  echo "pid=$PID"
  echo "cgroup_dir=$DIR"
  echo "timeout_s=$timeout_s"
  echo "poll_interval_s=0.2"
  echo "freeze_after_netem_s=$9"
  echo "delay_s=${10}"
  watch_loop "$timeout_s"; _wl=$?
  if [ "$_wl" -ne 0 ]; then echo "freeze_skipped=no netem seen; nothing frozen"; echo "exit_code=$_wl"; exit "$_wl"; fi
  due=$(( NETEM_W + $9 * 1000000000 ))
  echo "freeze_due_wall_ns=$due"
  sleep_until $(( due - 1500000000 ))
  role_now
  echo "role_at_freeze=$ROLE"
  echo "role_read_wall_ns=$ROLE_W"
  sleep_until "$due"
  case $(sed -n "s/^0:://p" "$P/$PID/cgroup" 2>/dev/null) in
    *"$cid"*) ;;
    *) echo "refused=the cgroup line of pid $PID no longer holds the container id"; echo "exit_code=3"; exit 3 ;;
  esac
  freeze_then_kill "${10}"
  echo "exit_code=$rc"
  exit "$rc"
  ;;
blipstart)
  # args: cid freeze_s label target_pod target_node daemon_pod
  cid=$1; label=$3
  out=/tmp/fyp-fk-$label.out
  check "$cid" || { echo "BLIP: REFUSED (check failed)"; exit 1; }
  [ ! -e "$out" ] || { echo "BLIP: REFUSED ($out exists: label already used)"; exit 1; }
  setsid nohup sh -c "$self" fyp-fk-issuer "$self" blipissuer "$cid" "$PID" "$DIR" "$2" "$label" "$4" "$5" "$6" </dev/null >"$out" 2>&1 &
  echo "issuer_started_wall_ns=$(now)"
  echo "issuer_out=$out"
  echo "BLIP: OK"
  ;;
blipissuer)
  # args: cid pid dir freeze_s label target_pod target_node daemon_pod
  cid=$1; PID=$2; DIR=$3; hold=$4
  rc=0
  echo "issuer_pid=$$"
  echo "label=$5"
  echo "kind=blip"
  echo "target_pod=$6"
  echo "target_node=$7"
  echo "daemon_pod=$8"
  echo "container_id=$cid"
  echo "pid=$PID"
  echo "cgroup_dir=$DIR"
  echo "freeze_s=$hold"
  case $(sed -n "s/^0:://p" "$P/$PID/cgroup" 2>/dev/null) in
    *"$cid"*) ;;
    *) echo "refused=the cgroup line of pid $PID no longer holds the container id"; echo "exit_code=3"; exit 3 ;;
  esac
  role_now
  echo "role_at_freeze=$ROLE"
  echo "role_read_wall_ns=$ROLE_W"
  freeze_now
  sleep_until $(( base + hold * 1000000000 ))
  echo "thaw_wall_ns_before=$(now)"
  # The one write of 0 to a cgroup.freeze in this script, mode --blip only
  # (P7 brief Section 6 item 2): the thaw of the cgroup this issuer froze.
  echo 0 > "$DIR/cgroup.freeze"
  _trc=$?
  echo "thaw_write_rc=$_trc"
  [ "$_trc" -eq 0 ] || rc=10
  t=""
  _end=$(( $(now) + 2000000000 ))
  while [ "$(now)" -lt "$_end" ]; do
    if grep -q "^frozen 0" "$DIR/cgroup.events" 2>/dev/null; then t=$(now); break; fi
    sleep 0.01
  done
  if [ -n "$t" ]; then echo "thaw_confirmed_wall_ns=$t"; else echo "thaw_confirmed=no"; rc=10; fi
  echo "exit_code=$rc"
  exit "$rc"
  ;;
result)
  out=/tmp/fyp-fk-$1.out
  if [ -f "$out" ]; then cat "$out"; else echo "result=missing ($out)"; exit 1; fi
  ;;
killfrozen)
  cid=$1; rc=0
  find_target "$cid"
  echo "container_id=$cid"
  echo "pid1_count=$NPID"
  [ "$NPID" -eq 1 ] || { echo "KILL-FROZEN: REFUSED (found $NPID PID 1 candidates)"; exit 1; }
  echo "pid=$PID"
  echo "cgroup_dir=$DIR"
  _fz=$(sed -n "s/^frozen //p" "$DIR/cgroup.events" 2>/dev/null)
  echo "target_frozen=${_fz:-?}"
  [ "$_fz" = 1 ] || { echo "KILL-FROZEN: REFUSED (the container is not frozen; nothing done)"; exit 1; }
  for _o in /tmp/fyp-fk-*.out; do
    [ -f "$_o" ] || continue
    grep -qx "container_id=$cid" "$_o" || continue
    grep -q "^exit_code=" "$_o" && continue
    _ip=$(sed -n "s/^issuer_pid=//p" "$_o")
    if [ -n "$_ip" ] && [ -d "$P/$_ip" ]; then
      echo "KILL-FROZEN: REFUSED (issuer $_ip of $_o is still running for this container)"; exit 1
    fi
  done
  kill_and_wait
  echo "exit_code=$rc"
  [ "$rc" -eq 0 ] && echo "KILL-FROZEN: DONE" || echo "KILL-FROZEN: FAILED"
  exit "$rc"
  ;;
*)
  echo "unknown mode $mode"; exit 2 ;;
esac
'

# ---------------------------------------------------------------- laptop side
wall() { date -u +%FT%T.%3NZ; }   # labels only
mono_ns() { python3 -I -c 'import time; print(time.monotonic_ns())'; }

# Sets NODE, CID, RESTARTS and READY for pod $1 from its status.
target_info() {
  kubectl -n "${NS}" get pod "$1" -o json > "${WORK}/pod.json" || die "could not read pod ${NS}/$1"
  NODE="$(jq -r '.spec.nodeName // ""' "${WORK}/pod.json")"
  CID="$(jq -r '[.status.containerStatuses[]? | select(.name == "patroni") | .containerID // ""][0] // "" | sub("^containerd://"; "")' "${WORK}/pod.json")"
  RESTARTS="$(jq -r '[.status.containerStatuses[]? | select(.name == "patroni") | .restartCount][0] // -1' "${WORK}/pod.json")"
  READY="$(jq -r '[.status.conditions[]? | select(.type == "Ready") | .status][0] // "Unknown"' "${WORK}/pod.json")"
  [[ -n "${NODE}" ]] || die "pod ${NS}/$1 has no node"
  # --result needs only the node: it runs while the killed container restarts.
  [[ "${MODE}" == --result || "${CID}" =~ ^[0-9a-f]{64}$ ]] \
    || die "pod ${NS}/$1: container patroni has no containerd ID (got '${CID}'); is it running under containerd?"
}

# Sets DAEMON to the one Running chaos-daemon pod on node $1.
daemon_on() {
  local pods
  pods="$(kubectl -n "${CM_NS}" get pods -l "${DAEMON_LABEL}" --field-selector "spec.nodeName=$1,status.phase=Running" \
    -o go-template='{{range .items}}{{.metadata.name}}{{"\n"}}{{end}}')" || die "could not list chaos-daemon pods"
  [[ "$(grep -c . <<< "${pods}")" -eq 1 ]] || die "expected exactly one Running chaos-daemon pod on node $1, found: ${pods:-none}"
  DAEMON="${pods}"
}

dexec() { # mode args...  (one short exec into the daemon)
  timeout "${T}" kubectl -n "${CM_NS}" exec "${DAEMON}" -c "${DAEMON_CONTAINER}" -- sh -c "${IN}" fyp-fk "${IN}" "$@"
}

leader() { # Patroni /cluster through the pod proxy, the first member that answers
  local m
  for m in ${MEMBERS}; do
    if timeout "${T}" kubectl get --raw "/api/v1/namespaces/${NS}/pods/${m}:8008/proxy/cluster" > "${WORK}/cluster.json" 2>/dev/null; then
      jq -r '[.members[] | select(.role == "leader") | .name] | if length == 1 then .[0] else "" end' "${WORK}/cluster.json"
      return 0
    fi
  done
  return 1
}

start_issuer() { # delay label kind
  set +e
  dexec start "${CID}" "$1" "$2" "${POD}" "${NODE}" "${DAEMON}" "$3"
  local rc=$?
  set -e
  return "${rc}"
}

target_info "${POD}"
daemon_on "${NODE}"
echo "# freeze-kill.sh ${MODE} ${POD}, $(wall), context ${CONTEXT}, ${TARGET_NAME}"
echo "target_pod=${POD}"
echo "target_node=${NODE}"
echo "daemon_pod=${DAEMON}"

case "${MODE}" in
  --check)
    set +e; dexec check "${CID}"; rc=$?; set -e
    exit "${rc}"
    ;;
  --run)
    L="$(leader)" || die "no Patroni member answered /cluster; nothing done"
    [[ "${L}" == "${POD}" ]] || die "${POD} is not the current leader (leader: ${L:-none}); nothing done"
    echo "leader=${L}"
    start_issuer "${DELAY}" "${LABEL}" run || die "the issuer did not start; nothing frozen"
    ;;
  --result)
    set +e; dexec result "${LABEL}"; rc=$?; set -e
    exit "${rc}"
    ;;
  --watch)
    L="$(leader)" || die "no Patroni member answered /cluster; nothing done"
    [[ "${L}" == "${POD}" ]] || die "${POD} is not the current leader (leader: ${L:-none}); nothing done"
    echo "leader=${L}"
    set +e
    dexec watch "${CID}" "${TIMEOUT}" "${LABEL}" "${POD}" "${NODE}" "${DAEMON}"
    rc=$?
    set -e
    [[ "${rc}" -eq 0 ]] || die "the watcher did not start"
    ;;
  --watch-freeze)
    L="$(leader)" || die "no Patroni member answered /cluster; nothing done"
    [[ "${L}" == "${POD}" ]] || die "${POD} is not the current leader (leader: ${L:-none}); nothing done"
    echo "leader=${L}"
    set +e
    dexec watchfreeze "${CID}" "${TIMEOUT}" "${LABEL}" "${POD}" "${NODE}" "${DAEMON}" "${DELAY}" "${KDELAY}"
    rc=$?
    set -e
    [[ "${rc}" -eq 0 ]] || die "the watch-freeze issuer did not start; nothing frozen"
    ;;
  --blip)
    L="$(leader)" || die "no Patroni member answered /cluster; nothing done"
    [[ "${L}" == "${POD}" ]] || die "${POD} is not the current leader (leader: ${L:-none}); nothing done"
    echo "leader=${L}"
    set +e
    dexec blipstart "${CID}" "${HOLD}" "${LABEL}" "${POD}" "${NODE}" "${DAEMON}"
    rc=$?
    set -e
    [[ "${rc}" -eq 0 ]] || die "the blip issuer did not start; nothing frozen"
    ;;
  --kill-frozen)
    set +e; dexec killfrozen "${CID}"; rc=$?; set -e
    exit "${rc}"
    ;;
  --drill)
    L="$(leader)" || die "no Patroni member answered /cluster; nothing done"
    [[ -n "${L}" && "${L}" != "${POD}" ]] || die "${POD} is the current leader (or there is none: '${L}'); the drill runs on a replica only; nothing done"
    echo "leader=${L}"
    RESTARTS0="${RESTARTS}"
    echo "restart_count_before=${RESTARTS0}"
    DLABEL="drill-$(date -u +%Y%m%dT%H%M%SZ)-${POD}"
    start_issuer "${DRILL_DELAY_S}" "${DLABEL}" drill || { echo "DRILL: FAIL (the issuer did not start; nothing frozen)"; exit 1; }
    # The result, every 2 s, until exit_code= (delay + 60 s).
    t0="$(mono_ns)"
    deadline=$(( t0 + (DRILL_DELAY_S + 60) * 1000000000 ))
    while :; do
      sleep 2
      set +e; dexec result "${DLABEL}" > "${WORK}/result.txt" 2>&1; set -e
      grep -q '^exit_code=' "${WORK}/result.txt" && break
      (( $(mono_ns) < deadline )) || { cat "${WORK}/result.txt"; echo "DRILL: FAIL (no exit_code= after $(( DRILL_DELAY_S + 60 )) s)"; exit 1; }
    done
    cat "${WORK}/result.txt"
    ecode="$(sed -n 's/^exit_code=//p' "${WORK}/result.txt")"
    grep -q '^freeze_confirmed_wall_ns=' "${WORK}/result.txt" || { echo "DRILL: FAIL (the freeze was not confirmed)"; exit 1; }
    [[ "${ecode}" == 0 ]] || { echo "DRILL: FAIL (issuer exit_code=${ecode})"; exit 1; }
    # The member back: a new container (restartCount up), the pod Ready, and
    # /cluster showing it streaming. /cluster alone can show a stale state:
    # the member's DCS entry outlives a frozen or dead Patroni.
    deadline=$(( $(mono_ns) + DRILL_STREAM_S * 1000000000 ))
    while :; do
      if kubectl -n "${NS}" get pod "${POD}" -o json > "${WORK}/pod-now.json" 2>/dev/null; then
        RESTARTS="$(jq -r '[.status.containerStatuses[]? | select(.name == "patroni") | .restartCount][0] // -1' "${WORK}/pod-now.json")"
        READY="$(jq -r '[.status.conditions[]? | select(.type == "Ready") | .status][0] // "Unknown"' "${WORK}/pod-now.json")"
      fi
      leader > /dev/null 2>&1 || true
      state="$(jq -r --arg m "${POD}" '[.members[] | select(.name == $m) | .state][0] // "absent"' "${WORK}/cluster.json" 2>/dev/null || echo unknown)"
      if (( RESTARTS > RESTARTS0 )) && [[ "${READY}" == True && "${state}" == streaming ]]; then
        echo "member_streaming_wall=$(wall)"
        echo "streaming_after_s=$(python3 -I -c 'import sys,time; print(f"{(time.monotonic_ns()-int(sys.argv[1]))/1e9:.1f}")' "${t0}")"
        break
      fi
      (( $(mono_ns) < deadline )) || { echo "DRILL: FAIL (${POD} not back within ${DRILL_STREAM_S} s: restartCount ${RESTARTS}, Ready ${READY}, state ${state})"; exit 1; }
      sleep 5
    done
    echo "restart_count_after=${RESTARTS} (expected: before + 1; not a fault)"
    echo "-- check after the drill"
    target_info "${POD}"
    daemon_on "${NODE}"
    set +e; dexec check "${CID}"; rc=$?; set -e
    if [[ "${rc}" -eq 0 ]]; then echo "DRILL: PASS"; exit 0; fi
    echo "DRILL: FAIL (the check after the drill failed)"
    exit 1
    ;;
esac
