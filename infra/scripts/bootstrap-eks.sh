#!/usr/bin/env bash
# Builds the phase 4 stack on the EKS cluster that eks-up.sh made (brief P5-S2
# 4.5). The user runs it in their own terminal.
#
#    1. checks: tools, lab_guard, the EKS kubeconfig, an EKS API server
#       (*.eks.amazonaws.com, correction 13);
#       FYP_TARGET=eks for every child script (D225)
#    2. check-eks-values.sh: the EKS values render the kind images (D223)
#    3. wait up to 180 s for 5 Ready nodes
#    4. namespace data + Patroni Secret             (create-secrets.sh)
#    5. Helm release data-layer: etcd + Patroni     (values-eks.yaml)
#    6. wait for one Patroni leader and two streaming replicas
#    7. namespace monitoring + Grafana Secret, Helm release observability
#    8. namespace experiment                        (eks_apply, D226)
#    9. namespace wallet + wallet Secrets, Helm release db-routing
#   10. Helm release wallet (db-init hook), --timeout 10m
#   11. Helm release loadgen, --timeout 10m
#   12. Chaos Mesh 2.8.8                            (chaos-mesh-install.sh, D240:
#       sha256-checked chart, render check, namespace through eks_apply,
#       install once, webhook check with a PodChaos that selects no pod)
#   13. freeze-kill.sh --check, then --drill, on one streaming Patroni replica
#       (brief P5-S3 P1, Section 10 correction 6): a real freeze and kill on
#       this cluster's nodes before any run; the replica restarts once
#   14. evidence snapshot                           (gate-snapshot.sh bootstrap-eks)
#   15. node record: docs/evidence/${EV_DIR_NAME}/nodes-<utc>.txt
#   16. total time and the port-forward commands
#
# No Traefik and no ingress namespace on EKS. Every helm install passes
# --disable-openapi-validation (D222): helm would otherwise download the API
# server's OpenAPI schema on every install; the server still validates
# (fieldValidation=Strict). Releases are only ever installed, never upgraded
# (D176, D83): absent -> install, deployed -> skip, anything else -> stop with
# the inspect/remove hints. A second run installs nothing and changes no pod.
#
# Every step header carries the elapsed time on the wall clock and on the
# monotonic clock. The whole output, headers included, is also written to
# docs/evidence/${EV_DIR_NAME}/bootstrap-<utc>.txt. EV_DIR_NAME and EV_TAG
# come from FYP_EV_STEP in lib/aws-lab.sh (p5-s3, p5s3) and are exported to
# every child script (brief P5-S3 Section 10 corrections 4 and 12).
#
# Usage: infra/scripts/bootstrap-eks.sh
set -euo pipefail

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"
# shellcheck source=SCRIPTDIR/lib/helm-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/helm-release.sh"

