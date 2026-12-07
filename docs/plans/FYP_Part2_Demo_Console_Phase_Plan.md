# FYP Part 2 demo console phase plan

Version 1.3, 7 December 2026. Version 1.3 takes in the stop reports of B0, A3 and C1 and A1's conflict list: the control routes all return `DemoStatus` with their 202; a missing demo key gets 422 and a wrong one 401, and only wrong keys count toward the lockout; Section 8 is rewritten as A3 built it (the library is sourced only for `incluster`, a `~/.kube/config` refuses, and `demo-run.sh` sources the library itself because a child cannot export to its parent); `loadgen summary` copies the analysis package's definitions; a milestone may be sent twice, the later replacing the earlier; `tunnel-up.sh` has no terminal prompt; Section 12 records how C1 maps the results pack's figures; package statuses and the worktree rule are updated. Version 1.2 took in A3's conflict list (a new `lib/target.sh`; `lib/aws-lab.sh` and `FYP_IMAGE_REV` drop out; the `eks-run.sh` entry for `demo-run.sh` moves to A4; incluster refuses evidence defaults). Version 1.1 took in B0's conflict list (the standard error envelope, `DemoError` dropped; the README edit in the tagged commit; B0 owns `ERROR_CODES`; per-package dev notes). Version 1.0, 7 December 2026, "wallet live demo console" chat, written from the handoff of 5 Dec, the two context pass reports of 7 Dec (`docs/checkpoints/demo-context-infra.md` in the infrastructure repository, `docs/checkpoints/demo-context-app.md` in the application repository) and the user's choices on 7 Dec.

This plan covers the live demo console: a page in the wallet where the user and both supervisors start a demo run, pick the reactive or proactive arm, inject the fault, and watch failures, the failover and a short report, with the other arm's recorded evaluation run shown alongside. It is for the viva (January 2027) and the video (by 15 Dec 2026), and it goes into the submission (16 Dec 2026).

The decision register wins wherever this plan and the register differ. This work's entries are D360 to D375 in Volume 5 (`claude/FYP_Part2_Decision_Register_Vol5_v1.1.md` or later).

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
5. Claude Code never runs `terraform`, `eks-up.sh` or `eks-down.sh`, never changes AWS or Cloudflare, never pushes, and never writes report prose.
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
| Harness | D309, D312, D316, D318, D330 (reset gate, quiet window, designated leader in us-east-1b) |
| Results | D329 (`eks-cal-1` frozen), the results pack `docs/writeup/results-pack.md` (Sections 2, 3 and 7) |
| IO block | Phase 7 brief correction 49 (7 Dec): the IO latency block is closed; no IO session runs |

### 2.2 Decided for this work (D360 to D375, Volume 5 v1.1)

| ID | Decision | Notes |
|---|---|---|
| D360 | The wallet gets a live demo console. The user and both supervisors use it at once; anyone can watch and send their own transfers | Two feeds: the Load Generator's traffic, and each person's own transfers in a separate lane. Part of the submission and the video. Chapter 4 is extended; Chapter 5 is untouched |
| D361 | One live arm runs; the other arm's recorded evaluation run is replayed beside it, aligned at injection | One cluster cannot host both arms. Back-to-back live runs stay possible |
| D362 | Demo scenarios: `slow-then-crash` and `slow-recovers` at threshold 0.25, presented as the trade-off | 0.25 crossed on every slow reference (TP 5, FP 10). The fault button launches the whole scenario, freeze watcher included |
| D363 | A guided sequence: the arm is fixed at Start; Inject fault works once, after warm-up; Abort works until the reset starts; a visible reset phase | Stops presses in the wrong order |
| D364 | Controls need a demo key. One run at a time (409 when busy) | Watching and own transfers need no key |
| D365 | The Experiment Control API runs in the cluster (namespace `experiment`). The same code also runs on the laptop in WSL, chosen by one setting | User's choice, 7 Dec. Matches IR Figure 2.4; the laptop mode is the fallback |
| D366 | The cluster is reached from the internet through a Cloudflare named tunnel on the user's domain. A `cloudflared` connector runs inside the cluster and dials out. Traefik is installed on EKS as `ClusterIP`. No load balancer | Replaces the load balancer of the 5 Dec design. Same hostnames on kind and EKS |
| D367 | The wallet is hosted on Vercel. Fixed rewrites send `/api/demo/*` to `fyp-control.<domain>` and every other `/api/*` to `fyp-api.<domain>` | The hostnames never change, so Vercel is configured once |
| D368 | L1 gains `mode` (`evaluation` or `demo`, null while idle). The wallet freezes while L1 is unknown, or while `state` is `running` and `mode` is not exactly `"demo"`. A missing or unknown `mode` counts as evaluation. A failing L1 still counts as idle (D32) | Amends D32 and D198 |
| D369 | Demo runs keep `r-` run IDs. They are told apart by `mode`, by the manifest, and by their own evidence folder; they never enter `docs/evidence/matrix/` | The frozen control plane, the event envelope and the harness all require `r-` |
| D370 | Contract `wallet_contract` v0.4.0 holds every new model (Section 4) | The only cross-repository dependency |
| D371 | A demo run is identical to the evaluation scenario from injection to injection + 83.041 s. The warm-up is shorter: Inject fault opens after 6 non-stale control-plane evaluations since the arm. The load is ended by `loadgen stop` at injection + 83.041 s | The pre-run gate stays, with 60 s of quiet and the designated leader |
| D372 | The Load Generator gains a live feed (per-second counts and the 20 latest requests), read by the Control API once a second and relayed to browsers. It is not exposed through Traefik | Constant load on the Load Generator however many people watch |
| D373 | The recorded runs are the medians: `038d` (reactive `slow-then-crash`), `a87c` (proactive `slow-then-crash` at 0.25), `90b8` (proactive `slow-recovers` at 0.25), `ee8a` (reactive `slow-recovers`, first of five identical outcomes) | Every figure shown names its statistic: the results pack's 19.460 s and 2.760 s are means |
| D374 | Supervisors use seed accounts 998, 999 and 1000 | No image change. The Load Generator touches each account about every 14 s, so their balances move a little |
| D375 | The build runs as parallel work packages, each under 12 hours, in separate worktrees (Section 13) | User's choice, 7 Dec |

---

## 3. What lives where

```
browser
  -> wallet on Vercel (static build of frontend/)
       /api/demo/*  -> https://fyp-control.<domain>  -> Cloudflare -> tunnel
       /api/*       -> https://fyp-api.<domain>      -> Cloudflare -> tunnel
  -> cloudflared (Deployment `tunnel`, namespace `ingress`, dials out)
       fyp-api.<domain>     -> http://traefik.ingress.svc.cluster.local:80 -> wallet services, L1
       fyp-control.<domain> -> http://demo-control.experiment.svc.cluster.local:8080
  -> demo-control (Deployment, namespace `experiment`, 1 replica)
       runs demo-run.sh -> kubectl -> Patroni, Load Generator, control plane, Chaos Mesh
       reads http://loadgen.experiment.svc.cluster.local:8080/api/loadgen/live once a second
```

