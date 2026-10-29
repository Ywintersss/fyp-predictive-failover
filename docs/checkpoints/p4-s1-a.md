# P4-S1 Phase A checkpoint: secrets, image, IAM records, pinning script

Written 2026-10-29. Branch `main`, local only (nothing pushed). The tag `p4-s1-a-image` is created after approval.

## 1. Summary

Phase A built everything that has to exist before the `db-routing` chart:

- the `wallet` and `experiment` namespace manifests, and a script that creates the two credential Secrets so they always agree
- the in-house PgBouncer 1.26.1 image and its CI workflow
- IAM records for the whole services phase, with a read-only drift check
- `pin-image.sh`, the only writer of image digests into values files

A separate commit holds the repository hygiene changes. The kind cluster was bootstrapped fresh and is healthy. The leader is `patroni-2`.

## 2. Files

| Commit | File | Purpose |
|---|---|---|
| `aea97d2` | `.github/scripts/image-change-filter.sh` | Mode 100755. The "Try it locally" comment now names `.github/scripts/`. Logic unchanged |
| `aea97d2` | `infra/scripts/bootstrap-local.sh` | Mode 100755 (no content change) |
| `aea97d2` | `infra/scripts/bootstrap-local.sh:Zone.Identifier` | Deleted (Windows download marker) |
| `aea97d2` | `.gitignore` | Ignores `*:Zone.Identifier` |
| `aea97d2` | `.gitattributes` | LF for `*.cfg *.ini *.conf Dockerfile *.yaml *.yml *.json` |
| `ad33bd7` | `docs/briefs/CC_Brief_P4_S1_Routing.md`, `docs/checkpoints/p4-s1-context.md` | The brief and the context pass |
| `37f8e91` | `infra/manifests/namespace-wallet.yaml` | Namespace `wallet`, outside every chart (D79) |
| `37f8e91` | `infra/manifests/namespace-experiment.yaml` | Namespace `experiment`, outside every chart (D79) |
| `37f8e91` | `infra/scripts/create-wallet-secrets.sh` | Creates `data/pgbouncer-auth` and `wallet/wallet-db-credentials` (D127) |
| `964dbe7`, `3f69a48` | `infra/images/pgbouncer/Dockerfile` | PgBouncer 1.26.1 from apt.postgresql.org on `debian:trixie-slim` by digest, with version and uid gates |
| `964dbe7` | `infra/images/pgbouncer/entrypoint.sh` | `exec pgbouncer "$PGBOUNCER_CONFIG"`, so PgBouncer is PID 1 |
| `964dbe7` | `.github/workflows/pgbouncer-image.yml` | Multi-arch build and push through OIDC, same structure and action SHAs as the Patroni workflow |
| `b349d43` | `infra/iam/ecr-public-push-policy.json` | Push statement `PushAndCheckFypServicesImages` covering 4 repositories, same 6 actions |
| `b349d43` | `infra/iam/github-oidc-trust.json` | `sub` lists this repository's `main` and wallet-app's `main` |
| `b349d43` | `infra/iam/check-drift.sh` | Read-only diff of the live role and inline policy against the records |
| `b349d43` | `infra/iam/README.md` | What each file is, the names in AWS, how to run the drift check, the `sub` troubleshooting note |
| `8283ca7` | `infra/scripts/pin-image.sh` | Pins an index digest into a fixed chart/key table (D131) |
| `8283ca7` | `infra/charts/db-routing/values-local.yaml` | Skeleton holding only the two empty `image.digest` keys (see §6) |
| (this commit) | `docs/implementation-notes.md` | The new append-only log |
| (this commit) | `docs/checkpoints/p4-s1-a.md` | This report |

Script modes after this phase: every file under `infra/scripts/` and `.github/scripts/`, plus `infra/iam/check-drift.sh`, is `100755`. Before the hygiene commit, `image-change-filter.sh` and `bootstrap-local.sh` were `100644`, and `create-secrets.sh`, `create-grafana-secret.sh` and `gate-snapshot.sh` were already `100755`. No file under `infra/images/patroni/` changed.

## 3. Objects explained

