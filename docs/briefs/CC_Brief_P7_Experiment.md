# Claude Code brief: phase 7, experiment tooling

Version 1.0, 30 November 2026, from the phase 7 execution chat. Repository copy: `docs/briefs/CC_Brief_P7_Experiment.md`.

This brief builds the experiment tooling: the analysis code in `infra/analysis/`, the paired-run harness in `infra/scripts/experiment/`, and two new modes in `freeze-kill.sh`. The work is ordered by when each piece is first needed (D307). Calibration on EKS is on 3 Dec and the freeze on 4 Dec, so the parts that calibration needs come first. Start as soon as correction 35 of the phase 6 brief reports done. Finishing a stop early is better than finishing it on its target date.

The definitions behind every module are in `docs/plans/FYP_Part2_Experiment_Phase_Plan.md` v1.2, Section 3, and in the decision register (D300 to D315). This brief does not change them. Read the plan, then `docs/checkpoints/p7-context.md`, before writing any code. If this brief and the context pass disagree on a fact about the repository (a file, a line, a flag, a behaviour), stop and report it. Do not pick one yourself.

---

## 0. Rules for every session under this brief

1. **Branch and worktree (D306).** Work on `main` in the main worktree. Run `git worktree list` at the start of every session and record the output. Only one Claude Code session works in this repository at a time. If another session is running, stop and ask.
2. **New files only, apart from the listed shared-file changes.** New code goes under `infra/analysis/`, `infra/scripts/experiment/`, `docs/` and test folders. The shared files this brief changes are listed in Section 6, each with its stop. Every other shared file stays untouched. That includes `loadgen-run.sh`, `netchaos.sh`, `cp-ctl.sh`, `lib/aws-lab.sh`, `prom-export.sh`, `switchover.sh`, and everything under `infra/control-plane/**` and `infra/charts/**`. If you find you need one of them changed, stop and say why.
3. **No EKS.** This brief never calls EKS. Never run `terraform`, `eks-up.sh` or `eks-down.sh`. Never change AWS. Never push. EKS sessions get their own prompts.
4. **Kind only when allowed.** No kind run on `fyp` while an EKS session is running. Kind timings are not measurements (D59). Every kind run is at C3.
5. **The Docker rule** comes before any docker or kind command, word for word:

```
DOCKER RULE (check before any docker or kind command; step 1 as amended by D273)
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
```

6. **Evidence rules.** These hold in code and in reports alike:
   1. The promoted node comes from the `patronictl history` row, and it must be a different member from the one that led at injection. History rows with an unchanged leader exist after cluster restarts. Never take the promoted node from `action.member`.
   2. Never judge a time on an `anchor`-placed line. Flag it and move on.
   3. A fault ends at injection + `duration`, not at the delete.
   4. Take each run's parameter set from its own `${EV}.control-plane.json`. The `params_id` `eks-uncalibrated` names two different sets (one with `write_p95` in session 4, one with `write_mean` at HEAD). A new `params_id` is never reused.
   5. The Patroni line `promoted self to leader by acquiring session lock` also follows a planned switchover. Never read it alone as "reactive detection". It counts only after injection and only from a member other than the one that led at injection.
7. **Decisions you take alone.** Where this brief is silent, take the safer reading, write it down, and list it in the stop report under "decisions taken alone". Do not ask mid-stop unless something would be hard to undo.
8. **Commits.** Commit this brief to `docs/briefs/CC_Brief_P7_Experiment.md` first, on its own (`docs: phase 7 brief v1.0`). The user will place plan v1.2 at `docs/plans/FYP_Part2_Experiment_Phase_Plan.md`. Commit it on its own too (`docs: phase 7 experiment plan v1.2`). Later corrections to this brief go into its Section 10, committed before their code, numbered from 1.
9. **Stops.** Each stop ends with a report in `docs/checkpoints/`, committed, then the line `STOP <letter> DONE <commit>`, and then you wait. Do not start the next stop until the user accepts the report.

