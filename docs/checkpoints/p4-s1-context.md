# P4-S1 context pass (routing)

Captured 2026-10-29, read-only. HEAD `bed36d1` on `main`. Working tree: only
`D infra/scripts/bootstrap-local.sh:Zone.Identifier` (unstaged deletion of a Windows ADS stub).

> The brief wasn't on disk during the first pass. Section 11 was filled in afterwards from the brief text
> pasted into the session (29 Oct 2026). The brief says it lives at `docs/briefs/CC_Brief_P4_S1_Routing.md`,
> but that file doesn't exist yet.

## 1. Repo tree (depth 3)

```
.github
.github/scripts
.github/scripts/image-change-filter.sh
.github/workflows
.github/workflows/patroni-image.yml
docs
docs/checkpoints
docs/evidence
infra
infra/charts
infra/charts/data-layer
infra/charts/data-layer/Chart.yaml
infra/charts/data-layer/files
infra/charts/data-layer/templates
infra/charts/data-layer/values-local.yaml
infra/charts/data-layer/values.yaml
infra/charts/observability
infra/charts/observability/Chart.yaml
infra/charts/observability/files
infra/charts/observability/templates
infra/charts/observability/values-local.yaml
infra/charts/observability/values.yaml
infra/iam
infra/iam/README.md
infra/iam/ecr-public-push-policy.json
infra/iam/github-oidc-trust.json
infra/images
infra/images/patroni
infra/images/patroni/Dockerfile
infra/images/patroni/entrypoint.sh
infra/local
infra/local/kind-fyp.yaml
infra/manifests
infra/manifests/namespace-data.yaml
infra/manifests/namespace-monitoring.yaml
infra/scripts
infra/scripts/bootstrap-local.sh
infra/scripts/create-grafana-secret.sh
infra/scripts/create-secrets.sh
infra/scripts/gate-snapshot.sh
infra/terraform
```

Chart files below depth 3:

```
infra/charts/data-layer/files/patroni.yaml
infra/charts/data-layer/templates/_helpers.tpl
infra/charts/data-layer/templates/etcd-service.yaml
infra/charts/data-layer/templates/etcd-statefulset.yaml
infra/charts/data-layer/templates/patroni-configmap.yaml
infra/charts/data-layer/templates/patroni-service.yaml
infra/charts/data-layer/templates/patroni-statefulset.yaml
infra/charts/observability/files/dashboards/failover-overview.json
infra/charts/observability/files/prometheus.yml
infra/charts/observability/templates/_helpers.tpl
infra/charts/observability/templates/grafana-configmap.yaml
infra/charts/observability/templates/grafana-deployment.yaml
infra/charts/observability/templates/grafana-service.yaml
infra/charts/observability/templates/prometheus-configmap.yaml
infra/charts/observability/templates/prometheus-service.yaml
infra/charts/observability/templates/prometheus-statefulset.yaml
```

`docs/evidence/` (names only; the directory is git-ignored via `.gitignore`, commit `d696e54`):

```
2026-10-08-gate1-etcd.txt
20261008-212342-step2-healthy.txt
20261008-214254-step3-after-switchover.txt
20261008-215154-step3-settled.txt
20261008-220722-step4a-before.txt
20261008-220820-step4a-after.txt
20261008-221113-step4b-before-pause.txt
20261008-221419-step4b-promoted.txt
20261008-221626-step5-rejoined.txt
20261011-212439-session-start.txt
20261020-220817-snapshot.txt
20261021-163920-observability-start.txt
20261021-195515-obs-switchover-before.txt
```

`infra/terraform/` is empty.

## 2. `infra/iam/`

Three files, shown in full below.

- **Drift-check diff commands: they don't exist.** Nothing in the repo or in git history (`git log -S`)
  compares the live role or policy with these JSON files (no `aws iam get-role` or `get-policy-version`
  plus `diff`). The workflow header says the role was created by hand in the IAM console from these files.
  The only `diff` commands in the repo are the change filter (`.github/scripts/image-change-filter.sh:71`)
  and the lockfile comparison (`patroni-image.yml:209`).
- **The trust policy's `sub` claim uses the repo name**, not numeric IDs:
  `repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main` (`StringEquals`, together with `aud = sts.amazonaws.com`).

#### `infra/iam/README.md`

~~~~
### This directory is a config record for AWS github actions OIDC provider and role
~~~~

#### `infra/iam/github-oidc-trust.json`

~~~~
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "GitHubActionsMainBranchOnly",
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::149536466796:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub": "repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main"
        }
      }
    }
  ]
}
~~~~

#### `infra/iam/ecr-public-push-policy.json`

~~~~
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "LogInToEcrPublic",
      "Effect": "Allow",
      "Action": [
        "ecr-public:GetAuthorizationToken",
        "sts:GetServiceBearerToken"
      ],
      "Resource": "*"
    },
    {
      "Sid": "PushAndCheckFypPatroniOnly",
      "Effect": "Allow",
      "Action": [
        "ecr-public:BatchCheckLayerAvailability",
        "ecr-public:InitiateLayerUpload",
        "ecr-public:UploadLayerPart",
        "ecr-public:CompleteLayerUpload",
        "ecr-public:PutImage",
        "ecr-public:DescribeImages"
      ],
      "Resource": "arn:aws:ecr-public::149536466796:repository/fyp/patroni"
    }
  ]
}
~~~~

## 3. CI and scripts (full content)

#### `.github/workflows/patroni-image.yml`

~~~~yaml
# Builds the in-house Patroni image (D63, D67) for linux/amd64 and linux/arm64
# and pushes it to ECR Public (D71, D75). Decision register: D73 and the entries that follow it.
#
# CI never edits values files (D73). After a build, copy the index digest from
# the run summary into infra/charts/data-layer/values-local.yaml by hand.
#
# Setup, once: the OIDC provider and IAM role are created in the IAM console
# from the JSON in infra/iam/, and the AWS_CI_ROLE_ARN and AWS_ACCOUNT_ID
# repository variables are set with `gh variable set`.
#
# Actions are pinned by full commit SHA (D73); the comment names the release.
# To update one: git ls-remote --tags https://github.com/<owner>/<action> and
# take the commit of the new release.
name: patroni-image

on:
  push:
    branches: [main]
    paths:
      - "infra/images/patroni/**"
  # Manual run: always builds, ignoring the cosmetic filter.
  # Use it after changing this workflow, or if a previous build failed.
  workflow_dispatch:

# One image build at a time; a second push waits instead of racing the first.
concurrency:
  group: patroni-image
  cancel-in-progress: false

env:
  IMAGE: public.ecr.aws/i6w7o2q3/fyp/patroni
  ECR_REPOSITORY: fyp/patroni
  CONTEXT: infra/images/patroni

