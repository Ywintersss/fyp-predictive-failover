#!/usr/bin/env bash
# Creates the Patroni credentials Secret in namespace "data" (D78).
#
# Idempotent: if the Secret already exists, it is left untouched.
# Patroni writes these passwords into PostgreSQL once, at initdb. A new
# password in the Secret would NOT change the database, so replicas would
# fail to authenticate. Only delete the Secret together with a full wipe of
# the Patroni PVCs, and then rerun this script.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/create-secrets.sh
set -euo pipefail

NAMESPACE="data"
SECRET="patroni-credentials"

REPO_ROOT="$(git rev-parse --show-toplevel)"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-data.yaml"

command -v kubectl >/dev/null || { echo "kubectl not found" >&2; exit 1; }
command -v openssl >/dev/null || { echo "openssl not found (sudo apt install openssl)" >&2; exit 1; }

echo "Kubernetes context: $(kubectl config current-context)"

# 1. Namespace first (Option 2): declarative, from the committed manifest.
kubectl apply -f "${NS_MANIFEST}"

# 2. Leave an existing Secret alone.
if kubectl -n "${NAMESPACE}" get secret "${SECRET}" >/dev/null 2>&1; then
  echo "Secret ${NAMESPACE}/${SECRET} already exists, left unchanged."
  exit 0
fi

# 3. Generate passwords into files only this user can read, so they never
#    appear in the shell history or in the process list (ps). Hex keeps them
#    safe inside connection strings and .pgpass without escaping.
umask 077
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
openssl rand -hex 24 | tr -d '\n' > "${TMP}/superuser-password"
openssl rand -hex 24 | tr -d '\n' > "${TMP}/replication-password"

kubectl -n "${NAMESPACE}" create secret generic "${SECRET}" \
  --from-file=superuser-password="${TMP}/superuser-password" \
  --from-file=replication-password="${TMP}/replication-password"

kubectl -n "${NAMESPACE}" label secret "${SECRET}" app.kubernetes.io/part-of=data-layer >/dev/null

echo "Secret ${NAMESPACE}/${SECRET} created (keys: superuser-password, replication-password)."
echo "Read one back with:"
echo "  kubectl -n ${NAMESPACE} get secret ${SECRET} -o jsonpath='{.data.superuser-password}' | base64 -d; echo"
