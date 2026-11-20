#!/usr/bin/env bash
# Runs lab_guard (infra/scripts/lib/aws-lab.sh) against a fake aws, one
# scenario per directory under scenarios/ (brief P5-S1 4.3 item 7). No AWS
# call is made: aws is the fake on PATH, HOME is a temporary directory, and the
# shell starts with the personal profile and an access key set, to prove the
# library overrides both.
#
# Each scenario holds:
#   vars.jq          a jq filter applied to base.tfvars.json (the settings file)
#   repo-settings    optional: start from the committed lab.tfvars.json instead
#   aws.out | aws.err + aws.rc   the fake's answer to sts get-caller-identity
#   probe.err + probe.rc  optional: the fake's refusal of eks list-clusters
#   expect           exit=<code>, calls=<number of aws calls>, and one or more
#                    text=<fragment the output must contain>
#
# Each scenario runs in a temporary copy of the library and settings, so
# nothing lands in the repository.
#
# Exit: 0 every scenario passed; 1 any failed.
#
# Usage (from anywhere):
#   infra/scripts/tests/aws-lab/run.sh [-v] [SCENARIO...]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
REPO_VARS="$(cd "${SCRIPTS}/../.." && pwd)/infra/terraform/env/lab.tfvars.json"
VERBOSE=0
if [[ "${1:-}" == "-v" ]]; then VERBOSE=1; shift; fi

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

if [[ $# -gt 0 ]]; then
  names=("$@")
else
  mapfile -t names < <(find "${HERE}/scenarios" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -n)
fi

failed=0
for name in "${names[@]}"; do
  src="${HERE}/scenarios/${name}"
  [[ -f "${src}/expect" ]] || { echo "${name}: no expect file" >&2; failed=1; continue; }
  want="$(sed -n 's/^exit=//p' "${src}/expect")"
  want_calls="$(sed -n 's/^calls=//p' "${src}/expect")"
  mapfile -t texts < <(sed -n 's/^text=//p' "${src}/expect")

  work="${TMP}/${name}"
  cp -r "${src}" "${work}"
  mkdir -p "${work}/repo/infra/scripts/lib" "${work}/repo/infra/terraform/env" "${work}/home"
  cp "${SCRIPTS}/lib/aws-lab.sh" "${work}/repo/infra/scripts/lib/"
  base="${HERE}/base.tfvars.json"
  [[ -f "${src}/repo-settings" ]] && base="${REPO_VARS}"
  jq -f "${src}/vars.jq" "${base}" > "${work}/repo/infra/terraform/env/lab.tfvars.json"

  set +e
  # shellcheck disable=SC2016  # $1 expands in the child bash, not here
  env HOME="${work}/home" FAKE_DIR="${work}" PATH="${HERE}/fake-aws:${PATH}" \
    AWS_PROFILE=default AWS_REGION=ap-southeast-1 AWS_ACCESS_KEY_ID=AKIAFAKEFAKEFAKEFAKE \
    bash -c 'set -euo pipefail; source "$1"; lab_guard' _ "${work}/repo/infra/scripts/lib/aws-lab.sh" \
    > "${work}/out.txt" 2>&1
  rc=$?
  set -e

  calls=0
  [[ -f "${work}/calls" ]] && calls="$(wc -l < "${work}/calls")"
  verdict=PASS
  [[ "${rc}" -eq "${want}" ]] || verdict=FAIL
  [[ "${calls}" -eq "${want_calls}" ]] || verdict=FAIL
  for t in "${texts[@]}"; do
    grep -qF -- "${t}" "${work}/out.txt" || verdict=FAIL
  done
  # Every aws call must have seen the lab profile and region, and no access key.
  if [[ -f "${work}/calls" ]] && grep -vq 'profile=fyp-lab region=us-east-1 env_key=unset$' "${work}/calls"; then
    verdict=FAIL
  fi
  [[ "${verdict}" == PASS ]] || failed=1
  printf '%-24s %s  exit %s (want %s), aws calls %s (want %s)\n' "${name}" "${verdict}" "${rc}" "${want}" "${calls}" "${want_calls}"
  if [[ "${VERBOSE}" -eq 1 || "${verdict}" == FAIL ]]; then
    sed 's/^/    | /' "${work}/out.txt"
    [[ -f "${work}/calls" ]] && sed 's/^/    calls| /' "${work}/calls"
  fi
done

if [[ "${failed}" -eq 0 ]]; then echo "all ${#names[@]} scenarios passed"; else echo "FAILED"; fi
exit "${failed}"
