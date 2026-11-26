# P6 context pass: the predictive control plane

Date: 26 Nov 2026 (Chat 34 prompt `docs/checkpoints/CC_ContextPass_P6.md`).
Read-only pass, except the sandbox kind cluster `p6-sandbox` (Sections D, G
and H). No credentialed AWS call, no `terraform`, nothing through
`eks-run.sh`, no push, no tag. Nothing on `fyp` was changed: only `kubectl
get/describe/logs`, `patronictl list/show-config/history`, read-only
Prometheus queries, REST GETs and one read of the wallet image's installed
source through `kubectl exec ... cat/grep` (Section C.3).

Sandbox times are kind timings (D59). They show behaviour, not durations to
expect on EKS.

Three things to know first:

1. **Correction 53 is not done.** It is written in the brief (uncommitted
   working-tree change) but no code, no tests, no commit, no `TIDY DONE`
   (A.2). Session 4's gate (D256) is open.
2. **There is no `repl_lag` source in Prometheus.** Patroni 4.1.5's
   `/metrics` publishes no lag as the leader sees it, and no
   `postgres_exporter` is scraped (C.2). Some new piece is needed.
3. **A switchover request that times out can still act later.** Patroni's
   `POST /switchover` without `scheduled_at` blocks until the switchover is
   done (up to about 20 s), and the key it writes stays in etcd. In the
   sandbox, a request that hit its 5 s client timeout against a frozen
   leader caused a switchover after the thaw, 8.6 s after it was sent (D.5).
   The `scheduled_at` form avoids this (D.5, case E).

---

## Docker and cluster record

| When | Engine (`docker info`) | `kind get clusters` | kind-fyp server in `~/.kube/config` |
|---|---|---|---|
| Start, 14:13:58Z | **not running**: no socket; the first `pgrep -f` matched my own shell | failed (no socket) | `https://127.0.0.1:37191` |
| Start after the user started Docker Desktop, 14:24:37Z | `docker-desktop \| Docker Desktop`, proxy PID 16039 | `fyp` | `https://127.0.0.1:37191` |
| Before the sandbox, 14:48:48Z | `docker-desktop \| Docker Desktop`, PID 16039 | `fyp` | same |
| Before deleting it, 15:06:12Z | `docker-desktop \| Docker Desktop`, PID 16039 | `fyp`, `p6-sandbox` | same |
| End, after deletion | `docker-desktop \| Docker Desktop` | `fyp` | `https://127.0.0.1:37191` |

- `pgrep -f docker-desktop-user-distro` matches the Claude Code shell
  wrapper, whose command line contains the pattern. I used
  `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` instead (it found
  nothing at 14:13, PID 16039 from 14:24). The prompt's rule 1 should use the
  bracket form.
- `~/.kube/config` md5 `a04a1bea1d1777c66b96e4ff743e0fc8` before and after
  the sandbox; its only context is `kind-fyp`.
- Docker Desktop was started by the user at about 14:23Z. Every `fyp` pod
  restarted with it (restart counts 6, patroni-0 8). Patroni history shows a
  new timeline 10 at 14:24:44Z (patroni-2 leader again). Not caused by me.

---

## A. Repository state and the phase 5 gate

### A.1 Branch, HEAD, status, tags

```
$ git branch --show-current     main
$ git rev-parse HEAD            425a77fb60c9a3cac002d9aba41aa72264c6077b
$ git status --short
 M docs/briefs/CC_Brief_P5_S3_Tuning.md
?? CLAUDE.md
?? docs/checkpoints/CC_ContextPass_P6.md      (this pass's prompt, saved at the user's request)
?? docs/plans/                                (the phase 6 plan, saved by the user)
$ git tag --sort=-creatordate | head -10
p5-s3-baseline p5-s3-a-code p5-s2-stack p5-s2-a-code p5-s1-terraform
p5-s1-b-first-cycle p5-s1-a-code p4-s7-acceptance p4-s7-b-review p4-s7-b-scripts
```

HEAD is `425a77f` "docs: P5-S3 Stop 4, EKS session 3: C3 finished ...".

### A.2 Correction 53 (D256): not done

- The uncommitted diff of `docs/briefs/CC_Brief_P5_S3_Tuning.md` adds
  "25 Nov 2026, after Stop 4" with corrections 51, 52 and 53
  (`CC_Brief_P5_S3_Tuning.md:591-602`). Correction 53 is the offline tidy:
  `eks-down.sh` PV reads never fatal, `bootstrap-eks.sh` step 17 from the
  label table, `loadgen-run.sh` reads `--result` before judging, the
  `candidate-summary.sh` fallback, one commit, `TIDY DONE <commit>`.
- **No commit after `425a77f`**, and the code is unchanged:
  - `bootstrap-eks.sh:445` still runs `helm list -A` in step 17;
  - `eks-down.sh:174-183`: the PV wait loop is
    `left="$(kubectl get pv -o name | wc -l)"` under `set -e`, so a failed
    read still ends the script;
  - `grep -rn 'TIDY DONE'` finds only the brief and the plan.
