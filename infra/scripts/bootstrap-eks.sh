#!/usr/bin/env bash
# Builds the phase 4 stack on the EKS cluster that eks-up.sh made (brief P5-S2
# 4.5). The user runs it in their own terminal.
#
#    1. checks: tools, lab_guard, the EKS kubeconfig, an EKS API server
#       (*.eks.amazonaws.com, correction 13);
#       FYP_TARGET=eks for every child script (D225); then the link probe
#       (brief P5-S3 Section 10 correction 30): one timed GET of about
#       1.6 MB, printed in KB/s, a warning below 100 KB/s or on a timeout
#       (correction 33.4), never a failure
#    2. check-eks-values.sh: the EKS values render the kind images (D223)
#    3. wait up to 180 s for 5 Ready nodes
#    4. namespace data + Patroni Secret             (create-secrets.sh)
#    5. Helm release data-layer: etcd + Patroni     (values-eks.yaml)
#    6. wait for one Patroni leader and two streaming replicas
#    7. namespace monitoring + Grafana Secret + postgres_exporter Secret
#       (create-exporter-secret.sh, D269, brief P6 correction 4), Helm
#       release observability
#    8. namespace experiment                        (eks_apply, D226)
#    9. namespace ingress (eks_apply) + Helm release traefik (plan 10.1,
#       D366): ClusterIP on the workload node, --skip-crds, reached only by
#       the tunnel (tunnel-up.sh eks installs the connector, not this script)
#   10. namespace wallet + wallet Secrets, Helm release db-routing
#   11. Helm release wallet (OQ64): the db-init hook rendered on its own and
#       applied through eks_apply, its Job waited for (600 s), then
#       helm install wallet --no-hooks (wallet_install below)
#   12. Helm release loadgen, --timeout 10m
#   13. Helm release control-plane, --timeout 10m (D266): mode log, threshold
#       1.0; cp-ctl.sh status must say so (cp_status_check below: a failed
#       status read is tried once more 10 s later, P6 correction 24.2)
#   14. Helm release demo-control: the Experiment Control API (plan 9.2);
#       skipped, and repeated at the end, while its digest is the placeholder
#   15. Chaos Mesh 2.8.8                            (chaos-mesh-install.sh, D240:
#       sha256-checked chart, render check, namespace through eks_apply,
#       install once, webhook check with a PodChaos that selects no pod)
#   16. freeze-kill.sh --check, then --drill, on one streaming Patroni replica
#       (brief P5-S3 P1, Section 10 correction 6): a real freeze and kill on
#       this cluster's nodes before any run; the replica restarts once
#   17. evidence snapshot                           (gate-snapshot.sh bootstrap-eks)
#   18. node record: docs/evidence/${EV_DIR_NAME}/nodes-<utc>.txt
#   19. link-probe.sh (brief P5-S3 Section 10 correction 34.5): the GET rate,
#       the exec rate on 1 and 4 streams, and the copy-out estimate per
#       candidate; advisory, never a failure
#   20. total time, the release check from the release Secrets' label table
#       (release_table_check in lib/helm-release.sh, D248; P5-S3 correction
#       53.2: never helm list -A), and the port-forward commands. Exit 0 only
#       when every release's highest revision is deployed; 1 when one is not;
#       2 when the table could not be read in 3 tries
#
# Every helm install passes
# --disable-openapi-validation (D222): helm would otherwise download the API
# server's OpenAPI schema on every install; the server still validates
# (fieldValidation=Strict). Releases are only ever installed, never upgraded
# (D176, D83): absent -> install, deployed -> skip, anything else -> stop with
# the inspect/remove hints. A second run installs nothing and changes no pod.
#
# Every step header carries the elapsed time on the wall clock and on the
# monotonic clock. The whole output, headers included, is also written to
# docs/evidence/${EV_DIR_NAME}/bootstrap-<utc>.txt. EV_DIR_NAME and EV_TAG
# come from FYP_EV_STEP in lib/aws-lab.sh and are exported to
# every child script (brief P5-S3 Section 10 corrections 4 and 12).
#
# Usage: infra/scripts/bootstrap-eks.sh
set -euo pipefail

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"
# shellcheck source=SCRIPTDIR/lib/helm-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/helm-release.sh"

