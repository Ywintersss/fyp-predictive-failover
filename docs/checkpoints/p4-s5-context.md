# P4-S5 context pass (D143): Load Generator and the first D133 run

Read-only pass, 2026-11-05 (WSL, about 20:30 to 20:50 +08). The only repository change is this file, and it is not committed. Nothing was written to the cluster, AWS or GitHub. Scratch work went into `/tmp/p4s5-ctx.*` (uv probe project) and `/tmp/p4s5-kc.*` (private kubeconfig). Both are deleted, and `ls /tmp/p4s5-*` finds nothing.

**Kubeconfig:** `KUBECONFIG` was unset, so I used `kind get kubeconfig --name fyp` written to a temporary file. **Context used: `kind-fyp`.**

---

## 1. Repository state

### 1.1 Git

```
$ git status -sb
## main...origin/main            (clean)

$ git log --oneline -15
36e2c46 docs: P4-S4 Phase C checkpoint and implementation notes
051fe7f routing-check.sh: pgbouncer login line describes what it checks
ed5c5ea wallet-check hold: summary lists every distinct server address before the first false
10668de docs: P4-S4 Phase B checkpoint and implementation notes
cd0dbfe wallet-check: validate the T1 body with the contract model and send it as is; bare server address
efdcff4 routing-check.sh: pgbouncer mode also prints SHOW POOLS
bb87454 wallet-check.sh: in-cluster probes transfer, hold and burst (D177)
95e3ccb bootstrap-local.sh: release state check for all four releases (D176); step 10/11 wallet
b786845 wallet chart: account and transaction Deployments and Services, db-init pre-install/pre-upgrade hook Job (D172, D175)
56667b4 docs: P4-S4 Phase A checkpoint and implementation notes
d366207 iam: README records the oidc-claims result (D174)
6404fb7 wallet: pin fyp/wallet-services 0.1.0-b38d8b3 (pin-image.sh)
91f3dcf pin-image.sh: fyp/wallet-services -> wallet services.image.digest; wallet values skeleton (D175)
208ee7d ci: oidc-claims workflow, dispatch only (D174)
a19e430 iam: check-drift.sh for the managed policy (D156, D171); README rewrite

$ git rev-parse HEAD
36e2c461140c5e9f8aba364d479bf29ffceabd57
```

### 1.2 Remote refs

```
$ git ls-remote --heads --tags origin
36e2c461…  refs/heads/main
d421fb62…  refs/tags/p4-s1-a-image
9e92856e…  refs/tags/p4-s1-b-chart
17386026…  refs/tags/p4-s1-routing
56667b41…  refs/tags/p4-s4-a-iam
10668de9…  refs/tags/p4-s4-b-chart
36e2c461…  refs/tags/p4-s4-wallet
```

`main`, `p4-s4-a-iam`, `p4-s4-b-chart` and `p4-s4-wallet` all exist on `origin`. `p4-s4-wallet` points at HEAD (`36e2c46`), and local `main` equals `origin/main`.

### 1.3 Implementation notes

The entries are **not numbered**. Each one is a level-2 heading in the form `## YYYY-MM-DD · P4-Sn · Phase X`, with a middle dot and spaces. Variants seen: `· before Phase A`, `· Phase A (correction to choice 5 above)` and `· Phase C2`. The file header says it is append-only: correct an earlier entry with a new one.

```
$ grep -nE '^## ' docs/implementation-notes.md | tail -4
146:## 2026-10-30 · P4-S1 · Phase C2
172:## 2026-11-04 · P4-S4 · Phase A
196:## 2026-11-04 · P4-S4 · Phase B
239:## 2026-11-04 · P4-S4 · Phase C          <- last entry
```

The last entry's body uses the bold labels **Commits:**, **Approved by the user:**, **Results (kind timings, not measurements)…**, **Finding: …** and **Choices the brief did not fix:**.

### 1.4 Tool versions (WSL)

| Tool | Version |
|---|---|
| uv | 0.11.26 |
| docker buildx | v0.30.1-desktop.1 (Docker Desktop) |
| helm | v4.2.2 |
| kubectl | client v1.36.2 (server v1.36.4) |
| kind | v0.33.0 |
| shellcheck | 0.9.0 |
| kubeconform | v0.7.0 |
| jq | 1.7 |
| aws-cli | 2.35.15 |
| python3 (system) | 3.12.3 |
| **yq** | missing |
| **gh** | missing |
| **actionlint** | missing |

### 1.5 `uv python list`

```
cpython-3.13.14-linux-x86_64-gnu               /home/shawn/.local/share/uv/python/cpython-3.13-linux-x86_64-gnu/bin/python3.13
cpython-3.13.14+freethreaded-linux-x86_64-gnu  <download available>
```

`--all-versions` lists 3.13.14 as the newest 3.13 that uv 0.11.26 knows, and 3.13.14 is already installed. The `fyp/wallet-services` image runs **Python 3.13.18** (`docs/evidence/20261104-142955-p4s4-a-image-facts.txt`, `PYTHON_VERSION=3.13.18`). So uv's local 3.13 is four patch releases behind the services image. See §9.

---

## 2. Where the Load Generator source could live (OQ32)

### 2.1 Trees

```
infra/
  charts/{data-layer, db-routing, observability, wallet}
  iam/{README.md, check-drift.sh, ecr-public-push-policy.json, github-oidc-trust.json}
  images/{patroni, pgbouncer}            each: Dockerfile + entrypoint.sh only
  local/kind-fyp.yaml
  manifests/namespace-{data,experiment,monitoring,wallet}.yaml
  scripts/{bootstrap-local.sh, create-grafana-secret.sh, create-secrets.sh,
           create-wallet-secrets.sh, gate-snapshot.sh, pin-image.sh,
           routing-check.sh, wallet-check.sh, wallet-check/}
  terraform/                             (empty directory)

.github/
  scripts/image-change-filter.sh
  workflows/{oidc-claims.yml, patroni-image.yml, pgbouncer-image.yml}

docs/
  briefs/CC_Brief_P4_S1_Routing.md, CC_Brief_P4_S4_Wallet.md
         (+ CC_Brief_P4_S4_Wallet.md:Zone.Identifier, git-ignored by `*:Zone.Identifier`)
  checkpoints/p4-s1-{context,a,b,c}.md, p4-s4-{context,a,b,c}.md
  evidence/   (git-ignored by .gitignore line 1; 80+ files, including the step 4 drivers)
  implementation-notes.md
```

### 2.2 Python in the repository

