# Chapter 5 extract: figures, acceptance tests, IO block (read-only pass)

Written 11 Dec 2026 from the infrastructure repository at `a46e019` (main). Facts only, each with its source. Nothing here is new analysis.

Conventions:
- Paths are repository-relative. `pack` = `docs/writeup/results-pack.md` at HEAD. `p7-d.md` = `docs/checkpoints/p7-d.md` at HEAD; its line numbers are the same as at `48ad5e4` (correction 46 changed 4 lines inline, no line added or removed; `git diff 48ad5e4 HEAD`).
- `report.json` = `docs/evidence/p7/stop-d/p7-d-report.json` (gitignored; backed up per pack:7). A key is written `report.json key`.
- `ledger` = `docs/writeup/session-ledger.md`; `devlog` = `docs/writeup/deviation-log.md`; `freeze` = `docs/checkpoints/p7-freeze.md`.
- "theta" is the threshold. Every figure from sessions 5 to 9 is **EKS**, n = 1 per run, unless marked **kind**.
- Run IDs are shortened to their last 4 characters where the full ID is given once in B.1.5 or B.5.

---

## A. State

### A.1 Repository

| Item | Value |
|---|---|
| Branch | `main` |
| HEAD | `a46e019b70cd9103990b2290c9cb3f2e0d54dca7` (Merge branch 'demo/i1') |
| `git status --short` (before this file) | ` M docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md`; `?? CLAUDE.md` (neither touched by this pass) |
| Last 5 tags (by creation date) | `p7-score-freeze`, `p6-kind-acceptance`, `p5-s3-baseline`, `p5-s3-a-code`, `p5-s2-stack` |
| Worktrees | main `a46e019`; `../fyp-predictive-failover-i1` `7966014 [demo/i1]` |

### A.2 Commits touching `docs/writeup/`, `docs/checkpoints/p7-d.md` or `infra/analysis/` since `8dbd1d3`

```
1f52f3a demo-c1/4: detection figure labels                                  (infra/analysis)
9ce5333 demo-c1/2: tests of the ghost export (25 cases, 8 need FYP_EVIDENCE) (infra/analysis)
6c43e28 demo-c1/1: fyp-analysis ghost (GhostRun export, plan 4.4 and 12)    (infra/analysis)
e90b20a docs: P7 correction 46, session 9 close and fixes to Stop D's text and the results pack
c009e5b docs: p7-s9.md teardown and Docker end check; session ledger row 9
```

