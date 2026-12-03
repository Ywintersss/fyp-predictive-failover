#!/usr/bin/env bash
# Offline tests of experiment/scenario-run.sh and experiment/lib/scenario.py
# (P7 brief Section 3). No cluster: kubectl, kind, aws, uv and every cluster
# script are never called. A fake of each, first on PATH, logs any call.
#   A. --dry-run, for each Stop B scenario, ref and treat 0.5, kind and
#      FYP_TARGET=eks: exit 0, nothing called, nothing written under
#      docs/evidence, and the commands in order (gate, switchover branch,
#      config, watcher only with a fault, loadgen-run.sh, apply with the
#      scenario's numbers, config log 1.0, delete, check, result, captures).
#   B. Refusals (exit 1 or 2, nothing called): theta 1.5 or 0.123, treat
#      without theta, ref with a theta, an unknown scenario, --designated
#      patroni-7.
#      Stop C: crash (loadgen-run.sh crash mode, no watcher, no apply, the
#      qdisc after the kill and after the rejoin), blip (freeze-kill.sh
#      --blip at the offset), slow-then-crash (ttl from /config,
#      --watch-freeze before the load, apply 5 180, qdisc after kill and
#      rejoin, delete, --result); and the gate's qdisc read on every member.
#   D. The quiet window (correction 3): only a database change restarts it.
#      A config 5 s old with the last database change 175 s old: no wait; a
#      database change 20 s old: 40 s; a history row 10 s old: 50 s; nothing
#      known: 60 s; a state file from another boot is ignored.
#   C. scenario.py: the files parse; refusals (unknown key, name not
#      the file's, rate 40, mix 60/40, the fault past the run's end, latency
#      51, two faults); the parameter hash of values-local.yaml equals the
#      hash of a status answer carrying the same set, and differs when one
#      number differs.
#   G. The gate abort and the one retry (brief correction 38), not dry: the
#      script in a scratch repo with fake sibling scripts and fake kubectl,
#      sleep, uv, kind. G1 item 1.1a fails in both attempts: exit 1 (not
#      127), run-record.json and one matrix line with run_id null, status
#      gate-abort, gate_attempts 2, attempt 1's files in attempt-1/, one
#      30 s wait, no load. G2 session 8's run 11 (designated patroni-1, 1.1b
#      fails after the switchback): the retry passes with no second
#      switchback, loadgen-run.sh exits before a start line, and no gate
#      command follows the launch. G3 item 1.5 fails twice in a treat run:
#      the config goes back to log 1.0 before the retry and before the abort.
#      G4 write_record is defined before the gate runs.
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/scenario-run/run.sh
# Section G's fake bodies and bash -c checks expand later, in their own shells (SC2016).
# shellcheck disable=SC2015,SC2016
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
REPO="$(cd "${SCRIPTS}/../.." && pwd)"
SR="${SCRIPTS}/experiment/scenario-run.sh"
PY="${SCRIPTS}/experiment/lib/scenario.py"
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

mkdir -p "${TMP}/bin"
for t in kubectl kind aws uv; do
  printf '#!/bin/sh\necho "%s $*" >> "%s/calls.log"\nexit 99\n' "${t}" "${TMP}" > "${TMP}/bin/${t}"; chmod +x "${TMP}/bin/${t}"
done
ev_before="$(find "${REPO}/docs/evidence" -maxdepth 2 -newer "${SR}" 2>/dev/null | wc -l)"
dry() { # env... -- args...
  local envs=()
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done; shift
  rm -f "${TMP}/calls.log"
  env -u FYP_TARGET -u KUBECONFIG PATH="${TMP}/bin:${PATH}" "${envs[@]}" "${SR}" "$@" > "${TMP}/out" 2>&1
}
order() { # file pattern... : each pattern found, in order
  local f="$1" line=0 n; shift
  for p in "$@"; do
    n="$(grep -n -m1 -F -- "${p}" <(tail -n +$(( line + 1 )) "${f}") | cut -d: -f1)"
    [[ -n "${n}" ]] || { echo "missing after line ${line}: ${p}"; return 1; }
    line=$(( line + n ))
  done
}

