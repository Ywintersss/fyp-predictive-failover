# FYP Part 2 demo console phase plan

Version 1.0, 7 December 2026, "wallet live demo console" chat. Written from the handoff of 5 Dec, the two context pass reports of 7 Dec (`docs/checkpoints/demo-context-infra.md` in the infrastructure repository, `docs/checkpoints/demo-context-app.md` in the application repository) and the user's choices on 7 Dec.

This plan covers the live demo console: a page in the wallet where the user and both supervisors start a demo run, pick the reactive or proactive arm, inject the fault, and watch failures, the failover and a short report, with the other arm's recorded evaluation run shown alongside. It is for the viva (January 2027) and the video (by 15 Dec 2026), and it goes into the submission (16 Dec 2026).

The decision register wins wherever this plan and the register differ. This work's entries go in Volume 5 (`claude/FYP_Part2_Decision_Register_Vol5_v1.0.md` or later) from D360. Section 2 lists them with their proposed IDs; they are written when the user confirms the register update.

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

### 2.2 Decided for this work (to be written as D360 onward)

| Proposed ID | Decision | Notes |
|---|---|---|
| D360 | The wallet gets a live demo console. The user and both supervisors use it at once; anyone can watch and send their own transfers | Two feeds: the Load Generator's traffic, and each person's own transfers in a separate lane. Part of the submission and the video. Chapter 4 is extended; Chapter 5 is untouched |
| D361 | One live arm runs; the other arm's recorded evaluation run is replayed beside it, aligned at injection | One cluster cannot host both arms. Back-to-back live runs stay possible |
| D362 | Demo scenarios: `slow-then-crash` and `slow-recovers` at threshold 0.25, presented as the trade-off | 0.25 crossed on every slow reference (TP 5, FP 10). The fault button launches the whole scenario, freeze watcher included |
| D363 | A guided sequence: the arm is fixed at Start; Inject fault works once, after warm-up; Abort works until the reset starts; a visible reset phase | Stops presses in the wrong order |
| D364 | Controls need a demo key. One run at a time (409 when busy) | Watching and own transfers need no key |
| D365 | The Experiment Control API runs in the cluster (namespace `experiment`). The same code also runs on the laptop in WSL, chosen by one setting | User's choice, 7 Dec. Matches IR Figure 2.4; the laptop mode is the fallback |
| D366 | The cluster is reached from the internet through a Cloudflare named tunnel on the user's domain. A `cloudflared` connector runs inside the cluster and dials out. Traefik is installed on EKS as `ClusterIP`. No load balancer | Replaces the load balancer of the 5 Dec design. Same hostnames on kind and EKS |
| D367 | The wallet is hosted on Vercel. Fixed rewrites send `/api/demo/*` to `fyp-control.<domain>` and every other `/api/*` to `fyp-api.<domain>` | The hostnames never change, so Vercel is configured once |
| D368 | L1 gains `mode` (`evaluation` or `demo`, null while idle). The wallet freezes while L1 is unknown, or while `state` is `running` and `mode` is not exactly `"demo"`. A missing or unknown `mode` counts as evaluation | Amends D32 and D198. D198's reason (proof the switch was off for every evaluation run) lapsed when the last of the 32 runs finished on 3 Dec with the freeze on |
| D369 | Demo runs keep `r-` run IDs. They are told apart by `mode`, by the manifest, and by their own evidence folder; they never enter `docs/evidence/matrix/` | The frozen control plane, the event envelope and the harness all require `r-`. Replaces the `demo-` prefix of the 5 Dec design |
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

## 4. Contract v0.4.0 (package B0)

Additive only. `events.py` and the run ID pattern do not change.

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

No `model_config` change (`extra` stays `ignore`).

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

class DemoError(BaseModel):
    code: Literal["busy", "bad_key", "wrong_phase", "not_running", "blocked", "rate_limited"]
    message: str
    status: DemoStatus | None
```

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
    pack_figures: list[Figure]    # the results-pack figure for this scenario and arm
    source_sha256: str            # of the run's analysis.json
```

