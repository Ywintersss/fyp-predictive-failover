#!/usr/bin/env bash
# Builds the EKS cluster in the Learner Lab account (brief P5-S1 4.8):
#
#   1. checks: tools, lab_guard (lab account, profile fyp-lab), session timer
#   2. the state bucket must exist (infra/scripts/tf-state-bucket.sh makes it)
#   3. Terraform root `network`, then root `cluster`: init, plan; apply only
#      after confirm, and only when the plan has changes
#   4. kubeconfig at $HOME/.kube/fyp-eks (context fyp-eks), mode 600
#   5. waits up to 15 min for 5 Ready nodes; prints zones, arch, roles, taints
#   6. applies local-path-provisioner and its StorageClass local-path
#      (correction 13); waits for the provisioner; exactly one default class
#   7. cold-start time, when the cluster root actually applied
#
# Times are on the monotonic clock (D178) in WSL, which drifted about 8% on
# 15 Nov, so they are operational times, not measurements. AWS's own
# createdAt / modifiedAt are recorded beside them as a cross-check (brief
# Section 8 correction 8).
#
# A second run with nothing to change asks only the session-timer question
# (brief Section 8 correction 3).
#
# Changes AWS: run it yourself, or approve it by name (brief Section 0 item 4).
# Never passes -auto-approve: Terraform applies a saved plan you confirmed.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/eks-up.sh
set -euo pipefail

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"

NODES_WANTED=5
NODE_WAIT_S=900
EVID="${REPO_ROOT}/docs/evidence/p5-s1"
SC_MANIFEST="${REPO_ROOT}/infra/manifests/local-path-storage.yaml"

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"; rm -f "${TF_DIR}/network/network.tfplan" "${TF_DIR}/cluster/cluster.tfplan"' EXIT

# ---------------------------------------------------------------- 1. checks
step "Checks"
need_tools terraform aws kubectl jq python3
lab_guard
mkdir -p "${EVID}"

echo "The Learner Lab session needs at least 60 minutes left. Check the timer now."
confirm "Continue?" || die "stopped; nothing changed"

# ---------------------------------------------------------------- 2. bucket
step "State bucket ${LAB_STATE_BUCKET}"
aws s3api head-bucket --bucket "${LAB_STATE_BUCKET}" >/dev/null 2>&1 \
  || die "state bucket ${LAB_STATE_BUCKET} not found; run infra/scripts/tf-state-bucket.sh first"
echo "found"

# ---------------------------------------------------------------- 3. terraform
T_PLAN=""; T_APPLY=""; CLUSTER_APPLIED=0

# Correction 14 items 2 and 3, read from the saved cluster plan (JSON):
#   - prints each node group's node_repair_config and stops if any is enabled
#     (an automatic repair replaces the node and deletes its local-path data);
#   - when the cluster already exists, warns about every node group or launch
#     template the plan updates or replaces. Warning only; the confirm decides.
cluster_plan_checks() { # plan-json
  local js="$1" exists changed
  echo "Node repair, from the plan:"
  jq -r '.resource_changes[] | select(.type == "aws_eks_node_group")
    | "  \(.address) node_repair_config=\(.change.after.node_repair_config // "unknown" | tojson)"' "${js}"
  if jq -e '[.resource_changes[] | select(.type == "aws_eks_node_group")
             | .change.after.node_repair_config[]?.enabled] | any' "${js}" >/dev/null; then
    die "node repair is enabled on a node group: an automatic repair replaces the node and deletes its local-path data (D220)"
  fi
  exists="$(jq -r '[.resource_changes[] | select(.address == "aws_eks_cluster.this") | .change.actions][0] // ["create"]
    | if . == ["create"] then "no" else "yes" end' "${js}")"
  [[ "${exists}" == yes ]] || return 0
  changed="$(jq -r '.resource_changes[]
    | select(.type == "aws_eks_node_group" or .address == "aws_launch_template.node")
    | select(any(.change.actions[]; . == "update" or . == "delete"))
    | "  \(.address): \(.change.actions | join("+"))"' "${js}")"
  if [[ -n "${changed}" ]]; then
    echo "WARNING: node replacement deletes local-path data on that node (D220)"
    echo "${changed}"
  fi
}

