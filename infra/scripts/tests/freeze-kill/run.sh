#!/usr/bin/env bash
# Offline tests of freeze-kill.sh (brief P5-S3 4.4 item 6). No cluster.
#
# A. The laptop side against a fake kubectl (fake-kubectl, logs every call):
#    the exec goes to the chaos-daemon pod on the target's node, container
#    chaos-daemon, through sh -c; and the refusals (bad target, delay >= 50
#    or not whole, --run on a replica, --drill on the leader, an EKS server
#    without FYP_TARGET=eks, FYP_TARGET=eks on a kind server) make no exec.
# B. The in-container script itself, extracted from freeze-kill.sh as
#    committed and run under dash (the daemon's sh) against a fake /proc and
#    a fake cgroup tree (FK_PROC, FK_CG), with a real `sleep` process as the
#    target's PID 1 and a small "kernel" loop that sets frozen 1 when
#    cgroup.freeze holds 1 and removes the fake /proc entry and cgroup
#    directory when the real process is gone. A `stat` shim reports cgroup2fs.
#    Cases: --check PASS; --check FAIL on a frozen cgroup elsewhere; start +
#    detached with delay 1 (confirmed, kill 1 s after the confirmed stamp,
#    exit_code=0, the target killed, cgroup.freeze still 1); a freeze that
#    never confirms (freeze_confirmed=no, still killed at the deadline,
#    exit_code=4, never thawed); killfrozen refusals (not frozen; an issuer
#    still running) and a kill.
#    The qdisc watcher (--watch, P7 brief Section 6 item 1): laptop-side
#    arguments and refusals (a replica, a timeout outside 30 to 3600 s, no
#    label); in-container, with an `nsenter` shim that prints a qdisc from a
#    file: netem seen after a switch (stamps on both clocks, the poll bounds,
#    exit_code=0, nothing frozen, the target alive); the /proc/uptime
#    fallback for the monotonic clock; a timeout (netem_seen=no, exit_code=8);
#    the target gone (watch_lost, exit_code=9).
#    --watch-freeze and --blip (P7 brief Section 6 item 2): laptop arguments
#    and refusals; in-container, watch-freeze freezes <delay> after the
#    netem-seen stamp on a target that is now a replica (role_at_freeze from
#    an nsenter shim that answers /patroni), kills <kill-delay> after the
#    confirmed freeze; no netem within the timeout means nothing frozen; blip
#    freezes, thaws <freeze> s after the confirmed stamp (frozen 0 seen), no
#    kill, the target alive.
# C. grep: every write to a cgroup.freeze under infra/scripts is `echo 1 >`,
#    except one `echo 0 >` inside the blip issuer (the rule lifted for --blip
#    only, by name); --run, --watch-freeze and --drill never thaw.
#
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/freeze-kill/run.sh
# ok() always returns 0, so `A && ok || bad` is if-then-else here (SC2015);
# cleanup runs from the trap (SC2317); the quoted $DIR is a literal (SC2016).
# shellcheck disable=SC2015,SC2016,SC2317
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
FK="${SCRIPTS}/freeze-kill.sh"
command -v dash >/dev/null || { echo "dash not found" >&2; exit 1; }
TMP="$(mktemp -d)"
KIDS=()
cleanup() { local p; for p in "${KIDS[@]}"; do kill "${p}" 2>/dev/null; done; rm -rf "${TMP}"; rm -f /tmp/fyp-fk-fktest-*.out; }
trap cleanup EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