jobs:
  decide:
    # Manual runs started from another branch are refused here.
    if: github.ref == 'refs/heads/main'
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    permissions:
      contents: read
    outputs:
      build: ${{ steps.filter.outputs.build }}
      tag: ${{ steps.tag.outputs.tag }}
    steps:
      - name: Check out the pushed commit
        uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5.1.0
        with:
          fetch-depth: 0 # full history, so the filter can reach github.event.before

      - name: Decide whether this push needs a new image
        id: filter
        env:
          EVENT: ${{ github.event_name }}
          BEFORE: ${{ github.event.before }}
        run: |
          if [ "$EVENT" = "workflow_dispatch" ]; then
            echo "### Change filter: build (manual run, filter bypassed)" >> "$GITHUB_STEP_SUMMARY"
            echo "build=true" >> "$GITHUB_OUTPUT"
            exit 0
          fi
          decision=$(.github/scripts/image-change-filter.sh "$BEFORE" "$GITHUB_SHA" "$CONTEXT" 2> reasons.txt)
          {
            echo "### Change filter: $decision"
            sed 's/^/- /' reasons.txt
          } >> "$GITHUB_STEP_SUMMARY"
          if [ "$decision" = "build" ]; then
            echo "build=true" >> "$GITHUB_OUTPUT"
          else
            echo "build=false" >> "$GITHUB_OUTPUT"
          fi

      - name: Work out the tag (D73 rule)
        id: tag
        if: steps.filter.outputs.build == 'true'
        run: |
          dockerfile="$CONTEXT/Dockerfile"
          pg_major=$(sed -nE 's/^ARG PG_BASE=postgres:([0-9]+)-.*/\1/p' "$dockerfile")
          patroni=$(sed -nE 's/^ARG PATRONI_VERSION=([^[:space:]]+).*/\1/p' "$dockerfile")
          if [ -z "$pg_major" ] || [ -z "$patroni" ]; then
            echo "::error::Could not read PG_BASE or PATRONI_VERSION from $dockerfile"
            exit 1
          fi
          # Fixed 7 characters, so the same commit always gives the same tag.
          tag="${pg_major}-${patroni}-${GITHUB_SHA::7}"
          echo "tag=$tag" >> "$GITHUB_OUTPUT"
          echo "Tag: \`$tag\`" >> "$GITHUB_STEP_SUMMARY"

  build:
    needs: decide
    if: needs.decide.outputs.build == 'true'
    runs-on: ubuntu-24.04
    timeout-minutes: 45
    permissions:
      contents: read
      id-token: write # lets this job ask GitHub for an OIDC token to give to AWS
    env:
      TAG: ${{ needs.decide.outputs.tag }}
    steps:
      - name: Check out the pushed commit
        uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5.1.0

      - name: Get short-lived AWS credentials through OIDC
        uses: aws-actions/configure-aws-credentials@e1253824e5c10ff9df46874f81ed3ec929e19cfd # v6.3.0
        with:
          role-to-assume: ${{ vars.AWS_CI_ROLE_ARN }}
          allowed-account-ids: ${{ vars.AWS_ACCOUNT_ID }}
          aws-region: us-east-1 # the ECR Public API exists only in us-east-1
          role-session-name: patroni-image-${{ github.run_id }}

      - name: Refuse to overwrite an existing tag
        run: |
          if out=$(aws ecr-public describe-images --repository-name "$ECR_REPOSITORY" \
                     --image-ids imageTag="$TAG" 2>&1); then
            echo "::error::Tag $TAG already exists in ECR Public. Tags are never overwritten (D73)."
            exit 1
          elif grep -q ImageNotFoundException <<< "$out"; then
            echo "Tag $TAG is free."
          else
            # Any other error (network, permissions) must stop the run:
            # pushing without knowing could overwrite a tag.
            echo "$out"
            echo "::error::Could not check whether $TAG exists"
            exit 1
          fi

      - name: Register QEMU so this amd64 runner can build arm64
        uses: docker/setup-qemu-action@99012661954931238ded8c8b007157a8430204e1 # v4.4.0

      - name: Start a BuildKit builder that can build several platforms
        uses: docker/setup-buildx-action@f87e5991a6d7451dcb8d9637bfbc97413f497069 # v4.4.1

      - name: Log in to ECR Public
        run: |
          aws ecr-public get-login-password \
            | docker login --username AWS --password-stdin public.ecr.aws

      - name: Build both platforms and push
        run: |
          docker buildx build \
            --platform linux/amd64,linux/arm64 \
            --label "org.opencontainers.image.revision=$GITHUB_SHA" \
            --tag "$IMAGE:$TAG" \
            --metadata-file "$RUNNER_TEMP/build-meta.json" \
            --push \
            "$CONTEXT"

      - name: Check the pushed index lists both platforms
        id: index
        run: |
          digest=$(jq -r '."containerimage.digest"' "$RUNNER_TEMP/build-meta.json")
          case "$digest" in sha256:*) ;; *) echo "::error::No digest in build metadata"; exit 1 ;; esac
          # Reading by digest proves the registry really holds this index.
          docker buildx imagetools inspect --raw "$IMAGE@$digest" > "$RUNNER_TEMP/index.json"
          for arch in amd64 arm64; do
            if ! jq -e --arg a "$arch" \
                 'any(.manifests[]; .platform.os == "linux" and .platform.architecture == $a)' \
                 "$RUNNER_TEMP/index.json" > /dev/null; then
              echo "::error::linux/$arch is missing from the index (D75)"
              exit 1
            fi
          done
          echo "digest=$digest" >> "$GITHUB_OUTPUT"

      - name: Run each platform once and record versions
        env:
          DIGEST: ${{ steps.index.outputs.digest }}
        run: |
          ref="$IMAGE@$DIGEST"
          {
            echo "## Patroni image built"
            echo
            echo "| Field | Value |"
            echo "|---|---|"
            echo "| Commit | \`$GITHUB_SHA\` |"
            echo "| Tag | \`$TAG\` |"
            echo "| **Index digest (copy this)** | \`$DIGEST\` |"
            echo "| Full reference | \`$ref\` |"
          } >> "$GITHUB_STEP_SUMMARY"
          # Run each platform by its OWN manifest digest, not the index digest.
          # Docker's local store keeps one image per reference; pulling the
          # index digest twice (amd64, then arm64) fails with
          # "cannot overwrite digest".
          for arch in amd64 arm64; do
            pdigest=$(jq -r --arg a "$arch" \
              '.manifests[] | select(.platform.os == "linux" and .platform.architecture == $a) | .digest' \
              "$RUNNER_TEMP/index.json")
            if ! [[ "$pdigest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
              echo "::error::Expected one linux/$arch manifest digest, got: $pdigest"
              exit 1
            fi
            pref="$IMAGE@$pdigest"
            pg=$(docker run --rm --platform "linux/$arch" --entrypoint postgres "$pref" --version)
            pa=$(docker run --rm --platform "linux/$arch" --entrypoint patroni "$pref" --version)
            echo "| linux/$arch | \`$pdigest\` (do not copy); $pg; $pa |" >> "$GITHUB_STEP_SUMMARY"
            docker run --rm --platform "linux/$arch" --entrypoint cat "$pref" \
              /opt/patroni/requirements.lock > "$RUNNER_TEMP/requirements-$arch.lock"
          done
          {
            echo
            echo "<details><summary>Python packages (requirements.lock, arm64)</summary>"
            echo
            echo '```'
            cat "$RUNNER_TEMP/requirements-arm64.lock"
            echo '```'
            echo "</details>"
          } >> "$GITHUB_STEP_SUMMARY"
          if ! diff -q "$RUNNER_TEMP/requirements-amd64.lock" "$RUNNER_TEMP/requirements-arm64.lock" > /dev/null; then
            echo "::warning::amd64 and arm64 resolved different Python packages; see the diff below"
            diff "$RUNNER_TEMP/requirements-amd64.lock" "$RUNNER_TEMP/requirements-arm64.lock" || true
          fi
~~~~

#### `.github/scripts/image-change-filter.sh`

~~~~bash
#!/usr/bin/env bash
# Decides whether a push needs a new Patroni image (D87 skip rule).
#
# Usage: image-change-filter.sh <before-sha> <after-sha> <dir>
#   before-sha  where main pointed before the push (github.event.before)
#   after-sha   the pushed commit (GITHUB_SHA)
#   dir         the image build context, e.g. infra/images/patroni
#
# Prints exactly one word on stdout: "build" or "skip".
# Prints one reason per line on stderr, for the job summary.
#
# Rule: when unsure, build. A false build costs CI minutes; a false skip
# leaves the registry without a real change.
#   - Full-line comments, blank lines and trailing whitespace are cosmetic.
#   - Dockerfile parser directives (# syntax=, # escape=, # check=) and a
#     shebang on line 1 are NOT cosmetic.
#   - Inline comments are never stripped (a # inside a string is not a comment).
#   - *.md files are cosmetic (they never enter the image).
#   - Added, deleted or chmod-changed files always build.
#
# Try it locally:  infra/scripts/image-change-filter.sh HEAD~1 HEAD infra/images/patroni
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: $0 <before-sha> <after-sha> <dir>" >&2
  exit 2
fi
before=$1 after=$2 dir=${3%/}

build() { echo "$1" >&2; echo build; exit 0; }

# A push that created the branch has no "before"; GitHub sends 40 zeros.
if [[ -z "$before" || "$before" =~ ^0+$ ]]; then
  build "no previous commit to compare with (first push)"
fi
# After a force push the old commit may be missing from history.
if ! git cat-file -e "${before}^{commit}" 2>/dev/null; then
  build "previous commit ${before} is not in history (force push?)"
fi

# Remove what cannot change the image. Order matters: trailing whitespace
# goes first so whitespace-only lines become empty and are deleted.
normalise() {
  sed -E \
    -e 's/[[:space:]]+$//' \
    -e '1{/^#!/b' -e '}' \
    -e '/^[[:space:]]*#[[:space:]]*(syntax|escape|check)[[:space:]]*=/Ib' \
    -e '/^[[:space:]]*#/d' \
    -e '/^$/d'
}

mode_of() { git ls-tree "$1" -- "$2" | awk '{print $1}'; }

changed=0
real=0
while IFS=$'\t' read -r status path; do
  [ -n "$path" ] || continue
  changed=$((changed + 1))
  case "$path" in
    *.md)
      echo "cosmetic: $path (Markdown)" >&2
      continue ;;
  esac
  case "$status" in
    M) ;;
    *) echo "real: $path (status $status)" >&2; real=1; continue ;;
  esac
  if [ "$(mode_of "$before" "$path")" != "$(mode_of "$after" "$path")" ]; then
    echo "real: $path (file mode changed)" >&2; real=1; continue
  fi
  if diff -q <(git show "${before}:${path}" | normalise) \
             <(git show "${after}:${path}" | normalise) >/dev/null; then
    echo "cosmetic: $path (comments or whitespace only)" >&2
  else
    echo "real: $path (content changed)" >&2; real=1
  fi
