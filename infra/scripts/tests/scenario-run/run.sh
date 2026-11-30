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
#   C. scenario.py: the three files parse; refusals (unknown key, name not
#      the file's, rate 40, mix 60/40, the fault past the run's end, latency
#      51, two faults); the parameter hash of values-local.yaml equals the
#      hash of a status answer carrying the same set, and differs when one
#      number differs.
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/scenario-run/run.sh
# shellcheck disable=SC2015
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
for env in kind eks; do
  for sc in cal-steady cal-fc slow-recovers; do
    for arm in ref treat; do
      args=("${sc}" "${arm}"); [[ "${arm}" == treat ]] && args+=(0.5)
      e=(EV_TAG=p7test EV_DIR_NAME=p7test); [[ "${env}" == eks ]] && e+=(FYP_TARGET=eks)
      dry "${e[@]}" -- --dry-run "${args[@]}"; rc=$?
      name="A ${env} ${sc} ${arm}"
      [[ "${rc}" -eq 0 && ! -s "${TMP}/calls.log" ]] || { bad "${name}: exit ${rc}, calls: $(cat "${TMP}/calls.log" 2>/dev/null)"; sed 's/^/    /' "${TMP}/out" | head -20; continue; }
      mode=log; th=1.0; [[ "${arm}" == treat ]] && { mode=act; th=0.5; }
      pats=("netchaos.sh check" "freeze-kill.sh --check patroni-0" "freeze-kill.sh --check patroni-2" "cp-ctl.sh status"
            "proxy/cluster" "switchover.sh --candidate patroni-0" "cp-ctl.sh config ${mode} ${th}" "patronictl history -f json"
            "pre-run-gate.sh")
      case "${sc}" in
        cal-fc) pats+=("freeze-kill.sh --watch patroni-0 --timeout 540" "loadgen-run.sh --cp-arm steady 300" "netchaos.sh apply 10 120" "cp-ctl.sh config log 1.0" "netchaos.sh delete" "netchaos.sh check" "freeze-kill.sh --result w-") ;;
        slow-recovers) pats+=("freeze-kill.sh --watch patroni-0 --timeout 540" "loadgen-run.sh --cp-arm steady 300" "netchaos.sh apply 5 120" "cp-ctl.sh config log 1.0" "netchaos.sh delete" "netchaos.sh check" "freeze-kill.sh --result w-") ;;
        cal-steady) pats+=("loadgen-run.sh --cp-arm steady 600" "cp-ctl.sh config log 1.0") ;;
      esac
      pats+=("patronictl history -f json" "logs patroni-0" "logs patroni-1" "logs patroni-2" "fyp-analysis run" "matrix/" "nothing was called")
      if why="$(order "${TMP}/out" "${pats[@]}")"; then
        extra=""
        [[ "${sc}" == cal-steady ]] && grep -qE 'freeze-kill.sh --watch|netchaos.sh apply' "${TMP}/out" && extra=" (but a watcher or apply in a no-fault scenario)"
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

# ---------------------------------------------------------------- C. scenario.py
for sc in cal-steady cal-fc slow-recovers; do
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
sref "two faults"              cal-fc 's/^fault_count: 1/fault_count: 2/'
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

if [[ "${fail}" -eq 0 ]]; then echo "SCENARIO-RUN TESTS: ALL PASS"; else echo "SCENARIO-RUN TESTS: FAIL"; fi
exit "${fail}"
