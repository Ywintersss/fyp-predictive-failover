#!/usr/bin/env bash
# Takes the EKS cluster down without leaving anything that bills (brief P5-S1 4.9):
#
#   1. lab_guard
#   2. if the cluster exists and its API answers through $HOME/.kube/fyp-eks:
#      a. any Service of type LoadBalancer: stop, list them, delete nothing
#      b. helm uninstall every release in every namespace
#      c. delete every PVC (and namespace p5-smoke), wait up to 5 min until no
#         PersistentVolume is left; each PV's node and path are recorded. PVs
#         still there after 5 min are listed and written to
#         orphan-volumes-<utc>.txt, and a confirm decides whether to destroy
#         anyway (correction 12); no destroys nothing.
#         Volumes are local-path directories on the nodes' root volumes
#         (correction 13): there are no separate EBS volumes to wait for, and
#         the root volumes go with the instances (delete_on_termination).
#   3. Terraform root `cluster`: plan -destroy, confirm, apply the saved plan
#   4. with --all only: root `network` too, after its own confirm (end of the
#      project, not the end of a session)
#   5. eks-leftovers.sh; this script exits with its code
#
# If the cluster is gone or its API does not answer, step 2 is skipped. If the
# kubeconfig file is missing but the cluster exists, it is written first, so
# that the PVCs are never skipped by accident.
#
# Times: the destroy time on the wall clock (date +%s.%N, UTC) first and the
# WSL monotonic clock second, taken at the same points (brief Section 8
# correction 15 item 1); beside them, the UTC time at which describe-cluster
# first reports the cluster gone (correction 8). Operational, not measurements.
#
# Changes AWS: run it yourself, or approve it by name (brief Section 0 item 4).
#
# Usage (from anywhere inside the repo):
#   infra/scripts/eks-down.sh [--all]
set -euo pipefail

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"

ALL=0
case "${1:-}" in
  "") ;;
  --all) ALL=1 ;;
  *) echo "usage: $0 [--all]" >&2; exit 2 ;;
esac

PV_WAIT_S=300
EVID="${REPO_ROOT}/docs/evidence/p5-s1"
SCRIPTS="${REPO_ROOT}/infra/scripts"
STAMP="$(utc_stamp)"

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"; rm -f "${TF_DIR}/cluster/cluster-destroy.tfplan" "${TF_DIR}/network/network-destroy.tfplan"' EXIT

step "Checks"
need_tools terraform aws kubectl helm jq
lab_guard
mkdir -p "${EVID}"

# ---------------------------------------------------------------- 2. in-cluster cleanup
cluster_exists() {
  aws eks describe-cluster --name "${LAB_CLUSTER}" --query cluster.status --output text >/dev/null 2>&1
}

step "Cluster '${LAB_CLUSTER}'"
api_ok=0
if cluster_exists; then
  echo "exists (status $(aws eks describe-cluster --name "${LAB_CLUSTER}" --query cluster.status --output text))"
  if [[ ! -f "${EKS_KUBECONFIG}" ]]; then
    echo "kubeconfig ${EKS_KUBECONFIG} missing; writing it"
    mkdir -p "$(dirname "${EKS_KUBECONFIG}")"
    aws eks update-kubeconfig --name "${LAB_CLUSTER}" --region "${LAB_REGION}" --profile "${LAB_PROFILE}" \
      --kubeconfig "${EKS_KUBECONFIG}" --alias fyp-eks
    chmod 600 "${EKS_KUBECONFIG}"
  fi
  use_eks_kubeconfig
  if kubectl get --raw /readyz --request-timeout=20s >/dev/null 2>&1; then
    api_ok=1
  fi
else
  echo "not found"
fi

