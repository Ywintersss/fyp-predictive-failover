# P4-S4 Phase A checkpoint: hygiene, IAM, CI identity, image facts, pin

Written 2026-11-04. Branch `main`. The user pushed up to `91f3dcf`. The commits after that, and the tag `p4-s4-a-iam`, are local only.

## 1. Summary

Phase A prepared everything the `wallet` chart needs before it is written:

- the IAM records for the managed CI policy, with a rewritten drift check (D156, D171);
- a dispatch-only `oidc-claims` workflow (D174);
- the image facts read from inside the pinned image;
- the `pin-image.sh` row and the wallet values files, now pinned.

Results:

- `check-drift.sh` exits 0 against live AWS.
- This repository's CI token still carries the **repository-name** `sub` form, and it assumed the role on 4 Nov 2026. No trust policy change is needed.
- Every `WALLET_*` variable in the image matches brief Section 3.2.
- The wallet digest is pinned and equals Section 1's.

## 2. Commits

| Commit | Subject |
|---|---|
| `d08cece` | hygiene: P4-S4 brief and context pass; LF for *.tpl and *.md |
| `5960417` | iam: trust policy record matches the live role (wallet-app sub in the @id form, D171) |
| `a19e430` | iam: check-drift.sh for the managed policy (D156, D171); README rewrite |
| `208ee7d` | ci: oidc-claims workflow, dispatch only (D174) |
| `91f3dcf` | pin-image.sh: fyp/wallet-services -> wallet services.image.digest; wallet values skeleton (D175) |
| `6404fb7` | wallet: pin fyp/wallet-services 0.1.0-b38d8b3 (pin-image.sh) |
| `d366207` | iam: README records the oidc-claims result (D174) |
| (this report) | docs: P4-S4 Phase A checkpoint and implementation notes |

## 3. What changed, file by file

| File | Change |
|---|---|
| `.gitattributes` | Adds `*.tpl text eol=lf` and `*.md text eol=lf`. `git add --renormalize .` changed no file: every tracked file was already LF |
| `docs/briefs/CC_Brief_P4_S4_Wallet.md`, `docs/checkpoints/p4-s4-context.md` | Added unchanged |
| `infra/iam/github-oidc-trust.json` | The user's edit, committed byte for byte (SHA-256 `d2ee0e40…b736` before and after). The application repository's `sub` is now the `@id` form |
| `infra/iam/check-drift.sh` | Rewritten (§4.2). Mode stays 100755 |
| `infra/iam/README.md` | Rewritten: the managed policy and its ARN form, both `sub` strings and why they differ, the drift check's calls and exit codes, and the claims-workflow procedure. Then the 4 Nov claims result was added (`d366207`) |
| `.github/workflows/oidc-claims.yml` | New (§4.4) |
| `infra/scripts/pin-image.sh` | Table row `fyp/wallet-services\|public.ecr.aws/i6w7o2q3/fyp/wallet-services\|wallet\|services`. `fyp/patroni` is still absent |
| `infra/charts/wallet/values.yaml` | New. Only `services.image.repository`, `services.image.digest: ""`, `services.uid`/`gid` 10001, `services.resources`, `dbInit.resources` (50m and 128Mi requested, 256Mi memory limit, no CPU limit) and an empty `placement` |
| `infra/charts/wallet/values-local.yaml` | New, with `services.image.digest: ""` and the D173 control-plane placement. Then pinned by the user (`6404fb7`) |

## 4. Evidence

Evidence files are in `docs/evidence/` (git-ignored).

### 4.1 Item 1, hygiene

```
$ git add --renormalize . && git status --short
M  .gitattributes
M  infra/iam/github-oidc-trust.json        <- the user's pending edit, re-staged by --renormalize; unstaged again
?? docs/briefs/CC_Brief_P4_S4_Wallet.md
?? docs/checkpoints/p4-s4-context.md
$ git ls-files --eol docs/briefs/CC_Brief_P4_S4_Wallet.md docs/checkpoints/p4-s4-context.md
i/lf  w/lf  attr/text eol=lf  ...  (both)
```

### 4.2 Item 2, `check-drift.sh`

The checks, in order:

1. `sts get-caller-identity`.
2. `get-role` trust policy compared with its record.
3. `list-role-policies` must be empty.
4. `list-attached-role-policies` must list exactly the named policy.
5. `get-policy` for the default version, `list-policy-versions` for the count (printed), and `get-policy-version` compared with its record.

Every check runs even after an earlier one fails. Both sides go through the brief's filter (`jq -S` plus a sort of the `sub` list).

The filter was checked first on the live trust document, a string `sub`, and a statement with no condition. It sorted only the `sub` list and left the permission policy unchanged.

Stub `aws` on `PATH` (`20261104-142819-p4s4-a-check-drift-stub.txt`; the stub is included in the file). The no-drift case serves the `sub` list reversed and the condition keys reordered.