### 4.5 Stub routes and release

1. `app.py` gains stub routes (501) so the models reach `openapi.json` and the frontend's types: `GET /api/demo/status`, `GET /api/demo/live`, `GET /api/demo/auth`, `POST /api/demo/runs`, `POST /api/demo/runs/current/fault`, `POST /api/demo/runs/current/abort`, and `GET /ghosts/{ghost_id}.json` returning `GhostRun`. The API's own version goes from 0.1.0 to 0.2.0 (`contract/README.md:35`).
2. The models import nothing from `app.py`, so the Load Generator and the Control API import them without FastAPI's app.
3. Release steps as in the application context pass, B2.4: version 0.4.0, tests, `export_openapi.py`, `npm run gen:api`, annotated tag `contract-v0.4.0` before the push.
4. **The services pin.** A push that touches `contract/` triggers the services image build, which pins `0.3.0` in five places. B0 moves them to 0.4.0 and the services version to 0.2.1 so CI passes. The new services image is built and not deployed; both clusters keep `0.2.0-256e24e`.

---

## 5. The Experiment Control API (package A5)

### 5.1 Where it runs

One Python package, `infra/demo/` (uv, Python 3.13, FastAPI, uvicorn), with one setting, `DEMO_TARGET`:

| `DEMO_TARGET` | Where | Cluster access | Load Generator feed | Demo key from | Evidence folder |
|---|---|---|---|---|---|
| `incluster` (default in the image) | Pod `demo-control` in `experiment` | Its ServiceAccount (Section 9) | `http://loadgen.experiment.svc.cluster.local:8080` | Secret `demo-key` | `emptyDir` at `/opt/fyp/docs/evidence/demo`, copied out by `demo-fetch.sh` |
| `eks` | WSL, through `eks-run.sh` | The laptop's kubeconfig | A `kubectl port-forward` to `svc/loadgen` that the API keeps alive | `~/.fyp-demo-key` | `docs/evidence/demo/` |
| `kind` | WSL | kind's kubeconfig | Same port-forward | Same file | Same folder |

In the laptop modes, a second `cloudflared` on the laptop carries `fyp-control.<domain>` (Section 10.3).

### 5.2 Routes

| Route | Key | Answers |
|---|---|---|
| `GET /api/demo/status` | No | `DemoStatus` |
| `GET /api/demo/live?after_s=<int>` | No | `LiveFeed` from the cache; 404 `not_running` unless a demo run is between `warming_up` and `reporting` and L1 says `mode` `demo` |
| `GET /api/demo/auth` | Yes | 204, or 401 `bad_key` |
| `POST /api/demo/runs` with `DemoStartRequest` | Yes | 202 `DemoStatus`; 409 `busy`; 401; 503 `blocked` |
| `POST /api/demo/runs/current/fault` | Yes | 202; 409 `wrong_phase` unless the phase is `fault_armed` and the fault has not been pressed |
| `POST /api/demo/runs/current/abort` | Yes | 202; 409 `not_running` when idle, blocked or already resetting |
| `GET /healthz` | No | 200 |

Rules:

1. The key travels in the `X-Demo-Key` header, never in a URL. It is compared in constant time. After 5 wrong keys from anyone in 60 s, every keyed route answers 429 `rate_limited` for 60 s.
2. The server decides the threshold from the arm: proactive is `act` at 0.25, reactive is `log` at 1.0. Nothing from the request reaches a shell except the two values of `arm` and `scenario`, each checked against its fixed list.
3. One run at a time, held by an in-process lock. The Deployment has 1 replica and `strategy: Recreate`, so two pods never hold two locks.
4. The live cache: once a second while a demo run is between `warming_up` and `reporting`, the API reads the Load Generator's live route with `after_s` and keeps the whole run's seconds in memory. Browsers read the cache, so the Load Generator sees one request a second however many people watch.
5. **Recovery on start.** Before answering anything but `/healthz`, the API checks for a NetworkChaos in `data`, a frozen cgroup on any Patroni member, a running Load Generator, and a control plane that is armed. If any is found it enters `blocked` with a message naming it. `blocked` clears only when a later check finds all four clear (the check repeats every 30 s). The API never thaws a frozen container; the existing kill-frozen recovery is the only way out, run by the user.

