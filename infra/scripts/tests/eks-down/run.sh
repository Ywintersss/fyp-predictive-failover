#!/usr/bin/env bash
# Tests of eks-down.sh's Helm step (brief P5-S3 Section 10 correction 43,
# D251) and its PV step (correction 53.1). No AWS and no cluster: the whole script runs from a temporary copy
# of itself and lib/aws-lab.sh, with fake aws, kubectl, helm, terraform and
# sleep first on PATH (fake-bin/), a temporary HOME holding an empty
# kubeconfig, and the aws-lab tests' settings file. eks-leftovers.sh is a stub.
#
# The script runs under setsid, so it has no terminal: the destroy's confirm
# answers no by itself, nothing is applied, and the script stops there with
# "cluster not destroyed". Reaching that prompt is what "the destroy is still
# offered" means here.
#
# Cases (table.txt: wallet with revisions 1 and 2, chaos-mesh with 1):
#   clean        one table read, both releases uninstalled, HELM: 0 problems
#   reset-twice  the table read is reset twice, then succeeds: 3 reads, 10 s
#                apart; both releases uninstalled; HELM: 0 problems
#   purge        wallet fails at "Failed to purge the release": one kubectl
#                delete secret of both its Secrets, no retry, chaos-mesh still
#                uninstalled; HELM: 0 problems
#   other-once   chaos-mesh fails once otherwise: retried once, succeeds
#   other-twice  chaos-mesh fails twice: retried once, printed, carried on;
#                HELM: 1 problems
#   table-fails  the table read fails 3 times: no uninstall, said so;
#                HELM: 1 problems; the PVC step runs; the destroy is offered
#
# PV step cases (P5-S3 correction 53.1; fake kubectl PVJSON, PVNAMES, PVC_RCS,
# SVC_RCS):
#   pv-tls-mid   the PV listing finds 2; the count reads give 2, then a TLS
#                handshake timeout, then 1, then 0: the failed read is
#                "unknown, trying again", the loop ends at 0
#   pv-limit     the listing finds 2, every count read fails; with
#                EKS_DOWN_PV_WAIT_S=2 the loop ends at the limit with
#                "PV: 2 unknown or left, carrying on"
#   pv-allfail   the listing, the counts and the orphan listing all fail:
#                "PV: ? unknown or left, carrying on"
#   pvc-retry    the PVC delete fails twice, then works: 3 deletes
#   svc-fails    the Service read fails 3 times: "LoadBalancer Services:
#                unknown", carrying on
# Every case: helm is never asked for release records (no helm list or
# status), the PVC step runs, terraform plan -destroy runs, the confirm is
# reached, terraform apply is not. None asks "Destroy the cluster anyway?"
# (correction 53.1 dropped that confirm).
#
# Exit: 0 all pass; 1 a case failed.
# Usage: infra/scripts/tests/eks-down/run.sh [-v]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
VERBOSE=0; [[ "${1:-}" == -v ]] && VERBOSE=1
command -v setsid >/dev/null || { echo "setsid not found" >&2; exit 1; }
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