[[ $# -eq 0 ]] || { echo "usage: $0" >&2; exit 2; }

CHARTS="${REPO_ROOT}/infra/charts"
MANIFESTS="${REPO_ROOT}/infra/manifests"
SCRIPTS="${REPO_ROOT}/infra/scripts"
INGRESS="${REPO_ROOT}/infra/ingress"
# Traefik chart 42.3.2 (appVersion v3.7.17), pinned by OCI manifest digest
# (not the .tgz sha256; the two differ) (D199). The same line as in
# bootstrap-local.sh; check-eks-values.sh refuses an install when they differ.
readonly TRAEFIK_CHART="oci://ghcr.io/traefik/helm/traefik@sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d"
export EV_DIR_NAME EV_TAG
EV_DIR="${REPO_ROOT}/docs/evidence/${EV_DIR_NAME:-p5-s2}"
PATRONI_WAIT_SECONDS=600
STAMP="$(utc_stamp)"
mkdir -p "${EV_DIR}"
LOG="${EV_DIR}/bootstrap-${STAMP}.txt"
exec > >(tee "${LOG}") 2>&1

# gate-snapshot.sh writes under docs/evidence relative to the working directory.
cd "${REPO_ROOT}"

W0="$(wall_s)"; T0="$(mono_ns)"
W_STEP="${W0}"; T_STEP="${T0}"
# Header: step title, then elapsed since the start and the step's own start.
estep() { # title
  local w t
  w="$(wall_s)"; t="$(mono_ns)"
  if [[ "${W_STEP}" != "${W0}" ]]; then
    printf '    (previous step: %s s wall, %s s monotonic)\n' "$(wsecs "${W_STEP}" "${w}")" "$(secs "${T_STEP}" "${t}")"
  fi
  W_STEP="${w}"; T_STEP="${t}"
  step "$* [+$(wsecs "${W0}" "${w}") s wall, +$(secs "${T0}" "${t}") s monotonic, $(date -u +%FT%TZ)]"
}

# >>> wallet-hook functions (tests/wallet-hook/run.sh extracts this block)
#
# link_probe (brief P5-S3 Section 10 correction 30). One timed GET of
# /openapi/v3/api/v1 (about 1.6 MB of payload) with a 120 s request timeout.
# Advisory only: it prints, never fails. The API server sends /openapi/v3
# documents uncompressed even when the client asks for gzip (kind sandbox,
# 23 Nov: 1,591,581 B either way; /openapi/v2 shrinks 10x under gzip), so the
# byte count is what crossed the link, and the path is the one helm's schema
# validation reads (KB = 1000 B).
LINK_PROBE_PATH=/openapi/v3/api/v1
LINK_PROBE_WARN_KBPS=100
link_probe() {
  local out t0 t1 s bytes kbps
  out="$(mktemp)" || { echo "LINK PROBE: skipped (mktemp failed); advisory only"; return 0; }
  t0="$(mono_ns)"
  if kubectl get --raw "${LINK_PROBE_PATH}" --request-timeout=120s > "${out}" 2> "${out}.err"; then
    t1="$(mono_ns)"
    bytes="$(wc -c < "${out}" | tr -d ' ')"
    s="$(python3 -I -c 'import sys; print(f"{(int(sys.argv[2]) - int(sys.argv[1])) / 1e9:.2f}")' "${t0}" "${t1}")"
    kbps="$(python3 -I -c 'import sys; b, s = int(sys.argv[1]), float(sys.argv[2]); print(f"{b / 1000 / max(s, 0.01):.1f}")' "${bytes}" "${s}")"
    printf 'LINK PROBE: GET %s: %s bytes in %s s monotonic = %s KB/s\n' "${LINK_PROBE_PATH}" "${bytes}" "${s}" "${kbps}"
    if python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) < float(sys.argv[2]) else 1)' "${kbps}" "${LINK_PROBE_WARN_KBPS}"; then
      printf 'LINK WARNING: %s KB/s is below %s KB/s. Copy-outs (chunked kubectl exec), log reads and prom-export.sh will be slow; leave extra time before eks-down.sh.\n' "${kbps}" "${LINK_PROBE_WARN_KBPS}"
    fi
  else
    t1="$(mono_ns)"
    s="$(secs "${t0}" "${t1}")"
    # At its 120 s request timeout: 1.6 MB did not arrive in 120 s, so the
    # rate is below 13 KB/s (correction 33.4).
    if grep -qiE 'timeout|deadline exceeded|timed out' "${out}.err" \
       || python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) >= 115 else 1)' "${s}"; then
      printf 'LINK PROBE: below 13 KB/s (timed out after %s s monotonic: GET %s, %s)\n' \
        "${s}" "${LINK_PROBE_PATH}" "$(head -n 1 "${out}.err")"
      printf 'LINK WARNING: below %s KB/s. Copy-outs (chunked kubectl exec), log reads and prom-export.sh will be slow; leave extra time before eks-down.sh.\n' "${LINK_PROBE_WARN_KBPS}"
    else
      printf 'LINK PROBE: GET %s failed after %s s monotonic (%s); advisory only, carrying on\n' \
        "${LINK_PROBE_PATH}" "${s}" "$(head -n 1 "${out}.err")"
      printf 'LINK WARNING: the link may be slow or the API server busy. Copy-outs, log reads and exports may be slow.\n'
    fi
  fi
  rm -f -- "${out}" "${out}.err"
  return 0
}