| Object | What it is | AWS comparison | Verify |
|---|---|---|---|
| Namespace `wallet` | A named partition of the cluster for the wallet services. Names, RBAC and quotas are scoped to it | Roughly a separate VPC/account boundary for naming, but not for network isolation | `kubectl get ns wallet --show-labels` |
| Namespace `experiment` | The same, for the load generator and experiment jobs in later steps | As above | `kubectl get ns experiment` |
| Secret `data/pgbouncer-auth` | One key, `userlist.txt`: PgBouncer's `auth_file` with `wallet_writer`, `wallet_reader` and `pgbouncer_stats`. Mounted into PgBouncer in Phase B | A Secrets Manager secret read by one service | `kubectl -n data get secret pgbouncer-auth -o jsonpath='{.data}' \| jq 'keys'` |
| Secret `wallet/wallet-db-credentials` | Four keys: `owner-password`, `writer-password`, `reader-password`, `superuser-password`. Read later by the wallet services and db-init | A Secrets Manager secret, here with a copy of the master password | `kubectl -n wallet get secret wallet-db-credentials -o jsonpath='{.data}' \| jq 'keys'` |
| Image `fyp/pgbouncer` (not yet pushed) | An OCI image index with linux/amd64 and linux/arm64 | An ECR Public repository | After CI: `docker buildx imagetools inspect public.ecr.aws/i6w7o2q3/fyp/pgbouncer:<tag>` |

No HAProxy objects exist yet. They come in Phase B.

## 4. Evidence

### 4.1 Tools (§4a item 2)

```
shellcheck 0.9.0           (user installed, Ubuntu archive)
kubeconform v0.7.0         (user installed, GitHub release)
docker buildx v0.30.1-desktop.1   (already present: the engine is now Docker Desktop)
helm v4.2.2, kind v0.33.0, jq 1.7, aws-cli 2.35.15
```

### 4.2 Cluster health after bootstrap (§4a item 1)

Full output is in `docs/evidence/20261029-163121-bootstrap.txt` and `docs/evidence/20261029-163138-p4s1-phase-a-start.txt`.

```
## kubectl get ns
data, default, kube-node-lease, kube-public, kube-system, local-path-storage, monitoring   (all Active)

## pods,svc -n data
pod/etcd-0      1/1 Running 0  10.244.1.3  fyp-worker3
pod/etcd-1      1/1 Running 0  10.244.2.4  fyp-worker
pod/etcd-2      1/1 Running 0  10.244.4.3  fyp-worker2
pod/patroni-0   1/1 Running 0  10.244.2.5  fyp-worker
pod/patroni-1   1/1 Running 0  10.244.4.5  fyp-worker2
pod/patroni-2   1/1 Running 0  10.244.1.5  fyp-worker3
service/etcd      ClusterIP None  2379/TCP,2380/TCP,2381/TCP
service/patroni   ClusterIP None  5432/TCP,8008/TCP

## patronictl list
patroni-0 Replica streaming TL1 lag 0 | patroni-1 Replica streaming TL1 lag 0 | patroni-2 Leader running TL1

## Secret names
data/patroni-credentials, data/sh.helm.release.v1.data-layer.v1,
monitoring/grafana-admin, monitoring/sh.helm.release.v1.observability.v1, kube-system/bootstrap-token-abcdef

## helm list -A
data-layer     data        rev 1  deployed  data-layer-0.1.0     17-4.1.5
observability  monitoring  rev 1  deployed  observability-0.1.0  prom-3.13.2_graf-13.2.4

## nodes, zones, taints
fyp-control-plane  <none>           node-role.kubernetes.io/control-plane:NoSchedule
fyp-worker         ap-southeast-1a  <none>
fyp-worker2        ap-southeast-1b  <none>
fyp-worker3        ap-southeast-1c  <none>
```

There are no name collisions: nothing called `haproxy`, `pgbouncer`, `db-routing` or `wallet*` existed in the cluster or the repository.

### 4.3 `create-wallet-secrets.sh` (shellcheck clean)

Passwords are never printed. In the comparisons below, `fp` shows the first 8 hex characters of each password's SHA-256.

