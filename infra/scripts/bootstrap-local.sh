#!/usr/bin/env bash
# Builds the whole local stack on kind, from nothing or from a half-finished run.
#
#   1. kind cluster `fyp` from infra/local/kind-fyp.yaml (D59, D60)
#   2. namespace `data` + Patroni Secret       (create-secrets.sh, D78, D79)
#   3. Helm release `data-layer`: etcd + Patroni (D64)
#   4. wait for one Patroni leader and two streaming replicas
#   5. namespace `monitoring` + Grafana Secret (create-grafana-secret.sh) and
#      the postgres_exporter Secret (create-exporter-secret.sh, D269)
#   6. Helm release `observability`: Prometheus + Grafana + postgres_exporter (D91, D269)
#   7. namespace `ingress` + Helm release `traefik`: ingress controller (D199, D200)
#   8. namespace `experiment`                  (D132)
#   9. namespace `wallet` + wallet Secrets     (create-wallet-secrets.sh, D127)
#  10. Helm release `db-routing`: HAProxy + PgBouncer (D105, D107)
#  11. Helm release `wallet`: Account, Transaction, Query, Notification,
#      suspended db-reset CronJob, Ingress; db-init hook (D172, D175, D205)
#  12. Helm release `loadgen`: Load Generator StatefulSet + L1 Ingress (D180, D201)
#  13. Helm release `control-plane`: the predictive control plane (D266), mode log
#  14. Helm release `demo-control`: the Experiment Control API (plan 9.2);
#      skipped, and repeated at the end, while its digest is the placeholder
#  15. evidence snapshot                       (gate-snapshot.sh, D85)
#
# Idempotent: every step skips what already exists. Helm releases are only
# ever INSTALLED, never upgraded, so re-running this can never roll the
# Patroni pods and cause a failover (D83). Change a release on purpose,
# with `helm upgrade`, never through this script.
#
# Release state (D176): before each install the script reads the release's
# state. Absent: install. `deployed`: skip. Anything else (`failed`,
# `pending-install`, `pending-upgrade`, ...): stop, and print how to inspect
# and remove it. This script never uninstalls anything itself.
#
# Every command here targets the kind cluster through a private kubeconfig,
# whatever your current kubectl context is (for example an EKS context later).
#
# Usage (from anywhere inside the repo):
#   infra/scripts/bootstrap-local.sh
set -euo pipefail

CLUSTER="fyp"
REPO_ROOT="$(git rev-parse --show-toplevel)"
KIND_CONFIG="${REPO_ROOT}/infra/local/kind-fyp.yaml"
DATA_CHART="${REPO_ROOT}/infra/charts/data-layer"
OBS_CHART="${REPO_ROOT}/infra/charts/observability"
ROUTING_CHART="${REPO_ROOT}/infra/charts/db-routing"
WALLET_CHART="${REPO_ROOT}/infra/charts/wallet"
LOADGEN_CHART="${REPO_ROOT}/infra/charts/loadgen"
CP_CHART="${REPO_ROOT}/infra/charts/control-plane"
MANIFESTS="${REPO_ROOT}/infra/manifests"
SCRIPTS="${REPO_ROOT}/infra/scripts"
# Traefik chart 42.3.2 (appVersion v3.7.17), pinned by OCI manifest digest
# (not the .tgz sha256; the two differ) (D199).
readonly TRAEFIK_CHART="oci://ghcr.io/traefik/helm/traefik@sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d"
PATRONI_WAIT_SECONDS=600

step() { printf '\n==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# Prints a release's state: `absent`, or `.info.status` from `helm status -o json`
# (`deployed`, `failed`, `pending-install`, ...). Any other helm error stops
# the script, so an unreachable cluster is never mistaken for "not installed".
release_state() { # name namespace
  local out
  if out="$(helm status "$1" -n "$2" -o json 2>&1)"; then
    jq -r '.info.status' <<< "${out}"
  elif grep -q 'release: not found' <<< "${out}"; then
    echo absent
  else
    die "could not read the state of release $1 in namespace $2: ${out}"
  fi
}

# Installs a release when absent, skips it when deployed, stops otherwise (D176).
# Returns 0 when the caller should install, 1 when it should skip.
needs_install() { # name namespace
  local state
  # release_state runs in a subshell, so its die only ends that subshell.
  state="$(release_state "$1" "$2")" || exit 1
  case "${state}" in
    absent)   return 0 ;;
    deployed) echo "Release $1 already deployed; skipping (never upgraded here; use helm upgrade on purpose)."; return 1 ;;
    *)
      printf 'ERROR: release %s in namespace %s is in state "%s", not deployed.\n' "$1" "$2" "${state}" >&2
      printf '  Inspect it:  helm status %s -n %s; helm history %s -n %s\n' "$1" "$2" "$1" "$2" >&2
      printf '  Remove it, if you decide to (this script never does):  helm uninstall %s -n %s\n' "$1" "$2" >&2
      exit 1 ;;
  esac
}