# ---------------------------------------------------------------- A. dry runs
KQ="docs/evidence/p7test/"; RQ="docs/evidence/p7test/"   # refined per run below
for env in kind eks; do
  for sc in cal-steady cal-fc slow-recovers crash blip slow-then-crash; do
    for arm in ref treat; do
      args=("${sc}" "${arm}"); [[ "${arm}" == treat ]] && args+=(0.5)
      e=(EV_TAG=p7test EV_DIR_NAME=p7test); [[ "${env}" == eks ]] && e+=(FYP_TARGET=eks)
      dry "${e[@]}" -- --dry-run "${args[@]}"; rc=$?
      name="A ${env} ${sc} ${arm}"
      [[ "${rc}" -eq 0 && ! -s "${TMP}/calls.log" ]] || { bad "${name}: exit ${rc}, calls: $(cat "${TMP}/calls.log" 2>/dev/null)"; sed 's/^/    /' "${TMP}/out" | head -20; continue; }
      mode=log; th=1.0; [[ "${arm}" == treat ]] && { mode=act; th=0.5; }
      hd="$(sed -n 's#^+ .*switchover.sh --candidate patroni-0 > \(docs/evidence/p7test/[^/]*\)/.*#\1#p' "${TMP}/out")"
      KQ="${hd}/qdisc-after-kill.txt"; RQ="${hd}/qdisc-after-rejoin.txt"
      pats=("netchaos.sh check" "freeze-kill.sh --check patroni-0" "freeze-kill.sh --check patroni-2" "netchaos.sh qdisc patroni-0" "netchaos.sh qdisc patroni-2" "cp-ctl.sh status"
            "proxy/cluster" "switchover.sh --candidate patroni-0" "cp-ctl.sh config ${mode} ${th}" "patronictl history -f json"
            "pre-run-gate.sh")
      case "${sc}" in
        cal-fc) pats+=("freeze-kill.sh --watch patroni-0 --timeout 540" "loadgen-run.sh --cp-arm steady 300" "netchaos.sh apply 10 120" "cp-ctl.sh config log 1.0" "netchaos.sh delete" "netchaos.sh check" "freeze-kill.sh --result w-") ;;
        slow-recovers) pats+=("freeze-kill.sh --watch patroni-0 --timeout 540" "loadgen-run.sh --cp-arm steady 300" "netchaos.sh apply 5 120" "cp-ctl.sh config log 1.0" "netchaos.sh delete" "netchaos.sh check" "freeze-kill.sh --result w-") ;;
        cal-steady) pats+=("loadgen-run.sh --cp-arm steady 600" "cp-ctl.sh config log 1.0") ;;
        crash) pats+=("loadgen-run.sh --cp-arm crash 300" "fault.txt" "qdisc patroni-0 > ${KQ}" "qdisc patroni-0 > ${RQ}" "cp-ctl.sh config log 1.0" "issuer.txt") ;;
        blip) pats+=("loadgen-run.sh --cp-arm steady 300" "freeze-kill.sh --blip patroni-0 --freeze 8 --label f-" "cp-ctl.sh config log 1.0" "freeze-kill.sh --result f-") ;;
        slow-then-crash) pats=("${pats[@]:0:8}" "proxy/config" "${pats[@]:8}")
          pats+=("freeze-kill.sh --watch-freeze patroni-0 --delay 45 --kill-delay" "loadgen-run.sh --cp-arm steady 300" "netchaos.sh apply 5 180" "freeze-kill.sh --result f-" "qdisc patroni-0 > ${KQ}" "qdisc patroni-0 > ${RQ}" "cp-ctl.sh config log 1.0" "netchaos.sh delete" "netchaos.sh check" "freeze-kill.sh --result f-") ;;
      esac
      pats+=("patronictl history -f json" "logs patroni-0" "logs patroni-1" "logs patroni-2" "fyp-analysis run" "matrix/" "nothing was called")
      if why="$(order "${TMP}/out" "${pats[@]}")"; then
        extra=""
        [[ "${sc}" == cal-steady ]] && grep -qE 'freeze-kill.sh --watch|netchaos.sh apply' "${TMP}/out" && extra=" (but a watcher or apply in a no-fault scenario)"
        [[ "${sc}" == crash || "${sc}" == blip ]] && grep -qE 'freeze-kill.sh --watch|netchaos.sh apply' "${TMP}/out" && extra+=" (a watcher or an apply in ${sc})"
        [[ "${sc}" == blip || "${sc}" == cal-fc || "${sc}" == slow-recovers ]] && grep -q "qdisc patroni-0 > .*qdisc-after-kill" "${TMP}/out" && extra+=" (a kill read in ${sc})"
        [[ "${sc}" == crash ]] && grep -q 'freeze-kill.sh --run' "${TMP}/out" && extra+=" (crash must go through loadgen-run.sh crash mode)"
        [[ "${env}" == eks ]] && ! grep -q 'eks-run.sh experiment/scenario-run.sh' "${TMP}/out" && extra+=" (no eks-run.sh line)"
        [[ -z "${extra}" ]] && ok "${name}: exit 0, nothing called, $(grep -c '^+ ' "${TMP}/out") commands in order" || bad "${name}${extra}"
      else
        bad "${name}: ${why}"; sed 's/^/    /' "${TMP}/out"
      fi
    done
  done