```
$ find . -path ./.git -prune -o \( -name pyproject.toml -o -name uv.lock -o -name .python-version \
    -o -name 'requirements*.txt' -o -name '*.py' \) -print
./infra/scripts/wallet-check/hold.py
./infra/scripts/wallet-check/burst.py
./infra/scripts/wallet-check/transfer.py
./docs/evidence/20261104-p4s4-c-driver-clockwatch.py          (git-ignored)
./docs/evidence/20261104-p4s4-c-driver-wait_forward_step.py   (git-ignored)
```

**There is no `pyproject.toml`, `uv.lock`, `.python-version` or `requirements*.txt` anywhere in the repository.** No Python project exists yet.

| File | What it is | How it runs |
|---|---|---|
| `infra/scripts/wallet-check/transfer.py` | one T1 transfer, then a read-back through `wallet_rw` | `wallet-check.sh transfer`: the file's text is passed as `python -I -c "$(cat …)"` into a `kubectl run` pod on the **`fyp/wallet-services` image** (that image supplies `httpx2`, `asyncpg` and `wallet_contract`) |
| `infra/scripts/wallet-check/hold.py` | one held `wallet_ro` connection, queried every 0.25 s | `wallet-check.sh hold [S]`, same way |
| `infra/scripts/wallet-check/burst.py` | T1 at a fixed rate, then reconciliation and the check 5 verdict | `wallet-check.sh burst [R] [S]`, same way |
| `docs/evidence/…-clockwatch.py` | wall-clock vs monotonic step detector | run on the WSL host with `python3 -I …clockwatch.py <s>` by the step 4 drivers |
| `docs/evidence/…-wait_forward_step.py` | waits for the next forward wall-clock step | run on the host by the check 4 driver |

### 2.3 Candidate layouts (not chosen)

**A. `infra/images/loadgen/` holds both the source and the Dockerfile**
```
infra/images/loadgen/{Dockerfile, pyproject.toml, uv.lock, .python-version, src/loadgen/…, tests/…}
```
- Matches the existing pattern exactly: one folder per image, and that folder is the build `CONTEXT`. The workflow would be a copy of `pgbouncer-image.yml` with `paths: infra/images/loadgen/**` and `CONTEXT: infra/images/loadgen`.
- `image-change-filter.sh` sees every source change, because it diffs only `-- "$dir"`. Its `normalise` treats full-line `#` comments as cosmetic. That is right for Python and TOML, with one edge case: a line starting with `#` inside a triple-quoted string would be wrongly called cosmetic. The filter also treats `*.md` as cosmetic, so a README in the folder would not trigger a build.
- `uv.lock` changes count as real (TOML, no `#` lines are dropped except comments), which is correct.
- Downside: the existing image folders hold only build files, so source and tests in an `images/` folder would be new.

**B. `infra/loadgen/` holds the source, and `infra/images/loadgen/` holds only the Dockerfile**
```
infra/loadgen/{pyproject.toml, uv.lock, .python-version, src/…, tests/…}
infra/images/loadgen/Dockerfile
```
- `infra/images/` would keep its build-files-only shape, and the source would sit beside `charts/` and `scripts/`.
- The build context must then be `infra/` or the repository root, not the image folder. That breaks `CONTEXT == the image folder`, which the workflow uses for both the filter and `docker buildx build`. A `.dockerignore` would be needed so that the context does not upload everything.
- The filter takes only one `dir`, so it would need two calls (the source folder and the image folder), or a change to accept several directories. The `on.push.paths` list would need both paths.

**C. `infra/loadgen/` holds both the source and the Dockerfile, outside `images/`**
```
infra/loadgen/{Dockerfile, pyproject.toml, uv.lock, .python-version, src/…, tests/…}
```
- The filter and workflow work unchanged with `CONTEXT: infra/loadgen` (one dir).
- It breaks the convention that every Dockerfile lives under `infra/images/`. `pin-image.sh` does not care where the source is.

---

## 3. Image and CI pattern

### 3.1 `pgbouncer-image.yml` and `image-change-filter.sh`

The full text is in the repository. I left it out here because it is long. These notes cover every point the brief asked for.

- **Trigger:** `push` to `main` with `paths: infra/images/pgbouncer/**`, plus `workflow_dispatch`, which always builds and bypasses the filter. `concurrency: {group: pgbouncer-image, cancel-in-progress: false}`.
- **env:** `IMAGE: public.ecr.aws/i6w7o2q3/fyp/pgbouncer`, `ECR_REPOSITORY: fyp/pgbouncer`, `CONTEXT: infra/images/pgbouncer`.
- **`decide` job:** `if: github.ref == 'refs/heads/main'` (refuses runs started on other branches), `ubuntu-24.04`, 5 min, `contents: read`. It checks out with `fetch-depth: 0`, then runs `.github/scripts/image-change-filter.sh "$BEFORE" "$GITHUB_SHA" "$CONTEXT"`. The filter prints `build` or `skip` on stdout and its reasons on stderr, which go to the step summary. Outputs: `build`, `tag` and `version`.
- **Tag:** `version` is read from the Dockerfile with `sed -nE 's/^ARG PGBOUNCER_VERSION=([^[:space:]]+).*/\1/p'`, and `tag="${version}-${GITHUB_SHA::7}"` (for example `1.26.1-d421fb6`). Patroni uses `${pg_major}-${patroni}-${sha7}` from `ARG PG_BASE` and `ARG PATRONI_VERSION`. **A loadgen workflow needs a version source**: a Dockerfile `ARG`, or `project.version` in `pyproject.toml`.
- **`build` job:** `needs: decide`, `if: build == 'true'`, 45 min, `contents: read` + `id-token: write`.
  1. `actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5.1.0`
  2. `aws-actions/configure-aws-credentials@e1253824e5c10ff9df46874f81ed3ec929e19cfd # v6.3.0` with `role-to-assume: ${{ vars.AWS_CI_ROLE_ARN }}`, `allowed-account-ids: ${{ vars.AWS_ACCOUNT_ID }}`, **`aws-region: us-east-1`** (the ECR Public API exists only there) and `role-session-name: pgbouncer-image-${{ github.run_id }}`.
  3. **Refuses to overwrite an existing tag:** `aws ecr-public describe-images … imageTag=$TAG`. Found means fail, `ImageNotFoundException` means continue, and any other error means fail.
  4. `docker/setup-qemu-action@99012661954931238ded8c8b007157a8430204e1 # v4.4.0`
  5. `docker/setup-buildx-action@f87e5991a6d7451dcb8d9637bfbc97413f497069 # v4.4.1`
  6. Login: `aws ecr-public get-login-password | docker login --username AWS --password-stdin public.ecr.aws`
  7. **Build:** a plain `docker buildx build --platform linux/amd64,linux/arm64 --label org.opencontainers.image.revision=$GITHUB_SHA --tag "$IMAGE:$TAG" --metadata-file "$RUNNER_TEMP/build-meta.json" --push "$CONTEXT"`. **This is a `run:` step, not `docker/build-push-action`.**
  8. Index check: reads the digest from the metadata file, runs `imagetools inspect --raw "$IMAGE@$digest"`, and requires linux/amd64 and linux/arm64.
  9. **Per-platform smoke test:** for each arch, it takes that platform's own manifest digest from the index (not the index digest, to avoid "cannot overwrite digest"), runs `docker run --rm --platform linux/$arch "$IMAGE@$pdigest" pgbouncer --version` and checks it against `PgBouncer $VERSION`, then checks that `cat /opt/pgbouncer/VERSION` starts with `$VERSION-`. It writes a summary table with the **index digest (pin this)** and the per-platform digests (do not pin).
