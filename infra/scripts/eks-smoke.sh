#!/usr/bin/env bash
# Proves storage, placement and the API server's pod proxy on a fresh EKS
# cluster (brief P5-S1 4.11). In namespace p5-smoke:
#
#   1. one 1Gi PVC per zone (no storageClassName: the default class) and a pod
#      on that zone's db node that writes zone=<zone> to its volume and serves
#      it on port 8080. Every pod Ready within 5 min, on a db node in its zone.
#   2. every PVC Bound; its PV's node affinity names the pod's zone; class gp3.
#   3. /api/v1/namespaces/p5-smoke/pods/<pod>:8080/proxy/index.html returns
#      the pod's zone line (the control plane reaches a pod port).
#   4. for workload and instruments: a pod asking for that role without a
#      toleration stays Pending for 60 s with an untolerated-taint event; the
#      same pod with the toleration runs on that role's node.
#   5. a 3-replica Deployment with no nodeSelector and no toleration lands only
#      on db nodes.
#   6. where CoreDNS and the EBS CSI controller run (recorded, not judged).
#   7. clean-up: the namespace is deleted, the three PVs go, and
#      aws ec2 describe-volumes no longer finds their EBS volumes (5 min).
#
# Checks never stop the script, so clean-up always runs. If the script dies
# half-way, eks-down.sh deletes p5-smoke and every PVC before the destroy.
#
# Output goes to the terminal and to docs/evidence/p5-s1/smoke-<utc>.txt.
# The last line is SMOKE: PASS (exit 0) or SMOKE: FAIL (exit 1).
#
# Changes the cluster and, through the EBS CSI driver, creates and deletes
# three EBS volumes: run it yourself, or approve it by name.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/eks-smoke.sh
set -euo pipefail

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"

# busybox 1.37.0, index digest. Index lists linux/amd64 and linux/arm64/v8;
# busybox --list includes httpd (amd64 variant checked 19 Nov 2026, P5-S1 Phase A).
IMAGE="public.ecr.aws/docker/library/busybox@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec"
NS=p5-smoke
TPL="${REPO_ROOT}/infra/scripts/eks-smoke"
EVID="${REPO_ROOT}/docs/evidence/p5-s1"
READY_S=300
PENDING_S=60
CLEANUP_S=300

need_tools aws kubectl jq
lab_guard
use_eks_kubeconfig
mkdir -p "${EVID}"
LOG="${EVID}/smoke-$(utc_stamp).txt"
exec > >(tee -a "${LOG}") 2>&1

echo "# eks-smoke.sh $(date -u +%FT%TZ), context $(kubectl config current-context), image ${IMAGE}"
mapfile -t ZONES < <(lab_get '.zones[]')

# Renders a template: replaces ${KEY} with VALUE for each KEY=VALUE given.
render() { # template KEY=VALUE...
  local file="$1" kv args=()
  shift
  # -e 's/^//' keeps sed from reading the file name as its script when no
  # KEY=VALUE is given.
  args=(-e 's/^//')
  for kv in "$@"; do
    args+=(-e "s|\${${kv%%=*}}|${kv#*=}|g")
  done
  sed "${args[@]}" "${TPL}/${file}"
}

FAILED=0
check() { # name ok(true|false) detail
  local mark=PASS
  [[ "$2" == true ]] || { mark=FAIL; FAILED=1; }
  printf '%s  %s: %s\n' "${mark}" "$1" "$3"
}

# Prints "<zone> <role>" of the node a pod runs on ("- -" if unscheduled).
pod_node() { # pod
  local node
  node="$(kubectl -n "${NS}" get pod "$1" -o jsonpath='{.spec.nodeName}' 2>/dev/null || true)"
  if [[ -z "${node}" ]]; then echo "- - -"; return; fi
  kubectl get node "${node}" -o json \
    | jq -r '"\(.metadata.name) \(.metadata.labels["topology.kubernetes.io/zone"] // "-") \(.metadata.labels["fyp.io/role"] // "-")"'
}

wait_ready() { # selector-or-pod seconds
  kubectl -n "${NS}" wait --for=condition=Ready "$1" --timeout="$2s" >/dev/null 2>&1
}

# ---------------------------------------------------------------- set-up
step "Namespace ${NS} and one PVC and pod per zone (${ZONES[*]})"
if kubectl get namespace "${NS}" >/dev/null 2>&1; then
  die "namespace ${NS} already exists (an earlier run?). Delete it first: kubectl delete namespace ${NS}"
