# FYP Part 2 experiment phase plan

Version 1.1, 30 November 2026, phase 7 chat. Version 1.1 takes in EKS session 4 (Stop 3, `docs/checkpoints/p6-c.md`; D279 to D281): `sch_netem` loads on AL2023, 5 ms and 10 ms stay below saturation (OQ70 closed), and `write_p95` cannot tell them apart (item 112). It records D304 (Fc 10 ms, Fe 5 ms), D305 (the write-latency signal becomes the exact window mean, `write_mean`), the fault timing that D280's tooling imposes (Section 6.2), run sizing at session 4's pace (Section 8), and the session 5 prerequisites (Section 9.1). Version 1.0 (29 Nov) set the definitions (D300 to D303).

This plan covers phase 7 of `FYP_Part2_Build_Plan.md`, the experiment tooling: the definitions the classifier uses, the analysis code, the paired-run harness, the fault grid, the calibration session on 3 Dec, the freeze on 4 Dec, and the evaluation matrix for 5 to 8 Dec.

The decision register wins wherever this plan and the register differ. Phase 7's decisions are D300 onward in Volume 4 (`claude/FYP_Part2_Decision_Register_Vol4_v1.6.md` or later). This chat numbers its entries from D300, OQ80 and item 130 (next free: D306, OQ82, item 135). The phase 6 chat's range continues at D282, OQ74 and item 114. Phase 6 is done (D268, Stop 3), so from 30 Nov this chat also carries the phase 6 changes phase 7 needs, numbered as corrections to the phase 6 brief (next: 32). The control plane phase plan (`claude/FYP_Part2_Control_Plane_Phase_Plan.md`) still governs the control plane. The AWS phase plan (`claude/FYP_Part2_AWS_Phase_Plan.md` v1.6) still governs every EKS session: D252's time rules, D281's run-start rule, its manual steps and its risks apply unchanged.

Phase 7 is done when:

1. The fault grid is decided. It has a slow fault below saturation, the crash fault, and a calibration fault held apart from the evaluation faults (IR 3.1.2, D302, D304). Sizes are settled; the gradual-and-fails scenario (OQ80) and the reset (OQ81) remain.
2. The paired-run harness passes a kind rehearsal (Section 7.3). For each scenario it runs the reference in `log` mode and the treatment in `act` mode at a threshold, classifies the pair by IR Figure 3.2 within the 83.041 s window, and records MTTR, the disruption window, data loss and trigger lead time (IR Table 3.3).
3. The analysis code in `infra/analysis/` (D266) computes those metrics, the replayed classification (D303) and the confusion matrix from run evidence, and draws D257's per-run plots. It passes its tests on kind and EKS evidence before 3 Dec.
4. The phase 8 matrix is sized to EKS sessions 6 to 8 (5 to 7 Dec), with 8 Dec as a buffer and at least 3 live threshold levels (Section 8).
5. The prompt for EKS session 5 (calibration, 3 Dec) is written, and the freeze on 4 Dec has a defined tag and record (Section 9).

Out of scope: control plane changes beyond D305's signal change; running the evaluation sessions before the freeze; the wallet Experiment view (a proposal only); any change to the services (D134); `recommend` (dropped, D274).

---

## 1. How to use this file

1. Every chat that works on phase 7 reads this plan first, then the register entries it cites.
2. Phase 7 has one context pass (`claude/CC_ContextPass_P7.md` v1.1, report `docs/checkpoints/p7-context.md`) and one brief (`claude/CC_Brief_P7_Experiment.md`, written after the report). The brief starts its own corrections at 1. Changes to phase 6's code go into the phase 6 brief as corrections from 32 (D305 is correction 32).
3. Phase 7's Claude Code works in its own git worktree, `../fyp-predictive-failover-p7`, on branch `p7/experiment`, on new files under `infra/analysis/`, `infra/scripts/experiment/` and `docs/`. Phase 6 is finished, but correction 32 runs in the main worktree on 1 Dec, so the paths stay disjoint until the branch is merged (before session 5, Section 10). A change to a shared file (`loadgen-run.sh`, `netchaos.sh`, `freeze-kill.sh`, `cp-ctl.sh`, `eks-run.sh`, `lib/aws-lab.sh`, the charts) is listed in the brief first. `git worktree list` is checked at the start of every Claude Code session.
4. No kind run on `fyp` while an EKS session's runs are in progress. The laptop carries the copy-outs and once sat at 96% memory.
5. Claude Code never runs `terraform`, `eks-up.sh` or `eks-down.sh`, never changes AWS, and never pushes.
6. Every context pass and brief carries the Docker rule (D236, step 1 as amended by D273), quoted in full.
7. A copy of this plan lives in the repository at `docs/plans/FYP_Part2_Experiment_Phase_Plan.md`, committed on its own in the phase 7 worktree (`docs: phase 7 experiment plan v<version>`). The Project Knowledge copy is the one chats edit. If the two differ, the higher version wins.
8. The chat that closes a step updates its status in Section 10.