done
ev_after="$(find "${REPO}/docs/evidence" -maxdepth 2 -newer "${SR}" 2>/dev/null | wc -l)"
[[ "${ev_before}" == "${ev_after}" ]] && ok "A nothing written under docs/evidence by the dry runs" || bad "A dry runs wrote under docs/evidence (${ev_before} -> ${ev_after})"

# ---------------------------------------------------------------- B. refusals
refuse() { # name want -- args
  local name="$1" want="$2"; shift 3
  dry EV_TAG=p7test EV_DIR_NAME=p7test -- "$@"; local rc=$?
  [[ "${rc}" -eq "${want}" && ! -s "${TMP}/calls.log" ]] && ok "B ${name}: exit ${rc}, nothing called" || { bad "B ${name}: exit ${rc} (want ${want})"; sed 's/^/    /' "${TMP}/out"; }
}
refuse "theta 1.5"            1 -- --dry-run slow-recovers treat 1.5
refuse "theta 0.123"          1 -- --dry-run slow-recovers treat 0.123
refuse "treat without theta"  2 -- --dry-run slow-recovers treat
refuse "ref with a theta"     2 -- --dry-run slow-recovers ref 0.5
refuse "unknown scenario"     1 -- --dry-run no-such ref
refuse "designated patroni-7" 1 -- --dry-run --designated patroni-7 cal-fc ref
refuse "unknown arm"          2 -- --dry-run cal-fc both

# ---------------------------------------------------------------- E. kv on an absent file
# Found in the Stop C kind rehearsal (crash, no netem-seen.txt): kv must give
# an empty value and status 0, never end the script under set -e, pipefail.
kvdef="$(grep -E '^kv\(\) \{' "${SR}")"
out="$(bash -c "set -euo pipefail; ${kvdef}; v=\"\$(kv netem_seen_wall_ns '${TMP}/no-such-file')\"; echo \"after:\${v}:\"" 2>&1)"
[[ "${out}" == "after::" ]] && ok "E kv on an absent file: empty, and the script goes on" || bad "E kv on an absent file: ${out}"
printf 'a=1\na=2\n' > "${TMP}/kvf"
out="$(bash -c "set -euo pipefail; ${kvdef}; kv a '${TMP}/kvf'")"
[[ "${out}" == 2 ]] && ok "E kv takes the last value" || bad "E kv last value: ${out}"

# ---------------------------------------------------------------- F. history_captured (correction 15.1)
# Session 5 discarded four runs on a fresh cluster: an empty history read at
# timeline 1 is a capture; empty at a later timeline, or a failed read, is not.
hv() { # history-json cluster-timeline read-rc -> pass value and detail
  printf '%s' "$1" > "${TMP}/h.json"
  printf '{"members":[{"name":"patroni-0","role":"leader","state":"running","timeline":%s},{"name":"patroni-1","role":"replica","state":"streaming","timeline":%s}]}' "$2" "$2" > "${TMP}/c.json"
  python3 -I -B "${PY}" history-verdict "${TMP}/h.json" "${TMP}/c.json" "$3"
}
o="$(hv '[{"TL":1,"New Leader":"patroni-2"}]' 2 0)"
grep -qx 'pass=true' <<< "${o}" && grep -qx 'history_rows=1' <<< "${o}" && grep -qx 'timeline=2' <<< "${o}" \
  && ok "F one history row at timeline 2: captured (history_rows 1, timeline 2)" || bad "F one row: ${o}"
o="$(hv '[]' 1 0)"
grep -qx 'pass=true' <<< "${o}" && grep -qx 'history_rows=0' <<< "${o}" && grep -qx 'timeline=1' <<< "${o}" \
  && ok "F empty history at timeline 1 (never promoted): captured" || bad "F empty at TL 1: ${o}"
o="$(hv '[]' 3 0)"
grep -qx 'pass=false' <<< "${o}" && grep -q '^detail=0 rows at timeline 3' <<< "${o}" \
  && ok "F empty history at timeline 3: not captured" || bad "F empty at TL 3: ${o}"