done < <(git diff --no-renames --name-status "$before" "$after" -- "$dir")

if [ "$changed" -eq 0 ]; then
  echo "no net change under $dir between the two commits" >&2
  echo skip
elif [ "$real" -eq 1 ]; then
  echo build
else
  echo skip
fi
~~~~

#### `infra/scripts/create-secrets.sh`

~~~~bash
#!/usr/bin/env bash
# Creates the Patroni credentials Secret in namespace "data" (D78).
#
# Idempotent: if the Secret already exists, it is left untouched.
# Patroni writes these passwords into PostgreSQL once, at initdb. A new
# password in the Secret would NOT change the database, so replicas would
# fail to authenticate. Only delete the Secret together with a full wipe of
# the Patroni PVCs, and then rerun this script.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/create-secrets.sh
set -euo pipefail

NAMESPACE="data"
SECRET="patroni-credentials"

REPO_ROOT="$(git rev-parse --show-toplevel)"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-data.yaml"

command -v kubectl >/dev/null || { echo "kubectl not found" >&2; exit 1; }
command -v openssl >/dev/null || { echo "openssl not found (sudo apt install openssl)" >&2; exit 1; }

echo "Kubernetes context: $(kubectl config current-context)"

# 1. Namespace first (Option 2): declarative, from the committed manifest.
kubectl apply -f "${NS_MANIFEST}"

# 2. Leave an existing Secret alone.
if kubectl -n "${NAMESPACE}" get secret "${SECRET}" >/dev/null 2>&1; then
  echo "Secret ${NAMESPACE}/${SECRET} already exists, left unchanged."
  exit 0
fi

# 3. Generate passwords into files only this user can read, so they never
#    appear in the shell history or in the process list (ps). Hex keeps them
#    safe inside connection strings and .pgpass without escaping.
umask 077
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
openssl rand -hex 24 | tr -d '\n' > "${TMP}/superuser-password"
openssl rand -hex 24 | tr -d '\n' > "${TMP}/replication-password"

kubectl -n "${NAMESPACE}" create secret generic "${SECRET}" \
  --from-file=superuser-password="${TMP}/superuser-password" \
  --from-file=replication-password="${TMP}/replication-password"

kubectl -n "${NAMESPACE}" label secret "${SECRET}" app.kubernetes.io/part-of=data-layer >/dev/null

echo "Secret ${NAMESPACE}/${SECRET} created (keys: superuser-password, replication-password)."
echo "Read one back with:"
echo "  kubectl -n ${NAMESPACE} get secret ${SECRET} -o jsonpath='{.data.superuser-password}' | base64 -d; echo"
~~~~

