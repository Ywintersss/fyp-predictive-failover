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
4. **`lib/aws-lab.sh` evidence step default, correction 6.** The default `FYP_EV_STEP` changes from `p6-s4` to `p7-s5`, for this change only.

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

### 3 Dec 2026, EKS session 5

6. **Evidence step (a shared file, this correction only).**
   1. In `infra/scripts/lib/aws-lab.sh`, change the default evidence step from `p6-s4` to `p7-s5`. This is the line phase 6 brief correction 24.3 set. Change nothing else in the file. Section 6 of this brief gains item 4, "`lib/aws-lab.sh` evidence step default, correction 6", for this change only.
   2. Update any test that asserts the old default. Run the whole script suite.
   3. Report, without changing anything: whether `scenario-run.sh` names the matrix file from this step (expected `docs/evidence/matrix/p7-s5.jsonl`), and where run folders and `prom-export.sh` output land under it. If the matrix name needs an environment variable, stop and tell me. A launch carries no environment prefix (item 8).

7. **Session rules (D252), measured from the lab end time E that I give you.**
   1. The hard stop is E minus 45 min. No run starts after it. If a run is still going at the hard stop, stop it, delete its fault and run `netchaos.sh check`. Then do the exports (item 10.15).
   2. `eks-down.sh` must start by E minus 25 min. Tell me at the hard stop, and again at E minus 30 min, even if exports are still running.
   3. The bootstrap is budgeted at 25 min. If it is still running at 25 min, tell me, and again at 35 min. Do not stop it.
   4. The copy-out gate: every run's copy-out must finish within 25 min with every integrity check passing. If one doesn't, stop running, export what is local, and tell me to run `eks-down.sh`.
   5. **Run-start rule for harness runs.** This replaces D281's 15 + C and 20 + C. Those timed bare `loadgen-run.sh` runs, without the reset gate, the quiet window or the capture.
      - A run starts only if at least R min remain before the hard stop, where R = W + 3.
      - Add 2 min to R when a switchback is due (the leader is not `patroni-0`, for example after `slow-then-crash` or after a `treat` run that acted).
      - W is the longest launch-to-exit time so far this session of a harness run of the same length. Until one has finished, W is 15 min for a 300 s run and 20 min for a 600 s run.
      - Report W after every run.
   6. If I renew the lab, I send `NEW E <time>`. Recompute every time from the new E. Tell me the new hard stop and teardown times.
   7. `COPY_WORKERS` is 6 on EKS.
   8. You never run `terraform`, `eks-up.sh` or `eks-down.sh`, never change AWS, and never push.

8. **Permissions and launches.**
   1. I add the allow rule `Bash(infra/scripts/eks-run.sh experiment/scenario-run.sh:*)` before Part C. The earlier allow rules stay.
   2. Launch every run as the bare command from the repository root: `infra/scripts/eks-run.sh experiment/scenario-run.sh <scenario> <arm> [θ]`. Use no `cd` and no environment prefix, and never `--dry-run` on EKS. `DESIGNATED_LEADER` stays at its default, `patroni-0`.
   3. If a launch is refused, stop and tell me. Don't try another form of the command, and don't change any permission setting. Item 10.13's fallback runs only when I send `FALLBACK GO`.

9. **How to read this session's records.**
   1. Section 0, rules 6.1 to 6.5, apply as written.
   2. Disarm over the link: phase 6 brief correction 28.4 applies unchanged.
   3. Clocks: phase 6 brief correction 28.5 applies unchanged. Injection for the slow scenarios is the netem-seen stamp. Report the Chaos Mesh event beside it, and flag any gap above 1.5 s. The freeze inside `slow-then-crash` and the one in `blip` are placed by `freeze_before`.
   4. For every run with a fault or a switchover, report the 503 count, their `t_s` range, the longest gap between acknowledgements and the largest `in_flight` (phase 6 brief correction 28.7).
   5. **Parameters.** Every run in this session uses `eks-uncalibrated`, the `write_mean` set whose sha256 starts `291e66eb` and ends `ef0d`.
      - Scores, crossings and validity under this set are information only. Judge the calibration runs on raw signal values.
      - Under this set, validity (D316) should pass almost by construction, because `repl_lag`'s `b` (0.01) sits above its steady level. Report the results, but don't rely on them. Part D recomputes validity with the calibration figures.
   6. Every figure is EKS, n = 1 per setting. The rehearsal runs (items 10.8 to 10.11) never feed calibration or the curve (D302).
   7. Never repair a run that the harness marks discarded. A discarded calibration run may be repeated once, if item 7.5 allows it. A rehearsal run is never repeated.
   8. For every run, report the wall time in five parts:
      - the gate, including any switchback and the quiet window;
      - the load;
      - the post-run work (capture, delete, check);
      - the copy-out C;
      - the total W.