- **Header comment:** CI never edits values files (D73). After a build, run `infra/scripts/pin-image.sh fyp/pgbouncer <tag>`.
- **Differences from `patroni-image.yml`:** only the header comments, the tag rule and the smoke-test commands. The jobs have the same structure.
- **`image-change-filter.sh`** (86 lines): `usage: <before-sha> <after-sha> <dir>`. It builds when `before` is empty or all zeros (first push) or when `before` is not in history (force push). For each path in `git diff --no-renames --name-status before after -- dir`:
  - `*.md` is cosmetic.
  - Any status other than `M` is real.
  - A mode change is real.
  - Otherwise both sides are compared after `normalise`, which strips trailing whitespace, keeps a line-1 shebang and Dockerfile parser directives, and drops full-line `#` comments and blank lines.
  - No changed paths means `skip`. Any real change means `build`.
  - Its header still says "Decides whether a push needs a new **Patroni** image". The text is out of date, but the behaviour is generic.

### 3.2 BuildKit secrets or SSH in any workflow

```
$ grep -rnEi 'ssh|secret' .github | grep -v 'secrets\.'
(no output)
```

No workflow uses `--ssh`, `--secret`, `ssh:` / `secrets:` inputs, `webfactory/ssh-agent` or anything similar.

**Where an SSH mount would fit, described and not written:** in the `build` job, after `setup-buildx-action` and before step 7.
1. A step loads the deploy key from a repository secret into an `ssh-agent`, either inline with `ssh-agent -a "$SSH_AUTH_SOCK"` + `ssh-add -` from an `env:` secret, or with a SHA-pinned agent action. It also adds GitHub's host key to `known_hosts` so that it is not trusted on first use.
2. Step 7's `docker buildx build` gains `--ssh default` (or `--ssh default=$SSH_AUTH_SOCK`).
3. The Dockerfile's dependency layer uses `RUN --mount=type=ssh … uv sync --frozen …`, with `# syntax=docker/dockerfile:1` at the top (the filter treats that directive as real) and `known_hosts` in place inside the build stage.

The build is a plain `run:` step, so no action input changes. Only the CLI flag is added. QEMU arm64 emulation runs the `uv` step under emulation, but git+ssh fetching happens there too, so the agent socket must reach both platform builds. BuildKit forwards it to each.

### 3.3 Secrets the workflows reference

```
$ grep -rnE 'secrets\.|vars\.' .github
pgbouncer-image.yml:112  vars.AWS_CI_ROLE_ARN    :113 vars.AWS_ACCOUNT_ID
oidc-claims.yml:56       vars.AWS_CI_ROLE_ARN    :57  vars.AWS_ACCOUNT_ID
patroni-image.yml:107    vars.AWS_CI_ROLE_ARN    :108 vars.AWS_ACCOUNT_ID
```

**No workflow references any `secrets.*`.** They use only the repository *variables* `AWS_CI_ROLE_ARN` and `AWS_ACCOUNT_ID`. `gh` is not installed, so I could not list the repository's secrets or deploy keys. **No secret name for the deploy key exists in any workflow yet.** The brief will have to name it. Nothing in the repository suggests a name.

### 3.4 `oidc-claims.yml`

It exists. `on: workflow_dispatch:` only, with top-level `permissions: {}` and one job `claims` (`contents: read`, `id-token: write`). It prints selected claims, tries the role with `continue-on-error`, and reports the outcome. **It is dispatch-only. Confirmed.**

### 3.5 ECR Public `fyp/loadgen`

```
$ aws sts get-caller-identity --query Arn        -> arn:aws:iam::<acct>:user/fyp-user
$ aws ecr-public describe-repositories --region us-east-1 \
    --query 'repositories[].[repositoryName,createdAt]' --output text
fyp/patroni          2026-10-08T00:01:23+08:00
fyp/pgbouncer        2026-10-30T14:29:01+08:00
fyp/loadgen          2026-10-30T14:29:36+08:00
fyp/wallet-services  2026-10-30T14:29:18+08:00
$ aws ecr-public describe-images --region us-east-1 --repository-name fyp/loadgen \
    --query 'imageDetails[].[imageTags,imagePushedAt]' --output text
(empty)
```

**`fyp/loadgen` exists and holds no images.** `infra/iam/ecr-public-push-policy.json:28` already lists `arn:aws:ecr-public::…:repository/fyp/loadgen`, so the CI role can already push to it.

---

## 4. Contract dependency over SSH

### 4.1 WSL SSH key

```
$ ls ~/.ssh                     -> id_ed25519  id_ed25519.pub  known_hosts  known_hosts.old
$ ssh -o BatchMode=yes -T git@github.com
Hi Ywintersss! You've successfully authenticated, but GitHub does not provide shell access.
```

This is the user's personal key, not a deploy key.

### 4.2 Throwaway uv project (`/tmp/p4s5-ctx.gQl5`, deleted)

```
$ uv init --bare --name probe --no-workspace .
$ sed -i 's/^requires-python.*/requires-python = "==3.13.*"/' pyproject.toml
$ uv python pin 3.13            -> Pinned `.python-version` to `3.13`
$ uv add 'wallet-contract @ git+ssh://git@github.com/Ywintersss/fyp-predictive-failover-wallet-app.git@contract-v0.3.0#subdirectory=contract' 'starlette==1.7.0'
   Built wallet-contract @ git+ssh://…@ddea2526009c4faa9013d4bdb8ff54915666bb8f#subdirectory=contract
 + annotated-doc==0.0.5   + annotated-types==0.8.0  + anyio==4.16.0
 + fastapi==0.141.1       + idna==3.20              + pydantic==2.13.5
 + pydantic-core==2.46.5  + starlette==1.7.0        + typing-extensions==4.16.0
 + typing-inspection==0.4.5
 + wallet-contract==0.3.0 (from git+ssh://…@ddea2526…#subdirectory=contract)
```