- No test for any of the four items exists. The existing offline suite
  `infra/scripts/tests/eks-down/run.sh` (correction 43's Helm step) passes:
  `EKS-DOWN HELM STEP: ALL PASS`. It does not cover the PV loop.
- **Session 4 (2 Dec) is gated on this** (plan Section 5 step 4 entry).

### A.3 Tags and origin

```
p5-s3-a-code    annotated, object 3fdc9592..., on dcea94a (P5-S3 Stop 2)
p5-s3-baseline  annotated, object b9d9f607..., on 425a77f (P5-S3 Stop 4, HEAD)
$ git ls-remote origin main p5-s3-a-code p5-s3-baseline      (no fetch)
c0afecab1e592858e6fc0e50be33db2b84f17f36  refs/heads/main
3fdc9592942de26a0c37fd6bbefef9660507fd93  refs/tags/p5-s3-a-code
```

- `p5-s3-a-code` is on origin (same tag object).
- **`p5-s3-baseline` is not on origin.**
- **origin `main` is `c0afeca`, 11 commits behind local `main`** (`git
  rev-list --count c0afeca..HEAD` = 11). The plan's Section 7 "push `main`
  and the tags" is still owed.

### A.4 Tools

Unchanged since `p5-s3-context.md` Section A.4 (helm v4.2.2, kubectl client
v1.36.2, kind v0.33.0, docker 29.1.3, jq 1.7, python3 3.12.3; crane, skopeo,
regctl, oras and yq absent). Also seen this time: uv 0.12.19, shellcheck
0.9.0. `terraform` was not run.

---

## B. The pattern to copy: the Load Generator (D181, D184)

### B.1 `infra/loadgen/`

`pyproject.toml`:
- name `fyp-loadgen`, version `0.2.0` (comment: "The image tag is <this
  version>-<sha7> (D184)"), `requires-python = "==3.13.*"`, `.python-version`
  3.13;
- dependencies: `wallet-contract` (git over SSH at `contract-v0.3.0`,
  `[tool.uv.sources]`), `starlette==1.7.0`, `httpx2==2.13.1`,
  `uvicorn==0.54.0` (never `[standard]`, D159), `prometheus-client==0.26.0`;
- script `loadgen = "loadgen.cli:main"`; build backend `hatchling==1.32.4`;
  dev group `pytest==9.1.1`; `testpaths = ["tests"]`. `uv.lock` committed.

Modules (`infra/loadgen/loadgen/`): `__init__`, `cli`, `client`, `metrics`,
`records`, `report`, `run`, `schedule`, `server`, `settings`, `workload`,
`writer`. Tests: `tests/stub.py`, `test_client.py`, `test_run_records.py`,
`test_schedule_workload.py` (2,093 lines of code and tests together). Also
`github_known_hosts`, `.dockerignore`.

Dockerfile (`infra/loadgen/Dockerfile`):

| Stage | Base | Lines |
|---|---|---|
| `uv` | `ghcr.io/astral-sh/uv:0.12.19@sha256:04d046b13e60d6bcec73cbc5e1cad25d680dea90c8573340950a0ac2d1aef424` | :18 |
| `builder` | `ARG PYTHON_IMAGE=public.ecr.aws/docker/library/python:3.13-slim-trixie@sha256:ae14d4ce8771606477a81446e7ef429edd6762305fc50c84507c1041fa8285d1`; apt `git openssh-client`; `RUN --mount=type=ssh uv sync --frozen --no-dev --no-editable` into `/opt/venv` | :15, :20-41 |
| final | same `PYTHON_IMAGE`; user 10001:10001; `COPY --from=builder /opt/venv`; `ARG LOADGEN_REVISION`; `EXPOSE 8080`; `ENTRYPOINT ["loadgen"]`, `CMD ["serve"]` | :43-60 |

### B.2 The `loadgen-image` workflow and a new `fyp/control-plane`

`.github/workflows/loadgen-image.yml`:
- trigger: push to `main` with `paths: infra/loadgen/**`, and
  `workflow_dispatch` (filter bypassed) (:27-34); concurrency group
  `loadgen-image` (:37-39);
- env: `IMAGE: public.ecr.aws/i6w7o2q3/fyp/loadgen`, `ECR_REPOSITORY:
  fyp/loadgen`, `CONTEXT: infra/loadgen` (:41-44);
- job `decide`: refuses non-main refs; `.github/scripts/image-change-filter.sh
  $BEFORE $GITHUB_SHA $CONTEXT` (shared by every image workflow); tag =
  `project.version` from `pyproject.toml` + `-${GITHUB_SHA::7}` (:86-101);
- job `build`: OIDC through `aws-actions/configure-aws-credentials` with
  `role-to-assume: ${{ vars.AWS_CI_ROLE_ARN }}`, `us-east-1` (:118-124);
  refuse an existing tag with `ecr-public describe-images` (:126-140); QEMU +
  buildx; **ssh-agent with `secrets.WALLET_APP_DEPLOY_KEY` (:148-163)**;
  setup-uv 0.12.19; **tests gate the push: `uv sync --frozen`,
  `uv run --frozen pytest -q` with `GIT_SSH_COMMAND` on the committed
  known_hosts (:171-182)**; `docker buildx build --platform
  linux/amd64,linux/arm64 --ssh default --build-arg LOADGEN_REVISION=...
  --tag $IMAGE:$TAG --push` (:189-199); index check for both platforms
  (:206-221); self-check per platform with loadgen-specific `jq` asserts
  (`wallet_contract == "0.3.0"`, seed account, starlette, uvloop) (:223-263).

Where the repository name appears:
- the workflow (:2, :6, :17, :42-43);
- `infra/iam/ecr-public-push-policy.json:25-28`, the `Resource` list of
  statement `PushAndCheckFypServicesImages`: `fyp/patroni`, `fyp/pgbouncer`,
  `fyp/wallet-services`, `fyp/loadgen` (account id elided here);
- `infra/iam/README.md:24` (the policy's description lists the four);
- `infra/scripts/pin-image.sh:26-29` (`TABLE`);
- `infra/charts/loadgen/values.yaml:20`, `values-local.yaml:9`.

The policy lists **four** repositories, so `fyp/control-plane` would be the
**fifth** in the policy (the prompt says sixth). There is no other `fyp/*`
image in the repository.

What `fyp/control-plane` needs:

| # | Step | Who |
|---|---|---|
| 1 | Create ECR Public repository `fyp/control-plane` in `us-east-1` (console) | **user, by hand (D89)** |
| 2 | Add `arn:aws:ecr-public::<account>:repository/fyp/control-plane` to the managed policy `ecr-public-push-fyp` in the IAM console (a new default version; AWS keeps at most 5, `check-drift.sh` prints the count) | **user, by hand (D124, D171)** |
| 3 | Copy the same change into `infra/iam/ecr-public-push-policy.json` and `infra/iam/README.md:24` | Claude Code |
| 4 | `infra/iam/check-drift.sh` (credentialed read-only IAM calls) | **user** (this pass may not call AWS) |
| 5 | New workflow `.github/workflows/control-plane-image.yml` from `loadgen-image.yml` | Claude Code |
| 6 | Add a row to `pin-image.sh`'s `TABLE`: `fyp/control-plane|public.ecr.aws/i6w7o2q3/fyp/control-plane|control-plane|controlPlane` (or whatever top-level key the chart uses) | Claude Code |
| 7 | Push to `main` (CI runs only on `main`), then run `pin-image.sh` and copy the digest into `values-eks.yaml` | **user pushes**; pin by Claude Code or user (plan Section 7) |

No trust-policy change: the role already trusts this repository's `main`
(`infra/iam/README.md:23, :34`).

### B.3 Contract and deploy key

The control plane needs neither. The loadgen workflow assumes them in three
places, all to drop in the copy:
- `:148-163` the ssh-agent step (fails if `WALLET_APP_DEPLOY_KEY` is empty);
- `:173-175` `GIT_SSH_COMMAND` on `infra/loadgen/github_known_hosts`, and
  `--ssh default` at `:193`;
- `:255-260` the self-check asserts `wallet_contract == "0.3.0"` and the seed
  account. The control plane needs its own self-check fields (Python
  version, FastAPI/uvicorn versions, `uvloop_importable == false`).

In the Dockerfile, drop the `git openssh-client` install, the known_hosts
copy, `GIT_SSH_COMMAND` and `--mount=type=ssh` (`Dockerfile:21-27, :35, :41`).

### B.4 The `loadgen` chart

`infra/charts/loadgen/`: `Chart.yaml` (version 0.2.0, appVersion
`loadgen-0.2.0-78bfa5a`), `templates/_helpers.tpl`, `loadgen-statefulset.yaml`,
`loadgen-service.yaml` (headless, for the scrape job), `ingress.yaml` (L1).

- Namespace: must be `experiment` (`_helpers.tpl:3-8`, `fail`).
- Digest: must be `sha256:` + 64 hex (`_helpers.tpl:11`); `values.yaml:23`
  leaves it empty.
- Resources (`values.yaml:29-34`): requests 200m / 256Mi, memory limit
  512Mi, no CPU limit (D184).
- Storage (`values.yaml:39-42`): `volumeClaimTemplates` 1Gi,
  `persistentVolumeClaimRetentionPolicy` Retain (statefulset :24), mounted at
  the run folder.
- Placement keys `placement.nodeSelector`, `placement.tolerations`, empty by
  default (`values.yaml:46-48`):
  - `values-local.yaml:21-27`: `node-role.kubernetes.io/control-plane: ""`
    plus its NoSchedule toleration (kind; D173, D184);
  - `values-eks.yaml:19-26`: `fyp.io/role: instruments` plus the
    `fyp.io/role=instruments:NoSchedule` toleration (D216).
- Digest flow: `pin-image.sh` writes only `values-local.yaml`
  (`pin-image.sh:2-3, :66`, awk edit `:103-139`). `values-eks.yaml:12-15` is a
  hand copy. `check-eks-values.sh` refuses when the two renders' images differ.

What a new chart needs for `check-eks-values.sh`:
1. A line in `RELEASES` (`check-eks-values.sh:36-40`):
   `control-plane control-plane <namespace> instruments`.
2. `values-local.yaml` and `values-eks.yaml` both present (`:45-49`).
3. The same image set in both renders (`:98-109`).
4. Every pod template in the EKS render with exactly
   `nodeSelector {fyp.io/role: instruments}` and the one toleration, no
   affinity (`:111-123`).
5. No `node-role.kubernetes.io/control-plane` string anywhere in the EKS
   render (`:125-129`).
6. No `storageClassName` anywhere in the EKS render (`:131-134`). So the
   claim must take the default class on EKS (as loadgen and Prometheus do).

The header still says "the five values-eks.yaml files" (`:2`); it becomes six.

### B.5 Bootstraps

`bootstrap-local.sh` (13 steps): 3 `data-layer` (:114-121), 6
`observability` (:154-161), 7 traefik, 8 namespace `experiment`, 10
`db-routing`, 11 `wallet`, **12 `loadgen` (:206-215)**, 13 evidence snapshot
(:217-219). Every install is guarded by `needs_install` (:57-83, D176).
Chaos Mesh is **not** in `bootstrap-local.sh`; it is installed separately
with `chaos-mesh-install.sh`. A control plane step fits after 12
(`helm install control-plane ... -f values-local.yaml`, rollout wait), as a
new 13, with the snapshot renumbered to 14.

`bootstrap-eks.sh` (17 steps): 2 `check-eks-values.sh` (:266), 5 `data-layer`
(:288-292), 7 `observability` (:321-325), 9 `db-routing`, 10 `wallet`
(through `eks_apply`, OQ64), **11 `loadgen` (:353-360)**, 12 Chaos Mesh
(:363), 13 freeze-kill check and drill, 14 snapshot, 15 node record, 16 link
probe, 17 done (:443-445). Every install passes `--disable-openapi-validation`
(D222, :36-37). A control plane step fits after 11 (it needs Prometheus and
Patroni, not Chaos Mesh), with `--timeout 10m --disable-openapi-validation`.
That makes 18 steps; every `N/17` label changes.

Label reads (D246, D248):
- `loadgen-run.sh:443-468` (EKS) and `eks-down.sh:108-150` read
  `kubectl get secrets -A -l owner=helm` and handle **every** release, with
  no fixed list. A new release is seen without change.
- `loadgen-run.sh`'s `chart_meta` (:448-456) takes chart and appVersion from
  `infra/charts/<release name>/Chart.yaml`. **The release name must equal the
  chart folder name** (`control-plane`), otherwise its `chart` field is
  `null`.
- `gate-snapshot.sh:136` prints the same table on EKS.
- `eks-down.sh` uninstalls every release in the table. The control plane's
  PVC is then deleted by the PVC step like the others.

### B.6 Sharing the score with `infra/analysis/`

`infra/analysis/` does not exist yet. uv installs a path dependency with its
full `[project] dependencies`, so if `fyp-control-plane` lists FastAPI and
uvicorn as core dependencies, the analysis environment gets them.

Options, cleanest first:
1. **Core dependencies empty, server deps in an extra.** `fyp-control-plane`
   declares `dependencies = []` and
   `[project.optional-dependencies] server = ["fastapi==...", "uvicorn==...",
   "prometheus-client==..."]`. The Dockerfile runs `uv sync --frozen
   --no-dev --no-editable --extra server`. `infra/analysis` declares
   `fyp-control-plane = { path = "../control-plane", editable = true }` with
   no extra. `fyp_control_plane.score` must import nothing outside the
   standard library. A unit test can assert that
   (`python -I -c 'import fyp_control_plane.score'` in an environment
   without the extra).
2. A uv workspace with two members (`fyp-cp-score`, pure; `fyp-control-plane`,
   the service). Clean, but two packages and two version numbers for one
   image, and the image change filter must cover both folders.
3. Analysis imports the file by path (`sys.path`). No packaging, but no
   version pin either.

Option 1 keeps one version (the image tag) and one folder for the change
filter.

---

## C. Signals (D259, D260)

### C.1 Scrape jobs

`infra/charts/observability/files/prometheus.yml`. Global
`scrape_interval: 5s`, `scrape_timeout: 3s`, `evaluation_interval: 5s`
(:13-16), as D96 says. All static (D95).

| Job | Lines | Targets | Path | Labels |
|---|---|---|---|---|
| prometheus | :20-24 | `localhost:9090` | default | pod |
| patroni | :27-41 | `patroni-{0,1,2}.patroni.data.svc.cluster.local:8008` | `/metrics`, `fallback_scrape_protocol: PrometheusText0.0.4` | pod |
| etcd | :44-55 | `etcd-{0,1,2}.etcd.data.svc.cluster.local:2379` | `/metrics` | pod |
| wallet | :60-70 | `{account,transaction,query,notification}.wallet.svc.cluster.local:8000` | `/metrics/` | service |
| loadgen | :73-77 | `loadgen.experiment.svc.cluster.local:8080` | `/metrics` | pod |
| haproxy | :80-84 | `haproxy.data.svc.cluster.local:8404` | `/metrics` | service |

Exporters: **no `postgres_exporter`, no PgBouncer exporter.** Postgres is
seen only through Patroni's `/metrics`. HAProxy uses its built-in exporter.
All 13 targets `up == 1` on `fyp` at 14:25Z.

### C.2 Replication lag from the leader's own `pg_stat_replication`: nothing publishes it

- Patroni 4.1.5 `/metrics` (`patroni/api.py:584-760` in the running image):
  the only WAL metrics are `patroni_xlog_location` (leader:
  `pg_wal_lsn_diff(pg_current_wal_flush_lsn(), '0/0')`, else 0),
  `patroni_xlog_received_location`, `patroni_xlog_replayed_location`,
  `patroni_xlog_replayed_timestamp`, `patroni_xlog_paused`. Each member
  publishes its own position. There is **no per-replica series from the
  leader**.
- Patroni reads `pg_stat_replication` on the leader only:
  - into `/patroni`'s `replication` list, with `usename`,
    `application_name`, `client_addr`, `state`, `sync_state`,
    `sync_priority`. **No lag or LSN** (`api.py:1358-1366`);
  - with LSNs, only in synchronous mode (`postgresql/__init__.py:232-241`),
    which `fyp` does not use.
- `fyp` scrape at rest (14:26Z), leader patroni-2, TL 10:

  ```
  patroni_xlog_location           patroni-2 218104288   (0 on the replicas)
  patroni_xlog_replayed_location  patroni-0 218104288, patroni-1 218104288
  patroni_postgres_streaming      patroni-0 1, patroni-1 1, patroni-2 0
  patroni_xlog_replayed_timestamp 0 on all (no transaction replayed since the restart)
  ```

- Any lag expression from these is the leader's position minus a replica's,
  from **different scrapes**, which is panel 5's expression
  (`(scalar(max(patroni_xlog_location)) - patroni_xlog_replayed_location) and
  on(pod) (patroni_replica == 1)`, dashboard panel id 5). D260 forbids it.
- Patroni REST `/cluster` has `lag`, `receive_lag` and `replay_lag` per
  replica (bytes), but they are computed from etcd as `cluster.status.last_lsn`
  (written by the leader) minus each member's own reported LSN
  (`patroni/utils.py:913-990`). That is the same cross-member skew at
  `loop_wait` resolution, and it is not a Prometheus signal (D259).

What would publish it (D83: `data-layer` is never changed, so no sidecar in
the Patroni pod):

| Option | What | Needs | Notes |
|---|---|---|---|
| a. `postgres_exporter` Deployment in `monitoring` (observability chart) pointed at HAProxy's write port `haproxy.data.svc.cluster.local:5000` | Custom query on `pg_stat_replication`: per `application_name`, `coalesce(extract(epoch from replay_lag),0)`, `coalesce(extract(epoch from write_lag),0)`, `pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)` | an image pin (quay.io/prometheuscommunity, like Prometheus from quay.io), a scrape job, **a database role that can read the lag columns** (superuser, or a role with `pg_monitor`/`pg_read_all_stats`; a plain role sees NULL there), and a Secret in `monitoring` | Through HAProxy it always talks to the leader, so one scrape gives all replicas' lag as the leader sees it. During a failover it reconnects to the new leader. Creating a `pg_monitor` role is a database change: wallet `db-init` (services repository), a new Job in this repository, or the lab superuser from `patroni-credentials` copied into `monitoring` (simplest, lab-only). Built-in metric names of the exporter's own `stat_replication` collector **not verified in this pass**. |
| b. Three `postgres_exporter`s, one per `patroni-N.patroni.data` | same query | same | Only the leader returns rows; no HAProxy dependency; three more pods. |
| c. The control plane queries `pg_stat_replication` itself (SQL) and exports `fyp_cp_signal{signal="repl_lag",kind="raw"}` | | psycopg in the image, the same role and Secret | Contradicts D259 (signals from Prometheus); the score would then read a value it measured itself. |
| d. Patroni setting | none exists in 4.1.5 | | Synchronous mode would make Patroni read LSNs, but it changes the baseline. Rejected. |

Expression with option a (custom metric names are the brief's choice), for
example `fyp_pg_replication_replay_lag_seconds{application_name}`:

```
max(fyp_pg_replication_replay_lag_seconds)                      # instant, largest across replicas
max(avg_over_time(fyp_pg_replication_replay_lag_seconds[30s]))  # D261 window mean, per replica, then the largest
```

**Behaviour seen in the sandbox (H.3), from `pg_stat_replication` directly.**
- `replay_lag` follows a network delay closely: 0.004 s steady, a median
  of 0.206 s under a 200 ms delay to the replicas.
- Bytes behind stays tiny at 50 tx/s (median 3.7 KB, max 192 KB).
- The time column is therefore the better raw value.
- Postgres sets the lag columns to NULL once a standby has caught up and the
  primary is idle. A query without `coalesce` then returns no sample at rest.

### C.3 Write-latency sources already scraped

| Source | Metric, type, labels | Write in the path? | p95 or nearest |
|---|---|---|---|
| **Wallet services** | `wallet_request_seconds` histogram, label `route` (route template), job `wallet`, target label `service`. Buckets 0.005, 0.01, 0.025, 0.05, 0.075, 0.1, 0.25, 0.5, 0.75, 1, 2.5, 5, 7.5, 10, +Inf (prometheus-client defaults) | **Yes.** Transfers are `POST /api/transfers` on the transaction service (`wallet_services/transaction/app.py:66`), top-ups `POST /api/topups` (:82) | `histogram_quantile(0.95, sum by (le) (rate(wallet_request_seconds_bucket{job="wallet", service="transaction", route="/api/transfers"}[30s])))` |
| HAProxy | `haproxy_backend_total_time_average_seconds`, `..._response_time_average_seconds`, `..._connect_time_average_seconds` (gauges, `proxy`; `haproxy_server_*` also `server`) | **No.** The data frontends are `mode tcp` (`db-routing/files/haproxy.cfg:22`), and PgBouncer holds about 20 long server connections (`timeout client/server 30m`, :34-35). TCP "time" is session lifetime, and response time is not measured in TCP mode. All 0 at rest. | none usable |
| PgBouncer | not scraped (no exporter) | would be (`SHOW STATS` avg_xact_time, avg_query_time) | needs a `pgbouncer_exporter` and the PgBouncer admin credentials |
| Postgres | not scraped | `pg_stat_statements` is not installed (not in `shared_preload_libraries`; D83 forbids adding it) | none |
| Load Generator | `loadgen_*` | excluded (the instrument) | |

How the services record it (`wallet_services/context.py:50-89`, read from the
running image, wallet-services-0.2.0-256e24e):
- `_route_label` is `scope["route"].path`, so the label is
  `/api/transfers`;
- `record()` observes `time.perf_counter() - started_at` when the last body
  chunk is sent (D188). Background notification tasks are excluded.

So a transfer's time covers the account check and the database write. The
check is `check_accounts(...)`, an HTTP call to the account service
(`transaction/app.py:70`). The write is `run_transfer(pool, ...)` through
PgBouncer and HAProxy to the leader.

Samples on `fyp` at rest (14:26Z, about 2 min after the restart): only
`/healthz` (about 60 observations per service) and `unmatched` exist. **No
`/api/transfers` series exists until a run sends a transfer.** The
expression returns no sample at rest, and NaN once the series exists but the
window had no requests. I did not send a transfer (that would change `fyp`).

### C.4 OQ68

**A write-latency source exists without a services change:** the
transaction service's `wallet_request_seconds{route="/api/transfers"}`
histogram. Caveats for the brief:
1. It is end-to-end transfer time, account check included. A slow fault on
   the database leader shows in it, and so do a slow account service and
   the 2 s connect and acquire timeouts (`wallet_services/db.py:17-18`).
2. The buckets are coarse above 100 ms (0.1, 0.25, 0.5, 0.75, 1). p95 between
   buckets is linear interpolation.
3. Only the transaction service records it, with one Deployment replica on
   kind. With more replicas the `sum by (le)` already aggregates them.

If a database-only substitute is wanted instead, nothing is scraped today;
the nearest is a `pgbouncer_exporter` (avg_xact_time), which is a new
exporter, not a services change. The smallest services change, if ever
needed, would be a `wallet_db_seconds` histogram around `run_transfer`
(services repository, second brief, D134). I see no need.

### C.5 Staleness and the frozen leader

| Expression | Freshness | While the leader is frozen |
|---|---|---|
| `write_p95` with `rate(...[30s])` | Last sample at most one scrape interval (5 s) plus the scrape duration old; the window covers the last 30 s, so about 6 samples. | The services are still scraped. Writes block, then fail at the 2 s connect or acquire timeouts, or PgBouncer's errors, so failed transfers are observed in the 2.5 s bucket. The value **rises, it does not go stale**. If no transfer finished in the window, `rate` is 0 for every bucket and `histogram_quantile` returns **NaN**. |
| `repl_lag` via option a (through HAProxy) | same 5 s | The exporter's connection to the frozen leader hangs. With `scrape_timeout` 3 s the scrape fails: `up == 0`, and Prometheus writes staleness markers, so the series **returns no sample** from the next evaluation on. After HAProxy marks the leader DOWN (`inter 1s fall 2`) and a new leader exists, the exporter reconnects to it. |
| Any Patroni series of the frozen member | | **No sample**, verified on EKS: in `docs/evidence/p5-s3/c3b/series/raw-patroni_xlog_location.json` the frozen members' series have 35 s and 40 s gaps (no points), with `up == 0` for 6 and 14 points in `panel03-A-scrape-health.json`. |

So with option a the plan's rule (stale after two scrape intervals ->
`skip_stale`) fires during freeze-then-kill, as Section 4.2 rule 2 expects.
`write_p95` does not go stale then. Whether a NaN counts as stale must be
decided (Decisions, item 1).

---

## D. Patroni's switchover interface (D263)

Source read in the running image: `/opt/patroni/lib/python3.13/site-packages/patroni`,
Patroni 4.1.5. Tests in `p6-sandbox` (Section H.1), at C3.

### D.1 Reaching the REST interface

- Headless Service `patroni` in `data`, ports 5432 and 8008. Per member:
  `patroni-N.patroni.data.svc.cluster.local:8008`. Reached from namespace
  `cp-test` in the sandbox without trouble.
- **No `restapi.authentication`** in `infra/charts/data-layer/files/patroni.yaml`
  (`restapi:` at :19-20 has only `listen: 0.0.0.0:8008`), and no `allowlist`.
  `check_access` (`api.py:40-90`) then lets every client call the unsafe
  endpoints. No credentials are needed. None exist to store.
- No NetworkPolicy anywhere on `fyp` (I.4).
- The Secret `patroni-credentials` (keys `superuser-password`,
  `replication-password`) is for Postgres, not REST.

### D.2 `POST /switchover` with `{"leader": "<name>"}` and no candidate: accepted

The handler is `do_POST_switchover` -> `do_POST_failover(action='switchover')`
(`api.py:1163-1256`):
- `leader` is required: without it, 400 "Switchover could be performed only
  from a specific leader" (:1206). Tested: 400.
- An empty or unparsable body gets the generic 400 page (tested).
- `candidate` is optional.
- With no `scheduled_at`, `is_failover_possible` runs first (:1226-1229,
  :1129-1161):
  - 412 "leader name does not match" if `leader` is not the current leader
    (tested with a stale name: **412 in 2 ms**);
  - 412 if no member other than the leader has a status without a
    `failover_limitation()`. The statuses come from
    `ha.fetch_nodes_statuses`, an HTTP GET of each member's `/patroni` with
    `timeout=2, retries=0` (`ha.py:1166-1176`).
- It then writes the failover key to etcd (`dcs.manual_failover`),
  `ha.wakeup()` on the receiving member, and **blocks in
  `poll_failover_result`** (:1095-1127). That polls once a second for
  `max(10, loop_wait) * 2` = 20 polls:
  - 200 `Successfully switched over to "<new>"` once the leader changes;
  - 503 `Switchover failed` if the key disappears without a change;
  - 503 `Switchover status unknown` after 20 polls.

Which replica (no candidate):
1. The leader, on its HA loop, sees the key (`process_manual_failover_from_leader`,
   `ha.py:1734-1771`). It checks `is_failover_possible()` and demotes itself
   ("switchover: demoting myself").
2. Each replica then runs `manual_failover_process_no_leader` ->
   `_is_healthiest_node(members, check_replication_lag=False)`
   (`ha.py:1430-1492`, :1290-1386). It excludes the former leader and gives
   up if another member reports a higher WAL position, or the same position
   with a higher `failover_priority`. The docstring: "it is possible that
   multiple nodes could count themselves as the healthiest because they
   received/replayed up to the same LSN, but this is totally fine" (:1299-1302).
3. **The first that takes the leader key wins.** This is the same rule as an
   automatic failover, except that the maximum-lag check is skipped
   (`check_replication_lag=False`).

Test 1 (14:51:58Z, request to replica patroni-0, leader patroni-1): `HTTP 200`
body `Successfully switched over to "patroni-2"`, 2.152 s. Both replicas were
at the same LSN. patroni-0 logged `Could not take out TTL lock`, and
patroni-2 `Cleaning up failover key after acquiring leader lock...` and
`promoted self to leader by acquiring session lock` (14:52:00.376).

### D.3 Any member accepts it

| Test | Sent to | Result |
|---|---|---|
| 1 | replica patroni-0 | 200, `Successfully switched over to "patroni-2"`, 2.152 s |
| 2 | leader patroni-2 | 200, `Successfully switched over to "patroni-1"`, 2.161 s |

The receiving member only writes the key to etcd. The leader acts on it on
its own loop. When the request goes to the leader, `ha.wakeup()` runs that
loop at once.

### D.4 Timing without `scheduled_at` (kind, C3)

Test 1:
- request at 14:51:58.379 (patroni-0 log);
- leader `demoting myself` at 58.940 (0.56 s, the next HA loop at
  `loop_wait` 1);
- new leader holds the lock at 14:52:00.376 (2.0 s);
- HTTP response at 2.15 s.

So at C3 a 5 s client timeout normally sees the 200. At C0 (`loop_wait` 10,
which `fyp` runs now) the leader only acts on its next loop when the request
goes to a replica, which can take up to 10 s, and the poll allows up to 20 s.
**A 5 s timeout is then too short for the synchronous form.**

### D.5 Frozen leader (cgroup freeze through `chaos-daemon`, sandbox only)

Method: the same `cgroup.freeze` write as `freeze-kill.sh` (my own helper in
the scratchpad, which also thaws). Client: `curl -m 5` from `cp-test`.
Observer: `/cluster` once a second through a healthy member.

| Case | Request | Client sees | What Patroni did |
|---|---|---|---|
| A | to the **frozen leader**, thaw 9.8 s after the freeze (inside ttl 20) | `HTTP 000`, curl exit 28 after 5.020 s | The request sat in the socket backlog. Patroni logged `received switchover request` at 14:53:24.400, **1 ms after the thaw, 8.6 s after it was sent**, then demoted itself: **a switchover after the caller gave up** (patroni-2 leader at 14:53:26.0, TL 4). |
| B | to a **replica** while the leader is frozen; frozen 37 s (past ttl 20), then thawed | timeout after 5.021 s | The replica wrote the failover key (`received switchover request` 14:54:30.619) and polled. The leader's lease expired. patroni-1 took the lock at 14:54:49.301 with `Cleaning up failover key after acquiring leader lock...` (the election used the key with the frozen leader excluded). After the thaw, the old leader logged `demoted self because failed to update leader lock in DCS` and rejoined as a replica. **One leader change, no second action.** |
| C | to a **replica** while the leader is frozen; thaw 9.6 s after the freeze | timeout after 5.025 s | The key stayed in etcd. The leader demoted itself at 14:56:29.231, 0.14 s after the thaw, and patroni-2 took over: **a switchover 8.6 s after the request, 3.7 s after the client gave up.** |
| E | to a **replica**, frozen leader, with `scheduled_at` = now + 2 s | `HTTP 202 Switchover scheduled` in 0.054 s | `/cluster` showed `scheduled_switchover: {at: 14:58:19, from: patroni-1}` while frozen. Thawed 6 s after `at`: the leader logged `WARNING: Found a stale switchover value, cleaning up` (`should_run_scheduled_action`, `ha.py:1700-1730`: a key more than `1.5 * loop_wait` in the past is dropped). **No action.** |
| S (no fault) | `scheduled_at` = now + 3 s | 202 in 0.056 s | Executed at the scheduled second: leader change at about 14:57:36.9, TL 7. |

Further facts:
- An unscheduled key **cannot be cancelled**. `DELETE /switchover` removes
  only a scheduled one (`api.py:1042-1063`: "no switchover is scheduled",
  404 otherwise).
- `/cluster` does not show an unscheduled key. `scheduled_switchover` appears
  only with `scheduled_at` (`utils.py:999-1001`).
- A request sent to the frozen leader and followed by a kill is lost with
  the process: its connection is reset. Not separately tested. It follows
  from case A, where the request was read only after the thaw.

**Answer:** with the synchronous form and a 5 s timeout, the caller sees a
timeout. Patroni may still act after the thaw, whichever member received the
request (cases A and C). That is up to ttl seconds later, and the caller
cannot see or cancel it. If the frozen leader is killed or the lease expires
first, the key is consumed by the failover that follows (case B), so no
second action.

With `scheduled_at` = now + 2 s:
- the answer comes at once (202);
- the pending key is visible in `/cluster` and cancellable;
- a leader that is hung past `at + 1.5 * loop_wait` discards it.

The costs:
- `is_failover_possible` is skipped for scheduled requests (`api.py:1226`):
  no 412 for a stale leader name or for no healthy replica. The leader does
  those checks at execution, and logs and cleans up the key
  (`ha.py:1756-1771`).
- Success must be confirmed by reading `/cluster` afterwards, not from the
  response.
- `scheduled_at` must carry a timezone and lie in the future on the
  receiving member's clock (`api.py:895-918`: 400 without a timezone, 422 in
  the past).

### D.6 `GET /cluster` versus `/leader`

- `GET /cluster` (any member) gives the leader's name, every member's role,
  state, timeline and lag, and `scheduled_switchover`. About 750 bytes,
  2 to 8 ms in the sandbox and on `fyp`.
- It is served from the member's etcd watch cache (`do_GET_cluster`,
  `api.py:538-548` -> `dcs.get_cluster()`, kept current by the etcd3
  `KVCache` watch thread, `dcs/etcd3.py:525-654`). The leader key is current
  to within the watch delay.
- Members' own fields (state, LSN, lag) are written by each member once per
  HA loop, so at most `loop_wait` (1 s at C3) plus the watch delay old.
- `GET /leader` and `GET /primary` are health checks of the member asked:
  200 if it holds the leader lock, 503 otherwise, with that member's
  `/patroni` body. They do not name the leader. On `fyp`: 503 from patroni-0
  (a replica).
- A frozen member's REST interface does not answer. Ask another member with
  a short timeout (as `loadgen-run.sh:281-287` does through the pod proxy).

### D.7 What to record

From `/cluster` just before acting:
- leader name and timeline;
- per replica name, `state` (`streaming`), `lag`, `replay_lag`;
- `scheduled_switchover`.

From the call:
- the member it was sent to, the request body (with `scheduled_at` if used);
- HTTP status and body text (`Successfully switched over to "<x>"`,
  `Switchover scheduled`, `leader name does not match`, ...);
- wall and monotonic stamps before and after, and whether it timed out.

From a follow-up `/cluster` read: the new leader and timeline.

The 412 and 503 bodies are plain text, not JSON.

---

## E. Observability chart changes

### E.1 Scrape jobs and rollout

Add a static job to `files/prometheus.yml`, in the style of the loadgen job
(:73-77):

```yaml
  - job_name: control-plane
    metrics_path: /metrics
    static_configs:
      - targets: ["control-plane.<namespace>.svc.cluster.local:<port>"]
        labels: {pod: control-plane-0}
```

The Prometheus StatefulSet carries `checksum/config: {{ .Files.Get
"files/prometheus.yml" | sha256sum }}` (`templates/prometheus-statefulset.yaml:31`).
So `helm upgrade observability` restarts Prometheus, and its data stays on
the volume (D98, `prometheus.yml:1-3`). Nothing hot-reloads it.

### E.2 Dashboard and panel 3

- One provisioning file: `infra/charts/observability/files/dashboards/failover-overview.json`.
  It is loaded by `templates/grafana-configmap.yaml:43-49` (every
  `files/dashboards/*.json`) with provider path `/etc/grafana/dashboards`.
  Grafana restarts on change through `checksum/provisioning`
  (`templates/grafana-deployment.yaml:21`).
- Panels by id today:

  | id | Title |
  |---|---|
  | 1 | Current Patroni leader |
  | 2 | PostgreSQL timeline |
  | **3** | **Scrape health (state-timeline)** |
  | 4 | Patroni role over time |
  | 5 | Replica replay lag |
  | 6 | etcd leader |
  | 7 | row "Services during a run" |
  | 8 to 12 | services and Load Generator panels |

  **There is no health score panel.** "Panel 3" in the plan clashes with id
  3. `prom-export.sh` names files by panel id (`panel03-A-scrape-health*.json`),
  so reusing 3 would change existing evidence names. Use a new id (13) or
  rename.
- Score with a threshold line in Grafana 13.2.4 time series (not tested in
  this pass). Two ways:
  1. a second query `fyp_cp_threshold` (refId B) drawn as a line. It follows
     the pinned threshold per run and shows changes;
  2. `fieldConfig.defaults.thresholds` with `custom.thresholdsStyle.mode:
     "line"`. Constant only, and not exported by `prom-export.sh` (it exports
     queries).

  Panel 5 has neither (`thresholds` null), so there is no house pattern yet.
  The second query fits D257 (the exported series carry the threshold).

### E.3 `prom-export.sh`

It exports every panel query of `failover-overview.json` automatically
(header :8-10), plus a fixed tuple of raw series at :129:
`for name in ("patroni_xlog_location", "patroni_xlog_replayed_location",
"patroni_replica")`. A new panel query is exported without change. The raw
control plane series (`fyp_cp_signal`, `fyp_cp_score`, `fyp_cp_threshold`,
`fyp_cp_armed`, ...) go into that tuple. Its "negative points of panel 5"
check is keyed to panel 5 and unaffected.

---

## F. Time base and evidence (D224, D247)

### F.1 `lib/issue_time.py`

- Inputs:
  - `SRC`, a text file of `KEY=<wall ns>` lines (`read_kv`, :117-124);
  - the run's `manifest.json` (`clocks.start.wall_ns`, `mono_ns`,
    `schedule_start_mono_ns`);
  - `acks.jsonl` (`sent_at`, `sent_mono_ns`).