---

## 1. Decisions this brief rests on

| ID | What it means for the code |
|---|---|
| D300 | Reference outcome: `failed` if a history row puts a promotion of a different member in [injection, injection + 83.041 s]; `survived` if not and failed transfers in the window are at or below the floor (0 until the freeze); otherwise `mis-sized` (excluded, reported) |
| D301 | Reactive detection is the new leader's lock line (rule 6.5); if it is missing, the history row is used and the run flagged. Lead time exists for TP only, to the second |
| D302, D304 | Calibration fault Fc is 10 ms; the grid's slow fault Fe is 5 ms; both are delays on all of the leader's egress. No calibration or rehearsal run feeds the curve |
| D303 | FP, TN and lead time at every threshold come from replaying reference traces. Live `act` runs at 25%, 50% and 75% of the D262 range check the replay |
| D305 | The write signal is `write_mean`. Older evidence keeps `write_p95` and rescores under its own set |
| D306 | `main` only, one Claude Code session at a time |
| D307 | Build order by need date: Stops A to D below |
| D308 | `slow-then-crash` is compound: Fe on the target, then freeze-then-kill of the same pod 45 s after Fe's injection |
| D309 | Before every run, the leader is switched back to one designated member while the control plane is idle in `log` mode |
| D310 | Session 5 runs two steady runs; `b`, the band and the floor come from both |
| D311 | The replay checks staleness only. The act gates are null in `log` mode, so they cannot be replayed |
| D312 | The reset gate checks state before the run; validity is checked after the run on the 6 evaluations before injection |
| D313 | A new `freeze-kill.sh` watcher polls the target's qdisc for netem. Injection for a slow scenario is the netem-seen stamp, with the Chaos Mesh event as a cross-check. For `crash` and `blip`, injection is `freeze_before` |
| D314 | The harness captures `patronictl history` and all three members' Patroni logs after every run |
| D315 | The analysis code's project layout (Section 2.1) |

---

## 2. Stop A: analysis code for calibration (target 1 Dec; start now)

Stop A builds what calibration on 3 and 4 Dec needs: reading a run, the reference outcome, the metrics, and the calibration figures. Replay, classification, reports and plots wait for Stop D.

### 2.1 Project layout (D315)

1. A uv project `fyp-analysis` in `infra/analysis/`, `requires-python = "==3.13.*"`.
2. A path dependency on `../control-plane` with no extra, so only `fyp_control_plane` and its standard-library `score.py` install. Check: `cd infra/analysis && uv tree | grep -E 'starlette|uvicorn'` prints nothing. Put the check in a test.
3. `infra/scripts/lib/issue_time.py`, `fault_timing.py` and the D241 matcher are loaded by path, unchanged. Do not copy them. Do not edit them.
4. `matplotlib` (Agg backend only), `pytest` and `ruff` pinned through `uv.lock`, the last two in a dev group. Record the versions in the report.
5. No image, no CI workflow, no change to any existing workflow.

### 2.2 Modules