# ---------------------------------------------------------------- 0. checks
step "Checking tools"
for tool in docker kind kubectl helm openssl git jq; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop first."

# ---------------------------------------------------------------- 1. cluster
step "1/15 kind cluster '${CLUSTER}'"
if kind get clusters 2>/dev/null | grep -qx "${CLUSTER}"; then
  echo "Cluster '${CLUSTER}' already exists; skipping create."
else
  kind create cluster --config "${KIND_CONFIG}" --wait 180s
fi

# Private kubeconfig for this run only. Child scripts inherit KUBECONFIG, so
# they also hit kind, and your own current context is never changed.
KUBECONFIG_TMP="$(mktemp)"
trap 'rm -f "${KUBECONFIG_TMP}"' EXIT
kind get kubeconfig --name "${CLUSTER}" > "${KUBECONFIG_TMP}"
export KUBECONFIG="${KUBECONFIG_TMP}"
echo "Using context: $(kubectl config current-context)"

kubectl wait --for=condition=Ready nodes --all --timeout=180s

# ---------------------------------------------------------------- 2. data secret
step "2/15 Namespace 'data' and Patroni Secret"
"${SCRIPTS}/create-secrets.sh"

# ---------------------------------------------------------------- 3. data-layer
step "3/15 Helm release 'data-layer'"
# Never upgraded here: any data-layer upgrade rolls the Patroni pods (D83).
if needs_install data-layer data; then
  helm install data-layer "${DATA_CHART}" -n data \
    -f "${DATA_CHART}/values-local.yaml"
fi

# ---------------------------------------------------------------- 4. wait for Patroni
step "4/15 Waiting for etcd and Patroni"
kubectl -n data rollout status statefulset/etcd --timeout=300s
kubectl -n data rollout status statefulset/patroni --timeout="${PATRONI_WAIT_SECONDS}s"

# Ask Patroni itself (REST /cluster, through the API server) until it reports
# one leader and two streaming replicas. Tries each pod, since any member answers.
deadline=$(( SECONDS + PATRONI_WAIT_SECONDS ))
while :; do
  leaders=0; streaming=0
  for pod in patroni-0 patroni-1 patroni-2; do
    if json="$(kubectl get --raw "/api/v1/namespaces/data/pods/${pod}:8008/proxy/cluster" 2>/dev/null)"; then
      # `|| true`: grep finding nothing is normal while Patroni starts, and
      # must not stop the script under `set -o pipefail`.
      leaders="$( { grep -oE '"role": *"leader"' <<<"${json}" || true; } | wc -l)"
      streaming="$( { grep -oE '"state": *"streaming"' <<<"${json}" || true; } | wc -l)"
      break
    fi
  done
  if [[ "${leaders}" -eq 1 && "${streaming}" -eq 2 ]]; then
    echo "Patroni: 1 leader, 2 streaming replicas."
    break
  fi
  (( SECONDS < deadline )) || die "Patroni not healthy after ${PATRONI_WAIT_SECONDS}s (leaders=${leaders}, streaming=${streaming})."
  echo "Patroni not ready yet (leaders=${leaders}, streaming=${streaming}); retrying in 5 s"
  sleep 5
done

# ---------------------------------------------------------------- 5. grafana secret
step "5/15 Namespace 'monitoring', Grafana Secret and postgres_exporter Secret"
"${SCRIPTS}/create-grafana-secret.sh"
# Before the observability install, so postgres-exporter starts with its
# Secret (brief P6 correction 4).
"${SCRIPTS}/create-exporter-secret.sh"

# ---------------------------------------------------------------- 6. observability
step "6/15 Helm release 'observability'"
if needs_install observability monitoring; then
  helm install observability "${OBS_CHART}" -n monitoring \
    -f "${OBS_CHART}/values-local.yaml"
fi
kubectl -n monitoring rollout status statefulset/prometheus --timeout=300s
kubectl -n monitoring rollout status deployment/grafana --timeout=300s
kubectl -n monitoring rollout status deployment/postgres-exporter --timeout=300s