# ---------------------------------------------------------------- A. laptop side
mkdir -p "${TMP}/bin" "${TMP}/scen"
cp "${HERE}/fake-kubectl" "${TMP}/bin/kubectl"
export FK_LOG="${TMP}/kubectl.log" FK_SCEN="${TMP}/scen"
KIND_SERVER="https://127.0.0.1:37191"
EKS_SERVER="https://ABCDEF0123.gr7.us-east-1.eks.amazonaws.com"
laptop() { # name want-exit want-exec(yes|no) server leader [env...] -- args...
  local name="$1" want="$2" wexec="$3" server="$4" leader="$5"; shift 5
  local envs=()
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done; shift
  printf '%s' "${server}" > "${TMP}/scen/server"; printf '%s' "${leader}" > "${TMP}/scen/leader"
  : > "${FK_LOG}"
  env -u FYP_TARGET PATH="${TMP}/bin:${PATH}" KUBECONFIG=/dev/null "${envs[@]}" "${FK}" "$@" > "${TMP}/out" 2>&1
  local rc=$? n
  n="$(grep -c -- '-n chaos-mesh exec chaos-daemon-x1 -c chaos-daemon -- sh -c' "${FK_LOG}")"
  local got_exec=no; [[ "${n}" -gt 0 ]] && got_exec=yes
  if [[ "${rc}" -eq "${want}" && "${got_exec}" == "${wexec}" ]]; then
    ok "A ${name}: exit ${rc}, exec ${got_exec}$(grep -m1 '^ERROR' "${TMP}/out" | sed 's/^/, /')"
  else
    bad "A ${name}: exit ${rc} (want ${want}), exec ${got_exec} (want ${wexec})"; sed 's/^/    /' "${TMP}/out"
  fi
}
laptop "check on a replica"            0 yes "${KIND_SERVER}" patroni-0 -- --check patroni-1
if grep -q -- '-n chaos-mesh get pods -l app.kubernetes.io/component=chaos-daemon --field-selector spec.nodeName=node-patroni-1,status.phase=Running' "${FK_LOG}" \
   && grep -q -- '-n chaos-mesh exec chaos-daemon-x1 -c chaos-daemon -- sh -c' "${FK_LOG}" && grep -qx -- ' fyp-fk ' "${FK_LOG}" \
   && grep -q -- " check $(printf '%064d' 7)\$" "${FK_LOG}"; then
  ok "A check: daemon found by label on node-patroni-1, exec -c chaos-daemon sh -c, mode check with the container ID"
else
  bad "A check: exec target or arguments wrong"; sed 's/^/    /' "${FK_LOG}" | cut -c1-200
fi
laptop "run on the leader"             0 yes "${KIND_SERVER}" patroni-1 -- --run patroni-1 --delay 30 --label r-20261123T000000Z-abcd
grep -q -- " start $(printf '%064d' 7) 30 r-20261123T000000Z-abcd patroni-1 node-patroni-1 chaos-daemon-x1 run\$" "${FK_LOG}" \
  && ok "A run: start mode with cid, delay, label, pod, node, daemon" || { bad "A run: start arguments wrong"; tail -n 2 "${FK_LOG}" | cut -c1-120; }
laptop "run on a replica refused"      1 no  "${KIND_SERVER}" patroni-0 -- --run patroni-1 --delay 30 --label x1
laptop "run delay 50 refused"          1 no  "${KIND_SERVER}" patroni-1 -- --run patroni-1 --delay 50 --label x1
laptop "run delay 2.5 refused"         1 no  "${KIND_SERVER}" patroni-1 -- --run patroni-1 --delay 2.5 --label x1
laptop "run without label (usage)"     2 no  "${KIND_SERVER}" patroni-1 -- --run patroni-1 --delay 30
laptop "target etcd-0 refused"         1 no  "${KIND_SERVER}" patroni-0 -- --check etcd-0
laptop "label with a slash refused"    1 no  "${KIND_SERVER}" patroni-0 -- --result a/b patroni-1
laptop "drill on the leader refused"   1 no  "${KIND_SERVER}" patroni-1 -- --drill patroni-1
laptop "watch on the leader"           0 yes "${KIND_SERVER}" patroni-1 -- --watch patroni-1 --timeout 300 --label w-r-20261201T000000Z-abcd
grep -q -- " watch $(printf '%064d' 7) 300 w-r-20261201T000000Z-abcd patroni-1 node-patroni-1 chaos-daemon-x1\$" "${FK_LOG}" \
  && ok "A watch: watch mode with cid, timeout, label, pod, node, daemon" || { bad "A watch: arguments wrong"; tail -n 2 "${FK_LOG}" | cut -c1-120; }
laptop "watch on a replica refused"    1 no  "${KIND_SERVER}" patroni-0 -- --watch patroni-1 --timeout 300 --label x1
laptop "watch timeout 29 refused"      1 no  "${KIND_SERVER}" patroni-1 -- --watch patroni-1 --timeout 29 --label x1
laptop "watch timeout 3601 refused"    1 no  "${KIND_SERVER}" patroni-1 -- --watch patroni-1 --timeout 3601 --label x1
laptop "watch without label (usage)"   2 no  "${KIND_SERVER}" patroni-1 -- --watch patroni-1 --timeout 300
laptop "watch-freeze on the leader"    0 yes "${KIND_SERVER}" patroni-1 -- --watch-freeze patroni-1 --delay 45 --kill-delay 30 --timeout 540 --label wf-x
grep -q -- " watchfreeze $(printf '%064d' 7) 540 wf-x patroni-1 node-patroni-1 chaos-daemon-x1 45 30\$" "${FK_LOG}" \
  && ok "A watch-freeze: watchfreeze mode with cid, timeout, label, pod, node, daemon, delay, kill-delay" || { bad "A watch-freeze: arguments wrong"; tail -n 2 "${FK_LOG}" | cut -c1-140; }