| Component | Repository and path | Built into | Runs in | Package |
|---|---|---|---|---|
| Contract v0.4.0 | Application, `contract/` | `wallet_contract`, tag `contract-v0.4.0` | Both repositories, as a library | B0 |
| Freeze change, Vercel config | Application, `frontend/` | Vercel build | Vercel | B1 |
| Console page | Application, `frontend/src/pages/DemoPage.tsx`, `frontend/src/demo/` | Vercel build | Vercel | B2 |
| Live chart, ghost overlay, recent table | Application, `frontend/src/components/demo/` | Vercel build | Vercel | B3 |
| Traefik on EKS, tunnel chart and scripts | Infrastructure, `infra/ingress/`, `infra/charts/tunnel/`, `infra/scripts/tunnel-*.sh`, the two bootstrap scripts | Upstream images pinned by digest | `ingress` | A1 |
| Load Generator 0.3.0 (`mode`, live feed, `summary`) | Infrastructure, `infra/loadgen/` | `fyp/loadgen` | `experiment` | A2 |
| In-cluster mode for the shared scripts | Infrastructure, `infra/scripts/` | Baked into `fyp/demo-control` | Laptop or pod | A3 |
| `demo-run.sh` | Infrastructure, `infra/scripts/experiment/demo-run.sh` | Baked into `fyp/demo-control` | Laptop or pod | A4 |
| Experiment Control API, image, chart, RBAC | Infrastructure, `infra/demo/`, `infra/charts/demo-control/`, `.github/workflows/demo-control-image.yml` | `fyp/demo-control` | `experiment`, or WSL | A5 |
| Ghost export | Infrastructure, `infra/analysis/` | Not built; four JSON files copied to `frontend/public/ghosts/` | Laptop | C1 |

Unchanged: the control plane image and chart, the wallet services image (`0.2.0-256e24e` stays deployed), the data layer, Chaos Mesh, Prometheus and Grafana.

---

## 4. Contract v0.4.0 (package B0, done)

