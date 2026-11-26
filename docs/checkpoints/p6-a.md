# P6 Stop 1: Phase A, the control plane built (no cluster changes)

Date: 27 Nov 2026. Brief `docs/briefs/CC_Brief_P6_ControlPlane.md` with
corrections 1 to 13. Nothing in Phase A changed `fyp` or AWS. Docker was used
for three local checks only (an image `--help` and run, `promtool`, a local
build), each after the Docker rule: engine `docker-desktop | Docker Desktop`,
`kind get clusters` = `fyp`, kind-fyp server `https://127.0.0.1:37191`, both
before and after. No tag (Section 6).

## 1. Commits

| Commit | What |
|---|---|
| `e97b548`, `868dcfb`, `20fd498`, `33fac6a` | Phase 0 docs: P5-S3 corrections 51 to 53, plan v1.2 and the context pass prompt, the context pass, this brief |
| `1a4e91d`, `a0b5584` | Correction 53 (`TIDY DONE 1a4e91d`) and its notes line |
| `374a20b` | Plan v1.3, alone (correction 11) |
| `d93dc0b` | Brief corrections 1 to 13; P5-S3 notes line (correction 1) |
| `6200880` | 4.2 the service |
| `9814234` | 4.3 the chart |
| `0187b4f` | 4.4 observability and `create-exporter-secret.sh` |
| `4657def` | 4.5 image, workflow, IAM records, `pin-image.sh` |
| `af14568` | 4.6 scripts |