# wallet_install (OQ64). Helm 4.2.2 builds every hook with schema validation
# forced on (pkg/action/hooks.go:84, Build(..., true)), whatever
# --disable-openapi-validation says, so the db-init pre-install hook made
# helm download the API server's OpenAPI schema (32 s client timeout), and on
# 23 Nov that download timed out. So the hook is applied here instead:
#   1. release deployed: skip everything (D176); failed or pending: stop
#      (needs_install);
#   2. render only the hook: helm template wallet <chart> -n wallet
#      -f values-eks.yaml --show-only templates/db-init-job.yaml (offline;
#      no template reads .Capabilities or lookup, so the render equals the
#      one helm install would make), and stamp it with the render's sha256
#      in annotation fyp.io/hook-render-sha256;
#   3. a db-init Job already there:
#        same render, Complete -> not applied again;
#        same render, running  -> waited for;
#        Failed (any render)   -> stop with the recovery commands;
#        other render, Complete -> deleted first (the hook's delete policy,
#          before-hook-creation, did the same), then applied;
#        other render, running  -> stop with the recovery commands;
#   4. eks_apply (server-side, --validate=false: no schema download), then
#      wait up to WALLET_HOOK_WAIT_S (600 s; the first wallet image pull goes
#      through the NAT gateway) for Complete; Failed or timeout -> stop;
#   5. helm install wallet --no-hooks --disable-openapi-validation.
# Clean-up after success is what before-hook-creation gave: the completed Job
# and its log stay (exit check 1's evidence; the chart never sets
# hook-succeeded) until the next creation replaces it. The Job is not in the
# release, so helm uninstall leaves it, as it left hook objects before.
WALLET_HOOK_TEMPLATE=templates/db-init-job.yaml
WALLET_HOOK_ANNOTATION=fyp.io/hook-render-sha256
: "${WALLET_HOOK_WAIT_S:=600}"

wallet_hook_recovery() { # reason
  printf 'ERROR: %s\n' "$1" >&2
  printf '  Inspect:  KUBECONFIG=%s kubectl -n wallet describe job db-init; KUBECONFIG=%s kubectl -n wallet logs job/db-init\n' \
    "${KUBECONFIG:-}" "${KUBECONFIG:-}" >&2
  printf '  Retry, once the cause is fixed:  KUBECONFIG=%s kubectl -n wallet delete job db-init --wait=true; then rerun infra/scripts/bootstrap-eks.sh\n' \
    "${KUBECONFIG:-}" >&2
  exit 1
}