- Modes `switchover`, `crash` and `keys` (:168-192). `--json OUT` merges
  `{name: t_s}`.
- Method (`Placer.place`, :90-114): `t_s = (wall_ns - median offset of
  acks rows within 1 s (widened to 5 s if fewer than 10) - schedule_start)
  / 1e9`, with the start-anchor cross-check. It prints two lines per stamp.
- A JSONL of evaluations **does not go in without change**:
  - the CLI reads `KEY=value` lines, not JSON;
  - it prints two lines per stamp (about 240 for a 10-min run);
  - stamps with no acks row within 5 s (before the load starts, after it
    ends, or in a gap) get "no figure".

  The `Placer` class can be reused as is (`Placer(manifest,
  acks).place(name, wall_ns, label)`). The analysis code should import it
  (`infra/scripts/lib` is not a package: a `sys.path` insert, or move it).
  Or add a `jsonl` mode that places every line's `wall_ns` and writes `t_s`
  beside it.
- Clock: on kind every container shares the host's clock, so the offset
  method applies unchanged. On EKS the control plane on `instruments` shares
  `loadgen-0`'s node clock, so the near-stamp offset is exact up to the
  offset's spread. The memory note on WSL clock steps (30 s TimeSync steps,
  VM pauses) applies on kind: the near-offset method is the one that
  survives them, the start anchor is not.