o="$(hv '[]' 1 1)"
grep -qx 'pass=false' <<< "${o}" && grep -q 'history read failed' <<< "${o}" && ok "F a failed read is not a capture, even at timeline 1" || bad "F failed read: ${o}"
o="$(hv 'not json' 1 0)"
grep -qx 'pass=false' <<< "${o}" && grep -q 'not a JSON array' <<< "${o}" && ok "F output that is not a JSON array is not a capture" || bad "F not json: ${o}"
o="$(hv '[]' 1 0 | sed -n 's/^detail=//p')"; printf '{}' > "${TMP}/c.json"
o2="$(python3 -I -B "${PY}" history-verdict "${TMP}/h.json" "${TMP}/c.json" 0)"
grep -qx 'pass=false' <<< "${o2}" && grep -qx 'timeline=?' <<< "${o2}" && ok "F empty history with an unreadable /cluster: not captured" || bad "F no cluster: ${o2}"
grep -q 'history-verdict' "${SR}" && ! grep -q "length > 0' \"\${PD}/history.json\"" "${SR}" \
  && ok "F scenario-run.sh judges history_captured through history-verdict" || bad "F scenario-run.sh still uses the old check"

# ---------------------------------------------------------------- D. quiet window
Q="${TMP}/state"; rm -f "${Q}"
qw() { python3 -I -B "${PY}" quiet 60 "${Q}" "$1" "$2" "$3" | sed -n 's/^wait_s=//p'; }
python3 -I -B "${PY}" state-set "${Q}" db "switchover to patroni-0" 1000000000000 w BOOT1
python3 -I -B "${PY}" state-set "${Q}" config "config act 0.5" 1170000000000 w BOOT1
[[ "$(qw BOOT1 1175000000000 '')" == 0.0 ]] && ok "D a config change 5 s old does not restart the window; the last database change is 175 s old: no wait" \
  || bad "D config only: wait $(qw BOOT1 1175000000000 '')"
python3 -I -B "${PY}" quiet 60 "${Q}" BOOT1 1175000000000 "" | grep -qx 'config_what=config act 0.5' && ok "D the config change is still logged with its age" || bad "D config not logged"
python3 -I -B "${PY}" state-set "${Q}" db "fault delete" 1155000000000 w BOOT1
[[ "$(qw BOOT1 1175000000000 '')" == 40.0 ]] && ok "D a database change 20 s old: wait 40 s" || bad "D db 20 s: wait $(qw BOOT1 1175000000000 '')"
[[ "$(qw BOOT1 1175000000000 10.0)" == 50.0 ]] && ok "D a history row 10 s old wins over the state file: wait 50 s" || bad "D history 10 s"
rm -f "${Q}"; python3 -I -B "${PY}" state-set "${Q}" config "config log 1.0" 1170000000000 w BOOT1
[[ "$(qw BOOT1 1175000000000 '')" == 60.0 ]] && ok "D no database change known: the full 60 s" || bad "D nothing known: $(qw BOOT1 1175000000000 '')"
python3 -I -B "${PY}" state-set "${Q}" db "kill" 1174000000000 w BOOT1
[[ "$(qw BOOT2 1175000000000 '')" == 60.0 ]] && ok "D a state file from another boot is ignored" || bad "D other boot"

# ---------------------------------------------------------------- C. scenario.py
for sc in cal-steady cal-fc slow-recovers crash blip slow-then-crash; do
  python3 -I -B "${PY}" shell "${SCRIPTS}/experiment/scenarios/${sc}.yaml" > "${TMP}/sh" 2>&1 && grep -q "^SC_NAME=${sc}$" "${TMP}/sh" \
    && ok "C ${sc}.yaml parses ($(grep -c = "${TMP}/sh") values)" || { bad "C ${sc}.yaml"; cat "${TMP}/sh"; }