### 5.3 The interface between the API and `demo-run.sh`

The API starts `demo-run.sh` as a child process in its own process group, and A4 and A5 build against this interface in parallel:

```
demo-run.sh --arm reactive|proactive --scenario slow-then-crash|slow-recovers --dir <run_dir>
            [--designated <pod>] [--fault-timeout-s 180]
environment: FYP_TARGET=incluster|eks|kind
```

1. **Output.** One JSON object per line on stdout; anything else goes to stderr and the run's log file.
   - `{"type": "run_id", "run_id": "r-..."}`
   - `{"type": "phase", "phase": "<DemoPhase>", "at": "<iso>", "message": "..."}`
   - `{"type": "milestone", "kind": "<MilestoneKind>", "at": "<iso>"}`
   - `{"type": "injection", "at": "<iso>"}` (the netem-seen stamp; the API computes every `t_inj_s` from it)
   - `{"type": "report", "report": {<DemoReport>}}`
   - `{"type": "error", "message": "..."}`
2. **Inject.** When the script reaches `fault_armed`, it polls every 0.2 s for the file `<run_dir>/inject`, which the API creates on the fault route. If the file has not appeared after `--fault-timeout-s`, the script aborts.
3. **Abort.** The API sends SIGTERM to the process group. The script's trap stops the load, deletes the NetworkChaos, sets the control plane back to `log` 1.0, waits for any freeze issuer to finish its kill (never a thaw), then runs the reset, and exits 3.
4. **Exit codes.** 0 completed; 1 error; 2 gate failed; 3 aborted.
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
| 5 | `reporting` | At injection + 83.041 s: `loadgen stop`; `netchaos.sh delete` and `check`; control plane disarm and back to `log` 1.0; issuer result (`primary_frozen` time); the act time from the control plane's lines; `patronictl history` for the promotion row; `loadgen summary` for the report; emit `report` | 0.5 to 1 min |
| 6 | `resetting` | Wait for a killed member to stream again; switchback to the designated member; wait out 60 s of quiet | 1.5 to 2 min |

Start to report is about 5 to 6.5 min; with the reset, 7 to 8.5 min.

Rules:

1. The designated leader is the session's us-east-1b member, found once at the first Start and kept for the session (correction 49.1.3), not the script's `patroni-0` default.
2. Everything from injection to injection + 83.041 s matches the evaluation scenario: Fe 5 ms on all of the target's egress, the freeze at netem-seen + 45 s, the kill `ttl + 10` after the confirmed freeze, threshold 0.25 for the proactive arm.
3. The outcome rule matches D300: a promotion of a different member inside the window is `failover` (`false_failover` for `slow-recovers`); none is `no_failover`.
4. The run's folder is `<evidence>/demo/<run_id>/`. Nothing is written to `docs/evidence/matrix/` or `docs/evidence/runs/`.
5. On EKS from the laptop, `demo-run.sh` runs through `eks-run.sh`, whose `ALLOWED` list gains it (A3).

---

## 7. Load Generator 0.3.0 (package A2)