### F.2 Chunked copy-out (D247)

`fetch_run` in `loadgen-run.sh:648-807` is a heredoc Python block, not a
function in `lib/`. Fixed in it:
- parameters `ns pod run_id dest` (:651);
- container `-c loadgen` (`kexec`, :672);
- base folder `/runs/{run_id}` (:666);
- it copies every file of that folder.

It relies on `sh`, `gzip`, `tail -c`, `head -c`, `wc`, `sha256sum` in the
target container. The python:3.13-slim-trixie base has them.

To reuse it for the control plane's JSONL:
1. move it to `infra/scripts/lib/copy_out.py`;
2. add parameters container and base path (or a single file);
3. call it from `loadgen-run.sh` (behaviour unchanged, its tests in
   `tests/copy-out/run.sh` and `fake-kubectl`) and from `cp-ctl.sh fetch`.

Size and sha256 checks and the `--finish` reuse logic come with it.

### F.3 Run metadata and where arm and disarm fit

- `RUN_ID` comes from `loadgen start` (`loadgen-run.sh:499-503`, format
  `r-YYYYMMDDTHHMMSSZ-xxxx`, checked at :502). It is the only per-run ID
  shared by the manifest, the acks and the evidence folder
  (`docs/evidence/runs/<RUN_ID>`, :618).