done
mk() { # file-stem edit-sed
  mkdir -p "${TMP}/sc"; sed "$2" "${SCRIPTS}/experiment/scenarios/cal-fc.yaml" > "${TMP}/sc/$1.yaml"
}
sref() { # name stem sed
  mk "$2" "$3"
  python3 -I -B "${PY}" shell "${TMP}/sc/$2.yaml" > "${TMP}/sh" 2>&1 && bad "C refuses $1: accepted" || ok "C refuses $1: $(grep -m1 ERROR "${TMP}/sh" | cut -c1-110)"
}
sref "an unknown key"          cal-fc 's/^seed:/sed:/'
sref "a name not the file's"   other  's/^x//'
sref "rate 40"                 cal-fc 's/^rate_per_s: 50/rate_per_s: 40/'
sref "mix 60/40"               cal-fc 's#^mix: 70/30#mix: 60/40#'
sref "the fault past the end"  cal-fc 's/^fault_1_offset_s: 120/fault_1_offset_s: 200/'
sref "latency 51"              cal-fc 's/^fault_1_latency_ms: 10/fault_1_latency_ms: 51/'
sref "fault_count 2 with one fault" cal-fc 's/^fault_count: 1/fault_count: 2/'
mk2() { mkdir -p "${TMP}/sc"; sed "$2" "${SCRIPTS}/experiment/scenarios/$3.yaml" > "${TMP}/sc/$1.yaml"; }
sref2() { mk2 "$2" "$3" "$4"; python3 -I -B "${PY}" shell "${TMP}/sc/$2.yaml" > "${TMP}/sh" 2>&1 && bad "C refuses $1: accepted" || ok "C refuses $1: $(grep -m1 ERROR "${TMP}/sh" | cut -c1-120)"; }
sref2 "no mis_size_guard (correction 5)"       blip  '/^mis_size_guard:/d' blip
sref2 "mis_size_guard maybe"                   blip  's/^mis_size_guard: off/mis_size_guard: maybe/' blip
for sc in cal-steady cal-fc slow-recovers crash blip slow-then-crash; do
  want=on; [[ "${sc}" == blip ]] && want=off
  got="$(python3 -I -B "${PY}" shell "${SCRIPTS}/experiment/scenarios/${sc}.yaml" | sed -n 's/^SC_MIS_SIZE_GUARD=//p')"
  [[ "${got}" == "${want}" ]] && ok "C ${sc}.yaml mis_size_guard ${got}" || bad "C ${sc}.yaml mis_size_guard ${got} (want ${want})"
done
sref2 "crash at 100 s (crash mode fixes 120)" crash 's/^fault_1_offset_s: 120/fault_1_offset_s: 100/' crash
sref2 "blip freeze 50 s"                     blip  's/^fault_1_freeze_s: 8/fault_1_freeze_s: 50/' blip
sref2 "freeze-after-netem as fault 1"        slow-then-crash 's/^fault_1_type: netchaos-delay/fault_1_type: freeze-after-netem/' slow-then-crash
sref2 "a freeze landing after the run"       slow-then-crash 's/^fault_2_after_netem_s: 45/fault_2_after_netem_s: 150/' slow-then-crash
exp="$(python3 -I -B "${PY}" expected-params "${REPO}/infra/charts/control-plane/values-local.yaml")"
python3 -I -c '
import json, re, sys
t = open(sys.argv[1]).read().split("\nparams:\n", 1)[1]
p = {"params_id": re.search(r"params_id: (\S+)", t).group(1), "window_s": 30}
for n in ("repl_lag", "write_mean"):
    m = re.search(n + r": \{b: (\S+), c: (\S+), w: (\S+)\}", t)
    p[n] = {"b": float(m.group(1)), "c": float(m.group(2)), "w": float(m.group(3))}
json.dump({"http_status": 200, "body": {"armed": False, "mode": "log", "threshold": 1.0, "params": p}}, open(sys.argv[2], "w"))
p["repl_lag"]["c"] += 1e-12
json.dump({"body": {"params": p}}, open(sys.argv[3], "w"))' "${REPO}/infra/charts/control-plane/values-local.yaml" "${TMP}/st.json" "${TMP}/st2.json"
got="$(python3 -I -B "${PY}" status-params "${TMP}/st.json")"; got2="$(python3 -I -B "${PY}" status-params "${TMP}/st2.json")"
[[ "${exp}" == "${got}" && "${exp}" != "${got2}" ]] && ok "C parameter hash: values-local.yaml == the status answer ($(sed -n 's/^params_id=//p' <<< "${exp}")), and differs on a changed number" \
  || bad "C parameter hash: ${exp} / ${got} / ${got2}"

