#!/usr/bin/env bash
# Tests the platform switch in the three secret scripts (brief P5-S2 4.2
# item 3, D225) with a fake kubectl that logs its arguments and a fake mktemp
# with deterministic names. No cluster and no AWS call.
#
# The scripts run in a scratch repository (git init, the committed manifests,
# lab.tfvars.json), so REPO_ROOT and every path in the logs are the same for
# the old and the new copy of a script.
#
#   1. FYP_TARGET unset, context kind-fyp: each script's argument log equals
#      the log of the same script at BASE (default ad7db94), store by store.
#      create-grafana-secret.sh may differ only by one added
#      "config current-context" line before its first call (Section 8
#      correction 3).
#   2. FYP_TARGET=eks, an EKS context: no logged "apply" lacks
#      "--server-side ... --validate=false", and no "create -f" or
#      "replace -f" lacks "--validate=false".
#   3. Refusals, no write call logged: unset with an EKS context;
#      FYP_TARGET=kind with an EKS context (correction 4); eks with kind-fyp.
#
# Stores (Secrets the fake answers with):
#   empty     nothing but data/patroni-credentials (create-wallet-secrets
#             needs it); every script creates its Secrets
#   complete  every Secret present and consistent: nothing written
#   differ    wallet-db-credentials holds an old superuser-password: replaced
#
# Exit: 0 all passed; 1 any failed.
# Usage: infra/scripts/tests/secret-scripts/run.sh [-v] [BASE]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "${HERE}/../../../.." && pwd)"
VERBOSE=0
if [[ "${1:-}" == -v ]]; then VERBOSE=1; shift; fi
BASE="${1:-ad7db94}"
SCRIPTS=(create-secrets.sh create-grafana-secret.sh create-wallet-secrets.sh)
EKS_CTX="arn:aws:eks:us-east-1:548075865520:cluster/fyp"

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

# Scratch repository: old and new copies of the scripts side by side.
R="${TMP}/repo"
mkdir -p "${R}/infra/scripts/lib" "${R}/infra/terraform/env" "${R}/old"
cp -r "${REPO}/infra/manifests" "${R}/infra/"
cp "${REPO}/infra/terraform/env/lab.tfvars.json" "${R}/infra/terraform/env/"
cp "${REPO}/infra/scripts/lib/aws-lab.sh" "${R}/infra/scripts/lib/"
for s in "${SCRIPTS[@]}"; do
  cp "${REPO}/infra/scripts/${s}" "${R}/infra/scripts/${s}"
  git -C "${REPO}" show "${BASE}:infra/scripts/${s}" > "${R}/infra/scripts/old-${s}"
  chmod +x "${R}/infra/scripts/${s}" "${R}/infra/scripts/old-${s}"
done
git -C "${R}" init -q

b64() { printf '%s' "$1" | base64 -w0; }
make_store() { # name
  local d="${TMP}/stores/$1"
  mkdir -p "${d}/data" "${d}/wallet" "${d}/monitoring"
  printf 'replication-password %s\nsuperuser-password %s\n' "$(b64 rep1)" "$(b64 super1)" > "${d}/data/patroni-credentials"
  [[ "$1" == empty ]] && return 0
  printf 'admin-password %s\nadmin-user %s\n' "$(b64 graf1)" "$(b64 admin)" > "${d}/monitoring/grafana-admin"
  printf 'userlist.txt %s\n' "$(b64 '"wallet_writer" "w1"
"wallet_reader" "r1"
"pgbouncer_stats" "s1"
')" > "${d}/data/pgbouncer-auth"
  local super=super1; [[ "$1" == differ ]] && super=super0
  printf 'owner-password %s\nreader-password %s\nsuperuser-password %s\nwriter-password %s\n' \
    "$(b64 o1)" "$(b64 r1)" "$(b64 "${super}")" "$(b64 w1)" > "${d}/wallet/wallet-db-credentials"
}
for st in empty complete differ; do make_store "${st}"; done

# Runs one script; prints its exit code. The log is in $work/kubectl.log.
run_one() { # work script store context target
  local work="$1" script="$2" store="$3" ctx="$4" target="$5" rc
  rm -rf "${work}"; mkdir -p "${work}"; cp -r "${TMP}/stores/${store}" "${work}/secrets"
  : > "${work}/kubectl.log"
  set +e
  (cd "${R}" && env -u FYP_TARGET ${target:+FYP_TARGET="${target}"} HOME="${work}" FAKE_DIR="${work}" \
     FAKE_CONTEXT="${ctx}" PATH="${HERE}/fake:${PATH}" "${R}/infra/scripts/${script}") > "${work}/out.txt" 2>&1
  rc=$?
  set -e
  echo "${rc}"
}

