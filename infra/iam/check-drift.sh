#!/usr/bin/env bash
# Compares the live CI role in AWS IAM with the records in this directory.
# The IAM console is the source of truth; the JSON files here are records of
# what was pasted into it (D124). Read-only (D156): it calls only
#   sts get-caller-identity, iam get-role, iam list-role-policies,
#   iam list-attached-role-policies, iam get-policy, iam list-policy-versions,
#   iam get-policy-version.
#
# Checks, in this order. Every check runs even when an earlier one fails.
#   1. trust policy of the role       == github-oidc-trust.json
#   2. inline policies on the role    none (the permissions are a managed policy, D171)
#   3. attached managed policies      exactly one, named <policy-name>
#   4. that policy's default version  == ecr-public-push-policy.json
#      (the number of versions is printed; AWS keeps at most five)
#
# Both sides of a comparison are normalised with `jq -S` (object keys sorted)
# plus a sort of the `sub` condition list. jq -S keeps array order, and the
# order of the `sub` values means nothing to IAM.
#
# Usage (from anywhere inside the repo):
#   infra/iam/check-drift.sh [role-name] [policy-name]
#
#   role-name    default fyp-github-ci-ecr-public (D89)
#   policy-name  default ecr-public-push-fyp, the customer managed policy
#
# Exit status: 0 no drift, 1 drift found, 2 something could not be read
# (2 wins over 1: a partial read cannot prove there is no drift).
# Uses your normal AWS CLI credentials (set AWS_PROFILE to pick a profile).
set -euo pipefail

ROLE="${1:-fyp-github-ci-ecr-public}"
POLICY="${2:-ecr-public-push-fyp}"

HERE="$(git rev-parse --show-toplevel)/infra/iam"
TRUST_FILE="${HERE}/github-oidc-trust.json"
POLICY_FILE="${HERE}/ecr-public-push-policy.json"

command -v aws >/dev/null || { echo "aws CLI not found" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq not found (sudo apt install jq)" >&2; exit 2; }

# Sorts the GitHub `sub` list in every condition operator; nothing else.
NORMALISE='(.Statement[]? | .Condition? | objects | .[]? | objects | .["token.actions.githubusercontent.com:sub"]?) |= (if type=="array" then sort else . end)'

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

drift=0
unreadable=0
ok()        { echo "OK:    $*"; }
drifted()   { echo "DRIFT: $*"; drift=1; }
cannot()    { echo "ERROR: $*" >&2; unreadable=1; }

compare() { # label record-file live-file
  if ! jq -S "${NORMALISE}" "$2" > "${TMP}/a" 2>/dev/null; then
    cannot "record ${2#"${HERE}"/} is not valid JSON"; return
  fi
  if ! jq -S "${NORMALISE}" "$3" > "${TMP}/b" 2>/dev/null; then
    cannot "live $1 is not valid JSON"; return
  fi
  if diff -u --label "record: ${2#"${HERE}"/}" --label "live: $1" "${TMP}/a" "${TMP}/b"; then
    ok "$1 matches ${2#"${HERE}"/}"
  else
    drifted "$1 differs from ${2#"${HERE}"/} (diff above, record first)"
  fi
}

# ---------------------------------------------------------------- identity
if identity="$(aws sts get-caller-identity --query Arn --output text)"; then
  echo "AWS identity: ${identity}"
else
  cannot "could not read the caller identity"
fi
echo "Role: ${ROLE}   managed policy: ${POLICY}"

# ---------------------------------------------------------------- 1. trust policy
# The CLI returns the document already decoded as a JSON object.
if aws iam get-role --role-name "${ROLE}" \
     --query Role.AssumeRolePolicyDocument --output json > "${TMP}/trust.live"; then
  compare "trust policy of ${ROLE}" "${TRUST_FILE}" "${TMP}/trust.live"
else
  cannot "could not read role ${ROLE}"
fi

# ---------------------------------------------------------------- 2. inline policies
if aws iam list-role-policies --role-name "${ROLE}" \
     --query PolicyNames --output json > "${TMP}/inline.json"; then
  n="$(jq 'length' "${TMP}/inline.json")"
  if [ "${n}" -eq 0 ]; then
    ok "no inline policies on ${ROLE}"
  else
    drifted "${n} inline polic(ies) on ${ROLE}: $(jq -r 'join(", ")' "${TMP}/inline.json")"
  fi
else
  cannot "could not list inline policies of ${ROLE}"
fi

# ---------------------------------------------------------------- 3. attached policies
policy_arn=""
if aws iam list-attached-role-policies --role-name "${ROLE}" \
     --query AttachedPolicies --output json > "${TMP}/attached.json"; then
  n="$(jq 'length' "${TMP}/attached.json")"
  names="$(jq -r '[.[].PolicyName] | join(", ")' "${TMP}/attached.json")"
  policy_arn="$(jq -r --arg p "${POLICY}" '.[] | select(.PolicyName == $p) | .PolicyArn' "${TMP}/attached.json")"
  if [ "${n}" -eq 1 ] && [ -n "${policy_arn}" ]; then
    ok "exactly one attached policy: ${POLICY}"
  else
    drifted "attached policies on ${ROLE} are [${names}], expected exactly [${POLICY}]"
  fi
else
  cannot "could not list attached policies of ${ROLE}"
fi

# ---------------------------------------------------------------- 4. managed policy document
# If the policy is not attached, still compare it when it exists in this
# account, so the document check runs whatever happened above.
if [ -z "${policy_arn}" ] && [ -n "${identity:-}" ]; then
  account="$(cut -d: -f5 <<< "${identity}")"
  policy_arn="arn:aws:iam::${account}:policy/${POLICY}"
  echo "(${POLICY} not found attached; trying ${policy_arn})"
fi
if [ -z "${policy_arn}" ]; then
  cannot "no ARN for policy ${POLICY}; its document was not compared"
elif ! version="$(aws iam get-policy --policy-arn "${policy_arn}" \
                    --query Policy.DefaultVersionId --output text)"; then
  cannot "could not read policy ${policy_arn}"
else
  if count="$(aws iam list-policy-versions --policy-arn "${policy_arn}" \
                --query 'length(Versions)' --output text)"; then
    echo "Policy ${POLICY}: default version ${version}, ${count} version(s) stored (AWS keeps at most 5)"
  else
    cannot "could not list the versions of ${policy_arn}"
  fi
  if aws iam get-policy-version --policy-arn "${policy_arn}" --version-id "${version}" \
       --query PolicyVersion.Document --output json > "${TMP}/policy.live"; then
    compare "managed policy ${POLICY} ${version}" "${POLICY_FILE}" "${TMP}/policy.live"
  else
    cannot "could not read version ${version} of ${policy_arn}"
  fi
fi

# ---------------------------------------------------------------- verdict
if [ "${unreadable}" -ne 0 ]; then
  echo "Incomplete: something could not be read (errors above)."
  [ "${drift}" -eq 0 ] || echo "Drift was also found in what could be read."
  exit 2
fi
if [ "${drift}" -eq 0 ]; then
  echo "No drift."
  exit 0
fi
echo "Drift found: the console and the records differ (details above)."
exit 1
