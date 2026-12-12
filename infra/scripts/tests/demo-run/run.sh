#!/usr/bin/env bash
# Offline tests of experiment/demo-run.sh (demo console plan 5.3 and 6;
# package A4). No cluster, no AWS: demo-run.sh runs in a scratch repository
# whose six leaf scripts and kubectl are fakes (fake/fake.py, a scripted
# cluster on a virtual clock: the fake `date +%s%N` prints it and the fake
# `sleep` advances it), and every other script under infra/scripts/ is a fake
# that logs a forbidden call. aws and kind are fakes that do the same.
#   A. Three full runs: kind slow-then-crash proactive (a switchback in
#      preparing, the act's promotion, the freeze on the faulted member);
#      incluster (FYP_CLUSTER=eks) slow-recovers reactive with the us-east-1b
#      member designated by zone; eks slow-recovers proactive with
#      --designated. Phase order, milestones, report, the leaf calls and their
#      arguments, the inject file, the files written.
#   B. The inject file arriving; the fault timeout (exit 3).
#   C. SIGTERM to the process group in preparing, in fault_armed, in
#      observing before the freeze and after it: the trap's steps in order,
#      never a thaw, exit 3.
#   D. A failed gate (exit 2, twice: a frozen cgroup, the kind parameter set
#      expected under FYP_CLUSTER=kind); failed leaf scripts (exit 1: loadgen
#      start, the issuer, the apply, a stale warm-up); the trap's NetworkChaos
#      rule (demo-delay-* in data deleted, any other left alone and reported).
#   E. Refusals (exit 1, nothing called): --dir outside docs/evidence/demo/,
#      nested or through ..; bad arguments; FYP_TARGET unset; incluster without
#      KUBERNETES_SERVICE_HOST; incluster without FYP_CLUSTER.
#   F. Every stdout line of every run is valid JSON of a 5.3 type (fake/
#      check_out.py); no forbidden script, aws or kind call in any run; the
#      script names only the six leaf scripts.
#   R. The recommend arm (package R1; D608 to D611): approve, decline and
#      expiry on both scenarios; too late, by the crossing and by its
#      detection; no crossing; the leader already moved; a switchover that is
#      refused, fails, or hangs with and without a new leader; a decision file
#      after the deadline, or with other content; an abort while pending and
#      while the switchover runs; a stale decision file.
#   G. The two extracted blocks: the non-stale evaluation count and the act
#      line. With FYP_EVIDENCE=<docs/evidence/runs folder>, the act time on
#      a87c and 90b8 against the near-placed act (skipped without it).
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/demo-run/run.sh
# shellcheck disable=SC2015,SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
SRC="${SCRIPTS}/experiment/demo-run.sh"
FAKE="${HERE}/fake/fake.py"
CHECK="${HERE}/fake/check_out.py"
TMP="$(mktemp -d)"
trap 'pkill -KILL -s 0 -f "${TMP}" 2>/dev/null; rm -rf "${TMP}"' EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }
REAL_DATE="$(command -v date)"; REAL_SLEEP="$(command -v sleep)"
SIX="cp-ctl.sh netchaos.sh freeze-kill.sh switchover.sh pre-run-gate.sh db-reset.sh"

# ---------------------------------------------------------------- the scratch repository
R="${TMP}/repo"
mkdir -p "${R}/infra/scripts/experiment/lib" "${R}/infra/scripts/experiment/scenarios" "${R}/infra/scripts/lib" \
  "${R}/infra/charts/control-plane" "${R}/docs/evidence/demo" "${TMP}/bin" "${TMP}/home" "${TMP}/tmp"
cp "${SRC}" "${R}/infra/scripts/experiment/demo-run.sh"
cp "${SCRIPTS}/experiment/lib/scenario.py" "${R}/infra/scripts/experiment/lib/"
cp "${SCRIPTS}/experiment/scenarios/"*.yaml "${R}/infra/scripts/experiment/scenarios/"
cp "${SCRIPTS}/lib/target.sh" "${R}/infra/scripts/lib/"
cp "${SCRIPTS}/../charts/control-plane/values-eks.yaml" "${SCRIPTS}/../charts/control-plane/values-local.yaml" "${R}/infra/charts/control-plane/"
forbidden() { printf '#!/bin/sh\necho "%s $*" >> "%s/forbidden.log"\nexit 99\n' "$1" "${TMP}" > "$2"; chmod +x "$2"; }
for f in "${SCRIPTS}"/*.sh "${SCRIPTS}"/experiment/*.sh; do
  n="${f#"${SCRIPTS}"/}"
  [[ "${n}" == experiment/demo-run.sh ]] && continue
  if [[ " ${SIX} " == *" ${n} "* ]]; then
    printf '#!/bin/sh\nexec python3 -I "%s" %s "$@"\n' "${FAKE}" "${n}" > "${R}/infra/scripts/${n}"; chmod +x "${R}/infra/scripts/${n}"
  else
    forbidden "${n}" "${R}/infra/scripts/${n}"
  fi
done
for f in "${SCRIPTS}"/lib/*; do
  n="${f##*/}"; [[ "${n}" == target.sh ]] && continue
  printf 'echo "lib/%s used" >> "%s/forbidden.log"\nexit 99\n' "${n}" "${TMP}" > "${R}/infra/scripts/lib/${n}"
