# FYP Part 2 demo console phase plan

Version 1.4, 8 December 2026. Version 1.4 takes in the stop reports of A2, A4 (with its follow-up) and A5 Part 1, A2's pin follow-up, A5's Part 2 conflict list, and the rulings D376 to D392. In short:

- The API's startup check never makes a request wait, and a recovery check follows any exit other than 0 or 2 (D387).
- The run ID comes from `loadgen start`, and the run folder is the API's `<UTC stamp>-<4 hex>` (D384).
- The freeze watcher starts in `observing`, just before the apply (D385).
- `FYP_CLUSTER` is required in a pod (D383).
- The act milestone is read by wall clock (D386).
- `fault_armed` starts together with `fault_ready` (D390).
- The recovery-clock milestones appear only when a run has an MTTR of 0 or more, and the live chart stops at `window_closed` (D389).
- The API waits for the abort trap when it shuts down (D391).
- A4 merges before A5, and A5 Part 2 adds a seam test (D392).
- demo-control's kind placement, and three spots in A1's files move to A5 (D388).
- Facts from A1, A2, A4 and A5 are recorded in Sections 5 to 10, and every package's status is updated.

Earlier versions:

- 1.3, 7 Dec: B0, A3 and C1 reports, and A1's conflict list.
- 1.2: A3's conflict list.
- 1.1: B0's conflict list.
- 1.0, 7 Dec: the build-planning chat.

This plan covers the live demo console: a page in the wallet where the user and both supervisors start a demo run, pick the reactive or proactive arm, inject the fault, and watch failures, the failover and a short report, with the other arm's recorded evaluation run shown alongside. It is for the viva (January 2027) and the video (by 15 Dec 2026), and it goes into the submission (16 Dec 2026).

The decision register wins wherever this plan and the register differ. This work's entries are D360 to D392 in Volume 5 (`claude/FYP_Part2_Decision_Register_Vol5_v1.2.md` holds D360 to D388; D389 to D392 go into v1.3).

The work is done when:

1. A demo run of both scenarios on both arms has run end to end on EKS, started from the console through the public hostname, with a report shown beside the results-pack figure.
2. The same run works on kind as the fallback, through the same hostname.
3. Evaluation runs would still freeze the wallet: the freeze tests pass, and a missing `mode` freezes.
4. Every work package in Section 13 has its stop report accepted.

Out of scope: report prose (the Chapter 4 chat has its own handoff); any change to the evaluation results, the frozen parameter set `eks-cal-1` or the control plane image under tag `p7-score-freeze`; a load balancer; a new evaluation run of any kind.

---

## 1. How to use this file

1. Every chat and Claude Code session on this work reads this plan first. Claude Code reads its own brief second.
2. A copy lives in each repository at `docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md`, committed on its own (`docs: demo console phase plan v<version>`). The Claude.ai project copy is the one chats edit. If two copies differ, the higher version wins.
3. Each work package has its own brief, `claude/CC_Brief_Demo_<package>.md`, with a repository copy in `docs/briefs/`. Section 14 lists the common rules every brief carries.
4. Work packages run in parallel, each in its own git worktree and branch (Section 13.3). Only the package that holds the kind lock may touch the kind cluster (Section 13.4).
5. Claude Code never runs `terraform`, `eks-up.sh` or `eks-down.sh`, never changes AWS or Cloudflare, never pushes, never merges, and never writes report prose.
6. The chat that closes a package updates its status in Section 13.2.

---

## 2. Decisions this plan rests on

### 2.1 Earlier decisions

| Group | Decisions |
|---|---|
| Wallet freeze | D32 (read freeze while L1 reports running), D46, D198 (meeting 2 kept the freeze, rejected a demo switch), D201 (Load Generator serves L1 through an `Exact` Ingress rule) |
| Load Generator | D180 (StatefulSet, run routes answer only 127.0.0.1, started by `kubectl exec loadgen-0 -- loadgen start`), D182 (HTTP client), D111 and D149 (run ID format, enforced by the event envelope) |
| Contract | D112 (pinned Git dependency by tag `contract-vX.Y.Z`), D158 (CI guard on `contract/`) |
| Ingress | D199, D200 (Traefik on kind), P4 of the phase 5 stack brief (no Traefik on EKS until now) |
| Fault and issuer | D232, D233 (freeze-then-kill issued inside `chaos-daemon`), D280 (`netchaos.sh`), D308 (`slow-then-crash`), D313 (injection is the netem-seen stamp) |
| Harness | D300 (outcome), D309, D312, D316, D318, D330 (reset gate, quiet window, designated leader in us-east-1b) |
| Results | D329 (`eks-cal-1` frozen), the results pack `docs/writeup/results-pack.md` (Sections 2, 3 and 7) |
| IO block | Phase 7 brief correction 49 (7 Dec): the IO latency block is closed; no IO session runs |

### 2.2 Decided for this work (Volume 5)

| ID | Decision | Notes |
|---|---|---|
| D360 | The wallet gets a live demo console. The user and both supervisors use it at once; anyone can watch and send their own transfers | Two feeds: the Load Generator's traffic, and each person's own transfers in a separate lane. Part of the submission and the video. Chapter 4 is extended; Chapter 5 is untouched |
| D361 | One live arm runs; the other arm's recorded evaluation run is replayed beside it, aligned at injection | One cluster cannot host both arms |
| D362 | Demo scenarios: `slow-then-crash` and `slow-recovers` at threshold 0.25, presented as the trade-off | The fault button launches the whole scenario, freeze watcher included |
| D363 | A guided sequence: arm fixed at Start; Inject fault once, after warm-up; Abort until the reset starts; a visible reset phase | |
| D364 | Controls need a demo key. One run at a time (409 when busy) | Watching and own transfers need no key |
| D365 | The Experiment Control API runs in the cluster (namespace `experiment`); the same code runs on the laptop in WSL | Laptop mode is the fallback |
| D366 | Cloudflare named tunnel on `shawncloud.dev`, `cloudflared` in the cluster; Traefik on EKS as `ClusterIP`; no load balancer | Same hostnames on kind and EKS |
| D367 | The wallet is hosted on Vercel with fixed rewrites | |
| D368 | L1 gains `mode`; the wallet freezes while L1 is unknown, or while `state` is `running` and `mode` is not exactly `"demo"` | Amends D32 and D198 |
| D369 | Demo runs keep `r-` run IDs and never enter `docs/evidence/matrix/` or `runs/` | Folder name amended by D384 |
| D370 | Contract v0.4.0 holds every new model | Done (B0) |
| D371 | A demo run equals the evaluation scenario from injection to injection + 83.041 s; the warm-up is shorter | |
| D372 | The Load Generator's live feed, relayed by the Control API | Done (A2) |
| D373 | The recorded runs are the medians; every figure names its statistic | |
| D374 | Supervisors use seed accounts 998, 999 and 1000 | |
| D375 | Parallel work packages | |
| D376 | The spec change's eight choices (failed L1 counts as idle; routes X1 to X7; demo-run banner on every page but `/demo`; lane sends without review, one at a time; lane attempts stay out of `/activity`; chart compares with the other arm by default; before injection 0 means now; only Abort confirms) | Applied on `demo/spec` |
| D377 | Start, fault and abort all answer 202 with `DemoStatus` | |
| D378 | Missing key 422 (not counted); wrong key 401 (counted); the lockout blocks a correct key too; key file `/var/run/demo-key/key`, whitespace stripped | |
| D379 | Every remaining package uses its own worktree | |
| D380 | Recorded-run figures only as the results pack states them | |
| D381 | Milestone and report timing follows the analysis | Presentation rule D389 |
| D382 | No script reads a terminal; the user runs `tunnel-up.sh` and `demo-key.sh` | |
| D383 | `demo-run.sh` sources `lib/target.sh` itself; `FYP_CLUSTER=kind\|eks` required in a pod | |
| D384 | Run ID from `loadgen start`, sent in `warming_up`; run folder `docs/evidence/demo/<UTC stamp>-<4 hex>/`, made by the API | Amends D369 |
| D385 | Freeze watcher starts in `observing`, just before `netchaos.sh apply`, `--timeout 60`, both scenarios | |
| D386 | Live act = first `decision == act` line by `wall_ns` between load start and stop | Measured +0.000 ms against the near placement on `a87c` and `90b8` |
| D387 | No request waits on the API's startup check; recovery check after any exit other than 0 or 2 | |
| D388 | demo-control on `fyp-control-plane` on kind, instruments node on EKS; A5 takes over three spots in A1's files | |
| D389 | The two recovery-clock milestones (`first_failed_write`, `first_ack_after_promotion`) and the report's MTTR appear only when `summary`'s MTTR is a number of 0 or more; otherwise MTTR is null and `first_failed_at` is kept only when transfers failed in the window. The live chart is drawn only up to `window_closed` | The demo stops the load at injection + 83.041 s, so a run-end cancellation could otherwise pose as a failure. Matches C1's recorded runs (`ee8a` has neither milestone) |
| D390 | `fault_armed` starts together with `fault_ready`, once the warm-up has 6 non-stale evaluations | The Inject button can never be enabled early |
| D391 | On shutdown the API sends SIGTERM to a running group and waits up to 210 s; pod `terminationGracePeriodSeconds` 280 | The abort trap can take about 3 min; cutting it can leave the control plane armed |
| D392 | Merge order: A2, A4, then A5 last, after a seam test of A5's parser against A4's golden output. A5 Part 1 was merged early, which is harmless; Part 2 merges after the seam test | Replaces the v1.3 order (A5 before A4) |

