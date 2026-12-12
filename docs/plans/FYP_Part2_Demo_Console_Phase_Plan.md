# FYP Part 2 demo console phase plan

Version 1.5, 9 December 2026. Version 1.5 takes in the B1, B2 and B3 stop reports and rulings, C1's follow-up, I1's stop report (integration on kind, accepted), and the rulings D393 to D399 and D600 to D607. In short:

- Every build package is done and merged; I1 passed on kind and is accepted (D600).
- The `load_started` skew is 0.02 to 0.03 s on kind; no fix (D601).
- The Vercel path needs no cache header and showed no retries; OQ91 is closed (D602).
- No demo-control or `demo-run.sh` image change before E1 (D603); four operating rules for every session (D604).
- After a completed run the console no longer shows the reset's message at idle (D605, a SCREENS erratum and B2 follow-up 1); the debug block shows no key header (D606).
- The wallet runs wallet-services 0.2.2 with contract 0.5.0, the user's own decision (D607).
- Vol 5's IDs continue at 600 when a series runs out (D399).
- Facts from B1, B2, B3 and I1 are recorded in Sections 5 to 13, risks in Section 16, and what E1 checks in Appendix C.

Earlier versions:

- 1.4, 8 Dec: A2, A4 (with its follow-up) and A5 Part 1, A2's pin follow-up, A5's Part 2 conflict list, D376 to D392.
- 1.3, 7 Dec: B0, A3 and C1 reports, and A1's conflict list.
- 1.2: A3's conflict list.
- 1.1: B0's conflict list.
- 1.0, 7 Dec: the build-planning chat.

This plan covers the live demo console: a page in the wallet where the user and both supervisors start a demo run, pick the reactive or proactive arm, inject the fault, and watch failures, the failover and a short report, with the other arm's recorded evaluation run shown alongside. It is for the viva (January 2027) and the video (by 15 Dec 2026), and it goes into the submission (16 Dec 2026).

The decision register wins wherever this plan and the register differ. This work's entries are D360 to D399 and D600 onward in Volume 5 (`claude/FYP_Part2_Decision_Register_Vol5_v1.3.md`).

The work is done when:

1. A demo run of both scenarios on both arms has run end to end on EKS, started from the console through the public hostname, with a report shown beside the results-pack figure. (E1.)
2. The same run works on kind as the fallback, through the same hostname. **Met, 9 Dec (I1, D600).**
3. Evaluation runs would still freeze the wallet: the freeze tests pass, and a missing `mode` freezes. **Met: B1's tests, and I1 step 5 on kind.**
4. Every work package in Section 13 has its stop report accepted. **Met for every build package and I1; E1 remains.**

Out of scope: report prose (the Chapter 4 chat has its own handoff); any change to the evaluation results, the frozen parameter set `eks-cal-1` or the control plane image under tag `p7-score-freeze`; a load balancer; a new evaluation run of any kind.

---

## 1. How to use this file

1. Every chat and Claude Code session on this work reads this plan first. Claude Code reads its own brief second.
2. A copy lives in each repository at `docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md`, committed on its own (`docs: demo console phase plan v<version>`). The Claude.ai project copy is the one chats edit. If two copies differ, the higher version wins.
3. Each work package has its own brief, `claude/CC_Brief_Demo_<package>.md` (or a prompt, `claude/CC_Prompt_Demo_<package>.md`), with a repository copy in `docs/briefs/`. Section 14 lists the common rules every brief carries.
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
| D386 | Live act = first `decision == act` line by `wall_ns` between load start and stop | Measured +0.000 ms against the near placement on `a87c` and `90b8`; I1 the same against the jsonl line |
| D387 | No request waits on the API's startup check; recovery check after any exit other than 0 or 2 | |
| D388 | demo-control on `fyp-control-plane` on kind, instruments node on EKS; A5 takes over three spots in A1's files | |
| D389 | The two recovery-clock milestones and the report's MTTR appear only when `summary`'s MTTR is a number of 0 or more; otherwise MTTR is null and `first_failed_at` is kept only when transfers failed in the window. The live chart is drawn only up to `window_closed` | Held in all five I1 runs |
| D390 | `fault_armed` starts together with `fault_ready`, once the warm-up has 6 non-stale evaluations | |
| D391 | On shutdown the API sends SIGTERM to a running group and waits up to 210 s; pod `terminationGracePeriodSeconds` 280 | |
| D392 | Merge order: A2, A4, then A5 last, after a seam test of A5's parser against A4's golden output | Done; the seam test passed |
| D393 | The demo-run banner belongs to B1; the chip kinds to B3 | Built |
| D394 | Lane attempts never reach `/activity`; the lane is built from `runRequest`, `runCheck` and the `outcome/messages.ts` exports, not from `useMoneyRequest` | D376 point 5 wins over v1.4's "through useMoneyRequest" |
| D395 | X1 and X2 poll through `frontend/src/demo/useDemoQuery.ts`: a direct `useQuery` with `meta { tracksConnection: false }` and no `useFrozen`; the only exemption at `guards.test.ts:55` | |
| D396 | `useDemoQuery.ts` is the only file that may make requests during the read freeze: on line 55 and on `REQUEST_DEFINITIONS` (line 67); B1's checks a to d (`guards.test.ts:136-161`) hold it to X1 and X2, whose path literals no other source file may contain; `client.ts` is a definitions module (X3 to X7) and every importer calls a freeze gate; X7 is frozen; `useLane.ts` is on `FREEZE_CHECKED` | Extends D395 |
| D397 | Mock mode gets seed accounts 998 to 1000 as three rows in `mocks/fixtures.ts`; no second transfer mock in `demoHandlers.ts` | |
| D398 | SCREENS 4.10 erratum ("See the alert below."); B3's extra UI wording accepted in code; the numbers table's caption switches when the injection is known or no run is held; recorded-run overflow dots numbered R1, R2 ... | |
| D399 | When a Volume 5 series (D, OQ, item) runs out, it continues at 600; the writing register stays below 600 | Q6 of the phase 3 handoff |
| D600 | I1 is accepted: the demo console works end to end on kind through the public hostnames and Vercel | Section 13.2, Appendix B |
| D601 | `load_started` stays stamped when `loadgen start` returns; no A4 follow-up | delta +0.020 to +0.033 s on kind; E1 records it on its first run |
| D602 | The Vercel path is kept as built: no rewrite-caching header, no retry handling. OQ91 closed | 20 of 20 MISS; each keyed POST once; median 98 to 100 ms |
| D603 | No demo-control or `demo-run.sh` image change before E1; I1's A4 and A5 requests are deferred | A new image the day before E1 is a larger risk than the findings |
| D604 | Operating rules for every session: no manual `loadgen start` while the console is in use; 60 s after an abort in `preparing` before the next Start; after `tunnel-up.sh`, wait until X1 no longer says "No demo key is configured" before entering the key; `demo-fetch.sh` before anything that replaces the demo-control pod | Section 15 |
| D605 | At idle after a completed run, the console shows the end reason chip and no X1 message; for other end reasons the message stays | SCREENS 4.10 erratum and B2 follow-up 1 |
| D606 | The debug block shows no `X-Demo-Key` line; SCREENS 1.4 item 6 drops "(the block shows `X-Demo-Key: [redacted]`)" | Spec erratum, no code |
| D607 | The wallet runs wallet-services `0.2.2-a0f3b25` (contract 0.5.0, accounts `q` name search), pinned for kind and EKS | The user's own decision, 9 Dec; amends Section 3's "0.2.0 stays deployed" |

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