# ---------------------------------------------------------------- G. the gate abort and the one retry (correction 38)
# Not dry runs: scenario-run.sh is copied into a scratch repo whose sibling
# scripts (netchaos.sh, freeze-kill.sh, cp-ctl.sh, switchover.sh,
# pre-run-gate.sh, loadgen-run.sh) and kubectl, sleep, uv and kind are fakes
# that log every call. No run starts: loadgen-run.sh's fake exits before a
# start line.
G="${TMP}/g"; GR="${G}/repo"; GS="${G}/st"
mkdir -p "${GR}/infra/scripts/experiment/lib" "${GR}/infra/charts/control-plane" "${GR}/docs/evidence" "${G}/bin" "${GS}"
cp "${SR}" "${GR}/infra/scripts/experiment/"
cp "${PY}" "${GR}/infra/scripts/experiment/lib/"
cp -r "${SCRIPTS}/experiment/scenarios" "${GR}/infra/scripts/experiment/"
cp "${REPO}/infra/charts/control-plane/values-local.yaml" "${GR}/infra/charts/control-plane/"
python3 -I -c '
import json, re, sys
t = open(sys.argv[1]).read().split("\nparams:\n", 1)[1]
p = {"params_id": re.search(r"params_id: (\S+)", t).group(1), "window_s": 30}
for n in ("repl_lag", "write_mean"):
    m = re.search(n + r": \{b: (\S+), c: (\S+), w: (\S+)\}", t)
    p[n] = {"b": float(m.group(1)), "c": float(m.group(2)), "w": float(m.group(3))}
json.dump(p, open(sys.argv[2], "w"))' "${REPO}/infra/charts/control-plane/values-local.yaml" "${GS}/params.json"
fake() { # path body: a logging fake
  printf '#!/usr/bin/env bash\necho "%s $*" >> "${FAKE_ST}/calls.log"\n%s\n' "${1##*/}" "$2" > "$1"; chmod +x "$1"
}
GSB="${GR}/infra/scripts"
fake "${GSB}/netchaos.sh" 'case "$1" in check) echo "CHECK: CLEAN";; qdisc) echo "qdisc noqueue 0: root"; echo "netem=no";; *) exit 9;; esac'
fake "${GSB}/freeze-kill.sh" '[[ "$1" == --check ]] || exit 9
n=$(( $(cat "${FAKE_ST}/fk-$2" 2>/dev/null || echo 0) + 1 )); echo "${n}" > "${FAKE_ST}/fk-$2"
if [[ "$2" == "${FK_FAIL_MEMBER:-}" && " ${FK_FAIL_CALLS:-} " == *" ${n} "* ]]; then echo "error: read: connection reset by peer" >&2; exit 1; fi
echo "CHECK: PASS"'
fake "${GSB}/cp-ctl.sh" 'case "$1" in
  status) jq -n --slurpfile p "${FAKE_ST}/params.json" --arg m "$(cat "${FAKE_ST}/mode" 2>/dev/null || echo log)" --arg t "$(cat "${FAKE_ST}/theta" 2>/dev/null || echo 1.0)" "{http_status: 200, body: {armed: false, mode: \$m, threshold: (\$t | tonumber), params: \$p[0]}}";;
  config) echo "$2" > "${FAKE_ST}/mode"; echo "$3" > "${FAKE_ST}/theta"; echo "{\"http_status\": 200}";;
  *) exit 9;; esac'
fake "${GSB}/switchover.sh" '[[ "$1" == --candidate ]] && echo "$2" > "${FAKE_ST}/leader" && echo "SWITCHOVER: DONE"'
fake "${GSB}/pre-run-gate.sh" 'if [[ -n "${PRG_FAIL:-}" ]]; then echo "GATE: FAIL replay lag"; exit 1; fi; echo "GATE: PASS (fake)"'
fake "${GSB}/loadgen-run.sh" 'echo "ERROR: the fake loadgen-run.sh starts no run"; exit 3'
fake "${G}/bin/kubectl" 'case "$*" in
  "config view --minify"*) echo "https://127.0.0.1:6443";;
  *proxy/cluster) jq -n --arg l "$(cat "${FAKE_ST}/leader")" "{members: [(\"patroni-0\",\"patroni-1\",\"patroni-2\") | {name: ., role: (if . == \$l then \"leader\" else \"replica\" end), state: (if . == \$l then \"running\" else \"streaming\" end), timeline: 1}]}";;
  *proxy/config) echo "{\"ttl\": 20}";;
  *"get pod "*"-o json") echo "{\"spec\": {\"nodeName\": \"node-a\"}}";;
  *restartCount*) echo 0;;
  "get node "*) echo "";;
  *" exec "*) date +%s%N; echo "[]";;
  *) exit 98;; esac'