laptop "watch-freeze on a replica refused" 1 no "${KIND_SERVER}" patroni-0 -- --watch-freeze patroni-1 --delay 45 --kill-delay 30 --timeout 540 --label x1
laptop "watch-freeze kill-delay 50 refused" 1 no "${KIND_SERVER}" patroni-1 -- --watch-freeze patroni-1 --delay 45 --kill-delay 50 --timeout 540 --label x1
laptop "watch-freeze delay >= timeout refused" 1 no "${KIND_SERVER}" patroni-1 -- --watch-freeze patroni-1 --delay 60 --kill-delay 30 --timeout 60 --label x1
laptop "watch-freeze without kill-delay"  2 no "${KIND_SERVER}" patroni-1 -- --watch-freeze patroni-1 --delay 45 --timeout 540 --label x1
laptop "blip on the leader"            0 yes "${KIND_SERVER}" patroni-1 -- --blip patroni-1 --freeze 8 --label b-x
grep -q -- " blipstart $(printf '%064d' 7) 8 b-x patroni-1 node-patroni-1 chaos-daemon-x1\$" "${FK_LOG}" \
  && ok "A blip: blipstart mode with cid, freeze, label, pod, node, daemon" || { bad "A blip: arguments wrong"; tail -n 2 "${FK_LOG}" | cut -c1-140; }
laptop "blip on a replica refused"     1 no  "${KIND_SERVER}" patroni-0 -- --blip patroni-1 --freeze 8 --label x1
laptop "blip freeze 50 refused"        1 no  "${KIND_SERVER}" patroni-1 -- --blip patroni-1 --freeze 50 --label x1
laptop "blip freeze 0.5 refused"       1 no  "${KIND_SERVER}" patroni-1 -- --blip patroni-1 --freeze 0.5 --label x1
laptop "EKS server, FYP_TARGET unset"  1 no  "${EKS_SERVER}"  patroni-0 -- --check patroni-1
laptop "FYP_TARGET=eks, kind server"   1 no  "${KIND_SERVER}" patroni-0 FYP_TARGET=eks -- --check patroni-1
laptop "FYP_TARGET=eks, EKS server"    0 yes "${EKS_SERVER}"  patroni-0 FYP_TARGET=eks -- --check patroni-1

# ---------------------------------------------------------------- B. in-container script
IN_FILE="${TMP}/in.sh"
awk "/^IN='\$/ {f = 1; next} f && /^'\$/ {exit} f" "${FK}" > "${IN_FILE}"
[[ -s "${IN_FILE}" ]] || { bad "B: could not extract the in-container script"; exit 1; }
IN="$(cat "${IN_FILE}")"
CID="$(printf '%064d' 42)"
mkdir -p "${TMP}/shim"
printf '#!/bin/sh\necho cgroup2fs\n' > "${TMP}/shim/stat"; chmod +x "${TMP}/shim/stat"
# nsenter shim for the watcher: prints the qdisc in $FK_QDISC (rc 0).
printf '#!/bin/sh\ncase " $* " in *" bash "*) cat "$FK_ROLE" ;; *) cat "$FK_QDISC" ;; esac\n' > "${TMP}/shim/nsenter"; chmod +x "${TMP}/shim/nsenter"
export FK_QDISC="${TMP}/qdisc-now" FK_ROLE="${TMP}/role-now"
printf 'HTTP/1.0 200 OK\r\n\r\n{"state": "running", "role": "primary", "timeline": 16}' > "${FK_ROLE}"