# Plans one root and applies the saved plan after confirm. Sets APPLIED=1
# when it applied.
plan_apply() { # root
  local root="$1" plan rc
  plan="${TF_DIR}/${root}/${root}.tfplan"
  APPLIED=0
  step "Terraform root '${root}'"
  tf_init "${root}" > "${WORK}/init-${root}.log" 2>&1 \
    || { cat "${WORK}/init-${root}.log" >&2; die "terraform init failed in ${root}"; }
  echo "init: ok (state s3://${LAB_STATE_BUCKET}/${root}/terraform.tfstate)"

  if [[ "${root}" == cluster ]]; then T_PLAN="$(mono_ns)"; fi
  rc=0
  terraform -chdir="${TF_DIR}/${root}" plan -input=false -compact-warnings \
    -var-file="${LAB_VARS}" -out="${plan}" -detailed-exitcode || rc=$?
  case "${rc}" in
    0|2)
      terraform -chdir="${TF_DIR}/${root}" show -json "${plan}" > "${WORK}/${root}.plan.json"
      if [[ "${root}" == cluster ]]; then cluster_plan_checks "${WORK}/${root}.plan.json"; fi ;;
  esac
  case "${rc}" in
    0)
      rm -f "${plan}"
      echo "${root}: no changes." ;;
    2)
      echo
      echo "Plan summary for ${root} (resources by action):"
      jq -r '[.resource_changes[] | .change.actions | join("+") | select(. != "no-op")]
             | group_by(.) | map("  \(.[0]): \(length)") | .[]' "${WORK}/${root}.plan.json"
      if ! confirm "Apply ${root}?"; then
        rm -f "${plan}"
        die "${root} not applied; nothing changed in it"
      fi
      if [[ "${root}" == cluster ]]; then T_APPLY="$(mono_ns)"; fi
      terraform -chdir="${TF_DIR}/${root}" apply -input=false "${plan}"
      rm -f "${plan}"
      terraform -chdir="${TF_DIR}/${root}" state pull > "${EVID}/state-${root}-$(utc_stamp).json"
      echo "state saved to docs/evidence/p5-s1/state-${root}-*.json"
      APPLIED=1 ;;
    *)
      rm -f "${plan}"
      die "terraform plan failed in ${root} (exit ${rc})" ;;
  esac
}

plan_apply network
plan_apply cluster
CLUSTER_APPLIED="${APPLIED}"

# ---------------------------------------------------------------- 4. kubeconfig
step "Kubeconfig ${EKS_KUBECONFIG}"
mkdir -p "$(dirname "${EKS_KUBECONFIG}")"
aws eks update-kubeconfig --name "${LAB_CLUSTER}" --region "${LAB_REGION}" --profile "${LAB_PROFILE}" \
  --kubeconfig "${EKS_KUBECONFIG}" --alias fyp-eks
chmod 600 "${EKS_KUBECONFIG}"
use_eks_kubeconfig
echo "context: $(kubectl config current-context)"

# ---------------------------------------------------------------- 5. nodes
step "Waiting up to $(( NODE_WAIT_S / 60 )) min for ${NODES_WANTED} Ready nodes"
t0="$(mono_ns)"
while :; do
  ready="$(kubectl get nodes -o json 2>/dev/null \
    | jq '[.items[] | select(any(.status.conditions[]; .type == "Ready" and .status == "True"))] | length' \
    || echo 0)"
  [[ "${ready}" -eq "${NODES_WANTED}" ]] && break
  now="$(mono_ns)"
  (( (now - t0) / 1000000000 < NODE_WAIT_S )) || die "only ${ready} of ${NODES_WANTED} nodes Ready after ${NODE_WAIT_S} s"
  echo "  ${ready}/${NODES_WANTED} Ready, +$(secs "${t0}" "${now}") s"
  sleep 10
