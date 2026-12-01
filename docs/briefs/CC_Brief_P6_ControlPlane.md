# Claude Code brief: phase 6, the predictive control plane

Save as `docs/briefs/CC_Brief_P6_ControlPlane.md` in `fyp-predictive-failover` (WSL). Written 26 Nov 2026 (Chat 34) from the control plane phase plan v1.2 (`docs/plans/FYP_Part2_Control_Plane_Phase_Plan.md`, which you will commit in Phase 0), the decision register (Volume 4 v1.1, D258 to D273, summarised in Section 2), and your context pass `docs/checkpoints/p6-context.md`. The register lives in the project's knowledge base, not in this repository, so everything you need from it is in this brief. Where this brief and the register differ, the register wins. Where this brief and the repository differ, stop and report. This brief's corrections start at 1 (Section 10).

---

## 0. How to work through this brief

1. Read the whole brief before changing anything. List every point where it conflicts with the repository, with your context pass or with itself, and wait for an answer before Phase A. Section 8 lists what to confirm in that list. Phase 0 does not wait for the list: it is already specified.
2. Work through the phases of Section 6 in order. Each ends at a stop: write the checkpoint report, commit it, and wait.
3. Commits follow this repository's style (`<area>: <what> (Dxxx)`), one per numbered subsection of Section 4, named paths only (never `git add -A` or `.`). Annotated tags. Notes go in `docs/implementation-notes.md` under headings `## YYYY-MM-DD · P6 · <phase>`. Evidence goes in the git-ignored `docs/evidence/p6/`.
4. **AWS changes are the user's.** You never run `terraform`, `eks-up.sh` or `eks-down.sh`, never push, never change GitHub settings, and never call a credentialed AWS API in this brief. Creating the ECR Public repository and changing the CI policy are the user's (Section 7).
5. **Docker.** Docker Desktop is the only Docker engine (D236). Before any `docker` or `kind` command, follow the Docker rule in Section 9, every time. Its rule 1 now uses the bracket form your context pass proposed (D273).
6. **The kind cluster `fyp`** is used in Phase B, for the steps Section 5 names. Do not delete or rebuild it. You may create one throwaway cluster, `p6-sandbox`, only if a check in Section 5 says so.
7. **`CLAUDE.md` is the user's.** Leave it untracked.
8. **Do not change:** anything under `infra/charts/data-layer/` (D83); `infra/charts/wallet/`, `db-routing/`, `loadgen/`; `infra/loadgen/`; `infra/local/kind-fyp.yaml`; the Terraform roots; `lab.tfvars.json`; `eks-up.sh`; `freeze-kill.sh`. Section 4 names every file you may change or add. Correction 53's files are governed by the P5-S3 brief, not this one.
9. LF endings, plain ASCII: straight quotes, no em or en dashes. The one exception is the `·` in notes headings.
10. When you are unsure between two readings, pick none: ask, or record both in the stop report.
11. After every script the user runs, ask for its last 5 lines and `echo $?`. A non-zero exit stops the sequence.
12. **Never thaw a frozen container** (D232). This brief freezes nothing, but the rule stands.
13. **The control plane never promotes a node itself** (D58). Its only write to Patroni is `POST /switchover` with `scheduled_at`, and `DELETE /switchover` to cancel its own pending request.

## 1. Where things stand

From your context pass, HEAD `425a77f`, 26 Nov 2026:

1. **Correction 53 is not done.** It is text in the uncommitted diff of `docs/briefs/CC_Brief_P5_S3_Tuning.md` (corrections 51 to 53). No code, no tests, no `TIDY DONE`. It gates EKS session 4 on 2 Dec (D256). Phase 0 does it.
2. Origin `main` is `c0afeca`, 11 commits behind local `main`. `p5-s3-baseline` is not on origin. Untracked: `CLAUDE.md`, `docs/checkpoints/CC_ContextPass_P6.md`, `docs/plans/`, and the context pass report if you have not committed it.
3. `fyp` runs C0 (`ttl` 30, `loop_wait` 10, `retry_timeout` 10), leader `patroni-2`, timeline 10. Chaos Mesh 2.8.8 is installed with no experiments. No node carries `fyp.io/role`. The instruments-equivalent node is `fyp-control-plane` (taint `node-role.kubernetes.io/control-plane:NoSchedule`).
4. **Prometheus has no lag as the leader sees it.** Patroni 4.1.5's `/metrics` has none, and no `postgres_exporter` is scraped (C.2). Panel 5's expression is forbidden (D260).
5. **Write latency exists:** `wallet_request_seconds_bucket{job="wallet",service="transaction",route="/api/transfers"}`, a histogram with default buckets, recorded at the last body chunk, account check included. It has only a `route` label, so failed requests are in it too (item 107). The series exists only after the first transfer since the pod started (C.3).
6. **Patroni REST:** no authentication; any member accepts `POST /switchover`; `leader` required, `candidate` optional. Without `scheduled_at` the call blocks until done and its key can act after a hang, after the caller's timeout (D.5 cases A and C). With `scheduled_at` it returns 202 at once, shows in `/cluster`, can be cancelled with `DELETE /switchover`, and a leader hung past `at + 1.5 * loop_wait` drops it as stale (cases E and S). Patroni's 412 pre-checks are skipped for scheduled requests.
7. **`GET /cluster`** from any member gives the leader, every member's state and lag, and `scheduled_switchover`. `GET /leader` is a health check, not a lookup.
8. **Slow faults:** `sch_netem` loads on demand on `fyp`'s kernel. A delay to the replicas moved replay lag (0.004 to 0.2 s) but not write latency; 50 ms on all of the leader's egress moved write latency from about 5 to 255 ms. A running NetworkChaos cannot be edited. AL2023's base `kernel6.18` package ships `sch_netem.ko`; autoload on EKS is untested.
9. **Reuse points:** `fetch_run` is inline in `loadgen-run.sh:648-807` with container `loadgen` and `/runs/<id>` fixed. `lib/issue_time.py`'s CLI reads `KEY=value` files; its `Placer` class is reusable. `RUN_ID` comes from `loadgen start` (`loadgen-run.sh:499-503`).
10. **Panel id 3 is "Scrape health".** The score panel takes a new id.
11. `check-eks-values.sh` needs a `RELEASES` row and forbids `storageClassName` and the control-plane node key in EKS renders. `pin-image.sh` writes only `values-local.yaml`. A release must be named after its chart folder for `loadgen-run.sh`'s release record.
12. `patroni-config.sh` refuses without `loadgen-0` (not a problem on `fyp`).

## 2. Decisions this brief rests on

Earlier entries you already work under: D58, D59, D71, D75, D83, D96, D98, D134, D143, D176, D181, D184, D209, D221 to D226, D229, D236, D241, D247, D252, D254, D256, D257.

| ID | Decision |
|---|---|
| D258 | Roadmap: phase 6 acceptance on kind by 30 Nov; EKS session 4 on 2 Dec; calibration on 3 Dec; score settings frozen 4 Dec. Slip rule: if acceptance has not passed by the end of 30 Nov, cut to `act` and `log` with 2 signals and no panel polish |
| D259 | Signals come from Prometheus over a sliding window at the 5 s interval. Patroni REST is used only to find the leader, check replicas, and request or cancel the switchover. Nothing reads Postgres or etcd directly |
| D260 | Two signals, `repl_lag` and `write_p95`. Never panel 5's expression, never the Load Generator's metrics. A stale signal (no sample in the last two scrape intervals) makes the evaluation `skip_stale`, judged per signal |
| D261 | Score: each signal reduced to its 30 s window value, scaled `clamp((x - b) / (c - b), 0, 1)`, weighted sum with weights summing to 1, starting 0.5 and 0.5, threshold in 0 to 1, crossed at `score >= threshold`. A pure function in one stdlib-only module that the analysis code imports. Kind values are placeholders |
| D263 | One action per armed run; 120 s cooldown outside runs; no action without a streaming replica; never retried within a run. Amended by D271; its idle cooldown superseded by D277 (correction 18) |
| D264 | Modes `log` (the reactive arm; logs `would_act`), `act` (the proactive arm) and `recommend` (stretch). Mode and threshold pinned while armed; `PUT /config` refused with 409 while armed |
| D265 | One JSON line per evaluation, one file per armed run, on the control plane's own volume; metrics for the dashboard; copied out with D247's method; stamps placed on `t_s` through `issue_time.py` |
| D266 | Code in `infra/control-plane/` (uv project `fyp-control-plane`), chart `infra/charts/control-plane/`, image `fyp/control-plane` by its own workflow; analysis in `infra/analysis/` |
| D267 | Phase 6 work on `fyp` runs at C3 |
| D268 | Acceptance on kind: the eight checks of Section 5, Phase B |
| D269 | `repl_lag` comes from one `postgres_exporter` in `monitoring`, in the `observability` chart, connecting through HAProxy's write port, with a custom `pg_stat_replication` query giving replay lag in seconds (`coalesce(..., 0)`). It reads with the Patroni superuser, its password copied into a Secret in `monitoring` (item 108) |
| D270 | `write_p95` = `histogram_quantile(0.95, sum by (le) (rate(wallet_request_seconds_bucket{job="wallet",service="transaction",route="/api/transfers"}[30s])))`. For a histogram, the quantile over the 30 s window is the window value of D261. A NaN or an empty result is stale. Closes OQ68 |
| D271 | The switchover request is `POST /switchover` with `{"leader": <name>, "scheduled_at": <now + 2 s, ISO 8601 with offset>}`, sent to a streaming replica's REST interface. The latch is set before sending. Success is read from `/cluster` afterwards; a request still pending 15 s after sending is cancelled with `DELETE /switchover`. Amends D263 |
| D272 | Correction 53 is done first, on 27 Nov, under the P5-S3 brief, before any phase 6 code |
| D273 | The Docker rule's step 1 uses `ps -eo pid,args \| grep '[d]ocker-desktop-user-distro'`. Amends D236's wording |

