#!/usr/bin/env bash
# Proves storage, placement and the API server's pod proxy on a fresh EKS
# cluster (brief P5-S1 4.11, correction 13). In namespace p5-smoke:
#
#   1. one PVC per zone (no storageClassName: the default class) and a pod on
#      that zone's db node that writes zone=<zone> to its volume and serves it
#      on port 8080. Every pod Ready within 5 min, on a db node in its zone.
#   2. every PVC Bound, class local-path; the PV's node affinity names the node
#      the pod runs on, and that node's zone label is the pod's zone.
#   3. /api/v1/namespaces/p5-smoke/pods/<pod>:8080/proxy/index.html returns
#      the pod's zone line (the control plane reaches a pod port).
#   4. for workload and instruments: a pod asking for that role without a
#      toleration stays Pending for 60 s with an untolerated-taint event; the
#      same pod with the toleration runs on that role's node.
#   5. a 3-replica Deployment with no nodeSelector and no toleration lands only
#      on db nodes.
#   6. where CoreDNS and the local-path-provisioner run (recorded, not judged).
#   7. persistence: the first zone's pod is deleted and recreated on the same
#      PVC; index.html reads back unchanged (a Patroni process kill relies on
#      exactly this).
#   8. exactly one StorageClass is marked default; any other class is recorded.
#   9. instruments storage: a pod with the instruments toleration and
#      nodeSelector, on a PVC with no storageClassName, Ready within 5 min, its
#      PV on the instruments node (correction 14; step 2's Prometheus).
#  10. clean-up: the namespace is deleted and the four PVs go (5 min).
#
# Volumes are local-path directories on the db nodes' root volumes (correction
# 13): no EBS volume is created, so the clean-up has none to look for.
#
# Checks never stop the script, so clean-up always runs. If the script dies
# half-way, eks-down.sh deletes p5-smoke and every PVC before the destroy.
#
# Output goes to the terminal and to docs/evidence/p5-s1/smoke-<utc>.txt.
# The last line is SMOKE: PASS (exit 0) or SMOKE: FAIL (exit 1).
#
# Changes the cluster: run it yourself, or approve it by name.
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
CLASS=local-path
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

# Prints "<node> <zone> <role> <hostname-label>" of the node a pod runs on
# ("- - - -" if unscheduled).
pod_node() { # pod
  local node
  node="$(kubectl -n "${NS}" get pod "$1" -o jsonpath='{.spec.nodeName}' 2>/dev/null || true)"
  if [[ -z "${node}" ]]; then echo "- - - -"; return; fi
  kubectl get node "${node}" -o json \
    | jq -r '"\(.metadata.name) \(.metadata.labels["topology.kubernetes.io/zone"] // "-") \(.metadata.labels["fyp.io/role"] // "-") \(.metadata.labels["kubernetes.io/hostname"] // "-")"'
}

pod_ready() { # pod -> True/False/empty
  kubectl -n "${NS}" get pod "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true
}

wait_ready() { # selector-or-pod seconds
  kubectl -n "${NS}" wait --for=condition=Ready "$1" --timeout="$2s" >/dev/null 2>&1
}