**It resolves.** fastapi **0.141.1**, pydantic **2.13.5**, pydantic-core **2.46.5**, starlette **1.7.0**, wallet-contract **0.3.0** at commit `ddea2526…`. The tag object `contract-v0.3.0` is `602fe54e…`, an annotated tag that peels to `ddea2526…`, the same as in the P4-S4 context pass. **Python used: 3.13.14.**

```
$ uv run python -I -c "from wallet_contract.seed import seed_account_id; print(seed_account_id(1), seed_account_id(1000))"
b26e716d-611b-5249-80e3-ef020da47b16 584ec786-7bec-5d9a-8f43-9d79694ad5b6
```

**How `uv add` wrote it:** the direct URL was **not** kept as a PEP 508 `@ git+ssh` string in `dependencies`. uv rewrote it into a uv-only source:
```toml
dependencies = ["starlette==1.7.0", "wallet-contract"]
[tool.uv.sources]
wallet-contract = { git = "ssh://git@github.com/Ywintersss/fyp-predictive-failover-wallet-app.git", subdirectory = "contract", rev = "contract-v0.3.0" }
```
The lock source is `git+ssh://…?subdirectory=contract&rev=contract-v0.3.0#ddea2526…`. uv used `rev =`, not `tag =`. A build that installs with `uv sync --frozen` uses the commit in the lock. Plain `pip` would not see `[tool.uv.sources]`.

**The contract's own pins** (`contract/pyproject.toml` at `ddea252`): `requires-python = "==3.13.*"` and `dependencies = ["fastapi==0.141.1", "pydantic==2.13.5"]`, built with hatchling 1.32.4. **It does not pin Starlette.** The dev group holds `httpx2==2.13.1`, `openapi-spec-validator==0.9.0` and `pytest==9.1.1`. The package directory is `contract/wallet_contract/`.

### 4.3 Without the Starlette constraint

After `uv remove starlette`, the lock kept 1.7.0 (uv prefers its existing lock). A fresh resolution (`rm uv.lock && uv lock --upgrade`) picked **starlette 1.10.0**, which is the latest on PyPI today. fastapi 0.141.1 requires only `starlette>=0.46.0`. fastapi, pydantic and pydantic-core stayed the same.

---

## 5. Chart conventions to copy

### 5.1 `infra/charts/wallet`

Files: `Chart.yaml`, `values.yaml`, `values-local.yaml`, `templates/{_helpers.tpl, account-deployment.yaml, account-service.yaml, db-init-job.yaml, transaction-deployment.yaml, transaction-service.yaml}`.

**Chart.yaml**
```yaml
apiVersion: v2
name: wallet
description: Account and Transaction services, and db-init as a pre-install/pre-upgrade hook Job (D172, D175). Written in-house; one image pinned by index digest.
type: application
version: 0.1.0
# Wallet services image version and the commit it was built from.
# Informational only: the digest in the values files decides what actually runs.
appVersion: "wallet-services-0.1.0-b38d8b3"
```

**values.yaml** (comment block summarised; the full text is in the file):
- The header says that only values that may differ between environments are here. Hosts, ports, the Secret name and keys are fixed by the register and written in the templates (D175 item 2, D107 note). It lists the two render guards and the Secret-rotation procedure.
- `services.image.repository: public.ecr.aws/i6w7o2q3/fyp/wallet-services`, `digest: ""` ("left empty so a missing digest fails at `helm template`").
- `services.uid: 10001`, `gid: 10001`.
- `services.resources: {requests: {cpu: 50m, memory: 128Mi}, limits: {memory: 256Mi}}` (**no CPU limit**). `dbInit.resources` is the same.
- `placement: {nodeSelector: {}, tolerations: []}`, with the comment: "control-plane placement is kind-only (D173), so it is set in values-local.yaml and must never leak into EKS values".

**values-local.yaml** (digest layout written by `pin-image.sh`):
```yaml
services:
  image:
    # public.ecr.aws/i6w7o2q3/fyp/wallet-services:0.1.0-b38d8b3, index lists linux/amd64 + linux/arm64.
    # Checked with `docker buildx imagetools inspect` on 4 Nov 2026.
    digest: sha256:82f32006…8d93

# D173: every worker hosts a Patroni pod, so a crash test that pauses a worker
# must not take a single-replica service down with its Patroni member. Run on
# fyp-control-plane, which hosts no Patroni or etcd pod (same as D139).
placement:
  nodeSelector:
    node-role.kubernetes.io/control-plane: ""
  tolerations:
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
```
Its header says digests are written only by `pin-image.sh` (D131), never by hand.

**Render guards (`_helpers.tpl`, `wallet.guards`)**, included at the top of every template:
1. `.Release.Namespace` must be `wallet`, or `fail` with a hint.
2. `services.image.digest` must match `^sha256:[a-f0-9]{64}$`, or `fail` "Pin it with infra/scripts/pin-image.sh".

The helpers also define `wallet.image` (`repository@digest`), `wallet.labels` (`name`, `instance`, `component`, `part-of: fyp-predictive-failover`, `managed-by`, `helm.sh/chart`) and `wallet.selectorLabels`. Register values are fixed in helpers: `wallet.credentialsSecret`, `poolHost` / `poolPort` (`pgbouncer.data.svc.cluster.local:6432`), `initHost` / `initPort` (`haproxy…:5000`) and `accountUrl` (`http://account.wallet.svc.cluster.local:8000`).

**Pod and container settings (account and transaction Deployments):**
- `replicas: 1`, `automountServiceAccountToken: false`, **`enableServiceLinks: false`**.
- Placement comes from `with .Values.placement.*`.
- Pod `securityContext`: `runAsNonRoot: true`, `runAsUser` / `runAsGroup` from values, `seccompProfile: RuntimeDefault`.
- Container: `imagePullPolicy: IfNotPresent`, `args: ["transaction"]` (or `account`), env from helpers plus `secretKeyRef` `wallet-db-credentials/writer-password`, port `http` 8000.
- `readinessProbe: httpGet /healthz, periodSeconds 5`. `livenessProbe: httpGet /healthz, initialDelay 10, period 10, timeout 5, failureThreshold 6`. The comment says `/healthz` never touches the database (D167).
- Container `securityContext`: `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true` (checked in Phase B, no emptyDir), `capabilities.drop: ["ALL"]`.

