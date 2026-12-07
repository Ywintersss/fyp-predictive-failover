#!/usr/bin/env bash
# Opens the public hostnames on one cluster (plan 10.2, D366): fyp-api.<domain>
# and fyp-control.<domain> of the remotely managed tunnel fyp-cluster reach
# the cluster through one cloudflared connector, Deployment `tunnel` in
# namespace `ingress`. The user runs it in their own terminal.
#
#   1. checks ~/.fyp-tunnel-token and ~/.fyp-demo-key: regular files, not
#      empty, owned by you, mode 600 or tighter, and the expected shape (one
#      line of base64; the demo-key.sh format). Their content is never printed;
#   2. reaches the target cluster:
#        kind  a private kubeconfig from `kind get kubeconfig --name fyp`
#        eks   lab_guard, ~/.kube/fyp-eks, an *.eks.amazonaws.com API server
#   3. the other cluster (risk 5: two connectors on one tunnel split the
#      traffic between two clusters): asks it for Deployment ingress/tunnel,
#      within OTHER_TIMEOUT_S (10 s; kubectl --request-timeout=10s under a
#      `timeout 10`). The other cluster is reached through ~/.kube/fyp-eks
#      (for kind) or `kind get kubeconfig --name fyp` (for eks); a missing
#      kubeconfig file counts as unreachable.
#        has a tunnel Deployment  -> refuse
#        reachable, none          -> carry on
#        unreachable              -> refuse, unless --other-unreachable-ok
#      Between EKS sessions the EKS cluster does not exist, so
#      `tunnel-up.sh kind --other-unreachable-ok` is the normal kind call;
#   4. namespaces ingress and experiment must exist (the bootstrap made them);
#      the tunnel release must be absent (a deployed one: run tunnel-down.sh
#      first; anything else: stop with the inspect and remove hints);
#   5. Secret ingress/tunnel-token (key `token`) and Secret experiment/demo-key
#      (key `key`) from the two files, through a private temporary folder,
#      never through an argument or the terminal (eks: eks_apply);
#   6. helm install tunnel infra/charts/tunnel -n ingress -f values-local.yaml
#      or values-eks.yaml (eks: --disable-openapi-validation, D222);
#   7. waits for the rollout (its readiness probe is cloudflared's /ready, which
#      answers 200 once a connection is registered), then until cloudflared's
#      log shows "Registered tunnel connection" (up to TUNNEL_REGISTER_WAIT_S,
#      60 s); prints only the count.
#
# Exit: 0 the connector is registered; 1 refused or failed (step 5 onward may
# have left Secrets or a release: tunnel-down.sh removes them); 2 usage.
# Usage: infra/scripts/tunnel-up.sh kind|eks [--other-unreachable-ok]
set -euo pipefail

usage() { echo "usage: $0 kind|eks [--other-unreachable-ok]" >&2; exit 2; }
TARGET=""; UNREACHABLE_OK=0
for a in "$@"; do
  case "${a}" in
    kind|eks) [[ -z "${TARGET}" ]] || usage; TARGET="${a}" ;;
    --other-unreachable-ok) UNREACHABLE_OK=1 ;;
    *) usage ;;
  esac
done
[[ -n "${TARGET}" ]] || usage
if [[ "${TARGET}" == kind ]]; then OTHER=eks; else OTHER=kind; fi

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"
# shellcheck source=SCRIPTDIR/lib/helm-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/helm-release.sh"

CHART="${REPO_ROOT}/infra/charts/tunnel"
TOKEN_FILE="${HOME}/.fyp-tunnel-token"
KEY_FILE="${HOME}/.fyp-demo-key"
KIND_CLUSTER=fyp
OTHER_TIMEOUT_S=10
# How long step 7 waits for the first registered connection after the rollout
# (a test sets it lower).
: "${TUNNEL_REGISTER_WAIT_S:=60}"
RELEASE=tunnel
NS=ingress
KEY_NS=experiment

WORK="$(mktemp -d)"
chmod 700 "${WORK}"
trap 'rm -rf -- "${WORK}"' EXIT