failed=0
report() { # verdict text [work]
  [[ "$1" == PASS ]] || failed=1
  printf '%s  %s\n' "$1" "$2"
  if [[ -n "${3:-}" && ( "${VERBOSE}" -eq 1 || "$1" == FAIL ) ]]; then
    sed 's/^/    log| /' "$3/kubectl.log"; sed 's/^/    out| /' "$3/out.txt"
  fi
}

echo "== 1. FYP_TARGET unset, context kind-fyp: logs against ${BASE}"
for s in "${SCRIPTS[@]}"; do
  for st in empty complete differ; do
    # Same work directory for both runs, so temporary paths in the logs match.
    rc_old="$(run_one "${TMP}/w/new" "old-${s}" "${st}" kind-fyp "")"
    if [[ "${s}" == create-grafana-secret.sh ]]; then
      { echo "config current-context"; cat "${TMP}/w/new/kubectl.log"; } > "${TMP}/w/want.log"
      note="(base log plus one leading config current-context)"
    else
      cp "${TMP}/w/new/kubectl.log" "${TMP}/w/want.log"; note="(byte-identical)"
    fi
    rc_new="$(run_one "${TMP}/w/new" "${s}" "${st}" kind-fyp "")"
    v=PASS
    cmp -s "${TMP}/w/want.log" "${TMP}/w/new/kubectl.log" || v=FAIL
    [[ "${rc_old}" == "${rc_new}" ]] || v=FAIL
    report "${v}" "${s} store=${st}: exit ${rc_old}->${rc_new}, $(wc -l < "${TMP}/w/new/kubectl.log") calls ${note}" "${TMP}/w/new"
    if [[ "${v}" == FAIL ]]; then diff "${TMP}/w/want.log" "${TMP}/w/new/kubectl.log" | sed 's/^/    diff| /' || true; fi
    if [[ "${VERBOSE}" -eq 1 ]]; then
      sed 's/^/    log| /' "${TMP}/w/new/kubectl.log"
    fi
  done
done

echo "== 2. FYP_TARGET=eks, context ${EKS_CTX}"
for s in "${SCRIPTS[@]}"; do
  for st in empty complete differ; do
    rc="$(run_one "${TMP}/w/eks" "${s}" "${st}" "${EKS_CTX}" eks)"
    L="${TMP}/w/eks/kubectl.log"
    bad="$(grep -E '^(-n [^ ]+ )?apply ' "${L}" | grep -vE -- '--server-side .*--validate=false' || true)"
    bad+="$(grep -E '^(-n [^ ]+ )?(create|replace) .*-f ' "${L}" | grep -v -- '--validate=false' || true)"
    applies="$(grep -cE '^(-n [^ ]+ )?apply ' "${L}" || true)"
    v=PASS; [[ "${rc}" -eq 0 && -z "${bad}" && "${applies}" -eq 1 ]] || v=FAIL
    report "${v}" "${s} store=${st}: exit ${rc}, ${applies} apply (server-side), $(grep -cE '^(create|replace) .*-f ' "${L}" || true) create/replace -f, all with --validate=false" "${TMP}/w/eks"
    [[ -z "${bad}" ]] || printf '    offending| %s\n' "${bad}"
  done
done
echo "-- eks-mode log, create-wallet-secrets.sh store=differ:"
run_one "${TMP}/w/eks" create-wallet-secrets.sh differ "${EKS_CTX}" eks > /dev/null
sed 's/^/    log| /' "${TMP}/w/eks/kubectl.log"

echo "== 3. refusals (no call after config current-context)"
for s in "${SCRIPTS[@]}"; do
  for combo in "unset|${EKS_CTX}|" "kind|${EKS_CTX}|kind" "eks|kind-fyp|eks"; do
    IFS='|' read -r label ctx target <<< "${combo}"
    rc="$(run_one "${TMP}/w/ref" "${s}" empty "${ctx}" "${target}")"
    calls="$(wc -l < "${TMP}/w/ref/kubectl.log")"
    v=PASS; [[ "${rc}" -ne 0 && "${calls}" -eq 1 ]] || v=FAIL
    grep -q 'Nothing written' "${TMP}/w/ref/out.txt" || v=FAIL
    report "${v}" "${s} FYP_TARGET=${label} context=${ctx}: exit ${rc}, ${calls} call: $(grep -m1 'Nothing written' "${TMP}/w/ref/out.txt" || echo '?')" "${TMP}/w/ref"
  done
done

if [[ "${failed}" -eq 0 ]]; then echo "ALL PASS"; else echo "FAILED"; fi
exit "${failed}"