The Services are `ClusterIP`, port `http` 8000 → `targetPort: http`.

**db-init Job** (the only Job pattern in the repository): `helm.sh/hook: pre-install,pre-upgrade`, `hook-weight "0"`, `hook-delete-policy: before-hook-creation`, `backoffLimit: 2`, `activeDeadlineSeconds: 120`, `restartPolicy: Never`, `enableServiceLinks: false`.

### 5.2 `infra/charts/db-routing`

Files: `Chart.yaml`, `values.yaml`, `values-local.yaml`, `files/{haproxy.cfg, pgbouncer.ini}`, `templates/{_helpers.tpl, haproxy-*.yaml, pgbouncer-*.yaml}`.

- `Chart.yaml`: `name: db-routing`, `version: 0.1.0`, `appVersion: "haproxy-3.4.7_pgbouncer-1.26.1"`, with the "Informational only" comment.
- `values.yaml`: the header lists both guards and says register-fixed routing settings live in `files/`. Two images, each `{repository, digest: ""}`, plus `uid`, `gid` and `resources`:
  - haproxy 99/99, requests 50m/64Mi, limit 256Mi
  - pgbouncer 100/102, requests 50m/32Mi, limit 128Mi, `authSecretName: pgbouncer-auth`
  - The same `placement` block as wallet.