# Prints `absent`, or `<state> <sha>` for the live db-init Job, where state is
# complete, failed or running and sha is the annotation (or `-`).
wallet_hook_job() {
  local json
  json="$(kubectl -n wallet get job db-init -o json --ignore-not-found)" \
    || { printf 'ERROR: could not read job wallet/db-init\n' >&2; exit 1; }
  if [[ -z "${json}" ]]; then echo absent; return 0; fi
  jq -r --arg a "${WALLET_HOOK_ANNOTATION}" '
    ([.status.conditions[]? | select(.status == "True") | .type]) as $c
    | (if ($c | index("Complete")) then "complete"
       elif ($c | index("Failed")) then "failed"
       else "running" end)
      + " " + (.metadata.annotations[$a] // "-")' <<< "${json}"
}

wallet_install() { # chart values
  local chart="$1" values="$2" render stamped sha live state live_sha deadline n
  needs_install wallet wallet || return 0

  render="$(helm template wallet "${chart}" -n wallet -f "${values}" --show-only "${WALLET_HOOK_TEMPLATE}")" \
    || die "helm template of ${WALLET_HOOK_TEMPLATE} failed; nothing applied"
  # The render must be the one Job, with one metadata.annotations map.
  if ! { [[ "$(grep -c '^kind: Job$' <<< "${render}")" -eq 1 ]] \
         && grep -q '^  name: db-init$' <<< "${render}" \
         && grep -q '^    helm.sh/hook: pre-install' <<< "${render}"; }; then
    die "the ${WALLET_HOOK_TEMPLATE} render is not the one db-init hook Job; nothing applied"
  fi
  n="$(grep -c '^  annotations:$' <<< "${render}")"
  [[ "${n}" -eq 1 ]] || die "the db-init render has ${n} metadata.annotations maps, not 1; nothing applied"
  # helm sets no metadata.namespace in this chart; eks_apply has no -n, so the
  # namespace is written into the object (a render that sets one is refused).
  ! grep -q '^  namespace:' <<< "${render}" \
    || die "the db-init render already sets metadata.namespace; nothing applied"
  sha="$(sha256sum <<< "${render}" | cut -c1-64)"
  stamped="$(awk -v line="    ${WALLET_HOOK_ANNOTATION}: \"${sha}\"" '
    { print }
    /^  name: db-init$/ && !ns   { print "  namespace: wallet"; ns = 1 }
    /^  annotations:$/  && !done { print line; done = 1 }' <<< "${render}")"
  echo "db-init hook rendered: ${WALLET_HOOK_TEMPLATE}, sha256 ${sha}"

  live="$(wallet_hook_job)"
  state="${live%% *}"; live_sha="${live#* }"
  case "${state}" in
    absent)
      echo "db-init Job: absent; applying" ;;
    failed)
      wallet_hook_recovery "a db-init Job in namespace wallet has failed (render ${live_sha}); nothing applied or installed" ;;
    complete|running)
      if [[ "${live_sha}" == "${sha}" ]]; then
        echo "db-init Job from this render already present (${state}); not applied again"
      elif [[ "${state}" == complete ]]; then
        echo "db-init Job from another render (${live_sha}) is complete; deleting it first (before-hook-creation)"
        kubectl -n wallet delete job db-init --wait=true --timeout=120s
        state=absent
      else
        wallet_hook_recovery "a db-init Job from another render (${live_sha}) is still running; nothing applied or installed"
      fi ;;
    *) die "unexpected db-init Job state: ${live}" ;;
  esac
  if [[ "${state}" == absent ]]; then
    eks_apply - <<< "${stamped}"
  fi

  deadline=$(( $(mono_ns) + WALLET_HOOK_WAIT_S * 1000000000 ))
  while :; do
    live="$(wallet_hook_job)"
    state="${live%% *}"
    case "${state}" in
      complete) break ;;
      failed) wallet_hook_recovery "the db-init Job failed; the wallet release was not installed" ;;
      absent) die "the db-init Job disappeared while waiting for it" ;;
    esac
    (( $(mono_ns) < deadline )) \
      || wallet_hook_recovery "the db-init Job did not complete within ${WALLET_HOOK_WAIT_S} s; the wallet release was not installed"
    echo "db-init Job: ${state}; checking again in 5 s"
    sleep 5
  done
  echo "db-init Job: complete. Last lines of its log:"
  kubectl -n wallet logs job/db-init --tail=10 || echo "(log not readable; the Job completed)"

  helm install wallet "${chart}" -n wallet -f "${values}" \
    --no-hooks --timeout 10m --disable-openapi-validation
}
# <<< wallet-hook functions