fake "${G}/bin/sleep" 'exit 0'
for t in uv kind; do fake "${G}/bin/${t}" 'exit 99'; done
: > "${G}/kubeconfig"
greal() { # case-name env... -- args...: reset the fakes' state, run, keep exit and output
  local name="$1" envs=(); shift
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done; shift
  rm -rf "${GS:?}"/fk-* "${GS}/mode" "${GS}/theta" "${GS}/calls.log" "${GR}/docs/evidence/p7test" "${GR}/docs/evidence/matrix"
  echo patroni-0 > "${GS}/leader"
  env -u FYP_TARGET -u DESIGNATED_LEADER -u EXPECTED_PARAMS_ID -u EXPECTED_PARAMS_SHA256 PATH="${G}/bin:${PATH}" FAKE_ST="${GS}" \
    KUBECONFIG="${G}/kubeconfig" EV_TAG=p7test EV_DIR_NAME=p7test SESSION=p7test "${envs[@]}" \
    "${GR}/infra/scripts/experiment/scenario-run.sh" "$@" > "${G}/${name}.out" 2>&1
  echo $? > "${G}/${name}.rc"
  GH="$(find "${GR}/docs/evidence/p7test" -mindepth 1 -maxdepth 1 -type d -name 's*' | head -n 1)"
  cp "${GS}/calls.log" "${G}/${name}.calls" 2>/dev/null || : > "${G}/${name}.calls"
}
gcheck() { # name condition-description test...
  local name="$1" what="$2"; shift 2
  if "$@" > /dev/null; then ok "G ${name}: ${what}"; else bad "G ${name}: ${what}"; sed 's/^/    /' "${G}/${name}.out" | tail -n 25; fi
}

# G1: both attempts fail item 1.1a (a check on patroni-2 fails): the abort
# record under gate-abort, exit 1 (not 127), no load, one 30 s wait.
greal g1 FK_FAIL_MEMBER=patroni-2 FK_FAIL_CALLS="1 2" -- blip ref
R="${GH}/run-record.json"; M="${GR}/docs/evidence/matrix/p7test.jsonl"
gcheck g1 "exit 1 (the abort's own code), not 127, and no 'command not found'" \
  bash -c '[[ "$(cat "$1")" == 1 ]] && ! grep -q "command not found" "$2"' _ "${G}/g1.rc" "${G}/g1.out"
gcheck g1 "run-record.json: status gate-abort on item 1.1, run_id null, gate_attempts 2, both attempts in the reasons" \
  jq -e '(.status | startswith("gate-abort: gate item 1.1: a frozen cgroup or a failed check: patroni-2(exit 1)")) and .run_id == null
         and .gate_attempts == 2 and (.reasons | length == 2) and (.reasons[0] | startswith("attempt 1: gate item 1.1"))
         and (.reasons[1] | startswith("attempt 2: gate item 1.1")) and .gate_attempt_1[0].item == "1.1a" and .gate_attempt_1[0].result == "FAIL"
         and .gate[0].item == "1.1a" and .gate[0].result == "FAIL" and .durations_s.gate_retry_wait != null' "${R}"
gcheck g1 "one matrix line: run_id null, status gate-abort, gate_attempts 2" \
  jq -e -s 'length == 1 and .[0].run_id == null and (.[0].status | startswith("gate-abort: ")) and .[0].gate_attempts == 2' "${M}"
gcheck g1 "attempt 1's evidence kept in attempt-1/, attempt 2's beside it" \
  bash -c 'grep -q "^gate_1.1a=FAIL" "$1/attempt-1/gate.txt" && [[ -f "$1/attempt-1/gate-a-fk-check-patroni-2.txt" && -f "$1/gate-a-fk-check-patroni-2.txt" ]] && grep -q "^gate_1.1a=FAIL" "$1/gate.txt"' _ "${GH}"
gcheck g1 "one sleep ${GATE_RETRY_S:-30}, no loadgen-run.sh, no config change, no switchover; 'stop under 14.4' printed" \
  bash -c '[[ "$(grep -c "^sleep 30$" "$1")" == 1 ]] && ! grep -qE "^(loadgen-run.sh|switchover.sh)|^cp-ctl.sh config" "$1" && grep -q "stop under 14.4" "$2"' _ "${G}/g1.calls" "${G}/g1.out"