setup_tree() { # -> sets FP FG TPID TDIR; starts the target and the kernel loop
  FP="${TMP}/proc-$1"; FG="${TMP}/cg-$1"
  sleep 300 & TPID=$!; disown; KIDS+=("${TPID}")
  local shim=999991 child=999992 rel="/kubepods.slice/kubepods-burstable.slice/kubepods-burstable-podx.slice/cri-containerd-${CID}.scope"
  mkdir -p "${FP}/${TPID}" "${FP}/${shim}" "${FP}/${child}" "${FP}/self" "${FG}${rel}" "${FG}/kubepods.slice/daemon.scope" "${FG}/system.slice/other.scope"
  printf '0::%s\n' "${rel}" > "${FP}/${TPID}/cgroup"; printf 'Name:\tpatroni\nPPid:\t%s\n' "${shim}" > "${FP}/${TPID}/status"; echo patroni > "${FP}/${TPID}/comm"
  printf '0::/system.slice/containerd.service\n' > "${FP}/${shim}/cgroup"; printf 'PPid:\t1\n' > "${FP}/${shim}/status"; echo containerd-shim > "${FP}/${shim}/comm"
  printf '0::%s\n' "${rel}" > "${FP}/${child}/cgroup"; printf 'PPid:\t%s\n' "${TPID}" > "${FP}/${child}/status"; echo patroni > "${FP}/${child}/comm"
  printf '0::/kubepods.slice/daemon.scope\n' > "${FP}/self/cgroup"
  TDIR="${FG}${rel}"
  echo 0 > "${TDIR}/cgroup.freeze"; printf 'populated 1\nfrozen 0\n' > "${TDIR}/cgroup.events"
  printf 'populated 1\nfrozen 0\n' > "${FG}/system.slice/other.scope/cgroup.events"
  (
    while :; do
      if [[ "${2:-confirm}" == confirm && -f "${TDIR}/cgroup.freeze" && "$(cat "${TDIR}/cgroup.freeze" 2>/dev/null)" == 1 ]]; then
        printf 'populated 1\nfrozen 1\n' > "${TDIR}/cgroup.events"
      fi
      if [[ "${3:-}" == thaw && -f "${TDIR}/cgroup.freeze" && "$(cat "${TDIR}/cgroup.freeze" 2>/dev/null)" == 0 ]] \
         && grep -q '^frozen 1' "${TDIR}/cgroup.events" 2>/dev/null; then
        printf 'populated 1\nfrozen 0\n' > "${TDIR}/cgroup.events"
      fi
      if ! kill -0 "${TPID}" 2>/dev/null; then rm -rf "${FP:?}/${TPID}" "${TDIR:?}"; exit 0; fi
      sleep 0.02
    done
  ) & KIDS+=("$!"); disown
}
incont() { # mode args...  (dash, fake roots, stat shim)
  FK_PROC="${FP}" FK_CG="${FG}" PATH="${TMP}/shim:${PATH}" dash -c "${IN}" fyp-fk "${IN}" "$@"
}
kv() { sed -n "s/^$1=//p" "$2" | head -n 1; }

setup_tree check
incont check "${CID}" > "${TMP}/b1" 2>&1; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -qx 'CHECK: PASS' "${TMP}/b1" && grep -qx "pid=${TPID}" "${TMP}/b1" && grep -qx 'pid1_count=1' "${TMP}/b1" \
   && grep -qx 'cgroup_driver=systemd (slice path)' "${TMP}/b1"; then
  ok "B check: PASS, one PID 1 (${TPID}, the child excluded), systemd layout"
else bad "B check"; sed 's/^/    /' "${TMP}/b1"; fi
printf 'populated 1\nfrozen 1\n' > "${FG}/system.slice/other.scope/cgroup.events"
incont check "${CID}" > "${TMP}/b2" 2>&1; rc=$?
[[ "${rc}" -eq 1 ]] && grep -q '^CHECK: FAIL cgroup.events shows frozen 1 on this node' "${TMP}/b2" \
  && ok "B check: FAIL on a frozen cgroup elsewhere on the node" || { bad "B check frozen elsewhere"; sed 's/^/    /' "${TMP}/b2"; }
incont check "$(printf '%064d' 43)" > "${TMP}/b3" 2>&1; rc=$?
[[ "${rc}" -eq 1 ]] && grep -q '^CHECK: FAIL found 0 PID 1 candidates' "${TMP}/b3" \
  && ok "B check: FAIL for an unknown container" || { bad "B check unknown container"; sed 's/^/    /' "${TMP}/b3"; }
kill "${TPID}" 2>/dev/null