---

## 3. What lives where

```
browser
  -> wallet on Vercel (static build of frontend/)
       /api/demo/*  -> https://fyp-control.shawncloud.dev -> Cloudflare -> tunnel
       /api/*       -> https://fyp-api.shawncloud.dev     -> Cloudflare -> tunnel
  -> cloudflared (Deployment `tunnel`, namespace `ingress`, dials out)
       fyp-api.shawncloud.dev     -> http://traefik.ingress.svc.cluster.local:80 -> wallet services, L1
       fyp-control.shawncloud.dev -> http://demo-control.experiment.svc.cluster.local:8080
  -> demo-control (Deployment, namespace `experiment`, 1 replica)
       runs demo-run.sh -> kubectl -> Patroni, Load Generator, control plane, Chaos Mesh
       reads http://loadgen.experiment.svc.cluster.local:8080/api/loadgen/live once a second
```

| Component | Repository and path | Built into | Runs in | Package |
|---|---|---|---|---|
| Contract v0.4.0 | Application, `contract/` | tag `contract-v0.4.0` | Both repositories, as a library | B0 |
| Freeze change, demo-run banner, Vercel config | Application, `frontend/` | Vercel build | Vercel | B1 |
| Console page | Application, `frontend/src/pages/DemoPage.tsx`, `frontend/src/demo/` | Vercel build | Vercel | B2 |
| Live chart, ghost overlay, markers, recent table, chips | Application, `frontend/src/components/demo/` | Vercel build | Vercel | B3 |
| Traefik on EKS, tunnel chart and scripts | Infrastructure, `infra/ingress/`, `infra/charts/tunnel/`, `infra/scripts/tunnel-*.sh`, bootstrap scripts | Upstream images pinned by digest | `ingress` | A1 |
| Load Generator 0.3.0 | Infrastructure, `infra/loadgen/` | `fyp/loadgen:0.3.0-5b820a3` | `experiment` | A2 |
| In-cluster mode for the shared scripts | Infrastructure, `infra/scripts/` | Baked into `fyp/demo-control` | Laptop or pod | A3 |
| `demo-run.sh` | Infrastructure, `infra/scripts/experiment/demo-run.sh` | Baked into `fyp/demo-control` | Laptop or pod | A4 |
| Experiment Control API, image, chart, RBAC, launcher | Infrastructure, `infra/demo/`, `infra/charts/demo-control/`, `.github/workflows/demo-control-image.yml` | `fyp/demo-control` | `experiment`, or WSL | A5 |
| Ghost export | Infrastructure, `infra/analysis/` | Four JSON files copied to `frontend/public/ghosts/` | Laptop | C1 |

Unchanged: the control plane image and chart, the wallet services image (`0.2.0-256e24e` stays deployed), the data layer, Chaos Mesh, Prometheus and Grafana.

---

## 4. Contract v0.4.0 (package B0, done)

Additive only. `events.py` and the run ID pattern do not change. Tagged `contract-v0.4.0` on `9ab12cb` in the application repository (`docs/checkpoints/demo-b0.md`).

### 4.1 Changed: L1

`contract/wallet_contract/models/loadgen.py`:

```python
class RunMode(StrEnum):
    EVALUATION = "evaluation"
    DEMO = "demo"

class LoadgenStatus(BaseModel):
    state: RunState
    run_id: str | None
    ends_at: AwareDatetime | None
    checked_at: AwareDatetime
    mode: RunMode | None = None   # null while idle; missing or null while running means evaluation
```

No `model_config` change (`extra` stays `ignore`). In the generated frontend types: `mode?: RunMode | null`.

### 4.2 New: live feed (`models/live.py`)

```python
class LiveSecond(BaseModel):
    t_s: int                      # whole second since load start; closed seconds only
    transfers_ok: int
    transfers_failed: int         # any transfer outcome other than ack
    reads_ok: int
    reads_failed: int

class LiveSample(BaseModel):
    t_s: float
    op: Literal["transfer", "balance_read"]
    outcome: Literal["ack", "rejected", "server_error", "timeout", "conn_error"]
    latency_ms: float | None

class LiveFeed(BaseModel):
    run_id: str
    mode: Literal["demo"]
    seconds: list[LiveSecond]     # buckets with t_s > the request's after_s, oldest first
    samples: list[LiveSample]     # newest 20 at most, newest first
    totals: LiveSecond            # whole run so far; t_s is the latest closed second (-1 before any)
    checked_at: AwareDatetime
```

### 4.3 New: Experiment Control API (`models/demo.py`)

```python
DemoArm = Literal["reactive", "proactive"]
DemoScenario = Literal["slow-then-crash", "slow-recovers"]
DemoPhase = Literal["idle", "preparing", "warming_up", "fault_armed",
                    "observing", "reporting", "resetting", "blocked"]
MilestoneKind = Literal["load_started", "fault_ready", "fault_pressed",
                        "fault_injected", "act", "primary_frozen", "promotion",
                        "first_failed_write", "first_ack_after_promotion",
                        "window_closed", "load_stopped"]

class DemoStartRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    arm: DemoArm
    scenario: DemoScenario

class Milestone(BaseModel):
    kind: MilestoneKind
    at: AwareDatetime
    t_inj_s: float | None         # seconds from injection; negative before it; null until injection is known

class DemoReport(BaseModel):
    run_id: str
    arm: DemoArm
    scenario: DemoScenario
    theta: float | None           # 0.25 for proactive, null for reactive (log mode at 1.0)
    outcome: Literal["failover", "false_failover", "no_failover"]
    injected_at: AwareDatetime
    window_s: float               # 83.041
    failed_transfers: int         # inside the window
    first_failed_at: AwareDatetime | None
    first_ack_after_promotion_at: AwareDatetime | None
    mttr_estimate_s: float | None
    promoted_member: str | None
    basis: Literal["live_estimate"]

class DemoStatus(BaseModel):
    run_id: str | None
    phase: DemoPhase
    phase_since: AwareDatetime
    arm: DemoArm | None
    scenario: DemoScenario | None
    theta: float | None
    fault_enabled: bool
    fault_deadline: AwareDatetime | None   # auto-abort if Inject fault is not pressed by then
    milestones: list[Milestone]
    end_reason: Literal["completed", "aborted", "gate_failed", "error"] | None
    message: str | None
    report: DemoReport | None     # the last finished run, kept until the next Start
    checked_at: AwareDatetime
```

Demo routes answer errors with the contract's standard envelope (`{"error": {code, message, retryable, request_id}}`). Six error codes are in `contract/wallet_contract/errors.py` and in `ERROR_CODES` in `frontend/src/lib/api.ts`:

| Code | HTTP | `retryable` | When |
|---|---|---|---|
| `DEMO_BUSY` | 409 | true | Start while another run is in progress |
| `DEMO_BAD_KEY` | 401 | false | A wrong `X-Demo-Key`, or no key configured on the server |
| `DEMO_WRONG_PHASE` | 409 | false | Inject fault outside `fault_armed`, pressed twice, or after the deadline |
| `DEMO_NOT_RUNNING` | 404 or 409 | false | Live feed outside a demo run (404); abort when idle, blocked or resetting (409) |
| `DEMO_BLOCKED` | 503 | true | Leftovers found, or the startup check still running; the message names them |
| `DEMO_RATE_LIMITED` | 429 | true | 5 wrong keys in 60 s |

A missing `X-Demo-Key` is a 422 `VALIDATION_ERROR` in the same envelope. It does not count toward the lockout (D378). The three POSTs answer 202 with a `DemoStatus` body (D377).

### 4.4 New: recorded runs (`models/ghost.py`)

```python
class Figure(BaseModel):
    label: str
    value: float
    unit: str
    n: int
    stat: Literal["mean", "median", "single_run", "count", "rate"]
    source: str

class GhostSecond(BaseModel):
    t_inj_s: int                  # -60 to +90
    transfers_ok: int
    transfers_failed: int

class GhostMilestone(BaseModel):
    kind: MilestoneKind
    t_inj_s: float

class GhostRun(BaseModel):
    ghost_id: str
    source_run_id: str
    scenario: DemoScenario
    arm: DemoArm
    theta: float | None
    params_id: Literal["eks-cal-1"]
    aligned_at: Literal["injection"]
    seconds: list[GhostSecond]
    milestones: list[GhostMilestone]
    run_figures: list[Figure]
    pack_figures: list[Figure]
    source_sha256: str
```

### 4.5 Stub routes and release

