# FYP Part 2 control plane phase plan

Version 1.3, 26 November 2026, Chat 34. Version 1.3 records the web stack (Section 3, brief correction 11); nothing else changed. Version 1.2 applied the context pass (`docs/checkpoints/p6-context.md`) and D269 to D273: the signal sources and expressions (4.2), the scheduled switchover (4.4), kind placement (3.1), the score panel's id (3, 4.6), correction 53 first (5, 7), and the slow-fault facts (8, 9). Version 1.1 added the repository copy at `docs/plans/` (Section 1, item 7). Covers phase 6 of `FYP_Part2_Build_Plan.md`: the predictive control plane, built on kind, carried to EKS in session 4 (2 Dec) and calibrated in session 5 (3 Dec), with its score settings frozen on 4 Dec (D258).

The decision register wins wherever this plan and the register differ. Phase 6's decisions are D259 to D273 in Volume 4 (`claude/FYP_Part2_Decision_Register_Vol4_v1.1.md`), which also holds D258 and the live list of open questions. The AWS phase plan (`claude/FYP_Part2_AWS_Phase_Plan.md` v1.6) still governs every EKS session: its environment (Section 4), session rules (D252), manual steps (Section 7) and risks (Section 9) apply here unchanged.

Phase 6 is done when, on kind, a health score crossing its threshold triggers a Patroni switchover, the proactive and reactive modes can be toggled, and every evaluation is logged with its signals, score, threshold and time (build plan exit; IR Cycle 5; SR1 to SR3). Target: 30 Nov. The EKS run on 2 Dec and the calibration on 3 Dec belong to this plan because they settle the score, but the phase is judged on kind (D268).

---

## 1. How to use this file

1. Every chat that works on phase 6 reads this plan first, then the register entries it cites.
2. Phase 6 has one context pass and one brief, both in the infrastructure repository (D134, D143). The brief starts its own corrections at 1.
3. Claude Code builds and tests on kind and may run anything read-only on EKS through `eks-run.sh` (D229). It never changes AWS: the user runs `eks-up.sh` and `eks-down.sh` under D252's time rules.
4. Every context pass and brief carries the Docker rule (D236), quoted in full.
5. The chat that closes a step updates its status in Section 5. The chat that closes the phase updates the build plan's phase 6 row.
6. Phase 7 is planned in its own chat on 28 Nov. Section 8 lists what phase 6 must hand it.
7. A copy of this plan lives in the infrastructure repository at `docs/plans/FYP_Part2_Control_Plane_Phase_Plan.md`, committed on its own (`docs: phase 6 control plane plan v<version>`) before the context pass and again whenever the version changes. The Project Knowledge copy (`claude/FYP_Part2_Control_Plane_Phase_Plan.md`) is the one chats edit; if the two differ, the higher version wins. Paths starting `claude/` name Project Knowledge files, which do not exist in the repository. Context-pass prompts stay out of the repository, as in phase 5; their reports go to `docs/checkpoints/`.

---

## 2. Decisions this plan rests on

### 2.1 Earlier decisions