run_issuer() { # name confirm|noconfirm want-exit min-gap-ms
  # The kill comes <delay> (1 s) after the confirmed stamp; unconfirmed, the
  # 2 s confirmation poll ends first, so the kill comes 2 s after the first
  # stamp (the real delays, ttl + 10 s, are far above 2 s).
  setup_tree "$1" "$2"
  local lbl="fktest-$1-$$" out
  out="/tmp/fyp-fk-${lbl}.out"
  incont start "${CID}" 1 "${lbl}" patroni-1 node-1 chaos-daemon-x1 run > "${TMP}/start-$1" 2>&1
  local rc=$?
  grep -qx 'START: OK' "${TMP}/start-$1" || { bad "B $1: start exit ${rc}"; sed 's/^/    /' "${TMP}/start-$1"; return; }
  local t=0
  until grep -q '^exit_code=' "${out}" 2>/dev/null; do sleep 0.1; t=$(( t + 1 )); [[ "${t}" -lt 150 ]] || break; done
  cp "${out}" "${TMP}/res-$1"
  local ec b c kb ka
  ec="$(kv exit_code "${out}")"; b="$(kv freeze_wall_ns_before "${out}")"; c="$(kv freeze_confirmed_wall_ns "${out}")"
  kb="$(kv kill_wall_ns_before "${out}")"; ka="$(kv kill_wall_ns_after "${out}")"
  local base="${c:-${b}}" alive=no
  kill -0 "${TPID}" 2>/dev/null && alive=yes
  local gap_ms=$(( (kb - base) / 1000000 ))
  if [[ "${ec}" == "$3" && -n "${kb}" && -n "${ka}" && "${alive}" == no && "$(cat "${TDIR}/cgroup.freeze" 2>/dev/null || echo gone)" != 0 \
        && "${gap_ms}" -ge "$4" && "${gap_ms}" -lt $(( $4 + 300 )) ]]; then
    ok "B $1: exit_code=${ec}, $( [[ -n "${c}" ]] && echo "confirmed $(( (c - b) / 1000 )) us after the write" || grep -m1 '^freeze_confirmed=' "${out}"), kill ${gap_ms} ms after $( [[ -n "${c}" ]] && echo confirmed || echo the first stamp), target killed, never thawed, $(grep -c '=' "${out}") key=value lines"
  else
    bad "B $1: exit_code=${ec} (want $3), kill gap ${gap_ms} ms, target alive ${alive}"; sed 's/^/    /' "${out}"
  fi
  grep -qvE '^[a-z_0-9]+=' "${out}" && { bad "B $1: a line that is not key=value"; grep -vE '^[a-z_0-9]+=' "${out}" | sed 's/^/    /'; }
}
run_issuer confirmed confirm 0 1000
run_issuer unconfirmed noconfirm 4 2000
for k in issuer_pid label kind target_pod target_node daemon_pod container_id pid cgroup_dir delay_s freeze_wall_ns_before freeze_confirmed_wall_ns kill_wall_ns_before kill_rc kill_wall_ns_after pid_gone_wall_ns exit_code; do
  grep -q "^${k}=" "${TMP}/res-confirmed" || bad "B confirmed: no ${k}= line"
done
[[ "$(tail -n 1 "${TMP}/res-confirmed")" == exit_code=0 ]] && ok "B confirmed: every key present, exit_code= last" || bad "B confirmed: exit_code not last"

setup_tree killfrozen
incont killfrozen "${CID}" > "${TMP}/k1" 2>&1; rc=$?
[[ "${rc}" -eq 1 ]] && grep -q 'not frozen; nothing done' "${TMP}/k1" && kill -0 "${TPID}" 2>/dev/null \
  && ok "B killfrozen: refused on a container that is not frozen" || { bad "B killfrozen not frozen"; sed 's/^/    /' "${TMP}/k1"; }
printf 'populated 1\nfrozen 1\n' > "${TDIR}/cgroup.events"
printf 'issuer_pid=%s\ncontainer_id=%s\n' "$$" "${CID}" > "/tmp/fyp-fk-fktest-running-$$.out"
mkdir -p "${FP}/$$"   # the issuer's pid in the fake /proc: alive
incont killfrozen "${CID}" > "${TMP}/k2" 2>&1; rc=$?
[[ "${rc}" -eq 1 ]] && grep -q 'is still running for this container' "${TMP}/k2" && kill -0 "${TPID}" 2>/dev/null \
  && ok "B killfrozen: refused while an issuer is running" || { bad "B killfrozen issuer running"; sed 's/^/    /' "${TMP}/k2"; }
echo "exit_code=0" >> "/tmp/fyp-fk-fktest-running-$$.out"
incont killfrozen "${CID}" > "${TMP}/k3" 2>&1; rc=$?
sleep 0.2
[[ "${rc}" -eq 0 ]] && grep -qx 'KILL-FROZEN: DONE' "${TMP}/k3" && ! kill -0 "${TPID}" 2>/dev/null && grep -q '^pid_gone_wall_ns=' "${TMP}/k3" \
  && ok "B killfrozen: frozen, no issuer running: killed" || { bad "B killfrozen kill"; sed 's/^/    /' "${TMP}/k3"; }