- `EV_TAG` (default `p4s7`, `eks-run.sh` sets `p5s3`, :129) is the evidence
  prefix and is shared by many runs.
- The plan's `run_id` example (`r-20261128T101500Z-ab12`) matches
  loadgen's format.
- Arm: right after :503 ("4. run started"), before step 5's fault or
  switchover (:505).
- Disarm: after the run ends (:615, "6. run ended"), before the copy-out
  (:803).
- The first schedule seconds before the arm returns fall in the idle file.
  The steady and switchover offsets are 120 s, so no fault is missed.
- `--finish` (:559-) would need a disarm if the driver died after the arm.
  Phase 7's harness decides.

---

## G. Slow faults on kind and on EKS

### G.1 Chaos Mesh 2.8.8 fault types

From the sandbox's `chaos-daemon` (privileged, `hostPID: true`, `SYS_PTRACE`;
`tc`, `iptables`, `ip6tables`, `ipset`, `nsexec`, `toda`, `stress-ng`,
`memStress`, `nsenter`, `ip` all present; `/dev/fuse` on the node, `fuse` in
`/proc/filesystems`):

| Fault | Needs | Tested here |
|---|---|---|
| NetworkChaos `delay` (and `bandwidth` via `tbf`) | `sch_netem` (and `sch_prio`, `sch_tbf`) in the kernel; `tc` in the daemon; with `target`, `ipset` and `iptables` | **Yes**, works (H.3) |
| IOChaos `latency` | FUSE in the kernel and `/dev/fuse`, `ptrace` (the daemon's `toda` swaps the target's mount for a FUSE one); a `volumePath` that is a mount in the container (Patroni: `/home/postgres/pgdata`) | No. Injection briefly stops the target's process to swap file descriptors; untested against Postgres |
| StressChaos CPU or memory | `stress-ng` / `memStress` in the daemon, run in the target's cgroup | No. It slows Postgres only if the container is CPU-limited or the node is saturated: Patroni has no CPU limit on kind (not checked on EKS) |