- `values-local.yaml`: two pinned digest blocks in the same three-line layout. The placement comment says "(same pattern as D92)". **The header** carries the install command (`helm install db-routing … -n data -f …values-local.yaml`), which the wallet header does not.
- Guards: namespace `data`, and a `range` over `dict "haproxy" … "pgbouncer" …` that requires every digest to match. That is the multi-image form of the guard.
- Labels: `app.kubernetes.io/name: <component>`, `component: routing`.
- The pgbouncer Deployment has `automountServiceAccountToken: false`, the pod and container security contexts, probes, resources and read-only mounts, but **no `enableServiceLinks: false`**. Only the wallet chart sets it (`grep -rn enableServiceLinks infra/charts` → wallet's three templates only).

**PVC pattern elsewhere:** the only PVCs come from StatefulSet `volumeClaimTemplates` (etcd, patroni, prometheus). Values hold `storage.size` and `storageClassName: ""` ("empty = cluster default"), and `values-local.yaml` sets `storageClassName: standard`, with the comment "kind's local-path class. It does not enforce the size". **No chart creates a standalone `PersistentVolumeClaim`** and none uses `helm.sh/resource-policy: keep`.

### 5.3 `pin-image.sh`

`TABLE` (alias | full repository | chart | key):
```
haproxy|public.ecr.aws/docker/library/haproxy|db-routing|haproxy
fyp/pgbouncer|public.ecr.aws/i6w7o2q3/fyp/pgbouncer|db-routing|pgbouncer
fyp/wallet-services|public.ecr.aws/i6w7o2q3/fyp/wallet-services|wallet|services
```
- **It does not know `fyp/loadgen`.** An unknown repository gets "Refusing: … is not in this script's table". `fyp/patroni` is left out on purpose (D83).
- It edits `infra/charts/<chart>/values-local.yaml`. It finds `<key>:` at column 0, then `image:` inside it, then the first `digest:`, and rewrites the two comment lines and the digest line.
- So a loadgen row would be `fyp/loadgen|public.ecr.aws/i6w7o2q3/fyp/loadgen|loadgen|<key>`, with `<key>.image.digest` present in `infra/charts/loadgen/values-local.yaml`, for example `loadgen.image.digest`. The key must be a top-level key with an `image:` map under it.
- It checks that the raw index hashes to its digest and that it lists linux/amd64 and linux/arm64. It supports `--dry-run`, prints a diff, never commits, and uses wall-clock `date` only for the "Checked … on" comment.

### 5.4 `bootstrap-local.sh` and the wallet step (D176)

- Eleven steps. Step 7 is `kubectl apply -f infra/manifests/namespace-experiment.yaml`. Step 10 is wallet, and step 11 is `gate-snapshot.sh bootstrap`.
- `release_state <name> <ns>` runs `helm status -o json` and prints `.info.status`, prints `absent` on "release: not found", and calls `die` on any other helm error, so an unreachable cluster is never mistaken for absent.
- `needs_install` returns 0 for `absent`, prints a skip message and returns 1 for `deployed`, and for any other state prints the state, `helm status/history` and `helm uninstall` hints, then `exit 1`. The script never uninstalls anything.
- The wallet step:
```bash
step "10/11 Helm release 'wallet'"
# The pre-install hook runs db-init first (D172). Helm 4 waits for that Job
# (default wait strategy hookOnly) up to --timeout; no --wait, because the
# rollout checks below already wait for the Deployments.
if needs_install wallet wallet; then
  helm install wallet "${WALLET_CHART}" -n wallet \
    -f "${WALLET_CHART}/values-local.yaml" --timeout 5m
fi
kubectl -n wallet rollout status deployment/account --timeout=300s
kubectl -n wallet rollout status deployment/transaction --timeout=300s
```
- A `loadgen` step would need: a `LOADGEN_CHART` variable, renumbering `N/11` to `N/12` everywhere and in the header list, `needs_install loadgen experiment`, `helm install loadgen … -n experiment -f …/values-local.yaml`, then whatever readiness wait suits the workload. The wait form depends on whether loadgen is a Deployment, a Job or only a PVC.

---

## 6. Cluster state

The cluster is up. `bootstrap-local.sh` was run today at about 20:26 to 20:29 +08 (`docs/evidence/20261105-202918-bootstrap.txt`), and every release is at revision 1.

### 6.1 Nodes

```
NAME                STATUS ROLES          VERSION  INTERNAL-IP  OS-IMAGE               KERNEL                              RUNTIME
fyp-control-plane   Ready  control-plane  v1.36.4  172.26.0.5   Debian 13 (trixie)     6.18.33.2-microsoft-standard-WSL2   containerd://2.3.4
fyp-worker          Ready  <none>         v1.36.4  172.26.0.4   …
fyp-worker2         Ready  <none>         v1.36.4  172.26.0.3   …
fyp-worker3         Ready  <none>         v1.36.4  172.26.0.2   …

NAME                TAINTS                                  EFFECT      CPU  MEM
fyp-control-plane   node-role.kubernetes.io/control-plane   NoSchedule  16   15916704Ki
fyp-worker          <none>                                              16   15916704Ki
fyp-worker2         <none>                                              16   15916704Ki
fyp-worker3         <none>                                              16   15916704Ki
```
Every node reports the whole VM's 16 CPUs and about 15.2 GiB, because kind nodes share the host. Workers carry the zone labels `ap-southeast-1a/b/c` (`kind-fyp.yaml`).

Placement today:
- **Control plane:** haproxy, pgbouncer, account, transaction, grafana, prometheus, coredns ×2 and local-path-provisioner.
- **Workers:** patroni-0 on worker2, patroni-1 on worker, patroni-2 on worker3; etcd-0/1/2 on worker3, worker2 and worker.

### 6.2 Helm releases

```
NAME           NAMESPACE   REVISION  STATUS    CHART                APP VERSION
data-layer     data        1         deployed  data-layer-0.1.0     17-4.1.5
db-routing     data        1         deployed  db-routing-0.1.0     haproxy-3.4.7_pgbouncer-1.26.1
observability  monitoring  1         deployed  observability-0.1.0  prom-3.13.2_graf-13.2.4
wallet         wallet      1         deployed  wallet-0.1.0         wallet-services-0.1.0-b38d8b3
```

### 6.3 Namespace `experiment`

- Labels: `app.kubernetes.io/part-of=fyp-predictive-failover` and `kubernetes.io/metadata.name=experiment`.
- Objects: only `configmap/kube-root-ca.crt` and `serviceaccount/default`. **No pods, PVCs, Secrets, ResourceQuota or LimitRange.**
- Created from `infra/manifests/namespace-experiment.yaml`, whose comment says "The load generator and experiment jobs (later steps) live in namespace "experiment"". It is kept outside every Helm chart (D79).

### 6.4 StorageClasses and PVCs

```
NAME      DEFAULT  PROVISIONER            RECLAIM  BINDING               EXPAND
standard  true     rancher.io/local-path  Delete   WaitForFirstConsumer  <none>
```
The only class is the default, with **`reclaimPolicy: Delete`** and `allowVolumeExpansion` unset. The PVCs are the 3 × etcd 1Gi, 3 × patroni 2Gi and prometheus 5Gi, all RWO on `standard`. **There are no PVCs in `experiment`.** local-path volumes are node-local directories, so a loadgen PVC binds to whichever node its first pod runs on: the control plane under the D173 placement.

### 6.5 Wallet Services and endpoints

```
NAME         TYPE       CLUSTER-IP     PORT(S)   SELECTOR
account      ClusterIP  10.96.147.102  8000/TCP  instance=wallet,name=account
transaction  ClusterIP  10.96.242.134  8000/TCP  instance=wallet,name=transaction

EndpointSlice      SVC          ADDR         READY  PORT
account-f6s2x      account      10.244.0.12  true   8000
transaction-5d92x  transaction  10.244.0.11  true   8000
```
Pods: `account-54745b6dbb-jbn8q` and `transaction-677b7f98bd-gdskp` are Running with 0 restarts on fyp-control-plane. `db-init-j5mk6` is Completed.

### 6.6 NetworkPolicy

```
$ kubectl get networkpolicy -A
No resources found
```

---

## 7. Reusable scripts

### 7.1 `infra/scripts/wallet-check.sh` (153 lines)

- **Modes:** `transfer`, `hold [SECONDS=90]` and `burst [RATE=5] [SECONDS=90]`. Arguments must match `^[1-9][0-9]*$`. The secret key is `writer-password` for transfer and burst and `reader-password` for hold.
- **Kubeconfig:** `KUBECONFIG` if set, otherwise `kind get kubeconfig --name fyp` into a `umask 077` temp dir. It prints the context.
- **Probe pod pattern:**
  1. `kubectl -n wallet get deploy transaction -o json`, then the image from `containers[0].image`, which must contain `@sha256:`.
  2. Pod name `wallet-check-<mode>-$(date +%H%M%S)-$RANDOM`.
  3. A `jq` strategic-merge override built from the Deployment's pod spec: `automountServiceAccountToken: false`, `enableServiceLinks: false`, its `nodeSelector`, `tolerations` and pod `securityContext`, and a container (matched by name = pod name) with its `securityContext` and `resources`.
  4. `password_line | kubectl run "$POD" -n experiment --image="$IMAGE" --restart=Never --rm -i --quiet --labels=app.kubernetes.io/name=wallet-check,app.kubernetes.io/part-of=fyp-predictive-failover --override-type=strategic --overrides="$(cat overrides.json)" --command -- python -I -c "$(cat "$PROGRAM")" "${ARGS[@]}"`
  - The password goes `kubectl get secret … -o go-template='{{index .data "KEY"}}' | base64 -d` → stdin. It is never an argument, an env var or a file.
  - Burst mode also compares `name uid restarts` of the services' pods before and after (criterion 5).
  - Cleanup: an EXIT trap deletes the pod, then the script checks that no `app.kubernetes.io/name=wallet-check` pod is left in `experiment`.
- **Image:** the probes run on the **wallet-services image**, which brings `httpx2` 2.13.1, `asyncpg` 0.32.0, `wallet_contract` 0.3.0 and Python 3.13.18.
- **`burst.py` timing:**
  - Monotonic only. `start = time.monotonic()`. The send schedule is `await asyncio.sleep(max(0, start + i/rate - time.monotonic()))`. Each request is its own asyncio task, so a slow reply never delays the next send.
  - `sent = monotonic - start`, and `latency = (monotonic after - t0) * 1000`.
  - httpx2 `AsyncClient(timeout=5.0, trust_env=False, transport=AsyncHTTPTransport(retries=0))`.
  - Seed accounts come from `random.Random(20261104)` shuffling 1..1000, two per request, distinct while `rate*seconds <= 500`.
  - The body is validated with `TransferCreate.model_validate` and sent with `X-Request-Id`.
  - Then a 5 s sleep, reconciliation of 500 / TIMEOUT / TRANSPORT results by id, before/after `count(*)` and `sum(balance)`, and criteria 1 to 4.
- **Wall-clock use:** none in `burst.py`, `hold.py` or `transfer.py` (`grep time\.` shows only `time.monotonic`). In `wallet-check.sh`, only `date +%H%M%S` in the pod name.

### 7.2 `infra/scripts/routing-check.sh steady` (270 lines total)

- `steady [SECONDS]`, **default 600 s**.
- It finds the first Running HAProxy pod (name and UID), sets `start=$(date -u +%FT%TZ)`, and reads `stats_table` through `kubectl get --raw /api/v1/namespaces/data/pods/<hp>:8404/proxy/stats;csv;norefresh`. Rows are the `patroni_primary` and `patroni_replicas` servers (not FRONTEND or BACKEND), with the columns **`status` (spaces→_), `chkfail`, `chkdown`, `lastchg`, `check_status`**.
- Then `sleep "$SECONDS"` (a host sleep), the HAProxy pod again (die "FAIL" if the UID changed), and the end table.
- **Verdict per server:**
  - FAIL if missing at start, `lastchg < SECONDS`, `chkdown` changed, `status` changed, or MAINT at either end.
  - A `chkfail` change is only a note.
- Then HAProxy log lines `--since-time=$start`. Any line matching `changed its IP|resolution|DNS|maintenance` fails the run.
- **It does not read `wretr`.** `wretr` was read by hand in P4-S1 Phase C2 (`docs/checkpoints/p4-s1-c.md:299,437`) and is not in any script.
- **Exit codes:**
  - 0 `RESULT: PASS`
  - 1 `RESULT: FAIL`, and every `die` (usage, bad SECONDS, no HAProxy pod, pod changed, no stats rows)
  - 130 on INT/TERM/HUP (the in-pod trap)
- Wall clock: `date -u` for `--since-time` and the printed times. The window length itself is `sleep`.

### 7.3 How the step 1 and step 4 switchovers were driven

- **Command, the same every time:** `kubectl -n data exec <RUNNER> -c patroni -- patronictl switchover --leader <LEADER> --candidate <CAND> --force`. Flags were checked with `--help` in P4-S1 C (`p4-s1-c.md:147`).
- **Runner:** the one Patroni pod that is neither the leader nor the candidate. For example P4-S1 C: runner `patroni-1`, `patroni-2 → patroni-0`. P4-S4 C check 5: runner `patroni-1`, `patroni-2 → patroni-0`.
- **Leader and candidate:**
  - Check 5 driver: `kubectl get --raw /api/v1/namespaces/data/pods/patroni-0:8008/proxy/cluster` (falls back to patroni-1), then `jq`. The leader has `role=="leader"`. The candidate is the **first** member with `role!="leader" and state=="streaming"`.
  - Check 4 driver: the candidate is the replica that the held connection was answering from (pod found from the first server address). It stops without a switchover if that is the leader.
- **Completion:** only `patronictl` returning. Its output contains `Successfully switched over to "<cand>"` and the after-topology, and the driver records `exit=$?` with timestamps. **No driver polls `/cluster` afterwards until the old leader is streaming again.** Each records `/cluster` once in an "after" section. In P4-S1 C, the after-table showed the old leader `stopped` at the moment `patronictl` returned.
- **Timing:** the drivers used the wall clock (`date +%s.%N` with `bc`, and `date -u +%H:%M:%S.%3N` timestamps). P4-S4 C §4.6 and the implementation notes record that this mis-stated check 5's "30 s" as about 27.3 s on the monotonic clock.
- **Where they are:** `docs/evidence/20261104-p4s4-c-driver-check4.sh` and `…-check5.sh`, which are **git-ignored** (`docs/evidence` is in `.gitignore`), plus the P4-S1 C inline commands. P4-S4 C §9 item 2 recommended a committed switchover with monotonic timing.
- **`infra/scripts/switchover.sh` does not exist** (`ls: cannot access`).

---

## 8. Clock status (D178)

### 8.1 `clockwatch.py`

- It exists only as `docs/evidence/20261104-p4s4-c-driver-clockwatch.py` (git-ignored, 16 lines). Every 0.25 s it compares `time.time() - time.monotonic()` with the previous sample and prints any change above 50 ms as a "step". At the end it prints the step count and the total drift. It runs on the WSL host with `python3 -I`. There is no committed copy.
- Latest saved output (`docs/evidence/20261104-152514-p4s4-c-check5-burst.clock.txt`, 4 Nov):
```
start 07:25:14Z, watching 140 s
07:25:42Z  wall clock stepped -0.510 s
07:25:46Z  wall clock stepped +3.259 s
07:26:15Z  wall clock stepped -0.532 s
07:26:19Z  wall clock stepped +3.239 s
07:26:48Z  wall clock stepped -0.511 s
07:26:51Z  wall clock stepped +3.237 s
07:27:21Z  wall clock stepped -0.510 s
07:27:41Z  wall clock stepped +4.626 s
steps: 8, total wall-clock drift vs monotonic: +12.299 s over 140 s
```

### 8.2 Run today (WSL host, same command, 120 s)

```
$ python3 -I docs/evidence/20261104-p4s4-c-driver-clockwatch.py 120      (system python 3.12.3)
start 12:47:29Z, watching 120 s
12:47:34Z  wall clock stepped +0.069 s (wall - monotonic now +0.069 s from start)
12:48:04Z  wall clock stepped +0.050 s (wall - monotonic now +0.119 s from start)
12:49:04Z  wall clock stepped +0.061 s (wall - monotonic now +0.162 s from start)
steps: 3, total wall-clock drift vs monotonic: +0.162 s over 120 s
```

- Steps seen: three, all **forward**, of **+0.069 s, +0.050 s and +0.061 s**.
- Intervals: about 30 s, then about 60 s. A step near 12:48:34 may have stayed under the 50 ms threshold.
- No backward steps.
- Total drift: +0.162 s in 120 s.

I only ran it on the host, as step 4 did, not inside a kind node or pod. I draw no conclusion about which clock is wrong.

---

## 9. Conflicts and surprises

**Statement 1: infra repository, image `fyp/loadgen`, chart `infra/charts/loadgen`, release `loadgen` in `experiment`, run volume in the chart (D122, D126).**
- No loadgen source, chart, workflow or values exist. `infra/charts/loadgen` is absent.
- ECR Public `fyp/loadgen` already exists (since 2026-10-30) and is empty, and the IAM push policy already lists it. `pin-image.sh` does not know it.
- **Register numbering:** in the repository, **D122** is cited only for the in-house *PgBouncer* image (`pgbouncer/Dockerfile`, `db-routing/values.yaml`, `pgbouncer-image.yml`). Nothing in the repository cites **D126**.
- **"Run volume in the chart":** no chart creates a standalone PVC. The only StorageClass is local-path with **`reclaimPolicy: Delete`**, and `helm uninstall loadgen` would delete a chart-owned PVC and its runs unless the PVC carries `helm.sh/resource-policy: keep` (no chart uses that today). local-path ignores size and is node-local.
- `namespace-experiment.yaml` says "load generator and experiment jobs" live there, which is consistent.

**Statement 2: in-cluster Services, never an ingress (D128).**
- There is no ingress controller or Ingress object in the cluster. `transaction` and `account` are ClusterIP on 8000. `burst.py` already uses `http://transaction.wallet.svc.cluster.local:8000/api/transfers`. No conflict. D128 is not cited anywhere in the repository.
- No NetworkPolicy exists, so nothing restricts `experiment` → `wallet` today.

**Statement 3: `runs/<run_id>/manifest.json` and `acks.jsonl` on a PVC (D111).**
- Nothing in the repository mentions `runs/`, `manifest.json`, `acks.jsonl` or D111.
- `experiment` has no PVC.
- The services chart sets `readOnlyRootFilesystem: true`. If loadgen copies that, its only writable path would be the PVC mount (plus any emptyDir).

**Statement 4: `wallet_contract` at `contract-v0.3.0` over SSH (D152), Python `==3.13.*` with `.python-version` (D155), `starlette==1.7.0` (D157).**
- It resolves over SSH from WSL with the user's key (§4).
- uv writes the git URL into `[tool.uv.sources]` with `rev = "contract-v0.3.0"`, not as a PEP 508 direct reference.
- The contract pins fastapi and pydantic but **not Starlette**. Without the constraint the resolver picks **starlette 1.10.0**, so the `starlette==1.7.0` pin is load-bearing.
- **D155:** in the repository it is cited only in `CC_Brief_P4_S4_Wallet.md:30` ("every exit check records the environment it ran in (D145, D155)"). That does not mention Python or `.python-version`. Either D155 covers both, or the number differs.
- D152 and D157 are not cited anywhere in the repository.
- **Patch skew:** uv here knows only up to **3.13.14**, while the wallet-services image runs **3.13.18**. `==3.13.*` admits both. The loadgen image's patch will depend on its base image or `uv python` choice.

**Statement 5: CI builds with the contract fetched through a BuildKit SSH mount with a read-only deploy key (D124).**
- No workflow uses an SSH mount, BuildKit secrets or any `secrets.*`. Only `vars.AWS_CI_ROLE_ARN` and `vars.AWS_ACCOUNT_ID` are used.
- I cannot see whether a deploy key or secret exists (no `gh`).
- **Register numbering:** in the repository, **D124** is cited for the **IAM records** (`infra/iam/README.md:5`: "so that the repository shows what CI is allowed to do (D124)"; `check-drift.sh:4`; `CC_Brief_P4_S1_Routing.md:178` "IAM records, `infra/iam/` (D124)"). It is not cited for an SSH mount or a deploy key.
- The existing build is a raw `docker buildx build` `run:` step, so an SSH mount is a CLI flag plus an agent step (§3.2).
- The filter's header still says "Patroni".
- The repository has no record of how the application repository builds `fyp/wallet-services` with the contract.

**Statement 6: `bootstrap-local.sh` installs releases only and stops on any state except absent or `deployed` (D102, D176).**
- The release handling matches: install-only, and `needs_install` stops on any other state.
- **But the script is not "releases only":** it also `kubectl apply`s `namespace-experiment.yaml` (step 7) and runs the three `create-*secret*.sh` scripts, which apply namespaces and create Secrets. That is idempotent, but it is not a Helm release.
- The P4-S4 context pass recorded an earlier header saying `helm upgrade --install` contradicted D102/D132. The current header says "only ever INSTALLED, never upgraded", which is consistent.

**Other surprises**
- **The clock changed:** today's host steps are about +0.05 to +0.07 s (forward only), not the −0.5 s / +3.25 s cycle recorded on 4 Nov. This is a different session of the same VM, after a cluster rebuild today. Only reported here (§8).
- `routing-check.sh steady` does not read `wretr`. The brief's list (`lastchg`, `chkdown`, `chkfail`, `wretr`) is one counter more than the script reads.
- `clockwatch.py`, `wait_forward_step.py` and both switchover drivers exist only in git-ignored `docs/evidence/`, so a fresh clone does not have them.
- `db-routing`'s Deployments lack `enableServiceLinks: false`, which only the wallet chart sets.
- The wallet `values-local.yaml` header still says "Skeleton created in P4-S4 Phase A … templates arrive in Phase B". That is stale but harmless.
- The services' CPU is requests only, with no CPU limit. A loadgen copying this has no CPU cap on the shared control-plane node, where haproxy, pgbouncer and both services also run.
- `infra/terraform/` is an empty directory.

---

## Questions before a brief is written

1. **OQ32 layout:** A (`infra/images/loadgen/` with source and Dockerfile), B (separate source and image folders, needing a filter change) or C (`infra/loadgen/` with both)?
2. **Image version source for the tag:** a Dockerfile `ARG LOADGEN_VERSION`, or `project.version` from `pyproject.toml`? What is the tag form, `<version>-<sha7>`?
3. **Deploy key:** has a read-only deploy key been added to the wallet-app repository, and what is the infra repository secret called? Without `gh` I cannot check. Should the GitHub host key be pinned in the workflow or fetched?
4. **Register numbers:** D124 (IAM records here vs. SSH mount in the plan), D155 (environment recording here vs. Python pin in the plan) and D122 (PgBouncer image here). Which entries are right, so that the brief and the code comments cite the correct numbers?
5. **Run volume lifetime:** should the chart's PVC carry `helm.sh/resource-policy: keep`, given local-path's `reclaimPolicy: Delete`? How are `runs/<run_id>/` files copied off the node-local volume, for example by a helper pod or `kubectl cp` from a pod on the control plane?
6. **Workload shape:** is the loadgen release a long-lived Deployment that is told to start a run, or a Job per run, or a chart holding only the PVC with each run as a `kubectl run` / Job? This decides the bootstrap wait step and whether `helm install` happens once or per run.
7. **Placement and resources:** should loadgen run on the control plane with the services under D173/D139, or on a worker? Does it get a CPU limit?
8. **Base Python patch:** should the loadgen image use the same `python:3.13-slim-trixie` base as wallet-services (3.13.18), or a uv-managed Python? Should `.python-version` say `3.13` or a full patch?
9. **`switchover.sh` (D179):** should it keep the "candidate = first streaming replica" rule and the "runner = the third pod" rule? Should completion be defined beyond `patronictl` returning, for example `/cluster` showing the new leader and the old leader `streaming`, and with what timeout? Does it read `wretr`?
10. **Clock (D178):** today's steps are small and forward-only. Should the brief still require a `clockwatch` record beside each D133 run? If so, should `clockwatch.py` be committed (it is git-ignored today), and run on the host, in a node, or in the loadgen pod?
11. **pin-image key:** what is the top-level values key for the loadgen image, `loadgen.image.digest` or something else? `pin-image.sh` needs a table row for it.
