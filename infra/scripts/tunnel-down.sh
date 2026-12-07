#!/usr/bin/env bash
# Closes the public hostnames on one cluster (plan 10.2): uninstalls the tunnel
# release and deletes Secrets ingress/tunnel-token and experiment/demo-key.
#
#   1. reaches the target cluster:
#        kind  a private kubeconfig from `kind get kubeconfig --name fyp`
#        eks   lab_guard, ~/.kube/fyp-eks, an *.eks.amazonaws.com API server
#   2. release tunnel in ingress: absent -> nothing to uninstall; any state ->
#      helm uninstall --wait; then waits until no tunnel pod is left;
#   3. deletes both Secrets (--ignore-not-found).
# It never reads ~/.fyp-tunnel-token or ~/.fyp-demo-key, and never looks at
# the other cluster. A second run changes nothing.
#
# Exit: 0 nothing of the tunnel is left; 1 a step failed; 2 usage.
# Usage: infra/scripts/tunnel-down.sh kind|eks
set -euo pipefail

[[ $# -eq 1 && ( "$1" == kind || "$1" == eks ) ]] || { echo "usage: $0 kind|eks" >&2; exit 2; }
TARGET="$1"

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"
# shellcheck source=SCRIPTDIR/lib/helm-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/helm-release.sh"

KIND_CLUSTER=fyp
RELEASE=tunnel
NS=ingress
KEY_NS=experiment

WORK="$(mktemp -d)"
trap 'rm -rf -- "${WORK}"' EXIT

# ---------------------------------------------------------------- 1. target
step "1/3 Target cluster: ${TARGET}"
need_tools kubectl helm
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

# ---------------------------------------------------------------- 2. release
step "2/3 Helm release ${RELEASE}"
state="$(release_state "${RELEASE}" "${NS}")" || exit 1
if [[ "${state}" == absent ]]; then
  echo "release ${RELEASE}: absent; nothing to uninstall"
else
  echo "release ${RELEASE}: ${state}; uninstalling"
  helm uninstall "${RELEASE}" -n "${NS}" --wait --timeout 2m
fi
deadline=$(( $(mono_ns) + 120 * 1000000000 ))
while :; do
  pods="$(kubectl -n "${NS}" get pods -l app.kubernetes.io/name=tunnel -o name)" \
    || die "could not list the tunnel pods in namespace ${NS}"
  [[ -z "${pods}" ]] && break
  (( $(mono_ns) < deadline )) \
    || die "a tunnel pod is still there after 120 s: kubectl -n ${NS} get pods -l app.kubernetes.io/name=tunnel"
  echo "waiting for $(wc -l <<< "${pods}") tunnel pod(s) to go"
  sleep 2
done
echo "no tunnel pod left"

# ---------------------------------------------------------------- 3. secrets
step "3/3 Secrets ${NS}/tunnel-token and ${KEY_NS}/demo-key"
kubectl -n "${NS}" delete secret tunnel-token --ignore-not-found
kubectl -n "${KEY_NS}" delete secret demo-key --ignore-not-found
echo "TUNNEL: DOWN on ${TARGET}."
