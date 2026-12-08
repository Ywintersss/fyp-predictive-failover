# Demo console package A2: Load Generator 0.3.0

Brief A2 v1.0 (7 Dec 2026), plan v1.3 Sections 4.1 to 4.3, 7, 13, 14. Branch `demo/a2`, worktree
`../fyp-predictive-failover-a2`, from `main` at `a3f3f1e`. Commits `c9458d5` (demo-a2/1),
`324e9a2` (demo-a2/2), and this report. No push, no merge, no tag. No cluster used.

## 0. Records

| | Start (7 Dec) | End (8 Dec) |
|---|---|---|
| Docker Desktop process | pid 1417 | pid 1010 (WSL restarted 8 Dec 09:45 local; this package ran no docker or kind command between the two checks) |
| `docker info` Name / OS | `docker-desktop \| Docker Desktop` | `docker-desktop \| Docker Desktop` |
| `kind get clusters` | `fyp` | `fyp` |
| kind-fyp server (`~/.kube/config`) | `https://127.0.0.1:37191` | `https://127.0.0.1:37191` |

- `git worktree list` at the start: main `129dbc8`, `-a1` `d423406` [demo/a1], `-c1` `2159396` [demo/c1].
  When the worktree was created, main had moved to `a3f3f1e` (A1's stop report merge; no change to the
  plan, `infra/loadgen`, the loadgen workflow or chart). Plan v1.3 on main.