# ---------------------------------------------------------------- 1. files
step "1/7 ${TOKEN_FILE} and ${KEY_FILE}"
# Dies unless the file is a regular, non-empty file of yours with no group or
# other permission bits. Prints nothing of its content.
secret_file_check() { # path label hint
  local f="$1" mode owner
  [[ -f "${f}" ]] || die "$2 ${f} not found ($3); nothing changed"
  [[ -s "${f}" ]] || die "$2 ${f} is empty ($3); nothing changed"
  owner="$(stat -c %u -- "${f}")"
  [[ "${owner}" == "$(id -u)" ]] || die "$2 ${f} is not owned by you; nothing changed"
  mode="$(stat -c %a -- "${f}")"
  (( (8#${mode} & 8#077) == 0 )) || die "$2 ${f} has mode ${mode}; run chmod 600 ${f} first; nothing changed"
}
secret_file_check "${TOKEN_FILE}" "tunnel token file" "copy the token of tunnel fyp-cluster from the Cloudflare dashboard into it, mode 600"
secret_file_check "${KEY_FILE}" "demo key file" "run infra/scripts/demo-key.sh new in your own terminal"
# Whitespace and line ends are dropped; what is left goes into the Secret.
umask 077
tr -d '[:space:]' < "${TOKEN_FILE}" > "${WORK}/token"
tr -d '[:space:]' < "${KEY_FILE}" > "${WORK}/key"
grep -qE '^[A-Za-z0-9+/=_-]{40,}$' "${WORK}/token" \
  || die "${TOKEN_FILE} does not look like a tunnel token (one line of base64, 40 characters or more); its content is not shown; nothing changed"
grep -qE '^[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}$' "${WORK}/key" \
  || die "${KEY_FILE} is not in the demo-key.sh format; run infra/scripts/demo-key.sh new; its content is not shown; nothing changed"
echo "both files present, mode 600 or tighter, expected shape (content not shown)"

# ---------------------------------------------------------------- 2. target
step "2/7 Target cluster: ${TARGET}"
need_tools kubectl helm timeout stat
if [[ "${TARGET}" == kind ]]; then
  need_tools kind
  kind get clusters 2>/dev/null | grep -qx "${KIND_CLUSTER}" \
    || die "kind cluster ${KIND_CLUSTER} not found; nothing changed"
  kind get kubeconfig --name "${KIND_CLUSTER}" > "${WORK}/kind-kubeconfig" \
    || die "kind get kubeconfig --name ${KIND_CLUSTER} failed; nothing changed"
  export KUBECONFIG="${WORK}/kind-kubeconfig"
  echo "Kubernetes: kind cluster ${KIND_CLUSTER}, API server $(kube_server)"
else
  need_tools aws
  lab_guard
  use_eks_kubeconfig
  export FYP_TARGET=eks
  require_eks_context
fi

# ---------------------------------------------------------------- 3. other cluster
step "3/7 The other cluster (${OTHER}) must have no tunnel Deployment"
# Prints `tunnel`, `none`, or `unreachable: <reason>`. Never fails.
other_tunnel() {
  local cfg out rc
  if [[ "${OTHER}" == eks ]]; then
    cfg="${EKS_KUBECONFIG}"
    [[ -f "${cfg}" ]] || { echo "unreachable: kubeconfig ${cfg} not found"; return 0; }
  else
    cfg="${WORK}/other-kubeconfig"
    if ! timeout "${OTHER_TIMEOUT_S}" kind get kubeconfig --name "${KIND_CLUSTER}" > "${cfg}" 2> "${WORK}/other.err"; then
      echo "unreachable: kind get kubeconfig --name ${KIND_CLUSTER} failed ($(head -n 1 "${WORK}/other.err" | cut -c1-160))"
      return 0
    fi
  fi
  rc=0
  out="$(KUBECONFIG="${cfg}" timeout "${OTHER_TIMEOUT_S}" kubectl --request-timeout="${OTHER_TIMEOUT_S}s" \
    -n "${NS}" get deployment tunnel --ignore-not-found -o name 2> "${WORK}/other.err")" || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    if [[ "${rc}" -eq 124 ]]; then
      echo "unreachable: no answer within ${OTHER_TIMEOUT_S} s"
    else
      echo "unreachable: kubectl exit ${rc} ($(head -n 1 "${WORK}/other.err" | cut -c1-160))"
    fi
  elif [[ -n "${out}" ]]; then
    echo tunnel
  else
    echo none
  fi
}
verdict="$(other_tunnel)"
case "${verdict}" in
  tunnel)
    die "the ${OTHER} cluster has a tunnel Deployment (${NS}/tunnel): two connectors on one tunnel split the traffic. Run infra/scripts/tunnel-down.sh ${OTHER} first; nothing changed" ;;
  none)
    echo "${OTHER} cluster: reachable, no tunnel Deployment" ;;
  unreachable:*)
    if [[ "${UNREACHABLE_OK}" -eq 1 ]]; then
      echo "WARNING: ${OTHER} cluster ${verdict}; carrying on (--other-unreachable-ok)"
    else
      die "${OTHER} cluster ${verdict}; if it does not exist, rerun with --other-unreachable-ok; nothing changed"
    fi ;;
  *) die "unexpected result of the ${OTHER} check: ${verdict}" ;;
