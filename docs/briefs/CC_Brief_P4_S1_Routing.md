# Claude Code brief: phase 4, step 1, the routing layer

Repository: `fyp-predictive-failover` (infrastructure), cloned at `~/projects/fyp-predictive-failover` in WSL2 Ubuntu.
Written 29 October 2026 in project chat 14. Final tag for this step: `p4-s1-routing`.

This file lives at `docs/briefs/CC_Brief_P4_S1_Routing.md` in the repository. It was corrected against the context pass in `docs/checkpoints/p4-s1-context.md` (29 Oct 2026, HEAD `bed36d1`).

Read this whole brief before you change anything. Where the brief is silent, ask the user rather than guess. Where the brief and the repository disagree, stop and report it.

Note on repository names: this repository is `Ywintersss/fyp-predictive-failover`. The application repository, which builds the wallet services in later steps, is a separate private repository, `Ywintersss/fyp-predictive-failover-wallet-app`. You never work in it, but the IAM trust policy (Phase A, item 6) must name it.

---

## 1. What you are building and why

The project measures how long a replicated PostgreSQL cluster takes to recover after its primary fails, as seen by the application. Three Patroni pods run PostgreSQL 17 in namespace `data` on a local kind cluster. Patroni keeps its leader lock in etcd, and on a failover or switchover it promotes a replica.

The wallet services (built in later steps, in another repository) must always reach the current primary for writes and a replica for reads, without reconnect logic of their own. This step builds the layer that gives them that:

```
service --> PgBouncer :6432 --wallet_rw--> HAProxy :5000 --(GET /primary = 200)--> current primary :5432
                            --wallet_ro--> HAProxy :5001 --(GET /replica = 200)--> replicas :5432
```

- **HAProxy** health-checks each Patroni pod's REST API on port 8008. `/primary` answers 200 only on the pod holding the leader lock, so the write port follows the leader. `/replica` answers 200 on a running replica.
- **PgBouncer** pools the services' connections in transaction mode and connects only to HAProxy, never directly to a Patroni pod.

Everything here sits inside the measured recovery interval, so several settings that look like tuning are fixed by the research design. Do not change any value in Section 3 without asking.

Out of scope for this step: any wallet service code, the `wallet` and `loadgen` charts, the ingress controller, Prometheus scrape jobs for the new components (step 6), a PgBouncer metrics exporter, and anything on EKS or Terraform.

---

## 2. Hard rules

1. **Never upgrade, uninstall or re-render-and-apply the `data-layer` release.** A change to its templates restarts the Patroni pods one by one and causes a failover. Do not edit anything under `infra/charts/data-layer/`. That includes the two known inconsistencies in its `values-local.yaml`: the stale `helm upgrade --install` comment, and the `tag:` field, which still names the old laptop build while the digest is the current one. The user fixes those separately.
2. Do not upgrade or uninstall `observability` in this step.
3. Never delete or edit the Secrets `patroni-credentials` (namespace `data`) or `grafana-admin` (namespace `monitoring`), any PersistentVolumeClaim, or the kind cluster. Never run `kind delete cluster`, `docker pause` or `docker stop` on a kind node.
4. No secret may appear in a chart, an image, a git commit, a log line, a command-line argument or shell history. Generated passwords pass through files created with `umask 077` and removed on exit, following `infra/scripts/create-secrets.sh`.
5. Never write an image digest into a values file by hand. Digests are written only by `infra/scripts/pin-image.sh`, and only when the user asks for it.
6. Do not push to the remote and do not merge to `main`. Commit locally. The user reviews and pushes, because a push to `main` starts CI.
7. Do not change what the Patroni image workflow does. If you refactor shared CI helpers, the Patroni workflow must make the same build-or-skip decision for the same input as before (see Phase A, item 5).
8. No retries anywhere on the write path. Do not add retry loops, `option redispatch`, `retries` above the default, or anything else that turns a failed write into a slow success. The research measures failed writes.
9. Before every `patronictl switchover`, ask the user and wait for a yes.
10. Every image must offer `linux/amd64` and `linux/arm64`, and every chart deploys images by index digest only.

