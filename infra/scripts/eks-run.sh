#!/usr/bin/env bash
# Runs one phase 4 script against the EKS cluster (brief P5-S2 4.6, P3).
#
# The phase 4 scripts fall back to the kind cluster `fyp` when KUBECONFIG is
# unset, and that cluster exists. This wrapper is the only way they run
# against EKS, so a missing KUBECONFIG can never send them to kind:
#   1. lib/aws-lab.sh (forces the fyp-lab profile, unsets credential
#      variables), lab_guard, use_eks_kubeconfig, and a refusal unless the
#      current context's API server is an EKS endpoint (*.eks.amazonaws.com,
#      correction 13);
#   2. exports FYP_TARGET=eks (D225), EV_TAG (the run-file prefix) and
#      EV_DIR_NAME (docs/evidence/<name>/), both from FYP_EV_STEP in
#      lib/aws-lab.sh (brief P5-S3 Section 10 correction 12);
#   3. execs the script with its arguments.
#
# Usage: infra/scripts/eks-run.sh <script> [args...]
#   <script>: loadgen-run.sh pre-run-gate.sh gate-snapshot.sh routing-check.sh
#             switchover.sh db-reset.sh wallet-check.sh node-clock-check.sh
#             prom-export.sh patroni-config.sh freeze-kill.sh
#             candidate-summary.sh link-probe.sh cp-ctl.sh
#             create-exporter-secret.sh netchaos.sh
#             experiment/scenario-run.sh (P7 brief Section 6 item 3)
#             experiment/demo-run.sh (demo console plan Section 6 rule 5)
set -euo pipefail

ALLOWED="loadgen-run.sh pre-run-gate.sh gate-snapshot.sh routing-check.sh switchover.sh db-reset.sh wallet-check.sh node-clock-check.sh prom-export.sh patroni-config.sh freeze-kill.sh candidate-summary.sh link-probe.sh cp-ctl.sh create-exporter-secret.sh netchaos.sh experiment/scenario-run.sh experiment/demo-run.sh"

usage() { printf 'usage: %s <script> [args...]\n  <script>: %s\n' "$0" "${ALLOWED}" >&2; exit 2; }
[[ $# -ge 1 ]] || usage
SCRIPT="$1"; shift
case " ${ALLOWED} " in
  *" ${SCRIPT} "*) ;;
  *) printf 'ERROR: %s is not a script eks-run.sh runs.\n' "${SCRIPT}" >&2; usage ;;
esac

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"
need_tools aws kubectl jq
lab_guard
use_eks_kubeconfig
require_eks_context
echo "eks-run.sh: ${SCRIPT}"

export FYP_TARGET=eks EV_TAG EV_DIR_NAME
echo "EV_TAG=${EV_TAG} EV_DIR_NAME=${EV_DIR_NAME}"
# gate-snapshot.sh and others write under docs/evidence relative to the
# working directory.
cd "${REPO_ROOT}"
exec "${REPO_ROOT}/infra/scripts/${SCRIPT}" "$@"
