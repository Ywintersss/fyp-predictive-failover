#!/usr/bin/env bash
# Creates the Grafana admin Secret `grafana-admin` in namespace `monitoring`.
#
# - Applies infra/manifests/namespace-monitoring.yaml first, so the namespace
#   exists before Helm runs (same pattern as create-secrets.sh, D78 and D79).
# - Idempotent: if the Secret already exists, it is left alone.
# - The password is 48 random hex characters. It passes through a file only
#   you can read, so it never appears in shell history or process arguments.
#
# Read the password later with:
#   kubectl -n monitoring get secret grafana-admin \
#     -o jsonpath='{.data.admin-password}' | base64 -d; echo
set -euo pipefail

NAMESPACE="monitoring"
SECRET="grafana-admin"
REPO_ROOT="$(git rev-parse --show-toplevel)"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-monitoring.yaml"

kubectl apply -f "${NS_MANIFEST}"

if kubectl -n "${NAMESPACE}" get secret "${SECRET}" >/dev/null 2>&1; then
  echo "Secret ${NAMESPACE}/${SECRET} already exists; leaving it unchanged."
  exit 0
fi

umask 077
WORKDIR="$(mktemp -d)"
trap 'rm -rf "${WORKDIR}"' EXIT

printf '%s' "admin" > "${WORKDIR}/admin-user"
openssl rand -hex 24 | tr -d '\n' > "${WORKDIR}/admin-password"

kubectl -n "${NAMESPACE}" create secret generic "${SECRET}" \
  --from-file=admin-user="${WORKDIR}/admin-user" \
  --from-file=admin-password="${WORKDIR}/admin-password"

echo "Created Secret ${NAMESPACE}/${SECRET} (user: admin)."
