#!/usr/bin/env bash
# Tests wallet_install and link_probe in bootstrap-eks.sh (OQ64, brief P5-S3
# Section 10 corrections 29 and 30) with a fake helm, a fake kubectl and a
# fake sleep. No cluster and no AWS call. The block between the
# ">>> wallet-hook functions" and "<<< wallet-hook functions" markers is cut
# out of bootstrap-eks.sh and sourced after lib/aws-lab.sh and
# lib/helm-release.sh, so the code under test is the script's own.
#
# wallet_install cases (release state, live db-init Job, state after apply):
#   fresh           absent, no Job, complete: template, apply, wait, install
#   deployed        deployed: helm status only, no kubectl call
#   release-failed  failed: stops, nothing rendered or applied
#   same-complete   absent, Job from this render complete: no apply, install
#   same-running    absent, Job from this render running, complete on the
#                   3rd read (one wait): no apply, install
#   other-complete  absent, Job from another render complete: delete, apply,
#                   install
#   other-running   absent, Job from another render running: stops, no apply
#   job-failed      absent, a failed Job: stops with the recovery commands
#   apply-fails-job absent, no Job, the applied Job fails: stops, no install
#   timeout         absent, no Job, the Job stays running, wait 0 s: stops
#   bad-render      the render already sets metadata.namespace: stops
# Every install must carry --no-hooks and --disable-openapi-validation, and
# every apply --server-side and --validate=false; the applied object carries
# namespace wallet and the render's sha256.
#
# link_probe cases: fast (2,000,000 B at once: no warning), slow (50,000 B
# after 1 s: warning), fail (kubectl exits 1, connection refused: advisory
# line, exit 0), timed-out (kubectl exits 1 with a Client.Timeout message:
# "LINK PROBE: below 13 KB/s (timed out ...)" and the warning, correction 33.4).
#
# Exit: 0 every case passed; 1 any failed.
# Usage: infra/scripts/tests/wallet-hook/run.sh [-v]
# The check helpers and c_* functions are called by name, through check and wallet_case.
# shellcheck disable=SC2317
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
VERBOSE=0
[[ "${1:-}" == "-v" ]] && VERBOSE=1

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

# The functions under test, cut from the script itself.
sed -n '/^# >>> wallet-hook functions/,/^# <<< wallet-hook functions/p' \
  "${SCRIPTS}/bootstrap-eks.sh" > "${TMP}/functions.sh"
[[ "$(grep -c '^wallet_install()\|^link_probe()' "${TMP}/functions.sh")" -eq 2 ]] \
  || { echo "FAIL: could not cut wallet_install and link_probe out of bootstrap-eks.sh" >&2; exit 1; }

# A render shaped like `helm template --show-only templates/db-init-job.yaml`.
cat > "${TMP}/render" <<'EOF'
---
# Source: wallet/templates/db-init-job.yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: db-init
  labels:
    app.kubernetes.io/name: db-init
  annotations:
    helm.sh/hook: pre-install,pre-upgrade
    helm.sh/hook-weight: "0"
    helm.sh/hook-delete-policy: before-hook-creation
spec:
  template:
    metadata:
      labels:
        app.kubernetes.io/name: db-init
    spec:
      restartPolicy: Never
EOF
# The same digest wallet_install computes: $(...) drops the final newline,
# <<< adds one.
SHA="$(sha256sum <<< "$(cat "${TMP}/render")" | cut -c1-64)"
OTHER=0000000000000000000000000000000000000000000000000000000000000000

failed=0
check() { # name condition-description command...
  local name="$1" what="$2"; shift 2
  if "$@"; then
    [[ "${VERBOSE}" -eq 1 ]] && printf '    ok   %s\n' "${what}"
    return 0
  fi
  printf '    FAIL %s: %s\n' "${name}" "${what}"
  return 1
}
has()    { grep -q -- "$1" "$2"; }
hasnt()  { ! grep -q -- "$1" "$2"; }
count()  { [[ "$(grep -c -- "$1" "$2" || true)" -eq "$3" ]]; }
before() { # pattern-a pattern-b file: first a comes before first b
  local a b
  a="$(grep -n -m1 -- "$1" "$3" | cut -d: -f1)"; b="$(grep -n -m1 -- "$2" "$3" | cut -d: -f1)"
  [[ -n "${a}" && -n "${b}" && "${a}" -lt "${b}" ]]
}

# name release job after-apply want_rc [extra state: key=value ...]
setup() {
  local work="$1"; shift
  mkdir -p "${work}"
  : > "${work}/calls"
  echo "$1" > "${work}/release"
  echo "$2" > "${work}/job"
  echo "$3" > "${work}/after-apply"
  cp "${TMP}/render" "${work}/render"
}