fail=0
run_case() { # name env...
  local name="$1"; shift
  local w="${TMP}/${name}"
  mkdir -p "${w}/repo/infra/scripts/lib" "${w}/repo/infra/terraform/env" \
    "${w}/repo/infra/terraform/cluster" "${w}/repo/infra/terraform/network" "${w}/home/.kube"
  cp "${SCRIPTS}/eks-down.sh" "${w}/repo/infra/scripts/"
  cp "${SCRIPTS}/lib/aws-lab.sh" "${w}/repo/infra/scripts/lib/"
  printf '#!/usr/bin/env bash\necho "LEFTOVERS: NONE"\n' > "${w}/repo/infra/scripts/eks-leftovers.sh"
  chmod +x "${w}/repo/infra/scripts/eks-leftovers.sh"
  cp "${HERE}/../aws-lab/base.tfvars.json" "${w}/repo/infra/terraform/env/lab.tfvars.json"
  : > "${w}/repo/infra/terraform/env/lab.s3.tfbackend"
  : > "${w}/home/.kube/fyp-eks"
  cp "${HERE}/table.txt" "${w}/"
  : > "${w}/kubectl-calls"; : > "${w}/helm-calls"; : > "${w}/terraform-calls"; : > "${w}/sleep-calls"
  set +e
  env -u KUBECONFIG -u TABLE_RCS -u HELM_PURGE_FAIL -u HELM_FAIL \
    -u SVC_RCS -u PVJSON -u PVNAMES -u PVC_RCS -u EKS_DOWN_PV_WAIT_S \
    HOME="${w}/home" FAKE_DIR="${w}" PATH="${HERE}/fake-bin:${PATH}" "$@" \
    setsid -w bash "${w}/repo/infra/scripts/eks-down.sh" < /dev/null > "${w}/out" 2>&1
  RC=$?
  set -e
  OUT="${w}/out"; W="${w}"
  [[ "${VERBOSE}" -eq 1 ]] && sed "s/^/  | /" "${OUT}"
  CASE="${name}"
  # Common to every case.
  want_text "Destroy cluster? [yes/no] no terminal, so: no"
  want_text "ERROR: cluster not destroyed"
  want_count "exit code" "${RC}" 1
  want_count "helm calls that are not uninstall" "$(grep -vc '^uninstall ' "${W}/helm-calls" || true)" 0
  want_count "PVC deletes" "$(grep -c '^delete pvc --all' "${W}/kubectl-calls" || true)" "${PVC_WANT:-1}"
  no_text "Destroy the cluster anyway?"
  want_count "terraform plan -destroy" "$(grep -c ' plan -destroy ' "${W}/terraform-calls" || true)" 1
  want_count "terraform apply" "$(grep -c ' apply ' "${W}/terraform-calls" || true)" 0
}
want_text() { # fragment
  if grep -qF -- "$1" "${OUT}"; then echo "PASS ${CASE}: \"$1\""
  else echo "FAIL ${CASE}: \"$1\" not in the output"; fail=1; fi
}
no_text() { # fragment
  if grep -qF -- "$1" "${OUT}"; then echo "FAIL ${CASE}: \"$1\" in the output"; fail=1
  else echo "PASS ${CASE}: no \"$1\""; fi
}
want_count() { # what got want
  if [[ "$2" == "$3" ]]; then echo "PASS ${CASE}: ${1} ${2}"
  else echo "FAIL ${CASE}: ${1} ${2}, want ${3}"; fail=1; fi
}
table_reads() { grep -c '^get secrets -A -l owner=helm' "${W}/kubectl-calls" || true; }
uninstalls()  { grep -c "^uninstall $1 -n $2 " "${W}/helm-calls" || true; }
deletes()     { grep -c '^delete secret ' "${W}/kubectl-calls" || true; }

run_case clean
want_count "table reads" "$(table_reads)" 1
want_count "uninstall wallet" "$(uninstalls wallet wallet)" 1
want_count "uninstall chaos-mesh" "$(uninstalls chaos-mesh chaos-mesh)" 1
want_count "secret deletes" "$(deletes)" 0
want_text "HELM: 0 problems"

run_case reset-twice TABLE_RCS="1 1 0"
want_count "table reads" "$(table_reads)" 3
want_count "sleeps of 10 s" "$(grep -c '^10$' "${W}/sleep-calls" || true)" 2
want_text "release table read 1/3 failed: Unable to connect to the server"
want_text "release table read 2/3 failed"
want_count "uninstall wallet" "$(uninstalls wallet wallet)" 1
want_count "uninstall chaos-mesh" "$(uninstalls chaos-mesh chaos-mesh)" 1
want_text "HELM: 0 problems"

