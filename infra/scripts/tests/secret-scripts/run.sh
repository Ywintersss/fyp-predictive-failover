#!/usr/bin/env bash
# Tests the platform switch in the three secret scripts (brief P5-S2 4.2
# item 3, D225) with a fake kubectl that logs its arguments and a fake mktemp
# with deterministic names. No cluster and no AWS call.
#
# The scripts run in a scratch repository (git init, the committed manifests,
# lab.tfvars.json), so REPO_ROOT and every path in the logs are the same for
# the old and the new copy of a script.
#
# A target is a context name and its cluster's API server URL (the fake
# answers `config current-context` and `config view --minify -o jsonpath=...`):
#   kind      kind-fyp, https://127.0.0.1:43611
#   eks       fyp-eks, https://C7C0...yl4.us-east-1.eks.amazonaws.com (what
#             eks-up.sh writes)
#   arn-kind  an arn:aws:eks: context name on a kind server (the name alone
#             must not make it EKS, correction 13)
#
#   1. FYP_TARGET unset, target kind: each script's argument log equals the
#      log of the same script at BASE (default ad7db94), store by store, with
#      one "config view --minify ..." line added after its
#      "config current-context" line (correction 13). create-grafana-secret.sh,
#      which read no context at BASE, gains both lines before its first call
#      (corrections 3 and 13).
#   2. FYP_TARGET=eks, target eks: no logged "apply" lacks
#      "--server-side ... --validate=false", and no "create -f" or
#      "replace -f" lacks "--validate=false".
#   3. Refusals, no call after the two config reads: unset with eks;
#      FYP_TARGET=kind with eks (correction 4); eks with kind; eks with
#      arn-kind.
#
# Stores (Secrets the fake answers with):
#   empty     nothing but data/patroni-credentials (create-wallet-secrets
#             needs it); every script creates its Secrets
#   complete  every Secret present and consistent: nothing written
#   differ    wallet-db-credentials holds an old superuser-password: replaced
#
#   4. create-exporter-secret.sh (brief P6 4.4 item 2, correction 6), its own
#      stores so sections 1 to 3 are unchanged:
#        exp-empty   patroni-credentials only: created, one create -f
#        exp-same    postgres-exporter holds the superuser password: unchanged
#        exp-differ  postgres-exporter holds an old password: replaced
#        exp-nosrc   no patroni-credentials: exit 1, nothing applied or created
#      each on kind and on eks (eks: the namespace server-side with
#      --validate=false, create/replace -f with --validate=false); the
#      password never appears in an argument or the output; and the four
#      refusals of section 3.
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
VIEW_LINE='config view --minify -o jsonpath={.clusters[0].cluster.server}'
target_ctx() { case "$1" in kind) echo kind-fyp ;; eks) echo fyp-eks ;; arn-kind) echo "arn:aws:eks:us-east-1:548075865520:cluster/fyp" ;; esac; }
target_srv() { case "$1" in kind|arn-kind) echo "https://127.0.0.1:43611" ;; eks) echo "https://C7C0CD216071FE1C77DABA75EB2EB874.yl4.us-east-1.eks.amazonaws.com" ;; esac; }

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
run_one() { # work script store kind|eks|arn-kind FYP_TARGET
  local work="$1" script="$2" store="$3" ctx srv target="$5" rc
  ctx="$(target_ctx "$4")"; srv="$(target_srv "$4")"
  rm -rf "${work}"; mkdir -p "${work}"; cp -r "${TMP}/stores/${store}" "${work}/secrets"
  : > "${work}/kubectl.log"
  set +e
  (cd "${R}" && env -u FYP_TARGET ${target:+FYP_TARGET="${target}"} HOME="${work}" FAKE_DIR="${work}" \
     FAKE_CONTEXT="${ctx}" FAKE_SERVER="${srv}" PATH="${HERE}/fake:${PATH}" "${R}/infra/scripts/${script}") > "${work}/out.txt" 2>&1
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

echo "== 1. FYP_TARGET unset, target kind: logs against ${BASE}"
for s in "${SCRIPTS[@]}"; do
  for st in empty complete differ; do
    # Same work directory for both runs, so temporary paths in the logs match.
    rc_old="$(run_one "${TMP}/w/new" "old-${s}" "${st}" kind "")"
    if [[ "${s}" == create-grafana-secret.sh ]]; then
      { echo "config current-context"; echo "${VIEW_LINE}"; cat "${TMP}/w/new/kubectl.log"; } > "${TMP}/w/want.log"
      note="(base log plus leading config current-context and config view)"
    else
      awk -v v="${VIEW_LINE}" '{print} $0 == "config current-context" {print v}' "${TMP}/w/new/kubectl.log" > "${TMP}/w/want.log"
      note="(base log plus config view after config current-context)"
    fi
    rc_new="$(run_one "${TMP}/w/new" "${s}" "${st}" kind "")"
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

echo "== 2. FYP_TARGET=eks, target eks (context fyp-eks, server $(target_srv eks))"
for s in "${SCRIPTS[@]}"; do
  for st in empty complete differ; do
    rc="$(run_one "${TMP}/w/eks" "${s}" "${st}" eks eks)"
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
run_one "${TMP}/w/eks" create-wallet-secrets.sh differ eks eks > /dev/null
sed 's/^/    log| /' "${TMP}/w/eks/kubectl.log"

echo "== 3. refusals (no call after the two config reads)"
for s in "${SCRIPTS[@]}"; do
  for combo in "unset|eks|" "kind|eks|kind" "eks|kind|eks" "eks|arn-kind|eks"; do
    IFS='|' read -r label ctx target <<< "${combo}"
    rc="$(run_one "${TMP}/w/ref" "${s}" empty "${ctx}" "${target}")"
    calls="$(wc -l < "${TMP}/w/ref/kubectl.log")"
    v=PASS; [[ "${rc}" -ne 0 && "${calls}" -eq 2 ]] || v=FAIL
    grep -q 'Nothing written' "${TMP}/w/ref/out.txt" || v=FAIL
    report "${v}" "${s} FYP_TARGET=${label} target=${ctx}: exit ${rc}, ${calls} calls: $(grep -m1 'Nothing written' "${TMP}/w/ref/out.txt" || echo '?')" "${TMP}/w/ref"
  done
done

echo "== 4. create-exporter-secret.sh (brief P6 correction 6)"
cp "${REPO}/infra/scripts/create-exporter-secret.sh" "${R}/infra/scripts/"
chmod +x "${R}/infra/scripts/create-exporter-secret.sh"
make_exp_store() { # name exporter-password|-
  local d="${TMP}/stores/$1"
  mkdir -p "${d}/data" "${d}/monitoring"
  [[ "$1" == exp-nosrc ]] || printf 'replication-password %s\nsuperuser-password %s\n' "$(b64 rep1)" "$(b64 super1)" > "${d}/data/patroni-credentials"
  [[ "$2" == - ]] || printf 'password %s\n' "$(b64 "$2")" > "${d}/monitoring/postgres-exporter"
}
make_exp_store exp-empty -; make_exp_store exp-same super1; make_exp_store exp-differ super0; make_exp_store exp-nosrc -
for tgt in kind eks; do
  ft=""; [[ "${tgt}" == eks ]] && ft=eks
  for st in exp-empty exp-same exp-differ exp-nosrc; do
    rc="$(run_one "${TMP}/w/exp" create-exporter-secret.sh "${st}" "${tgt}" "${ft}")"
    L="${TMP}/w/exp/kubectl.log"; O="${TMP}/w/exp/out.txt"
    creates="$(grep -cE '^create (--validate=false )?-f ' "${L}" || true)"
    replaces="$(grep -cE '^replace (--validate=false )?-f ' "${L}" || true)"
    applies="$(grep -cE '^(-n [^ ]+ )?apply ' "${L}" || true)"
    case "${st}" in
      exp-empty)  want_rc=0 want="created"   want_c=1 want_r=0 want_a=1 ;;
      exp-same)   want_rc=0 want="unchanged" want_c=0 want_r=0 want_a=1 ;;
      exp-differ) want_rc=0 want="updated"   want_c=0 want_r=1 want_a=1 ;;
      exp-nosrc)  want_rc=1 want="Nothing written" want_c=0 want_r=0 want_a=0 ;;
    esac
    v=PASS
    [[ "${rc}" -eq "${want_rc}" && "${creates}" -eq "${want_c}" && "${replaces}" -eq "${want_r}" && "${applies}" -eq "${want_a}" ]] || v=FAIL
    grep -qF -- "${want}" "${O}" || v=FAIL
    # The password (super1, super0) never in an argument or the output.
    if grep -qE 'super[01]' "${L}" "${O}"; then v=FAIL; fi
    if [[ "${tgt}" == eks ]]; then
      bad="$(grep -E '^(-n [^ ]+ )?apply ' "${L}" | grep -vE -- '--server-side .*--validate=false' || true)"
      bad+="$(grep -E '^(create|replace) .*-f ' "${L}" | grep -v -- '--validate=false' || true)"
      [[ -z "${bad}" ]] || v=FAIL
    else
      if grep -qE -- '--validate=false|--server-side' "${L}"; then v=FAIL; fi
    fi
    report "${v}" "create-exporter-secret.sh ${tgt} store=${st}: exit ${rc}, ${applies} apply, ${creates} create -f, ${replaces} replace -f: $(grep -m1 -E 'Secret monitoring|Nothing written' "${O}" || echo '?')" "${TMP}/w/exp"
  done
done
for combo in "unset|eks|" "kind|eks|kind" "eks|kind|eks" "eks|arn-kind|eks"; do
  IFS='|' read -r label ctx target <<< "${combo}"
  rc="$(run_one "${TMP}/w/ref" create-exporter-secret.sh exp-empty "${ctx}" "${target}")"
  calls="$(wc -l < "${TMP}/w/ref/kubectl.log")"
  v=PASS; [[ "${rc}" -ne 0 && "${calls}" -eq 2 ]] || v=FAIL
  grep -q 'Nothing written' "${TMP}/w/ref/out.txt" || v=FAIL
  report "${v}" "create-exporter-secret.sh FYP_TARGET=${label} target=${ctx}: exit ${rc}, ${calls} calls" "${TMP}/w/ref"
done

if [[ "${failed}" -eq 0 ]]; then echo "ALL PASS"; else echo "FAILED"; fi
exit "${failed}"
