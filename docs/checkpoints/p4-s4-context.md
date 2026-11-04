# P4-S4 context pass: thin `wallet` chart

Read-only context pass (D143), run on 4 Nov 2026 from 13:58 to 14:20 +08.
This file is the only thing written. It is not committed.

Cluster context used: **`kind-fyp`**, through `KUBECONFIG=/tmp/fyp-ctx.kubeconfig`,
created with `kind get kubeconfig --name fyp` (D144 item 7). `KUBECONFIG` was not set beforehand.
AWS identity: `arn:aws:iam::149536466796:user/fyp-user`.

**Note on the working tree.** `git status` is **not clean**. `infra/iam/github-oidc-trust.json` has an
uncommitted change (mtime 4 Nov 2026 13:59 +08). This pass did not make that change and did not touch it. See §2.5 and conflict 1.

---

## 1. Repository and tools

### 1.1 Branch, HEAD, status, log

```
$ git branch --show-current; git rev-parse HEAD
main
173860269e0bf09ebb885ae2507308d372b81b71

$ git status --short
 M infra/iam/github-oidc-trust.json

$ git log --oneline -10
1738602 docs: P4-S1 Phase C2 (retries 0, read-backend shutdown-sessions) checkpoint section and notes
21cbf91 routing-check.sh: watch prints each attempt's duration
689347c routing-check.sh: no head under pipefail; HAProxy pod must be Running
1ad3797 db-routing: retries 0 (D22, no hidden retries); shutdown-sessions on the read backend
648c3c0 docs: P4-S1 Phase C checkpoint and implementation notes
3065d21 routing-check.sh: write/read/watch/pgbouncer checks, stats and steady-state verdict
9e92856 docs: P4-S1 Phase B checkpoint and implementation notes
f85351e db-routing: keep the final newline in ConfigMap files; checksum the rendered ConfigMap
2754dd1 db-routing chart: HAProxy + PgBouncer (D105, D107); bootstrap steps 7-9
d3c94bb db-routing: pin fyp/pgbouncer 1.26.1-d421fb6 and haproxy 3.4.7 (pin-image.sh)

$ git fetch --dry-run            # no output: nothing new on origin
$ git rev-list --left-right --count main...origin/main
0	0                            # neither ahead nor behind
```

No commits since 4 Nov 2026 00:00 (`git log --since=2026-11-04` is empty).

### 1.2 `p4-*` tags

| Tag | Local | On origin | Points to |
|---|---|---|---|
| `p4-s1-a-image` | yes | yes | `d421fb6` |
| `p4-s1-b-chart` | yes | yes | `9e92856` |
| `p4-s1-routing` | yes | yes | `1738602` (HEAD) |

### 1.3 Application repository tags (SSH)

```
$ git ls-remote --tags git@github.com:Ywintersss/fyp-predictive-failover-wallet-app.git | grep -E 'contract-v0.3.0|p4-s3-'
602fe54e…  refs/tags/contract-v0.3.0        ^{} ddea2526…
66b4e1f5…  refs/tags/p4-s3-b-db             ^{} 6f6bb803…
e01438a2…  refs/tags/p4-s3-backend          ^{} f27ae5f3…
8a271bb8…  refs/tags/p4-s3-c-services       ^{} 532cff80…
```

All four are annotated tags. **`p4-s3-backend` exists** and peels to `f27ae5f3`.
The wallet image's revision label is `b38d8b30…` (§4.1), which is none of these four peeled commits.
There is no local clone of the application repository, so I could not check how `b38d8b3` relates to `p4-s3-backend`.

### 1.4 Tools

| Tool | Version |
|---|---|
| helm | v4.2.2+gb05881c (**Helm 4**; see §9.2 for what that changes) |
| kubectl | client v1.36.2, server v1.36.4 |
| kind | v0.33.0 |
| kubeconform | v0.7.0 |
| shellcheck | 0.9.0 |
| docker | 29.1.3 (Docker Desktop engine) |
| docker buildx | v0.30.1-desktop.1 |
| aws | aws-cli/2.35.15 |
| jq | 1.7 |
| yq | **MISSING** |
| uv | 0.11.26 |
| python3.13 | **MISSING** (no `python3.13` on PATH) |
| gh | **MISSING** (`gh: command not found`, so no `gh auth status`) |

---

## 2. IAM records and the drift check (Q1)

### 2.1 Files in `infra/iam/`

| File | Mode | Summary |
|---|---|---|
| `README.md` | 100644 | Explains the records. It still says the permission policy is an **inline** policy and that both `sub` values use the repository-name form. Both statements are stale (§2.4). |
| `check-drift.sh` | 100755 | Read-only comparison of the live trust policy and the **inline** policy with the two JSON records. |
| `ecr-public-push-policy.json` | 100644 | Permission policy: ECR Public login, plus push and describe on `fyp/patroni`, `fyp/pgbouncer`, `fyp/wallet-services` and `fyp/loadgen`. |
| `github-oidc-trust.json` | 100644 | Trust policy. HEAD has the repository-name `sub` for both repositories. The **uncommitted** working-tree version has the `@id` form for the application repository. |

### 2.2 `check-drift.sh`, step by step

1. Arguments: `ROLE=${1:-fyp-github-ci-ecr-public}` and `POLICY=${2:-ecr-public-push-fyp}` (lines 20 and 21).
2. Exits 2 if `aws` or `jq` is missing.
3. `aws sts get-caller-identity --query Arn` (printed).
4. `aws iam get-role --role-name $ROLE --query Role.AssumeRolePolicyDocument --output json` goes to `trust.live`. On failure it prints "Could not read role" and **exits 2**.
5. `aws iam get-role-policy --role-name $ROLE --policy-name $POLICY --query PolicyDocument` goes to `policy.live`. On failure it prints "Could not read inline policy …" and **exits 2**.
6. Only after both reads succeed, `compare()` runs `jq -S .` on each side (keys sorted recursively; **array order is kept**; whitespace is normalised by jq), then `diff -u` with the record first.
7. Exit codes: 0 means no drift, 1 means drift, 2 means the role or policy could not be read. Because `set -euo pipefail` is on, the `sts` call failing would also end the script, with the CLI's own exit code.

**A7, from the code.** The live role has no inline policies (§2.4), so step 5 gets `NoSuchEntity` and exits 2.
The trust policy is fetched in step 4 but **never compared**, because the comparison only starts after step 5.
I did not run the script: `get-role-policy` is not on this pass's list of allowed calls.

### 2.3 `infra/iam/README.md` (in full)

````markdown
# AWS IAM records for GitHub Actions (OIDC)

The IAM console is the source of truth. The live role and policies exist only
in AWS. The JSON files here are records of what was pasted into the console,
so that the repository shows what CI is allowed to do (D124). Changing a file
here changes nothing in AWS. Make the change in the console, then run the
drift check.

## What is in AWS

| Object | Name |
|---|---|
| OIDC identity provider | `token.actions.githubusercontent.com`, audience `sts.amazonaws.com` |
| IAM role | `fyp-github-ci-ecr-public`, created in the IAM console on 14 Oct 2026 (D89) |
| Role ARN form | `arn:aws:iam::<account>:role/fyp-github-ci-ecr-public` (stored as the repository variable `AWS_CI_ROLE_ARN`) |
| Inline policy on the role | `ecr-public-push-fyp`. Before the P4-S1 console change it was `ecr-public-push-fyp-patroni` |