1. **`mode`.** `StartRequest` gains `mode: RunMode = evaluation` (it forbids extras, so it must be declared). `Run`, `RunParams`, the manifest and `Controller.status()` carry it; L1 returns it. `loadgen start --mode demo`. With no `--mode`, behaviour and output are exactly as in 0.2.0 apart from the new field.
2. **Live feed.** `GET /api/loadgen/live?after_s=<int>` returns `LiveFeed`. It answers any cluster client (no `local_only`) and 404 unless a run is active with `mode` `demo`. Per-second buckets are kept in `_record` (a dict increment per request, keyed by the whole second of `done` since load start); the 20 latest `AckRecord`s in a `deque(maxlen=20)`. No Ingress rule is added; the route is reached only inside the cluster or through a port-forward.
3. **`summary`.** `loadgen summary --run <run_id> --from <iso> --promotion <iso|none>` reads `/runs/<run_id>/acks.jsonl` inside the pod and prints one JSON object: `failed_transfers` in [from, from + 83.041 s], `first_failed_at` (the first transfer at or after `from` that was not acknowledged), `first_ack_after_promotion_at` (the first acknowledged transfer whose `done` is after the promotion). Run through `kubectl exec`, so the 6 MB file never leaves the pod.
4. **Contract pin** 0.4.0 in `pyproject.toml:32`, `uv.lock`, `cli.py:110`, `loadgen-image.yml:257` and `test_run_records.py:136`. Version 0.3.0; a new image through CI, pinned in both value files.
5. Tests: L1 with and without `mode`; the live route's 404 outside demo runs and its buckets under a synthetic run; `summary` on a fixture with a gap; the run routes still refuse non-local clients.

---

## 8. In-cluster mode for the shared scripts (package A3)

1. New target `FYP_TARGET=incluster`. It is accepted only when `KUBERNETES_SERVICE_HOST` is set and no `KUBECONFIG` is set; it uses the EKS paths and values (`values-eks.yaml`, `eks-cal-1`, EKS timeouts); it never calls `lab_guard` or the AWS CLI; it skips the `*.eks.amazonaws.com` check.
2. `REPO_ROOT` comes from `FYP_REPO_ROOT` when set; `git` becomes optional, and `infra_commit` falls back to `FYP_IMAGE_REV`.
3. Scripts in scope: `cp-ctl.sh`, `netchaos.sh`, `freeze-kill.sh`, `switchover.sh`, `pre-run-gate.sh`, `db-reset.sh`, `lib/aws-lab.sh` and any library they source. `scenario-run.sh` and `loadgen-run.sh` are not changed.
4. `eks-run.sh`'s `ALLOWED` list gains `experiment/demo-run.sh`.
5. **The `kind` and `eks` targets behave byte for byte as before.** Every existing script test passes unchanged; new tests use a fake `kubectl` to show that `incluster` picks the EKS values, refuses when `KUBERNETES_SERVICE_HOST` is unset, and never calls `aws`.

---

## 9. Permissions for the in-cluster API (package A5)

ServiceAccount `demo-control` in `experiment`, token mounted only in this pod. Derived from the infrastructure context pass, A4.2, without `loadgen-run.sh`, `gate-snapshot.sh` and `routing-check.sh`, which `demo-run.sh` does not call.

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

No Secrets, no cluster-wide pod access. A test runs `kubectl auth can-i --as=system:serviceaccount:experiment:demo-control` for every row and for a list of things that must be refused (secrets in any namespace, exec into any other pod, delete pods).

**Limitation for the write-up.** Exec into `chaos-daemon` is root on the nodes, and exec into Patroni is superuser on the database. What keeps the internet-facing API safe is the closed menu, the key with its rate limit, one run at a time, and the tunnel existing only during a session.

### 9.1 The image

`fyp/demo-control`: Python 3.13 slim (the same pinned base as the Load Generator), `kubectl` 1.36.x with a pinned sha256 per architecture, `jq`, `bash`, and a copy of the repository subset the scripts need under `/opt/fyp` in the same layout (`infra/scripts/`, the value files they read, `infra/demo/`). `FYP_REPO_ROOT=/opt/fyp`, `FYP_TARGET=incluster`, `FYP_IMAGE_REV` from the build. linux/amd64 and linux/arm64, built by `demo-control-image.yml` modelled on `control-plane-image.yml`, pinned with `pin-image.sh`. Runs as a non-root user.

### 9.2 The chart