---

## 3. Values fixed by the decision register

You do not have the register. These are the values it fixes for this step. Cite the decision number in comments where a value comes from one.

### 3.1 Routing design (D105)

| Item | Value |
|---|---|
| PgBouncer databases | `wallet_rw` for writes, `wallet_ro` for reads, both with real database name `wallet` |
| PgBouncer upstream | HAProxy's Service only, never a Patroni pod |
| HAProxy write port | 5000. Backend checks `GET /primary` on port 8008, expects 200 |
| HAProxy read port | 5001. Backend checks `GET /replica` on port 8008, expects 200. No lag filter |
| Write backend | `on-marked-down shutdown-sessions`, so HAProxy closes every session to a pod as soon as it is marked down |
| Backend servers | `patroni-0`, `patroni-1`, `patroni-2` at `patroni-N.patroni.data.svc.cluster.local:5432`, checked on port 8008 |

### 3.2 Timeouts (D106, and the two proposed in 3.4)

| Setting | Value | Why it is fixed |
|---|---|---|
| PgBouncer `server_login_retry` | 1 s | The default of 15 s would put a 15 s wait inside a measured recovery after one failed login |
| PgBouncer `query_wait_timeout` | 2 s | The default of 120 s would queue writes while no database is reachable, hiding failed writes |
| HAProxy `timeout client` | 30m | PgBouncer keeps server connections open for long periods; short idle timeouts would cut them at steady state |
| HAProxy `timeout server` | 30m | Same reason |

### 3.3 Health checks (OQ50, decided 29 Oct 2026)

| Setting | Value |
|---|---|
| `inter` | 1s |
| `fall` | 2 |
| `rise` | 1 |
| `timeout check` | 1s |

Apply them to every server in both backends, for example through `default-server`. `rise 1` is safe because only the leader-lock holder answers 200 on `/primary`. These values put up to about 1 s of delay inside every recovery, in both experiment arms. Comment the HAProxy config to that effect.

### 3.4 Proposed in chat 14, confirmed by the user on 29 Oct 2026

| Item | Value | Reason |
|---|---|---|
| HAProxy `timeout connect` | 2s | Matches the 2 s database connect timeout the services use (D22). With no value, a connect to a paused node can hang |
| PgBouncer `server_connect_timeout` | 2 | Same reason. The default is 15 s |
| Placement on kind | PgBouncer and HAProxy run on `fyp-control-plane`, through a `nodeSelector` on `node-role.kubernetes.io/control-plane` and a toleration for its `NoSchedule` taint, set in `values-local.yaml` only | Every worker hosts a Patroni pod. If the routing layer sat on the worker that a crash test pauses, the test would lose the primary and the routing layer together. Same pattern as Prometheus and Grafana (D92) |
| HAProxy image | Official image, line 3.4 LTS, tag `3.4.7`, pulled from `public.ecr.aws/docker/library/haproxy` | Avoids Docker Hub's anonymous pull limit (D71). If that mirror does not have the tag with both platforms, fall back to `docker.io/library/haproxy:3.4.7` and record which one was used |
| PgBouncer version | 1.26.1, from the PostgreSQL project's apt repository (apt.postgresql.org) | 1.26.1 fixes a SCRAM login impersonation flaw. Built in-house because PgBouncer publishes no official image (D122) |

### 3.5 Names (proposed in this brief)

