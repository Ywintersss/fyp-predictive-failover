# shellcheck shell=bash
# The in-cluster target (demo console plan Section 8, package A3).
#
# Sourced by cp-ctl.sh, netchaos.sh, freeze-kill.sh, switchover.sh,
# pre-run-gate.sh and db-reset.sh, and only when FYP_TARGET=incluster: the
# kind and eks targets never read this file, so they behave as before.
#
# FYP_TARGET=incluster means the script runs inside a pod (fyp/demo-control)
# and kubectl uses the pod's ServiceAccount. It is accepted only when:
#   - KUBERNETES_SERVICE_HOST is set (the kubelet sets it in every pod);
#   - KUBECONFIG is not set (or empty), and there is no ~/.kube/config, so
#     kubectl falls through to its in-cluster configuration and can never
#     reach a laptop's kind or EKS context.
# It takes the EKS shape: FYP_VALUES=eks (values-eks.yaml, params eks-cal-1)
# for callers that read value files, and the EKS create flags where a script
# has them. It never calls lab_guard, the AWS CLI or kind, and it skips the
# *.eks.amazonaws.com check (the in-cluster API server is a service IP).
#
# Usage, in a script that defines nothing called fyp_incluster_*:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/target.sh"
#   fyp_incluster_check || exit 1
# Afterwards FYP_CONTEXT_LABEL is "in-cluster" and FYP_VALUES is exported.

if [[ -n "${BASH_SOURCE[0]:-}" && "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "lib/target.sh is a library: source it, do not run it." >&2
  exit 2
fi

# fyp_incluster_check: 0 when the in-cluster target may be used; otherwise
# one ERROR line on stderr and 1. Changes nothing outside these variables.
fyp_incluster_check() {
  if [[ -z "${KUBERNETES_SERVICE_HOST:-}" ]]; then
    printf 'ERROR: FYP_TARGET=incluster but KUBERNETES_SERVICE_HOST is not set: this is not a pod; nothing done\n' >&2
    return 1
  fi
  if [[ -n "${KUBECONFIG:-}" ]]; then
    printf 'ERROR: FYP_TARGET=incluster but KUBECONFIG is set: unset it so kubectl uses the pod'"'"'s ServiceAccount; nothing done\n' >&2
    return 1
  fi
  if [[ -n "${HOME:-}" && -e "${HOME}/.kube/config" ]]; then
    printf 'ERROR: FYP_TARGET=incluster but %s exists: kubectl would use it instead of the ServiceAccount; nothing done\n' "${HOME}/.kube/config" >&2
    return 1
  fi
  # shellcheck disable=SC2034  # read by the sourcing script
  FYP_CONTEXT_LABEL="in-cluster"
  FYP_VALUES=eks
  export FYP_VALUES
  return 0
}