```
STUB_CASE=nodrift          exit=0
STUB_CASE=trust-drift      exit=1   (diff shows the extra sub value)
STUB_CASE=inline           exit=1   DRIFT: 1 inline polic(ies) on fyp-github-ci-ecr-public: ecr-public-push-fyp-patroni
STUB_CASE=two-attached     exit=1   DRIFT: attached policies ... are [ecr-public-push-fyp, AdministratorAccess]
STUB_CASE=unreadable-role  exit=2   three ERROR lines; the policy document was still compared
$ shellcheck infra/iam/check-drift.sh        # clean
```

Live, run twice: `20261104-142805-p4s4-a-check-drift-live.txt`, and after the claims run `20261104-143615-p4s4-a-check-drift-after-claims.txt`.

```
AWS identity: arn:aws:iam::149536466796:user/fyp-user
OK:    trust policy of fyp-github-ci-ecr-public matches github-oidc-trust.json
OK:    no inline policies on fyp-github-ci-ecr-public
OK:    exactly one attached policy: ecr-public-push-fyp
Policy ecr-public-push-fyp: default version v1, 1 version(s) stored (AWS keeps at most 5)
OK:    managed policy ecr-public-push-fyp v1 matches ecr-public-push-policy.json
No drift.
exit=0
```

### 4.3 Item 3, image facts

All run with `docker run --rm --network none`, image by digest (`20261104-142955-p4s4-a-image-facts.txt`).

```
$ docker run --rm --network none <image@digest> self-check
{"failed": [], "machine": "x86_64", "migrations": ["001_core.sql"], "ok": true, "python": "3.13.18", "uvloop_importable": false, "wallet_contract": "0.3.0"}
$ docker run --rm --network none <image@digest>
usage: wallet-services {account|transaction|db-init|self-check|query|notification}
```

**`WALLET_*` variables** (`wallet_services/settings.py`, the only module that reads the environment):

| Variable | Read by | Default |
|---|---|---|
| `WALLET_POOL_HOST`, `WALLET_POOL_PORT` | account, transaction | none (required) |
| `WALLET_PORT` | account, transaction | 8000 |
| `WALLET_WRITER_PASSWORD` | account, transaction, db-init | none |
| `WALLET_ACCOUNT_URL` | transaction only | none |
| `WALLET_INIT_HOST`, `WALLET_INIT_PORT`, `WALLET_SUPERUSER_PASSWORD`, `WALLET_OWNER_PASSWORD`, `WALLET_READER_PASSWORD` | db-init | none |

These are identical to brief Section 3.2, so item 3.3 needed no stop.
Ports must be ASCII digits in 1–65535. A missing value stops start-up, with a message that names the variable but never its value.
Constants fixed in the code: roles `wallet_owner`, `wallet_writer`, `wallet_reader`; database `wallet`; pool databases `wallet_rw`, `wallet_ro`.

**T1 request** (`wallet_contract.models.transactions.TransferCreate`, `model_json_schema()`):

- `additionalProperties: false`.
- Required: `id` (uuid; a client UUIDv4, the idempotency key), `from_account_id` (uuid), `to_account_id` (uuid), `amount`.
- `amount` is a string matching `^(0|[1-9][0-9]{0,14})(\.[0-9]{1,2})?$`, so RM 1.00 is sent as `"1.00"`.
- Optional: `reference` (string of at most 140 characters, or null).

**`init.completed` attributes** (`wallet_services/dbinit/__init__.py:36–38, 74`): `roles_created`, `passwords_set`, `settings_changed`, `database_created`, `database_fixes`, `migrations_applied`, `accounts_inserted`.
A failure emits `init.failed` with `step`, `exception` and `sqlstate`.
db-init connects with `timeout=2`, `statement_cache_size=0`, first as `postgres` to database `postgres`, and refuses if `pg_is_in_recovery()` is true.

**Libraries:**

- `httpx2`: import name `httpx2`, version 2.13.1 (dist and `__version__`).
- `asyncpg`: 0.32.0.

**Seed IDs:**

- `seed_account_id(1)` = `b26e716d-611b-5249-80e3-ef020da47b16`
- `seed_account_id(1000)` = `584ec786-7bec-5d9a-8f43-9d79694ad5b6`
- `seed_account_id(0)` and `seed_account_id(1001)` raise `ValueError`.

### 4.4 Item 4, `oidc-claims.yml`

- `workflow_dispatch` only, top-level `permissions: {}`, job `claims` on `ubuntu-24.04` with `contents: read` and `id-token: write`.
- Step 1 fetches the token from `$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com`, masks it, decodes the payload (base64url to base64, padded) and prints only the eight brief claims, also to the step summary.
- Step 2 is `configure-aws-credentials@e1253824…` (v6.3.0) with `continue-on-error: true`.
- Step 3 prints the outcome and, on success, the caller ARN.
- There is no `set -x` string anywhere in the file.

Checks:

