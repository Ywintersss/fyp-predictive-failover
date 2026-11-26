#!/usr/bin/env bash
# Takes the EKS cluster down without leaving anything that bills (brief P5-S1 4.9):
#
#   1. lab_guard
#   2. if the cluster exists and its API answers through $HOME/.kube/fyp-eks:
#      a. any Service of type LoadBalancer: stop, list them, delete nothing
#      b. helm uninstall every release in every namespace, read from the
#         release Secrets' label table; no Helm failure stops the script
#         (correction 43, D251)
#      c. delete every PVC (and namespace p5-smoke), wait up to 5 min until no
#         PersistentVolume is left; each PV's node and path are recorded. A
#         failed kubectl read or delete in this step counts as "unknown, try
#         again" until the 5-min limit, never fatal (P5-S3 correction 53.1).
#         At the limit it prints `PV: <n> unknown or left, carrying on`
#         (<n> from the last read that worked, `?` if none did), lists what
#         it can to orphan-volumes-<utc>.txt, and goes on to the destroy
#         behind its usual confirm (D218).
#         Volumes are local-path directories on the nodes' root volumes
#         (correction 13, D220): there are no separate EBS volumes to wait
#         for, and the root volumes go with the instances (delete_on_termination).
#      The LoadBalancer read in a. is retried 3 times, 10 s apart; if it never
#      works the step says so and carries on (eks-leftovers.sh lists load
#      balancers after the destroy). A Service of type LoadBalancer that is
#      seen still stops the script: that is a finding, not a read failure.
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

