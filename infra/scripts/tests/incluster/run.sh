#!/usr/bin/env bash
# Offline tests of FYP_TARGET=incluster (lib/target.sh; demo console plan
# Section 8, package A3) in cp-ctl.sh, netchaos.sh, freeze-kill.sh,
# switchover.sh, pre-run-gate.sh and db-reset.sh. No cluster, no AWS.
#
# kubectl is fake-bin/kubectl, which logs every call with the KUBECONFIG and
# FYP_VALUES it saw, fails any `kubectl config ...`, and passes the call on to
# another suite's fake where that one already knows the script. aws, kind and
# git are fakes that log and fail.
#
#   A. Refusals, all six scripts: KUBERNETES_SERVICE_HOST unset (empty),
#      KUBECONFIG set, ~/.kube/config present. Each: exit 1, one ERROR line,
#      and no kubectl, aws, kind or git call.
#   B. One working call per script in a pod-like environment
#      (KUBERNETES_SERVICE_HOST set, KUBECONFIG unset, an empty HOME). Each:
#      the expected exit and output; kubectl never read a context and saw
#      KUBECONFIG unset and FYP_VALUES=eks (the EKS values) on every call;
#      no aws, kind or git call.
#   C. The explicit destinations: cp-ctl.sh fetch and netchaos.sh apply and
#      delete refuse without them (nothing called); netchaos.sh apply with them
#      creates with --validate=false (EKS's flags) and writes under
#      FYP_REPO_ROOT; cp-ctl.sh fetch with a dest works.
#   D. lib/target.sh refuses to be run instead of sourced.
# The kind and eks targets are covered by the existing suites, unchanged.
#
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/incluster/run.sh [-v]
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
REPO="$(cd "${SCRIPTS}/../.." && pwd)"
VERBOSE=0; [[ "${1:-}" == -v ]] && VERBOSE=1
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

mkdir -p "${TMP}/bin" "${TMP}/home" "${TMP}/home-kube/.kube"
: > "${TMP}/home-kube/.kube/config"
for t in aws kind git; do
  printf '#!/bin/sh\necho "%s $*" >> "%s/tools.log"; exit 1\n' "${t}" "${TMP}" > "${TMP}/bin/${t}"
  chmod +x "${TMP}/bin/${t}"
done
export IC_LOG="${TMP}/kubectl.log"

# ic [VAR=value ...] -- script args...: runs one script as a pod would, with
# the overrides given. Sets RC and OUT; resets the logs first.
ic() {
  local envs=() extra_path=""
  while [[ "$1" != -- ]]; do
    if [[ "$1" == PATH+=* ]]; then extra_path="${1#PATH+=}:"; else envs+=("$1"); fi
    shift
  done
  shift
  : > "${IC_LOG}"; : > "${TMP}/tools.log"
  env -u KUBECONFIG -u FYP_VALUES -u FYP_REPO_ROOT -u EV_TAG -u EV_DIR_NAME -u IC_DELEGATE \
    HOME="${TMP}/home" PATH="${TMP}/bin:${HERE}/fake-bin:${extra_path}${PATH}" \
    FYP_TARGET=incluster KUBERNETES_SERVICE_HOST=10.100.0.1 KUBERNETES_SERVICE_PORT=443 "${envs[@]}" \
    bash "$@" > "${TMP}/out" 2>&1
  RC=$?
  OUT="$(cat "${TMP}/out")"
  [[ "${VERBOSE}" -eq 1 ]] && sed 's/^/    | /' "${TMP}/out"
  return 0
}
show() { sed 's/^/    | /' "${TMP}/out"; sed 's/^/    kubectl: /' "${IC_LOG}" | cut -c1-200; sed 's/^/    tool: /' "${TMP}/tools.log"; }
no_tools()   { [[ ! -s "${TMP}/tools.log" ]]; }
no_kubectl() { [[ ! -s "${IC_LOG}" ]]; }
# Every kubectl call: no `config`, KUBECONFIG unset, FYP_VALUES=eks; at least one call.
pod_calls()  {
  [[ -s "${IC_LOG}" ]] || return 1
  ! grep -q '^config ' "${IC_LOG}" || return 1
  ! grep -v ' | KUBECONFIG=<unset> FYP_VALUES=eks$' "${IC_LOG}" | grep -q .
}