#### `infra/scripts/create-grafana-secret.sh`

~~~~bash
#!/usr/bin/env bash
# Creates the Grafana admin Secret `grafana-admin` in namespace `monitoring`.
#
# - Applies infra/manifests/namespace-monitoring.yaml first, so the namespace
#   exists before Helm runs (same pattern as create-secrets.sh, D78 and D79).
# - Idempotent: if the Secret already exists, it is left alone.
# - The password is 48 random hex characters. It passes through a file only
#   you can read, so it never appears in shell history or process arguments.
#
# Read the password later with:
#   kubectl -n monitoring get secret grafana-admin \
#     -o jsonpath='{.data.admin-password}' | base64 -d; echo
set -euo pipefail

NAMESPACE="monitoring"
SECRET="grafana-admin"
REPO_ROOT="$(git rev-parse --show-toplevel)"
NS_MANIFEST="${REPO_ROOT}/infra/manifests/namespace-monitoring.yaml"

kubectl apply -f "${NS_MANIFEST}"

if kubectl -n "${NAMESPACE}" get secret "${SECRET}" >/dev/null 2>&1; then
  echo "Secret ${NAMESPACE}/${SECRET} already exists; leaving it unchanged."
  exit 0
fi

umask 077
WORKDIR="$(mktemp -d)"
trap 'rm -rf "${WORKDIR}"' EXIT

printf '%s' "admin" > "${WORKDIR}/admin-user"
openssl rand -hex 24 | tr -d '\n' > "${WORKDIR}/admin-password"

kubectl -n "${NAMESPACE}" create secret generic "${SECRET}" \
  --from-file=admin-user="${WORKDIR}/admin-user" \
  --from-file=admin-password="${WORKDIR}/admin-password"

echo "Created Secret ${NAMESPACE}/${SECRET} (user: admin)."
~~~~

#### `infra/scripts/bootstrap-local.sh`

~~~~bash
#!/usr/bin/env bash
# Builds the whole local stack on kind, from nothing or from a half-finished run.
#
#   1. kind cluster `fyp` from infra/local/kind-fyp.yaml (D59, D60)
#   2. namespace `data` + Patroni Secret       (create-secrets.sh, D78, D79)
#   3. Helm release `data-layer`: etcd + Patroni (D64)
#   4. wait for one Patroni leader and two streaming replicas
#   5. namespace `monitoring` + Grafana Secret (create-grafana-secret.sh)
#   6. Helm release `observability`: Prometheus + Grafana (D91)
#   7. evidence snapshot                       (gate-snapshot.sh, D85)
#
# Idempotent: every step skips what already exists. Helm releases are only
# ever INSTALLED, never upgraded, so re-running this can never roll the
# Patroni pods and cause a failover (D83). Change a release on purpose,
# with `helm upgrade`, never through this script.
#
# Every command here targets the kind cluster through a private kubeconfig,
# whatever your current kubectl context is (for example an EKS context later).
#
# Usage (from anywhere inside the repo):
#   infra/scripts/bootstrap-local.sh
set -euo pipefail

CLUSTER="fyp"
REPO_ROOT="$(git rev-parse --show-toplevel)"
KIND_CONFIG="${REPO_ROOT}/infra/local/kind-fyp.yaml"
DATA_CHART="${REPO_ROOT}/infra/charts/data-layer"
OBS_CHART="${REPO_ROOT}/infra/charts/observability"
SCRIPTS="${REPO_ROOT}/infra/scripts"
PATRONI_WAIT_SECONDS=600

