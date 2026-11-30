# FYP Part 2 experiment phase plan

Version 1.2, 30 November 2026, phase 7 execution chat. Version 1.2 takes in the phase 7 context pass (`docs/checkpoints/p7-context.md`) and the decisions made on it (D306 to D315, register Volume 4 v1.8). Phase 7 now works on `main` (D306) and builds by need date in four stops (D307). The gradual-and-fails scenario is compound (D308). Every run starts on a designated leader (D309). Session 5 has two steady runs (D310). The replay checks staleness only (D311). The reset gate checks state before a run and validity after it (D312). A qdisc watcher times the freeze and stamps the injection (D313). The harness captures the Patroni evidence (D314). The analysis layout is fixed (D315). It also corrects eleven points the context pass found in v1.1 (listed in Appendix C). Version 1.1 (30 Nov) took in EKS session 4 and D304 and D305. Version 1.0 (29 Nov) set the definitions (D300 to D303).

This plan covers phase 7 of `FYP_Part2_Build_Plan.md`, the experiment tooling: the definitions the classifier uses, the analysis code, the paired-run harness, the fault grid, the calibration session on 3 Dec, the freeze on 4 Dec, and the evaluation matrix for 5 to 8 Dec.

The decision register wins wherever this plan and the register differ. Phase 7's decisions are D300 onward in Volume 4 (`claude/FYP_Part2_Decision_Register_Vol4_v1.8.md` or later). The phase 7 workstream numbers its next entries from D316, OQ83 and item 137. The phase 6 chat's range continues at D282, OQ74 and item 114. Changes to phase 6's code are phase 6 brief corrections (next: 36). The control plane phase plan (`claude/FYP_Part2_Control_Plane_Phase_Plan.md`) still governs the control plane. The AWS phase plan (`claude/FYP_Part2_AWS_Phase_Plan.md` v1.6) still governs every EKS session: D252's time rules, D281's run-start rule, its manual steps and its risks apply unchanged.

Phase 7 is done when:

1. The fault grid is decided. It has a slow fault below saturation, the crash fault, and a calibration fault held apart from the evaluation faults (IR 3.1.2, D302, D304), plus the compound gradual-and-fails scenario (D308). Done in v1.2.
2. The paired-run harness passes its kind rehearsals (Sections 7.4 and 7.5). For each scenario it runs the reference in `log` mode and the treatment in `act` mode at a threshold, and records the evidence the analysis needs.
3. The analysis code in `infra/analysis/` (D266, D315) computes MTTR, the disruption window, data loss and trigger lead time (IR Table 3.3), the replayed classification (D303, D311) and the confusion matrix from run evidence, and draws D257's per-run plots. The parts calibration needs pass their tests before 3 Dec (Stop A); the rest before session 6's results are read (Stop D).
4. The phase 8 matrix is sized to EKS sessions 6 to 8 (5 to 7 Dec), with 8 Dec as a buffer and at least 3 live threshold levels (Section 8).
5. The prompt for EKS session 5 (calibration, 3 Dec) is written, and the freeze on 4 Dec has a defined tag and record (Section 9).

Out of scope: control plane changes beyond D305's signal change; running the evaluation sessions before the freeze; the wallet Experiment view (a proposal only); any change to the services (D134); `recommend` (dropped, D274).

---

## 1. How to use this file

1. Every chat that works on phase 7 reads this plan first, then the register entries it cites.
2. Phase 7 has one context pass (`claude/CC_ContextPass_P7.md` v1.1, report `docs/checkpoints/p7-context.md`, done) and one brief (`claude/CC_Brief_P7_Experiment.md` v1.0, repository copy `docs/briefs/CC_Brief_P7_Experiment.md`). The brief numbers its own corrections from 1. Changes to phase 6's code go into the phase 6 brief as corrections (32 to 35 so far).
3. Phase 7's Claude Code works on `main` in the main worktree (D306). The phase 7 worktree and branch `p7/experiment` were merged (`6b35d6a`) and are retired by phase 6 brief correction 35.3. Only one Claude Code session works in the repository at a time, so Stop D's work during 5 to 7 Dec happens outside EKS session hours. New code goes under `infra/analysis/`, `infra/scripts/experiment/` and `docs/`. A shared file changes only as a listed item in the brief (its Section 6). `git worktree list` is checked at the start of every Claude Code session.
4. No kind run on `fyp` while an EKS session's runs are in progress. The laptop carries the copy-outs and once sat at 96% memory.
5. Claude Code never runs `terraform`, `eks-up.sh` or `eks-down.sh`, never changes AWS, and never pushes.
6. Every context pass and brief carries the Docker rule (D236, step 1 as amended by D273), quoted in full.
7. A copy of this plan lives in the repository at `docs/plans/FYP_Part2_Experiment_Phase_Plan.md`, committed on its own (`docs: phase 7 experiment plan v<version>`). The Project Knowledge copy is the one chats edit. If the two differ, the higher version wins.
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
| Limitations that shape phase 7 | Item 112 (`write_p95` reports the bucket), item 113 (fault start known to ±1 s from the event; finer with the watcher, D313) |

### 2.2 Decided in the phase 7 chats

