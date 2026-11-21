#!/usr/bin/env bash
# Creates the wallet database credentials (D127) as two Secrets that must
# always agree:
#
#   data/pgbouncer-auth           key userlist.txt, PgBouncer's auth_file:
#                                 wallet_writer, wallet_reader, pgbouncer_stats
#   wallet/wallet-db-credentials  owner-password, writer-password,
#                                 reader-password, superuser-password
#
# Reuse: every password already present in either Secret is kept, and only
# missing ones are generated. If the two Secrets disagree about a password,
# the script stops and changes nothing. superuser-password is the exception:
# it is always re-read from data/patroni-credentials (create-secrets.sh), and
# the copy is updated if it differs.
#
# Idempotent: when both Secrets already hold the wanted content, nothing is
# written to the API server. Secrets are created with `kubectl create` and
# updated with `kubectl replace`, never `kubectl apply`, which would store a
# second copy of every password in the last-applied-configuration annotation.
#
# The roles wallet_owner, wallet_writer and wallet_reader are created later by
# the application's db-init (D114) from wallet-db-credentials. If both Secrets
# are deleted after that, new passwords are generated and PgBouncer logins
# fail until the roles are updated (brief section 6, item 3).
#
# Usage (from anywhere inside the repo):
#   infra/scripts/create-wallet-secrets.sh            (kind)
#   FYP_TARGET=eks infra/scripts/create-wallet-secrets.sh   (EKS; bootstrap-eks.sh does this)
set -euo pipefail

DATA_NS="data"
WALLET_NS="wallet"
PGB_SECRET="pgbouncer-auth"
WALLET_SECRET="wallet-db-credentials"
PATRONI_SECRET="patroni-credentials"

REPO_ROOT="$(git rev-parse --show-toplevel)"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-wallet.yaml"

command -v kubectl >/dev/null || { echo "kubectl not found" >&2; exit 1; }
command -v openssl >/dev/null || { echo "openssl not found (sudo apt install openssl)" >&2; exit 1; }
command -v base64 >/dev/null || { echo "base64 not found" >&2; exit 1; }

# Platform switch (D225). FYP_TARGET=eks is set only by the EKS entry points
# (bootstrap-eks.sh, eks-run.sh); any other value counts as unset (brief P5-S2
# Section 8 correction 4). A script meant for one platform never writes to
# the other: with eks the context's API server must be an EKS endpoint,
# without it the server must not be one. On EKS the namespace goes through eks_apply
# (server-side, no schema download, D226) and create/replace -f add
# --validate=false (D225).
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
  VALIDATE=(--validate=false)
else
  if [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]]; then
    echo "Context '${CONTEXT}' points at an EKS endpoint (${SERVER}), but FYP_TARGET is not eks. On EKS run this through bootstrap-eks.sh. Nothing written." >&2; exit 1
  fi
  apply_ns() { kubectl apply -f "$1"; }
  VALIDATE=()
fi

# 1. Namespace first: declarative, from the committed manifest.
apply_ns "${NS_MANIFEST}"

# Every password passes through files only this user can read, so none ever
# appears in shell history, the process list or the output.
umask 077
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir "${TMP}/old" "${TMP}/new"

# Go template, not shell: the $ signs are meant literally.
# shellcheck disable=SC2016
DATA_LINES='{{range $k, $v := .data}}{{$k}} {{$v}}{{"\n"}}{{end}}'

# Prints a Secret's data as sorted "key base64value" lines (Go templates
# range over maps in key order). Empty output if the Secret is missing.
secret_lines() {
  kubectl -n "$1" get secret "$2" -o go-template="${DATA_LINES}" 2>/dev/null || true
}

# Decodes one key of a Secret into a file; empty file if the key is missing.
read_key() { # namespace secret key outfile
  secret_lines "$1" "$2" | awk -v k="$3" '$1 == k {print $2}' | base64 -d > "$4"
}

# 2. The superuser copy always comes from patroni-credentials.
if ! kubectl -n "${DATA_NS}" get secret "${PATRONI_SECRET}" >/dev/null 2>&1; then
  echo "Secret ${DATA_NS}/${PATRONI_SECRET} not found. Run infra/scripts/create-secrets.sh first." >&2
  exit 1
fi
read_key "${DATA_NS}" "${PATRONI_SECRET}" superuser-password "${TMP}/new/superuser-password"
[ -s "${TMP}/new/superuser-password" ] || { echo "${PATRONI_SECRET} has no superuser-password" >&2; exit 1; }