### G.2 `sch_netem` on Docker Desktop's WSL2 kernel: available as a module, autoloads

```
$ docker exec fyp-worker uname -r          6.18.33.2-microsoft-standard-WSL2
$ zcat /proc/config.gz | grep ...           CONFIG_NET_SCH_NETEM=m  CONFIG_NET_SCH_PRIO=m  CONFIG_NET_SCH_TBF=m
                                            CONFIG_IFB=m  CONFIG_FUSE_FS=y  CONFIG_MODULES=y
/lib/modules/6.18.33.2-microsoft-standard-WSL2/kernel/net/sched/sch_netem.ko   (present, also inside the kind node)
/proc/modules before: no sch_netem (only sch_fq_codel)
```

After the sandbox's first NetworkChaos: `sch_netem 20480 1 - Live` and
`sch_prio 12288 1 - Live` in the node's `/proc/modules`. The kernel loaded
them on demand. The kernel is shared with `fyp`.

### G.3 AL2023 on EKS: in the default image, verified (package contents)

- The AL2023 core repository's `filelists.xml.gz` for aarch64 (anonymous,
  `cdn.amazonlinux.com/al2023/core/guids/ef51fd8b.../aarch64/`, streamed, not
  kept) lists `sch_netem.ko(.zst)` in the base kernel package itself, not in
  a `modules-extra` package:
  `kernel6.18 6.18.62-127.179.amzn2023 /lib/modules/6.18.62-127.179.amzn2023.aarch64/kernel/net/sched/sch_netem.ko.zst`.
  This is the exact kernel on the step 2 EKS nodes
  (`p5-s3-context.md` B.2: `kernel 6.18.62-127.179.amzn2023.aarch64`). The
  same holds for every 6.18 build in the list, and for `kernel` and
  `kernel6.12`.
- The EKS AMI's `templates/al2023/provisioners/install-worker.sh`
  (awslabs/amazon-eks-ami, main) installs `${KERNEL_PACKAGE}-devel` and
  `-headers` with `KERNEL_PACKAGE=kernel6.18` on 6.18 and versionlocks
  `kernel*`. The base kernel package is the image's kernel.
- Verified: the module file ships in the installed package. **Not verified:**
  that it autoloads on an EKS node (needs a NetworkChaos on EKS; first chance
  2 Dec). The web search found no AWS statement either way. Alibaba Cloud
  Linux keeps netem in `kernel-modules-extra`, which is where the plan's
  worry comes from; AL2023 does not.

### G.4 Leader only; changing or ramping

- Leader only: `selector: {pods: {data: [<leader>]}}`, optionally with
  `direction: to` and `target` (the replicas) to delay only replication
  (H.3). The leader's name must be read from `/cluster` when the experiment
  is created. Chaos Mesh does not follow a later leader change.
- **A running experiment cannot be changed:** `kubectl patch networkchaos
  p6-ramp ... latency 80ms` -> `admission webhook "vnetworkchaos.kb.io"
  denied the request: Cannot update chaos spec`. tc still showed 20 ms.
- A ramp is a sequence: delete and create a new experiment per step, or a
  Chaos Mesh `Workflow` with `Serial` steps, each a NetworkChaos with its own
  `duration`. `duration` ends an experiment by itself (status
  `AllRecovered=True`, tc back to `noqueue`).

---

## H. Sandbox

### H.1 Setup

Before:
- `kind get clusters`: `fyp`;
- `free -m`: total 15543, used 4594, free 2827, buff/cache 8444, available
  10948;
- `docker stats --no-stream`: fyp-control-plane 18.6% 1.868 GiB,
  fyp-worker 372.6 MiB, fyp-worker2 395.3 MiB, fyp-worker3 344.9 MiB
  (of 15.18 GiB).
- The `free` column was under 4 GiB, `available` over 10 GiB. I asked; the
  user chose "available". `fyp` was not stopped or paused.

Created:
- `kind create cluster --name p6-sandbox --config <scratch>/kind.yaml
  --kubeconfig <scratch>/kubeconfig`: 1 control plane and 3 workers labelled
  `topology.kubernetes.io/zone` `sb-1a/1b/1c`, on `fyp`'s node image
  `kindest/node:v1.36.4@sha256:099e0493...`. `~/.kube/config` unchanged.
- `create-secrets.sh` with `KUBECONFIG` = the sandbox (context
  `kind-p6-sandbox`). Then `helm install data-layer ... -f values.yaml -f
  values-local.yaml --disable-openapi-validation`. Patroni 4.1.5, PostgreSQL
  17.11, leader patroni-1 TL 1.
- `chaos-mesh-install.sh` with the sandbox `KUBECONFIG`: cached tarball,
  `values-local.yaml`, rollout OK. Its last step, the webhook check, failed
  with `ERROR: namespace experiment does not exist` (the sandbox has no
  `experiment`). The NetworkChaos experiments later were admitted and
  injected, so the webhook works.
- C3: **`patroni-config.sh C3` cannot target the sandbox without a change.**
  It honours `KUBECONFIG` but refuses when `loadgen status` cannot be read:
  `ERROR: could not read loadgen status (exit 1: ... namespaces "experiment"
  not found ); nothing changed`. I used `p5-s3-context.md` G.2's command:
  `kubectl -n data exec patroni-1 -c patroni -- patronictl edit-config
  --force -s ttl=20 -s loop_wait=1 -s retry_timeout=3` -> `Configuration
  changed`. `show-config`: `loop_wait: 1`, `retry_timeout: 3`, `ttl: 20`.
- Test pods: `cp-test/client` (Patroni image, for curl from another
  namespace) and `data/bench` on the control-plane node (Patroni image,
  `PGPASSWORD` from `patroni-credentials` through `secretKeyRef`, never
  printed).

### H.2 Section D's tests