fi
kubectl apply -f "${TPL}/namespace.yaml"
for z in "${ZONES[@]}"; do
  render pvc.yaml "ZONE=${z}" | kubectl apply -f -
  render pod-zone.yaml "ZONE=${z}" "IMAGE=${IMAGE}" | kubectl apply -f -
done

# ---------------------------------------------------------------- 1. pods
step "Check 1: zone pods Ready within ${READY_S} s, each on a db node in its zone"
t0="$(mono_ns)"
wait_ready "pod -l p5-smoke/check=zone" "${READY_S}" || true
echo "waited +$(secs "${t0}" "$(mono_ns)") s"
for z in "${ZONES[@]}"; do
  pod="smoke-${z}"
  ready="$(kubectl -n "${NS}" get pod "${pod}" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)"
  read -r node nzone nrole <<< "$(pod_node "${pod}")"
  ok=false
  [[ "${ready}" == True && "${nzone}" == "${z}" && "${nrole}" == db ]] && ok=true
  check "1 ${pod}" "${ok}" "Ready=${ready:-none}, node ${node} zone ${nzone} role ${nrole}"
done

# ---------------------------------------------------------------- 2. volumes
step "Check 2: PVCs Bound, PV zone matches the pod, class gp3"
declare -A PV_OF VOL_OF
for z in "${ZONES[@]}"; do
  pvc_json="$(kubectl -n "${NS}" get pvc "smoke-${z}" -o json)"
  phase="$(jq -r '.status.phase' <<< "${pvc_json}")"
  pvc_class="$(jq -r '.spec.storageClassName // "-"' <<< "${pvc_json}")"
  pv="$(jq -r '.spec.volumeName // ""' <<< "${pvc_json}")"
  if [[ -z "${pv}" ]]; then
    check "2 smoke-${z}" false "phase ${phase}, class ${pvc_class}, no PV (kubectl describe pvc and the ebs-csi-controller logs)"
    continue
  fi
  pv_json="$(kubectl get pv "${pv}" -o json)"
  pv_class="$(jq -r '.spec.storageClassName // "-"' <<< "${pv_json}")"
  vol="$(jq -r '.spec.csi.volumeHandle // "-"' <<< "${pv_json}")"
  # Zone terms of the PV's required node affinity, under either key the EBS
  # CSI driver may use.
  pv_zones="$(jq -r '[.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]?
      | select(.key == "topology.kubernetes.io/zone" or .key == "topology.ebs.csi.aws.com/zone")
      | "\(.key)=\(.values | join(","))"] | join(" ")' <<< "${pv_json}")"
  PV_OF[${z}]="${pv}"; VOL_OF[${z}]="${vol}"
  ok=false
  [[ "${phase}" == Bound && "${pvc_class}" == gp3 && "${pv_class}" == gp3 && "${pv_zones}" == *"=${z}"* ]] && ok=true
  check "2 smoke-${z}" "${ok}" "phase ${phase}, PVC class ${pvc_class}, PV ${pv} class ${pv_class}, volume ${vol}, affinity ${pv_zones:-none}"
done

# ---------------------------------------------------------------- 3. pod proxy
step "Check 3: API server pod proxy to port 8080"
for z in "${ZONES[@]}"; do
  pod="smoke-${z}"
  body="$(kubectl get --raw "/api/v1/namespaces/${NS}/pods/${pod}:8080/proxy/index.html" 2>&1 || true)"
  ok=false
  grep -qx "zone=${z}" <<< "${body}" && ok=true
  check "3 ${pod}" "${ok}" "$(tr '\n' ' ' <<< "${body}" | cut -c1-160)"
done

# ---------------------------------------------------------------- 4. taints
step "Check 4: tainted nodes refuse pods without the toleration and take them with it"
for role in workload instruments; do
  render pod-role.yaml "NAME=taint-${role}-plain" "ROLE=${role}" "IMAGE=${IMAGE}" | kubectl apply -f -
done
echo "waiting ${PENDING_S} s"
sleep "${PENDING_S}"
for role in workload instruments; do
  pod="taint-${role}-plain"
  phase="$(kubectl -n "${NS}" get pod "${pod}" -o jsonpath='{.status.phase}')"
  event="$(kubectl -n "${NS}" get events --field-selector "involvedObject.name=${pod},reason=FailedScheduling" -o json \
    | jq -r '[.items[].message] | last // ""')"
  ok=false
  [[ "${phase}" == Pending && "${event}" == *"untolerated taint"*"fyp.io/role"* ]] && ok=true
  check "4 ${pod}" "${ok}" "phase ${phase} after ${PENDING_S} s; event: ${event:-none}"

  pod="taint-${role}-tolerated"
  render pod-role-tolerated.yaml "NAME=${pod}" "ROLE=${role}" "IMAGE=${IMAGE}" | kubectl apply -f -
  wait_ready "pod/${pod}" "${READY_S}" || true
  ready="$(kubectl -n "${NS}" get pod "${pod}" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)"
  read -r node nzone nrole <<< "$(pod_node "${pod}")"
  ok=false
  [[ "${ready}" == True && "${nrole}" == "${role}" ]] && ok=true
  check "4 ${pod}" "${ok}" "Ready=${ready:-none}, node ${node} zone ${nzone} role ${nrole}"