`infra/charts/demo-control/`: Deployment (1 replica, `Recreate`, on the `instruments` node with its toleration on EKS), Service `demo-control` port 8080, ServiceAccount, Roles, RoleBindings, ClusterRole, ClusterRoleBinding, `emptyDir` for evidence. The Secret `demo-key` is created by `tunnel-up.sh`, never by the chart. Installed by both bootstrap scripts after the Load Generator.

---

## 10. Reaching the cluster (package A1)

### 10.1 Traefik on EKS

A new values layer `infra/ingress/traefik-values-eks.yaml`: the same image pin and `versionOverride` as kind; no `hostPort`; `nodeSelector fyp.io/role: workload` with its toleration; `ClusterIP`. `bootstrap-eks.sh` gains a step that applies `namespace-ingress.yaml` through `eks_apply` and installs Traefik with `--disable-openapi-validation` (D222). `check-eks-values.sh` learns Traefik's pin.

### 10.2 The tunnel

1. The user creates one remotely managed tunnel, `fyp-cluster`, in the Cloudflare dashboard with two public hostnames: `fyp-api.<domain>` to `http://traefik.ingress.svc.cluster.local:80`, and `fyp-control.<domain>` to `http://demo-control.experiment.svc.cluster.local:8080`. The same names resolve on kind and EKS, so one tunnel serves both. The token goes in `~/.fyp-tunnel-token` (mode 600).
2. Chart `infra/charts/tunnel/`: Deployment `tunnel` in `ingress`, 1 replica, `cloudflared` pinned by digest (amd64 and arm64), `tunnel run` reading the token from Secret `tunnel-token`, on the `workload` node on EKS.
3. `tunnel-up.sh kind|eks` creates the two Secrets from `~/.fyp-tunnel-token` and `~/.fyp-demo-key`, installs the chart, and waits until `cloudflared` logs a registered connection. **It refuses if the other cluster has a `tunnel` Deployment** (both kubeconfigs are on the laptop), because two connectors on one tunnel split the traffic between two clusters. `tunnel-down.sh kind|eks` uninstalls it and deletes both Secrets.
4. `demo-key.sh new` writes a fresh short key to `~/.fyp-demo-key` (mode 600) and prints it once. Run it at the start of every session.
5. Nothing in this package prints a token or a key.

### 10.3 Laptop mode for the Control API

A second tunnel, `fyp-laptop`, carries `fyp-control.<domain>` to `http://localhost:8090` when the API runs in WSL. Switching modes is a dashboard change: move the `fyp-control` hostname from `fyp-cluster` to `fyp-laptop` (and back). `demo-control-local.sh kind|eks` starts the API with `DEMO_TARGET` set and the second `cloudflared` beside it.

### 10.4 Cloudflare settings that break proxied requests

Vercel's rewrite is a server-to-server request with no browser. If Bot Fight Mode or a managed challenge is on for these hostnames, Cloudflare answers with a challenge page and the console gets HTML instead of JSON. Turn both off for `fyp-api` and `fyp-control` (a WAF skip rule for the two hostnames). Cloudflare does not cache JSON responses by default; leave it so.

---

## 11. The wallet (packages B1, B2, B3)

### 11.1 Spec changes first

`SCREENS.md` and `DESIGN.md` are spec files that Claude Code does not edit on its own. This chat writes the changes before B1 starts:

1. `SCREENS.md` 1.5: the demo polls (status every 1 s on `/demo` and never frozen; live every 1 s only while the status phase is `warming_up` to `reporting`).
2. `SCREENS.md` 1.6: the new freeze rule (D368).
3. `SCREENS.md`: a new section for `/demo`.
4. `DESIGN.md`: the phase step list, the live chart, the key field and the new status chip kinds.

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

