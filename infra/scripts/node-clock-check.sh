#!/usr/bin/env bash
# Reads every node's chrony state (brief P5-S2 4.9, D224): the error bound of
# the switchover issue time rests on the node clocks.
#
# For each node, one short-lived probe pod in namespace experiment, labelled
# app.kubernetes.io/name=node-clock-check (Section 8 correction 7):
#   - pinned with spec.nodeName (no scheduler, so the role taints do not block it);
#   - busybox 1.37.0 by index digest (the eks-smoke.sh image);
#   - the node's root filesystem mounted read-only at /host, privileged (chroot
#     needs CAP_SYS_CHROOT), hostNetwork so chronyc can reach chronyd on
#     127.0.0.1:323 when its Unix socket is not usable through the read-only
#     mount;
#   - command: chroot /host chronyc tracking.
# Created with `kubectl run --overrides` (no schema request, Section T c37);
# read with `kubectl get` and `kubectl logs`; deleted with `kubectl delete`.
# The script then waits until no pod with the label is left. Run it only
# between runs, never during a run, a reset or a switchover.
#
# Prints one line per node: name, role, zone, reference ID, system time offset
# (signed, + = node clock fast), RMS offset, leap status. The full output goes
# to docs/evidence/${EV_DIR_NAME:-p5-s2}/clock-<label>-<utc>.txt (eks-run.sh
# sets EV_DIR_NAME, brief P5-S3 Section 10 corrections 4 and 12).
#
# On kind (FYP_TARGET not eks) the nodes have no chronyc: each prints
# "chronyc: not available on <node>" and the script exits 0. On EKS
# (FYP_TARGET=eks, through eks-run.sh) a node without a result is a failure.
#
# Exit: 0 every node reported (or kind); 1 a node failed or a probe pod was
# left; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS run it only through eks-run.sh.
#
# Usage: infra/scripts/node-clock-check.sh <label>
set -euo pipefail