# >>> cp-status functions (tests/cp-status/run.sh extracts this block)
#
# cp_status_check (step 13; P6 readiness 7.4, brief P6 Section 10 correction
# 24.2). cp-ctl.sh status is one kubectl exec, and on EKS an exec can take 4 to
# 14 s to start (correction 14), so a first failure right after the rollout
# gets one more try, CP_STATUS_RETRY_SECONDS later. The mode check applies to
# the try that succeeded: anything but mode log stops the bootstrap. Two
# failures stop it too. Prints which try succeeded.
CP_STATUS_RETRY_SECONDS=10
cp_status_check() { # path to cp-ctl.sh
  local ctl="$1" out="" try rc
  for try in 1 2; do
    rc=0
    out="$("${ctl}" status)" || rc=$?
    if [[ "${rc}" -eq 0 ]]; then
      echo "cp-ctl.sh status: try ${try} of 2 succeeded"
      echo "control plane: $(jq -c '.body | {mode, threshold, armed, params_id: .params.params_id}' <<< "${out}")"
      [[ "$(jq -r '.body.mode' <<< "${out}")" == log ]] || die "the control plane is not in mode log after the install"
      return 0
    fi
    echo "cp-ctl.sh status: try ${try} of 2 failed (exit ${rc})${out:+: ${out}}"
    if [[ "${try}" -eq 1 ]]; then
      echo "waiting ${CP_STATUS_RETRY_SECONDS} s before the second try"
      sleep "${CP_STATUS_RETRY_SECONDS}"
    fi
  done
  die "cp-ctl.sh status failed on both tries (last exit ${rc})"
}
# <<< cp-status functions

# ---------------------------------------------------------------- 1. checks
estep "1/20 Checks"
need_tools aws kubectl helm jq python3 openssl git
lab_guard
use_eks_kubeconfig
export FYP_TARGET=eks
require_eks_context
link_probe
echo "Evidence: ${LOG#"${REPO_ROOT}/"}"

# ---------------------------------------------------------------- 2. values
estep "2/20 check-eks-values.sh"
"${SCRIPTS}/check-eks-values.sh" > "${EV_DIR}/check-eks-values-${STAMP}.txt" \
  || { cat "${EV_DIR}/check-eks-values-${STAMP}.txt"; die "check-eks-values.sh failed; nothing installed"; }
grep -E '^(== |IMAGES:|CHART:|CHECK-EKS-VALUES:)' "${EV_DIR}/check-eks-values-${STAMP}.txt"

# ---------------------------------------------------------------- 3. nodes
estep "3/20 Waiting up to 180 s for 5 Ready nodes"
deadline=$(( $(mono_ns) + 180 * 1000000000 ))
while :; do
  ready="$(kubectl get nodes -o json | jq '[.items[] | select(any(.status.conditions[]; .type == "Ready" and .status == "True"))] | length')" || ready=0
  [[ "${ready}" -ge 5 ]] && break
  (( $(mono_ns) < deadline )) || die "only ${ready} Ready nodes after 180 s"
  echo "${ready} Ready nodes; retrying in 5 s"
  sleep 5
done
kubectl get nodes -L fyp.io/role -L topology.kubernetes.io/zone

# ---------------------------------------------------------------- 4. data secret
estep "4/20 Namespace 'data' and Patroni Secret"
"${SCRIPTS}/create-secrets.sh"

# ---------------------------------------------------------------- 5. data-layer
estep "5/20 Helm release 'data-layer'"
# Never upgraded: any data-layer upgrade rolls the Patroni pods (D83).
if needs_install data-layer data; then
  helm install data-layer "${CHARTS}/data-layer" -n data \
    -f "${CHARTS}/data-layer/values-eks.yaml" --disable-openapi-validation
fi

# ---------------------------------------------------------------- 6. Patroni
estep "6/20 Waiting for etcd and Patroni"
kubectl -n data rollout status statefulset/etcd --timeout=300s
kubectl -n data rollout status statefulset/patroni --timeout="${PATRONI_WAIT_SECONDS}s"
# As bootstrap-local.sh:127-148: ask Patroni (REST /cluster through the API
# server) until it reports one leader and two streaming replicas.
deadline=$(( $(mono_ns) + PATRONI_WAIT_SECONDS * 1000000000 ))
while :; do
  leaders=0; streaming=0
  for pod in patroni-0 patroni-1 patroni-2; do
    if json="$(kubectl get --raw "/api/v1/namespaces/data/pods/${pod}:8008/proxy/cluster" 2>/dev/null)"; then
      leaders="$(jq '[.members[] | select(.role == "leader")] | length' <<< "${json}")"
      streaming="$(jq '[.members[] | select(.state == "streaming")] | length' <<< "${json}")"
      break
    fi
  done
  if [[ "${leaders}" -eq 1 && "${streaming}" -eq 2 ]]; then
    echo "Patroni: 1 leader, 2 streaming replicas."
    break
  fi
  (( $(mono_ns) < deadline )) || die "Patroni not healthy after ${PATRONI_WAIT_SECONDS}s (leaders=${leaders}, streaming=${streaming})"
  echo "Patroni not ready yet (leaders=${leaders}, streaming=${streaming}); retrying in 5 s"
  sleep 5