done
T_READY="$(mono_ns)"
kubectl get nodes -L topology.kubernetes.io/zone,kubernetes.io/arch,fyp.io/role
echo
echo "Taints:"
kubectl get nodes -o json | jq -r '.items[]
  | "  \(.metadata.name)  role=\(.metadata.labels["fyp.io/role"] // "-")  taints=\(
      [.spec.taints[]? | "\(.key)=\(.value // ""):\(.effect)"] | if length == 0 then "none" else join(",") end)"'

# ---------------------------------------------------------------- 6. storage
step "Storage: local-path-provisioner, StorageClass local-path"
kubectl apply -f "${SC_MANIFEST}"
kubectl -n local-path-storage rollout status deployment/local-path-provisioner --timeout=300s
kubectl get storageclass
defaults="$(kubectl get storageclass -o json \
  | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"] == "true") | .metadata.name] | join(" ")')"
n_default="$(wc -w <<< "${defaults}")"
[[ "${n_default}" -eq 1 ]] || die "expected exactly one default StorageClass, found ${n_default}: ${defaults:-none}"
echo "default StorageClass: ${defaults}"

# ---------------------------------------------------------------- 7. cold start
step "Cold start"
if [[ "${CLUSTER_APPLIED}" -eq 1 ]]; then
  apply_s="$(secs "${T_APPLY}" "${T_READY}")"
  plan_s="$(secs "${T_PLAN}" "${T_READY}")"
  tf_ver="$(terraform version -json | jq -r .terraform_version)"
  prov_ver="$(terraform -chdir="${TF_DIR}/cluster" version -json | jq -r '.provider_selections["registry.terraform.io/hashicorp/aws"] // "unknown"')"
  stamp="$(date -u +%FT%TZ)"
  echo "apply-to-Ready ${apply_s} s (the cold-start figure); plan-to-Ready ${plan_s} s (includes the time at the prompt)"
  echo "(WSL monotonic clock: operational times, not measurements)"
  printf '%s apply_to_ready_s=%s plan_to_ready_s=%s terraform=%s aws_provider=%s clock=wsl-monotonic\n' \
    "${stamp}" "${apply_s}" "${plan_s}" "${tf_ver}" "${prov_ver}" >> "${EVID}/cold-start.txt"
  echo "appended to docs/evidence/p5-s1/cold-start.txt"

  # AWS's own timestamps, as a cross-check of the WSL clock (correction 8).
  aws_times="${EVID}/aws-times-up-$(utc_stamp).txt"
  {
    echo "# eks-up.sh ${stamp}: AWS timestamps (operational times, not measurements)"
    echo "wsl_utc_ready=${stamp}"
    echo "cluster ${LAB_CLUSTER} createdAt=$(aws eks describe-cluster --name "${LAB_CLUSTER}" --query cluster.createdAt --output text)"
    for ng in $(aws eks list-nodegroups --cluster-name "${LAB_CLUSTER}" --query 'nodegroups[]' --output text); do
      aws eks describe-nodegroup --cluster-name "${LAB_CLUSTER}" --nodegroup-name "${ng}" \
        --query 'nodegroup.[nodegroupName,createdAt,modifiedAt,status]' --output text \
        | awk '{printf "nodegroup %s createdAt=%s modifiedAt=%s status=%s\n", $1, $2, $3, $4}'
    done
  } | tee "${aws_times}"
else
  echo "cluster root unchanged: no cold-start line (brief Section 8 correction 7)"
fi

cat <<EOF

Done. To use the cluster in your shell:
  export KUBECONFIG=${EKS_KUBECONFIG}
EOF