| ID | Decision | Notes |
|---|---|---|
| D300 | A reference run "fails" when Patroni promotes a different member within 83.041 s of injection, read from the `patronictl history` row. A reference with failed transfers above a floor but no promotion is mis-sized: excluded and reported, never classified | Amended by D313 (the injection stamp) |
| D301 | "The reactive mechanism detected the fault" is the new leader's Patroni lock line. If that line is missing, the history row is used and the run flagged. Lead time exists for TP only | The same line follows a planned switchover, so it counts only after injection and only from a member that did not lead at injection |
| D302 | Held out by fault size: `c` is calibrated on a size that is not in the evaluation grid, and no calibration or rehearsal run feeds the curve | |
| D303 | FP, TN and lead time at every threshold come from replaying reference traces. Live `act` runs at 3 thresholds measure MTTR and the disruption window and check the replay | Amended by D311 |
| D304 | Fc 10 ms, Fe 5 ms, each a delay on all of the leader's egress | |
| D305 | The write signal is `write_mean`, the exact 30 s window mean from the histogram's `_sum` and `_count` | Built and pinned (`452f035`); exports added by correction 34 |
| D306 | Phase 7 works on `main`; one Claude Code session at a time | |
| D307 | Build by need date: Stop A (1 Dec), Stop B (2 Dec), Stop C (4 Dec or earlier), Stop D (5 to 7 Dec) | Start at once, finish early |
| D308 | `slow-then-crash` is compound: Fe, then freeze-then-kill of the same pod 45 s after the netem-seen stamp | Closes OQ80 |
| D309 | Before every run, the leader is switched back to a designated member while the control plane is idle in `log` mode | Closes OQ81 |
| D310 | Session 5 has two 600 s steady runs; `b`, the band, the floor and the steady 99th percentile come from both | Closes OQ82 |
| D311 | The replay checks staleness only; the act gates are null in `log` mode | Item 135 |
| D312 | Reset gate: state checks before the run, validity on the 6 evaluations before injection after it | Closes OQ72 |
| D313 | `freeze-kill.sh` gains `watch`, `watch-freeze` and `blip`. Injection is the netem-seen stamp for slow scenarios and `freeze_before` for `crash` and `blip` | Amends D300 |
| D314 | The harness captures `patronictl history` and all three members' Patroni logs after every run | |
| D315 | `fyp-analysis`: uv, Python 3.13, path dependency on the control plane with no extra, `lib` helpers loaded by path, `matplotlib`, `pytest` and `ruff` pinned | Stated by Claude; stands unless vetoed |

---

## 3. Definitions: what the classifier does

These definitions are fixed before any harness code (IR 3.1.3: metrics defined before data collection). The analysis code implements them; the brief may not change them.

### 3.1 Terms

1. **Scenario.** A fixed fault schedule on a fixed load profile: fault type, size, target and the offsets at which each fault object is applied and removed. Every run is at 50 transactions a second, 70/30, with the fixed seed. Evaluation runs last 300 s; the calibration steady runs last 600 s.
2. **Injection (D313).** The time the scenario's first fault reached the target, placed on `t_s`:
   1. a slow scenario (`slow-recovers`, `slow-then-crash`, calibration under Fc): the qdisc watcher's netem-seen stamp (polled every 0.2 s, on the db node's clock), cross-checked against Chaos Mesh's `Apply`/`Succeeded` event and flagged if the two are more than 1.5 s apart;
   2. `crash` and `blip`: `freeze_before`, as in D254, so phase 5's crash figures reproduce to the millisecond;
   3. evidence from before the watcher existed (session 4, kind checks): the event, flagged as "event only, ±1 s" (item 113).

   The observation window runs from injection for 83.041 s (D254). For the compound scenario, injection is the slow fault, not the later freeze. Laptop stamps are cross-checks only.
3. **Target.** The pod that leads when the scenario starts. Under D309 that is the designated member. Every fault object in the scenario targets that pod, resolved once before the run and recorded with its node and zone. It is never re-resolved during the run. In a proactive run that switched early, a later freeze therefore lands on a replica. That is the prevented failure, not a broken scenario. `netchaos.sh apply` resolves the current leader when it applies (D280); the harness checks that this is the recorded target, and on a mismatch deletes the object and aborts the run.
4. **Reference run.** The scenario with the control plane armed in `log` mode at threshold 1.0. Patroni's lease expiry is the only trigger.
5. **Treatment run.** The same scenario with the control plane armed in `act` mode at threshold θ.
6. **Opportunity.** One execution of one scenario at one threshold (IR Table 3.3). Under D303 one reference execution yields one opportunity at every threshold in the replay grid.

### 3.2 The reference outcome (D300)

| Outcome | Rule | Use |
|---|---|---|
| `failed` | A `patronictl history` row with its time inside [injection, injection + 83.041 s] whose new leader is a different member from the one that led at injection | TP or FN column |
| `survived` | No such promotion inside the window, and failed transfers inside the window at or below the floor | FP or TN column |
| `mis-sized` | No such promotion inside the window, and failed transfers inside the window above the floor | Excluded, reported with its counts |

The floor is the largest failed-transfer count in any 83 s span of either calibration steady run (D310), fixed at the freeze. Session 4's runs L, F5 and F10 had 0 503s, so the floor is expected to be 0. A promotion outside the window is reported, and the run is `survived` if it passes the floor, since the window is what the IR judges.

Three things to watch:

1. The guard does real work. Kind check 11 (20 ms on the leader's egress) had 1,333 503s and no promotion. Without the guard it would count as `survived`, and a proactive switch on it would count as a false positive while users saw heavy errors.
2. A `mis-sized` reference does not get a replacement run automatically. It says the fault is too big for the grid, so the scenario is resized, not repeated.
3. History rows with an unchanged leader exist after cluster restarts. A row counts only if the leader changed member.

### 3.3 Classifying the treatment (Figure 3.2, D303, D311)

**Replay.** For a reference trace and a threshold θ, the predicted crossing is the first evaluation at or after injection where all of these hold:

1. `score >= θ`;
2. neither signal is stale (no `skip_stale`);
3. in a `failed` reference, the evaluation is before the detection time of D301.

The act gates (`cluster_read`, `leader_present`, `replica_streaming`, `no_pending`) are not checked, because `log` mode logs them as null (D311, item 135). The live runs are the check on them.

Scores are recomputed from the logged raw signals with the frozen parameter set through `fyp_control_plane.score` (D261, D266). The logged `score` field is only cross-checked.

**Cells:**

| Reference | Crossing predicted at θ | Cell | Records |
|---|---|---|---|
| `failed` | Yes | TP | Lead time (replay); MTTR and disruption window (live runs only) |
| `failed` | No | FN | MTTR and disruption window of the reference itself (the arm "fell back to reactive detection") |
| `survived` | Yes | FP | Disruption window (live runs only) |
| `survived` | No | TN | Nothing; counted in the denominator |

FP rate at θ = FP / (FP + TN), over the `survived` references of all scenarios at that θ.

**Replay check.** Each live treatment run at θ is checked against the replay of the same scenario's references at θ. It passes if its first `act` line's `t_s`, measured from its own injection, lies inside [earliest, latest] predicted crossing across those references, widened by one evaluation (5 s) at each end, and if its cell (crossed or not) matches the majority of the replayed references. Any failed check is reported. The live result then wins for that scenario and threshold, and the write-up states the disagreement. A live run that a gate refused is reported against its replay. The proportion of live runs that pass is reported as the replay's validation result.

Common mistakes:

1. Replaying on the logged `score` alone. Lines logged as `skip_stale` carry no score, and an armed `act` run would not act on them.
2. Counting a crossing after the reference's own promotion as a TP. After detection the reactive arm has already acted.
3. Reading the FP curve's smooth shape as a finding. Every threshold reads from the same traces, so the curve can only fall as θ rises (item 130).
4. Comparing crossing times on the laptop's clock. Crossings are measured from each run's own injection.
5. Reading a lock line as reactive detection without checking who led at injection. The same line follows a planned switchover, including the reset's (D309).

### 3.4 Metrics

| Metric | How it is computed | Where it comes from |
|---|---|---|
| MTTR | From the done time of the first transfer that ended without an acknowledgement, at or after injection, to the done time of the first acknowledgement by the promoted primary (Table 3.3) | `acks.jsonl`; the promoted node from the history row (never `action.member`) |
| Disruption window | From the done time of the last transfer acknowledged before the first failed transfer to the same end point | Same |
| Data loss | Transfers acknowledged to the client and absent from the promoted primary, by id | D241 |
| Trigger lead time | Detection time (D301) minus the predicted crossing time at θ, in the same reference run | The reference's JSONL and Patroni log, both placed on `t_s` |
| FP rate | Section 3.3 | Replay |

`lib/fault_timing.py` assumes a freeze. Its end point is the first acknowledgement sent after `freeze_confirmed`, and its start is "the last acknowledgement before the anchor". For `crash`, the analysis calls it exactly as phase 5 did, so D254's figures reproduce. For any other anchor (a slow fault, a switchover, a false positive) `metrics.py` wraps it: the end point is the first acknowledgement by the promoted primary after the promotion row, and the start is the last acknowledgement before the first failed transfer. When the anchor is Fe these two starts differ, because failed transfers begin well after injection.

Lead time is reported to the second. The 5 s evaluation interval is the floor on its resolution (IR 2.3.5), and the lock line is up to one `loop_wait` (1 s) after the lease expires. Times from the db nodes' clocks carry the offsets that `node-clock-check.sh` records; the report gives that error bound beside each lead time. Lead time does not depend on the injection stamp. No time is judged on an `anchor`-placed line.

For an FP the disruption window starts at the last acknowledgement before the switchover's first failed transfer. It has no MTTR (Figure 3.2: "a disruption window and no recovery interval"). On EKS one forced switchover at steady load cost 101 503s over 3.28 s (session 4, run T), so a false positive's cost is a few seconds of failed writes.

`write_mean` (D305) is reported as a number in seconds; `write_p95` values in the session 4 evidence are reported by histogram bucket only (items 110, 112).

---

## 4. What lives where

| Component | Lives in | Notes |
|---|---|---|
| Analysis code | `infra/analysis/` (uv project `fyp-analysis`, no image) | D266, D315. Imports `fyp_control_plane.score` through a uv path dependency without the `server` extra (D275). Loads `lib/issue_time.py`, `fault_timing.py` and the D241 matcher by path, unchanged. Reads both `write_p95` and `write_mean` |
| Harness scripts | `infra/scripts/experiment/` | `scenario-run.sh`. Calls `cp-ctl.sh`, `loadgen-run.sh --cp-arm`, `netchaos.sh`, `switchover.sh --candidate`, `pre-run-gate.sh` and `freeze-kill.sh`. On EKS through `eks-run.sh`, whose `ALLOWED` list gains `scenario-run.sh` (brief Section 6) |
| Freeze issuer modes | `freeze-kill.sh` (shared file, listed in the brief) | `watch` (Stop B), `watch-freeze` and `blip` (Stop C) (D313) |
| Scenario definitions | `infra/scripts/experiment/scenarios/*.yaml` | One file per scenario, versioned, so every run names the exact file and its sha256 (R3) |
| Matrix manifest | `docs/evidence/matrix/<session>.jsonl` (git-ignored, like all evidence) | One line per run: scenario, arm, θ, run id, params id, verdicts, outcome, validity |
| Run evidence | `docs/evidence/runs/<run>/`, as today | The harness adds the scenario file, the designated member, the target with node and zone, every fault and issuer stamp, the netem-seen stamp, the Chaos Mesh event, the gate results, `patronictl history` and three Patroni logs |
| Parameter set and freeze record | `docs/checkpoints/p7-freeze.md`, tag `p7-score-freeze` | Section 9.4 |

To check that the analysis does not pull in the web stack: `cd infra/analysis && uv tree | grep -E 'starlette|uvicorn'` prints nothing. Stop A puts this check in a test.

---

## 5. Analysis code (Stops A and D)

Fixtures: EKS session 4's runs L, F5, F10 and T, the phase 6 kind checks 6, 9, 11 and 13, kind runs a and b (correction 32), and the phase 5 EKS crash runs e9f0, b602 and 7b46. Fixtures under 1 MB are committed; larger ones are read from `docs/evidence/`, and their tests skip with a reason if the folder is absent.

### 5.1 Modules

| Module | Stop | Does |
|---|---|---|
| `load.py` | A | Reads a run folder and places every stamp on `t_s` with `issue_time.py`, `near` first, `anchor` flagged. Takes each run's parameter set from its own `${EV}.control-plane.json`, never from `params_id` alone |
| `injection.py` | A | One injection time per run with its source (Section 3.1, item 2) |
| `outcome.py` | A | The reference outcome of Section 3.2 |
| `metrics.py` | A, D | MTTR, disruption window and data loss in Stop A (Section 3.4); lead time in Stop D |
| `calibrate.py` | A | From any number of steady runs and Fc runs: `b` (inclusive 95th percentile of the window value, pooled; brief correction 17's method), `c` (median of the window value from 6 evaluations after injection to injection + duration, not to the delete), the band ([min, max] over the steady runs), the D262 range (score's steady 99th percentile and its median under Fc), the floor, the three live thresholds, and for `write_p95` evidence only, the bucket of each value |
| `validity.py` | A | D312's check on the 6 evaluations before injection |
| `replay.py` | D | The first staleness-gated crossing for every θ in a grid (0.00 to 1.00 in steps of 0.01) |
| `classify.py` | D | Figure 3.2's cells per (run, θ), the replay check, the confusion matrix per θ and per fault class |
| `report.py` | D | The Chapter 5 tables |
| `plots.py` | D | D257's per-run plots and the trade-off curve |
| `cli.py` | A, D | `run` and `calibrate` in Stop A; `pair`, `matrix` and `plot` in Stop D |

### 5.2 Tests

Stop A:

1. Synthetic runs for each outcome, a promotion just inside and just outside the window, an unchanged-leader history row, a lock line before injection, a missing lock line (falls back and flags), an `anchor`-only stamp and a run with no watcher stamp.
2. Score recomputation equals the logged `score` on every kind and EKS line under its own parameter set.
3. `metrics.py` reproduces D254's MTTR and disruption window for e9f0, b602 and 7b46 to the millisecond, with data loss 0.
4. A dry calibration on EKS evidence: run L as steady, F10 as if it were Fc. It records `b`, `c`, the band, the range and the three thresholds, and does not assert values. These runs carry `write_p95`, so item 112's step will show. (Under a dry trial set the context pass found F5 scoring 0.756, because p95 clamps. The same check with `write_mean` evidence is expected near 0.5.)
5. `calibrate` on kind runs a and b reproduces `kind-placeholder-3`'s `b` and `c` exactly.

Stop D:

6. Synthetic cases for every cell, a stale-gated crossing and a crossing after detection.
7. A replay sanity check on kind: check 11's trace rescored under `kind-placeholder-2`, replayed at 0.4, compared with check 13's live act 14.9 s after its apply. It is n = 1 with kind timings, so it tests the code path, not the assumption.
8. Plots render on one kind folder and one EKS folder.

---

## 6. The fault grid

### 6.1 Scenarios

The grid follows the 2 × 2 of {gradual, abrupt} × {fails, recovers}. It needs both columns of Figure 3.2, so the FP denominator is never empty. Fe is 5 ms on all of the target's egress (D304).

| Scenario | Class | Schedule (from the run start, on `t_s`) | Reference expected | Purpose |
|---|---|---|---|---|
| `slow-recovers` | Gradual, recovers | Fe on the target from about 120 s, for 120 s | `survived` | FP and TN source |
| `slow-then-crash` | Gradual, fails | Fe on the target from about 120 s to the end of the run; freeze-then-kill of the target 45 s after the netem-seen stamp (D308) | `failed` | The only TP source |
| `crash` | Abrupt, fails | Freeze-then-kill at 120 s (phase 5's crash fault) | `failed` | Reactive baseline; FN expected (signals go stale) |
| `blip` | Abrupt, recovers | Freeze of the target for 8 s at 120 s, then thaw, no kill | `survived` | The realistic false positive: window values stay high for up to 30 s after a transient |

Calibration scenarios, used in session 5 only: `cal-steady` (600 s, no fault) and `cal-fc` (300 s, Fc 10 ms from about 120 s for 120 s).

Notes:

1. **Sizes (D304).** Fc 10 ms calibrates `c`; Fe 5 ms is the only slow size in the grid. With session 4's figures, `repl_lag` under 5 ms scales to about 0.5 against a 10 ms `c` ((0.0067 - 0.0016) / (0.0116 - 0.0016)), and `write_mean` to about 0.52 ((0.106 - 0.018) / (0.189 - 0.018)). So the evaluation fault lands mid-range and the three live thresholds (Section 8) separate. This holds for `write_mean` only. Under `write_p95` the latency signal clamps to about 1 under either size, which is why the dry trial set scored F5 at 0.756.
2. **Why the freeze is at +45 s in `slow-then-crash`.** The window runs 83.041 s from injection. C3's promotion comes about 22 s after a freeze (D254: 21.5 to 22.6 s). A freeze at +45 s puts the promotion near +67 s, inside the window with about 15 s to spare, and 45 s is enough for the 30 s window to fill. The 45 s is counted from the netem-seen stamp, not from the laptop's mark (Section 6.2).
3. **Why `blip` is 8 s.** The leader lock lasts 20 s (C3 `ttl`). An 8 s freeze leaves 12 s of margin, so Patroni should not fail over. If the reference promotes anyway, `blip` is `failed` by D300 and the freeze is shortened.
4. **The ramp (rejected, D308).** A delay stepped up until the leader cannot renew its lease would pass through saturation, `netchaos.sh` allows one object at a time and 50 ms at most, and a running NetworkChaos cannot be edited.
5. **Network partition (Q5).** Not in the grid. Chaos Mesh's partition is untested on AL2023 and it loses writes by design (item 102).
6. **20 ms.** Untested on EKS and not needed. It stays out unless 5 ms stops moving the signals.

### 6.2 Fault timing on EKS (D280, D313)

`netchaos.sh apply` runs through `eks-run.sh`, which runs `lab_guard` first, so the apply starts 7 to 10 s after the caller's mark and the gap varies. For a single-fault scenario this does not matter, because the window starts at the measured injection.

For `slow-then-crash` it matters. A freeze timed from the laptop's mark would land about 35 s after the delay instead of 45 s. `freeze-kill.sh --run` refuses a target that is not the leader, so the issuer has to start before the fault. The issuer is `freeze-kill.sh watch-freeze <target> 45`: started before the run, it polls the target's qdisc every 0.2 s, stamps the moment netem appears, and freezes then kills 45 s later. `slow-recovers` and the calibration runs start `freeze-kill.sh watch` instead, which stamps and exits without freezing, so every slow scenario gets the same injection stamp. `blip` uses `freeze-kill.sh blip <target> 8`, timed the same way as crash mode's freeze; its thaw writes 0 to `cgroup.freeze`, and the script's rule against that is lifted for `blip` only.

The netem qdisc may survive the kill. Stop C reads the qdisc after each kill, and the pre-run gate catches any leftover.

`netchaos.sh` refuses a second NetworkChaos while one exists, so `netchaos.sh check` must exit 0 before every run (Section 7.2).

---

## 7. The paired-run harness (Stops B and C)

### 7.1 One scenario, one run

`infra/scripts/experiment/scenario-run.sh <scenario> <arm> [θ]`, where the arm is `ref` or `treat`:

1. Pre-run gate (Section 7.2). Abort the run if it fails.
2. Record the target: the leader's pod, node and, on EKS, zone.
3. Set the control plane while idle: `cp-ctl.sh config log 1.0` for `ref`, `cp-ctl.sh config act θ` for `treat`.
4. Start the issuer the scenario needs (`watch`, `watch-freeze`, `blip`, or the existing `--run` for `crash`).
5. `loadgen-run.sh --cp-arm steady <length>`; the scenario's NetworkChaos, if any, through `netchaos.sh apply` at its mark; check the applied target equals the recorded one, and abort on a mismatch.
6. After the run, every time: `cp-ctl.sh config log 1.0` (at once after every `act` run), fetch the JSONL, `netchaos.sh delete` then `netchaos.sh check`, capture `patronictl history` and the Patroni logs of all three members (D314, the method of `loadgen-run.sh:842-859`), copy out with D247.
7. `fyp-analysis run <folder>`, then one line in the matrix manifest.
8. A run that fails its own verdicts is discarded, never repaired by hand.

`scenario-run.sh --dry-run` prints every command, including the EKS path, and calls nothing.

### 7.2 Reset gate (D309, D312)

Before every run:

1. No NetworkChaos (`netchaos.sh check` exits 0) and no frozen cgroup.
2. Control plane idle in `log` 1.0, with the expected `params_id` and parameter-set hash.
3. Three members, two streaming, no `scheduled_switchover` in `/cluster`.
4. The leader is the designated member (`DESIGNATED_LEADER`, default `patroni-0`, set per session). If not, `switchover.sh --candidate <designated>` while the control plane is idle in `log`, then items 1 to 3 again.
5. `pre-run-gate.sh` passes (D118, D208's row counts).
6. 60 s with no switchover, fault or config change.

After every run, the analysis checks validity: on the 6 evaluations before injection, each signal's window value lies inside the band (D310) widened by a margin on each side (default 20% of the band's width, fixed at the freeze). A run that fails is kept, marked invalid, reported with its values, and not classified. Until Cal-S1 and Cal-S2 exist, the band comes from session 4's run L for `repl_lag` and kind run a for `write_mean` on kind.

v1.1's rule ("both signals back in band at idle") is dropped: with no load between runs, `write_mean` goes stale and the gate could never pass.

### 7.3 What a run costs

On EKS the reset costs about 2.5 to 3.5 min (the context pass's estimate), not 2. A 300 s run with its overhead and reset takes about 14 min; a 600 s run about 19 min.

### 7.4 Kind rehearsal for Stop B

On `fyp` at C3, kind timings only (D59), only when no EKS session runs, under `kind-placeholder-3`:

1. `cal-steady` once and `cal-fc` once as `ref`, then `fyp-analysis calibrate` on the two. This proves session 5's path end to end.
2. `slow-recovers` once as `ref` and once as `treat` at θ 0.5.
3. Each run passes its reset gate, at least one reset switches the leader back, the netem-seen stamp sits near the Chaos Mesh event, and `fyp-analysis run` gives each run an outcome and a validity result.
4. `slow-recovers` is expected `survived`. A different outcome is reported, not tuned away.

Target 2 Dec.

### 7.5 Kind rehearsal for Stop C

1. `slow-then-crash`, `crash` and `blip` once each as `ref`; `slow-then-crash` once as `treat` at θ 0.5.
2. The freeze in `slow-then-crash` lands 45 s ± 1 s after the netem-seen stamp, and its promotion lands inside the window.
3. `crash` and `slow-then-crash` come out `failed`, `blip` comes out `survived`. A different outcome is reported, not tuned away.
4. The qdisc is read after each kill.

Target 4 Dec, earlier if Stop B is accepted earlier.

---

## 8. The evaluation matrix (sessions 6 to 8)

Session 4 set the pace: four runs (one 600 s, three 300 s) took 48 min from the first start to the last end, copy-outs under 1 min each (C = 1). With the reset at 2.5 to 3.5 min, a 300 s run takes about 14 min. A session whose bootstrap succeeds first time has about 2 h 30 min of run time before D252's hard stop, so about 10 to 11 runs. Sessions 6 to 8 hold about 30 to 33.

| Block | Runs |
|---|---|
| References: 4 scenarios × 4 repeats | 16 |
| Live `treat`, `slow-then-crash`: 3 thresholds × 2 | 6 |
| Live `treat`, `slow-recovers`: 3 thresholds × 1 | 3 |
| **Committed total** | **25** |
| Stretch: a fifth reference per scenario, a third live repeat per threshold on `slow-then-crash` | +7 |

The committed 25 fit even if one session loses an hour to the link (OQ62). The stretch runs only after all 25 are in, and session 9 (8 Dec) stays for replacements and resizes. With the corrected reset cost, the full stretch block probably does not fit; it is run in the order listed until time runs out.

1. **Threshold levels.** The replay covers 0.00 to 1.00 in steps of 0.01. The three live levels sit at 25%, 50% and 75% of the D262 range [score steady 99th percentile, score median under Fc], rounded to 0.01 and fixed at the freeze.
2. **Order.** Each session runs references of all four scenarios and part of the live block, interleaved. Running every reference in session 6 and every treatment in session 8 would put each session's own variation (a new cluster each time) into the arm comparison.
3. **If Stop C is late.** Session 6 runs `slow-recovers` and `crash` (the existing issuer); `slow-then-crash` and `blip` move to sessions 7 and 8.
4. **What the counts support.** Per threshold, the FP rate has 8 opportunities (`slow-recovers` and `blip` references) and TP plus FN has 8. Proactive MTTR has 2 runs per threshold on one scenario. The write-up reports n and the spread at every point (IR 3.1.3) and treats the curve as indicative.
5. **The 120-run matrix stays rejected** (it does not fit), and threshold levels are not cut before repeats (two levels cannot show a trade-off).

---

## 9. Calibration (session 5, 3 Dec) and the freeze (4 Dec)

### 9.1 Before session 5

1. **Correction 32 (D305).** Done 30 Nov: code, image, pin, kind check (`p6-d.md`). Correction 34 added the exports; correction 35 checks them live.
2. **The node AMI (OQ71).** Pin `release_version` to `1.36.5-20261119` before session 5, so sessions 5 to 8 share session 4's kernel. It is a Terraform change the user runs. Without it a new AMI release between 3 and 7 Dec would change the environment between calibration and evaluation (IR 3.1.3).
3. **The network route.** Before `eks-up.sh`: a 2 MB read from S3 in us-east-1 and the 1.6 MB EKS GET. If the home route runs at a few KB/s, switch to the second carrier first (OQ62, OQ65).
4. **The evidence step.** `lib/aws-lab.sh` defaults to `p6-s4`; the session 5 prompt sets `p7-s5` in its own correction.
5. **The phase 7 branch.** Merged into `main` (`6b35d6a`, D306). Done.
6. **Stops A and B** accepted, so calibration runs through the harness. If Stop B is not accepted by the evening of 2 Dec, session 5 runs the calibration with `netchaos.sh` by hand, with a manual capture of history and Patroni logs after each run (D314).
7. **The Learner Lab budget** read and recorded (last read 25 Nov: USD 5 of 50; about USD 2.50 per session).

### 9.2 Session 5 runs (the prompt is written in the phase 7 execution chat)

| Run | What | Gives |
|---|---|---|
| Cal-S1, Cal-S2 | `cal-steady`, 600 s, `log` 1.0 (D310) | `b` for each signal; the band; the score's steady 99th percentile; the floor |
| Cal-F1, Cal-F2 | `cal-fc`, 300 s, Fc 10 ms on the leader for 120 s, `log` 1.0 | `c` for each signal; the score's median under Fc |
| Cal-F3 | As Cal-F1, if the run-start rule allows | A third value for `c`'s median |
| Rehearsal | `slow-recovers` as `ref`, then as `treat` at a placeholder θ, under `eks-uncalibrated`; `slow-then-crash` as `ref` if Stop C is accepted | The harness on EKS: the watcher, the reset gate, the capture, copy-outs. Its numbers are discarded |

About 6 to 8 runs after the bootstrap, roughly 1 h 40 min to 2 h. No calibration run, and no rehearsal run, feeds the curve (D302). Fe is not run in session 5 except inside the rehearsal.

### 9.3 Computation (3 to 4 Dec, offline)

1. `fyp-analysis calibrate --steady Cal-S1 Cal-S2 --fc Cal-F1 Cal-F2 [Cal-F3]` gives `b`, `c`, the band, the D262 range, the floor and the three live thresholds.
2. Weights stay at 0.5 and 0.5 unless one signal does not move under Fc, in which case they change once and the change is recorded (D261).
3. The validity margin (D312) is fixed.
4. The parameter set gets its id, `eks-cal-1`. No id is ever reused.

### 9.4 The freeze

The parameter set reaches the control plane through the chart (D266). Applying it is a phase 6 brief correction (Section 12, item 2). The freeze is then:

1. **Tag** `p7-score-freeze` on the commit that pins `eks-cal-1` in `values-eks.yaml`, after `check-eks-values.sh` passes.
2. **Record** `docs/checkpoints/p7-freeze.md`: every parameter (`b`, `c`, weights per signal), the window (30 s), the evaluation interval (5 s), both signal expressions, `params_id`, the image digest, the chart version, the node AMI release, the sha256 of the parameter file, the calibration run ids, the D262 range, the three live thresholds, the failed-transfer floor, the band and the validity margin, the designated leader rule, Fc and Fe, and each scenario file's sha256.
3. **Register** entries for the parameter set and the freeze.

After the tag, any change to the frozen items voids the runs that follow it. The reactive configuration (C3) and the workload were already fixed.

D258's slip rule holds: if session 5 fails, the freeze goes ahead on the kind values with a limitation line.

---

## 10. Steps

| Step | Who | Scope | Exit check | Target | Status |
|---|---|---|---|---|---|
| 1 | Claude Code | Context pass (read-only) | `docs/checkpoints/p7-context.md` | 30 Nov | Done 30 Nov |
| 2 | Claude Code | Phase 6 brief corrections 32 to 35 (`write_mean`, exports, live export check, worktree retired) | Each correction's DONE line | 30 Nov | 32 to 34 done; 35 sent |
| 3 | Claude Code | Stop A: analysis code for calibration (Section 5) | Section 5.2 tests 1 to 5 | 1 Dec | Not started |
| 4 | Claude Code with the user | Stop B: single-fault harness and kind rehearsal (Section 7.4) | Section 7.4 | 2 Dec | Not started |
| 5 | Phase 7 execution chat and the user | Session 5 prompt; AMI pinned (OQ71) | Section 9.1; the user accepts the prompt | 2 Dec | Not started |
| 6 | User runs EKS; Claude Code runs the checks | Session 5: calibration and the harness rehearsal on EKS | Section 9.2 | 3 Dec | Not started |
| 7 | Claude Code with the user | Stop C: freeze scenarios and kind rehearsal (Section 7.5) | Section 7.5 | 4 Dec or earlier | Not started |
| 8 | Phase 7 execution chat | Calibration, the parameter set, the freeze | Section 9.4 | 4 Dec | Not started |
| 9 | User and Claude Code | Sessions 6 to 8 (phase 8), session 9 if needed | Section 8 | 5 to 8 Dec | Not started |
| 10 | Claude Code, outside EKS hours | Stop D: replay, classification, reports, plots | Section 5.2 tests 6 to 8 | 5 to 7 Dec | Not started |

---

## 11. Calendar

| Date | Phase 7 | Alongside |
|---|---|---|
| 28 Nov | Plan v1.0, D300 to D303 | EKS session 4 (evening, D279) |
| 30 Nov | Plan v1.1 and v1.2; D304 to D315; context pass; corrections 32 to 35; the phase 7 brief; Stop A starts | Write-up |
| 1 Dec | Stop A | |
| 2 Dec | Stop B and its kind rehearsal; AMI pin; session 5 prompt | |
| 3 Dec | EKS session 5: calibration | |
| 4 Dec | Freeze; Stop C | |
| 5 to 7 Dec | Sessions 6 to 8; Stop D outside session hours | Final meeting in the week of 7 Dec (control plane demo, provisional sweep) |
| 8 Dec | Session 9 if needed | |
| 10 Dec | | Demo video on kind |
| 12 Dec | | Submission |

---

## 12. Changes to phase 6's code that phase 7 needs

These are written as phase 6 brief corrections:

1. **Corrections 32 to 34: `write_mean` (D305) and its exports.** Done 30 Nov.
2. **Correction 35:** the exports run live against kind run b, a test that `prom-export.sh` and `signals.py` keep the same expression, and the phase 7 worktree retired (D306).
3. **Apply the frozen parameter set** to `values-eks.yaml` on 4 Dec and pin it. The context pass reports exactly which files that touches.
4. **Still owed from phase 6 (not phase 7's to do):** the control plane plan's Section 5 statuses (v1.4, repository copy too) and the build plan's phase 6 row.

The `ALLOWED` list and the `freeze-kill.sh` modes are shared-file changes in the phase 7 brief (its Section 6), not phase 6 corrections. Evidence capture is in the harness (D314), so `loadgen-run.sh` does not change.

---

## 13. Open questions

| ID | Question | Leaning | Blocking |
|---|---|---|---|
| OQ71 | Pin the node AMI before session 5? | Yes, `1.36.5-20261119` | Yes, for session 5 |
| D81 | Is etcd leader placement controlled? | Not controlled; record it per run | No |
| Q6 | Which black-box acceptance tests count for Chapter 5? | The context pass lists the existing suites (its Section J) | No |
| Q5 | Does the network partition join the grid? | No | No |

Closed since v1.1: OQ72 (D312), OQ80 (D308), OQ81 (D309), OQ82 (D310), and the context pass's Q1 to Q5, Q7 and Q8 (D307, D311 to D315).

---

## 14. Risks

1. **The watcher stamp and the event disagree.** If the netem-seen stamp and the Chaos Mesh event sit more than 1.5 s apart, the run is flagged. If it happens often, the db node's clock offset or the poll is suspect, and the kind rehearsal shows it first.
2. **The replay disagrees with live runs.** The live result wins for that point (Section 3.3), and the FP curve then rests on fewer live points. The 9 live runs are the check, and they also show how often a gate refuses an act the replay counted (item 135).
3. **`slow-then-crash` misses the window.** If the promotion lands after +83 s, the scenario reads as `survived`. The +45 s freeze, counted from the netem-seen stamp, leaves about 15 s; the kind rehearsal checks it.
4. **Stop B is late.** Session 5 runs the calibration with `netchaos.sh` by hand, with a manual capture after each run, as session 4 did, and the harness first meets EKS in session 6.
5. **Stop C is late.** Session 6 runs `slow-recovers` and `crash` only (Section 8, item 3).
6. **Validity fails often.** If many runs fail D312's check, the band from two steady runs is too narrow for a new cluster. The margin is fixed at the freeze; if sessions 6 to 8 show the problem, it is reported, not widened mid-matrix.
7. **The link.** Two of session 4's three bootstraps died on the home route. The route check (Section 9.1, item 3) runs before every session.
8. **The laptop.** No kind runs while an EKS session runs; copy-outs stay at `COPY_WORKERS` 6.
9. **Calibration on one session.** As control plane plan risk 4; D258's slip rule applies.

---

## Appendix A: Step documents

Plan: `docs/plans/FYP_Part2_Experiment_Phase_Plan.md`.

Step 1: context-pass prompt `claude/CC_ContextPass_P7.md` v1.1 (report `docs/checkpoints/p7-context.md`).

Step 2: `claude/CC_Brief_P6_Correction_32.md` and the corrections after it, appended to the phase 6 brief's Section 10.

Steps 3, 4, 7 and 10: brief `claude/CC_Brief_P7_Experiment.md` (repository copy `docs/briefs/CC_Brief_P7_Experiment.md`); stop reports `docs/checkpoints/p7-a.md` to `p7-d.md`.

Steps 6 and 9: session prompts written in the phase 7 execution chat after each stop.

## Appendix B: Session 4 figures used here (EKS, n = 1 per setting, `eks-uncalibrated`)

| Run | `repl_lag` median before / during / after | `write_p95` median before / during / after |
|---|---|---|
| L (steady 600 s) | 0.001277 (p95 0.001552, max 0.00159) | 0.02431 (p95 0.02438) |
| F5 (5 ms for 120 s) | 0.00146 / 0.00672 / 0.00220 | 0.02434 / 0.24239 / 0.16169 |
| F10 (10 ms for 120 s) | 0.00154 / 0.01157 / 0.00324 | 0.02436 / 0.24317 / 0.21065 |

The Load Generator's mean write latency (the gate for D305): L median 0.01814; F5 during 0.10607; F10 during 0.18853. It reads about 0.75 ms above the histogram's mean.

F5 and F10: 0 503s, longest gap between acknowledgements 0.16 s, at most 12 requests in flight, no failover by Patroni, both signals above run L's p95 for 23 to 24 consecutive evaluations. Run T (`act` 0.0): promotion 3.445 s after the act line, 101 503s over 3.28 s, data loss 0.

## Appendix C: v1.1 points the context pass corrected

1. Section 3.3 item 3: the gates are not logged in `log` mode (now D311).
2. Section 3.2: a history row counts only if a different member leads.
3. Section 3.4: `fault_timing.py`'s end point assumes a freeze, and its start differs from this plan's when the anchor is Fe (now wrapped, Section 3.4).
4. Section 5.1: `c` runs to injection + duration, not to the removal.
5. Section 6.1 note 1 holds for `write_mean` but not for `write_p95` (a dry trial set scored F5 at 0.756).
6. Section 6.2: `--run` refuses a non-leader, so the issuer must start before the fault (now D313); the netem qdisc may survive the kill.
7. Section 7.2 item 5 could not pass (now D312).
8. Section 8: the reset costs about 2.5 to 3.5 min on EKS, not 2.
9. Section 12 item 4: steady runs captured no history or logs (now D314).
10. `ruff` and `matplotlib` were pinned nowhere (now D315).
11. The lock line also follows a switchover, so it is never read alone as "reactive".