run_watch() { # name timeout netem-after-s(or never|lose) mono(timer_list|uptime) want-exit
  setup_tree "w$1"
  case "$4" in
    timer_list) printf 'Timer List Version: v0.9\nHRTIMER_MAX_CLOCK_BASES: 8\nnow at 123456789012 nsecs\n' > "${FP}/timer_list" ;;
    uptime) printf '12345.67 999.00\n' > "${FP}/uptime" ;;
  esac
  echo 'qdisc noqueue 0: root refcnt 2 ' > "${FK_QDISC}"
  local lbl="fktest-w$1-$$" out
  out="/tmp/fyp-fk-${lbl}.out"
  incont watch "${CID}" "$2" "${lbl}" patroni-1 node-1 chaos-daemon-x1 > "${TMP}/wstart-$1" 2>&1
  grep -qx 'WATCH: OK' "${TMP}/wstart-$1" || { bad "B watch $1: start"; sed 's/^/    /' "${TMP}/wstart-$1"; return; }
  local switch_ns=""
  case "$3" in
    never) ;;
    lose) sleep 0.5; kill "${TPID}" ;;
    *) sleep "$3"; switch_ns="$(date +%s%N)"
       echo 'qdisc netem 1: root refcnt 17 limit 1000 delay 5ms' > "${FK_QDISC}" ;;
  esac
  local t=0
  until grep -q '^exit_code=' "${out}" 2>/dev/null; do sleep 0.1; t=$(( t + 1 )); [[ "${t}" -lt 100 ]] || break; done
  cp "${out}" "${TMP}/wres-$1"
  local ec w m lc polls alive=no fz
  ec="$(kv exit_code "${out}")"; w="$(kv netem_seen_wall_ns "${out}")"; m="$(kv netem_seen_mono_ns "${out}")"
  lc="$(kv last_clean_poll_wall_ns_before "${out}")"; polls="$(kv polls "${out}")"
  kill -0 "${TPID}" 2>/dev/null && alive=yes
  fz="$(cat "${TDIR}/cgroup.freeze" 2>/dev/null || echo gone)"
  grep -qvE '^[a-z_0-9]+=' "${out}" && { bad "B watch $1: a line that is not key=value"; sed 's/^/    /' "${out}"; }
  grep -qE '^(freeze|kill)_' "${out}" && bad "B watch $1: a freeze or kill line"
  [[ "${ec}" == "$5" ]] || { bad "B watch $1: exit_code=${ec} (want $5)"; sed 's/^/    /' "${out}"; return; }
  case "$1" in
    seen|uptime)
      local lag_ms=$(( (w - switch_ns) / 1000000 ))
      if [[ -n "${w}" && "${lag_ms}" -ge 0 && "${lag_ms}" -lt 600 && "${lc}" =~ ^[0-9]{19}$ && "${lc}" -lt "${switch_ns}" \
            && "${polls}" -ge 2 && "${fz}" == 0 && "${alive}" == yes ]]; then
        ok "B watch $1: netem seen ${lag_ms} ms after the switch, last clean poll before it, ${polls} polls, mono ${m} ($(kv mono_source "${out}")), nothing frozen, target alive"
      else bad "B watch $1: lag ${lag_ms} ms, last clean ${lc}, polls ${polls}, freeze ${fz}, alive ${alive}"; sed 's/^/    /' "${out}"; fi
      [[ "$4" == timer_list && "${m}" == 123456789012 && "$(kv mono_source "${out}")" == timer_list ]] \
        || [[ "$4" == uptime && "${m}" == 12345670000000 && "$(kv mono_source "${out}")" == uptime ]] \
        || bad "B watch $1: mono ${m} from $(kv mono_source "${out}") (want the $4 value)" ;;
    timeout)
      grep -qx 'netem_seen=no' "${out}" && [[ -z "${w}" && "${fz}" == 0 && "${alive}" == yes ]] \
        && ok "B watch timeout: netem_seen=no, exit_code=8 after ${polls} polls, nothing frozen" || { bad "B watch timeout"; sed 's/^/    /' "${out}"; } ;;
    lost)
      grep -q '^watch_lost=' "${out}" && ok "B watch lost: the target gone, watch_lost, exit_code=9" || { bad "B watch lost"; sed 's/^/    /' "${out}"; } ;;
  esac
  kill "${TPID}" 2>/dev/null
}
run_watch seen    30 0.7   timer_list 0
run_watch uptime  30 0.5   uptime     0
run_watch timeout 1  never timer_list 8
run_watch lost    30 lose  timer_list 9
for k in watcher_pid label kind target_pod target_node daemon_pod container_id pid timeout_s poll_interval_s watch_started_wall_ns \
         netem_seen_wall_ns netem_seen_mono_ns mono_source detecting_poll_wall_ns_before last_clean_poll_wall_ns_before qdisc_line polls read_errors exit_code; do
  grep -q "^${k}=" "${TMP}/wres-seen" || bad "B watch seen: no ${k}= line"