| Group | Decisions |
|---|---|
| Method | D58 (no learned model; the threshold on a composite score is the only knob; the trigger is Patroni's own switchover), D59 (kind timings are not measurements) |
| Platform and images | D71 (one public registry, digests only), D75 (multi-arch for Graviton), D83 (`data-layer` never changed), D223 (standalone `values-eks.yaml` with the image check) |
| Observability | D91 to D101, D96 (5 s scrape and evaluation interval), D257 (EKS dashboard evidence comes from exported series) |
| Code layout | D181 and D184 (the Load Generator's folder, image and workflow: the pattern the control plane copies) |
| Timing and evidence | D224 (wall-clock stamps placed on `t_s` through `lib/issue_time.py`), D247 (chunked copy-out) |
| Baseline | D254 (C3; observation window 83.041 s, final) |
| EKS sessions | D229, D252, D256 (correction 53 gates session 4) |
| Calendar | D210, D258 |

### 2.2 Decided in Chat 34 (Volume 4)

| ID | Decision | Notes |
|---|---|---|
| D259 | Signals come from Prometheus; Patroni's REST interface is used only to find the leader and to request the switchover | Closes OQ47. As IR Section 2.3.6 specifies |
| D260 | Two signals: replication lag read from the leader's own `pg_stat_replication`, and p95 write latency. Never panel 5's expression, never the Load Generator | Practitioner finding F2 and IR Section 4.2 gap 2 |
| D261 | Score: each signal averaged over a 30 s window, scaled 0 to 1 between its steady level and its level under the slow fault, clamped; weighted sum, starting 0.5 / 0.5; evaluated every 5 s | Every value is a placeholder until 3 Dec; frozen 4 Dec |
| D262 | The threshold's sweep range comes from calibration, not from survey Q6 | Deviation-log line (item 106) |
| D263 | Switchover through `POST /switchover` with no candidate, so Patroni picks the replica; one action per armed run; 120 s cooldown; no action without a streaming replica | Closes Q3 |
| D264 | Three modes: `act`, `log` and `recommend` (stretch). The reactive arm is the control plane in `log` mode. Mode and threshold are pinned while a run is armed | SR1; IR Figure 3.2 |
| D265 | Every evaluation is one JSON line on the control plane's own volume; score, threshold, mode and signals are also exported as metrics | Closes OQ53. SR2, SR3 |
| D266 | Code in `infra/control-plane/` (own uv project, Dockerfile and image workflow), chart in `infra/charts/control-plane/`, analysis code in `infra/analysis/`; the score is a pure function the analysis code imports | Closes OQ32 |
| D267 | Phase 6 work on `fyp` runs at C3 | Q4 |
| D268 | Phase 6 acceptance on kind (Section 5, step 3); the slip rule of D258 | |
| D269 | `repl_lag` from one `postgres_exporter` in `monitoring`, through HAProxy's write port, with a custom `pg_stat_replication` query in seconds; reads as the Patroni superuser, its password copied into `monitoring` | Item 108 |
| D270 | `write_p95` from the transaction service's `wallet_request_seconds` histogram on `/api/transfers`; the quantile over `rate[30s]` is the window value; NaN or empty is stale | Closes OQ68. Item 107 |
| D271 | The switchover is scheduled 2 s ahead and sent to a streaming replica; latched before sending; confirmed from `/cluster`; cancelled if still pending after 15 s | Amends D263. Item 109 |
| D272 | Correction 53 is done first on 27 Nov, before any phase 6 code | Gate for 2 Dec (D256) |
| D273 | The Docker rule's step 1 uses `ps -eo pid,args \| grep '[d]ocker-desktop-user-distro'` | `pgrep -f` matched the agent's own shell |

---

## 3. What lives where

| Component | Lives in | Deployed by | Notes |
|---|---|---|---|
| Control plane source, tests, Dockerfile | `infra/control-plane/` (uv project `fyp-control-plane`, version 0.1.0) | Image built by CI | D266. Python with Starlette and uvicorn, the Load Generator's stack (brief P1, correction 11). IR Section 2.3.6 names FastAPI, which is built on Starlette; the write-up names the stack as built |
| Control plane image | ECR Public `fyp/control-plane`, tagged `<version>-<sha7>`, pinned by index digest | New workflow `control-plane-image`, modelled on `loadgen-image` | Multi-arch (D75). Needs a new ECR Public repository and the CI role's policy extended (user, D124's pattern) |
| Chart | `infra/charts/control-plane/` with `values.yaml`, `values-local.yaml`, `values-eks.yaml` | `bootstrap-local.sh` on kind; `bootstrap-eks.sh` on EKS (a new step, `helm install --disable-openapi-validation`, D222) | Placement on the `instruments` node (P1); `check-eks-values.sh` covers it |
| Evaluation log | The control plane's own PersistentVolume, one JSONL file per armed run | Written by the control plane | Copied out with D247's chunked copy-out |
| Score metrics | Prometheus static job (D95's style) | `observability` chart | Panel 13 draws score and threshold (id 3 is "Scrape health") |
| `postgres_exporter` | `observability` chart, `monitoring` namespace, Secret `postgres-exporter` from `create-exporter-secret.sh` | Both bootstraps | D269. Panel 14 draws its lag |
| Operator script | `infra/scripts/cp-ctl.sh` (status, config, arm, disarm, fetch) | The user, Claude Code, phase 7's harness; on EKS through `eks-run.sh` | Added to `eks-run.sh`'s list (D229) |
| Analysis code | `infra/analysis/` (uv project; imports the score function from `fyp-control-plane`) | Run on the laptop | Also draws D257's plots. Needed before 5 Dec |

### 3.1 Placement

On EKS the control plane runs on the `instruments` node with Prometheus, Grafana and the Load Generator (AWS phase plan Section 3.1). Its reads therefore stay inside the cluster and never cross the laptop link (item 97), and its clock is the Load Generator's clock, which makes D224's conversion exact on EKS. On kind no node carries `fyp.io/role`; it runs on `fyp-control-plane` with the control-plane node selector and toleration, as the Load Generator does. Its requests stay small (P1 proposes 100m CPU and 128Mi).

---

## 4. Design

### 4.1 The loop

IR Figure 2.3 maps to the code as follows. Only the last step touches the promotion path.

1. **Monitor.** Every 5 s (D96), query Prometheus for each signal over the last 30 s, with its sample count and the age of its newest sample.
2. **Analyse.** Reduce each signal to its window mean, scale it (Section 4.3) and sum the weighted values into a score between 0 and 1.
3. **Plan.** Compare the score with the threshold. Check the action gates (Section 4.4).
4. **Execute.** In `act` mode, when the score is at or above the threshold and every gate passes, request a switchover through Patroni's REST interface. In `log` mode, record what would have happened. In `recommend` mode, wait for approval (stretch).
5. **Record.** Write one JSON line for the evaluation, whatever the decision, and update the metrics.

A Kubernetes comparison helps here. The loop is a controller in the Kubernetes sense: it reads observed state, compares it with a target and acts to close the gap. The difference is that it never acts directly on the database. It asks Patroni, much as a Deployment controller writes a ReplicaSet and leaves the scheduler and the kubelet to place and start the pods. The AWS equivalent is a CloudWatch alarm that triggers an Auto Scaling policy rather than terminating instances itself. To see the Kubernetes version of this on `fyp`: `kubectl get rs -n wallet -o wide` lists the ReplicaSets the Deployment controller wrote, and `kubectl get events -n wallet --field-selector reason=Scheduled` shows the scheduler doing the placing.

### 4.2 Signals (D259, D260)

| Signal | What it measures | Source | Why |
|---|---|---|---|
| `repl_lag` | The largest replay lag in seconds across the replicas, as the leader's own `pg_stat_replication` reports it | `max(avg_over_time(fyp_pg_replication_replay_lag_seconds[30s]))`, from a `postgres_exporter` reaching the leader through HAProxy's write port (D269) | IR Sections 2.1.3 and 2.3.5. One scrape of one member, so no skew between members (item 99). Seconds, not bytes: at 50 transactions a second the byte lag stays tiny |
| `write_p95` | p95 latency of transfers over the window | `histogram_quantile(0.95, sum by (le) (rate(wallet_request_seconds_bucket{job="wallet",service="transaction",route="/api/transfers"}[30s])))` (D270) | F2 and IR Section 4.2 gap 2. It includes the account check, and failed requests too (item 107) |

Two rules hold for both:

1. Neither signal may come from the Load Generator. It is the instrument that measures MTTR and the disruption window; feeding it to the treatment would couple what is measured with what acts.
2. A signal with no sample in the last two scrape intervals is stale. The evaluation is logged with decision `skip_stale` and nothing acts. A frozen leader stops being scraped, so this is the expected record during freeze-then-kill.

Two consequences of the sources. Patroni 4.1.5 publishes no lag as the leader sees it, so the exporter is new; it is the `postgres_exporter` IR Figure 2.4 already draws. And the transfer histogram exists only after the first transfer since the transaction service started, so a fresh cluster logs `write_p95` as stale until the first run. A NaN (no transfer finished in the window) is stale too.

Stale is judged per signal. During freeze-then-kill the exporter's connection to the frozen leader hangs and `repl_lag` goes stale, while `write_p95` keeps rising. Acting on `write_p95` alone then would send a request towards a hung leader.

How to check a signal by hand, once its query is known (kind):

```bash
kubectl -n monitoring port-forward svc/prometheus 9090:9090 &
curl -s 'http://localhost:9090/api/v1/query' --data-urlencode 'query=<signal expression>' | jq .
```

### 4.3 Score (D261)

For each signal *i*, with window mean *x̄ᵢ* over the last 30 s (6 samples):

```
sᵢ = clamp( (x̄ᵢ − bᵢ) / (cᵢ − bᵢ), 0, 1 )
score = Σ wᵢ · sᵢ          with Σ wᵢ = 1
```

1. *bᵢ* is the signal's steady level: the 95th percentile of its 30 s window mean over a steady run at C3.
2. *cᵢ* is its degraded level: the median of its 30 s window mean while the slow fault is active.
3. Starting weights are 0.5 and 0.5. If calibration shows one signal does not move under the slow fault, the weights change once, on 3 Dec, and the change is recorded.
4. The threshold *θ* is a number between 0 and 1. The score crosses when `score ≥ θ`.
5. On kind every *b*, *c* and *w* is a placeholder (D59). Calibration on EKS on 3 Dec sets them; they are frozen with the signal list and the window on 4 Dec (IR Section 3.1.2).
6. The score is a pure function of the logged raw signals and the frozen parameters, kept in one module (`fyp_control_plane.score`). The analysis code imports the same module, so any logged evaluation can be recomputed exactly.

Common mistakes this form avoids:

1. Scaling against the signal's maximum ever seen. One spike would then squash every later value towards 0.
2. Taking the window's maximum. One slow scrape would push the score over the threshold on its own (rejected in D261).
3. Normalising per run. The scale would then differ between runs, and the same threshold would mean different things.

### 4.4 Action (D263)

When the score crosses in `act` mode, the control plane acts only if every gate passes:

1. The run is armed and has not acted yet (one action per armed run). Outside a run, at least 120 s have passed since the last action. That is longer than the observation window (83.041 s), so one opportunity can never hold two actions.
2. Patroni reports a leader, and at least one replica is streaming.
3. The leader's identity comes from Patroni's REST `/cluster`, read at that moment.

It then requests the switchover the way D271 sets out:

1. It sets the latch before sending.
2. It sends `POST /switchover` to a streaming replica, never to the leader, with the leader's name, no candidate, and `scheduled_at` 2 s ahead. Patroni answers 202 at once. With no candidate, Patroni lets the replicas race by WAL position, as in a reactive failover (R2), except that the maximum-lag check is skipped.
3. It reads `/cluster` every second for up to 15 s and records the result: switched (with the new leader and timeline), no change, or cancelled. A request still pending at 15 s is cancelled with `DELETE /switchover`.
4. It never retries within a run, and never promotes a node itself.

Why scheduled. The context pass showed that a plain `POST /switchover` blocks until the switchover is done, and that its key stays in etcd after the caller's timeout. Against a frozen leader, a request that timed out at 5 s still caused a switchover after the thaw, 8.6 s after it was sent. The log would have recorded a failed action that in fact happened. A scheduled request is answered at once, shows in `/cluster`, can be cancelled, and a leader that stays hung past `at + 1.5 * loop_wait` drops it as stale. The price is a fixed 2 s between the decision and the switchover, which the proactive arm's MTTR carries and the write-up states (item 109). Patroni also skips its own pre-checks for scheduled requests, so the control plane's gates replace them: a leader present, a streaming replica, no switchover already pending, and no stale signal.

The REST interface has no authentication in this deployment, so no credentials are stored.

### 4.5 Modes (D264)

| Mode | On crossing | Use |
|---|---|---|
| `log` | Logs `would_act`; does nothing | The reactive arm. Patroni's lease expiry is the only trigger |
| `act` | Requests the switchover (Section 4.4) | The proactive arm |
| `recommend` (stretch) | Logs `recommend` and waits up to N s for `POST /approve`; acts only if approved in time | SR1's third option. Built only if steps 2 and 3 are on time |

Because the reactive arm runs the control plane in `log` mode, every reactive run records the full score trace. That is what makes trigger lead time computable (Table 3.3), and it opens OQ67 (Section 8).

Mode and threshold are set with `PUT /config` and pinned by `POST /arm`. While a run is armed, `PUT /config` is refused with 409. `POST /disarm` ends the run and closes its log file.

### 4.6 Evaluation record (D265)

One JSON line per evaluation, in the file of the armed run (or the idle file when nothing is armed):

```json
{
  "schema": 1,
  "run_id": "r-20261128T101500Z-ab12",
  "seq": 37,
  "wall_ns": 1764324915123456789,
  "mono_ns": 81234567890,
  "mode": "act",
  "threshold": 0.62,
  "params_id": "kind-placeholder-1",
  "window_s": 30,
  "signals": {
    "repl_lag":  {"raw": 0.41, "samples": 6, "age_s": 2.1, "norm": 0.35},
    "write_p95": {"raw": 0.083, "samples": 6, "age_s": 2.1, "norm": 0.71}
  },
  "score": 0.53,
  "crossed": false,
  "decision": "none",
  "gates": {"armed": true, "latched": false, "cooldown_ok": true, "replica_streaming": true},
  "leader": "patroni-2",
  "action": null
}
```

1. `decision` is one of `none`, `would_act`, `act`, `recommend`, `skip_stale`, `skip_gate`, `skip_latched`.
2. `action`, when present, holds the request, the HTTP status, the response body, and the wall-clock stamps before and after the call.
3. `wall_ns` is placed on the run's `t_s` with `lib/issue_time.py` (D224). On EKS the control plane and the Load Generator share the `instruments` node's clock.
4. `params_id` names the parameter set in force, so a run from 3 Dec cannot be mistaken for a frozen one.
5. Metrics (panel 13 draws the first two): `fyp_cp_score`, `fyp_cp_threshold`, `fyp_cp_signal{signal,kind="raw|norm"}`, `fyp_cp_mode{mode}`, `fyp_cp_armed`, `fyp_cp_evaluations_total{decision}`, `fyp_cp_actions_total{result}`.

The record stays out of the wallet database on purpose. Writing there would load the primary under test, and the writes would fail during the very failover they should record.

### 4.7 Interface

| Endpoint | Purpose |
|---|---|
| `GET /healthz` | Liveness and readiness |
| `GET /metrics` | Prometheus |
| `GET /status` | Mode, threshold, parameters, armed run, last evaluation |
| `PUT /config` | `{mode, threshold}`; 409 while armed; threshold outside 0 to 1 refused |
| `POST /arm` | `{run_id}`; resets the latch, pins the configuration, opens the run's log file |
| `POST /disarm` | Closes the run's file |
| `POST /approve` | Stretch, `recommend` mode only |

`cp-ctl.sh` wraps these with short requests, so it works over the slow link through `eks-run.sh`.

---

## 5. Steps

| Step | Who | Scope | Exit check | Target | Status |
|---|---|---|---|---|---|
| 1 | Claude Code, infrastructure | Context pass (read-only, sandbox allowed) | Report `docs/checkpoints/p6-context.md` answers every section of `claude/CC_ContextPass_P6.md` | 26 Nov | **Done 26 Nov** |
| 2 | Claude Code, infrastructure | Correction 53 first (D272), then the build on kind from the brief `claude/CC_Brief_P6_ControlPlane.md` | `TIDY DONE`; image built by CI and pinned; unit tests pass (brief Stop 1) | 27 to 29 Nov | Not started |
| 3 | Claude Code with the user | Acceptance on kind (D268) | Checks 1 to 8 below | 30 Nov | Not started |
| 4 | User runs EKS; Claude Code runs the checks | EKS session 4: control plane in the bootstrap, slow-fault smoke | Section 5, step 4 | 2 Dec | Not started |
| 5 | Phases 6 and 7 together | EKS session 5: calibration | *b*, *c*, *w* set and recorded; freeze on 4 Dec | 3 to 4 Dec | Not started |

### Step 3: acceptance on kind (D268)

All on `fyp` at C3 (D267), kind timings only (D59).

1. **Placement and health.** The pod runs on the `instruments` node from the pinned digest, with 0 restarts over the acceptance.
2. **Log mode leaves the run alone.** A 10-minute steady run in `log` mode passes every step 2 verdict, `STABLE` and `ROWS BY ID`. The log holds one line per 5 s (at least 114 of 120), every line with the fields of Section 4.6, and no decision other than `none` or `would_act`.
3. **Forced trigger.** In `act` mode with threshold 0, an armed steady run produces exactly one `act` decision, a 202, and one confirmed switchover. Patroni's history shows it; the latch logs `skip_latched` afterwards; data loss is 0 by id. The steady run's `STABLE` verdict fails by design and is not counted.
4. **Slow fault moves the score.** A 20 ms network delay on all of the leader's egress (50 ms if 20 ms moves nothing) keeps at least one signal above its steady level for 6 consecutive evaluations, in `log` mode. A delay to the replicas only would move `repl_lag` alone (context pass H.3).
5. **Slow fault triggers.** The same fault in `act` mode with a placeholder threshold between the two levels gives one switchover, with the crossing time on `t_s`.
6. **Configuration rules.** `PUT /config` is refused while armed; values outside 0 to 1 are refused; mode and threshold appear in every line.
7. **Evidence.** The run's JSONL comes out through the chunked copy-out with its size and sha256 checked, and its stamps convert onto `t_s` with `lib/issue_time.py`.
8. **Panels 13 and 14.** Grafana shows the score with the threshold line, and the leader's lag, over the runs above (screenshot on kind; D209).

Slip rule (D258): if checks 1 to 3 and 6 to 7 have not passed by the end of 30 Nov, `recommend` mode and panel polish are dropped. Checks 4 and 5 may move to session 4 on 2 Dec. If the score still does not move under the slow fault on EKS on 2 Dec, phase 7 switches its slow fault to a network delay on the leader.

### Step 4: EKS session 4 (2 Dec)

Entry: correction 53 committed with its tests passing (D256); step 3 passed or its slip rule applied; the control plane in `bootstrap-eks.sh` and `check-eks-values.sh`.

1. Bootstrap installs the control plane; `cp-ctl.sh status` answers through `eks-run.sh`.
2. A steady run in `log` mode: one evaluation per 5 s; Prometheus holds the score series.
3. The slow-fault smoke: the score moves on EKS (the roadmap's 2 Dec check).
4. One forced trigger in `act` mode, if time allows under D252.
5. Evidence: the JSONL copied out, the Prometheus series exported (`prom-export.sh` extended to the control plane's metrics).

---

## 6. Calendar (D258)

| Date | Phase 6 | Alongside |
|---|---|---|
| 26 Nov | This plan, the context pass and its report, the brief, register Volume 4 | Meeting 2 held; Part D recorded |
| 27 Nov | Correction 53 first (D272), then the build starts | Write-up Chapters 1 to 3 |
| 28 to 29 Nov | Build | Phase 7 planning chat (28 Nov) |
| 30 Nov | Acceptance on kind | Phase 7 build starts |
| 1 Dec | Fixes; EKS bootstrap step | Chapter 4, control plane design (2 Dec) |
| 2 Dec | EKS session 4 | Correction 53 must already pass |
| 3 Dec | EKS session 5: calibration | Meeting 3 about now |
| 4 Dec | Freeze | Analysis code ready |

---

## 7. Manual steps owed by the user

| When | Task |
|---|---|
| 27 Nov, after `TIDY DONE` | Push `main` (11 commits behind on 26 Nov) and the tags `p5-s3-a-code` and `p5-s3-baseline` (the latter not on origin) |
| Before the build | Docker Desktop running, the PC set not to sleep. `fyp` moves to C3 in the brief's Phase B (D267) |
| Step 2, before CI's first run | Create ECR Public repository `fyp/control-plane` in `us-east-1`; extend the CI role's policy to it (D124's pattern, D89 for the console change) |
| Step 2, after CI | Run `pin-image.sh` (or its control plane equivalent) and approve the chart install on `fyp` |
| Step 4 | Everything in AWS phase plan Section 7 |

---

## 8. Open items and what phase 7 needs

### 8.1 Open items

| Item | Must close before | Notes |
|---|---|---|
| Write latency source (OQ68) | Closed | D270 |
| Patroni switchover details | Closed | D271 |
| Whether `sch_netem` loads on an EKS node | 2 Dec | Works on kind's kernel. AL2023's base `kernel6.18` package ships the module (verified from the package list); autoload untested. A running NetworkChaos cannot be edited, so a ramp is a sequence of experiments |
| Offline replay of score traces (OQ67) | Phase 7 planning, 28 Nov | See 8.2 |
| Meeting 2 outcomes | Phase 7 chat, 28 Nov | The user reports them there |

### 8.2 What phase 7 needs from phase 6

1. A threshold setting and a mode toggle that a script can set and pin per run (`cp-ctl.sh config`, `arm`, `disarm`).
2. The evaluation log, per run, copied out with its checks, its stamps convertible onto `t_s`.
3. The score as a pure function the analysis code imports.
4. The lead-time inputs: the first crossing per threshold from the log, and the reactive detection time from the run's own evidence. Which Patroni event counts as "detected" is phase 7's definition.
5. **OQ67, a proposal for phase 7 and Dr Arun.** A proactive run behaves exactly like its reactive twin until its first crossing. So a reactive run's score trace gives the crossing time for every threshold at once: lead time at any threshold, and false or true positive for scenarios that do not fail within the window. Live proactive runs would then be needed mainly for MTTR and the disruption window at a few thresholds, which could shrink the phase 8 matrix. It rests on an assumption that must be checked: a sample of live proactive runs must cross where the replay predicted. Until phase 7 decides, every reactive run logs at full precision so the option stays open.

---

## 9. Risks

1. **The score does not move.** Freeze-then-kill gives no warning (AWS phase plan risk 14). Phase 7 must supply a slow fault; step 3 check 4 is the first evidence on kind, 2 Dec the first on EKS. On kind a 50 ms delay on the leader moved write latency about 50-fold (context pass H.3).
2. **`write_p95` hides fast failures.** The histogram has no status label, so a fault that makes requests fail fast lowers p95 (item 107). `repl_lag` is the counterweight.
3. **The slow fault's kernel support on EKS.** If `sch_netem` does not load on 2 Dec, IOChaos is the fallback, untested and intrusive (it swaps a running Postgres's mount); StressChaos moves nothing without a CPU limit.
4. **Calibration on one session.** *b*, *c* and *w* rest on one EKS session on 3 Dec. If it fails, D258's slip rule freezes the kind values with a deviation line. Two signals and two weights keep the number of fitted values small.
5. **Stale signals during a fault.** A frozen or partitioned leader stops being scraped. The control plane then logs `skip_stale` and does nothing, which is correct but has to be explained in the write-up.
6. **The control plane affects the run.** Its queries run on the `instruments` node every 5 s. Check 2 of step 3 tests that a `log`-mode run still passes every verdict.
7. **Late nights.** The build overlaps phase 7 and the write-up. The brief carries D252's rules unchanged for session 4.
8. **A tight build.** The context pass estimates about 35 hours of Claude Code time, plus correction 53. `recommend` mode is the first cut (D258).

---

## Appendix A: Step documents

Plan: `docs/plans/FYP_Part2_Control_Plane_Phase_Plan.md` in the repository (Section 1, item 7).

Step 1: context-pass prompt `claude/CC_ContextPass_P6.md` (report `docs/checkpoints/p6-context.md`).

Steps 2 and 3: brief `claude/CC_Brief_P6_ControlPlane.md` (repository copy `docs/briefs/CC_Brief_P6_ControlPlane.md`); stop reports `docs/checkpoints/p6-a.md` and `p6-b.md`.