done

# ---------------------------------------------------------------- 5. untargeted
step "Check 5: no nodeSelector, no toleration: db nodes only"
render deployment-untargeted.yaml "IMAGE=${IMAGE}" | kubectl apply -f -
kubectl -n "${NS}" rollout status deployment/untargeted --timeout="${READY_S}s" || true
placed="$(kubectl -n "${NS}" get pods -l p5-smoke/check=untargeted -o json \
  | jq -r '.items[] | "\(.metadata.name) \(.spec.nodeName // "-")"')"
n=0; on_db=0; detail=""
while read -r pod node; do
  [[ -n "${pod}" ]] || continue
  n=$(( n + 1 ))
  role="-"
  [[ "${node}" != "-" ]] && role="$(kubectl get node "${node}" -o jsonpath='{.metadata.labels.fyp\.io/role}')"
  [[ "${role}" == db ]] && on_db=$(( on_db + 1 ))
  detail+="${pod}->${node}(${role}) "
done <<< "${placed}"
ok=false
[[ "${n}" -eq 3 && "${on_db}" -eq 3 ]] && ok=true
check "5 untargeted" "${ok}" "${on_db} of ${n} pods on db nodes: ${detail}"

# ---------------------------------------------------------------- 6. system pods
step "Check 6 (recorded, not judged): CoreDNS and EBS CSI controller placement"
for sel in k8s-app=kube-dns app=ebs-csi-controller; do
  kubectl -n kube-system get pods -l "${sel}" -o json | jq -r '.items[] | "\(.metadata.name) \(.spec.nodeName // "-")"' \
    | while read -r pod node; do
        role="-"
        [[ "${node}" != "-" ]] && role="$(kubectl get node "${node}" -o jsonpath='{.metadata.labels.fyp\.io/role} {.metadata.labels.topology\.kubernetes\.io/zone}')"
        echo "  ${pod} on ${node} (${role})"
      done
done

# ---------------------------------------------------------------- 7. clean-up
step "Clean-up: namespace, PVs, EBS volumes"
kubectl delete namespace "${NS}" --wait=true --timeout="${CLEANUP_S}s" || true
t0="$(mono_ns)"
pvs="${PV_OF[*]:-}"
vols="${VOL_OF[*]:-}"
left_pv=""; left_vol=""
while :; do
  left_pv=""
  for pv in ${pvs}; do
    kubectl get pv "${pv}" >/dev/null 2>&1 && left_pv+=" ${pv}"
  done
  left_vol=""
  if [[ -n "${vols// /}" ]]; then
    left_vol="$(aws ec2 describe-volumes --filters "Name=volume-id,Values=${vols// /,}" \
      --query 'Volumes[].[VolumeId,State]' --output text | tr '\t\n' ': ')"
  fi
  [[ -z "${left_pv}" && -z "${left_vol// /}" ]] && break
  now="$(mono_ns)"
  (( (now - t0) / 1000000000 < CLEANUP_S )) || break
  echo "  left: PVs${left_pv:- none}; volumes ${left_vol:-none}; +$(secs "${t0}" "${now}") s"
  sleep 10
done
ns_left="$(kubectl get namespace "${NS}" -o name 2>/dev/null || true)"
ok=false
[[ -z "${ns_left}" && -z "${left_pv}" && -z "${left_vol// /}" && -n "${vols// /}" ]] && ok=true
check "7 clean-up" "${ok}" "namespace ${ns_left:-gone}; PVs${left_pv:- gone} (${pvs:-none recorded}); EBS volumes ${left_vol:-gone} (${vols:-none recorded}); +$(secs "${t0}" "$(mono_ns)") s"

echo
echo "evidence: docs/evidence/p5-s1/$(basename "${LOG}")"
if [[ "${FAILED}" -eq 0 ]]; then
  echo "SMOKE: PASS"
  exit 0
fi
echo "SMOKE: FAIL"
exit 1