esac

# ---------------------------------------------------------------- 4. namespaces and release
step "4/7 Namespaces ${NS} and ${KEY_NS}, release ${RELEASE}"
for ns in "${NS}" "${KEY_NS}"; do
  kubectl get namespace "${ns}" -o name > /dev/null \
    || die "namespace ${ns} not found on ${TARGET}; run the bootstrap first; nothing changed"
done
state="$(release_state "${RELEASE}" "${NS}")" || exit 1
case "${state}" in
  absent) echo "release ${RELEASE}: absent" ;;
  deployed) die "release ${RELEASE} is already deployed on ${TARGET}; run infra/scripts/tunnel-down.sh ${TARGET} first to replace it; nothing changed" ;;
  *) die "release ${RELEASE} in namespace ${NS} is '${state}'. Inspect: helm status ${RELEASE} -n ${NS}. Remove: infra/scripts/tunnel-down.sh ${TARGET}. Nothing changed" ;;
esac

# ---------------------------------------------------------------- 5. secrets
step "5/7 Secrets ${NS}/tunnel-token and ${KEY_NS}/demo-key"
# --dry-run=client writes the manifests into the private folder; the apply
# reads them from there. Neither value passes through an argument or stdout.
kubectl -n "${NS}" create secret generic tunnel-token --from-file=token="${WORK}/token" \
  --dry-run=client -o yaml > "${WORK}/tunnel-token.yaml"
kubectl -n "${KEY_NS}" create secret generic demo-key --from-file=key="${WORK}/key" \
  --dry-run=client -o yaml > "${WORK}/demo-key.yaml"
for f in tunnel-token demo-key; do
  if [[ "${TARGET}" == eks ]]; then
    eks_apply "${WORK}/${f}.yaml"
  else
    kubectl apply -f "${WORK}/${f}.yaml"
  fi
done

# ---------------------------------------------------------------- 6. install
step "6/7 Helm release ${RELEASE}"
if [[ "${TARGET}" == eks ]]; then
  helm install "${RELEASE}" "${CHART}" -n "${NS}" -f "${CHART}/values-eks.yaml" \
    --timeout 5m --disable-openapi-validation
else
  helm install "${RELEASE}" "${CHART}" -n "${NS}" -f "${CHART}/values-local.yaml" --timeout 5m
fi

# ---------------------------------------------------------------- 7. wait
step "7/7 Waiting for cloudflared to register"
kubectl -n "${NS}" rollout status deployment/tunnel --timeout=300s \
  || die "the tunnel Deployment did not become ready in 300 s. Inspect: kubectl -n ${NS} logs deployment/tunnel. Remove: infra/scripts/tunnel-down.sh ${TARGET}"
deadline=$(( $(mono_ns) + TUNNEL_REGISTER_WAIT_S * 1000000000 ))
n=0
while :; do
  n="$(kubectl -n "${NS}" logs deployment/tunnel --tail=-1 2>/dev/null | grep -c 'Registered tunnel connection' || true)"
  [[ "${n}" -ge 1 ]] && break
  (( $(mono_ns) < deadline )) \
    || die "cloudflared logged no registered connection in ${TUNNEL_REGISTER_WAIT_S} s. Inspect: kubectl -n ${NS} logs deployment/tunnel. Remove: infra/scripts/tunnel-down.sh ${TARGET}"
  sleep 2
done
echo "cloudflared: ${n} registered connection(s)"
echo "TUNNEL: UP on ${TARGET}. fyp-api.<domain> and fyp-control.<domain> now reach this cluster; end with infra/scripts/tunnel-down.sh ${TARGET}."
