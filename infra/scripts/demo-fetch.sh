#!/usr/bin/env bash
# Copies the demo run folders from the demo-control pod to the laptop (plan
# 5.1; package A5): the pod's /opt/fyp/docs/evidence/demo/<run> into
# docs/evidence/demo/<run> (git-ignored, like all of docs/evidence). The pod's
# folder is an emptyDir, so a run folder exists only until the pod goes: fetch
# before scaling the Deployment down, uninstalling it or running eks-down.sh.
# Fetch after the run has ended: a folder still being written is copied as it
# stands.
#
#   1. reaches the target cluster:
#        kind  a private kubeconfig from `kind get kubeconfig --name fyp`
#        eks   lab_guard, ~/.kube/fyp-eks, an *.eks.amazonaws.com API server
#   2. finds the one Running pod of deploy/demo-control (label
#      app.kubernetes.io/name=demo-control in namespace experiment);
#   3. lists its run folders (names <YYYYmmddTHHMMSSZ>-<4 hex>; anything else
#      is reported and left alone); with run folder arguments, only those;
#   4. refuses, before copying anything, when a selected folder already exists
#      under docs/evidence/demo/ (never overwrites, never merges), unless
#      --skip-existing, which leaves those out and copies the rest;
#   5. copies through `kubectl exec ... tar -cf -` into a private temporary
#      folder, then moves each run folder into place.
#
# Runs with the caller's own kubeconfig rights, not the pod's ServiceAccount.
# Exit: 0 copied (or nothing to copy); 1 refused or failed; 2 usage.
# Usage: infra/scripts/demo-fetch.sh kind|eks [--skip-existing] [<run-folder>...]
set -euo pipefail

usage() { echo "usage: $0 kind|eks [--skip-existing] [<run-folder>...]" >&2; exit 2; }
TARGET="" SKIP=0
WANT=()
for a in "$@"; do
  case "${a}" in
    kind|eks) [[ -z "${TARGET}" ]] || usage; TARGET="${a}" ;;
    --skip-existing) SKIP=1 ;;
    -*) usage ;;
    *) WANT+=("${a}") ;;
  esac
done
[[ -n "${TARGET}" ]] || usage
NAME_RE='^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$'
for w in "${WANT[@]}"; do
  [[ "${w}" =~ ${NAME_RE} ]] || { echo "not a run folder name: ${w} (want <YYYYmmddTHHMMSSZ>-<4 hex>)" >&2; usage; }
done

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"

POD_DIR=/opt/fyp/docs/evidence/demo
DEST="${REPO_ROOT}/docs/evidence/demo"
KIND_CLUSTER=fyp
WORK="$(mktemp -d)"
chmod 700 "${WORK}"
trap 'rm -rf -- "${WORK}"' EXIT

# ---------------------------------------------------------------- 1. target
step "1/5 Target cluster: ${TARGET}"
need_tools kubectl tar timeout
if [[ "${TARGET}" == kind ]]; then
  need_tools kind
  kind get kubeconfig --name "${KIND_CLUSTER}" > "${WORK}/kind-kubeconfig" \
    || die "kind get kubeconfig --name ${KIND_CLUSTER} failed; nothing copied"
  export KUBECONFIG="${WORK}/kind-kubeconfig"
  echo "Kubernetes: kind cluster ${KIND_CLUSTER}, API server $(kube_server)"
else
  need_tools aws
  lab_guard
  use_eks_kubeconfig
  require_eks_context
fi

# ---------------------------------------------------------------- 2. pod
step "2/5 The demo-control pod"
pods="$(timeout 30 kubectl -n experiment get pods -l app.kubernetes.io/name=demo-control \
  --field-selector=status.phase=Running -o 'jsonpath={range .items[*]}{.metadata.name}{"\n"}{end}')" \
  || die "could not list the demo-control pods; nothing copied"
n="$(grep -c . <<< "${pods}" || true)"
[[ "${n}" -eq 1 ]] || die "want exactly one Running demo-control pod in namespace experiment, found ${n}; nothing copied"
POD="${pods//$'\n'/}"
echo "pod ${POD}"

# ---------------------------------------------------------------- 3. folders
step "3/5 Run folders in ${POD}:${POD_DIR}"
listing="$(timeout 60 kubectl -n experiment exec "${POD}" -c demo-control -- ls -1A "${POD_DIR}")" \
  || die "could not list ${POD_DIR} in ${POD}; nothing copied"
HAVE=()
while IFS= read -r f; do
  [[ -n "${f}" ]] || continue
  if [[ "${f}" =~ ${NAME_RE} ]]; then HAVE+=("${f}"); else echo "left alone (not a run folder name): ${f}"; fi
done <<< "${listing}"
echo "${#HAVE[@]} run folder(s) in the pod"
SEL=()
if [[ "${#WANT[@]}" -eq 0 ]]; then
  SEL=("${HAVE[@]}")
else
  for w in "${WANT[@]}"; do
    printf '%s\n' "${HAVE[@]}" | grep -qx -- "${w}" || die "run folder ${w} is not in the pod; nothing copied"
    SEL+=("${w}")
  done
fi
if [[ "${#SEL[@]}" -eq 0 ]]; then
  echo "DEMO-FETCH: nothing to copy"
  exit 0
fi

# ---------------------------------------------------------------- 4. existing
step "4/5 ${DEST#"${REPO_ROOT}/"}: never overwritten"
COPY=() EXIST=()
for f in "${SEL[@]}"; do
  if [[ -e "${DEST}/${f}" || -L "${DEST}/${f}" ]]; then EXIST+=("${f}"); else COPY+=("${f}"); fi
done
if [[ "${#EXIST[@]}" -gt 0 ]]; then
  if [[ "${SKIP}" -eq 0 ]]; then
    die "already present under ${DEST#"${REPO_ROOT}/"}: ${EXIST[*]}; never overwritten. Move them away, or rerun with --skip-existing; nothing copied"
  fi
  echo "skipped (already present, --skip-existing): ${EXIST[*]}"
fi
if [[ "${#COPY[@]}" -eq 0 ]]; then
  echo "DEMO-FETCH: nothing to copy"
  exit 0
fi

# ---------------------------------------------------------------- 5. copy
step "5/5 Copy ${#COPY[@]} run folder(s)"
mkdir -p "${WORK}/in" "${DEST}"
timeout 600 kubectl -n experiment exec "${POD}" -c demo-control -- tar -C "${POD_DIR}" -cf - -- "${COPY[@]}" \
  | tar -C "${WORK}/in" -xf - --no-same-owner --no-same-permissions \
  || die "copy from ${POD} failed; nothing moved into ${DEST#"${REPO_ROOT}/"}"
for f in "${COPY[@]}"; do
  [[ -d "${WORK}/in/${f}" ]] || die "${f} missing from the copy; ${DEST#"${REPO_ROOT}/"} may hold part of the folders listed above"
done
for f in "${COPY[@]}"; do
  # -T and -n: never into or over an existing path (one may have appeared since step 4).
  mv -nT -- "${WORK}/in/${f}" "${DEST}/${f}"
  [[ ! -e "${WORK}/in/${f}" ]] || die "${DEST#"${REPO_ROOT}/"}/${f} appeared during the copy; left alone"
  echo "copied ${f} ($(find "${DEST}/${f}" -type f | wc -l) files)"
done
echo "DEMO-FETCH: ${#COPY[@]} run folder(s) copied to ${DEST#"${REPO_ROOT}/"}"
