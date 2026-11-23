#!/usr/bin/env bash
# Builds the EKS cluster in the Learner Lab account (brief P5-S1 4.8):
#
#   1. checks: tools, lab_guard (lab account, profile fyp-lab), session timer
#   2. the state bucket must exist (infra/scripts/tf-state-bucket.sh makes it)
#   3. Terraform root `network`, then root `cluster`: init, plan; apply only
#      after confirm, and only when the plan has changes
#   4. kubeconfig at $HOME/.kube/fyp-eks (context fyp-eks), mode 600
#   5. waits up to 15 min for 5 Ready nodes; prints zones, arch, roles, taints
#   6. cold-start time, when the cluster root actually applied, written as
#      soon as the nodes are Ready, before storage
#   7. applies local-path-provisioner and its StorageClass local-path
#      (correction 13); waits for the provisioner; exactly one default class
#
# Times are taken on two clocks at the same points (brief Section 8
# correction 15 item 1): the wall clock (date +%s.%N, UTC) first, and the
# monotonic clock (D178) second. In WSL the monotonic clock stops while the VM
# is paused (cycle 1 lost about 130 s), so the wall-clock span is the
# cold-start figure. AWS's own timestamps (the NAT gateway's CreateTime,
# cluster createdAt, node groups' createdAt / modifiedAt) are recorded beside
# them as a cross-check (correction 8). All are operational times, not
# measurements.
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
T_PLAN=""; T_APPLY=""; W_PLAN=""; W_APPLY=""; CLUSTER_APPLIED=0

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

  if [[ "${root}" == cluster ]]; then W_PLAN="$(wall_s)"; T_PLAN="$(mono_ns)"; fi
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
      if [[ "${root}" == cluster ]]; then W_APPLY="$(wall_s)"; T_APPLY="$(mono_ns)"; fi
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
W_READY="$(wall_s)"; T_READY="$(mono_ns)"
kubectl get nodes -L topology.kubernetes.io/zone,kubernetes.io/arch,fyp.io/role
echo
echo "Taints:"
kubectl get nodes -o json | jq -r '.items[]
  | "  \(.metadata.name)  role=\(.metadata.labels["fyp.io/role"] // "-")  taints=\(
      [.spec.taints[]? | "\(.key)=\(.value // ""):\(.effect)"] | if length == 0 then "none" else join(",") end)"'

# ---------------------------------------------------------------- 6. cold start
# Written the moment 5 nodes are Ready, before storage, so a later failure
# cannot lose it (cycle 2 lost its figure that way). A later failure still
# ends the script non-zero.
step "Cold start"
if [[ "${CLUSTER_APPLIED}" -eq 1 ]]; then
  apply_w="$(wsecs "${W_APPLY}" "${W_READY}")"
  plan_w="$(wsecs "${W_PLAN}" "${W_READY}")"
  apply_s="$(secs "${T_APPLY}" "${T_READY}")"
  plan_s="$(secs "${T_PLAN}" "${T_READY}")"
  tf_ver="$(terraform version -json | jq -r .terraform_version)"
  prov_ver="$(terraform -chdir="${TF_DIR}/cluster" version -json | jq -r '.provider_selections["registry.terraform.io/hashicorp/aws"] // "unknown"')"
  stamp="$(date -u -d "@${W_READY}" +%FT%TZ)"

  # AWS cross-check: the NAT gateway is the cluster root's first resource with
  # an AWS creation time; from it to Ready on the wall clock.
  nat_created="$(aws ec2 describe-nat-gateways \
    --filter "Name=tag:Name,Values=${LAB_CLUSTER}" Name=state,Values=available \
    --query 'NatGateways[0].CreateTime' --output text 2>/dev/null || echo None)"
  if [[ -n "${nat_created}" && "${nat_created}" != None ]]; then
    aws_s="$(wsecs "$(date -u -d "${nat_created}" +%s.%N)" "${W_READY}")"
  else
    aws_s=unknown
  fi

  echo "apply-to-Ready ${apply_w} s wall clock (the cold-start figure), ${apply_s} s monotonic"
  echo "plan-to-Ready ${plan_w} s wall clock, ${plan_s} s monotonic (includes the time at the prompt)"
  echo "AWS cross-check: NAT gateway CreateTime ${nat_created} to Ready ${aws_s} s"
  echo "(operational times, not measurements)"
  printf '%s apply_to_ready_wall_s=%s plan_to_ready_wall_s=%s apply_to_ready_mono_s=%s plan_to_ready_mono_s=%s nat_created_to_ready_s=%s terraform=%s aws_provider=%s\n' \
    "${stamp}" "${apply_w}" "${plan_w}" "${apply_s}" "${plan_s}" "${aws_s}" "${tf_ver}" "${prov_ver}" >> "${EVID}/cold-start.txt"
  echo "appended to docs/evidence/p5-s1/cold-start.txt"

  # AWS's own timestamps, as a cross-check of the WSL clocks (correction 8).
  aws_times="${EVID}/aws-times-up-$(utc_stamp).txt"
  {
    echo "# eks-up.sh ${stamp}: AWS timestamps (operational times, not measurements)"
    echo "wsl_utc_ready=${stamp}"
    echo "nat_gateway createTime=${nat_created}"
    echo "cluster ${LAB_CLUSTER} createdAt=$(aws eks describe-cluster --name "${LAB_CLUSTER}" --query cluster.createdAt --output text)"
    for ng in $(aws eks list-nodegroups --cluster-name "${LAB_CLUSTER}" --query 'nodegroups[]' --output text); do
      aws eks describe-nodegroup --cluster-name "${LAB_CLUSTER}" --nodegroup-name "${ng}" \
        --query 'nodegroup.[nodegroupName,createdAt,modifiedAt,status,releaseVersion,amiType]' --output text \
        | awk '{for (i = 5; i <= 6; i++) if ($i == "" || $i == "None") $i = "-"; printf "nodegroup %s createdAt=%s modifiedAt=%s status=%s releaseVersion=%s amiType=%s\n", $1, $2, $3, $4, $5, $6}'
    done
  } | tee "${aws_times}"
else
  echo "cluster root unchanged: no cold-start line (brief Section 8 correction 7)"
fi

# ---------------------------------------------------------------- 7. storage
step "Storage: local-path-provisioner, StorageClass local-path"
eks_apply "${SC_MANIFEST}"
kubectl -n local-path-storage rollout status deployment/local-path-provisioner --timeout=300s
kubectl get storageclass
defaults="$(kubectl get storageclass -o json \
  | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"] == "true") | .metadata.name] | join(" ")')"
n_default="$(wc -w <<< "${defaults}")"
[[ "${n_default}" -eq 1 ]] || die "expected exactly one default StorageClass, found ${n_default}: ${defaults:-none}"
echo "default StorageClass: ${defaults}"

cat <<EOF

Done. To use the cluster in your shell:
  export KUBECONFIG=${EKS_KUBECONFIG}
EOF