done

# ---------------------------------------------------------------- 7. observability
estep "7/20 Namespace 'monitoring', Grafana Secret, Helm release 'observability'"
"${SCRIPTS}/create-grafana-secret.sh"
# Before the observability install, so postgres-exporter starts with its
# Secret (brief P6 correction 4). FYP_TARGET=eks is exported above.
"${SCRIPTS}/create-exporter-secret.sh"
if needs_install observability monitoring; then
  helm install observability "${CHARTS}/observability" -n monitoring \
    -f "${CHARTS}/observability/values-eks.yaml" --disable-openapi-validation
fi
kubectl -n monitoring rollout status statefulset/prometheus --timeout=300s
kubectl -n monitoring rollout status deployment/grafana --timeout=300s
kubectl -n monitoring rollout status deployment/postgres-exporter --timeout=300s

# ---------------------------------------------------------------- 8. experiment
estep "8/20 Namespace 'experiment'"
eks_apply "${MANIFESTS}/namespace-experiment.yaml"

# ---------------------------------------------------------------- 9. ingress
estep "9/20 Namespace 'ingress' and Helm release 'traefik'"
# Plan 10.1 (D366). The namespace through eks_apply, as experiment in step 8.
# --skip-crds: only the Ingress provider is on (D199). The EKS layer replaces
# the kind one: no host port, ClusterIP, the workload node. Never upgraded
# here (D176). eks-down.sh uninstalls it with every other release.
eks_apply "${MANIFESTS}/namespace-ingress.yaml"
if needs_install traefik ingress; then
  helm install traefik "${TRAEFIK_CHART}" -n ingress --skip-crds \
    -f "${INGRESS}/traefik-values.yaml" \
    -f "${INGRESS}/traefik-values-eks.yaml" --timeout 5m --disable-openapi-validation
fi
kubectl -n ingress rollout status deployment/traefik --timeout=300s

# ---------------------------------------------------------------- 10. db-routing
estep "10/20 Namespace 'wallet', wallet Secrets, Helm release 'db-routing'"
"${SCRIPTS}/create-wallet-secrets.sh"
if needs_install db-routing data; then
  helm install db-routing "${CHARTS}/db-routing" -n data \
    -f "${CHARTS}/db-routing/values-eks.yaml" --disable-openapi-validation
fi
kubectl -n data rollout status deployment/haproxy --timeout=300s
kubectl -n data rollout status deployment/pgbouncer --timeout=300s

# ---------------------------------------------------------------- 11. wallet
estep "11/20 Helm release 'wallet' (db-init through eks_apply, OQ64)"
# db-init still runs first (D172), but as a Job this script applies and waits
# for, not as a helm hook: see wallet_install above.
wallet_install "${CHARTS}/wallet" "${CHARTS}/wallet/values-eks.yaml"
for deploy in account transaction query notification; do
  kubectl -n wallet rollout status "deployment/${deploy}" --timeout=600s
done

# ---------------------------------------------------------------- 12. loadgen
estep "12/20 Helm release 'loadgen'"
# Never upgraded here: an upgrade restarts loadgen-0 and would end a run.
if needs_install loadgen experiment; then
  helm install loadgen "${CHARTS}/loadgen" -n experiment \
    -f "${CHARTS}/loadgen/values-eks.yaml" --timeout 10m --disable-openapi-validation
fi
kubectl -n experiment rollout status statefulset/loadgen --timeout=600s

# ---------------------------------------------------------------- 13. control plane
estep "13/20 Helm release 'control-plane'"
# Never upgraded here (D176); a parameter change is a deliberate, approved
# helm upgrade (brief P6 correction 8).
if needs_install control-plane experiment; then
  helm install control-plane "${CHARTS}/control-plane" -n experiment \
    -f "${CHARTS}/control-plane/values-eks.yaml" --timeout 10m --disable-openapi-validation
fi
kubectl -n experiment rollout status statefulset/control-plane --timeout=600s
cp_status_check "${SCRIPTS}/cp-ctl.sh"