The Vercel production domain is `https://fyp-predictive-failover-wallet-app.vercel.app`. Generated deployment URLs sit behind Vercel's Standard Protection; always use the production domain.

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
| Experiment Control API, image, chart, RBAC, launcher | Infrastructure, `infra/demo/`, `infra/charts/demo-control/`, `.github/workflows/demo-control-image.yml` | `fyp/demo-control:0.1.0-cdd5304` | `experiment`, or WSL | A5 |
| Ghost export | Infrastructure, `infra/analysis/` | Four JSON files copied to `frontend/public/ghosts/` | Laptop | C1 |

Unchanged: the control plane image and chart, the data layer, Chaos Mesh, Prometheus and Grafana. **Changed on 9 Dec (D607):** the wallet services run `0.2.2-a0f3b25` (index `sha256:1b2b17d5...a7f0`, contract 0.5.0), pinned in `values-local.yaml` and `values-eks.yaml` on the infrastructure `main` (`597a0e9`, `147df61`, `7fba6da`). Its `linux/arm64` image must be confirmed before E1 (Section 16 risk 13).

---

## 4. Contract v0.4.0 (package B0, done)

Additive only. `events.py` and the run ID pattern do not change. Tagged `contract-v0.4.0` on `9ab12cb` in the application repository (`docs/checkpoints/demo-b0.md`).

