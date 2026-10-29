#!/usr/bin/env bash
# Compares the live CI role in AWS IAM with the records in this directory.
# The IAM console is the source of truth; the JSON files here are records of
# what was pasted into it (D124). Read-only: it calls only `aws iam get-role`
# and `aws iam get-role-policy`.
#
# Usage (from anywhere inside the repo):
#   infra/iam/check-drift.sh [role-name] [inline-policy-name]
#
#   role-name           default fyp-github-ci-ecr-public (D89)
#   inline-policy-name  default ecr-public-push-fyp. Before the console rename
#                       the live policy is ecr-public-push-fyp-patroni, so pass
#                       that name to check the old state.
#
# Exit status: 0 no drift, 1 drift found, 2 could not read the live role.
# Uses your normal AWS CLI credentials (set AWS_PROFILE to pick a profile).
set -euo pipefail

ROLE="${1:-fyp-github-ci-ecr-public}"
POLICY="${2:-ecr-public-push-fyp}"

HERE="$(git rev-parse --show-toplevel)/infra/iam"
TRUST_FILE="${HERE}/github-oidc-trust.json"
POLICY_FILE="${HERE}/ecr-public-push-policy.json"

command -v aws >/dev/null || { echo "aws CLI not found" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq not found (sudo apt install jq)" >&2; exit 2; }

echo "AWS identity: $(aws sts get-caller-identity --query Arn --output text)"
echo "Role: ${ROLE}   inline policy: ${POLICY}"

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

# The CLI returns both documents already decoded as JSON objects.
if ! aws iam get-role --role-name "${ROLE}" \
       --query Role.AssumeRolePolicyDocument --output json > "${TMP}/trust.live" ; then
  echo "Could not read role ${ROLE}" >&2; exit 2
fi
if ! aws iam get-role-policy --role-name "${ROLE}" --policy-name "${POLICY}" \
       --query PolicyDocument --output json > "${TMP}/policy.live" ; then
  echo "Could not read inline policy ${POLICY} on role ${ROLE}" >&2; exit 2
fi

drift=0
compare() { # label record-file live-file
  jq -S . "$2" > "${TMP}/a"
  jq -S . "$3" > "${TMP}/b"
  if diff -u --label "record: ${2#"${HERE}"/}" --label "live: $1" "${TMP}/a" "${TMP}/b"; then
    echo "OK: $1 matches ${2#"${HERE}"/}"
  else
    drift=1
  fi
}
compare "trust policy of ${ROLE}" "${TRUST_FILE}" "${TMP}/trust.live"
compare "inline policy ${POLICY}" "${POLICY_FILE}" "${TMP}/policy.live"

if [ "${drift}" -eq 0 ]; then
  echo "No drift."
else
  echo "Drift found: the console and the records differ (diff above, record first)."
fi
exit "${drift}"