- `infra/analysis` since `8dbd1d3`: only `fyp_analysis/cli.py` (+24, the `ghost` subcommand), `fyp_analysis/ghost.py` (new) and `tests/test_ghost.py` (new). No Stop D module changed (`git diff --stat 8dbd1d3 HEAD -- infra/analysis`).
- `e90b20a` changed `p7-d.md` in 4 lines (the 0.50 D340 point's failed replay check added inline at :250, :334, :519, :716) and the pack, ledger and deviation log (correction 46).

### A.3 Does the pack still agree with `p7-d.md` and the JSON at HEAD?

**Yes. No figure differs.** Checks run read-only on 11 Dec:
1. `uv run --frozen fyp-analysis matrix --session p7-s6 --session p7-s7 --session p7-s8 --session p7-s9` at HEAD, to stdout (written to the scratchpad only): **byte-identical** to `docs/evidence/p7/stop-d/p7-d-tables.md`.
2. `uv run --frozen pytest -q` in `infra/analysis`: **134 passed** (p7-d.md:357 records 107 at Stop D final; the 25 ghost tests and others came with demo-c1).
3. Read from `report.json` and compared with the pack: runs 32; confusion at 0.25, 0.50, 0.75; every curve change point; lead times; the four D340 points; FP-act cost; survival costs; post-detection act costs; failed transfers by code (14,082 / 54 / 5); data_loss max 0; present_not_acked max 0; blip maxima; validation 10 of 12. All equal to the pack.
4. `report.json` and the 34 plots are dated 3 Dec 12:15 to 12:16 (local), i.e. Stop D final; nothing regenerated them since.

---

## B. Technique 1: the fault-injection experiment

### B.1 Design as run

#### B.1.1 Scenarios (sessions 6 to 9)

All four: `length_s 300`, `load_profile steady`, `rate_per_s 50` (all requests), `mix 70/30`, `seed 20261105`; the fault lands about 120 s after the run start; target = the leader at the start (the designated member). Scenario file hashes at HEAD equal `freeze:52-59` (sha256sum, 11 Dec).

| Scenario | Fault | Size | Duration | Freeze relative to injection | Injection stamp | Expected reference outcome | Source |
|---|---|---|---|---|---|---|---|
| `slow-then-crash` | Fe: NetworkChaos delay on all of the target's egress, then freeze-then-kill of the same pod | 5 ms | delay 180 s (to run end); freeze then kill `ttl + 10` = 30 s after the confirmed freeze | **freeze 45 s after netem-seen** (measured 45.003 to 45.004 s, p7-d.md:769-778) | netem-seen (watcher, node clock; D313) | failed | `infra/scripts/experiment/scenarios/slow-then-crash.yaml:1-20`; p7-d.md:247 (`FAILS`) |
| `slow-recovers` | Fe: NetworkChaos delay on all of the target's egress | 5 ms | 120 s (fault end = injection + 120 s, D341) | no freeze | netem-seen | survived | `scenarios/slow-recovers.yaml:1-15`; p7-d.md:140-142 |
| `crash` | freeze-then-kill of the target (loadgen-run.sh crash mode, phase 5's path) | - | kill 30 s after the confirmed freeze (ttl 20 + 10, D237) | **freeze = injection** (D254) | freeze_before | failed | `scenarios/crash.yaml:1-15`; p7-d.md:743 |
| `blip` | freeze of the target, then thaw, no kill; `mis_size_guard off` | - | 8 s freeze | **freeze = injection**; thaw 8 s later | freeze_before | survived (its 503s are its own cost, D320) | `scenarios/blip.yaml:1-17`; p7-d.md:249 |

No other scenario ran in sessions 6 to 9 (p7-d.md:366-399). `cal-steady` and `cal-fc` (Fc 10 ms) ran only in session 5 (calibration, D302; freeze:50).

#### B.1.2 Run matrix as executed (p7-d.md:403-418; `report.json counts`)

`ref` = control plane in `log` mode at theta 1.00; `treat` = `act` mode at theta.

| Scenario | ref (log, 1.00) | treat 0.25 | treat 0.50 | treat 0.75 | Total |
|---|---|---|---|---|---|
| slow-then-crash | 5 | 3 | 3 | 3 | 14 |
| slow-recovers | 5 | 1 | 1 | 1 | 8 |
| crash | 5 | 0 | 0 | 0 | 5 |
| blip | 5 | 0 | 0 | 0 | 5 |
| **Total** | **20** | 4 | 4 | 4 | **32** |

Arithmetic: references 5 + 5 + 5 + 5 = 20; treat 3 x 3 + 1 x 3 = 12; 20 + 12 = 32. By session: 11 + 7 + 10 + 4 = 32 (p7-d.md:5).

#### B.1.3 Runs excluded, discarded or replaced

| Item | Count | Reason | Source |
|---|---|---|---|
| Evaluation runs excluded or discarded | 0 | - | p7-d.md:1004-1006; `report.json excluded` = [] |
| Evaluation runs replaced or repeated | 0 | evaluation runs are not repeated (correction 17) | devlog:74 (row 47) |
| Matrix lines that are not runs | 0 | - | p7-d.md:420; `report.json not_runs` = [] |
| Session 8 run 11 (stretch) | not a run | pre-run gate abort after a link reset killed `freeze-kill.sh --check`'s exec stream; harness exited 127 and wrote no record; no start line, no load, no fault | p7-d.md:5, :226, decision 30 (:311); devlog:36 (row 24) |
| Session 6 run 12 (slow-then-crash treat 0.75) | moved | did not fit before the hard stop; ran as session 7 run 1 (`a83a`) | devlog:23 (row 11) |
| Session 7 runs 8 to 14 | moved | did not fit; went to session 8 | devlog:31 (row 19) |
| Calibration (session 5) Cal-S1, Cal-S2, Cal-F1, Cal-F2 | labelled `discarded`, but **counted** | `history_captured: 0 rows` (the new cluster had never promoted); user chose to count them (D327); cause fixed by correction 15.1 (D328) | devlog:14 (row 2); freeze:109-112; p7-s5.md:29-40 |
| Phase 5 C3 run 1b11 | replaced (C3's one replacement) | the link reset the issuer's exec stream; recorded as "nothing frozen" while the issuer ran in full | p5-s3-d.md:24 (deviation 1) |

#### B.1.4 Fixed starting conditions (pre-run gate D312, reset, validity)

Every check and threshold below is from `infra/scripts/experiment/scenario-run.sh:33-62` and `:419-560` unless another source is named. Each run's own results are in its `gate.txt`.

| # | Check | Threshold |
|---|---|---|
| 1.1 | `netchaos.sh check`; `freeze-kill.sh --check` on all three members; `netchaos.sh qdisc` on all three | exit 0; `CHECK: PASS` (no `frozen 1` cgroup); `netem=no` on every member |
| 1.2 | `cp-ctl.sh status` | `armed false`, mode `log`, threshold 1.0, `params_id eks-cal-1`, set sha256 `f2250737...6972b` |
| 1.3 | Patroni `/cluster` | 3 members, 2 `streaming`, no `scheduled_switchover` |
| 1.4 | leader = designated member (patroni-1 in s6 and s8, patroni-2 in s7 and s9, all us-east-1b; D330, D334) | else `switchover.sh --candidate <designated>` while idle in `log`, then 1.1 to 1.3 again |
| 2, 3 | target read (pod, node, zone, restartCounts); `cp-ctl.sh config log 1.0` (ref) or `act <theta>` (treat), read back | status shows the mode and theta, idle |
| 1.6 | quiet window (correction 3) | 60 s with no database change (switchover, history row, NetworkChaos apply/delete, freeze/thaw/kill) before the start |
| 1.5 | `pre-run-gate.sh` (read-only) | 3 members, one leader running, two replicas streaming on its timeline, lag/receive_lag/replay_lag present and 0, HAProxy primary backend = leader and replica backend = both replicas; two consecutive passes; timeout 120 s (p7-context.md:820-826) |
| retry | one retry of the whole gate after 30 s (correction 38.2) | second failure = gate abort, no run, session stops (14.4) |
| loadgen-run.sh step 1 and D208 | loadgen-0 Ready and idle; CronJob `db-reset` suspended; Patroni `/config` readable; `db-reset.sh` (waits for both replicas to catch up, Job up to 150 s) | p7-context.md:815-826 |
| clocks | `node-clock-check.sh` before and after the runs | `NODE-CLOCK: PASS`; largest db-node offset per session 1.8, 5.2, 2.5, 2.3 us (p7-d.md:918) |
| validity (post hoc, D316) | each signal's scaled value on the 6 evaluations before injection | <= 0.1, stale fails; raw: repl_lag <= 0.0029995 s, write_mean <= 0.0445548 s (freeze:83-85). Passed in all 32 (p7-d.md:5) |
| harness verdicts (step 8, discard rule) | fault applied on target, netem-seen stamp, delete clean, issuer result, freeze stamps, kill/thaw confirmed, `--previous` logs, copied out, exit check 3, money conserved, JSONL fetched, history captured, control plane back to `log 1.0` | any FAIL = discarded, never repaired (`scenario-run.sh:92-100`) |

Example, `r-20261201T114751Z-421c` `gate.txt`: 1.1a, 1.2a, 1.3a, 1.4 PASS; 1.6 PASS "waited 0.0 s: last database change 105.7 s and last promotion 771.1 s before"; 1.5 PASS after 4.6 s.

#### B.1.5 One run's evidence, as a template: `r-20261201T114751Z-421c` (s6 run 11, slow-then-crash treat 0.25, EKS)

**Run folder** `docs/evidence/runs/r-20261201T114751Z-421c/`:

| File | Bytes | What |
|---|---|---|
| `acks.jsonl` | 6,008,794 | one line per request (loadgen) |
| `manifest.json` | 18,229 | loadgen's run manifest |
| `control-plane.jsonl` / `control-plane-t_s.jsonl` | 51,505 / 56,058 | one line per evaluation; the second adds `t_s` placement |
| `clockwatch.txt` | 1,874 | host clock watch |
| `scenario.yaml`, `scenario.sha256` | 617, 87 | the scenario file and its sha256 (`7c248f31...b6f70f`) |
| `run-record.json` | 6,173 | the harness record |
| `analysis.json` | 5,468 | `fyp-analysis run` output |
| `gate.txt`, `fault-apply.txt`, `fault-delete.txt`, `netem-seen.txt`, `issuer.txt`, `qdisc-after-kill.txt`, `qdisc-after-rejoin.txt` | 552, 814, 664, 1,382, 1,382, 216, 216 | gate and fault stamps |
| `patroni/` | - | `cluster.json`, `history.json`, `history.txt`, `history.err`, `patroni-0.log`, `patroni-1.log`, `patroni-1-previous.log`, `patroni-2.log` |

**Driver siblings** `docs/evidence/20261201-114612-p7s6-loadgen-steady.*`: `.txt`, `.meta.json`, `.reset.txt`, `.gate.txt`, `.db-before.txt`, `.db-after.txt`, `.services-before.txt`, `.services-after.txt`, `.pods-before.txt`, `.pods-after.txt`, `.clock.txt`, `.control-plane.json`, `.control-plane-fetch.txt`, `.steady.txt`, `.report.txt`, `.report.json`, `.row-ids.txt`, `.row-ids/`. Matrix line: `docs/evidence/matrix/p7-s6.jsonl`.

**Fields:**
- `manifest.json` top level: `run_id, schema_version, pair, arm, scenario, fault_class, threshold, repeat, workload, client, provenance, clocks, ended_at, end_reason, end_message, counts, slots_fired, max_in_flight, max_writer_queue_depth, rows_written`. `provenance.meta`: `driver, mode, script_mode, loadgen_scenario, fault_mode, patroni_config, infra_commit, infra_dirty, kube_context, images, helm_releases, services_pods_before, reset_job, gate_pass_s, snapshot_pre, db_reset_suspend, environment, kubernetes_server_version, nodes, control_plane`. (`pair, arm, fault_class, threshold, repeat` are loadgen placeholders that nothing sets, p7-context.md:226-229.)
- `acks.jsonl` line (14 fields): `run_id, seq, op, request_id, scheduled_mono_ns, sent_mono_ns, done_mono_ns, scheduled_at, sent_at, done_at, in_flight, outcome, http_status, error_code`.
- `control-plane-t_s.jsonl` line (27 fields; D265's 23 plus 4): `action, cluster, cluster_body, crossed, decision, gate, gates, leader, mode, mono_ns, new_leader, params_id, ref_seq, result, run_id, schema, score, seq, signals, threshold, timeline, wall_ns, window_s` + `t_s, t_s_method, t_s_rows, t_s_window`. `signals.<name>`: `age_s, norm, query_error, raw, samples, stale`. `gates`: `armed, cluster_read, latched, leader_present, no_pending, replica_streaming`.
- `run-record.json`: `harness_id, scenario, arm, mode, theta, designated, environment, target, run_id, ev, expected_params, loadgen_mode, gate, durations_s, changes, networkchaos, watcher_label, issuer_label, freeze, loadgen_run_exit, loadgen_verdicts, harness_verdicts, status, reasons`.
- `analysis.json`: `ev, freeze, injection, lines, lines_by_t_s_method, metrics, missing, outcome, params, params_source, run_dir, run_id, scenario, signals, validity`; `metrics`: `data_loss, disruption_s, disruption_start, end, fault_timing, first_failed_transfer, issue, method, mttr_s, mttr_start`.
- Matrix line: `scenario, arm, theta, run_id, params_id, verdicts, outcome, metrics, validity, injection, acted, freeze, durations_s, status, reasons, harness_id, recorded_at`. For 421c: `status ok`; `validity.pass true`; `injection.t_s 125.277` (netem-seen); `acted {seq 28, t_s 142.847, from_injection_s 17.570, score 0.3324}`.
- `report.json` top-level keys: `checks, clocks, counts, curve, d340_points, earlier_steady, excluded, fe_scores, flagged_crossings, fp_act_costs, live_wins, not_runs, overrides, per_theta, post_detection, pre_fault_max, replay_checks, runs, sessions, steady, survival_costs, tp_vs_freeze, tp_vs_freeze_grid, transfers, treat_detection, validation`.

#### B.1.6 Sessions (ledger, p7-d.md:877-918, session reports)

All EKS, us-east-1, a new cluster `fyp` each session (ledger "Cluster up"). Steady levels (item 141 as the pack gives it, pack:144-146): medians over each run's pre-injection evaluations, range across the session's runs.

| Session | Date | Cluster up (apply-to-Ready) | Runs | Designated leader | repl_lag steady median (ms) | write_mean steady median (ms) | Aborts and stops | Source |
|---|---|---|---|---|---|---|---|---|
| 5 (calibration) | 1 Dec | 02:11:54Z (875.8 s) | 9: Cal-S1, Cal-S2, Cal-F1, Cal-F2 (discarded, counted), Rehearsals 1 to 3, Cal-F3, blip | patroni-0 (us-east-1b), no designation then | 1.8 to 1.9 | 26.6 to 27.1 | none; ran unattended | ledger:14, :25; p7-d.md:916 |
| 6 | 1 Dec | 09:15:34Z (924.6 s) | 11 | patroni-1 (us-east-1b), correction 21 | 1.783 to 2.004 | 25.045 to 26.503 | placement stop 14 min (patroni-0 in us-east-1c); run 12 did not fit | ledger:15, :26; devlog:19, :23 |
| 7 | 1 Dec | 14:23:45Z (929.8 s) | 7 | patroni-2 (us-east-1b), D334 | 1.776 to 1.979 | 24.010 to 26.068 | runs 8 to 14 did not fit | ledger:16, :27; devlog:31 |
| 8 | 2 Dec | 03:26:30Z (837.9 s) and 10:00:20Z (864.1 s), neither observed; destroy line 09:31:57Z between them, cause not established | 10 | patroni-1 (us-east-1b) | 1.688 to 1.953 | 25.559 to 26.349 | stretch run 11 gate abort (not a run); session stopped under 14.4 | ledger:17, :28, :52-83; devlog:36, :48 |
| 9 | 3 Dec | 02:57:18Z (972.9 s) | 4 (stretch runs 11 to 14) | patroni-2 (us-east-1b) | 1.443 to 1.803 | 26.706 to 27.347 | none | ledger:18, :29 |

Client-side steady mean per session (ms): s6 26.208 to 27.659; s7 25.178 to 27.061; s8 26.621 to 27.480; s9 27.747 to 28.487 (pack:146). Transaction service zone us-east-1a in every session (pack:148).

### B.2 Reactive baseline

#### B.2.1 C3 (phase 5, EKS, 24 and 25 Nov) - not in the pack; source `docs/checkpoints/p5-s3-d.md`

| Figure | Value | Source |
|---|---|---|
| C3 tuning | Patroni ttl 20, loop_wait 1, retry_timeout 3, `maximum_lag_on_failover` default 1048576 | p5-s3-d.md:60-63 (freeze:46-47 says "absent", i.e. the default) |
| Runs, n | 3 valid crash runs: e9f0 (24 Nov), b602, 7b46 (25 Nov); 1b11 replaced | p5-s3-d.md:5-7, :24 |
| Envelope (first transfer ack after the freeze, done - freeze_before) | 22.976 / 22.714 / **23.041** s; largest 23.041 s (7b46) | p5-s3-d.md:83, :123 |
| MTTR | 20.950 / 20.688 / 21.012 s (range **20.688 to 21.012**, mean 20.883) | p5-s3-d.md:84, :100 |
| Disruption window | 22.988 / 22.724 / 23.070 s | p5-s3-d.md:85, :101 |
| Data loss | 0 in all three (rows by id 9,714 / 9,719 / 9,703 ids) | p5-s3-d.md:88, :110 |
| Observation window | **83.041 s** = 23.041 + 60 | p5-s3-d.md:124 |

**Confirmed:** envelope 23.041 s over 3 crash runs; MTTR 20.688 to 21.012 s; data loss 0; window 83.041 s. All EKS, n = 3. Tag `p5-s3-baseline`.

#### B.2.2 The reactive arm inside the sweep (references, log mode; EKS)

| Failed scenario | MTTR mean (min to max), n | Disruption window mean (min to max), n | Source |
|---|---|---|---|
| slow-then-crash | 19.460 s (19.228 to 20.234), n 5 | 23.071 s (22.415 to 23.444), n 5 | pack:33-34; p7-d.md:466; `report.json per_theta["0.25"].arms` |
| crash | 20.632 s (20.151 to 21.188), n 5 | 22.664 s (22.170 to 23.210), n 5 | pack:35-36; p7-d.md:464 |

Survived references have no MTTR (n 0, p7-d.md:463, :465). One treat run that did not act, s9 run 4 (`473a`, slow-then-crash 0.75): reactive MTTR 20.319 s (pack:118; p7-s9.md).

Data loss per run (acknowledged-and-absent): **0 in every one of the 32 runs** (p7-d.md:844-875 column "Data loss"; `report.json transfers[].data_loss`). Per reference run, failed transfers (sent, never acknowledged; p7-d.md:844-875):
- slow-then-crash refs: 9dc0 779, e7b7 783, 038d 781, a747 773, e840 766 (pack:37);
- crash refs: 2b72 839, 375c 828, a771 801, e6d3 802, 57ad 820 (pack:38);
- blip refs: b4f1 301, 91f1 323, 6198 302, 4c40 308, a8cc 297 (pack:39);
- slow-recovers refs: 0 each (pack:40).

### B.3 Predictive results

#### B.3.1 `eks-cal-1` (freeze; tag `p7-score-freeze` on `d8bbfe0`, 2026-12-01T08:36:08Z)

| Item | Value | Source |
|---|---|---|
| b | repl_lag 2.003 ms (n 242); write_mean 27.496 ms (n 240) | freeze:11, :70-72 |
| c | repl_lag 11.969 ms (n 54); write_mean 198.086 ms (n 54) | freeze:12, :71-73 |
| weights | 0.5, 0.5; window 30 s; evaluation every 5 s; stale after 10 s | freeze:13, :15, :37-39 |
| range (D262) | lo 0.00139 (steady score p99, n 228); hi 0.99768 (median score under Fc, n 54) | freeze:75-76, :81 |
| floor | 0 failed transfers (D300), from Cal-S1, Cal-S2 | freeze:74, :80 |
| live thresholds | 0.25, 0.50, 0.75 | freeze:82 |
| validity ceiling (D316) | each signal's scaled value <= 0.1 on the 6 evaluations before injection; raw repl_lag <= 0.0029995 s, write_mean <= 0.0445548 s | freeze:83-85 |
| set sha256 | `f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b` | freeze:22 |
| calibration runs | Cal-S1 `r-20261201T022756Z-ff33`, Cal-S2 `r-20261201T024634Z-a258` (b, floor, lo); Cal-F1 `r-20261201T030448Z-f9c0`, Cal-F2 `r-20261201T031710Z-7c3c`, Cal-F3 `r-20261201T040838Z-3064` (c, hi) | freeze:63-65 |
| item 142 (the four labelled discarded) | **Cal-S1, Cal-S2, Cal-F1, Cal-F2** are STATUS `discarded` (`history_captured: 0 rows`); counted under D327. Cal-F3 is `ok`. So b, floor and lo rest only on discarded-labelled runs; c and hi on two discarded-labelled runs plus Cal-F3 | p7-s5.md:29-40, :143-151; freeze:109-112; devlog:14 |

#### B.3.2 Confusion at the live thresholds (references only, replay; D303)

| theta | TP | FN | FP | TN | FP rate (FP / (FP+TN)) | TP rate (TP / (TP+FN)) | Source |
|---|---|---|---|---|---|---|---|
| 0.25 | 5 | 5 | 10 | 0 | 1.000 (10/10) | 0.500 (5/10) | p7-d.md:432-434; pack:48-49 |
| 0.50 | 2 | 8 | 7 | 3 | 0.700 (7/10) | 0.200 (2/10) | p7-d.md:491-493; pack:50-51 |
| 0.75 | 1 | 9 | 0 | 10 | 0.000 (0/10) | 0.100 (1/10) | p7-d.md:544-546; pack:52-53 |

#### B.3.3 The full curve, theta 0.00 to 1.00 by 0.01 (p7-d.md:584-686; `report.json curve`)

Rows where either rate changes:

| theta from | FP/TN | FP rate | TP/FN | TP rate |
|---|---|---|---|---|
| 0.00 (shaded, D338) | 10/0 | 1.000 (10/10) | 10/0 | 1.000 (10/10) |
| 0.01 (shaded, D338) | 10/0 | 1.000 | 7/3 | 0.700 (7/10) |
| 0.09 | 10/0 | 1.000 | 6/4 | 0.600 (6/10) |
| 0.24 | 10/0 | 1.000 | 5/5 | 0.500 (5/10) |
| 0.50 | 7/3 | 0.700 (7/10) | 2/8 | 0.200 (2/10) |
| 0.51 | 2/8 | 0.200 (2/10) | 2/8 | 0.200 |
| 0.53 | 1/9 | 0.100 (1/10) | 2/8 | 0.200 |
| 0.54 | 0/10 | 0.000 | 2/8 | 0.200 |
| 0.68 | 0/10 | 0.000 | 1/9 | 0.100 (1/10) |
| 0.77 to 1.00 | 0/10 | 0.000 | 0/10 | 0.000 |

- **FP rate reaches 0 at theta 0.54**; TP rate there is 0.200 (2/10) (p7-d.md:640, :344).
- **TP rate reaches 0 at theta 0.77** (p7-d.md:663).
- Every rate has n = 10 (p7-d.md:580).
- D338: highest pre-injection score over the 20 references 0.010892 (`e7b7`, seq 9, inj - 80.491 s), so theta 0.00 and 0.01 are shaded "would act before the fault" (p7-d.md:422; `report.json pre_fault_max`).

#### B.3.4 Confusion per fault class at the live thresholds

| theta | blip (TP FN FP TN) | crash | slow-recovers | slow-then-crash | Source |
|---|---|---|---|---|---|
| 0.25 | 0 0 5 0 | 0 5 0 0 | 0 0 5 0 | 5 0 0 0 | p7-d.md:426-432 |
| 0.50 | 0 0 5 0 | 0 5 0 0 | 0 0 2 3 | 2 3 0 0 | p7-d.md:485-491 |
| 0.75 | 0 0 0 5 | 0 5 0 0 | 0 0 0 5 | 1 4 0 0 | p7-d.md:538-544 |

#### B.3.5 Lead time for every TP at the live thresholds (D336: detection - crossing, rounded half up)

| Run (full ID) | theta | Lead time (s) | Unrounded (s) | Clock bound (db nodes) | Crossing - freeze_before | After the freeze? | Source |
|---|---|---|---|---|---|---|---|
| `r-20261201T095708Z-9dc0` (s6) | 0.25 | 51 | 51.437 | 1.8 us | -29.141 s | no | p7-d.md:440 |
| `r-20261201T105909Z-e7b7` (s6) | 0.25 | 48 | 47.930 | 1.8 us | -25.495 s | no | p7-d.md:441 |
| `r-20261201T153113Z-038d` (s7) | 0.25 | 47 | 47.008 | 5.2 us | -25.462 s | no | p7-d.md:442 |
| `r-20261202T102915Z-a747` (s8) | 0.25 | 49 | 49.182 | 2.5 us | -26.953 s | no | p7-d.md:443 |
| `r-20261203T034136Z-e840` (s9) | 0.25 | 50 | 50.048 | 2.3 us | -28.237 s | no | p7-d.md:444 |
| `e7b7` | 0.50 | 23 | 22.923 | 1.8 us | -0.488 s | no | p7-d.md:499 |
| `a747` | 0.50 | 19 | 19.178 | 2.5 us | +3.051 s | **yes** | p7-d.md:500 |
| `e7b7` | 0.75 | 18 | 17.924 | 1.8 us | +4.511 s | **yes** | p7-d.md:552 |

Means: 0.25 49.121 s (n 5); 0.50 21.051 s (n 2); 0.75 17.924 s (n 1) (p7-d.md:611, :636, :661). Item 144 (TPs against the freeze): before the freeze 5 of 5 at 0.25, 1 of 2 at 0.50, 0 of 1 at 0.75; crash has no TP at a live theta; crash TPs at theta 0.00 to 0.23 all come after the freeze (its injection) (p7-d.md:747-763; `report.json tp_vs_freeze`, `tp_vs_freeze_grid`).

#### B.3.6 Proactive MTTR and disruption (D340, amended by 44.2), and false-positive act costs

D340 points (live act before the freeze, scenario expected to fail; p7-d.md:711-716; `report.json d340_points`):

| theta | Run | Act (inj +) | Act - freeze | MTTR | Disruption | Failed transfers (by code) |
|---|---|---|---|---|---|---|
| 0.25 | `421c` (s6 run 11) | 17.570 s | -27.433 s | 2.102 s | 2.269 s | 76 (503 UPSTREAM 72, 503 DB 3, 500 INTERNAL 1) |
| 0.25 | `b757` (s8 run 3) | 15.889 s | -29.114 s | 3.094 s | 3.274 s | 107 (104, 3) |
| 0.25 | `a87c` (s9 run 2) | 14.290 s | -30.713 s | 3.085 s | 3.202 s | 124 (120, 4) |
| 0.50 | `9132` (s8 run 9) | 33.872 s | -11.131 s | 3.065 s | 3.187 s | 120 (118, 2) |

- Per theta: 0.25 MTTR 2.760 s (2.102 to 3.094), disruption 2.915 s (2.269 to 3.274), **n 3**; 0.50 MTTR 3.065 s, disruption 3.187 s, **n 1**, and its replay check fails (D339; p7-d.md:701); 0.75 not measured, **n 0** (p7-d.md:466, :519, :561; pack:107-110).
- Present but never acknowledged: 0 in all four (p7-d.md:713-716).

Cost of every false-positive act (44.2; p7-d.md:722-724; `report.json fp_act_costs`). The prompt's D353 is not in the repository; the figures are 44.2's:

| Run | theta | 503 count | Longest acknowledgement gap (disruption window) | MTTR | Failed transfers |
|---|---|---|---|---|---|
| `r-20261201T161838Z-90b8` (s7 run 6, slow-recovers treat) | 0.25 | 107 (103 UPSTREAM_UNAVAILABLE, 4 DB_UNAVAILABLE) | 3.188 s | 3.047 s | 107; present never acked 0; caused TL 8 -> patroni-1, act + 3.452 s |

There is one FP act in 32 runs (n 1). Other acts that were not D340 points: post-detection acts `8f44` (s6, 0.50, act - detection +3.632 s; own cost 104 failed, 3.167 s) and `7bab` (s7, 0.50, +5.050 s; 98 failed, 3.131 s) (p7-d.md:805-813); `4332` (s8, 0.75) acted 3.691 s after the freeze, `cancelled`, caused nothing (p7-d.md:232-238).

#### B.3.7 Data loss per arm and per scenario (p7-d.md:844-875; `report.json transfers`)

| Arm | Scenario | Runs | Acknowledged-and-absent (data loss) | Present but never acknowledged (item 140) |
|---|---|---|---|---|
| ref | slow-then-crash | 5 | 0 | 0 |
| ref | crash | 5 | 0 | 0 |
| ref | slow-recovers | 5 | 0 | 0 |
| ref | blip | 5 | 0 | 0 |
| treat | slow-then-crash | 9 | 0 | 0 |
| treat | slow-recovers | 3 | 0 | 0 |

Failed transfers over all 32 runs by code: 503 UPSTREAM_UNAVAILABLE 14,082; 503 DB_UNAVAILABLE 54; 500 INTERNAL_ERROR 5 (one each in s6 run 11, s8 runs 1, 7, 10, s9 run 3) (pack:41-42).

#### B.3.8 Replay checks (D303, D337, D339)

- **10 of 12 pass** (proportion 0.833); ties 0; not judged 0 (p7-d.md:799; `report.json validation`).
- The two failures, both "live crossed, majority not crossed; the live result wins" (D339):

| Run | theta | Live | Reference split (slow-then-crash refs) | Source |
|---|---|---|---|---|
| `r-20261202T121014Z-9132` (s8 run 9) | 0.50 | act at inj + 33.872 s | 2 of 5 crossed: e7b7 TP +44.515 s, a747 TP +48.054 s; 9dc0, 038d, e840 FN | p7-d.md:495, :698-701 |
| `r-20261202T114444Z-4332` (s8 run 7) | 0.75 | act at inj + 48.694 s | 1 of 5 crossed: e7b7 TP +49.514 s; others FN | p7-d.md:548, :704-706 |

#### B.3.9 The 0.50 cliff (item 149)

| Figure | Value | Source |
|---|---|---|
| blip references' max score (inj to inj + 83.041 s) | b4f1 0.5390; 91f1 0.5032; 6198 0.5000; 4c40 0.5042; a8cc 0.5000 | pack:59; `report.json runs[].max_score_to_detection` (seq 30; seq 31 for a8cc) |
| blip crossings at 0.25 and 0.50 (same crossing) | scores 0.5056, 0.5004, 0.5000, 0.5024, 0.5000, at 3.263 to 7.664 s after the thaw | p7-d.md:451-459, :507-512 |
| FP rate at 0.50 | 0.700 (7/10): 5 blips + slow-recovers ee8a (+65.894 s), e7c5 (+30.283 s) | p7-d.md:636, :504-512 |
| FP rate at 0.51 | 0.200 (2/10) | p7-d.md:637 |
| Why: the weights | weights 0.5 and 0.5 (freeze:13). In each blip's maximum, write_mean scaled is 1.0000 and repl_lag 0.0000 to 0.0781, so the score is 0.5 x 1.0 + 0.5 x repl_lag_scaled = 0.5000 plus half of repl_lag's scaled value | pack:59 (scaled values from each run's `control-plane-t_s.jsonl` line 30, line 31 for a8cc) |
| Same on kind (IO fault) | score exactly 0.5000 on every line from seq 25 to 41: write_mean 1.0, repl_lag 0 | p7-io-gate1.md:326-330 (kind) |

#### B.3.10 Items 143, 145, 146 and 147

- **The pack names none of items 141 to 151** (`grep` of the pack: 0 hits; it names only item 140). The register's text for items 141 to 151 is not in the repository (the register lives in the project knowledge base, e.g. `docs/plans/FYP_Part2_Experiment_Phase_Plan.md:7`).
- Item 146 appears once in the repository: brief `docs/briefs/CC_Brief_P7_Experiment.md:1028` ("For 0.25, 0.50 and 0.75, the first evaluation at or above each, in seconds after injection, with the 45 s mark beside it (Volume 4, item 146)"), in correction 48's IO block, which did not run (Section D).
- No run IDs or figures for items 143, 145, 147 can be sourced from the repository.

#### B.3.11 `p7-freeze.md` Section 5 predictions against outcomes (p7-d.md:265-278)

| Prediction (freeze:102-105, word for word) | Outcome | Source |
|---|---|---|
| "Fe scores about 0.49 (36.3)" | slow-recovers refs median 0.4892 to 0.4948 (n 24 each), max 0.4925 to 0.5298; slow-then-crash refs max before the freeze 0.4888 to 0.5033 (n 9 each), median 0.3489 to 0.4306 | p7-d.md:274, :786-795 |
| "so theta 0.50 is expected to split across runs: some cross, some don't (item 138)" | **It split.** Refs: slow-recovers 2 of 5, slow-then-crash 2 of 5 before detection. Live: slow-then-crash 1 of 3 crossed; slow-recovers 0 of 1. All 5 blips also reached 0.50 (not under Fe) | p7-d.md:275 |
| "The grid is not moved." | **Held.** eks-cal-1 and the 0.00-1.00 grid unchanged in every run | p7-d.md:276 |
| "At theta 0.25 both slow scenarios are expected to cross under Fe." | **Held.** 10 of 10 slow refs crossed; live slow-then-crash 3 of 3 acted before the freeze; slow-recovers 1 of 1 acted (an FP) | p7-d.md:277 |
| "At theta 0.75, neither is expected to cross before detection." | **Held for slow-recovers (0 of 5 refs, 0 of 1 live); not for slow-then-crash in 2 of 8 runs** (e7b7 ref 0.7646, 4.511 s after the freeze; s8 run 7 live 0.7517, 3.691 s after the freeze). No slow run reached 0.75 before the freeze (highest 0.5033) | p7-d.md:278 |

### B.4 Requirements evidence

The text of R1 to R6 and SR1 to SR3 is **not in the repository** (they are interim-report requirements). The mapping below uses only places where the repository itself cites a requirement ID.

| Req | Where the repo cites it | Status | Evidence |
|---|---|---|---|
| R1 | nowhere (only as a run label "R1" in session 5 and IO gate 2, unrelated) | not mappable from the repo | - |
| R2 | `docs/plans/FYP_Part2_Control_Plane_Phase_Plan.md:149` ("replicas race by WAL position, as in a reactive failover (R2)") | met (reactive failover works) | C3: 3 crash runs, promotion 21.5 to 22.6 s after freeze, data loss 0 (p5-s3-d.md:79-101); 10 of 10 failed references promoted with data loss 0 (p7-d.md:366-399, :844-875) |
| R3 | `docs/plans/FYP_Part2_Experiment_Phase_Plan.md:168` (scenario files versioned, every run names its file and sha256) | met | `scenario.yaml` + `scenario.sha256` in every run folder (B.1.5); hashes at HEAD equal freeze:52-59 |
| R4 | nowhere | not mappable | - |
| R5 | chart template comment "Image reference pinned by index digest only (R5, D71)" (`docs/checkpoints/p4-s1-context.md:861`) | met for the control plane | image `0.2.0-afb108e` by digest `sha256:cf7a5837...a835` (freeze:40-42) |
| R6 | `docs/checkpoints/p5-s2-context.md:1173` uses "R6" as a context-pass item label, not a requirement | not mappable | - |
| SR1 | control-plane plan:7, :47 (D264: modes `act`, `log`, `recommend` (stretch)), :163 | **partly met**: `act` and `log` built and used (12 treat runs in act, 20 refs in log, B.1.2); **`recommend` not built** | `infra/control-plane/fyp_control_plane/settings.py:17` (`MODES = ("log", "act")  # recommend: not built (D264 stretch, ...)`); `loop.py:88` refuses it; `server.py:13` "/approve (recommend mode) is not built (D264 stretch)". D274 is not cited in the code |
| SR2, SR3 | control-plane plan:7, :48 (D265: every evaluation one JSON line; score, threshold, mode, signals also exported as metrics; cites "SR2, SR3" together) | met | every run has `control-plane.jsonl` with D265's 23 keys (B.1.5); rescoring 0 mismatches in all 32 runs (p7-d.md:401); P6 check 14 Grafana panels 13 and 14 PASS on kind (`docs/checkpoints/p6-b.md:72`) |

### B.5 Plots

All in `docs/evidence/p7/stop-d/plots/` (gitignored), made by `fyp-analysis plot --session p7-s6 --session p7-s7 --session p7-s8 --session p7-s9` (pack:152). Each run plot: recomputed score with lines at 0.25, 0.50, 0.75 and the run's own theta; both signals with b and c, plus each replica's replay lag; acknowledged and failed transfers per second; marks for injection, freeze, thaw, promotion and act (pack:154-158). Sizes from `ls -l` on 11 Dec. All EKS.

| # | File | Shows (pack caption) | theta | Bytes |
|---|---|---|---|---|
| 1 | `rates.png` | replay FP and TP rate against theta, full grid; 0.00 and 0.01 shaded | grid | 31,062 |
| 2 | `tradeoff.png` | FP rate against proactive MTTR (D340), slow-then-crash only: 0.25 (n 3), 0.50 (n 1, failed check); reference MTTR as a line | 0.25, 0.50 | 33,783 |
| 3 | `r-20261201T094513Z-ee8a-slow-recovers-ref.png` | s6 slow-recovers ref, survived | 1.00 | 144,210 |
| 4 | `r-20261201T095708Z-9dc0-slow-then-crash-ref.png` | s6 slow-then-crash ref, failed | 1.00 | 153,044 |
| 5 | `r-20261201T100952Z-2b72-crash-ref.png` | s6 crash ref, failed | 1.00 | 136,074 |
| 6 | `r-20261201T102229Z-b4f1-blip-ref.png` | s6 blip ref, survived | 1.00 | 138,140 |
| 7 | `r-20261201T103408Z-8f44-slow-then-crash-treat.png` | s6 slow-then-crash treat, act after detection (D335) | 0.50 | 168,640 |
| 8 | `r-20261201T104723Z-cd51-slow-recovers-treat.png` | s6 slow-recovers treat, no act | 0.50 | 142,981 |
| 9 | `r-20261201T105909Z-e7b7-slow-then-crash-ref.png` | s6 slow-then-crash ref, failed | 1.00 | 157,868 |
| 10 | `r-20261201T111149Z-91f1-blip-ref.png` | s6 blip ref, survived | 1.00 | 132,629 |
| 11 | `r-20261201T112315Z-375c-crash-ref.png` | s6 crash ref, failed | 1.00 | 141,715 |
| 12 | `r-20261201T113604Z-977d-slow-recovers-ref.png` | s6 slow-recovers ref, survived | 1.00 | 140,510 |
| 13 | `r-20261201T114751Z-421c-slow-then-crash-treat.png` | s6 slow-then-crash treat, act 27.433 s before the freeze | 0.25 | 162,137 |
| 14 | `r-20261201T145854Z-a83a-slow-then-crash-treat.png` | s7 slow-then-crash treat, no act | 0.75 | 158,130 |
| 15 | `r-20261201T151619Z-4b68-slow-recovers-ref.png` | s7 slow-recovers ref, survived | 1.00 | 140,669 |
| 16 | `r-20261201T153113Z-038d-slow-then-crash-ref.png` | s7 slow-then-crash ref, failed | 1.00 | 153,178 |
| 17 | `r-20261201T154717Z-a771-crash-ref.png` | s7 crash ref, failed | 1.00 | 141,753 |
| 18 | `r-20261201T160306Z-6198-blip-ref.png` | s7 blip ref, survived | 1.00 | 138,207 |
| 19 | `r-20261201T161838Z-90b8-slow-recovers-treat.png` | s7 slow-recovers treat, act, a false positive (44.2) | 0.25 | 158,076 |
| 20 | `r-20261201T163649Z-7bab-slow-then-crash-treat.png` | s7 slow-then-crash treat, act after detection | 0.50 | 160,076 |
| 21 | `r-20261202T102915Z-a747-slow-then-crash-ref.png` | s8 slow-then-crash ref, failed | 1.00 | 154,826 |
| 22 | `r-20261202T104255Z-4c40-blip-ref.png` | s8 blip ref, survived | 1.00 | 135,964 |
| 23 | `r-20261202T105522Z-b757-slow-then-crash-treat.png` | s8 slow-then-crash treat, act 29.114 s before the freeze | 0.25 | 160,608 |
| 24 | `r-20261202T110809Z-e6d3-crash-ref.png` | s8 crash ref, failed | 1.00 | 134,578 |
| 25 | `r-20261202T112103Z-e7c5-slow-recovers-ref.png` | s8 slow-recovers ref, survived | 1.00 | 142,396 |
| 26 | `r-20261202T113252Z-7121-slow-recovers-treat.png` | s8 slow-recovers treat, no act | 0.75 | 142,538 |
| 27 | `r-20261202T114444Z-4332-slow-then-crash-treat.png` | s8 slow-then-crash treat, act 3.691 s after the freeze | 0.75 | 161,563 |
| 28 | `r-20261202T115810Z-4983-slow-recovers-ref.png` | s8 slow-recovers ref, survived | 1.00 | 142,556 |
| 29 | `r-20261202T121014Z-9132-slow-then-crash-treat.png` | s8 slow-then-crash treat, act 11.131 s before the freeze | 0.50 | 159,986 |
| 30 | `r-20261202T122323Z-57ad-crash-ref.png` | s8 crash ref, failed | 1.00 | 136,666 |
| 31 | `r-20261203T031526Z-a8cc-blip-ref.png` | s9 blip ref, survived | 1.00 | 136,037 |
| 32 | `r-20261203T032753Z-a87c-slow-then-crash-treat.png` | s9 slow-then-crash treat, act 30.713 s before the freeze | 0.25 | 155,822 |
| 33 | `r-20261203T034136Z-e840-slow-then-crash-ref.png` | s9 slow-then-crash ref, failed | 1.00 | 152,108 |
| 34 | `r-20261203T035515Z-473a-slow-then-crash-treat.png` | s9 slow-then-crash treat, no act | 0.75 | 149,010 |

Count: 2 summary plots + 32 run plots = 34 files (`ls | wc -l` = 34).

Clearest files (by the figures above; a choice, not a pack statement):
- **Trade-off curve:** `rates.png` (FP and TP rate over theta) and `tradeoff.png` (FP rate against proactive MTTR, 2 points).
- **One TP run:** reference `r-20261201T105909Z-e7b7-slow-then-crash-ref.png` (the only reference that is TP at all three live thresholds: 0.25, 0.50, 0.75; B.3.5). A live act before the freeze: `r-20261203T032753Z-a87c-slow-then-crash-treat.png` (act 30.713 s before the freeze, the largest margin).
- **One FP run:** `r-20261201T161838Z-90b8-slow-recovers-treat.png` (the one live FP act, 107 failed transfers); for a reference FP at 0.50, `r-20261201T102229Z-b4f1-blip-ref.png` (highest blip maximum, 0.5390).
- **One FN run:** `r-20261201T153113Z-038d-slow-then-crash-ref.png` (TP at 0.25, FN at 0.50 and 0.75); FN at every theta from 0.01: any crash ref, e.g. `r-20261201T100952Z-2b72-crash-ref.png`.
- **C3 baseline crash:** no plot of phase 5's C3 runs is in the index. The sweep's crash references run under C3's Patroni settings (freeze:46-47); the nearest is `r-20261201T154717Z-a771-crash-ref.png`. C3's own evidence: `docs/evidence/20261125-070513-...-crash.*` (7b46) and the export `p5-s3/c3b/series/` (p5-s3-d.md:90, :126-127).

### B.6 Deviation log rows affecting Chapter 5's figures or methods

| Row | Line | Effect |
|---|---|---|
| 2 | devlog:14 | Four calibration runs labelled `discarded` count (D327, D328): eks-cal-1 rests on them |
| 7 | devlog:19 | Designated leader patroni-1 (us-east-1b), not patroni-0 as freeze:49 says (D330) |
| 11 | devlog:23 | s6 run 12 moved to s7 (run order across sessions) |
| 13 | devlog:25 | s7 designated patroni-2 (D334) |
| 19 | devlog:31 | s7 runs 8 to 14 moved to s8 |
| 24 | devlog:36 | s8 stretch run 11 gate abort; not a run; correction 38 |
| 34 | devlog:46 | WSL clock drift in s9 (host timings only; run measurements on node clocks) |
| 36 | devlog:56 | Stop D decisions 1 to 10: loader, unusable refs feed no cell, lead time rounding, clock bound, D338 |
| 37 | devlog:57 | Decision 11 superseded by 44.2: D340 counts only scenarios expected to fail |
| 39, 40 | devlog:59-60 | Decisions 14, 15 superseded by 37.1 (frozen gap ends at the thaw) and 37.2 (refused crossing keeps its time) |
| 42, 43 | devlog:62-63 | Decisions 18 to 30: thaw stamp, D340 rows, "after the freeze" definition, FP cost, Fe window, 32-run final |
| 44 | devlog:64 | Two replay checks fail; live result wins (D303, D339) |
| 45 | devlog:65 | theta 0.00 and 0.01 shaded (D338) |
| 46 | devlog:73 | `history_captured` passes on an empty array at timeline 1 (D328) |
| 47 | devlog:74 | eks-cal-1 for every run; evaluation runs not repeated (correction 17) |
| 48, 50, 54 | devlog:75, :77, :81 | designated leader rules (D330, D334) |
| 49 | devlog:76 | steady-level watch after every run (correction 20) |
| 51, 52 | devlog:78-79 | Stop D rulings D335 to D341 |
| 56 | devlog:83 | correction 31: no bound on a survived ref's crossing; treat detection; refused crossing; act's own cost |
| 59 | devlog:86 | correction 37 (D343 to D346) |
| 60 | devlog:87 | gate abort writes a record Stop D excludes; one gate retry (correction 38) |
| 63 | devlog:90 | correction 44: D340 only from scenarios expected to fail; TPs vs freeze; predictions vs outcomes |

---

## C. Technique 2: black-box acceptance tests

Sources: `docs/checkpoints/p7-context.md:952-968` (Section J), then the reports it cites, then `docs/checkpoints/demo-i1.md` (9 Dec, kind).

- **The 10 Dec EKS check (demo package E1) is not recorded.** No `demo-e1.md`, no 10 Dec evidence folder, no commit since 9 Dec (`git log --since=2026-12-09`). The demo plan lists E1 as planned for 10 Dec (`docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md:640`, :671; :31 "E1 remains").
- **The application repository is not on this machine** (only `fyp-predictive-failover` and its i1 worktree under `~/projects`). Its tests are not listed here.

"Black-box?" = yes only if driven from outside the code (HTTP to the services or control plane API, client-visible behaviour during a failover, Patroni REST) and judged on outputs only. Where one check mixes both, it is split.

| ID | What it checks | Requirement | How it is driven | Black-box? | Preconditions | Input | Expected | Actual (last recorded) | Date | kind or EKS | Evidence path |
|---|---|---|---|---|---|---|---|---|---|---|---|
| AT1 | D133 test 1, steady run: client outcomes and rate (exit check 1), routing check, STABLE (no promotion) | functional | `loadgen-run.sh steady 600` (HTTP load to the services) | yes | reset + gate PASS | 600 s at 50/s, 70/30 | every outcome ack, rate held, no promotion | PASS (EKS: session 4 run L `r-20261128T144942Z-2b42`; latest any: correction 32 run a, kind) | 28 Nov (EKS); 30 Nov (kind) | both | `docs/checkpoints/p6-c.md:175`; p7-context.md:958 |
| AT1b | D133 test 1's DB-side checks: rows by id, money conserved | functional | SQL reads of the database | **no** | as AT1 | as AT1 | rows = acks, sums unchanged | PASS | as AT1 | both | as AT1 |
| AT2 | D133 test 2, switchover run: gap, then acks on the new primary; failures explained; recovered | R2 / functional | `loadgen-run.sh switchover` (HTTP load + Patroni REST switchover) | yes | reset + gate PASS | planned switchover under load | acks resume on new primary | PASS (`r-20261121T181040Z-0e96`) | 21 Nov | EKS (also kind 15 Nov `6eb1`) | `docs/checkpoints/p5-s2-b.md:37`; `p4-s7-c.md:14` |
| AT3 | C3 crash acceptance: failover happened, old member back, envelope within estimate, recovered | R2 | `loadgen-run.sh crash` (freeze-then-kill; client acks; Patroni history) | yes | C3 applied; gate PASS | freeze leader at 120 s, kill +30 s | `ENVELOPE: OK` (22.1 to 23.1 s) | PASS 3 of 3 (e9f0, b602, 7b46), envelope 22.714 to 23.041 s | 24, 25 Nov | EKS | `docs/checkpoints/p5-s3-d.md:79-110` |
| AT3b | C3's data loss: rows by id | functional | SQL | **no** | as AT3 | as AT3 | 0 | 0 in 3 of 3 | 24, 25 Nov | EKS | as AT3 |
| AT4 | P6 check 6: `log` mode leaves the run alone | SR1 | `loadgen-run.sh --cp-arm` + control plane API (`cp-ctl.sh`) | yes | control plane idle, log 1.0 | 600 s steady, armed in log | no act, run unchanged | PASS (`r-20261127T051410Z-3797`) | 27 Nov | kind only | `docs/checkpoints/p6-b.md:64` |
| AT5 | P6 check 8: configuration rules (control plane refuses bad config) | SR1 | control plane HTTP API | yes | idle | config requests | refusals as specified | PASS | 27 Nov | kind only | `p6-b.md:66` |
| AT6 | P6 check 9: forced trigger (act at 0.0) causes a Patroni switchover | SR1 | control plane API + load; Patroni REST observed | yes | idle | act / 0.0 | switchover | PASS under correction 20 (`r-20261127T061631Z-8ef0`) | 27 Nov | kind only | `p6-b.md:67` |
| AT7 | P6 check 11: a slow fault moves the score | SR2/SR3 | NetworkChaos 20 ms + load; score read from control plane output | yes | log mode | 20 ms delay | score rises | PASS (`r-20261127T064310Z-ea83`) | 27 Nov | kind only | `p6-b.md:69` |
| AT8 | P6 check 13: a slow fault triggers an act | SR1 | NetworkChaos 20 ms + load, act/0.4 | yes | act 0.4 | 20 ms delay | act and switchover | PASS (`r-20261127T070610Z-4df2`) | 27 Nov | kind only | `p6-b.md:71` |
| AT9 | P6 check 14: Grafana panels 13 and 14 show score and threshold | SR2/SR3 | dashboard viewed by the user | yes | observability up | the runs above | panels render | PASS (user's screenshot) | 27 Nov | kind only | `p6-b.md:72` |
| AT10 | P6 session 4 runs L, F5, F10, T: client verdicts under steady load, 5 ms and 10 ms delay, and a trigger | functional, SR1 | `eks-run.sh loadgen-run.sh --cp-arm steady` | yes | reset + gate PASS | L 600 s; F5, F10, T 300 s | L, F5, F10 all PASS; T: STABLE, exit 1, exit 4 FAIL as expected | as expected (4 of 4) | 28 Nov | EKS | `docs/checkpoints/p6-c.md:173-178` |
| AT11 | I1 step 4: API blocks while a NetworkChaos exists | functional (demo) | create a NetworkChaos; read demo-control `/api/demo/status` (X1) over HTTP | yes | demo-control installed | staged NetworkChaos selecting nothing | X1 `blocked` with the finding; idle after delete | PASS: blocked 2.4 s after restart; idle 14.3 s after delete | 9 Dec | kind only | `docs/checkpoints/demo-i1.md:90-101` |
| AT12 | I1 step 5: API blocks while the Load Generator runs | functional (demo) | `loadgen start` 60 s; X1 over HTTP; user observed `/send`, `/demo` | yes | as AT11 | probe run | blocked during, idle after | PASS (probe 1); probe 2 without restart: X1 stayed idle (finding A5-1) | 9 Dec | kind only | `demo-i1.md:103-118` |
| AT13 | I1 step 6: public routes answer, no caching | functional (demo) | 10 HTTPS GETs per URL | yes | tunnel up | GET status routes | 200 JSON, `x-vercel-cache: MISS` | PASS (40 of 40 200; no HIT) | 9 Dec | kind only | `demo-i1.md:296-317` |
| AT14 | I1 step 7: four demo runs from the console (both scenarios, both arms) with reports | functional (demo), SR1 | console Start / Inject fault over HTTP (Vercel -> tunnel -> API) | yes | key set; idle | slow-recovers and slow-then-crash, reactive and proactive | outcomes: no_failover (SR reactive), false_failover (SR proactive on kind), failover (STC both) | PASS: 5 completed runs, outcomes as expected; failed 0, 0, 109, 111, 816 | 9 Dec | kind only | `demo-i1.md:120-191` |
| AT15 | I1 step 8: abort and timeout cases (8a to 8f) | functional (demo) | abort POSTs, double Start, fault not pressed in 180 s | yes | runs in each phase | 8 cases | exit 3, `aborted` with message; reset to idle; 409 on double Start | PASS (8 of 8) | 9 Dec | kind only | `demo-i1.md:319-352` |
| AT16 | I1 step 9a: demo key checks | functional (demo) | `GET /api/demo/auth` with made-up and real keys | yes | tunnel up | 5 wrong, 6th, no header, real | 401 x5, 429, 422, then 204 | PASS | 9 Dec | kind only | `demo-i1.md:354-360` |
| AT17 | I1 step 9b: loss and return of contact on pod replacement | functional (demo) | scale demo-control 0 then 1; public X1 polled | yes | as AT16 | two replacements | "Lost contact", then idle | PASS; idle during the gap not specifically confirmed; second poll log unusable | 9 Dec | kind only | `demo-i1.md:362-372` |
| NB1 | I1 steps 0 to 2: pins, install, self-check | - | helm, `demo-control self-check` | no | - | - | - | PASS (step 2: one expectation not observable) | 9 Dec | kind | `demo-i1.md:35-89` |
| NB2 | I1 step 3: RBAC of demo-control | - | `rbac-check-demo.sh` (`kubectl auth can-i`) | no | - | - | - | PASS (76 rows) | 9 Dec | kind | `demo-i1.md:38` |
| NB3 | I1 step 10: end state after `tunnel-down.sh` | - | reads of releases, Secrets, X1 | no | - | - | - | PASS | 9 Dec | kind | `demo-i1.md:374-384` |
| NB4 | P6 checks 4, 5, 7, 10, 12, 15 (setup, placement, placeholders, evidence format, end state) | - | scripts and file reads | no | - | - | - | PASS | 27 Nov | kind | `p6-b.md:62-73` |
| NB5 | `infra/control-plane/tests`, `infra/loadgen/tests`, `infra/analysis/tests` (pytest) | - | unit tests importing modules | no | - | - | - | 56 / 37 passed at P6 Stop 1; analysis 134 passed on 11 Dec | various | offline | p7-context.md:963-964; A.3 |
| NB6 | `infra/scripts/tests/*/run.sh` (21 bash suites, fake kubectl) | - | script self-tests | no | - | - | - | "All 19 suites pass" at P6 Stop 1; 2 added later | 26 Nov+ | offline | p7-context.md:965 |
| NB7 | Infra smoke: `eks-smoke.sh`, `wallet-check.sh` (writes, then reads the row back via the DB), `routing-check.sh` (psql through HAProxy, reads `pg_is_in_recovery()`), `check-eks-values.sh` (offline render), `node-clock-check.sh` (chrony state) | - | in-cluster probes and offline checks | no | - | - | - | every step PASS in session 4 bootstrap; `CHECK-EKS-VALUES: PASS` at `452f035` | 28 Nov | EKS | p7-context.md:966 |

Summary:
- **Black-box cases: 17** (AT1 to AT17; AT1b and AT3b are their DB-side parts and are not black-box).
- **Passed at their last run: 17 of 17.** Notes: AT10's run T "FAIL"s are the expected verdicts under a trigger; AT12's second probe exposed finding A5-1 (X1 stayed idle while an evaluation run ran) but was not an expected-block case; AT17's idle-during-the-gap was not specifically confirmed.
- **Never run on EKS: 12** - AT4 to AT9 (P6 kind acceptance; the EKS session 4 runs, AT10, cover steady, delay and trigger, not the same checks), and AT11 to AT17 (I1, kind; E1 on EKS is not recorded). Run on EKS: AT1, AT2, AT3, AT10 (4).

---

## D. The exploratory IO block

1. **Gate 2 did not run.** It stopped at its offline stop rule 48.3 on 7 Dec 2026: **`GATE2 NO-GO`**, "the arm64 chaos-daemon image has no aarch64 toda (its /usr/local/bin/toda is x86-64)" (`docs/checkpoints/p7-io-gate2.md:1`, :17-25). 48.4 to 48.10 were not run; nothing was built; no IO session, no size ladder, no references, no crossings; `p7-io-prediction.md` was not written, so no prediction exists (p7-io-gate2.md:12-14, :224-236). The block was **closed on 7 Dec** by correction 49 (`db2e027`; p7-io-gate2.md addendum A.2; brief:1103).
2. **Last recorded state, gate 1** (`docs/checkpoints/p7-io-gate1.md`, commit `236bebf`, 5 Dec 2026, **kind only**, n = 1, run `r-20261205T060338Z-ed89`):
   - **GATE 1 PASS** (p7-io-gate1.md:7): IOChaos `latency` 5 ms, all methods, 60 s on patroni-1's `/home/postgres/pgdata`; injected 0.33 s after `create`; lasted 59.3 s (monotonic) (:237-249, :273-288).
   - No member restarted, timeline unchanged; data loss 0, ROWS BY ID PASS (9,885 ids), STABLE PASS (:8-10, :350-356).
   - `write_mean` raw median 0.0103 s before, **3.627 s** during (max 3.865); `repl_lag` unchanged (0.0019 to 0.0021 s medians) (:313-318).
   - Score exactly 0.5000 from seq 25 to 41 under `kind-placeholder-3` (:326-330).
   - **646 failed transfers** during the fault, all 503 `UPSTREAM_UNAVAILABLE` (timeouts, no disk error); 2,150 sent, 1,504 acked during (:333-348; :338).
   - Kind timings are not measurements (D59) (:16).
   - Gate 2's other offline findings: AL2023 `CONFIG_FUSE_FS=m` (rule not met); transfers run at about 35/s, not 50 (50/s is all requests); PgBouncer `wallet_rw` pool estimated demand about 11.2 at 113 ms and 50 transfers/s vs pool 10 (p7-io-gate2.md:3-6, :17-25, A.3).

---

## E. Facts the write-up must not get wrong

**Easy to misread**
1. "50/s" is all requests at 70/30; transfers are about 35/s (p7-io-gate2.md A.3; scenario files `rate_per_s 50`, `mix 70/30`).
2. `freeze:49` says the designated leader is patroni-0 (D309); every evaluation run used patroni-1 (s6, s8) or patroni-2 (s7, s9), all us-east-1b (D330, D334; p7-d.md:926-988).
3. The FP rate's denominator is the 10 survived references (slow-recovers + blip), the TP rate's the 10 failed references (slow-then-crash + crash). Live runs feed no cell; they feed replay checks and D340 only (p7-d.md:435, :580).
4. Lead time = detection (lock line) - crossing (D336), not injection to crossing; it is rounded to the second, unrounded beside it (p7-d.md:438-444).
5. The 3.452 s promotion - act belongs to s7 run 6 (`90b8`), the false positive, not a D340 point (pack:113).
6. The D340 0.50 point (`9132`, 3.065 s, n 1) has a failed replay check (D339, p7-d.md:701).
7. At 0.25 every survived reference is an FP (10/10); the FP rate is 1.000 for every theta below 0.50 (p7-d.md:586-635).
8. Crash is FN at every live theta. Its TPs at theta 0.00 to 0.23 all come after the freeze, which is its injection; theta 0.00 and 0.01 are shaded (D338) (p7-d.md:747-763, :422).
9. The 0.50 cliff is a property of the weights: write_mean scaled at 1.0 alone gives 0.5000; blips reach it during the 8 s freeze (pack:59).
10. "Data loss 0" means acknowledged-and-absent = 0; item 140 (present but never acknowledged) is a separate 0 (pack:26-27).
11. Two plot counts appear in p7-d.md: "28 plots at interim 4" (:90) is the old count; the final is 32 run plots + 2 (:353; 34 files).
12. p7-d.md:129 ("across the 8 counted references") is interim 1 wording; the final D338 is over 20 references (:422).
13. Test counts: p7-d.md:84 says 103 (interim 4), :357 says 107 (final); HEAD gives 134 (ghost tests added after the pack).
14. C3's MTTR (20.688 to 21.012 s, n 3, phase 5) and the sweep's crash reference MTTR (20.632 s, 20.151 to 21.188, n 5, 1 to 3 Dec) are different measurements on different clusters; the sweep's range is wider than C3's.
15. The calibration's b, floor and range lo rest only on runs labelled `discarded` (Cal-S1, Cal-S2), counted by the user's ruling (D327).
16. Each run's `gate.txt` 1.5 line on EKS reads "(a kind timing, not a measurement)" (e.g. 421c); it is a fixed label in the gate's output text, not a statement that the run was on kind.

**Figures resting on n of 3 or less**
- Proactive MTTR / disruption at 0.25: n 3; at 0.50: n 1; at 0.75: n 0 (B.3.6).
- Lead time at 0.50: n 2; at 0.75: n 1 (B.3.5).
- TP at 0.75: 1 (e7b7 only); TP at 0.50: 2.
- FP act cost: n 1 (`90b8`). Post-detection acts: n 2.
- Live runs per cell: slow-recovers n 1 at each theta; slow-then-crash n 3 at each theta.
- Replay check failures: 2 (each n 1).
- C3 baseline: n 3. IO gate 1: n 1, kind.
- Every per-run figure is n = 1 (pack:10).

**Pack against the registers' wording (items 140 to 151)**
- The registers are not in the repository, so their wording cannot be compared here. The pack cites only item 140 (pack:27), with "Rows present but never acknowledged", matching the brief's use (`CC_Brief_P7_Experiment.md:566`). Items 141 to 151 do not appear in the pack; the subjects this extract assigns to 141, 142, 144 and 149 come from the request, not from a repository text.