## Files

| File | What it records |
|---|---|
| `github-oidc-trust.json` | The role's trust policy: who may assume the role. Only the `main` branch of this repository and of `Ywintersss/fyp-predictive-failover-wallet-app`, through GitHub's OIDC provider. With `StringEquals`, the list of two `sub` values means "either". |
| `ecr-public-push-policy.json` | The role's inline permission policy: log in to ECR Public, and push to and describe `fyp/patroni`, `fyp/pgbouncer`, `fyp/wallet-services` and `fyp/loadgen` only. It has no delete action. |
| `check-drift.sh` | Read-only check that the live role matches these two files. |

The `sub` values use the repository-name form
(`repo:<owner>/<repo>:ref:refs/heads/main`).
If the application repository's first CI run fails with "Not authorized to perform sts:AssumeRoleWithWebIdentity", the likely cause is the `sub` claim form (for example a repository that sends a customised or ID-based claim). Fix it by reading the claim GitHub actually sent from the failed run, and put that exact value in the trust policy.

## Drift check

```bash
infra/iam/check-drift.sh                                    # role fyp-github-ci-ecr-public, policy ecr-public-push-fyp
infra/iam/check-drift.sh fyp-github-ci-ecr-public ecr-public-push-fyp-patroni   # the state before the rename
```

It uses your normal AWS CLI credentials (`AWS_PROFILE` picks a profile) and
calls only `sts get-caller-identity`, `iam get-role` and `iam get-role-policy`.
Both sides are normalised with `jq -S` and compared with `diff -u`, record first.
Exit status 0 means no drift, 1 means drift, and 2 means the live role or policy could not be read.
````

### 2.4 Live state

```
$ aws iam get-role --role-name fyp-github-ci-ecr-public
RoleName fyp-github-ci-ecr-public, CreateDate 2026-10-14T11:54:19Z, MaxSessionDuration 3600
AssumeRolePolicyDocument (exactly as returned):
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
          "token.actions.githubusercontent.com:sub": [
            "repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main",
            "repo:Ywintersss@115452231/fyp-predictive-failover-wallet-app@1388740858:ref:refs/heads/main"
          ],
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        }
      }
    }
  ]
}

$ aws iam list-role-policies --role-name fyp-github-ci-ecr-public
{ "PolicyNames": [] }

$ aws iam list-attached-role-policies --role-name fyp-github-ci-ecr-public
{ "AttachedPolicies": [ { "PolicyName": "ecr-public-push-fyp",
    "PolicyArn": "arn:aws:iam::149536466796:policy/ecr-public-push-fyp" } ] }

$ aws iam get-policy --policy-arn arn:aws:iam::149536466796:policy/ecr-public-push-fyp
DefaultVersionId v1, AttachmentCount 1, Path /, Create/Update 2026-10-30T06:34:21Z

$ aws iam list-policy-versions ...
v1 (default), created 2026-10-30T06:34:21Z       # exactly one version

$ aws iam get-policy-version --version-id v1 --query PolicyVersion.Document
(identical to infra/iam/ecr-public-push-policy.json, see 2.5)
```

**A6 is confirmed:** there is no inline policy, exactly one attached customer managed policy (`ecr-public-push-fyp`, one version, v1), and the trust policy has the repository-name form for this repository and the `@id` form for the application repository.

### 2.5 Normalised diffs (`jq -S`, record first)

```
trust: working-tree record vs live        -> no difference
trust: HEAD record (git show HEAD:...) vs live
-            "repo:Ywintersss/fyp-predictive-failover-wallet-app:ref:refs/heads/main"
+            "repo:Ywintersss@115452231/fyp-predictive-failover-wallet-app@1388740858:ref:refs/heads/main"
policy: ecr-public-push-policy.json vs managed policy v1 document -> no difference
```

The managed policy document matches its record byte-for-byte after `jq -S`.
The trust policy matches only the **uncommitted** record. The committed record (HEAD) shows drift.

### 2.6 Exact `sub` strings

| Repository | `sub` (live) | Form |
|---|---|---|
| this repository | `repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main` | repository name |
| application repository | `repo:Ywintersss@115452231/fyp-predictive-failover-wallet-app@1388740858:ref:refs/heads/main` | owner and repository with `@<numeric id>` suffixes |

The condition operator is **`StringEquals`** (no `StringLike`, no wildcards). `aud` is `sts.amazonaws.com`.

---

## 3. This repository's CI identity (Q2)

### 3.1 Workflows

| Workflow | Triggers | Job permissions | Role | `configure-aws-credentials` pin |
|---|---|---|---|---|
| `patroni-image.yml` | `push` to `main` with `paths: infra/images/patroni/**`; `workflow_dispatch` | `decide`: `contents: read`. `build`: `contents: read`, `id-token: write` | `${{ vars.AWS_CI_ROLE_ARN }}`, region `us-east-1` | `e1253824e5c10ff9df46874f81ed3ec929e19cfd # v6.3.0` |
| `pgbouncer-image.yml` | `push` to `main` with `paths: infra/images/pgbouncer/**`; `workflow_dispatch` | the same | the same | the same |

Both workflows assume the role. Both use a path filter, so ordinary commits never run them.

### 3.2 Recent runs

`gh` is not installed, so `gh run list` and the OIDC customization GET could not be run.
An unauthenticated `GET https://api.github.com/repos/Ywintersss/fyp-predictive-failover/actions/oidc/customization/sub` returned **HTTP 404**, and the runs endpoints returned no JSON. The repository is private, so these endpoints need auth.

Indirect evidence:
- The pinned PgBouncer image (`sha256:de1e3306…`) has the label `org.opencontainers.image.revision=d421fb62…` and `created 2026-10-30T06:38:28Z`. The workflow sets that label from `$GITHUB_SHA` (`pgbouncer-image.yml:148`). So a `pgbouncer-image` CI run assumed the role successfully on **30 Oct 2026**, when the trust policy had only the repository-name `sub` for this repository.
- No commit since 30 Oct touches `infra/images/**` or `.github/workflows/**` (the last is `964dbe7`, 29 Oct). Neither workflow can have run on push on or after 4 Nov. A manual `workflow_dispatch` run cannot be ruled out without `gh`.

### 3.3 Is this repository's token in the `@id` form?

From the evidence: **as of 30 Oct 2026 it was not.** The token carried `repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main`, because `StringEquals` would otherwise have refused the role.
Nothing shows whether that is still true today. The application repository sends the `@id` form, which suggests GitHub may issue that form for some repositories or after some date.

To find out without a run: install `gh`, run `gh auth login`, then `gh api repos/Ywintersss/fyp-predictive-failover/actions/oidc/customization/sub`. That shows any repository-level customisation (`use_default`, `include_claim_keys`). It does not show the default format GitHub applies.
The certain test is the next real run of either image workflow. The user would trigger it, and on failure read the `sub` from the error, as `infra/iam/README.md` says.

---

## 4. `pin-image.sh` and the wallet image (Q3)

### 4.1 The image

```
$ docker buildx imagetools inspect public.ecr.aws/i6w7o2q3/fyp/wallet-services:0.1.0-b38d8b3
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93
```