1. `app.py` has stub routes (501) for the six `/api/demo/*` routes and `GET /ghosts/{ghost_id}.json`. The API's own version is 0.2.0.
2. The models import nothing from `app.py`.
3. `X-Demo-Key` is a required header on the four keyed routes; `after_s` an optional integer on the live route.
4. The number guard allows 10 float fields (Section 4.3 of v1.3, unchanged).
5. The services pin is 0.4.0 and the services version 0.2.1 (built, not deployed).

Imports for the infrastructure packages:

```python
from wallet_contract.models.loadgen import LoadgenStatus, RunMode
from wallet_contract.models.live import LiveFeed, LiveSample, LiveSecond
from wallet_contract.models.demo import (DemoStartRequest, DemoStatus, DemoReport, Milestone,
                                         DemoArm, DemoScenario, DemoPhase, MilestoneKind)
from wallet_contract.models.ghost import GhostRun, GhostSecond, GhostMilestone, Figure
from wallet_contract.errors import ErrorCode, make_error
```

---

## 5. The Experiment Control API (package A5)

Part 1 (the API) is built, accepted and merged (`docs/checkpoints/demo-a5.md`). Part 2 (image, CI, chart, RBAC, scripts) is in progress.

### 5.1 Where it runs

One Python package, `infra/demo/` (`fyp-demo-control` 0.1.0, uv, Python 3.13), entry point `demo-control`. Dependencies: `wallet-contract` at `contract-v0.4.0` (FastAPI 0.141.1 comes with it), `starlette==1.7.0`, `httpx2==2.13.1`, `uvicorn==0.54.0` (no uvloop), as the Load Generator; dev `pytest 9.1.1`, `ruff 0.17.6`. The reasons are comments in `pyproject.toml` (this repository keeps no dependency log). One setting, `DEMO_TARGET`:

| `DEMO_TARGET` | Where | Cluster access | Load Generator feed | Demo key file | Evidence folder | Bind |
|---|---|---|---|---|---|---|
| `incluster` (default) | Pod `demo-control` in `experiment` | Its ServiceAccount (Section 9) | `http://loadgen.experiment.svc.cluster.local:8080` | `/var/run/demo-key/key` (Secret `demo-key`, data key `key`) | `emptyDir` at `/opt/fyp/docs/evidence/demo`, copied out by `demo-fetch.sh` | 0.0.0.0:8080 |
| `eks` | WSL; `demo-run.sh` through `eks-run.sh` | `EKS_KUBECONFIG` (default `~/.kube/fyp-eks`), which must point at `*.eks.amazonaws.com` | `kubectl port-forward svc/loadgen` on 127.0.0.1:18080, kept alive | `~/.fyp-demo-key` | `docs/evidence/demo/` | 127.0.0.1:8090 |
| `kind` | WSL | `KUBECONFIG`, else `kind get kubeconfig --name fyp` in a private temporary file; an EKS server is refused | Same port-forward | Same file | Same folder | 127.0.0.1:8090 |

Other settings: `FYP_REPO_ROOT` (`/opt/fyp` in the pod), `DEMO_EVIDENCE_ROOT`, `DEMO_RUN_SCRIPT`, `DEMO_PF_PORT`, `FYP_CLUSTER` (passed through to `demo-run.sh`). A bad `DEMO_TARGET`, `FYP_CLUSTER` or port exits 2.

In the laptop modes, a second `cloudflared` on the laptop carries `fyp-control.shawncloud.dev` (Section 10.3).

### 5.2 Routes

| Route | Key | Answers |
|---|---|---|
| `GET /api/demo/status` | No | 200 `DemoStatus` |
| `GET /api/demo/live?after_s=<int>` | No | 200 `LiveFeed` from the cache; 404 `DEMO_NOT_RUNNING` unless a run is held, its phase is `warming_up` to `reporting`, and the cache has had one good read; 422 for a non-integer `after_s` |
| `GET /api/demo/auth` | Yes | 204; 401; 429; 422 |
| `POST /api/demo/runs` with `DemoStartRequest` | Yes | 202 `DemoStatus` (phase `preparing`); 409 `DEMO_BUSY`; 503 `DEMO_BLOCKED`; 500 `INTERNAL_ERROR` if the script cannot start; 401, 429, 422 |
| `POST /api/demo/runs/current/fault` | Yes | 202 `DemoStatus`; 409 `DEMO_WRONG_PHASE` outside `fault_armed`, when pressed already, or after `fault_deadline`; 401, 429, 422 |
| `POST /api/demo/runs/current/abort` | Yes | 202 `DemoStatus`; 409 `DEMO_NOT_RUNNING` when no child runs or the phase is idle, blocked or resetting; 401, 429, 422 |
| `GET /healthz` | No | 200, always, also during the startup check; not in `openapi.json` |

Order on a keyed route: header and body validation (422) first, then the lockout (429), then the key (401), then the route. Every error is `make_error(...)` with a fresh `request_id`; a 422 names fields only, never values. An unknown path keeps FastAPI's default 404 or 405 body.

Rules:

1. **The key.** `X-Demo-Key` header, never a URL. Read from its file on every keyed request, stripped, compared with `hmac.compare_digest`. A wrong key is 401 and counts; the fifth wrong key inside 60 s is still a 401, and from then on every keyed route answers 429 for 60 s, a correct key included; then the count restarts. A missing header is 422 and does not count, also during a lockout. No key file, or an empty one: every keyed route 401 "No demo key is configured on the server." (not counted), and the status message says the controls are refused. Nothing logs a key.
2. **The arm decides the threshold**: proactive `act` 0.25, reactive `log` 1.0. Only `arm` and `scenario`, each checked against its fixed list, reach the runner.
3. **One run at a time**, by an in-process lock; 1 replica, `strategy: Recreate`. The laptop launcher refuses while the in-cluster API has replicas.
4. **The live cache.** A reader per run, every 1 s while the phase is `warming_up` to `reporting`: `GET <loadgen>/api/loadgen/live` with `after_s` = the highest second held (none before the first good read), timeout 2 s. Seconds merged by `t_s`; samples and totals replaced. A failed read keeps the cache. A feed for another run ID than the script's is ignored. Browsers read the cache, so the Load Generator sees one request a second.
5. **Recovery check (D387).** It starts at startup and nothing waits for it: until it finishes, the phase is `blocked` with "Startup check in progress", and Start answers 503 with that message. It repeats every 30 s while blocked and no run is held. Four checks run together, each script with a 150 s timeout: `netchaos.sh check` (a NetworkChaos in any namespace blocks), `freeze-kill.sh --check patroni-0|1|2` (exit 0 and `CHECK: PASS`; any `CHECK: FAIL` blocks, frozen or not), L1 `state` idle (any other state blocks, whatever its `mode`), and `cp-ctl.sh status` (`http_status` 200 and `body.armed` false). The message is "Blocked: " plus one entry per finding. After any `demo-run.sh` exit other than 0 or 2, one recovery check runs before the phase leaves the run; a finding gives `blocked`, else `idle`; the lock is released after it. The API never thaws or deletes anything. In eks mode each check runs through `eks-run.sh`, which makes 10 AWS API calls per round (`lab_guard`), plus local `aws eks get-token` runs.
6. **Shutdown (D391).** On the lifespan's end, SIGTERM to a running group and wait up to 210 s; never SIGKILL. uvicorn's graceful timeout is 40 s; the pod's `terminationGracePeriodSeconds` is 280. A helm upgrade during a run can therefore take about 4.7 min. The laptop launcher stops the API first and waits for it the same way before stopping `cloudflared`.

### 5.3 The interface between the API and `demo-run.sh`

How the API starts the script:

```
incluster, kind: <repo root>/infra/scripts/experiment/demo-run.sh \
                   --arm <arm> --scenario <scenario> --dir <run_dir> --fault-timeout-s 180
eks:             <repo root>/infra/scripts/eks-run.sh experiment/demo-run.sh <same arguments>
environment:     the API's own, plus FYP_REPO_ROOT; FYP_CLUSTER when set; FYP_TARGET=incluster or kind
                 (eks: removed, eks-run.sh exports eks)
cwd:             the repository root; stdin /dev/null; its own process group (start_new_session)
stderr:          appended to <run_dir>/demo-run.log, with the API's own `demo-control:` notes
```

No `--designated` is passed. The script requires `FYP_TARGET=incluster|eks|kind`; in `incluster` it also requires `FYP_CLUSTER=kind|eks` (D383).

**Run folder (D384).** The API creates `<repo root>/docs/evidence/demo/<YYYYMMDDTHHMMSSZ>-<4 hex>/` (UTC at Start) empty before the child starts. The script refuses a folder that is not an existing folder directly under `<repo root>/docs/evidence/demo/` with a name matching `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`, or that already holds `inject`. The API writes only `demo-run.log` and `inject`; everything else is the script's.