# ---------------------------------------------------------------- 7. ingress
step "7/15 Namespace 'ingress' and Helm release 'traefik'"
kubectl apply -f "${MANIFESTS}/namespace-ingress.yaml"
# --skip-crds: only the Ingress provider is on, so Traefik's CRDs are never
# installed (D199). Never upgraded here, like every release.
if needs_install traefik ingress; then
  helm install traefik "${TRAEFIK_CHART}" -n ingress --skip-crds \
    -f "${REPO_ROOT}/infra/ingress/traefik-values.yaml" \
    -f "${REPO_ROOT}/infra/ingress/traefik-values-local.yaml" --timeout 5m
fi
kubectl -n ingress rollout status deployment/traefik --timeout=300s

# ---------------------------------------------------------------- 8. experiment namespace
step "8/15 Namespace 'experiment'"
kubectl apply -f "${MANIFESTS}/namespace-experiment.yaml"

# ---------------------------------------------------------------- 9. wallet secrets
step "9/15 Namespace 'wallet' and wallet Secrets"
# Applies namespace-wallet.yaml itself; writes nothing when nothing is missing.
"${SCRIPTS}/create-wallet-secrets.sh"

# ---------------------------------------------------------------- 10. db-routing
step "10/15 Helm release 'db-routing'"
if needs_install db-routing data; then
  helm install db-routing "${ROUTING_CHART}" -n data \
    -f "${ROUTING_CHART}/values-local.yaml"
fi
kubectl -n data rollout status deployment/haproxy --timeout=300s
kubectl -n data rollout status deployment/pgbouncer --timeout=300s

# ---------------------------------------------------------------- 11. wallet
step "11/15 Helm release 'wallet'"
# The pre-install hook runs db-init first (D172). Helm 4 waits for that Job
# (default wait strategy hookOnly) up to --timeout; no --wait, because the
# rollout checks below already wait for the Deployments.
if needs_install wallet wallet; then
  helm install wallet "${WALLET_CHART}" -n wallet \
    -f "${WALLET_CHART}/values-local.yaml" --timeout 5m
fi
for deploy in account transaction query notification; do
  kubectl -n wallet rollout status "deployment/${deploy}" --timeout=300s
done

# ---------------------------------------------------------------- 12. loadgen
step "12/15 Helm release 'loadgen'"
# The run volume comes from the StatefulSet's volumeClaimTemplates and is kept
# on uninstall (D180). Never upgraded here: an upgrade restarts loadgen-0 and
# would end a run in progress.
if needs_install loadgen experiment; then
  helm install loadgen "${LOADGEN_CHART}" -n experiment \
    -f "${LOADGEN_CHART}/values-local.yaml" --timeout 5m
fi
kubectl -n experiment rollout status statefulset/loadgen --timeout=300s

# ---------------------------------------------------------------- 13. control plane
step "13/15 Helm release 'control-plane'"
# The evaluation-log volume comes from the StatefulSet's volumeClaimTemplates
# and is kept on uninstall (D265). Starts in mode log, threshold 1.0. Never
# upgraded here: a parameter change is a deliberate, approved helm upgrade
# (brief P6 correction 8).
if needs_install control-plane experiment; then
  helm install control-plane "${CP_CHART}" -n experiment \
    -f "${CP_CHART}/values-local.yaml" --timeout 5m
fi
kubectl -n experiment rollout status statefulset/control-plane --timeout=300s

# ---------------------------------------------------------------- 14. demo-control
step "14/15 Helm release 'demo-control'"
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
demo_control_step demo_control_kubectl_apply "${MANIFESTS}" "${REPO_ROOT}/infra/charts/demo-control" \
  "${REPO_ROOT}/infra/charts/demo-control/values-local.yaml" 300s --timeout 5m

# ---------------------------------------------------------------- 15. evidence
step "15/15 Evidence snapshot"
"${SCRIPTS}/gate-snapshot.sh" bootstrap

cat <<'EOF'

Done. The Ingress (Traefik) answers on http://localhost:8088. Start the wallet UI with
  WALLET_API_TARGET=http://localhost:8088

To open the dashboards (each in its own terminal):
  kubectl -n monitoring --context kind-fyp port-forward svc/grafana 3000:3000      # http://localhost:3000
  kubectl -n monitoring --context kind-fyp port-forward svc/prometheus 9090:9090   # http://localhost:9090/targets
Grafana admin password:
  kubectl --context kind-fyp -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
The public hostnames (plan 10.2): infra/scripts/demo-key.sh new, then
  infra/scripts/tunnel-up.sh kind; tunnel-down.sh kind when done.
EOF
[[ -z "${DEMO_CONTROL_SKIPPED}" ]] || printf '\n%s\n' "${DEMO_CONTROL_SKIPPED}"