Proposed in this brief by Claude, open to the user's veto at the conflict list:

| Item | Proposal |
|---|---|
| P1 | **Same web stack as the Load Generator.** Starlette, uvicorn (never `[standard]`), `httpx2` and `prometheus-client` at loadgen's pinned versions, on the same base and uv images. No FastAPI: one fewer dependency set to pin, and the API is six routes. The write-up names the stack as it is |
| P2 | **Resources:** requests 100m CPU and 128Mi, memory limit 256Mi, no CPU limit (D184's pattern). Exporter: requests 50m and 64Mi, memory limit 128Mi |
| P3 | **A minimal arm hook in `loadgen-run.sh`.** With `CP_ARM=1`, it calls `cp-ctl.sh arm <RUN_ID>` right after the run starts, `cp-ctl.sh disarm` after the run ends, and `cp-ctl.sh fetch <RUN_ID>` into the run folder after the copy-out. Without `CP_ARM` nothing changes. Phase 7's harness builds on it |
| P4 | **Placeholder parameters** are measured on `fyp` in Phase B (Section 5, checks 11 and 13), named `kind-placeholder-1` and `kind-placeholder-2`, and kept in the chart's values, never in code |

## 3. Scope

**In:** Phase 0 (correction 53 and the housekeeping commits); the control plane service, its tests, Dockerfile and image workflow; its chart; the `postgres_exporter` and the score panel in the `observability` chart; `create-exporter-secret.sh`; `cp-ctl.sh`; `lib/copy_out.py`; the `jsonl` mode of `issue_time.py`; the arm hook in `loadgen-run.sh`; the new steps in both bootstraps; `check-eks-values.sh`, `pin-image.sh`, `eks-run.sh`, `prom-export.sh` and the IAM records; the acceptance on `fyp`.

**Out:** `recommend` mode until Section 6 says it may start; anything in the application repository; `data-layer`; any EKS session (session 4 gets its own prompt); phase 7's harness, fault grid and calibration; Chaos Mesh experiments other than the two NetworkChaos runs in Phase B.

## 4. Specification

### 4.1 Phase 0: correction 53 and housekeeping (D272)

1. Commit, as separate commits, before anything else:
   1. the P5-S3 brief's pending diff (corrections 51 to 53): `docs: P5-S3 brief, corrections 51 to 53`;
   2. `docs/plans/FYP_Part2_Control_Plane_Phase_Plan.md` (the user will place v1.2 before you start; check its first lines say version 1.2, otherwise stop and ask) together with `docs/checkpoints/CC_ContextPass_P6.md`: `docs: phase 6 plan v1.2 and context pass prompt`;
   3. `docs/checkpoints/p6-context.md` if it is not committed yet: `p6/0: context pass`;
   4. this brief: `docs: P6 brief`.
2. Then do correction 53 exactly as the P5-S3 brief states it, under that brief's rules, with tests for all four items (the PV loop's failed reads, step 17's label read, `--result` before "nothing frozen" and the 6a retry, the `candidate-summary.sh` fallback). One commit. Print `TIDY DONE <commit>` and add it to the P5-S3 notes.
3. Tell the user that `main` and the tags `p5-s3-a-code` and `p5-s3-baseline` are ready to push. Do not wait for the push.
4. No stop: go on to the conflict list (Section 0 item 1), then Phase A once it is answered.

### 4.2 The service: `infra/control-plane/` (D259 to D266, D269 to D271, P1)

A uv project `fyp-control-plane`, version 0.1.0, `requires-python = "==3.13.*"`, package `fyp_control_plane`, script `fyp-cp = "fyp_control_plane.cli:main"`, build backend as loadgen's.

1. **Dependencies.** `dependencies = []`. Extra `server` with Starlette, uvicorn, `httpx2` and `prometheus-client`, pinned as in `infra/loadgen/pyproject.toml` (P1). Dev group `pytest` as loadgen's. `uv.lock` committed.
2. **Modules.**
   - `score.py`: **standard library only.** `scale(x, b, c)`, `score(values, params)`, `crossed(score, threshold)`, and `Params` loaded from a dict, which refuses unless every `c > b`, weights are between 0 and 1 and sum to 1 within 1e-9, `window_s` is 30, and both signals are present. A test asserts `python -I -c 'import fyp_control_plane.score'` works in an environment without the `server` extra.
   - `settings.py`: environment and the parameter file (Section 4.3 item 4).
   - `prom.py`: Prometheus instant queries over HTTP, 2 s timeout, no retry within a tick.
   - `signals.py`: the two signals (item 3).
   - `patroni.py`: `/cluster` reads and the switchover client (item 5).
   - `loop.py`: the evaluation tick (item 4).
   - `records.py`: the JSONL writer (item 6).
   - `metrics.py`, `server.py`, `cli.py`.
3. **Signals.** Each tick, for each signal, three instant queries at the same evaluation time: the window value, the sample count, and the age of the newest sample.

   | Signal | Window value | Samples | Age |
   |---|---|---|---|
   | `repl_lag` | `max(avg_over_time(fyp_pg_replication_replay_lag_seconds[30s]))` | `max(count_over_time(fyp_pg_replication_replay_lag_seconds[30s]))` | `time() - max(timestamp(fyp_pg_replication_replay_lag_seconds))` |
   | `write_p95` | D270's expression | `max(count_over_time(wallet_request_seconds_count{job="wallet",service="transaction",route="/api/transfers"}[30s]))` | `time() - max(timestamp(wallet_request_seconds_count{...}))` |

   A signal is **stale** when any query fails or times out, the window value is empty or NaN, or the age exceeds 10 s (two scrape intervals). The metric name `fyp_pg_replication_replay_lag_seconds` follows from the query in 4.4; confirm it against the pinned exporter.
4. **The tick** (every 5 s on the monotonic clock; a tick that overruns is not queued: the next one starts on the next 5 s boundary, and `overruns` counts it):
   1. read both signals;
   2. if either is stale: decision `skip_stale`, score `null`, no action;
   3. otherwise compute the score with the parameters in force and compare it with the threshold;
   4. not crossed: `none`;
   5. crossed in `log` mode: `would_act`;
   6. crossed in `act` mode: check the gates in order, and log the first that fails as `skip_latched` (armed run already acted) or `skip_gate` (with the gate's name): armed (idle, `skip_gate` with gate `not_armed`, nothing sent; correction 18, D277, replacing the 120 s idle cooldown); not latched; `/cluster` read within 2 s from any member (try each member's REST with a 1 s timeout, in order); a leader present; at least one replica with `state` `streaming`; no `scheduled_switchover` already present. Then act (item 5): `act`;
   7. write the record (item 6) and update the metrics.
5. **The switchover (D271).**
   1. Set the latch (armed) or the last-action time (idle) **before** sending.
   2. Target: the first streaming replica in `/cluster`'s member order, never the leader. This is the REST endpoint the request is sent to (`action.member`), not the promoted node: the body carries no candidate, and Patroni picks the promoted node at the scheduled time (correction 22; D263, no candidate, already decided, clarifying D271's wording). Analysis takes the promoted node from `action_result.new_leader` and the history row, never from `action.member`.
   3. `POST http://<replica>.patroni.data.svc.cluster.local:8008/switchover` with `{"leader": "<leader>", "scheduled_at": "<UTC now + 2 s, ISO 8601 with +00:00>"}`, 5 s timeout. Expect 202.
   4. Confirm: read `/cluster` every 1 s for up to 15 s after sending. Record `switched` (leader changed: new leader and timeline, with stamps), or `no_change`. If at 15 s `scheduled_switchover` is still present, send `DELETE /switchover` to a member and record `cancelled` with its response.
   5. Any non-202, timeout or connection error: record it as `send_failed` with the status, body text and `timed_out`. Never retry within the run. A send that timed out has an unknown outcome until the confirm step reads `/cluster`, so the confirm step runs in every case.
   6. The confirm step runs in a background task, so ticks continue every 5 s while it waits. Its result is written as a second line with `decision` `action_result`, referencing the acting line's `seq`.
6. **Records (D265).** One line per evaluation, appended to `/data/evals/<run_id>.jsonl` while armed, else `/data/evals/idle-<UTC date>.jsonl`; flushed after each line, `fsync` on disarm. Fields as plan Section 4.6, with these settled:
   - `decision`: `none`, `would_act`, `act`, `recommend`, `skip_stale`, `skip_gate`, `skip_latched`, `action_result`;
   - `gate`: the failing gate's name when `skip_gate`;
   - `signals.<name>`: `raw`, `samples`, `age_s`, `norm` (`null` when stale), `stale` (true or false), `query_error` (text or null);
   - `action`: `member`, `body`, `http_status`, `body_text`, `timed_out`, `wall_ns_before`, `wall_ns_after`, `mono_ns_before`, `mono_ns_after`;
   - on `action_result`: `ref_seq`, `result` (`switched`, `no_change`, `cancelled`), `new_leader`, `timeline`, `wall_ns`, and the `/cluster` body that showed it;
   - `cluster` on every `act` line: leader, timeline, and each replica's name, state, `lag` and `replay_lag` as `/cluster` gave them.