```
=== first run
Kubernetes context: kind-fyp
namespace/wallet created
  owner: generated   writer: generated   reader: generated   stats: generated
Secret data/pgbouncer-auth: created.
Secret wallet/wallet-db-credentials: created.

=== second run (no change)
namespace/wallet unchanged
  owner: reused from wallet/wallet-db-credentials
  writer/reader/stats: reused from data/pgbouncer-auth
Secret data/pgbouncer-auth: unchanged.
Secret wallet/wallet-db-credentials: unchanged.
Nothing missing; no write made to the API server.
  -> resourceVersions 1326 / 1329 identical before and after; annotations empty (no last-applied)

userlist.txt shape:
"wallet_writer" "<48 hex>"
"wallet_reader" "<48 hex>"
"pgbouncer_stats" "<48 hex>"

before : writer(pgb)=94899b44 reader(pgb)=6274f96c stats=26c518f9 | owner=dfa8235f writer(w)=94899b44 reader(w)=6274f96c super(w)=7b820e95

=== delete data/pgbouncer-auth, rerun
  owner/writer/reader: reused from wallet/wallet-db-credentials   stats: generated
Secret data/pgbouncer-auth: created.   Secret wallet/wallet-db-credentials: unchanged.
after  : writer(pgb)=94899b44 reader(pgb)=6274f96c stats=95765966 | owner=dfa8235f ...   (writer/reader reused)

=== delete wallet/wallet-db-credentials, rerun
  owner: generated   writer/reader/stats: reused from data/pgbouncer-auth
Secret data/pgbouncer-auth: unchanged.   Secret wallet/wallet-db-credentials: created.
after  : writer(w)=94899b44 reader(w)=6274f96c super(w)=7b820e95 owner=a55e8bb9   (writer/reader reused)

=== stale superuser copy (wallet copy overwritten with a random value), rerun
Secret wallet/wallet-db-credentials: updated.      super(w) back to 7b820e95 (= patroni-credentials)

=== conflict (wallet writer-password changed), rerun
CONFLICT: wallet_writer differs between pgbouncer-auth and wallet-db-credentials.
Nothing written. Decide which value is right, fix or delete the wrong Secret, and rerun.   exit 1
(original restored, then rerun: both unchanged, no write)
```

`patroni-credentials` was only read, never written.

### 4.4 PgBouncer image (local build, not pushed)

```
docker buildx build --platform linux/amd64 --load -t fyp-pgbouncer:local infra/images/pgbouncer   -> OK
docker buildx build --platform linux/arm64 infra/images/pgbouncer   (QEMU, not loaded)           -> OK, both gates passed

$ docker run --rm fyp-pgbouncer:local pgbouncer --version
PgBouncer 1.26.1
libevent 2.1.13-stable / adns: c-ares 1.34.5 / tls: OpenSSL 3.5.7 / systemd: yes
$ docker run --rm fyp-pgbouncer:local cat /opt/pgbouncer/VERSION
1.26.1-1.pgdg13+1
$ docker run --rm fyp-pgbouncer:local id
uid=100(postgres) gid=102(postgres) groups=102(postgres),101(ssl-cert)
$ docker run --rm fyp-pgbouncer:local          # no config mounted
pgbouncer-entrypoint: config not found at /etc/pgbouncer/pgbouncer.ini   (exit 1)
apt source: https://apt.postgresql.org/pub/repos/apt trixie-pgdg main, Signed-By postgresql-common's keyring
image size about 200 MB; no curl or gpg in the image
```

**User and uid for the chart:** user `postgres`, uid **100**, gid **102**. The Debian package (through `postgresql-common`) creates it as a dynamic system user, so the Dockerfile fails the build if the ids ever differ.

**Base:** `public.ecr.aws/docker/library/debian:trixie-slim@sha256:f6b08b09a05725f9431502d3b5714f5c4576e82c1a84fa1debe0c24a7e0c3ec4`. That is the same index digest as Docker Hub's `debian:trixie-slim` on 29 Oct 2026, and it lists linux/amd64 and linux/arm64.

### 4.5 Workflow and change filter

```
pgbouncer-image.yml parses; jobs: decide (contents: read), build (contents: read, id-token: write)
action pins identical to patroni-image.yml (checkout v5.1.0, configure-aws-credentials v6.3.0,
setup-qemu v4.4.0, setup-buildx v4.4.1)

$ .github/scripts/image-change-filter.sh HEAD~3 HEAD infra/images/pgbouncer
real: infra/images/pgbouncer/Dockerfile (status A)
real: infra/images/pgbouncer/entrypoint.sh (status A)
build

$ .github/scripts/image-change-filter.sh bed36d1 HEAD infra/images/patroni     # every commit this phase
no net change under infra/images/patroni between the two commits
skip
```