# G2: session 8's run 11: designated patroni-1, leader patroni-0; the
# switchback passes, then the check on patroni-2 fails at 1.1b. The retry
# passes (no second switchback); loadgen-run.sh then exits before a start
# line: an abort, and no third gate (never a retry once the load started).
greal g2 FK_FAIL_MEMBER=patroni-2 FK_FAIL_CALLS="2" -- --designated patroni-1 blip ref
R="${GH}/run-record.json"
gcheck g2 "exit 1, no 'command not found'" bash -c '[[ "$(cat "$1")" == 1 ]] && ! grep -q "command not found" "$2"' _ "${G}/g2.rc" "${G}/g2.out"
gcheck g2 "attempt 1 holds 1.1a to 1.3a PASS, the switchover and 1.1b FAIL; attempt 2 passes 1.1a to 1.5 with no 1.1b" \
  bash -c 'grep -q "^gate_1.1b=FAIL freeze-kill.sh --check: patroni-2(exit 1)" "$1/attempt-1/gate.txt" && [[ -f "$1/attempt-1/gate-switchover.txt" ]] \
    && [[ "$(cut -d= -f1 "$1/gate.txt" | tr "\n" " ")" == "gate_1.1a gate_1.2a gate_1.3a gate_1.4 gate_1.6 gate_1.5 " ]] && ! grep -q "=FAIL" "$1/gate.txt"' _ "${GH}"
gcheck g2 "one switchover, one sleep 30, then loadgen-run.sh once with no gate command after it" \
  bash -c '[[ "$(grep -c "^switchover.sh" "$1")" == 1 && "$(grep -c "^sleep 30$" "$1")" == 1 && "$(grep -c "^loadgen-run.sh" "$1")" == 1 ]] \
    && ! sed -n "/^loadgen-run.sh/,\$p" "$1" | tail -n +2 | grep -qE "^(netchaos.sh|freeze-kill.sh|switchover.sh|pre-run-gate.sh|sleep 30)"' _ "${G}/g2.calls"
gcheck g2 "the record: gate_attempts 2, attempt 1's items, status aborted (loadgen-run.sh before the start), run_id null, no attempt-1 reason" \
  jq -e '.gate_attempts == 2 and ([.gate_attempt_1[] | .item + "=" + .result] == ["1.1a=PASS","1.2a=PASS","1.3a=PASS","1.1b=FAIL"])
         and (.status | startswith("aborted: loadgen-run.sh exited (3) before the run started")) and .run_id == null
         and (.reasons | length == 1) and .target.pod == "patroni-1"' "${R}"

# G3: item 1.5 fails in both attempts of a treat run: the config (act 0.5) is
# put back to log 1.0 before the retry and again before the abort.
greal g3 PRG_FAIL=1 -- blip treat 0.5
gcheck g3 "exit 1; config act 0.5, log 1.0, act 0.5, log 1.0 in that order; the control plane left in log 1.0" \
  bash -c '[[ "$(cat "$1")" == 1 && "$(grep "^cp-ctl.sh config" "$2" | tr "\n" ";")" == "cp-ctl.sh config act 0.5;cp-ctl.sh config log 1.0;cp-ctl.sh config act 0.5;cp-ctl.sh config log 1.0;" && "$(cat "$3/mode") $(cat "$3/theta")" == "log 1.0" ]]' \
  _ "${G}/g3.rc" "${G}/g3.calls" "${GS}"
gcheck g3 "status gate-abort on item 1.5; cp-config-gate-retry.json in attempt-1/, cp-config-gate-abort.json beside the record" \
  bash -c 'jq -e "(.status | startswith(\"gate-abort: gate item 1.5\")) and .gate_attempts == 2" "$1/run-record.json" >/dev/null \
    && [[ -f "$1/attempt-1/cp-config-gate-retry.json" && -f "$1/cp-config-gate-abort.json" ]] && ! grep -q "^loadgen-run.sh" "$2"' _ "${GH}" "${G}/g3.calls"

# G4: write_record and check are defined before the gate runs (the 127 path).
wr="$(grep -n '^write_record() {' "${SR}" | cut -d: -f1)"; rg="$(grep -n '^run_gate$' "${SR}" | head -n 1 | cut -d: -f1)"
[[ -n "${wr}" && -n "${rg}" && "${wr}" -lt "${rg}" ]] && ok "G4 write_record (line ${wr}) is defined before the gate runs (line ${rg})" || bad "G4 write_record ${wr:-absent}, run_gate ${rg:-absent}"

if [[ "${fail}" -eq 0 ]]; then echo "SCENARIO-RUN TESTS: ALL PASS"; else echo "SCENARIO-RUN TESTS: FAIL"; fi
exit "${fail}"