done
[[ "$(tail -n 1 "${TMP}/wres-seen")" == exit_code=0 ]] && ok "B watch seen: every key present, exit_code= last" || bad "B watch seen: exit_code not last"

# --watch-freeze: netem appears 0.5 s in; the target answers role replica
# (a treatment run switched over before the freeze); freeze 1 s after the
# netem stamp, kill 1 s after the confirmed freeze.
setup_tree wf confirm
printf 'HTTP/1.0 200 OK\r\n\r\n{"state": "running", "role": "replica", "timeline": 17}' > "${FK_ROLE}"
printf 'Timer List Version: v0.9\nnow at 5000000000 nsecs\n' > "${FP}/timer_list"
echo 'qdisc noqueue 0: root refcnt 2 ' > "${FK_QDISC}"
lbl="fktest-wf-$$"; out="/tmp/fyp-fk-${lbl}.out"
incont watchfreeze "${CID}" 30 "${lbl}" patroni-1 node-1 chaos-daemon-x1 1 1 > "${TMP}/wfstart" 2>&1
if grep -qx 'WATCH-FREEZE: OK' "${TMP}/wfstart"; then
  sleep 0.5; echo 'qdisc netem 1: root refcnt 17 limit 1000 delay 5ms' > "${FK_QDISC}"
  t=0; until grep -q '^exit_code=' "${out}" 2>/dev/null; do sleep 0.1; t=$(( t + 1 )); [[ "${t}" -lt 100 ]] || break; done
  cp "${out}" "${TMP}/wfres"
  ns="$(kv netem_seen_wall_ns "${out}")"; due="$(kv freeze_due_wall_ns "${out}")"; fb="$(kv freeze_wall_ns_before "${out}")"
  fc="$(kv freeze_confirmed_wall_ns "${out}")"; kb="$(kv kill_wall_ns_before "${out}")"
  alive=no; kill -0 "${TPID}" 2>/dev/null && alive=yes
  d1=$(( (fb - ns) / 1000000 )); d2=$(( (kb - fc) / 1000000 ))
  if [[ "$(kv exit_code "${out}")" == 0 && "${due}" == $(( ns + 1000000000 )) && "${d1}" -ge 1000 && "${d1}" -lt 1300 \
        && "${d2}" -ge 1000 && "${d2}" -lt 1300 && "$(kv role_at_freeze "${out}")" == replica && "${alive}" == no ]]; then
    ok "B watch-freeze: netem seen, freeze ${d1} ms after it, role_at_freeze=replica (the freeze lands on a replica), kill ${d2} ms after the confirmed freeze, exit_code=0"
  else
    bad "B watch-freeze: exit $(kv exit_code "${out}"), freeze ${d1} ms after netem, kill ${d2} ms after confirmed, role $(kv role_at_freeze "${out}"), alive ${alive}"; sed 's/^/    /' "${out}"
  fi
  grep -qvE '^[a-z_0-9]+=' "${out}" && { bad "B watch-freeze: a line that is not key=value"; grep -vE '^[a-z_0-9]+=' "${out}" | sed 's/^/    /'; }
  for k in issuer_pid kind netem_seen_wall_ns netem_seen_mono_ns mono_source freeze_after_netem_s delay_s freeze_due_wall_ns role_at_freeze role_read_wall_ns \
           freeze_wall_ns_before freeze_write_rc freeze_confirmed_wall_ns kill_wall_ns_before kill_rc kill_wall_ns_after pid_gone_wall_ns exit_code; do
    grep -q "^${k}=" "${TMP}/wfres" || bad "B watch-freeze: no ${k}= line"
  done
else bad "B watch-freeze: start"; sed 's/^/    /' "${TMP}/wfstart"; fi
printf 'HTTP/1.0 200 OK\r\n\r\n{"state": "running", "role": "primary", "timeline": 16}' > "${FK_ROLE}"

setup_tree wfnone confirm
echo 'qdisc noqueue 0: root refcnt 2 ' > "${FK_QDISC}"
lbl="fktest-wfnone-$$"; out="/tmp/fyp-fk-${lbl}.out"
incont watchfreeze "${CID}" 1 "${lbl}" patroni-1 node-1 chaos-daemon-x1 1 1 > "${TMP}/wfnstart" 2>&1
t=0; until grep -q '^exit_code=' "${out}" 2>/dev/null; do sleep 0.1; t=$(( t + 1 )); [[ "${t}" -lt 60 ]] || break; done
if [[ "$(kv exit_code "${out}")" == 8 ]] && grep -q '^freeze_skipped=' "${out}" && ! grep -q '^freeze_wall_ns_before=' "${out}" \
   && [[ "$(cat "${TDIR}/cgroup.freeze")" == 0 ]] && kill -0 "${TPID}" 2>/dev/null; then
  ok "B watch-freeze no netem: exit_code=8, freeze_skipped, nothing frozen, the target alive"