# Minimal valid arguments per script (they get no further than the target check in A).
declare -A ARGS=(
  [cp-ctl.sh]="status"
  [netchaos.sh]="check"
  [freeze-kill.sh]="--check patroni-1"
  [switchover.sh]="--dry-run"
  [pre-run-gate.sh]="--timeout 5"
  [db-reset.sh]=""
)
SIX="cp-ctl.sh netchaos.sh freeze-kill.sh switchover.sh pre-run-gate.sh db-reset.sh"

# ---------------------------------------------------------------- A. refusals
for s in ${SIX}; do
  # shellcheck disable=SC2086  # ARGS is a word list
  for case in "KUBERNETES_SERVICE_HOST unset|KUBERNETES_SERVICE_HOST=|KUBERNETES_SERVICE_HOST is not set" \
              "KUBECONFIG set|KUBECONFIG=${TMP}/kc|KUBECONFIG is set" \
              "HOME/.kube/config present|HOME=${TMP}/home-kube|.kube/config exists"; do
    IFS='|' read -r label setting text <<< "${case}"
    ic "${setting}" -- "${SCRIPTS}/${s}" ${ARGS[${s}]}
    if [[ "${RC}" -eq 1 ]] && grep -q "^ERROR: FYP_TARGET=incluster but .*${text}" <<< "${OUT}" && no_kubectl && no_tools; then
      ok "A ${s}, ${label}: exit 1, refused, no kubectl/aws/kind/git call"
    else
      bad "A ${s}, ${label}: exit ${RC}"; show
    fi
  done
done

# ---------------------------------------------------------------- B. one working call each
# cp-ctl.sh status, through tests/cp-ctl's fake; FYP_REPO_ROOT set and git failing.
mkdir -p "${TMP}/cp/evals"
echo '{"armed": false, "run_id": null, "mode": "log", "threshold": 1.0}' > "${TMP}/cp/status.json"
ic IC_DELEGATE="${SCRIPTS}/tests/cp-ctl/fake-bin/kubectl" FAKE_DIR="${TMP}/cp" FYP_REPO_ROOT="${REPO}" \
   -- "${SCRIPTS}/cp-ctl.sh" status
if [[ "${RC}" -eq 0 ]] && jq -e '.body.mode == "log"' <<< "${OUT}" >/dev/null && pod_calls && no_tools; then
  ok "B cp-ctl.sh status: exit 0; FYP_REPO_ROOT set, git not called; KUBECONFIG unset and FYP_VALUES=eks on every kubectl call"
else bad "B cp-ctl.sh status: exit ${RC}"; show; fi

# netchaos.sh check, through tests/netchaos' fake (and its fake sleep).
mkdir -p "${TMP}/nc/objects"
ic IC_DELEGATE="${SCRIPTS}/tests/netchaos/fake-bin/kubectl" NC_LOG="${TMP}/nc.log" NC_SCEN="${TMP}/nc" \
   PATH+="${SCRIPTS}/tests/netchaos/fake-bin" -- "${SCRIPTS}/netchaos.sh" check
if [[ "${RC}" -eq 0 ]] && grep -q '^networkchaos_count=0' <<< "${OUT}" && pod_calls && no_tools; then
  ok "B netchaos.sh check: exit 0, no context read, FYP_VALUES=eks"
else bad "B netchaos.sh check: exit ${RC}"; show; fi