The Patroni workflow's `paths:` trigger doesn't fire on this push either.

`.gitattributes` renormalisation was checked against a throwaway copy of the index. No tracked file changes.

### 4.6 IAM

- Both JSON files pass `jq`.
- `check-drift.sh` passes `shellcheck`. It was **not run**, because the brief says it runs only on request.
- The permission policy diff is: `Sid` `PushAndCheckFypPatroniOnly` becomes `PushAndCheckFypServicesImages`, and `Resource` changes from one ARN to a list of four (`fyp/patroni`, `fyp/pgbouncer`, `fyp/wallet-services`, `fyp/loadgen`). The actions are unchanged, and there is no delete action.
- The trust policy diff is that `sub` becomes a list of two values. `aud` is unchanged.

### 4.7 `pin-image.sh` (shellcheck clean)

The real registry was used with `--dry-run` against the real repository. The edit logic was tested in a throwaway git repository under the scratchpad.

```
$ infra/scripts/pin-image.sh --dry-run haproxy 3.4.7          # real repo
public.ecr.aws/docker/library/haproxy:3.4.7
  index digest sha256:c36e0dc11940da71f6b6c4fb264d6d4c56f28823ad339c05c9447fe90619bc74, lists linux/amd64 + linux/arm64
--- a/infra/charts/db-routing/values-local.yaml
+++ b/infra/charts/db-routing/values-local.yaml
 haproxy:
   image:
-    digest: ""
+    # public.ecr.aws/docker/library/haproxy:3.4.7, index lists linux/amd64 + linux/arm64.
+    # Checked with `docker buildx imagetools inspect` on 29 Oct 2026.
+    digest: sha256:c36e0dc11940da71f6b6c4fb264d6d4c56f28823ad339c05c9447fe90619bc74
(dry run) infra/charts/db-routing/values-local.yaml not written.     (file byte-identical afterwards)

scratch repo tests:
- existing two comment lines + a human comment above them -> both pin lines rewritten, the human comment kept,
  trailing whitespace on another line kept, every line outside the block byte-identical
- rerun on the same day -> "No change"
- a key with no comment lines -> both lines inserted; a sibling `digest:` outside `image:` untouched
- fyp/patroni -> "Refusing: fyp/patroni is not in this script's table."
- a single-platform index (old laptop tag fyp/patroni:17-4.1.5-e9ed956, mapped only inside the scratch copy)
  -> "Refusing: the index ... does not list linux/arm64 (D75)."  exit 1
- a tag that doesn't exist (fyp/pgbouncer:1.26.1-0000000) -> "not found", exit 1
```

HAProxy mirror check (§3.4): `public.ecr.aws/docker/library/haproxy:3.4.7` exists, and its index lists linux/amd64 and linux/arm64/v8, among others. **The ECR Public mirror is used**, so the Docker Hub fallback is not needed.

## 5. Choices this brief did not fix

Each one is recorded in `docs/implementation-notes.md`, including the correction to choice 5.

