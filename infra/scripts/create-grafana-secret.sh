#!/usr/bin/env bash
# Creates the Grafana admin Secret `grafana-admin` in namespace `monitoring`.
#
# - Applies infra/manifests/namespace-monitoring.yaml first, so the namespace
#   exists before Helm runs (same pattern as create-secrets.sh, D78 and D79).
# - Idempotent: if the Secret already exists, it is left alone.
# - The password is 48 random hex characters. It passes through a file only
#   you can read, so it never appears in shell history or process arguments.
#
# - FYP_TARGET=eks (set by bootstrap-eks.sh) selects the EKS path (D225).
#
# Read the password later with:
#   kubectl -n monitoring get secret grafana-admin \
#     -o jsonpath='{.data.admin-password}' | base64 -d; echo
set -euo pipefail

NAMESPACE="monitoring"
SECRET="grafana-admin"
REPO_ROOT="$(git rev-parse --show-toplevel)"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-monitoring.yaml"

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

apply_ns "${NS_MANIFEST}"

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