# ---------------------------------------------------------------- 14. demo-control
estep "14/20 Helm release 'demo-control'"
# >>> demo-control functions (package A5; infra/demo/tests/test_bootstrap_step.py cuts this block out)
# demo_control_step <apply-fn> <manifests-dir> <chart-dir> <values-file> <rollout-timeout> [helm install args...]
# Release demo-control (plan 9.2), after the Load Generator and the control
# plane. While <values-file> still holds the all-zero placeholder digest it
# installs nothing and sets DEMO_CONTROL_SKIPPED, which the closing summary
# repeats. Otherwise it applies namespace-chaos-mesh.yaml first (the chart has
# a Role in chaos-mesh, and on EKS Chaos Mesh comes later, at step 15;
# chaos-mesh-install.sh applies the same manifest again, which changes
# nothing), installs the release once (never upgraded here, D176) and waits
# for the rollout. The pod's recovery check reports blocked until Chaos Mesh
# and the rest of the cluster are ready, then clears within 30 s.
DEMO_CONTROL_SKIPPED=""
demo_control_step() {
  local apply_fn="$1" manifests="$2" chart="$3" values="$4" rollout="$5"
  shift 5
  if grep -Eq '^[[:space:]]+digest:[[:space:]]+sha256:0{64}[[:space:]]*$' "${values}"; then
    DEMO_CONTROL_SKIPPED="SKIPPED: demo-control image digest is the placeholder; pin it first"
    echo "${DEMO_CONTROL_SKIPPED}"
    return 0
  fi
  "${apply_fn}" "${manifests}/namespace-chaos-mesh.yaml"
  if needs_install demo-control experiment; then
    helm install demo-control "${chart}" -n experiment -f "${values}" "$@"
  fi
  kubectl -n experiment rollout status deployment/demo-control --timeout="${rollout}"
}
# shellcheck disable=SC2317  # the kind apply function; unused in bootstrap-eks.sh (the block is the same in both)
demo_control_kubectl_apply() { kubectl apply -f "$1"; }
# <<< demo-control functions
demo_control_step eks_apply "${MANIFESTS}" "${CHARTS}/demo-control" "${CHARTS}/demo-control/values-eks.yaml" 600s \
  --timeout 10m --disable-openapi-validation

# ---------------------------------------------------------------- 15. Chaos Mesh
estep "15/20 Chaos Mesh (chaos-mesh-install.sh)"
FYP_TARGET=eks "${SCRIPTS}/chaos-mesh-install.sh"

# ---------------------------------------------------------------- 16. freeze-kill check and drill
estep "16/20 freeze-kill.sh --check and --drill on one Patroni replica"
# A streaming replica from Patroni /cluster (any member answers). The drill
# freezes it, kills it 5 s later and waits until it streams again; never the
# leader (freeze-kill.sh refuses it).
REPLICA=""
for pod in patroni-0 patroni-1 patroni-2; do
  if json="$(kubectl get --raw "/api/v1/namespaces/data/pods/${pod}:8008/proxy/cluster" 2>/dev/null)"; then
    REPLICA="$(jq -r '[.members[] | select(.role != "leader" and .state == "streaming") | .name][0] // ""' <<< "${json}")"
    break
  fi
done
[[ -n "${REPLICA}" ]] || die "no streaming Patroni replica for the freeze-kill check"
echo "replica: ${REPLICA}"
"${SCRIPTS}/freeze-kill.sh" --check "${REPLICA}" || die "freeze-kill.sh --check ${REPLICA} failed: no fault can be issued on this cluster"
"${SCRIPTS}/freeze-kill.sh" --drill "${REPLICA}" || die "freeze-kill.sh --drill ${REPLICA} failed (if a container is left frozen: freeze-kill.sh --kill-frozen ${REPLICA}, never a thaw)"

# ---------------------------------------------------------------- 17. snapshot
estep "17/20 Evidence snapshot"
"${SCRIPTS}/gate-snapshot.sh" bootstrap-eks

# ---------------------------------------------------------------- 18. node record
estep "18/20 Node record"
NODES_OUT="${EV_DIR}/nodes-${STAMP}.txt"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
kubectl get nodes -o json > "${WORK}/nodes.json"
kubectl describe nodes > "${WORK}/describe.txt"
kubectl get pods -A -o wide --sort-by=.spec.nodeName > "${WORK}/pods.txt"
kubectl version -o json > "${WORK}/version.json"
python3 -I - "${WORK}/nodes.json" "${WORK}/describe.txt" > "${NODES_OUT}" <<'PY'
import json, re, sys

