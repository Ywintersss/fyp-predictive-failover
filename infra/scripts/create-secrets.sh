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
#   infra/scripts/create-secrets.sh            (kind)
#   FYP_TARGET=eks infra/scripts/create-secrets.sh   (EKS; bootstrap-eks.sh does this)
set -euo pipefail

NAMESPACE="data"
SECRET="patroni-credentials"

REPO_ROOT="$(git rev-parse --show-toplevel)"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-data.yaml"

command -v kubectl >/dev/null || { echo "kubectl not found" >&2; exit 1; }
command -v openssl >/dev/null || { echo "openssl not found (sudo apt install openssl)" >&2; exit 1; }

# Platform switch (D225). FYP_TARGET=eks is set only by the EKS entry points
# (bootstrap-eks.sh, eks-run.sh); any other value counts as unset (brief P5-S2
# Section 8 correction 4). A script meant for one platform never writes to
# the other: with eks the context's API server must be an EKS endpoint,
# without it the server must not be one. On EKS the namespace goes through eks_apply
# (server-side, no schema download, D226); this script has no create -f or
# replace -f.
CONTEXT="$(kubectl config current-context)" || CONTEXT=""
echo "Kubernetes context: ${CONTEXT}"
# EKS is recognised by the API server URL of the current context's cluster
# (correction 13): eks-up.sh names the context fyp-eks, so the name says
# nothing. `kubectl config view` reads the kubeconfig only; no request.
SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [ "${FYP_TARGET:-}" = eks ]; then
  # shellcheck source=SCRIPTDIR/lib/aws-lab.sh
  source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] \
    || { echo "FYP_TARGET=eks, but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint (*.eks.amazonaws.com). Nothing written." >&2; exit 1; }
  apply_ns() { eks_apply "$1"; }
else
  if [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]]; then
    echo "Context '${CONTEXT}' points at an EKS endpoint (${SERVER}), but FYP_TARGET is not eks. On EKS run this through bootstrap-eks.sh. Nothing written." >&2; exit 1
  fi
  apply_ns() { kubectl apply -f "$1"; }
fi

# 1. Namespace first (Option 2): declarative, from the committed manifest.
apply_ns "${NS_MANIFEST}"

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