step() { printf '\n==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- 0. checks
step "Checking tools"
for tool in docker kind kubectl helm openssl git; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop first."

# ---------------------------------------------------------------- 1. cluster
step "1/7 kind cluster '${CLUSTER}'"
if kind get clusters 2>/dev/null | grep -qx "${CLUSTER}"; then
  echo "Cluster '${CLUSTER}' already exists; skipping create."
else
  kind create cluster --config "${KIND_CONFIG}" --wait 180s
fi

# Private kubeconfig for this run only. Child scripts inherit KUBECONFIG, so
# they also hit kind, and your own current context is never changed.
KUBECONFIG_TMP="$(mktemp)"
trap 'rm -f "${KUBECONFIG_TMP}"' EXIT
kind get kubeconfig --name "${CLUSTER}" > "${KUBECONFIG_TMP}"
export KUBECONFIG="${KUBECONFIG_TMP}"
echo "Using context: $(kubectl config current-context)"

kubectl wait --for=condition=Ready nodes --all --timeout=180s

# ---------------------------------------------------------------- 2. data secret
step "2/7 Namespace 'data' and Patroni Secret"
"${SCRIPTS}/create-secrets.sh"

# ---------------------------------------------------------------- 3. data-layer
step "3/7 Helm release 'data-layer'"
if helm status data-layer -n data >/dev/null 2>&1; then
  echo "Release data-layer already installed; skipping (never upgraded here, D83)."
else
  helm install data-layer "${DATA_CHART}" -n data \
    -f "${DATA_CHART}/values-local.yaml"
fi

# ---------------------------------------------------------------- 4. wait for Patroni
step "4/7 Waiting for etcd and Patroni"
kubectl -n data rollout status statefulset/etcd --timeout=300s
kubectl -n data rollout status statefulset/patroni --timeout="${PATRONI_WAIT_SECONDS}s"

# Ask Patroni itself (REST /cluster, through the API server) until it reports
# one leader and two streaming replicas. Tries each pod, since any member answers.
deadline=$(( SECONDS + PATRONI_WAIT_SECONDS ))
while :; do
  leaders=0; streaming=0
  for pod in patroni-0 patroni-1 patroni-2; do
    if json="$(kubectl get --raw "/api/v1/namespaces/data/pods/${pod}:8008/proxy/cluster" 2>/dev/null)"; then
      # `|| true`: grep finding nothing is normal while Patroni starts, and
      # must not stop the script under `set -o pipefail`.
      leaders="$( { grep -oE '"role": *"leader"' <<<"${json}" || true; } | wc -l)"
      streaming="$( { grep -oE '"state": *"streaming"' <<<"${json}" || true; } | wc -l)"
      break
    fi
  done
  if [[ "${leaders}" -eq 1 && "${streaming}" -eq 2 ]]; then
    echo "Patroni: 1 leader, 2 streaming replicas."
    break
  fi
  (( SECONDS < deadline )) || die "Patroni not healthy after ${PATRONI_WAIT_SECONDS}s (leaders=${leaders}, streaming=${streaming})."
  echo "Patroni not ready yet (leaders=${leaders}, streaming=${streaming}); retrying in 5 s"
  sleep 5
done

# ---------------------------------------------------------------- 5. grafana secret
step "5/7 Namespace 'monitoring' and Grafana Secret"
"${SCRIPTS}/create-grafana-secret.sh"

# ---------------------------------------------------------------- 6. observability
step "6/7 Helm release 'observability'"
if helm status observability -n monitoring >/dev/null 2>&1; then
  echo "Release observability already installed; skipping (use helm upgrade on purpose)."
else
  helm install observability "${OBS_CHART}" -n monitoring \
    -f "${OBS_CHART}/values-local.yaml"
fi
kubectl -n monitoring rollout status statefulset/prometheus --timeout=300s
kubectl -n monitoring rollout status deployment/grafana --timeout=300s

# ---------------------------------------------------------------- 7. evidence
step "7/7 Evidence snapshot"
"${SCRIPTS}/gate-snapshot.sh" bootstrap

cat <<'EOF'

Done. To open the dashboards (each in its own terminal):
  kubectl -n monitoring --context kind-fyp port-forward svc/grafana 3000:3000      # http://localhost:3000
  kubectl -n monitoring --context kind-fyp port-forward svc/prometheus 9090:9090   # http://localhost:9090/targets
Grafana admin password:
  kubectl --context kind-fyp -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
EOF
~~~~

#### `gate-snapshot.sh` (summary)

`infra/scripts/gate-snapshot.sh [LABEL]` must run from the repo root. It writes
`docs/evidence/<YYYYmmdd-HHMMSS>-<LABEL>.txt` (also sent to stdout with tee) containing:

1. `kubectl get nodes -L topology.kubernetes.io/zone`
2. Patroni pods in `data` (`-l app.kubernetes.io/name=patroni -o wide`)
3. `patronictl list`, run in the first `patroni-N` pod that answers within 8 s
4. `etcdctl endpoint status --cluster -w table` (D81), run in the first `etcd-N` pod that answers
5. The Patroni leader key `/service/fyp-pg/leader`

It is namespace-hardcoded to `data` and knows nothing about the `monitoring` namespace.

Git file modes: `bootstrap-local.sh` and `.github/scripts/image-change-filter.sh` are `100644`
(not executable). The other three scripts are `100755`. The workflow calls the filter as
`.github/scripts/image-change-filter.sh ...`, which needs the executable bit.

## 4. `infra/charts/observability/`

The render guard is the `observability.guards` define in `templates/_helpers.tpl`. Every template
except `_helpers.tpl` starts with `{{- include "observability.guards" . -}}`.

#### `Chart.yaml`

~~~~yaml
apiVersion: v2
name: observability
description: Prometheus and Grafana for the FYP predictive failover cluster (D91). Written in-house; official images pinned by index digest.
type: application
version: 0.1.0
# Prometheus LTS version / Grafana version. Informational only: the digests in
# the values files decide what actually runs.
appVersion: "prom-3.13.2_graf-13.2.4"
~~~~

#### `values.yaml`

~~~~yaml
# Defaults shared by every environment.
# Environment-specific values (digests, storage class, kind-only placement)
# live in values-local.yaml (and later values-eks.yaml).
#
# The chart refuses to render unless:
#   - the release namespace is `monitoring` (D79 pattern), and
#   - every image digest is `sha256:` followed by 64 hex characters (D64 pattern).

prometheus:
  image:
    repository: quay.io/prometheus/prometheus
    # Set per environment. Left empty here so a missing digest fails at
    # `helm template`, not at image pull.
    digest: ""
  # The Prometheus image runs as `nobody`. Set explicitly instead of relying
  # on the image default (same approach as uid 999 in D83).
  uid: 65534
  retention:
    time: 15d
    # Kept below the volume size: the write-ahead log and compaction need headroom.
    size: 4GB
  storage:
    size: 5Gi
    # Empty means the cluster's default StorageClass.
    storageClassName: ""
  resources:
    requests:
      cpu: 100m
      memory: 256Mi
    limits:
      memory: 1Gi

grafana:
  image:
    repository: docker.io/grafana/grafana
    digest: ""
  uid: 472
  # Secret created by infra/scripts/create-grafana-secret.sh.
  adminSecretName: grafana-admin
  # Lets someone open dashboards without logging in (read-only Viewer role).
  # Off by default; values-local.yaml decides for kind.
  anonymousViewer: false
  resources:
    requests:
      cpu: 50m
      memory: 128Mi
    limits:
      memory: 1Gi

# Pod placement for both Prometheus and Grafana.
# Empty by default. D92 (control-plane node) is kind-only, so it is set in
# values-local.yaml and must never leak into EKS values.
placement:
  nodeSelector: {}
  tolerations: []
~~~~

#### `values-local.yaml`

~~~~yaml
# kind cluster values. Install with:
#   helm install observability infra/charts/observability \
#     -n monitoring -f infra/charts/observability/values-local.yaml

prometheus:
  image:
    # quay.io/prometheus/prometheus:v3.13.2 (3.13 LTS), index lists linux/amd64 + linux/arm64.
    # Checked with `docker buildx imagetools inspect` on 21 Oct 2026.
    digest: sha256:508729e0e2d18e11fd742a5a5ca70e557b940a93948c3c95fd0123a6fd538b69
  storage:
    # kind's local-path class. It does not enforce the size; retention.size is the real cap.
    storageClassName: standard

grafana:
  image:
    # docker.io/grafana/grafana:13.2.4, index lists linux/amd64 + linux/arm64.
    # Checked with `docker buildx imagetools inspect` on 21 Oct 2026.
    digest: sha256:dbbc38ea21103cefb50396340cd88afec779c7e070b0a7bf5a75b4ce46651d3f
  # Grafana is only reachable through `kubectl port-forward` on this machine.
  anonymousViewer: true

# D92: run on fyp-control-plane, which hosts no Patroni or etcd pod,
# so pausing a worker never takes monitoring down with it.
placement:
  nodeSelector:
    node-role.kubernetes.io/control-plane: ""
  tolerations:
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
~~~~

#### `templates/_helpers.tpl`

~~~~yaml
{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `monitoring`.
  2. Every image digest must be `sha256:` plus 64 hex characters.
*/}}
{{- define "observability.guards" -}}
{{- if ne .Release.Namespace "monitoring" -}}
{{- fail (printf "observability must be installed into namespace 'monitoring' (got '%s'). Run infra/scripts/create-grafana-secret.sh, then pass -n monitoring." .Release.Namespace) -}}
{{- end -}}
{{- range $name, $img := dict "prometheus" .Values.prometheus.image "grafana" .Values.grafana.image -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString $img.digest)) -}}
{{- fail (printf "%s.image.digest must be sha256: followed by 64 hex characters (got '%s'). Set it in values-local.yaml." $name (toString $img.digest)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "observability.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{/* Common labels. `component` tells Prometheus and Grafana objects apart. */}}
{{- define "observability.labels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end -}}

{{- define "observability.selectorLabels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end -}}
~~~~

#### `templates/grafana-deployment.yaml`

~~~~yaml
{{- include "observability.guards" . -}}
# Grafana holds no state of its own: datasource and dashboards come from
# ConfigMaps, so a Deployment with an emptyDir is enough (Q5).
apiVersion: apps/v1
kind: Deployment
metadata:
  name: grafana
  labels:
    {{- include "observability.labels" (dict "root" . "component" "grafana") | nindent 4 }}
spec:
  replicas: 1
  selector:
    matchLabels:
      {{- include "observability.selectorLabels" (dict "root" . "component" "grafana") | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "observability.labels" (dict "root" . "component" "grafana") | nindent 8 }}
      annotations:
        # Restart Grafana when its provisioning or dashboards change.
        checksum/provisioning: {{ include (print $.Template.BasePath "/grafana-configmap.yaml") . | sha256sum }}
    spec:
      automountServiceAccountToken: false
      # Placement: D92 on kind (values-local.yaml), empty elsewhere.
      {{- with .Values.placement.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.placement.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      securityContext:
        runAsNonRoot: true
        runAsUser: {{ .Values.grafana.uid }}
        runAsGroup: {{ .Values.grafana.uid }}
        fsGroup: {{ .Values.grafana.uid }}
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: grafana
          image: {{ include "observability.image" .Values.grafana.image }}
          imagePullPolicy: IfNotPresent
          env:
            - name: GF_SECURITY_ADMIN_USER
              valueFrom:
                secretKeyRef:
                  name: {{ .Values.grafana.adminSecretName }}
                  key: admin-user
            - name: GF_SECURITY_ADMIN_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: {{ .Values.grafana.adminSecretName }}
                  key: admin-password
            - name: GF_AUTH_ANONYMOUS_ENABLED
              value: {{ .Values.grafana.anonymousViewer | quote }}
            - name: GF_AUTH_ANONYMOUS_ORG_ROLE
              value: Viewer
            # No phone-home traffic from the cluster.
            - name: GF_ANALYTICS_REPORTING_ENABLED
              value: "false"
            - name: GF_ANALYTICS_CHECK_FOR_UPDATES
              value: "false"
            - name: GF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES
              value: "false"
            - name: GF_LOG_MODE
              value: console
          ports:
            - name: http
              containerPort: 3000
          readinessProbe:
            httpGet:
              path: /api/health
              port: http
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /api/health
              port: http
            initialDelaySeconds: 30
            periodSeconds: 15
            timeoutSeconds: 5
            failureThreshold: 6
          resources:
            {{- toYaml .Values.grafana.resources | nindent 12 }}
          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: storage
              mountPath: /var/lib/grafana
            - name: provisioning
              mountPath: /etc/grafana/provisioning/datasources/datasources.yaml
              subPath: datasources.yaml
              readOnly: true
            - name: provisioning
              mountPath: /etc/grafana/provisioning/dashboards/dashboards.yaml
              subPath: dashboards.yaml
              readOnly: true
            - name: dashboards
              mountPath: /etc/grafana/dashboards
              readOnly: true
      volumes:
        # Deliberately not persistent: dashboards live in the chart.
        - name: storage
          emptyDir: {}
        - name: provisioning
          configMap:
            name: grafana-provisioning
        - name: dashboards
          configMap:
            name: grafana-dashboards
~~~~

## 5. `infra/charts/data-layer/` (read only)

Templates: `_helpers.tpl`, `etcd-service.yaml`, `etcd-statefulset.yaml`, `patroni-configmap.yaml`,
`patroni-service.yaml`, `patroni-statefulset.yaml`. There is no PgBouncer or HAProxy template yet,
although `namespace-data.yaml` mentions "later PgBouncer".

- **Patroni container name:** `patroni` (`templates/patroni-statefulset.yaml:49`). Ports are `postgresql` 5432
  and `patroni-api` 8008. `PATRONICTL_CONFIG_FILE=/etc/patroni/patroni.yml`.
- **The config file is `files/patroni.yaml`** (`.yaml`, not `.yml`). It is mounted at `/etc/patroni/patroni.yml`.
- **`pg_hba`** (`files/patroni.yaml:52-57`, commented "Lab settings ... Tighten before EKS."):
  ```
  - local all all trust
  - host all all 127.0.0.1/32 scram-sha-256
  - host replication replicator 0.0.0.0/0 scram-sha-256
  - host all all 0.0.0.0/0 scram-sha-256
  ```
- **`password_encryption`: not set anywhere** in `patroni.yaml` or the chart, so the PostgreSQL 17
  default (`scram-sha-256`) applies.
- Users: superuser `postgres` and replication user `replicator`. Passwords come from Secret `patroni-credentials`
  (keys `superuser-password` and `replication-password`). No application user or database is defined.

#### `values-local.yaml`

~~~~yaml
# kind cluster "fyp" (infra/local/kind-fyp.yaml)
# helm upgrade --install data-layer infra/charts/data-layer -n data --create-namespace -f infra/charts/data-layer/values-local.yaml

etcd:
  image:
    # Fill in from:
    #   docker buildx imagetools inspect gcr.io/etcd-development/etcd:v3.6.14
    # Use the top-level "Digest:" line (the index), and check the manifest
    # list includes linux/amd64 and linux/arm64 (D75).
    digest: "sha256:a491baeaa0cb0c9cd89c0062ac44ece53886e3e5bddad18d2daf36678ce665b6"
  storage:
    storageClassName: standard   # kind's local-path provisioner

patroni:
  image:
    # Patroni image 17-4.1.5-4ee3b14 (D90): PostgreSQL 17.11, Patroni 4.1.5, psycopg 3.3.6
    # Built by CI (D87) for linux/amd64 + linux/arm64. This is the INDEX digest; never paste a platform digest here.
    tag: 17-4.1.5-e9ed956
    digest: "sha256:f72885b5a2c87edd9ba4c2b8d9c14f8b1568dda6551350c5b021168cc63a3455"
~~~~

## 6. `infra/images/patroni/`

#### `infra/images/patroni/Dockerfile`

~~~~dockerfile
# syntax=docker/dockerfile:1
#
# In-house Patroni image (D63, OQ31 Option 1).
# Base: official postgres:17 with its entrypoint replaced, so Patroni (not
# docker-entrypoint.sh) runs initdb and owns the cluster.
#
# Pin the base by digest. Get it with:
#   docker pull postgres:17-trixie
#   docker inspect --format '{{index .RepoDigests 0}}' postgres:17-trixie
ARG PG_BASE=postgres:17-trixie@sha256:d74eeac9a635390a49bc21bd49fccd973de707e2a53a76ac49b552b8712ec46f
FROM ${PG_BASE}

ARG PATRONI_VERSION=4.1.5
ARG PSYCOPG_VERSION=3.3.6

# Patroni's runtime. Debian blocks pip on system Python (PEP 668), so use a venv.
# curl is only for debugging the REST API from inside the pod.
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 python3-venv curl \
 && rm -rf /var/lib/apt/lists/*

RUN python3 -m venv /opt/patroni \
 && /opt/patroni/bin/pip install --no-cache-dir \
      "patroni[etcd3]==${PATRONI_VERSION}" \
      "psycopg[binary]==${PSYCOPG_VERSION}" \
 && /opt/patroni/bin/pip freeze > /opt/patroni/requirements.lock

# The official image already appends /usr/lib/postgresql/17/bin to PATH.
ENV PATH=/opt/patroni/bin:$PATH

# PGDATA is a SUBFOLDER of the volume mount (/home/postgres/pgdata).
# A fresh EBS ext4 volume contains lost+found and initdb refuses a non-empty
# directory. kind's local-path storage has no lost+found, so getting this
# wrong only fails on EKS.
ENV PGDATA=/home/postgres/pgdata/data \
    PATRONI_CONFIG=/etc/patroni/patroni.yml

RUN mkdir -p /home/postgres/pgdata /etc/patroni \
 && chown -R postgres:postgres /home/postgres \
 && chmod 700 /home/postgres/pgdata

COPY --chmod=0755 entrypoint.sh /usr/local/bin/patroni-entrypoint.sh

USER postgres
WORKDIR /home/postgres

# 5432 PostgreSQL, 8008 Patroni REST API
EXPOSE 5432 8008

ENTRYPOINT ["/usr/local/bin/patroni-entrypoint.sh"]
~~~~

#### `infra/images/patroni/entrypoint.sh`

~~~~sh
#!/bin/sh
# Patroni entrypoint.
#  - No arguments: start Patroni with the mounted config.
#  - With arguments: run them instead (for checks such as `postgres --version`).
#
# `exec` matters: Patroni must be PID 1 so it receives SIGTERM from the kubelet
# and stops PostgreSQL cleanly. A shell left at PID 1 swallows the signal, the
# pod is killed after the grace period, and failover timings are distorted.
set -eu

if [ "$#" -gt 0 ]; then
  exec "$@"
fi

if [ ! -f "$PATRONI_CONFIG" ]; then
  echo "patroni-entrypoint: config not found at $PATRONI_CONFIG" >&2
  exit 1
fi

exec patroni "$PATRONI_CONFIG"
~~~~

## 7. `.gitattributes`, notes and checkpoints

#### `.gitattributes`

~~~~
# Shell scripts must keep LF endings or the container fails with
# "/bin/sh^M: bad interpreter" if anyone checks out on Windows.
*.sh text eol=lf
~~~~

`.gitignore` contains `docs/evidence`.

**There are no implementation-notes or checkpoint files.** This file is the first one under `docs/checkpoints/`.
The only Markdown file is `infra/iam/README.md` (one line). No decision register (D-numbers) is in the repo;
D/Q/R/OQ references appear only in comments.

The closest existing format is the evidence snapshots from `gate-snapshot.sh`: plain text, an
`# <label>   <ISO-8601 time>` header, then `## <section>` blocks of raw command output. Here are the
first two entries (start of the two most recent snapshots):

~~~~
# observability-start   2026-10-21T16:39:20+08:00

## Nodes and zones
NAME                STATUS   ROLES           AGE   VERSION   ZONE
fyp-control-plane   Ready    control-plane   66m   v1.36.4   
fyp-worker          Ready    <none>          66m   v1.36.4   ap-southeast-1a
fyp-worker2         Ready    <none>          66m   v1.36.4   ap-southeast-1b
fyp-worker3         Ready    <none>          66m   v1.36.4   ap-southeast-1c

~~~~

~~~~
# snapshot   2026-10-20T22:08:17+08:00

## Nodes and zones
NAME                STATUS   ROLES           AGE     VERSION   ZONE
fyp-control-plane   Ready    control-plane   3m5s    v1.36.4   
fyp-worker          Ready    <none>          2m55s   v1.36.4   ap-southeast-1a
fyp-worker2         Ready    <none>          2m55s   v1.36.4   ap-southeast-1b
fyp-worker3         Ready    <none>          2m55s   v1.36.4   ap-southeast-1c

~~~~

## 8. Cluster state (read-only)

**There is no cluster to query.** `kind get clusters` prints "No kind clusters found". `kind get kubeconfig --name fyp`
fails ("could not locate any control plane nodes"), and `docker ps -a` lists no containers. The Docker daemon
is running (server 29.1.3). `kubectl config get-contexts` is empty. None of the requested queries could run
(namespaces, `data` pods and services, Secret names, `helm list -A`, node zones and taints). No cluster was created,
because that would be a write.

Expected state when it is up, from `infra/local/kind-fyp.yaml`, chart values and the 2026-10-21 evidence:

| Node | Zone label | Taint |
|---|---|---|
| fyp-control-plane | (none) | `node-role.kubernetes.io/control-plane:NoSchedule` (kind default; observability tolerates it, D92) |
| fyp-worker | ap-southeast-1a | none |
| fyp-worker2 | ap-southeast-1b | none |
| fyp-worker3 | ap-southeast-1c | none |

Namespaces `data` and `monitoring`. Releases `data-layer` (in `data`) and `observability` (in `monitoring`).
Secrets `data/patroni-credentials` and `monitoring/grafana-admin`. StatefulSets `etcd`, `patroni` and `prometheus`.
Deployment `grafana`. The cluster is kind `v1.36.4`, and `bootstrap-local.sh` recreates it. Rerun this section after
bootstrap.

## 9. Tool versions

| Tool | Version |
|---|---|
| helm | v4.2.2+gb05881c |
| kind | v0.33.0 |
| kubectl (client) | v1.36.2 |
| docker (server) | 29.1.3 |
| docker buildx | **not installed** (`docker: unknown command: docker buildx`) |
| aws | aws-cli/2.35.15 |
| jq | jq-1.7 |
| kubeconform | **not installed** |
| shellcheck | **not installed** |
| gh | **not installed** |
| yq | **not installed** |
| haproxy | not installed |
| pgbouncer | not installed |

## 10. GitHub repo metadata

`gh` is not installed, so this used unauthenticated read-only `GET https://api.github.com/...` instead.

| Query | Result |
|---|---|
| `repos/Ywintersss/fyp-predictive-failover-wallet-app` | **404 Not Found**: private, or doesn't exist |
| `repos/Ywintersss/fyp-predictive-failover` (the actual `origin`) | **404 Not Found**: private, so it needs auth |
| `users/Ywintersss` | **owner id = `115452231`** |

`created_at` and the repo id are **not captured**. They need an authenticated call, for example
`gh api repos/Ywintersss/<repo> --jq '{created_at,id,owner:.owner.id}'` after installing `gh` and running `gh auth login`.

Note: according to the brief, `fyp-predictive-failover-wallet-app` is the separate private application repo, not this
repo's origin (`github.com/Ywintersss/fyp-predictive-failover`). The 404 fits a private repo. Phase A item 6 adds it to
the trust `sub` list.

## 11. Brief vs repo or cluster mismatches

Checked against the brief text pasted on 29 Oct 2026 (not yet a file in the repo). Ordered by how much each one blocks.

### Conflicts the brief needs to resolve

1. **§5 Phase C item 1 and §6 item 7: `gate-snapshot.sh` uses the current context, not a private kubeconfig.**
   It calls plain `kubectl` with no `KUBECONFIG` or `--context`. It reaches kind only when `bootstrap-local.sh`
   runs it, because that script exports a private `KUBECONFIG`. Run on its own, it targets whatever
   context is current. "Reach the cluster the way `gate-snapshot.sh` does" and "must not assume the user's
   current context" contradict each other. The private-kubeconfig pattern (`kind get kubeconfig --name fyp` into a
   `mktemp` file plus a `trap`) exists only in `bootstrap-local.sh`.
2. **§5 Phase A item 7 (pin-image.sh): the observability digest comment is two lines, not one.** The repo has:
   ```
   # quay.io/prometheus/prometheus:v3.13.2 (3.13 LTS), index lists linux/amd64 + linux/arm64.
   # Checked with `docker buildx imagetools inspect` on 21 Oct 2026.
   digest: sha256:...
   ```
   "Edit only the `digest:` line and the comment line directly above it" would leave the first line stale.
   One of these needs to be chosen: edit the two lines above, or switch db-routing to a single combined line.
3. **§5 Phase A item 6 (check-drift.sh): the repo has no record of the current role name or inline policy name.**
   The workflow reads the role only as `vars.AWS_CI_ROLE_ARN`. The README is one line. The name
   `ecr-public-push-fyp-patroni` appears only in the brief, and the role name appears nowhere. The defaults
   need to come from the user (or from `aws iam list-roles`, which is read-only but needs the user's agreement).

### Facts the brief states that differ slightly from the repo

4. **§0: the brief path.** The brief says it lives at `docs/briefs/CC_Brief_P4_S1_Routing.md`. `docs/briefs/` doesn't exist.
5. **§5 Phase A item 3: the uid decision number.** The brief says "as D99 did for Prometheus and Grafana". The repo comment
   (`observability/values.yaml:16`) cites "the same approach as uid 999 in D83". D99 doesn't appear in the repo.
6. **§4 item 5: "a checksum annotation per ConfigMap".** Observability has one annotation per pod template, not per
   ConfigMap. Prometheus hashes `files/prometheus.yml`. Grafana hashes the whole `grafana-configmap.yaml` template
   (its two ConfigMaps, `grafana-provisioning` and `grafana-dashboards`, under one annotation).
7. **§4 item 5: "Secret scripts as in create-secrets.sh ... print the current context".** True for `create-secrets.sh`.
   `create-grafana-secret.sh` doesn't follow the pattern: it has no tool checks and doesn't print the context.
8. **§4a item 1 and §5 Phase A item 5: `bootstrap-local.sh` is mode `100644`** (and `-rw-r--r--` on disk). Until the
   chmod commit, it has to be started as `bash infra/scripts/bootstrap-local.sh`. The filter script has been `100644`
   since it was created (`de81dda`), so every push-triggered `decide` run so far would have failed with "Permission
   denied". The only working builds would have been manual dispatches, which bypass the filter.

### Gaps in the brief, found by checking the repo

9. **§5 Phase A item 5 (`.gitattributes`): `*.yml` and `*.json` are not covered.** `*.yaml` misses
   `.github/workflows/*.yml` and `observability/files/prometheus.yml`, and the Patroni config's in-pod name is
   `patroni.yml`. The dashboard `.json` and `infra/iam/*.json` aren't covered either. Every tracked file is LF
   today (`git ls-files --eol`), so adding rules renormalises nothing. In particular, nothing under
   `infra/images/patroni/` or `infra/charts/data-layer/` would change, so it can't trigger a Patroni build or a data-layer
   diff.
10. **§5 Phase C item 2.7 (idempotency): `gate-snapshot.sh` must run from the repo root.** It checks for
    `docs/evidence/` relative to the current directory. `bootstrap-local.sh` calls it without `cd "$REPO_ROOT"`, so
    "usage from anywhere inside the repo" fails at step 7 from a subdirectory. `docs/evidence/` is also git-ignored,
    so it's missing on a fresh clone. This isn't in scope for the brief, but it affects the bootstrap re-run.
11. **§3.5: name collisions.** The repo has none: no `db-routing`, `haproxy`, `pgbouncer` or `wallet` objects, only
    comments that mention "later PgBouncer". The existing names in `data` are Services `etcd` and `patroni`, StatefulSets
    `etcd` and `patroni`, ConfigMap `patroni-config`, and Secret `patroni-credentials`. **The cluster can't be checked
    until it's bootstrapped** (§4a).
12. **§2 rule 1: the two data-layer inconsistencies are confirmed as the brief describes them.** The line
    `helm upgrade --install ... --create-namespace` is at `values-local.yaml:2`. `tag: 17-4.1.5-e9ed956` sits under a
    comment naming `17-4.1.5-4ee3b14`.

### Brief claims confirmed

- Repo `Ywintersss/fyp-predictive-failover`. The trust `sub` uses the repo-name form.
- The permission policy has six push actions and no delete action.
- `image-change-filter.sh` takes the context directory as `$3`.
- The filter's "Try it locally" comment names `infra/scripts/`.
- `Zone.Identifier` was committed in `bed36d1`.
- The Patroni Dockerfile uses the `ARG PG_BASE=...@sha256:` style with a refresh comment, on `postgres:17-trixie`.
- Helm is v4.2.2.
- `docker buildx`, `shellcheck` and `kubeconform` are missing. `jq` (needed by check-drift.sh) and `aws` are present.
- The Patroni container is named `patroni`, and the image has `psql` (base `postgres:17`).
- Headless Service `patroni` has `publishNotReadyAddresses: true` and is the StatefulSet's `serviceName`, so
  `patroni-N.patroni.data.svc.cluster.local` resolves.
- `pg_hba` allows `host all all 0.0.0.0/0 scram-sha-256`, so connections from HAProxy and PgBouncer pod IPs are accepted.
  `password_encryption` defaults to `scram-sha-256`.
- The observability placement pattern (control-plane `nodeSelector` and `NoSchedule` toleration) is in `values-local.yaml` only.
- The kind cluster isn't running.
- No implementation-notes file exists, so the brief's `docs/implementation-notes.md` would be new.