7. **Interface** (Starlette, port 8080): as plan Section 4.7. `PUT /config` takes `{"mode": "log"|"act", "threshold": <0..1>}` (`recommend` refused until it exists); `POST /arm` takes `{"run_id": "r-..."}` matching loadgen's format (`loadgen-run.sh:502`) and refuses a second arm; `POST /disarm` closes the file. `GET /status` includes the parameter set, mode, threshold, armed run, latch, last evaluation, overrun count and the last action. `GET /metrics` serves:
   `fyp_cp_score`, `fyp_cp_threshold`, `fyp_cp_signal{signal,kind="raw|norm"}`, `fyp_cp_mode{mode}` (1 for the current), `fyp_cp_armed`, `fyp_cp_evaluations_total{decision}`, `fyp_cp_actions_total{result}`, `fyp_cp_overruns_total`. Stale values are not exported (the gauge is removed), so Prometheus shows a gap rather than an old number.
8. **CLI:** `fyp-cp serve`; `fyp-cp ctl status|config|arm|disarm` (calls `localhost:8080`, for `cp-ctl.sh` to exec); `fyp-cp self-check` (prints a JSON of versions for the image workflow, including `uvloop_importable: false`).
9. **Tests** (no cluster): scaling and clamp edges; parameter refusals; score and threshold equality; stale rules (empty, NaN, old sample, query error) per signal; every gate in order; latch and cooldown; the switchover client against a stub HTTP server: 202 then `switched`, 202 then `no_change`, 202 then still pending at 15 s then `cancelled`, timeout then `switched` (the case A outcome), 412 and 503 as `send_failed`; `scheduled_at` format and offset; config 409 while armed; record schema (every field present on every decision); the stdlib-only import test.

### 4.3 The chart: `infra/charts/control-plane/` (D266, P2, P4)