`main` up to `a0b5584` and the tags `p5-s3-a-code` and `p5-s3-baseline`
are on origin (pushed 26 Nov at the user's request). Everything after
`a0b5584` is local.

## 2. What was built

**Service (`infra/control-plane/`, fyp-control-plane 0.1.0).**
- `score.py` uses the standard library only. `Params.from_dict` refuses
  anything D261 forbids: c not above b, a weight outside 0 to 1, weights that
  don't sum to 1 within 1e-9, a window other than 30 s, or a missing or extra
  signal.
- `signals.py` runs three instant queries per signal at one evaluation time,
  using the brief's expressions. A signal is stale when any query fails, the
  value is empty or NaN, or the newest sample is older than 10 s. Stale is
  judged per signal.
- `patroni.py`:
  - `/cluster` reads use a 2 s budget in total, and each member gets
    min(1 s, time left), in the order patroni-0, -1, -2 (correction 9);
  - `POST /switchover` sends `{"leader", "scheduled_at": now + 2 s
    "+00:00"}` to the first streaming replica, with a 5 s timeout;
  - the confirm step reads `/cluster` every 1 s for 15 s, then records
    `switched` or `no_change`, or sends `DELETE /switchover` and records
    `cancelled`.
- `loop.py`:
  - one tick every 5 s on the monotonic clock; an overrun is counted and
    not queued;
  - gates in order: latched, cooldown (idle only, 120 s), cluster_read,
    leader_present, replica_streaming, no_pending;
  - the latch, or the idle last-action time, is set before sending;
  - the send is never retried;
  - the confirm runs in the background and writes an `action_result` line
    with `ref_seq`.
- `records.py` writes one JSON line per evaluation, every field present on
  every line, flushed per line and fsynced on disarm.
- `metrics.py` uses a collector, so stale values are absent (a gap), never
  an old number.
- `server.py` (Starlette) serves `/healthz`, `/metrics` and `/status`.
  `PUT /config`, `POST /arm` and `POST /disarm` answer 127.0.0.1 only (403
  otherwise), give 409 while armed or when not armed, and 422 for a bad body.
  `recommend` is refused.
- `cli.py` provides `serve`, `ctl` (stdlib only) and `self-check`.

**Chart (`infra/charts/control-plane/`).**
- Guards: the namespace must be `experiment`, the digest must be sha256 and
  64 hex, and `params` must have its keys.
- One-replica StatefulSet, `data` 1Gi with Retain, a read-only root
  filesystem, uid 10001, no service-account token, probes on `/healthz`.
- Headless Service on 8080; params ConfigMap with a checksum annotation.
- Kind values: `kind-placeholder-0` and the control-plane node selector and
  toleration. EKS values: `eks-uncalibrated` and `fyp.io/role: instruments`,
  with no `storageClassName`.

**Observability.**
- postgres_exporter Deployment, Service (9187) and the queries ConfigMap.
  The query file is `files/postgres-exporter-queries.yaml`, with
  `cache_seconds: 0`.
- Scrape jobs `postgres-exporter` and `control-plane`.
- Panel 13 "Predictive health score": A `fyp_cp_score`, B
  `fyp_cp_threshold` drawn dashed, C `fyp_cp_signal{kind="norm"}`. Panel 14
  "Replication lag (leader's view)". Ids 1 to 12 are unchanged; the file
  round-trips byte for byte.
- `prom-export.sh` gains the five raw series.

**Image and records.**
- The Dockerfile has no SSH mount, git, openssh or known_hosts. It runs
  `uv sync --frozen --no-dev --no-editable --extra server` as user 10001.
- `.github/workflows/control-plane-image.yml`:
  - paths filter `infra/control-plane/**`;
  - tests gate the push (`uv sync --frozen --extra server`, pytest);
  - multi-arch build, index check;
  - self-check asserts Python 3.13, `fyp_control_plane == project.version`,
    the four pins, `imports` and no uvloop.
- IAM records list `fyp/control-plane`; `pin-image.sh` has the row
  `fyp/control-plane -> infra/charts/control-plane/values-local.yaml
  controlPlane.image.digest`.

**Scripts.**
- `lib/copy_out.py` holds fetch_run's method, unchanged, with arguments
  `NS POD CONTAINER BASE DEST [FILE...]`. `loadgen-run.sh`'s `fetch_run` is
  one call to it.
- `cp-ctl.sh` does `status`, `config`, `arm`, `disarm` and `fetch`. Fetch
  checks size, sha256 and line count, and refuses while the run is armed or
  when the destination differs.
- `issue_time.py jsonl RUN_DIR IN OUT` adds `t_s`, `t_s_method`
  (near/anchor/none), `t_s_rows` and `t_s_window`, and prints a FLAGGED
  summary when any line falls back to the anchor.
- `loadgen-run.sh` with `CP_ARM=1`:
  - pre-run status: the control plane must be idle; the pre-arm mode,
    threshold and params_id go into the meta (correction 7);
  - arm after `4. run ... started`, with the armed status written to
    `${EV}.control-plane.json`;
  - a failed arm stops loadgen and dies before the fault or switchover;
  - disarm after `6. run ended`;
  - fetch and `issue_time.py jsonl` after the copy-out.

  A failed disarm or fetch is reported and does not change any verdict.
  Without `CP_ARM` nothing changes.
- `bootstrap-local.sh`: `create-exporter-secret.sh` in step 5
  (correction 4), the exporter rollout wait in step 6, and a new step 13 for
  `control-plane`.
- `bootstrap-eks.sh`: the secret script in step 7, before the observability
  install, and a new step 12 for `control-plane` that checks `cp-ctl.sh
  status` says mode `log`. The release check from correction 53 stays the
  last step (18/18).
- `eks-run.sh` allows `cp-ctl.sh` and `create-exporter-secret.sh`.

## 3. Exit checks

| Check | Result | Evidence |
|---|---|---|
| 1. Static | `shellcheck -x` clean on every script and suite; `bash -n` clean. All 19 script suites pass (new: candidate-summary, cp-ctl, cp-hook, issuer-record, release-table; extended: copy-out, eks-down, issue-time case 3, secret-scripts section 4). Control plane pytest: 56 passed. Loadgen pytest: 37 passed | `docs/evidence/p6/a-shellcheck.txt`, `a-suite-*.txt`, `a-pytest-*.txt` |
| 2. Renders | control-plane and observability render with both values files. `CHECK-EKS-VALUES: PASS` on six charts. **The control-plane digest is the all-zeros placeholder** until CI builds the image and `pin-image.sh` runs | `a-renders.txt`, `a-render-*.yaml`, `a-check-eks-values.txt` |
| 3. Scope | `git diff --stat 33fac6a HEAD`: 82 files. Every one is a Section 4 file, a correction 53 file (P5-S3 brief), a docs file (brief corrections, plan v1.3, notes), or the one item below | `a-scope.txt` |

Outside Section 4's list: `infra/scripts/tests/report-print/run.sh`, one
line. Its check "fetch_run default still 4" now reads `lib/copy_out.py`,
where the default moved under 4.6 item 1. No other change to that suite.

Extra checks run with Docker, all local:
- `postgres-exporter:v0.21.1 --help` lists every flag the chart uses, and
  marks the 15 disabled collectors "(default: enabled)".
- A run with the chart's arguments against a closed port gave only `go_*`,
  `process_*`, `pg_up`, `pg_exporter_*` and `postgres_exporter_*`. The
  password is masked in its logs.
- `promtool check config`: SUCCESS.
- The control-plane image built for amd64 passed `self-check`
  (Python 3.13.18, every pin), and served with a read-only root filesystem
  as uid 10001.

## 4. Section 8 confirmations and correction 2

1. The superuser is `postgres` (`data-layer/files/patroni.yaml:49`). The
   HAProxy write port is `:5000` (`db-routing/files/haproxy.cfg:67-68`).
   `sslmode=disable`, because Postgres has no SSL settings.
2. postgres_exporter **v0.21.1**:
   - `quay.io/prometheuscommunity/postgres-exporter@sha256:a88794758ad461c75f3825b51cde4bde730bdff04b3b24d00efe14217e41f615`;
   - an OCI index whose body hash equals `docker-content-digest`, listing
     linux/amd64 and linux/arm64 (plus armv7 and ppc64le);
   - image user `nobody`, entrypoint `/bin/postgres_exporter`, port 9187.

   Flags:
   - `--disable-default-metrics`;
   - `--no-collector.<name>` for the 15 collectors on by default:
     `database`, `locks`, `replication`, `replication_slots`, `roles`,
     `settings`, `stat_activity`, `stat_archiver`, `stat_bgwriter`,
     `stat_database`, `stat_progress_vacuum`, `stat_replication`,
     `stat_user_tables`, `statio_user_tables`, `wal`;
   - `--extend.query-path=/etc/postgres-exporter/queries.yaml`;
   - `--datasource.uri=haproxy.data.svc.cluster.local:5000/postgres?sslmode=disable&connect_timeout=2`;
   - `DATA_SOURCE_USER` and `DATA_SOURCE_PASS` (from the Secret) as env vars.

   **Deprecations:**
   - `--extend.query-path` says "(DEPRECATED)" in `--help` and logs `The
     extended queries.yaml config is DEPRECATED` at start; it still works
     in v0.21.1.
   - `--disable-settings-metrics` was removed in v0.20.0; `--no-collector.settings`
     replaces it.
   - The `DATA_SOURCE_URI` env var is deprecated for removal in v0.22.0;
     the flag is used instead. `DATA_SOURCE_USER` and `DATA_SOURCE_PASS`
     are not deprecated.
3. Loadgen's pins: starlette 1.7.0, uvicorn 0.54.0, httpx2 2.13.1,
   prometheus-client 0.26.0. Same base and uv images; the local build works.
4. `loadgen-run.sh` hook points as committed:
   - pre-run status after the meta write (around :569);
   - arm after `4. run ... started` (:591);
   - disarm after `6. run ended` (:728);
   - fetch after the acks line-count check (:781).
5. `wallet_request_seconds_count` has the same labels as the buckets,
   without `le`.
6. Clocks: on kind one kernel clock serves every pod, so there's no
   disagreement. A WSL step is seen by both sides; the worst case is
   `no_change` or `cancelled`, never an unsafe action.

**Correction 3** (read-only):
- HAProxy closes sessions to a server it marks down:
  `on-marked-down shutdown-sessions` at `haproxy.cfg:87` (patroni_primary)
  and `:103`.
- v0.21.1 has no connection-lifetime option. The custom-query server keeps
  one pooled connection (`exporter/server.go:84-89`), pings it at every
  scrape, and on failure closes it and reconnects with one retry
  (`server.go:167-200`).
- Choice: no extra setting. `cache_seconds: 0` is set explicitly. At most
  one scrape fails, in the moment before HAProxy cuts the session to the
  demoted leader. Check 9 tests the 30 s resumption.

## 5. Decisions taken without the user (Phase A rule: the safer reading)

1. **`/approve` is not built** (recommend mode, D264 stretch): the route is
   absent and `recommend` is refused by `PUT /config`.
2. **Control routes answer 127.0.0.1 only** (403 otherwise), as loadgen's
   run routes do. `cp-ctl.sh` reaches them through `kubectl exec`.
   `/status` and `/metrics` stay open to the Service.
3. **`seq` restarts at 1 on every arm** (and on disarm), so each run's file
   counts from 1. `ref_seq` refers to the same file.
4. **`disarm` waits for a pending confirm** (at most about 16 s), so the
   `action_result` line lands in the run's own file.
5. **The act line holds the send's result** as `action.outcome`
   (`accepted` or `send_failed`). `action_result` follows in every case,
   with `switched`, `no_change` or `cancelled`. `fyp_cp_actions_total` counts
   `send_failed` and the three confirm results.
6. **`fyp_cp_threshold` and `fyp_cp_mode`** are always exported (not
   signals). `fyp_cp_score` and `fyp_cp_signal` are absent when stale.
7. **Exporter probes are TCP**, so the exporter stays Ready while Postgres is
   unreachable. `pg_up` and the absent `fyp_pg_replication_*` series show
   that state instead.
8. **The exporter's own metrics are kept** (`go_*`, `process_*`, `pg_up`,
   `pg_exporter_*`). "No default collector series" in check 4 means none of
   the 15 collectors' series.