[[ $# -eq 0 ]] || { echo "usage: $0" >&2; exit 2; }

CHARTS="${REPO_ROOT}/infra/charts"
MANIFESTS="${REPO_ROOT}/infra/manifests"
SCRIPTS="${REPO_ROOT}/infra/scripts"
export EV_DIR_NAME EV_TAG
EV_DIR="${REPO_ROOT}/docs/evidence/${EV_DIR_NAME:-p5-s2}"
PATRONI_WAIT_SECONDS=600
STAMP="$(utc_stamp)"
mkdir -p "${EV_DIR}"
LOG="${EV_DIR}/bootstrap-${STAMP}.txt"
exec > >(tee "${LOG}") 2>&1

# gate-snapshot.sh writes under docs/evidence relative to the working directory.
cd "${REPO_ROOT}"

W0="$(wall_s)"; T0="$(mono_ns)"
W_STEP="${W0}"; T_STEP="${T0}"
# Header: step title, then elapsed since the start and the step's own start.
estep() { # title
  local w t
  w="$(wall_s)"; t="$(mono_ns)"
  if [[ "${W_STEP}" != "${W0}" ]]; then
    printf '    (previous step: %s s wall, %s s monotonic)\n' "$(wsecs "${W_STEP}" "${w}")" "$(secs "${T_STEP}" "${t}")"
  fi
  W_STEP="${w}"; T_STEP="${t}"
  step "$* [+$(wsecs "${W0}" "${w}") s wall, +$(secs "${T0}" "${t}") s monotonic, $(date -u +%FT%TZ)]"
}

# ---------------------------------------------------------------- 1. checks
estep "1/16 Checks"
need_tools aws kubectl helm jq python3 openssl git
lab_guard
use_eks_kubeconfig
export FYP_TARGET=eks
require_eks_context
echo "Evidence: ${LOG#"${REPO_ROOT}/"}"

# ---------------------------------------------------------------- 2. values
estep "2/16 check-eks-values.sh"
"${SCRIPTS}/check-eks-values.sh" > "${EV_DIR}/check-eks-values-${STAMP}.txt" \
  || { cat "${EV_DIR}/check-eks-values-${STAMP}.txt"; die "check-eks-values.sh failed; nothing installed"; }
grep -E '^(== |IMAGES:|CHART:|CHECK-EKS-VALUES:)' "${EV_DIR}/check-eks-values-${STAMP}.txt"

# ---------------------------------------------------------------- 3. nodes
estep "3/16 Waiting up to 180 s for 5 Ready nodes"
deadline=$(( $(mono_ns) + 180 * 1000000000 ))
while :; do
  ready="$(kubectl get nodes -o json | jq '[.items[] | select(any(.status.conditions[]; .type == "Ready" and .status == "True"))] | length')" || ready=0
  [[ "${ready}" -ge 5 ]] && break
  (( $(mono_ns) < deadline )) || die "only ${ready} Ready nodes after 180 s"
  echo "${ready} Ready nodes; retrying in 5 s"
  sleep 5
done
kubectl get nodes -L fyp.io/role -L topology.kubernetes.io/zone

# ---------------------------------------------------------------- 4. data secret
estep "4/16 Namespace 'data' and Patroni Secret"
"${SCRIPTS}/create-secrets.sh"

# ---------------------------------------------------------------- 5. data-layer
estep "5/16 Helm release 'data-layer'"
# Never upgraded: any data-layer upgrade rolls the Patroni pods (D83).
if needs_install data-layer data; then
  helm install data-layer "${CHARTS}/data-layer" -n data \
    -f "${CHARTS}/data-layer/values-eks.yaml" --disable-openapi-validation
fi

# ---------------------------------------------------------------- 6. Patroni
estep "6/16 Waiting for etcd and Patroni"
kubectl -n data rollout status statefulset/etcd --timeout=300s
kubectl -n data rollout status statefulset/patroni --timeout="${PATRONI_WAIT_SECONDS}s"
# As bootstrap-local.sh:127-148: ask Patroni (REST /cluster through the API
# server) until it reports one leader and two streaming replicas.
deadline=$(( $(mono_ns) + PATRONI_WAIT_SECONDS * 1000000000 ))
while :; do
  leaders=0; streaming=0
  for pod in patroni-0 patroni-1 patroni-2; do
    if json="$(kubectl get --raw "/api/v1/namespaces/data/pods/${pod}:8008/proxy/cluster" 2>/dev/null)"; then
      leaders="$(jq '[.members[] | select(.role == "leader")] | length' <<< "${json}")"
      streaming="$(jq '[.members[] | select(.state == "streaming")] | length' <<< "${json}")"
      break
    fi
  done
  if [[ "${leaders}" -eq 1 && "${streaming}" -eq 2 ]]; then
    echo "Patroni: 1 leader, 2 streaming replicas."
    break
  fi
  (( $(mono_ns) < deadline )) || die "Patroni not healthy after ${PATRONI_WAIT_SECONDS}s (leaders=${leaders}, streaming=${streaming})"
  echo "Patroni not ready yet (leaders=${leaders}, streaming=${streaming}); retrying in 5 s"
  sleep 5
done

# ---------------------------------------------------------------- 7. observability
estep "7/16 Namespace 'monitoring', Grafana Secret, Helm release 'observability'"
"${SCRIPTS}/create-grafana-secret.sh"
if needs_install observability monitoring; then
  helm install observability "${CHARTS}/observability" -n monitoring \
    -f "${CHARTS}/observability/values-eks.yaml" --disable-openapi-validation
fi
kubectl -n monitoring rollout status statefulset/prometheus --timeout=300s
kubectl -n monitoring rollout status deployment/grafana --timeout=300s

# ---------------------------------------------------------------- 8. experiment
estep "8/16 Namespace 'experiment'"
eks_apply "${MANIFESTS}/namespace-experiment.yaml"

# ---------------------------------------------------------------- 9. db-routing
estep "9/16 Namespace 'wallet', wallet Secrets, Helm release 'db-routing'"
"${SCRIPTS}/create-wallet-secrets.sh"
if needs_install db-routing data; then
  helm install db-routing "${CHARTS}/db-routing" -n data \
    -f "${CHARTS}/db-routing/values-eks.yaml" --disable-openapi-validation
fi
kubectl -n data rollout status deployment/haproxy --timeout=300s
kubectl -n data rollout status deployment/pgbouncer --timeout=300s

# ---------------------------------------------------------------- 10. wallet
estep "10/16 Helm release 'wallet'"
# The pre-install hook runs db-init first (D172); Helm waits for it up to
# --timeout. 10m: the first pull of the wallet image goes through the NAT
# gateway, and db-init has to finish inside the timeout.
if needs_install wallet wallet; then
  helm install wallet "${CHARTS}/wallet" -n wallet \
    -f "${CHARTS}/wallet/values-eks.yaml" --timeout 10m --disable-openapi-validation
fi
for deploy in account transaction query notification; do
  kubectl -n wallet rollout status "deployment/${deploy}" --timeout=600s
done

# ---------------------------------------------------------------- 11. loadgen
estep "11/16 Helm release 'loadgen'"
# Never upgraded here: an upgrade restarts loadgen-0 and would end a run.
if needs_install loadgen experiment; then
  helm install loadgen "${CHARTS}/loadgen" -n experiment \
    -f "${CHARTS}/loadgen/values-eks.yaml" --timeout 10m --disable-openapi-validation
fi
kubectl -n experiment rollout status statefulset/loadgen --timeout=600s

# ---------------------------------------------------------------- 12. Chaos Mesh
estep "12/16 Chaos Mesh (chaos-mesh-install.sh)"
FYP_TARGET=eks "${SCRIPTS}/chaos-mesh-install.sh"

# ---------------------------------------------------------------- 13. freeze-kill check and drill
estep "13/16 freeze-kill.sh --check and --drill on one Patroni replica"
# A streaming replica from Patroni /cluster (any member answers). The drill
# freezes it, kills it 5 s later and waits until it streams again; never the
# leader (freeze-kill.sh refuses it).
REPLICA=""
for pod in patroni-0 patroni-1 patroni-2; do
  if json="$(kubectl get --raw "/api/v1/namespaces/data/pods/${pod}:8008/proxy/cluster" 2>/dev/null)"; then
    REPLICA="$(jq -r '[.members[] | select(.role != "leader" and .state == "streaming") | .name][0] // ""' <<< "${json}")"
    break
  fi
done
[[ -n "${REPLICA}" ]] || die "no streaming Patroni replica for the freeze-kill check"
echo "replica: ${REPLICA}"
"${SCRIPTS}/freeze-kill.sh" --check "${REPLICA}" || die "freeze-kill.sh --check ${REPLICA} failed: no fault can be issued on this cluster"
"${SCRIPTS}/freeze-kill.sh" --drill "${REPLICA}" || die "freeze-kill.sh --drill ${REPLICA} failed (if a container is left frozen: freeze-kill.sh --kill-frozen ${REPLICA}, never a thaw)"

# ---------------------------------------------------------------- 14. snapshot
estep "14/16 Evidence snapshot"
"${SCRIPTS}/gate-snapshot.sh" bootstrap-eks

# ---------------------------------------------------------------- 15. node record
estep "15/16 Node record"
NODES_OUT="${EV_DIR}/nodes-${STAMP}.txt"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
kubectl get nodes -o json > "${WORK}/nodes.json"
kubectl describe nodes > "${WORK}/describe.txt"
kubectl get pods -A -o wide --sort-by=.spec.nodeName > "${WORK}/pods.txt"
kubectl version -o json > "${WORK}/version.json"
python3 -I - "${WORK}/nodes.json" "${WORK}/describe.txt" > "${NODES_OUT}" <<'PY'
import json, re, sys

nodes = json.load(open(sys.argv[1], encoding="utf-8"))["items"]
# "Allocated resources" block per node from `kubectl describe nodes`.
blocks, name, cur = {}, None, None
for line in open(sys.argv[2], encoding="utf-8"):
    m = re.match(r"^Name:\s+(\S+)", line)
    if m:
        name, cur = m.group(1), None
        continue
    if line.startswith("Allocated resources:"):
        cur = blocks.setdefault(name, [])
        continue
    if cur is not None:
        if line.strip() == "" or re.match(r"^\S", line):
            cur = None
        else:
            cur.append(line.rstrip("\n"))
print(f"# node record, {len(nodes)} nodes")
for n in sorted(nodes, key=lambda x: (x["metadata"]["labels"].get("fyp.io/role", ""), x["metadata"]["name"])):
    lab = n["metadata"]["labels"]
    info = n["status"]["nodeInfo"]
    print(f"\n== {n['metadata']['name']}")
    print(f"role {lab.get('fyp.io/role', '-')}  zone {lab.get('topology.kubernetes.io/zone', '-')}  "
          f"instance type {lab.get('node.kubernetes.io/instance-type', '-')}  arch {lab.get('kubernetes.io/arch', '-')}")
    print("allocatable " + json.dumps(n["status"].get("allocatable", {}), sort_keys=True))
    print("nodeInfo kubelet {kubeletVersion}, OS image {osImage}, kernel {kernelVersion}, runtime {containerRuntimeVersion}".format(**info))
    for k in sorted(lab):
        if k.startswith("eks.amazonaws.com/"):
            print(f"label {k}={lab[k]}")
    print("Allocated resources:")
    for line in blocks.get(n["metadata"]["name"], ["  (not found in kubectl describe)"]):
        print(line)
PY
{ echo; echo "== pods (kubectl get pods -A -o wide)"; cat "${WORK}/pods.txt"
  echo; echo "== kubectl version -o json"; cat "${WORK}/version.json"; } >> "${NODES_OUT}"
grep -E '^(== |role |label eks.amazonaws.com/nodegroup=)' "${NODES_OUT}" | grep -v '^== pods\|^== kubectl' || true
echo "Node record: ${NODES_OUT#"${REPO_ROOT}/"}"

# ---------------------------------------------------------------- 16. done
estep "16/16 Done"
echo "Total: $(wsecs "${W0}" "$(wall_s)") s wall, $(secs "${T0}" "$(mono_ns)") s monotonic"
helm list -A
cat <<'EOF'

To open the dashboards (each in its own terminal):
  KUBECONFIG=$HOME/.kube/fyp-eks kubectl -n monitoring port-forward svc/grafana 3000:3000      # http://localhost:3000
  KUBECONFIG=$HOME/.kube/fyp-eks kubectl -n monitoring port-forward svc/prometheus 9090:9090   # http://localhost:9090/targets
Grafana admin password:
  KUBECONFIG=$HOME/.kube/fyp-eks kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
Run the phase 4 scripts against EKS only through infra/scripts/eks-run.sh.
Patroni starts at its default timing (C0, nothing in the DCS): apply a
candidate with eks-run.sh patroni-config.sh <C0|C1|C2|C3> before any run.
EOF