- `actionlint` is not installed.
- The YAML parses with PyYAML 6.0.1.
- Both `run` blocks are `shellcheck` clean.
- The decoding was tested locally on a fake JWT whose payload needed both the `-_` swap and padding.

**Run on `main` by the user** (`20261104-143624-p4s4-a-oidc-claims-run.txt`):

```
"sub": "repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main"
"aud": "sts.amazonaws.com"
"repository_id": "1286404539", "repository_owner_id": "115452231"
"ref": "refs/heads/main"
"job_workflow_ref": "Ywintersss/fyp-predictive-failover/.github/workflows/oidc-claims.yml@refs/heads/main"
Caller: arn:aws:sts::149536466796:assumed-role/fyp-github-ci-ecr-public/oidc-claims-41786355146
```

This repository's `sub` is the **repository-name form**, and the role was assumed (the `Caller` line is printed only on success).
The owner ID 115452231 is the same number as in the application repository's `@id` value. The two repositories, under the same owner, receive different forms.

### 4.5 Item 5 and item 7.1, pin preparation and the pin

The skeleton has the shape `db-routing/values-local.yaml` had before its first pin (`8283ca7`): a bare `digest: ""` under `image:`, with no comment lines.
Before the user's run, `pin-image.sh`'s awk program was lifted verbatim and run on a scratch copy. It replaced only the digest line and inserted the two comment lines, and a second pass replaced those three lines instead of stacking new ones. `pin-image.sh` itself was not run by me (rule 4).

The user's pin (committed as `6404fb7`):

```
@@ -6,7 +6,9 @@
 services:
   image:
-    digest: ""
+    # public.ecr.aws/i6w7o2q3/fyp/wallet-services:0.1.0-b38d8b3, index lists linux/amd64 + linux/arm64.
+    # Checked with `docker buildx imagetools inspect` on 4 Nov 2026.
+    digest: sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93
```

`git diff --numstat` gives `3 1`: nothing else changed. The digest equals brief Section 1's.

## 5. Environment pinned

- **Tools:** helm v4.2.2, kubectl v1.36.2 (server v1.36.4), kind v0.33.0, kubeconform v0.7.0, shellcheck 0.9.0, docker 29.1.3 with buildx v0.30.1-desktop.1, aws-cli 2.35.15, jq 1.7. Not installed: `yq`, `gh`, `python3.13`, `actionlint`.
- **Nodes:** `fyp-control-plane`, `fyp-worker`, `fyp-worker2`, `fyp-worker3`, **all amd64**. The arm64 manifest of the wallet image is not exercised anywhere in this phase.
- **Image:** `public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93`, revision label `b38d8b30…`. The local `docker run`s used the amd64 manifest.
- **Releases** (context `kind-fyp`): `data-layer` rev 1, `db-routing` rev 1, `observability` rev 1, all `deployed`. No `wallet` release. Namespace `wallet` holds only the Secret.

## 6. Deviations from the brief

1. **Brief 3.1 lists four subcommands. The image has six:** `query` and `notification` too (`STEP_6_COMMANDS` in `cli.py`). This has no effect on step 4.
2. **Brief 5.2 says the awk "replaces exactly the two comment lines and the digest line".** The pre-pin shape it points to has no comment lines, so the first pin inserts two lines and replaces one, exactly as `db-routing`'s first pin did. A later re-pin replaces all three.
3. **`check-drift.sh`, choices the brief did not fix:**
   - Exit 2 wins over 1 when both apply, because a partial read cannot prove there is no drift.
   - If the named policy is not attached, the script still compares its document, using the ARN `arn:aws:iam::<caller account>:policy/<name>`, so the document check runs whatever happened before it.
4. **`oidc-claims.yml` also passes `allowed-account-ids: ${{ vars.AWS_ACCOUNT_ID }}` and `role-session-name: oidc-claims-<run_id>`**, copied from the image workflows. It writes the claims and the outcome to the step summary too. Unlike the image workflows, it has no main-only guard, so a run on another branch still shows that branch's claims (and AWS refuses it).
5. **`git add --renormalize .` also re-staged the user's pending `github-oidc-trust.json` edit.** I unstaged it so the hygiene commit held only the hygiene files, and committed it on its own in `5960417`.
6. **The `values.yaml` header about a changed Secret** (brief Phase B item 1.5) is not written yet. It belongs with the templates in Phase B.

## 7. Decisions needed from the user

None.

## 8. Open items and next step

- **The role's `RoleLastUsed`** read `2026-11-03T17:37:39Z`, `us-west-2` a few minutes after today's successful assume. That field lags and is not evidence for or against a given run. The claims run itself is the evidence.
- **Unpushed:** `6404fb7`, `d366207`, this report's commit, and the tag `p4-s4-a-iam`.
- **Next:** Phase B (the chart, bootstrap D176, `wallet-check.sh`, first install on the current cluster), after your go-ahead.