In D.2 to D.6: two switchovers without a fault, cases A, B, C, E with a
frozen leader, one scheduled switchover (S), and the 400 and 412 refusals.
Timelines 1 -> 7.

### H.3 Slow fault: NetworkChaos delay on the leader

Load: `pgbench -i -s 5`, then `pgbench -c 4 -j 2 -R 50 -T 245 -P 5
--progress-timestamp -N` against the leader patroni-1 directly (no HAProxy
in the sandbox). Sampler: the leader's `pg_stat_replication` every 2 s
(`write_lag`, `flush_lag`, `replay_lag` in seconds, `pg_wal_lsn_diff(pg_current_wal_lsn(),
replay_lsn)`).

Phases:
- phase 1: NetworkChaos `p6-delay-repl`, `delay 200ms`, `direction: to`,
  `target` = the two replicas, `duration: 120s` (the fault the prompt asks
  for);
- phase 2 (added, 60 s): `p6-delay-all`, `delay 50ms`, `direction: to`, no
  target (all of the leader's egress, so client replies too).

| Phase | Replay lag, max over replicas (s): median / max | Bytes behind: median / max | pgbench tps | In-transaction latency (lat minus schedule lag), ms: median / max |
|---|---|---|---|---|
| 0 baseline (30 s) | 0.004 / 0.010 | 0 / 560 | 48.2 | 5.7 / 5.9 |
| 1 delay to replicas 200 ms (120 s) | **0.206 / 0.496** | 3,744 / 192,232 | 50.0 | **5.1 / 6.1** |
| 2 delay to all 50 ms (60 s) | 0.055 / 0.071 | 60 / 49,104 | 16.0 | **255.2 / 256.6** |
| 3 after | 0.004 / 0.032 | 0 / 65,384 | 49.0 | 5.1 / 13.8 |

Reading:
1. **A delay on replication moves `repl_lag` and not write latency.**
   Replication is asynchronous, so commits do not wait for the replicas. The
   score's `repl_lag` half moves within the first 2 s sample; `write_p95`
   would not move.
2. **A delay on all of the leader's egress moves both.** Write latency rises
   about 50 times (5 round trips of 50 ms per `-N` transaction). Above
   capacity the queue grows: pgbench's latency including schedule lag
   reached 41 s, which in the services would show as timeouts, the 2.5 s
   bucket and 5xx.
3. No failover in either phase: patroni-1 stayed leader on TL 7 throughout.
   The Patroni and etcd traffic coped with 50 ms. 200 ms to the replicas
   does not touch etcd.

So on kind the score can move under a network delay. Which half moves
depends on the delay's target. Measured with `pgbench` and the raw view,
not the Prometheus expressions (no exporter, no wallet in the sandbox).

Removal: after each `duration`, `AllInjected=False AllRecovered=True`.
`nsenter -t <leader pid> -n tc qdisc show` on the leader's node showed `qdisc
netem 5: dev eth0 parent 1:4 limit 1000 delay 200ms` (under a `prio`
qdisc) during phase 1, and `qdisc netem 1: dev eth0 root ... delay 50ms`
during phase 2. Afterwards: `qdisc noqueue 0: dev eth0 root`. The
G.4 ramp test experiment was deleted the same way and also left `noqueue`.
All NetworkChaos objects were deleted (`No resources found`) before the
cluster was deleted.

### H.4 Clean-up

- Docker rule repeated before the delete (same engine, PID 16039).
- `kind delete cluster --name p6-sandbox`: `Deleted nodes:
  ["p6-sandbox-worker" "p6-sandbox-worker2" "p6-sandbox-worker3"
  "p6-sandbox-control-plane"]`.
- `kind get clusters`: `fyp`, the same as before.
- `~/.kube/config` md5 unchanged.
- The scratchpad folders (sandbox kubeconfig, manifests, logs, the EKS AMI
  script copy) are deleted after this report is written.

---

## I. `fyp` as it stands

### I.1 Nodes

| Node | `fyp.io/role` | Taints | Allocatable |
|---|---|---|---|
| fyp-control-plane | none | `node-role.kubernetes.io/control-plane:NoSchedule` | 16 CPU, 15.2 GiB |
| fyp-worker, fyp-worker2, fyp-worker3 | none | none | 16 CPU, 15.2 GiB each |

**No node carries `fyp.io/role` on kind.** The plan's "the node that
carries the `instruments` role label" does not exist on kind. The
equivalent is `fyp-control-plane`. It runs `prometheus-0`, Grafana and
`loadgen-0` (and HAProxy, PgBouncer, Traefik and the four services), and
hosts no Patroni or etcd pod. The kind chart values must use the
`node-role.kubernetes.io/control-plane` selector and toleration, as
`loadgen/values-local.yaml:21-27` does.

### I.2 Patroni

```
patroni-0 Replica streaming TL10 lag 0 | patroni-1 Replica streaming TL10 lag 0 | patroni-2 Leader running TL10
show-config: loop_wait: 10, retry_timeout: 10, ttl: 30, postgresql {...as bootstrapped}
history (last): 9 | 218103968 | 2026-11-26T14:24:44.610409+00:00 | patroni-2
```

**`fyp` is at C0** (explicit `loop_wait: 10, retry_timeout: 10, ttl: 30`).
The user has not applied C3 yet (D267).

### I.3 Chaos Mesh

- Release `chaos-mesh` rev 1 `deployed`, chart 2.8.8, in `chaos-mesh`
  (23 Nov).
- Pods: `chaos-controller-manager` 1/1 on fyp-worker, `chaos-daemon` on the
  three workers. None on the control plane.
- No experiment objects: podchaos, networkchaos, iochaos, stresschaos,
  timechaos, httpchaos, dnschaos, schedules, workflows all 0.

Other releases, all rev 1 `deployed`, 20 Nov: `data-layer`, `db-routing`,
`loadgen`, `observability` (prom-3.13.2_graf-13.2.4), `traefik`, `wallet`.

### I.4 Namespaces and NetworkPolicies

Namespaces: `chaos-mesh`, `data`, `default`, `experiment`, `ingress`,
`kube-node-lease`, `kube-public`, `kube-system`, `local-path-storage`,
`monitoring`, `wallet`. `kubectl get networkpolicy -A`: `No resources found`.

### I.5 Room on the instruments-equivalent node

`fyp-control-plane`: requests CPU 1650m (10%) and memory 1602Mi (10%),
limits memory 4564Mi (29%), of 16 CPU and 15.2 GiB. 100m / 128Mi fits many
times over. On EKS the `instruments` node is an m6g.large; its headroom is
in `p5-s2-context.md` Section D, which this pass did not recheck.

---

## J. Anything else

1. **Placement on kind (I.1).** The plan's 3.1 sentence about the
   `instruments` label is EKS-only. On kind use the control-plane node, as
   loadgen does.
2. **Panel 3 is taken** by "Scrape health" (E.2).
3. **D263's synchronous call and 5 s timeout conflict (D.4, D.5).** At C0 a
   switchover can take longer than 5 s to answer. A timeout does not mean
   nothing happened: the key persists and can act after a thaw. The plan's
   "never retries a failed switchover" plus the latch are still right. "A
   failed call is a result to report" must say that a timeout's outcome is
   unknown until `/cluster` is read again.
4. **`scheduled_at` skips Patroni's pre-checks (D.5).** If used, the gate
   "at least one replica is streaming" (plan 4.4 item 2) is the only
   pre-check. Patroni rechecks at execution and drops the key if no replica
   is healthy.
5. **The stale rule hits only `repl_lag` (C.5).** During freeze-then-kill,
   `write_p95` keeps being scraped and rises, or becomes NaN. With
   `skip_stale` on either signal, the record is `skip_stale` (as the plan
   expects). If only an all-stale rule were used, `write_p95` alone could
   cross the threshold during a hang. In `act` mode that would send a
   switchover to a frozen leader, which is case A/C, a switchover after the
   thaw. Section 4.2 rule 2 as written ("a signal with no sample ... is
   stale. The evaluation is logged with decision `skip_stale`") prevents it.
   The brief should keep it per signal.
6. **`/api/transfers` series only exist after a run (C.3).** A control plane
   started on a fresh cluster logs `skip_stale` (or NaN) for `write_p95`
   until the first transfer. That is expected in `log` mode between runs.
7. **`patroni-config.sh` refuses without `loadgen-0` (H.1).** Not a problem
   on `fyp`. Its idle check would also need to know about an armed control
   plane if phase 7 wants that.
8. **Correction 53 and the push are owed before 2 Dec (A.2, A.3).**
9. **The prompt's Docker rule 1 with `pgrep -f` gives a false positive**
   from the agent's own shell (Docker record). The bracket form
   `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` does not.
10. **`check-eks-values.sh`'s header says "five"** charts (B.4). It
    becomes six. Not a behaviour issue.

---

## Facts the brief must not get wrong

1. Correction 53 is not committed and has no tests. `bootstrap-eks.sh:445`
   still runs `helm list -A`. origin `main` is `c0afeca`, 11 commits behind.
   `p5-s3-baseline` is not on origin.
2. `fyp` is at C0 today. Nodes have no `fyp.io/role` on kind. The
   instruments-equivalent node on kind is `fyp-control-plane` (taint
   `node-role.kubernetes.io/control-plane:NoSchedule`).
3. No `postgres_exporter` and no PgBouncer exporter are scraped. Patroni
   4.1.5 `/metrics` has no lag as the leader sees it. Panel 5's expression
   (forbidden) is the only lag in Prometheus today.
4. The write-latency source is `wallet_request_seconds_bucket{job="wallet",
   service="transaction", route="/api/transfers"}`: a histogram with
   default buckets, recorded at the last body chunk (D188), including the
   account check. HAProxy timings are meaningless (`mode tcp`).
   `pg_stat_statements` is not installed.
5. Patroni REST has no authentication; any member accepts `POST
   /switchover`; `leader` is required and `candidate` optional.
6. Without `scheduled_at` the call blocks until done (2.15 s at C3 on kind,
   up to about 20 s by design). The key it writes persists, cannot be
   cancelled, is not shown in `/cluster`, and can act after a thaw, after
   the caller's timeout.
7. With `scheduled_at` the call returns 202 at once. The key shows in
   `/cluster`, `DELETE /switchover` cancels it, and a hung leader drops it
   as stale after `at + 1.5 * loop_wait`. Patroni's 412 pre-checks are
   skipped.
8. With no candidate, Patroni picks the replica with the highest WAL
   position, then `failover_priority`. On a tie, whoever takes the lock
   first wins. The maximum-lag check is skipped.
9. `GET /leader` is a health check of the member asked, not a lookup. Use
   `GET /cluster`.
10. `sch_netem` autoloads on Docker Desktop's WSL2 6.18.33.2 kernel. It
    ships in AL2023's base `kernel6.18` package, including
    6.18.62-127.179.amzn2023.aarch64 (file verified, EKS autoload not).
11. A NetworkChaos spec cannot be updated (webhook: "Cannot update chaos
    spec"). Ramps are sequences.
12. A delay to the replicas only moves replication lag, not write latency.
    A delay on all of the leader's egress moves both.
13. The release must be named after its chart folder (`control-plane`) for
    `loadgen-run.sh`'s EKS release record. `eks-down.sh` and the label reads
    need no change.
14. `fetch_run` is inline in `loadgen-run.sh` with container `loadgen` and
    `/runs/<id>` hard-coded. `issue_time.py`'s CLI reads `KEY=value` files,
    not JSONL.
15. The ECR Public policy lists four `fyp/*` repositories; control-plane is
    the fifth. The trust policy needs no change.

---

## Decisions the brief has to make

1. **Signal sources and expressions (OQ68: no change outside this repository
   is needed for either).**
   - `write_p95`: `histogram_quantile(0.95, sum by (le)
     (rate(wallet_request_seconds_bucket{job="wallet",service="transaction",
     route="/api/transfers"}[30s])))`. Decide:
     - whether D261's "30 s window mean" means this `rate[30s]` quantile, or
       the mean of 6 instant p95s over shorter windows (for example
       `avg_over_time(<p95 over [10s]>[30s:5s])`);
     - how NaN (no transfers) is treated: as stale (`skip_stale`), or as
       0 / steady.
     - Evidence: C.3, C.5.
   - `repl_lag`: options a to d in C.2. Evidence for a (one
     `postgres_exporter` through HAProxy's write port with a custom
     `pg_stat_replication` query, seconds via `coalesce(replay_lag,0)`):
     - one scrape, leader's view, follows the leader;
     - new pieces: an image, a scrape job, a Secret in `monitoring` and a
       role that can read the lag columns (lab superuser copied, or a
       `pg_monitor` role created by a Job);
     - its own metric names, to be verified against the pinned exporter
       version.
     Option c (the control plane's own SQL) is less work but conflicts with
     D259. Either way, use seconds, not bytes (H.3).
2. **The switchover request.**
   - Member: any. Prefer a healthy replica's REST interface, read from
     `/cluster`, so the request never lands in a frozen leader's backlog
     (case A).
   - Body: `{"leader": "<from /cluster>"}`. Synchronous or with
     `scheduled_at` = now + 2 s:
     - synchronous: Patroni's pre-checks and a definite 200 at C3, but a 5 s
       timeout is too short at C0 and a timeout can act later (cases A, C);
     - scheduled (recommended): 202 in about 55 ms, visible, cancellable,
       dropped if the leader hangs (case E, S); success is read from
       `/cluster` afterwards; pre-checks become the control plane's own
       gates.
   - Credentials: none.
   - Timeout: 5 s is fine for the scheduled form. For the synchronous form
     it must exceed `max(10, loop_wait) * 2` (20 s), or the timeout must be
     treated as "unknown, latched".
   - Hung leader: the action gate should refuse when `repl_lag` is stale
     (the leader's scrape failed) and the latch must hold after any
     timeout. Evidence: D.2 to D.6.
3. **Controller kind and log volume.** A one-replica StatefulSet with
   `volumeClaimTemplates` and `persistentVolumeClaimRetentionPolicy` Retain,
   no `storageClassName` in `values-eks.yaml` (as Prometheus D98 and loadgen
   D180). Pros: copy-out by `kubectl exec`, survives a pod restart, same
   pattern for `check-eks-values.sh`. Alternatives: a Deployment with
   `emptyDir` (logs lost on restart, which breaks plan check 1's evidence)
   or writing to the loadgen volume (couples instrument and treatment,
   against 4.2 rule 1).
   - Namespace: `monitoring` (near Prometheus), `experiment` (near loadgen,
     the same namespace check as loadgen's helper), or a new
     `control-plane` namespace (needs a manifest like
     `namespace-experiment.yaml` and steps in both bootstraps).
4. **Reuse of copy-out and `issue_time.py`.**
   - Copy-out: move `fetch_run` to `lib/copy_out.py` with container and
     path parameters. `loadgen-run.sh` calls it unchanged; its copy-out
     tests are kept.
   - Time placement: add an `issue_time.py jsonl` mode, or import `Placer`
     from the analysis code. Decide what happens to lines with no acks row
     within 5 s (before and after the load): the start-anchor value, marked,
     or "no figure". Evidence: F.1, F.2.
5. **Slow fault for check 4 on kind.**
   - NetworkChaos delay on the leader works on `fyp`'s kernel. To move both
     signals: `delay` on all of the leader's egress (50 ms moved write
     latency 5 -> 255 ms and lag to 0.05 s).
   - To move `repl_lag` only: `direction: to` with the replicas as `target`
     (200 ms -> lag 0.2 s, latency flat).
   - With the wallet services in the path, 50 ms per round trip on the
     leader may already exceed PgBouncer and service timeouts at 50/s.
     Start lower (10 to 20 ms) or ramp by a sequence of experiments.
   - Fallback if `sch_netem` fails on EKS on 2 Dec: StressChaos is unlikely
     to move anything without a CPU limit. IOChaos latency on
     `/home/postgres/pgdata` is untested and intrusive (toda swaps the mount
     on a running Postgres). Test it in a sandbox before relying on it.
6. **Panel id and threshold line.** A new panel id (not 3), with the
   threshold as a second query `fyp_cp_threshold` so it is exported (E.2,
   E.3).
7. **Arm and disarm points** in `loadgen-run.sh` (F.3): after :503 and
   before :803 (phase 7 builds it, but the `cp-ctl.sh arm` interface must
   take loadgen's `RUN_ID`).

### Estimate (hours, Claude Code time on kind; user steps not included)

| Part | Hours | Notes |
|---|---|---|
| Service: loop, Prometheus client, score module, gates and latch, Patroni client (scheduled form plus `/cluster` reads), JSONL writer, metrics, `/status`, `/config`, `/arm`, `/disarm` | 8 | `recommend` mode +2 (stretch) |
| Tests: score, gates, stale and NaN handling, Patroni client against a stub (202, 412, timeout), records, config 409 | 5 | |
| Chart: StatefulSet, Service, PVC, values-local/eks, helpers' checks; `check-eks-values.sh` row | 3 | |
| Image workflow, Dockerfile, IAM record, `pin-image.sh` row | 2 | plus user: ECR repo, policy, push (about 0.5 h) |
| Scripts: `cp-ctl.sh`, `lib/copy_out.py` refactor with tests, bootstrap steps (both), `eks-run.sh` list | 5 | |
| Observability: scrape job, panel, `prom-export.sh` tuple | 2 | |
| `repl_lag` source (option a: exporter, query, Secret, role) | 4 | 1 for option c |
| `issue_time.py` JSONL mode or analysis import, with a test | 1.5 | |
| Acceptance on kind (plan step 3) with fixes | 5 | |
| **Total** | **about 35** | 27 to 29 Nov plus 30 Nov acceptance is tight but fits; `recommend` mode is the first cut under D258 |