run_body() { # work body [env...]
  local work="$1" body="$2"; shift 2
  set +e
  env "$@" FAKE_DIR="${work}" HOME="${work}" PATH="${HERE}/fake:${PATH}" KUBECONFIG=/fake/kubeconfig \
    bash -c "set -euo pipefail
source \"\$1/lib/aws-lab.sh\"
source \"\$1/lib/helm-release.sh\"
source \"\$2\"
${body}" _ "${SCRIPTS}" "${TMP}/functions.sh" > "${work}/out.txt" 2>&1
  local rc=$?
  set -e
  echo "${rc}" > "${work}/rc"
}

wallet_case() { # name release job after-apply want_rc checks-function [env...]
  local name="$1" release="$2" job="$3" after="$4" want_rc="$5" checks="$6"; shift 6
  local work="${TMP}/${name}" ok=1 rc
  setup "${work}" "${release}" "${job}" "${after}"
  [[ "${name}" == bad-render ]] && sed -i 's/^  name: db-init$/  name: db-init\n  namespace: other/' "${work}/render"
  [[ "${name}" == same-running ]] && echo 3 > "${work}/complete-after"
  run_body "${work}" 'wallet_install /chart/wallet /chart/wallet/values-eks.yaml' "$@"
  rc="$(cat "${work}/rc")"
  check "${name}" "exit ${want_rc} (got ${rc})" [ "${rc}" -eq "${want_rc}" ] || ok=0
  # Always: any install has both flags; any apply is server-side without validation.
  if has '^helm install' "${work}/calls"; then
    check "${name}" "install has --no-hooks" has '^helm install wallet /chart/wallet -n wallet -f /chart/wallet/values-eks.yaml --no-hooks .*--disable-openapi-validation' "${work}/calls" || ok=0
  fi
  if has '^kubectl apply' "${work}/calls"; then
    check "${name}" "apply is --server-side --validate=false" has '^kubectl apply --server-side .*--validate=false' "${work}/calls" || ok=0
  fi
  "${checks}" "${name}" "${work}" || ok=0
  if [[ "${ok}" -eq 1 ]]; then printf 'PASS %s\n' "${name}"; else printf 'FAIL %s\n' "${name}"; failed=1; sed 's/^/      | /' "${work}/out.txt"; sed 's/^/      calls: /' "${work}/calls"; fi
}

applied_ok() { # name work
  check "$1" "applied object has namespace wallet" has '^  namespace: wallet$' "$2/applied.yaml" \
  && check "$1" "applied object carries the render sha256" has "^    fyp.io/hook-render-sha256: \"${SHA}\"$" "$2/applied.yaml" \
  && check "$1" "applied object keeps the hook annotations" has '^    helm.sh/hook: pre-install,pre-upgrade$' "$2/applied.yaml"
}
template_ok() {
  check "$1" "template renders only the hook" has '^helm template wallet /chart/wallet -n wallet -f /chart/wallet/values-eks.yaml --show-only templates/db-init-job.yaml$' "$2/calls"
}

c_fresh() {
  template_ok "$1" "$2" && applied_ok "$1" "$2" \
  && check "$1" "apply before install" before '^kubectl apply' '^helm install' "$2/calls" \
  && check "$1" "one install" count '^helm install' "$2/calls" 1 \
  && check "$1" "no delete" hasnt '^kubectl delete' "$2/calls" \
  && check "$1" "log tail read" has '^kubectl -n wallet logs job/db-init --tail=10' "$2/calls"
}
c_deployed() {
  check "$1" "helm status only" count '^helm ' "$2/calls" 1 \
  && check "$1" "no kubectl call" hasnt '^kubectl' "$2/calls" \
  && check "$1" "skip message" has 'already deployed; skipping' "$2/out.txt"
}
c_release_failed() {
  check "$1" "no template" hasnt '^helm template' "$2/calls" \
  && check "$1" "no kubectl call" hasnt '^kubectl' "$2/calls" \
  && check "$1" "remove hint" has 'helm uninstall wallet -n wallet' "$2/out.txt"
}
c_same_complete() {
  template_ok "$1" "$2" \
  && check "$1" "no apply" hasnt '^kubectl apply' "$2/calls" \
  && check "$1" "no delete" hasnt '^kubectl delete' "$2/calls" \
  && check "$1" "install" count '^helm install' "$2/calls" 1 \
  && check "$1" "says not applied again" has 'not applied again' "$2/out.txt"
}
c_same_running() {
  c_same_complete "$1" "$2" \
  && check "$1" "waited once" count '^sleep 5$' "$2/calls" 1
}
c_other_complete() {
  applied_ok "$1" "$2" \
  && check "$1" "delete before apply" before '^kubectl -n wallet delete job db-init --wait=true' '^kubectl apply' "$2/calls" \
  && check "$1" "install" count '^helm install' "$2/calls" 1
}
stopped() { # name work reason-pattern
  check "$1" "no install" hasnt '^helm install' "$2/calls" \
  && check "$1" "reason printed" has "$3" "$2/out.txt" \
  && check "$1" "recovery commands printed" has 'kubectl -n wallet delete job db-init --wait=true; then rerun infra/scripts/bootstrap-eks.sh' "$2/out.txt"
}
c_other_running() { stopped "$1" "$2" 'from another render' && check "$1" "no apply" hasnt '^kubectl apply' "$2/calls"; }
c_job_failed()    { stopped "$1" "$2" 'has failed' && check "$1" "no apply" hasnt '^kubectl apply' "$2/calls"; }
c_apply_fails()   { stopped "$1" "$2" 'the db-init Job failed' && applied_ok "$1" "$2"; }
c_timeout()       { stopped "$1" "$2" 'did not complete within 0 s' && applied_ok "$1" "$2"; }
c_bad_render() {
  check "$1" "refused" has 'already sets metadata.namespace' "$2/out.txt" \
  && check "$1" "no kubectl call" hasnt '^kubectl' "$2/calls" \
  && check "$1" "no install" hasnt '^helm install' "$2/calls"
}

