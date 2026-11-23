#!/usr/bin/env bash
# Installs Chaos Mesh 2.8.8 once per cluster and proves the API server reaches
# its webhook (brief P5-S3 4.3, D240, P7).
#
#   1. Chart tarball https://charts.chaos-mesh.org/chaos-mesh-2.8.8.tgz,
#      cached in infra/chaos-mesh/cache/ (git-ignored). Its sha256 is checked
#      against the pinned value every time, cached or not; any difference
#      refuses.
#   2. `helm template` with the platform's values file
#      (infra/chaos-mesh/values-eks.yaml with FYP_TARGET=eks, values-local.yaml
#      otherwise). Refuses unless:
#      - the only images in every pod template are the two pinned references;
#      - no Service has type NodePort or LoadBalancer;
#      - DaemonSet chaos-daemon carries label app.kubernetes.io/component=
#        chaos-daemon on its pods and has a container named chaos-daemon
#        (freeze-kill.sh finds the daemon that way);
#      - on EKS: Deployment chaos-controller-manager has exactly nodeSelector
#        {fyp.io/role: instruments} and the one instruments toleration, and
#        DaemonSet chaos-daemon exactly nodeSelector {fyp.io/role: db} and no
#        toleration; neither has an affinity.
#      Prints RENDER: OK or the difference.
#   3. Namespace chaos-mesh from infra/manifests/namespace-chaos-mesh.yaml:
#      eks_apply on EKS (D221, D226), `kubectl apply -f` on kind. Never
#      --create-namespace (it brings back the 1.6 MB schema download).
#   4. If needs_install (lib/helm-release.sh) says so: helm install chaos-mesh
#      <tgz> -n chaos-mesh -f <values> --disable-openapi-validation. Never
#      `helm upgrade` (D176): the chart makes a new CA and new certificates on
#      every render.
#   5. rollout status of deploy/chaos-controller-manager, then ds/chaos-daemon
#      (600 s each, brief P5-S3 Section 10 correction 17: in the sandbox one
#      node's daemon image pull took 5 min 10 s).
#   6. Webhook check: one PodChaos (action pod-kill, mode one) in namespace
#      experiment whose label selector matches no pod (fyp.io/none: none),
#      created through eks_apply on EKS (3 attempts, 10 s apart) or `kubectl
#      apply --server-side` on kind (the same 3 attempts). A create that
#      succeeds proves the API server called the webhook (failurePolicy Fail).
#      Then it is deleted. Prints WEBHOOK: OK.
#   7. Records the release revision, each Chaos Mesh pod with its node and the
#      running image IDs (DIGESTS: MATCH when both equal the pinned digests;
#      recorded, not judged).
#
# The whole output goes to docs/evidence/${EV_DIR_NAME:-p5-s3}/chaos-mesh-<platform>-<utc>.txt.
# A second run with the release deployed installs nothing and still runs the
# webhook check.
#
# --render-only local|eks runs steps 1 and 2 only, with no cluster.
#
# Exit: 0 done; 1 refused or a step failed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS, bootstrap-eks.sh runs it with FYP_TARGET=eks.
#
# Usage: infra/scripts/chaos-mesh-install.sh [--render-only local|eks]
set -euo pipefail

CLUSTER="fyp"
VERSION="2.8.8"
URL="https://charts.chaos-mesh.org/chaos-mesh-${VERSION}.tgz"
SHA256="35f3caded3d33428d0864eb6d6ece97a5d859a1c0a6e49020fb4d07dd3676bdf"
IMG_CM="ghcr.io/chaos-mesh/chaos-mesh:v2.8.8@sha256:8d0cbda45236a51f8c1b572dd9abce990a086f3267ecd767a55b93ea57eb1595"
IMG_CD="ghcr.io/chaos-mesh/chaos-daemon:v2.8.8@sha256:adbc4fb417ff425a449e904de582acaf72a7add0b465ee1e0545f9be94564443"
RELEASE="chaos-mesh"
NS="chaos-mesh"
CHECK_NS="experiment"
CHECK_NAME="fyp-webhook-check"

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s [--render-only local|eks]\n' "$0" >&2; exit 2; }