run_case purge HELM_PURGE_FAIL=wallet
want_count "uninstall wallet (no retry)" "$(uninstalls wallet wallet)" 1
want_count "secret deletes" "$(deletes)" 1
want_count "delete of both wallet Secrets in one call" \
  "$(grep -c '^delete secret -n wallet sh.helm.release.v1.wallet.v1 sh.helm.release.v1.wallet.v2 ' "${W}/kubectl-calls" || true)" 1
want_count "uninstall chaos-mesh" "$(uninstalls chaos-mesh chaos-mesh)" 1
want_text "purge failed: deleting the release Secrets"
want_text "HELM: 0 problems"

run_case other-once HELM_FAIL=chaos-mesh:1
want_count "uninstall chaos-mesh" "$(uninstalls chaos-mesh chaos-mesh)" 2
want_text "uninstall chaos-mesh/chaos-mesh failed: retrying once"
want_count "secret deletes" "$(deletes)" 0
want_text "HELM: 0 problems"

run_case other-twice HELM_FAIL=chaos-mesh:5
want_count "uninstall chaos-mesh (one retry only)" "$(uninstalls chaos-mesh chaos-mesh)" 2
want_count "uninstall wallet" "$(uninstalls wallet wallet)" 1
want_text "PROBLEM: uninstall chaos-mesh/chaos-mesh failed twice; carrying on"
want_text "HELM: 1 problems, see above"

run_case table-fails TABLE_RCS="1 1 1"
want_count "table reads" "$(table_reads)" 3
want_count "uninstalls" "$(grep -c '^uninstall ' "${W}/helm-calls" || true)" 0
want_text "skipping the uninstalls"
want_text "HELM: 1 problems, see above"
want_text "==> PersistentVolumeClaims and PersistentVolumes"
no_text "HELM: 0 problems"

word_x() { local i out=""; for ((i = 0; i < 400; i++)); do out+="x "; done; echo "${out}"; }
pv_reads() { grep -c '^get pv -o name' "${W}/kubectl-calls" || true; }

run_case pv-clean-default
want_text "no PersistentVolumes"
want_text "no PersistentVolume left"
no_text "unknown or left"

run_case pv-tls-mid PVJSON="2" PVNAMES="2 x 1 0"
want_text "PVs before deletion"
want_text "PV read failed (unknown, trying again): Unable to connect to the server: net/http: TLS handshake timeout"
want_count "PV count reads" "$(pv_reads)" 4
want_text "no PersistentVolume left"
no_text "unknown or left"

run_case pv-limit PVJSON="2" PVNAMES="$(word_x)" EKS_DOWN_PV_WAIT_S=2
want_text "PV read failed (unknown, trying again)"
want_text "PV: 2 unknown or left, carrying on"
want_text "still present (saved to docs/evidence/p5-s1/orphan-volumes-"
no_text "no PersistentVolume left"

run_case pv-allfail PVJSON="$(word_x)" PVNAMES="$(word_x)" EKS_DOWN_PV_WAIT_S=2
want_text "PV listing failed (unknown, trying again)"
want_text "PV listing: unknown (no read worked within 2 s)"
want_text "PV: ? unknown or left, carrying on"
want_text "could not list them: Unable to connect to the server: net/http: TLS handshake timeout"

PVC_WANT=3 run_case pvc-retry PVC_RCS="1 1 0" PVNAMES="1 1 0"
want_text "PVC delete failed (trying again)"
want_text "no PersistentVolume left"
no_text "the PVC delete never worked"

run_case svc-fails SVC_RCS="1 1 1"
want_text "Service read 1/3 failed: Unable to connect to the server"
want_text "LoadBalancer Services: unknown (3 reads failed); carrying on"
want_count "Service reads" "$(grep -c '^get services -A -o json' "${W}/kubectl-calls" || true)" 3
want_text "HELM: 0 problems"

if [[ "${fail}" -eq 0 ]]; then echo "EKS-DOWN: ALL PASS"; else echo "EKS-DOWN: FAIL"; fi
exit "${fail}"