read_index() { # pod
  kubectl get --raw "/api/v1/namespaces/${NS}/pods/$1:8080/proxy/index.html" 2>&1 || true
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
  ready="$(pod_ready "${pod}")"
  read -r node nzone nrole _ <<< "$(pod_node "${pod}")"
  ok=false
  [[ "${ready}" == True && "${nzone}" == "${z}" && "${nrole}" == db ]] && ok=true
  check "1 ${pod}" "${ok}" "Ready=${ready:-none}, node ${node} zone ${nzone} role ${nrole}"
done

# ---------------------------------------------------------------- 2. volumes
step "Check 2: PVCs Bound, class ${CLASS}, PV on the pod's node, node in the pod's zone"
declare -A PV_OF
for z in "${ZONES[@]}"; do
  pod="smoke-${z}"
  pvc_json="$(kubectl -n "${NS}" get pvc "smoke-${z}" -o json)"
  phase="$(jq -r '.status.phase' <<< "${pvc_json}")"
  pvc_class="$(jq -r '.spec.storageClassName // "-"' <<< "${pvc_json}")"
  pv="$(jq -r '.spec.volumeName // ""' <<< "${pvc_json}")"
  if [[ -z "${pv}" ]]; then
    check "2 smoke-${z}" false "phase ${phase}, class ${pvc_class}, no PV (kubectl describe pvc; kubectl -n local-path-storage logs deploy/local-path-provisioner)"
    continue
  fi
  PV_OF[${z}]="${pv}"
  pv_json="$(kubectl get pv "${pv}" -o json)"
  pv_class="$(jq -r '.spec.storageClassName // "-"' <<< "${pv_json}")"
  pv_path="$(jq -r '.spec.hostPath.path // .spec.local.path // "-"' <<< "${pv_json}")"
  pv_hosts="$(jq -r '[.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]?
      | select(.key == "kubernetes.io/hostname") | .values[]] | join(",")' <<< "${pv_json}")"
  read -r node nzone _ nhost <<< "$(pod_node "${pod}")"
  ok=false
  [[ "${phase}" == Bound && "${pvc_class}" == "${CLASS}" && "${pv_class}" == "${CLASS}" \
     && "${pv_hosts}" == "${nhost}" && "${nzone}" == "${z}" ]] && ok=true
  check "2 smoke-${z}" "${ok}" "phase ${phase}, PVC class ${pvc_class}, PV ${pv} class ${pv_class} path ${pv_path}, PV node affinity hostname ${pv_hosts:-none}; pod on ${node} (hostname ${nhost}, zone ${nzone})"
done

# ---------------------------------------------------------------- 3. pod proxy
step "Check 3: API server pod proxy to port 8080"
for z in "${ZONES[@]}"; do
  pod="smoke-${z}"
  body="$(read_index "${pod}")"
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
  # Kubernetes 1.36's event counts nodes with "untolerated taint(s)" but does
  # not name the taint, so the taint is read from the node(s) the pod's
  # selector matches: each must carry fyp.io/role=<role>:NoSchedule.
  taints="$(kubectl get nodes -l "fyp.io/role=${role}" -o json | jq -r '[.items[]
    | "\(.metadata.name):\([.spec.taints[]? | select(.key == "fyp.io/role") | "\(.key)=\(.value):\(.effect)"] | join(","))"] | join(" ")')"
  tainted_ok=false
  if [[ -n "${taints}" ]] && ! tr ' ' '\n' <<< "${taints}" | grep -qv ":fyp.io/role=${role}:NoSchedule$"; then
    tainted_ok=true
  fi
  ok=false
  [[ "${phase}" == Pending && "${event}" == *"untolerated taint"* && "${tainted_ok}" == true ]] && ok=true
  check "4 ${pod}" "${ok}" "phase ${phase} after ${PENDING_S} s; selector-matching node taint: ${taints:-none}; event: ${event:-none}"

  pod="taint-${role}-tolerated"
  render pod-role-tolerated.yaml "NAME=${pod}" "ROLE=${role}" "IMAGE=${IMAGE}" | kubectl apply -f -
  wait_ready "pod/${pod}" "${READY_S}" || true
  ready="$(pod_ready "${pod}")"
  read -r node nzone nrole _ <<< "$(pod_node "${pod}")"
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
step "Check 6 (recorded, not judged): CoreDNS and local-path-provisioner placement"
for nssel in kube-system:k8s-app=kube-dns local-path-storage:app=local-path-provisioner; do
  kubectl -n "${nssel%%:*}" get pods -l "${nssel#*:}" -o json | jq -r '.items[] | "\(.metadata.name) \(.spec.nodeName // "-")"' \
    | while read -r pod node; do
        role="-"
        [[ "${node}" != "-" ]] && role="$(kubectl get node "${node}" -o jsonpath='{.metadata.labels.fyp\.io/role} {.metadata.labels.topology\.kubernetes\.io/zone}')"
        echo "  ${nssel%%:*}/${pod} on ${node} (${role})"
      done
done

# ---------------------------------------------------------------- 7. persistence
z="${ZONES[0]}"
pod="smoke-${z}"
step "Check 7: persistence: delete ${pod}, recreate it on the same PVC, read index.html back"
before="$(read_index "${pod}")"
read -r node_before _ _ _ <<< "$(pod_node "${pod}")"
kubectl -n "${NS}" delete pod "${pod}" --wait=true --timeout=120s
render pod-zone.yaml "ZONE=${z}" "IMAGE=${IMAGE}" | kubectl apply -f -
wait_ready "pod/${pod}" "${READY_S}" || true
after="$(read_index "${pod}")"
read -r node_after _ _ _ <<< "$(pod_node "${pod}")"
ok=false
[[ -n "${before}" && "${after}" == "${before}" ]] && grep -qx "zone=${z}" <<< "${after}" && ok=true
check "7 ${pod}" "${ok}" "before [$(tr '\n' ' ' <<< "${before}" | cut -c1-80)] on ${node_before}; after [$(tr '\n' ' ' <<< "${after}" | cut -c1-80)] on ${node_after}"

