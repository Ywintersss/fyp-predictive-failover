# shellcheck shell=bash
# Shared helpers for the AWS Learner Lab scripts (P5-S1, D218). Sourced, never run:
#
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"
#
# On source it:
#   - sets REPO_ROOT (from this file's location, so a test copy works without git)
#     and LAB_VARS (infra/terraform/env/lab.tfvars.json, the one settings file);
#   - reads aws_profile, region, lab_account_id and cluster_name from LAB_VARS
#     into LAB_PROFILE, LAB_REGION, LAB_ACCOUNT_ID and LAB_CLUSTER;
#   - exports AWS_PROFILE and AWS_REGION from them, whatever the shell had, and
#     unsets AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY and AWS_SESSION_TOKEN so
#     credentials in the environment cannot win over the profile;
#   - exports EKS_KUBECONFIG=$HOME/.kube/fyp-eks;
#   - sets EV_DIR_NAME (docs/evidence/<name>/) and EV_TAG (the run-file
#     prefix) from FYP_EV_STEP: EV_DIR_NAME is the step, EV_TAG the step
#     without its hyphen (brief P5-S3 Section 10 correction 12; P6 correction
#     24.3). An exported FYP_EV_STEP wins. eks-run.sh and bootstrap-eks.sh
#     export both. Each later EKS session changes the one default line below
#     in its own correction.
#
# Functions: step, die, need_tools, lab_get, lab_guard, use_eks_kubeconfig,
# kube_server, require_eks_context, mono_ns, secs, wall_s, wsecs, utc_stamp, confirm, tf_init, eks_apply.
#
# Exit codes used by die/lab_guard: 1 failure, 3 placeholder left in LAB_VARS.

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "aws-lab.sh is a library: source it, do not run it." >&2
  exit 2
fi

