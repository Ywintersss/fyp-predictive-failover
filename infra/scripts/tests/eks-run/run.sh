#!/usr/bin/env bash
# Offline tests of eks-run.sh's ALLOWED list (P7 brief Section 6 item 3;
# context pass G.6: no test covered it). No AWS, no cluster.
#   1. Every entry in ALLOWED is an executable file under infra/scripts/.
#   2. experiment/scenario-run.sh is in ALLOWED, and the header lists every
#      entry (correction 24.4 kept the two in step).
#   3. A script not in ALLOWED (and a path that only ends like one) is
#      refused with exit 2 before lib/aws-lab.sh is sourced: no aws call.
#   4. The default evidence step (lib/aws-lab.sh, P7 correction 32) is p7-s8,
#      and an exported FYP_EV_STEP wins.
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/eks-run/run.sh
# shellcheck disable=SC2015
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
ER="${SCRIPTS}/eks-run.sh"
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

allowed="$(sed -n 's/^ALLOWED="\(.*\)"$/\1/p' "${ER}")"
[[ -n "${allowed}" ]] || { bad "no ALLOWED= line"; exit 1; }
missing=""
for s in ${allowed}; do [[ -x "${SCRIPTS}/${s}" ]] || missing+=" ${s}"; done
[[ -z "${missing}" ]] && ok "1 every ALLOWED entry is an executable under infra/scripts ($(wc -w <<< "${allowed}") entries)" \
  || bad "1 not executable or missing:${missing}"
[[ " ${allowed} " == *" experiment/scenario-run.sh "* ]] && ok "2 experiment/scenario-run.sh is in ALLOWED" || bad "2 experiment/scenario-run.sh not in ALLOWED"
header="$(sed -n '/^# Usage:/,/^set -euo/p' "${ER}")"
nh=""; for s in ${allowed}; do grep -qF -- "${s}" <<< "${header}" || nh+=" ${s}"; done
[[ -z "${nh}" ]] && ok "2 the header lists every ALLOWED entry" || bad "2 not in the header:${nh}"
mkdir -p "${TMP}/bin"
printf '#!/bin/sh\necho "aws called" >> "%s/aws.log"; exit 1\n' "${TMP}" > "${TMP}/bin/aws"; chmod +x "${TMP}/bin/aws"
for s in scenario-run.sh experiment/../eks-up.sh eks-up.sh experiment/scenario-run.shx; do
  PATH="${TMP}/bin:${PATH}" "${ER}" "${s}" > "${TMP}/out" 2>&1; rc=$?
  [[ "${rc}" -eq 2 && ! -e "${TMP}/aws.log" ]] && grep -q 'is not a script eks-run.sh runs' "${TMP}/out" \
    && ok "3 '${s}' refused (exit 2, no aws call)" || { bad "3 '${s}': exit ${rc}"; sed 's/^/    /' "${TMP}/out"; }
done
# 4. The evidence step eks-run.sh exports comes from lib/aws-lab.sh's default
#    (P7 correction 32: p7-s8, so run folders land in docs/evidence/p7-s8/ and
#    scenario-run.sh's matrix is docs/evidence/matrix/p7-s8.jsonl), and an
#    exported FYP_EV_STEP still wins. Sourcing makes no aws call.
# shellcheck disable=SC2016  # expands in the child bash
step_of() { env -u FYP_EV_STEP HOME="${TMP}" PATH="${TMP}/bin:${PATH}" "$@" \
  bash -c 'source "$1"; echo "${EV_DIR_NAME} ${EV_TAG}"' _ "${SCRIPTS}/lib/aws-lab.sh" 2>&1; }
got="$(step_of)"
[[ "${got}" == "p7-s8 p7s8" && ! -e "${TMP}/aws.log" ]] && ok "4 default evidence step: EV_DIR_NAME EV_TAG = ${got}" || bad "4 default evidence step: got '${got}'"
got="$(step_of FYP_EV_STEP=p6-s4)"
[[ "${got}" == "p6-s4 p6s4" ]] && ok "4 an exported FYP_EV_STEP wins: ${got}" || bad "4 FYP_EV_STEP=p6-s4: got '${got}'"
if [[ "${fail}" -eq 0 ]]; then echo "EKS-RUN TESTS: ALL PASS"; else echo "EKS-RUN TESTS: FAIL"; fi
exit "${fail}"