# ---------------------------------------------------------------- 8. default class
step "Check 8: exactly one default StorageClass"
classes="$(kubectl get storageclass -o json | jq -r '.items[]
  | "\(.metadata.name) \(.provisioner) default=\(.metadata.annotations["storageclass.kubernetes.io/is-default-class"] // "false")"')"
while read -r line; do echo "  ${line}"; done <<< "${classes}"
defaults="$(awk '$3 == "default=true" {print $1}' <<< "${classes}" | tr '\n' ' ')"
others="$(awk -v c="${CLASS}" '$1 != c {print $1 " (" $2 ")"}' <<< "${classes}" | tr '\n' ' ')"
ok=false
[[ "${defaults}" == "${CLASS} " ]] && ok=true
check "8 default class" "${ok}" "default: ${defaults:-none}; other classes: ${others:-none}"

# ---------------------------------------------------------------- 9. instruments storage
step "Check 9: storage on the tainted instruments node"
render instruments-pvc-pod.yaml "IMAGE=${IMAGE}" | kubectl apply -f -
t0="$(mono_ns)"
wait_ready "pod/smoke-instruments" "${READY_S}" || true
waited="$(secs "${t0}" "$(mono_ns)")"
ready="$(pod_ready smoke-instruments)"
read -r node _ nrole nhost <<< "$(pod_node smoke-instruments)"
pv="$(kubectl -n "${NS}" get pvc smoke-instruments -o jsonpath='{.spec.volumeName}' 2>/dev/null || true)"
pv_hosts="-"; pv_class="-"
if [[ -n "${pv}" ]]; then
  PV_OF[instruments]="${pv}"
  pv_json="$(kubectl get pv "${pv}" -o json)"
  pv_class="$(jq -r '.spec.storageClassName // "-"' <<< "${pv_json}")"
  pv_hosts="$(jq -r '[.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]?
      | select(.key == "kubernetes.io/hostname") | .values[]] | join(",")' <<< "${pv_json}")"
fi
ok=false
[[ "${ready}" == True && "${nrole}" == instruments && -n "${pv}" && "${pv_class}" == "${CLASS}" && "${pv_hosts}" == "${nhost}" ]] && ok=true
check "9 smoke-instruments" "${ok}" "Ready=${ready:-none} after +${waited} s, node ${node} role ${nrole}; PV ${pv:-none} class ${pv_class}, node affinity hostname ${pv_hosts:-none}"

# ---------------------------------------------------------------- 10. clean-up
step "Check 10: clean-up: namespace and PVs"
kubectl delete namespace "${NS}" --wait=true --timeout="${CLEANUP_S}s" || true
t0="$(mono_ns)"
pvs="${PV_OF[*]:-}"
left_pv=""
while :; do
  left_pv=""
  for pv in ${pvs}; do
    if kubectl get pv "${pv}" >/dev/null 2>&1; then left_pv+=" ${pv}"; fi
  done
  [[ -z "${left_pv}" ]] && break
  now="$(mono_ns)"
  (( (now - t0) / 1000000000 < CLEANUP_S )) || break
  echo "  left: PVs${left_pv}; +$(secs "${t0}" "${now}") s"
  sleep 10
done
ns_left="$(kubectl get namespace "${NS}" -o name 2>/dev/null || true)"
ok=false
[[ -z "${ns_left}" && -z "${left_pv}" && -n "${pvs// /}" ]] && ok=true
check "10 clean-up" "${ok}" "namespace ${ns_left:-gone}; PVs${left_pv:- gone} (${pvs:-none recorded}); +$(secs "${t0}" "$(mono_ns)") s"

echo
echo "evidence: docs/evidence/p5-s1/$(basename "${LOG}")"
if [[ "${FAILED}" -eq 0 ]]; then
  echo "SMOKE: PASS"
  exit 0
fi
echo "SMOKE: FAIL"
exit 1