---

## 2. Decisions this plan rests on

### 2.1 Earlier decisions

| Group | Decisions |
|---|---|
| Method | D58 (no learned model; the threshold is the only knob; the trigger is Patroni's switchover), D59 (kind timings are not measurements) |
| Baseline | D254 (C3: `ttl` 20, `loop_wait` 1, `retry_timeout` 3; observation window 83.041 s, final) |
| Timing and evidence | D224 (stamps placed on `t_s` through `lib/issue_time.py`), D239 (envelope, MTTR and disruption window of a crash run), D241 (data loss by id), D247 (chunked copy-out), D257 (EKS dashboard evidence from exported series) |
| Control plane | D259 to D265, D269 to D271, D274, D277: two signals, the score form, `log` and `act` modes pinned while armed, one JSON line per evaluation, the scheduled switchover, one action per armed run, act only while armed |
| EKS faults | D280 (`netchaos.sh` through `eks-run.sh`; `--cp-arm`), D281 (run-start rule: a 300 s run starts only with 15 + C min left before the hard stop) |
| Code layout | D266 (`infra/analysis/` imports the stdlib-only score module) |
| Sweep range | D262 (from the score's steady 99th percentile up to its level under the slow fault) |
| Calendar | D258, D278, D279 |
| EKS sessions | D229, D252 |
| Limitations that shape phase 7 | Item 112 (`write_p95` reports the bucket), item 113 (fault start known to ±1 s on EKS) |

### 2.2 Decided in the phase 7 chat

| ID | Decision | Notes |
|---|---|---|
| D300 | A reference run "fails" when Patroni promotes a replica within 83.041 s of the first fault injection, read from the `patronictl history` row. A reference with failed transfers above a floor but no promotion is a mis-sized fault: excluded and reported, never classified | Q2. Matches Figure 3.2's FN cell and Table 3.3's MTTR end point |
| D301 | "The reactive mechanism detected the fault" is the new leader's Patroni log line where it takes the leader lock. If that line is missing, the history row is used and the run flagged. Lead time exists for TP only | Q3. Figures 2.3 and 3.1 draw detection as lease expiry |
| D302 | "Held out" means held out by fault size: `c` is calibrated on a size that is not in the evaluation grid, and no calibration run feeds the curve | Q4. Two usable sizes exist on EKS (OQ70), so the fallback is not needed |
| D303 | FP and TN classification and trigger lead time at every threshold come from replaying the reference runs' score traces. Live proactive runs at 3 thresholds measure MTTR and the disruption window and check the replay | Closes OQ67 |
| D304 | Fc is 10 ms and Fe is 5 ms, each a delay on all of the leader's egress | Session 4's two sizes below saturation. The evaluation fault lands mid-range, so thresholds separate |
| D305 | The write-latency signal becomes `write_mean`: `rate(wallet_request_seconds_sum[30s]) / rate(wallet_request_seconds_count[30s])` for `/api/transfers`, built, pinned and checked before session 5 (phase 6 brief correction 32) | Closes OQ69. Amends D260 and D270. Item 112 made `write_p95` a bucket step |

---

## 3. Definitions: what the classifier does

These definitions are fixed before any harness code (IR 3.1.3: metrics defined before data collection). The analysis code implements them; the brief may not change them.

### 3.1 Terms

1. **Scenario.** A fixed fault schedule on a fixed load profile: fault type, size, target and the offsets at which each fault object is applied and removed. Every run lasts 300 s at 50 transactions a second, 70/30, with the fixed seed.
2. **Injection.** The time of the scenario's first fault object, taken from the cluster's own record of it: Chaos Mesh's `Apply`/`Succeeded` event for a NetworkChaos (D280; 1 s resolution, item 113), and the freeze issuer's confirmed-freeze stamp for a freeze (D239). It is placed on `t_s`. The observation window runs from injection for 83.041 s (D254). For a compound scenario, injection is the first object (the slow fault), not the later freeze. Laptop stamps are cross-checks only.
3. **Target.** The pod that leads when the scenario starts. Every fault object in the scenario targets that pod, resolved once before the run and recorded. It is never re-resolved during the run. In a proactive run that switched early, a later freeze therefore lands on a replica. That is the prevented failure, not a broken scenario. `netchaos.sh apply` resolves the current leader at the moment it applies (D280); the harness checks that this is the recorded target and aborts the run if not.
4. **Reference run.** The scenario with the control plane armed in `log` mode at threshold 1.0. Patroni's lease expiry is the only trigger.
5. **Treatment run.** The same scenario with the control plane armed in `act` mode at threshold θ.
6. **Opportunity.** One execution of one scenario at one threshold (IR Table 3.3). Under D303 one reference execution yields one opportunity at every threshold in the replay grid.

### 3.2 The reference outcome (D300)

| Outcome | Rule | Use |
|---|---|---|
| `failed` | A `patronictl history` row with its time inside [injection, injection + 83.041 s] | TP or FN column |
| `survived` | No promotion inside the window, and failed transfers inside the window at or below the floor | FP or TN column |
| `mis-sized` | No promotion inside the window, and failed transfers inside the window above the floor | Excluded, reported with its counts |

The floor is the largest failed-transfer count in any 83 s span of the calibration steady run (Cal-S), fixed at the freeze. Session 4's runs L, F5 and F10 had 0 503s, so the floor is expected to be 0. A promotion outside the window is reported, and the run is `survived` if it passes the floor, since the window is what the IR judges.

Two things to watch:

1. The guard does real work. Kind check 11 (20 ms on the leader's egress) had 1,333 503s and no promotion. Without the guard it would count as `survived`, and a proactive switch on it would count as a false positive while users saw heavy errors.
2. A `mis-sized` reference does not get a replacement run automatically. It says the fault is too big for the grid, so the scenario is resized, not repeated.

### 3.3 Classifying the treatment (Figure 3.2, D303)

**Replay.** For a reference trace and a threshold θ, the predicted crossing is the first evaluation, at or after injection, where all of these hold:

1. `score >= θ`;
2. neither signal is stale (no `skip_stale`);
3. the gates an armed `act` run would check pass: `leader_present`, `replica_streaming`, `no_pending` and `cluster_read` as logged on that line;
4. in a `failed` reference, the evaluation is before the detection time of D301.

Scores are recomputed from the logged raw signals with the frozen parameter set through `fyp_control_plane.score` (D261, D266). The logged `score` field is only cross-checked.

**Cells:**

| Reference | Crossing predicted at θ | Cell | Records |
|---|---|---|---|
| `failed` | Yes | TP | Lead time (replay); MTTR and disruption window (live runs only) |
| `failed` | No | FN | MTTR and disruption window of the reference itself (the arm "fell back to reactive detection") |
| `survived` | Yes | FP | Disruption window (live runs only) |
| `survived` | No | TN | Nothing; counted in the denominator |

FP rate at θ = FP / (FP + TN), over the `survived` references of all scenarios at that θ.

**Replay check.** Each live treatment run at θ is checked against the replay of the same scenario's references at θ. It passes if its first `act` line's `t_s`, measured from its own injection, lies inside [earliest, latest] predicted crossing across those references, widened by one evaluation (5 s) at each end, and if its cell (crossed or not) matches the majority of the replayed references. Any failed check is reported. The live result then wins for that scenario and threshold, and the write-up states the disagreement. The proportion of live runs that pass is reported as the replay's validation result.

Common mistakes:

1. Replaying on the logged `score` alone. Lines logged as `skip_stale` carry no score and an armed `act` run would not act on them; ignoring the gates over-counts crossings.
2. Counting a crossing after the reference's own promotion as a TP. After detection the reactive arm has already acted.
3. Reading the FP curve's smooth shape as a finding. Every threshold reads from the same traces, so the curve can only fall as θ rises (item 130).
4. Comparing crossing times on the laptop's clock. Crossings are measured from each run's own injection event, which carries ±1 s (item 113).

### 3.4 Metrics

| Metric | How it is computed | Where it comes from |
|---|---|---|
| MTTR | From the done time of the first transfer that ended without an acknowledgement, at or after injection, to the done time of the first acknowledgement by the promoted primary (Table 3.3) | `acks.jsonl`; the promoted node from the history row (never `action.member`). D239's method, generalised so the anchor is injection and not the freeze stamp |
| Disruption window | From the done time of the last transfer acknowledged before the first failed transfer to the same end point | Same |
| Data loss | Transfers acknowledged to the client and absent from the promoted primary, by id | D241 |
| Trigger lead time | Detection time (D301) minus the predicted crossing time at θ, in the same reference run | The reference's JSONL and Patroni log, both placed on `t_s` |
| FP rate | Section 3.3 | Replay |

Lead time is reported to the second. The 5 s evaluation interval is the floor on its resolution (IR 2.3.5), and the lock line is up to one `loop_wait` (1 s) after the lease expires. Times from the db nodes' clocks carry the offsets that `node-clock-check.sh` records; the report gives that error bound beside each lead time. Lead time does not depend on the injection stamp, so item 113's ±1 s does not enter it. No time is judged on an `anchor`-placed line.

For an FP the disruption window starts at the last acknowledgement before the switchover's first failed transfer. It has no MTTR (Figure 3.2: "a disruption window and no recovery interval"). On EKS one forced switchover at steady load cost 101 503s over 3.28 s (session 4, run T), so a false positive's cost is a few seconds of failed writes.

`write_mean` (D305) is reported as a number in seconds; `write_p95` values in the session 4 evidence are reported by histogram bucket only (items 110, 112).

---

## 4. What lives where

| Component | Lives in | Notes |
|---|---|---|
| Analysis code | `infra/analysis/` (uv project `fyp-analysis`, no image) | D266. Imports `fyp_control_plane.score` through a uv path dependency without the `server` extra (D275). Reads both the `write_p95` (session 4, kind) and `write_mean` (from correction 32) field names |
| Harness scripts | `infra/scripts/experiment/` (new) | Calls `cp-ctl.sh`, `loadgen-run.sh --cp-arm`, `netchaos.sh` and the freeze issuer. Anything it runs on EKS goes through `eks-run.sh`, so new scripts join `eks-run.sh`'s `ALLOWED` list (D229) in a listed change |
| Scenario definitions | `infra/scripts/experiment/scenarios/*.yaml` | One file per scenario: fault objects, sizes, offsets. Versioned, so every run names the exact file and its sha256 (R3) |
| Matrix manifest | `docs/evidence/matrix/<session>.jsonl` (git-ignored, like all evidence) | One line per run: scenario, arm, θ, run id, params id, verdicts, classification |
| Run evidence | `docs/evidence/runs/<run>/`, as today | The harness adds the scenario file, the target pod and every fault stamp, with the injection event |
| Parameter set and freeze record | `docs/checkpoints/p7-freeze.md`, tag `p7-score-freeze` | Section 9.3 |

How the analysis code reaches the score module without the web stack: the control plane package declares its web dependencies in a `server` extra, so a path dependency on `infra/control-plane` with no extra installs only the package and its stdlib-only `score.py`. To check: `cd infra/analysis && uv tree | grep -E 'starlette|uvicorn'` prints nothing.

---

## 5. Analysis code (step 2, first)

It depends on nothing outside the repository, so it starts first. Fixtures: EKS session 4's runs L, F5, F10 and T (control plane armed on EKS), the phase 6 kind checks 6, 9, 11 and 13, and the phase 5 EKS crash runs e9f0, b602 and 7b46.

### 5.1 Modules

| Module | Does |
|---|---|
| `load.py` | Reads a run folder: `acks.jsonl`, the control plane's JSONL, run metadata, the scenario file, fault stamps and the injection event, the `patronictl history` capture and the Patroni logs. Places every stamp on `t_s` with `lib/issue_time.py`, `near` first, `anchor` flagged |
| `outcome.py` | The reference outcome of Section 3.2 |
| `replay.py` | Recomputes scores with a given parameter set and finds the first gated crossing for every θ in a grid (default 0.00 to 1.00 in steps of 0.01) |
| `metrics.py` | MTTR, disruption window, data loss and lead time (Section 3.4). Reuses `lib/fault_timing.py` and the D241 matcher where their functions take an anchor; wraps them where they assume the freeze |
| `classify.py` | Figure 3.2's cells per (run, θ), the replay check of Section 3.3, the confusion matrix per θ and per fault class |
| `calibrate.py` | `b` (inclusive 95th percentile of the window value over the steady run, brief correction 17's method), `c` (median of the window value from 6 evaluations after the injection event to the removal), the score's steady 99th percentile and its median under Fc (the D262 range), the failed-transfer floor, and, for `write_p95` evidence only, the bucket of each value |
| `report.py` | The tables for Chapter 5: per θ, the FP rate with its denominator, TP and FN counts, MTTR and disruption window (mean, min, max, n) for each arm and fault class, lead time, data loss |
| `plots.py` | D257's per-run plots from `prom-export.sh` output and the JSONL: score with θ, both signals with `b` and `c`, fault and promotion marks, transfer acknowledgements and 503s on one `t_s` axis. Plus the trade-off curve (FP rate against MTTR change) |
| `cli.py` | `fyp-analysis run <folder>`, `pair <ref> <treat>`, `matrix <manifest>`, `calibrate <runs...>`, `plot <folder>` |

### 5.2 Tests

1. Synthetic runs for every cell of Section 3.3, each `outcome`, a stale-gated crossing, a crossing after detection, a missing lock line (falls back and flags) and an `anchor`-only stamp.
2. Score recomputation equals the logged `score` on every kind and EKS line under its own `params_id`.
3. A replay sanity check on kind: check 11's trace (log mode), rescored under `kind-placeholder-2`, replayed at 0.4, compared with check 13's live act at 0.4 (14.9 s after the apply). It is n = 1 with kind timings, so it tests the code path, not the assumption.
4. A dry calibration on EKS evidence: `calibrate` on run L (steady) and run F10 (as if it were Fc) produces `b`, `c` and a range; `replay` on F5 under that set gives crossings at 0.25, 0.5 and 0.75. With `write_p95` in these runs the step of item 112 should show; the test records it, it does not assert a value.
5. The phase 5 crash runs: `metrics.py` reproduces D254's MTTR and disruption window for e9f0, b602 and 7b46 to the millisecond.

Exit: every test passes, `ruff` clean, `fyp-analysis run` and `plot` work on one kind folder and one EKS folder. Target 1 Dec.

---

## 6. The fault grid

### 6.1 Scenarios

The grid follows the 2 × 2 of {gradual, abrupt} × {fails, recovers}. It needs both columns of Figure 3.2, so the FP denominator is never empty. Fe is 5 ms on all of the target's egress (D304).

| Scenario | Class | Schedule (from the run start, on `t_s`) | Reference expected | Purpose |
|---|---|---|---|---|
| `slow-recovers` | Gradual, recovers | Fe on the target from about 120 s, for 120 s | `survived` | FP and TN source |
| `slow-then-crash` | Gradual, fails | Fe on the target from about 120 s; freeze-then-kill of the target 45 s after Fe's injection event | `failed` | The only TP source |
| `crash` | Abrupt, fails | Freeze-then-kill at 120 s (phase 5's crash fault) | `failed` | Reactive baseline; FN expected (signals go stale) |
| `blip` | Abrupt, recovers | Freeze of the target for 8 s at 120 s, then thaw, no kill | `survived` | The realistic false positive: window values stay high for up to 30 s after a transient |

Notes:

1. **Sizes (D304).** Fc 10 ms calibrates `c`; Fe 5 ms is the only slow size in the grid. With session 4's figures, `repl_lag` under 5 ms scales to about 0.5 against a 10 ms `c` ((0.0067 - 0.0016) / (0.0116 - 0.0016)). `write_mean` should behave the same way (D305). So the evaluation fault lands mid-range, and the three live thresholds (Section 8) separate. The other way round, both signals would clamp to 1 under a 10 ms evaluation fault and every threshold would cross at once.
2. **Why the freeze is at +45 s in `slow-then-crash`.** The window runs 83.041 s from the first injection. C3's promotion comes about 22 s after a freeze (D254: 21.5 to 22.6 s). A freeze at +45 s puts the promotion near +67 s, inside the window with about 15 s to spare, and 45 s is enough for the 30 s window to fill. The 45 s is counted from Fe's injection event, not from the laptop's mark (Section 6.2).
3. **Why `blip` is 8 s.** The leader lock lasts 20 s (C3 `ttl`). An 8 s freeze leaves 12 s of margin, so Patroni should not fail over. If the reference promotes anyway, `blip` is `failed` by D300 and the freeze is shortened.
4. **The ramp alternative (OQ80).** A delay stepped up until the leader can no longer renew its etcd lease would give an organic gradual failure. It passes through saturation first (20 ms saturated kind), `netchaos.sh` allows one object at a time and 50 ms at most (D280), and its timing is less predictable. The compound form stays the proposal because its failing half is the crash fault phase 5 measured.
5. **Network partition (Q5).** Not in the grid. Chaos Mesh's partition is untested on AL2023 and it loses writes by design (item 102).
6. **20 ms.** Untested on EKS and not needed. It stays out unless 5 ms stops moving the signals.

### 6.2 Fault timing on EKS (D280, item 113)

`netchaos.sh apply` runs through `eks-run.sh`, which runs `lab_guard` first, so the apply starts 7 to 10 s after the caller's mark and the gap varies. For a single-fault scenario this does not matter: D300's window starts at the measured injection event, and a 120 s fault applied by about 130 s still ends by about 250 s, leaving 10 evaluations before the run ends.

For `slow-then-crash` it matters. If the freeze were issued at a fixed `t_s` from the laptop's mark, the gap between Fe and the freeze would shrink by the late start to about 35 s. The freeze is therefore issued 45 s after Fe's `Apply`/`Succeeded` event, by an issuer in the cluster (the detached issuer `freeze-kill.sh --run` already uses for the crash). How that issuer learns the event time, and whether it can freeze and thaw for `blip`, is context pass Section G. The NetworkChaos object's duration covers the rest of the run; `netchaos.sh delete` removes it after the run.

`netchaos.sh` refuses a second NetworkChaos while one exists, so `netchaos.sh check` must exit 0 before every run (Section 7.2).

---

## 7. The paired-run harness (step 3)

### 7.1 One scenario, one run

`infra/scripts/experiment/scenario-run.sh <scenario> <arm> [θ]`, where the arm is `ref` or `treat`:

1. Pre-run gate (Section 7.2). Abort the run if it fails.
2. Resolve and record the target: the current leader from `/cluster`, with its pod name.
3. Set the control plane while idle: `cp-ctl.sh config log 1.0` for `ref`, `cp-ctl.sh config act θ` for `treat`.
4. Start the in-cluster issuer for any freeze in the scenario.
5. `loadgen-run.sh --cp-arm steady 300`; the scenario's NetworkChaos, if any, through `netchaos.sh apply` at its mark; check the applied target equals the recorded one.
6. After the run: `cp-ctl.sh config log 1.0` (always, and at once after every `act` run), fetch the JSONL, `netchaos.sh delete` then `netchaos.sh check`, capture `patronictl history` and the Patroni logs of all three members, copy out with D247.
7. `fyp-analysis run <folder>`, then append one line to the matrix manifest.

### 7.2 Reset gate between runs

Proposal (OQ81), to be checked against what D118 and D208 already gate (context pass Section H):

1. No Chaos Mesh object left (`netchaos.sh check` exits 0); no frozen cgroup.
2. Control plane idle, `log` 1.0.
3. Three members, two streaming, no `scheduled_switchover` in `/cluster`.
4. The leader is the designated start member. If not, a `patronictl switchover` back to it while the control plane is idle in `log` mode.
5. Both signals back: each window value inside the calibration steady run's [minimum, maximum], read on the control plane's idle lines, for 6 consecutive evaluations, waiting at most 120 s. This is OQ72's band rule applied as a gate; until Cal-S exists it uses session 4's run L for `repl_lag` (its maximum was 0.00159; its minimum is in Stop 3) and correction 32's kind check for `write_mean`.
6. Row counts as D208 checks them.

A run whose gate fails is not started. A run that fails its own verdicts is discarded, never repaired by hand.

### 7.3 Kind rehearsal (exit for step 3)

On `fyp` at C3, kind timings only (D59), and only when no EKS session runs. It uses the correction 32 image (`write_mean`):

1. Each of the four scenarios once as `ref`, with Fe at 5 ms (below check 11's saturating 20 ms).
2. `slow-then-crash` and `slow-recovers` once each as `treat` at a placeholder θ.
3. Each run passes its reset gate, the freeze in `slow-then-crash` lands 45 s ± 1 s after Fe's injection event, and `fyp-analysis pair` classifies each pair with a cell, a replay check and its metrics.
4. `blip` and `slow-recovers` come out `survived`, `crash` and `slow-then-crash` come out `failed`. A different outcome on kind is reported, not tuned away.

Target 2 Dec.

---

## 8. The evaluation matrix (sessions 6 to 8)

Session 4 set the pace: four runs (one 600 s, three 300 s) took 48 min from the first start to the last end, copy-outs under 1 min each (C = 1). A 300 s run with its overhead takes about 11 min; with the reset gate, about 13. A session whose bootstrap succeeds first time (session 4's third bootstrap took 284 s) has about 2 h 30 min of run time before D252's hard stop, so about 10 to 12 runs. Sessions 6 to 8 hold about 30 to 36.

| Block | Runs |
|---|---|
| References: 4 scenarios × 4 repeats | 16 |
| Live `treat`, `slow-then-crash`: 3 thresholds × 2 | 6 |
| Live `treat`, `slow-recovers`: 3 thresholds × 1 | 3 |
| **Committed total** | **25** |
| Stretch: a fifth reference per scenario, a third live repeat per threshold on `slow-then-crash` | +7 |

The committed 25 fit even if one session loses an hour to the link (OQ62). The stretch runs only after all 25 are in, and session 9 (8 Dec) stays for replacements and resizes.

1. **Threshold levels.** The replay covers 0.00 to 1.00 in steps of 0.01. The three live levels sit at 25%, 50% and 75% of the D262 range [score steady 99th percentile, score median under Fc], rounded to 0.01 and fixed at the freeze. Under Fe the score is expected near the middle of that range (Section 6.1, note 1), so the levels should fall on both sides of it.
2. **Order.** Each session runs references of all four scenarios and part of the live block, interleaved. Running every reference in session 6 and every treatment in session 8 would put each session's own variation (a new cluster each time) into the arm comparison.
3. **What the counts support.** Per threshold, the FP rate has 8 opportunities (`slow-recovers` and `blip` references) and TP plus FN has 8. Proactive MTTR has 2 runs per threshold on one scenario. The write-up reports n and the spread at every point (IR 3.1.3: repeat count and variance) and treats the curve as indicative.
4. **The 120-run matrix stays rejected** (it does not fit), and threshold levels are not cut before repeats (two levels cannot show a trade-off).

---

## 9. Calibration (session 5, 3 Dec) and the freeze (4 Dec)

### 9.1 Before session 5

1. **Correction 32 (D305)** done on 1 Dec: `write_mean` in the code, its tests, CI's image, the pin in both values files, `check-eks-values.sh`, and a kind check on `fyp` (a steady run and a 5 ms run in `log` mode). Its first step reads correction 31's appendix and stops if the exact mean does not separate F5 from F10 (correction 32, item 1).
2. **The node AMI (OQ71).** Pin `release_version` to `1.36.5-20261119` before session 5, so sessions 5 to 8 share session 4's kernel. It is a Terraform change the user runs. Without it a new AMI release between 3 and 7 Dec would change the environment between calibration and evaluation (IR 3.1.3).
3. **The network route.** Before `eks-up.sh`: a 2 MB read from S3 in us-east-1 and the 1.6 MB EKS GET. If the home route runs at a few KB/s, switch to the second carrier first (OQ62, OQ65).
4. **The evidence step.** `lib/aws-lab.sh` defaults to `p6-s4`; the session 5 prompt sets `p7-s5` in its own correction.
5. **The phase 7 branch** merged into `main`, so the harness can run the rehearsal pair.
6. **The Learner Lab budget** read and recorded (last read 25 Nov: USD 5 of 50; about USD 2.50 per session).

### 9.2 Session 5 runs (the prompt is written in this chat)

| Run | What | Gives |
|---|---|---|
| Cal-S | Steady 600 s, `log` 1.0 | `b` for each signal; the score's steady 99th percentile; the failed-transfer floor; the reset band |
| Cal-F1, Cal-F2 | Steady 300 s with Fc (10 ms) on the leader for 120 s, `log` 1.0 | `c` for each signal; the score's median under Fc |
| Cal-F3 | As Cal-F1, if the run-start rule allows | A third value for `c`'s median |
| Rehearsal | `slow-then-crash` as `ref`, then as `treat` at a placeholder θ, under `eks-uncalibrated`; `blip` as `ref` if time allows | The harness on EKS: the freeze timed from Fe's event, the reset gate, copy-outs. Its numbers are discarded |

About 5 to 7 runs after the bootstrap. No calibration run, and no rehearsal run, feeds the curve (D302). Fe (5 ms) is not run in session 5 except inside the rehearsal, whose numbers are discarded.

### 9.3 Computation (3 to 4 Dec, offline)

1. `fyp-analysis calibrate` gives `b`, `c`, the D262 range and the floor.
2. Weights stay at 0.5 and 0.5 unless one signal does not move under Fc, in which case they change once and the change is recorded (D261).
3. The three live thresholds (Section 8, item 1) are fixed.
4. The parameter set gets its id, `eks-cal-1`.

### 9.4 The freeze

The parameter set reaches the control plane through the chart (D266). Applying it is a phase 6 brief correction (Section 12, item 2). The freeze is then:

1. **Tag** `p7-score-freeze` on the commit that pins `eks-cal-1` in `values-eks.yaml`, after `check-eks-values.sh` passes.
2. **Record** `docs/checkpoints/p7-freeze.md`: every parameter (`b`, `c`, weights per signal), the window (30 s), the evaluation interval (5 s), both signal expressions, `params_id`, the image digest, the chart version, the node AMI release, the sha256 of the parameter file, the calibration run ids, the D262 range, the three live thresholds, the failed-transfer floor, the reset band, Fc and Fe, and each scenario file's sha256.
3. **Register** entries for the parameter set and the freeze.

After the tag, any change to the frozen items voids the runs that follow it. The reactive configuration (C3) and the workload were already fixed.

D258's slip rule holds: if session 5 fails, the freeze goes ahead on the kind values with a limitation line.

---

## 10. Steps

| Step | Who | Scope | Exit check | Target | Status |
|---|---|---|---|---|---|
| 1 | Claude Code, phase 7 worktree | Context pass (read-only) | `docs/checkpoints/p7-context.md` answers every section of `claude/CC_ContextPass_P7.md` v1.1 | 30 Nov | Not started |
| 2 | Claude Code, main worktree | Phase 6 brief correction 32 (`write_mean`, D305) | Its items 1 to 6 | 1 Dec | Not started |
| 3 | Claude Code | Analysis code (Section 5), from the phase 7 brief | Section 5.2's tests pass | 1 Dec | Not started |
| 4 | Claude Code with the user | Harness and kind rehearsal (Section 7) | Section 7.3 | 2 Dec | Not started |
| 5 | This chat and the user | Session 5 prompt; OQ80 and OQ81 decided; AMI pinned; branch merged | Section 9.1; the user accepts the prompt | 2 Dec | Not started |
| 6 | User runs EKS; Claude Code runs the checks | Session 5: calibration and the harness rehearsal on EKS | Section 9.2 | 3 Dec | Not started |
| 7 | This chat | Calibration, the parameter set, the freeze | Section 9.4 | 4 Dec | Not started |
| 8 | User and Claude Code | Sessions 6 to 8 (phase 8), session 9 if needed | Section 8 | 5 to 8 Dec | Not started |

---

## 11. Calendar

| Date | Phase 7 | Alongside |
|---|---|---|
| 28 Nov | Plan v1.0, D300 to D303 | EKS session 4 (evening, D279) |
| 30 Nov | Plan v1.1, D304 and D305; context pass; the phase 7 brief; correction 32 written | Write-up |
| 1 Dec | Correction 32 (main worktree); analysis code (phase 7 worktree) | |
| 2 Dec | Harness and kind rehearsal; OQ80, OQ81; AMI pin; session 5 prompt; merge | |
| 3 Dec | EKS session 5: calibration | |
| 4 Dec | Freeze | |
| 5 to 7 Dec | Sessions 6 to 8 | Final meeting in the week of 7 Dec (control plane demo, provisional sweep) |
| 8 Dec | Session 9 if needed | |
| 10 Dec | | Demo video on kind |
| 12 Dec | | Submission |

---

## 12. Changes to phase 6's code that phase 7 needs

Phase 6 is done, so these are written in this chat as phase 6 brief corrections:

1. **Correction 32: `write_mean` (D305).** Before session 5. `claude/CC_Brief_P6_Correction_32.md`.
2. **Apply the frozen parameter set** to `values-eks.yaml` on 4 Dec and pin it. The context pass reports exactly which files that touches.
3. **`eks-run.sh`'s `ALLOWED` list** gains the harness's scripts, in the phase 7 brief as a listed shared-file change.
4. **Keep the evidence phase 7 reads.** Every run with the control plane armed captures the `patronictl history` row and the Patroni logs of all three members. If session 4's runs did not, the session 5 prompt adds it.
5. **Still owed from phase 6 (not phase 7's to do):** the control plane plan's Section 5 statuses (v1.4, repository copy too) and the build plan's phase 6 row.

---

## 13. Open questions

| ID | Question | Leaning | Blocking |
|---|---|---|---|
| OQ80 | The gradual-and-fails scenario: compound (Fe, then freeze-then-kill 45 s after Fe's injection event) or a ramp to lease loss? | Compound (Section 6.1, note 4) | Yes, for the harness |
| OQ81 | The per-run reset: is the leader switched back to a designated start member before every run? | Yes (Section 7.2, item 4) | Yes, for the harness |
| OQ71 | Pin the node AMI before session 5? | Yes, `1.36.5-20261119` | Yes, for session 5 |
| OQ72 | The "signal is back" band | Calibration steady run's [min, max] for 6 evaluations (Section 7.2, item 5) | Before session 5 |
| Q6 | Which black-box acceptance tests count for Chapter 5? | The context pass lists the existing suites | No |
| Q5 | Does the network partition join the grid? | No | No |

Closed since v1.0: Q1 (`sch_netem` autoloads on AL2023, session 4), OQ70 (5 and 10 ms stay below saturation on EKS), OQ69 (D305), the choice of Fc and Fe (D304).

---

## 14. Risks

1. **`write_mean` does not separate the sizes, or is noisy at steady state.** Correction 32's first item checks correction 31's appendix before any code. If it fails, the choice comes back to the user before 1 Dec ends: keep `write_p95` with its step (item 112), or move the weight towards `repl_lag` at calibration (D261's one change).
2. **Correction 32 is late.** It is a one-expression change with a CI build and a pin. If it misses 2 Dec, session 5 calibrates the image that exists and the step of item 112 is stated in the write-up.
3. **The replay disagrees with live runs.** The live result wins for that point (Section 3.3), and the FP curve then rests on fewer live points. The 9 live runs are the check.
4. **`slow-then-crash` misses the window.** If the promotion lands after +83 s, the scenario reads as `survived`. The +45 s freeze, counted from Fe's event, leaves about 15 s; the kind rehearsal and the session 5 rehearsal check it.
5. **The harness is late.** The analysis code comes first because it is needed whatever happens. If the harness misses 2 Dec, session 5 runs the calibration with `netchaos.sh` alone, as session 4 did, and the harness is rehearsed on kind on 4 Dec.
6. **The link.** Two of session 4's three bootstraps died on the home route. The route check (Section 9.1, item 3) runs before every session.
7. **The laptop.** No kind runs while an EKS session runs; copy-outs stay at `COPY_WORKERS` 6.
8. **Calibration on one session.** As control plane plan risk 4; D258's slip rule applies.

---

## Appendix A: Step documents

Plan: `docs/plans/FYP_Part2_Experiment_Phase_Plan.md` in the phase 7 worktree.

Step 1: context-pass prompt `claude/CC_ContextPass_P7.md` v1.1 (report `docs/checkpoints/p7-context.md`).

Step 2: `claude/CC_Brief_P6_Correction_32.md`, appended to the phase 6 brief's Section 10.

Steps 3 and 4: brief `claude/CC_Brief_P7_Experiment.md` (repository copy `docs/briefs/CC_Brief_P7_Experiment.md`); stop reports `docs/checkpoints/p7-a.md` and `p7-b.md`.

Steps 6 to 8: session prompts written in this chat after each Stop.

## Appendix B: Session 4 figures used here (EKS, n = 1 per setting, `eks-uncalibrated`)

| Run | `repl_lag` median before / during / after | `write_p95` median before / during / after |
|---|---|---|
| L (steady 600 s) | 0.001277 (p95 0.001552, max 0.00159) | 0.02431 (p95 0.02438) |
| F5 (5 ms for 120 s) | 0.00146 / 0.00672 / 0.00220 | 0.02434 / 0.24239 / 0.16169 |
| F10 (10 ms for 120 s) | 0.00154 / 0.01157 / 0.00324 | 0.02436 / 0.24317 / 0.21065 |

F5 and F10: 0 503s, longest gap between acknowledgements 0.16 s, at most 12 requests in flight, no failover by Patroni, both signals above run L's p95 for 23 to 24 consecutive evaluations. Run T (`act` 0.0): promotion 3.445 s after the act line, 101 503s over 3.28 s, data loss 0.