step() { printf '\n==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

need_tools() { # tool...
  local t
  for t in "$@"; do
    command -v "${t}" >/dev/null || die "${t} not found on PATH"
  done
}

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
LAB_VARS="${REPO_ROOT}/infra/terraform/env/lab.tfvars.json"
LAB_BACKEND="${REPO_ROOT}/infra/terraform/env/lab.s3.tfbackend"
TF_DIR="${REPO_ROOT}/infra/terraform"

need_tools jq python3
[[ -f "${LAB_VARS}" ]] || die "settings file not found: ${LAB_VARS}"

# Prints one value from LAB_VARS (a jq path, for example '.zones[0]'). Dies if
# the value is missing or null.
lab_get() { # jq-path
  local v
  v="$(jq -er "$1" "${LAB_VARS}")" || die "${LAB_VARS}: $1 is missing or null"
  printf '%s\n' "${v}"
}

# `|| exit 1`: lab_get's die only ends the command substitution's subshell.
LAB_PROFILE="$(lab_get .aws_profile)" || exit 1
LAB_REGION="$(lab_get .region)" || exit 1
LAB_ACCOUNT_ID="$(lab_get .lab_account_id)" || exit 1
# shellcheck disable=SC2034  # LAB_CLUSTER and LAB_STATE_BUCKET are for the scripts that source this
LAB_CLUSTER="$(lab_get .cluster_name)" || exit 1
# shellcheck disable=SC2034
LAB_STATE_BUCKET="fyp-tfstate-${LAB_ACCOUNT_ID}"

unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
export AWS_PROFILE="${LAB_PROFILE}"
export AWS_REGION="${LAB_REGION}"
export AWS_DEFAULT_REGION="${LAB_REGION}"
export EKS_KUBECONFIG="${HOME}/.kube/fyp-eks"

# The step's evidence folder and run-file prefix, from one place (P5-S3
# correction 12). Not exported here: eks-run.sh and bootstrap-eks.sh export
# them; scripts run without those keep their own defaults.
: "${FYP_EV_STEP:=p7-s9}"
[[ "${FYP_EV_STEP}" =~ ^p[0-9]+-s[0-9]+$ ]] || die "FYP_EV_STEP must look like p5-s3, got '${FYP_EV_STEP}'"
# shellcheck disable=SC2034  # for the scripts that source this
EV_DIR_NAME="${FYP_EV_STEP}"
# shellcheck disable=SC2034
EV_TAG="${FYP_EV_STEP//-/}"

mono_ns()   { python3 -I -c 'import time; print(time.monotonic_ns())'; }
secs()      { python3 -I -c 'import sys; print(f"{(int(sys.argv[2]) - int(sys.argv[1])) / 1e9:.1f}")' "$1" "$2"; }
utc_stamp() { date -u +%Y%m%dT%H%M%SZ; }

# Wall clock beside the monotonic one (brief Section 8 correction 15 item 1).
# The monotonic clock stops while the WSL VM is paused (cycle 1 lost about
# 130 s); the wall clock is stepped back to the host's time, so a span on it
# covers the pause. Reports give wall-clock first, monotonic second.
wall_s() { date -u +%s.%N; }
wsecs()  { python3 -I -c 'import sys; print(f"{float(sys.argv[2]) - float(sys.argv[1]):.1f}")' "$1" "$2"; }

# First three non-empty lines of an aws error, with the lab session name (the
# student's name) cut from assumed-role ARNs.
lab_redact() {
  grep -v '^[[:space:]]*$' | head -n 3 | sed -E 's#(assumed-role/[^/ ]+/)[^ ]+#\1<session>#g'
}

# Dies if an aws error is the Learner Lab's end-of-session deny.
lab_session_check() { # aws-output
  if grep -q 'voc-cancel-cred' <<< "$1"; then
    die "Learner Lab session has ended: start the lab and paste fresh credentials into ${LAB_PROFILE}"
  fi
}

# Refuses (exit 3) while LAB_VARS holds a placeholder, then checks that the
# credentials in the profile belong to the lab account and that the lab
# session has not ended. Makes two read-only AWS calls: sts
# get-caller-identity and eks list-clusters.
lab_guard() {
  local left out rc account
  left="$(jq -r '[paths(scalars) as $p | select(getpath($p) | tostring | test("^(000000000000|FROM-STEP-0|FROM-PHASE-B)$")) | $p | map(tostring) | join(".")] | join(", ")' "${LAB_VARS}")"
  if [[ -n "${left}" ]]; then
    printf 'ERROR: %s still holds placeholders: %s. Fill them in (brief Section 4.2) first; no AWS call was made.\n' \
      "${LAB_VARS#"${REPO_ROOT}/"}" "${left}" >&2
    exit 3
  fi
  out="$(aws sts get-caller-identity --output json 2>&1)" && rc=0 || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    lab_session_check "${out}"
    if grep -qE 'ExpiredToken|RequestExpired|InvalidClientTokenId|UnrecognizedClientException|Unable to locate credentials|could not be found|token included in the request is (expired|invalid)' <<< "${out}"; then
      die "Learner Lab credentials in profile ${LAB_PROFILE} are missing or expired: paste fresh ones from AWS Details"
    fi
    die "aws sts get-caller-identity failed (exit ${rc}): $(lab_redact <<< "${out}")"
  fi
  account="$(jq -r '.Account // empty' <<< "${out}")"
  [[ -n "${account}" ]] || die "aws sts get-caller-identity returned no account"
  if [[ "${account}" != "${LAB_ACCOUNT_ID}" ]]; then
    die "profile ${LAB_PROFILE} is account ${account}, not the lab account ${LAB_ACCOUNT_ID}. No AWS change was made."
  fi
  # After a session ends, sts still answers but other calls are refused (seen
  # 19 Nov 2026: eks:ListClusters, explicit deny in voc-cancel-cred). One
  # read-only probe catches that before any work (correction 15 item 2).
  out="$(aws eks list-clusters --max-results 1 --output json 2>&1)" && rc=0 || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    lab_session_check "${out}"
    die "read-only probe aws eks list-clusters failed (exit ${rc}): $(lab_redact <<< "${out}")"
  fi
  echo "AWS: account ${account}, profile ${LAB_PROFILE}, region ${LAB_REGION}"
}

# Points kubectl and helm at the EKS kubeconfig written by eks-up.sh. The
# phase 4 scripts honour a pre-set KUBECONFIG, so they follow it too.
use_eks_kubeconfig() {
  [[ -f "${EKS_KUBECONFIG}" ]] || die "EKS kubeconfig ${EKS_KUBECONFIG} not found; run infra/scripts/eks-up.sh first"
  export KUBECONFIG="${EKS_KUBECONFIG}"
}

# EKS is recognised by the API server URL of the current context's cluster,
# never by the context name: eks-up.sh writes the context as fyp-eks
# (brief P5-S2 Section 8 correction 13). `kubectl config view` reads the
# kubeconfig only and sends no request.
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
kube_server() { kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null || true; }
# Dies unless the current context's API server is an EKS endpoint; prints it.
require_eks_context() {
  local ctx server
  ctx="$(kubectl config current-context 2>/dev/null || true)"
  server="$(kube_server)"
  [[ "${server}" =~ ${EKS_SERVER_RE} ]] \
    || die "the API server of context '${ctx}' (${server:-none}) is not an EKS endpoint (*.eks.amazonaws.com); nothing changed"
  echo "Kubernetes context: ${ctx}, API server ${server}"
}

# Asks a question on the terminal. Returns 0 only for the answer `yes`.
# Reads from /dev/tty, never from stdin, so a pipe cannot answer for the user;
# with no terminal the answer is no.
confirm() { # question
  local ans=""
  if ! { exec 9<>/dev/tty; } 2>/dev/null; then
    printf '%s [yes/no] no terminal, so: no\n' "$1" >&2
    return 1
  fi
  printf '%s [yes/no] ' "$1" >&9
  read -r ans <&9 || ans=""
  exec 9<&-
  [[ "${ans}" == yes ]]
}

# terraform init for one root (network or cluster) against the lab state bucket.
# The bucket and key are passed here, not in the backend file (brief Section 8
# correction 1).
tf_init() { # root
  terraform -chdir="${TF_DIR}/$1" init -input=false -reconfigure \
    -backend-config="${LAB_BACKEND}" \
    -backend-config="bucket=${LAB_STATE_BUCKET}" \
    -backend-config="key=$1/terraform.tfstate"
}

# kubectl apply for project-owned objects on EKS (D221, widened by D226): the
# step 1 manifests (eks-up.sh storage, eks-smoke.sh) and, from step 2, the
# namespace manifests. Step 1 cycle 2's eks-up died on a client timeout while
# kubectl downloaded the OpenAPI schema. Measured on kind with kubectl v1.36.2
# (P5-S2 context pass, Section T):
#   --validate=false removes the schema download for a new object;
#   on an object that exists, client-side apply still downloads it with
#     --validate=false (v03, v04) and so does --server-side alone (s03);
#     only --server-side --validate=false together request no /openapi/ path
#     (s04);
#   --validate=false makes the server ignore unknown fields
#     (fieldValidation=Ignore), so kubeconform -strict is the validation;
#   --force-conflicts with field manager fyp-eks: every object sent here is
#     ours. Never on kind, never on shared objects.
# Up to 3 attempts, 10 s apart, each logged. Input is read once into a
# temporary file, so a retry resends the same text even from a pipe.
# The body runs in a subshell with its own EXIT trap, so the temporary file is
# removed on every way out (success, failure, a set -e exit, Ctrl-C, TERM)
# and the caller's own EXIT trap is never replaced.
eks_apply() ( # file|-
  tmp=""
  trap 'if [[ -n "${tmp}" ]]; then rm -f -- "${tmp}"; fi' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # Explicit exits: set -e is off inside a function called as `eks_apply ... ||`.
  tmp="$(mktemp)" || exit 1
  if [[ "$1" == - ]]; then cat > "${tmp}" || exit 1; else cat -- "$1" > "${tmp}" || exit 1; fi
  rc=0
  for attempt in 1 2 3; do
    echo "kubectl apply --server-side: attempt ${attempt} of 3"
    rc=0
    kubectl apply --server-side --field-manager=fyp-eks --force-conflicts --validate=false \
      -f "${tmp}" || rc=$?
    if [[ "${rc}" -eq 0 ]]; then exit 0; fi
    echo "kubectl apply --server-side: attempt ${attempt} failed (exit ${rc})"
    if [[ "${attempt}" -lt 3 ]]; then sleep 10; fi
  done
  exit "${rc}"
)