| # | Platform | Digest | Annotation `vnd.docker.reference.type` |
|---|---|---|---|
| 1 | linux/amd64 | `sha256:db1110f77ae25f4995b86b67d0a687b4d2f27a3df3ca0ca2f3252476105930ad` | (none) |
| 2 | linux/arm64 | `sha256:0202d48fee216277670d441ad27e3d9b759d8dbe5737efbbc0ba922e1fbde599` | (none) |
| 3 | unknown/unknown | `sha256:577579768f8121d7d854cd8eeeaf99e04c0bc180133874f8bef6e6cf4f77a80d` | `attestation-manifest` (refers to `db1110f7…`) |
| 4 | unknown/unknown | `sha256:b158ad58275b867014cc503626aa1c18d15635ed162796cf48906b5f73ab91a6` | `attestation-manifest` (refers to `0202d48f…`) |

`docker buildx imagetools inspect --raw … | sha256sum` gives `82f320065dc6…8d93`. **The index digest in A1 is confirmed.**

Image config (`--format '{{json .Image}}'`), the same on both platforms:

```
User        10001:10001
Entrypoint  ["wallet-services"]
Cmd         null
WorkingDir  (unset)
ExposedPorts 8000/tcp
Env         PATH=/opt/venv/bin:..., PYTHONUNBUFFERED=1, PYTHONDONTWRITEBYTECODE=1, WALLET_PORT=8000, PYTHON_VERSION=3.13.18
Label       org.opencontainers.image.revision=b38d8b303d3b7c398383a165ec33aa12b080c889
Base        python:3.13 slim on Debian trixie (from the history: debian.sh trixie, PYTHON_VERSION 3.13.18, wget purged after the build)
```

A1's uid, `ENTRYPOINT` and missing `CMD` are confirmed. The listening port is 8000, from `WALLET_PORT` and `EXPOSE`.
The four subcommands (`account`, `transaction`, `db-init`, `self-check`) are **not verified**: there is no local application clone, and running the image is outside this pass.

### 4.2 `pin-image.sh`

- **Arguments (lines 38–43).** An optional `--dry-run` first, then exactly two arguments, `<repository> <tag>`, otherwise `usage` and **exit 2**. The tag must match `^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$`.
- **Table (lines 26–27).** `alias|full repository|chart|key`:
  ```
  haproxy|public.ecr.aws/docker/library/haproxy|db-routing|haproxy
  fyp/pgbouncer|public.ecr.aws/i6w7o2q3/fyp/pgbouncer|db-routing|pgbouncer
  ```
  **`fyp/wallet-services` is not in the table.** `fyp/patroni` is left out on purpose (lines 15–17).
- **Lookup (lines 49–58).** It matches the alias or the full name. With no match it prints "Refusing: … is not in this script's table." and calls `usage`, which **exits 2**.
- **Resolving the digest (lines 70–76).** `imagetools inspect <repo>:<tag> --format '{{json .Manifest}}' | jq -r '.digest'`, then `inspect --raw <repo>@<digest>`. It checks that the raw bytes hash to that digest.
- **Platform check (lines 79–90).** The mediaType must be an OCI index or a Docker manifest list. Then, for `amd64` and for `arm64`, `jq -e 'any(.manifests[]; .platform.os == "linux" and .platform.architecture == $a)'`. This is an "at least one" check. Extra entries, including `unknown/unknown` attestations, are **ignored, not refused**.
- **A missing values file (lines 94–98).** It prints "… does not exist yet; nothing to edit." It exits 0 with `--dry-run` and **exit 1** without.
- **Edit (lines 103–135).** An awk script finds `^<key>:` at column 0, then an `image:` line inside it, then the first `digest:` inside that. It drops the two pin comment lines directly above, writes fresh ones and the `digest:` line, and keeps every other line. If it finds no such `digest:` line, it **exits 1** with "Could not find <key>.image.digest". **The script never inserts a missing `digest:` line**: one must already be in the file.
- **Output (lines 139–147).** It prints a `diff -u`. With `--dry-run` it writes nothing; otherwise it writes the file and asks the user to commit.
- **A dry-run mode exists**: `--dry-run`, which must be the first argument.

### 4.3 Prediction for `pin-image.sh fyp/wallet-services 0.1.0-b38d8b3` today

1. Line 39: `$1` is not `--dry-run`. Line 40: there are 2 arguments, so it continues. Line 43: the tag is valid.
2. Lines 45–47: docker, buildx and jq are present.
3. Lines 50–54: neither table row matches `fyp/wallet-services`, so `repo=""`.
4. Lines 55–57: `Refusing: fyp/wallet-services is not in this script's table.`, then `usage` prints the two known repositories, then **exit 2**.

It never reaches the registry, the platform check or the values file.

If step 4 adds a row such as
`fyp/wallet-services|public.ecr.aws/i6w7o2q3/fyp/wallet-services|wallet|<key>`, then:
- The index **would be accepted.** The `any(...)` check at line 85 finds manifests 1 and 2 and ignores the two `unknown/unknown` entries. The raw hash at line 74 matches (§4.1).
- It would target `infra/charts/wallet/values-local.yaml` (line 64).
- While `infra/charts/wallet/` does not exist, it stops at lines 94–97 with exit 1 (exit 0 with `--dry-run`).
- Once the file exists, it needs `<key>:` at column 0 with a nested `image:` and a `digest:` line, for example `digest: ""`. Otherwise it ends at line 135 with exit 1.

---

## 5. Chart conventions (`db-routing`, `observability`)

### 5.1 File trees

```
infra/charts/db-routing/
  Chart.yaml  values.yaml  values-local.yaml
  files/haproxy.cfg  files/pgbouncer.ini
  templates/_helpers.tpl
  templates/haproxy-{configmap,deployment,service}.yaml
  templates/pgbouncer-{configmap,deployment,service}.yaml

infra/charts/observability/
  Chart.yaml  values.yaml  values-local.yaml
  files/prometheus.yml  files/dashboards/failover-overview.json
  templates/_helpers.tpl
  templates/grafana-{configmap,deployment,service}.yaml
  templates/prometheus-{configmap,service,statefulset}.yaml
```

`infra/charts/wallet/` does not exist (`ls: cannot access`).

### 5.2 `Chart.yaml`

| Chart | apiVersion | version | appVersion |
|---|---|---|---|
| db-routing | v2, `type: application` | 0.1.0 | `"haproxy-3.4.7_pgbouncer-1.26.1"`, commented "Informational only: the digests … decide what actually runs" |
| observability | v2, `type: application` | 0.1.0 | `"prom-3.13.2_graf-13.2.4"`, the same comment |

Neither has `icon` (`helm lint` reports INFO only).

### 5.3 What goes where

