#!/usr/bin/env bash
# Builds the whole local stack on kind, from nothing or from a half-finished run.
#
#   1. kind cluster `fyp` from infra/local/kind-fyp.yaml (D59, D60)
#   2. namespace `data` + Patroni Secret       (create-secrets.sh, D78, D79)
#   3. Helm release `data-layer`: etcd + Patroni (D64)
#   4. wait for one Patroni leader and two streaming replicas
#   5. namespace `monitoring` + Grafana Secret (create-grafana-secret.sh)
#   6. Helm release `observability`: Prometheus + Grafana (D91)
#   7. namespace `experiment`                  (D132)
#   8. namespace `wallet` + wallet Secrets     (create-wallet-secrets.sh, D127)
#   9. Helm release `db-routing`: HAProxy + PgBouncer (D105, D107)
#  10. evidence snapshot                       (gate-snapshot.sh, D85)
#
# Idempotent: every step skips what already exists. Helm releases are only
# ever INSTALLED, never upgraded, so re-running this can never roll the
# Patroni pods and cause a failover (D83). Change a release on purpose,
# with `helm upgrade`, never through this script.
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
MANIFESTS="${REPO_ROOT}/infra/manifests"
SCRIPTS="${REPO_ROOT}/infra/scripts"
PATRONI_WAIT_SECONDS=600

step() { printf '\n==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- 0. checks
step "Checking tools"
for tool in docker kind kubectl helm openssl git; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop first."

# ---------------------------------------------------------------- 1. cluster
step "1/10 kind cluster '${CLUSTER}'"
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
step "2/10 Namespace 'data' and Patroni Secret"
"${SCRIPTS}/create-secrets.sh"

# ---------------------------------------------------------------- 3. data-layer
step "3/10 Helm release 'data-layer'"
if helm status data-layer -n data >/dev/null 2>&1; then
  echo "Release data-layer already installed; skipping (never upgraded here, D83)."
else
  helm install data-layer "${DATA_CHART}" -n data \
    -f "${DATA_CHART}/values-local.yaml"
fi

# ---------------------------------------------------------------- 4. wait for Patroni
step "4/10 Waiting for etcd and Patroni"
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
step "5/10 Namespace 'monitoring' and Grafana Secret"
"${SCRIPTS}/create-grafana-secret.sh"

# ---------------------------------------------------------------- 6. observability
step "6/10 Helm release 'observability'"
if helm status observability -n monitoring >/dev/null 2>&1; then
  echo "Release observability already installed; skipping (use helm upgrade on purpose)."
else
  helm install observability "${OBS_CHART}" -n monitoring \
    -f "${OBS_CHART}/values-local.yaml"
fi
kubectl -n monitoring rollout status statefulset/prometheus --timeout=300s
kubectl -n monitoring rollout status deployment/grafana --timeout=300s

# ---------------------------------------------------------------- 7. experiment namespace
step "7/10 Namespace 'experiment'"
kubectl apply -f "${MANIFESTS}/namespace-experiment.yaml"

# ---------------------------------------------------------------- 8. wallet secrets
step "8/10 Namespace 'wallet' and wallet Secrets"
# Applies namespace-wallet.yaml itself; writes nothing when nothing is missing.
"${SCRIPTS}/create-wallet-secrets.sh"

# ---------------------------------------------------------------- 9. db-routing
step "9/10 Helm release 'db-routing'"
if helm status db-routing -n data >/dev/null 2>&1; then
  echo "Release db-routing already installed; skipping (use helm upgrade on purpose)."
else
  helm install db-routing "${ROUTING_CHART}" -n data \
    -f "${ROUTING_CHART}/values-local.yaml"
fi
kubectl -n data rollout status deployment/haproxy --timeout=300s
kubectl -n data rollout status deployment/pgbouncer --timeout=300s

# ---------------------------------------------------------------- 10. evidence
step "10/10 Evidence snapshot"
"${SCRIPTS}/gate-snapshot.sh" bootstrap

cat <<'EOF'

Done. To open the dashboards (each in its own terminal):
  kubectl -n monitoring --context kind-fyp port-forward svc/grafana 3000:3000      # http://localhost:3000
  kubectl -n monitoring --context kind-fyp port-forward svc/prometheus 9090:9090   # http://localhost:9090/targets
Grafana admin password:
  kubectl --context kind-fyp -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
EOF