Additive only. `events.py` and the run ID pattern do not change. Tagged `contract-v0.4.0` on `9ab12cb` in the application repository (B0's stop report, `docs/checkpoints/demo-b0.md`).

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
    totals: LiveSecond            # whole run so far; t_s is the latest closed second
    checked_at: AwareDatetime
```

The outcome values copy the Load Generator's own (`records.py:16-17`).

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

Demo routes answer errors with the contract's standard envelope (`{"error": {code, message, retryable, request_id}}`, README rule 2). Six error codes are in `contract/wallet_contract/errors.py` and in `ERROR_CODES` in `frontend/src/lib/api.ts`; `make_error(ErrorCode.X, "...")` sets `retryable`:

| Code | HTTP | `retryable` | When |
|---|---|---|---|
| `DEMO_BUSY` | 409 | true | Start while another run is in progress |
| `DEMO_BAD_KEY` | 401 | false | A wrong `X-Demo-Key` |
| `DEMO_WRONG_PHASE` | 409 | false | Inject fault outside `fault_armed`, or pressed twice |
| `DEMO_NOT_RUNNING` | 404 or 409 | false | Live feed outside a demo run (404); abort when idle, blocked or resetting (409) |
| `DEMO_BLOCKED` | 503 | true | Leftovers found; the message names them |
| `DEMO_RATE_LIMITED` | 429 | true | 5 wrong keys in 60 s |

A missing `X-Demo-Key` is a 422 `VALIDATION_ERROR` in the same envelope (FastAPI's answer for a missing required header, documented by the contract). It does not count toward the lockout.

`POST /api/demo/runs`, `.../fault` and `.../abort` all answer 202 with a `DemoStatus` body.

### 4.4 New: recorded runs (`models/ghost.py`)

```python
class Figure(BaseModel):
    label: str
    value: float
    unit: str
    n: int
    stat: Literal["mean", "median", "single_run", "count", "rate"]
    source: str                   # for example "results pack Section 2"

class GhostSecond(BaseModel):
    t_inj_s: int                  # -60 to +90
    transfers_ok: int
    transfers_failed: int

class GhostMilestone(BaseModel):
    kind: MilestoneKind
    t_inj_s: float

class GhostRun(BaseModel):
    ghost_id: str                 # for example "slow-then-crash-reactive"
    source_run_id: str
    scenario: DemoScenario
    arm: DemoArm
    theta: float | None
    params_id: Literal["eks-cal-1"]
    aligned_at: Literal["injection"]
    seconds: list[GhostSecond]
    milestones: list[GhostMilestone]
    run_figures: list[Figure]     # this run: n 1, stat single_run
    pack_figures: list[Figure]    # the results-pack figures for this scenario and arm (Section 12)
    source_sha256: str            # of the run's analysis.json
```

### 4.5 Stub routes and release

1. `app.py` has stub routes (501) so the models reach `openapi.json` and the frontend's types: `GET /api/demo/status`, `GET /api/demo/live`, `GET /api/demo/auth`, `POST /api/demo/runs`, `POST /api/demo/runs/current/fault`, `POST /api/demo/runs/current/abort`, and `GET /ghosts/{ghost_id}.json` returning `GhostRun`. The API's own version is 0.2.0.
2. The models import nothing from `app.py`, so the Load Generator and the Control API import them without FastAPI's app.
3. `X-Demo-Key` is a required header on the four keyed routes, and `after_s` an optional integer on the live route (omitted: every second so far).
4. The contract's number guard allows 10 float fields: `LiveSample.t_s`, `LiveSample.latency_ms`, `Milestone.t_inj_s`, `DemoReport.theta`, `DemoReport.window_s`, `DemoReport.mttr_estimate_s`, `DemoStatus.theta`, `Figure.value`, `GhostMilestone.t_inj_s`, `GhostRun.theta`. No number appears under `paths`.
5. The services pin moved to 0.4.0 in six places (`cli.py` holds it twice) and the services version to 0.2.1. That image is built by CI and not deployed; both clusters keep `0.2.0-256e24e`.
6. Push order (D158): the tag first, then `main`. The tag must be on GitHub before any infrastructure package resolves the dependency.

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

### 5.1 Where it runs

One Python package, `infra/demo/` (uv, Python 3.13, FastAPI, uvicorn), with one setting, `DEMO_TARGET`:

| `DEMO_TARGET` | Where | Cluster access | Load Generator feed | Demo key from | Evidence folder |
|---|---|---|---|---|---|
| `incluster` (default in the image) | Pod `demo-control` in `experiment` | Its ServiceAccount (Section 9) | `http://loadgen.experiment.svc.cluster.local:8080` | Secret `demo-key`, mounted as a file | `emptyDir` at `/opt/fyp/docs/evidence/demo`, copied out by `demo-fetch.sh` |
| `eks` | WSL, `demo-run.sh` through `eks-run.sh` | The laptop's kubeconfig | A `kubectl port-forward` to `svc/loadgen` that the API keeps alive | `~/.fyp-demo-key` | `docs/evidence/demo/` |
| `kind` | WSL | kind's kubeconfig | Same port-forward | Same file | Same folder |

In the laptop modes, a second `cloudflared` on the laptop carries `fyp-control.<domain>` (Section 10.3).

### 5.2 Routes

| Route | Key | Answers |
|---|---|---|
| `GET /api/demo/status` | No | 200 `DemoStatus` |
| `GET /api/demo/live?after_s=<int>` | No | 200 `LiveFeed` from the cache; 404 `DEMO_NOT_RUNNING` unless a demo run is between `warming_up` and `reporting` and the cache holds its feed |
| `GET /api/demo/auth` | Yes | 204, or 401 `DEMO_BAD_KEY` |
| `POST /api/demo/runs` with `DemoStartRequest` | Yes | 202 `DemoStatus`; 409 `DEMO_BUSY`; 503 `DEMO_BLOCKED` |
| `POST /api/demo/runs/current/fault` | Yes | 202 `DemoStatus`; 409 `DEMO_WRONG_PHASE` unless the phase is `fault_armed` and the fault has not been pressed |
| `POST /api/demo/runs/current/abort` | Yes | 202 `DemoStatus`; 409 `DEMO_NOT_RUNNING` when idle, blocked or already resetting |
| `GET /healthz` | No | 200 |

Every keyed route also answers 401 `DEMO_BAD_KEY` for a wrong key, 422 `VALIDATION_ERROR` for a missing key or a bad body, and 429 `DEMO_RATE_LIMITED` during a lockout. Every error body is the standard envelope with a fresh `request_id`; the API installs the same validation-error handler as the contract's app, so a 422 never comes back as FastAPI's default `{"detail": [...]}`.

Rules:

1. The key travels in the `X-Demo-Key` header, never in a URL. It is read from its file on every keyed request, so a new key works without a restart, and compared with `hmac.compare_digest`. After 5 wrong keys from anyone in 60 s, every keyed route answers 429 for 60 s, a correct key included (an exemption would let guessing continue during the lockout). A missing key is not a guess and does not count. If no key file exists, every keyed route answers 401 and `/api/demo/status` carries a message saying so.
2. The server decides the threshold from the arm: proactive is `act` at 0.25, reactive is `log` at 1.0. Nothing from the request reaches a shell except the two values of `arm` and `scenario`, each checked against its fixed list.
3. One run at a time, held by an in-process lock. The Deployment has 1 replica and `strategy: Recreate`, so two pods never hold two locks. The laptop launcher refuses while the in-cluster API is scaled above 0 (Section 10.3), so two APIs never drive one cluster.
4. The live cache: once a second while a demo run is between `warming_up` and `reporting`, the API reads the Load Generator's live route with `after_s` and keeps the whole run's seconds in memory. Browsers read the cache, so the Load Generator sees one request a second however many people watch.
5. **Recovery on start.** Before answering anything but `/healthz`, the API checks for a NetworkChaos in `data`, a frozen cgroup on any Patroni member, a running Load Generator, and a control plane that is armed. If any is found, or a check itself fails, it enters `blocked` with a message naming it. `blocked` clears only when a later check finds all four clear (the check repeats every 30 s). The API never thaws a frozen container; the existing kill-frozen recovery is the only way out, run by the user.

### 5.3 The interface between the API and `demo-run.sh`

The API starts `demo-run.sh` as a child process in its own process group, and A4 and A5 build against this interface in parallel:

```
demo-run.sh --arm reactive|proactive --scenario slow-then-crash|slow-recovers --dir <run_dir>
            [--designated <pod>] [--fault-timeout-s 180]
environment: FYP_TARGET=incluster|eks|kind (and FYP_REPO_ROOT in the image)
```

`<run_dir>` is `<repo root>/docs/evidence/demo/<folder>`; the script refuses any other place. The API creates a fresh folder per Start and does not know the run ID until the script sends it.

1. **Output.** One JSON object per line on stdout; anything else goes to stderr and the run's log file.
   - `{"type": "run_id", "run_id": "r-..."}`
   - `{"type": "phase", "phase": "<DemoPhase>", "at": "<iso>", "message": "..."}`
   - `{"type": "milestone", "kind": "<MilestoneKind>", "at": "<iso>"}`. A kind may be sent twice; the later replaces the earlier (the promotion is sent when `/cluster` shows it, then again with the time from `patronictl history`).
   - `{"type": "injection", "at": "<iso>"}` (the netem-seen stamp; the API computes every `t_inj_s` from it and records `fault_injected` at it)
   - `{"type": "report", "report": {<DemoReport>}}`
   - `{"type": "error", "message": "..."}`
2. **Inject.** When the script reaches `fault_armed`, it polls every 0.2 s for the file `<run_dir>/inject`, which the API creates on the fault route. If the file has not appeared after `--fault-timeout-s`, the script aborts. The API sets `fault_deadline` to the `fault_ready` milestone plus the same timeout.
3. **Abort.** The API sends SIGTERM to the process group. The script's trap stops the load, deletes the NetworkChaos, sets the control plane back to `log` 1.0, waits for any freeze issuer to finish its kill (never a thaw), then runs the reset, and exits 3. An abort before the freeze can take as long as the freeze and kill still to come (Section 6, rule 7).
4. **Exit codes.** 0 completed; 1 error; 2 gate failed; 3 aborted. Any other code, or the process dying without one, is `error`.
5. **Safety limits that hold if the API or the script dies.** The load starts with `--seconds 420`, so it stops by itself. The NetworkChaos has its normal `duration` (180 s for `slow-then-crash`, 120 s for `slow-recovers`), so Chaos Mesh removes it. The kill runs inside `chaos-daemon` (D237), so a frozen primary is always killed.

---

## 6. A demo run (package A4)

`infra/scripts/experiment/demo-run.sh` calls the leaf scripts. It does not call `scenario-run.sh` or `loadgen-run.sh`.

| Step | Phase | What | EKS time |
|---|---|---|---|
| 1 | `preparing` | Gate 1.1 to 1.3 (no NetworkChaos, no frozen cgroup, no netem on any member, control plane idle in `log` 1.0 with `eks-cal-1`, three members, two streaming); switchback to the designated member if needed (1.4); 60 s of quiet (1.6); `db-reset.sh`; `pre-run-gate.sh`; control plane `config` for the arm | 1.5 to 2.5 min |
| 2 | `warming_up` | Start the issuer the scenario needs (`watch-freeze <target> 45` or `watch`); `loadgen start --mode demo --seconds 420`; arm the control plane with the run ID | about 70 s |
| 3 | `fault_armed` | When `cp-ctl.sh status` shows 6 non-stale evaluations since the arm, emit `fault_ready` and wait for the inject file | as long as the presenter talks, up to 180 s |
| 4 | `observing` | `netchaos.sh apply` at Fe (5 ms) with the scenario's duration; emit `fault_pressed`; read the netem-seen stamp and emit `injection`; poll Patroni `/cluster` every second through the pods proxy for a leader change (`promotion`) | 5 to 18 s to netem-seen, then 83.041 s |
| 5 | `reporting` | At injection + 83.041 s: `window_closed`; `loadgen stop` (`load_stopped`); `netchaos.sh delete` and `check`; control plane disarm and back to `log` 1.0; issuer result (`primary_frozen` time); the act time from the control plane's lines; `patronictl history` for the promotion row; `loadgen summary` for the report; emit `report` | 0.5 to 1 min |
| 6 | `resetting` | Wait for a killed member to stream again; switchback to the designated member; wait out 60 s of quiet; exit 0 | 1.5 to 2 min |

Start to report is about 5 to 6.5 min; with the reset, 7 to 8.5 min.

Rules:

1. The designated leader is the session's us-east-1b member (correction 49.1.3), found from the Patroni pods' nodes and their zone labels, not the script's `patroni-0` default. On kind, with no zones, it is `patroni-0`. `--designated` overrides.
2. Everything from injection to injection + 83.041 s matches the evaluation scenario: Fe 5 ms on all of the target's egress, the freeze at netem-seen + 45 s, the kill `ttl + 10` after the confirmed freeze, threshold 0.25 for the proactive arm, and the evaluation's Load Generator seed and rate.
3. The outcome rule matches D300: a promotion of a different member inside the window is `failover` (`false_failover` for `slow-recovers`); none is `no_failover`.
4. The run's folder is `<repo root>/docs/evidence/demo/<run_id>/`. Nothing is written to `docs/evidence/matrix/` or `docs/evidence/runs/`.
5. On EKS from the laptop, `demo-run.sh` runs through `eks-run.sh`. A4 adds `experiment/demo-run.sh` to `eks-run.sh`'s `ALLOWED` line and its header list in the same commit as the file, because the list's test requires every entry to exist and to be listed.
6. In `incluster` mode `demo-run.sh` sources `lib/target.sh` and calls `fyp_incluster_check` itself; a child script cannot export `FYP_VALUES` to its caller. It reads the value files itself, sets `EV_TAG=demo` (the tag allows no dashes) and `EV_DIR_NAME=demo/<folder>` for `netchaos.sh`, and passes an explicit destination to `cp-ctl.sh fetch`. It never calls a script that is not in-cluster capable (Section 8, item 6).
7. Abort never thaws. If `freeze-kill.sh` can cancel a watcher that has not yet frozen, the trap may cancel it before the freeze; once the freeze is issued, it waits for the kill.

---

## 7. Load Generator 0.3.0 (package A2)

1. **`mode`.** `StartRequest` gains `mode: RunMode = evaluation` (it forbids extras, so it must be declared). `Run`, `RunParams`, the manifest and `Controller.status()` carry it; L1 returns it while a run is active and null while idle. `loadgen start --mode demo`. With no `--mode`, behaviour and output are exactly as in 0.2.0 apart from the new field.
2. **Live feed.** `GET /api/loadgen/live?after_s=<int>` returns `LiveFeed`. It answers any cluster client (no `local_only`) and 404 `DEMO_NOT_RUNNING` in the standard envelope unless a run is active with `mode` `demo`. Per-second buckets are kept in `_record` (a dict increment per request, keyed by the whole second of `done` since load start, on the same clock as `acks.jsonl`'s `t_s`); only closed seconds are returned. The 20 latest records are kept in a `deque(maxlen=20)`. No Ingress rule is added; the route is reached only inside the cluster or through a port-forward.
3. **`summary`.** `loadgen summary --run <run_id> --from <iso> --promotion <iso|none>` reads `/runs/<run_id>/acks.jsonl` inside the pod and prints one JSON object: `failed_transfers` in the 83.041 s window from `--from`, `first_failed_at`, `first_ack_after_promotion_at` and `mttr_estimate_s`. Each definition copies the analysis package's (`infra/analysis/fyp_analysis/metrics.py`): the first failed transfer is the one `metrics.first_failed_transfer` picks, timed at its done time; the first acknowledgement after the promotion is the one `metrics` uses as MTTR's end; the window count uses the same edges. On a recorded run the command reproduces `analysis.json`'s count and MTTR. Run through `kubectl exec`, so the 6 MB file never leaves the pod.
4. **Contract pin** 0.4.0 in `pyproject.toml:32`, `uv.lock`, `cli.py:110`, `loadgen-image.yml:257` and `test_run_records.py:136`. Version 0.3.0. The image is built by CI after the user's merge and push; its digest is pinned in both value files in a follow-up step.
5. Tests: L1 with and without `mode`; the live route's 404 outside demo runs and its buckets under a synthetic run; `summary` on a fixture with a gap; the run routes still refuse non-local clients.

---

## 8. In-cluster mode for the shared scripts (package A3, done)

Built on `main` (`16472b9`, `3a2a9b8`; stop report `docs/checkpoints/demo-a3.md`, with the RBAC inventory in its Section 6, `abaf0c5`).

1. **`infra/scripts/lib/target.sh`.** Sourced by `cp-ctl.sh`, `netchaos.sh`, `freeze-kill.sh`, `switchover.sh`, `pre-run-gate.sh` and `db-reset.sh` only when `FYP_TARGET=incluster`; `kind` and `eks` never read it. `fyp_incluster_check` accepts only when `KUBERNETES_SERVICE_HOST` is set, `KUBECONFIG` is unset or empty, and `$HOME/.kube/config` does not exist (kubectl reads that file before the pod's own ServiceAccount). Otherwise it prints one `ERROR:` line and every script exits 1. On success it exports `FYP_VALUES=eks` inside the script that sourced it. Run directly, the library exits 2.
2. In `incluster` mode the six scripts skip the kind kubeconfig fallback, never read `kubectl config`, skip the `*.eks.amazonaws.com` check, and print `Kubernetes context: in-cluster` or end their headers `context in-cluster, incluster`. `netchaos.sh` creates with `--validate=false`, as on EKS.
3. `REPO_ROOT` comes from `FYP_REPO_ROOT` when set, on every target, in `cp-ctl.sh` and `netchaos.sh` (the only two of the six that use it); with it set, `git` is not needed.
4. **Evidence defaults.** In `incluster` mode `cp-ctl.sh fetch` refuses without an explicit destination, and `netchaos.sh apply` and `delete` refuse unless `EV_TAG` (`^[a-z0-9]+$`) and `EV_DIR_NAME` (a path under `docs/evidence/`) are both set. Files land in `${FYP_REPO_ROOT}/docs/evidence/${EV_DIR_NAME}/`.
5. `lib/aws-lab.sh`, `eks-run.sh`, `scenario-run.sh` and `loadgen-run.sh` are unchanged.
6. **Not in-cluster capable:** `scenario-run.sh`, `loadgen-run.sh`, `gate-snapshot.sh`, `routing-check.sh`, `wallet-check.sh` and every script other than the six. They treat any target other than `eks` as kind.
7. Files the six read at run time: the six scripts, `lib/target.sh`, and `lib/copy_out.py` (for `fetch`). Executables: `bash`, `kubectl`, `jq`, `python3` (standard library), coreutils, `sed`, `grep`, `awk`. Not needed: `git`, `kind`, `aws`, `uv`. Writable: `docs/evidence/`, `TMPDIR`, the `fetch` destination.
8. The `kind` and `eks` targets were shown unchanged: 24 existing suites with the same exit codes and PASS counts, and full outputs diffed with times masked.

---

## 9. Permissions for the in-cluster API (package A5)

ServiceAccount `demo-control` in `experiment`, token mounted only in this pod. The table is the starting point; A5 reconciles it against A3's RBAC inventory (`demo-a3.md` Section 6) and A4's list of `demo-run.sh`'s own calls, and reports every rule added or removed.

| Kind | Namespace | API group | Resource | Verbs | Names |
|---|---|---|---|---|---|
| Role | `data` | "" | pods | get, list | |
| Role | `data` | "" | pods/exec | create, get | patroni-0, patroni-1, patroni-2 |
| Role | `data` | "" | pods/proxy | get | (Patroni and HAProxy; HAProxy's name varies) |
| Role | `data` | chaos-mesh.org | networkchaos | create, get, list, delete | |
| Role | `experiment` | "" | pods | get | |
| Role | `experiment` | "" | pods/exec | create, get | loadgen-0, control-plane-0 |
| Role | `chaos-mesh` | "" | pods | get, list | |
| Role | `chaos-mesh` | "" | pods/exec | create, get | (daemon pod names change) |
| Role | `wallet` | batch | cronjobs | get | db-reset |
| Role | `wallet` | batch | jobs | create, get, list, delete | |
| Role | `wallet` | "" | pods, pods/log | get, list | |
| ClusterRole | cluster | "" | nodes | get | |
| ClusterRole | cluster | chaos-mesh.org | networkchaos | list | (`netchaos.sh check` lists across namespaces) |

No Secrets, no cluster-wide pod access. A check script runs `kubectl auth can-i --as=system:serviceaccount:experiment:demo-control` for every row and for a list of things that must be refused (secrets in any namespace, exec into any other pod, delete pods); it runs during I1, when kind is free. Before that, an offline test checks the rendered chart's rules against the table.

**Limitation for the write-up (item 152).** Exec into `chaos-daemon` is root on the nodes, and exec into Patroni is superuser on the database. What keeps the internet-facing API safe is the closed menu, the key with its rate limit, one run at a time, and the tunnel existing only during a session.

### 9.1 The image

`fyp/demo-control`: Python 3.13 slim (the same pinned base as the Load Generator), `kubectl` 1.36.x with a pinned sha256 per architecture, `jq`, `bash`, coreutils, and a copy of the repository subset the scripts need under `/opt/fyp` in the same layout: A3's files (Section 8, item 7), `demo-run.sh` and whatever A4's stop report lists, and `infra/demo/`. Environment: `FYP_REPO_ROOT=/opt/fyp`, `FYP_TARGET=incluster`, `DEMO_TARGET=incluster`, `FYP_IMAGE_REV` from the build. Never `KUBECONFIG`, and no `~/.kube/config` anywhere in the image. linux/amd64 and linux/arm64, built by `demo-control-image.yml` modelled on `control-plane-image.yml`, pinned with `pin-image.sh`. Runs as a non-root user.

### 9.2 The chart

`infra/charts/demo-control/`: Deployment (1 replica, `Recreate`, on the `instruments` node with its toleration on EKS, any node on kind), Service `demo-control` port 8080, ServiceAccount, Roles, RoleBindings, ClusterRole, ClusterRoleBinding, `emptyDir` at `/opt/fyp/docs/evidence/demo`, the Secret `demo-key` mounted as a file with `optional: true`. The Secret is created by `tunnel-up.sh`, never by the chart. Installed by both bootstrap scripts after the Load Generator (A1's placeholder step, filled at A5's request).

---

## 10. Reaching the cluster (package A1)

### 10.1 Traefik on EKS

A new values layer `infra/ingress/traefik-values-eks.yaml`: the same image pin and `versionOverride` as kind; no `hostPort`; `nodeSelector fyp.io/role: workload` with its toleration; `ClusterIP`. `bootstrap-eks.sh` gains step 9, after the experiment namespace, that applies `namespace-ingress.yaml` through `eks_apply` and installs Traefik with `--skip-crds --disable-openapi-validation` (D222). `check-eks-values.sh` stays offline: it checks that the Traefik pins match between the two values files and that the EKS layer has no `hostPort`, Service type `ClusterIP`, and the workload placement; it also learns the tunnel chart (role workload). A1 renders Traefik from its pinned OCI digest once and reports the result.

### 10.2 The tunnel

1. The user creates one remotely managed tunnel, `fyp-cluster`, in the Cloudflare dashboard with two public hostnames: `fyp-api.<domain>` to `http://traefik.ingress.svc.cluster.local:80`, and `fyp-control.<domain>` to `http://demo-control.experiment.svc.cluster.local:8080`. The same names resolve on kind and EKS, so one tunnel serves both. The token goes in `~/.fyp-tunnel-token` (mode 600).
2. Chart `infra/charts/tunnel/`: Deployment `tunnel` in `ingress`, 1 replica, `cloudflared` pinned by digest (amd64 and arm64), `tunnel run` reading the token from Secret `tunnel-token`, on the `workload` node on EKS.
3. `tunnel-up.sh kind|eks` creates the two Secrets from `~/.fyp-tunnel-token` and `~/.fyp-demo-key`, installs the chart, and waits until `cloudflared` logs a registered connection. **It refuses if the other cluster has a `tunnel` Deployment**, because two connectors on one tunnel split the traffic between two clusters. If the other cluster cannot be reached within 10 s (a missing kubeconfig counts), it refuses unless given `--other-unreachable-ok`; between EKS sessions the EKS cluster does not exist, so `tunnel-up.sh kind` normally takes the flag. No script reads a terminal. Checking EKS calls AWS (`aws eks get-token`), so the user runs `tunnel-up.sh`; Claude Code runs it only against fakes. `tunnel-down.sh kind|eks` uninstalls it and deletes both Secrets.
4. `demo-key.sh new` writes a fresh short key to `~/.fyp-demo-key` (mode 600) and prints it once. The user runs it at the start of every session; Claude Code runs it only against a fake `HOME`.
5. Nothing in this package prints a token or a key.

### 10.3 Laptop mode for the Control API

A second tunnel, `fyp-laptop`, carries `fyp-control.<domain>` to `http://localhost:8090` when the API runs in WSL; its token is in `~/.fyp-laptop-tunnel-token` (mode 600). Switching modes is a dashboard change: move the `fyp-control` hostname from `fyp-cluster` to `fyp-laptop` (and back). `demo-control-local.sh kind|eks` starts the API with `DEMO_TARGET` set, bound to 127.0.0.1:8090, and the second `cloudflared` beside it. It refuses while `deploy/demo-control` in the target cluster has more than 0 replicas, and says to scale it to 0.

### 10.4 Cloudflare settings that break proxied requests

Vercel's rewrite is a server-to-server request with no browser. If Bot Fight Mode or a managed challenge is on for these hostnames, Cloudflare answers with a challenge page and the console gets HTML instead of JSON. Turn both off for `fyp-api` and `fyp-control` (a WAF skip rule for the two hostnames). Cloudflare does not cache JSON responses by default; leave it so.

---

## 11. The wallet (packages B1, B2, B3)

### 11.1 Spec changes first

`SCREENS.md` and `DESIGN.md` are spec files that Claude Code does not edit on its own. The changes are in `claude/Spec_Change_Demo_Console.md` (v0.2 or later), for the user's approval, and go in as one commit before B1 starts:

1. `SCREENS.md` 1.1, 1.4 and 1.5: the demo routes (X1 to X7) and their polls (status every 1 s on `/demo` and never frozen; live every 1 s only while the status phase is `warming_up` to `reporting`).
2. `SCREENS.md` 1.6: the new freeze rule (D368), as a decision table.
3. `SCREENS.md`: a new Section 4.10 for `/demo`; a demo-run banner in the shell.
4. `DESIGN.md`: a new Section 10.8 with the key field, the phase step list, the live chart and the chip kinds.

### 11.2 The freeze (B1)

The decision stays in `RunStatusProvider`: `running` comes to mean "an evaluation run is in progress" (state `running` and `mode` not exactly `"demo"`), and a new `demoRunning` covers demo runs. `useFrozen`, `useFreezeReason` and the eight direct readers follow without edits. The five existing freeze tests stay; six new ones (application context pass, B3.3) are added, with a mock scenario `demo-active`.

The console's two polls are exempt from the freeze guard and listed in the guard tests by name: the status poll runs on `/demo` whatever the run's mode, because it reaches the Control API and never the database; the live poll runs only during a demo run, and the API also refuses it otherwise.

### 11.3 Vercel (B1)

`vercel.json` at the repository root, project root `frontend`, Node 24:

```json
{
  "rewrites": [
    { "source": "/api/demo/:path*", "destination": "https://fyp-control.<domain>/api/demo/:path*" },
    { "source": "/api/:path*", "destination": "https://fyp-api.<domain>/api/:path*" },
    { "source": "/(.*)", "destination": "/index.html" }
  ]
}
```

The user connects the Vercel project to the application repository on GitHub and sets the domain placeholder; Claude Code never touches Vercel. The order matters: `/api/demo/*` comes before `/api/*`.

### 11.4 The console (B2)

`/demo`, inside the shell next to `/status`, no `RequireAccount`. From top to bottom:

1. **Controls.** The key field (typed once, checked with `GET /api/demo/auth`, kept in `sessionStorage` through `lib/storage.ts`, sent as `X-Demo-Key` by a client middleware on the keyed routes only). Scenario and arm as segmented controls, disabled once a run starts. Start, Inject fault (enabled only when `fault_enabled`) and Abort.
2. **Phase step list.** The phases with the current one marked; error codes shown as inline alerts.
3. **Live chart.** Transfers per second, ok and failed, from `LiveFeed`, with the recorded run's curve on the same axes aligned at injection, and milestone markers for both. Built by B3.
4. **Own transfers.** A small send form between accounts 998, 999 and 1000, reusing `useMoneyRequest`, with each person's attempts and outcomes listed in their own lane.
5. **Report.** When the status carries a report: the live estimate (labelled "live estimate") beside the recorded run's figure and the results-pack figures with their statistic and n.
6. **Recent requests.** The 20 latest samples (B3).

If the status poll fails, the console shows "lost contact with the control API" and keeps the last state. It never treats a failed poll as idle.

### 11.5 Components (B3)

`frontend/src/components/demo/`: `LiveChart` (inline SVG, semantic tokens only, no raw hex, never colour alone: ok and failed differ by pattern and label too), `GhostOverlay` (draws a `GhostRun` on `LiveChart`'s axes), `MilestoneMarkers`, `RecentRequestsTable` (on `DataTable`). Props are fixed in B3's brief so B2 can build against them in parallel. No chart library. B3's fixtures are C1's four real files.

---

## 12. The recorded runs (package C1, done)

`fyp-analysis ghost <run_dir> --ghost-id <scenario>-<arm> --out <file>` writes one `GhostRun` as JSON (C1's stop report, `docs/checkpoints/demo-c1.md`):

1. **Seconds.** 151 buckets, `t_inj_s` from -60 to +90. Bucket k holds transfers whose done time is in [injection + k, injection + k + 1), computed in integer nanoseconds on the Load Generator's monotonic clock. Any outcome other than ack is failed; reads are not counted.
2. **Milestones**, in time order, from the evidence: `fault_injected` at 0 (netem-seen); `act`, the first near-placed control-plane line with `decision == "act"`; `primary_frozen` at the issuer's `freeze_wall_ns_before`, whatever the frozen member's role; `promotion` from the outcome; `first_failed_write` at the done time of the transfer `metrics.first_failed_transfer` picks (MTTR's start); `first_ack_after_promotion` at MTTR's end. The gap between the last two equals the run's MTTR exactly. An absent milestone is left out.
3. **`run_figures`** from the run's `analysis.json`: MTTR, disruption, failed transfers in the window, data loss; stat `single_run`, n 1.
4. **`pack_figures`** as the results pack states them, never a new calculation. A stated mean or median is one figure (a stated range goes in the label); a range is two figures, lowest and highest; a list of each run's values is one figure per value; values that are all equal are one figure with stat `count`. Each figure's text is checked against its section of the pack.
5. **Refusals**: a ghost ID that is not the run's scenario and arm; any difference from `analysis.json`; a pack miss; an output inside `runs/`.

The four files are in the infrastructure repository's main worktree at `docs/evidence/ghosts/` (git-ignored), with sizes and sha256 in C1's report. The user copies them into the application repository at `frontend/public/ghosts/<ghost_id>.json`.

Milestones from injection:

| Milestone | `038d` (reactive `slow-then-crash`) | `a87c` (proactive `slow-then-crash`) | `90b8` (proactive `slow-recovers`) | `ee8a` (reactive `slow-recovers`) |
|---|---|---|---|---|
| act | none | +14.290 | +21.344 | none |
| first failed write | +48.684 | +16.435 | +23.465 | none |
| promotion | +66.579 | +17.810 | +24.797 | none |
| first ack after promotion | +67.961 | +19.520 | +26.511 | none |
| primary frozen | +45.004 (primary) | +45.003 (a replica by then) | none | none |

In `a87c` the proactive switchover promoted `patroni-1` 27.193 s before the issuer froze `patroni-2`, which was a replica by then. The console labels the milestone "Faulted member frozen".

---

## 13. Work packages

### 13.1 Dependencies

```
B0 contract v0.4.0 --> tag on GitHub --> A2 pin, A5 models, B1, B2, B3 types
A3 in-cluster mode --> A4, A5 image
A2 Load Generator  --> A4 (`--mode`, `summary`), A5 (live feed)
A4 + A5 + A1       --> I1 integration on kind --> E1 EKS session
C1                 --> B3 fixtures
Spec change commit --> B1, B2, B3
```

### 13.2 Packages

Estimates are the expected time, not the worst case.

| Package | Repository | Scope (plan section) | Expected | Waits for | Status |
|---|---|---|---|---|---|
| B0 | Application | Contract v0.4.0, stub routes, services pin to 0.4.0 and version 0.2.1, tag (4) | 3 h | nothing | Done. Stop report accepted 7 Dec; merge and push by the user |
| B1 | Application | Freeze change and tests, guard exemptions, `demo-active` mock, `vercel.json`, seed account IDs 998 to 1000 as constants (11.2, 11.3) | 2 to 3 h | B0 tag, spec change commit | Brief waits for the spec change approval |
| B2 | Application | `/demo` page, key handling, controls, phase step list, own-transfer lane, report, mocks of the demo routes (11.4) | 5 to 7 h | B0 tag, spec change commit; B3's props | Brief waits for the spec change approval |
| B3 | Application | `LiveChart`, `GhostOverlay`, `MilestoneMarkers`, `RecentRequestsTable` (11.5) | 3 to 4 h | B0 tag, spec change commit (DESIGN 10.8) | Brief waits for the spec change approval |
| A1 | Infrastructure | Traefik on EKS, tunnel chart, `tunnel-up.sh`, `tunnel-down.sh`, `demo-key.sh`, kind check through the hostname (10) | 2 to 3 h | the user's tunnel token | In progress (worktree `demo/a1`) |
| A2 | Infrastructure | Load Generator 0.3.0 (7) | 2 to 3 h | B0 tag on GitHub | Brief written (`claude/CC_Brief_Demo_A2.md`) |
| A3 | Infrastructure | In-cluster mode for the shared scripts (8) | 2 to 3 h | nothing | Done, on `main`. Stop report accepted 7 Dec |
| A4 | Infrastructure | `demo-run.sh` (5.3, 6) | 4 to 5 h | A3 (done); A2 merged for the final test run | Brief written (`claude/CC_Brief_Demo_A4.md`) |
| A5 | Infrastructure | Control API, image, CI, chart, RBAC, laptop launcher (5, 9, 10.3) | 5 to 6 h | B0 tag on GitHub | Brief written (`claude/CC_Brief_Demo_A5.md`) |
| C1 | Infrastructure | Ghost export and four files (12) | 2 h | nothing | Done (`demo/c1`). Accepted 7 Dec with one follow-up on the detection figures' labels |
| I1 | Infrastructure, with the user | Integration on kind: both scenarios, both arms, abort, double start, freeze with an evaluation-mode L1, the RBAC check, Vercel through the hostname | 3 to 4 h | all of the above | Not started |
| E1 | The user, with Claude Code | EKS session: bootstrap with Traefik, demo-control and the tunnel, four demo runs, a video take | one lab session | I1 | Not started |

Inside a package, Claude Code may use subagents for parts that touch different files. Two subagents never edit the same file.

### 13.3 Worktrees, branches and file ownership

Each package works in its own worktree: `../fyp-predictive-failover-<package>` on branch `demo/<package>` in WSL, or `D:\Projects\FYP\wallet-app-<package>` on branch `demo/<package>` on Windows. B0 and A3 were done in the main checkout on the user's instruction; every remaining package uses its own worktree, because several of them run at once in each repository.

A package changes only the files it owns:

| Package | Owns |
|---|---|
| B0 | `contract/**`, `services/pyproject.toml`, `services/uv.lock`, `services/wallet_services/cli.py`, `services/tests/unit/test_cli.py`, `.github/workflows/wallet-services-image.yml`, `frontend/src/api/schema.d.ts`, `frontend/src/lib/api.ts` (the `ERROR_CODES` list only), `docs/dev-notes/IMPLEMENTATION_NOTES.md` (one index row for all demo packages) |
| B1 | `frontend/src/app/runStatus.tsx`, `frontend/src/test/guards.test.ts`, `frontend/src/mocks/handlers.ts`, `frontend/src/mocks/scenarios.ts`, `vercel.json`, `frontend/src/demo/accounts.ts` |
| B2 | `frontend/src/pages/DemoPage*`, `frontend/src/demo/**` (except `accounts.ts`), `frontend/src/mocks/demoHandlers.ts`, `frontend/src/routes.tsx`, `frontend/src/app/MainNav.tsx` |
| B3 | `frontend/src/components/demo/**`, `frontend/public/ghosts/**` |
| A1 | `infra/ingress/**`, `infra/charts/tunnel/**`, `infra/scripts/tunnel-*.sh`, `infra/scripts/demo-key.sh`, `infra/scripts/bootstrap-eks.sh`, `infra/scripts/bootstrap-local.sh`, `infra/scripts/check-eks-values.sh`, `infra/scripts/tests/tunnel/**` |
| A2 | `infra/loadgen/**`, `.github/workflows/loadgen-image.yml`, the Load Generator's pins in `infra/charts/loadgen/values-*.yaml` |
| A3 | `infra/scripts/lib/target.sh`; the six scripts in Section 8, item 1; `infra/scripts/tests/incluster/**` |
| A4 | `infra/scripts/experiment/demo-run.sh`, `infra/scripts/tests/demo-run/**`, the `ALLOWED` entry and header line for it in `infra/scripts/eks-run.sh` |
| A5 | `infra/demo/**`, `infra/charts/demo-control/**`, `.github/workflows/demo-control-image.yml`, `infra/scripts/demo-control-local.sh`, `infra/scripts/demo-fetch.sh`, `infra/scripts/rbac-check-demo.sh`, `pin-image.sh`'s table |
| C1 | `infra/analysis/**` |

A file that two packages need goes to its owner as a request in the stop report. Install steps for `demo-control` in the bootstrap scripts are A1's, from A5's request.

Merge order to `main`: application B0 (and the tag), B1, B3, B2; infrastructure A3 (merged), A1, A2, C1, A5, A4. Each merge is the user's, after the package's stop report is accepted.

### 13.4 The kind lock

Several packages at once must not share the kind cluster `fyp`. Before I1, only A1 may use it (to check the tunnel through the hostname), and it removes the `tunnel` release when done. Every other package runs unit tests, static checks and offline tests only; a local `docker build` that touches no cluster is allowed after the Docker rule's checks. During I1, nothing else touches kind.

### 13.5 Calendar

| Date | Work |
|---|---|
| 7 Dec | This plan; B0, A3 and C1 done; A1 started; the spec changes drafted; briefs for A2, A4 and A5 |
| 8 Dec | A1, A2, A4, A5 at once once the tag is on GitHub; B1, B3 then B2 once the spec change is committed |
| 9 Dec | Merges; A2's image pin; I1 on kind, Vercel through the hostname |
| 10 Dec | E1 on EKS: bootstrap, demo check, four runs, a first video take |
| 11 Dec | Buffer, or a second EKS session for the video |
| 12 to 15 Dec | Video, no later than 15 Dec; Chapter 4 extension in its own chat |
| 16 Dec | Submission |

---

## 14. Rules every brief carries

1. The Docker rule (D236, step 1 as amended by D273), quoted in full; wait for the user to start Docker Desktop and never use another Docker engine.
2. Work only in the package's worktree and owned files (13.3). `git worktree list` at the start of every session.
3. Commits `demo-<package>/N: <what>`, named paths only, never `git add -A`. Annotated tags only where the brief says. No push.
4. No `terraform`, `eks-up.sh`, `eks-down.sh`, AWS call, Cloudflare call or Vercel call. Never print a token or a key.
5. Respect the kind lock (13.4).
6. Plain ASCII in reports. Claude Code never writes report prose.
7. In the application repository: Node 24 through `fnm use 24`; spec files are read-only; a new dependency needs its log entry first.
8. Stop reports go in `docs/checkpoints/demo-<package>.md`, with "Facts for the next package" and "Requests to other packages".
9. Dev notes: each package keeps its own `docs/dev-notes/demo-<package>.md` (an owned file). Note numbers are reserved per package so parallel work never collides: application B0 CC-128 to CC-139, B1 CC-140 to CC-149, B3 CC-150 to CC-159, B2 CC-160 to CC-179. B0 adds one row to `docs/dev-notes/IMPLEMENTATION_NOTES.md` covering `demo-*.md`; no other package edits that file, and its "Current state" block is updated by the user after the last application merge. The infrastructure repository keeps its append-only `docs/implementation-notes.md`: each package appends one entry headed `## YYYY-MM-DD · DEMO-<package> · <phase>` in its stop-report commit, and resolves any merge conflict there by keeping both entries.
10. No script reads a terminal (`/dev/tty`, `read` from stdin for a confirmation). A choice a script cannot make alone is a flag.

---

## 15. Session checklist (kind or EKS)

1. `demo-key.sh new`; share the key with the people who will press buttons.
2. Make sure the other cluster has no `tunnel` release.
3. Bootstrap (EKS: `eks-up.sh`, then `bootstrap-eks.sh`, which installs Traefik and `demo-control`).
4. `tunnel-up.sh kind|eks` (on kind, usually with `--other-unreachable-ok`); open `https://fyp-api.<domain>/api/loadgen/status` and `https://fyp-control.<domain>/api/demo/status` in a browser.
5. Open the Vercel URL, go to `/demo`, check the key, run `slow-recovers` reactive first (cheapest), then the others.
6. Grafana by port-forward as before.
7. End: `demo-fetch.sh` if the evidence is wanted; `tunnel-down.sh`; on EKS, `eks-down.sh`.

---

## 16. Risks

1. **The contract slips.** Done; what remains is the push of the tag before any infrastructure package resolves it.
2. **Exec latency on EKS** (4 to 14 s per exec, item 97). Milestones read through exec (the act, the issuer result, `summary`) arrive late; they are placed by their own timestamps, so the chart is right once they arrive. Live milestones that matter on stage (promotion) come from Patroni `/cluster` through the pods proxy.
3. **The tunnel is down at the viva.** Fallback order: the laptop mode (10.3) on the same hostnames; then kind on the laptop with the same tunnel.
4. **Campus Wi-Fi blocks Cloudflare or Vercel.** Test on campus before the video and the viva; phone hotspot as backup.
5. **Two connectors on one tunnel.** `tunnel-up.sh` refuses; the checklist repeats it.
6. **A forgotten frozen container after a crash of the API.** The issuer kills it by design; the recovery check on start blocks new runs until the cluster is clean.
7. **Lab budget.** About USD 20 left before the personal account; check it after E1.
8. **Writing time.** The video and Chapter 4 compete with I1 and E1 for 9 to 15 Dec.
9. **The lockout can be triggered by anyone.** Five wrong keys a minute keep the controls locked for everyone. The hostname is not published and the tunnel exists only during a session; if it happens on stage, `tunnel-down.sh` and `tunnel-up.sh` with a new key end it.
10. **Two APIs on one cluster.** The laptop launcher refuses while the in-cluster API has replicas; the recovery check blocks a run if the Load Generator is already running.

---

## 17. Open items

| Item | Question | Leaning |
|---|---|---|
| Video storyline (OQ92) | Which runs, in which order, and what is said during each reset | Proactive `slow-then-crash` first, then talk the trade-off through the reset, then proactive `slow-recovers` (the false failover). A run sheet is written after E1 |
| Demo evidence | Is any demo run evidence used in the report | No: demo runs produce no results (Chapter 5 untouched). Screenshots and the video only |
| Report text (OQ94) | Chapter 4 describes the console, the tunnel and the in-cluster API | The Chapter 4 chat, from this plan |
| Detection figures | How the console shows the 0.25 detection rates, which mix scenarios (TP 0.500 counts 5 `slow-then-crash` and 5 `crash` references) | Per-scenario counts where the pack states them, with the mixed rate labelled by what it counts (C1 follow-up) |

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