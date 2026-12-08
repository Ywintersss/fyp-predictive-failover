#!/usr/bin/env bash
# Checks the eight values-eks.yaml files and the Traefik EKS layer before any
# EKS install (D223, brief P5-S2 4.4; plan Section 10.1 for Traefik and the
# tunnel). Read-only and offline: `helm template` of the local charts only, no
# cluster, no AWS call, no network (Traefik's chart is an OCI chart, so it is
# checked from its values files, part 4).
#
# For each chart, with the release name and namespace bootstrap-eks.sh uses:
#   1. render it twice, once with values-local.yaml and once with
#      values-eks.yaml (each with the chart's values.yaml as defaults);
#   2. images: every image of every container and init container in every
#      pod template (Deployment, StatefulSet, Job, CronJob, Pod; Helm hooks
#      included) must be the same set in both renders: IMAGES: SAME, or
#      IMAGES: DIFFERENT with the difference;
#   3. in the EKS render:
#      - every pod template except StatefulSets etcd and patroni has exactly
#        nodeSelector {fyp.io/role: <role>} and the one toleration
#        {key: fyp.io/role, operator: Equal, value: <role>, effect: NoSchedule};
#      - etcd and patroni have no nodeSelector, no tolerations and no affinity;
#      - the string node-role.kubernetes.io/control-plane appears nowhere;
#      - no storageClassName is set anywhere.
#   4. Traefik (no render: its chart is pulled from ghcr.io, and a network
#      fetch here is one more way for a lab session to fail early). Each
#      layer merged over infra/ingress/traefik-values.yaml the way helm
#      merges values files (maps merged, lists and scalars replaced):
#      - the image (registry, repository, digest) and versionOverride are the
#        same with traefik-values-local.yaml and traefik-values-eks.yaml;
#      - the chart pin (readonly TRAEFIK_CHART=...) is the same line in
#        bootstrap-local.sh and bootstrap-eks.sh;
#      - with the EKS layer: no hostPort on any port, service.spec.type
#        ClusterIP, nodeSelector exactly {fyp.io/role: workload}, the one
#        workload toleration, no affinity, and the EKS layer file never names
#        node-role.kubernetes.io/control-plane.
#
# Exit: 0 every chart passed; 1 any check failed; 2 usage or a render failed.
# Usage: infra/scripts/check-eks-values.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHARTS="${REPO_ROOT}/infra/charts"
[[ $# -eq 0 ]] || { echo "usage: $0" >&2; exit 2; }
for tool in helm python3; do
  command -v "${tool}" >/dev/null || { echo "ERROR: ${tool} not found on PATH" >&2; exit 2; }
done
python3 -I -c 'import yaml' 2>/dev/null || { echo "ERROR: python3 has no PyYAML" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# chart  release  namespace  role ("-": no placement expected)
RELEASES="data-layer data-layer data -
db-routing db-routing data workload
observability observability monitoring instruments
wallet wallet wallet workload
loadgen loadgen experiment instruments
control-plane control-plane experiment instruments
tunnel tunnel ingress workload
demo-control demo-control experiment instruments"

failed=0
while read -r chart rel ns role; do
  echo "== ${chart} (release ${rel}, namespace ${ns}, role ${role})"
  for v in local eks; do
    f="${CHARTS}/${chart}/values-${v}.yaml"
    [[ -f "${f}" ]] || { echo "ERROR: ${f#"${REPO_ROOT}/"} not found" >&2; exit 2; }
    helm template "${rel}" "${CHARTS}/${chart}" -n "${ns}" -f "${f}" > "${WORK}/${chart}-${v}.yaml" 2> "${WORK}/err" \
      || { echo "ERROR: helm template with values-${v}.yaml failed: $(cat "${WORK}/err")" >&2; exit 2; }
  done
  python3 -I - "${WORK}/${chart}-local.yaml" "${WORK}/${chart}-eks.yaml" "${role}" <<'PY' || failed=1
import sys, yaml

local_path, eks_path, role = sys.argv[1:4]

def docs(path):
    with open(path, encoding="utf-8") as fh:
        return [d for d in yaml.safe_load_all(fh) if isinstance(d, dict)]

def pod_specs(ds):
    """(kind/name, pod spec) for every pod template."""
    out = []
    for d in ds:
        kind, name = d.get("kind"), d.get("metadata", {}).get("name")
        spec = d.get("spec") or {}
        if kind in ("Deployment", "StatefulSet", "Job", "ReplicaSet", "DaemonSet"):
            ps = spec.get("template", {}).get("spec")
        elif kind == "CronJob":
            ps = spec.get("jobTemplate", {}).get("spec", {}).get("template", {}).get("spec")
        elif kind == "Pod":
            ps = spec
        else:
            continue
        out.append((f"{kind}/{name}", ps or {}))
    return out

def images(ds):
    s = set()
    for ref, ps in pod_specs(ds):
        for c in (ps.get("containers") or []) + (ps.get("initContainers") or []):
            s.add((ref, c.get("name"), c.get("image")))
    return s

def keys_named(obj, key, path=""):
    if isinstance(obj, dict):
        for k, v in obj.items():
            p = f"{path}.{k}"
            if k == key:
                yield p, v
            yield from keys_named(v, key, p)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            yield from keys_named(v, key, f"{path}[{i}]")

ok = True
dl, de = docs(local_path), docs(eks_path)

il, ie = images(dl), images(de)
if il == ie:
    print(f"IMAGES: SAME ({len(ie)} containers)")
    for ref, cname, img in sorted(ie):
        print(f"  {ref} {cname} {img}")
else:
    ok = False
    print("IMAGES: DIFFERENT")
    for x in sorted(il - ie):
        print(f"  only with values-local.yaml: {x[0]} {x[1]} {x[2]}")
    for x in sorted(ie - il):
        print(f"  only with values-eks.yaml:   {x[0]} {x[1]} {x[2]}")

want_sel = {"fyp.io/role": role}
want_tol = [{"key": "fyp.io/role", "operator": "Equal", "value": role, "effect": "NoSchedule"}]
for ref, ps in pod_specs(de):
    sel, tol, aff = ps.get("nodeSelector"), ps.get("tolerations"), ps.get("affinity")
    if ref in ("StatefulSet/etcd", "StatefulSet/patroni") or role == "-":
        good = not sel and not tol and not aff
        print(f"PLACEMENT: {'PASS' if good else 'FAIL'}  {ref}: nodeSelector {sel or 'none'}, tolerations {tol or 'none'}"
              + (f", affinity {aff}" if aff else "") + " (want none)")
    else:
        good = sel == want_sel and tol == want_tol and not aff
        print(f"PLACEMENT: {'PASS' if good else 'FAIL'}  {ref}: nodeSelector {sel}, tolerations {tol}"
              + (f", affinity {aff}" if aff else "") + f" (want {want_sel}, {want_tol})")
    ok &= good

with open(eks_path, encoding="utf-8") as fh:
    text = fh.read()
n = text.count("node-role.kubernetes.io/control-plane")
print(f"CONTROL-PLANE: {'PASS' if n == 0 else 'FAIL'}  node-role.kubernetes.io/control-plane appears {n} times")
ok &= n == 0

found = [(d.get("kind"), d.get("metadata", {}).get("name"), p, v) for d in de for p, v in keys_named(d, "storageClassName")]
print(f"STORAGE-CLASS: {'PASS' if not found else 'FAIL'}  storageClassName set {len(found)} times"
      + "".join(f"; {k}/{nm}{p}={v!r}" for k, nm, p, v in found))
ok &= not found

print(f"CHART: {'PASS' if ok else 'FAIL'}")
sys.exit(0 if ok else 1)
PY
done <<< "${RELEASES}"

# ---------------------------------------------------------------- 4. Traefik
INGRESS="${REPO_ROOT}/infra/ingress"
echo "== traefik (release traefik, namespace ingress, role workload; values files only, no render)"
for f in "${INGRESS}/traefik-values.yaml" "${INGRESS}/traefik-values-local.yaml" "${INGRESS}/traefik-values-eks.yaml" \
         "${REPO_ROOT}/infra/scripts/bootstrap-local.sh" "${REPO_ROOT}/infra/scripts/bootstrap-eks.sh"; do
  [[ -f "${f}" ]] || { echo "ERROR: ${f#"${REPO_ROOT}/"} not found" >&2; exit 2; }
done
python3 -I - "${INGRESS}" "${REPO_ROOT}/infra/scripts" <<'PY' || failed=1
import copy, re, sys, yaml

ingress, scripts = sys.argv[1:3]

def load(name):
    with open(f"{ingress}/{name}", encoding="utf-8") as fh:
        return yaml.safe_load(fh) or {}

def merge(base, over):
    """helm's values merge: maps merged key by key, anything else replaced."""
    out = copy.deepcopy(base)
    for k, v in over.items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = merge(out[k], v)
        else:
            out[k] = copy.deepcopy(v)
    return out

shared = load("traefik-values.yaml")
kind = merge(shared, load("traefik-values-local.yaml"))
eks = merge(shared, load("traefik-values-eks.yaml"))
ok = True

def check(label, good, detail):
    global ok
    print(f"{label}: {'PASS' if good else 'FAIL'}  {detail}")
    ok &= bool(good)

img = lambda v: tuple((v.get("image") or {}).get(k) for k in ("registry", "repository", "digest"))
ik, ie = img(kind), img(eks)
check("IMAGE", ik == ie and re.fullmatch(r"sha256:[a-f0-9]{64}", str(ie[2] or "")),
      f"kind {'/'.join(map(str, ik))}, eks {'/'.join(map(str, ie))}")
vk, ve = kind.get("versionOverride"), eks.get("versionOverride")
check("VERSION-OVERRIDE", vk == ve and vk, f"kind {vk}, eks {ve}")

pins = []
for s in ("bootstrap-local.sh", "bootstrap-eks.sh"):
    with open(f"{scripts}/{s}", encoding="utf-8") as fh:
        pins.append([l.strip() for l in fh if l.startswith("readonly TRAEFIK_CHART=")])
check("CHART-PIN", len(pins[0]) == 1 and pins[0] == pins[1],
      f"bootstrap-local.sh {pins[0] or 'none'}, bootstrap-eks.sh {pins[1] or 'none'}")

hp = sorted(n for n, p in (eks.get("ports") or {}).items() if isinstance(p, dict) and "hostPort" in p)
check("HOST-PORT", not hp, f"ports with hostPort: {', '.join(hp) or 'none'}")
st = ((eks.get("service") or {}).get("spec") or {}).get("type")
check("SERVICE", st == "ClusterIP", f"service.spec.type {st}")
want_sel = {"fyp.io/role": "workload"}
want_tol = [{"key": "fyp.io/role", "operator": "Equal", "value": "workload", "effect": "NoSchedule"}]
sel, tol, aff = eks.get("nodeSelector"), eks.get("tolerations"), eks.get("affinity")
check("PLACEMENT", sel == want_sel and tol == want_tol and not aff,
      f"nodeSelector {sel}, tolerations {tol}" + (f", affinity {aff}" if aff else "") + f" (want {want_sel}, {want_tol})")
with open(f"{ingress}/traefik-values-eks.yaml", encoding="utf-8") as fh:
    n = fh.read().count("node-role.kubernetes.io/control-plane")
check("CONTROL-PLANE", n == 0, f"node-role.kubernetes.io/control-plane appears {n} times in traefik-values-eks.yaml")

print(f"CHART: {'PASS' if ok else 'FAIL'}")
sys.exit(0 if ok else 1)
PY

if [[ "${failed}" -eq 0 ]]; then echo "CHECK-EKS-VALUES: PASS"; else echo "CHECK-EKS-VALUES: FAIL"; fi
exit "${failed}"