nodes = json.load(open(sys.argv[1], encoding="utf-8"))["items"]
# "Allocated resources" block per node from `kubectl describe nodes`.
blocks, name, cur = {}, None, None
for line in open(sys.argv[2], encoding="utf-8"):
    m = re.match(r"^Name:\s+(\S+)", line)
    if m:
        name, cur = m.group(1), None
        continue
    if line.startswith("Allocated resources:"):
        cur = blocks.setdefault(name, [])
        continue
    if cur is not None:
        if line.strip() == "" or re.match(r"^\S", line):
            cur = None
        else:
            cur.append(line.rstrip("\n"))
print(f"# node record, {len(nodes)} nodes")
for n in sorted(nodes, key=lambda x: (x["metadata"]["labels"].get("fyp.io/role", ""), x["metadata"]["name"])):
    lab = n["metadata"]["labels"]
    info = n["status"]["nodeInfo"]
    print(f"\n== {n['metadata']['name']}")
    print(f"role {lab.get('fyp.io/role', '-')}  zone {lab.get('topology.kubernetes.io/zone', '-')}  "
          f"instance type {lab.get('node.kubernetes.io/instance-type', '-')}  arch {lab.get('kubernetes.io/arch', '-')}")
    print("allocatable " + json.dumps(n["status"].get("allocatable", {}), sort_keys=True))
    print("nodeInfo kubelet {kubeletVersion}, OS image {osImage}, kernel {kernelVersion}, runtime {containerRuntimeVersion}".format(**info))
    for k in sorted(lab):
        if k.startswith("eks.amazonaws.com/"):
            print(f"label {k}={lab[k]}")
    print("Allocated resources:")
    for line in blocks.get(n["metadata"]["name"], ["  (not found in kubectl describe)"]):
        print(line)
PY
{ echo; echo "== pods (kubectl get pods -A -o wide)"; cat "${WORK}/pods.txt"
  echo; echo "== kubectl version -o json"; cat "${WORK}/version.json"; } >> "${NODES_OUT}"
grep -E '^(== |role |label eks.amazonaws.com/nodegroup=)' "${NODES_OUT}" | grep -v '^== pods\|^== kubectl' || true
echo "Node record: ${NODES_OUT#"${REPO_ROOT}/"}"

# ---------------------------------------------------------------- 19. link probe
estep "19/20 Link probe (link-probe.sh, advisory)"
# The GET rate and the exec rate (1 stream, 4 at once) with the copy-out
# estimate per candidate (correction 34.5). Advisory: never fails the bootstrap.
"${SCRIPTS}/link-probe.sh" || echo "link-probe.sh exit $? (advisory only, carrying on)"

# ---------------------------------------------------------------- 20. done
estep "20/20 Done"
echo "Total: $(wsecs "${W0}" "$(wall_s)") s wall, $(secs "${T0}" "$(mono_ns)") s monotonic"
# Correction 53.2: the label table (3 reads, 10 s apart), never helm list -A.
RELEASES_RC=0
release_table_check || RELEASES_RC=$?
cat <<'EOF'

To open the dashboards (each in its own terminal):
  KUBECONFIG=$HOME/.kube/fyp-eks kubectl -n monitoring port-forward svc/grafana 3000:3000      # http://localhost:3000
  KUBECONFIG=$HOME/.kube/fyp-eks kubectl -n monitoring port-forward svc/prometheus 9090:9090   # http://localhost:9090/targets
Grafana admin password:
  KUBECONFIG=$HOME/.kube/fyp-eks kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
Run the phase 4 scripts against EKS only through infra/scripts/eks-run.sh.
The public hostnames (plan 10.2): infra/scripts/demo-key.sh new, then
  infra/scripts/tunnel-up.sh eks; tunnel-down.sh eks before eks-down.sh.
Patroni starts at its default timing (C0, nothing in the DCS): apply a
candidate with eks-run.sh patroni-config.sh <C0|C1|C2|C3> before any run.
EOF
[[ -z "${DEMO_CONTROL_SKIPPED}" ]] || printf '\n%s\n' "${DEMO_CONTROL_SKIPPED}"
if [[ "${RELEASES_RC}" -ne 0 ]]; then
  echo "ERROR: release check failed (exit ${RELEASES_RC}, see RELEASES above)" >&2
fi
exit "${RELEASES_RC}"