## 6. For the write-up

- `db-routing/files/haproxy.cfg:18` still says only PgBouncer and the check
  scripts connect to HAProxy. postgres_exporter now connects too. The
  comment is left as it is (correction 12).
- `.github/scripts/image-change-filter.sh:3` lists "patroni, pgbouncer,
  loadgen" as its users; control-plane uses it too. That's a comment only,
  outside Section 4, so it's left.
- `infra/iam/README.md:16` still says "default version `v1`" for the
  policy; the console change will make a new version.

## 7. Your steps before Phase B (Section 7)

1. Create the ECR Public repository `fyp/control-plane` in `us-east-1`
   (console, D89).
2. In IAM, add `arn:aws:ecr-public::<account>:repository/fyp/control-plane`
   to the managed policy `ecr-public-push-fyp` as a new default version
   (delete the oldest first if five exist). The record in
   `infra/iam/ecr-public-push-policy.json` already has it.
3. Run `infra/iam/check-drift.sh`; it should exit 0.
4. Push `main`. The workflow `control-plane-image` runs on the paths
   filter, or start it by hand.
5. Give me the tag from the run summary (`0.1.0-<sha7>`). I then run
   `pin-image.sh fyp/control-plane <tag>` and copy the digest into
   `values-eks.yaml`, as a values commit, and Phase B starts at check 4
   with your approval.