# freeze-kill.sh --check on a replica, through tests/freeze-kill's fake.
mkdir -p "${TMP}/fk"; printf 'https://10.100.0.1:443' > "${TMP}/fk/server"; printf 'patroni-0' > "${TMP}/fk/leader"
ic IC_DELEGATE="${SCRIPTS}/tests/freeze-kill/fake-kubectl" FK_LOG="${TMP}/fk.log" FK_SCEN="${TMP}/fk" \
   -- "${SCRIPTS}/freeze-kill.sh" --check patroni-1
if [[ "${RC}" -eq 0 ]] && grep -q '^# freeze-kill.sh --check patroni-1, .*, context in-cluster, incluster$' <<< "${OUT}" \
   && grep -q -- '-n chaos-mesh exec chaos-daemon-x1 -c chaos-daemon -- sh -c' "${IC_LOG}" && pod_calls && no_tools; then
  ok "B freeze-kill.sh --check: exit 0, header 'context in-cluster, incluster', daemon exec made"
else bad "B freeze-kill.sh --check: exit ${RC}"; show; fi

# switchover.sh --dry-run, through this suite's fake.
ic -- "${SCRIPTS}/switchover.sh" --dry-run
if [[ "${RC}" -eq 0 ]] && grep -qx 'Kubernetes context: in-cluster' <<< "${OUT}" \
   && grep -q '^leader patroni-0, candidate patroni-1, runner patroni-2$' <<< "${OUT}" && pod_calls && no_tools; then
  ok "B switchover.sh --dry-run: exit 0, 'Kubernetes context: in-cluster'"
else bad "B switchover.sh --dry-run: exit ${RC}"; show; fi

# pre-run-gate.sh, through tests/pre-run-gate's fake on its settled scenario.
cp -r "${SCRIPTS}/tests/pre-run-gate/scenarios/1-settled" "${TMP}/gate"
ic IC_DELEGATE="${SCRIPTS}/tests/pre-run-gate/fake-kubectl/kubectl" FAKE_DIR="${TMP}/gate" \
   -- "${SCRIPTS}/pre-run-gate.sh" --timeout 5
if [[ "${RC}" -eq 0 ]] && grep -qx 'Kubernetes context: in-cluster' <<< "${OUT}" && grep -q '^GATE: PASS' <<< "${OUT}" \
   && pod_calls && no_tools; then
  ok "B pre-run-gate.sh: exit 0, GATE: PASS, 'Kubernetes context: in-cluster'"
else bad "B pre-run-gate.sh: exit ${RC}"; show; fi

# db-reset.sh, through this suite's fake.
ic -- "${SCRIPTS}/db-reset.sh"
if [[ "${RC}" -eq 0 ]] && grep -qx 'Kubernetes context: in-cluster' <<< "${OUT}" && grep -qx 'db-reset: PASS' <<< "${OUT}" \
   && grep -q '^-n wallet create job db-reset-' "${IC_LOG}" && pod_calls && no_tools; then
  ok "B db-reset.sh: exit 0, db-reset: PASS, 'Kubernetes context: in-cluster'"
else bad "B db-reset.sh: exit ${RC}"; show; fi

# ---------------------------------------------------------------- C. explicit destinations
RUN=r-20261208T100000Z-ab12
ic IC_DELEGATE="${SCRIPTS}/tests/cp-ctl/fake-bin/kubectl" FAKE_DIR="${TMP}/cp" FYP_REPO_ROOT="${REPO}" \
   -- "${SCRIPTS}/cp-ctl.sh" fetch "${RUN}"
if [[ "${RC}" -eq 1 ]] && grep -q '^ERROR: FYP_TARGET=incluster: fetch needs an explicit dest' <<< "${OUT}" && no_kubectl && no_tools; then
  ok "C cp-ctl.sh fetch without dest: exit 1, refused, nothing called"
else bad "C cp-ctl.sh fetch without dest: exit ${RC}"; show; fi

python3 -I -c 'import json, sys
with open(sys.argv[1], "w") as fh:
    for i in range(1, 13):
        fh.write(json.dumps({"seq": i, "decision": "none"}) + "\n")' "${TMP}/cp/evals/${RUN}.jsonl"