Contract 0.5.0 (D607, the user's own work on 9 Dec) adds the accounts `q` name search used by wallet-services 0.2.2. The Load Generator and demo-control stay on 0.4.0; I1 ran every step from step 5 on with that mix, with no failure.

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
4. The number guard allows 10 float fields.
5. The services pin was 0.4.0 and the services version 0.2.1 (built, not deployed). Superseded on 9 Dec by 0.2.2 and contract 0.5.0 (D607).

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

## 5. The Experiment Control API (package A5, done)

Parts 1 and 2 are built, accepted and merged (`docs/checkpoints/demo-a5.md`); the image `fyp/demo-control:0.1.0-cdd5304` (index `sha256:9b358db4...994b`) is pinned in both values files. I1 installed it on kind and passed every check (Appendix B).

### 5.1 Where it runs

One Python package, `infra/demo/` (`fyp-demo-control` 0.1.0, uv, Python 3.13), entry point `demo-control`. Dependencies: `wallet-contract` at `contract-v0.4.0` (FastAPI 0.141.1 comes with it), `starlette==1.7.0`, `httpx2==2.13.1`, `uvicorn==0.54.0` (no uvloop), as the Load Generator; dev `pytest 9.1.1`, `ruff 0.17.6`. One setting, `DEMO_TARGET`:

| `DEMO_TARGET` | Where | Cluster access | Load Generator feed | Demo key file | Evidence folder | Bind |
|---|---|---|---|---|---|---|
| `incluster` (default) | Pod `demo-control` in `experiment` | Its ServiceAccount (Section 9) | `http://loadgen.experiment.svc.cluster.local:8080` | `/var/run/demo-key/key` (Secret `demo-key`, data key `key`) | `emptyDir` at `/opt/fyp/docs/evidence/demo`, copied out by `demo-fetch.sh` | 0.0.0.0:8080 |
| `eks` | WSL; `demo-run.sh` through `eks-run.sh` | `EKS_KUBECONFIG` (default `~/.kube/fyp-eks`), which must point at `*.eks.amazonaws.com` | `kubectl port-forward svc/loadgen` on 127.0.0.1:18080, kept alive | `~/.fyp-demo-key` | `docs/evidence/demo/` | 127.0.0.1:8090 |
| `kind` | WSL | `KUBECONFIG`, else `kind get kubeconfig --name fyp` in a private temporary file; an EKS server is refused | Same port-forward | Same file | Same folder | 127.0.0.1:8090 |

Other settings: `FYP_REPO_ROOT` (`/opt/fyp` in the pod), `DEMO_EVIDENCE_ROOT`, `DEMO_RUN_SCRIPT`, `DEMO_PF_PORT`, `FYP_CLUSTER` (passed through to `demo-run.sh`), `DEMO_KEY_FILE`. A bad `DEMO_TARGET`, `FYP_CLUSTER` or port exits 2.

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

1. **The key.** `X-Demo-Key` header, never a URL. Read from its file on every keyed request, stripped, compared with `hmac.compare_digest`. A wrong key is 401 and counts; the fifth wrong key inside 60 s is still a 401, and from then on every keyed route answers 429 for 60 s, a correct key included; then the count restarts. A missing header is 422 and does not count, also during a lockout. No key file, or an empty one: every keyed route 401 "No demo key is configured on the server." (not counted), and the status message says "No demo key is configured, so the controls are refused." Nothing logs a key. **Propagation (I1):** the Secret is mounted `optional: true`, so a new or deleted key reaches the pod at the kubelet's next sync, 1 to 2 min later. Until X1's message changes, a new key typed into the console gets 401s that count toward the lockout (D604).
2. **The arm decides the threshold**: proactive `act` 0.25, reactive `log` 1.0. Only `arm` and `scenario`, each checked against its fixed list, reach the runner.
3. **One run at a time**, by an in-process lock; 1 replica, `strategy: Recreate`. The laptop launcher refuses while the in-cluster API has replicas.
4. **The live cache.** A reader per run, every 1 s while the phase is `warming_up` to `reporting`: `GET <loadgen>/api/loadgen/live` with `after_s` = the highest second held (none before the first good read), timeout 2 s. Seconds merged by `t_s`; samples and totals replaced. A failed read keeps the cache. A feed for another run ID than the script's is ignored. Browsers read the cache, so the Load Generator sees one request a second.
5. **Recovery check (D387).** It starts at startup and nothing waits for it: until it finishes, the phase is `blocked` with "Startup check in progress", and Start answers 503 with that message. It repeats every 30 s while blocked and no run is held. Four checks run together, each script with a 150 s timeout: `netchaos.sh check` (a NetworkChaos in any namespace blocks), `freeze-kill.sh --check patroni-0|1|2` (exit 0 and `CHECK: PASS`; any `CHECK: FAIL` blocks, frozen or not), L1 `state` idle (any other state blocks, whatever its `mode`), and `cp-ctl.sh status` (`http_status` 200 and `body.armed` false). The message is "Blocked: " plus one entry per finding. After any `demo-run.sh` exit other than 0 or 2, one recovery check runs before the phase leaves the run; a finding gives `blocked`, else `idle`; the lock is released after it. The API never thaws or deletes anything.
   - **Measured on kind (I1):** the startup check ends 0.4 to 0.5 s after the process starts, before the readiness probe lets traffic in, so "Startup check in progress" is never seen on kind. A staged NetworkChaos blocked 2.4 s after a restart and cleared 14.3 s after deletion (the next 30 s recheck); L1 running blocked and cleared 13.7 s after the load ended.
   - **On EKS:** in the pod, the checks use the ServiceAccount and no AWS call, so the 20 to 70 s figure (laptop `eks` mode, through `eks-run.sh` and `lab_guard`, 10 AWS API calls per round) does not apply. E1 measures it. Until Chaos Mesh is installed (bootstrap step 15), `netchaos.sh check` fails and the API stays blocked, then clears within 30 s.
   - **Known gap (item 161):** the check does not run while the API is idle. An evaluation-mode load started by hand while the API is idle leaves X1 idle, and a Start would be accepted, run the gate and `db-reset.sh` under that load, and then fail at `loadgen start` (I1 probe 2). Handled by D604 (no manual `loadgen start` while the console is in use), not by code (D603).
6. **Shutdown (D391).** On the lifespan's end, SIGTERM to a running group and wait up to 210 s; never SIGKILL. uvicorn's graceful timeout is 40 s; the pod's `terminationGracePeriodSeconds` is 280. A helm upgrade during a run can therefore take about 4.7 min.
7. **What X1 holds after a run.** `run_id`, `milestones`, `arm`, `scenario`, `end_reason`, `message`, `report`, `theta` and `fault_deadline` stay until the next Start is accepted (`runner.py:209-211`); in `blocked`, X1 shows the block message instead of `message` (`:148`). Confirmed by I1. Replacing the pod drops all of it: a new pod starts with `run_id` null, and the run folders in its `emptyDir` are gone (D604).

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
   - `{"type": "run_id", "run_id": "r-..."}`: sent in `warming_up` as soon as `loadgen start` returns, after the earlier phase lines; also written as `run_id=` in `<run_dir>/demo-run.state`.
   - `{"type": "phase", "phase": "<preparing..resetting>", "at": "<iso>", "message": "..."}`. The API owns `idle` and `blocked`.
   - `{"type": "milestone", "kind": "<MilestoneKind>", "at": "<iso>"}`. The script sends 10 of the 11 kinds, never `fault_injected`. A kind may be sent twice; the later replaces the earlier (`promotion`: first from `/cluster`, then from `patronictl history`).
   - `{"type": "injection", "at": "<iso>"}`: the netem-seen stamp. The API records `fault_injected` at it and computes every `t_inj_s = round(at - injection, 3)` from it.
   - `{"type": "report", "report": {<DemoReport>}}`: must validate as `DemoReport`.
   - `{"type": "error", "message": "..."}`: becomes `message`; does not end the run.
   - Anything else: one warning in the API log and `demo-control: ignored stdout line: <line>` in the run's log; the run goes on. I1: none in 13 runs.
2. **Inject.** `fault_armed` and `fault_ready` come together (D390). `fault_deadline` = the `fault_ready` milestone's `at` + 180 s. The fault route creates `<run_dir>/inject` once (`O_CREAT|O_EXCL`). The script polls every 0.2 s and checks once more at the deadline before declaring the timeout (exit 3, message "aborted: Inject fault not pressed within 180 s"; I1 8c: the abort came at `fault_ready` + 180.152 s).
3. **Abort.** The API sends SIGTERM to the process group; `message` becomes "Abort requested; the run is stopping and resetting." until the script sends another. An early trap covers the time before `preparing`. The full trap ignores later signals and runs every step whatever any one returns: wait for a background apply or result read; `loadgen stop`; delete this run's NetworkChaos, `netchaos.sh check`, then delete only `data/demo-delay-*`; `cp-ctl.sh disarm`, `config log 1.0` and a readback; settle the issuer (poll `--result` every 5 s until `exit_code=` if a watch-freeze started after an apply began); the reset. It never thaws. **After injection on `slow-then-crash`, the issuer still freezes and kills the target**: an abort then is not an undo (item 163). Abort is refused while the script reports `resetting`. **Known gap (item 162):** an abort while `db-reset.sh` runs ends the script, but the `db-reset` Job it created runs on (I1: 2.4 s past idle on kind); D604's 60 s wait covers it.
4. **Exit codes.** 0 completed; 1 error; 2 gate failed; 3 aborted (SIGTERM, SIGINT or the fault timeout). Any other code, or death by a signal, is `error`, with the exit in `message`.
5. **Safety limits if the API or the script dies.** The load starts with `--seconds 420`; the NetworkChaos has its normal `duration` (180 s or 120 s); the kill runs inside `chaos-daemon`. SIGPIPE is ignored, so a dead API does not stop the run, its cleanup or its reset.

---

## 6. A demo run (package A4, done)

`infra/scripts/experiment/demo-run.sh` calls the six leaf scripts (`cp-ctl.sh`, `netchaos.sh`, `freeze-kill.sh`, `switchover.sh`, `pre-run-gate.sh`, `db-reset.sh`) and `experiment/lib/scenario.py`. Stop report `docs/checkpoints/demo-a4.md` with its follow-up.

| Step | Phase | What | EKS time (estimate) | Kind time (I1) |
|---|---|---|---|---|
| 1 | `preparing` | Gate 1.1 to 1.3; the designated leader; switchback if needed, then the gate again; the quiet window; `db-reset.sh`; `pre-run-gate.sh`; `cp-ctl.sh config` for the arm and a readback | 60 to 120 s, plus up to 60 s of quiet after a switchback | 8.4 to 11.8 s (77.9 s with a switchback and 57.4 s of quiet) |
| 2 | `warming_up` | `loadgen start --mode demo --seconds 420 --rate 50 --seed 20261105 --scenario steady`; `run_id` line; arm the control plane; `load_started`; poll `cp-ctl.sh status` until 6 non-stale evaluations, at most 90 s | 35 to 45 s, at most 90 s | 35.5 to 42.5 s |
| 3 | `fault_armed` | Begins with `fault_ready` (D390); poll `<dir>/inject` every 0.2 s up to `--fault-timeout-s` | as long as the presenter talks, up to 180 s | |
| 4 | `observing` | `fault_pressed`; start the issuer and require `WATCH-FREEZE: OK` or `WATCH: OK` before anything is applied (D385); `netchaos.sh apply`; `injection`; poll `/cluster` every second and send `promotion` when another leader shows | about 8.5 to 11 s from the press to injection, then 83.041 s | press to injection 0.8 to 1.1 s |
| 5 | `reporting` | `window_closed`; `loadgen stop`, `load_stopped`; drain wait; NetworkChaos delete and check; disarm and `log` 1.0; issuer result; `cp-ctl.sh fetch` and the act line (D386); `patronictl history`; `loadgen summary`; the D389 rule; `report` | 15 to 75 s | 6.5 to 8.9 s; `window_closed` to `load_stopped` 0.42 to 0.51 s; drain 0.37 to 0.45 s |
| 6 | `resetting` | The killed member Ready and streaming; the cluster healthy; switchback to the designated leader; 60 s of quiet; exit 0 | 75 to 100 s (`slow-then-crash`); 60 to 75 s otherwise | 60.5 to 76.6 s |

Start to report is about 5 to 6.5 min on EKS (estimate); with the reset, 7 to 8.5 min. On kind (I1): Start to idle 211 to 220 s, 282 s with a switchback. The "EKS time" column is from the infrastructure context pass, which measured laptop-mode execs (`aws eks get-token` per call); from the pod, E1 measures the real figures.

Rules:

1. **Designated leader.** `--designated` if given; else, on EKS, the member on a us-east-1b node (zone label); else `patroni-0`.
2. **From injection to injection + 83.041 s the run is the evaluation scenario**: 5 ms on all of the target's egress, the freeze at netem-seen + 45 s, the kill ttl + 10 after the confirmed freeze, threshold 0.25 for the proactive arm, rate 50 and seed 20261105.
3. **Outcome (D300).** The first `patronictl history` row in [injection, injection + 83.041 s] with a new leader: `failover` (`slow-then-crash`) or `false_failover` (`slow-recovers`); none: `no_failover`.
4. **Folder (D384).** Everything is written in `--dir`. Nothing goes to `docs/evidence/matrix/` or `runs/`. The script exports `EV_TAG=demo` and `EV_DIR_NAME=demo/<folder>`.
5. **Laptop on EKS.** `mkdir -p docs/evidence/demo/<folder>` then `infra/scripts/eks-run.sh experiment/demo-run.sh --arm ... --scenario ... --dir "$PWD/docs/evidence/demo/<folder>"`.
6. **Target (D383).** `FYP_TARGET` required; in `incluster`, `FYP_CLUSTER=kind|eks` required. The cluster picks the values file and the expected parameter set: `eks-cal-1` from `values-eks.yaml`, `kind-placeholder-3` from `values-local.yaml`.
7. **Quiet state.** `<dir>/demo-run.state`, seeded from the newest sibling's. No gate retry: a failed gate, switchback, `db-reset.sh` or `pre-run-gate.sh` exits 2.
8. **Act (D386).** The first `control-plane.jsonl` line with `decision == "act"` and `wall_ns` in [load start, load stop], timed at `wall_ns`. I1: equal to the jsonl line to the millisecond on both proactive runs.
9. **The recovery clock (D389).** Held in all five I1 runs.
10. **Abort never thaws** (Section 5.3 item 3).
11. **`load_started` (D601).** Stamped when `kubectl exec ... loadgen start` returns (`LOAD_UP_NS`, line 549; sent at line 558). Against the manifest's `clocks.start.wall` it is +0.020 to +0.033 s on kind, even when the exec took 2.2 s: the exec's cost lies before the load starts. No fix.
12. **The reset's message** at idle reads "killed member back, switchback to patroni-0, 60 s of quiet" after every completed run, also where neither happened. The page hides it after a completed run (D605); the text in the script waits for a later image (D603).

Tests: `infra/scripts/tests/demo-run/run.sh`, 83 cases offline (85 with `FYP_EVIDENCE`). Six golden output files in `tests/demo-run/golden/`.

---

## 7. Load Generator 0.3.0 (package A2, done)

Merged; image `fyp/loadgen:0.3.0-5b820a3`, index digest `sha256:86dd4f34...45ac1` (amd64 and arm64), pinned in `infra/charts/loadgen/values-local.yaml` and `values-eks.yaml`. Kind runs it since I1 (release revision 2); EKS runs it from E1's bootstrap. The chart's version label still reads `loadgen-0.2.0` (Chart.yaml not bumped); cosmetic.

1. **`mode`.** `StartRequest.mode` defaults to `evaluation`; L1 returns it while a run is active and null while idle. `/healthz` returns `{"status": "ok", "version": "0.3.0"}`. `loadgen self-check` reports `wallet_contract` 0.4.0.
2. **Live feed.** `GET http://loadgen.experiment.svc.cluster.local:8080/api/loadgen/live?after_s=<int>`, any cluster client, not exposed through Traefik. 404 `DEMO_NOT_RUNNING` unless the active run is a demo run. Buckets keyed by `(done_mono_ns - schedule_start_mono_ns) // 1e9`.
3. **`summary`.** `loadgen summary --run <run_id> --from <iso> --promotion <iso|none>`; prints one JSON line with `placement` (`near` or `anchor`) and `placement_gap_ms`. **Measured on kind (I1):** 0.22 to 0.28 s and about 33 MiB peak RSS for 5,800 to 6,400 rows (a re-run while idle); the pod's whole-life peak 93.8 MiB against its 512 MiB limit.
4. **`t_s`** is seconds since `manifest.clocks.schedule_start_mono_ns` on loadgen-0's monotonic clock. **On kind the node's wall clock gains 6 to 8 % on its monotonic clock** (I1: 7.2 to 9.4 s over 115 to 127 s), so live seconds and wall-time milestones drift apart by 2 to 8 s by injection, and `placement_gap_ms` reaches 2,050 to 8,248 ms. The report's numbers use the near method and are unaffected. On EKS A2 measured a gap of -0.001 ms. Item 160.
5. **Pins.** Tests 58 passed and 2 skipped offline, 60 with `FYP_EVIDENCE`.

---

## 8. In-cluster mode for the shared scripts (package A3, done)

Built on `main` (`16472b9`, `3a2a9b8`; stop report `docs/checkpoints/demo-a3.md`, RBAC inventory in its Section 6, `abaf0c5`).

1. **`infra/scripts/lib/target.sh`**, sourced by the six scripts only when `FYP_TARGET=incluster`. `fyp_incluster_check` accepts only when `KUBERNETES_SERVICE_HOST` is set, `KUBECONFIG` is unset or empty, and `$HOME/.kube/config` does not exist.
2. In `incluster` mode the six scripts skip the kind kubeconfig fallback, never read `kubectl config`, skip the EKS endpoint check, and create NetworkChaos with `--validate=false`.
3. `REPO_ROOT` comes from `FYP_REPO_ROOT` when set; `git` is then not needed.
4. In `incluster` mode `cp-ctl.sh fetch` needs an explicit destination, and `netchaos.sh apply` and `delete` need `EV_TAG` and `EV_DIR_NAME`.
5. Not in-cluster capable: `scenario-run.sh`, `loadgen-run.sh`, `gate-snapshot.sh`, `routing-check.sh`, `wallet-check.sh` and every script other than the six.
6. Files the six read: the six, `lib/target.sh`, `lib/copy_out.py`. Executables: bash, kubectl, jq, python3, coreutils, sed, grep, awk.

---

## 9. Permissions, image and chart for the in-cluster API (package A5, done)

ServiceAccount `demo-control` in `experiment`, token mounted only in this pod. Rules as built (`demo-a5.md`); the table below is the plan's starting point.

| Kind | Namespace | API group | Resource | Verbs | Names |
|---|---|---|---|---|---|
| Role | `data` | "" | pods | get, list | |
| Role | `data` | "" | pods/exec | create, get | patroni-0, patroni-1, patroni-2 |
| Role | `data` | "" | pods/proxy | get | |
| Role | `data` | chaos-mesh.org | networkchaos | create, get, list, delete | |
| Role | `experiment` | "" | pods | get | |
| Role | `experiment` | "" | pods/exec | create, get | loadgen-0, control-plane-0 |
| Role | `chaos-mesh` | "" | pods | get, list | |
| Role | `chaos-mesh` | "" | pods/exec | create, get | |
| Role | `wallet` | batch | cronjobs | get | db-reset |
| Role | `wallet` | batch | jobs | create, get, list, delete | |
| Role | `wallet` | "" | pods, pods/log | get, list | |
| ClusterRole | cluster | "" | nodes | get | |
| ClusterRole | cluster | chaos-mesh.org | networkchaos | list | |

No Secrets, no cluster-wide pod access. `infra/scripts/rbac-check-demo.sh kind`: **PASS on kind (I1), 76 rows, 33 allowed and 43 refused.**

**Limitation for the write-up (item 152).** Exec into `chaos-daemon` is root on the nodes, and exec into Patroni is superuser on the database. What keeps the internet-facing API safe is the closed menu, the key with its rate limit, one run at a time, and the tunnel existing only during a session.

### 9.1 The image

`fyp/demo-control:0.1.0-cdd5304`, built from the repository root with `-f infra/demo/Dockerfile` and an allow-list `infra/demo/Dockerfile.dockerignore`. Python 3.13 slim base; kubectl v1.36.4 pinned per architecture; `jq`, `bash`, coreutils; uid 10001. Self-check on kind (I1): ok, wallet_contract 0.4.0, 14 files checked, none missing, no tools missing, no kubeconfig. CI `.github/workflows/demo-control-image.yml`, linux/amd64 and linux/arm64.

### 9.2 The chart

`infra/charts/demo-control/`: Deployment (1 replica, `Recreate`, `terminationGracePeriodSeconds: 280`, readiness and liveness on `/healthz`), Service port 8080, ServiceAccount, Roles, RoleBindings, ClusterRole, ClusterRoleBinding, `emptyDir` at `/opt/fyp/docs/evidence/demo`, the Secret `demo-key` mounted at `/var/run/demo-key/` with `optional: true`.

1. **Placement (D388).** kind: `fyp-control-plane` with its toleration. EKS: the instruments node with its toleration.
2. **`FYP_CLUSTER`** per values file: `kind` in `values-local.yaml`, `eks` in `values-eks.yaml`.
3. **Install.** Step 14 of 20 in `bootstrap-eks.sh` and step 14 of 15 in `bootstrap-local.sh`, after the Load Generator. On kind I1 ran step 14's three commands (namespace apply, `helm install`, rollout status): 12.8 s to Ready.
4. **`check-eks-values.sh`** holds the demo-control entry (role instruments, namespace `experiment`).
5. **Chaos Mesh order on EKS.** Step 14 comes before Chaos Mesh (step 15); the API stays blocked ("NetworkChaos check failed") until Chaos Mesh is up, then clears within 30 s.

---

## 10. Reaching the cluster (package A1, done)

### 10.1 Traefik on EKS

`infra/ingress/traefik-values-eks.yaml`: kind's image pin and `versionOverride`; no `hostPort`; the workload node with its toleration; `ClusterIP`. Step 9 of `bootstrap-eks.sh` installs it with `--skip-crds --disable-openapi-validation` (D222).

### 10.2 The tunnel

1. One remotely managed tunnel, `fyp-cluster`, with `fyp-api.shawncloud.dev` to `http://traefik.ingress.svc.cluster.local:80` and `fyp-control.shawncloud.dev` to `http://demo-control.experiment.svc.cluster.local:8080`. Token in `~/.fyp-tunnel-token` (mode 600).
2. Chart `infra/charts/tunnel/`: Deployment `tunnel` in `ingress`, `cloudflared` 2026.12.0 pinned by index digest `sha256:cfe98613e211b393c5dd7dfd7adc4d302a16d87d7601b5f193edf343cc1e0254` (amd64 and arm64).
3. `tunnel-up.sh kind|eks` creates the Secrets `tunnel-token` and `demo-key` from the two files (mode 600), installs the chart and waits for a registered connection. It refuses if the other cluster has a `tunnel` Deployment, and if the other cluster cannot be reached within 10 s unless given `--other-unreachable-ok`. It refuses an existing release, so a new key means `tunnel-down.sh` then `tunnel-up.sh`. The user runs it.
4. `demo-key.sh new` writes a fresh key to `~/.fyp-demo-key` (mode 600) and prints it once. The user runs it.
5. Checked on kind: 7 Dec (A1), 10 of 10 to `fyp-api` at a median of 100 ms; 9 Dec (I1), from WSL, `fyp-api` median 144 ms (max 178), `fyp-control` median 115 ms (max 153), all JSON, no challenge page. While demo-control has no pod, `fyp-control` answers Cloudflare 502; after `tunnel-down.sh`, 530.
6. Bring the tunnel up before any wallet check: the wallet on Vercel reaches nothing without it (I1 deviation 1).

### 10.3 Laptop mode for the Control API

A second tunnel, `fyp-laptop`, carries `fyp-control.shawncloud.dev` to `http://localhost:8090`; its token is in `~/.fyp-laptop-tunnel-token` (mode 600). Switching modes is a dashboard change. `demo-control-local.sh kind|eks` starts the API with `DEMO_TARGET` on 127.0.0.1:8090 and `cloudflared` beside it. It refuses without `cloudflared` installed in WSL, without either file, or while `deploy/demo-control` in the target cluster has more than 0 replicas. Not exercised in I1.

### 10.4 Cloudflare settings

Bot Fight Mode and challenges off for `fyp-api` and `fyp-control` (a WAF skip rule for the two hostnames). Cloudflare does not cache JSON by default (`cf-cache-status: DYNAMIC` in I1); leave it so.

---

## 11. The wallet (packages B1, B2, B3, done)

### 11.1 Spec changes (done)

Applied to `frontend/SCREENS.md` and `frontend/DESIGN.md` on `demo/spec` (`4fc37c3`, with a follow-up commit) from `claude/Spec_Change_Demo_Console.md` v0.2. Errata the user commits on `main` (Claude Code never edits these files):

1. SCREENS 4.10, the Start reason line: "See the alert below." (D398).
2. SCREENS 4.10 item 3, the idle bullet: X1's message follows the end reason chip unless the end reason is `completed` (D605).
3. SCREENS 1.4 item 6: drop "(the block shows `X-Demo-Key: [redacted]`)" (D606).

### 11.2 The freeze and the banner (B1)

1. The decision stays in `RunStatusProvider`: `running` means "an evaluation run is in progress" (state `running` and `mode` not exactly `"demo"`), and `demoRunning` covers demo runs.
2. The five existing freeze tests stay; six new ones, with a mock scenario `demo-active`.
3. The console's two polls go through `frontend/src/demo/useDemoQuery.ts`, the only file allowed to make requests during the read freeze (D395, D396).
4. The demo-run banner (`components/failover/DemoRunBanner.tsx`, D393) on every page except `/demo`. **I1:** shown on `/status` during a demo run, with no run-lock banner and nothing paused; gone after the run without a reload. During an evaluation-mode load, `/send` showed the run-lock banner and paused reads, and refetched after it.
5. `frontend/src/demo/accounts.ts`: 998 `fd2fc20f-ac9a-5319-9f2a-4b1d98c9ad61`, 999 `7325bf74-031f-50d2-bace-c613bb68203f`, 1000 `584ec786-7bec-5d9a-8f43-9d79694ad5b6`.

### 11.3 Vercel (B1)

`frontend/vercel.json` (the project root is `frontend`), Node 24:

```json
{
  "rewrites": [
    { "source": "/api/demo/:path*", "destination": "https://fyp-control.shawncloud.dev/api/demo/:path*" },
    { "source": "/api/:path*", "destination": "https://fyp-api.shawncloud.dev/api/:path*" },
    { "source": "/(.*)", "destination": "/index.html" }
  ]
}
```

The order matters: `/api/demo/*` comes before `/api/*`. **I1 (D602):** through Vercel, `/api/loadgen/status` median 98 ms (max 146) and `/api/demo/status` median 100 ms (max 374), all JSON, no challenge page (OQ91 closed). 20 of 20 answers `x-vercel-cache: MISS`, `cache-control: public, max-age=0, must-revalidate`, no `age`, `checked_at` new each time: no rewrite-caching header is needed. Every keyed POST arrived once. The page and the four ghost files are served from the production domain with their sha256 intact. If an `x-vercel-cache: HIT` is ever seen on `/api/*`, add `{"source": "/api/:path*", "headers": [{"key": "x-vercel-enable-rewrite-caching", "value": "0"}]}` under `headers`.

### 11.4 The console (B2)

`/demo`, inside the shell next to `/status`, no `RequireAccount`, as SCREENS 4.10 and DESIGN 10.8 say. Layout in `frontend/src/demo/`:

- `client.ts` (X3 to X7 and `ghostQuery`; the key is a header parameter on each X3 to X6 call, no middleware), `useDemoQuery.ts` (X1 and X2), `polls.ts` (pure merge state);
- `ControlsCard.tsx`, `KeyField.tsx`, `PhaseCard.tsx`, `LiveChartCard.tsx`, `useGhostRun.ts`, `LaneCard.tsx`, `useLane.ts`, `ReportCard.tsx`, `report.ts` (`FIGURE_ROW`, matching C1's labels).

Facts the console handles:

1. The three POSTs answer 202 with `DemoStatus`; it shows at once (D377). Error codes `DEMO_*` as inline alerts. I1: 409 "Another run is in progress. Wait for it to finish."; 429 "Too many wrong keys"; "Key accepted".
2. Phase lines can arrive before a run ID; `run_id` is null in `preparing`.
3. The live poll omits `after_s` until it holds a second; `totals.t_s = -1` means no second has closed. Live is 404 outside `warming_up` to `reporting`: the run's seconds stay in the page.
4. Between `fault_pressed` and `injection`, the page shows that the fault is being applied (about 1 s on kind; E1 measures EKS).
5. A milestone kind can arrive twice (`promotion`); the status holds the latest. Milestones read in `reporting` (act, the freeze, the report's two) are placed by their own times; on kind the last ones are first seen in `resetting`.
6. `report` can have `mttr_estimate_s` null and `first_failed_at` null (D389).
7. If the status poll fails, the page shows "Lost contact with the control API" and keeps the last state (I1 step 9b).
8. The lane uses `runRequest`, `runCheck` and the `outcome/messages.ts` exports, never `useMoneyRequest` (D394).
9. Mock mode: `npm run dev:mock`, key `demo`, compressed phases; seed accounts 998 to 1000 as three rows in `mocks/fixtures.ts` (D397). Dev against a real API: `npm run dev` in `frontend/` with the server-only `WALLET_DEMO_TARGET`.
10. **Idle after a completed run (D605):** the end reason chip and the report; no X1 message. For aborted, gate-failed and error runs the message stays. B2 follow-up 1 (`demo/b2-f1`).
11. **The debug block** shows no key header (D606).

### 11.5 Components (B3)

`frontend/src/components/demo/`: `LiveChart` (inline SVG, semantic tokens only), `GhostOverlay`, `MilestoneMarkers`, `RecentRequestsTable`, the chip kinds (D393), and `testGhosts.ts` (a helper used only by tests). The four ghost files are in `frontend/public/ghosts/` (Section 12).

1. The live curve is drawn only up to `window_closed` (D389).
2. In recorded runs, `first_failed_write` red bars can precede the marker by about 2 s (`038d`).
3. `run_figures` are unrounded; format in the UI. `pack_figures` labels read alone, with their statistic and n.
4. The numbers table's caption switches when the injection is known or no run is held; recorded-run overflow dots are numbered R1, R2 ... with their own note (D398).
5. `MILESTONE_SHORT_LABEL`: Load on, Ready, Pressed, Fault, Acted, Frozen, Promoted, First fail, First ack, Window end, Load off.
6. Live seconds are placed with `load_started.at - fault_injected.at` (D601). **On kind** the live failure bars sit 2 to 8 s left of their own markers because of the node clock (Section 7 item 4, item 160); on EKS this is not expected.

---

## 12. The recorded runs (package C1, done)

`fyp-analysis ghost <run_dir> --ghost-id <scenario>-<arm> --out <file>` writes one `GhostRun` as JSON (`docs/checkpoints/demo-c1.md`, with its detection-label follow-up). The files, as served from `frontend/public/ghosts/`:

| File | Run | Bytes | sha256 |
|---|---|---|---|
| `slow-then-crash-reactive.json` | `038d` | 13313 | `47856458c561276fd60c826cd3557a97f334d4f4e812c19ed2e205c31f717648` |
| `slow-then-crash-proactive.json` | `a87c` | 13938 | `6c9d3bd9568f5238ad5f8baf816a0e779eb4c2c4b809a9de81a6cefe072a12a8` |
| `slow-recovers-proactive.json` | `90b8` | 13516 | `0428e28f8caa5c5d53db8fc3dfd1289d7dc03ee6bd78d9a8b4ce158bb2ada42e` |
| `slow-recovers-reactive.json` | `ee8a` | 12343 | `e51317aefdde6a03239b4cce888bce1617a66a58c61fa7ecacb81dae4205b018` |

| Milestone | `038d` (reactive `slow-then-crash`) | `a87c` (proactive `slow-then-crash`) | `90b8` (proactive `slow-recovers`) | `ee8a` (reactive `slow-recovers`) |
|---|---|---|---|---|
| act | none | +14.290 | +21.344 | none |
| first failed write | +48.684 | +16.435 | +23.465 | none |
| promotion | +66.579 | +17.810 | +24.797 | none |
| first ack after promotion | +67.961 | +19.520 | +26.511 | none |
| primary frozen | +45.004 (primary) | +45.003 (a replica by then) | none | none |

---

## 13. Work packages

### 13.1 Dependencies

```
B0, spec, A1, A2, A3, A4, A5, C1, B1, B2, B3 (all done)  --> I1 on kind (accepted, D600) --> E1 on EKS
SCREENS errata (user)  --> B2 follow-up 1 (idle message)  --> Vercel redeploy (not a blocker for E1)
```

### 13.2 Packages

| Package | Repository | Scope (plan section) | Status, 9 Dec |
|---|---|---|---|
| B0 | Application | Contract v0.4.0 (4) | Done |
| Spec | Application | SCREENS and DESIGN changes (11.1) | Done; errata 1 to 3 committed by the user |
| B1 | Application | Freeze change, banner, guard exemptions, `demo-active` mock, `vercel.json`, seed accounts (11.2, 11.3) | Done, merged |
| B2 | Application | `/demo` page (11.4) | Done, merged (`be55d7d`, `demo-b2/22`); follow-up 1 (D605), brief `claude/CC_Brief_Demo_B2_FollowUp1.md` |
| B3 | Application | Chart components, chips, ghost files (11.5) | Done, merged (`a052b2f`, `demo-b3/11`) |
| A1 | Infrastructure | Traefik on EKS, tunnel (10) | Done, merged |
| A2 | Infrastructure | Load Generator 0.3.0 (7) | Done, merged and pinned |
| A3 | Infrastructure | In-cluster mode (8) | Done |
| A4 | Infrastructure | `demo-run.sh` (5.3, 6) | Done, merged. I1 requests A4-1 and A4-2 deferred (D603, D605) |
| A5 | Infrastructure | Control API (5), image, CI, chart, RBAC, launcher, fetch (9, 10.3) | Done, merged and pinned. I1 requests A5-1 to A5-3 deferred or noted (D603, D604) |
| C1 | Infrastructure | Ghost export (12) | Done, with its follow-up |
| I1 | Infrastructure, with the user | Integration on kind (Appendix B) | Accepted, 9 Dec (D600). Report `docs/checkpoints/demo-i1.md` on `demo/i1`, merge by the user |
| E1 | Infrastructure, with the user | EKS session: four demo runs, a video take (Appendix C) | 10 Dec, prompt `claude/CC_Prompt_Demo_E1.md` |

### 13.3 Worktrees, branches and file ownership

Each package works in its own worktree: `../fyp-predictive-failover-<package>` on branch `demo/<package>` in WSL, or `D:\Projects\FYP\wallet-app-<package>` on branch `demo/<package>` on Windows (D379). A follow-up to a merged package uses a new branch, `demo/<package>-f<n>`, and continues the package's commit numbering. A package changes only the files it owns:

| Package | Owns |
|---|---|
| B0 | `contract/**`, the services pin files, `frontend/src/api/schema.d.ts`, `frontend/src/lib/api.ts` (`ERROR_CODES` only), one index row in `docs/dev-notes/IMPLEMENTATION_NOTES.md` |
| B1 | `frontend/src/app/runStatus.tsx` and `runStatus.test.tsx`, `frontend/src/test/guards.test.ts`, `frontend/src/mocks/handlers.ts`, `frontend/src/mocks/scenarios.ts` and `scenarios.test.ts`, `frontend/vercel.json` (replaces the root `vercel.json`), `frontend/src/demo/accounts.ts`, `frontend/src/components/failover/DemoRunBanner.tsx` and its test with its one insertion point in the shell, `dev/DevToolbar.test.tsx:6,11` (the count of nine scenarios) |
| B2 | `frontend/src/pages/DemoPage*`, `frontend/src/demo/**` (except `accounts.ts`), `frontend/src/mocks/demoHandlers.ts`, `frontend/src/routes.tsx`, `frontend/src/app/MainNav.tsx`; also `mocks/browser.ts` lines 3 and 9, `vite.proxy.ts` with its test, `vite.config.ts` lines 4, 12, 16 and 18 with `vite.config.test.ts`, `StatusPage.tsx:86` and `StatusPage.test.tsx:22`, three rows in `mocks/fixtures.ts` |
| B3 | `frontend/src/components/demo/**` (chip kinds and `testGhosts.ts` included), `frontend/public/ghosts/**` |
| A1 | `infra/ingress/**`, `infra/charts/tunnel/**`, `infra/scripts/tunnel-*.sh`, `infra/scripts/demo-key.sh`, the two bootstrap scripts and `check-eks-values.sh` except the spots below, `infra/scripts/tests/tunnel/**` |
| A2 | `infra/loadgen/**`, `.github/workflows/loadgen-image.yml`, the Load Generator's pins in `infra/charts/loadgen/values-*.yaml` |
| A3 | `infra/scripts/lib/target.sh`, the six scripts, `infra/scripts/tests/incluster/**` |
| A4 | `infra/scripts/experiment/demo-run.sh`, `infra/scripts/tests/demo-run/**`, its `ALLOWED` entry and header line in `infra/scripts/eks-run.sh` |
| A5 | `infra/demo/**`, `infra/charts/demo-control/**`, `.github/workflows/demo-control-image.yml`, `infra/scripts/demo-control-local.sh`, `infra/scripts/demo-fetch.sh`, `infra/scripts/rbac-check-demo.sh`, `pin-image.sh`'s table; and (D388) the demo-control entry and the "seven" in `check-eks-values.sh`, and the two `PLACEHOLDER for package A5` blocks in the bootstrap scripts |
| C1 | `infra/analysis/**` |
| I1, E1 | Their stop report and its implementation-notes entry only; scratch in `/tmp/<package>/` |

### 13.4 The kind lock

I1 held it and released it on 9 Dec. Kind stays running as E1's fallback, with demo-control and Load Generator 0.3.0 installed and idle. From now on only one session at a time touches kind, and only with the user's say-so; E1 does not touch kind (the user's `tunnel-up.sh eks` only checks that kind has no `tunnel` release). I1 recorded one exception: another session upgraded the wallet release on kind during I1, at the user's request.

### 13.5 Calendar

| Date | Work |
|---|---|
| 7 Dec | Plan v1.0 to v1.3; B0, A3 and C1 done; A1 done; spec change drafted; briefs A2, A4, A5 |
| 8 Dec | A2 done and pinned; A4 accepted; A5 merged; plan v1.4; briefs B1, B3, B2; B1, B3 accepted |
| 9 Dec | B2 accepted and merged; the Vercel project; I1 on kind, accepted; plan v1.5, register v1.3; B2 follow-up 1 |
| 10 Dec | E1 on EKS: bootstrap, demo check, four runs, a first video take |
| 11 Dec | Buffer, or a second EKS session for the video |
| 12 to 15 Dec | Video, no later than 15 Dec; Chapter 4 extension in its own chat |
| 16 Dec | Submission |

---

## 14. Rules every brief carries

1. The Docker rule (D236, step 1 as amended by D273), quoted in full; wait for the user to start Docker Desktop and never use another Docker engine.
2. Work only in the package's worktree and owned files (13.3). `git worktree list` at the start of every session.
3. Commits `demo-<package>/N: <what>`, named paths only, never `git add -A`. Annotated tags only where the brief says. No push, no merge, no rebase, including bringing `main` into the package's branch: when a package needs newer `main`, it stops and asks the user.
4. No `terraform`, `eks-up.sh`, `eks-down.sh`, AWS call, Cloudflare call or Vercel call. Never print a token or a key. (E1's prompt narrows this for its EKS access through the repository's wrappers.)
5. Respect the kind lock (13.4).
6. Plain ASCII in reports. Claude Code never writes report prose.
7. In the application repository: Node 24 through `fnm use 24`; spec files are read-only; a new dependency needs its log entry first; no chart library (inline SVG); no raw hex, no `dark:`, no `Number(`.
8. Stop reports go in `docs/checkpoints/demo-<package>.md`, with "Facts for the next package" and "Requests to other packages".
9. Dev notes: application B1 CC-140 to CC-149, B3 CC-150 to CC-159, B2 CC-160 to CC-179, each in its own `docs/dev-notes/demo-<package>.md`. The infrastructure repository's append-only `docs/implementation-notes.md` gets one entry per stop-report commit, headed `## YYYY-MM-DD · DEMO-<package> · <phase>`, committed together with the stop report.
10. No script reads a terminal (`/dev/tty`, `read` from stdin for a confirmation). A choice a script cannot make alone is a flag.

---

## 15. Session checklist (kind or EKS)

1. `demo-key.sh new`; share the key with the people who will press buttons.
2. Make sure the other cluster has no `tunnel` release.
3. Bootstrap (EKS: `eks-up.sh`, then `bootstrap-eks.sh`). Check that step 14 did not print "SKIPPED" for demo-control, and that the Load Generator runs `0.3.0-5b820a3` (on an existing kind cluster both are already in place since I1).
4. `tunnel-up.sh kind|eks` (on kind, usually with `--other-unreachable-ok`). Bring the tunnel up before any wallet check. Open `https://fyp-api.shawncloud.dev/api/loadgen/status` and `https://fyp-control.shawncloud.dev/api/demo/status`. On EKS the status may show "Startup check in progress" or "NetworkChaos check failed" until Chaos Mesh is up; then `idle`.
5. **Wait for the key to reach the pod (D604):** until X1's message stops saying "No demo key is configured", do not type the key; a 401 then counts toward the lockout. Usually 1 to 2 min after `tunnel-up.sh`.
6. Open `https://fyp-predictive-failover-wallet-app.vercel.app/demo` (the production domain), check the key, run `slow-recovers` reactive first (cheapest), then the others.
7. **During the session (D604):** never run `loadgen start` by hand while the console is in use; after an abort in `preparing`, wait 60 s before the next Start; run `demo-fetch.sh <cluster> --skip-existing` before anything that replaces the demo-control pod (rollout restart, scale, helm upgrade, `eks-down.sh`); never upgrade demo-control during a session.
8. An abort after injection on `slow-then-crash` still freezes and kills the target, and the reset takes 2 to 2.5 min on kind (longer on EKS). Abort before Inject fault when a run must stop.
9. Grafana: by port-forward if it works on EKS (OQ95).
10. End: `demo-fetch.sh <cluster> --skip-existing` if the evidence is wanted; `tunnel-down.sh`; on EKS, `eks-down.sh`. After `tunnel-down.sh` the key stays in the pod for 1 to 2 min, harmless with no tunnel.

---

## 16. Risks

1. **Exec latency on EKS.** The 4 to 14 s per exec was measured in laptop mode (`aws eks get-token` per call); from the pod it is likely smaller, but unmeasured. Milestones read through exec arrive late but are placed by their own times. E1 measures it.
2. **The tunnel is down at the viva.** Fallback order: the laptop mode (10.3) on the same hostnames; then kind on the laptop with the same tunnel (I1 proved this path).
3. **Campus Wi-Fi blocks Cloudflare or Vercel** (OQ93). Test on campus before the video and the viva; phone hotspot as backup.
4. **Two connectors on one tunnel.** `tunnel-up.sh` refuses; the checklist repeats it.
5. **A forgotten frozen container after a crash of the API.** The issuer kills it by design; the recovery check blocks new runs until the cluster is clean.
6. **Lab budget.** About USD 20 left before the personal account; check it before E1 and after.
7. **Writing time.** The video and Chapter 4 compete with E1 for 10 to 15 Dec.
8. **The lockout can be triggered by anyone** (item 158). It lasts 60 s after the last wrong key. A new key does not end it sooner, and reaches the pod only 1 to 2 min after `tunnel-up.sh`; `tunnel-down.sh` stops outside guesses.
9. **Two APIs on one cluster.** The laptop launcher refuses while the in-cluster API has replicas; the recovery check blocks a run if the Load Generator is already running when it checks.
10. **The pod is replaced during a run.** It can take about 4.7 min (D391), and replacing it drops the run folders and X1's last run: `demo-fetch.sh` first (D604).
11. **Kind as the demo (item 160).** On kind the live bars sit 2 to 8 s left of their markers (node clock drift). Acceptable for a fallback; say so if kind is ever used in front of the examiners.
12. **Start during a manual evaluation load (item 161) and an abort during `db-reset` (item 162).** Handled by D604, not by code (D603).
13. **wallet-services 0.2.2 on EKS (D607).** Its `linux/arm64` image must be confirmed before E1; EKS nodes are arm64. It was tested on kind only.
14. **The reset message** after a completed run is wrong on three combinations until B2 follow-up 1 is deployed (D605).

---

## 17. Open items

| Item | Question | Leaning |
|---|---|---|
| Video storyline (OQ92) | Which runs, in which order, and what is said during each reset | Proactive `slow-then-crash` first, then the trade-off through the reset, then proactive `slow-recovers` (the false failover). A run sheet after E1 |
| Campus network (OQ93) | Do campus Wi-Fi and the viva room reach Vercel and Cloudflare | Test before the video |
| Report text (OQ94) | Chapter 4 describes the console, the tunnel and the in-cluster API | The Chapter 4 chat, from this plan; it also needs D607 (Table 4.1's services row, OQ107 there) |
| Grafana on EKS (OQ95) | Plan 15 said "port-forward as before", but Volume 3, item 104 says Grafana cannot be viewed live on EKS from the laptop | E1 tries a port-forward once; if it fails, the video shows the console, and Grafana from kind or screenshots |
| Deferred requests | A4-1 (trap waits for the `db-reset` Job), A4-2's text, A5-1 (refuse Start while L1 is not idle) | After E1, only if a second EKS session or the viva needs them; each needs a new demo-control image, CI, pin and a kind check |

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

## Appendix B: what I1 checked (done, 9 Dec)

Prompt `claude/CC_Prompt_Demo_I1.md` v1.1; stop report `docs/checkpoints/demo-i1.md` (`demo-i1/1`), accepted (D600). Kind timings are not measurements (D59).

1. Load Generator upgraded to 0.3.0 (10.4 s); demo-control installed by step 14's commands (12.8 s); RBAC check PASS, 76 rows.
2. Startup check 0.4 to 0.5 s; a staged NetworkChaos and a running L1 each blocked and cleared.
3. Freeze: an evaluation-mode load froze `/send`; a demo run did not, and showed the demo-run banner on `/status`.
4. Through Vercel and both hostnames: JSON, no challenge page, medians 98 to 144 ms; no cache HIT; each POST once (D602).
5. Four combinations completed (slow-recovers reactive twice): outcomes as expected (`no_failover`, `false_failover`, `failover`, `failover`); every report validated; D389 held; act equal to its jsonl line; `load_started` delta +0.020 to +0.033 s (D601); failed transfers 0, 109, 111, 816 and MTTR 3.036, 3.065, 19.427 s against the recorded 107, 124, 781 and 3.047 (`90b8`), 3.085, 19.277 s.
6. Abort in `preparing` (about 1 s to idle), `warming_up` and `fault_armed` (about 2.3 s), `observing` before and after the freeze (144 s and 112 s; the freeze and kill still came); the fault timeout at `fault_ready` + 180 s; double Start (202 and 409, 0.43 s apart); five wrong keys then 429, 422 without a header, the key working after 60 s; lost contact while demo-control had no pod.
7. Thirteen run folders fetched to the i1 worktree's `docs/evidence/demo/` (git-ignored); the worktree is kept.

## Appendix C: what E1 checks

On EKS, with the user, from `claude/CC_Prompt_Demo_E1.md`. Done when item 3 holds for all four combinations.

1. Bootstrap step 14 installs demo-control on the instruments node with `FYP_CLUSTER=eks`; the Load Generator runs 0.3.0; the wallet runs 0.2.2 (arm64); the control plane shows `log` 1.0, `eks-cal-1` and its hash; `rbac-check-demo.sh` passes if it supports EKS.
2. The startup check's time in the pod on EKS, and the clear after Chaos Mesh.
3. Four runs through the console on the production domain: every phase and milestone, a report that validates, outcomes as expected, live estimates beside the recorded runs.
4. Times: fault press to injection; reporting; resetting; Start to idle; exec latency from the pod.
5. Per run: `placement_gap_ms` (expect near 0); `load_started` delta on the first run; one `x-vercel-cache` header.
6. The key's arrival in the pod after `tunnel-up.sh eks`.
7. Optional, if time and budget allow: one abort in `fault_armed`; a Grafana port-forward (OQ95); a video take.