if [[ "${api_ok}" -eq 1 ]]; then
  echo "API answers through ${EKS_KUBECONFIG}"

  step "Services of type LoadBalancer"
  lbs="$(kubectl get services -A -o json \
    | jq -r '.items[] | select(.spec.type == "LoadBalancer") | "\(.metadata.namespace)/\(.metadata.name)"')"
  if [[ -n "${lbs}" ]]; then
    while read -r lb; do echo "  ${lb}"; done <<< "${lbs}"
    die "Services of type LoadBalancer exist (listed above). They own load balancers outside Terraform's state. Nothing was deleted; remove them first."
  fi
  echo "none"

  step "Helm releases"
  releases="$(helm list -A -o json | jq -r '.[] | "\(.namespace) \(.name)"')"
  if [[ -z "${releases}" ]]; then
    echo "none"
  else
    while read -r ns name; do
      echo "uninstall ${ns}/${name}"
      helm uninstall "${name}" -n "${ns}" --wait --timeout 5m
    done <<< "${releases}"
  fi

  step "PersistentVolumeClaims and PersistentVolumes"
  pv_file="${EVID}/down-pvs-${STAMP}.txt"
  kubectl get pv -o json | jq -r '.items[]
    | "\(.metadata.name) node=\([.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]? | select(.key == "kubernetes.io/hostname") | .values[]] | join(",") | if . == "" then "-" else . end) path=\(.spec.hostPath.path // .spec.local.path // "-") claim=\(.spec.claimRef.namespace // "-")/\(.spec.claimRef.name // "-") class=\(.spec.storageClassName // "-") reclaim=\(.spec.persistentVolumeReclaimPolicy)"' \
    > "${pv_file}"
  if [[ -s "${pv_file}" ]]; then
    echo "PVs before deletion (saved to docs/evidence/p5-s1/$(basename "${pv_file}")):"
    sed 's/^/  /' "${pv_file}"
  else
    echo "no PersistentVolumes"
  fi
  kubectl delete pvc --all --all-namespaces --wait=false
  # p5-smoke's pods hold their PVCs; the namespace goes now, so its PVs can go.
  if kubectl get namespace p5-smoke >/dev/null 2>&1; then
    kubectl delete namespace p5-smoke --wait=false
  fi
  t0="$(mono_ns)"
  left=0
  while :; do
    left="$(kubectl get pv -o name | wc -l)"
    [[ "${left}" -eq 0 ]] && break
    now="$(mono_ns)"
    (( (now - t0) / 1000000000 < PV_WAIT_S )) || break
    echo "  ${left} PV(s) left, +$(secs "${t0}" "${now}") s"
    sleep 10
  done
  if [[ "${left}" -eq 0 ]]; then
    echo "no PersistentVolume left"
  else
    # Correction 12: do not stop. With local-path the data is a directory on
    # the node's root volume, which goes with the node; nothing needs deleting
    # by hand, and eks-leftovers.sh proves the root volumes are gone.
    orphans="${EVID}/orphan-volumes-$(utc_stamp).txt"
    kubectl get pv -o json | jq -r '.items[]
      | "\(.metadata.name) node=\([.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]? | select(.key == "kubernetes.io/hostname") | .values[]] | join(",") | if . == "" then "-" else . end) path=\(.spec.hostPath.path // .spec.local.path // "-") claim=\(.spec.claimRef.namespace // "-")/\(.spec.claimRef.name // "-") phase=\(.status.phase)"' \
      > "${orphans}"
    echo "${left} PersistentVolume(s) still present after ${PV_WAIT_S} s (saved to docs/evidence/p5-s1/$(basename "${orphans}")):"
    while read -r line; do echo "  ${line}"; done < "${orphans}"
    echo "A cluster left up costs about USD 0.55 an hour, and its stopped nodes may be replaced when the lab session ends."
    confirm "Destroy the cluster anyway? Data on these volumes is deleted with the nodes." \
      || die "nothing destroyed; the cluster is still up"
  fi
  if kubectl get namespace p5-smoke >/dev/null 2>&1; then
    kubectl delete namespace p5-smoke --wait=true --timeout=5m \
      || echo "namespace p5-smoke not gone yet; it goes with the cluster"
  fi
else
  echo "cluster not found or its API does not answer: going straight to Terraform"
fi

# ---------------------------------------------------------------- 3-4. terraform
# Plans a destroy of one root and applies it after confirm. Prints the
# monotonic seconds the apply took.
destroy_root() { # root question
  local root="$1" question="$2" plan rc
  plan="${TF_DIR}/${root}/${root}-destroy.tfplan"
  step "Terraform root '${root}': destroy"
  tf_init "${root}" > "${WORK}/init-${root}.log" 2>&1 \
    || { cat "${WORK}/init-${root}.log" >&2; die "terraform init failed in ${root}"; }
  rc=0
  terraform -chdir="${TF_DIR}/${root}" plan -destroy -input=false -compact-warnings \
    -var-file="${LAB_VARS}" -out="${plan}" -detailed-exitcode || rc=$?
  case "${rc}" in
    0) rm -f "${plan}"; echo "${root}: nothing to destroy."; return 0 ;;
    2) ;;
    *) rm -f "${plan}"; die "terraform plan -destroy failed in ${root} (exit ${rc})" ;;
  esac
  if ! confirm "${question}"; then
    rm -f "${plan}"
    die "${root} not destroyed"
  fi
  W_DESTROY="$(wall_s)"; T_DESTROY="$(mono_ns)"
  terraform -chdir="${TF_DIR}/${root}" apply -input=false "${plan}"
  rm -f "${plan}"
  DESTROYED=1
}

T_DESTROY=""; W_DESTROY=""; DESTROYED=0
destroy_root cluster "Destroy cluster?"
if [[ "${DESTROYED}" -eq 1 ]]; then
  w_end="$(wall_s)"; t_end="$(mono_ns)"
  # Terraform already waits for the deletion; this only stamps the moment
  # describe-cluster agrees, for up to 10 min.
  while cluster_exists; do
    (( ($(mono_ns) - t_end) / 1000000000 < 600 )) || die "cluster still found 600 s after terraform destroy returned"
    sleep 5
  done
  w_gone="$(wall_s)"; t_gone="$(mono_ns)"
  gone_utc="$(date -u -d "@${w_gone}" +%FT%TZ)"
  w_apply="$(wsecs "${W_DESTROY}" "${w_end}")"
  w_gone_s="$(wsecs "${W_DESTROY}" "${w_gone}")"
  d_apply="$(secs "${T_DESTROY}" "${t_end}")"
  d_gone="$(secs "${T_DESTROY}" "${t_gone}")"
  echo "cluster destroy: apply ${w_apply} s wall clock (${d_apply} s monotonic); cluster not found from ${gone_utc} (+${w_gone_s} s wall clock, +${d_gone} s monotonic)"
  echo "(operational times, not measurements)"
  printf '%s destroy_apply_wall_s=%s cluster_gone_wall_s=%s destroy_apply_mono_s=%s cluster_gone_mono_s=%s cluster_gone_utc=%s\n' \
    "$(date -u +%FT%TZ)" "${w_apply}" "${w_gone_s}" "${d_apply}" "${d_gone}" "${gone_utc}" >> "${EVID}/destroy.txt"
  echo "appended to docs/evidence/p5-s1/destroy.txt"
fi

if [[ "${ALL}" -eq 1 ]]; then
  DESTROYED=0
  destroy_root network "Destroy network (VPC, subnets, gateway; end of project only)?"
fi

# ---------------------------------------------------------------- 5. leftovers
step "Leftovers"
rc=0
"${SCRIPTS}/eks-leftovers.sh" || rc=$?
exit "${rc}"
