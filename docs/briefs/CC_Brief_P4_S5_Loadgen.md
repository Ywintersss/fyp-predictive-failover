# Claude Code brief: services phase step 5, the Load Generator and the first D133 run

Repository: `Ywintersss/fyp-predictive-failover` (WSL). Written 5 Nov 2026 in Chat 19, corrected against `docs/checkpoints/p4-s5-context.md` (HEAD `36e2c46`). Save this file as `docs/briefs/CC_Brief_P4_S5_Loadgen.md` and commit it on its own before Phase A.

Decision numbers: D1 to D93 are in register Volume 1, D94 to D179 in Volume 2 v1.6. D180 to D184 were settled in Chat 19 and enter the register at v1.7; until then, Section 3 of this brief is their record.

---

## 1. What and why

This step builds the experiment's measuring instrument and uses it for the first time. You will build:

1. The Load Generator: a Python program that sends 50 requests a second to the wallet services, 70% transfers and 30% balance reads, on an open-loop schedule. It writes one acknowledgement record per request and one manifest per run (D109 to D111).
2. Its image and CI workflow, which fetch the contract over SSH with a read-only deploy key (D124).
3. The `loadgen` chart: a StatefulSet in namespace `experiment` with its own run volume (D126, D180).
4. Three scripts: `switchover.sh` (D179), `loadgen-run.sh` to drive a run end to end, and a committed `clockwatch.py` (D178).
5. Two small changes to existing scripts: `routing-check.sh steady` also judges `wretr`, and `pin-image.sh` learns `fyp/loadgen`.

Then you run the step's exit check, the two acceptance tests of D133 on the thin path.

Every metric in the thesis (MTTR, the disruption window, data loss) will be computed from the files this program writes. A Load Generator that falls behind its schedule without saying so, or stamps a request as sent while it waits in a client queue, would bias every later result. Most of this brief is about preventing those two faults.

Answer to the context pass's question 4: the register numbers are right. D124 covers both the CI role records and the deploy key with its SSH mount. D155 covers both the consumer's Python pin and the rule that an exit check pins its environment. D122 covers the Load Generator, PgBouncer and HAProxy images. The repository's comments cite each entry for one of its parts.

---

## 2. Hard rules

1. Do not edit anything under `infra/charts/data-layer/` or `infra/charts/db-routing/`, comments included. A changed `db-routing` ConfigMap restarts PgBouncer at the next upgrade. If an exit check suggests a routing change (for example `fall 3`), stop and report it. The change is decided in chat.
2. Do not change the application repository. You may clone it read-only into a directory under `/tmp` to read files, and you delete that directory afterwards.
3. Images reach the cluster only from CI, by index digest (D73, D136). You never push an image, never write a digest by hand, and never run `pin-image.sh` without the user's go-ahead. The user pushes `main`, watches the workflow and runs `pin-image.sh`.
4. `bootstrap-local.sh` only installs and never upgrades or uninstalls (D102, D176). Any `helm upgrade` in this step is a deliberate command that you name in the notes, and it never runs while a run is in progress, because it restarts `loadgen-0`.
5. Every interval is timed on the monotonic clock: in Python `time.monotonic_ns()`, in shell `sleep` or a Python helper, never arithmetic on `date` (D178). The wall clock only labels records so they can be lined up with events elsewhere.
6. Never print, log, commit or pass on a command line a password or the deploy key. Passwords reach pods on stdin (the `wallet-check.sh` pattern).
7. Ask the user before `kind delete cluster`, before the first `patronictl switchover` of the step, and before any `helm upgrade`.
8. Laptop timings are not measurements (D59). Report them as kind timings and draw no thesis conclusion from them.
9. One commit per numbered build item, in the repository's existing style (`loadgen: ...`, `loadgen chart: ...`, `switchover.sh: ...`). Annotated tags `p4-s5-a-image`, `p4-s5-b-chart` and `p4-s5-loadgen`. Notes in `docs/implementation-notes.md` under headings `## YYYY-MM-DD · P4-S5 · Phase X`, append-only.
10. No em dashes, en dashes or curly quotes in anything you write.

---

## 3. Register values