CLUSTER="fyp"
NS="experiment"
LABEL_KEY="app.kubernetes.io/name"
LABEL_VAL="node-clock-check"
# busybox 1.37.0, index digest (linux/amd64 and linux/arm64/v8), as eks-smoke.sh:47.
IMAGE="public.ecr.aws/docker/library/busybox@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec"
WAIT_S=120

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s <label>\n' "$0" >&2; exit 2; }
[[ $# -eq 1 ]] || usage
TAG="$1"
[[ "${TAG}" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "label must be lower-case letters, digits and dashes"

for tool in kubectl jq python3 git; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
EKS=false; [[ "${FYP_TARGET:-}" == eks ]] && EKS=true

REPO_ROOT="$(git rev-parse --show-toplevel)"
EV_DIR="${REPO_ROOT}/docs/evidence/${EV_DIR_NAME:-p5-s2}"
mkdir -p "${EV_DIR}"
OUT="${EV_DIR}/clock-${TAG}-$(date -u +%Y%m%dT%H%M%SZ).txt"

WORK="$(umask 077 && mktemp -d)"
# shellcheck disable=SC2317  # called from the trap
cleanup() {
  kubectl -n "${NS}" delete pod -l "${LABEL_KEY}=${LABEL_VAL}" --ignore-not-found --wait=false > /dev/null 2>&1 || true
  rm -rf "${WORK}"
}
trap cleanup EXIT
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
CONTEXT="$(kubectl config current-context)" || CONTEXT=""
# EKS by the API server URL, not the context name (correction 13).
SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [[ "${EKS}" == true ]]; then
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "FYP_TARGET=eks but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint"
else
  [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "context '${CONTEXT}' points at an EKS endpoint (${SERVER}): run this through eks-run.sh"
fi

exec > >(tee "${OUT}") 2>&1
echo "# node-clock-check.sh ${TAG}, $(date -u +%FT%T.%3NZ), context ${CONTEXT}, $([[ "${EKS}" == true ]] && echo eks || echo kind)"

[[ -z "$(kubectl -n "${NS}" get pods -l "${LABEL_KEY}=${LABEL_VAL}" -o name)" ]] \
  || die "probe pods from an earlier run are still in ${NS}; delete them first: kubectl -n ${NS} delete pod -l ${LABEL_KEY}=${LABEL_VAL}"

kubectl get nodes -o json > "${WORK}/nodes.json"
mapfile -t NODES < <(jq -r '.items[].metadata.name' "${WORK}/nodes.json" | sort)
[[ "${#NODES[@]}" -gt 0 ]] || die "no nodes"
STAMP="$(date -u +%H%M%S)"

# One pod per node, all started before any is read.
i=0
for node in "${NODES[@]}"; do
  i=$(( i + 1 ))
  pod="node-clock-${STAMP}-${i}"
  # The container keeps kubectl run's name (the pod name): strategic merge
  # matches containers by name, so a new name would add a second container.
  overrides="$(jq -cn --arg node "${node}" --arg image "${IMAGE}" --arg pod "${pod}" '{
    spec: {
      nodeName: $node,
      hostNetwork: true,
      restartPolicy: "Never",
      terminationGracePeriodSeconds: 0,
      containers: [{
        name: $pod, image: $image,
        command: ["chroot", "/host", "chronyc", "tracking"],
        securityContext: {privileged: true},
        volumeMounts: [{name: "host", mountPath: "/host", readOnly: true}]
      }],
      volumes: [{name: "host", hostPath: {path: "/", type: "Directory"}}]
    }}')"
  kubectl run "${pod}" -n "${NS}" --image="${IMAGE}" --restart=Never \
    --labels="${LABEL_KEY}=${LABEL_VAL}" --override-type=strategic --overrides="${overrides}" > /dev/null
  printf '%s %s\n' "${node}" "${pod}" >> "${WORK}/pods.txt"
done
echo "started ${i} probe pods in ${NS}"

# Wait for each pod to finish (Succeeded or Failed), then read its log.
deadline=$(( SECONDS + WAIT_S ))
while read -r node pod; do
  while :; do
    phase="$(kubectl -n "${NS}" get pod "${pod}" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
    [[ "${phase}" == Succeeded || "${phase}" == Failed ]] && break
    (( SECONDS < deadline )) || { phase="Timeout(${phase:-unknown})"; break; }
    sleep 2
  done
  kubectl -n "${NS}" logs "${pod}" > "${WORK}/${pod}.log" 2>&1 || true
  printf '%s\n' "${phase}" > "${WORK}/${pod}.phase"
done < "${WORK}/pods.txt"

echo
echo "== chronyc tracking, full output per node"
while read -r node pod; do
  echo "-- ${node} (${pod}, phase $(cat "${WORK}/${pod}.phase"))"
  sed 's/^/   /' "${WORK}/${pod}.log"
done < "${WORK}/pods.txt"

echo
echo "== summary"
set +e
python3 -I - "${WORK}" "${WORK}/nodes.json" "${EKS}" <<'PY'
import json, re, sys

work, nodes_p, eks = sys.argv[1], sys.argv[2], sys.argv[3] == "true"
nodes = {n["metadata"]["name"]: n["metadata"].get("labels", {}) for n in json.load(open(nodes_p, encoding="utf-8"))["items"]}
bad = 0
print("node role zone reference_id system_time_offset_s rms_offset_s leap_status")
for line in open(f"{work}/pods.txt", encoding="utf-8"):
    node, pod = line.split()
    lab = nodes.get(node, {})
    role, zone = lab.get("fyp.io/role", "-"), lab.get("topology.kubernetes.io/zone", "-")
    text = open(f"{work}/{pod}.log", encoding="utf-8", errors="replace").read()
    phase = open(f"{work}/{pod}.phase", encoding="utf-8").read().strip()
    f = dict((k.strip(), v.strip()) for k, v in re.findall(r"^([A-Za-z][A-Za-z ()]*?)\s*:\s*(.*)$", text, re.M))
    st = re.match(r"([0-9.]+) seconds (fast|slow)", f.get("System time", ""))
    rms = re.match(r"([0-9.]+) seconds", f.get("RMS offset", ""))
    if phase == "Succeeded" and st and rms and "Reference ID" in f and "Leap status" in f:
        off = float(st.group(1)) * (1 if st.group(2) == "fast" else -1)
        print(f"{node} {role} {zone} {f['Reference ID'].replace(' ', '')} {off:+.9f} {float(rms.group(1)):.9f} {f['Leap status'].replace(' ', '_')}")
    elif not eks and re.search(r"chronyc|chroot", text) and re.search(r"(not found|No such file)", text):
        print(f"chronyc: not available on {node}")
    else:
        bad += 1
        print(f"{node} {role} {zone} NO RESULT (phase {phase}): {text.strip().splitlines()[-1] if text.strip() else 'no output'}")
sys.exit(1 if bad else 0)
PY
rc=$?
set -e

# Delete the probe pods and wait until none is left (correction 7).
kubectl -n "${NS}" delete pod -l "${LABEL_KEY}=${LABEL_VAL}" --ignore-not-found --wait=true > /dev/null
left_deadline=$(( SECONDS + 60 ))
while [[ -n "$(kubectl -n "${NS}" get pods -l "${LABEL_KEY}=${LABEL_VAL}" -o name)" ]]; do
  (( SECONDS < left_deadline )) || { echo "probe pods still present in ${NS} after 60 s"; rc=1; break; }
  sleep 2
done
echo "probe pods left in ${NS}: $(kubectl -n "${NS}" get pods -l "${LABEL_KEY}=${LABEL_VAL}" -o name | wc -l)"
echo "evidence: ${OUT#"${REPO_ROOT}/"}"
if [[ "${rc}" -eq 0 ]]; then echo "NODE-CLOCK: PASS"; else echo "NODE-CLOCK: FAIL"; fi
exit "${rc}"