1. **Controls.** The key field (typed once, checked with `GET /api/demo/auth`, kept in `sessionStorage` through `lib/storage.ts`, sent as `X-Demo-Key` by a client middleware on the three keyed routes only). Scenario and arm as segmented controls, disabled once a run starts. Start, Inject fault (enabled only when `fault_enabled`) and Abort.
2. **Phase step list.** The eight phases with the current one marked; a 409 or 429 shown as an inline alert.
3. **Live chart.** Transfers per second, ok and failed, from `LiveFeed`, with the recorded run's curve on the same axes aligned at injection, and milestone markers for both. Built by B3.
4. **Own transfers.** A small send form between accounts 998, 999 and 1000, reusing `useMoneyRequest`, with each person's attempts and outcomes listed in their own lane.
5. **Report.** When the status carries a report: the live estimate (labelled "live estimate") beside the recorded run's figure and the results-pack figure with its statistic and n.
6. **Recent requests.** The 20 latest samples (B3).

If the status poll fails, the console shows "lost contact with the control API" and keeps the last state. It never treats a failed poll as idle.

### 11.5 Components (B3)

`frontend/src/components/demo/`: `LiveChart` (inline SVG, semantic tokens only, no raw hex, never colour alone: ok and failed differ by pattern and label too), `GhostOverlay` (draws a `GhostRun` on `LiveChart`'s axes), `MilestoneMarkers`, `RecentRequestsTable` (on `DataTable`). Props are fixed in B3's brief so B2 can build against them in parallel. No chart library.

---

## 12. The recorded runs (package C1)

`fyp-analysis ghost <run_dir> --ghost-id <id> --out <file>` writes one `GhostRun` as JSON:

1. Transfers acknowledged and not acknowledged per whole second from injection - 60 s to + 90 s.
2. Milestones from injection: act (the control plane line with `action_result`), primary frozen (`freeze_wall_ns_before` in `issuer.txt`), promotion (history row), first failed write, first acknowledgement after promotion.
3. `run_figures` from the run's own `analysis.json` (stat `single_run`, n 1); `pack_figures` from the results pack (Section 2 for the references, Section 7 for the live runs), each with its statistic and n.
4. `source_sha256` of the run's `analysis.json`.

Four files, from `038d`, `a87c`, `90b8` and `ee8a`, committed in the application repository at `frontend/public/ghosts/<ghost_id>.json`. The user copies them across; the evidence folders stay on the desktop.

---

## 13. Work packages

### 13.1 Dependencies

```
B0 contract v0.4.0 --> tag --> A2 pin, A5 models, B1, B2, B3 types
A3 in-cluster mode --> A4 tests in pod mode, A5 image
A2 Load Generator  --> A4 (`--mode`, `summary`), A5 (live feed)
A4 + A5 + A1       --> I1 integration on kind --> E1 EKS session
C1                 --> B3 fixtures (B3 can start on a hand-made fixture)
```

Every package can start on 8 Dec morning against this plan's interfaces. A2, A5, B1, B2 and B3 switch to the real contract once `contract-v0.4.0` is tagged (B0 goes first and is short).

### 13.2 Packages

Estimates are the expected time, not the worst case.

| Package | Repository | Scope (plan section) | Expected | Waits for | Status |
|---|---|---|---|---|---|
| B0 | Application | Contract v0.4.0, stub routes, services pin to 0.4.0 and version 0.2.1, tag (4) | 3 h | nothing | Not started |
| B1 | Application | Freeze change and tests, guard exemptions, `demo-active` mock, `vercel.json`, seed account IDs 998 to 1000 as constants (11.2, 11.3) | 2 to 3 h | B0 tag, spec changes | Not started |
| B2 | Application | `/demo` page, key handling, controls, phase step list, own-transfer lane, report, mocks of the demo routes (11.4) | 5 to 7 h | B0 tag, spec changes; B3's props | Not started |
| B3 | Application | `LiveChart`, `GhostOverlay`, `MilestoneMarkers`, `RecentRequestsTable` (11.5) | 3 to 4 h | B0 tag | Not started |
| A1 | Infrastructure | Traefik on EKS, tunnel chart, `tunnel-up.sh`, `tunnel-down.sh`, `demo-key.sh`, kind check through the hostname (10) | 2 to 3 h | the user's tunnel token | Not started |
| A2 | Infrastructure | Load Generator 0.3.0 (7) | 2 to 3 h | B0 tag for the pin | Not started |
| A3 | Infrastructure | In-cluster mode for the shared scripts (8) | 2 to 3 h | nothing | Not started |
| A4 | Infrastructure | `demo-run.sh` (5.3, 6) | 4 to 5 h | A2 and A3 merged for its tests | Not started |
| A5 | Infrastructure | Control API, image, CI, chart, RBAC, laptop launcher (5, 9, 10.3) | 5 to 6 h | B0 tag | Not started |
| C1 | Infrastructure | Ghost export and four files (12) | 2 h | nothing | Not started |
| I1 | Infrastructure, with the user | Integration on kind: both scenarios, both arms, abort, double start, freeze with an evaluation-mode L1, Vercel through the hostname | 3 to 4 h | all of the above | Not started |
| E1 | The user, with Claude Code | EKS session: bootstrap with Traefik, demo-control and the tunnel, four demo runs, a video take | one lab session | I1 | Not started |

Inside a package, Claude Code may use subagents for parts that touch different files. Two subagents never edit the same file.

### 13.3 Worktrees, branches and file ownership

Each package works in its own worktree: `../fyp-predictive-failover-<package>` on branch `demo/<package>` in WSL, or `D:\Projects\FYP\wallet-app-<package>` on branch `demo/<package>` on Windows. A package changes only the files it owns:

| Package | Owns |
|---|---|
| B0 | `contract/**`, `services/pyproject.toml`, `services/uv.lock`, `services/wallet_services/cli.py`, `services/tests/unit/test_cli.py`, `.github/workflows/wallet-services-image.yml`, `frontend/src/api/schema.d.ts` |
| B1 | `frontend/src/app/runStatus.tsx`, `frontend/src/test/guards.test.ts`, `frontend/src/mocks/handlers.ts`, `frontend/src/mocks/scenarios.ts`, `vercel.json`, `frontend/src/demo/accounts.ts` |
| B2 | `frontend/src/pages/DemoPage*`, `frontend/src/demo/**` (except `accounts.ts`), `frontend/src/mocks/demoHandlers.ts`, `frontend/src/routes.tsx`, `frontend/src/app/MainNav.tsx` |
| B3 | `frontend/src/components/demo/**` |
| A1 | `infra/ingress/**`, `infra/charts/tunnel/**`, `infra/scripts/tunnel-*.sh`, `infra/scripts/demo-key.sh`, `infra/scripts/bootstrap-eks.sh`, `infra/scripts/bootstrap-local.sh`, `infra/scripts/check-eks-values.sh` |
| A2 | `infra/loadgen/**`, `.github/workflows/loadgen-image.yml`, the Load Generator's pins in `infra/charts/loadgen/values-*.yaml` |
| A3 | the scripts in Section 8, item 3; `infra/scripts/eks-run.sh`; their tests |
| A4 | `infra/scripts/experiment/demo-run.sh` and its tests |
| A5 | `infra/demo/**`, `infra/charts/demo-control/**`, `.github/workflows/demo-control-image.yml`, `infra/scripts/demo-control-local.sh`, `infra/scripts/demo-fetch.sh`, `pin-image.sh`'s table |
| C1 | `infra/analysis/**` |

A file that two packages need goes to its owner as a request in the stop report. Install steps for `demo-control` in the bootstrap scripts are A1's, from A5's request.

Merge order to `main`: application B0 (and the tag), B1, B3, B2; infrastructure A3, A1, A2, C1, A5, A4. Each merge is the user's, after the package's stop report is accepted.

### 13.4 The kind lock

Several packages at once must not share the kind cluster `fyp`. Before I1, only A1 may use it (to check the tunnel through the hostname), and it removes the `tunnel` release when done. Every other package runs unit tests, static checks and offline tests only. During I1, nothing else touches kind.

### 13.5 Calendar

| Date | Work |
|---|---|
| 7 Dec | This plan; the spec changes; the briefs; the user creates the tunnel and saves the token |
| 8 Dec | B0 first; A1, A3, C1 at once; A2, A5, B1, B3 once B0 is tagged; B2 when the spec changes are in |
| 9 Dec | A4; merges; I1 on kind, Vercel through the hostname |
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

---

## 15. Session checklist (kind or EKS)

1. `demo-key.sh new`; share the key with the people who will press buttons.
2. Make sure the other cluster has no `tunnel` release.
3. Bootstrap (EKS: `eks-up.sh`, then `bootstrap-eks.sh`, which installs Traefik and `demo-control`).
4. `tunnel-up.sh kind|eks`; open `https://fyp-api.<domain>/api/loadgen/status` and `https://fyp-control.<domain>/api/demo/status` in a browser.
5. Open the Vercel URL, go to `/demo`, check the key, run `slow-recovers` reactive first (cheapest), then the others.
6. Grafana by port-forward as before.
7. End: `demo-fetch.sh` if the evidence is wanted; `tunnel-down.sh`; on EKS, `eks-down.sh`.

---

## 16. Risks

1. **The contract slips.** Everything waits on B0. It is small and goes first; the other packages start against Section 4 and swap in the tag.
2. **Exec latency on EKS** (4 to 14 s per exec, item 97). Milestones read through exec (the act, the issuer result, `summary`) arrive late; they are placed by their own timestamps, so the chart is right once they arrive. Live milestones that matter on stage (promotion) come from Patroni `/cluster` through the pods proxy.
3. **The tunnel is down at the viva.** Fallback order: the laptop mode (10.3) on the same hostnames; then kind on the laptop with the same tunnel.
4. **Campus Wi-Fi blocks Cloudflare or Vercel.** Test on campus before the video and the viva; phone hotspot as backup.
5. **Two connectors on one tunnel.** `tunnel-up.sh` refuses; the checklist repeats it.
6. **A forgotten frozen container after a crash of the API.** The issuer kills it by design; the recovery check on start blocks new runs until the cluster is clean.
7. **Lab budget.** About USD 20 left before the personal account; check it after E1.
8. **Writing time.** The video and Chapter 4 compete with I1 and E1 for 9 to 15 Dec.

---

## 17. Open items

| Item | Question | Leaning |
|---|---|---|
| Video storyline | Which runs, in which order, and what is said during each reset | Proactive `slow-then-crash` first, then talk the trade-off through the reset, then proactive `slow-recovers` (the false failover). A run sheet is written after E1 |
| Demo evidence | Is any demo run evidence used in the report | No: demo runs produce no results (Chapter 5 untouched). Screenshots and the video only |
| Report text | Chapter 4 describes the console, the tunnel and the in-cluster API | The Chapter 4 chat, from this plan |

---

## Appendix A: figures the console shows

All from `docs/writeup/results-pack.md`, EKS, threshold 0.25 for the proactive arm.

| Figure | Value | Statistic, n | Section |
|---|---|---|---|
| `slow-then-crash` reactive MTTR | 19.460 s (19.228 to 20.234) | mean, n 5 | 2 |
| `slow-then-crash` reactive failed transfers | 766 to 783 | range, n 5 | 2 |
| `slow-then-crash` proactive MTTR | 2.760 s (2.102 to 3.094) | mean, n 3 | 7 |
| `slow-then-crash` proactive failed transfers | 76, 107, 124 | each run, n 3 | 7 |
| Detection at 0.25 | TP 5, FN 5, FP 10, TN 0; FP rate 1.000 | counts, n 20 | 3 |
| `slow-recovers` proactive (`90b8`) | 107 failed transfers, 3.188 s disruption | single run | 7 |
| `slow-recovers` references | 0 failed transfers | each run, n 5 | 2 |

Recorded runs: `038d` MTTR 19.277 s, 781 failed; `a87c` MTTR 3.085 s, 124 failed; `90b8` 107 failed, 3.188 s; `ee8a` 0 failed.

Load: 50 requests a second in total, about 35 of them transfers.