1. `Chart.yaml` version 0.1.0, `appVersion` `control-plane-0.1.0-<sha7>` when pinned.
2. Templates: `_helpers.tpl` (namespace must be `experiment`, digest must be `sha256:` and 64 hex, as loadgen's); a one-replica StatefulSet `control-plane` with `volumeClaimTemplates` `data` 1Gi and `persistentVolumeClaimRetentionPolicy` Retain for both cases, mounted at `/data`; a headless Service `control-plane` port 8080; a ConfigMap holding the parameter file, with its checksum in the pod annotations. `automountServiceAccountToken: false`. Liveness and readiness on `/healthz`. No RBAC.
3. Values: image repository and digest; resources (P2); `placement.nodeSelector` and `placement.tolerations` (empty by default); `prometheus.url` (`http://prometheus.monitoring.svc.cluster.local:9090`); `patroni.members` (`patroni-0`, `patroni-1`, `patroni-2`) and `patroni.service` (`patroni.data.svc.cluster.local`); `startup.mode` `log` and `startup.threshold` `1.0`; `params`.
4. `params` (P4) in `values-local.yaml`: `params_id: kind-placeholder-0`, `window_s: 30`, `repl_lag {b: 0.01, c: 0.2, w: 0.5}`, `write_p95 {b: 0.05, c: 0.25, w: 0.5}`, until Phase B measures them. `values-eks.yaml` carries the same set with `params_id: eks-uncalibrated`.
5. `values-local.yaml`: the control-plane node selector and toleration as `loadgen/values-local.yaml:21-27`. `values-eks.yaml`: `fyp.io/role: instruments` and its toleration; no `storageClassName`; the digest copied by hand (as loadgen).
6. `check-eks-values.sh`: a `RELEASES` row `control-plane control-plane experiment instruments`; the header's count becomes six. The release is named `control-plane`.

### 4.4 Observability (D269, D270)

Files: `infra/charts/observability/` (`files/prometheus.yml`, `files/dashboards/failover-overview.json`, new exporter templates and values), `prom-export.sh`, and a new `infra/scripts/create-exporter-secret.sh`.

1. **`postgres_exporter`.** A Deployment `postgres-exporter` in `monitoring`, one replica, image `quay.io/prometheuscommunity/postgres-exporter` at its newest stable release, pinned by index digest after you check the index lists `linux/amd64` and `linux/arm64` (anonymous method of your context pass). Placement keys like the other observability pods. Flags: default metrics and settings metrics off if the pinned version supports it, and the custom query file below. If the pinned version no longer supports a custom query file, stop and report the alternatives.
   ```yaml
   fyp_pg_replication:
     query: >-
       SELECT application_name,
              coalesce(extract(epoch from replay_lag), 0) AS replay_lag_seconds,
              coalesce(extract(epoch from write_lag), 0)  AS write_lag_seconds,
              pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS replay_lag_bytes
       FROM pg_stat_replication
     metrics:
       - application_name: {usage: LABEL}
       - replay_lag_seconds: {usage: GAUGE}
       - write_lag_seconds: {usage: GAUGE}
       - replay_lag_bytes: {usage: GAUGE}
   ```
   DSN: host `haproxy.data.svc.cluster.local`, port 5000 (the write port; confirm from `db-routing/files/haproxy.cfg`), database `postgres`, the superuser name (confirm), `sslmode` as the other clients use, `connect_timeout=2`. Password from Secret `postgres-exporter` key `password` in `monitoring`, by `secretKeyRef`. The exporter never logs the DSN with the password.
2. **`create-exporter-secret.sh`** with D225's `FYP_TARGET` switch and the same context refusals as the shared secret scripts: reads `superuser-password` from `data/patroni-credentials` and creates or replaces `monitoring/postgres-exporter` without printing the value (pipe, never an argument). Idempotent. On EKS its `create` and `replace` go through `--validate=false` as D225 does. Item 108 records the copy.
3. **Scrape jobs**, static (D95 style): `postgres-exporter` (`postgres-exporter.monitoring.svc.cluster.local:9187`, label `pod`) and `control-plane` (`control-plane.experiment.svc.cluster.local:8080`, label `pod: control-plane-0`).
4. **Dashboard:** a new time-series panel, id 13, "Predictive health score", under the existing panels: query A `fyp_cp_score`, query B `fyp_cp_threshold` (so `prom-export.sh` exports it, D257), query C `fyp_cp_signal{kind="norm"}`, and one more panel, id 14, "Replication lag (leader's view)", `fyp_pg_replication_replay_lag_seconds`. Ids 1 to 12 do not change.
5. **`prom-export.sh`:** add `fyp_cp_score`, `fyp_cp_threshold`, `fyp_cp_signal`, `fyp_cp_armed` and `fyp_pg_replication_replay_lag_seconds` to the raw series tuple at `:129`.
6. **Rollout.** On EKS, the fresh `helm install observability` picks it all up. On `fyp`, the user approves one `helm upgrade observability` in Phase B (D176's exception, as for D206).

### 4.5 Image workflow and records (D266)

1. `infra/control-plane/Dockerfile` from loadgen's, without the SSH mount, `git`, `openssh-client` and known_hosts (B.3). `uv sync --frozen --no-dev --no-editable --extra server`. User 10001. `ENTRYPOINT ["fyp-cp"]`, `CMD ["serve"]`. `ARG CP_REVISION`. Keep `sh`, `gzip`, `tail`, `head`, `wc` and `sha256sum` available for the copy-out (B.5 of the base image).
2. `.github/workflows/control-plane-image.yml` from `loadgen-image.yml`: `IMAGE public.ecr.aws/i6w7o2q3/fyp/control-plane`, `ECR_REPOSITORY fyp/control-plane`, `CONTEXT infra/control-plane`; no ssh-agent, no deploy key, no `--ssh`; tests gate the push (`uv sync --frozen --extra server`, `uv run --frozen pytest -q`); multi-arch; index check; self-check with this image's own fields.
3. `infra/iam/ecr-public-push-policy.json` and `infra/iam/README.md`: add the fifth repository. The console change and `check-drift.sh` are the user's (Section 7).
4. `pin-image.sh`: a `TABLE` row for `fyp/control-plane` writing `infra/charts/control-plane/values-local.yaml`.

### 4.6 Scripts (D265, P3)

1. **`infra/scripts/lib/copy_out.py`.** Move `fetch_run`'s Python out of `loadgen-run.sh`, unchanged in method, with parameters for namespace, pod, container, source base path and file list (default: every file under the base path). `loadgen-run.sh` calls it with its current values. `tests/copy-out/run.sh` and its fake `kubectl` pass unchanged, apart from the call path.
2. **`infra/scripts/cp-ctl.sh`**: `status`, `config <log|act> <threshold>`, `arm <run_id>`, `disarm`, `fetch <run_id> [dest]`. Each control call is one short `kubectl exec ... -c control-plane -- fyp-cp ctl ...` wrapped in `timeout 20`, printing the JSON it gets. `fetch` uses `copy_out.py` on `/data/evals/<run_id>.jsonl` with size, sha256 and line-count checks, into `docs/evidence/runs/<run_id>/control-plane.jsonl` by default. Works on kind and, through `eks-run.sh`, on EKS.
3. **`issue_time.py jsonl <run_dir> <in.jsonl> <out.jsonl>`**: places every line's `wall_ns` on the run's `t_s` with the existing `Placer`, writing `t_s` and `t_s_method` (`near` for the near-stamp offset, `anchor` where no acks row lies within 5 s, flagged, never silently mixed). Lines with `wall_ns` outside the run get `anchor`. A test against a synthetic run folder.
4. **`loadgen-run.sh` arm hook (P3).** With `CP_ARM=1`: after `:503` (run started), `cp-ctl.sh arm "$RUN_ID"`; after the run ends (`:615`), `cp-ctl.sh disarm`; after the copy-out, `cp-ctl.sh fetch "$RUN_ID"` and `issue_time.py jsonl` into the run folder. A failed arm stops the run before its fault or switchover; a failed fetch is reported and does not fail the run's verdicts. Record `control_plane: {armed, mode, threshold, params_id}` from `cp-ctl.sh status` in the run metadata. Without `CP_ARM` the script's behaviour and output do not change.
5. **Bootstraps.**
   - `bootstrap-local.sh`: after `loadgen`, a step that runs `create-exporter-secret.sh` and installs `control-plane` with `values-local.yaml` (guarded by `needs_install`), with a rollout wait. Renumber.
   - `bootstrap-eks.sh`: `create-exporter-secret.sh` with `FYP_TARGET=eks` after `data-layer` and before `observability`; `helm install control-plane ... -f values-eks.yaml --disable-openapi-validation --timeout 10m` after `loadgen`; a rollout wait; `cp-ctl.sh status` prints mode `log`. Renumber every `N/M` label. The step 17 work from correction 53 stays the last step.
6. **`eks-run.sh`:** add `cp-ctl.sh` and `create-exporter-secret.sh` to the list.
7. `shellcheck` and `bash -n` clean on every script touched.

## 5. Exit checks

Save every output under `docs/evidence/p6/`.

### Phase A: code, no cluster changes

1. **Static.** `shellcheck`, `bash -n`; every test of 4.2, 4.6 and the existing suites (`copy-out`, `issue-time`, `row-identity`, `eks-down`, correction 53's) pass. `uv run pytest` in `infra/control-plane/` passes.
2. **Renders.** `helm template` of `control-plane` and `observability` with both values files. `check-eks-values.sh` passes with the new row (the image digest may be a placeholder of the right form until the image exists; say which).
3. **Scope.** `git diff --stat` from the Phase 0 brief commit lists only Section 4's files, the notes and the stop report.

### Phase B: acceptance on `fyp` (D268)

Each step approved by the user, by name, stopping at the first failure. Docker rule first, then `kubectl --context kind-fyp get pods -A` and `patronictl list`. Kind timings are not measurements (D59).

4. **Setup.** `patroni-config.sh C3` (D267): every reading agrees. `create-exporter-secret.sh`. The user approves `helm upgrade observability` (one revision). `postgres-exporter` Ready; its target `up == 1`. `pin-image.sh` has written the CI-built digest; `helm install control-plane`; `control-plane-0` Ready on `fyp-control-plane`; `cp-ctl.sh status` shows `log`, threshold 1.0, `kind-placeholder-0`.
5. **Check 1, placement and health.** The pod runs the pinned digest; restart count recorded now and at the end (must not rise).
6. **Check 2, `log` mode leaves the run alone.** `CP_ARM=1 EV_TAG=p6kind loadgen-run.sh steady 600` with mode `log`, threshold 1.0: every step 2 verdict, `STABLE: PASS`, `ROWS BY ID: PASS`; at least 114 lines in the run's JSONL; every line carries the fields of 4.2 item 6; decisions only `none`, `would_act` or `skip_stale`; `skip_stale` only in the first 30 s after the first transfer (report its count). `repl_lag` and `write_p95` both present after that.
7. **Placeholder 1 (P4).** From check 6's JSONL: `b` for each signal = the 95th percentile of its window value over the non-stale lines. Set `params_id: kind-placeholder-1` with those `b` and the `c` of 4.3 item 4 (raise `c` to `3 * b` if it is lower). Commit the values change; reinstall the chart with the user's approval (a values change only).
8. **Check 6, configuration rules.** While armed (a short steady run, or `cp-ctl.sh arm` on a test run id followed by `disarm`): `PUT /config` gives 409; outside a run, threshold `-0.1` and `1.1` are refused; `recommend` is refused; mode and threshold appear in every line.
9. **Check 3, forced trigger.** Mode `act`, threshold `0.0`. `CP_ARM=1 EV_TAG=p6kind loadgen-run.sh steady 300`. Judged: exactly one `act` line, its `action.http_status` 202, one `action_result` `switched`; exactly one new row in `patronictl history`; later crossings logged `skip_latched`; `ROWS BY ID: PASS` and data loss 0; money conserved. `STABLE` and "failures explained" are expected to fail in a steady run with a switchover: record them, do not count them. The `repl_lag` series resumes within 30 s of the new leader (the exporter follows HAProxy).
10. **Check 7, evidence.** For checks 6 and 9: the JSONL fetched with size, sha256 and line count matching the pod; `issue_time.py jsonl` output present, every line with `t_s`; the `act` line's `t_s` within 5 s of the leader change on `t_s` from the run's evidence.
11. **Check 4, the slow fault moves the score.** Mode `log`, threshold 1.0. A steady 300 s run with `CP_ARM=1`. At 120 s, one NetworkChaos on the leader (read from `/cluster` at that moment): `action: delay`, `delay.latency: 20ms`, `direction: to`, no `target` (all of the leader's egress), `duration: 120s`. Manifest generated into the evidence folder, applied and later deleted by you with the user's approval. Judged: for at least one signal, the raw window value stays above its `kind-placeholder-1` `b` for at least 6 consecutive evaluations during the fault, and both signals fall back within 60 s of its end. Report both signals' median raw values before, during and after. If 20 ms moves nothing, repeat once at 50 ms and report; if neither moves anything, stop.
12. **Placeholder 2 (P4).** From check 11: `c` for each signal = the median of its window value during the fault (from the first evaluation 30 s after the fault starts to its end). If a signal's `c` is not above its `b`, keep its 4.3 value and say so. `params_id: kind-placeholder-2`. Commit; reinstall with approval.
13. **Check 5, the slow fault triggers.** Mode `act`, threshold `0.4` under `kind-placeholder-2` (one signal at its `c` gives 0.5, so 0.4 is crossed by one signal near its degraded level). The same run and fault as check 11. Judged: exactly one `act` line, after the fault started, with 202 and `switched`; one new leader; data loss 0. Report the first crossing's `t_s`, the fault start on `t_s` (from the manifest's apply stamp, placed with `issue_time.py`), and the difference.
14. **Check 8, the panels.** The user takes a Grafana screenshot of panels 13 and 14 over checks 9 to 13 (D209). Evidence named `check8-panels-*.png`.
15. **End state.** No NetworkChaos left (`kubectl get networkchaos -A`), `tc qdisc` back to `noqueue` on the leader's node interface, `fyp` at C3, control plane in `log` mode with threshold 1.0, restart count unchanged since check 5.

## 6. Phases and stops

### Phase 0: correction 53 and housekeeping (27 Nov, first)

4.1 in full. No stop. Then the conflict list.

### Phase A: code

1. Commits in this order: 4.2 (service and tests), 4.3 (chart), 4.4 (observability and the secret script), 4.5 (image and records), 4.6 (scripts).
2. Exit checks 1 to 3.

**Stop 1:** `docs/checkpoints/p6-a.md`: what was built, every test result, the exporter version and digest with its platform check, the confirmations of Section 8, and the user's steps for the image (Section 7). No tag. Phase A runs without the user present; stop only for the Docker rule, a conflict that would change a file outside Section 4, or Stop 1. Record any other question with your proposed answer in Stop 1, take the safer reading, and carry on.

### Phase B: acceptance on `fyp`

1. After the user has created the ECR repository, extended the policy, pushed, and CI has built the image.
2. Exit checks 4 to 15, in order, each approved.
3. `recommend` mode may start only after check 13 passes and only if the user says so before the end of 29 Nov; otherwise it is dropped (D258).

**Stop 2:** `docs/checkpoints/p6-b.md`: every check, its evidence path and verdict; both placeholder sets; the slow-fault figures labelled as kind timings; a "for session 4 and phase 7" list. Tag `p6-kind-acceptance` once the user confirms. The user pushes.

### Phase C: EKS session 4 (2 Dec)

Not in this brief. A session prompt follows Stop 2, under D252's rules.

## 7. User steps

| When | Step |
|---|---|
| Phase 0 | Place plan v1.2 at `docs/plans/`. Push `main` and the tags `p5-s3-a-code`, `p5-s3-baseline` after `TIDY DONE` |
| Before Phase B | Create ECR Public repository `fyp/control-plane` in `us-east-1` (D89). Add it to the managed policy `ecr-public-push-fyp` (a new default version; delete the oldest if five exist). Run `infra/iam/check-drift.sh`. Push `main` so CI builds the image |
| Phase B | Approve each check by name; approve the `helm upgrade observability` and the chart reinstalls; take the check 8 screenshot |

## 8. Confirm in your conflict list

1. The superuser's name in `patroni.yaml` and the HAProxy write port, with file:line.
2. The newest stable `postgres_exporter`, its index digest and platforms, and the exact flags it supports for a custom query file and for turning off default and settings metrics.
3. Loadgen's pinned versions of Starlette, uvicorn, `httpx2` and `prometheus-client`, and that the same base and uv images build this project.
4. `loadgen-run.sh`'s line numbers for the arm, disarm and fetch points after correction 53 (they move).
5. That `wallet_request_seconds_count` exists with the same labels as the buckets, for the sample and age queries.
6. Any reason the `scheduled_at` clock could disagree with the db nodes' clocks by more than 1 s on kind (shared kernel: expected none).

## 9. Verbatim

```
DOCKER RULE (check before any docker or kind command)
1. Run `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` first. Do not
   touch the socket until it shows Docker Desktop is running. If it finds
   nothing, stop and ask the user to start Docker Desktop. Wait for the reply,
   then check again.
2. `docker info --format '{{.Name}} | {{.OperatingSystem}}'` must print
   "docker-desktop | Docker Desktop". Anything else: stop and report.
3. Repeat 1 and 2 before creating the sandbox and before deleting it. If the
   engine changed between checks, stop.
4. Never start, stop or restart Docker Desktop or any docker service. Never
   use sudo.
5. Record at the start and at the end: the engine name, `kind get clusters`,
   and the server address of kind-fyp in ~/.kube/config.

write_p95 (D270):
histogram_quantile(0.95, sum by (le) (rate(wallet_request_seconds_bucket{job="wallet",service="transaction",route="/api/transfers"}[30s])))

repl_lag (D269):
max(avg_over_time(fyp_pg_replication_replay_lag_seconds[30s]))

Switchover request (D271):
POST http://<streaming replica>.patroni.data.svc.cluster.local:8008/switchover
{"leader": "<leader from /cluster>", "scheduled_at": "<UTC now + 2 s>+00:00"}
expect 202; confirm from /cluster for up to 15 s; DELETE /switchover if still pending
```

## 10. Brief corrections

### 26 Nov 2026, after Phase 0 and your conflict list

1. Correction 53's reading stands: the LoadBalancer read gets 3 tries then carries on as "unknown" with a loud line; one actually seen still stops the script. Dropping correction 12's extra confirm is right. Note both in the P5-S3 notes.
2. Exporter flags as you propose: --disable-default-metrics, --no-collector.<name> for every collector on by default in v0.21.1 (list them in Stop 1), --extend.query-path=/etc/postgres-exporter/queries.yaml, --datasource.uri=haproxy.data.svc.cluster.local:5000/postgres?sslmode=disable&connect_timeout=2, DATA_SOURCE_USER and DATA_SOURCE_PASS from the Secret. Pin v0.21.1@sha256:a88794758ad461c75f3825b51cde4bde730bdff04b3b24d00efe14217e41f615. Record the deprecation in Stop 1. Phase B check 4 must show the fyp_pg_replication_* series and no default collector series.
3. Read-only, before Phase A ends: does db-routing/files/haproxy.cfg close existing sessions when a server is marked down (on-marked-down shutdown-sessions or equivalent)? file:line. If not, the exporter's pooled connection can stay on the demoted leader, where pg_current_wal_lsn() fails and pg_stat_replication is empty. Configure the exporter so each scrape survives that (short connection lifetime or reconnect on error, whatever v0.21.1 offers) and report the choice. Check 9's "repl_lag resumes within 30 s of the new leader" is the test. Do not change db-routing.
4. create-exporter-secret.sh runs in bootstrap-local.sh step 5 after create-grafana-secret.sh, and inside bootstrap-eks.sh step 7 before the observability install.
5. Copy-out test as you propose; every existing case still passes.
6. tests/secret-scripts/ joins Section 4's list for the new script's cases only; existing cases unchanged.
7. ${EV}.control-plane.json from cp-ctl.sh status right after the arm; the metadata keeps the pre-arm mode, threshold and params_id.
8. Checks 7 and 12 use helm upgrade control-plane, values change only, each approved. Record each pod's restart count; every pod ends at 0. Check 15 reads "restart count 0 on the current pod".
9. /cluster budget 2 s total; each member gets min(1 s, time left); order patroni-0, -1, -2; budget spent without an answer is skip_gate with gate cluster_read.
10. Up to three NetworkChaos runs in Phase B (20 ms, the single 50 ms retry if needed, check 13), each deleted after its run.
11. P1 stands: Starlette. I'm placing plan v1.3 at docs/plans/; commit it alone as "docs: phase 6 plan v1.3" before the 4.2 commit.
12. Leave the haproxy.cfg:18 comment; list it in Stop 1 under "for the write-up".
13. I'll push main and both tags; don't wait for it.

### 27 Nov 2026, after Stop 1

14. Stop 1 decisions 1 to 3 and 5 to 8 stand. Decision 4 stands in the pod, but cp-ctl.sh disarm gets its own timeout 45, not 20: on EKS one exec can take 4 to 14 s to start, and a disarm after an act waits up to about 16 s. cp-ctl.sh fetch retries up to 3 times, 10 s apart, while status still reports the run armed, then fails. A disarm that timed out on the laptop is followed by one status read and reported as "disarm unconfirmed", not failed, if the pod then shows idle. Add a tests/cp-ctl/ case for each. One commit, before Phase B check 4.

### 27 Nov 2026, after check 4

15. Check 5 gains three reads, saved under docs/evidence/p6/ before check 6 starts.
    a. The restart count of every pod in every namespace, as the check 5 baseline. For loadgen-0, also its lastState.terminated reason, exitCode and finishedAt, and a second count read 60 s after the first. If finishedAt is later than the start of check 4, or the count rose, stop and report.
    b. `patronictl history`, saved as the baseline for check 9. Show its last two rows with their timestamps. The user restarted Docker Desktop this morning; say whether the timeline 10 to 11 row matches that time.
    c. In every later check, any pod restart other than control-plane-0 is reported with its reason. Check 15's rule still judges control-plane-0 only.

### 27 Nov 2026, after check 6

16. The clock drift is accepted and recorded (D276). From check 7 on:
    a. At the start and end of every check, record `date -u +%FT%T.%NZ` beside the Date header of one HTTPS response (for example `curl -sI https://www.google.com`), and the clockwatch step count. Report which clock looks right.
    b. Judge time windows by evaluation count where the control plane's own lines cover them: "within 30 s" = within 6 evaluations, "within 60 s" = within 12. Report the wall-clock figure beside it.
    c. Stamp every NetworkChaos apply and delete with both wall_ns and the laptop's monotonic ns (`python3 -c 'import time; print(time.time_ns(), time.monotonic_ns())'`). Kind pods share the WSL kernel, so this monotonic clock is the same one as the pod's mono_ns. Check 13's lead time is reported on both clocks.
    d. Stop 2 lists the drift per check.
17. For check 7, b for each signal is `statistics.quantiles(values, n=20, method="inclusive")[-1]` over that signal's non-stale window values in check 6's JSONL (stale judged per signal). Report n and min/median/max for each signal, and which wallet histogram bucket write_p95's b falls in. Save the script output in docs/evidence/p6/.

### 27 Nov 2026, after check 8

18. Act mode acts only while armed (D277, supersedes D263's idle cooldown). Reason: check 9 sets act/0.0 before the arm. Config is pinned while armed, so after the hook disarms the pod is idle in act/0.0. write_p95 stays fresh for about 30 s after the last transfer, and the 120 s idle cooldown (counted from the last idle action) does not block it. A second, unrecorded switchover would follow, during the step 7 checks. The same gap exists before the arm on EKS, where an exec can take 4 to 14 s.
    a. First, read-only: show with file:line what an idle evaluation in act mode does when both signals are fresh and the score crosses, and whether an armed act sets the idle last-action time. If the code already refuses idle acts, stop and report.
    b. Change: in act mode, the first gate is "armed". An idle crossing writes skip_gate with gate "not_armed" and sends nothing to Patroni. Remove the idle cooldown gate and its tests (now unreachable). log mode is unchanged: idle would_act lines stay.
    c. Tests: idle + act + fresh + crossed gives skip_gate not_armed and zero calls to the Patroni stub; the next tick after a disarm in act/0.0 gives not_armed; the armed path, latch and gate order otherwise unchanged; the record schema still holds every field. Full pytest in infra/control-plane/ and every script suite pass.
    d. Update the brief's 4.2 item 4 step 6 text by this correction. One commit: `control-plane: act only while armed (D275)` (register ID D277; see the erratum in the notes). Do not push.
19. From check 9 on, save every command's raw output to the evidence file first (tee), then filter. Never filter before saving.

### 27 Nov 2026, after check 9

20. No code change. action_result.timeline is the timeline that /cluster showed on the first read with the new leader, which can still be the old one (check 9: 0.33 s after promotion, timeline 11). Check 9's "new timeline" is judged from patronictl history: one new row, its new leader equal to action_result.new_leader, its time within the 15 s confirm window. Write that field meaning into the notes and into Stop 2's "for session 4 and phase 7" list, with this addition: phase 7 analysis takes the promotion stamp and timeline from the history row, not from action_result. Check 9's verdict is PASS, with this correction named.

### 27 Nov 2026, after check 11

21. Unattended run of checks 12, 13 and 15 and the Stop 2 draft.
    A. Approved by name, in this order: (1) check 12, including its values commit and one `helm upgrade control-plane` with values-local.yaml, values only; (2) check 13, including `cp-ctl.sh config act 0.4` while idle, the loadgen run, one NetworkChaos apply and its delete, and the one switchover the control plane sends; (3) check 15, including `cp-ctl.sh config log 1.0` and deleting any NetworkChaos left; (4) writing and committing the Stop 2 draft, docs/checkpoints/p6-b.md. Not approved: check 14 (the screenshot is the user's); the tag p6-kind-acceptance; any push; recommend mode (dropped under D258); any code or script change; any change to data-layer, the services, wallet, db-routing or loadgen; patroni-config.sh in apply mode; any NetworkChaos beyond check 13's one; any rerun of a check; any image build or pin.
    B. Stop rules. Nobody can answer, so do not ask and do not wait. (1) Stop at the first failed judgement or unexpected state. Do not kill a loadgen run in progress: let it finish under its own timeouts. Then run the safe-state steps (C), record everything, write the Stop 2 draft with the failed check marked, commit it, and end. (2) If the Docker rule fails at any point, run nothing more against docker or the cluster, not even C. Write what you saw into the notes and end. Never start Docker Desktop. (3) Where two readings of an instruction are possible, take the one that changes less on the cluster, and record both. (4) If a step would need a code change, a new image, or a file outside Section 4's list, stop. (5) Never kill a helm command or loadgen-run.sh mid-way; wait for its own timeout. A read-only command that hangs past twice its usual time may be stopped and retried once.
    C. Safe state, after any stop and at the end: delete every NetworkChaos (`kubectl get networkchaos -A` empty); if armed, `cp-ctl.sh disarm`; `cp-ctl.sh config log 1.0`; status shows log, 1.0, not armed; /cluster shows no scheduled_switchover. Never send or cancel a switchover by hand. Never thaw or restart anything.
    D. Check 12, as Section 5: c per signal = statistics.median of the window value from check 11's JSONL, from the first evaluation 30 s (6 evaluations, 16b) after the fault's apply to the fault's end. Report n per signal. Keep the rule even though write_p95's c will reflect saturation (about 4.86, bucket (2.5, 5.0]); record that in Stop 2 under OQ69. If a c is not above its b, keep its 4.3 value and say so. params_id kind-placeholder-2. Commit, upgrade, then: control-plane-0 restart count 0; status shows kind-placeholder-2 with the new c, log, 1.0, not armed.
    E. Check 13, as Section 5, with corrections 16, 19 and 20. Before: /cluster shows a leader, both replicas streaming, no scheduled_switchover. Save patronictl history as this check's baseline. Then `cp-ctl.sh config act 0.4`. `CP_ARM=1 EV_TAG=p6kind loadgen-run.sh steady 300`. At 120 s read the leader from /cluster and apply the same fault as check 11 to that pod (delay 20ms, direction to, no target, duration 120s), stamped per 16c. Judged: no act line before the apply (an act before it is a failure); exactly one act line after the apply, http_status 202, member a streaming replica; one action_result switched; exactly one new history row (timeline per correction 20); every later crossing skip_latched; ROWS BY ID PASS, data loss 0, money conserved; no act line in the idle log after the disarm. STABLE, exit check 1 and exit check 4 are expected to fail: record them, do not count them. Report on both clocks: fault apply, first crossing, act line, promotion (history row), and the differences. Label every figure a kind timing (D59). After the run: delete the NetworkChaos, then C.
    F. Check 15: read-only apart from C. No NetworkChaos; tc qdisc noqueue on eth0 of every patroni pod; C3 read from REST /config on all three members (do not run patroni-config.sh); control plane log, 1.0, restart count 0 on the current pod; every pod's restart count against the check 5 baseline; the Docker rule's end record.
    G. Check 14 preparation (the user takes the screenshot): write docs/evidence/p6/b-check14-howto.txt with the time range covering checks 9 to 13 in UTC, in +08:00 and in epoch ms, and the Grafana URL for panels 13 and 14 over that range.
    H. Stop 2 draft, as Section 6: every check 4 to 15 with evidence path and verdict (check 14 "pending user"); both placeholder sets with n and method; the slow-fault figures labelled kind timings; corrections 14 to 21; and a "for session 4 and phase 7" list (correction 20's field meaning and the history-row rule; D277 with check 9's four not_armed lines; OQ69's bucket staircase and check 11's cap near the 5.0 edge; 20 ms saturating kind, so calibration must pick faults below saturation; the anchor method's 27 s error under drift; clock drift per check; 422 rather than 400; the 503 count and gap length per switchover). Marked DRAFT. Committed. No tag, no push.
    I. At the very end, print one block headed "UNATTENDED RUN SUMMARY": each check's verdict, the commits made, the safe-state readings, and anything that needs the user's decision. The same block at the top of the notes entry.

### 27 Nov 2026, after the Stop 2 draft

22. a. Candidate (D263, no candidate, already decided, clarifying D271's wording): accepted as is. The switchover body carries no candidate; Patroni picks the promoted node at the scheduled time. action.member is the REST endpoint the request was sent to, never the promoted node. Reword 4.2 item 5.2 to say that. Analysis takes the promoted node from action_result.new_leader and the history row, never from action.member. Add this to Stop 2's "for session 4 and phase 7" list.
    b. recommend mode is dropped (D258). Say so in Stop 2.
    c. Add a Stop 2 section "Check 11 against check 13 (n = 1 each)": same fault; check 11 (log, the reactive arm) had no failover by Patroni and 1,333 503s over t_s 130.3 to 237.5; check 13 (act 0.4) switched at apply + 18.856 s and had 369 503s over t_s 122.72 to 141.02. State in the same paragraph: one run each, kind timings (D59), a saturating fault (OQ70), and a leader-only fault is the best case for any switchover. Do not draw a conclusion beyond "the mechanism works end to end on kind".
    d. Replace the "needs the user's decision" items 1, 2 and recommend with the decisions above; keep the push and check 14.
    Then check 14 and the tag, approved in this order only after the user gives the screenshot's path: copy it to docs/evidence/p6/check8-panels-<UTC date>.png; confirm its time range covers checks 9 to 13 from b-check14-howto.txt and that panels 13 and 14 are both visible (if not, say what is missing and stop); mark check 14 PASS, remove DRAFT, update the summary block, commit; create the annotated tag p6-kind-acceptance on that commit, not pushed; print the push commands.

### 27 Nov 2026, decision ID fix

23. The decision register had already used D274 (Phase A's decisions and correction 14) and D275 (Starlette) before today's IDs were given. The register wins. Relabel everywhere in the brief's Section 10, the notes, docs/checkpoints/p6-s4-readiness.md if written, and the Stop 2 draft: "D274" meaning clock drift accepted -> D276; "D275" meaning act only while armed -> D277; "D276" meaning no candidate -> "D263 (no candidate, already decided), clarifying D271's wording". Add one notes line: "Erratum: commit 777f92b's message says D275; the register ID for act only while armed is D277." Do not rewrite history. Also add to Stop 2's "for session 4" list: EKS session 4 moves to 29 Nov (D278), with 2 Dec as the fallback. One commit. No push.

### 28 Nov 2026, before EKS session 4

24. **Prep for EKS session 4 (D278).** Offline. No docker, kind, kubectl,
    helm, terraform or AWS calls; never push. Do not touch the control
    plane code, image, charts, data-layer, db-routing, wallet or loadgen.
    1. **Tag.** Run `git ls-remote --tags origin p6-kind-acceptance`
       (read-only).
       - Empty: re-create the annotated tag on `3aa372c` with
         `git tag -f -a`, keeping the old message and adding one line:
         "Moved from e30c43f to include correction 23's ID relabel."
         Print the push command for the tag alone.
       - Not empty: leave the tag, say so, and add one notes line:
         "p6-kind-acceptance (e30c43f) predates correction 23's ID
         relabel; the accepted code, image and verdicts are unchanged."
    2. **Bootstrap step 12 retry (readiness 7.4).** In `bootstrap-eks.sh`
       step 12, if `cp-ctl.sh status` exits non-zero, wait 10 s and try
       once more. The mode-log check applies to the try that succeeded.
       Two failures still `die`. Print which try succeeded. Put it in a
       small function, with a test using a stub `cp-ctl.sh`: fail then
       succeed; fail twice; succeed with mode `act` (must die).
       `bootstrap-local.sh` is unchanged.
    3. **Evidence default (readiness 7.8).** In `lib/aws-lab.sh:74-79`,
       the default for `FYP_EV_STEP` becomes `p6-s4` (EV_TAG `p6s4`,
       EV_DIR_NAME `p6-s4`). An exported value still wins. Update any
       test that expects `p5-s3`. One notes line: each later EKS session
       changes this default in its own correction (D252 forbids
       environment prefixes on launches).
    4. **`eks-run.sh` header (readiness 7.9).** Bring the comment at
       `:17-20` in line with `ALLOWED`. Comment only.
    5. **AMI and kernel (read-only, Q1).** From the Terraform roots
       (read the files only), report with file:line how the node group's
       image is chosen (ami_type, release_version, a launch template
       image_id, or an SSM parameter) and whether it can change between
       sessions. Also report whether the step 16 node record
       (`docs/evidence/p5-s3/nodes-*.txt`) captures `kernelVersion` and
       `osImage`; if not, say which read-only command would.
    6. Every suite passes and `shellcheck` is clean on every script
       touched. One commit per item (2, 3, 4), the brief text with item 2.
       Then print `CORR24 DONE <last commit>`, the tag result (item 1),
       and the item 5 answer in at most 8 lines.

25. **`netchaos.sh` and `--cp-arm` for EKS session 4.** Session 4 must
    apply delay faults on EKS, and `eks-run.sh` only runs listed scripts.
    This correction authorises a new script and one live test on `fyp`
    (Section 3's Chaos Mesh scope is widened for that test only).
    1. **`infra/scripts/netchaos.sh`**, with D225's `FYP_TARGET` switch
       and the same context refusals as the other scripts.
       - `kernel-check <node>` (read-only, Q1): one exec into that node's
         chaos-daemon: `grep sch_netem /proc/modules;
         cat /proc/sys/kernel/modprobe;
         nsenter -t 1 -m -- modprobe -n -v sch_netem`. It prints all
         three and never loads anything.
       - `apply <latency_ms> <duration_s>`: find the leader the way
         `freeze-kill.sh` does (cite file:line). Generate a manifest of
         check 11's shape (`action: delay`, `direction: to`, no `target`,
         the leader pod alone, mode `one`) named
         `<ev_tag>-delay-<ms>ms-<UTC>` into the evidence folder, and
         apply it. Refuse if any NetworkChaos exists cluster-wide, if
         latency is outside 1 to 50 ms, or if duration is outside 30 to
         300 s. Stamp `wall_ns` and monotonic ns before and after the
         call. If the apply call fails or times out, read back whether
         the object exists before doing anything else, and never apply
         a second time. Then record the object's creationTimestamp and
         the injection time from its status (confirm which field
         Chaos Mesh 2.8.8 uses, file or doc reference).
       - `qdisc <pod>` (read-only): the same read as check 11's (cite
         the evidence file), printing the pod's qdisc line.
       - `delete <name>`: delete, stamp, wait up to 60 s until the object
         is gone, then run `qdisc` on its target pod and show no netem.
       - `check` (read-only): list every NetworkChaos. Exit 0 only if
         there are none.
       - Every kubectl call is short and wrapped in `timeout 20`; reads
         retry up to 3 times, 10 s apart (item 97).
    2. Add `netchaos.sh` to `eks-run.sh`'s `ALLOWED` list and header.
    3. **`loadgen-run.sh --cp-arm`** as the first argument means exactly
       what `CP_ARM=1` means. `CP_ARM=1` keeps working. Reason: D252's
       bare-command rule, so a launch matches the allow rule
       `Bash(infra/scripts/eks-run.sh loadgen-run.sh:*)` with no
       environment prefix. Without either, output is unchanged.
    4. Tests with a fake `kubectl`: each refusal; the generated manifest
       (golden file); an apply reset that reads back the object and does
       not apply again; delete waiting, then a clean qdisc; `check` with
       0 and 1 objects; `--cp-arm` parsing. `shellcheck` clean. Every
       existing suite passes.
    5. **One live test on `fyp`, after the tests pass, approved by the
       user by name.** Docker rule first (brief Section 9, word for
       word). With the control plane idle in `log` 1.0 and no load:
       `netchaos.sh kernel-check fyp-worker` (or the leader's node),
       `apply 5 30`, `qdisc <leader>` shows netem 5ms, `delete <name>`,
       `qdisc` clean, `check` exits 0. Then print `CORR25 DONE <commit>`
       with the outputs, at most 25 lines. Change nothing else on `fyp`.

### 28 Nov 2026, EKS session 4

26. **Session rules (D252), measured from the lab end time E that I give you.**
    1. The hard stop is E minus 45 min. No run starts after it, and a running one is stopped. Then do the exports (item 29.12).
    2. `eks-down.sh` must start by E minus 25 min. Tell me at the hard stop, and again at E minus 30 min, even if exports are still running.
    3. The bootstrap is budgeted at 25 min (readiness estimate 905 to 1,470 s). If it is still running at 25 min, tell me, and again at 35 min. Do not stop it.
    4. The copy-out gate: every run's copy-out must finish within 25 min with every integrity check passing. If one doesn't, stop running, export what is local, and tell me to run `eks-down.sh`.
    5. Run rule: let C be run L's copy-out wall time in minutes (use 2 until run L has finished). A 300 s run starts only if at least 15 + C min remain before the hard stop; a 600 s run only if 20 + C min remain.
    6. If I renew the lab, I send `NEW E <time>`. Recompute every time from the new E and tell me the new hard stop and teardown times.
    7. `COPY_WORKERS` is 6 on EKS (correction 46 of the P5-S3 brief).
    8. You never run `terraform`, `eks-up.sh` or `eks-down.sh`, never change AWS, and never push.

27. **Permissions.** The allow rule `Bash(infra/scripts/eks-run.sh loadgen-run.sh:*)` is in place. Launch every run as the bare command from the repository root, with `--cp-arm` as the first argument after `loadgen-run.sh` (correction 25.3), with no `cd` and no environment prefix. The evidence step defaults to `p6-s4` (correction 24.3). If a launch is still refused, stop and tell me. Don't try another form of the command, and don't change any permission setting.

28. **How to read this session's records** (Stop 2 section 7 and readiness section 6).
    1. The promoted node and the new timeline come from the `patronictl history` row, never from `action.member` or `action_result.timeline` (corrections 20 and 22).
    2. Set `act` only while idle, before the arm. After the disarm, expect `skip_gate` `not_armed` idle lines; an idle `act` line is a failure (D277). Run `cp-ctl.sh config log 1.0` straight after every act run.
    3. `recommend` is never set or tested (refused with 422). Expect 422 for refused config and 409 while armed.
    4. **Disarm over the link (readiness section 5).** After an act run, the exec can be cut at 9 to 17 s while the pod waits up to about 16 s for its confirm. If `cp-ctl.sh disarm` exits non-zero with any code other than 124: run `cp-ctl.sh status` once. Idle means "disarm unconfirmed (link)", not a failure. Still armed means wait 20 s and read once more; still armed after that, stop and tell me. Either way the run's verdicts stand, and the line "6b. control plane disarm FAILED" is reported, not counted.
    5. Clocks: on EKS the laptop's clock is not the cluster's. The laptop's stamps (including `netchaos.sh`'s) are wall-clock cross-checks only. Monotonic figures come from the control plane's `mono_ns` and loadgen's `t_s` (both on the instruments node); Patroni's from the db nodes' wall clocks; drift from `node-clock-check.sh`. Prefer `near` placement; flag every `anchor` line and never judge a time on one.
    6. `write_p95` (OQ69, item 110): report which wallet histogram bucket each median falls in; never read movement within a bucket as a signal.
    7. Every run with a fault or a switchover: report the 503 count, their `t_s` range, the longest gap between acks, and the largest `in_flight`.
    8. Every figure is EKS, n = 1 per setting. The params are `eks-uncalibrated` placeholders, so judge the smoke on raw signal values, not on the score.

29. **Session runs, approved in advance, in order.** Read-only `kubectl`, `helm` and `aws` calls need no approval. No Grafana port-forward: dashboard evidence comes from `prom-export.sh` (D257).
    1. Read-only step 1 checks, and `kubectl get nodes -o wide` saved to the evidence folder (kernel version and OS image of every node; compare with P5-S3's `6.18.62-127.179.amzn2023`, given correction 24.5's answer).
    2. `bootstrap-eks.sh`. If it dies, one rerun is approved, if item 26.5 still allows a 600 s run after it.
    3. Through `eks-run.sh`: `node-clock-check.sh pre-runs`, `link-probe.sh` (information only), `patroni-config.sh C3` (D254, D267; every reading must agree), `cp-ctl.sh status` (must show `log`, 1.0, `eks-uncalibrated`).
    4. **Q1, step 1 (read-only):** `netchaos.sh kernel-check <node>` for each of the three db nodes.
    5. **Run L, steady in log mode:** `loadgen-run.sh --cp-arm steady 600` at `log` 1.0. Judged: every step 2 verdict, `STABLE: PASS`, `ROWS BY ID: PASS`; at least 114 lines in the run's JSONL; both signals present on every line after the first 30 s from the first transfer. Report each signal's n, min, median, p95 and max (window values, non-stale). Its copy-out sets C.
    6. **Run F5, Q1's real test and the first smoke:** `loadgen-run.sh --cp-arm steady 300` at `log` 1.0. At `t_s` 120: `netchaos.sh apply 5 120` on the leader, `netchaos.sh qdisc <leader>` within 30 s of the apply, and `netchaos.sh delete <name>` after the run ends. Judged:
       - **Q1:** netem line present (YES); apply accepted but no netem line, or chaos-daemon logs a `tc` error (NO, blocked: save the chaos-daemon log lines for the injection); the object refused (report as is). Q1 NO means: delete, skip runs F10 and F20, and go on with run T.
       - **Smoke:** each signal's median before (`t_s` 30 to 120), during (from 6 evaluations after the apply to the delete) and after; whether each stays above run L's p95 for at least 6 consecutive evaluations; whether both fall back within 12 evaluations after the fault's end.
       - `ROWS BY ID: PASS` and data loss 0 must hold. `STABLE` may fail under a fault: record it, don't count it. Any failover by Patroni during the fault: report it with its history row.
    7. **Run F10:** as F5 with `apply 10 120`. Only after Q1 YES.
    8. **Run T, forced trigger (optional, item 26.5):** `cp-ctl.sh config act 0.0` while idle; `loadgen-run.sh --cp-arm steady 300`; then `cp-ctl.sh config log 1.0`. Judged as kind's check 9: exactly one `act` line with `http_status` 202, one `action_result` `switched`, exactly one new `patronictl history` row, later crossings `skip_latched`, `ROWS BY ID: PASS`, data loss 0, money conserved; `STABLE` expected to fail, not counted. Report the act line's `t_s` against the promotion on `t_s`, and the 503s (28.7).
    9. **Run F20, only on my word:** as F5 with `apply 20 120`, only if F5 and F10 moved neither signal, and only if I send `F20 GO`.
    10. If the bootstrap ends with less than 60 min before the hard stop, run F5 before L, then L, then stop adding runs.
    11. After each run with a fault: `netchaos.sh check` must exit 0 before the next run starts.
    12. Exports: `prom-export.sh p6-s4 <first run start> <last run end>` (control plane series included), then `node-clock-check.sh post-runs`.
    13. **Safe state before teardown:** `netchaos.sh check` exits 0; the control plane disarmed at `log` 1.0 (`cp-ctl.sh status`); no `scheduled_switchover` in `/cluster`. Then tell me to run `eks-down.sh`.

30. **Never, in this session:** `modprobe` or any module load on a node (preloading is a node change that needs a decision first); editing a running NetworkChaos; a second apply after a reset (correction 25.1); a fault other than those in item 29; any change to the control plane's params, image or chart; `recommend`; any docker or kind command (if one seems needed, stop and ask; the Docker rule in brief Section 9 applies word for word).

### 29 Nov 2026, after Stop 3

31. **write_p95 resolution (OQ69), read-only, offline.** No cluster, AWS,
    docker or kind. From the run folders and docs/evidence/p6-s4/series/:
    1. For runs L, F5 and F10, the share of transfer requests per
       wallet_request_seconds bucket in each run's steady window
       (t_s 30-120) and fault window (6 evaluations after the apply to the
       fault's end), from loadgen's own latency records if the bucket
       series were not exported. Say which source you used.
    2. Check this explanation: with nearly every request in one bucket,
       histogram_quantile(0.95) = lower + 0.95 * width (0.02425 steady,
       0.2425 under both faults). Report the observed values beside it.
    3. The exact mean latency per window,
       rate(_sum[30s]) / rate(_count[30s]), if the series allow;
       otherwise the mean from loadgen's records, labelled as such.
    4. One table, at most 15 lines, in docs/checkpoints/p6-c.md as an
       appendix "write_p95 resolution". No change to any code or values.

### 30 Nov 2026, correction 32

32. **`write_mean` replaces `write_p95` (D305; amends D260 and D270).**
    1. **Gate first, before any code.** From correction 31's appendix in `docs/checkpoints/p6-c.md`, report for runs L, F5 and F10: the exact mean latency per window (`rate(_sum[30s]) / rate(_count[30s])` for `/api/transfers`), as n, min, median, p95 and max for L, and for F5 and F10 the same figures before, during (from 6 evaluations after the injection event to the delete) and after. Also give the per-bucket shares for one steady window and one window during each fault. The gate passes if (a) F5's median during the fault is above L's maximum and (b) the interquartile ranges of F5 and F10 during the fault do not overlap. If either fails, stop, report the numbers and wait. Write no code.
    2. **The signal.** The control plane's second signal becomes `write_mean` = `sum(rate(wallet_request_seconds_sum{job="wallet",service="transaction",route="/api/transfers"}[30s])) / sum(rate(wallet_request_seconds_count{job="wallet",service="transaction",route="/api/transfers"}[30s]))`. The window value is the expression's result (a 30 s mean already); it is not averaged again. A NaN, an empty result or a zero count is stale, as before. Rename it everywhere the signal name appears: the JSONL `signals` key, the `fyp_cp_signal{signal=...}` label, parameter sets, tests, `cp-ctl.sh status` output, and panel 13 if it names the signal. `repl_lag` is unchanged. Report every file you changed with file:line, and whether the expression lives in code or in chart values.
    3. **Parameter sets.** Keep `kind-placeholder-1` and `-2` and the `write_p95` handling needed to recompute their logged lines, so evidence from before this correction still rescores exactly (a test: rescore check 13's JSONL under `kind-placeholder-2` and match every logged score). Add `kind-placeholder-3` for `write_mean`, with `b` and `c` set from item 5's kind runs by the same methods as correction 17 and check 12. Replace `eks-uncalibrated`'s write-latency entry with `write_mean` placeholders taken from item 1's EKS figures (`b`: L's inclusive 95th percentile; `c`: F10's median during the fault). These are placeholders for session 5's rehearsal; calibration replaces them. `score.py` stays standard-library only.
    4. **Tests and build.** Every suite passes; `ruff` and `shellcheck` clean. Commit, print `CORR32 CODE <commit>`, and wait: I push, CI builds the image, then you pin its index digest in both values files with the existing pin step and run `check-eks-values.sh`. Commit the pin.
    5. **Kind check on `fyp`** (C3, kind timings, D59), after I approve the chart upgrade. The Docker rule (Section 9) comes first, word for word.
       1. `cp-ctl.sh status` shows the new image digest, `log` 1.0 and `kind-placeholder-2`. Runs a and b are judged on raw signal values only; they supply `kind-placeholder-3`'s values (step 4).
       2. Run a: `loadgen-run.sh --cp-arm steady 300` in `log` 1.0. Every step 2 verdict, `STABLE: PASS`, `ROWS BY ID: PASS`; `write_mean` present on every line after the first 30 s; its n, min, median, p95 and max.
       3. Run b: as run a, with `netchaos.sh apply 5 120` at `t_s` 120 and `netchaos.sh delete` after the run; `netchaos.sh check` exits 0 after. `write_mean` and `repl_lag` medians before, during and after; 503 count; whether `write_mean` stays above run a's maximum for 6 consecutive evaluations.
       4. Then set `kind-placeholder-3` from runs a and b, commit it, and show one `cp-ctl.sh status`.
    6. **Report** `docs/checkpoints/p6-d.md`: item 1's gate with its numbers, the files changed, the image digest and pin commit, item 5's figures, and anything that would change session 5 (for example a steady `write_mean` that wanders more than `repl_lag`). Commit it and wait. No tag and no push.

    Never in this correction: any change to `repl_lag`, the score form, the window, the evaluation interval, the switchover path or the gates; any EKS call; a fault other than item 5's; a docker or kind command outside the Docker rule.

33. **Amends 32.3 and 32.5.1.**
    1. The running control plane loads only a parameter set whose signals are exactly `repl_lag` and `write_mean`. Any other set is refused at config load with a clear error, and a test covers it. `kind-placeholder-1` and `-2` stay in the repository for offline rescoring of old evidence only. 32.3's rescoring test runs through the score module, not the running image.
    2. Add `kind-mean-bootstrap`: `repl_lag` b and c as in `kind-placeholder-2`; `write_mean` b and c the same as `eks-uncalibrated`'s new entry (32.3: L's inclusive 95th percentile and F10's median during the fault); weights 0.5 and 0.5. It exists only so the new image can run runs a and b. The score under it is not judged, and it is not used again once `kind-placeholder-3` exists.
    3. 32.5.1 now reads: `cp-ctl.sh status` shows the new image digest, `log` 1.0 and `kind-mean-bootstrap`.
    4. Before 32.4's commit: say where item 1's means came from. If they came from loadgen's acknowledgements rather than `wallet_request_seconds_sum` and `_count`, recompute item 1 from session 4's `prom-export.sh` series if those series were exported, and report both sets side by side. The gate stands on the histogram figures. If the series were not exported, say so; run b on kind is then the first histogram check, and `p6-d.md` states it.

### 30 Nov 2026, correction 34

34. **`prom-export.sh` exports `write_mean` and its histogram series.** Add to its query list (1) `sum(rate(wallet_request_seconds_sum{job="wallet",service="transaction",route="/api/transfers"}[30s])) / sum(rate(wallet_request_seconds_count{job="wallet",service="transaction",route="/api/transfers"}[30s]))` as `write_mean`, and (2) the raw `wallet_request_seconds_sum` and `_count` for that route. Update any test or golden file that lists the queries; `shellcheck` clean. Then commit `p6-d.md` and stop. No push, no tag.

### 30 Nov 2026, correction 35

35. Commits 5605e9f, 49efe8a and 9560314 are accepted. The merge 6b35d6a is the user's; leave it.
    1. **Live check of `prom-export.sh` on `fyp`.** Docker rule (brief Section 9) first. Export kind run b's time range. PASS when:
       1. the three new files are non-empty;
       2. `write_mean` recomputed from the raw `_sum` and `_count` exports equals `signal-write_mean.json` at the same timestamps (relative difference < 1e-9);
       3. its medians before, during and after the fault are each within 5% of `p6-d.md`'s 0.0200 / 0.0954 / 0.0137.

       If run b's range is no longer in Prometheus, stop and report. Do not start a new run without asking.
    2. Add a test to the script suites: the `write_mean` expression in `prom-export.sh` equals the one in `signals.py` (string compare after collapsing whitespace).
    3. Phase 7 moves to `main`. Record `git worktree list`. If `git -C /home/shawn/projects/fyp-predictive-failover-p7 status --porcelain` is empty, run `git worktree remove` on it, then `git branch -d p7/experiment` (never `-D`). If either one refuses, stop and report. Record `git worktree list` again.

    Commit the correction text first, then the code. End with `CORRECTION 35 DONE <commit>`. Do not push.

### 1 Dec 2026, the freeze

36. **Pin `eks-cal-1`.**
    1. In `infra/charts/control-plane/values-eks.yaml`, replace `eks-uncalibrated` with a set whose `params_id` is `eks-cal-1`.
       - `b` and `c` for `repl_lag` and `write_mean`: copy the full-precision floats, in seconds, from `docs/evidence/p7/s5-calibration.json`, not the rounded milliseconds in `p7-s5.md`.
       - Weights 0.5 and 0.5. Same fields as `eks-uncalibrated`.
       - Nothing else in the file changes. `values-local.yaml` (`kind-placeholder-3`), the image and the chart version stay as they are. Don't edit the calibration JSON.
    2. Checks:
       - a test that loads the set from `values-eks.yaml` through `Params.from_dict` and asserts `b` and `c` equal the JSON's values exactly;
       - the control plane tests;
       - the analysis tests;
       - `check-eks-values.sh` PASS.

       Report the set's sha256 computed the way `cp-ctl.sh status` hashes it. That is the hash session 6's gate will expect.
    3. Rescore offline under `eks-cal-1` (information only, not judged):
       - the steady score's 99th percentile over Cal-S1 and S2 (`t_s` ≥ 30) and the median score under Fc over Cal-F1 to F3. These must equal the calibration file's range lo and hi;
       - R2's median score during Fe, and R1's median score from 6 evaluations after injection to the freeze.
    4. Commit the pin as its own commit. Then create the annotated tag `p7-score-freeze` on it, with message "Score frozen: eks-cal-1 (D329)". Don't push.

## 11. Common mistakes

1. **A switchover without `scheduled_at`.** Its key can act after a hang, after the caller has given up (D.5 cases A and C).
2. **Sending the request to the leader.** A hung leader leaves it in the socket backlog and acts on it when it wakes.
3. **Retrying a switchover, or setting the latch after the send.** One opportunity, one action.
4. **Treating a timeout as "nothing happened".** The confirm step reads `/cluster` in every case.
5. **An all-signals stale rule.** Stale is judged per signal; during a freeze `write_p95` keeps rising while `repl_lag` goes stale, and acting then sends a request towards a hung leader.
6. **Panel 5's lag, or the Load Generator's metrics, as a signal.**
7. **Exporting a stale gauge.** Remove it, so Prometheus shows a gap.
8. **Editing a running NetworkChaos.** The webhook refuses it; delete and create.
9. **A non-stdlib import in `score.py`.** The analysis code imports it without the server extra.
10. **Changing `data-layer`, the wallet chart or the services.**
11. **A release name other than `control-plane`.** `loadgen-run.sh`'s EKS release record reads the chart folder by that name.
12. **`storageClassName` or the control-plane node key in `values-eks.yaml`.**
13. **Leaving `fyp` with a NetworkChaos object or a netem qdisc.**
14. **Any `docker` or `kind` command without the Docker rule**, and `git add -A`, and committing `CLAUDE.md`.