- `git ls-remote --tags ...wallet-app.git contract-v0.4.0`: `9c2f9a71...` (annotated tag object),
  pointing to `9ab12cbf79a8cbb603b04a6cea38efd610fcb659` (the plan's `9ab12cb`).
- Conflict list sent before any change; the user agreed all nine points (8 Dec) with the rulings
  recorded in Section 3.

## 1. What was built

### 1.1 Contract pin and version (demo-a2/1)

| Place | Before | After | Line moved? |
|---|---|---|---|
| `infra/loadgen/pyproject.toml:32` | `rev = "contract-v0.3.0"` | `contract-v0.4.0` | no |
| `infra/loadgen/pyproject.toml:4` | `version = "0.2.0"` | `0.3.0` | no |
| `infra/loadgen/pyproject.toml:35` (comment on pytest's pin) | contract-v0.3.0 | contract-v0.4.0 (pin unchanged, 9.1.1) | no |
| `infra/loadgen/uv.lock:93`, `:315` (`uv lock`) | `contract-v0.3.0#ddea2526...` | `contract-v0.4.0#9ab12cbf...`; fyp-loadgen 0.3.0 | no |
| `infra/loadgen/loadgen/cli.py:110` (self-check) | `!= "0.3.0"` | `!= "0.4.0"` | no |
| `.github/workflows/loadgen-image.yml:257` | `.wallet_contract == "0.3.0"` | `"0.4.0"` | no |
| `infra/loadgen/tests/test_run_records.py:136` | `"version": "0.3.0"` | `"0.4.0"` | no |

`uv lock` changed only those two packages. `loadgen self-check` on the laptop: `ok true`,
`loadgen 0.3.0`, `wallet_contract 0.4.0`, commit `9ab12cbf...`, revision `contract-v0.4.0`.

### 1.2 mode (demo-a2/1)

- `StartRequest.mode: RunMode = RunMode.EVALUATION` (`server.py`); `RunParams.mode` (`run.py`, last
  field, same default); `Manifest.mode: RunMode = RunMode.EVALUATION` after `scenario` (`records.py`;
  the default reads a 0.2.0 manifest; `schema_version` stays 1); `Controller.status()` sets `mode` to
  the run's mode while active and `None` while idle, so L1 (`response_model=LoadgenStatus`, the
  contract's model) and `/runs/current` both carry it.
- CLI: `loadgen start ... --mode demo|evaluation`, default `evaluation`. The CLI now always sends
  `mode` in the body.
- `/healthz` returns `{"status": "ok", "version": "<fyp-loadgen package metadata>"}`; `0.3.0` for this
  build (ruling 6).

Before/after for an evaluation run with no `--mode` (same script against main's 0.2.0 venv and this
branch's venv, test stub, volatile values replaced by `<v>`): the only differences are the new fields.

```
   "healthz": {
-    "status": "ok"
+    "status": "ok",
+    "version": "0.3.0"
   },
   "l1_idle":    { ... "checked_at": "<v>"  +  "mode": null }
   "l1_running": { ... "checked_at": "<v>"  +  "mode": "evaluation" }
   "runs_current_running": { ... "checked_at": "<v>",  + "mode": "evaluation",  "started": ... }
   "l1_after":   { ... "checked_at": "<v>"  +  "mode": null }
   "manifest": { ... "scenario": "steady",  + "mode": "evaluation",  "fault_class": null, ... }
```

The start status (201), every other L1, `/runs/current` and manifest field, and the field order
outside the insertions are unchanged.

### 1.3 Live feed (demo-a2/1)

- `loadgen/live.py`, `LiveState`: `s0` (schedule_start_mono_ns), `buckets: dict[int, list[int]]`
  (second -> [transfers ok, transfers failed, reads ok, reads failed]) and
  `recent: deque(maxlen=20)` of `(op, outcome, sent_mono_ns, done_mono_ns)`.
- A `Run` gets a `LiveState` only when `mode` is demo (`Run.live`, else `None`). `execute()` sets
  `live.s0 = schedule_start` before the first slot fires. In `_record`, after the cumulative count:
  `if self.live is not None: self.live.record(...)`, which is one bucket increment (a dict `get`, a
  new 4-list on the first request of a second) and one deque append. An evaluation run's request
  path gains only the `is not None` test.
- Bucket key: `(done_mono_ns - s0) // 1_000_000_000` in integer ns (ruling 1). "ok" is outcome
  `ack`, "failed" is any other outcome, `CancelledAtRunEnd` included.
- `GET /api/loadgen/live?after_s=<int>` (`server.py`), no `local_only`. 404 with
  `make_error(ErrorCode.DEMO_NOT_RUNNING, "no demo run is active")` (`JSONResponse`, body
  `model_dump(mode="json")`) unless the active run has a `LiveState`. Otherwise `LiveFeed`:
  - `seconds`: every closed second `0 .. current-1` (current = `(now_mono - s0) // 1e9`) with
    `t_s > after_s`, oldest first. A closed second in which nothing finished is returned with zeros
    (see Section 3, item 6). `after_s` omitted: from second 0. The open second is never returned.
  - `samples`: the deque, newest first; `t_s = (done_mono_ns - s0) / 1e9`;
    `latency_ms = (done - sent) / 1e6`, null when `sent_mono_ns` is null (ruling 5).
  - `totals`: sums over every closed second (independent of `after_s`), `t_s` the latest closed
    second; `-1` with zero counts until the first second closes (ruling 7).
- Event loop: there is one asyncio loop (uvicorn, `workers=1`, no uvloop). `record()` and `feed()`
  are plain synchronous functions with no `await`, so the route reads the buckets and the deque while
  no request callback can run; no lock exists and the request loop never waits on one (Volume 2,
  item 79). The feed's cost is one pass over the closed seconds (one per second of the run) plus 20
  samples, once a second from the Control API; the hot path is the increment and the append.
- No Ingress rule added; `infra/charts/loadgen/` untouched.

### 1.4 summary (demo-a2/2)

`loadgen summary --run <run_id> --from <iso> --promotion <iso|none>` reads
`$LOADGEN_RUNS_DIR/<run_id>/manifest.json` and `acks.jsonl` (default `/runs`) and prints one JSON
object (one line) on stdout. Exit 0; exit 2 with `summary: <reason>` on stderr for a run ID that does
not match `^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$`, a time without a zone, or a missing file. Copied in
`loadgen/summary.py` (no import of infra/analysis or infra/scripts; ruling 3):

| Output | Rule | Copied from |
|---|---|---|
| t_s of a record | `(mono_ns - clocks.schedule_start_mono_ns) / 1e9` | `infra/analysis/fyp_analysis/load.py:160-163`; `infra/scripts/lib/fault_timing.py:74-77` |
| `--from`, `--promotion` on t_s | "near": median of `sent_at - sent_mono_ns` over rows sent within 1 s of the stamp (wall), widened to 5 s if fewer than 10 rows; "anchor" (`clocks.start.wall_ns - mono_ns`) when no row qualifies or the stamp is outside the first and last send | `infra/scripts/lib/issue_time.py:81-115` (`Placer`, `locate`), `:75-78` (`ns_of`), `:49` (`MIN_ROWS`); ISO parse `fyp_analysis/load.py:182-190` |
| `failed_transfers` | transfers with outcome not ack and error_code not `CancelledAtRunEnd`, on the t_s of done (scheduled if done is missing), counted when `from_t <= t <= from_t + 83.041` | `fyp_analysis/outcome.py:70-86` (`failed_transfers`), `:133` and `:155` (`decide`'s window), `:47` (`WINDOW_S`), `:50` (`CANCELLED`) |
| `first_failed_at` | in sent order `(sent_mono_ns, seq)`, the first transfer with a sent_mono_ns, sent at or after `from_t`, outcome not ack; its `done_at` | `fyp_analysis/metrics.py:59-69` (`first_failed_transfer`); the same record as `fault_timing.py:122-123` with `freeze_before := its sent t_s` (`metrics.py:72-80`) |
| `first_ack_after_promotion_at` | in sent order, the first transfer ack sent strictly after the promotion's t_s; its `done_at` | `fault_timing.py:89,96-99` (`selected`), with `freeze_confirmed_t_s := promotion_t_s` (`metrics.py:76-80`, `_wrapped_issue`) |
| `mttr_estimate_s` | end's done t_s minus start's done t_s (monotonic); null if either is null | `fault_timing.py:125` |
| `placement`, `placement_gap_ms` | `"anchor"` if either stamp fell back to the start anchor (gap then null); else `"near"` and the larger-magnitude of the stamps' `(anchor t - near t)` in ms | ruling 3 |

Output keys, in order: `run_id`, `from` (echoed as given), `window_s` (83.041), `failed_transfers`,
`first_failed_at`, `first_ack_after_promotion_at`, `mttr_estimate_s`, `placement`,
`placement_gap_ms`. Times are each record's own `done_at` (the pod's wall clock at that moment, UTC,
microseconds, `Z`).

## 2. Tests

### 2.1 Counts (pytest in `infra/loadgen`, `uv run --frozen pytest -q`)

| Suite | Before (main a3f3f1e) | After |
|---|---|---|
| `tests/test_client.py` | 19 | 19 |
| `tests/test_run_records.py` | 12 | 12 (one changed, below) |
| `tests/test_schedule_workload.py` | 6 | 6 |
| `tests/test_mode_live.py` (new) | - | 13 |
| `tests/test_summary.py` (new) | - | 10 (2 skip without FYP_EVIDENCE) |
| Total | 37 passed | 58 passed, 2 skipped; with `FYP_EVIDENCE` set: 60 passed |

Changed existing test: `test_l1_answers_any_client_with_the_four_contract_fields` is now
`..._with_the_contract_fields`: L1 has five fields on contract 0.4.0, `mode` null while idle and
`"evaluation"` for a run started without mode.

The commit demo-a2/1 tree was tested on its own (extracted with `git archive`, its own `loadgen`
imported): 50 passed.

### 2.2 What the new tests cover

- L1: mode evaluation, mode demo, idle null (before and after the runs); `/runs/current` carries it;
  the manifest records it; a 0.2.0-shaped `StartRequest` without mode is evaluation and starts an
  evaluation run; a 0.2.0 manifest without mode reads as evaluation; `loadgen start` sends `mode`
  (default evaluation, `--mode demo`); `/healthz` version.
- Live route: 404 with the envelope (exact keys, `DEMO_NOT_RUNNING`, retryable false) when idle,
  during an evaluation run (with and without after_s) and after a demo run ends; a demo run (50/s,
  stub) served to a non-local client (`10.244.0.9`): whole closed seconds from 0, totals equal to the
  sum of the seconds and `t_s` the last one, 20 samples newest first with latencies, `after_s=0`
  returns seconds 1.. only, the feed validates as `LiveFeed`.
- LiveState unit: buckets per op and outcome, a closed second with nothing finished is zeros, the open
  second is never returned and appears once it closes, `after_s` (0, 1, 2, negative), totals
  independent of after_s, samples newest first and latency null without a send, deque of 20,
  `totals.t_s == -1` before the first second closes and before `s0` is set.
- Run routes still refuse a non-local client (403 for `/runs/current`, `POST /runs` with mode demo,
  stop) while L1 (200) and the live route (404, answered) do not; the existing
  `test_run_routes_answer_only_localhost` is unchanged and passes.
- summary (synthetic 40 s run, 10 transfers/s, transfers sent in [10, 18) fail after 1 s, promotion
  at 17.5): gap then acks (80 failed, first failed done 11.0, first ack after the promotion done 18.02,
  MTTR 7.02); window edges inclusive and on done time; first failure by sent time; no failure;
  `--promotion none`; a +25 s wall-clock step placed near (gap 25000 ms) with unchanged figures; a
  stamp outside the sends placed by the anchor (gap null); a run-end cancellation (Section 3, item 3);
  bad run ID, naive time, missing run; the CLI prints one JSON line.

### 2.3 Parity on recorded runs (read-only, laptop, library call)

`FYP_EVIDENCE=/home/shawn/projects/fyp-predictive-failover/docs/evidence uv run --frozen pytest -q tests/test_summary.py -k parity`:
2 passed. `--from` is `analysis.json` `injection.wall_ns` as an ISO time (microseconds); `--promotion`
is the `patroni/history.json` row whose placed t_s equals `outcome.promotion_t_s` (exactly one row
within 1e-6 s on each run).

| Run | failed_transfers (analysis) | mttr_estimate_s (analysis) | placement, gap |
|---|---|---|---|
| `r-20261201T153113Z-038d` | 781 (781) | 19.276938258 (19.276938258) | near, -0.001 ms |
| `r-20261203T032753Z-a87c` | 124 (124) | 3.084783232999996 (3.084783232999996) | near, -0.001 ms |

`first_failed_at` and `first_ack_after_promotion_at` are the `done_at` of the records
`analysis.json` names as `metrics.mttr_start` and `metrics.end` (checked by request_id). Without
`FYP_EVIDENCE`: 2 skipped. Nothing was written into `docs/evidence/`.

### 2.4 ruff

`infra/loadgen` has no ruff configuration or pin. With ruff 0.17.6 (the analysis package's pin,
`uvx ruff@0.17.6`):
- `ruff check .` (defaults): 5 findings before, the same 5 after, all in files this package did not
  change (`report.py:119` RUF007, `settings.py:26` RUF100, `tests/stub.py:34` PYI034,
  `tests/test_client.py:81` SIM117, `tests/test_schedule_workload.py:27` PIE808). New code: clean.
- `ruff format --check --line-length 120` (the length the existing code follows): 6 files flagged
  before and the same 6 after (`report.py`, `run.py:206`, `tests/stub.py`, `tests/test_client.py`,
  `tests/test_run_records.py`, `tests/test_schedule_workload.py`; all at lines this package did not
  write). The four new files are formatted at 120. Pre-existing findings left alone (not in scope).

## 3. Deviations and rulings

1. `acks.jsonl` has no `t_s` field; t_s is derived from `schedule_start_mono_ns` (ruling 1).
2. The window count is copied from `outcome.py` and MTTR's end from `fault_timing.py`, not only
   `metrics.py` (ruling 2).
3. Live feed and summary differ on purpose (ruling 2): the live feed counts every non-ack as failed,
   `CancelledAtRunEnd` included, by done second; summary's `failed_transfers` leaves
   `CancelledAtRunEnd` out (outcome.py). Also copied as the analysis has it:
   `first_failed_transfer` does not leave `CancelledAtRunEnd` out, so in a run with no other failed
   transfer after `--from`, a run-end cancellation becomes `first_failed_at` and `mttr_estimate_s`
   can be negative (end before start). Tested (`test_a_run_end_cancellation_is_a_first_failure_but_not_counted`).
4. `first_ack_after_promotion_at` is reported whenever `--promotion` is given, even with no failed
   transfer; `mttr_estimate_s` is then null (as `metrics.py:131-132` gives no MTTR).
5. `mttr_estimate_s` is the difference of the two done times on the monotonic clock (as the analysis),
   not of the two printed ISO times; they agree to the microsecond rounding of `done_at`.
6. `seconds` includes closed seconds in which nothing finished, as zeros, so the chart has no holes.
7. `/healthz` gains `version` (ruling 6). A non-integer `after_s` gets FastAPI's default 422 body,
   not the contract envelope (the contract documents only the 404).
8. The parity test skips when `FYP_EVIDENCE` is unset, as the brief says; C1's tests default to
   `docs/evidence` and skip when the run is absent (`infra/analysis/tests/runs.py:11`).
9. Image pins: `infra/charts/loadgen/values-*.yaml` left at 0.2.0 (`loadgen:0.2.0-78bfa5a`,
   `sha256:3f0bf206...`). The 0.3.0 image is built by CI after the merge; the digest is pinned in the
   follow-up.

## 4. Facts for the next package

### 4.1 CLI (A4)

```
kubectl exec -n experiment loadgen-0 -- loadgen start --seconds <N> --rate 50 --seed <S> --scenario steady --mode demo
kubectl exec -n experiment loadgen-0 -- loadgen stop
kubectl exec -n experiment loadgen-0 -- loadgen summary --run <run_id> --from <injection ISO> --promotion <promotion ISO|none>
```

- `start` prints the run ID (`r-...`, unchanged format) and exits 0; 1 on refusal. Without `--mode`
  the run is evaluation, as in 0.2.0. `loadgen status` now includes `"mode"`.
- `summary` prints one line, for example (038d, parity run):
  `{"run_id": "r-20261201T153113Z-038d", "from": "2026-12-01T15:33:24.270277Z", "window_s": 83.041, "failed_transfers": 781, "first_failed_at": "2026-12-01T15:34:12.953921Z", "first_ack_after_promotion_at": "2026-12-01T15:34:32.230859Z", "mttr_estimate_s": 19.276938258, "placement": "near", "placement_gap_ms": -0.001}`
- `--from` and `--promotion` accept ISO 8601 with `Z` or an offset, at most microseconds (more digits
  are refused by Python's parser). The promotion should be the Patroni history row's `Timestamp` (as
  the analysis uses) or the same instant from `/cluster`.
- `summary` reads the whole `acks.jsonl` in the pod (15,000 rows for a 300 s run at 50/s; 0.13 to 0.14 s
  and 50 MB peak on the laptop for a87c, three runs of the CLI) and needs `manifest.json` beside it. After `loadgen stop` the rows reach the
  file within the writer's 1 s interval plus the drain (up to `4 * 10 + 5` s for open requests).
  Running it before the run has ended counts only what is on disk.
- See Section 3, item 3, for a negative `mttr_estimate_s`.

### 4.2 Live route (A5)

- URL in the cluster: `http://loadgen.experiment.svc.cluster.local:8080/api/loadgen/live`, optional
  `?after_s=<int>`. Not exposed through Traefik. Any client; no key.
- 404 unless a demo run is active (also once the run has ended or while an evaluation run is active):

```json
{"error": {"code": "DEMO_NOT_RUNNING", "message": "no demo run is active", "retryable": false,
           "request_id": "9f2afc68-f0d6-4bed-a56c-6e43f6112530"}}
```

- 200 during a demo run (`?after_s=0`, test stub, samples cut to 2 of 20):

```json
{"run_id": "r-20261208T021151Z-c539", "mode": "demo",
 "seconds": [{"t_s": 1, "transfers_ok": 37, "transfers_failed": 0, "reads_ok": 13, "reads_failed": 0},
             {"t_s": 2, "transfers_ok": 34, "transfers_failed": 0, "reads_ok": 16, "reads_failed": 0}],
 "samples": [{"t_s": 3.173188862, "op": "balance_read", "outcome": "ack", "latency_ms": 12.7067},
             {"t_s": 3.153142223, "op": "balance_read", "outcome": "ack", "latency_ms": 12.52927}],
 "totals": {"t_s": 2, "transfers_ok": 109, "transfers_failed": 0, "reads_ok": 41, "reads_failed": 0},
 "checked_at": "2026-12-08T02:11:55.213940Z"}
```

- Poll pattern: keep the largest `t_s` seen and pass it as `after_s`; each second is final once
  returned. `totals` always covers the whole run. A sample's `t_s` can be in the open second.
- L1 during a demo run: `{"state": "running", "run_id": "...", "ends_at": "...", "checked_at": "...", "mode": "demo"}`.

### 4.3 How t_s maps to wall time

- t_s (live feed and summary alike) is seconds since `manifest.clocks.schedule_start_mono_ns` on
  loadgen-0's monotonic clock: slot 0's due time, 100 ms after the manifest's start reading
  (`clocks.start`). It is the analysis package's t_s.
- To wall time, near method: `wall_ns = s0 + t_s * 1e9 + off`, where `off` is the median of
  `sent_at - sent_mono_ns` over records sent within 1 s of that moment (5 s if fewer than 10). By the
  start anchor: `off = clocks.start.wall_ns - clocks.start.mono_ns`. On a run whose wall clock did not
  step the two agree: on 038d and a87c (EKS) the anchor minus near gap was -0.001 ms at the injection
  and the promotion. On kind under WSL a TimeSync step makes them differ by the step (+25 s seen);
  near follows the step, the anchor does not.
- Expected error of summary's placement against the analysis: none from the method (the same
  algorithm, checked: t_s equal within 1e-6 s on both runs); the ISO input's microsecond truncation
  (under 1 us). The near offset itself is a median of the pod's own `sent_at - sent_mono_ns` readings,
  whose spread within 1 s is the pod clock's resolution plus scheduling jitter (sub-ms); it does not
  correct the offset between the cluster clock that produced the stamp (node or Patroni container)
  and loadgen-0's wall clock, which the analysis does not correct either.
- A Control API that wants a live sample's wall time can use the start anchor from L1 data only
  approximately; the exact `off` needs the records (or summary's placement fields).

### 4.4 Version

- `/healthz`: `{"status": "ok", "version": "0.3.0"}` (from package metadata). L1 carries no version
  (the contract's model). `loadgen self-check`: `"loadgen": "0.3.0"`, `"wallet_contract": "0.4.0"`.
  The manifest: `provenance.loadgen_version` `0.3.0`. Image tag after CI: `0.3.0-<sha7>`.

## 5. Requests to other packages

- A4: none required. `demo-run.sh` should pass `--mode demo` to `loadgen start`, and decide how to
  show a negative or null `mttr_estimate_s` (Section 3, items 3 and 4).
- A5: none required. A 404 `DEMO_NOT_RUNNING` from the live route means no demo run is active
  (not started, an evaluation run, or ended). From the moment `loadgen start` returns, the route
  answers 200; until load start it has empty `seconds` and `samples` and `totals.t_s` -1.
- User (follow-up after the CI build): pin the 0.3.0 digest in `infra/charts/loadgen/values-local.yaml`
  and `values-eks.yaml` with `infra/scripts/pin-image.sh` (its table has `fyp/loadgen`, line 29), run `check-eks-values.sh`; the CI self-check step now
  expects `wallet_contract == "0.4.0"`.

## Addendum, 8 Dec 2026: image pin (follow-up)

Work in `../fyp-predictive-failover-a2` on `demo/a2`. No cluster use.

### A.1 Records

- `git worktree list`: main `5b820a3`, `-a1` `c6357d6` [demo/a1], `-a2` `aa4ecc4` [demo/a2],
  `-a4` `5b820a3` [demo/a4], `-a5` `f441cba` [demo/a5], `-c1` `2159396` [demo/c1].
- `git merge-base --is-ancestor demo/a2 main`: true (merged as `31157bb`; main and origin/main at
  `5b820a3`).
- Docker rule before `pin-image.sh` (which runs `docker buildx imagetools inspect`): Docker Desktop
  process pid 1010; `docker-desktop | Docker Desktop`; `kind get clusters` `fyp`; kind-fyp server
  `https://127.0.0.1:37191`. The same at the end.

### A.2 Tag and digest

- CI build summary: commit `5b820a3a392c0fbb69cb3b6743965905dae9ccc4`, tag `0.3.0-5b820a3`
  (`0.3.0-<sha7>` of the commit CI built: yes), `project.version` 0.3.0.
- Index digest: `sha256:86dd4f3498f990044948b6c977484a3c796dfef25da6654a7535e653e6845ac1`.
  `pin-image.sh fyp/loadgen 0.3.0-5b820a3` resolved the same digest from the registry and found
  linux/amd64 and linux/arm64 in the index. CI's per-platform self-checks: `ok true`, loadgen 0.3.0,
  wallet_contract 0.4.0 (`9ab12cbf...`), python 3.13.18, on x86_64 and aarch64.
- `git diff aa4ecc4 5b820a3 -- infra/loadgen .github/workflows/loadgen-image.yml infra/charts/loadgen`:
  empty, so the image holds this package's code unchanged.

### A.3 Before and after

`pin-image.sh` writes only `values-local.yaml` (D131); `values-eks.yaml` copies its digest by hand,
as that file's header says, and `check-eks-values.sh` compares the two renders.

```
values-local.yaml:8-10
-    # public.ecr.aws/i6w7o2q3/fyp/loadgen:0.2.0-78bfa5a, index lists linux/amd64 + linux/arm64.
-    # Checked with `docker buildx imagetools inspect` on 14 Nov 2026.
-    digest: sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce
+    # public.ecr.aws/i6w7o2q3/fyp/loadgen:0.3.0-5b820a3, index lists linux/amd64 + linux/arm64.
+    # Checked with `docker buildx imagetools inspect` on 8 Dec 2026.
+    digest: sha256:86dd4f3498f990044948b6c977484a3c796dfef25da6654a7535e653e6845ac1

values-eks.yaml:14-15
-    # Same as values-local.yaml loadgen.image.digest (loadgen:0.2.0-78bfa5a index).
-    digest: sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce
+    # Same as values-local.yaml loadgen.image.digest (loadgen:0.3.0-5b820a3 index).
+    digest: sha256:86dd4f3498f990044948b6c977484a3c796dfef25da6654a7535e653e6845ac1
```

Commit `e7ed355` (demo-a2/4), the two value files only.

### A.4 check-eks-values.sh (offline), exit 0

```
== loadgen (release loadgen, namespace experiment, role instruments)
IMAGES: SAME (1 containers)
  StatefulSet/loadgen loadgen public.ecr.aws/i6w7o2q3/fyp/loadgen@sha256:86dd4f3498f990044948b6c977484a3c796dfef25da6654a7535e653e6845ac1
PLACEMENT: PASS  StatefulSet/loadgen: nodeSelector {'fyp.io/role': 'instruments'}, tolerations [... instruments NoSchedule] (want the same)
CONTROL-PLANE: PASS  node-role.kubernetes.io/control-plane appears 0 times
STORAGE-CLASS: PASS  storageClassName set 0 times
CHART: PASS
...
CHECK-EKS-VALUES: PASS
```

Every other section (data-layer, db-routing, observability, wallet, control-plane, tunnel, traefik)
reports `IMAGES: SAME` (traefik: `IMAGE: PASS`) and `CHART: PASS`, with images unchanged. The check
ran on `demo/a2`, whose `check-eks-values.sh` is the same as main's (`git diff aa4ecc4 5b820a3`
of that file: empty).

### A.5 Note

`demo/a2` (now `e7ed355` and this addendum) is behind main by the A4 and A5 merges; the pin reaches
main when the user merges `demo/a2` again. Neither cluster runs 0.3.0 until the loadgen release is
upgraded (I1 on kind, E1 on EKS).