done
printf '#!/bin/sh\nexec python3 -I "%s" kubectl "$@"\n' "${FAKE}" > "${TMP}/bin/kubectl"
forbidden aws "${TMP}/bin/aws"; forbidden kind "${TMP}/bin/kind"
cat > "${TMP}/bin/date" <<EOF
#!/usr/bin/env bash
if [[ \$# -eq 1 && "\$1" == "+%s%N" ]]; then
  # FAKE_INJECT_ON_DATE_AFTER_S: the inject file appears on the first clock
  # read after that many seconds of 0.2 s polls, between two checks (F4).
  if [[ -n "\${FAKE_INJECT_ON_DATE_AFTER_S:-}" && -n "\${FAKE_INJECT_FILE:-}" ]]; then
    n=\$(cat "\${FAKE_STATE}/inject-polls" 2>/dev/null || echo 0)
    (( n * 2 >= FAKE_INJECT_ON_DATE_AFTER_S * 10 )) && : > "\${FAKE_INJECT_FILE}"
  fi
  cat "\${FAKE_STATE}/clock"; exit 0
fi
exec "${REAL_DATE}" "\$@"
EOF
cat > "${TMP}/bin/sleep" <<EOF
#!/usr/bin/env bash
# The virtual sleep: advances FAKE_STATE/clock. FAKE_HOLD_SLEEP=<arg>: the
# first sleep with that argument blocks for real (touching held) until killed.
# FAKE_INJECT_FILE: the 0.2 s polls create it after FAKE_INJECT_AFTER_S.
a="\$1"
if [[ -n "\${FAKE_HOLD_SLEEP:-}" && "\${a}" == "\${FAKE_HOLD_SLEEP}" && ! -e "\${FAKE_STATE}/held" ]]; then
  : > "\${FAKE_STATE}/held"; exec "${REAL_SLEEP}" 300
fi
if [[ "\${a}" == 0.2 && -n "\${FAKE_INJECT_FILE:-}" ]]; then
  n=\$(( \$(cat "\${FAKE_STATE}/inject-polls" 2>/dev/null || echo 0) + 1 )); echo "\${n}" > "\${FAKE_STATE}/inject-polls"
  [[ -n "\${FAKE_INJECT_ON_DATE_AFTER_S:-}" ]] || (( n * 2 < \${FAKE_INJECT_AFTER_S:-3} * 10 )) || : > "\${FAKE_INJECT_FILE}"
fi
w="\${a%%.*}"; f=""; [[ "\${a}" == *.* ]] && f="\${a#*.}"; f="\${f}000000000"; f="\${f:0:9}"
ns=\$(( 10#\${w:-0} * 1000000000 + 10#\${f} ))
# FAKE_SYNC=1: the clock moves only once every background child of this run
# has ended or waits for a later virtual time, before and after the step, so
# the recommend runs are the same every time.
sync() {
  local sid pid stat args until_ns n busy
  [[ "\${FAKE_SYNC:-}" == 1 ]] || return 0
  sid="\$(ps -o sid= -p \$\$ | tr -d ' ')"
  for n in {1..400}; do
    busy=0
    while read -r pid stat args; do
      [[ "\${stat}" == Z* || "\${pid}" == "\$\$" || "\${pid}" == "\${sid}" || "\${args}" == timeout\ -k* ]] && continue
      case "\${args}" in *fake.py*|*demo-run.sh*|*switchover.sh*|*cp-ctl.sh*|*freeze-kill.sh*|*netchaos.sh*) ;; *) continue ;; esac
      until_ns="\$(cat "\${FAKE_STATE}/hold.\${pid}" 2>/dev/null || echo 0)"
      (( until_ns > \$(cat "\${FAKE_STATE}/clock") )) || busy=1
    done < <(ps -s "\${sid}" -o pid=,stat=,args=)
    (( busy )) || return 0
    "${REAL_SLEEP}" 0.01
  done
}
sync
exec 9>"\${FAKE_STATE}/clock.lock"; flock 9
c="\$(cat "\${FAKE_STATE}/clock")"; echo \$(( c + ns )) > "\${FAKE_STATE}/clock.tmp"; mv "\${FAKE_STATE}/clock.tmp" "\${FAKE_STATE}/clock"
exec 9>&-
# The recommend arm's user: FAKE_DECISION written to FAKE_DECISION_FILE
# FAKE_DECIDE_AFTER_S after the first step that finds a pending recommendation.
if [[ -n "\${FAKE_DECISION:-}" && ! -e "\${FAKE_DECISION_FILE}" ]] && grep -q '"state":"pending"' "\${FAKE_STATE}/out"; then
  [[ -e "\${FAKE_STATE}/pending-at" ]] || echo "\${c}" > "\${FAKE_STATE}/pending-at"
  (( c + ns < \$(cat "\${FAKE_STATE}/pending-at") + FAKE_DECIDE_AFTER_S * 1000000000 )) || echo "\${FAKE_DECISION}" > "\${FAKE_DECISION_FILE}"
fi
sync
# FAKE_HOLD_OUT: the first step that finds this text on stdout blocks for real.
if [[ -n "\${FAKE_HOLD_OUT:-}" && ! -e "\${FAKE_STATE}/held" ]] && grep -qF -- "\${FAKE_HOLD_OUT}" "\${FAKE_STATE}/out"; then
  : > "\${FAKE_STATE}/held"; exec "${REAL_SLEEP}" 300
fi
EOF
chmod +x "${TMP}/bin/"*
T0=1796268000000000000   # 2026-12-03T00:40:00Z
EKS_VALUES="${R}/infra/charts/control-plane/values-eks.yaml"
KIND_VALUES="${R}/infra/charts/control-plane/values-local.yaml"

# start NAME env... -- args...: demo-run.sh in its own session and process
# group, with a fresh virtual cluster; PID in DPID, state in S, folder in D.
# CLOSE_AFTER_FIRST=1: stdout is a FIFO whose reader leaves after one line
# (the API dying). FRESH_STATE=1: no sibling demo-run.state to seed from. The
# quiet window mixes the real monotonic clock (scenario.py state-set) into a
# seeded state, so the golden cases (F6) start without one.
start() {
  local name="$1" envs=(); shift
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done; shift
  S="${TMP}/s-${name}"; D="${R}/docs/evidence/demo/${name}"
  mkdir -p "${S}" "${D}"; echo "${T0}" > "${S}/clock"; : > "${S}/calls.log"
  [[ "${FRESH_STATE:-}" != 1 ]] || rm -f "${R}"/docs/evidence/demo/*/demo-run.state
  touch "${S}/marker"; "${REAL_SLEEP}" 0.01
  cd "${TMP}" || return 1
  local o="${S}/out"
  if [[ "${CLOSE_AFTER_FIRST:-}" == 1 ]]; then mkfifo "${S}/fifo"; head -n 1 < "${S}/fifo" > "${S}/out" & o="${S}/fifo"; fi
  setsid env -i PATH="${TMP}/bin:${PATH}" HOME="${TMP}/home" TMPDIR="${TMP}/tmp" FAKE_STATE="${S}" \
    FAKE_SCEN_LIB="${R}/infra/scripts/experiment/lib" FAKE_VALUES="${KIND_VALUES}" "${envs[@]}" \
    bash "${R}/infra/scripts/experiment/demo-run.sh" "$@" > "${o}" 2> "${S}/err" &
  DPID=$!
}
finish() { wait "${DPID}"; RC=$?; check_stdout; }
run() { local name="$1"; shift; start "${name}" "$@"; finish; }
# kill_at_hold: wait for the fake to hold, note the calls so far, TERM the group.
kill_at_hold() {
  local i
  for i in $(seq 600); do [[ -e "${S}/held" ]] && break; "${REAL_SLEEP}" 0.1; done
  [[ -e "${S}/held" ]] || { echo "    (no hold reached)"; kill -KILL -- "-${DPID}" 2>/dev/null; return 1; }
  "${REAL_SLEEP}" 0.3
  HELD_AT="$(wc -l < "${S}/calls.log")"
  kill -TERM -- "-${DPID}"
}
ALL_OUT_OK=true
check_stdout() {
  if python3 -I "${CHECK}" "${S}/out" > "${S}/check" 2>&1; then
    EVENTS="$(sed -n 's/^EVENTS=//p' "${S}/check")"; REPORT="$(sed -n 's/^REPORT=//p' "${S}/check")"; ERRORS="$(sed -n 's/^ERRORS=//p' "${S}/check")"; REC="$(sed -n 's/^REC=//p' "${S}/check")"
  else
    ALL_OUT_OK=false; EVENTS=""; REPORT=""; ERRORS=""; REC=""; echo "    stdout of ${S##*/}: $(cat "${S}/check")"
  fi
}
at() { sed -n "s/^AT_$1=//p" "${S}/check"; }
ns_of() { python3 -I -c 'import sys; from datetime import datetime; print(round(datetime.fromisoformat(sys.argv[1]).timestamp() * 1000))' "$1"; } # ms
# order FILE pattern...: each fixed string found, in order, on later lines
order() {
  local f="$1" line=0 n; shift
  for p in "$@"; do
    n="$(tail -n +$(( line + 1 )) "${f}" | grep -n -m1 -F -- "${p}" | cut -d: -f1)"
    [[ -n "${n}" ]] || { echo "missing after line ${line}: ${p}"; return 1; }
    line=$(( line + n ))
  done
}
ev_order() { # tokens...: a subsequence of EVENTS
  local rest=" ${EVENTS} " t
  for t in "$@"; do
    [[ "${rest}" == *" ${t} "* ]] || { echo "missing in order: ${t}"; return 1; }
    rest=" ${rest#*" ${t} "}"
  done
}
written_outside() { # files written in the scratch repo outside this run's folder
  find "${R}" -type f -newer "${S}/marker" ! -path "${D}/*" | sed "s#^${R}/##"
}
show() { echo "    rc ${RC}; events: ${EVENTS}"; echo "    errors: ${ERRORS}"; tail -n 15 "${S}/err" | sed 's/^/    err: /'; }
calls_after() { tail -n +$(( ${1:-0} + 1 )) "${S}/calls.log"; }
inj() { echo "FAKE_INJECT_FILE=${R}/docs/evidence/demo/$1/inject"; }

# ---------------------------------------------------------------- A1. kind, slow-then-crash, proactive
FRESH_STATE=1 run a1 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_LEADER0=patroni-1 FAKE_PROMO_S=17.810 FAKE_ACT_S=14.290 "$(inj a1)" FAKE_INJECT_AFTER_S=3 \
  -- --arm proactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/a1"
if [[ "${RC}" -eq 0 && -z "${ERRORS}" ]]; then ok "A1 kind slow-then-crash proactive: exit 0, no error line"; else bad "A1 exit ${RC}"; show; fi
why="$(ev_order phase:preparing phase:warming_up run_id milestone:load_started phase:fault_armed milestone:fault_ready \
  phase:observing milestone:fault_pressed injection milestone:promotion phase:reporting milestone:window_closed milestone:load_stopped \
  milestone:primary_frozen milestone:act milestone:promotion milestone:first_failed_write milestone:first_ack_after_promotion report phase:resetting)" \
  && ok "A1 phases and milestones in order ($(wc -w <<< "${EVENTS}") lines)" || { bad "A1 order: ${why}"; show; }
[[ "$(grep -o 'phase:[a-z_]*' <<< "${EVENTS}" | tr '\n' ' ')" == "phase:preparing phase:warming_up phase:fault_armed phase:observing phase:reporting phase:resetting " ]] \
  && ok "A1 each phase once, in plan order" || bad "A1 phases: ${EVENTS}"
why="$(order "${S}/calls.log" "netchaos.sh check" "freeze-kill.sh --check patroni-0" "netchaos.sh qdisc patroni-2" "cp-ctl.sh status" "proxy/cluster" \
  "switchover.sh --candidate patroni-0" "netchaos.sh check" "proxy/config" "patronictl history -f json" "db-reset.sh" "pre-run-gate.sh" \
  "cp-ctl.sh config act 0.25" "loadgen start --mode demo --seconds 420 --rate 50 --seed 20261105 --scenario steady" "cp-ctl.sh arm r-" \
  "freeze-kill.sh --watch-freeze patroni-0 --delay 45 --kill-delay 30 --timeout 60 --label d" "netchaos.sh apply 5 180" "freeze-kill.sh --result d" \
  "loadgen stop" "netchaos.sh delete demo-delay-5ms-" "netchaos.sh check" "cp-ctl.sh disarm" "cp-ctl.sh config log 1.0" "freeze-kill.sh --result d" \
  "cp-ctl.sh fetch r-" "patronictl history -f json" "loadgen status" "loadgen summary --run r-" "switchover.sh --candidate patroni-0")" \
  && ok "A1 the leaf calls in order, with the evaluation's numbers (Fe 5 ms 180 s, freeze 45 s, kill ttl+10 = 30 s, rate 50, seed 20261105); summary once the run is idle" \
  || { bad "A1 calls: ${why}"; }
i="$(ns_of "$(at injection)")"; w="$(ns_of "$(at window_closed)")"; r="$(ns_of "$(at fault_ready)")"; p="$(ns_of "$(at fault_pressed)")"
[[ $(( w - i )) -eq 83041 ]] && ok "A1 window_closed = injection + 83.041 s" || bad "A1 window: $(( w - i )) ms"
[[ $(( p - r )) -ge 3000 && $(( p - r )) -le 3300 ]] && ok "A1 fault_pressed $(( p - r )) ms after fault_ready (the inject file at 3 s)" || bad "A1 press: $(( p - r )) ms"
[[ $(( $(ns_of "$(at act)") - i )) -eq 14290 && $(( $(ns_of "$(at promotion)") - i )) -eq 17810 && $(( $(ns_of "$(at primary_frozen)") - i )) -eq 45000 ]] \
  && ok "A1 act +14.290, promotion (history) +17.810, primary_frozen +45.000 from injection" \
  || bad "A1 milestone times: act $(at act) promotion $(at promotion) frozen $(at primary_frozen) inj $(at injection)"
jq -e '.outcome == "failover" and .theta == 0.25 and .promoted_member == "patroni-1" and .window_s == 83.041 and .failed_transfers == 124
       and .mttr_estimate_s == 3.085 and .arm == "proactive" and .scenario == "slow-then-crash"' <<< "${REPORT}" >/dev/null \
  && ok "A1 report: failover, theta 0.25, promoted patroni-1, 124 failed, mttr 3.085" || bad "A1 report ${REPORT}"
sum="$(grep 'loadgen summary' "${S}/calls.log")"
[[ "${sum}" == *"--from $("${REAL_DATE}" -u -d "$(at injection)" +%Y-%m-%dT%H:%M:%S.%3N)000Z --promotion "* && "${sum}" != *"--promotion none"* ]] \
  && ok "A1 loadgen summary --from the injection, --promotion the history row" || bad "A1 summary call: ${sum}"
issuer="$(grep -n 'freeze-kill.sh --watch-freeze' "${S}/calls.log" | cut -d: -f1)"; apply="$(grep -n 'netchaos.sh apply' "${S}/calls.log" | cut -d: -f1)"
[[ -n "${issuer}" && -n "${apply}" && "${issuer}" -lt "${apply}" && -e "${D}/inject" ]] && ! grep -q -- '--watch-freeze' <(head -n "$(grep -n 'cp-ctl.sh arm' "${S}/calls.log" | cut -d: -f1)" "${S}/calls.log") \
  && ok "A1 the issuer starts in observing, after the inject file and the arm, just before the apply" || bad "A1 issuer placement"
out="$(written_outside)"; ls "${D}"/demo-delay-5ms-*.yaml >/dev/null 2>&1 && [[ -z "${out}" ]] && grep -qx "run_id=$(jq -r .run_id <<< "${REPORT}")" "${D}/demo-run.state" \
  && ok "A1 writes only in its folder (netchaos manifest under demo/a1, run_id in demo-run.state)" || bad "A1 files outside: ${out}"
grep -q 'thaw\|--blip\|--kill-frozen' "${S}/calls.log" && bad "A1 a thaw-capable call" || ok "A1 no --blip, --kill-frozen or thaw call"

# ---------------------------------------------------------------- A2. incluster (eks), slow-recovers, reactive
FRESH_STATE=1 run a2 FYP_TARGET=incluster KUBERNETES_SERVICE_HOST=10.100.0.1 FYP_CLUSTER=eks FAKE_VALUES="${EKS_VALUES}" FAKE_LEADER0=patroni-1 \
  FAKE_ZONES=patroni-0=us-east-1a,patroni-1=us-east-1b,patroni-2=us-east-1c "$(inj a2)" FAKE_INJECT_AFTER_S=5 \
  -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/a2"
if [[ "${RC}" -eq 0 && -z "${ERRORS}" ]]; then ok "A2 incluster (FYP_CLUSTER=eks) slow-recovers reactive: exit 0"; else bad "A2 exit ${RC}"; show; fi
why="$(ev_order phase:preparing phase:warming_up run_id milestone:load_started phase:fault_armed milestone:fault_ready phase:observing \
  milestone:fault_pressed injection phase:reporting milestone:window_closed milestone:load_stopped report phase:resetting)" \
  && ok "A2 phases and milestones in order" || { bad "A2 order: ${why}"; show; }
for k in primary_frozen act promotion first_failed_write first_ack_after_promotion; do
  [[ " ${EVENTS} " != *" milestone:${k} "* ]] || bad "A2 unexpected milestone ${k}"
done
ok "A2 no frozen, act, promotion or failure milestone"
jq -e '.outcome == "no_failover" and .theta == null and .promoted_member == null and .failed_transfers == 0 and .first_failed_at == null
       and .first_ack_after_promotion_at == null and .mttr_estimate_s == null' <<< "${REPORT}" >/dev/null \
  && ok "A2 report: no_failover, theta null, nothing promoted, 0 failed" || bad "A2 report ${REPORT}"
why="$(order "${S}/calls.log" "get node node-0" "get node node-1" "get node node-2" "cp-ctl.sh config log 1.0" \
  "freeze-kill.sh --watch patroni-1 --timeout 60 --label d" "netchaos.sh apply 5 120" "--promotion none")" \
  && ! grep -q 'switchover.sh\|--watch-freeze\|proxy/config' "${S}/calls.log" \
  && ok "A2 designated patroni-1 from the us-east-1b zone (no switchover), --watch, apply 5 120, --promotion none" || bad "A2 calls: ${why}"
grep -q 'params_id' "${D}/gate-a-cp-status.json" && grep -q '"params_id": "eks-cal-1"' "${D}/gate-a-cp-status.json" \
  && ok "A2 FYP_CLUSTER=eks: the gate takes values-eks.yaml (eks-cal-1)" || bad "A2 params"

# ---------------------------------------------------------------- A3. eks, slow-recovers, proactive, --designated
FRESH_STATE=1 run a3 FYP_TARGET=eks KUBECONFIG="${TMP}/kc" FAKE_SERVER=https://ABC123.gr7.us-east-1.eks.amazonaws.com FAKE_VALUES="${EKS_VALUES}" \
  FAKE_ZONES=patroni-0=us-east-1a,patroni-1=us-east-1c,patroni-2=us-east-1b FAKE_LEADER0=patroni-2 FAKE_PROMO_S=24.797 FAKE_ACT_S=21.344 \
  "$(inj a3)" FAKE_INJECT_AFTER_S=2 -- --arm proactive --scenario slow-recovers --designated patroni-0 --dir "${R}/docs/evidence/demo/a3"
if [[ "${RC}" -eq 0 && -z "${ERRORS}" ]]; then ok "A3 eks slow-recovers proactive: exit 0"; else bad "A3 exit ${RC}"; show; fi
jq -e '.outcome == "false_failover" and .theta == 0.25 and .promoted_member == "patroni-1" and .failed_transfers == 124' <<< "${REPORT}" >/dev/null \
  && ok "A3 report: false_failover (D300 for slow-recovers), promoted patroni-1" || bad "A3 report ${REPORT}"
! grep -q 'get node' "${S}/calls.log" && order "${S}/calls.log" "switchover.sh --candidate patroni-0" "cp-ctl.sh config act 0.25" >/dev/null \
  && ok "A3 --designated patroni-0 overrides the zone (no node read; switchback from patroni-2)" || bad "A3 designated"
i="$(ns_of "$(at injection)")"
[[ $(( $(ns_of "$(at act)") - i )) -eq 21344 ]] && ok "A3 act +21.344 from injection" || bad "A3 act $(at act)"

# ---------------------------------------------------------------- A4. the API stops reading after one line
CLOSE_AFTER_FIRST=1 run a4 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_PROMO_S=66.579 "$(inj a4)" \
  -- --arm reactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/a4"
[[ "${RC}" -eq 0 && "$(wc -l < "${S}/out")" -eq 1 ]] && jq -e '.outcome == "failover" and .theta == null' "${D}/report.json" >/dev/null \
  && order "${S}/calls.log" "netchaos.sh apply 5 180" "loadgen stop" "netchaos.sh delete" "cp-ctl.sh config log 1.0" "switchover.sh --candidate patroni-0" >/dev/null \
  && ok "A4 stdout closed after one line (the API died): the run, its cleanup and its reset go on; exit 0, report.json written" \
  || { bad "A4 rc ${RC}"; show; }

# ---------------------------------------------------------------- B. the fault timeout
FRESH_STATE=1 run b1 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" -- --arm reactive --scenario slow-recovers --fault-timeout-s 30 --dir "${R}/docs/evidence/demo/b1"
r="$(ns_of "$(at fault_ready)")"
last_phase="$(grep '"phase"' "${S}/out" | tail -n 1)"
[[ "${RC}" -eq 3 && "${last_phase}" == *'"resetting"'* && "${last_phase}" == *"Inject fault not pressed within 30 s"* ]] \
  && ok "B fault timeout: exit 3, resetting, 'Inject fault not pressed within 30 s'" || { bad "B timeout rc ${RC}"; show; }
calls_after "$(grep -n 'cp-ctl.sh arm' "${S}/calls.log" | cut -d: -f1)" > "${S}/after.log"
why="$(order "${S}/after.log" "loadgen stop" "cp-ctl.sh disarm" "cp-ctl.sh config log 1.0")" \
  && ! grep -q 'freeze-kill.sh --watch\|netchaos.sh apply\|netchaos.sh delete' "${S}/calls.log" \
  && ok "B fault timeout: stop, disarm, log 1.0; no issuer, no apply" || bad "B calls: ${why}"
n="$(cat "${S}/inject-polls" 2>/dev/null || echo 0)"
[[ ! -e "${S}/inject-polls" ]] && ok "B (the inject file is created only by the API: the script never creates it)" || bad "B inject polls ${n}"
[[ ! -e "${D}/inject" ]] || bad "B an inject file appeared"

# ---------------------------------------------------------------- C. SIGTERM
trap_case() { # name where expect-patterns...
  local name="$1"; shift
  kill_at_hold || { bad "C ${name}: never reached the hold"; return; }
  finish
  local after="${S}/after.log"; calls_after "${HELD_AT}" > "${after}"
  [[ "${RC}" -eq 3 ]] && grep -q '"resetting".*aborted: SIGTERM' "${S}/out" && ok "C ${name}: exit 3, resetting 'aborted: SIGTERM in phase ...'" || { bad "C ${name}: rc ${RC}"; show; }
  if [[ $# -gt 0 ]]; then
    why="$(order "${after}" "$@")" && ok "C ${name}: trap steps in order: $*" || { bad "C ${name}: ${why}"; sed 's/^/    /' "${after}"; }
  fi
  grep -q 'thaw\|--blip\|--kill-frozen' "${S}/calls.log" && bad "C ${name}: a thaw-capable call" || true
}
start c1 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_BLOCK=pre-run-gate -- --arm proactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/c1"
trap_case "preparing" "patronictl history -f json"
grep -q 'loadgen\|cp-ctl.sh config\|cp-ctl.sh arm\|netchaos.sh apply\|freeze-kill.sh --watch' <(calls_after "${HELD_AT}") \
  && bad "C preparing: a load, config, arm, apply or issuer call after the signal" || ok "C preparing: nothing to undo (no load, arm, config, fault or issuer); then the quiet reset"
grep -q '"phase":"warming_up"' "${S}/out" && bad "C preparing: went on to warming_up" || true

start c2 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_HOLD_SLEEP=0.2 -- --arm proactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/c2"
trap_case "fault_armed" "loadgen stop" "cp-ctl.sh disarm" "cp-ctl.sh config log 1.0"
grep -q 'freeze-kill.sh --watch\|freeze-kill.sh --result\|netchaos.sh' <(calls_after "${HELD_AT}") \
  && bad "C fault_armed: an issuer or NetworkChaos call (none exists before the press)" || ok "C fault_armed: no issuer exists, no NetworkChaos call"

for c in "before:10" "after:60"; do
  FRESH_STATE=1 start "c-${c%%:*}" FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_PROMO_S=66.579 FAKE_BLOCK_CLUSTER_S="${c##*:}" "$(inj "c-${c%%:*}")" \
    FAKE_FOREIGN_NC=chaos-testing/other-x,data/demo-delay-5ms-old -- --arm reactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/c-${c%%:*}"
  trap_case "observing ${c%%:*} the freeze (injection + ${c##*:} s)" "loadgen stop" "netchaos.sh delete demo-delay-5ms-2" "netchaos.sh check" \
    "netchaos.sh delete demo-delay-5ms-old" "netchaos.sh check" "cp-ctl.sh disarm" "cp-ctl.sh config log 1.0" "freeze-kill.sh --result d" "switchover.sh --candidate patroni-0"
  i="$(ns_of "$(at injection)")"
  [[ $(( $(ns_of "$(at primary_frozen)") - i )) -eq 45000 ]] && grep -q '^kill_wall_ns_before=' "${D}/issuer.txt" && grep -q '^exit_code=0' "${D}/issuer.txt" \
    && ok "C observing ${c%%:*} the freeze: the trap waited for the freeze (+45 s) and the kill; never thawed" || bad "C ${c%%:*}: frozen $(at primary_frozen), issuer $(tr '\n' ' ' < "${D}/issuer.txt" 2>/dev/null)"
  grep -q 'delete other-x' "${S}/calls.log" && bad "C ${c%%:*}: touched chaos-testing/other-x" \
    || { grep -q 'NetworkChaos chaos-testing/other-x is not a demo fault: left alone' <<< "${ERRORS}" && ok "C ${c%%:*}: other-x reported and left alone; data/demo-delay-5ms-old deleted"; } || bad "C ${c%%:*}: errors ${ERRORS}"
  order "${S}/calls.log" "freeze-kill.sh --result" "-n data get pod patroni-0 -o jsonpath={.status.conditions" >/dev/null \
    && ok "C ${c%%:*}: the reset waits for the killed member before the switchback" || bad "C ${c%%:*}: no rejoin wait"
done

# ---------------------------------------------------------------- D. failures
run d1 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_FAIL=fk-check -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/d1"
[[ "${RC}" -eq 2 && "${ERRORS}" == *"gate failed: 1.1 a frozen cgroup"*"patroni-1"* ]] && ! grep -q 'loadgen\|cp-ctl.sh config' "${S}/calls.log" \
  && ok "D failed gate (frozen cgroup on patroni-1): exit 2, no load, no config" || { bad "D1 rc ${RC}"; show; }
run d2 FYP_TARGET=incluster KUBERNETES_SERVICE_HOST=10.96.0.1 FYP_CLUSTER=kind FAKE_VALUES="${EKS_VALUES}" -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/d2"
[[ "${RC}" -eq 2 && "${ERRORS}" == *"params_id eks-cal-1 (want kind-placeholder-3)"* ]] \
  && ok "D FYP_CLUSTER=kind expects values-local.yaml's set: a control plane on eks-cal-1 fails the gate (exit 2)" || { bad "D2 rc ${RC}"; show; }
run d3 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_FAIL=pre-run-gate -- --arm proactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/d3"
[[ "${RC}" -eq 2 && "${ERRORS}" == *"1.5 pre-run-gate.sh failed"* ]] && ! grep -q 'cp-ctl.sh config' "${S}/calls.log" \
  && ok "D pre-run-gate.sh fails: exit 2" || { bad "D3 rc ${RC}"; show; }
run d4 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_FAIL=loadgen-start -- --arm proactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/d4"
[[ "${RC}" -eq 1 && "${ERRORS}" == *"loadgen start failed"* && " ${EVENTS} " != *" run_id "* ]] \
  && order "${S}/calls.log" "loadgen start" "loadgen stop" "loadgen status" "cp-ctl.sh config log 1.0" >/dev/null && ! grep -q 'cp-ctl.sh arm\|netchaos.sh apply' "${S}/calls.log" \
  && ok "D loadgen start fails: exit 1, no run_id; stop tried, idle; config back to log 1.0" || { bad "D4 rc ${RC}"; show; }
run d5 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_FAIL=issuer "$(inj d5)" -- --arm reactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/d5"
[[ "${RC}" -eq 1 && "${ERRORS}" == *"the watch-freeze issuer did not start"* ]] && ! grep -q 'netchaos.sh apply' "${S}/calls.log" \
  && ok "D the issuer does not start: exit 1, nothing applied" || { bad "D5 rc ${RC}"; show; }
run d6 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_FAIL=apply "$(inj d6)" -- --arm reactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/d6"
[[ "${RC}" -eq 1 && "${ERRORS}" == *"netchaos.sh apply exit 1"* && " ${EVENTS} " != *"primary_frozen"* ]] && grep -q '^exit_code=8' "${D}/issuer.txt" \
  && ok "D the apply fails: exit 1; the trap waits for the issuer's own end (exit_code 8, nothing frozen)" || { bad "D6 rc ${RC}"; show; }
run d7 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_STALE=1 -- --arm proactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/d7"
[[ "${RC}" -eq 1 && "${ERRORS}" == *"only 0 non-stale evaluations 90 s after the load start"* && " ${EVENTS} " != *"fault_ready"* ]] \
  && ok "D only skip_stale evaluations: no fault_ready; exit 1 after 90 s" || { bad "D7 rc ${RC}"; show; }

# ---------------------------------------------------------------- E. refusals
refuse() { # name want-error env... -- args...
  local name="$1" want="$2"; shift 2
  run "e-${name// /-}" "$@"
  [[ "${RC}" -eq 1 && "${ERRORS}" == *"${want}"* && "$(wc -l < "${S}/out")" -eq 1 && ! -s "${S}/calls.log" ]] \
    && ok "E ${name}: exit 1, one error line, nothing called" || { bad "E ${name}: rc ${RC}, errors '${ERRORS}', calls $(wc -l < "${S}/calls.log")"; }
}
mkdir -p "${TMP}/elsewhere" "${R}/docs/evidence/demo/n/deeper" "${R}/docs/evidence/matrix" "${R}/docs/evidence/demo/x"
refuse "dir outside"  "--dir must be a folder directly under" FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario slow-recovers --dir "${TMP}/elsewhere"
refuse "dir nested"   "--dir must be a folder directly under" FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/n/deeper"
refuse "dir via .."   "--dir must be a folder directly under" FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/../matrix"
refuse "dir missing"  "is not an existing folder"             FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/none"
refuse "arm both"     "--arm must be reactive or proactive"   FYP_TARGET=kind KUBECONFIG=x -- --arm both --scenario slow-recovers --dir "${R}/docs/evidence/demo/x"
refuse "scenario crash" "--scenario must be"                  FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario crash --dir "${R}/docs/evidence/demo/x"
refuse "timeout 500"  "--fault-timeout-s must be"             FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario slow-recovers --fault-timeout-s 500 --dir "${R}/docs/evidence/demo/x"
refuse "designated 7" "--designated must be one of"           FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario slow-recovers --designated patroni-7 --dir "${R}/docs/evidence/demo/x"
refuse "extra arg"    "unknown argument"                      FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/x" now
refuse "target unset" "FYP_TARGET must be incluster, eks or kind" -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/x"
refuse "incluster without KUBERNETES_SERVICE_HOST" "FYP_TARGET=incluster refused" FYP_TARGET=incluster FYP_CLUSTER=eks -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/x"
refuse "incluster without FYP_CLUSTER" "needs FYP_CLUSTER=kind or eks" FYP_TARGET=incluster KUBERNETES_SERVICE_HOST=10.0.0.1 -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/x"
refuse "incluster FYP_CLUSTER=prod" "needs FYP_CLUSTER=kind or eks" FYP_TARGET=incluster KUBERNETES_SERVICE_HOST=10.0.0.1 FYP_CLUSTER=prod -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/x"
refuse "eks without KUBECONFIG" "run this through eks-run.sh" FYP_TARGET=eks -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/x"
grep -q 'KUBERNETES_SERVICE_HOST is not set' "${TMP}/s-e-incluster-without-KUBERNETES_SERVICE_HOST/err" \
  && ok "E incluster: lib/target.sh's fyp_incluster_check gave the reason" || bad "E target.sh reason"
: > "${R}/docs/evidence/demo/x/inject"
refuse "stale inject" "inject exists before the run"          FYP_TARGET=kind KUBECONFIG=x -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/x"

# ---------------------------------------------------------------- H. follow-up (review of demo-a4.md)
# F1: summary without an MTTR (A2's report 3 item 3). A run-end cancellation
# as first_failed_at with no failed transfer, promotion none.
run h1 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_SUMMARY=cancel "$(inj h1)" -- --arm reactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/h1"
[[ "${RC}" -eq 0 && -z "${ERRORS}" && " ${EVENTS} " != *"first_failed_write"* && " ${EVENTS} " != *"first_ack_after_promotion"* ]] \
  && jq -e '.failed_transfers == 0 and .first_failed_at == null and .first_ack_after_promotion_at == null and .mttr_estimate_s == null
            and .outcome == "no_failover"' <<< "${REPORT}" >/dev/null && jq -e '.first_failed_at != null' "${D}/summary.json" >/dev/null \
  && grep -q 'summary: no MTTR (mttr_estimate_s null, failed_transfers 0).*first_failed_at .* left out' "${S}/err" \
  && ok "H F1 summary with 0 failed and a run-end first_failed_at: no failure milestones, report first_failed_at null, mttr null; one stderr line, no error line" \
  || { bad "H F1 cancel: rc ${RC}, report ${REPORT}"; show; }
# A negative MTTR: a promotion, a failure after the first ack after it.
run h2 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_PROMO_S=66.579 FAKE_SUMMARY=negative "$(inj h2)" -- --arm reactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/h2"
p="$(ns_of "$(at promotion)")"
[[ "${RC}" -eq 0 && -z "${ERRORS}" && " ${EVENTS} " == *" milestone:promotion "* && " ${EVENTS} " != *"first_failed_write"* && " ${EVENTS} " != *"first_ack_after_promotion"* ]] \
  && jq -e '.failed_transfers == 3 and .mttr_estimate_s == null and .outcome == "failover" and .first_failed_at != null and .first_ack_after_promotion_at != null' <<< "${REPORT}" >/dev/null \
  && [[ $(( $(ns_of "$(jq -r .first_failed_at <<< "${REPORT}")") - p )) -eq 5000 && $(( $(ns_of "$(jq -r .first_ack_after_promotion_at <<< "${REPORT}")") - p )) -eq 1710 ]] \
  && grep -q 'summary: no MTTR (mttr_estimate_s -3.29, failed_transfers 3)' "${S}/err" \
  && ok "H F1 negative MTTR: no failure milestones; report mttr null, first_failed_at (promotion + 5.000) and first_ack_after_promotion_at (+ 1.710) as summary gives them" \
  || { bad "H F1 negative: rc ${RC}, report ${REPORT}"; show; }
# F4: the inject file appears between the poll's check and the deadline check.
run h3 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" "$(inj h3)" FAKE_INJECT_ON_DATE_AFTER_S=30 -- --arm reactive --scenario slow-recovers --fault-timeout-s 30 --dir "${R}/docs/evidence/demo/h3"
[[ "${RC}" -eq 0 && $(( $(ns_of "$(at fault_pressed)") - $(ns_of "$(at fault_ready)") )) -eq 30000 ]] && grep -q 'inject found at the deadline: pressed' "${S}/err" \
  && ok "H F4 inject created at fault_ready + 30.000 s, after the last poll's check: taken as pressed at the deadline, exit 0" \
  || { bad "H F4: rc ${RC}, ready $(at fault_ready) pressed $(at fault_pressed)"; show; }
# F5: I1's configuration, in the pod on kind.
FRESH_STATE=1 run h4 FYP_TARGET=incluster KUBERNETES_SERVICE_HOST=10.96.0.1 FYP_CLUSTER=kind FAKE_PROMO_S=24.797 FAKE_ACT_S=21.344 "$(inj h4)" \
  -- --arm proactive --scenario slow-recovers --dir "${R}/docs/evidence/demo/h4"
[[ "${RC}" -eq 0 && -z "${ERRORS}" ]] && grep -q '"params_id": "kind-placeholder-3"' "${D}/gate-a-cp-status.json" && ! grep -q 'get node\|config view' "${S}/calls.log" \
  && jq -e '.outcome == "false_failover" and .theta == 0.25 and .promoted_member == "patroni-1"' <<< "${REPORT}" >/dev/null \
  && ev_order phase:preparing phase:warming_up run_id phase:fault_armed milestone:fault_ready phase:observing milestone:fault_pressed injection \
       phase:reporting milestone:act milestone:promotion report phase:resetting >/dev/null \
  && ok "H F5 incluster, FYP_CLUSTER=kind, slow-recovers proactive: gate on kind-placeholder-3, designated patroni-0, false_failover, exit 0" \
  || { bad "H F5: rc ${RC}"; show; }
# F2: SIGTERM before preparing (held in kubectl config view).
start h5 FYP_TARGET=kind KUBECONFIG="${TMP}/kc" FAKE_BLOCK=config-view -- --arm proactive --scenario slow-then-crash --dir "${R}/docs/evidence/demo/h5"
if kill_at_hold; then
  finish
  [[ "${RC}" -eq 3 && "$(wc -l < "${S}/out")" -eq 1 ]] && grep -q '"phase":"resetting".*aborted: SIGTERM before preparing: nothing started' "${S}/out" \
    && [[ "$(grep -vc 'config view' "${S}/calls.log")" -eq 0 ]] \
    && ok "H F2 SIGTERM before preparing (in the target check): the early trap; one resetting line, exit 3, nothing called" \
    || { bad "H F2: rc ${RC}"; show; }
else bad "H F2: never reached the hold"; fi

# ---------------------------------------------------------------- R. the recommend arm
rec() { # NAME scenario env...: a run with --arm recommend
  local name="$1" sc="$2"; shift 2
  FRESH_STATE=1 start "${name}" FYP_TARGET=incluster KUBERNETES_SERVICE_HOST=10.96.0.1 FYP_CLUSTER=kind FAKE_SYNC=1 "$(inj "${name}")" FAKE_CROSS_S=14.588 \
    FAKE_DECISION_FILE="${R}/docs/evidence/demo/${name}/decision" "$@" -- --arm recommend --scenario "${sc}" --dir "${R}/docs/evidence/demo/${name}"
}
recs() { grep -o 'rec:[a-z_:]*' <<< "${EVENTS}" | tr '\n' ' '; }
since() { echo $(( $(ns_of "$1") - $(ns_of "$(at injection)") )); } # ms from the injection
sw_calls() { grep -c 'switchover.sh *$' "${S}/calls.log"; }
rj() { jq -r ".$1" <<< "${REC}"; }
want() { # label rc recs-in-order outcome: the parts every case has
  if [[ "${RC}" -eq "$2" && "$(recs)" == "$3 " && "$(jq -r '.outcome // "-"' <<< "${REPORT:-null}")" == "$4" ]]; then ok "R $1: exit $2, $3, outcome $4"
  else bad "R $1: rc ${RC}, recs $(recs), report ${REPORT}"; show; fi
}
quiet_errors() { [[ -z "${ERRORS}" ]] && ok "R $1: no error line" || bad "R $1: errors ${ERRORS}"; }

for c in slow-then-crash:stc:failover:patroni-1 slow-recovers:sr:false_failover:patroni-1; do
  IFS=: read -r sc n out pm <<< "${c}"
  rec "r-approve-${n}" "${sc}" FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=5; finish
  want "${sc} approve" 0 "rec:pending rec:approved rec:approved:ok" "${out}"; quiet_errors "${sc} approve"
  o="$(since "$(rj offered_at)")"; d="$(since "$(rj decided_at)")"; a="$(since "$(at act)")"; p="$(since "$(at promotion)")"
  [[ "$(since "$(rj raised_at)")" -eq 14588 && "$(since "$(at recommended)")" -eq 14588 && "${o}" -ge 14588 && "${o}" -le 16000 \
     && "${d}" -ge $(( o + 5000 )) && "${d}" -le $(( o + 5500 )) && "${a}" -ge "${d}" && "${a}" -le $(( d + 400 )) && "${p}" -eq $(( a + 2500 )) ]] \
    && ok "R ${sc} approve: raised +14.588, offered +${o} ms, decided +${d}, act +${a} (the switchover's issue time), promotion act + 2.500 (history)" \
    || bad "R ${sc} approve times: o ${o} d ${d} a ${a} p ${p} rec ${REC}"
  [[ "$(sw_calls)" -eq 1 ]] && grep -q 'switchover ok: switchover.sh exit 0' "${S}/err" \
    && why="$(order "${S}/calls.log" "cp-ctl.sh config log 0.25" "cp-ctl.sh arm r-" "netchaos.sh apply" "cp-ctl.sh status" "switchover.sh" "loadgen stop" \
         "cp-ctl.sh disarm" "cp-ctl.sh config log 1.0" "cp-ctl.sh fetch r-" "loadgen summary" "switchover.sh --candidate patroni-0")" \
    && ok "R ${sc} approve: log 0.25; one switchover without a candidate; log 1.0 after; the reset switches back" || bad "R ${sc} approve calls: ${why}"
  jq -e --arg pm "${pm}" '.arm == "recommend" and .theta == 0.25 and .promoted_member == $pm and .recommendation.switchover == "ok"' <<< "${REPORT}" >/dev/null \
    && ok "R ${sc} approve report: arm recommend, theta 0.25, promoted ${pm}, recommendation.switchover ok" || bad "R ${sc} approve report ${REPORT}"

  # Not approved on slow-then-crash: Patroni fails over by itself.
  own=(); out=no_failover; [[ "${n}" == stc ]] && { own=(FAKE_PROMO_S=66.579); out=failover; }
  rec "r-decline-${n}" "${sc}" FAKE_DECISION=decline FAKE_DECIDE_AFTER_S=3 "${own[@]}"; finish
  want "${sc} decline" 0 "rec:pending rec:declined" "${out}"; quiet_errors "${sc} decline"
  [[ "$(sw_calls)" -eq 0 && " ${EVENTS} " != *" milestone:act "* && "$(rj decided_at)" != null && "$(rj switchover)" == null ]] \
    && ok "R ${sc} decline: no switchover, no act" || bad "R ${sc} decline: ${REC}"
  # Expiry, with crossings before the injection as well: they raise nothing.
  rec "r-expire-${n}" "${sc}" FAKE_PRE_CROSS=1 "${own[@]}"; finish
  want "${sc} expiry" 0 "rec:pending rec:expired" "${out}"; quiet_errors "${sc} expiry"
  [[ "$(sw_calls)" -eq 0 && "$(since "$(rj raised_at)")" -eq 14588 && "$(rj decided_at)" == null \
     && $(( $(since "$(rj deadline)") - $(since "$(rj offered_at)") )) -eq 15000 ]] \
    && ok "R ${sc} expiry: the crossings before the injection raise nothing; deadline offered + 15 s; nothing done" || bad "R ${sc} expiry: ${REC}"
done

rec r-cap slow-recovers FAKE_CROSS_S=28; finish
want "window capped" 0 "rec:pending rec:expired" no_failover
[[ "$(since "$(rj deadline)")" -eq 35000 ]] && ok "R window capped: crossing +28 s, deadline injection + 35.000 s" || bad "R cap ${REC}"
rec r-too-late slow-then-crash FAKE_CROSS_S=36 FAKE_PROMO_S=66.579 FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=0; finish
want "too late" 0 "rec:too_late" failover; quiet_errors "too late"
[[ "$(sw_calls)" -eq 0 && "$(since "$(rj raised_at)")" -eq 36000 ]] && ok "R too late: raised +36.000, recommended sent, no window, no switchover" || bad "R too late ${REC}"
rec r-late-seen slow-recovers FAKE_CROSS_S=34.999; finish
want "crossing at +34.999 s seen after +35 s" 0 "rec:too_late" no_failover
[[ "$(since "$(rj raised_at)")" -eq 34999 ]] && ok "R seen late: raised_at stays +34.999, offered_at and deadline null" || bad "R seen late ${REC}"
rec r-none slow-recovers FAKE_CROSS_S=; finish
[[ "${RC}" -eq 0 && -z "$(recs | tr -d ' ')" && -z "${ERRORS}" && " ${EVENTS} " != *" milestone:recommended "* ]] && jq -e 'has("recommendation") and .recommendation == null' <<< "${REPORT}" >/dev/null \
  && ok "R no crossing: no recommendation line, report.recommendation null, exit 0" || { bad "R none"; show; }

rec r-moved slow-recovers FAKE_PROMO_S=17 FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=6; finish
want "leader already moved" 0 "rec:pending rec:approved rec:approved:failed" false_failover
[[ "$(sw_calls)" -eq 0 && "${ERRORS}" == "The leader had already changed; no switchover was sent." && " ${EVENTS} " != *" milestone:act "* ]] \
  && ok "R leader already moved: no switchover sent, the error line, no act" || bad "R moved: errors ${ERRORS}"
rec r-refused slow-recovers FAKE_SWITCH=refuse FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=2; finish
want "switchover refused" 0 "rec:pending rec:approved rec:approved:failed" no_failover
[[ " ${EVENTS} " != *" milestone:act "* && "${ERRORS}" == *"switchover.sh exit 1"* ]] && ok "R refused before the request: no act, one error line, exit 0" || bad "R refused: ${ERRORS}"
rec r-fail slow-then-crash FAKE_SWITCH=fail FAKE_PROMO_S=66.579 FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=2; finish
want "switchover fails" 0 "rec:pending rec:approved rec:approved:failed" failover
[[ " ${EVENTS} " == *" milestone:act "* && "${ERRORS}" == *"switchover.sh exit 1"* ]] && ok "R fails after the request: act sent, one error line, exit 0" || bad "R fail: ${ERRORS}"

# A hang ends at timeout's cap, in real time: shortened to 6 s in the scratch copy.
SCR="${R}/infra/scripts/experiment/demo-run.sh"
sed -i 's/^SWITCH_CAP_S=60 /SWITCH_CAP_S=6 /' "${SCR}"; grep -q '^SWITCH_CAP_S=6 ' "${SCR}" || bad "R the cap was not shortened"
rec r-hang-ok slow-then-crash FAKE_SWITCH=hang FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=2; finish
want "switchover hangs after the leader moved" 0 "rec:pending rec:approved rec:approved:ok" failover; quiet_errors "hang after the move"
grep -q 'switchover ok: patronictl returned 0 and patroni-1 leads (switchover.sh exit 124)' "${S}/err" \
  && ok "R hang after the move: ok by the second rule, logged" || bad "R hang-ok: $(grep 'switchover ok' "${S}/err")"
rec r-hang slow-recovers FAKE_SWITCH=hang-request FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=2; finish
want "switchover hangs, no new leader" 0 "rec:pending rec:approved rec:approved:failed" no_failover
[[ "${ERRORS}" == *"switchover.sh exit 124"* ]] && ! pgrep -f "${R}/infra/scripts/switchover.sh" >/dev/null \
  && ok "R hang: ended at the cap (exit 124), no switchover process left" || bad "R hang: ${ERRORS}"
cp "${SRC}" "${SCR}"

rec r-late-file slow-recovers FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=16; finish
want "decision after the deadline" 0 "rec:pending rec:expired" no_failover
[[ -e "${D}/decision" && "$(sw_calls)" -eq 0 ]] && ok "R decision file 16 s after the offer: ignored, no switchover" || bad "R late file"
rec r-junk slow-recovers FAKE_DECISION=maybe FAKE_DECIDE_AFTER_S=2; finish
want "other content" 0 "rec:pending rec:expired" no_failover
[[ "$(sw_calls)" -eq 0 && "${ERRORS}" == *"neither approve nor decline"* ]] && ok "R a decision file with other content: nothing done, one error line" || bad "R junk: ${ERRORS}"

rec r-abort-pending slow-then-crash FAKE_PROMO_S=66.579 FAKE_HOLD_OUT='"state":"pending"' FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=99
trap_case "recommend, pending" "loadgen stop" "netchaos.sh delete" "cp-ctl.sh disarm" "cp-ctl.sh config log 1.0" "freeze-kill.sh --result d"
[[ "$(recs)" == "rec:pending rec:expired " && "$(sw_calls)" -eq 0 && -z "${ERRORS}" ]] && ev_order rec:pending phase:resetting rec:expired milestone:load_stopped >/dev/null \
  && ok "R abort while pending: sent once as expired, before the trap's steps; no switchover" || { bad "R abort pending $(recs)"; show; }
rec r-abort-switching slow-then-crash FAKE_HOLD_OUT='"kind":"act"' FAKE_DECISION=approve FAKE_DECIDE_AFTER_S=2
trap_case "recommend, switching over" "loadgen stop" "netchaos.sh delete" "cp-ctl.sh disarm" "cp-ctl.sh config log 1.0" "freeze-kill.sh --result d" "switchover.sh --candidate patroni-0"
t_sw="$(awk '$2 == "switchover.sh" && NF == 2 {print $1}' "${S}/calls.log")"; t_stop="$(awk '/loadgen stop/ {print $1; exit}' "${S}/calls.log")"
[[ "$(recs)" == "rec:pending rec:approved rec:approved:ok " && -z "${ERRORS}" ]] && ev_order milestone:act phase:resetting rec:approved:ok milestone:load_stopped >/dev/null \
  && awk -v a="${t_sw}" -v b="${t_stop}" 'BEGIN {exit !(b - a >= 4.2 && b - a < 6)}' \
  && ok "R abort while the switchover runs: the group's SIGTERM spares it; the trap waits for it (issued ${t_sw}, loadgen stop ${t_stop}), then its steps" \
  || { bad "R abort switching $(recs) ${t_sw} ${t_stop}"; show; }
rm -f "${R}/docs/evidence/demo/x/inject"; : > "${R}/docs/evidence/demo/x/decision"
refuse "stale decision" "decision exists before the run"      FYP_TARGET=kind KUBECONFIG=x -- --arm recommend --scenario slow-recovers --dir "${R}/docs/evidence/demo/x"
! grep -l '"recommendation"' "${TMP}"/s-{a1,a2,a3,b1,h1,h2,h3,h4}/out 2>/dev/null | grep -q . \
  && ok "R the other arms send no recommendation line and no report.recommendation" || bad "R a recommendation on another arm"

# F6: golden stdout for A5's seam test. The virtual clock makes every line
# deterministic; FYP_GOLDEN_WRITE=1 rewrites the files.
GOLD="${HERE}/golden"
for g in a1:a1 a2:a2 a3:a3 b1:b-fault-timeout h4:incluster-kind c-after:sigterm-observing-after-freeze \
  r-approve-stc:recommend-approve r-approve-sr:recommend-approve-slow-recovers r-decline-sr:recommend-decline r-expire-stc:recommend-expired \
  r-too-late:recommend-too-late r-none:recommend-none r-fail:recommend-switchover-failed r-moved:recommend-leader-moved \
  r-abort-pending:recommend-abort-pending r-abort-switching:recommend-abort-switching; do
  src="${TMP}/s-${g%%:*}/out"; dst="${GOLD}/${g##*:}.jsonl"
  if [[ "${FYP_GOLDEN_WRITE:-}" == 1 ]]; then mkdir -p "${GOLD}"; cp "${src}" "${dst}"; echo "WROTE ${dst#"${SCRIPTS}"/}"; continue; fi
  if cmp -s "${src}" "${dst}"; then ok "H F6 golden/${g##*:}.jsonl: stdout identical ($(wc -l < "${dst}") lines)"
  else bad "H F6 golden/${g##*:}.jsonl differs"; diff "${dst}" "${src}" | head -6 | sed 's/^/    /'; fi
done

# ---------------------------------------------------------------- F. every run
[[ "${ALL_OUT_OK}" == true ]] && ok "F every stdout line of every run ($(cat "${TMP}"/s-*/out | wc -l) lines, $(find "${TMP}" -maxdepth 1 -name "s-*" -type d | wc -l) runs) is JSON of a 5.3 type" \
  || bad "F a stdout line is not a 5.3 line"
[[ ! -s "${TMP}/forbidden.log" ]] && ok "F no call to scenario-run.sh, loadgen-run.sh, any other script, lib/aws-lab.sh, aws or kind in any run" \
  || { bad "F forbidden calls:"; sed 's/^/    /' "${TMP}/forbidden.log"; }
# What the code runs: x <out> <script> (the leaf runner), "${SCRIPTS}/<path>" and source.
names="$( { grep -v '^ *#' "${SRC}" | grep -oE '(^|[ ;({])x [^ ]+ [a-z][a-z-]*\.sh' | awk '{print $NF}'
            grep -v '^ *#' "${SRC}" | grep -oE '\$\{SCRIPTS\}/[a-z/-]+\.sh' | sed 's#.*}/##'; } | sort -u | tr '\n' ' ')"
[[ "${names}" == "cp-ctl.sh db-reset.sh freeze-kill.sh lib/target.sh netchaos.sh pre-run-gate.sh switchover.sh " ]] \
  && ok "F the code runs only the six leaf scripts (through x and \${SCRIPTS}/) and sources only lib/target.sh: ${names}" || bad "F names: ${names}"
grep -v '^ *#' "${SRC}" | grep -E '"\$\{SCRIPTS\}/[^"]*"' | grep -vE 'SCRIPTS\}/(\$1|lib/target\.sh|freeze-kill\.sh|\.\./\.\.)"' \
  && bad "F a script run another way" || ok "F no other way to run a script"
! grep -v '^ *#' "${SRC}" | grep -qE '(^|[^a-z_-])aws( |$)|lib/aws-lab' && ok "F no aws in the code" || bad "F aws in the code"

# ---------------------------------------------------------------- G. extracted blocks
block() { sed -n "/^# >>> $1/,/^# <<< $1/p" "${SRC}"; }
NB="$(block 'nonstale evaluations')"; AB="$(block 'act line')"
echo '{"body":{"evaluations":{"none":3,"would_act":2,"skip_stale":4,"action_result":1,"act":1,"skip_gate":1,"skip_latched":1}}}' > "${TMP}/st.json"
echo '{"body":{}}' > "${TMP}/st0.json"
got="$(bash -c "${NB}"$'\n''nonstale "$1"; nonstale "$2"' _ "${TMP}/st.json" "${TMP}/st0.json" | tr '\n' ' ')"
[[ "${got}" == "8 0 " ]] && ok "G nonstale: none, would_act, act, skip_gate, skip_latched count; skip_stale and action_result do not (8 of 13); empty is 0" || bad "G nonstale: ${got}"
printf '%s\n' '{"decision":"act","wall_ns":100}' '{"decision":"none","wall_ns":200}' '{"decision":"act","wall_ns":300}' \
  '{"decision":"act","wall_ns":400}' '{"decision":"act","wall_ns":900}' > "${TMP}/cp.jsonl"
got="$(bash -c "${AB}"$'\n''act_wall_ns "$1" 150 800; echo "[$(act_wall_ns "$1" 450 800)]"' _ "${TMP}/cp.jsonl" | tr '\n' ' ')"
[[ "${got}" == "300 [] " ]] && ok "G act line: the first act inside [load start, load stop] (300); none inside: empty" || bad "G act line: ${got}"
if [[ -n "${FYP_EVIDENCE:-}" ]]; then
  for id in r-20261203T032753Z-a87c r-20261201T161838Z-90b8; do
    rd="${FYP_EVIDENCE}/${id}"
    [[ -f "${rd}/control-plane.jsonl" ]] || { bad "G ${id}: no evidence at ${rd}"; continue; }
    a="$(jq '.clocks.start.wall_ns' "${rd}/manifest.json")"; b="$(jq '.clocks.end.wall_ns' "${rd}/manifest.json")"
    w="$(bash -c "${AB}"$'\n''act_wall_ns "$1" "$2" "$3"' _ "${rd}/control-plane.jsonl" "${a}" "${b}")"
    inj_w="$(jq '.injection.wall_ns' "${rd}/analysis.json")"; inj_t="$(jq '.injection.t_s' "${rd}/analysis.json")"
    near="$(jq -s '[.[] | select(.decision == "act" and .t_s_method == "near")][0].t_s' "${rd}/control-plane-t_s.jsonl")"
    line="$(python3 -I -c 'import sys; w, iw, n, it = int(sys.argv[1]), int(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
d = (w - iw) / 1e9; e = n - it
print(f"demo {d:.6f} s, near-placed {e:.6f} s from injection, difference {(d - e) * 1000:+.3f} ms")' "${w}" "${inj_w}" "${near}" "${inj_t}")"
    diff_ms="$(sed -n 's/.*difference \([-+0-9.]*\) ms/\1/p' <<< "${line}")"
    python3 -I -c 'import sys; sys.exit(0 if abs(float(sys.argv[1])) < 50 else 1)' "${diff_ms}" \
      && ok "G ${id##*-} act: ${line}" || bad "G ${id##*-} act: ${line}"
  done
else
  echo "SKIP G evidence: set FYP_EVIDENCE=<repo>/docs/evidence/runs to compare the act time on a87c and 90b8"
fi

if [[ "${fail}" -eq 0 ]]; then echo "DEMO-RUN TESTS: ALL PASS"; else echo "DEMO-RUN TESTS: FAIL"; fi
exit "${fail}"