1. **Output.** One JSON object per line on stdout (fd 3, built with `jq -c`), under 1 MiB; everything else goes to stderr. Every `at` is ISO 8601 UTC with milliseconds and a `Z` (for example `2026-12-03T03:21:00.000Z`); the API refuses naive times.
   - `{"type": "run_id", "run_id": "r-..."}`: sent in `warming_up` as soon as `loadgen start` returns, after the earlier phase lines; also written as `run_id=` in `<run_dir>/demo-run.state`. The API accepts phase lines before it.
   - `{"type": "phase", "phase": "<preparing..resetting>", "at": "<iso>", "message": "..."}`. The API owns `idle` and `blocked`.
   - `{"type": "milestone", "kind": "<MilestoneKind>", "at": "<iso>"}`. The script sends 10 of the 11 kinds, never `fault_injected`. A kind may be sent twice; the later replaces the earlier (`promotion`: first from `/cluster`, then from `patronictl history`).
   - `{"type": "injection", "at": "<iso>"}`: the netem-seen stamp. The API records `fault_injected` at it and computes every `t_inj_s = round(at - injection, 3)` from it, including milestones held before it.
   - `{"type": "report", "report": {<DemoReport>}}`: must validate as `DemoReport`.
   - `{"type": "error", "message": "..."}`: becomes `message`; does not end the run.
   - Anything else: one warning in the API log and `demo-control: ignored stdout line: <line>` in the run's log; the run goes on.
2. **Inject.** `fault_armed` and `fault_ready` come together (D390). The API sets `fault_enabled` while the phase is `fault_armed`, the fault is not pressed and the deadline has not passed; `fault_deadline` = the `fault_ready` milestone's `at` + 180 s. The fault route creates `<run_dir>/inject` once (`O_CREAT|O_EXCL`); the API adds no milestone. The script polls every 0.2 s and checks once more at the deadline before declaring the timeout (exit 3, "Inject fault not pressed within 180 s").
3. **Abort.** The API sends SIGTERM to the process group; the phase stays as the script reports it, `message` becomes "Abort requested; the run is stopping and resetting." until the script sends another. An early trap covers the time before `preparing` (one `resetting` line, exit 3). The full trap ignores later signals and runs every step whatever any one returns: wait for a background apply or result read (never kill one); `loadgen stop` (a `status` reporting idle counts as stopped); delete this run's NetworkChaos, `netchaos.sh check`, then delete only `data/demo-delay-*` and leave any other NetworkChaos alone with a message; `cp-ctl.sh disarm`, `config log 1.0` and a readback; settle the issuer (poll `--result` every 5 s until `exit_code=` if a watch-freeze started after an apply began); the reset. It never thaws. Up to about 3 min from SIGTERM to exit. Abort is refused while the script reports `resetting`.
4. **Exit codes.** 0 completed; 1 error; 2 gate failed; 3 aborted (SIGTERM, SIGINT or the fault timeout). Any other code, or death by a signal, is `error`, with the exit in `message`.
5. **Safety limits if the API or the script dies.** The load starts with `--seconds 420`; the NetworkChaos has its normal `duration` (180 s or 120 s); the kill runs inside `chaos-daemon`. SIGPIPE is ignored, so a dead API does not stop the run, its cleanup or its reset.

---

## 6. A demo run (package A4, accepted)

`infra/scripts/experiment/demo-run.sh` calls the six leaf scripts (`cp-ctl.sh`, `netchaos.sh`, `freeze-kill.sh`, `switchover.sh`, `pre-run-gate.sh`, `db-reset.sh`) and `experiment/lib/scenario.py`. It never calls `scenario-run.sh`, `loadgen-run.sh` or any other script. Stop report `docs/checkpoints/demo-a4.md` with its follow-up (Section 13).

| Step | Phase | What | EKS time |
|---|---|---|---|
| 1 | `preparing` | Gate 1.1 to 1.3 (`netchaos.sh check`; `freeze-kill.sh --check` and no netem on all three members; control plane idle in `log` 1.0 with the expected parameter set; three members, two streaming, no scheduled switchover); the designated leader; switchback to it if needed, then the gate again; target = the leader, kill delay = Patroni ttl + 10; the quiet window (`scenario.py quiet` from `demo-run.state`); `db-reset.sh`; `pre-run-gate.sh`; `cp-ctl.sh config` for the arm and a readback | 60 to 120 s, plus up to 60 s of quiet after a switchback |
| 2 | `warming_up` | `loadgen start --mode demo --seconds 420 --rate 50 --seed 20261105 --scenario steady`; `run_id` line; arm the control plane with it; `load_started`; poll `cp-ctl.sh status` until 6 non-stale evaluations since the arm (`body.evaluations` minus `skip_stale` and `action_result`), at most 90 s (else exit 1) | 35 to 45 s, at most 90 s |
| 3 | `fault_armed` | Begins with `fault_ready` (D390); poll `<dir>/inject` every 0.2 s up to `--fault-timeout-s` | as long as the presenter talks, up to 180 s |
| 4 | `observing` | `fault_pressed`; start the issuer (`--watch-freeze <leader> --delay 45 --kill-delay <ttl+10>` for `slow-then-crash`, `--watch` for `slow-recovers`; `--timeout 60`) and require `WATCH-FREEZE: OK` or `WATCH: OK` before anything is applied (else exit 1, nothing applied) (D385); `netchaos.sh apply` 5 ms with the scenario's duration; `injection` from the issuer's `netem_seen_wall_ns`; poll `/cluster` every second through the pods proxy and send `promotion` when another leader shows | about 8.5 to 11 s from the press to injection, then 83.041 s |
| 5 | `reporting` | `window_closed` at injection + 83.041 s; `loadgen stop`, `load_stopped`; wait until `loadgen status` is idle with this `last_run_id` (at most 60 s; the drain can take up to 45 s); NetworkChaos delete and check; disarm and `log` 1.0; issuer result (`primary_frozen` at `freeze_wall_ns_before`); `cp-ctl.sh fetch` and the act line (D386); `patronictl history` for the promotion row (`promotion` again, `promoted_member`); `loadgen summary`; the D389 rule; `report` | 15 to 75 s |
| 6 | `resetting` | The killed member Ready and streaming; the cluster healthy; switchback to the designated leader; 60 s of quiet; exit 0 | 75 to 100 s (`slow-then-crash`); 60 to 75 s otherwise |

Start to report is about 5 to 6.5 min; with the reset, 7 to 8.5 min. The load budget is 90 s warm-up + 180 s wait + 11 s issuer and apply + 83.041 s window = 364 s, under the 420 s of load.

Rules:

1. **Designated leader.** `--designated` if given; else, on EKS, the member on a us-east-1b node (zone label); else `patroni-0`. The cluster is never guessed from zone labels.
2. **From injection to injection + 83.041 s the run is the evaluation scenario**: 5 ms on all of the target's egress, the freeze at netem-seen + 45 s, the kill ttl + 10 after the confirmed freeze, threshold 0.25 for the proactive arm, rate 50 and seed 20261105. Values come from `experiment/scenarios/<scenario>.yaml` through `scenario.py shell`.
3. **Outcome (D300).** The first `patronictl history` row in [injection, injection + 83.041 s] with a new leader: `failover` (`slow-then-crash`) or `false_failover` (`slow-recovers`); none: `no_failover`. If the history cannot be read, the observed promotion is used, with an error line.
4. **Folder (D384).** Everything is written in `--dir`: `demo-run.state`, `report.json`, `control-plane.jsonl`, `history.json`, `issuer.txt`, the netchaos manifest `demo-delay-<ms>ms-<stamp>.yaml`, `gate-*`, `cp-*` and `loadgen-*` outputs, `designated.txt`. Nothing goes to `docs/evidence/matrix/` or `runs/`. The script exports `EV_TAG=demo` and `EV_DIR_NAME=demo/<folder>`.
5. **Laptop on EKS.** `mkdir -p docs/evidence/demo/<folder>` then `infra/scripts/eks-run.sh experiment/demo-run.sh --arm ... --scenario ... --dir "$PWD/docs/evidence/demo/<folder>"`. `eks-run.sh`'s `ALLOWED` line and header list hold the entry (A4).
6. **Target (D383).** `FYP_TARGET` required. `incluster`: `fyp_incluster_check`, and `FYP_CLUSTER=kind|eks` required (unset or anything else exits 1). `eks` needs `KUBECONFIG` with an EKS server; `kind` without `KUBECONFIG` uses `kind get kubeconfig --name fyp`. The cluster picks the values file and the expected parameter set: `eks-cal-1` from `values-eks.yaml`, `kind-placeholder-3` from `values-local.yaml`. The library's `FYP_VALUES` is ignored.
7. **Quiet state.** `<dir>/demo-run.state`, seeded read-only from the newest sibling `docs/evidence/demo/*/demo-run.state` with its `run_id` lines dropped; with none, the full 60 s. No gate retry: a failed gate, switchback, `db-reset.sh` or `pre-run-gate.sh` exits 2.
8. **Act (D386).** The first `control-plane.jsonl` line with `decision == "act"` and `wall_ns` in [load start, load stop], timed at `wall_ns`. Against the analysis's near placement: +0.000 ms on `a87c` (14.289713 s) and `90b8` (21.344452 s).
9. **The recovery clock (D389).** With S the `summary` output: if `S.mttr_estimate_s` is a number of 0 or more, send `first_failed_write` at `S.first_failed_at` and `first_ack_after_promotion` at `S.first_ack_after_promotion_at`, and the report copies S. Otherwise send neither; the report has `mttr_estimate_s` null, `first_failed_at` as S gives it only when `S.failed_transfers > 0` (else null), and `first_ack_after_promotion_at` as S gives it; one stderr line names the case.
10. **Abort never thaws** (Section 5.3 item 3).