### 3.1 Decisions from Chat 19

| ID | Decision |
|---|---|
| D180 | The Load Generator runs as a StatefulSet with one replica, `loadgen-0`, in namespace `experiment`. Its run volume comes from `volumeClaimTemplates` with `persistentVolumeClaimRetentionPolicy` `Retain` on both deletion and scale-down, as for Prometheus (D98). The pod is long-lived and serves `/healthz` and `/metrics`. A run is started with `kubectl exec loadgen-0 -- loadgen start ...`, which returns at once; the server process owns the run, so a dropped terminal cannot end it. One run at a time. Each run gets a fresh scheduler, client and writer. The control endpoints answer only requests from `127.0.0.1` |
| D181 | The Load Generator's source, tests and Dockerfile live in `infra/loadgen/`, which is also the image build context. `infra/images/` keeps packaging of third-party software. Closes the Load Generator part of OQ32 |
| D182 | The HTTP client is one `httpx2.AsyncClient` per run with `Timeout(10.0)`, `trust_env=False`, and a transport with `retries=0` and `Limits(max_connections=500, max_keepalive_connections=100, keepalive_expiry=<below the server's keep-alive>)` (Section 6, mistake 4). `sent_mono_ns` and `sent_at` are stamped by httpcore's `trace` extension at `http11.send_request_headers.started`, so time spent waiting for a pooled connection counts as lag, not as service time. Every record carries `in_flight` |
| D183 | The exit check uses two runs: 10 minutes with no fault (exit checks 1 and 4), then 5 minutes with a switchover started 120 s after the run starts (exit check 2) |
| D184 | Image tag `<project.version>-<sha7>` from `infra/loadgen/pyproject.toml`; pin key `loadgen.image.digest`; base and uv as the services image (D169); repository secret `WALLET_APP_DEPLOY_KEY`; GitHub's host key committed, not fetched at build time; control-plane placement in `values-local.yaml` only; requests 200m CPU and 256Mi memory, 512Mi memory limit, no CPU limit; `switchover.sh` completes only when `/cluster` shows the new leader and the old leader `streaming`; `routing-check.sh steady` fails on a `wretr` change; `clockwatch.py` committed to `infra/scripts/`; balance reads call A2 |

### 3.2 Earlier decisions this step implements

| ID | What it fixes here |
|---|---|
| D109 | The acknowledgement record (final field list in 3.3) |
| D110 | The run manifest and the run ID form `r-YYYYMMDDTHHMMSSZ-xxxx`, from `wallet_contract.events.new_run_id` |
| D111 | `runs/<run_id>/manifest.json` and `runs/<run_id>/acks.jsonl` on the volume, written by a separate writer task about once a second |
| D116 | Amounts uniform from RM 1.00 to RM 100.00 in whole sen; sender and receiver uniform and always different |
| D117 | A seeded `random.Random` chooses only the operation, accounts and amounts. Transfer IDs are `uuid.uuid4()`, never drawn from the seeded generator |
| D128 | Requests go to the in-cluster Services, never an ingress |
| D137, D146 | The steady-state guard: zero HAProxy state changes and `wretr` unchanged at 0 over the no-fault run |
| D150 | `X-Run-Id` on every request; `X-Request-Id` is the transfer's `id` for a transfer and a fresh UUIDv4 for a read |
| D152, D155, D157 | `wallet-contract` from `git+ssh` at `contract-v0.3.0` (subdirectory `contract`); `requires-python = "==3.13.*"` and `.python-version` `3.13`; `starlette==1.7.0`. The context pass showed the resolver picks Starlette 1.10.0 without the pin |
| D160 | Account IDs from `wallet_contract.seed.seed_account_id(n)`, n from 1 to 1000 |
| D166 | A 500 is a `server_error`, reconciled like a late commit later |
| D173 | Kind-only control-plane placement, in `values-local.yaml` |
| D176 | The new bootstrap step uses `needs_install` |
| D178, D179 | Monotonic timing; the switchover script and its runner and candidate rules |

### 3.3 The acknowledgement record

A pydantic model `AckRecord` in the Load Generator package, `extra="forbid"`, one JSON line per request, in this field order:

| Field | Type | Meaning |
|---|---|---|
| `run_id` | str | The run's ID |
| `seq` | int | Schedule order, 0 to N-1, no gaps |
| `op` | `"transfer"` or `"balance_read"` | Operation |
| `request_id` | UUID string | The transfer `id`, or the read's fresh UUIDv4; sent as `X-Request-Id` |
| `scheduled_mono_ns` | int | `start_mono_ns + seq * 1_000_000_000 // rate`, integer arithmetic |
| `sent_mono_ns` | int or null | From the trace event. Null if the request headers were never sent (connect failure, pool timeout) |
| `done_mono_ns` | int | When the response or the error arrived |
| `scheduled_at` | UTC timestamp | Run start wall time plus the scheduled offset. Derived, so a wall-clock step cannot reorder it |
| `sent_at`, `done_at` | UTC timestamp or null | Wall clock read at the same moment as the matching monotonic stamp |
| `in_flight` | int | Requests started and not yet finished, this one included, at the moment it was started |
| `outcome` | `ack`, `rejected`, `server_error`, `timeout`, `conn_error` | 2xx is `ack`; 4xx is `rejected`; 5xx is `server_error`; an httpx2 `TimeoutException` (including `PoolTimeout`) is `timeout`; any other transport error is `conn_error` |
| `http_status` | int or null | Null when no response arrived |
| `error_code` | str or null | The `code` from the service's error body for an HTTP error, or the httpx2 exception class name for a client-side failure |

Timestamps serialise as UTC with a `Z` suffix and microseconds. A 4xx is a bug in the generator during this step (every account exists and funds cannot run out, D116), so the exit check requires zero `rejected`.

### 3.4 The run manifest

`manifest.json`, written atomically (temporary file in the same folder, then `os.replace`) twice: when the run starts and when it ends. It holds:

1. `run_id`, `schema_version` (1), and the placeholders `pair`, `arm` (`none`), `scenario` (`steady` or `switchover`), `fault_class`, `threshold`, `repeat` (D110).
2. The workload: `rate`, `seconds`, `transfer_share` (0.7), `seed`, the two target URLs and HTTP methods, and the note that balance reads hit A2 on the primary until step 6.
3. The client settings actually in use, read back from the live client: timeout, pool limits, keepalive expiry, `trust_env`, retries.
4. Provenance: the Load Generator's own image revision (baked in at build), the installed `wallet_contract` version and, from its `direct_url.json` if uv wrote one, the commit and requested revision; the Python version; and the `meta` object passed in by `loadgen-run.sh` (infrastructure commit and dirty flag, every image reference with digest, Helm release app versions).
5. Clocks: wall time and `monotonic_ns` read together at start, and again at end.
6. At the end only: `ended_at`, `end_reason` (`completed`, `stopped` or `error`, with the message), counts per outcome and op, maximum `in_flight`, maximum writer queue depth, rows written. A manifest without `end_reason` means the run died.

---

## 4. How to work

Work in three phases. Each ends with a checkpoint report in `docs/checkpoints/p4-s5-<phase>.md`, a notes entry and a tag, and you stop until the user replies. If anything in the repository contradicts this brief, stop and ask rather than choose.

### 4a. Before Phase A