else bad "B watch-freeze no netem"; sed 's/^/    /' "${out}"; fi
kill "${TPID}" 2>/dev/null

# --blip: freeze, thaw 1 s after the confirmed stamp, no kill.
setup_tree blip confirm thaw
lbl="fktest-blip-$$"; out="/tmp/fyp-fk-${lbl}.out"
incont blipstart "${CID}" 1 "${lbl}" patroni-1 node-1 chaos-daemon-x1 > "${TMP}/bstart" 2>&1
if grep -qx 'BLIP: OK' "${TMP}/bstart"; then
  t=0; until grep -q '^exit_code=' "${out}" 2>/dev/null; do sleep 0.1; t=$(( t + 1 )); [[ "${t}" -lt 60 ]] || break; done
  fc="$(kv freeze_confirmed_wall_ns "${out}")"; tb="$(kv thaw_wall_ns_before "${out}")"; tc="$(kv thaw_confirmed_wall_ns "${out}")"
  hold=$(( (tb - fc) / 1000000 )); alive=no; kill -0 "${TPID}" 2>/dev/null && alive=yes
  if [[ "$(kv exit_code "${out}")" == 0 && "${hold}" -ge 1000 && "${hold}" -lt 1300 && -n "${tc}" && "${alive}" == yes \
        && "$(cat "${TDIR}/cgroup.freeze")" == 0 && "$(kv role_at_freeze "${out}")" == primary ]] && ! grep -qE '^kill_' "${out}"; then
    ok "B blip: frozen ${hold} ms from the confirmed stamp, thawed (frozen 0 seen $(( (tc - tb) / 1000 )) us after the write), no kill, target alive, role_at_freeze=primary"
  else bad "B blip: exit $(kv exit_code "${out}"), hold ${hold} ms, thaw_confirmed ${tc:-none}, alive ${alive}"; sed 's/^/    /' "${out}"; fi
  grep -qvE '^[a-z_0-9]+=' "${out}" && bad "B blip: a line that is not key=value"
else bad "B blip: start"; sed 's/^/    /' "${TMP}/bstart"; fi
kill "${TPID}" 2>/dev/null

# ---------------------------------------------------------------- C. never thaw
writes="$(grep -rnE '>[[:space:]]*[^[:space:]]*cgroup\.freeze' "${SCRIPTS}" --include='*.sh' --exclude-dir=tests | grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' || true)"
ones="$(grep -E 'echo 1 > "\$DIR/cgroup\.freeze"' <<< "${writes}" || true)"
zeros="$(grep -E 'echo 0 > "\$DIR/cgroup\.freeze"' <<< "${writes}" || true)"
others="$(grep -vE 'echo [01] > "\$DIR/cgroup\.freeze"' <<< "${writes}" | grep -v '^$' || true)"
# The blip issuer's block in freeze-kill.sh: from "blipissuer)" to its ";;".
blip_lines="$(awk '/^blipissuer\)/ {f = 1} f {print NR} f && /^  ;;$/ {exit}' "${FK}" | tr '\n' ' ')"
zero_line="$(sed -n 's/^[^:]*freeze-kill\.sh:\([0-9]*\):.*/\1/p' <<< "${zeros}")"
if [[ -n "${ones}" && "$(grep -c . <<< "${ones}")" -eq 1 && "$(grep -c . <<< "${zeros}")" -eq 1 && -z "${others}" \
      && -n "${zero_line}" && " ${blip_lines} " == *" ${zero_line} "* ]]; then
  ok "C never thaw outside --blip: one 'echo 1 >' ($(sed 's/^.*infra\/scripts\///; s/:[[:space:]]*echo.*//' <<< "${ones}")) and one 'echo 0 >' at freeze-kill.sh:${zero_line}, inside the blip issuer (lines $(awk '{print $1"-"$NF}' <<< "${blip_lines}")); no other write"
else
  bad "C never thaw: writes found:"; printf '%s\n' "${writes}" | sed 's/^/    /'; echo "    blip issuer lines: ${blip_lines}"
fi

if [[ "${fail}" -eq 0 ]]; then echo "FREEZE-KILL TESTS: ALL PASS"; else echo "FREEZE-KILL TESTS: FAIL"; fi
exit "${fail}"