ic IC_DELEGATE="${SCRIPTS}/tests/cp-ctl/fake-bin/kubectl" FAKE_DIR="${TMP}/cp" FYP_REPO_ROOT="${REPO}" \
   -- "${SCRIPTS}/cp-ctl.sh" fetch "${RUN}" "${TMP}/demo/${RUN}/control-plane.jsonl"
if [[ "${RC}" -eq 0 ]] && cmp -s "${TMP}/cp/evals/${RUN}.jsonl" "${TMP}/demo/${RUN}/control-plane.jsonl" && pod_calls && no_tools; then
  ok "C cp-ctl.sh fetch with a dest: exit 0, file copied there, git not called"
else bad "C cp-ctl.sh fetch with a dest: exit ${RC}"; show; fi

for mode in "apply 5 30" "delete some-name"; do
  for given in "none|" "EV_TAG only|EV_TAG=demo" "EV_DIR_NAME only|EV_DIR_NAME=demo"; do
    IFS='|' read -r label setting <<< "${given}"
    # shellcheck disable=SC2086  # mode is a word list
    ic ${setting:+"${setting}"} IC_DELEGATE="${SCRIPTS}/tests/netchaos/fake-bin/kubectl" NC_LOG="${TMP}/nc.log" NC_SCEN="${TMP}/nc" \
       PATH+="${SCRIPTS}/tests/netchaos/fake-bin" -- "${SCRIPTS}/netchaos.sh" ${mode}
    if [[ "${RC}" -eq 1 ]] && grep -q "^ERROR: FYP_TARGET=incluster: ${mode%% *} needs EV_TAG and EV_DIR_NAME" <<< "${OUT}" \
       && no_kubectl && no_tools; then
      ok "C netchaos.sh ${mode%% *}, ${label} given: exit 1, refused, nothing called"
    else bad "C netchaos.sh ${mode%% *}, ${label} given: exit ${RC}"; show; fi
  done
done

rm -rf "${TMP}/nc"; mkdir -p "${TMP}/nc/objects" "${TMP}/root"
ic EV_TAG=demo EV_DIR_NAME=demo/r-x FYP_REPO_ROOT="${TMP}/root" IC_DELEGATE="${SCRIPTS}/tests/netchaos/fake-bin/kubectl" \
   NC_LOG="${TMP}/nc.log" NC_SCEN="${TMP}/nc" PATH+="${SCRIPTS}/tests/netchaos/fake-bin" -- "${SCRIPTS}/netchaos.sh" apply 5 30
if [[ "${RC}" -eq 0 ]] && grep -q -- '^create --validate=false -f ' "${IC_LOG}" \
   && compgen -G "${TMP}/root/docs/evidence/demo/r-x/demo-delay-5ms-*-apply.txt" >/dev/null \
   && grep -q ', context in-cluster, incluster$' "${TMP}"/root/docs/evidence/demo/r-x/demo-delay-5ms-*-apply.txt \
   && pod_calls && no_tools; then
  ok "C netchaos.sh apply with EV_TAG and EV_DIR_NAME: create --validate=false, evidence under FYP_REPO_ROOT, header incluster"
else bad "C netchaos.sh apply with EV_TAG and EV_DIR_NAME: exit ${RC}"; show; fi

# ---------------------------------------------------------------- D. the library
bash "${SCRIPTS}/lib/target.sh" > "${TMP}/out" 2>&1; rc=$?
if [[ "${rc}" -eq 2 ]] && grep -q 'is a library: source it' "${TMP}/out"; then
  ok "D lib/target.sh run directly: exit 2, refused"
else bad "D lib/target.sh run directly: exit ${rc}"; cat "${TMP}/out"; fi

if [[ "${fail}" -eq 0 ]]; then echo "INCLUSTER TESTS: ALL PASS"; else echo "INCLUSTER TESTS: FAIL"; fi
exit "${fail}"
