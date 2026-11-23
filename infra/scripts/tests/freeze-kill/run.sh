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
# C. grep: the only write to any cgroup.freeze under infra/scripts is
#    `echo 1 >`.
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

# ---------------------------------------------------------------- C. never thaw
writes="$(grep -rnE '>[[:space:]]*[^[:space:]]*cgroup\.freeze' "${SCRIPTS}" --include='*.sh' --exclude-dir=tests | grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' || true)"
others="$(grep -vE 'echo 1 > "\$DIR/cgroup\.freeze"' <<< "${writes}" | grep -v '^$' || true)"
if [[ -n "${writes}" && -z "${others}" ]]; then
  ok "C never thaw: the only cgroup.freeze write under infra/scripts: $(sed 's/^.*infra\/scripts\///' <<< "${writes}" | sed 's/^\([^:]*:[0-9]*\):[[:space:]]*/\1 /')"
else
  bad "C never thaw: writes found:"; printf '%s\n' "${writes}" | sed 's/^/    /'
fi

if [[ "${fail}" -eq 0 ]]; then echo "FREEZE-KILL TESTS: ALL PASS"; else echo "FREEZE-KILL TESTS: FAIL"; fi
exit "${fail}"
