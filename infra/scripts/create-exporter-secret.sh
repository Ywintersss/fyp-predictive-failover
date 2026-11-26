#!/usr/bin/env bash
# Creates the postgres_exporter Secret `postgres-exporter` (key `password`) in
# namespace `monitoring` (D269; brief P6 4.4 item 2): a copy of
# `superuser-password` from data/patroni-credentials (create-secrets.sh), the
# Patroni superuser's password, which the exporter uses through HAProxy's
# write port (item 108 records the copy).
#
# - Applies infra/manifests/namespace-monitoring.yaml first (as
#   create-grafana-secret.sh), so it can run before the observability install.
# - Idempotent: the Secret is created when missing, replaced when its password
#   differs from the source, and left alone otherwise. `kubectl create` and
#   `kubectl replace`, never `kubectl apply`, which would store a second copy
#   of the password in the last-applied-configuration annotation.
# - The value passes through a file only this user can read, never through an
#   argument, the process list or the output.
# - FYP_TARGET=eks (set by bootstrap-eks.sh and eks-run.sh) selects the EKS
#   path (D225): the namespace through eks_apply, create and replace -f with
#   --validate=false. A script meant for one platform never writes to the
#   other.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/create-exporter-secret.sh                 (kind)
#   FYP_TARGET=eks infra/scripts/create-exporter-secret.sh  (EKS; bootstrap-eks.sh does this)
set -euo pipefail

NAMESPACE="monitoring"
SECRET="postgres-exporter"
SRC_NS="data"
SRC_SECRET="patroni-credentials"
SRC_KEY="superuser-password"
REPO_ROOT="$(git rev-parse --show-toplevel)"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-monitoring.yaml"

# Platform switch (D225), as the other secret scripts.
CONTEXT="$(kubectl config current-context)" || CONTEXT=""
echo "Kubernetes context: ${CONTEXT}"
SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [ "${FYP_TARGET:-}" = eks ]; then
  # shellcheck source=SCRIPTDIR/lib/aws-lab.sh
  source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] \
    || { echo "FYP_TARGET=eks, but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint (*.eks.amazonaws.com). Nothing written." >&2; exit 1; }
  apply_ns() { eks_apply "$1"; }
  VALIDATE=(--validate=false)
else
  if [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]]; then
    echo "Context '${CONTEXT}' points at an EKS endpoint (${SERVER}), but FYP_TARGET is not eks. On EKS run this through bootstrap-eks.sh. Nothing written." >&2; exit 1
  fi
  apply_ns() { kubectl apply -f "$1"; }
  VALIDATE=()
fi

umask 077
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

# Go template, not shell: the $ signs are meant literally.
# shellcheck disable=SC2016
DATA_LINES='{{range $k, $v := .data}}{{$k}} {{$v}}{{"\n"}}{{end}}'
secret_lines() { kubectl -n "$1" get secret "$2" -o go-template="${DATA_LINES}" 2>/dev/null || true; }

# 1. The source first: without it nothing is written.
secret_lines "${SRC_NS}" "${SRC_SECRET}" | awk -v k="${SRC_KEY}" '$1 == k {print $2}' > "${TMP}/src.b64"
if [ ! -s "${TMP}/src.b64" ]; then
  echo "Secret ${SRC_NS}/${SRC_SECRET} (key ${SRC_KEY}) not found. Run infra/scripts/create-secrets.sh first. Nothing written." >&2
  exit 1
fi
base64 -d < "${TMP}/src.b64" > "${TMP}/password"

# 2. Namespace, declarative, from the committed manifest.
apply_ns "${NS_MANIFEST}"

# 3. Create, replace or leave alone.
kubectl -n "${NAMESPACE}" create secret generic "${SECRET}" --from-file=password="${TMP}/password" --dry-run=client -o yaml \
  | kubectl label --local -f - -o yaml "app.kubernetes.io/part-of=fyp-predictive-failover" > "${TMP}/want.yaml"
kubectl -n "${NAMESPACE}" create secret generic "${SECRET}" --from-file=password="${TMP}/password" --dry-run=client \
  -o go-template="${DATA_LINES}" > "${TMP}/want.lines"
secret_lines "${NAMESPACE}" "${SECRET}" > "${TMP}/have.lines"
if [ ! -s "${TMP}/have.lines" ]; then
  kubectl create "${VALIDATE[@]}" -f "${TMP}/want.yaml" >/dev/null
  echo "Secret ${NAMESPACE}/${SECRET}: created (password copied from ${SRC_NS}/${SRC_SECRET} ${SRC_KEY})."
elif cmp -s "${TMP}/want.lines" "${TMP}/have.lines"; then
  echo "Secret ${NAMESPACE}/${SECRET}: unchanged."
else
  kubectl replace "${VALIDATE[@]}" -f "${TMP}/want.yaml" >/dev/null
  echo "Secret ${NAMESPACE}/${SECRET}: updated (password differed from ${SRC_NS}/${SRC_SECRET})."
fi