# 3. Existing values, from both Secrets.
secret_lines "${DATA_NS}" "${PGB_SECRET}" > "${TMP}/old/pgb.lines"
secret_lines "${WALLET_NS}" "${WALLET_SECRET}" > "${TMP}/old/wallet.lines"
awk '$1 == "userlist.txt" {print $2}' "${TMP}/old/pgb.lines" | base64 -d > "${TMP}/old/userlist.txt"

# Password of one user in a userlist.txt ("user" "password" per line).
from_userlist() { awk -F'"' -v u="$1" '$2 == u {print $4}' "${TMP}/old/userlist.txt" | tr -d '\n'; }
from_wallet() { awk -v k="$1" '$1 == k {print $2}' "${TMP}/old/wallet.lines" | base64 -d; }

# name    role in userlist   key in wallet-db-credentials
ROLES="owner:-:owner-password
writer:wallet_writer:writer-password
reader:wallet_reader:reader-password
stats:pgbouncer_stats:-"

conflict=0
while IFS=: read -r name user key; do
  out="${TMP}/new/${name}"
  : > "${TMP}/a"; : > "${TMP}/b"
  [ "${user}" = "-" ] || from_userlist "${user}" > "${TMP}/a"
  [ "${key}" = "-" ] || from_wallet "${key}" > "${TMP}/b"
  if [ -s "${TMP}/a" ] && [ -s "${TMP}/b" ] && ! cmp -s "${TMP}/a" "${TMP}/b"; then
    echo "CONFLICT: ${user} differs between ${PGB_SECRET} and ${WALLET_SECRET}." >&2
    conflict=1
  elif [ -s "${TMP}/a" ]; then
    cp "${TMP}/a" "${out}"; echo "  ${name}: reused from ${DATA_NS}/${PGB_SECRET}"
  elif [ -s "${TMP}/b" ]; then
    cp "${TMP}/b" "${out}"; echo "  ${name}: reused from ${WALLET_NS}/${WALLET_SECRET}"
  else
    # 48 hex characters, as in create-secrets.sh: safe in connection strings.
    openssl rand -hex 24 | tr -d '\n' > "${out}"; echo "  ${name}: generated"
  fi
done <<< "${ROLES}"
if [ "${conflict}" -ne 0 ]; then
  echo "Nothing written. Decide which value is right, fix or delete the wrong Secret, and rerun." >&2
  exit 1
fi

# 4. Wanted content.
{
  printf '"wallet_writer" "%s"\n' "$(cat "${TMP}/new/writer")"
  printf '"wallet_reader" "%s"\n' "$(cat "${TMP}/new/reader")"
  printf '"pgbouncer_stats" "%s"\n' "$(cat "${TMP}/new/stats")"
} > "${TMP}/new/userlist.txt"

# Renders a Secret manifest (to stdout, never to the API server).
render() { # namespace secret part-of --from-file...
  local ns="$1" name="$2" partof="$3"; shift 3
  kubectl -n "${ns}" create secret generic "${name}" "$@" --dry-run=client -o yaml \
    | kubectl label --local -f - -o yaml "app.kubernetes.io/part-of=${partof}"
}

# Creates the Secret, replaces it if its data differs, or leaves it alone.
sync_secret() { # namespace secret part-of --from-file...
  local ns="$1" name="$2" partof="$3"; shift 3
  local want="${TMP}/want-${name}" have="${TMP}/have-${name}"
  render "${ns}" "${name}" "${partof}" "$@" > "${want}.yaml"
  kubectl -n "${ns}" create secret generic "${name}" "$@" --dry-run=client \
    -o go-template="${DATA_LINES}" > "${want}.lines"
  secret_lines "${ns}" "${name}" > "${have}.lines"
  if [ ! -s "${have}.lines" ]; then
    kubectl create "${VALIDATE[@]}" -f "${want}.yaml" >/dev/null
    echo "Secret ${ns}/${name}: created."
    changed=1
  elif cmp -s "${want}.lines" "${have}.lines"; then
    echo "Secret ${ns}/${name}: unchanged."
  else
    kubectl replace "${VALIDATE[@]}" -f "${want}.yaml" >/dev/null
    echo "Secret ${ns}/${name}: updated."
    changed=1
  fi
}

changed=0
sync_secret "${DATA_NS}" "${PGB_SECRET}" db-routing \
  --from-file=userlist.txt="${TMP}/new/userlist.txt"
sync_secret "${WALLET_NS}" "${WALLET_SECRET}" fyp-predictive-failover \
  --from-file=owner-password="${TMP}/new/owner" \
  --from-file=writer-password="${TMP}/new/writer" \
  --from-file=reader-password="${TMP}/new/reader" \
  --from-file=superuser-password="${TMP}/new/superuser-password"

if [ "${changed}" -eq 0 ]; then
  echo "Nothing missing; no write made to the API server."
fi