- **`values.yaml`**: defaults shared by every environment. Per component: `image.repository`, `image.digest: ""` (empty on purpose, "so a missing digest fails at `helm template`, not at image pull"), `uid`/`gid` set explicitly, `resources`, Secret names (`authSecretName`, `adminSecretName`). At the top level: `placement: {nodeSelector: {}, tolerations: []}`. The header comment lists the guards.
- **`values-local.yaml`**: only what is specific to kind. Digests, each under the two-line pin comment (`# <repo>:<tag>, index lists linux/amd64 + linux/arm64.` / ``# Checked with `docker buildx imagetools inspect` on <date>.``), plus the control-plane `placement`, plus kind-only switches (`storageClassName: standard`, `anonymousViewer: true`). It starts with an install-command comment. db-routing adds: "Digests are written only by infra/scripts/pin-image.sh (D131), never by hand."
- **`files/`**: configuration fixed by the decision register (`haproxy.cfg`, `pgbouncer.ini`, `prometheus.yml`, the dashboard JSON). It is loaded with `.Files.Get` into ConfigMaps, so it cannot vary per environment.

### 5.4 Helpers (verbatim from `db-routing/templates/_helpers.tpl`)

```gotemplate
{{- define "db-routing.guards" -}}
{{- if ne .Release.Namespace "data" -}}
{{- fail (printf "db-routing must be installed into namespace 'data' (got '%s'). Run infra/scripts/create-wallet-secrets.sh, then pass -n data." .Release.Namespace) -}}
{{- end -}}
{{- range $name, $img := dict "haproxy" .Values.haproxy.image "pgbouncer" .Values.pgbouncer.image -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString $img.digest)) -}}
{{- fail (printf "%s.image.digest must be sha256: followed by 64 hex characters (got '%s'). Pin it with infra/scripts/pin-image.sh." $name (toString $img.digest)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "db-routing.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{- define "db-routing.labels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: routing
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end -}}

{{- define "db-routing.selectorLabels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end -}}
```

`observability` is identical except for the namespace `monitoring`, the error text ("Set it in values-local.yaml."), and **no `app.kubernetes.io/component` label**.
Every template file starts with `{{- include "<chart>.guards" . -}}`. Labels and selector labels are called as `include "…labels" (dict "root" . "component" "<name>")`.

### 5.5 Pod and container patterns

| Item | db-routing (HAProxy, PgBouncer) | observability (Grafana, Prometheus) |
|---|---|---|
| Image | `{{ include "<chart>.image" .Values.X.image }}`, which gives `repo@sha256:…` (no tag), with `imagePullPolicy: IfNotPresent` | the same |
| Placement | `{{- with .Values.placement.nodeSelector }}` / `{{- with .Values.placement.tolerations }}`, empty unless set in `values-local.yaml` | the same |
| Checksum annotation | `checksum/<x>-config: {{ include (print $.Template.BasePath "/<x>-configmap.yaml") . \| sha256sum }}`, a hash of the **rendered ConfigMap** | Grafana hashes its rendered ConfigMap. Prometheus hashes **`.Files.Get "files/prometheus.yml"`** (the raw file) |
| Pod `securityContext` | `runAsNonRoot: true`, `runAsUser`/`runAsGroup` from values, `seccompProfile: RuntimeDefault`; PgBouncer adds `fsGroup` for the 0440 Secret mount | adds `fsGroup` |
| Container `securityContext` | `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]` | the same; Prometheus adds `readOnlyRootFilesystem: true` |
| Resources | `toYaml .Values.X.resources`: CPU and memory requests, **memory limit only** (no CPU limit) | the same |
| Probes | HAProxy: `httpGet /healthz` on the named port `stats`. PgBouncer: `tcpSocket`. Readiness `periodSeconds: 5`. Liveness lenient: `initialDelaySeconds: 10, periodSeconds: 10, timeoutSeconds: 5, failureThreshold: 6` | Grafana: `/api/health`, liveness `initialDelaySeconds: 30, periodSeconds: 15, failureThreshold: 6` |
| Service | ClusterIP, selector from `selectorLabels`, **named ports**, `targetPort: <port name>` | the same |
| Secrets into pods | PgBouncer: a **volume** (directory mount, never `subPath`, `defaultMode: 0440`) | Grafana: **`env` + `secretKeyRef`** (`admin-user`, `admin-password`). Patroni (data-layer) also uses `secretKeyRef` |
| `automountServiceAccountToken` | `false` on every pod | `false` |
| `enableServiceLinks` | **not set anywhere** in any chart (grep finds nothing) | not set |
| Replicas | `replicas: 1` | — |

### 5.6 Helm hooks

`grep -rn 'helm.sh/hook' infra/` finds nothing, and `helm get hooks db-routing -n data` is empty.
**No chart in this repository uses hooks.** The `db-init` hook Job would be the first.

### 5.7 Static checks

There is no chart static-check script in `infra/scripts/` (the scripts are `bootstrap-local`, `create-grafana-secret`, `create-secrets`, `create-wallet-secrets`, `gate-snapshot`, `pin-image` and `routing-check`).
Step 1's invocation (`docs/checkpoints/p4-s1-b.md:79`):

```
helm template db-routing infra/charts/db-routing -n data -f values-local.yaml | kubeconform -strict -summary -kubernetes-version 1.36.0
```

kubeconform used its **default schema source** (no `-schema-location`, so it downloads from the upstream kubernetes-json-schema repository). There was no `-ignore-missing-schemas`.
Re-run today, from the repository root:

```
$ helm lint infra/charts/db-routing -f infra/charts/db-routing/values-local.yaml
[INFO] Chart.yaml: icon is recommended
1 chart(s) linted, 0 chart(s) failed

$ helm template db-routing infra/charts/db-routing -n data -f infra/charts/db-routing/values-local.yaml \
    | kubeconform -strict -summary -kubernetes-version 1.36.0
Summary: 6 resources found parsing stdin - Valid: 6, Invalid: 0, Errors: 0, Skipped: 0
```

Step 1 also ran `kubectl apply --dry-run=server` (p4-s1-b.md:82). That is not allowed in this pass, so it was not repeated.

---

## 6. Namespaces and admission

### 6.1 Manifests

`infra/manifests/namespace-wallet.yaml`:

```yaml
# The wallet services (built in the application repository) live in namespace
# "wallet". Applied by infra/scripts/create-wallet-secrets.sh before the
# Secret wallet-db-credentials is created, because the Secret must exist
# before the Helm release that reads it.
# Kept outside every Helm chart on purpose (D79): "helm uninstall" must never
# delete the namespace, the Secret inside it, or Helm's own release record.
apiVersion: v1
kind: Namespace
metadata:
  name: wallet
  labels:
    app.kubernetes.io/part-of: fyp-predictive-failover
```

`infra/manifests/namespace-experiment.yaml` has the same shape, with name `experiment`, and is "Applied by infra/scripts/bootstrap-local.sh".

References: `namespace-wallet.yaml` is used only in `create-wallet-secrets.sh:37` (applied at line 46). `namespace-experiment.yaml` is used only in `bootstrap-local.sh:123`. No chart creates a namespace. **A4 is confirmed.**

### 6.2 Live namespace labels

```
data:       {"app.kubernetes.io/part-of":"data-layer","kubernetes.io/metadata.name":"data"}
wallet:     {"app.kubernetes.io/part-of":"fyp-predictive-failover","kubernetes.io/metadata.name":"wallet"}
monitoring: {"app.kubernetes.io/part-of":"fyp-predictive-failover","kubernetes.io/metadata.name":"monitoring"}
experiment: {"app.kubernetes.io/part-of":"fyp-predictive-failover","kubernetes.io/metadata.name":"experiment"}
```

**No `pod-security.kubernetes.io/*` labels on any namespace.** Pod Security Admission is not enforced.

### 6.3 Policies

```
$ kubectl get limitrange,resourcequota,networkpolicy -A
No resources found
```

---

## 7. Wallet Secrets

### 7.1 `create-wallet-secrets.sh`

- **Writes:**
  - `data/pgbouncer-auth`, key `userlist.txt` with lines `"wallet_writer" "<pw>"`, `"wallet_reader" "<pw>"` and `"pgbouncer_stats" "<pw>"` (lines 117–121). Label `app.kubernetes.io/part-of=db-routing`.
  - `wallet/wallet-db-credentials`, keys `owner-password`, `writer-password`, `reader-password` and `superuser-password` (lines 154–158). Label `part-of=fyp-predictive-failover`.
  - There is no Secret key for usernames. Role names are fixed in the script (`wallet_owner` appears only in the comments; `wallet_writer` and `wallet_reader` are in `userlist.txt`).
- **Superuser value:** always re-read from `data/patroni-credentials`, key `superuser-password` (lines 71–76). The script exits 1 if that Secret or key is missing.
- **Idempotency:**
  - It reuses any password found in either Secret. When the two Secrets disagree it prints CONFLICT and exits 1 without writing.
  - It compares the wanted data with the existing data as sorted `key base64` lines. It then `kubectl create`s, `kubectl replace`s, or leaves the Secret alone. It never uses `apply`, so no last-applied annotation is written.
  - It prints "Nothing missing; no write made to the API server."
  - It applies `namespace-wallet.yaml` first, every time (line 46).
- **Kubeconfig:** no handling of its own. It uses whatever `kubectl` resolves and prints `kubectl config current-context` (line 43). `bootstrap-local.sh` exports a private `KUBECONFIG` before calling it, so children inherit it.
- **Called by:** `bootstrap-local.sh:128` (step 8/10) and by hand.
- Its header says the roles `wallet_owner`, `wallet_writer` and `wallet_reader` "are created later by the application's db-init (D114) from wallet-db-credentials" (lines 21–24).

### 7.2 Live key names

```
$ kubectl get secret -n wallet wallet-db-credentials -o json | jq -c '{keys: (.data|keys), labels: .metadata.labels}'
{"keys":["owner-password","reader-password","superuser-password","writer-password"],"labels":{"app.kubernetes.io/part-of":"fyp-predictive-failover"}}
$ kubectl get secret -n data pgbouncer-auth -o json | jq -c '{keys: (.data|keys), labels: .metadata.labels}'
{"keys":["userlist.txt"],"labels":{"app.kubernetes.io/part-of":"db-routing"}}
```

**A2 is confirmed.** Other Secrets: `data/patroni-credentials`, plus `sh.helm.release.v1.data-layer.v1` and `sh.helm.release.v1.db-routing.v1`. Namespace `wallet` holds only `wallet-db-credentials` and the `default` ServiceAccount.

---

## 8. Routing layer and cluster as deployed

### 8.1 Releases

```
$ helm list -A
NAME          NAMESPACE   REVISION  UPDATED                    STATUS    CHART                APP VERSION
data-layer    data        1         2026-11-04 13:25:58 +08    deployed  data-layer-0.1.0     17-4.1.5
db-routing    data        1         2026-11-04 13:28:06 +08    deployed  db-routing-0.1.0     haproxy-3.4.7_pgbouncer-1.26.1
observability monitoring  1         2026-11-04 13:27:09 +08    deployed  observability-0.1.0  prom-3.13.2_graf-13.2.4
```

The cluster was **re-bootstrapped today at about 13:25** (pods about 35 minutes old). Every release is at revision 1, not the revision 2 that Phase C2 describes.
`helm get manifest db-routing` matches today's `helm template … -f values-local.yaml` from HEAD, apart from 2 trailing blank lines. So the C2 changes (`retries 0`, `shutdown-sessions`) are live.
Namespace `wallet` and namespace `experiment` are empty.

### 8.2 Services and pods

```
$ kubectl get svc -n data
etcd       ClusterIP  None           2379/TCP,2380/TCP,2381/TCP
haproxy    ClusterIP  10.96.244.140  5000/TCP,5001/TCP,8404/TCP
patroni    ClusterIP  None           5432/TCP,8008/TCP
pgbouncer  ClusterIP  10.96.73.182   6432/TCP

$ kubectl get pods -n data -o wide          (all 1/1 Running, 0 restarts)
etcd-0 fyp-worker3   etcd-1 fyp-worker2   etcd-2 fyp-worker
patroni-0 fyp-worker  patroni-1 fyp-worker3  patroni-2 fyp-worker2
haproxy-54957d658b-dzn6d   fyp-control-plane
pgbouncer-d56c45995-hbbcl  fyp-control-plane

$ kubectl get pods -n monitoring -o wide    (all 1/1 Running, 0 restarts)
grafana-7d65d8c64d-t7j22  fyp-control-plane
prometheus-0              fyp-control-plane
```

The service ports in A3 are confirmed. The Patroni leader was not queried (that needs exec or a pod proxy, which are outside this pass's list).

### 8.3 Nodes

| Node | Role | Arch | Zone | Taints |
|---|---|---|---|---|
| fyp-control-plane | control-plane (label value `""`) | amd64 | none | `node-role.kubernetes.io/control-plane` (NoSchedule) |
| fyp-worker | worker | amd64 | ap-southeast-1a | none |
| fyp-worker2 | worker | amd64 | ap-southeast-1b | none |
| fyp-worker3 | worker | amd64 | ap-southeast-1c | none |

All four kubelets are v1.36.4. **All nodes are amd64**, so arm64 is never exercised locally.
`helm get values db-routing` shows the control-plane `nodeSelector` and toleration, coming only from `values-local.yaml` (`values.yaml` has them empty). **A10 is confirmed.**

### 8.4 `pgbouncer.ini` and HAProxy

`pgbouncer.ini` holds no secrets: the only matches for password, secret or key are comments, plus `auth_file = /etc/pgbouncer-auth/userlist.txt`.

```ini
[databases]
wallet_rw = host=haproxy.data.svc.cluster.local port=5000 dbname=wallet
wallet_ro = host=haproxy.data.svc.cluster.local port=5001 dbname=wallet

[pgbouncer]
listen_addr = 0.0.0.0 ; listen_port = 6432 ; unix_socket_dir = (empty) ; logfile = ; pidfile =
auth_type = scram-sha-256
auth_file = /etc/pgbouncer-auth/userlist.txt
stats_users = pgbouncer_stats          ; no admin_users
pool_mode = transaction
max_client_conn = 200
default_pool_size = 10
min_pool_size = 0
reserve_pool_size = 0
server_login_retry = 1                 ; D106
query_wait_timeout = 2                 ; D106
server_connect_timeout = 2             ; D22, chat 14
; ignore_startup_parameters is left unset until the services' driver is chosen in step 3.
```

`max_prepared_statements` is not set, so it is at its 1.26 default.
**`ignore_startup_parameters` is still unset**, although step 3 has since chosen the driver (conflict 7).

HAProxy (`files/haproxy.cfg`):
- `defaults`: `timeout connect 2s`, `client 30m`, `server 30m`, `check 1s`, **`retries 0`**, no `option redispatch`. Resolver `k8s` with `hold timeout 5s`.
- `frontend pg_write :5000` goes to `backend patroni_primary`: `httpchk GET /primary` expecting 200 on port 8008, `inter 1s fall 2 rise 1`, `on-marked-down shutdown-sessions`, servers `patroni-{0,1,2}.patroni.data.svc.cluster.local:5432`.
- `frontend pg_read :5001` goes to `backend patroni_replicas`: `balance roundrobin`, `GET /replica`, the same check values and `shutdown-sessions`.
- `frontend stats :8404`: `monitor-uri /healthz`, `/metrics` (prometheus-exporter), `stats uri /stats`.
- `global maxconn 1000`.

---

## 9. `bootstrap-local.sh`

### 9.1 Steps

| Lines | Step |
|---|---|
| 40–45 | 0: tools check (`docker kind kubectl helm openssl git`), `docker info` |
| 47–53 | 1/10: `kind create cluster --config infra/local/kind-fyp.yaml --wait 180s`, skipped if `kind get clusters` lists `fyp` |
| 55–63 | private `KUBECONFIG` from `kind get kubeconfig`, exported to children; `kubectl wait nodes Ready` |
| 65–67 | 2/10: `create-secrets.sh` (namespace `data`, `patroni-credentials`) |
| 69–76 | 3/10: `data-layer` install |
| 78–104 | 4/10: `rollout status` for etcd and patroni, then poll Patroni `/cluster` through the API server pod proxy until there is 1 leader and 2 streaming replicas (600 s) |
| 106–108 | 5/10: `create-grafana-secret.sh` |
| 110–119 | 6/10: `observability` install, then `rollout status` for prometheus and grafana |
| 121–123 | 7/10: `kubectl apply -f namespace-experiment.yaml` |
| 125–128 | 8/10: `create-wallet-secrets.sh` |
| 130–139 | 9/10: `db-routing` install, then `rollout status` for haproxy and pgbouncer (300 s each) |
| 141–143 | 10/10: `gate-snapshot.sh bootstrap` |
| 145–152 | prints port-forward hints |

### 9.2 `helm install` commands

```
helm install data-layer    "${DATA_CHART}"    -n data       -f "${DATA_CHART}/values-local.yaml"
helm install observability "${OBS_CHART}"     -n monitoring -f "${OBS_CHART}/values-local.yaml"
helm install db-routing    "${ROUTING_CHART}" -n data       -f "${ROUTING_CHART}/values-local.yaml"
```

None of them pass `--wait`, `--wait-for-jobs`, `--timeout`, `--atomic` or `--rollback-on-failure`. Readiness comes from the `kubectl rollout status` calls that follow.

The installed Helm is 4.2.2 (`helm install --help`):
- `--wait` is now a strategy: `watcher | hookOnly | legacy`, with **default `hookOnly`** when the flag is omitted.
- `--timeout` defaults to 5m and applies "to any individual Kubernetes operation (like Jobs for hooks)".
- `--atomic` is replaced by `--rollback-on-failure`.
- `--wait-for-jobs` takes effect only when `--wait` is enabled.

In practice, a plain `helm install` with a `post-install` hook Job **waits for that Job to finish (up to 5 m)**. If the Job fails, the release is marked failed.

### 9.3 "Already installed" detection

- Releases: `helm status <name> -n <ns> >/dev/null 2>&1`. **This succeeds for a release in `failed` state as well**, so a failed install is skipped on the next run and never retried.
- Cluster: `kind get clusters | grep -qx fyp`.
- Namespaces: `kubectl apply` of the manifest, every run (idempotent).
- Secrets: handled inside the `create-*` scripts (create, replace or unchanged).

**A5 is confirmed**: the script only installs.
The header comment of `infra/charts/data-layer/values-local.yaml` still says `helm upgrade --install …` (housekeeping, §13).

### 9.4 Where `wallet` fits

Its dependencies are all met after step 9:
- namespace `wallet` and `wallet-db-credentials` (step 8),
- the Patroni leader (step 4),
- PgBouncer and HAProxy rolled out (step 9; `db-init` would connect through `pgbouncer:6432` or, as superuser, possibly directly to Patroni — that is the brief's choice).

So a new step **10/11, "Helm release 'wallet'"**, would go after the db-routing `rollout status` (line 139) and before the evidence snapshot, which would become 11/11. It would need a `WALLET_CHART` variable next to line 32 and the header list (lines 4–13) updated.

**A values file without a valid digest today:** each chart's guard calls `fail` during rendering, `helm install` exits non-zero, and `set -e` stops the script at that step with Helm's message. Nothing of that release is created. Later steps do not run.

---

## 10. `routing-check.sh` and held connections (Q5)

### 10.1 Modes

All modes run psql inside the first Running Patroni pod (container `patroni`, or `PSQL_POD`) through `kubectl exec -i`. Passwords are piped in on stdin into a temporary pgpass file. `PGCONNECT_TIMEOUT=2`.

| Mode | What it does | Connections | Read-only |
|---|---|---|---|
| `write` | `SELECT inet_server_addr(), pg_is_in_recovery()` through `haproxy:5000` as `postgres` | 1, then closed | yes |
| `read` | the same query through `haproxy:5001`, 10 times in a loop | **a new connection per probe** (a new `psql -c` each time) | yes |
| `watch [S]` | the write query once a second for S s (default 300), timestamp and duration in ms | **a new connection per probe** | yes |
| `pgbouncer` | `SHOW CONFIG` and `SHOW DATABASES` as `pgbouncer_stats`, then one login as `wallet_writer` on `wallet_rw` (`SELECT current_user`) | one per command | yes |
| `stats` | HAProxy stats CSV through the API server pod proxy (`/proxy/stats;csv;norefresh`), no psql | — | yes |
| `steady [S]` | stats at the start and end of an idle window (default 600 s), verdict per server, plus HAProxy logs | — | yes |

**No mode holds a connection open. A9 is confirmed.**

### 10.2 Where the held-session tests live

- **Not in a committed script.** `routing-check.sh` has no held mode, and no other script does it.
- The method and excerpts are in `docs/checkpoints/p4-s1-c.md` §9 (lines 262–490):
  - step 2 (revision 1) at lines 315–328,
  - step 7 (revision 2) at lines 376–402,
  - the open question at line 487.
- They describe one psql session through `haproxy:5001` with a query every 0.25 s, but **do not quote the driving command**.
- The raw output is in `docs/evidence/20261030-175448-p4s1-c2-step2-held-rev1.txt` and `…175658-p4s1-c2-step7-held-rev2.txt`. **`docs/evidence` is git-ignored** (`.gitignore:1`), so neither file is in the repository.
- `docs/implementation-notes.md:156,163` summarise the results.

### 10.3 Tools inside images (feeds exit check 5)

| Image | curl | wget | python3 | psql | Source |
|---|---|---|---|---|---|
| `fyp/patroni` (postgres:17-trixie base) | **yes** | no (inference) | **yes** (+ venv `/opt/patroni`) | **yes** | `infra/images/patroni/Dockerfile:19` installs `python3 python3-venv curl`; psql comes with the postgres base |
| `fyp/pgbouncer` (debian:trixie-slim) | no (inference) | no (inference) | no (inference) | no (inference; the Dockerfile installs only `ca-certificates postgresql-common pgbouncer`) | `infra/images/pgbouncer/Dockerfile:32–34` |
| `fyp/wallet-services` (python:3.13-slim-trixie) | no (inference) | no (history: wget purged after the Python build) | **yes** (`/usr/local/bin/python3`, venv `/opt/venv`) | no (inference) | image history, §4.1 |
| haproxy:3.4.7 (official, Debian) | no (inference) | no (inference) | no | no | upstream knowledge |
| prometheus v3.13.2 (busybox base) | no | busybox `wget` (inference) | no | no | upstream knowledge |
| grafana 13.2.4 | inference: probably `wget` or `curl` only | — | no | no | upstream knowledge, not checked |
| etcd v3.6.14 (distroless) | no | no | no | no | upstream knowledge |

For in-cluster transfers without the Load Generator, two images would work:
- the **wallet image itself**, with `python3` and the venv, which probably includes an HTTP client library — check the application's lock file;
- the **Patroni image**, with `curl`. Running in the `data` namespace on a Patroni pod risks interfering with the system under test.

---

## 11. Docs and logs

### 11.1 Listings

```
docs/briefs/       CC_Brief_P4_S1_Routing.md
docs/checkpoints/  p4-s1-a.md  p4-s1-b.md  p4-s1-c.md  p4-s1-context.md   (+ this file, uncommitted)
docs/evidence/     (git-ignored)
```

There are no step 2 or step 3 briefs or checkpoints in this repository.

### 11.2 Headings of `CC_Brief_P4_S1_Routing.md`

```
# Claude Code brief: phase 4, step 1, the routing layer
## 1. What you are building and why
## 2. Hard rules
## 3. Values fixed by the decision register
### 3.1 Routing design (D105)
### 3.2 Timeouts (D106, and the two proposed in 3.4)
### 3.3 Health checks (OQ50, decided 29 Oct 2026)
### 3.4 Proposed in chat 14, confirmed by the user on 29 Oct 2026
### 3.5 Names (proposed in this brief)
## 4. How to work
## 4a. Before Phase A
## 5. Phases
### Phase A: secrets, image, IAM records, pinning script
### Phase B: the `db-routing` chart
### Phase C: exit checks
## 6. Things that commonly go wrong here
## 7. Done when
## 8. Checkpoint report format
```

### 11.3 `docs/implementation-notes.md`

- Entries have no numeric ID. Each entry is a heading of the form `## YYYY-MM-DD · P4-Sn · <phase>`, followed by bold-labelled paragraphs and bullets (`**Commits:**`, `**Approved by the user:**`, `**Correction to …:**`, `**What changed:**`, `**Results …:**`).
- The file is append-only ("Never edit or delete an earlier entry. Correct a mistake with a new entry").
- **Last entry:** `## 2026-10-30 · P4-S1 · Phase C2` (line 146).

---

## 12. Observability (report only)

`infra/charts/observability/files/prometheus.yml` jobs:
- `prometheus` (`localhost:9090`),
- `patroni` (`patroni-{0,1,2}.patroni.data.svc.cluster.local:8008`),
- `etcd` (`etcd-{0,1,2}.etcd.data.svc.cluster.local:2379`).

There is **no job and no placeholder** for HAProxy (`:8404/metrics`), PgBouncer or the wallet services. HAProxy's header comment says `/metrics` will be "scraped from step 6".

---

## 13. Housekeeping (report only, not fixed)

### 13.1 `infra/charts/data-layer/values-local.yaml`

```
15  # Patroni image 17-4.1.5-4ee3b14 (D90): PostgreSQL 17.11, Patroni 4.1.5, psycopg 3.3.6
16  # Built by CI (D87) for linux/amd64 + linux/arm64. This is the INDEX digest; never paste a platform digest here.
18  tag: 17-4.1.5-e9ed956
19  digest: "sha256:f72885b5a2c87edd9ba4c2b8d9c14f8b1568dda6551350c5b021168cc63a3455"
```

- The rendered image is `…/fyp/patroni:17-4.1.5-e9ed956@sha256:f72885…` (live pod spec). The digest wins.
- The pinned digest's revision label is `4ee3b14…`, built 14 Oct 2026. That matches the **comment**, not the `tag:` line.
- Today the tag `17-4.1.5-e9ed956` resolves to a **different** index, `sha256:e9b4bb01…`. The `tag:` line is therefore misleading.
- The header (line 2) says `helm upgrade --install`, which contradicts D102/D132.

### 13.2 `.gitattributes` and `.gitignore`

- `.gitattributes`: `*.sh`, `*.cfg`, `*.ini`, `*.conf`, `Dockerfile`, `*.yaml`, `*.yml` and `*.json` are all `text eol=lf`. `*.tpl` and `*.md` are **not** listed.
- `.gitignore`: `docs/evidence` and `*:Zone.Identifier`.

### 13.3 File modes (`git ls-files -s`)

```
100644 infra/iam/README.md
100755 infra/iam/check-drift.sh
100644 infra/iam/ecr-public-push-policy.json
100644 infra/iam/github-oidc-trust.json
100755 infra/scripts/bootstrap-local.sh
100755 infra/scripts/create-grafana-secret.sh
100755 infra/scripts/create-secrets.sh
100755 infra/scripts/create-wallet-secrets.sh
100755 infra/scripts/gate-snapshot.sh
100755 infra/scripts/pin-image.sh
100755 infra/scripts/routing-check.sh
```

---

## 14. Conflicts

| # | Assumption | What I found | Evidence | Likely impact on step 4 |
|---|---|---|---|---|
| 1 | Other: the clean working tree that the session-start snapshot reported | `infra/iam/github-oidc-trust.json` is modified and uncommitted (mtime 13:59 today). It matches live AWS; HEAD does not. | §1.1, §2.5 | Step 4's IAM commit must include this change. Decide who commits it: the user, before step 4, or step 4 Phase A. |
| 2 | A6 (README side) | Live: managed policy, no inline policy. `infra/iam/README.md` still says "Inline policy on the role" and "The `sub` values use the repository-name form". | §2.3, §2.4 | The README must be rewritten along with `check-drift.sh`. |
| 3 | A8 (scope) | `fyp/wallet-services` is **not** in the `pin-image.sh` table, so it refuses with exit 2 before any registry call. The script cannot insert a `digest:` line, and it exits 1 while `infra/charts/wallet/values-local.yaml` is missing. | §4.2, §4.3 | Step 4 must add a table row (and keep `fyp/patroni` out), and create `values-local.yaml` with a `<key>:` / `image:` / `digest: ""` skeleton **before** pinning. Attestation entries are no obstacle. |
| 4 | A1 (commands) | uid 10001, ENTRYPOINT, no CMD and the index digest are confirmed. The subcommands `account`, `transaction`, `db-init` and `self-check` are **unverified** (no app clone; running the image is outside this pass). The revision `b38d8b3` is not any `p4-s3-*` tag's commit. | §1.3, §4.1 | The brief should state the subcommand contract from `contract-v0.3.0`, or have Phase A run `self-check` once. Confirm which application commit `b38d8b3` is. |
| 5 | A5 (failure path) | Install-only is confirmed, but `helm status` succeeds for a **failed** release, so a failed `wallet` install (for example a failed `db-init` hook) is skipped on every later bootstrap run. | §9.3 | The brief should say how bootstrap treats a `failed` wallet release, for example checking `helm status -o json` for `deployed`. |
| 6 | Other: Helm version | Helm is **4.2.2**. `--atomic` is now `--rollback-on-failure`. `--wait` is a strategy with default `hookOnly`. Hook Jobs are waited on up to `--timeout` (default 5m). | §1.4, §9.2 | Brief flags must use Helm 4 names. A `post-install` hook runs before the Deployments are Ready unless `--wait` is given. `activeDeadlineSeconds` must sit inside `--timeout`. |
| 7 | A3 (pool detail) | `pgbouncer.ini` still says "ignore_startup_parameters is left unset until the services' driver is chosen in step 3". Step 3 is done, and the setting is still unset. | §8.4 | If the wallet driver sends startup parameters such as `extra_float_digits` or `options`, PgBouncer refuses the login. That surfaces during `db-init` or service start, and fixing it means changing `db-routing` (which restarts PgBouncer). |
| 8 | Other: cluster state vs step 1 notes | The cluster was re-bootstrapped today at 13:25. All releases are at revision 1, not db-routing revision 2. Wallet roles do not exist yet. `wallet` and `experiment` are empty. | §8.1 | Any "revision 2" in the brief is stale. The first `db-init` run creates the roles against today's `wallet-db-credentials`. |
| 9 | A9 (held tests) | No committed held-session script. The C2 driving commands are not quoted in the checkpoint, and the evidence files are git-ignored. | §10.2 | If exit check 5 needs a held connection, step 4 must write one; nothing can be reused. |
| 10 | Q2 (other) | `gh` is missing, and the repository's API needs auth (HTTP 404). Run history and the OIDC customization could not be read. A CI run on 30 Oct shows this repository's token used the repository-name `sub` then. | §3.2, §3.3 | Q2 stays open. Keep the repository-name `sub` for this repository until a real run shows otherwise. Do not swap it speculatively. |
| 11 | Other: data-layer pin | `values-local.yaml` has `tag: 17-4.1.5-e9ed956`, but the comment and the pinned digest are revision `4ee3b14`. The tag now resolves to another index (`e9b4bb01…`). | §13.1 | Step 4 does not touch it, but whoever copies conventions should not copy a `tag:` line. Record it as housekeeping. |
| 12 | Other: admission | No Pod Security labels on any namespace. No LimitRange, ResourceQuota or NetworkPolicy. | §6.2, §6.3 | Nothing blocks the wallet pods. Their `securityContext` hardening is a convention, not enforced. |

A2, A3 (ports and databases), A4, A7 and A10 are confirmed as stated. A6 is confirmed for live AWS.

---

## 15. Unknowns and suggestions

### 15.1 Unknowns

- **Wallet CLI subcommands, env var names, health endpoints and DB driver.** There is no application clone, and running the image is outside this pass. Only `WALLET_PORT=8000` and `EXPOSE 8000` are known.
- **CI runs since 30 Oct, and the OIDC `sub` customisation** for this repository. `gh` is not installed and the repository is private.
- **The current Patroni leader.** That needs exec or a pod proxy to `:8008`, which this pass's command list does not include.
- **`max_prepared_statements` live value**, and whether the wallet driver uses protocol-level prepared statements. That matters in transaction mode.
- **Tool contents of the HAProxy, Grafana and Prometheus images.** These are inferences from upstream knowledge, not inspected.
- **Whether `check-drift.sh` fails exactly as predicted.** It was not run, because `get-role-policy` is not on the allowed list.

### 15.2 Suggestions for the brief (not implemented)

- **Chart shape.** Copy `db-routing`:
  - a namespace guard for `wallet` and a digest guard on one image key (`image.digest`, one image for all three commands);
  - `repo@digest` only, with no `tag:` line;
  - `placement` empty in `values.yaml`.
  - Decide whether the wallet pods go on workers (realistic: they fail with a paused worker) or on the control plane (as routing does). That is a decision for the brief, not a convention to copy.
- **Services.**
  - `account` Service: port 8000, named `http`, `targetPort: http`.
  - `transaction` Service: the same.
  - `WALLET_ACCOUNT_URL=http://account.wallet.svc.cluster.local:8000`. Use the fully qualified name, to match `pgbouncer.data.svc.cluster.local` in `pgbouncer.ini` and the comments.
- **Pod settings.**
  - `automountServiceAccountToken: false`, and **`enableServiceLinks: false`**. The latter is new to this repository; it stops Kubernetes injecting `ACCOUNT_PORT=tcp://…`-style variables that could collide with `WALLET_*` or framework settings.
  - Pod `runAsUser`/`runAsGroup: 10001`, `runAsNonRoot`, `seccompProfile: RuntimeDefault`.
  - Container `allowPrivilegeEscalation: false`, `drop: ["ALL"]`, and `readOnlyRootFilesystem: true` (Python with `PYTHONDONTWRITEBYTECODE=1` should cope; verify).
- **Secrets.**
  - Services: `secretKeyRef` to `writer-password` or `reader-password` only.
  - `db-init`: `owner-password`, plus `superuser-password` only if role creation needs it.
  - Never mount the whole Secret into the services.
- **Hook Job.**
  - `helm.sh/hook: post-install,post-upgrade`, `helm.sh/hook-weight: "0"`.
  - `helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded`. A failed Job stays for `kubectl logs`, and the next attempt replaces it.
  - `backoffLimit: 2`, `activeDeadlineSeconds: 180` (inside Helm 4's 5 m default `--timeout`), `restartPolicy: Never`, `ttlSecondsAfterFinished` unset (the delete policy handles cleanup).
  - Note that `post-install` runs after the Deployments are created but, with `hookOnly`, **before they are Ready**. The services must tolerate missing roles and tables for a few seconds (readiness fails, not a crash loop), or db-init should be `pre-install,pre-upgrade` instead. The brief should choose one.
- **Bootstrap.**
  - Add step 10/11 "Helm release 'wallet'" after line 139, with `helm install wallet … -n wallet -f values-local.yaml`, then `rollout status` for both Deployments.
  - Make the "already installed" check treat a `failed` release as an error, not a skip.
- **pin-image.sh.** Add `fyp/wallet-services|public.ecr.aws/i6w7o2q3/fyp/wallet-services|wallet|image`. With key `image`, the awk needs `image:` at column 0 followed by a nested `image:`, so a top-level layout such as `wallet:` → `image:` → `digest:` fits the existing parser better. Run with `--dry-run` first.
- **check-drift.sh (D156).**
  - Replace `get-role-policy` with `list-role-policies`, which must be empty (count inline policies as drift), and `list-attached-role-policies`, which must list exactly `ecr-public-push-fyp`.
  - Then `get-policy` (DefaultVersionId) and `get-policy-version`.
  - Compare the trust policy first, so it is checked even when the policy part fails.
  - Keep `jq -S`. Optionally sort the `sub` array (`jq -S '…|= sort'`), since IAM can return the condition keys in a different order (it already reorders `sub` and `aud` keys; arrays came back in record order this time).
- **IAM records.** Commit the working-tree `github-oidc-trust.json` together with the README rewrite. Keep this repository's `sub` in the repository-name form until a real run shows otherwise (Q2).
- **Exit check 5 (transfers from inside the cluster).** Use a short-lived pod or Job on the wallet image in namespace `experiment`, running `python3 -c` with `urllib.request` from the standard library, so no extra tool is needed. Keep it off the Patroni pods. If a held DB session is needed, add a `hold` mode to `routing-check.sh` instead of inline commands, so it gets committed.