1. **Secret updates** use `kubectl create --dry-run=client -o yaml | kubectl replace -f -`. The alternative was `kubectl apply`, which the brief rules out, or patch with the data in argv, which leaks it. Only the data is compared, as sorted `key base64` lines.
2. **Conflicting values in the two Secrets** stop the script with no write. The alternative was letting one side win. Picking silently could break logins once the roles exist.
3. **`pgbouncer_stats` and `owner-password` each live in only one Secret.** Deleting that Secret regenerates them. That's fine before db-init, and the script header warns about it for afterwards.
4. **The base image comes from the ECR Public mirror, not Docker Hub.** It has the same digest, and it avoids the pull limit in CI (the D71 reasoning).
5. **The PGDG repository is set up with `postgresql-common`'s `apt.postgresql.org.sh` and its bundled keyring.** I first wrote a separate stage that fetched the key and checked its fingerprint (commit `964dbe7`), then replaced it in `3f69a48`. The script is the documented method, `postgresql-common` is a hard dependency anyway, and trust comes from Debian's archive.
6. **A uid/gid gate (100:102) in the build**, rather than pre-creating the user with chosen ids. This keeps what the package creates, as the brief asks, while making it impossible for the chart's ids to drift.
7. **The package's sample `pgbouncer.ini` is removed**, so a missing ConfigMap fails loudly.
8. **The smoke test** compares the first line of `--version` exactly, and checks that the `VERSION` file starts with `1.26.1-`, because the package version is `1.26.1-1.pgdg13+1`.
9. **`.gitattributes` also covers `*.yml` and `*.json`.** You agreed to this.
10. **`pin-image.sh` reads the digest from `--format '{{json .Manifest}}'`**, because this buildx ignores `{{.Manifest.Digest}}`. It also checks that the raw index hashes to that digest. It uses `jq`; only `gh` and `yq` are excluded.
11. **`pin-image.sh` accepts an alias or the full repository name.** The comment line always shows the full name.
12. **`check-drift.sh` also calls `sts get-caller-identity`**, which is read-only, to show which identity it reads as. Exit status 0 means no drift, 1 means drift, and 2 means it could not read the role.

## 6. Deviations from this brief

1. **`infra/charts/db-routing/values-local.yaml` was created in Phase A**, as a skeleton with only `haproxy.image.digest: ""` and `pgbouncer.image.digest: ""`. The Phase A checkpoint has you run `pin-image.sh` before Phase B, and Phase B's entry condition is "both digests pinned in values-local.yaml". But the brief creates that file only in Phase B, and `pin-image.sh` refuses to write into a missing file. Phase B adds the placement block to the same file.

## 7. Open questions for the user

1. **Do you approve the skeleton values file (§6)?** The alternative is to have `pin-image.sh` create the file, but that's more logic in a script meant to edit only one block.
2. **Image size is about 200 MB.** `pgbouncer`'s hard dependency on `postgresql-common` pulls in Perl, ssl-cert and similar packages. Getting rid of them would mean installing with `dpkg --force-depends` or building from source, and I'd advise against both. Is 200 MB acceptable?
3. **Should the `p4-s1-a-image` tag go on the commit that holds this report?** I plan to put it there once you approve.

## 8. Next manual steps for the user, in order

1. **Create the three ECR Public repositories** (us-east-1 only, with your normal admin credentials):
   ```bash
   for r in fyp/pgbouncer fyp/wallet-services fyp/loadgen; do
     aws ecr-public create-repository --region us-east-1 --repository-name "$r"
   done
   aws ecr-public describe-repositories --region us-east-1 --query 'repositories[].repositoryUri' --output table
   ```
2. **Optional, before the console change:** see the current live state. The expected diff is exactly the change listed in §4.6.
   ```bash
   infra/iam/check-drift.sh fyp-github-ci-ecr-public ecr-public-push-fyp-patroni
   ```
3. **IAM console**, role `fyp-github-ci-ecr-public`:
   1. Under **Trust relationships**, choose **Edit trust policy**, paste `infra/iam/github-oidc-trust.json`, and choose **Update policy**.
   2. Under **Permissions**, choose **Add permissions**, then **Create inline policy**, then **JSON**. Paste `infra/iam/ecr-public-push-policy.json`, name it **`ecr-public-push-fyp`**, and create it.
   3. Under **Permissions**, select the old inline policy **`ecr-public-push-fyp-patroni`** and choose **Remove**. This create-then-delete is the rename.
   4. Check:
      ```bash
      infra/iam/check-drift.sh        # expect "No drift." and exit 0
      ```
4. **Push `main`.** Only the PgBouncer workflow starts, because no Patroni path changed. Watch it at <https://github.com/Ywintersss/fyp-predictive-failover/actions/workflows/pgbouncer-image.yml>. The run summary gives the tag (`1.26.1-<sha7>`) and the index digest.
   ```bash
   git push origin main
   ```
5. **Pin both images**, or tell me to do it:
   ```bash
   infra/scripts/pin-image.sh fyp/pgbouncer 1.26.1-<sha7 from the run summary>
   infra/scripts/pin-image.sh haproxy 3.4.7
   git diff infra/charts/db-routing/values-local.yaml
   ```
   Then tell me to start Phase B.