# EKS_DOWN_PV_WAIT_S exists for tests/eks-down/run.sh only.
PV_WAIT_S="${EKS_DOWN_PV_WAIT_S:-300}"
[[ "${PV_WAIT_S}" =~ ^[0-9]+$ ]] || { echo "EKS_DOWN_PV_WAIT_S must be whole seconds" >&2; exit 2; }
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
  # Correction 53: a failed read never stops the script before the destroy.
  lbs=""; lb_ok=0
  for try in 1 2 3; do
    if kubectl get services -A -o json --request-timeout=30s > "${WORK}/svc.json" 2> "${WORK}/svc.err" \
       && lbs="$(jq -r '.items[] | select(.spec.type == "LoadBalancer") | "\(.metadata.namespace)/\(.metadata.name)"' "${WORK}/svc.json")"; then
      lb_ok=1; break
    fi
    echo "Service read ${try}/3 failed: $(head -n 2 "${WORK}/svc.err" | tr '\n' ' ')"
    if [[ "${try}" -lt 3 ]]; then sleep 10; fi
  done
  if [[ "${lb_ok}" -ne 1 ]]; then
    echo "LoadBalancer Services: unknown (3 reads failed); carrying on. None is expected (D220, D230), and eks-leftovers.sh lists load balancers after the destroy."
  elif [[ -n "${lbs}" ]]; then
    while read -r lb; do echo "  ${lb}"; done <<< "${lbs}"
    die "Services of type LoadBalancer exist (listed above). They own load balancers outside Terraform's state. Nothing was deleted; remove them first."
  else
    echo "none"
  fi

  # Correction 43 (D251). The release records come from the release Secrets'
  # labels through the server-side table (D248), never helm list: on 24 Nov
  # one Helm read was reset and the script stopped before terraform destroy.
  # No Helm read or uninstall failure stops the script here; each is counted
  # and printed, and the PVC step and the destroy (behind its confirm) follow.
  # No release creates an AWS object (no load balancer, no EBS volume; D220,
  # D230), and eks-leftovers.sh runs after the destroy.
  step "Helm releases"
  helm_problems=0
  table=""; table_ok=0
  for try in 1 2 3; do
    if table="$(kubectl get secrets -A -l owner=helm -L name,status,version --no-headers --request-timeout=30s 2>"${WORK}/helm-table.err")"; then
      table_ok=1; break
    fi
    echo "release table read ${try}/3 failed: $(head -n 3 "${WORK}/helm-table.err" | tr '\n' ' ')"
    if [[ "${try}" -lt 3 ]]; then sleep 10; fi
  done
  if [[ "${table_ok}" -ne 1 ]]; then
    echo "the release table could not be read in 3 tries: skipping the uninstalls (no release owns an AWS object; eks-leftovers.sh runs after the destroy)"
    helm_problems=$((helm_problems + 1))
  else
    # Columns: NAMESPACE NAME TYPE DATA AGE NAME(release) STATUS VERSION.
    releases="$(awk 'NF >= 8 {print $1, $6}' <<< "${table}" | sort -u)"
    if [[ -z "${releases}" ]]; then
      echo "none"
    else
      while read -r ns name; do
        echo "uninstall ${ns}/${name}"
        out=""
        if out="$(helm uninstall "${name}" -n "${ns}" --wait --timeout 5m 2>&1)"; then
          printf '%s\n' "${out}"; continue
        fi
        printf '%s\n' "${out}"
        if grep -q 'Failed to purge the release' <<< "${out}"; then
          # The release's objects are gone; only its record Secrets are left.
          mapfile -t secrets < <(awk -v ns="${ns}" -v rel="${name}" \
            '$1 == ns && $6 == rel && $2 ~ /^sh\.helm\.release\.v1\./ {print $2}' <<< "${table}")
          echo "purge failed: deleting the release Secrets ${secrets[*]:-none}"
          if [[ "${#secrets[@]}" -gt 0 ]] \
            && ! kubectl delete secret -n "${ns}" "${secrets[@]}" --ignore-not-found --request-timeout=30s; then
            echo "PROBLEM: could not delete the release Secrets of ${ns}/${name}"
            helm_problems=$((helm_problems + 1))
          fi
          continue
        fi
        echo "uninstall ${ns}/${name} failed: retrying once"
        if out="$(helm uninstall "${name}" -n "${ns}" --wait --timeout 5m 2>&1)"; then
          printf '%s\n' "${out}"; continue
        fi
        printf '%s\n' "${out}"
        echo "PROBLEM: uninstall ${ns}/${name} failed twice; carrying on"
        helm_problems=$((helm_problems + 1))
      done <<< "${releases}"
    fi
  fi
  if [[ "${helm_problems}" -eq 0 ]]; then
    echo "HELM: 0 problems"
  else
    echo "HELM: ${helm_problems} problems, see above"
  fi

  step "PersistentVolumeClaims and PersistentVolumes"
  # Correction 53.1 (P5-S3): every kubectl call in this step may fail on the
  # lab link (a TLS handshake timeout, 25 Nov). A failed read or delete counts
  # as "unknown, try again" until PV_WAIT_S from the start of the step, never
  # fatal. Local-path PVs live on the nodes' root volumes, which the destroy
  # removes (D220), so going on at the limit loses nothing that bills.
  pv_file="${EVID}/down-pvs-${STAMP}.txt"
  PV_LIST_JQ='.items[]
    | "\(.metadata.name) node=\([.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]? | select(.key == "kubernetes.io/hostname") | .values[]] | join(",") | if . == "" then "-" else . end) path=\(.spec.hostPath.path // .spec.local.path // "-") claim=\(.spec.claimRef.namespace // "-")/\(.spec.claimRef.name // "-") class=\(.spec.storageClassName // "-") reclaim=\(.spec.persistentVolumeReclaimPolicy) phase=\(.status.phase // "-")"'
  t0="$(mono_ns)"
  pv_time_left() { (( ($(mono_ns) - t0) / 1000000000 < PV_WAIT_S )); }
  err_of() { head -n 2 "$1" | tr '\n' ' '; }
  # The last count of PVs that a read gave; "?" until one works.
  known="?"
  listed=0
  while :; do
    if kubectl get pv -o json --request-timeout=30s > "${WORK}/pv.json" 2> "${WORK}/pv.err" \
       && jq -r "${PV_LIST_JQ}" "${WORK}/pv.json" > "${pv_file}" 2> "${WORK}/pv.err"; then
      listed=1; known="$(grep -c . "${pv_file}" || true)"; break
    fi
    echo "  PV listing failed (unknown, trying again): $(err_of "${WORK}/pv.err")"
    pv_time_left || break
    sleep 10
  done
  if [[ "${listed}" -ne 1 ]]; then
    echo "PV listing: unknown (no read worked within ${PV_WAIT_S} s)"
  elif [[ -s "${pv_file}" ]]; then
    echo "PVs before deletion (saved to docs/evidence/p5-s1/$(basename "${pv_file}")):"
    sed 's/^/  /' "${pv_file}"
  else
    echo "no PersistentVolumes"
  fi
  # The PVC delete and the p5-smoke delete are retried inside the wait loop
  # until they work. p5-smoke's pods hold their PVCs; the namespace goes now,
  # so its PVs can go.
  pvc_deleted=0; smoke_done=0; left="?"
  while :; do
    if [[ "${pvc_deleted}" -eq 0 ]]; then
      if kubectl delete pvc --all --all-namespaces --wait=false --request-timeout=30s 2> "${WORK}/pvc.err"; then
        pvc_deleted=1
      else
        echo "  PVC delete failed (trying again): $(err_of "${WORK}/pvc.err")"
      fi
    fi
    if [[ "${smoke_done}" -eq 0 ]]; then
      if ns_out="$(kubectl get namespace p5-smoke -o name --request-timeout=30s 2>&1)"; then
        kubectl delete namespace p5-smoke --wait=false --request-timeout=30s && smoke_done=1 \
          || echo "  namespace p5-smoke delete failed (trying again)"
      elif grep -q 'NotFound\|not found' <<< "${ns_out}"; then
        smoke_done=1
      else
        echo "  namespace p5-smoke read failed (trying again): $(head -n 2 <<< "${ns_out}" | tr '\n' ' ')"
      fi
    fi
    if names="$(kubectl get pv -o name --request-timeout=30s 2> "${WORK}/pv.err")"; then
      left="$(grep -c . <<< "${names}" || true)"; known="${left}"
      [[ "${left}" -eq 0 ]] && break
      msg="${left} PV(s) left"
    else
      left="?"
      msg="PV read failed (unknown, trying again): $(err_of "${WORK}/pv.err")"
    fi
    pv_time_left || break
    echo "  ${msg}, +$(secs "${t0}" "$(mono_ns)") s"
    sleep 10
  done
  if [[ "${left}" == 0 ]]; then
    echo "no PersistentVolume left"
  else
    echo "PV: ${known} unknown or left, carrying on"
    # Correction 12, as amended by correction 53.1: list what can be read and
    # go on. With local-path the data is a directory on the node's root
    # volume, which goes with the node; eks-leftovers.sh proves the root
    # volumes are gone.
    orphans="${EVID}/orphan-volumes-$(utc_stamp).txt"
    if kubectl get pv -o json --request-timeout=30s > "${WORK}/pv.json" 2> "${WORK}/pv.err" \
       && jq -r "${PV_LIST_JQ}" "${WORK}/pv.json" > "${orphans}" 2> "${WORK}/pv.err"; then
      echo "still present (saved to docs/evidence/p5-s1/$(basename "${orphans}")):"
      while read -r line; do echo "  ${line}"; done < "${orphans}"
    else
      echo "could not list them: $(err_of "${WORK}/pv.err")"
    fi
    [[ "${pvc_deleted}" -eq 1 ]] || echo "the PVC delete never worked; the claims go with the cluster"
  fi
  if [[ "${smoke_done}" -eq 1 ]] && kubectl get namespace p5-smoke -o name --request-timeout=30s >/dev/null 2>&1; then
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