echo "wallet_install"
wallet_case fresh           absent   absent              complete 0 c_fresh
wallet_case deployed        deployed absent              complete 0 c_deployed
wallet_case release-failed  failed   absent              complete 1 c_release_failed
wallet_case same-complete   absent   "complete ${SHA}"   complete 0 c_same_complete
wallet_case same-running    absent   "running ${SHA}"    complete 0 c_same_running
wallet_case other-complete  absent   "complete ${OTHER}" complete 0 c_other_complete
wallet_case other-running   absent   "running ${OTHER}"  complete 1 c_other_running
wallet_case job-failed      absent   "failed ${SHA}"     complete 1 c_job_failed
wallet_case apply-fails-job absent   absent              failed   1 c_apply_fails
wallet_case timeout         absent   absent              running  1 c_timeout WALLET_HOOK_WAIT_S=0
wallet_case bad-render      absent   absent              complete 1 c_bad_render

echo "link_probe"
probe_case() { # name bytes delay rc want-pattern unwanted-pattern [error-text]
  local name="$1" work="${TMP}/probe-$1" ok=1
  setup "${work}" absent absent complete
  echo "$2" > "${work}/raw-bytes"; echo "$3" > "${work}/raw-delay"; echo "$4" > "${work}/raw-rc"
  [[ -z "${7:-}" ]] || echo "$7" > "${work}/raw-err"
  run_body "${work}" 'link_probe'
  check "${name}" "exit 0" [ "$(cat "${work}/rc")" -eq 0 ] || ok=0
  check "${name}" "request timeout 120 s" has '^kubectl get --raw /openapi/v3/api/v1 --request-timeout=120s$' "${work}/calls" || ok=0
  check "${name}" "prints '$5'" has "$5" "${work}/out.txt" || ok=0
  if [[ -n "$6" ]]; then check "${name}" "does not print '$6'" hasnt "$6" "${work}/out.txt" || ok=0; fi
  if [[ "${ok}" -eq 1 ]]; then printf 'PASS probe-%s: %s\n' "${name}" "$(head -n 1 "${work}/out.txt")"; else printf 'FAIL probe-%s\n' "${name}"; failed=1; sed 's/^/      | /' "${work}/out.txt"; fi
}
probe_case fast 2000000 0 0 'LINK PROBE: GET /openapi/v3/api/v1: 2000000 bytes in' 'LINK WARNING'
probe_case slow 50000   1 0 'LINK WARNING: .* is below 100 KB/s' ''
probe_case fail 0       0 1 'failed after .* advisory only, carrying on' 'below 13 KB/s' 'Unable to connect to the server: dial tcp: connect: connection refused'
probe_case timed-out 0  0 1 'LINK PROBE: below 13 KB/s (timed out after' 'failed after'
if grep -q 'LINK WARNING: below 100 KB/s' "${TMP}/probe-timed-out/out.txt"; then
  echo "PASS probe-timed-out: warning printed"
else
  echo "FAIL probe-timed-out: no warning"; failed=1
fi

if [[ "${failed}" -eq 0 ]]; then echo "WALLET-HOOK TESTS: PASS"; else echo "WALLET-HOOK TESTS: FAIL"; fi
exit "${failed}"