Tools the script needs: bash, GNU `date` (`%N`, `-d @s.n`), `timeout`, `kubectl`, `jq`, `python3` (standard library; `scenario.py` imports only `hashlib`, `json`, `re`, `shlex`, `sys`); `kind` only for `FYP_TARGET=kind` without `KUBECONFIG`. Constants: window 83.041 s; load 420 s; quiet 60 s; warm-up at most 90 s; 6 evaluations; issuer timeout 60 s; netem wait 90 s; issuer end wait 120 s; rejoin wait 150 s; drain wait 60 s; designated zone us-east-1b.

Tests: `infra/scripts/tests/demo-run/run.sh`, 83 cases offline (85 with `FYP_EVIDENCE`), on a virtual clock and a scripted cluster (`fake/fake.py`). Six golden output files in `tests/demo-run/golden/`, deterministic and compared byte for byte, are A5's seam-test input (D392).

---

## 7. Load Generator 0.3.0 (package A2, done)

Merged to `main` (`31157bb`); image `fyp/loadgen:0.3.0-5b820a3`, index digest `sha256:86dd4f34...45ac1` (amd64 and arm64), pinned in `infra/charts/loadgen/values-local.yaml` and `values-eks.yaml` on `demo/a2` (`e7ed355`, addendum `cc9cf1c`), merged again by the user. Neither cluster runs 0.3.0 until the release is upgraded in I1 and E1. Stop report `docs/checkpoints/demo-a2.md`.