RENDER_ONLY=""
if [[ $# -gt 0 ]]; then
  [[ $# -eq 2 && "$1" == --render-only && ( "$2" == local || "$2" == eks ) ]] || usage
  RENDER_ONLY="$2"
fi
PLATFORM=kind; [[ "${FYP_TARGET:-}" == eks ]] && PLATFORM=eks
[[ -z "${RENDER_ONLY}" ]] || PLATFORM="$([[ "${RENDER_ONLY}" == eks ]] && echo eks || echo kind)"

for tool in helm python3 curl sha256sum; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
python3 -I -c 'import yaml' 2>/dev/null || die "python3 has no PyYAML"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPTS="${REPO_ROOT}/infra/scripts"
CACHE="${REPO_ROOT}/infra/chaos-mesh/cache"
TGZ="${CACHE}/chaos-mesh-${VERSION}.tgz"
VALUES="${REPO_ROOT}/infra/chaos-mesh/values-$([[ "${PLATFORM}" == eks ]] && echo eks || echo local).yaml"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-chaos-mesh.yaml"
[[ -f "${VALUES}" ]] || die "${VALUES#"${REPO_ROOT}/"} not found"

WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

if [[ -z "${RENDER_ONLY}" ]]; then
  for tool in kubectl jq; do
    command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
  done
  if [[ -z "${KUBECONFIG:-}" ]]; then
    command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
    kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
    export KUBECONFIG="${WORK}/kubeconfig"
  fi
  # Platform switch (D225), with the secret scripts' refusals: EKS is
  # recognised by the API server URL (P5-S2 correction 13).
  CONTEXT="$(kubectl config current-context)" || CONTEXT=""
  SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
  EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
  if [[ "${PLATFORM}" == eks ]]; then
    # shellcheck source=SCRIPTDIR/lib/aws-lab.sh
    source "${SCRIPTS}/lib/aws-lab.sh"
    [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] \
      || die "FYP_TARGET=eks, but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint (*.eks.amazonaws.com). Nothing written."
    apply_ns() { eks_apply "$1"; }
    apply_check() { eks_apply "$1"; }
  else
    [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] \
      || die "context '${CONTEXT}' points at an EKS endpoint (${SERVER}), but FYP_TARGET is not eks. On EKS bootstrap-eks.sh runs this. Nothing written."
    apply_ns() { kubectl apply -f "$1"; }
    # The same 3 attempts, 10 s apart, as eks_apply.
    apply_check() {
      local attempt rc=0
      for attempt in 1 2 3; do
        echo "kubectl apply --server-side: attempt ${attempt} of 3"
        rc=0
        kubectl apply --server-side -f "$1" || rc=$?
        [[ "${rc}" -ne 0 ]] || return 0
        echo "kubectl apply --server-side: attempt ${attempt} failed (exit ${rc})"
        [[ "${attempt}" -eq 3 ]] || sleep 10
      done
      return "${rc}"
    }
  fi
  # shellcheck source=SCRIPTDIR/lib/helm-release.sh
  source "${SCRIPTS}/lib/helm-release.sh"
  EV_DIR="${REPO_ROOT}/docs/evidence/${EV_DIR_NAME:-p5-s3}"
  mkdir -p "${EV_DIR}"
  OUT="${EV_DIR}/chaos-mesh-${PLATFORM}-$(date -u +%Y%m%dT%H%M%SZ).txt"
  exec > >(tee "${OUT}") 2>&1
  echo "# chaos-mesh-install.sh, $(date -u +%FT%T.%3NZ), ${PLATFORM}, context ${CONTEXT}, API server ${SERVER}"
else
  echo "# chaos-mesh-install.sh --render-only ${RENDER_ONLY}, $(date -u +%FT%T.%3NZ), no cluster"
fi

# ---------------------------------------------------------------- 1. tarball
echo "== 1. chart ${URL}"
mkdir -p "${CACHE}"
if [[ -f "${TGZ}" ]]; then
  echo "cached: ${TGZ#"${REPO_ROOT}/"}"
else
  curl -fsSL --retry 3 -o "${WORK}/chart.tgz" "${URL}" || die "download of ${URL} failed"
  mv "${WORK}/chart.tgz" "${TGZ}"
  echo "downloaded to ${TGZ#"${REPO_ROOT}/"}"
fi
got="$(sha256sum "${TGZ}" | cut -d' ' -f1)"
[[ "${got}" == "${SHA256}" ]] || die "sha256 of ${TGZ#"${REPO_ROOT}/"} is ${got}, expected ${SHA256}; refusing (delete the file to fetch it again)"
echo "sha256 ${got}: matches the pinned value"

# ---------------------------------------------------------------- 2. render
echo "== 2. render (helm template, ${VALUES#"${REPO_ROOT}/"})"
helm template "${RELEASE}" "${TGZ}" -n "${NS}" -f "${VALUES}" > "${WORK}/render.yaml" 2> "${WORK}/render.err" \
  || die "helm template failed: $(cat "${WORK}/render.err")"
python3 -I - "${WORK}/render.yaml" "${PLATFORM}" "${IMG_CM}" "${IMG_CD}" <<'PY' || die "render check failed; nothing installed"
import sys, yaml

path, platform, img_cm, img_cd = sys.argv[1:5]
docs = [d for d in yaml.safe_load_all(open(path, encoding="utf-8")) if isinstance(d, dict)]
problems = []

def pod_spec(d):
    k = d.get("kind")
    if k in ("Deployment", "DaemonSet", "StatefulSet", "Job"):
        return d["spec"]["template"]["spec"], d["spec"]["template"]["metadata"]
    if k == "CronJob":
        t = d["spec"]["jobTemplate"]["spec"]["template"]
        return t["spec"], t["metadata"]
    if k == "Pod":
        return d["spec"], d["metadata"]
    return None, None

images = set()
for d in docs:
    spec, _ = pod_spec(d)
    if spec is None:
        continue
    for c in spec.get("containers", []) + spec.get("initContainers", []):
        images.add(c["image"])
        print(f"image {d['kind']}/{d['metadata']['name']} {c['name']}: {c['image']}")
if images != {img_cm, img_cd}:
    problems.append(f"images {sorted(images)} are not exactly the two pinned references")

for d in docs:
    if d.get("kind") == "Service":
        t = d.get("spec", {}).get("type", "ClusterIP")
        print(f"service {d['metadata']['name']}: type {t}")
        if t in ("NodePort", "LoadBalancer"):
            problems.append(f"Service {d['metadata']['name']} has type {t}")

def find(kind, name):
    for d in docs:
        if d.get("kind") == kind and d["metadata"]["name"] == name:
            return d
    problems.append(f"{kind} {name} not in the render")
    return None

ctrl, ds = find("Deployment", "chaos-controller-manager"), find("DaemonSet", "chaos-daemon")
if ds is not None:
    spec, meta = pod_spec(ds)
    if meta.get("labels", {}).get("app.kubernetes.io/component") != "chaos-daemon":
        problems.append("chaos-daemon pods lack label app.kubernetes.io/component=chaos-daemon")
    if "chaos-daemon" not in [c["name"] for c in spec.get("containers", [])]:
        problems.append("DaemonSet chaos-daemon has no container named chaos-daemon")
    print(f"chaos-daemon: pod label app.kubernetes.io/component={meta.get('labels', {}).get('app.kubernetes.io/component')}, "
          f"containers {[c['name'] for c in spec.get('containers', [])]}, hostPID {spec.get('hostPID')}, "
          f"privileged {[c.get('securityContext', {}).get('privileged') for c in spec.get('containers', [])]}")
for d, label in ((ctrl, "controller"), (ds, "chaos-daemon")):
    if d is not None:
        spec, _ = pod_spec(d)
        print(f"{label}: replicas {d['spec'].get('replicas', '-')}, nodeSelector {spec.get('nodeSelector')}, "
              f"tolerations {spec.get('tolerations')}, affinity {spec.get('affinity')}")
if platform == "eks" and ctrl is not None and ds is not None:
    cs, _ = pod_spec(ctrl)
    want_tol = [{"key": "fyp.io/role", "operator": "Equal", "value": "instruments", "effect": "NoSchedule"}]
    if cs.get("nodeSelector") != {"fyp.io/role": "instruments"}:
        problems.append(f"controller nodeSelector {cs.get('nodeSelector')}, want {{fyp.io/role: instruments}}")
    if (cs.get("tolerations") or []) != want_tol:
        problems.append(f"controller tolerations {cs.get('tolerations')}, want {want_tol}")
    if cs.get("affinity"):
        problems.append(f"controller has an affinity: {cs.get('affinity')}")
    dsp, _ = pod_spec(ds)
    if dsp.get("nodeSelector") != {"fyp.io/role": "db"}:
        problems.append(f"chaos-daemon nodeSelector {dsp.get('nodeSelector')}, want {{fyp.io/role: db}}")
    if dsp.get("tolerations"):
        problems.append(f"chaos-daemon has tolerations: {dsp.get('tolerations')}")
    if dsp.get("affinity"):
        problems.append(f"chaos-daemon has an affinity: {dsp.get('affinity')}")
if ctrl is not None and ctrl["spec"].get("replicas") != 1:
    problems.append(f"controller replicas {ctrl['spec'].get('replicas')}, want 1")
if problems:
    print("RENDER: DIFFERENT")
    for p in problems:
        print(f"  {p}")
    sys.exit(1)
print("RENDER: OK")
PY
[[ -z "${RENDER_ONLY}" ]] || exit 0

# ---------------------------------------------------------------- 3. namespace
echo "== 3. namespace ${NS}"
apply_ns "${NS_MANIFEST}"

# ---------------------------------------------------------------- 4. install
echo "== 4. release ${RELEASE}"
if needs_install "${RELEASE}" "${NS}"; then
  helm install "${RELEASE}" "${TGZ}" -n "${NS}" -f "${VALUES}" --disable-openapi-validation
fi

# ---------------------------------------------------------------- 5. rollout
echo "== 5. rollout"
kubectl -n "${NS}" rollout status deploy/chaos-controller-manager --timeout 600s
kubectl -n "${NS}" rollout status ds/chaos-daemon --timeout 600s

# ---------------------------------------------------------------- 6. webhook check
echo "== 6. webhook check: PodChaos ${CHECK_NS}/${CHECK_NAME} selecting no pod"
kubectl get namespace "${CHECK_NS}" > /dev/null || die "namespace ${CHECK_NS} does not exist"
cat > "${WORK}/podchaos.yaml" <<EOF
# Selects no pod: proves only that the API server reaches the webhook.
apiVersion: chaos-mesh.org/v1alpha1
kind: PodChaos
metadata:
  name: ${CHECK_NAME}
  namespace: ${CHECK_NS}
spec:
  action: pod-kill
  mode: one
  selector:
    namespaces:
      - ${CHECK_NS}
    labelSelectors:
      fyp.io/none: none
EOF
if [[ -n "$(kubectl get pods -A -l fyp.io/none=none -o name)" ]]; then
  die "a pod carries label fyp.io/none=none; the webhook check would select it. Nothing created."
fi
kubectl -n "${CHECK_NS}" delete podchaos "${CHECK_NAME}" --ignore-not-found --wait=true --timeout=60s
apply_check "${WORK}/podchaos.yaml" || die "the PodChaos create was refused 3 times: the API server did not reach the webhook (see the error above)"
kubectl -n "${CHECK_NS}" get podchaos "${CHECK_NAME}" -o jsonpath='created {.metadata.name} uid {.metadata.uid} at {.metadata.creationTimestamp}{"\n"}'
kubectl -n "${CHECK_NS}" delete podchaos "${CHECK_NAME}" --wait=true --timeout=60s
echo "WEBHOOK: OK"

# ---------------------------------------------------------------- 7. record
echo "== 7. record"
kubectl -n "${NS}" get secret -l "owner=helm,name=${RELEASE}" -L version,status
kubectl -n "${NS}" get pods -o wide
kubectl -n "${NS}" get pods -o json > "${WORK}/pods.json"
jq -r '.items[] | .metadata.name as $p | .spec.nodeName as $n | .status.containerStatuses[]? | "\($p) on \($n): \(.name) image \(.image) imageID \(.imageID) restarts \(.restartCount)"' "${WORK}/pods.json"
want_cm="${IMG_CM##*@}"; want_cd="${IMG_CD##*@}"
bad="$(jq -r --arg cm "${want_cm}" --arg cd "${want_cd}" '[.items[].status.containerStatuses[]?
  | select((.imageID | endswith($cm) or endswith($cd)) | not) | .imageID] | join(" ")' "${WORK}/pods.json")"
if [[ -z "${bad}" ]]; then echo "DIGESTS: MATCH (every running imageID ends with a pinned digest)"; else echo "DIGESTS: DIFFERENT (recorded, not judged): ${bad}"; fi
echo "evidence: ${OUT#"${REPO_ROOT}/"}"