10. **Session runs, approved in advance, in order.** Read-only `kubectl`, `helm` and `aws` calls need no approval. There is no Grafana port-forward.
    1. **AMI gate (read-only), before the bootstrap (D319).**
       - `aws eks describe-nodegroup --cluster-name <cluster> --nodegroup-name <nodegroup> --query nodegroup.releaseVersion` must print `1.36.5-20261119`.
       - `kubectl get nodes -o wide`, saved to the evidence folder, must show kernel `6.18.62-127.179.amzn2023.aarch64` on every node.
       - If either differs, stop before the bootstrap and tell me.
       - Time the 1.6 MB EKS GET from Part B once more and report it.
    2. **`bootstrap-eks.sh`.**
       - One rerun is approved, if item 7.5 still leaves about 70 min for the four calibration runs after it.
       - If a run dies with a half-installed Helm release, stop and tell me. Delete nothing; OQ73 is still open.
    3. **Through `eks-run.sh`:**
       - `node-clock-check.sh pre-runs`;
       - `link-probe.sh` (information only);
       - `patroni-config.sh C3` (every reading must agree);
       - `cp-ctl.sh status`, which must show `log`, 1.0, `eks-uncalibrated` and the expected parameter-set hash.

       If the leader is not `patroni-0`, the first run's gate switches it back. That is expected.
    4. **Cal-S1:** `cal-steady ref`. Judged on:
       - every gate item and every harness verdict PASS, including `STABLE` and `ROWS BY ID`;
       - at least 114 lines in the run's JSONL;
       - both signals present on every line after the first 30 s;
       - the 503 count, expected 0 (it sets D300's floor);
       - each signal's n, min, median, p95 and max (window values, non-stale).
    5. **Cal-S2:** `cal-steady ref`, judged as item 10.4. Also compare the two runs' medians for each signal. Report any difference above 20%, because that is the drift D310 guards against.
    6. **Cal-F1:** `cal-fc ref`. Judged on:
       - the target is `patroni-0`;
       - the netem-seen stamp is present, with its gap from the event;
       - each signal's median before (`t_s` 30 to injection), during (from 6 evaluations after injection to injection + 120 s) and after;
       - whether each signal stays above its Cal-S p95 for at least 6 consecutive evaluations during the fault;
       - no promotion (no new history row);
       - the 503 count, expected 0. Any 503 is a finding about Fc: report it with its `t_s` range;
       - `ROWS BY ID: PASS` and data loss 0;
       - after the run, `netchaos.sh check` exits 0 and all three members' qdiscs are clean.
    7. **Cal-F2:** `cal-fc ref`, judged as item 10.6.
    8. **Rehearsal 1:** `slow-then-crash ref`. Judged on:
       - the freeze lands 45 s ± 1 s after the netem-seen stamp;
       - a different member is promoted inside [injection, injection + 83.041 s], taken from the history row;
       - the outcome is `failed`;
       - the new leader's lock line (D301) is found, with its `t_s`;
       - MTTR, the disruption window and the non-acknowledged transfers. Kind gave 20.432 s, 23.797 s and 810, for comparison only;
       - data loss 0;
       - the old leader's qdisc after the kill and after it rejoins (item 139: on kind, netem survived on it at 5 ms until the delete);
       - after the delete, clean qdiscs on all three members;
       - the next run's gate switches the leader back to `patroni-0`; report how long that took.
    9. **Rehearsal 2:** `slow-recovers ref`. Judged on:
       - outcome `survived` (the guard is on);
       - the netem-seen stamp's gap from the event;
       - the 503 count;
       - the signal medians, as in item 10.6.
    10. **Rehearsal 3:** `slow-recovers treat 0.15`. The threshold is 0.15 because, under `eks-uncalibrated`, `repl_lag`'s `b` (0.01) sits above its 5 ms level (0.0067), so the score under Fe is about 0.26. A threshold of 0.5 would never act. Judged as phase 6 run T:
        - exactly one `act` line, `http_status` 202;
        - one `action_result` `switched`;
        - exactly one new history row, naming a different member;
        - later crossings `skip_latched`;
        - `config log 1.0` straight after the run;
        - the `act` line's `t_s` minus injection, and the promotion's `t_s` minus the `act` line's;
        - the 503s, as in item 9.4;
        - data loss 0 and money conserved.

        A `treat` run gets no D300 outcome. If the run never acts, report its scores during the fault and don't rerun it.
    11. **If item 7.5 allows, in this order:**
        - Cal-F3: `cal-fc ref`, judged as item 10.6.
        - `blip ref`. Judged on: the thaw 8 s after `freeze_before`; no promotion; outcome `survived` with its cost under D320 (failed transfers, their codes and their `t_s` range); data loss 0.
    12. **Short session.** If fewer than 90 min remain before the hard stop when item 10.3 is done, run Cal-S1, Cal-F1, Cal-S2, Cal-F2, in that order. A session cut short then still has one steady run and one Fc run. After those four, item 7.5 decides every run.
    13. **Fallback by hand, only on `FALLBACK GO`.** Calibration runs only; no rehearsal runs.
        - Before each run, read who leads. If it is not `patroni-0`, stop and tell me.
        - Steady runs: `loadgen-run.sh --cp-arm steady 600`.
        - Fc runs: `loadgen-run.sh --cp-arm steady 300`, with `netchaos.sh apply 10 120` at `t_s` 120 and `netchaos.sh delete <name>` after the run. `netchaos.sh check` must exit 0 afterwards.
        - After each run, capture `patronictl history` and the three Patroni logs with the commands you listed in Part A, step 3. Then run `fyp-analysis run <folder>`.
        - Injection comes from the event, flagged "event only, ±1 s".
    14. After each run with a fault, `netchaos.sh check` must exit 0 before the next run starts. The gate checks it too.
    15. **Exports:** `prom-export.sh p7-s5 <first run start> <last run end>`, which includes the control plane series, `signal-write_mean.json` and the raw `_sum` and `_count` series. Then run `node-clock-check.sh post-runs`.
    16. **Safe state before teardown:**
        - `netchaos.sh check` exits 0;
        - no cgroup is frozen;
        - the control plane is disarmed at `log` 1.0 (`cp-ctl.sh status`);
        - there is no `scheduled_switchover` in `/cluster`.

        Then tell me to run `eks-down.sh`.

11. **Never, in this session:**
    - `modprobe` or any module load on a node;
    - editing a running NetworkChaos, or a second apply after a reset;
    - any fault or scenario other than those in item 10;
    - editing a scenario file (its sha256 is evidence);
    - any change to the control plane's parameters, image or chart;
    - creating a parameter set, including `eks-cal-1` (that is 4 Dec's work);
    - `recommend`;
    - a `treat` threshold other than 0.15;
    - any switchover outside the harness's gate;
    - any docker or kind command. If one seems needed, stop and ask. The Docker rule in Section 0 applies word for word.

12. **Fallback capture (item 10.13 only).** On `FALLBACK GO`, after each
    hand-run run, these calls are approved, each wrapped in `timeout 20`,
    reads retried up to 3 times:
    1. `kubectl -n data exec <leader> -c patroni -- patronictl history -f json`
       and the same without `-f json`. <leader> is the leader at capture time,
       read from `cp-ctl.sh status` or `/cluster`.
    2. `kubectl -n data logs patroni-<n> -c patroni --since-time=<run start
       minus 60 s>` for n = 0, 1, 2, plus `--previous` under the harness's
       own rule.
    No other exec is approved by this item. Outside the fallback, the harness
    captures, and you run none of these by hand.

13. **Fallback reads (item 10.13).** This settles the two differences you reported with `CORR12 DONE`.
    1. Log reads use `timeout 90`, as the harness does at `scenario-run.sh:757` and `:759`. History reads keep `timeout 20`. Each read gets up to 3 tries.
    2. Before each fallback run, read each member's `patroni` container restartCount with a read-only `kubectl get pod <member> -o jsonpath=...`. Write it to `restarts-before.txt` in the run's folder, in the format the harness writes. After the run, read the counts again and fetch `--previous` logs for any member whose count changed. This is the harness's rule at `scenario-run.sh:758` to `:759`.
    3. Fallback still needs `FALLBACK GO` (item 10.13). Correction 14.6 says what applies while I'm away.

14. **Unattended session, 1 Dec.** This applies from now until I send `BACK`.
    1. Nobody will answer questions. Don't ask me anything and don't wait for a reply. Where this brief doesn't cover a case, take the action that starts no new run and changes nothing in AWS or in the cluster, log it, and carry on with whatever is still safe.
    2. **Log.** Every message that items 7 to 10 say to "tell me" goes into your reply and into `docs/evidence/p7-s5/unattended-log.md`, with its time in UTC and MYT.
       - First lines, now: E, the hard stop (E minus 45 min), the teardown start (E minus 25 min) and W's starting values.
       - After every run, one line: its verdict, its five time parts (item 9.8), the new W, and the minutes left to the hard stop.
       - Commit the log with the Part D report.
    3. **Readiness.** If the EKS READY block above has `eks-up.sh`'s last lines and exit 0, start item 10.1. If it says NOT SEEN, check readiness yourself, read-only, every 2 min. All four must hold:
       - `pgrep -f eks-up.sh` finds nothing, so the script has exited;
       - `aws eks describe-cluster` shows status ACTIVE, and `aws eks describe-nodegroup` shows status ACTIVE, with the names `eks-up.sh` uses;
       - `kubectl config current-context` names the EKS cluster. If it names `kind-fyp`, stop: no `kubectl` call reaches kind;
       - `kubectl get nodes` shows every node Ready.

       When all four hold, log "EKS READY (self-detected, exit code not seen)" and start item 10.1. If they don't all hold within 45 min of this message, log "EKS NOT READY" with the last reading of each, and stop. Don't start the bootstrap.
    4. **"Stop and tell me"** (items 7.4, 8.3, 10.1, 10.2 and any other) now means:
       - start no further run;
       - if a run is going, let the harness finish it, or at the hard stop end it as item 7.1 says;
       - do item 10.16, and item 10.15 if any run finished;
       - log what happened and why;
       - then go to 14.8.
    5. A refused launch, or a command that fails on permissions, is never retried in another form. You change no permission setting (item 8.3).
    6. **Fallback while I'm away:** none. If the harness can't run, that is a 14.4 stop.
    7. **Teardown.** You still never run `eks-down.sh` (item 7.8). Log item 7.2's messages at the hard stop and at E minus 30 min. Item 10.16's safe state must be logged by E minus 25 min at the latest.
    8. **Part D without `LEFTOVERS: NONE`.** Once items 10.15 and 10.16 are done, run Part D steps 1 to 3. In the report, write "not observed by Claude Code" for the teardown times; I'll supply them. Commit the report with the log, then wait for me. No tag and no push.
    9. If your context is compacted, re-read Section 10 of this brief from "EKS session 5" to the end, and the log, before your next command.
    10. Unchanged: items 7 to 11, the Docker rule, D306 (`main` only), and no kind command while EKS is up.

### 1 Dec 2026, the freeze

15. **The history verdict, launches and time checks.**
    1. `history_captured` (`scenario-run.sh:762`) passes when the history read exits 0, its output parses as a JSON array, and either:
       - the array has at least one row; or
       - it is empty and the timeline that `/cluster` reports at capture is 1.

       An empty array at any later timeline fails. Record `history_rows` and that timeline beside the verdict. Add tests for all three cases. Run the scenario-run suite and the whole script suite.
    2. Every launch is the bare command in the foreground: no redirect, no `&`, no pipe. One run at a time.
    3. No timers for session times. Before every launch, and at every poll of a running run, compare the clock with the hard stop, E minus 30 and E minus 25.
    4. **Read-only report; change nothing.** Use evidence on disk only. Append it to `p7-s5.md` as Section 10, "Session 4 against session 5":
       a. Client-side mean transfer latency from `acks.jsonl` (sent to done, acknowledged transfers only), computed the way phase 6 correction 32.1's gate computed it for session 4's runs L, F5 and F10. Give it for Cal-S1 and Cal-S2 (`t_s` ≥ 30), for Cal-F1 to F3 and R2 over the same "during" window as Section 4, and for session 4's L, F5 and F10. Put the histogram's `write_mean` median beside each.
       b. For sessions 4 and 5: the node and zone of `patroni-0`, `-1` and `-2`, the transaction service pods, PgBouncer, HAProxy and the Load Generator. Name the file each comes from; write "not recorded" where it isn't.
       c. One paragraph: is the steady `write_mean` change from session 4 to session 5 (about 18 to 27 ms) explained by the measurement source, by placement, or by neither? Say which figures support that.

### 1 Dec 2026, EKS session 6

16. **Evidence step.** As correction 6: in `infra/scripts/lib/aws-lab.sh` change the default evidence step from `p7-s5` to `p7-s6`, nothing else in the file. Update any test that asserts it and run the whole script suite. Matrix: `docs/evidence/matrix/p7-s6.jsonl`.

17. **Session rules.** Corrections 7, 8, 9 and 11 apply as written, with these changes:
    1. 7.5: until a run of the same kind finishes this session, W is 13 min for a 300 s run (session 5's measured 12.9). Every run tonight is 300 s.
    2. 8.3: there is no fallback tonight. If the harness can't run, stop and tell me.
    3. 9.5: every run uses `eks-cal-1`, set hash `f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b`. Scores, crossings and validity now count.
    4. 9.6: these are evaluation runs. Each one feeds the curve. No run is repeated, and a discarded run is reported, not replaced.
    5. 11: replace "creating a parameter set" with: any change to a values file, a parameter set or the tag. The only `treat` thresholds are 0.25, 0.50 and 0.75. The only scenarios are those in correction 18.
    6. Corrections 15.2 (foreground launches) and 15.3 (clock checks, no timers) apply.

18. **Runs, approved in advance, in order.**
    1. AMI gate, bootstrap and pre-run checks: session 5's items 10.1, 10.2 and 10.3. `cp-ctl.sh status` must show `log`, 1.0, `eks-cal-1` and the hash above. Then correction 19.2.
    2. The runs:

       | # | Scenario | Arm |
       |---|---|---|
       | 1 | slow-recovers | ref |
       | 2 | slow-then-crash | ref |
       | 3 | crash | ref |
       | 4 | blip | ref |
       | 5 | slow-then-crash | treat 0.50 |
       | 6 | slow-recovers | treat 0.50 |
       | 7 | slow-then-crash | ref |
       | 8 | blip | ref |
       | 9 | crash | ref |
       | 10 | slow-recovers | ref |
       | 11 | slow-then-crash | treat 0.25 |
       | 12 | slow-then-crash | treat 0.75 |

       Each run starts only if item 7.5 allows it. If one doesn't fit, no later run starts.
    3. **Reference runs.** Report:
       - the outcome. Expected: `slow-recovers` survived, `slow-then-crash` failed, `crash` failed, `blip` survived with its cost. An unexpected outcome is reported, never rerun or tuned;
       - injection, its source, and its gap from the event (flag anything above 1.5 s);
       - for `failed`: the promotion from the history row (a different member), the lock line (D301), MTTR, the disruption window and the non-acknowledged transfers;
       - for `blip`: the thaw and its failed transfers with their `t_s` range;
       - data loss, `ROWS BY ID`, and validity under `eks-cal-1`;
       - the highest score between injection and detection (or injection + 83.041 s), and the first evaluation at or above 0.25, 0.50 and 0.75. Information only: Stop D does the replay;
       - the five time parts (9.8) and W.
    4. **`slow-then-crash` treat runs.** If the run acts before the freeze, judge it as session 5's item 10.10:
       - exactly one `act` line, 202, `switched`, one new history row naming a different member;
       - later crossings `skip_latched`; `config log 1.0` straight after the run;
       - act minus injection, and promotion minus act;
       - where the freeze landed (the target's role at the freeze: a replica means the failure was prevented);
       - 503s and data loss.

       If it doesn't act before the freeze, report its scores and the reactive promotion. Any `act` after a promotion is a finding: report it straight away.
    5. **`slow-recovers` treat 0.50.** Whether it acted. If it did, judge it as in 18.4 (a live false positive); if not, report its scores.
    6. **Exports and safe state:** session 5's items 10.15 and 10.16, with step `p7-s6`.

19. **Designated leader by zone (D330).** The member holding the primary before every run is the one in us-east-1b, the zone `eks-cal-1` was calibrated in.
    1. **Part A, read-only:**
       - how Patroni pods are placed on the db node groups, and whether `patroni-N` gets a fixed zone (file:line in the charts and Terraform);
       - where the harness reads `DESIGNATED_LEADER`, and whether a session can change it without a prefix on the launch line (item 8.2). Change nothing.
    2. **Part C, after the bootstrap, read-only:** the node and zone of `patroni-0`, `-1` and `-2` and of the transaction service pods.
       - If `patroni-0` is in us-east-1b and the transaction service is in us-east-1a, carry on with the default.
       - Otherwise stop before run 1 and tell me what you found and Part A's answer. I'll decide.
    3. After every run, report the target's zone.

20. **Steady-level watch.**
    - After every run, give each signal's raw median over the evaluations before injection, beside session 5's (`repl_lag` 1.8 to 1.9 ms, `write_mean` 26.6 to 27.1 ms).
    - If runs 1 and 2 both fail validity, start no further run and tell me.

21. Designated leader for session 6 (D330). Replaces item 8.2 for this session only.
    1. Read-only, before run 1. Report:
       - the zone of patroni-1 and of every transaction service pod (your table was cut off).
         Go on only if patroni-1 is in us-east-1b and every transaction service pod is in us-east-1a.
         Otherwise stop and tell me.
       - grep experiment/, infra/scripts/ and the control plane chart/config for a hard-coded
         "patroni-0" (file:line). Any hit that names a fault target, the netem watcher, a lag or
         history read, or the control plane's target instead of the designated member: stop and tell me.
         Change nothing.
       - confirm at scenario-run.sh:124-129 that --designated is parsed before the positional
         arguments and that the run record writes the designated member, its node and its zone.
    2. Launch every run as:
       infra/scripts/eks-run.sh experiment/scenario-run.sh --designated patroni-1 <scenario> <arm> [θ]
       Same flag on every run, including runs after a failover (the gate switches back).
    3. Run 1's R is 18 min. Later runs: 14 min (13 plus 1 for the switchback). If your measured W
       runs higher, use the measured figure. Start a run only if now + R ends by 12:09Z. Runs that
       don't fit go to session 7 (D332). Teardown is still mine at 12:29Z.
    4. In p7-s6.md, add a deviation line: "Designated leader patroni-1 (us-east-1b) under D330;
       patroni-0 landed in us-east-1c; correction 21." Note that patroni-1's restartCount of 1
       comes from the bootstrap drill and is the baseline in restarts-before.txt.
    5. After every run, keep reporting the target's zone (19.3) and the steady levels (20).

22. Session 6 follow-up. Offline. No EKS session is running. Change no code.
    1. Append correction 21 (as sent tonight) to docs/briefs/CC_Brief_P7_Experiment.md. Text-only commit.
    2. Evidence backup, first: copy docs/evidence/p7-s6/, docs/evidence/runs/<the 11 run_ids>/
       and docs/evidence/matrix/p7-s6.jsonl to <BACKUP PATH>, with a sha256 manifest. Re-hash
       the copy against the manifest and report the file count and any mismatch.
    3. p7-s6.md fixes:
       - header: D331, not D324;
       - item 140: beside every failed-transfer count, the rows present but never acknowledged.
         For run 11's 500 INTERNAL_ERROR: its request id, t_s, and whether a row exists;
       - Section 8: each run's client-side steady median beside session 5's (28.5, 28.0 ms)
         and session 4's (18.1 ms);
       - gate: what "quiet window waited 0.0 s" means, and confirm the 60 s with no change
         ran after each switchback (runs 1, 3, 4, 6, 8, 10), with times;
       - for each failed reference (runs 2, 3, 7, 9): the time from freeze_before to the first
         skip_stale, and any non-stale evaluation in between with its score;
       - Section 10 item 2: add that run 7 crossed 0.75 at inj + 49.514 s, 4.5 s into the
         freeze, so at 0.75 an act during the freeze can come before any act after the promotion.
    4. Read-only, for run 12. Report with file:line:
       - the control plane's switchover call: endpoint, method, body, scheduled_at, and which
         member's REST API it is sent to;
       - in Patroni 4.1.5 (the pinned version; source at tag v4.1.5), what happens to a
         switchover or failover key written while the leader is frozen, once its leader key
         expires: which member is promoted, and whether the key survives;
       - what the gates (cluster_read, leader_present, replica_streaming, no_pending) would
         read during the first 5 s of a freeze.
    5. Commit, then reply "CORRECTION 22 DONE <commit>" and wait. Don't start Stop D.

23. Stop D starts now (brief Section 5), with rulings D335 to D337. Offline.
    Rule 0.1: no work while an EKS session runs. I'll tell you when to pause before session 7
    (2 Dec). Don't change the control plane, the services, eks-cal-1, the tag, or anything in
    p7-freeze.md Sections 1 and 2. If a plan Section 3 definition seems to need a change, list
    it in p7-d.md and leave it unchanged.
    1. First, read-only, file:line: the control plane's 15 s confirm window. When it expires:
       what call it makes, what action_result it records, and whether the latch is set after a
       cancelled or failed action. Also what happens if the cancel arrives after the new leader
       has already deleted the key. Put the answer at the top of p7-d.md.
    2. replay.py: brief 5.1 and plan 3.3 as written.
    3. classify.py: brief 5.2 and plan 3.3, plus:
       a. Live acts (D335). A live run's act counts for its cell and its replay check only if it
          comes before that run's own detection (D301). After detection, the run is "not
          crossed", and the act goes in a table of post-detection acts: run_id, θ, act minus
          injection, minus freeze and minus detection; the score and both normalised signals;
          the gates and the latch; action_result; any second history row; the run's
          non-acknowledged transfers and disruption window. An act between the freeze and
          detection counts as crossed, with its action_result shown beside it.
       b. Ties (D337). When the references split evenly, the check is "no majority": neither
          pass nor fail, and the live result stands. Validation proportion = passes / checks
          with a majority, with the number of ties beside it.
    4. metrics.py: lead time unchanged (D336). Add two descriptive columns that change no cell:
       - for every TP in slow-then-crash and crash: crossing minus freeze_before (negative means
         before the freeze), with the live runs' promotion-minus-act times beside them
         (session 6: 3.546 s);
       - for every FP in a survived reference: crossing minus the end of the fault (blip: the
         thaw; slow-recovers: the netem-gone stamp, flagged if it falls back to the scheduled
         removal).
    5. report.py: brief 5.4, plus:
       - failed transfers by status code, with item 140's present-but-never-acknowledged rows
         beside them;
       - the post-detection acts table and the two columns from 23.4;
       - per session: steady repl_lag, write_mean and client-side medians beside sessions 4
         and 5, and each run's target pod and zone (OQ83);
       - an "analysis overrides" section: every place a non-default rule applied, with run_id
         and the decision or correction. At least: the D301 history-row fallback, event-only
         injection (item 113), D328's empty-history pass, ties, live-wins disagreements,
         post-detection acts, correction 21's designation, and any excluded, mis-sized or
         discarded run.
    6. plots.py: brief 5.5, with act marks that show whether each act was before or after
       detection.
    7. Tests: small fixtures cut from session 6's runs, committed with the analysis tests. The
       full checks run as a script over docs/evidence. p7-s6.md implies the results below. If
       the code disagrees, find out which is right; don't bend either to match:
       - recomputed scores match the logged ones within Stop A's tolerance;
       - run 11 at 0.25: crossed at inj + 17.570 s, inside [10.9, 24.5] s, so the check passes;
       - run 5 at 0.50: act after detection, so not crossed. References: run 2 FN, run 7 TP
         (+44.515 s), so no majority;
       - run 6 at 0.50: run 1 FP (+65.894 s), run 10 TN, live run not crossed, so no majority;
       - run 7 at 0.75: TP, crossing minus freeze +4.51 s, lead time about 18 s;
       - runs 3 and 9: FN at every θ;
       - runs 4 and 8 at 0.50: FP, crossing minus thaw about +3.3 s.
    8. Run it on session 6's 11 runs. Write docs/checkpoints/p7-d.md as an interim report
       (11 of 25): 23.1's answer first, then the tables at 0.25, 0.50 and 0.75 and the curve
       over the full grid, with n at every point. Commit, print "STOP D INTERIM <commit>",
       and wait.

24. Rulings on p7-d.md Section 4 (D338 to D341). Offline; same limits as correction 23.
    1. Low end of the grid (D338): definition unchanged. Compute the highest non-stale score
       before injection across all references, and shade every θ at or below it, in the curve
       and the tables, as "would act before the fault". No operating-point claim there. List it
       under analysis overrides.
    2. "Live wins" (D339): the confusion matrix keeps the replay's counts (D303). List each
       failed check beside the matrix with the live cell, the replayed cells and the reason.
       Ties stay "no majority" (D337) and are not listed as disagreements.
    3. Proactive MTTR (D340): report it only at live thresholds where a live run acted before
       the freeze, with n. Elsewhere write "not measured, n = 0". The FP-rate-against-MTTR curve
       plots only those points. The replay's FP and TP rates over the full grid go in a separate
       figure. Impute nothing.
    4. Fault end (D341): for slow-recovers, use injection + the scheduled duration. List it once
       under analysis overrides, with its precision (the injection-to-event gap, up to about
       1 s). No per-row flag.
    5. In the post-detection acts table, show action_result beside what the history rows show,
       and the DELETE's HTTP status where it is logged (23.1: "switched" can be a reactive
       failover, and "cancelled" can be a 404).
    6. Copy docs/evidence/p7/stop-d/ to D:\Projects\FYP\Backup\stop-d-20261201\ with a sha256
       manifest, as in 22.2, and re-hash the copy.
    7. The other three items in Section 4: paste them word for word in your reply, each with
       your recommendation. Change nothing for them.
    8. Re-run scripts/stop_d_checks.py, update p7-d.md, commit, print
       "STOP D INTERIM 2 <commit>", then pause. Stop D does no work until I say: session 7
       runs on 2 Dec.

### 1 Dec 2026, EKS session 7

25. **Evidence step.** As correction 16: in `infra/scripts/lib/aws-lab.sh` change the default evidence step from `p7-s6` to `p7-s7`, nothing else in the file. Update any test that asserts it and run the whole script suite. Matrix: `docs/evidence/matrix/p7-s7.jsonl`.

26. **Session rules.** Corrections 7, 8, 9 and 11 apply as amended by correction 17 (17.2 to 17.5), with these changes:
    1. 7.5: R is 13 min when the leader is already the designated member at launch, and 14 min when a switchback is due. Session 6 measured W at 11.4 to 11.6 min without a switchback and 12.0 to 12.4 min with one. If a run tonight takes longer than its R minus 1 min, use that run's W plus 1 min as R for every later run of the same kind.
    2. Launches (D333, amends D328 and correction 15.2): the bare command, started with your tool's background option, as in session 6. Read the result when the tool reports the exit. Check the clock before every launch (15.3). Never run two at once.
    3. Every run is 300 s.

27. **Runs, approved in advance, in order.**
    1. AMI gate, bootstrap and pre-run checks: session 5's items 10.1, 10.2 and 10.3. `cp-ctl.sh status` must show `log`, 1.0, `eks-cal-1` and the hash `f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b`. Then correction 28.
    2. The runs. Run 1 is session 6's run 12, which didn't fit.

       | # | Scenario | Arm |
       |---|---|---|
       | 1 | slow-then-crash | treat 0.75 |
       | 2 | slow-recovers | ref |
       | 3 | slow-then-crash | ref |
       | 4 | crash | ref |
       | 5 | blip | ref |
       | 6 | slow-recovers | treat 0.25 |
       | 7 | slow-then-crash | treat 0.50 |
       | 8 | slow-then-crash | ref |
       | 9 | blip | ref |
       | 10 | slow-then-crash | treat 0.25 |
       | 11 | crash | ref |
       | 12 | slow-recovers | ref |
       | 13 | slow-recovers | treat 0.75 |
       | 14 | slow-then-crash | treat 0.75 |

       Each run starts only if item 7.5 allows it. If one doesn't fit, no later run starts. The runs that don't fit go to session 8 in this order.
    3. **Reference runs.** As 18.3. Beside every failed-transfer count, also give the count by status code (503 UPSTREAM_UNAVAILABLE, 503 DB_UNAVAILABLE, 500 INTERNAL_ERROR, any other) and the rows present but never acknowledged (item 140).
    4. **`slow-then-crash` treat runs.** As 18.4, with the status codes and item 140 as in 27.3. Report any `act` at or after the freeze straight away. It is not a reason to stop, and the run is not repeated (D335). For each such act give:
       - act minus injection, minus the freeze, and minus the promotion if there is one;
       - the score and both normalised signals;
       - every gate's value and the latch;
       - `action_result`, and whether and when the control plane sent `DELETE /switchover`, with Patroni's status code for it from the logs;
       - the promoted member and the timeline from the history row, and whether a second promotion followed;
       - the later crossings and their decisions.

       Runs 1 and 14 at 0.75 may cross during the freeze, as session 6's run 7 did 4.5 s into it. Correction 23.1 found that the latch is set before the send, so a run acts at most once; that after 15 s the control plane cancels a key still pending and records `cancelled` even when Patroni answers 404; and that a reactive failover inside the 15 s window is recorded as `switched`. So take every promotion from the history row, never from `action_result`.
    5. **`slow-recovers` treat runs (0.25 and 0.75).** Whether each acted. If one did, it is a live false positive. Judge it as 18.4: one `act`, 202, `switched`, one new history row naming a different member, later crossings `skip_latched`, and `config log 1.0` straight after. Give its disruption window, its non-acknowledged transfers as in 27.3, and data loss. Expected from D329 and session 6's references: 0.25 acts (they first crossed 0.25 at injection + 13.5 to 15.9 s), and 0.75 does not.
    6. **Exports and safe state:** session 5's items 10.15 and 10.16, with step `p7-s7`.

28. **Designated leader by zone (D330 as amended by D334).**
    1. After the bootstrap, read-only: the node and zone of `patroni-0`, `-1` and `-2` and of every transaction service pod, and which member the bootstrap drill killed, with its restartCount.
    2. If exactly one member is in us-east-1b and every transaction service pod is in us-east-1a, that member is the designated leader. Log the table and the choice, and launch every run with `--designated <that member>`. Don't stop.
    3. Otherwise stop before run 1 and tell me what you found.
    4. After every run, report the target's pod, node and zone.

29. **Steady-level watch.** As correction 20, with the client-side figure added. After every run, give the `repl_lag`, `write_mean` and client-side steady medians over the evaluations before injection, beside session 6's (1.78 to 2.00 ms, 25.0 to 26.5 ms, 26.2 to 27.7 ms) and session 5's (1.8 to 1.9 ms, 26.6 to 27.1 ms, 28.0 to 28.5 ms). If runs 1 and 2 both fail validity, start no further run and tell me.

30. Correction 30 (live, session 7).

    30.1 Part B's cluster list is waived for tonight. Session 6 ended LEFTOVERS: NONE at 12:13:40Z, and eks-up.sh has since created this session's cluster, so a list could no longer show a leftover. Record the refusal (13:55:14Z, exit 254, the AccessDeniedException text) in p7-s7.md as a deviation.

    30.2 Before Part C, read-only, nothing else:
    1. aws sts get-caller-identity
    2. aws configure list (keys stay masked)
    3. The names (not values) of any AWS_* environment variables set in your shell
    4. For the EKS context in ~/.kube/config: the context name, the user entry's exec command, args and env names. No tokens.
    5. kubectl get nodes -o wide
    6. kubectl get pods -A -o wide | head -40

    30.3 If 30.2.5 and 30.2.6 succeed, carry on with Part C under correction 27 as written. If either is refused or unauthorized, stop, report 30.2 in full, and change nothing. Don't try another profile, don't run aws configure, and don't touch IAM or the kubeconfig.

### 2 Dec 2026, Stop D rulings

31. Correction 31 (Stop D rulings; p7-s7.md edits). Commit correction 30's text into Section 10 first, as sent in session 7.

    31.1 Item 2 (no bound on a survived reference's crossing): plan 3.3 stands as written. Keep the flag past inj + 83.041 s and list every flagged crossing. No new bound.

    31.2 Item 5 (a treat run's detection): an act causes the first promotion within 15 s after it unless the act came after the freeze and before the reactive promotion. A frozen leader can't run a scheduled switchover, so in that gap the act causes nothing. A treat run's detection is D301's first promotion that its act did not cause; if there is none, the run shows "no reactive detection". Report session 6's runs 5 and 11 and session 7's run 7 under this rule.

    31.3 Item 7 (gate-refused crossing): count it as "crossed, refused" for the replay check, timed at the first skip_gate line. No MTTR or disruption. List it under overrides with the refusing gate.

    31.4 Post-detection acts table (D335): add each act's own cost. Give the failed transfers sent from the act to the recovery after the act's promotion, by status code, and that promotion's disruption window, beside the run's reactive MTTR and disruption. Sessions 6 (run 5) and 7 (run 7).

    31.5 p7-s7.md Section 10.3: the hold-off after a new timeline is a rejected alternative (frozen control plane; D335). List it as a limitation, not an open question. Amend and commit.

    31.6 Session 8's Part B: run the cluster list under the lab profile as the scripts do (lab_guard; account 548075865520), and before eks-up.sh. Propose the exact command and its allow rule in your reply. Don't run it yet.

### 2 Dec 2026, EKS session 8

32. **Evidence step.** As correction 25: in `infra/scripts/lib/aws-lab.sh` change the default evidence step from `p7-s7` to `p7-s8`, nothing else in the file. Update any test that asserts it and run the whole script suite. Matrix: `docs/evidence/matrix/p7-s8.jsonl`.

33. **Session rules (D348).** Corrections 7, 8, 9 and 11 apply as amended by corrections 17 and 26, with these changes:
    1. **Hard stop: E minus 20 min** (not E minus 45). I run `eks-down.sh` when I'm back, possibly after E, so no teardown has to start by E minus 25. Items 10.15 and 10.16 (exports, post-runs clock check, safe state) must be logged by **E minus 5 min**. Anything after E is lost, because the lab stops the nodes at E.
    2. **R.** Until run 1 finishes, R = 18.5 min (session 7's last value). After every run, R = the longest W measured in this session so far, plus 1 min. A run starts only if now + R is at or before the hard stop. Report R after every run. Session 7's W was 14.3 to 17.5 min; session 6's 11.4 to 12.4 min.
    3. Launches as D333 (correction 26.2): the bare command, with your tool's background option; a clock check before every launch; never two at once. Every run is 300 s.
    4. **E UPDATE.** If I send `E UPDATE <HH:MM>Z`, that is E from then on. Log it and use it for every later check. Nothing else changes E.

34. **Unattended (correction 14 as written for session 5, with these changes).**
    1. 14.2: the log is `docs/evidence/p7-s8/unattended-log.md`. First lines: E, the hard stop (E minus 20), the safe-state deadline (E minus 5), and R's starting value.
    2. 14.3, readiness when I write `NOT SEEN`: use only the read-only forms you propose in Part A step 4 and I allow. Never a bare `aws` call: it reaches another account (session 7, deviation 1). The EKS context is `fyp-eks` in `~/.kube/fyp-eks`, never `kind-fyp`. If a readiness form is refused, that is 14.5: don't retry it in another form; log "EKS NOT READY (check refused)" and stop under 14.4. The 45 min limit stands.
    3. 14.7 is replaced: the teardown is deferred to my return (33.1). Log the hard stop when it comes. The safe state is logged by E minus 5 at the latest.
    4. 14.8: Part D runs once 10.15 and 10.16 are done. Write "not observed" for the teardown times; I'll supply them. The Docker rule's end check waits for my `LEFTOVERS: NONE`: no docker or kind command while EKS may still be up.
    5. Correction 28.3 (placement not as expected) and correction 29's validity stop are 14.4 stops: nobody is there to rule.
    6. Unchanged: 14.1, 14.4, 14.5, 14.6 (no fallback), 14.9 and 14.10.

35. **Runs, approved in advance, in order.**
    1. AMI gate, bootstrap and pre-run checks: session 5's items 10.1, 10.2 and 10.3. `cp-ctl.sh status` must show `log`, 1.0, `eks-cal-1` and the hash `f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b`. Then correction 28 (D334).
    2. **The committed runs** (session 7's runs 8 to 14, which didn't fit):

       | # | Scenario | Arm |
       |---|---|---|
       | 1 | slow-then-crash | ref |
       | 2 | blip | ref |
       | 3 | slow-then-crash | treat 0.25 |
       | 4 | crash | ref |
       | 5 | slow-recovers | ref |
       | 6 | slow-recovers | treat 0.75 |
       | 7 | slow-then-crash | treat 0.75 |

    3. **The stretch block** (plan 8.1: a fifth reference per scenario, a third live repeat per threshold on `slow-then-crash`), only after all of 35.2 has run:

       | # | Scenario | Arm |
       |---|---|---|
       | 8 | slow-recovers | ref |
       | 9 | slow-then-crash | treat 0.50 |
       | 10 | crash | ref |
       | 11 | blip | ref |
       | 12 | slow-then-crash | treat 0.25 |
       | 13 | slow-then-crash | ref |
       | 14 | slow-then-crash | treat 0.75 |

       Each run starts only if 33.2 allows it. If one doesn't fit, no later run starts. Committed runs that don't fit go to session 9 in this order; stretch runs that don't fit are listed, and session 9's prompt decides.
    4. **Reporting:** as corrections 27.3 to 27.5, with the status codes and item 140 beside every failed-transfer count, and:
       - for any `act` after the run's own detection (D335), also its own cost (D346): the failed transfers by status code from the act to the recovery after the promotion it caused, and that promotion's disruption window;
       - a treat run's detection is the first promotion its act did not cause (D344); report which promotion, if any, the act caused;
       - run 7 (`slow-then-crash treat 0.75`) is the same arm as session 7's run 1, which never crossed. If it acts during the freeze (OQ84), give everything 27.4 asks, the `DELETE /switchover` and Patroni's status code for it included;
       - run 6 (`slow-recovers treat 0.75`): expected not to act (session 6 and 7 references peaked at 0.49 to 0.50). If it acts, judge it as 27.5.
    5. Exports and safe state: session 5's items 10.15 and 10.16, with step `p7-s8`.

36. **Placement and steady levels.** Corrections 28 and 29 apply (D334), with session 7's figures added to 29's comparison: `repl_lag` 1.78 to 1.98 ms, `write_mean` 24.0 to 26.1 ms, client-side 25.2 to 27.1 ms. Under 34.5, their stops are 14.4 stops.

### 3 Dec 2026, after session 8

37. **Stop D: two rulings, then interim 4 over sessions 6 to 8.**
    1. **D344's frozen gap also ends at the thaw.** An act causes no promotion if it comes after the freeze and before the earlier of the thaw and the reactive promotion. Add two tests: a `blip`-shaped fixture where an act after the thaw causes the promotion, and one where an act inside the freeze does not.
    2. **A gate-refused crossing is timed at the first `skip_gate` line (D345), even when the run acts later.** Your interim 3 code times that case at the act; change it to follow D345, with a test. Report the later act beside it with its time and result.
    3. **Interim 4 covers sessions 6, 7 and 8: 28 runs**, the committed 25 plus stretch runs 8 to 10. The stretch runs count, because their order was fixed before session 8. Report n per scenario and arm. Session 8's run 11 is not a run (no start line, no load, no fault): leave it out of every count. It stays first in the stretch list for session 9.
    4. Beside interim 3's tables, report:
       1. every replay check at every live threshold, with each reference's crossing (or none) listed per scenario. My counts, which you confirm or correct: at 0.75 on `slow-then-crash`, 1 of 4 references crossed, so session 8's run 7 (crossed under D335) fails its check and is listed under D339; at 0.50 on `slow-then-crash`, the references split 2 and 2, so all three live 0.50 checks are "no majority" under D337;
       2. D340's points: threshold, n, MTTR, disruption window and failed transfers by status code for every live act before the freeze;
       3. D336's crossing minus the freeze for every TP, and per threshold how many TPs come after the freeze;
       4. session 8's run 7 under D344 as amended by 37.1: what the act caused, the detection, the crossing time, with `cancelled` beside it;
       5. D343's late crossings, the post-detection acts with their own cost (D346) and the overrides list, as in interim 3.
    5. Stop D then pauses for session 9. Its final report comes after session 9.

38. **The gate abort path, and session 8's addendum.**
    1. **The abort record.** `record_and_exit` (`scenario-run.sh:280-284`) calls `write_record`, which is defined only at `:780`. The gate runs before that line is reached, so every gate abort exits 127 and leaves no record. Make a gate abort write the record `record_and_exit` was meant to write, under a status name that Stop D excludes from every count. Report what it writes. Add the missing test: a forced gate failure exits with the abort's own code and leaves the record.
    2. **One gate retry.** If the pre-run gate fails before the run's start line, wait 30 s and run the whole gate once more (items 1.1a to 1.6, plus 1.1b to 1.3b after a switchback). Keep both attempts' evidence and record the attempt count in the run record. If the retry fails as well, write the abort record and stop under 14.4. There is never a retry once the load, a fault or the arm has started. Test both paths. Confirm that 38.1 and 38.2 touch nothing listed in `p7-freeze.md` Sections 1 and 2, and run every suite.
    3. **Add an addendum section to `p7-s8.md`.** Don't rewrite the report.
       1. Deviation: the Docker end check used `pgrep -f`, the form D273 retired because it can match its own shell. Use the bracket form from now on. Don't run it again now.
       2. Run 7's DELETE: give the file:line in the control plane that records the 200 and "scheduled switchover deleted". If that is Patroni's HTTP response from patroni-0, say so, and replace "no status code for it from the Patroni side" with "Patroni logs no line for the request".
       3. OQ84 against correction 22.4: 22.4 expected a 404, because the new leader deletes the key when it takes the lock. Here the confirm window closed before the promotion, so the key still existed. Give the stamps for both.
       4. Deviation 2: between the two Ready lines my first lab session timed out, so I started a new one and ran `eks-up.sh` again. Every run used the cluster that was Ready at 10:00:20Z.
    4. **`errored.tfstate`.** Report whether `infra/terraform/cluster/errored.tfstate` exists, what `git check-ignore -v` says for it, and `git status`. Don't open, move or delete it, and run no terraform.

### 3 Dec 2026, EKS session 9

39. **Evidence step and old comments.** As in correction 32: in `infra/scripts/lib/aws-lab.sh`, change the default evidence step from `p7-s8` to `p7-s9`. Update any test that asserts it and run the whole script suite. Matrix: `docs/evidence/matrix/p7-s9.jsonl`. Also reword the comments at `aws-lab.sh:16`, `eks-run.sh:11-12` and `bootstrap-eks.sh:55` so that they no longer name `p6-s4` or any other session. Change comments only.

40. **Session rules (D352).** Correction 33 applies, with these changes:
    1. **The hard stop is E minus 20 min.** Items 10.15 and 10.16 (exports, the post-runs clock check, the safe state) must be logged by E minus 5 min. When the safe state is logged, also print `SAFE STATE <HH:MM:SS>Z` on its own line in your reply. If I'm back, that is my signal to start `eks-down.sh`.
    2. **R** starts at 17.1 min, session 8's last value. After every run, R becomes the longest W measured in this session so far, plus 1 min. A run starts only if now + R is at or before the hard stop. Report R after every run.
    3. Launches are made as in 33.3. `E UPDATE` works as in 33.4.
    4. **The gate follows correction 38.** A failed gate is retried once after 30 s, with both attempts logged. If it fails a second time, write the abort record and stop under 14.4.

41. **Unattended.** Correction 34 applies with `p7-s9` in place of `p7-s8`. The log is `docs/evidence/p7-s9/unattended-log.md`, and its first lines give E, the hard stop, the safe-state deadline and R's starting value. The Docker rule's end check waits for my `LEFTOVERS: NONE`, which may come in a later lab session. Until then, run no docker or kind command.

42. **Runs, approved in advance, in order.**
    1. AMI gate, bootstrap and pre-run checks, as in 35.1: `cp-ctl.sh status` must show `log`, 1.0, `eks-cal-1` and the hash `f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b`. Then correction 28 (D334).
    2. **The stretch block's last four runs** (35.3's runs 11 to 14):

       | # | Stretch # | Scenario | Arm |
       |---|---|---|---|
       | 1 | 11 | blip | ref |
       | 2 | 12 | slow-then-crash | treat 0.25 |
       | 3 | 13 | slow-then-crash | ref |
       | 4 | 14 | slow-then-crash | treat 0.75 |

       Each run starts only if 40.2 allows it. If one doesn't fit, no later run starts; there is no session 10. No run is repeated and none is added. A gate that fails its retry ends the session (38.2).
    3. **Reporting** follows 35.4: status codes and item 140 beside every failed-transfer count, the promotion each act caused (D344), and the own cost of any act after detection (D346).
       - Run 4 is the same arm as session 7's run 1, which never crossed, and session 8's run 7, which acted 3.7 s into the freeze. If it acts during the freeze, give everything 27.4 asks for. Include the DELETE's status code and its source with file:line (38.3.2), and whether the confirm window closed before or after the reactive promotion.
       - Run 2 is the same arm as session 6's run 11 and session 8's run 3, both of which acted before the freeze. If it acts after the freeze instead, report it as 27.4 asks.
    4. Exports and safe state as 35.5, with step `p7-s9`.

43. **Placement and steady levels.** Corrections 28 and 29 apply (D334). Add session 8's figures to 29's comparison: `repl_lag` 1.69 to 1.95 ms, `write_mean` 25.56 to 26.35 ms, client-side 26.62 to 27.48 ms. Under 34.5, their stops are 14.4 stops.

### 3 Dec 2026, after session 9

44. **Stop D's final report over sessions 6 to 9.** Start once session 9's Part D is committed. This is offline: no aws, kubectl, docker or kind command, whatever state EKS is in.
    1. First, copy `docs/evidence/p7/stop-d/` (interim 4's outputs) to `D:\Projects\FYP\Backup\stop-d-interim4-20261203\`. Write a sha256 manifest inside the copy and beside it, then re-hash. From now on, back up Stop D's outputs this way before any run that overwrites them.
    2. **A false positive's act is not an MTTR point.** D340's points come only from live acts before the freeze in a `failed` scenario. Session 7's run 6 (`slow-recovers treat 0.25`) prevented no failure. Take it out of D340's table and report it with the FP costs, next to `blip`'s survival cost: its failed transfers by status code and its disruption window. 0.25 then has n = 2.
    3. **TPs after the freeze, for both failed scenarios.** Extend 37.4.3 to `crash`. For every TP at every θ, give its crossing minus the freeze. Per θ and per scenario, count the TPs before and after the freeze, and say how many TPs at each live threshold came before it.
    4. **Predictions against outcomes.** Add a section that quotes each prediction recorded in `p7-freeze.md` word for word and sets it against what sessions 6 to 9 show.
    5. Run Stop D over every run in sessions 6 to 9. Write the final `docs/checkpoints/p7-d.md` with:
       - everything interim 4 reports;
       - n per scenario and arm;
       - every decision you took alone across Stop D.

       Then back up the outputs as in 44.1, to `D:\Projects\FYP\Backup\stop-d-final-<date>\`.
    6. If a point needs a ruling, take the reading that changes no definition, list it as a decision you took alone, and carry on. Print `STOP D DONE <commit>`.

45. **A results pack for the write-up.** Do this after 44. Documents only, under `docs/writeup/`. No code, no new analysis, and no figure regenerated outside Stop D.
    1. `results-pack.md`: every figure Chapter 5 will cite, each with its source (file path, plus a key or line). Cover:
       - reference outcomes per scenario;
       - reactive and proactive MTTR and disruption windows, with n;
       - the confusion matrix at each live θ, and the FP and TP rates over the grid;
       - lead times;
       - replay checks, with ties;
       - post-detection acts with their own cost;
       - failed transfers by status code, with item 140;
       - data loss;
       - steady levels per session.

       End with an index of Stop D's plots, each with a one-line factual caption.
    2. `deviation-log.md`: one row for every deviation in `p7-s5.md` to `p7-s9.md`, `p7-freeze.md` and `p7-d.md`, and for every brief correction that changed a rule after the freeze. Give the date, what happened, where it is recorded, and the decision ID if the report names one. Facts only.
    3. `session-ledger.md`: one row per EKS session, 4 to 9. Give the date, E, cluster up and Ready times, route speeds, placement, run count, W range, safe state, teardown and LEFTOVERS times where known, and the backup path and manifest hash.
    4. Commit and print `PACK DONE <commit>`. Then wait. No push and no tag.

46. **Session 9 close, and fixes to Stop D's text and the results pack.** Facts and wording only. No analysis re-run, no plot regenerated, no file under docs/evidence/ changed, nothing in p7-freeze.md Sections 1 and 2 touched, no EKS or AWS command.

    1. **Teardown and Docker end check.** The user's line: `<PASTE THE LEFTOVERS LINE HERE>`. Read session 9's cluster-not-found line and its apply time from docs/evidence/p5-s1/destroy.txt (read-only). Then run the Docker rule's end check (steps 1, 2 and 5, bracket form, D273) and record the engine name, `kind get clusters` and the kind-fyp server address. If anything differs from the start check (02:44Z: pid found, `docker-desktop | Docker Desktop`, `fyp`, https://127.0.0.1:37191), stop and tell me. Put both into p7-s9.md as addendum A.1 and into the session ledger's session 9 row.

    2. **p7-s9.md addendum A.2, the validity margin.** Section 10 item 7 says run 3's validity margin was 0.15 ms. That is wrong. 27.35 ms is 0.15 ms below eks-cal-1's b for write_mean, the point at which its scaled value starts to rise from 0. Validity fails above a scaled value of 0.1 (D316), about 44.6 ms raw (D329), so run 3's margin was about 17 ms. Write that as the addendum, and do not edit the original text. Then search p7-d.md, results-pack.md and deviation-log.md for the same reading and fix any you find. Report each with file:line.

    3. **p7-s9.md addendum A.3, deviation 1.** Add the user's confirmation above, and the evidence that the cluster was new: apply-to-Ready 972.9 s, nodes 2m31s to 2m52s old at 02:58Z, run 1's history starting from timeline 1.

    4. **Which rule let the readiness forms run (deviation 5), read-only.** Read the settings files Claude Code loads (user, project, local) and name the allow rule or permission mode that let the 34.2 readiness forms run without a refusal, with file:line. Change no settings file. Put the answer into deviation-log.md row 32.

    5. **"Detection" means D301's lock line only.** In p7-d.md, check every use of "detection" or "detections". Where it means a replay crossing or a TP's crossing (for example, a sentence like "at 0.25 all 5 detections came before the freeze" or "every crash detection falls after the freeze"), change it to "crossing" or "TP crossing". List every line changed, or say none needed it.

    6. **The 0.50 MTTR point's failed check.** Beside the 0.50 proactive MTTR in p7-d.md (near :519 and :716), in results-pack.md Section 7's 0.50 row, and in Section 11's caption for plots/tradeoff.png, add: "its replay check fails: 2 of 5 slow-then-crash references crossed 0.50 before detection (D339; p7-d.md:701)". Text and caption only. tradeoff.png is not regenerated.

    7. **Results pack additions.**
       a. Section 7, "Promotion − act, live runs at 0.25": name the run for each value, and mark 3.452 s as s7 run 6, the false positive's act (44.2).
       b. Section 3: a new row with each blip reference's maximum score (five values) and, at that evaluation, both signals' scaled values. Also state the fact that with weights 0.5 and 0.5, write_mean scaled at 1.0 and repl_lag at 0 give a score of exactly 0.5000. Source each from p7-d.md or report.json.
       c. Section 9: beside the two median rows, state how many of each window's evaluations fall in the first 30 s after injection (the window's fill), for slow-then-crash (injection to the freeze, n 9) and slow-recovers (during the fault, n 24).

    8. **Session ledger.**
       a. Session 6 backup: add "77,540,150 bytes, 0 mismatches, as reported in the session 6 chat and recorded in register v1.13, Section 11.1, Pending row; no committed report holds them".
       b. Session 8, the destroy.txt line at 09:31:57Z: quote it, with the lines before and after it in destroy.txt and cold-start.txt. Read-only, find every script that appends to destroy.txt (file:line), and say whether any path other than eks-down.sh, such as an eks-up.sh cleanup, can write such a line. Record the cause as "not established" unless the scripts settle it. The user does not remember running eks-down.sh then. Add a deviation-log row for it.

    9. **Deviation log.** Row 2: replace "because the brief's command named them" with D327's ruling (the user chose to count them on 1 Dec 2026). Row 28: add the user's confirmation from 46.3.

    10. Run the analysis tests and ruff once to show that nothing in code changed. Commit. No push, no tag. Print `CORR46 DONE <commit>`.

    The `<PASTE THE LEFTOVERS LINE HERE>` placeholder above refers to: `LEFTOVERS: NONE` (`docs/checkpoints/p7-s9.md:251`, A.1).

### 5 Dec 2026, IO-latency gate 1

47. **Gate 1: can Chaos Mesh add IO latency to the leader's database volume? (D357)** This block is exploratory. Nothing here touches EKS, the frozen items (p7-freeze.md Sections 1 and 2, tag p7-score-freeze), the control plane, the analysis of sessions 6 to 9, or docs/writeup/. No AWS call, no eks-*.sh, no terraform. Kind only, and only the cluster `fyp`.

    1. **Read-only facts, each with file:line.**
       a. What the phase 6 context pass found on IOChaos (docs/checkpoints/p6-context.md Section G.1, and Section H if it tested anything).
       b. From the cached Chaos Mesh 2.8.8 chart and CRDs: how IOChaos injects (what runs in the target, and what it needs from the kernel or node: FUSE, ptrace or other), whether chaos-daemon's image carries it, and whether the target pod must restart or carry a sidecar or webhook label. Mark anything the repository does not settle as unverified.
       c. The IOChaos fields for a latency fault (volumePath, path, methods, percent, delay, containerNames, mode `one` on one pod, duration), and whether a running IOChaos can be edited.
       d. From `data-layer`: the Patroni container's data and WAL directories, which volume holds them, and that volume's type on kind and on EKS.
       e. What records when the fault took effect: IOChaos status events and their resolution, and anything in the target a watcher could poll, as `freeze-kill.sh watch` polls the qdisc. Say whether a stamp finer than 1 s exists.
       f. How the fault is removed, whether it survives a freeze and a kill of the target (compare item 139 for netem), and what is left after removal.
       g. Which files a build would add or change (a script, eks-run.sh's ALLOWED list, scenario files, the pre-run gate, the analysis). Name them only; change nothing.
    2. **If 47.1 shows that IOChaos cannot work on kind or on AL2023, stop and report GATE 1 FAIL with the reasons.** Install nothing, change no node settings, never use sudo.
    3. **One live test on `fyp`, approved by name.** Run the Docker rule first (steps 1, 2 and 5, bracket form, D273), and again before you finish. At C3, with the control plane in `log` 1.0, run a 300 s steady load as kind check 11 or Stop B's kind rehearsal did (say which command). Then:
       - Before the fault: record the leader, every member's restartCount and `/cluster`.
       - From t_s 120: apply one IOChaos latency fault to the leader only, on the volume that holds its WAL, with delay 5 ms, percent 100, duration 60 s. Use all methods, unless 47.1 shows that fsync or write alone is the sensible choice; if so, say why. Save the manifest into the run's evidence folder and create it with `kubectl create -f`. A direct kubectl on kind is allowed for this test only.
       - While it runs: read the object's status and events, and show from the leader's Postgres that the delay is real (for example pg_stat_wal's write and sync times). Use read-only queries only, or a scratch table that you then drop.
       - After it ends: the object is gone or Finished, every member's restartCount is unchanged, and `/cluster` shows the same leader and two streaming replicas on the same timeline. The load run passes data loss 0 and ROWS BY ID.
       - Report: `repl_lag` and `write_mean` before, during and after (raw values from the control plane's JSONL; kind's parameter set does not matter here); the Load Generator's transfer latency; any failed transfers by status code; and the delay you measured against the 5 ms requested. Kind timings are not measurements (D59). This test answers "does it work and does it move a signal", not "which size".
    4. **Stop rules for 47.3.** If a member restarts, the timeline changes, the object cannot be removed, or a write fails with a disk error: delete the object, record the cluster state, stop and report. Do not rebuild or repair `fyp` without my say.
    5. **If 47.3 passes, propose gate 2, but do not build it.** List every file and test a build needs, following the pattern of netchaos.sh (D280) and the harness (D313):
       - an iochaos.sh with apply, check, delete, a size refusal and an injection stamp, plus its place in ALLOWED;
       - the scenario files `io-slow-then-crash` (freeze-then-kill 45 s after injection, D308) and `io-slow-recovers`, guard on (D320);
       - a way to size the fault on EKS from raw signals with zero failed transfers (D281);
       - a pre-run gate check that no IOChaos is left;
       - what the analysis needs to report these runs apart from D303's curve.

       Name everything in the harness that assumes a NetworkChaos and would break. Give an estimate in hours.
    6. Write the report as docs/checkpoints/p7-io-gate1.md and commit it (evidence stays gitignored). Back up the run folder to D:\Projects\FYP\Backup\p7-io-gate1-20261205\ with a sha256 manifest, as in correction 22.2. Print `GATE1 PASS <commit>` or `GATE1 FAIL <commit>`. No push, no tag.

### 5 Dec 2026, correction 48

48. **IO gate 2: one IO slow scenario, references only (D358; amends D356's gate 2).**

    1. **Gate 1's deviations (D359). Record them; redo nothing.**
       1. Run A (1 ms) was skipped. The only run was 5 ms for 60 s, where correction 47 set 120 s.
       2. Failed transfers reached 646, above 47.4's limit of 100, yet `p7-io-gate1.md` Section 4 says no stop rule was met. The rule was met. The fault ending by itself does not change that.
       3. The commit probe wrote to a scratch table in kind's `postgres` database without approval, then dropped it.
       4. The report printed `GATE1 PASS` where the text said `GATE1 GO`, was named `p7-io-gate1.md` where the text said `p7-io-gate.md`, and numbered its parts 47.1 to 47.5 differently from the text.

       From here on, in every part of this correction:
       1. Print verdict tokens, name files and number parts exactly as this text does.
       2. Quote every stop rule in the report with its threshold, the measured value and `MET` or `NOT MET`. A rule whose threshold was passed is `MET`, whatever happened next.
       3. Write to no database, table, cluster object or file outside the repository and its evidence folders unless this text names it. The commit probe in 48.10.3 is the only database write it names.
       4. If a step cannot run as written, stop and ask. Do not substitute a smaller or shorter step.

    2. **Scope.**
       1. **The scenario, `io-slow`.** IOChaos `latency` on the leader's `/home/postgres/pgdata`, `methods: [fsync]` only, one fixed delay chosen by the EKS ladder (48.9). It is injected at `t_s` 120 for 120 s in a 300 s run, under `log` 1.0. There is no freeze, no kill, no treat run and no other fault.
       2. **What it changes.** Of the 15 places in `p7-io-gate1.md` Section 5.8, this build touches two: `eks-run.sh` (`ALLOWED` at line 25 and header line 21) and `freeze-kill.sh` (a new `--watch-io` mode only). The other 13 stay as they are, because the IO path does not pass through them. Everything else is new files.
       3. **Never in this correction:**
          - anything frozen: `p7-freeze.md` Sections 1 and 2, tag `p7-score-freeze`, the score, weights, thresholds, `eks-cal-1`, and the control plane's code and parameters;
          - `scenario-run.sh`, `experiment/lib/scenario.py`, or any existing module of `fyp_analysis` (`load`, `injection`, `dataset`, `outcome`, `report`, `metrics`, `validity`, `calibrate`, `cli`);
          - `freeze-kill.sh`'s `--watch` and `--watch-freeze`, or their tests;
          - D303's curve, the D340 points, Stop D's counts, `docs/writeup/`;
          - any EKS or AWS call, `terraform`, `eks-up.sh`, `eks-down.sh`, a push or a tag.

          IO runs never enter `dataset.py`'s sets and never share a table with the main runs (D356).

    3. **Offline checks first. Read-only, before any code.**
       1. **AL2023 FUSE.** For kernel `6.18.62-127.179.amzn2023.aarch64`, report `CONFIG_FUSE_FS` (`y`, `m` or absent) from AL2023's public package records, as G.3 did for `sch_netem`. Cite the source. No AWS call.
       2. **`toda` on arm64.** Gate 1 ran on x86 kind only, and the EKS nodes are Graviton. Show that the pinned chaos-daemon index digest (`values-eks.yaml:40-42`) has an arm64 manifest. Then, after the Docker rule in `CLAUDE.md` word for word: `docker pull --platform linux/arm64` by that digest, `docker create` (never start it), list `/usr/local/bin/toda` and `/usr/local/bin/nsexec` from `docker export`, report `file` on each (must be aarch64 ELF), then `docker rm` the created container. Those docker commands are approved and no others. The pulled image may stay; report its size.
       3. **Commits on a transfer's path.** From the services' code, with file:line: how many database commits one acknowledged transfer waits for, in order. Call this number k. Also the transaction-to-account HTTP pool size, account's database pool size, PgBouncer's pool size, and every timeout on that path.
       4. **Where the cliff sits (arithmetic only).** At 50 transfers a second, Little's law gives about 5.6 transfers in flight at a `write_mean` of 113 ms, and about 9.9 at 198 ms. Compare each pool size from 48.3.3 with those two figures. Gate 1's failures were pool timeouts, so this shows whether the target band in 48.9 can be reached with 0 failed transfers. If any pool limit sits below the 113 ms figure, say so in one line at the top of the report. Do not stop.
       5. **Postgres.** Its version, `wal_sync_method` (file:line, or the default for that version), and the counter that counts WAL syncs on that version (`pg_stat_wal.wal_sync` or `pg_stat_io`).
       6. **The run's form.** The `LOADGEN_SEED` and the `loadgen-run.sh` form the EKS references in sessions 6 to 9 used (file:line). Where the harness's gate switches the leader back to `patroni-0` (file:line), and whether that path can be called on its own without editing `scenario-run.sh`.

       **Stop rule 48.3:** `CONFIG_FUSE_FS` is absent, or the arm64 image has no aarch64 `toda`. If either holds, print `GATE2 NO-GO <reason>`, write the report (48.11) and stop. Otherwise print `OFFLINE PASS` and go on.

    4. **`infra/scripts/iochaos.sh`** (D280's pattern, as `p7-io-gate1.md` Section 5.2). Every mode runs under `timeout 20`, retries reads, and never retries a create or a delete.
       1. **`preflight`.** Read-only, in the chaos-daemon on the leader's node: `ls -l /dev/fuse`; `grep -w fuse /proc/filesystems`; `nsenter -t 1 -m -- modprobe -n -v fuse`; `nsenter -t 1 -m -- cat /sys/fs/selinux/enforce`, or "absent". It prints `FUSE=builtin|module|absent` and `SELINUX=enforcing|permissive|off`. It exits 3 only when `FUSE=absent`, meaning `fuse` is not in `/proc/filesystems` and `modprobe -n` fails. A module that is not loaded yet is not absent: it loads on first use. SELinux's mode is recorded, not judged. The first injection is the real test.
       2. **`apply <delay_ms> <duration_s>`.**
          - Delay: a whole number from 5 to 200. Duration: a whole number from 60 to 180.
          - Fixed fields: `action: latency`, `mode: one`, `containerNames: [patroni]`, `volumePath: /home/postgres/pgdata`, `path: /home/postgres/pgdata/**/*`, `methods: [fsync]`, `percent: 100`. There is no methods argument.
          - It refuses if any IOChaos with actions or any NetworkChaos exists.
          - It reads the leader from `/cluster`, names the object `<EV_TAG>-io-<ms>ms-<utc>`, writes the manifest to the evidence folder and creates it once with `kubectl create -f`.
          - It stamps both clocks around the create, reads back the Apply event (whole seconds), and prints a `# iochaos.sh apply` record with `leader=`, `name=`, `delay_ms=`, `duration_s=`, the create stamps and the event stamp.
       3. **`mount <pod>`, `delete <name>`, `check`.** As `p7-io-gate1.md` Section 5.2. `check` ignores a PodIOChaos with empty `spec.actions`.
       4. **Tests** in `infra/scripts/tests/iochaos/`: the limits, refusal on an existing IOChaos and on an existing NetworkChaos, the manifest's shape (including `methods: [fsync]`), never retrying a create, `delete` leaving `fuse=no`, `check` passing an empty PodIOChaos, and `preflight` parsing each case.

    5. **`freeze-kill.sh --watch-io`.** The same detached process, clock handling and `--result` as `--watch`. Only the poll changes. Every 0.2 s it reads the mountinfo line for `/home/postgres/pgdata` of container `patroni`'s PID 1, from the node's chaos-daemon (`hostPID`, no `nsenter`), as gate 1's `in-mount.sh` did.
       - It records the first `fuse` reading (`fuse_seen_wall_ns`, `fuse_seen_mono_ns`, `mono_source`), then keeps polling until the mount is back to its original type (`fuse_gone_wall_ns`, `fuse_gone_mono_ns`), or until duration + 60 s.
       - It writes `fuse-seen.txt` beside where `netem-seen.txt` would go.
       - With no `fuse` within 10 s of the create stamp, it exits 8, as `--watch` does.
       - There is no `--watch-io-freeze`.
       - Tests in `tests/freeze-kill/`. The existing tests pass unchanged. Report the diff, which must touch only the new mode and its dispatch.

    6. **`infra/scripts/io-run.sh <delay_ms> <label>`.** `label` is `rung-<n>` or `ref-<n>`. One run, in the foreground (D333's launch rule), in this order:
       1. **Before the load.** All must pass, or it exits without starting the load:
          - `iochaos.sh check` and `netchaos.sh check` exit 0;
          - `iochaos.sh mount` on all three members shows `fuse=no`;
          - `cp-ctl.sh status` shows `log`, 1.0, and the expected parameter set and hash (`eks-cal-1` on EKS, `kind-placeholder-3` on kind);
          - the leader is `patroni-0`. If it isn't, use 48.3.6's switchback path, only if it can be called unchanged. Otherwise exit and say so.
       2. **The load.** `loadgen-run.sh --cp-arm steady 300`, in 48.3.6's form and seed, with `EV_TAG=p7io`.
       3. **The fault.** Start `--watch-io` before `t_s` 110. At `t_s` 120, run `iochaos.sh apply <delay_ms> 120`.
       4. **After the load.** Wait for the object to read Finished, then `iochaos.sh delete`, `iochaos.sh check`, and `mount` on all three. If the object still has actions 20 s after injection + 120 s, delete it then and record that you did.
       5. **Records.** Leader, timeline and `restartCount` of all three members before and after; the run id; every stamp; the same evidence a harness `ref` run captures, using the existing capture code if it can be called unchanged. List anything not captured.
       6. **The last line:** `IO-RUN <run_id> <label> <delay_ms> injected=<yes|no> cleanup=<PASS|FAIL>`. It exits non-zero if the fault was not injected or cleanup failed.
       7. **Wall time** in five parts, as the session prompts report it: the gate, the load, the post-run work, the copy-out C and the total W.

       Add `iochaos.sh` and `io-run.sh` to `eks-run.sh`'s `ALLOWED` (line 25) and header (line 21). `tests/eks-run/` shows both names are accepted. Never call `eks-run.sh` against a cluster in this correction.

    7. **`infra/analysis/fyp_analysis/io_report.py`**, a new module, run as `uv run python -m fyp_analysis.io_report <run folders...>`. `cli.py` is not changed.
       - It imports existing functions and never edits them. If it cannot work without editing an existing module, stop and ask.
       - **Per run:**
         1. Injection: the `fuse_seen` stamp placed on `t_s`, cross-checked against the Apply event and flagged above 1.5 s. Removal: the `fuse_gone` stamp.
         2. Validity: D312's check with D316's ceiling, on the 6 evaluations before injection, through `validity.py` by import, with the frozen band and margin.
         3. Raw `repl_lag` and `write_mean`, as n, median and max: before (`t_s` < injection), during with a full window (injection + 30 s to removal), and after (removal + 30 s onward).
         4. Score: its maximum during the fault. For 0.25, 0.50 and 0.75, the first evaluation at or above each, in seconds after injection, with the 45 s mark beside it (Volume 4, item 146). A line placed by the anchor is never used for a time; count those lines.
         5. Failed transfers by status code in the fault window, by `sent_mono_ns`, with rows present but never acknowledged beside them. Data loss, `ROWS BY ID`, `STABLE`. Whether leader, timeline and restarts were unchanged.
         6. For a `ref`, each part of the prediction in 48.8, marked `PASS` or `FAIL`.
       - **Two tables:** the ladder and the references. Never one table, and never beside the main runs.
       - **Tests:** a synthetic run, and gate 1's run `r-20261205T060338Z-ed89` as a fixture. Its injection must come out at `t_s` about 120.71 and its score lines at 0.5.

    8. **The prediction, recorded before the kind rehearsal** (as `p7-freeze.md` did), in `docs/checkpoints/p7-io-prediction.md`. Commit it before 48.10.
       1. **Raw equivalents** at full precision from `docs/evidence/p7/s5-calibration.json`, through `fyp_control_plane.score` by import:
          - the `write_mean` at which the score reaches 0.25, and the one at which it reaches 0.50, both with `repl_lag` at its `b`;
          - the `repl_lag` at which it reaches 0.75, with `write_mean` at its `c`.

          My rounded figures are 112.8 ms, 198.1 ms and 6.99 ms. Report any difference.
       2. **The prediction, for every `ref` run at the chosen delay:**
          - P1: `repl_lag` stays at or below its validity ceiling (about 3.0 ms raw) from injection to removal + 30 s.
          - P2: no evaluation before injection is at or above 0.25.
          - P3: 0.25 is crossed within 45 s of injection.
          - P4: the score is at or below 0.5 on every line. Any line above 0.5 is reported as unexpected, with the `repl_lag` values that caused it.
       3. **The rules in 48.9, copied in full,** so they are fixed before the session.

    9. **The EKS ladder and references.** Fixed now, run in the session, not in this correction.
       1. **Rung 1:** delay = 80 / k ms (k from 48.3.3), rounded to the nearest 5, within 5 to 200.
       2. **Each rung is judged on two numbers:** the median of raw `write_mean` with a full window during the fault (48.7), and the failed transfers in the fault window.
       3. **The band is from 112.8 to 198.1 ms** (48.8.1's exact figures replace these).
          - **In band, 0 failed:** this delay is chosen and the ladder ends.
          - **Below the band, 0 failed:** the next delay is twice this one, at most 200.
          - **Above the band, or 1 or more failed:** the next delay is the midpoint between the largest delay so far that was below the band with 0 failed (0 if none) and this one, rounded to the nearest 5.
       4. **The ladder ends** after 4 rungs, or when the next delay equals one already run. If no rung was in band, the chosen delay is the largest one with 0 failed transfers. If no rung had 0 failed transfers, no references run.
       5. **Rung 1 not injected:** if `--watch-io` sees no `fuse` within 10 s, delete, check, and end the session.
       6. **References:** up to 5 at the chosen delay, back to back, `ref-1` to `ref-5`. A rung never counts as a reference, even at the chosen delay (D302). A reference that fails validity is reported, not repeated and not dropped.

    10. **Kind rehearsal on `fyp`.** Kind timings are not measurements (D59). Nothing here sizes EKS. The Docker rule in `CLAUDE.md` comes first, word for word, and its step 5 record at the start and the end.
        1. **Tests.** Every suite passes, including 48.4 to 48.7's new ones. `ruff` and `shellcheck` are clean.
        2. **`iochaos.sh preflight` on `fyp`.** Report its two lines.
        3. **Run R1:** `io-run.sh 20 rung-1`. This is the method check: does `methods: [fsync]` slow commits on its own?
           - Approved: gate 1's commit probe as its driver wrote it (20 single-row commits into scratch table `gate1_scratch` in database `postgres`, `track_wal_io_timing` on for its own session only, the table dropped at the end), at `t_s` about 90 and about 180, in R1 only.
           - Read the WAL sync counter from 48.3.5 before and after the fault. Read-only.
           - Report `write_mean` raw before and during, the probe's medians, and the counter's change per acknowledged transfer.
        4. **Run R2:** `io-run.sh 20 ref-1`, with no probe. A full rehearsal of a reference.
        5. **`io_report`** on R1, R2 and gate 1's run.

        **Stop rules 48.10.** If any holds, stop, leave `fyp` as it is, and report:
        - a member restarts;
        - the timeline or the leader changes during a run;
        - data loss is above 0, or `ROWS BY ID` fails;
        - `fuse=yes` on any member after a delete;
        - a `toda` process is left in any chaos-daemon.

        Failed transfers on kind are not a stop, because kind is not sized. Report them by code.

        **End state:** no IOChaos and no NetworkChaos. An empty PodIOChaos may remain.

    11. **The report: `docs/checkpoints/p7-io-gate2.md`.**
        - Parts numbered 48.1 to 48.11, as this text is.
        - Line 1: `GATE2 GO`, or `GATE2 NO-GO <reason>`.
        - Then:
          - every stop rule as 48.1.2 requires;
          - 48.3's six answers with sources;
          - the files added and changed, and the `freeze-kill.sh` diff;
          - k and rung 1's delay;
          - R1 and R2's figures and `io_report` tables;
          - W for one IO run, from kind and marked as such;
          - anything that would change the session prompt.
        - **Backup:** evidence to `D:\Projects\FYP\Backup\p7-io-gate2-20261205\`, with a sha256 manifest, re-hashed with 0 mismatches.
        - Commit, print `CORR48 DONE <commit>`, and wait. No push and no tag.

    **Note on 48.1.1 (added at the user's direction, 7 Dec 2026).** The four items in 48.1.1 do not match correction 47 as committed in `b991429`, the text gate 1 ran:
    1. 47.3 set one fault of 5 ms for 60 s, with no Run A at 1 ms (line 934 above).
    2. 47.4's stop rules were a restart, a timeline change, an object that cannot be removed, and a write failing with a disk error. It set no limit on failed transfers (line 938). Gate 1's 646 failures were timeouts, not disk errors.
    3. 47.3 allowed "read-only queries only, or a scratch table that you then drop" (line 935).
    4. 47.6 named `docs/checkpoints/p7-io-gate1.md` and the tokens `GATE1 PASS` or `GATE1 FAIL` (line 947). The report's Section 1 used letters a to g for the parts of 47.1, and Sections 2 to 6 for 47.2 to 47.6.

    48.1.1 appears to have been written against a different draft of correction 47. 48.1.2's rules apply from here on, as written.

### 7 Dec 2026, correction 49

49. **The IO latency block is closed (D356's NO-GO rule).**
    1. **Addenda to `docs/checkpoints/p7-io-gate2.md`,** under a new heading `## Addenda`:
       1. **A.1 `wal_sync_method`.** After the Docker rule in `CLAUDE.md`, word for word, run `SHOW wal_sync_method;` read-only on `fyp`'s leader. Save the output to `docs/evidence/p7-io-gate2/wal-sync-method.txt` and quote it. The 5 Dec read stays labelled as unrecorded.
       2. **A.2 Closure.** On 7 Dec 2026 the user closed the IO latency block. Gate 2 is NO-GO because chaos-daemon 2.8.8's arm64 image ships an x86-64 `toda` (48.3.2). IO latency is recorded as attempted and stopped at gate 2. Nothing in correction 48 will be built, no IO session will run on EKS, and `p7-io-prediction.md` will not be written. The arm64 image pulled for 48.3.2 stays in Docker Desktop's store, and no command removes it.
       3. **A.3 What the report corrected in the brief.** Transfers run at about 35 a second; 50 a second is the total request rate. The designated leader is the session's member, not `patroni-0`. The Docker record is step 6 of `CLAUDE.md`. Record these only. Nothing is rerun.
    2. **`p7-s9.md`.** Append an addendum, numbered after its last one. Quote, with its line number, the line saying the four earlier blips peaked at 0.5000 to 0.5056, and state that the peaks were 0.5390, 0.5032, 0.5000 and 0.5042 (correction 46.7b). Do not edit the line itself.
    3. **Correction 46's placeholder.** Under correction 46 in this brief, append one line: "The `<PASTE THE LEFTOVERS LINE HERE>` placeholder above refers to:", then the `LEFTOVERS` line exactly as `p7-s9.md` A.1 quotes it, with that line number. Do not edit correction 46's text.
    4. **Backup.** Copy the new evidence file and every changed report to `D:\Projects\FYP\Backup\p7-io-close-20261207\` with a sha256 manifest, and re-hash it to 0 mismatches.
    5. **Commit.** Print `CORR49 DONE <commit>` and wait. No push and no tag.

    Never in this correction:
    - a write to any database;
    - a docker command beyond the Docker rule's own checks;
    - an EKS or AWS call;
    - a change to any code, script, test, chart or frozen item;
    - anything under `docs/writeup/`.