1. Commit this brief on its own.
2. Record `uv --version`. The user is updating WSL's uv to the 0.12 line. If it still reports 0.11, stop and ask, because the lock file should come from the same uv generation the image uses.
3. Clone the application repository read-only to `/tmp/p4s5-app.*` at tag `p4-s3-backend` (the user's SSH key works, as the context pass showed). Read `services/Dockerfile`, `services/pyproject.toml`, `services/uv.lock` and `.github/workflows/wallet-services-image.yml`. Note the base image digest, the uv image digest, the exact pins of `httpx2`, `uvicorn` and `prometheus-client`, how `self-check` is built, and the uvicorn keep-alive setting the services use (`timeout_keep_alive`, default 5 s). Read `contract/wallet_contract/models/loadgen.py` and say whether its `LoadgenStatus` fits `GET /runs/current`. Delete the clone.
4. The deploy key exists and its private half is the infrastructure repository secret `WALLET_APP_DEPLOY_KEY` (confirmed by the user on 5 Nov 2026, including a test that greeted with the repository name).

### Phase A: source, image and scripts (no cluster changes)

A1. `infra/loadgen/` as its own uv project:
- `pyproject.toml`: name `fyp-loadgen`, version `0.1.0`, `requires-python = "==3.13.*"`, a console script `loadgen`. Runtime dependencies `wallet-contract` (uv source: git over SSH, subdirectory `contract`, `rev = "contract-v0.3.0"`, as the context pass found uv writes it), `starlette==1.7.0`, and `httpx2`, `uvicorn` and `prometheus-client` at exactly the services' versions. Plain `uvicorn`, never `uvicorn[standard]` (D159). A dev group with `pytest` at the contract's pin.
- `.python-version` with `3.13`, and `uv.lock`.

A2. The package, split into small modules: settings, workload (seeded draws), schedule, client, records (`AckRecord`, manifest model), writer, run (one run's lifecycle), server (FastAPI app) and cli. Requirements:
- Schedule: for `seq` in `range(rate * seconds)`, sleep until `scheduled_mono_ns`, then create one task for the request and move on. If the loop is late, send at once. Never skip a slot, never batch slots, never wait for a reply before the next send.
- Workload draws, in this fixed order per `seq` from one `random.Random(seed)`: `rng.random() < 0.7` decides the op. A transfer then draws `rng.sample(range(1, 1001), 2)` for sender and receiver and `rng.randint(100, 10000)` sen, formatted as `f"{sen // 100}.{sen % 100:02d}"`. A read draws `rng.randint(1, 1000)`. The same seed gives the same sequence of ops, accounts and amounts. Transfer IDs come from `uuid.uuid4()`.
- Transfer: `POST http://transaction.wallet.svc.cluster.local:8000/api/transfers` with body `{"id", "from_account_id", "to_account_id", "amount"}` built through the contract's `TransferCreate` model. Read: `GET http://account.wallet.svc.cluster.local:8000/api/accounts/{id}`. Both URLs are settings with these defaults.
- Writer: an `asyncio.Queue`; a task that wakes about once a second, drains the queue and writes the batch through `asyncio.to_thread` with `flush` and `os.fsync`. The scheduler never touches the file. At the end of a run, wait for every request to finish (bounded by the client timeout), drain the queue, then write the final manifest.
- Server: uvicorn from code, `loop="asyncio"`, `http="h11"`, one worker, access log off, port 8080. Routes: `GET /healthz` (never depends on a run), `GET /metrics`, `POST /runs` (start; 409 if a run is active), `GET /runs/current`, `POST /runs/current/stop`. The three run routes return 403 unless the client address is `127.0.0.1`.
- CLI: `loadgen serve`, `loadgen start --seconds N --rate R --seed S --scenario NAME [--meta-stdin]` (posts to the local server, prints the run ID, returns), `loadgen status`, `loadgen stop`, `loadgen self-check`, and `loadgen report <run_dir>` (Section 5). `self-check` prints the Python version, the `wallet_contract` version and commit, `seed_account_id(1)` (must be `b26e716d-611b-5249-80e3-ef020da47b16`), the Starlette version (must be 1.7.0) and whether `uvloop` imports (must not).
- Metrics, without ID labels: `loadgen_requests_total{op,outcome}`, `loadgen_schedule_lag_seconds` (histogram of sent minus scheduled), `loadgen_in_flight`, `loadgen_writer_queue_depth`, `loadgen_runs_total{end_reason}`.

A3. Tests that run with `uv run pytest` without a cluster: the schedule's integer arithmetic over 30,000 slots; the same seed giving the same ops, accounts and amounts and different seeds giving different ones; every amount matching the contract's pattern and lying in 1.00 to 100.00; sender never equal to receiver; the outcome mapping for 201, 200, 404, 409, 422, 500, 503, a read timeout, a pool timeout and a connect error; the trace stamp, using a local stub server that delays replies and a client limited to 2 connections, where the third request's `sent_mono_ns` must be later than its start by roughly one reply time; the writer losing no rows across a cancelled run; the manifest replace being atomic; `AckRecord` rejecting an unknown field. Mutation-check at least the outcome mapping and the trace stamp: break each on purpose and show a test fails.

A4. `infra/loadgen/Dockerfile`, `infra/loadgen/.dockerignore` and `infra/loadgen/github_known_hosts`:
- `# syntax=docker/dockerfile:1` on line 1. The services' base image and uv image, pinned by the same digests.
- The builder stage installs `git` and `openssh-client`, copies `github_known_hosts` to the build user's `~/.ssh/known_hosts`, and runs `RUN --mount=type=ssh uv sync --frozen --no-dev --no-editable` into `/opt/venv`.
- The final stage holds only the virtual environment, runs as uid 10001, sets `PYTHONUNBUFFERED=1` and `PYTHONDONTWRITEBYTECODE=1`, takes the build argument `LOADGEN_REVISION` as an environment variable for the manifest, and has `ENTRYPOINT ["loadgen"]` with `CMD ["serve"]`.
- `kubectl cp` needs `tar` in the container. Check that the final stage has it.
- `github_known_hosts` holds GitHub's `ssh-ed25519` line, taken from `https://api.github.com/meta` (`ssh_keys`). Check that `ssh-keygen -lf` prints the fingerprint GitHub publishes in its documentation, `SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU`, and stop if it does not.

A5. `.github/workflows/loadgen-image.yml`, a copy of `pgbouncer-image.yml` with these changes:
- `paths: infra/loadgen/**`, `CONTEXT: infra/loadgen`, `IMAGE` and `ECR_REPOSITORY` for `fyp/loadgen`.
- The version comes from `project.version` in `infra/loadgen/pyproject.toml`, read with the runner's `python3` and `tomllib`. The tag is `<version>-<sha7>`.
- After `setup-buildx-action`, a step starts an `ssh-agent` on a socket under `$RUNNER_TEMP`, adds the key from `secrets.WALLET_APP_DEPLOY_KEY` through an `env:` variable and stdin, and exports `SSH_AUTH_SOCK`. The key never appears on a command line or in a file.
- Before the build, a test job step runs `uv sync --frozen` and `uv run pytest` in `infra/loadgen` with the same agent, so tests gate the push.
- The build adds `--ssh default` and `--build-arg LOADGEN_REVISION=$GITHUB_SHA`.
- The per-platform smoke test runs `loadgen self-check` on each platform's own manifest and checks its four values.
- Every action pinned by SHA, as in the PgBouncer workflow. Update the stale "Patroni" wording in the header of `.github/scripts/image-change-filter.sh` in a separate commit.

A6. `pin-image.sh` gains the row `fyp/loadgen|public.ecr.aws/i6w7o2q3/fyp/loadgen|loadgen|loadgen`. Do not run it.

A7. `infra/scripts/clockwatch.py`: the step 4 evidence script, committed. Standard library only, run with `python3 -I`, arguments for duration and an output path, printing each step over 50 ms with its direction, and a summary line.

A8. `routing-check.sh steady` also reads `wretr` for every server at both ends and fails if it changed. Nothing else in the script changes.

A9. `infra/scripts/switchover.sh` (D179):
- Reads `/cluster` through the API proxy as the step 4 driver did. The leader is the member with `role == "leader"`. The candidate is the first `streaming` replica unless `--candidate` names one. The runner is the third member. It refuses if no streaming replica exists.
- `--dry-run` prints leader, candidate and runner and exits. This is the only mode you run in Phase A.
- Otherwise it runs `patronictl switchover --leader L --candidate C --force` in the runner, then polls `/cluster` every 0.5 s until the candidate is `leader` and the old leader is `streaming`, with a 60 s limit. It prints the elapsed time on the monotonic clock to the `patronictl` return and to completion, plus the wall time of each for alignment, and exits 1 on the limit.
- It uses the private kubeconfig pattern and prints the context.

Phase A ends when the user has pushed, the workflow has built the image, and the user has run `pin-image.sh fyp/loadgen <tag>`. Report in `docs/checkpoints/p4-s5-a.md`, tag `p4-s5-a-image`.

### Phase B: chart and run driver

B1. `infra/charts/loadgen`, following the `wallet` chart's conventions (guards, labels, security contexts, `enableServiceLinks: false`, `automountServiceAccountToken: false`, read-only root filesystem, drop ALL):
- Guards: release namespace `experiment`; `loadgen.image.digest` matches `^sha256:[a-f0-9]{64}$`.
- A headless Service `loadgen`, port `http` 8080, for the scrape job in step 6.
- The StatefulSet of D180: `serviceName: loadgen`, one replica, `fsGroup: 10001`, the volume `runs` mounted at `/runs`, readiness and liveness on `/healthz`, resources from D184, placement from values.
- `values.yaml` with `storage.size: 1Gi` and `storageClassName: ""`; `values-local.yaml` with `standard`, the control-plane placement block and the comment pattern of the other charts.
- Check that the local-path volume is writable as uid 10001.

B2. `bootstrap-local.sh`: a `loadgen` step after `wallet`, with `needs_install loadgen experiment`, `helm install loadgen ... -n experiment -f .../values-local.yaml --timeout 5m`, then `kubectl -n experiment rollout status statefulset/loadgen --timeout=300s`. Renumber the steps.

B3. `infra/scripts/loadgen-run.sh steady|switchover [SECONDS]` (defaults 600 and 300):
1. Checks `loadgen-0` is Ready and `loadgen status` shows no active run.
2. Collects `meta`: `git rev-parse HEAD` and whether the tree is dirty; the image of every pod in `data`, `wallet` and `experiment`; `helm list -A -o json` app versions. Records the services' pod names, UIDs and restart counts.
3. Starts `clockwatch.py` on the host in the background, writing beside the run's evidence.
4. Starts the run with `kubectl exec -i loadgen-0 -n experiment -- loadgen start ... --meta-stdin`.
5. Steady mode: runs `routing-check.sh steady SECONDS` alongside. Switchover mode: sleeps 120 s from the start command's return, then runs `switchover.sh`.
6. Polls `loadgen status` until the run has ended, then copies `runs/<run_id>` with `kubectl cp` to `docs/evidence/runs/<run_id>/`.
7. Compares the services' pods with step 2, runs `uv run --project infra/loadgen loadgen report` on the copy, and prints one verdict line per exit check.

B4. Install `loadgen` with the bootstrap's exact command, then a 60 s smoke run in steady mode. Report in `docs/checkpoints/p4-s5-b.md`, tag `p4-s5-b-chart`.

### Phase C: exit check

C1. Ask the user to rebuild the cluster from scratch with `bootstrap-local.sh`, or ask before running `kind delete cluster --name fyp` yourself. Check the hook Job's first `db-init` log as in step 4 and save it.
C2. Run the 10-minute steady run (exit checks 1, 3, 4 and 5).
C3. Ask the user, then run the 5-minute switchover run (exit checks 2, 3 and 5).
C4. Run `bootstrap-local.sh` a second time (exit check 6) and the render checks (exit check 7).
Report in `docs/checkpoints/p4-s5-c.md`, tag `p4-s5-loadgen`.

---

## 5. What `loadgen report` computes

Given a run folder, it validates every line with `AckRecord` and the manifest, then prints:
1. Rows, the `seq` range, and whether `seq` is contiguous; rows against the manifest's count.
2. Achieved send rate over the run (sent requests divided by the span of `sent_mono_ns`), and the transfer share.
3. Lag (`sent_mono_ns - scheduled_mono_ns`) at p50, p99 and maximum, overall and per 10 s window; the number of null `sent_mono_ns`.
4. Maximum `in_flight` and its time; the count of `PoolTimeout`.
5. Outcomes by op, and `error_code` counts.
6. For transfers ordered by `sent_mono_ns`: the first non-ack, the last non-ack, the first ack after the last non-ack, and the longest interval between consecutive acked transfers. The same for reads.
7. The wall-minus-monotonic offset at the run's start and end, from the manifest, and the largest jump in `sent_at - sent_mono_ns` between consecutive records (a clock step during the run).

It never computes MTTR. That waits for the analysis code and EKS runs.

---

## 6. Common mistakes

1. Stamping `sent_at` before calling `client.post()`. Time spent waiting for a pooled connection then looks like service time. In a sandbox test with a 4 s server stall at 50 a second, a pool of 100 connections hid a p99 lag of 2.37 s this way and stretched the visible gap from 4.0 s to 4.5 s. With 500 connections and the trace stamp, p99 lag stayed at 3.3 ms while 201 requests were in flight. Stamp from the trace event.
2. Awaiting each request in the scheduler loop. That turns the generator into a closed loop: when the services slow down, it sends less. Each request is its own task.
3. Computing the schedule with floats (`start + i / rate`) or by adding a period each loop. Both drift. Use the integer formula in 3.3.
4. Client keep-alive at or above the server's. Uvicorn closes an idle connection after `timeout_keep_alive` (5 s by default). If the client keeps it as long, it can reuse a connection the server is closing, and the request fails as a `conn_error` with no fault injected. Set `keepalive_expiry` to less than half the server's value and record both in the manifest.
5. Drawing transfer IDs from the seeded generator. Repeated IDs across runs would hit the idempotency check and return 200 without writing anything (D117).
6. Leaving `trust_env` at its default (`True`): the client then reads proxy variables from the pod environment.
7. Writing files from the scheduler task, or calling `fsync` on the event loop. A slow disk would then delay sends.
8. Treating a 4xx as a failed write. It is a business refusal (`rejected`), and in this step it means a generator bug.
9. Running `helm upgrade loadgen` during a run. It restarts `loadgen-0` and ends the run without `end_reason`.
10. Reading `wretr` only at the end of a run. It is a counter since HAProxy started, so it must be compared between start and end of the same window.
11. Fetching GitHub's host key with `ssh-keyscan` during the build. That trusts whatever answers first. The key is committed and its fingerprint checked.
12. Passing the deploy key with `--build-arg` or `COPY`. Either writes it into an image layer. Only the SSH mount is allowed.

---

## 7. Exit check

Each check names the environment it ran in: cluster rebuilt on which date, every image digest, the Load Generator's Python version.

1. Rate and lag (10-minute steady run). 30,000 requests with contiguous `seq`; transfer share 70% plus or minus 2 points; lag p99 at most 25 ms and maximum at most 250 ms; zero null `sent_mono_ns`; maximum `in_flight` below 500; zero `PoolTimeout`; every outcome `ack`. If the lag limits fail, report the per-window figures and stop. Do not tune anything.
2. Switchover under load (5-minute run). `switchover.sh` completes. Acked transfers before the switchover, then non-ack transfers, then acked transfers again on the new primary until the end of the run. Report the counts and codes, the times from item 6 of Section 5 on the monotonic clock, and the same for reads (which also hit the primary in this step). Neither service pod restarted.
3. Copy-out. Both run folders copy out with `kubectl cp`; every line validates; row counts match the manifests; both manifests have `end_reason: completed`.
4. Steady-state guard. `routing-check.sh steady 600`, run alongside the 10-minute run, passes: zero state changes and `wretr` unchanged on every server. If anything changes, stop and report; raising `fall` to 3 is decided in chat (rule 1).
5. Clock. `clockwatch.py` output exists for both runs, and the report's clock lines are included. Say whether any step fell inside a run.
6. Bootstrap. A second run of `bootstrap-local.sh` changes nothing: Helm revisions, pod UIDs, restart counts and the PVC are identical before and after.
7. Render guards. `helm template` of `loadgen` refuses a wrong namespace and an empty digest.

When all seven pass, tell the user that step 5 is done, so they can book meeting 2 (D148).

---

## 8. Report format

Each checkpoint report has these sections:

1. Summary: what was built, the commits, the tag.
2. Environment: tool versions, cluster build date, image digests, Python versions.
3. What was done, item by item, with the commands and trimmed output.
4. Results against this brief's checks, as a table with pass, fail or not run, and the evidence file for each.
5. Choices the brief did not fix, each with the options you saw and why you chose one.
6. Deviations from this brief, each with the reason.
7. Findings that may affect the register or later steps.
8. What the user must do next.
