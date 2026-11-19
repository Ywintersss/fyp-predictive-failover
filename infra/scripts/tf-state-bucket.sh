#!/usr/bin/env bash
# Creates the Terraform state bucket fyp-tfstate-<lab_account_id> in the
# Learner Lab account (brief P5-S1 4.4, D218), with versioning on and all
# public access blocked. No DynamoDB table: the backend locks with
# use_lockfile (Terraform 1.10 or later).
#
# Idempotent. If the bucket exists with versioning on and public access
# blocked, it says so and exits 0 without asking anything. If it exists but a
# setting is missing (an earlier run stopped half-way), it offers to apply the
# missing setting. Every change is asked for first (confirm).
#
# Changes AWS: run it yourself, or approve it by name (brief Section 0 item 4).
#
# Usage (from anywhere inside the repo):
#   infra/scripts/tf-state-bucket.sh
set -euo pipefail

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"

need_tools aws jq
lab_guard

BUCKET="${LAB_STATE_BUCKET}"

versioning_status() { aws s3api get-bucket-versioning --bucket "${BUCKET}" --query Status --output text 2>/dev/null || echo unknown; }
public_blocked() { # prints true when all four public access blocks are on
  aws s3api get-public-access-block --bucket "${BUCKET}" --output json 2>/dev/null \
    | jq -r '.PublicAccessBlockConfiguration | (.BlockPublicAcls and .IgnorePublicAcls and .BlockPublicPolicy and .RestrictPublicBuckets)' \
    || echo false
}
enable_versioning() {
  aws s3api put-bucket-versioning --bucket "${BUCKET}" --versioning-configuration Status=Enabled
  echo "Versioning: $(versioning_status)"
}
block_public() {
  aws s3api put-public-access-block --bucket "${BUCKET}" \
    --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
  echo "Public access blocked (all four settings): $(public_blocked)"
}

step "State bucket ${BUCKET}"
if out="$(aws s3api head-bucket --bucket "${BUCKET}" 2>&1)"; then
  ver="$(versioning_status)"
  pub="$(public_blocked)"
  echo "Bucket ${BUCKET} exists. Versioning: ${ver}. Public access blocked: ${pub}."
  if [[ "${ver}" == Enabled && "${pub}" == true ]]; then
    exit 0
  fi
  confirm "Apply the missing settings to ${BUCKET}?" || die "nothing changed"
  [[ "${ver}" == Enabled ]] || enable_versioning
  [[ "${pub}" == true ]] || block_public
  exit 0
fi

# head-bucket: 404 means no such bucket; 403 means the name is taken by
# another account (bucket names are global) or the role may not read it.
if ! grep -qE '\(404\)|Not Found' <<< "${out}"; then
  die "aws s3api head-bucket ${BUCKET} failed: $(grep -v '^[[:space:]]*$' <<< "${out}" | head -n 2)"
fi

echo "Bucket ${BUCKET} does not exist."
confirm "Create bucket ${BUCKET} in ${LAB_REGION} (versioning on, public access blocked)?" || die "nothing changed"

# us-east-1 takes no LocationConstraint (any other region needs one).
if [[ "${LAB_REGION}" == us-east-1 ]]; then
  aws s3api create-bucket --bucket "${BUCKET}" --output json
else
  aws s3api create-bucket --bucket "${BUCKET}" --output json \
    --create-bucket-configuration "LocationConstraint=${LAB_REGION}"
fi
aws s3api wait bucket-exists --bucket "${BUCKET}"
echo "Created ${BUCKET}."
enable_versioning
block_public
echo "Done. Terraform state for both roots goes to s3://${BUCKET}/<root>/terraform.tfstate."