1. **`load.py`.** Reads one run folder: `acks.jsonl`, the control plane JSONL, run metadata, `${EV}.control-plane.json` (the run's own parameter set), and, where present, the scenario file and its sha256, fault and issuer stamps, the netem-seen stamp, the Chaos Mesh `Apply`/`Succeeded` event, the `patronictl history` capture and the Patroni logs. It places every stamp on `t_s` with `issue_time.py`, `near` first, `anchor` flagged. It reads both `write_p95` and `write_mean` signal keys. Older folders lack the harness files; load them with those fields absent, never invented.
2. **`injection.py`.** Returns one injection time per run, with its source named:
   1. a slow scenario (`slow-recovers`, `slow-then-crash`, calibration runs with Fc): the netem-seen stamp from the watcher (D313), cross-checked against the Chaos Mesh event (report the difference; flag it above 1.5 s);
   2. `crash` and `blip`: `freeze_before`;
   3. older evidence with no watcher (session 4, kind checks): the Chaos Mesh event, flagged as "event only, ±1 s".
3. **`outcome.py`.** D300's three outcomes, with the floor as an argument (default 0). It also returns the promoted member, the leader at injection, and the reason for each verdict.
4. **`metrics.py`.** MTTR, disruption window and data loss, from injection:
   1. MTTR runs from the done time of the first transfer that ended without an acknowledgement at or after injection, to the done time of the first acknowledgement by the promoted primary.
   2. The disruption window runs from the done time of the last acknowledgement before the first failed transfer to the same end point.
   3. `fault_timing.py` assumes a freeze: its end point is the first acknowledgement sent after `freeze_confirmed`, and its start is "the last acknowledgement before the anchor". For `crash`, call it exactly as phase 5 did, so D254's figures reproduce. For any other anchor (a slow fault, a switchover, a false positive), wrap it: the end point is the first acknowledgement by the promoted primary after the promotion row, and the start is the last acknowledgement before the first failed transfer. Report where the two definitions differ in the code (file:line).
   4. Data loss uses the D241 matcher, by id.
   5. Lead time is Stop D's job.
5. **`calibrate.py`.** From the steady runs and the Fc runs:
   1. `b` per signal: the inclusive 95th percentile of the window value, pooled over every steady run given (D310; brief correction 17's method in the phase 6 brief).
   2. `c` per signal: the median of the window value from 6 evaluations after injection to injection + duration (not to the delete), pooled over the Fc runs.
   3. The band per signal: [min, max] of the window value over the steady runs.
   4. The D262 range: the score's 99th percentile over the steady runs, and its median under Fc, both computed with the new `b` and `c` through `fyp_control_plane.score`.
   5. The floor: the largest failed-transfer count in any 83 s span of any steady run.
   6. The three live thresholds: 25%, 50% and 75% of the D262 range, rounded to 0.01.
   7. For `write_p95` evidence only, the histogram bucket of each value.
   8. It writes one JSON file with every figure, its n, and the run ids it came from.
6. **`validity.py`.** D312's in-run check: on the 6 evaluations before injection, each signal's window value lies inside the band widened by a margin. The band and the margin are arguments. The default margin is 20% of the band's width on each side; the real margin is fixed at the freeze. The check returns pass or fail per signal, with the values.
7. **`cli.py`.** `fyp-analysis run <folder>` prints injection, outcome, metrics and validity as JSON. `fyp-analysis calibrate --steady <runs...> --fc <runs...>` writes the calibration file.

### 2.3 Tests

1. **Synthetic runs.** Each outcome; a promotion just inside and just outside the window; a history row with an unchanged leader (ignored); a lock line before injection (ignored); a missing lock line (falls back, flagged); an `anchor`-only stamp (flagged, never judged); a run with no watcher stamp (event fallback, flagged).
2. **Rescoring.** The recomputed score equals the logged `score` on every line of every kind and EKS fixture, under that run's own parameter set. Old sets come through `Params.for_rescoring`.
3. **D254 to the millisecond.** For the phase 5 EKS crash runs: MTTR and disruption window e9f0 20.950 / 22.988 s, b602 20.688 / 22.724 s, 7b46 21.012 / 23.070 s; data loss 0.
4. **Dry calibration on EKS evidence.** `calibrate` with run L as steady and F10 as if it were Fc. Report `b`, `c`, the band, the range and the three thresholds. These runs carry `write_p95`, so item 112's bucket step will show. The test records the values. It does not assert them.
5. **Kind runs a and b (correction 32).** `calibrate` with run a as steady and run b as the Fc stand-in must reproduce `kind-placeholder-3`'s `b` and `c` exactly. That is the cross-check that the calibration code computes what the control plane was given.
6. **Fixtures.** Use EKS session 4's runs L, F5, F10 and T, the phase 6 kind checks 6, 9, 11 and 13, kind runs a and b, and the phase 5 crash runs. Commit a trimmed fixture under `infra/analysis/tests/fixtures/` only where it is under 1 MB. Otherwise the test reads `docs/evidence/` and skips with a clear reason if the folder is absent. List which tests are which in the report.

### 2.4 Exit and report

All tests pass, `ruff` is clean, and `fyp-analysis run` works on one kind folder and one EKS folder. Report `docs/checkpoints/p7-a.md`: the files, the pinned versions, the test list with results, the dry calibration figures (2.3.4), the kind cross-check (2.3.5), where `metrics.py` wraps `fault_timing.py`, and decisions taken alone. Then `STOP A DONE <commit>` and wait.

---

## 3. Stop B: the harness for single-fault runs (target 2 Dec)

Stop B builds the harness for scenarios with at most one NetworkChaos and no freeze: the two calibration scenarios and `slow-recovers`. Session 5 on 3 Dec runs calibration through it. `netchaos.sh` by hand, as in session 4, stays the fallback.

### 3.1 Scenario files

One YAML file per scenario in `infra/scripts/experiment/scenarios/`. Each file names the run length, the load profile (`steady`, 50 a second, 70/30, the fixed seed), and every fault object with its type, size, offset from the run start and duration. Stop B needs these three; Stop C adds the others:

| File | Length | Fault |
|---|---|---|
| `cal-steady.yaml` | 600 s | none |
| `cal-fc.yaml` | 300 s | 10 ms delay on all of the target's egress from about 120 s for 120 s |
| `slow-recovers.yaml` | 300 s | 5 ms delay on all of the target's egress from about 120 s for 120 s |

Every run records the scenario file's sha256.

### 3.2 `scenario-run.sh <scenario> <arm> [θ]`

`<arm>` is `ref` (control plane in `log` 1.0) or `treat` (`act` at θ). It works on kind and, through `eks-run.sh`, on EKS, chosen by `FYP_TARGET` as the other scripts are. Steps:

1. **Pre-run gate (D312).** Abort the run, with the failing item named, unless all of these pass:
   1. `netchaos.sh check` exits 0, and no member's cgroup is frozen;
   2. the control plane is idle in `log` 1.0, with the expected `params_id`, and its parameter set's hash matches the expected one;
   3. `/cluster` shows three members, two streaming, and no `scheduled_switchover`;
   4. the leader is the designated member (`DESIGNATED_LEADER`, default `patroni-0`; the session prompt sets it). If not, `switchover.sh --candidate <designated>` while the control plane is idle in `log`, then re-run items 1 to 3 (D309);
   5. `pre-run-gate.sh` passes;
   6. 60 s with no switchover, fault or config change before the start.
2. **Target.** Record the leader's pod name and node, and its zone on EKS. It is never re-resolved during the run.
3. **Control plane.** `cp-ctl.sh config log 1.0` for `ref`, `cp-ctl.sh config act θ` for `treat`, while idle.
4. **Watcher.** If the scenario has a NetworkChaos, start `freeze-kill.sh watch <target>` (Section 6, item 1) before the load, so it is polling before the fault goes on.
5. **Run.** `loadgen-run.sh --cp-arm steady <length>`. At the scenario's offset, `netchaos.sh apply <ms> <duration>`. Then check that the leader `netchaos.sh` applied to equals the recorded target. On a mismatch, `netchaos.sh delete`, mark the run `aborted: target mismatch`, and do not analyse it.
6. **After the run, every time:** `cp-ctl.sh config log 1.0` (at once after any `act` run); fetch the JSONL; `netchaos.sh delete` if a fault was applied, then `netchaos.sh check`; capture `patronictl history` and the Patroni logs of all three members, the way crash mode already does at `loadgen-run.sh:842-859` (D314); copy out with the chunked copy-out (D247).
7. **Record.** The run folder gets the scenario file and its sha256, the designated member, the target with its node and zone, every fault stamp, the watcher's netem-seen stamp, the Chaos Mesh event, and the gate results. Then `fyp-analysis run <folder>` and one line appended to `docs/evidence/matrix/<session>.jsonl`: scenario, arm, θ, run id, `params_id`, verdicts, outcome, validity.
8. A run that fails its own verdicts is marked discarded. Never repair one by hand.

`scenario-run.sh --dry-run` prints every command it would run, with `FYP_TARGET=eks` too, and calls nothing. Use it to show the EKS path without touching EKS.

### 3.3 Kind rehearsal on `fyp`

Docker rule first. `kind-placeholder-3`, C3, kind timings only:

1. `cal-steady` once as `ref`, then `cal-fc` once as `ref`. Then `fyp-analysis calibrate` on those two runs prints a full calibration file. This proves session 5's path end to end.
2. `slow-recovers` once as `ref` and once as `treat` at θ 0.5.
3. For each run: the pre-run gate's result per item, including at least one switchover back to the designated member (force one by switching away first if the leader is already right); the netem-seen stamp minus the Chaos Mesh event; the outcome; validity against kind run a's band; and for the `treat` run, whether it acted and when.
4. A different outcome from the expected one (`slow-recovers` is expected `survived`) is reported, not tuned away.

### 3.4 Exit and report

`p7-b.md`: the files; the shared-file changes with their tests (Section 6, items 1 and 3); the rehearsal figures; the reset's duration per run (the plan expects about 2.5 to 3.5 min on EKS); the `--dry-run` EKS output; decisions taken alone. Then `STOP B DONE <commit>` and wait.

---

## 4. Stop C: freeze scenarios (target 4 Dec; start as soon as Stop B is accepted)

### 4.1 Scenario files

| File | Length | Faults |
|---|---|---|
| `slow-then-crash.yaml` | 300 s | 5 ms on all of the target's egress from about 120 s, lasting to the end of the run; freeze-then-kill of the target 45 s after the netem-seen stamp (D308) |
| `crash.yaml` | 300 s | freeze-then-kill of the target at 120 s (phase 5's crash fault) |
| `blip.yaml` | 300 s | freeze of the target for 8 s at 120 s, then thaw, no kill |

### 4.2 The issuer

1. `slow-then-crash` uses `freeze-kill.sh watch-freeze <target> 45` (Section 6, item 2): the watcher's polling, then freeze-then-kill 45 s after it sees netem.
2. `crash` uses the existing detached issuer that `freeze-kill.sh --run` already provides. Report how crash mode times its freeze (file:line) and reuse it unchanged.
3. `blip` uses `freeze-kill.sh blip <target> 8` (Section 6, item 2), timed the same way as crash mode's freeze.
4. After every kill, read the target's qdisc again. The netem qdisc may survive the kill. Report what you find. If it survives, `netchaos.sh delete` still has to leave a clean qdisc, and the pre-run gate has to catch it if not.

### 4.3 Kind rehearsal

1. `slow-then-crash`, `crash` and `blip` once each as `ref`; `slow-then-crash` once as `treat` at θ 0.5.
2. Checks: in `slow-then-crash`, the freeze lands 45 s ± 1 s after the netem-seen stamp; the promotion lands inside the 83.041 s window; `crash` and `slow-then-crash` come out `failed`; `blip` comes out `survived`; `crash`'s MTTR uses the D254 method. A different outcome is reported, not tuned away.
3. The `treat` run's switchover, if it acted, moves the leader before the freeze, so the freeze lands on a replica. That is the prevented failure, not a broken run (plan Section 3.1, item 3). Report what happened.

### 4.4 Exit and report

`p7-c.md`: the files, the `freeze-kill.sh` changes with their tests, the rehearsal figures, the qdisc-after-kill finding, decisions taken alone. Then `STOP C DONE <commit>` and wait.

---

## 5. Stop D: replay, classification, reports and plots (5 to 7 Dec, outside EKS session hours)

Under rule 0.1, Stop D works only when no EKS session is running.

1. **`replay.py`.** For a reference trace and θ, the predicted crossing is the first evaluation at or after injection where the score, recomputed from the logged raw signals through `fyp_control_plane.score` with the frozen set, is at or above θ, and no signal is stale. In a `failed` reference it must also come before the detection time of D301. The act gates are not checked (D311): they are null in `log` mode. The grid runs 0.00 to 1.00 in steps of 0.01.
2. **`classify.py`.** Figure 3.2's cells per (reference, θ); the replay check for each live run (its first `act` line, from its own injection, lies inside the replayed [earliest, latest] at that θ widened by 5 s each side, and its crossed/not-crossed cell matches the majority); the confusion matrix per θ and per fault class. Where a live run fails the check, the live result wins for that scenario and θ, and the disagreement is listed.
3. **Lead time** in `metrics.py`: detection (D301) minus the predicted crossing, for TP only, to the second, with the db node's clock offset from `node-clock-check.sh` beside it.
4. **`report.py`.** The Chapter 5 tables: per θ, the FP rate with its denominator, TP and FN counts, MTTR and disruption window (mean, min, max, n) per arm and fault class, lead time, data loss, and every excluded or discarded run with its reason.
5. **`plots.py`.** D257's per-run plots from `prom-export.sh` output and the JSONL: score with θ, both signals with `b` and `c`, fault, freeze and promotion marks, acknowledgements and 503s on one `t_s` axis. Plus the trade-off curve (FP rate against MTTR change).
6. **Tests.** Synthetic cases for every cell; a stale-gated crossing; a crossing after detection (not a TP); a replay sanity check (kind check 11 rescored under `kind-placeholder-2`, replayed at 0.4, against check 13's live act 14.9 s after its apply; n = 1, kind timings, so it tests the code path only); plots render on one kind and one EKS folder.
7. **Report** `p7-d.md`, then `STOP D DONE <commit>` and wait.

---

## 6. Shared-file changes this brief makes

1. **`freeze-kill.sh watch <pod>` (Stop B).** It runs the same way as the existing detached issuer, polls the pod's qdisc every 0.2 s until netem appears, writes one stamp (wall and monotonic nanoseconds, from the node's clock), and exits. Timeout: the run length. It never freezes. Tests go in its existing suite.
2. **`freeze-kill.sh watch-freeze <pod> <delay_s>` and `freeze-kill.sh blip <pod> <freeze_s>` (Stop C).** `watch-freeze` is `watch`, then the existing freeze-then-kill `<delay_s>` after the stamp. `blip` freezes, then writes `0` to `cgroup.freeze` after `<freeze_s>`. The script's rule against writing 0 is lifted for the `blip` mode only, by name, in code and in the comment. Every other mode keeps it. Each new mode records the same stamps the existing freeze records (`freeze_before`, `freeze_confirmed`), plus `thaw_before` and `thaw_confirmed` for `blip`. Tests cover each new mode and show the rule still holds for the others.
3. **`eks-run.sh`'s `ALLOWED` list (Stop B).** It gains `infra/scripts/experiment/scenario-run.sh` and nothing else. Report the line.

No other shared file changes under this brief.

---

## 7. Never in this brief

1. Any change to the score form, the signals, the window, the evaluation interval, the gates, the switchover path, the control plane's code or image, or any chart.
2. Any EKS or AWS call, `terraform`, `eks-up.sh`, `eks-down.sh`, or a push.
3. A kind run while an EKS session runs, or while another Claude Code session works in the repository.
4. A docker or kind command outside the Docker rule.
5. Repairing a run's evidence by hand, or reusing a `params_id`.

---

## 10. Corrections

Corrections are numbered from 1 and committed here before their code.

### 30 Nov 2026, corrections 1 and 2

Stop A is accepted (`500e985`). Its decisions 1 to 16 stand, except decision 3, which correction 2 replaces.

1. **Validity is a ceiling on scaled values (amends D312 and 2.2.6).**
   1. On the 6 evaluations before injection (anchor-placed lines left out and counted, as Stop A decision 13 does), compute each signal's scaled value with the run's own parameter set: s = clamp((raw - b) / (c - b), 0, 1). The run is valid if every s is at or below a ceiling for every signal on all 6 evaluations. The ceiling is an argument, default 0.1, fixed at the freeze. There is no lower bound.
   2. A stale signal on any of those 6 evaluations makes the run invalid, with the reason given.
   3. The band and the margin are no longer part of validity. `calibrate` still writes the band (correction 2) as a reported figure.
   4. Tests: synthetic runs at s = 0.09 (valid), 0.11 (invalid) and with a stale signal (invalid). Kind run b against `kind-placeholder-3` is now expected to pass. Report its six scaled values per signal.
2. **Which steady lines `calibrate` uses (replaces Stop A decision 3).**
   1. `b` keeps every non-stale line of each steady run (correction 17's method). `kind-placeholder-3` must still reproduce exactly.
   2. The band and the score's steady 99th percentile (the D262 range's low end) use only non-stale lines with t_s >= 30.
   3. The calibration file records the n for each and the rule used. Re-run the kind cross-check and the dry calibration and report what changed.

### 30 Nov 2026, corrections 3 and 4

Stop B is accepted (`cf82367`). Its decisions 1 to 16 stand; decisions 3 and 4 change as correction 3 says. Validity's ceiling stays at 0.1: run b's failure is the check working (its pre-fault `repl_lag` was above `c`, so its score was about 0.54 before any fault).

3. **The quiet window restarts on database changes only (amends D312 item 6 and Stop B decisions 3 and 4).**
   1. Only these restart the 60 s: a switchover (the harness's own, or a new `patronictl history` row), a NetworkChaos apply or delete, and a freeze, thaw or kill. A control plane config change while it is idle does not restart it. It is still logged with its time.
   2. Update `scenario-run.sh` and its tests: a case where the only recent change is the config, so the wait is skipped if the last database change is over 60 s old.
   3. Report the new reset time per run in Stop C's kind runs.
4. **Pin the EKS node image (OQ71, decided yes).**
   1. In `infra/terraform/cluster/main.tf`, on the managed node group near line 168 (`ami_type` `AL2023_ARM_64_STANDARD`), add `release_version = var.node_release_version`. Declare `node_release_version` (string, with a description) where the module's other variables are declared, and set `"node_release_version": "1.36.5-20261119"` in `env/lab.tfvars.json`.
   2. Report every file:line changed, and confirm that nothing else (a launch template, `image_id`, an SSM parameter) chooses the image. Report the line where `eks-up.sh` passes `lab.tfvars.json`.
   3. Do not run terraform in any form (no init, validate, fmt, plan or apply). Run any existing repository test that reads the tfvars or the Terraform files, and report it.
   4. Commit it on its own: `terraform: pin node release_version 1.36.5-20261119 (OQ71)`.

### 30 Nov 2026, correction 5

Stop C is accepted (`0b8f771`). Its decisions 1 to 11 stand.

5. **The mis-size guard is set per scenario (amends D300).**
   1. Add a key `mis_size_guard: on|off` to the scenario files. `blip.yaml` is off. Every other scenario file is on. Evidence with no scenario file counts as on. `scenario.py` checks the key.
   2. In `outcome.py`, with the guard off: no promotion in the window gives `survived`, whatever the failed transfers. Report those transfers as the fault's own cost: the count, the first and last t_s, and the counts by status and error code. With the guard on, D300 is unchanged.
   3. Tests: synthetic blip runs with the guard off (failures, no promotion: `survived`, with the cost reported) and with it on (`mis-sized`). Report the new sha256 of `blip.yaml`.
   4. Re-analyse Stop C run 3 (`r-20261130T122908Z-50e0`) into `docs/evidence/p7/c-run3-reanalysis.json`. Expected: `survived`, cost 306. Never touch its matrix line or `analysis.json`.
   5. Append the result to `p7-c.md` as a new Section 9. Commit. Print `CORRECTION 5 DONE <commit>` and wait. Do not push.