| Object | Name |
|---|---|
| Chart | `infra/charts/db-routing`, release `db-routing`, namespace `data` (D107) |
| Services | `haproxy` (ports 5000 write, 5001 read, 8404 stats and metrics), `pgbouncer` (port 6432) |
| Secret in `data` | `pgbouncer-auth`, one key `userlist.txt` |
| Secret in `wallet` | `wallet-db-credentials`, keys `owner-password`, `writer-password`, `reader-password`, `superuser-password` |
| Database roles (created later by the application's `db-init`, D114) | `wallet_owner`, `wallet_writer`, `wallet_reader` |
| PgBouncer stats user | `pgbouncer_stats`, listed in `stats_users`, exists only in PgBouncer's user list, never in PostgreSQL |
| Image | `public.ecr.aws/i6w7o2q3/fyp/pgbouncer`, tag `<pgbouncer version>-<7-char commit SHA>`, for example `1.26.1-abc1234` |
| Namespace manifests | `infra/manifests/namespace-wallet.yaml`, `infra/manifests/namespace-experiment.yaml` |
| Scripts | `infra/scripts/create-wallet-secrets.sh`, `infra/scripts/pin-image.sh`, `infra/scripts/routing-check.sh` |
| Image folder | `infra/images/pgbouncer/` |
| Workflow | `.github/workflows/pgbouncer-image.yml` |

If any name collides with something already in the cluster or the repository, stop and report it.

---

## 4. How to work

1. **Phases and checkpoints.** The work runs in three phases (A, B and C). At the end of each phase, stop, write a checkpoint report (Section 8) and wait for the user. Do not start the next phase until the user says so.
2. **Implementation notes.** Keep an append-only log of what you did and why. If the repository already has an implementation notes file, append to it in its existing format. If it has none, create `docs/implementation-notes.md`. Never edit or delete an earlier entry. Correct a mistake with a new entry that refers to the old one. Each entry has the date, the phase, what changed, and any choice you made that this brief did not fix.
3. **Tags.** After the user approves a checkpoint, create the local tag named for that phase in Section 5.
4. **Explain the Kubernetes and HAProxy objects you add.** The user is learning Kubernetes. In the checkpoint report, give each new object a one-line explanation, ideally compared to an AWS service, and a command that verifies it.
5. **Follow the existing patterns** recorded in the context pass unless this brief says otherwise:
   - Secret scripts as in `create-secrets.sh`: `git rev-parse --show-toplevel`, tool checks, print the current context, apply the namespace manifest first, `umask 077` temp directory with a `trap`, `kubectl create secret generic --from-file`. A script run from `bootstrap-local.sh` inherits its private `KUBECONFIG`.
   - **Kubeconfig rule for new scripts.** Two kinds of script, two rules:
     1. Scripts that `bootstrap-local.sh` calls (`create-wallet-secrets.sh`) use whatever `KUBECONFIG` or current context they are given and print it first, exactly like `create-secrets.sh`. Inside bootstrap that is always kind.
     2. Scripts the user runs on their own that only make sense on kind (`routing-check.sh`) build their own private kubeconfig from `kind get kubeconfig --name fyp` into a temp file with a `trap`, exactly as `bootstrap-local.sh` does. If `KUBECONFIG` is already set, they use it instead, so bootstrap or the user can override it.
     `gate-snapshot.sh` is not changed in this step.
   - Charts as in `infra/charts/observability/`: a `<chart>.guards` define in `templates/_helpers.tpl`, included at the top of every template; `<chart>.image` renders `repository@digest`; empty `digest: ""` in `values.yaml`; digests in `values-local.yaml` with a comment line above each giving the tag, the platforms and the check date; `placement.nodeSelector` and `placement.tolerations`; `automountServiceAccountToken: false`; explicit uid and gid with `runAsNonRoot`; `RuntimeDefault` seccomp; dropped capabilities; a checksum annotation per ConfigMap.
   - Image workflows as in `.github/workflows/patroni-image.yml`.
   - Helm is v4.2.2 on this machine. Check any Helm command or flag you use against Helm 4, not Helm 3.

## 4a. Before Phase A

1. **The kind cluster is not running** (the PC was shut down). Ask the user to run `infra/scripts/bootstrap-local.sh`, or run it yourself if the user agrees. It only installs and never upgrades. Then check that the cluster is healthy: `kubectl get ns`, `kubectl get pods,svc -n data -o wide`, Secret names only, `helm list -A`, nodes with zone labels and taints. Put the output in the Phase A notes.
2. **Missing tools.** `docker buildx`, `shellcheck` and `kubeconform` are not installed in WSL. `pin-image.sh` needs `docker buildx`, and the checks in this brief need the other two. Do not run `sudo` yourself. Give the user the install commands (from the Ubuntu archive or the projects' official release pages), wait, then confirm the versions. `gh` and `yq` are not needed: do not make any script depend on them.

---

## 5. Phases

### Phase A: secrets, image, IAM records, pinning script

Tag after approval: `p4-s1-a-image`.

1. **Namespace manifests.** Write `namespace-wallet.yaml` and `namespace-experiment.yaml` in the style of `namespace-data.yaml`. Namespaces are never defined inside a chart (D79), so `helm uninstall` cannot delete them.

2. **`create-wallet-secrets.sh` (D127).**
   - Generate passwords for `wallet_owner`, `wallet_writer`, `wallet_reader` and `pgbouncer_stats`: 48 hex characters each from `openssl rand`, as in `create-secrets.sh`.
   - Write Secret `pgbouncer-auth` in `data` with one key, `userlist.txt`, in PgBouncer's format (`"username" "password"`, one per line) for `wallet_writer`, `wallet_reader` and `pgbouncer_stats`.
   - Apply `namespace-wallet.yaml` first, then write Secret `wallet-db-credentials` in `wallet` with all three role passwords and a copy of `superuser-password` read from `patroni-credentials`.
   - **Reuse:** if a value already exists in either Secret, reuse it and generate only what is missing. The two Secrets must always agree. The superuser copy is the exception: it is always re-read from `patroni-credentials`, and the script updates the copy if it differs.
   - **Idempotent:** a second run with nothing missing makes no write to the API server and says so. Avoid `kubectl apply` for Secrets, because it stores the whole Secret again in the `last-applied-configuration` annotation.
   - Follow the `create-secrets.sh` pattern, including printing the current context, so a standalone run shows which cluster it is about to write to.
   - Run `shellcheck`. Test against the real cluster: first run, second run (no change), and a run with one Secret deleted (values reused from the other). Show the test output in the report with every password value hidden.

3. **PgBouncer image, `infra/images/pgbouncer/`.**
   - Base: `debian:trixie-slim`, pinned by index digest, the same Debian release as the Patroni image's base (`postgres:17-trixie`). Use the same `ARG ..._BASE=image@sha256:...` style as the Patroni Dockerfile, with the command to refresh the digest in a comment.
   - Add the PostgreSQL apt repository by its documented method (for example the `postgresql-common` package's `apt.postgresql.org.sh`), install `pgbouncer` and nothing else that is not needed, and clean the apt lists.
   - `ARG PGBOUNCER_VERSION=1.26.1`. The repository drops old versions, so do not rely on an exact apt pin surviving. Instead, the build **fails** unless `pgbouncer --version` reports exactly `PGBOUNCER_VERSION`. Write the installed package version string to `/opt/pgbouncer/VERSION` inside the image.
   - Run as a non-root user. Find the user and uid the Debian package creates, and state them in the report, because the chart sets them explicitly (as D99 did for Prometheus and Grafana).
   - The entrypoint starts PgBouncer with `exec`, so PgBouncer is PID 1 and receives the SIGTERM from Kubernetes directly. The configuration is not in the image. It arrives from a ConfigMap and the `pgbouncer-auth` Secret at run time.
   - Build it locally once with `docker buildx build --platform linux/amd64 --load` to check that it works. Do not push from the laptop.

4. **Workflow `.github/workflows/pgbouncer-image.yml`.** Copy the Patroni workflow's structure (D87, D88):
   - It triggers on pushes to `main` that change `infra/images/pgbouncer/**`, and on manual dispatch, and runs on `main` only.
   - A `decide` job runs the change filter on push events. A manual run always builds.
   - A `build` job is the only job that may request an OIDC token. It refuses to run if the tag already exists, builds both platforms under QEMU on one runner, and pushes. It then checks that the index lists both platforms, runs `pgbouncer --version` on each platform's own manifest digest, and writes the index digest, both platform digests and the version to the run summary.
   - The tag is `<PGBOUNCER_VERSION read from the Dockerfile>-<7-char SHA>`, read with `sed` the way the Patroni workflow reads `PATRONI_VERSION`.
   - The smoke test runs `pgbouncer --version` and `cat /opt/pgbouncer/VERSION` on each platform, and fails if the version differs from `PGBOUNCER_VERSION`. Builds queue one at a time. Every action is pinned by full commit SHA, with its release named in a comment, using the same SHAs as the Patroni workflow where the actions are the same.
   - Role ARN and account ID come from the existing repository variables `AWS_CI_ROLE_ARN` and `AWS_ACCOUNT_ID`.

5. **Change filter and repository hygiene.**
   - `.github/scripts/image-change-filter.sh` already takes the image folder as its third argument. Reuse it unchanged in logic: the new workflow passes `infra/images/pgbouncer`.
   - The filter is committed as mode `100644`, but the workflow runs it directly, which needs the executable bit. Set it with `git update-index --chmod=+x`. Do the same for `infra/scripts/bootstrap-local.sh`. Check every other script under `infra/scripts/` and `.github/scripts/` and report their modes. None of these files is under `infra/images/patroni/`, so no Patroni build starts.
   - Fix the filter's "Try it locally" comment, which names `infra/scripts/` instead of `.github/scripts/`.
   - The working tree shows a deleted `infra/scripts/bootstrap-local.sh:Zone.Identifier`, a Windows download marker that was committed by mistake. Commit the deletion, and add `*:Zone.Identifier` to `.gitignore`.
   - Extend `.gitattributes` so that `*.cfg`, `*.ini`, `*.conf`, `Dockerfile` and `*.yaml` also keep LF endings.
   - Put these hygiene changes in their own commit, separate from the PgBouncer work.

6. **IAM records, `infra/iam/` (D124).** These files are records of what the user pastes into the IAM console. The live policies exist only in AWS, and you never change AWS IAM. You update the records for the whole services phase at once, so the user makes one console visit instead of three:
   - **Permission policy** (`ecr-public-push-policy.json`): keep the `LogInToEcrPublic` statement unchanged. Change the push statement so its `Resource` lists the four repositories `fyp/patroni`, `fyp/pgbouncer`, `fyp/wallet-services` and `fyp/loadgen`, with exactly the six actions it allows today and no delete action. Rename its `Sid` to describe the new scope.
   - **Inline policy name:** propose `ecr-public-push-fyp` in place of `ecr-public-push-fyp-patroni`, which no longer describes it. Renaming an inline policy in the console means creating the new one and then deleting the old one. List that as a console step.
   - **Trust policy** (`github-oidc-trust.json`): the existing entry uses the repository-name form of the `sub` claim, `repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main`, and it works. Make the `sub` condition a list of two values: the existing one, and `repo:Ywintersss/fyp-predictive-failover-wallet-app:ref:refs/heads/main`. With `StringEquals`, a list means "either". Keep `aud` unchanged. Add a comment line to `infra/iam/README.md` saying that if the application repository's first CI run fails with "Not authorized to perform sts:AssumeRoleWithWebIdentity", the likely cause is the `sub` claim form, and that the fix is to read the claim GitHub sent from the failed run.
   - **Drift check:** no drift check exists yet. Write `infra/iam/check-drift.sh`. It reads the live trust policy with `aws iam get-role` and the live inline policy with `aws iam get-role-policy`, normalises both sides with `jq -S`, and prints a diff against the two JSON files. It takes the role name and the inline policy name as arguments. The defaults are the role `fyp-github-ci-ecr-public` (created in the IAM console on 14 Oct 2026, D89) and the policy `ecr-public-push-fyp`, the new name the user creates during the console change. Before the rename the live policy is `ecr-public-push-fyp-patroni`, so the user passes that name to check the old state. Write both names, and the role ARN form `arn:aws:iam::<account>:role/fyp-github-ci-ecr-public`, into `infra/iam/README.md`, so the repository records them. It makes only read calls. The user runs it after the console change. You may run it only if the user asks. Run `shellcheck`.
   - **README:** rewrite `infra/iam/README.md` to say what each file is, that the console is the source of truth, and how to run the drift check.

7. **`pin-image.sh <repository> <tag>` (D131).**
   - Resolve the tag's index digest with `docker buildx imagetools inspect`.
   - **Refuse to pin** unless the index lists both `linux/amd64` and `linux/arm64`.
   - Write the digest into the right `values-local.yaml`, using a fixed table inside the script that maps each known repository to one chart and one key. Refuse unknown repositories. For now the table holds the HAProxy repository and `fyp/pgbouncer`, both mapped to `db-routing`. Do not map `fyp/patroni`, because the `data-layer` values must never change as a side effect.
   - Edit only that image's `digest:` line and the two-line comment block directly above it, in the observability chart's style:
     ```
         # <repository>:<tag>, index lists linux/amd64 + linux/arm64.
         # Checked with `docker buildx imagetools inspect` on <date>.
         digest: sha256:<64 hex>
     ```
     Rewrite both comment lines together with the digest, so the tag and the date never go out of step. If the two comment lines are missing, insert them. Keep every other line byte for byte. Use `awk` or `sed`, not `yq`.
   - Print a diff and do not commit.
   - Run `shellcheck`. Test it against the real registry with `--dry-run` only.

**Phase A checkpoint.** The report lists the console and AWS steps the user must do before Phase B:

1. Create the ECR Public repositories `fyp/pgbouncer`, `fyp/wallet-services` and `fyp/loadgen` in `us-east-1`. Give the commands.
2. Apply the updated trust and permission policies, and the rename, in the IAM console. Then run `infra/iam/check-drift.sh` and expect no differences.
3. Push `main`, and watch the PgBouncer workflow build and push the image.
4. Run `pin-image.sh` for `fyp/pgbouncer` at the new tag and for HAProxy at `3.4.7`, or tell you to run it.

### Phase B: the `db-routing` chart

Tag after approval: `p4-s1-b-chart`. Entry: both digests are pinned in `infra/charts/db-routing/values-local.yaml`.

1. **Chart layout** in the style of `infra/charts/observability/`. It has `Chart.yaml`, `values.yaml` (defaults, with placeholder digests that fail the guard) and `values-local.yaml` (pinned digests and the kind placement). Configuration files live under `files/`, mounted from ConfigMaps. Do not write `values-eks.yaml` yet.

2. **Render guards**, as `db-routing.guards` in the observability style. The chart refuses to render unless the release namespace is `data` and both image digests are `sha256:` followed by 64 hex characters.

3. **HAProxy.** One Deployment with one replica, a ConfigMap holding `haproxy.cfg`, and Service `haproxy`.
   - TCP mode for 5000 and 5001. The Section 3 timeouts and checks. `option httpchk` with `http-check send meth GET uri /primary` (or `/replica`) and `http-check expect status 200`, with `check port 8008` on each server.
   - **DNS.** The Patroni pod names resolve to pod IPs, and a pod gets a new IP when it restarts. By default HAProxy resolves server names once at start-up and would keep sending traffic to a dead IP. Add a `resolvers` section that reads the pod's `resolv.conf` (`parse-resolv-conf`), attach it to every server, and use `init-addr last,libc,none` so HAProxy starts even if a Patroni pod is missing. Pick short `hold` and `timeout resolve` values, check them against the HAProxy 3.4 documentation, and state them in the report.
   - **Stats frontend on 8404** in HTTP mode: `monitor-uri /healthz` for probes, the built-in Prometheus exporter on `/metrics`, and the stats page on `/stats`. It is not scraped yet. That happens in step 6.
   - **Logging** to stdout with `option log-health-checks`, so every health check state change, including a single failed check that does not reach `fall`, appears in `kubectl logs`. Do not log each connection.
   - **No retries.** Keep `retries` at its default and do not add `option redispatch`.
   - Readiness and liveness probes on `/healthz`. Liveness is lenient, so a slow laptop does not restart HAProxy in the middle of a demonstration.
   - A checksum of `haproxy.cfg` in the pod annotations, so a config change restarts the pod (D83 pattern). Note in a comment that a restart cuts every pooled connection, so no change is made just before a run.
   - Run as the image's own non-root user, with the uid set explicitly.

4. **PgBouncer.** One Deployment with one replica, a ConfigMap holding `pgbouncer.ini`, and Service `pgbouncer`.
   - `[databases]`: `wallet_rw` points to `haproxy.data.svc.cluster.local:5000` and `wallet_ro` to `haproxy.data.svc.cluster.local:5001`, both with `dbname=wallet`.
   - `pool_mode = transaction`, `auth_type = scram-sha-256` and `auth_file` from the mounted `pgbouncer-auth` Secret. Mount it as a directory, not with `subPath`, so Secret updates reach the pod.
   - `stats_users = pgbouncer_stats`. The Section 3 timeouts.
   - Pool sizes for 50 requests a second: propose them and explain them in the report.
   - Readiness on TCP 6432. A checksum of `pgbouncer.ini` in the pod annotations.
   - Leave `ignore_startup_parameters` unset for now. The services' driver is chosen in step 3, and any parameter it sends is handled then.

5. **Placement** in `values-local.yaml` only: the `nodeSelector` and toleration for `fyp-control-plane`, as in the observability chart.

6. **Resources.** Small requests with memory limits, for example HAProxy at 50m CPU and 64Mi requested with a 256Mi limit, and PgBouncer at 50m and 32Mi with a 128Mi limit. Explain your values.

7. **Static checks.** Run `helm lint`, and `helm template` with `values-local.yaml`. Run `kubeconform` if it is installed. Run `haproxy -c -f` against the rendered `haproxy.cfg` inside the pinned HAProxy image. Run `pgbouncer` against the rendered `pgbouncer.ini` if it has a check mode; if not, say so. Show three guard failures: wrong namespace, a tag in place of a digest, and the placeholder digest.

8. **`bootstrap-local.sh` (D102, D132).** After the `observability` step, add three steps in this order:
   1. Apply `namespace-experiment.yaml`.
   2. Run `create-wallet-secrets.sh`, which applies `namespace-wallet.yaml` itself.
   3. Install release `db-routing` and wait for both Deployments to roll out.

   The final `gate-snapshot.sh bootstrap` stays last. Every step still skips what already exists, and releases are only ever installed, never upgraded. Keep the existing tool checks and the private kubeconfig. Run `shellcheck`.

9. **Install** release `db-routing` on the running cluster with `helm install`, using `values-local.yaml`, after the user agrees. Report `kubectl get pods,svc -n data -o wide`, showing both new pods on `fyp-control-plane`.

### Phase C: exit checks

Tag after approval: `p4-s1-routing`.

1. **`routing-check.sh`.** Write a script that runs `psql` inside a Patroni pod, in container `patroni` (the image already has `psql`). It follows kubeconfig rule 2 in Section 4, item 5. It runs against HAProxy and PgBouncer, and prints pod names rather than bare IPs, by mapping `inet_server_addr()` to `kubectl get pods -o wide`. Passwords reach `psql` through standard input or a temporary file inside the pod, never through command arguments. It is reused in steps 4 and 7. Modes:
   - `write`: one query on port 5000, `SELECT inet_server_addr(), pg_is_in_recovery()`, as the superuser on database `postgres`.
   - `read`: ten separate connections on port 5001, each running the same query.
   - `watch`: the write query once a second until stopped, printing a timestamp, the pod, the recovery flag, or the error text.
   - `pgbouncer`: `SHOW CONFIG` and `SHOW DATABASES` on PgBouncer's admin console as `pgbouncer_stats`.

2. **Run these checks and keep the output**, both in the report and as gate evidence through `gate-snapshot.sh` or files under `docs/evidence/` (git-ignored):
   1. The render guards refuse a wrong namespace and a non-digest tag (from Phase B).
   2. `write` returns the current leader from `patronictl list` with `pg_is_in_recovery = f`.
   3. `read` returns only replica pods with `t`, and both replicas appear across the ten connections.
   4. `pgbouncer` shows `pool_mode transaction`, `server_login_retry 1`, `query_wait_timeout 2` and `server_connect_timeout 2`. It also shows `wallet_rw` on HAProxy port 5000 and `wallet_ro` on port 5001. A real login through PgBouncer as `wallet_writer` is not expected to work yet, because the role does not exist until step 3 or 4. Show the error you get and confirm it is an authentication failure from PostgreSQL, not a PgBouncer configuration error.
   5. **Switchover.** Ask the user first. Start `watch` in one terminal and run `patronictl switchover` to a named candidate in another (check the flags with `patronictl switchover --help`). Show the `watch` output around the change: the old primary, any errors, then the new primary with `f`. Show the HAProxy log lines for the state changes. Then run `write` and `read` again. Timings on kind are not measurements. Report them, but do not draw conclusions from them.
   6. **Steady-state markdown check.** With no switchover and no fault, leave the cluster idle for 10 minutes after HAProxy has settled. Count HAProxy health-check state changes in its logs over that window. The expected count is zero. The two write-backend servers that are always DOWN (the replicas) are expected and are not state changes. Report the count, and report any single failed check even if it did not reach `fall 2`.
   7. **Idempotency.** Run `bootstrap-local.sh` a second time on the running cluster. It changes nothing: no Helm upgrade, no Secret write and no pod restart. Show the output and `kubectl get pods -n data` before and after with the same pod ages.

---

## 6. Things that commonly go wrong here

1. **HAProxy keeps a dead pod IP.** This is the DNS point in Phase B item 3. The symptom is a server stuck DOWN after a Patroni pod restart while the pod is healthy.
2. **The write backend shows two servers DOWN all the time.** That is correct. Only the leader passes `/primary`. Do not "fix" it.
3. **PgBouncer refuses every login.** If the role exists, check that the user list and the database role passwords come from the same Secret values. If a role has been created by hand, the passwords drift.
4. **`subPath` mounts never update.** A Secret mounted with `subPath` keeps its old content until the pod restarts.
5. **Probes restart a healthy pod.** Tight liveness probes on a busy laptop restart HAProxy and cut every connection, which looks exactly like a failover.
6. **CRLF line endings.** The repository's `.gitattributes` forces LF on shell scripts. Check that any new file type that ends up in an image (`*.ini`, `*.cfg`, entrypoint scripts) is covered too.
7. **The wrong cluster.** Follow the kubeconfig rules in Section 4, item 5. A script that silently uses the current context can write to the wrong cluster once an EKS context exists.

---

## 7. Done when

1. All Phase C checks pass, with evidence kept.
2. Every new script passes `shellcheck`. The chart passes `helm lint` and the render guard tests.
3. The implementation notes are appended for each phase.
4. The tags `p4-s1-a-image`, `p4-s1-b-chart` and `p4-s1-routing` exist locally on the approved commits.
5. The final checkpoint report is written.

---

## 8. Checkpoint report format

Write each report to `docs/checkpoints/p4-s1-<phase>.md` and commit it. Use these headings:

1. **Summary:** what this phase built, in a few lines.
2. **Files:** each file added or changed, with one line on its purpose.
3. **Objects explained:** each new Kubernetes or HAProxy object in one line, with an AWS comparison where one fits and a command that verifies it.
4. **Evidence:** the commands run and their output, trimmed, with secrets hidden.
5. **Choices this brief did not fix:** each choice, the alternatives and why you picked it.
6. **Deviations from this brief:** what and why. Write "None" if there are none.
7. **Open questions for the user.**
8. **Next manual steps for the user**, in order, with exact commands.
