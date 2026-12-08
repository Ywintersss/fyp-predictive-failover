#!/usr/bin/env bash
# Checks the RBAC of ServiceAccount experiment/demo-control on a live cluster
# (plan Section 9; package A5). Runs during I1, when kind is free. Read-only:
# every call is `kubectl auth can-i ... --as=system:serviceaccount:experiment:demo-control`,
# which needs the caller's own right to impersonate (cluster admin on kind and
# on the lab's EKS cluster).
#
#   ALLOW   every rule of infra/charts/demo-control/templates/rbac.yaml, verb
#           by verb, with the pinned names where the rule has them: must be yes;
#   REFUSE  a list that must be no: Secrets in every namespace, exec into any
#           pod other than the pinned ones, deleting or creating pods, nodes
#           beyond get, writes to workloads, NetworkChaos outside data,
#           ConfigMaps, port-forward, RBAC objects, impersonation.
#
# One line per row: `ALLOW: PASS|FAIL <row>` or `REFUSE: PASS|FAIL <row>`, and
# `ERROR <row>: <reason>` when kubectl gives neither yes nor no. Last line:
# `RBAC-CHECK: PASS (<n> rows)` or `RBAC-CHECK: FAIL (<failed> of <n> rows)`.
#
# Target:
#   kind  a private kubeconfig from `kind get kubeconfig --name fyp`
#   eks   lab_guard, ~/.kube/fyp-eks, an *.eks.amazonaws.com API server
# Exit: 0 every row as expected; 1 a row failed or a call errored; 2 usage.
# Usage: infra/scripts/rbac-check-demo.sh kind|eks
set -euo pipefail

usage() { echo "usage: $0 kind|eks" >&2; exit 2; }
[[ $# -eq 1 ]] || usage
TARGET="$1"
case "${TARGET}" in kind|eks) ;; *) usage ;; esac

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"

AS="system:serviceaccount:experiment:demo-control"
KIND_CLUSTER=fyp
WORK="$(mktemp -d)"
trap 'rm -rf -- "${WORK}"' EXIT

step "Target cluster: ${TARGET}"
need_tools kubectl timeout
if [[ "${TARGET}" == kind ]]; then
  need_tools kind
  kind get kubeconfig --name "${KIND_CLUSTER}" > "${WORK}/kind-kubeconfig" \
    || die "kind get kubeconfig --name ${KIND_CLUSTER} failed"
  export KUBECONFIG="${WORK}/kind-kubeconfig"
  echo "Kubernetes: kind cluster ${KIND_CLUSTER}, API server $(kube_server)"
else
  need_tools aws
  lab_guard
  use_eks_kubeconfig
  require_eks_context
fi
echo "As: ${AS}"

# Rows: <verb> <resource>[/<name>] <namespace or - for cluster scope or * for all> [subresource]
ALLOW="get pods data
list pods data
get pods/patroni-0 data proxy
get pods/haproxy-any data proxy
create pods/patroni-0 data exec
get pods/patroni-0 data exec
create pods/patroni-1 data exec
get pods/patroni-1 data exec
create pods/patroni-2 data exec
get pods/patroni-2 data exec
get networkchaos.chaos-mesh.org data
create networkchaos.chaos-mesh.org data
delete networkchaos.chaos-mesh.org data
get pods/control-plane-0 experiment
get pods/loadgen-0 experiment
create pods/control-plane-0 experiment exec
get pods/control-plane-0 experiment exec
create pods/loadgen-0 experiment exec
get pods/loadgen-0 experiment exec
get pods chaos-mesh
list pods chaos-mesh
create pods/chaos-daemon-any chaos-mesh exec
get pods/chaos-daemon-any chaos-mesh exec
get cronjobs.batch/db-reset wallet
get jobs.batch wallet
list jobs.batch wallet
create jobs.batch wallet
delete jobs.batch wallet
get pods wallet
list pods wallet
get pods/db-reset-any wallet log
list networkchaos.chaos-mesh.org *
get nodes -"

REFUSE="get secrets data
get secrets wallet
get secrets experiment
get secrets chaos-mesh
get secrets ingress
get secrets monitoring
get secrets kube-system
get secrets default
list secrets *
create pods/etcd-0 data exec
create pods/haproxy-any data exec
create pods/pgbouncer-any data exec
create pods/demo-control-any experiment exec
create pods/account-any wallet exec
create pods/prometheus-0 monitoring exec
create pods/any kube-system exec
get pods/demo-control-any experiment
list pods experiment
list pods *
delete pods data
delete pods experiment
delete pods wallet
delete pods chaos-mesh
create pods experiment
create pods data
list nodes -
delete nodes -
patch deployments.apps experiment
patch statefulsets.apps data
update statefulsets.apps data
delete statefulsets.apps data
patch daemonsets.apps chaos-mesh
create networkchaos.chaos-mesh.org wallet
create networkchaos.chaos-mesh.org experiment
patch networkchaos.chaos-mesh.org data
get configmaps data
get pods/loadgen-0 experiment portforward
create pods/loadgen-0 experiment portforward
create rolebindings.rbac.authorization.k8s.io experiment
create clusterrolebindings.rbac.authorization.k8s.io -
impersonate serviceaccounts experiment
get cronjobs.batch/other wallet
patch cronjobs.batch wallet"

rows=0 failed=0
# check <ALLOW|REFUSE> <verb> <resource> <namespace> [subresource]
check() {
  local want="$1" verb="$2" res="$3" ns="$4" sub="${5:-}" label ans rc
  local -a args=(auth can-i "${verb}" "${res}" "--as=${AS}")
  case "${ns}" in
    "-") ;;
    "*") args+=(--all-namespaces) ;;
    *) args+=(-n "${ns}") ;;
  esac
  [[ -z "${sub}" ]] || args+=("--subresource=${sub}")
  label="${verb} ${res}${sub:+ (${sub})} in ${ns/#-/cluster scope}"
  [[ "${ns}" != "*" ]] || label="${verb} ${res}${sub:+ (${sub})} in all namespaces"
  rows=$((rows + 1))
  rc=0
  ans="$(timeout 30 kubectl "${args[@]}" 2> "${WORK}/err")" || rc=$?
  case "${ans}" in
    yes|no) ;;
    *) echo "ERROR ${label}: kubectl exit ${rc}: $(head -n 1 "${WORK}/err" | cut -c1-200)"; failed=$((failed + 1)); return 0 ;;
  esac
  if { [[ "${want}" == ALLOW && "${ans}" == yes ]] || [[ "${want}" == REFUSE && "${ans}" == no ]]; }; then
    echo "${want}: PASS ${label}"
  else
    echo "${want}: FAIL ${label} (answer ${ans})"
    failed=$((failed + 1))
  fi
}

step "Rows that must be allowed"
while read -r verb res ns sub; do
  [[ -n "${verb}" ]] || continue
  check ALLOW "${verb}" "${res}" "${ns}" "${sub}"
done <<< "${ALLOW}"

step "Rows that must be refused"
while read -r verb res ns sub; do
  [[ -n "${verb}" ]] || continue
  check REFUSE "${verb}" "${res}" "${ns}" "${sub}"
done <<< "${REFUSE}"

if [[ "${failed}" -eq 0 ]]; then
  echo "RBAC-CHECK: PASS (${rows} rows)"
  exit 0
fi
echo "RBAC-CHECK: FAIL (${failed} of ${rows} rows)"
exit 1