1. **`mode`.** `StartRequest.mode` defaults to `evaluation`; `RunParams`, the manifest (`mode` after `scenario`, `schema_version` still 1; a 0.2.0 manifest reads as evaluation) and `Controller.status()` carry it; L1 returns it while a run is active and null while idle. `loadgen start --mode demo|evaluation` (default evaluation; the CLI always sends `mode`). An evaluation run differs from 0.2.0 only by the new fields. `/healthz` returns `{"status": "ok", "version": "0.3.0"}`. `loadgen self-check` reports `wallet_contract` 0.4.0.
2. **Live feed.** `GET http://loadgen.experiment.svc.cluster.local:8080/api/loadgen/live?after_s=<int>`, any cluster client, not exposed through Traefik. 404 `DEMO_NOT_RUNNING` unless the active run is a demo run (also once it ends). Buckets keyed by `(done_mono_ns - schedule_start_mono_ns) // 1e9`; "ok" is `ack`, "failed" is any other outcome, `CancelledAtRunEnd` included. `seconds`: every closed second with `t_s > after_s`, oldest first, zeros for a closed second in which nothing finished; the open second never. `samples`: the newest 20, newest first; `latency_ms` null when the record has no send time. `totals`: over every closed second, independent of `after_s`; `t_s` -1 with zero counts until the first second closes. From the moment `loadgen start` returns the route answers 200, with empty `seconds` until load start. The hot path gains one dict increment and one deque append; the route is synchronous code on the one event loop, so no lock exists.
3. **`summary`.** `loadgen summary --run <run_id> --from <iso> --promotion <iso|none>` reads `$LOADGEN_RUNS_DIR/<run_id>/manifest.json` and `acks.jsonl` and prints one JSON line: `run_id`, `from`, `window_s` (83.041), `failed_transfers`, `first_failed_at`, `first_ack_after_promotion_at`, `mttr_estimate_s`, `placement` (`near` or `anchor`), `placement_gap_ms`. Exit 2 for a bad run ID, a naive time or a missing file. Definitions are copied from `outcome.py` (window count, `CancelledAtRunEnd` left out), `metrics.py` (first failed transfer, which does not leave `CancelledAtRunEnd` out) and `fault_timing.py` (MTTR's end), with the analysis's near method for wall time. On `038d` and `a87c` it reproduces 781 and 124 failed transfers and the MTTR exactly; the near gap was -0.001 ms. It reads the whole `acks.jsonl` (0.13 s and about 50 MB peak for 15,000 rows) and counts only what is on disk, hence A4's drain wait.
4. **`t_s`** is seconds since `manifest.clocks.schedule_start_mono_ns` on loadgen-0's monotonic clock, the analysis's `t_s`.
5. **Pins.** `pyproject.toml:32`, `uv.lock`, `cli.py:110`, `loadgen-image.yml:257` and `test_run_records.py:136` at contract 0.4.0; version 0.3.0. Tests 58 passed and 2 skipped offline, 60 with `FYP_EVIDENCE`.

---

## 8. In-cluster mode for the shared scripts (package A3, done)

Built on `main` (`16472b9`, `3a2a9b8`; stop report `docs/checkpoints/demo-a3.md`, RBAC inventory in its Section 6, `abaf0c5`).

1. **`infra/scripts/lib/target.sh`**, sourced by the six scripts only when `FYP_TARGET=incluster`. `fyp_incluster_check` accepts only when `KUBERNETES_SERVICE_HOST` is set, `KUBECONFIG` is unset or empty, and `$HOME/.kube/config` does not exist. Run directly, the library exits 2.
2. In `incluster` mode the six scripts skip the kind kubeconfig fallback, never read `kubectl config`, skip the EKS endpoint check, and create NetworkChaos with `--validate=false`.
3. `REPO_ROOT` comes from `FYP_REPO_ROOT` when set; `git` is then not needed.
4. In `incluster` mode `cp-ctl.sh fetch` needs an explicit destination, and `netchaos.sh apply` and `delete` need `EV_TAG` and `EV_DIR_NAME`.
5. Not in-cluster capable: `scenario-run.sh`, `loadgen-run.sh`, `gate-snapshot.sh`, `routing-check.sh`, `wallet-check.sh` and every script other than the six.
6. Files the six read: the six, `lib/target.sh`, `lib/copy_out.py`. Executables: bash, kubectl, jq, python3, coreutils, sed, grep, awk.

---

## 9. Permissions, image and chart for the in-cluster API (package A5, Part 2)

ServiceAccount `demo-control` in `experiment`, token mounted only in this pod. The table is the starting point; A5 builds the union of A3's inventory (`demo-a3.md` Section 6), `demo-run.sh`'s own calls and the leaf scripts' lines (`demo-a4.md` Section 6), and the API's recovery checks, and reports every rule added or dropped.

| Kind | Namespace | API group | Resource | Verbs | Names |
|---|---|---|---|---|---|
| Role | `data` | "" | pods | get, list | |
| Role | `data` | "" | pods/exec | create, get | patroni-0, patroni-1, patroni-2 |
| Role | `data` | "" | pods/proxy | get | (Patroni `:8008/proxy/cluster` and `/proxy/config`; HAProxy) |
| Role | `data` | chaos-mesh.org | networkchaos | create, get, list, delete | |
| Role | `experiment` | "" | pods | get | |
| Role | `experiment` | "" | pods/exec | create, get | loadgen-0, control-plane-0 |
| Role | `chaos-mesh` | "" | pods | get, list | |
| Role | `chaos-mesh` | "" | pods/exec | create, get | (daemon pod names change) |
| Role | `wallet` | batch | cronjobs | get | db-reset |
| Role | `wallet` | batch | jobs | create, get, list, delete | |
| Role | `wallet` | "" | pods, pods/log | get, list | |
| ClusterRole | cluster | "" | nodes | get | |
| ClusterRole | cluster | chaos-mesh.org | networkchaos | list | (`netchaos.sh check` lists every namespace) |

No Secrets, no cluster-wide pod access. Checks: an offline test that renders the chart with `helm template` and compares its rules with a table, rule by rule; `infra/scripts/rbac-check-demo.sh`, which runs `kubectl auth can-i --as=system:serviceaccount:experiment:demo-control` for every row and for a list that must be refused (secrets in any namespace, exec into any other pod, delete pods), tested against a fake now and run for real in I1.

**Limitation for the write-up (item 152).** Exec into `chaos-daemon` is root on the nodes, and exec into Patroni is superuser on the database. What keeps the internet-facing API safe is the closed menu, the key with its rate limit, one run at a time, and the tunnel existing only during a session.

### 9.1 The image

`fyp/demo-control`, built from the repository root with `-f infra/demo/Dockerfile` and an allow-list `infra/demo/Dockerfile.dockerignore` (no root `.dockerignore`, so the other images' builds are untouched).

1. The Load Generator's pinned Python 3.13 slim base; kubectl v1.36.4 with a pinned sha256 per architecture (EKS runs Kubernetes 1.36, `infra/terraform/env/lab.tfvars.json`; kind's node image is `kindest/node:v1.36.4`); `jq`, `bash`, coreutils; a non-root user.
2. Under `/opt/fyp` in the repository's layout: A3's files; every file `demo-a4.md` Section 5 lists (`demo-run.sh`, `experiment/lib/scenario.py`, both scenario files, `infra/charts/control-plane/values-eks.yaml` and `values-local.yaml`, `lib/target.sh`, the six leaf scripts, `lib/copy_out.py`); `infra/demo/`.
3. Environment: `FYP_REPO_ROOT=/opt/fyp`, `FYP_TARGET=incluster`, `DEMO_TARGET=incluster`, `FYP_IMAGE_REV` from a build argument. Never `KUBECONFIG`, no `~/.kube/config`. HOME and TMPDIR are writable (`pre-run-gate.sh` writes into its work folder; kubectl writes `~/.kube/cache`), and `fyp_incluster_check` still passes after kubectl has run.
4. A self-check command prints JSON: the Python version, `wallet_contract`, the kubectl and jq versions, every file of item 2 present (it fails if one is missing), and `FYP_TARGET` and `DEMO_TARGET` `incluster` with no `KUBECONFIG`. CI requires `.wallet_contract == "0.4.0"` and the rest.
5. CI: `.github/workflows/demo-control-image.yml`, modelled on `control-plane-image.yml`, linux/amd64 and linux/arm64. It calls `.github/scripts/image-change-filter.sh` once per input path (everything the image copies, plus the workflow file) and builds if any call says build; the shared script is unchanged. `demo-control` is added to `pin-image.sh`'s table.
6. The ECR Public repository `fyp/demo-control` and its line in `infra/iam/ecr-public-push-policy.json` are the user's, from A5's request, and must exist before A5's merge and push.

### 9.2 The chart

`infra/charts/demo-control/`: Deployment (1 replica, `Recreate`, `terminationGracePeriodSeconds: 280`, readiness and liveness on `/healthz`), Service `demo-control` port 8080, ServiceAccount, Roles, RoleBindings, ClusterRole, ClusterRoleBinding, `emptyDir` at `/opt/fyp/docs/evidence/demo`, the Secret `demo-key` (created by `tunnel-up.sh` in `experiment`, data key `key`) mounted at `/var/run/demo-key/` with `optional: true`.

1. **Placement (D388).** kind: pinned to `fyp-control-plane` with its toleration, as every in-house chart pins its kind pods. EKS: the instruments node with its toleration.
2. **`FYP_CLUSTER`** per values file: `kind` in `values-local.yaml`, `eks` in `values-eks.yaml` (D383).
3. **Install.** A5 fills the two `PLACEHOLDER for package A5` blocks: step 14 of 20 in `bootstrap-eks.sh` and step 14 of 15 in `bootstrap-local.sh`, after the Load Generator. While `values-local.yaml` holds the all-zero placeholder digest, step 14 installs nothing and prints "SKIPPED: demo-control image digest is the placeholder; pin it first", and the bootstrap's closing summary repeats it. Once pinned, it installs and waits for the rollout.
4. **`check-eks-values.sh`.** A5 adds the demo-control entry to `RELEASES` (role instruments, namespace `experiment`) and changes "seven" to "eight" in its header.
5. **Chaos Mesh order on EKS.** Step 14 comes before Chaos Mesh (step 15). The RBAC rules for `networkchaos` install before the CRD exists; the API stays blocked ("NetworkChaos check failed") until Chaos Mesh is up, then clears within 30 s.

---

## 10. Reaching the cluster (package A1, done)

Merged to `main` as `f500886`; stop report `docs/checkpoints/demo-a1.md` (on `demo/a1`, one more merge by the user).

### 10.1 Traefik on EKS

`infra/ingress/traefik-values-eks.yaml`: kind's image pin and `versionOverride`; no `hostPort`; the workload node with its toleration; `ClusterIP`. Step 9 of `bootstrap-eks.sh` installs it with `--skip-crds --disable-openapi-validation` (D222). `check-eks-values.sh` stays offline (D382).

### 10.2 The tunnel

1. One remotely managed tunnel, `fyp-cluster`, with `fyp-api.shawncloud.dev` to `http://traefik.ingress.svc.cluster.local:80` and `fyp-control.shawncloud.dev` to `http://demo-control.experiment.svc.cluster.local:8080`. Token in `~/.fyp-tunnel-token` (mode 600).
2. Chart `infra/charts/tunnel/`: Deployment `tunnel` in `ingress`, `cloudflared` 2026.12.0 pinned by index digest `sha256:cfe98613e211b393c5dd7dfd7adc4d302a16d87d7601b5f193edf343cc1e0254` (amd64 and arm64).
3. `tunnel-up.sh kind|eks` creates the Secrets `tunnel-token` and `demo-key` from the two files (mode 600), installs the chart and waits for a registered connection (`TUNNEL_REGISTER_WAIT_S`). It refuses if the other cluster has a `tunnel` Deployment, and if the other cluster cannot be reached within 10 s unless given `--other-unreachable-ok`. It refuses an existing release, so a new key means `tunnel-down.sh` then `tunnel-up.sh`. The user runs it; Claude Code only against fakes.
4. `demo-key.sh new` writes a fresh key to `~/.fyp-demo-key` (mode 600) and prints it once. The user runs it.
5. Checked on kind (7 Dec): 10 of 10 requests to `fyp-api.shawncloud.dev/api/loadgen/status` answered L1's JSON, median 100 ms, no challenge page. That answers the Cloudflare half of OQ91; the Vercel half is for I1.

### 10.3 Laptop mode for the Control API

A second tunnel, `fyp-laptop`, carries `fyp-control.shawncloud.dev` to `http://localhost:8090`; its token is in `~/.fyp-laptop-tunnel-token` (mode 600). Switching modes is a dashboard change: move the `fyp-control` hostname from `fyp-cluster` to `fyp-laptop` and back. `demo-control-local.sh kind|eks` starts the API with `DEMO_TARGET` on 127.0.0.1:8090 and `cloudflared` beside it, with the token in `TUNNEL_TOKEN` (never on a command line or in a log). It refuses without `cloudflared` installed in WSL, without either file, or while `deploy/demo-control` in the target cluster has more than 0 replicas. It needs local port 18080 free for the port-forward.

### 10.4 Cloudflare settings

Bot Fight Mode and challenges off for `fyp-api` and `fyp-control` (a WAF skip rule for the two hostnames). Cloudflare does not cache JSON by default; leave it so.

---

## 11. The wallet (packages B1, B2, B3)

### 11.1 Spec changes (done)

Applied to `frontend/SCREENS.md` and `frontend/DESIGN.md` on `demo/spec` (`4fc37c3`, with a follow-up commit: the banner row after "Run-lock banner", "nine" to "ten" routes) from `claude/Spec_Change_Demo_Console.md` v0.2, whose three headings went in one level up (`###`). The eight choices are D376. Claude Code never edits these files; every B package reads them.

### 11.2 The freeze and the banner (B1)

1. The decision stays in `RunStatusProvider`: `running` means "an evaluation run is in progress" (state `running` and `mode` not exactly `"demo"`), and a new `demoRunning` covers demo runs. `useFrozen`, `useFreezeReason` and the eight direct readers follow without edits. Before the first L1 answer, check what `runStatus.tsx` does now and report before changing it (D376 point 1: no answer yet is unknown; a failed request is idle).
2. The five existing freeze tests stay; six new ones are added, with a mock scenario `demo-active`.
3. The console's two polls are exempt from the freeze guard and listed in the guard tests by name.
4. The demo-run banner on every page except `/demo` (D376 point 3), driven by `demoRunning`.
5. `frontend/src/demo/accounts.ts`: 998 `fd2fc20f-ac9a-5319-9f2a-4b1d98c9ad61`, 999 `7325bf74-031f-50d2-bace-c613bb68203f`, 1000 `584ec786-7bec-5d9a-8f43-9d79694ad5b6`.

### 11.3 Vercel (B1)

`vercel.json` at the repository root, project root `frontend`, Node 24:

```json
{
  "rewrites": [
    { "source": "/api/demo/:path*", "destination": "https://fyp-control.shawncloud.dev/api/demo/:path*" },
    { "source": "/api/:path*", "destination": "https://fyp-api.shawncloud.dev/api/:path*" },
    { "source": "/(.*)", "destination": "/index.html" }
  ]
}
```

The order matters: `/api/demo/*` comes before `/api/*`. The user creates the Vercel project after B1 merges; Claude Code never touches Vercel.

### 11.4 The console (B2)

`/demo`, inside the shell next to `/status`, no `RequireAccount`, as SCREENS 4.10 and DESIGN 10.8 say. From top to bottom: controls (key field checked with `GET /api/demo/auth`, kept in `sessionStorage`, sent as `X-Demo-Key` by a client middleware on the four keyed routes only; scenario and arm; Start, Inject fault, Abort with confirmation), the phase step list, the live chart (B3), the own-transfer lane, the report, recent requests (B3).

Facts the console must handle:

1. The three POSTs answer 202 with `DemoStatus`; show it at once (D377). Error codes `DEMO_*` as inline alerts.
2. Phase lines can arrive before a run ID; `run_id` is null in `preparing`.
3. The live poll omits `after_s` until it holds a second; `totals.t_s = -1` means no second has closed. Live is 404 outside `warming_up` to `reporting`: keep the run's seconds in the page once fetched. A browser that opens `/demo` during `resetting` sees the report and no live curve.
4. On EKS the injection arrives about 9 s after the fault press (the issuer starts first). Between `fault_pressed` and `injection`, show that the fault is being applied.
5. A milestone kind can arrive twice (`promotion`); the status always holds the latest. Milestones read through exec (act, the freeze, the report's two) arrive late, in `reporting`; they are placed by their own times.
6. `report` can have `mttr_estimate_s` null and `first_failed_at` null (D389); show "no failover" or "no MTTR" rather than a number.
7. If the status poll fails, show "lost contact with the control API" and keep the last state; never treat a failed poll as idle. At API startup the phase is `blocked` with "Startup check in progress" for up to about a minute.
8. A simulated run in `frontend/src/mocks/demoHandlers.ts`; key `demo` in mock mode.

### 11.5 Components (B3)

`frontend/src/components/demo/`: `LiveChart` (inline SVG, semantic tokens only, no raw hex, never colour alone), `GhostOverlay`, `MilestoneMarkers`, `RecentRequestsTable` (on `DataTable`), and the chip kinds of DESIGN 10.8. Props are fixed in B3's brief so B2 builds against them. No chart library. B3 copies C1's four files into `frontend/public/ghosts/` (with the sha256 from C1's follow-up). Facts:

1. The live curve is drawn only up to `window_closed` (injection + 83.041 s) (D389): the load stops later, by up to an exec on EKS, and requests cancelled at the stop count as failed in the live feed.
2. In recorded runs, `first_failed_write` red bars can precede the marker by about 2 s (`038d`), because the milestone is the done time of the request `first_failed_transfer` picks.
3. `run_figures` are unrounded; format in the UI. `pack_figures` labels must read alone, with their statistic and n.

---

## 12. The recorded runs (package C1, done; one follow-up)

`fyp-analysis ghost <run_dir> --ghost-id <scenario>-<arm> --out <file>` writes one `GhostRun` as JSON (`docs/checkpoints/demo-c1.md`):

1. **Seconds.** 151 buckets, `t_inj_s` from -60 to +90, by done time in integer nanoseconds on the Load Generator's monotonic clock. Any outcome other than ack is failed; reads are not counted.
2. **Milestones**, in time order: `fault_injected` at 0; `act` (first near-placed act line); `primary_frozen` at `freeze_wall_ns_before`, whatever the frozen member's role; `promotion`; `first_failed_write` (MTTR's start); `first_ack_after_promotion` (MTTR's end). Absent milestones are left out; the two MTTR milestones exist only when the run has an MTTR.
3. **`run_figures`** from `analysis.json`: MTTR, disruption, failed transfers in the window, data loss; `single_run`, n 1.
4. **`pack_figures`** as the results pack states them (D380). Detection rates name what they count (the TP rate 0.500 counts 5 `slow-then-crash` and 5 `crash` references), with per-scenario counts where the pack states them. This last part is C1's follow-up (`demo-c1/4`, new sizes and sha256), pending.
5. **Refusals**: a wrong ghost ID, any difference from `analysis.json`, a pack miss, an output inside `runs/`.

The four files are in the infrastructure main worktree's `docs/evidence/ghosts/` (git-ignored): `038d`, `a87c`, `90b8`, `ee8a`.

| Milestone | `038d` (reactive `slow-then-crash`) | `a87c` (proactive `slow-then-crash`) | `90b8` (proactive `slow-recovers`) | `ee8a` (reactive `slow-recovers`) |
|---|---|---|---|---|
| act | none | +14.290 | +21.344 | none |
| first failed write | +48.684 | +16.435 | +23.465 | none |
| promotion | +66.579 | +17.810 | +24.797 | none |
| first ack after promotion | +67.961 | +19.520 | +26.511 | none |
| primary frozen | +45.004 (primary) | +45.003 (a replica by then) | none | none |

In `a87c` the proactive switchover promoted `patroni-1` 27.193 s before the issuer froze `patroni-2`, a replica by then. The console labels the milestone "Faulted member frozen".

---

## 13. Work packages

### 13.1 Dependencies

```
B0 contract v0.4.0 (done)  --> A2, A5, B1, B2, B3
Spec change (done)         --> B1, B2, B3
A3 (done), A2 (done)       --> A4 (accepted) --> A5 seam test --> A5 merge --> image CI --> pin
A1 (done) + A4 + A5 + pin  --> I1 on kind (with B1 for Vercel) --> E1 on EKS
C1 follow-up               --> B3 fixtures
B3 props                   --> B2
```

### 13.2 Packages

| Package | Repository | Scope (plan section) | Status, 8 Dec |
|---|---|---|---|
| B0 | Application | Contract v0.4.0 (4) | Done |
| Spec | Application | SCREENS and DESIGN changes (11.1) | Done on `demo/spec` with a follow-up; merge by the user |
| B1 | Application | Freeze change, banner, guard exemptions, `demo-active` mock, `vercel.json`, seed accounts (11.2, 11.3) | Brief next, after this plan is committed |
| B2 | Application | `/demo` page (11.4) | Brief next |
| B3 | Application | Chart components, chips, ghost files (11.5) | Brief next; ghost files wait for C1's follow-up |
| A1 | Infrastructure | Traefik on EKS, tunnel (10) | Done; report on `demo/a1` to merge |
| A2 | Infrastructure | Load Generator 0.3.0 (7) | Done; merged; pin on `demo/a2` to merge |
| A3 | Infrastructure | In-cluster mode (8) | Done |
| A4 | Infrastructure | `demo-run.sh` (5.3, 6) | Accepted with its follow-up (`92b0773`, `a3bbea1`); merge by the user |
| A5 | Infrastructure | Control API (5), image, CI, chart, RBAC, launcher, fetch (9, 10.3) | Part 1 accepted and merged; Part 2 in progress; final merge after the seam test (D392) |
| C1 | Infrastructure | Ghost export (12) | Done; detection-label follow-up pending |
| I1 | Infrastructure, with the user | Integration on kind (Appendix B) | 9 Dec |
| E1 | The user, with Claude Code | EKS session: four demo runs, a video take | 10 Dec |

### 13.3 Worktrees, branches and file ownership

Each package works in its own worktree: `../fyp-predictive-failover-<package>` on branch `demo/<package>` in WSL, or `D:\Projects\FYP\wallet-app-<package>` on branch `demo/<package>` on Windows (D379). A package changes only the files it owns:

| Package | Owns |
|---|---|
| B0 | `contract/**`, the services pin files, `frontend/src/api/schema.d.ts`, `frontend/src/lib/api.ts` (`ERROR_CODES` only), one index row in `docs/dev-notes/IMPLEMENTATION_NOTES.md` |
| B1 | `frontend/src/app/runStatus.tsx`, `frontend/src/test/guards.test.ts`, `frontend/src/mocks/handlers.ts`, `frontend/src/mocks/scenarios.ts`, `vercel.json`, `frontend/src/demo/accounts.ts`, the demo-run banner component and its one insertion point in the shell |
| B2 | `frontend/src/pages/DemoPage*`, `frontend/src/demo/**` (except `accounts.ts`), `frontend/src/mocks/demoHandlers.ts`, `frontend/src/routes.tsx`, `frontend/src/app/MainNav.tsx` |
| B3 | `frontend/src/components/demo/**` (chip kinds included), `frontend/public/ghosts/**` |
| A1 | `infra/ingress/**`, `infra/charts/tunnel/**`, `infra/scripts/tunnel-*.sh`, `infra/scripts/demo-key.sh`, the two bootstrap scripts and `check-eks-values.sh` except the spots below, `infra/scripts/tests/tunnel/**` |
| A2 | `infra/loadgen/**`, `.github/workflows/loadgen-image.yml`, the Load Generator's pins in `infra/charts/loadgen/values-*.yaml` |
| A3 | `infra/scripts/lib/target.sh`, the six scripts, `infra/scripts/tests/incluster/**` |
| A4 | `infra/scripts/experiment/demo-run.sh`, `infra/scripts/tests/demo-run/**`, its `ALLOWED` entry and header line in `infra/scripts/eks-run.sh` |
| A5 | `infra/demo/**`, `infra/charts/demo-control/**`, `.github/workflows/demo-control-image.yml`, `infra/scripts/demo-control-local.sh`, `infra/scripts/demo-fetch.sh`, `infra/scripts/rbac-check-demo.sh`, `pin-image.sh`'s table; and (D388) the demo-control entry and the "seven" in `check-eks-values.sh`, and the two `PLACEHOLDER for package A5` blocks in the bootstrap scripts |
| C1 | `infra/analysis/**` |

The banner (B1) and the chips (B3) follow the leaning on the open ownership question of 8 Dec; a later chat may move them.

Merge order to `main` (D392): application B0, the spec change, B1, B3, B2; infrastructure A3, A1, A2 (and its pin), C1, A4, then A5 Part 2 after the seam test. To give A5 the merged code, the user runs `git -C ../fyp-predictive-failover-a5 merge main` when A5 asks. Each merge is the user's.

### 13.4 The kind lock

Before I1, no package touches the kind cluster `fyp` (A1 is done and removed its `tunnel` release). Every package runs unit tests, static checks and offline tests only; a local `docker build` that touches no cluster is allowed after the Docker rule's checks. During I1, nothing else touches kind.

### 13.5 Calendar

| Date | Work |
|---|---|
| 7 Dec | Plan v1.0 to v1.3; B0, A3 and C1 done; A1 done; spec change drafted; briefs A2, A4, A5 |
| 8 Dec | A2 done and pinned; A4 accepted; A5 Part 1 merged, Part 2 started; plan v1.4; briefs B1, B3, B2 |
| 9 Dec | A5 merge, image CI and pin; B1 merge and the Vercel project; I1 on kind |
| 10 Dec | E1 on EKS: bootstrap, demo check, four runs, a first video take |
| 11 Dec | Buffer, or a second EKS session for the video |
| 12 to 15 Dec | Video, no later than 15 Dec; Chapter 4 extension in its own chat |
| 16 Dec | Submission |

---

## 14. Rules every brief carries

1. The Docker rule (D236, step 1 as amended by D273), quoted in full; wait for the user to start Docker Desktop and never use another Docker engine.
2. Work only in the package's worktree and owned files (13.3). `git worktree list` at the start of every session.
3. Commits `demo-<package>/N: <what>`, named paths only, never `git add -A`. Annotated tags only where the brief says. No push, no merge, no rebase, including bringing `main` into the package's branch: when a package needs newer `main`, it stops and asks the user.
4. No `terraform`, `eks-up.sh`, `eks-down.sh`, AWS call, Cloudflare call or Vercel call. Never print a token or a key.
5. Respect the kind lock (13.4).
6. Plain ASCII in reports. Claude Code never writes report prose.
7. In the application repository: Node 24 through `fnm use 24`; spec files are read-only; a new dependency needs its log entry first; no chart library (inline SVG); no raw hex, no `dark:`, no `Number(`.
8. Stop reports go in `docs/checkpoints/demo-<package>.md`, with "Facts for the next package" and "Requests to other packages".
9. Dev notes: application B1 CC-140 to CC-149, B3 CC-150 to CC-159, B2 CC-160 to CC-179, each in its own `docs/dev-notes/demo-<package>.md`. The infrastructure repository's append-only `docs/implementation-notes.md` gets one entry per stop-report commit, headed `## YYYY-MM-DD · DEMO-<package> · <phase>`; merge conflicts there keep both entries.
10. No script reads a terminal (`/dev/tty`, `read` from stdin for a confirmation). A choice a script cannot make alone is a flag.

---

## 15. Session checklist (kind or EKS)

1. `demo-key.sh new`; share the key with the people who will press buttons.
2. Make sure the other cluster has no `tunnel` release.
3. Bootstrap (EKS: `eks-up.sh`, then `bootstrap-eks.sh`). Check that step 14 did not print "SKIPPED" for demo-control, and that the Load Generator runs `0.3.0-5b820a3` (upgrade the release on an existing kind cluster).
4. `tunnel-up.sh kind|eks` (on kind, usually with `--other-unreachable-ok`); open `https://fyp-api.shawncloud.dev/api/loadgen/status` and `https://fyp-control.shawncloud.dev/api/demo/status`. The status shows "Startup check in progress" for up to about a minute after the pod starts, then `idle`.
5. Open the Vercel URL, go to `/demo`, check the key, run `slow-recovers` reactive first (cheapest), then the others.
6. Grafana by port-forward as before.
7. End: `demo-fetch.sh` if the evidence is wanted; `tunnel-down.sh`; on EKS, `eks-down.sh`.

---

## 16. Risks

1. **Exec latency on EKS** (4 to 14 s per exec). Milestones read through exec arrive late but are placed by their own times. The promotion comes live from `/cluster` through the pods proxy. `loadgen stop` lands after `window_closed` by one exec, so the live curve stops at `window_closed` (D389).
2. **The tunnel is down at the viva.** Fallback order: the laptop mode (10.3) on the same hostnames; then kind on the laptop with the same tunnel.
3. **Campus Wi-Fi blocks Cloudflare or Vercel.** Test on campus before the video and the viva; phone hotspot as backup.
4. **Two connectors on one tunnel.** `tunnel-up.sh` refuses; the checklist repeats it.
5. **A forgotten frozen container after a crash of the API.** The issuer kills it by design; the recovery check blocks new runs until the cluster is clean.
6. **Lab budget.** About USD 20 left before the personal account; check it before 10 Dec and after E1.
7. **Writing time.** The video and Chapter 4 compete with I1 and E1 for 9 to 15 Dec.
8. **The lockout can be triggered by anyone** (item 158). If it happens on stage, `tunnel-down.sh` and `tunnel-up.sh` with a new key end it.
9. **Two APIs on one cluster.** The laptop launcher refuses while the in-cluster API has replicas; the recovery check blocks a run if the Load Generator is already running.
10. **The demo-control image is not pinned at bootstrap.** Step 14 then installs nothing and says so; the console answers nothing on `fyp-control`. The checklist (15.3) catches it.
11. **The pod is replaced during a run.** It can take about 4.7 min (D391); do not upgrade demo-control during a session.
12. **The A4 and A5 seam.** A report line the API refuses leaves the console with no report. The seam test (D392) and I1's first run (Appendix B) check it.

---

## 17. Open items

| Item | Question | Leaning |
|---|---|---|
| Video storyline (OQ92) | Which runs, in which order, and what is said during each reset | Proactive `slow-then-crash` first, then the trade-off through the reset, then proactive `slow-recovers` (the false failover). A run sheet after E1 |
| Campus network (OQ93) | Do campus Wi-Fi and the viva room reach Vercel and Cloudflare | Test before the video |
| Report text (OQ94) | Chapter 4 describes the console, the tunnel and the in-cluster API | The Chapter 4 chat, from this plan |
| Vercel (OQ91) | Rewrite latency and no challenge page through Vercel | I1 |
| Detection figures | Labels and per-scenario counts | C1's follow-up |
| Banner and chips | Ownership | B1 and B3 (13.3), unless a later chat moves them |

---

## Appendix A: figures the console shows

All from `docs/writeup/results-pack.md`, EKS, threshold 0.25 for the proactive arm.

| Figure | Value | Statistic, n | Section |
|---|---|---|---|
| `slow-then-crash` reactive MTTR | 19.460 s (19.228 to 20.234) | mean, n 5 | 2 |
| `slow-then-crash` reactive failed transfers | 766 to 783 | range, n 5 | 2 |
| `slow-then-crash` proactive MTTR | 2.760 s (2.102 to 3.094) | mean, n 3 | 7 |
| `slow-then-crash` proactive failed transfers | 76, 107, 124 | each run, n 3 | 7 |
| Detection at 0.25 | TP 5, FN 5, FP 10, TN 0; TP rate 0.500 (5 of 10 failing references: 5 `slow-then-crash`, 5 `crash`); FP rate 1.000 | counts, n 20 | 3 |
| `slow-recovers` proactive (`90b8`) | 107 failed transfers, 3.188 s disruption | single run | 7 |
| `slow-recovers` references | 0 failed transfers | each run, n 5 | 2 |

Recorded runs: `038d` MTTR 19.277 s, 781 failed; `a87c` MTTR 3.085 s, 124 failed; `90b8` 107 failed, 3.188 s; `ee8a` 0 failed.

Load: 50 requests a second in total, about 35 of them transfers.

---

## Appendix B: what I1 checks

On kind, with the user, after A4 and A5 are merged, the demo-control image is pinned, and the Load Generator release runs 0.3.0.

1. Bootstrap step 14 installs demo-control; the pod runs on `fyp-control-plane`; `rbac-check-demo.sh` passes every allowed row and refuses every forbidden one.
2. The API's startup check clears to `idle`; each of the four findings blocks when staged (where safe), and clears.
3. A full run of each scenario on each arm through `https://fyp-control.shawncloud.dev`: every phase and milestone, no "ignored stdout line" in `demo-run.log`, a report that validates and shows.
4. Times: fault press to injection; the act milestone against what the analysis would place; the drain wait well under 60 s; `summary`'s time and memory inside loadgen-0 against the pod's limit.
5. Abort in `preparing`, `fault_armed`, and `observing` before and after the freeze; the fault timeout; a double Start (409); a wrong key five times (429 for 60 s).
6. The wallet freezes for an evaluation-mode L1 and not for a demo run; the demo-run banner shows on other pages.
7. Vercel through both hostnames: latency and no challenge page (the Vercel half of OQ91).