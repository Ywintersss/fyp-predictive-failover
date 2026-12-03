# P7 Stop D: replay, classification, reports and plots (final, 32 runs, sessions 6 to 9)

Date: 1 Dec 2026 (UTC); interim 3 on 2 Dec 2026; interim 4 on 3 Dec 2026 (correction 37, `fd6e0e2`); **final on 3 Dec 2026 (correction 44, `dc91acf`)**, after EKS session 9. Brief `docs/briefs/CC_Brief_P7_Experiment.md` Section 5 and corrections 22 and 23 (`c2848d3`), with rulings D335 to D337; interim 2 applies correction 24 (`860a4e2`), rulings D338 to D341. Offline: no EKS session was running. `git worktree list` at the start: one worktree, `/home/shawn/projects/fyp-predictive-failover c2848d3 [main]`.

**Final status.** This covers EKS sessions 6, 7, 8 and 9: **32 runs** (11 + 7 + 10 + 4): the committed 25, session 8's stretch runs 8 to 10 and session 9's stretch runs 11 to 14. Session 8's run 11 is not a run (no start line, no load, no fault; it has no matrix line) and is in no count. Every figure is EKS, n = 1 per run. The counts are small: **10 failed and 10 survived references (5 per scenario), and 12 live runs**. Read every rate with its n. Nothing is excluded, and validity passes in all 32 runs.

**Final (correction 44).** The interim 4 outputs were backed up first (44.1, Section 8). Then:
- **44.2:** D340's points come only from live acts before the freeze in a scenario expected to fail. Session 7's run 6 (`slow-recovers treat 0.25`) is out of D340 and in a new FP-costs table beside the survived references' own costs. D340 at 0.25 on slow-then-crash: **n = 3** with session 9's run 2 (n = 2 over sessions 6 to 8).
- **44.3:** the TPs against the freeze are given for both failing scenarios, per live θ and over the whole grid. Crash has no TP at a live θ; its TPs at θ 0.00 to 0.23 all come after the freeze, which is its injection.
- **44.4:** Section 5b quotes `p7-freeze.md` Section 5's predictions word for word and sets them against sessions 6 to 9.
- **44.5:** Section 9 is regenerated over the 32 runs. Section 6 lists every decision taken alone across Stop D (1 to 30). `stop_d_checks.py` adds 8 checks over sessions 6 to 9, all pass.
- **Session 9 changes two replay checks.** Its slow-then-crash reference (`e840`) crossed 0.25 only. At 0.50 the references are now 2 of 5 crossed, so the three live 0.50 checks are judged against a majority: s6 run 5 and s7 run 7 pass; **s8 run 9 fails** (it crossed before the freeze, the majority did not) and is listed under D339. At 0.75, 1 of 5: s8 run 7 still fails, session 9's run 4 (no act) passes.

**Interim 4 (correction 37).** Two rulings are coded and the report is re-run over sessions 6 to 8 (new Section 5a):
- **37.1:** D344's frozen gap ends at the earlier of the thaw and the reactive promotion. It changes nothing in the 28 runs (no blip treat run).
- **37.2:** a gate-refused crossing is timed at the first `skip_gate` line (D345) even when the run acts later, with the later act beside it. No live run in sessions 6 to 8 has a `skip_gate` line.
- **37.4:** the new tables are in Section 9: n per scenario and arm, every replay check with each reference's crossing, D340's points, and the TPs against the freeze. Section 5a covers session 8's run 7.
- The user's counts are confirmed. At 0.75 on `slow-then-crash`, 1 of 4 references crossed, so run 7's check fails (D339). At 0.50 the references split 2 and 2, so all three live checks are "no majority" (D337).

**Interim 3 (correction 31, `446e1ee`).** Section 4's three open items are now ruled:
- **31.1:** plan 3.3 stands, with no upper bound. A crossing after inj + 83.041 s keeps its flag, and every flagged crossing is listed. There are none in sessions 6 and 7 (nor in session 8).
- **31.2:** an act causes the first promotion within 15 s after it, unless the act came after the freeze and before the reactive promotion. A treat run's detection is D301 on the first promotion its act did not cause. With no such promotion, the run shows "no reactive detection".
- **31.3:** a gate-refused crossing is "crossed, refused" for the replay check, with no MTTR or disruption. There are none in sessions 6 and 7.
- **31.4:** the post-detection acts table shows each act's own cost.

New Section 5 reports session 6's runs 5 and 11 and session 7's run 7 under 31.2, and gives the act costs. Correction 30 is in the brief (`ae620f1`), and p7-s7.md 10.3 is amended (31.5, `9b99a3b`).

**Interim 2 (correction 24).** D338 shades every θ at or below the highest pre-injection score. D339 keeps the replay's counts and lists failed checks beside the matrix. D340 reports proactive MTTR only where a live run acted before the freeze. D341 ends a slow-recovers fault at injection + the scheduled duration. 24.5 puts action_result beside the history rows. Sections 2, 4, 5, 6 and 8 are updated; Sections 1 and 3 are unchanged.

**Not changed:** the control plane, the services, `eks-cal-1`, the tag `p7-score-freeze`, and `p7-freeze.md` Sections 1 and 2. Plan Section 3's definitions are implemented as written. The points where one seems to need a change are listed in Section 4 and left unchanged.

## 1. The control plane's 15 s confirm window (correction 23.1)

Read-only. Paths are under `infra/control-plane/fyp_control_plane/`.

1. **What starts it.** After an accepted or failed send, `_act` starts `_confirm` as a task (`loop.py:217`). It runs `Patroni.confirm(old_leader, sent_mono)` (`patroni.py:198-219`) whatever the send gave, so a timed-out send's outcome is still read.
2. **The loop.**
   - Every `CONFIRM_POLL_S` = 1 s (`settings.py:27`), it sleeps and then reads /cluster with `read_cluster` (2 s budget, members in order).
   - If the view's leader is not None and differs from the old leader, it returns **`switched`** with the new leader and timeline (`patroni.py:210-212`).
   - It stops once 15 s have passed since the send (`CONFIRM_WINDOW_S`, `settings.py:28`; `patroni.py:213-214`).
   - A view with no leader (a leaderless moment) does not count as a change.
3. **When the window expires:**
   - **If the last /cluster read still shows a `scheduled_switchover`,** it calls `Patroni.cancel()`. That sends **`DELETE /switchover`** to the first member that answers, in configured order, with a 2 s timeout per member (`patroni.py:187-196`; `CLUSTER_MEMBER_S * 2`). The result is **`cancelled`**, with the cancel's member, HTTP status and body in `action.cancel` (`patroni.py:215-217`).
   - **Otherwise** the result is **`no_change`**, with the last leader and timeline seen (`patroni.py:218-219`).
   - **If `confirm` raises,** the result is `no_change` with the error in `cluster_body` (`loop.py:222-225`).
   - In every case one **`action_result`** line is written, with `ref_seq` = the act's seq, `result`, `new_leader`, `timeline`, `cluster_body`, the old `leader`, and `action = {confirm_reads, confirm_wall_ns, cancel}` (`loop.py:226-231`). The count `actions[result]` is incremented (`loop.py:226`).
4. **The latch.**
   - It is set **before** the send (`loop.py:204-205`).
   - It is never cleared by `_confirm`, by a cancel, or by a failed send (`send_failed` is only counted, `loop.py:210-211`).
   - The only place it is cleared is `arm()` (`loop.py:99`).
   - So after `cancelled`, `no_change` or `send_failed`, every later crossing in the same run is `skip_latched` (`loop.py:187-188`): **one act per run**.
   - `disarm()` waits for the confirm task, so its `action_result` belongs to the run (`loop.py:106-107`).
5. **A cancel after the new leader has already deleted the key.**
   - The window only cancels when its *last* read still showed `scheduled_switchover`. A key deleted by the new leader is deleted on taking the lock (Patroni 4.1.5 `ha.py:1785-1786`), and the new leader then shows in /cluster. So within the window the confirm normally sees the new leader first and records `switched`.
   - The race is the gap of up to about 1 s between the last read and the cancel. If the key goes in that gap:
     - Patroni's `DELETE /switchover` finds no scheduled failover and answers **404 "no switchover is scheduled"** (`api.py:1042-1061`).
     - The control plane still records **`cancelled`**, with `action.cancel.http_status` 404 (`patroni.py:215-217` does not look at the status).
     - The latch stays set.
     - The switchover that did happen (or the reactive failover) is then visible only in the history row and the next runs' /cluster. That is why every report reads the promotion from `patronictl history` (rule 6.1), never from `action_result`.
   - The other way round, if a reactive failover promotes a member during the window, `confirm` records **`switched`** even though the control plane's key did not cause it. `switched` means "the leader changed within 15 s", not "our switchover ran".

## 2. What was built (corrections 23.2 to 23.7)

New files are under `infra/analysis/`. Nothing outside it changed apart from this report and the brief's Section 10.

| File | Does |
|---|---|
| `fyp_analysis/replay.py` | Rescoring (`fyp_control_plane.score`, the run's own set), the first staleness-gated crossing at or after injection and before a failed reference's detection, over the grid 0.00 to 1.00 in 0.01 steps. Anchor-placed lines are skipped and listed (rule 6.2). |
| `fyp_analysis/dataset.py` | Loads every evaluation run named in `docs/evidence/matrix/<session>.jsonl` through `cli.analyse()`. Also keeps the trace, freeze, thaw and kill stamps, acts and action_results, history rows, row-id result (item 140), failed transfers by code, steady medians (raw and client-side) and target. Also reads the db nodes' clock offsets. |
| `fyp_analysis/classify.py` | Figure 3.2's cells; D335 live acts; the replay check with D337's ties; the post-detection acts table, with what the history rows show and the DELETE's status (24.5); validation proportion; the live-wins list. |
| `fyp_analysis/metrics.py` (added to) | `lead_time` (D336 unchanged: detection − crossing, TP only, to the second, with the clock bound); `crossing_minus_freeze`; `fault_end` (blip: thaw; slow-recovers: injection + the scheduled duration, D341, no per-row flag). |
| `fyp_analysis/outcome.py` (one field) | A treat run keeps its D301 detection as `detection_if_read_as_reference`, for D335. Nothing else changed. |
| `fyp_analysis/report.py` | Brief 5.4's tables plus correction 23.5's sections, as JSON and Markdown. Correction 24 adds: D338's pre-fault maximum and shading; D339's failed checks beside each matrix; D340's proactive MTTR ("not measured, n = 0" elsewhere, nothing imputed); D341's one override line. |
| `fyp_analysis/outcome.py` (interim 3) | `treat_detection()`: correction 31.2's rule, pure, kept as `treat_detection` on a treat run's outcome; `d301_detection()`: D301's lock-line choice for one promotion, taken out of `decide()` unchanged. |
| `fyp_analysis/classify.py`, `metrics.py`, `report.py` (interim 3) | 31.2's detection in the live cell; 31.3's "crossed, refused"; `metrics.act_cost()` for 31.4 (fault_timing.compute() unchanged, anchored at the act and ended at the promotion it caused); the treat-detection table, the flagged-crossing list (31.1) and the act-cost table. |
| `fyp_analysis/plots.py` | D257's per-run plots (four panels on one t_s axis, no second y-scale; act marks ▲ before detection, ✕ after). `rates.png`: the replay's FP and TP rates over the full grid, with D338's shading. `tradeoff.png`: FP rate against proactive MTTR at D340's points only (D340: separate figures). |
| `fyp_analysis/cli.py` (added to) | `fyp-analysis matrix | pair | plot --session S...` (plan 5.1). |
| `tests/test_stop_d.py` | 47 tests (10 added for correction 31: five pure 31.2 cases, a refused crossing, the flagged-crossing list, session 6's runs 5 and 11, and session 7's run 7 and the act costs over docs/evidence; 5 added for correction 24: D338, D339, D340, D341, 24.5, over docs/evidence): synthetic (every cell, a stale-gated crossing, a crossing after detection, anchor, θ 0.00, D335's three cases, D337's tie, the check's window and majority, lead time, fault end); session 6 fixtures (correction 23.7); docs/evidence (the kind replay sanity check; plots on one kind and one EKS folder). |
| `tests/fixtures/s6/*.json`, `tests/fixtures/make_stop_d_fixtures.py` | Session 6's 11 runs cut to their trimmed control plane lines and run facts (about 30 KB each, 356 KB in all). Interim 3 rebuilt them to add `treat_detection`. Only the three treat runs changed: that field, plus run 11's `detection` (now None, "no reactive detection"). |
| `fyp_analysis/outcome.py`, `classify.py`, `report.py`, `dataset.py` (interim 4) | 37.1: `treat_detection(..., thaw_t_s)`, with the thaw from the issuer's `thaw_before` stamp. 37.2: `classify.live` times a refused crossing at the first `skip_gate` line and keeps `later_act`. 37.3 and 37.4: `report()` adds `counts`, `not_runs`, `replay_checks`, `d340_points` and `tp_vs_freeze`, with their Markdown sections. 38.1: `dataset.is_not_a_run` / `not_runs` (a matrix line with no run_id, or a gate-abort status, is counted nowhere). |
| `scripts/stop_d_checks.py` | The full checks over docs/evidence (correction 23.7), through the whole pipeline. Interim 4 adds 7 checks over sessions 6 to 8 against p7-s8.md. |
| `pyproject.toml` | ruff: E501 ignored in `report.py` only (Markdown table rows). No dependency changed; `uv.lock` unchanged. |

**Tests:** `uv run --frozen pytest`: **103 passed** (52 Stop A + 51 Stop D; interim 4 adds three tests for 37.1 and 37.2, and 38.1 adds one for abort records). `ruff check` clean, `ruff format` applied.

**Outputs, all in `docs/evidence/p7/stop-d/` (git-ignored, like all evidence):**
- `p7-d-tables.md` (the tables below);
- `p7-d-report.json`;
- `stop-d-checks.txt`;
- `plots/<run_id>-<scenario>-<arm>.png` (28 plots at interim 4; a treat run's plot marks its reactive detection under 31.2 and the promotion its act caused);
- `plots/rates.png`;
- `plots/tradeoff.png`.

**Backup (24.6), of interim 2's outputs:** copied to `D:\Projects\FYP\Backup\stop-d-20261201\`. That is 16 files, 1,766,829 bytes, with a sha256 manifest inside (`MANIFEST.sha256`) and beside it (`stop-d-20261201.sha256`). Re-hashing the copy: 0 mismatches.

## 3. Correction 23.7: what p7-s6.md implies, against the code

`scripts/stop_d_checks.py` over docs/evidence: **6 PASS, 1 DIFFERS (documented)** on session 6. Interim 3 adds 6 checks of correction 31 over sessions 6 and 7, all PASS (Section 5). Interim 4 adds 7 checks of correction 37 over sessions 6 to 8, against p7-s8.md, all PASS (Section 5a). The table below is session 6 alone, as 23.7 asked. With session 7's references added, runs 5 and 6's checks at 0.50 have a majority and pass (Section 8).

| Expectation | Code | Verdict |
|---|---|---|
| Recomputed scores equal the logged (Stop A: exact) | 667 lines in 11 runs, 0 mismatches | PASS |
| Run 11 at 0.25: crossed at inj + 17.570 s, inside [10.9, 24.5] s, passes | act at inj + 17.570 s; refs run 2 TP +15.863 s, run 7 TP +19.508 s; window [10.863, 24.508] s | PASS |
| Run 5 at 0.50: act after detection, not crossed; run 2 FN, run 7 TP (+44.515 s); no majority | act +3.632 s after its detection (lock line t_s 191.959), not crossed, in the post-detection table; run 2 FN, run 7 TP +44.515 s; no majority | PASS |
| Run 6 at 0.50: run 1 FP (+65.894 s), run 10 TN, live not crossed; no majority | as expected | PASS |
| Run 7 at 0.75: TP, crossing − freeze +4.51 s, lead time about 18 s | +4.511 s; lead time **18 s** (17.924 s unrounded; clock bound 1.8 µs) | PASS |
| Runs 3 and 9: FN at every θ | FN at every θ from **0.01 to 1.00**; **TP at θ 0.00** | **DIFFERS** |
| Runs 4 and 8 at 0.50: FP, crossing − thaw about +3.3 s | +3.263 s and +3.277 s | PASS |

**Which is right for runs 3 and 9 at θ 0.00: the code, by the definition as written.**
- Plan 3.3 item 1 and D261 cross at `score >= θ`. At θ 0.00 every scored, non-stale evaluation crosses.
- Run 3's one scored evaluation between injection and detection (t_s 137.172, score 0.00007) and run 9's (t_s 138.674, score 0.0) both satisfy `score >= 0.00`.
- From 0.01 up, both are FN, as p7-s6.md says. The statement "FN at every θ" holds for every θ that can be told apart from the steady score.
- The tests assert what the code gives (`test_s6_crash_fn_above_zero`), with this reason. Neither side was bent.
- The point is listed in Section 4 item 1, because θ 0.00 also exposes a gap in the definition.

**Kind replay sanity check (plan 5.2 item 7):**
- Check 11, rescored under `kind-placeholder-2`, replays at 0.4 to a crossing at inj + **13.716 s** (score 0.679).
- Check 13's live act came at inj + **14.920 s**, inside the ±5 s widening.
- Both injections are the laptop's `apply_after` (no watcher, no event), so this is n = 1 with kind timings: it tests the code path only.
- Check 11 was logged under `kind-placeholder-1`, so 32 of its lines differ from the logged score after rescoring. That is expected.

## 4. Plan Section 3 points (interim 1), and the rulings (correction 24)

Ruled and applied:

- **Item 1, θ at or below the steady score: D338.**
  - The definition is unchanged.
  - The highest non-stale, near-placed score before injection across the 8 counted references is **0.010892**: run 7 (`e7b7`), seq 9, 80.5 s before its injection.
  - θ 0.00 and 0.01 are shaded "would act before the fault" in the curve, the figures and the tables. No operating-point claim is made there.
  - Listed once under analysis overrides.
- **Item 3, "the live result wins": D339.**
  - The confusion matrix keeps the replay's counts (D303).
  - Each failed check is listed beside its matrix with the live cell, the replayed cells and the reason. There are none in session 6.
  - Ties stay "no majority" (D337). They are listed under overrides, not as disagreements.
- **Item 4, treatment-arm MTTR: D340.**
  - Proactive MTTR is reported only at a live threshold where a live run acted before the freeze, with n. That is θ 0.25 only: run 11, 2.102 s, n 1.
  - Elsewhere it reads "not measured, n = 0". Nothing is imputed.
  - The FP-rate-against-MTTR figure (`tradeoff.png`) plots only that point. The replay's rates over the full grid are a separate figure (`rates.png`).
- **Item 6, the netem-gone stamp: D341.**
  - A slow-recovers fault ends at injection + the scheduled duration.
  - This is listed once under analysis overrides, with its precision: the injection-to-event gaps, `ee8a` +0.442 s and `977d` +0.880 s. There is no per-row flag.

Ruled in correction 31 and applied (interim 3):

- **Item 2: 31.1.**
  - Plan 3.3 stands as written, with no new bound.
  - The flag past inj + 83.041 s is kept, and every flagged crossing is listed in Section 8 ("Crossings after the 83.041 s window"), one line per reference and crossing, with the θ range.
  - Sessions 6 and 7 have none. The latest FP crossing is still session 6's run 1 at 0.50, inj + 65.894 s.
- **Item 5: 31.2.** Section 5 has the rule, its code, and session 6's runs 5 and 11 and session 7's run 7.
- **Item 7: 31.3.**
  - With no counted act, a live run's first near-placed `skip_gate` line before its detection makes it "crossed, refused" for the replay check, timed at that line.
  - It has no MTTR or disruption: D340's proactive arm counts acts only.
  - It is listed under overrides with the refusing gate.
  - Sessions 6 and 7 have no `skip_gate` line at all.

The interim 1 wording of all seven items is kept below for the record.

### Interim 1 wording

1. **θ at or below the steady score.** The replay looks only at or after injection. A live arm at θ 0.00 would cross on its first armed evaluation, before any fault, because steady scores are 0 to 0.0014 (`eks-cal-1`'s range lo). So the replayed cells at θ 0.00 (and at any θ at or below the steady 99th percentile) do not describe what a live arm would do: every reference is TP or FP there. The curve shows θ 0.00 as computed. It needs a ruling, for example starting the grid above range lo, or replaying from the arm.
2. **No upper bound for a survived reference's crossing.** Plan 3.3 writes "the first evaluation at or after injection" with no end, and D254's 83.041 s window bounds only the outcome. The code keeps any later crossing and flags it if it falls after inj + 83.041 s. None did in session 6: the latest FP crossing was run 1 at 0.50, inj + 65.894 s.
3. **"The live result wins for that scenario and θ"** does not say what changes in the confusion matrix. The code keeps the replayed cells and lists every disagreement (with the ties, whose live result also "stands" under D337). Session 6 has no disagreement: 1 check passes, 2 are ties.
4. **Treatment-arm MTTR at θ.** Plan 3.3 gives a TP its MTTR from "live runs only", and an FN the reference's own MTTR. It does not say what a TP gets when no live run at that θ and scenario crossed before its detection (θ 0.50 and 0.75 in session 6). The report counts those apart ("TP with no live MTTR") and gives the treatment MTTR over the known ones, with n.
5. **The live run's "own detection" (D335)** is D301 applied to the treat run: the first promotion of another member in the window and its lock line. When the act's own switchover is that first promotion (run 11), the act always precedes it, so the act counts. That is D335 as ruled, but in a treat run "detection" is the act's promotion, not a reactive one.
6. **The netem-gone stamp (23.4)** does not exist in any harness file. The watcher exits at netem-seen; Chaos Mesh removes the delay itself at the object's duration without a stamp; and the delete's `gone=yes` comes after the run. So every slow-recovers FP uses injection + duration (rule 6.3), flagged.
7. **A gate-refused crossing in a live run** (`skip_gate`) is reported against the replay (plan 3.3) but has no cell of its own. None occurred in session 6.

## 5. Correction 31.2 and 31.4: the treat runs' detection and each act's own cost

**The rule as coded** (`outcome.treat_detection`):
- The candidate promotions are D301's: history rows in [injection, injection + 83.041 s] that name a member other than the leader at injection.
- The act causes the first of them in (act, act + 15 s]. The exception: if the act came after `freeze_before` and no promotion lies in [freeze, act), it causes nothing, because a frozen leader can't run a scheduled switchover.
- The run's detection is D301 on the first promotion the act did not cause. That is the promoted member's lock line, at most 5 s after its row, else the row itself, flagged.
- With no such promotion, the run shows **"no reactive detection"**. D335 then has nothing to come after, and the act counts.

**The three runs 31.2 names:**

| Run | θ | Promotions in the window (t_s, TL → member) | The act (t_s) | Caused by the act | Detection under 31.2 | Live cell (D335) | Before 31.2 |
|---|---|---|---|---|---|---|---|
| Session 6 run 5 (`8f44`) | 0.50 | 191.984 TL 6 → patroni-2; 199.031 TL 7 → patroni-0 | 195.591 | TL 7 → patroni-0, act + 3.440 s | **lock line t_s 191.958, patroni-2** (the reactive promotion) | act 3.632 s after detection: **not crossed**, post-detection table | the same: the first promotion was already the reactive one |
| Session 6 run 11 (`421c`) | 0.25 | 146.393 TL 13 → patroni-2 | 142.847 | TL 13 → patroni-2, act + 3.546 s | **no reactive detection** | act counts: **crossed** at inj + 17.570 s; check passes | detection was the act's own promotion's lock line. The act preceded it, so the cell is unchanged; only the label changes. |
| Session 7 run 7 (`7bab`) | 0.50 | 199.063 TL 10 → patroni-0; 207.403 TL 11 → patroni-1 | 204.002 | TL 11 → patroni-1, act + 3.401 s | **lock line t_s 198.952, patroni-0** (the reactive promotion) | act 5.050 s after detection (4.939 s after the row): **not crossed**, post-detection table | the same |

Under 31.2, the other three treat runs give:
- Session 6 run 6 (`cd51`, slow-recovers 0.50): no act and no promotion, so no reactive detection; not crossed.
- Session 7 run 1 (`a83a`, slow-then-crash 0.75): no act. Its detection is the reactive lock line, t_s 197.299, patroni-1. Not crossed.
- Session 7 run 6 (`90b8`, slow-recovers 0.25): the act caused TL 8 → patroni-1 3.452 s later. No reactive detection. Crossed at inj + 21.344 s; the check passes.

**31.2 changes no cell in sessions 6 and 7.** It changes the detection label for the three runs whose act caused the run's only promotion (s6 runs 6 and 11, s7 run 6). No run has an act inside the frozen gap. Session 7's run 7 came closest: its act was after the freeze, but also after the reactive promotion, so it caused TL 11.

**31.4: each act's own cost** (`metrics.act_cost`):
- The recovery is the wrapped end point for the promotion the act caused: the done time of the first transfer ack sent after that promotion's history row.
- The failed transfers are those sent in [act, recovery]. Requests cancelled at run end are excluded, as everywhere.
- The disruption window is fault_timing.compute() unchanged. It runs from the last ack done before the first failed transfer sent at or after the act, to the recovery.

| Run | θ | Act t_s | Promotion it caused | Recovery (t_s) | Failed transfers sent act → recovery | That promotion's disruption window | Run's reactive MTTR | Run's reactive disruption (its recovery t_s) |
|---|---|---|---|---|---|---|---|---|
| Session 6 run 5 (`8f44`) | 0.50 | 195.591 | 199.031 TL 7 → patroni-0 (act + 3.440 s) | 200.803 | **104** (503 UPSTREAM_UNAVAILABLE × 104) | **3.167 s** (t_s 197.636 to 200.803) | 19.334 s | 22.852 s (192.944) |
| Session 7 run 7 (`7bab`) | 0.50 | 204.002 | 207.403 TL 11 → patroni-1 (act + 3.401 s) | 209.168 | **98** (503 UPSTREAM_UNAVAILABLE × 98) | **3.131 s** (t_s 206.037 to 209.168) | 19.290 s | 23.144 s (200.056) |

- In both runs the reactive outage had recovered before the act (192.944 < 195.591; 200.056 < 204.002), so the two windows do not overlap.
- Each act added a second outage of about 3.1 to 3.2 s and about 100 failed transfers, all 503 UPSTREAM_UNAVAILABLE. That is about the size of session 7's run 6 false positive (3.188 s, 107).
- The run's whole failed-transfer count (session 6 run 5: 873; session 7 run 7: 889) includes both outages. It stays in the post-detection table beside the reactive figures.

## 5a. Interim 4 (correction 37): the two rulings, and sessions 6 to 8

**37.1 (D344 amended): the frozen gap ends at the thaw.**
- In `outcome.treat_detection`, an act causes nothing if it comes after `freeze_before` and before the earlier of the thaw and the reactive promotion. The thaw is the issuer's `thaw_before`; only `blip` has one. Otherwise the act causes the first promotion in (act, act + 15 s], as before. Its cause then reads "act after the thaw (37.1): …" when it came after a thaw.
- Two tests, both `blip`-shaped (freeze at injection 120.0, thaw at 128.0, no reactive promotion):
  - an act at 131.0 (after the thaw) causes the promotion at 134.5, so the run has no reactive detection. Without the thaw, the same act would fall in the gap;
  - an act at 124.0 (inside the freeze) causes nothing, so the promotion at 130.2 is the run's detection (its lock line).
- **Effect on the 28 runs: none.** There is no `blip` treat run. Re-running sessions 6 and 7 on the new code gives interim 3's report unchanged in every per-θ cell, check and live run, and in every 31.2 row; only the new keys are added.

**37.2 (D345): a refused crossing keeps its time when the run acts later.**
- In `classify.live`, a run's first near-placed `skip_gate` line before detection makes it "crossed, refused", timed at that line, even when an act follows. The later act goes beside it as `later_act`: seq, time from injection and from the freeze, `action_result`, HTTP status, and whether it came after detection. An act after detection still goes in the post-detection table. A `skip_gate` after the first act is not the first crossing, so the act keeps its time.
- One test covers three cases: refusal then an act before detection; refusal then an act after detection; act then refusal. The replay check uses the refusal's time (inj + 30.0 s, not the act's 40.0 s).
- **Effect: none.** No live run in sessions 6 to 8 has a `skip_gate` line.

**37.3: what is counted.**
- 28 runs: 18 references and 10 live runs. n per scenario and arm is the first table in Section 9.
  - References: slow-then-crash 4, crash 5, slow-recovers 5, blip 4.
  - Live, slow-then-crash: 0.25 ×2, 0.50 ×3, 0.75 ×2.
  - Live, slow-recovers: 0.25, 0.50 and 0.75, one each.
- Nothing is excluded, and validity passes in all 28.
- Session 8's run 11 has no matrix line: the gate abort exited 127 before writing one (p7-s8.md Section 7). It is in no count. Under correction 38.1, an abort now writes a line with run_id null, and `dataset.is_not_a_run` leaves such lines out of every count. The report lists them; there are none in these three matrix files.

**37.4.4: session 8's run 7 (`4332`, slow-then-crash treat 0.75) under D344 as amended.**

| | |
|---|---|
| The act | seq 35, t_s 174.711: **inj + 48.694 s, freeze + 3.691 s**, score 0.7517 |
| What it caused | **Nothing.** It came after `freeze_before` (t_s 171.019) and before the reactive promotion. slow-then-crash has no thaw (the kill came at t_s 201.025, freeze + 30.0 s), so the gap ended at the promotion: history row t_s 193.346, TL 8 → patroni-2 |
| Detection | D301 on that promotion: **lock line t_s 193.327, patroni-2** (act − detection −18.617 s) |
| Crossing | **crossed at inj + 48.694 s** (D335: between the freeze and detection) |
| `action_result` | **`cancelled`** (seq 39, t_s 189.850). DELETE /switchover to patroni-0 answered 200; the confirm window closed at 11:47:54.241Z, before the lock at 11:47:57.718 (p7-s8.md A.3) |
| Replay check at 0.75 | **fail.** slow-then-crash references at 0.75: s6 `9dc0` none, s6 `e7b7` +49.514 s, s7 `038d` none, s8 `a747` none, so 1 of 4 crossed and the majority is "not crossed". Listed under D339; the live result wins for slow-then-crash at 0.75 |
| D340 | no point: the act came after the freeze |

37.1 does not change this run, because it has no thaw. Under 31.2 as first written, the result was the same.

**37.4.5:** there are no late crossings (D343; none flagged after inj + 83.041 s). The post-detection acts are still session 6's run 5 and session 7's run 7, with their own costs (D346: 104 transfers and 3.167 s; 98 transfers and 3.131 s). Session 8 adds none: run 7's act came before its detection, and runs 3 and 9 had no reactive detection. The overrides list is in Section 9.

## 5b. Final report (correction 44): FP acts, TPs against the freeze, predictions

**44.2: a false positive's act is not an MTTR point.**
- `report.py`: a live run gives a D340 point only when it acted (counted under D335) before its own freeze **in a scenario expected to fail** (`FAILS`: slow-then-crash, crash; plan 6.1). An act in a survived scenario goes to `fp_act_costs`.
- Session 7's run 6 (`r-20261201T161838Z-90b8`, slow-recovers treat 0.25): act at inj + 21.344 s, `switched`, TL 8 → patroni-1 (the run's only promotion, act + 3.452 s). **107 failed transfers** (103 × 503 UPSTREAM_UNAVAILABLE, 4 × 503 DB_UNAVAILABLE), present but never acknowledged 0, **disruption window 3.188 s** (MTTR 3.047 s).
- Beside it, the survived references' own cost (D320): the five blips 297 to 323 failed transfers each (all 503; one DB_UNAVAILABLE each), the five slow-recovers 0. So the false positive cost about a third of a blip's survival cost, in a scenario that costs nothing when left alone.
- D340 at 0.25 on slow-then-crash: 2.760 s (2.102 to 3.094), **n 3** (s6 run 11, s8 run 3, s9 run 2), against the reference arm's 19.460 s (n 5). At 0.50: 3.065 s, n 1 (s8 run 9); its replay check fails: 2 of 5 slow-then-crash references crossed 0.50 before detection (D339; p7-d.md:701). At 0.75: not measured, n = 0. slow-recovers has no D340 point at any θ.
- The trade-off plot (`tradeoff.png`) now has two points, both slow-then-crash.

**44.3: TPs against the freeze, for both failing scenarios.**
- At the live thresholds (crossing − freeze_before; before < 0, after > 0; none exactly at it):

| θ | slow-then-crash TPs: before, after | crash TPs | TPs before the freeze, all |
|---|---|---|---|
| 0.25 | 5: **5 before** (−29.141, −25.495, −25.462, −26.953, −28.237 s), 0 after | 0 | **5 of 5** |
| 0.50 | 2: **1 before** (`e7b7` −0.488 s), 1 after (`a747` +3.051 s) | 0 | **1 of 2** |
| 0.75 | 1: 0 before, 1 after (`e7b7` +4.511 s) | 0 | **0 of 1** |

- Over the whole grid (Section 9, "TP crossings against the freeze"): slow-then-crash has 5 TPs, all before the freeze, from 0.00 to 0.48; at 0.49, 4 before and 1 after (`a747`, whose highest score before the freeze is 0.4888); at 0.50, 1 before and 1 after; from 0.51 to 0.76 every TP is after the freeze; none from 0.77. **Crash's TPs all come after the freeze**: 5 at 0.00 (D261: any scored line), 2 from 0.01 to 0.08, 1 from 0.09 to 0.23 (session 8's `e6d3` at 0.0877 and `57ad` at 0.2330), none from 0.24.
- The per-reference table in Section 9 gives each failed reference's highest score before its freeze and before its detection, so every TP's side of the freeze at every θ can be read off it.

**44.4: predictions against outcomes.** `p7-freeze.md` Section 5 ("Predictions recorded before session 6"), quoted word for word:

> - Fe scores about 0.49 (36.3), so θ 0.50 is expected to split across runs:
>   some cross, some don't (item 138). The grid is not moved.
> - At θ 0.25 both slow scenarios are expected to cross under Fe. At θ 0.75,
>   neither is expected to cross before detection.

| Prediction | What sessions 6 to 9 show | Source |
|---|---|---|
| "Fe scores about 0.49 (36.3)" | Under Fe alone (injection to the freeze or the fault end), the five slow-recovers references' medians are 0.4892 to 0.4948 (24 evaluations each) and their maxima 0.4925 to 0.5298. The five slow-then-crash references' maxima before the freeze are 0.4888 to 0.5033; their medians (0.3489 to 0.4306) are lower because their 45 s windows hold the rise after injection. | Section 9, "Scores under Fe alone" |
| "θ 0.50 is expected to split across runs: some cross, some don't (item 138)" | **It split.** References: slow-recovers 2 of 5 crossed (+30.283, +65.894 s), slow-then-crash 2 of 5 before detection (`e7b7` 0.488 s before the freeze, `a747` 3.051 s after it). Live: slow-then-crash 1 of 3 crossed (s8 run 9, 11.1 s before the freeze); s6 run 5 and s7 run 7 acted only after detection; slow-recovers 0 of 1. Not under Fe: all five blips also reached 0.50 (0.5000 to 0.5056, 3.3 to 7.7 s after the thaw), with write_mean capped while its 30 s window held the 8 s freeze. | Section 9, θ = 0.50; replay checks |
| "The grid is not moved." | **Held.** `eks-cal-1` (sha256 `f2250737…972b`) and the grid 0.00 to 1.00 by 0.01 were used unchanged in every run; `p7-score-freeze` still points at `d8bbfe0`. | `p7-freeze.md` Sections 1 and 2; every run's cp-status |
| "At θ 0.25 both slow scenarios are expected to cross under Fe." | **Held.** All 10 slow references crossed 0.25: slow-then-crash 5 of 5 at inj + 15.863 to 19.541 s, each 25.5 to 29.1 s before the freeze; slow-recovers 5 of 5 at inj + 13.455 to 23.151 s, during the fault. Live: slow-then-crash 3 of 3 acted before the freeze (inj + 14.290 to 17.570 s); slow-recovers 1 of 1 acted (inj + 21.344 s, a false positive). | Section 9, θ = 0.25 |
| "At θ 0.75, neither is expected to cross before detection." | **Held for slow-recovers; not for slow-then-crash in 2 of 8 runs.** slow-recovers: 0 of 5 references, 0 of 1 live. slow-then-crash: 1 of 5 references crossed before detection (`e7b7`, 0.7646, 4.511 s after the freeze) and 1 of 3 live runs acted before detection (s8 run 7, 0.7517, 3.691 s after the freeze, `cancelled`). Both came after the freeze, with write_mean capped. Before the freeze no slow run reached 0.75 (highest 0.5033). | Section 9, θ = 0.75; Section 5a |

## 6. Decisions taken alone

1. **One loader (`dataset.py`).** classify, report and plots read the same `cli.analyse()` results, so a figure can't differ between tables.
2. **Calibration scenarios** (`cal-steady`, `cal-fc`) are skipped as evaluation runs (D302). **A reference feeds no cell** if it is harness-discarded, mis-sized, has no outcome or fails validity (D316). Each such run is listed. None in session 6.
3. **Rounding of lead time "to the second"** is round half up (`floor(x + 0.5)`), with the unrounded value beside it.
4. **The clock bound** is the largest |system-time offset| of the three db nodes over the session's `node-clock-check.sh` pre-runs and post-runs summaries: 1.8 µs in session 6.
5. **Steady levels per session.** Session 6 is computed from its runs. Sessions 4 and 5 are quoted from their reports (`p7-s5.md` 10.1, brief correction 20), because their evaluation runs are not in a matrix this code reads.
6. **D328's empty-history pass** is detected from the run record's `history_captured` detail starting "0 rows". There are none in session 6: its first run already had the gate's switchover row.
7. **"Crossing − freeze_before" for `crash`** uses freeze_before, which is also its injection, so it equals the crossing's time from injection.
8. **The trade-off plot** follows D340: proactive MTTR (not a change) against the FP rate, at θ 0.25 only in session 6 (2.102 s, n 1). The reference arm's MTTR for the same fault class (19.766 s, n 2) is drawn as a line for comparison. Interim 1's "MTTR change" with an imputed treatment arm is withdrawn.
9. **Per-run plots** overlay each replica's replay lag from the session's `prom-export.sh` series (`raw-fyp_pg_replication_replay_lag_seconds.json`), placed on t_s with the same Placer. Only near-placed points are drawn.
10. **D338's pre-fault maximum leaves out anchor-placed lines.** Their t_s can't place them before or after injection (rule 6.2). None before injection was anchor-placed in session 6.
11. **Superseded by correction 44.2** (D340 counts only scenarios expected to fail). As first decided: **D340's "acted before the freeze"** means a live act that counts under D335 and whose time is before the run's own freeze_before. For a scenario with no freeze, any counted act qualifies: session 7's run 6 (slow-recovers 0.25, 3.047 s, n 1).
12. **31.2's lock line for a later promotion** must come after the previous promotion's row. Otherwise a member promoted twice in one run would get its first promotion's lock line. No run in sessions 6 and 7 has that case; a pure test covers it.
13. **31.2 with an anchor-placed act line:** the cause is not judged and there is no detection (rule 6.2), and classify already leaves such a run "not judged". There are none.
14. **Superseded by correction 37.1** (the gap now ends at the earlier of the thaw and the reactive promotion). As first decided: **31.2's frozen gap has no end at the thaw.** The ruling says "after the freeze and before the reactive promotion". A `blip` treat run acting after its thaw would, read literally, cause nothing even though the leader is no longer frozen. No blip treat run is in the 25, so the code follows the ruling's words, and the case is noted here.
15. **Superseded by correction 37.2** (the refusal's time is kept and the later act goes beside it). As first decided: **31.3 with both a refusal and an act.** If a counted act follows an earlier `skip_gate`, the check keeps the act's time (D335's "first act line"), and the earlier refusal is listed under overrides. A refusal after the run's detection is not a crossing (D335 applied alike). If a refusal before detection is followed by an act after it, the run is "crossed, refused" and its act still goes in the post-detection table. There are none in sessions 6 and 7.
16. **31.4's recovery** is the wrapped end point for the promotion the act caused, as for every other non-crash run. If the reactive outage had not recovered by the act, the windows would overlap, so the reactive recovery time is shown beside them. Neither run overlaps.
17. **Interim 3 runs on sessions 6 and 7 together** (`--session p7-s6 --session p7-s7`). Session 7's three references per class give majorities where session 6 had ties.
18. **37.1's thaw** is the blip issuer's `thaw_before` stamp. It is the same stamp as `RunInfo.thaw_t_s` and D341's blip fault end. `thaw_confirmed` comes a few ms later; a leader may still be frozen in between, but no act in the 28 runs falls near a thaw.
19. **37.2 and D340.** A run whose refused crossing comes before a later act is "crossed, refused". Its later act gives no D340 point (D340 counts acts, and 31.3 gives a refused crossing no MTTR); the act is reported beside it with its time and result. There are none in sessions 6 to 8. A `skip_gate` after the run's first act is not its first crossing, so the act keeps its time.
20. **37.4.2's D340 points** are one row per live run that acted before its freeze (as amended by 44.2: in a scenario expected to fail), at its θ. n is the number of such rows for that θ and scenario. The failed transfers are the whole run's, by status code, as in the per-run transfer table.
21. **Section 9 is regenerated over the 28 runs** (`--session p7-s6 --session p7-s7 --session p7-s8`), with the interim 4 tables added. Interim 3's 18-run tables are at `12540d4`.
22. **37.4.3 counts a TP as "after the freeze"** when crossing − freeze_before > 0, for the failing scenarios only. For `crash` the freeze is the injection, so every crash TP is after it. At the live θ there is no crash TP.
23. **44.2's "a `failed` scenario"** is read as a scenario expected to fail (`FAILS`: slow-then-crash, crash; plan 6.1), not as the live run's own outcome: a treat run has no D300 outcome, and a prevented failure has none either. No definition changes.
24. **44.2's FP cost** is the whole run's failed transfers by status code and the metrics' disruption window, which in a slow-recovers treat run is that of the act's promotion: the run's only promotion, and slow-recovers references cost 0 on their own. The table also gives MTTR and the promotion caused (D344).
25. **The survived references' costs** are listed for every survived reference, slow-recovers (all 0) as well as blip, so the comparison shows both.
26. **44.3's "every θ"**: the per-TP crossing − freeze listing stays at the live thresholds (it would repeat each reference up to 77 times over the grid); the whole grid is given as per-scenario counts before and after the freeze, θ ranges with equal counts merged, plus each failed reference's highest score before its freeze and before its detection, which fixes the side of the freeze for every TP at every θ.
27. **44.3 counts a crossing exactly at the freeze separately** ("at", crossing − freeze_before = 0). There is none.
28. **44.4's "Fe scores"** are each slow reference's judged, non-stale scores from injection to the freeze (slow-then-crash) or the fault end (slow-recovers, D341): n, median and max. Live runs are judged by their counted acts (D335). Where a prediction has several parts, each part is set against its own figures; a verdict is "held" or "not held" in how many runs, with no further reading.
29. **The final run covers sessions 6 to 9** (`--session p7-s6 --session p7-s7 --session p7-s8 --session p7-s9`). Interim 4's 28-run outputs are at `bc9279c` and in `D:\Projects\FYP\Backup\stop-d-interim4-20261203\`.
30. **Session 8's run 11** has no matrix line (it predates correction 38.1), so the "not a run" list in Section 9 is empty; it is named in the final status above instead.


## 7. What the final numbers say (n small; indicative only)

Sessions 6, 7, 8 and 9 together: 32 runs. Interim 4's figures over 28 runs are at `bc9279c`.

- **References (20):**
  - 10 failed: slow-then-crash ×5, crash ×5. Reference MTTR: slow-then-crash 19.460 s (19.228 to 20.234), crash 20.632 s (20.151 to 21.188); disruption 23.071 s and 22.664 s.
  - 10 survived: slow-recovers ×5 (cost 0), blip ×5 (cost 297 to 323).
  - Validity passes in all 32 runs, and nothing is excluded.
- **D338** is unchanged: the highest steady score is 0.0109 (session 6's run 7), so θ 0.00 and 0.01 are shaded.
- **θ 0.25:**
  - **TP 5**, all slow-then-crash. Lead times 51, 48, 47, 49 and 50 s. Every crossing comes 25.5 to 29.1 s before the freeze.
  - FN 5: crash.
  - **FP 10 of 10.** The blip crossings come 3.3 to 7.7 s after the thaw; the slow-recovers crossings 13.5 to 23.2 s after injection, during the fault.
  - All four live checks pass: s6 run 11, s7 run 6 (a live false positive), s8 run 3, s9 run 2.
  - **Proactive MTTR (D340):** slow-then-crash **2.760 s (2.102 to 3.094), n 3**, disruption 2.915 s, against the reference arm's 19.460 s (n 5). The false positive's cost is in Section 5b (107 transfers, 3.188 s).
- **θ 0.50:**
  - **TP 2:** s6 `e7b7` (lead time 23 s, 0.49 s before the freeze); s8 `a747` (lead time 19 s, **3.05 s after** the freeze).
  - FN 8.
  - **FP 7 of 10:** the five blips, plus slow-recovers s6 `ee8a` (+65.9 s) and s8 `e7c5` (+30.3 s).
  - Live checks: s6 run 6 (slow-recovers) passes. slow-then-crash references are now 2 of 5 crossed, so: s6 run 5 and s7 run 7 (acted after detection, not crossed) **pass**; **s8 run 9 fails** (acted 11.1 s before the freeze and prevented the failure; the majority did not cross). Listed under D339; the live result wins.
  - **Proactive MTTR:** slow-then-crash **3.065 s, n 1** (s8 run 9); its replay check fails: 2 of 5 slow-then-crash references crossed 0.50 before detection (D339; p7-d.md:701).
- **θ 0.75:**
  - TP 1: s6 `e7b7`, lead time 18 s, crossing 4.51 s *after* the freeze.
  - FN 9.
  - **FP 0 of 10.**
  - Live checks: s7 run 1, s8 run 6 (slow-recovers) and s9 run 4 pass (no act). **s8 run 7 fails:** it acted 3.7 s into the freeze; 1 of 5 references crossed. Listed under D339.
  - Proactive MTTR: not measured, n = 0.
- **The curve:**
  - FP rate: 10 of 10 from 0.00 to 0.49; 7 of 10 at 0.50; 2 of 10 at 0.51 and 0.52; 1 of 10 at 0.53; 0 from 0.54.
  - TP rate: 10 of 10 at 0.00; 7 of 10 from 0.01 to 0.08; 6 of 10 from 0.09 to 0.23; 5 of 10 from 0.24 to 0.49; 2 of 10 from 0.50 to 0.67; 1 of 10 from 0.68 to 0.76; 0 from 0.77.
  - The FP rate reaches 0 from 0.54; there the TP rate is 2 of 10 (to 0.67), then 1 of 10 (0.68 to 0.76). Below 0.50, every survived reference crosses.
- **TPs against the freeze (44.3):** before it, 5 of 5 at 0.25, 1 of 2 at 0.50, 0 of 1 at 0.75. Every crash TP (θ 0.00 to 0.23 only) is after it.
- **Validation:** 10 of 12 checks with a majority pass (0.833); no ties; 2 live-wins disagreements (s8 run 9 at 0.50, s8 run 7 at 0.75).
- **Item 140:** 0 rows present but never acknowledged in every run. **Data loss:** 0 in every run.
- **Failed transfers:** one 500 INTERNAL_ERROR each in five runs (s6 run 11; s8 runs 1, 7 and 10; s9 run 3). In the four from sessions 8 and 9 it was sent 0.03 to 0.10 s before the freeze (p7-s8.md, p7-s9.md). Every other failed transfer is a 503.

## 8. Stop D's end

- `fyp-analysis matrix` and `plot` were re-run with `--session p7-s6 --session p7-s7 --session p7-s8 --session p7-s9`, and `scripts/stop_d_checks.py` (all pass or documented; `stop-d-checks.txt`).
- Outputs: `docs/evidence/p7/stop-d/` (`p7-d-tables.md`, `p7-d-report.json`, `plots/` with 32 run plots, `rates.png` and `tradeoff.png`, `stop-d-checks.txt`).
- **Backups (44.1, 44.5):**
  - interim 4's outputs, before they were overwritten: `D:\Projects\FYP\Backup\stop-d-interim4-20261203\`, 33 files, 4,431,333 B, manifest sha256 `5ad66cfe7a499bd81e6f28da74f8a0bea3f3c82175a8131415bf684eb4f78d4c` (inside the copy and beside it), re-hash 0 mismatches (copy and repository);
  - the final outputs: `D:\Projects\FYP\Backup\stop-d-final-20261203\`, 37 files, 5,090,209 B, manifest sha256 `b18463388434efe3cc9595117bb282fd665f2bb057fd6588f6093f2307dd9845` (inside the copy and beside it, `stop-d-final-20261203.sha256`), re-hash 0 mismatches (copy and repository).
- Tests: 107 pass (4 added for 44.2 to 44.4); ruff clean.
- Not changed: the control plane, the services, `eks-cal-1`, the tag `p7-score-freeze`, and `p7-freeze.md` Sections 1 and 2.

---

## 9. Tables (generated: `fyp-analysis matrix --session p7-s6 --session p7-s7 --session p7-s8 --session p7-s9`)

### Runs

| Session | run_id | Scenario | Arm | θ | Status | Outcome | Validity | Target (zone) | Injection source | Detection | Excluded |
|---|---|---|---|---|---|---|---|---|---|---|---|
| p7-s6 | `r-20261201T094513Z-ee8a` | slow-recovers | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | netem-seen | – | – |
| p7-s6 | `r-20261201T095708Z-9dc0` | slow-then-crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |
| p7-s6 | `r-20261201T100952Z-2b72` | crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | freeze_before | lock line | – |
| p7-s6 | `r-20261201T102229Z-b4f1` | blip | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | freeze_before | – | – |
| p7-s6 | `r-20261201T103408Z-8f44` | slow-then-crash | treat | 0.50 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |
| p7-s6 | `r-20261201T104723Z-cd51` | slow-recovers | treat | 0.50 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | no reactive detection | – |
| p7-s6 | `r-20261201T105909Z-e7b7` | slow-then-crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |
| p7-s6 | `r-20261201T111149Z-91f1` | blip | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | freeze_before | – | – |
| p7-s6 | `r-20261201T112315Z-375c` | crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | freeze_before | lock line | – |
| p7-s6 | `r-20261201T113604Z-977d` | slow-recovers | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | netem-seen | – | – |
| p7-s6 | `r-20261201T114751Z-421c` | slow-then-crash | treat | 0.25 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | no reactive detection | – |
| p7-s7 | `r-20261201T145854Z-a83a` | slow-then-crash | treat | 0.75 | ok | – | PASS | patroni-2 (us-east-1b) | netem-seen | lock line | – |
| p7-s7 | `r-20261201T151619Z-4b68` | slow-recovers | ref | 1.00 | ok | survived | PASS | patroni-2 (us-east-1b) | netem-seen | – | – |
| p7-s7 | `r-20261201T153113Z-038d` | slow-then-crash | ref | 1.00 | ok | failed | PASS | patroni-2 (us-east-1b) | netem-seen | lock line | – |
| p7-s7 | `r-20261201T154717Z-a771` | crash | ref | 1.00 | ok | failed | PASS | patroni-2 (us-east-1b) | freeze_before | lock line | – |
| p7-s7 | `r-20261201T160306Z-6198` | blip | ref | 1.00 | ok | survived | PASS | patroni-2 (us-east-1b) | freeze_before | – | – |
| p7-s7 | `r-20261201T161838Z-90b8` | slow-recovers | treat | 0.25 | ok | – | PASS | patroni-2 (us-east-1b) | netem-seen | no reactive detection | – |
| p7-s7 | `r-20261201T163649Z-7bab` | slow-then-crash | treat | 0.50 | ok | – | PASS | patroni-2 (us-east-1b) | netem-seen | lock line | – |
| p7-s8 | `r-20261202T102915Z-a747` | slow-then-crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |
| p7-s8 | `r-20261202T104255Z-4c40` | blip | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | freeze_before | – | – |
| p7-s8 | `r-20261202T105522Z-b757` | slow-then-crash | treat | 0.25 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | no reactive detection | – |
| p7-s8 | `r-20261202T110809Z-e6d3` | crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | freeze_before | lock line | – |
| p7-s8 | `r-20261202T112103Z-e7c5` | slow-recovers | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | netem-seen | – | – |
| p7-s8 | `r-20261202T113252Z-7121` | slow-recovers | treat | 0.75 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | no reactive detection | – |
| p7-s8 | `r-20261202T114444Z-4332` | slow-then-crash | treat | 0.75 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |
| p7-s8 | `r-20261202T115810Z-4983` | slow-recovers | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | netem-seen | – | – |
| p7-s8 | `r-20261202T121014Z-9132` | slow-then-crash | treat | 0.50 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | no reactive detection | – |
| p7-s8 | `r-20261202T122323Z-57ad` | crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | freeze_before | lock line | – |
| p7-s9 | `r-20261203T031526Z-a8cc` | blip | ref | 1.00 | ok | survived | PASS | patroni-2 (us-east-1b) | freeze_before | – | – |
| p7-s9 | `r-20261203T032753Z-a87c` | slow-then-crash | treat | 0.25 | ok | – | PASS | patroni-2 (us-east-1b) | netem-seen | no reactive detection | – |
| p7-s9 | `r-20261203T034136Z-e840` | slow-then-crash | ref | 1.00 | ok | failed | PASS | patroni-2 (us-east-1b) | netem-seen | lock line | – |
| p7-s9 | `r-20261203T035515Z-473a` | slow-then-crash | treat | 0.75 | ok | – | PASS | patroni-2 (us-east-1b) | netem-seen | lock line | – |

Rescoring under each run's own set: `ee8a` 0 of 60, `9dc0` 0 of 60, `2b72` 0 of 61, `b4f1` 0 of 61, `8f44` 0 of 61, `cd51` 0 of 61, `e7b7` 0 of 61, `91f1` 0 of 61, `375c` 0 of 60, `977d` 0 of 61, `421c` 0 of 60, `a83a` 0 of 60, `4b68` 0 of 60, `038d` 0 of 61, `a771` 0 of 61, `6198` 0 of 61, `90b8` 0 of 60, `7bab` 0 of 60, `a747` 0 of 61, `4c40` 0 of 61, `b757` 0 of 61, `e6d3` 0 of 61, `e7c5` 0 of 61, `7121` 0 of 61, `4332` 0 of 61, `4983` 0 of 60, `9132` 0 of 61, `57ad` 0 of 61, `a8cc` 0 of 61, `a87c` 0 of 60, `e840` 0 of 61, `473a` 0 of 60 (lines whose recomputed score differs from the logged one, of every line with a t_s; Stop A's tolerance is exact equality).

### n per scenario and arm (37.3)

| Scenario | Arm | θ | Runs | Counted (not excluded) |
|---|---|---|---|---|
| blip | ref | 1.00 | 5 | 5 |
| crash | ref | 1.00 | 5 | 5 |
| slow-recovers | ref | 1.00 | 5 | 5 |
| slow-recovers | treat | 0.25 | 1 | 1 |
| slow-recovers | treat | 0.50 | 1 | 1 |
| slow-recovers | treat | 0.75 | 1 | 1 |
| slow-then-crash | ref | 1.00 | 5 | 5 |
| slow-then-crash | treat | 0.25 | 3 | 3 |
| slow-then-crash | treat | 0.50 | 3 | 3 |
| slow-then-crash | treat | 0.75 | 3 | 3 |

Total: 32 runs.

Matrix lines that are not runs (correction 38.1: abort records, run_id null), counted nowhere: none in these matrix files.

**D338.** Highest non-stale score before injection across the 20 counted references: **0.010892** (`r-20261201T105909Z-e7b7` seq 9, inj -80.491 s). Every θ at or below it is shaded ░ *would act before the fault* (grid 0.00 to 0.01). No operating-point claim is made there.

### θ = 0.25

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 5 | 0 |
| crash | 0 | 5 | 0 | 0 |
| slow-recovers | 0 | 0 | 5 | 0 |
| slow-then-crash | 5 | 0 | 0 | 0 |
| all | 5 | 5 | 10 | 0 |

- FP rate: **1.000** = 10 / 10 (survived references); TP 5, FN 5, TP rate 0.500 of 10.
- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):
  none.

| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T095708Z-9dc0` | slow-then-crash | 15.863 s | 0.3129 | **51** | 51.437 | 0.0000018 s | -29.141 s | lock line |
| `r-20261201T105909Z-e7b7` | slow-then-crash | 19.508 s | 0.3381 | **48** | 47.930 | 0.0000018 s | -25.495 s | lock line |
| `r-20261201T153113Z-038d` | slow-then-crash | 19.541 s | 0.2628 | **47** | 47.008 | 0.0000052 s | -25.462 s | lock line |
| `r-20261202T102915Z-a747` | slow-then-crash | 18.050 s | 0.2891 | **49** | 49.182 | 0.0000025 s | -26.953 s | lock line |
| `r-20261203T034136Z-e840` | slow-then-crash | 16.766 s | 0.2575 | **50** | 50.048 | 0.0000023 s | -28.237 s | lock line |

Live runs at this θ, promotion − act: `r-20261201T114751Z-421c` 3.546 s, `r-20261201T161838Z-90b8` 3.452 s, `r-20261202T105522Z-b757` 3.508 s, `r-20261203T032753Z-a87c` 3.520 s

| FP (reference) | Scenario | Crossing (inj +) | Score | Fault end t_s | Crossing − fault end | Flags |
|---|---|---|---|---|---|---|
| `r-20261201T094513Z-ee8a` | slow-recovers | 15.893 s | 0.3083 | 245.129 | -104.107 s | – |
| `r-20261201T102229Z-b4f1` | blip | 11.267 s | 0.5056 | 136.567 | 3.263 s | – |
| `r-20261201T111149Z-91f1` | blip | 11.281 s | 0.5004 | 136.253 | 3.277 s | – |
| `r-20261201T113604Z-977d` | slow-recovers | 13.455 s | 0.2521 | 245.956 | -106.545 s | – |
| `r-20261201T151619Z-4b68` | slow-recovers | 23.151 s | 0.3411 | 251.178 | -96.849 s | – |
| `r-20261201T160306Z-6198` | blip | 14.858 s | 0.5000 | 145.113 | 6.854 s | – |
| `r-20261202T104255Z-4c40` | blip | 15.668 s | 0.5024 | 136.164 | 7.664 s | – |
| `r-20261202T112103Z-e7c5` | slow-recovers | 15.280 s | 0.2739 | 245.175 | -104.720 s | – |
| `r-20261202T115810Z-4983` | slow-recovers | 16.277 s | 0.2766 | 247.128 | -103.723 s | – |
| `r-20261203T031526Z-a8cc` | blip | 13.338 s | 0.5000 | 150.005 | 5.334 s | – |

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 20.632 (20.151 to 21.188), n 5 | 22.664 (22.170 to 23.210), n 5 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| slow-then-crash | 19.460 (19.228 to 20.234), n 5 | 23.071 (22.415 to 23.444), n 5 | 2.760 (2.102 to 3.094), n 3 (`421c`, `b757`, `a87c`) | 2.915 (2.269 to 3.274), n 3 (`421c`, `b757`, `a87c`) |

| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |
|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T114751Z-421c` | slow-then-crash | 1 | 17.570 | -27.433 | – | 0.3324 | switched | True | **pass** | live act at inj + 17.570 s, inside [10.863, 24.541] |
| `r-20261201T161838Z-90b8` | slow-recovers | 1 | 21.344 | – | – | 0.3196 | switched | True | **pass** | live act at inj + 21.344 s, inside [8.455, 28.151] |
| `r-20261202T105522Z-b757` | slow-then-crash | 1 | 15.889 | -29.114 | – | 0.2713 | switched | True | **pass** | live act at inj + 15.889 s, inside [10.863, 24.541] |
| `r-20261203T032753Z-a87c` | slow-then-crash | 1 | 14.290 | -30.713 | – | 0.2756 | switched | True | **pass** | live act at inj + 14.290 s, inside [10.863, 24.541] |

- `r-20261201T114751Z-421c` against slow-then-crash references at 0.25: `9dc0` TP (+15.863 s), `e7b7` TP (+19.508 s), `038d` TP (+19.541 s), `a747` TP (+18.050 s), `e840` TP (+16.766 s); window [10.863, 24.541] s

- `r-20261201T161838Z-90b8` against slow-recovers references at 0.25: `ee8a` FP (+15.893 s), `977d` FP (+13.455 s), `4b68` FP (+23.151 s), `e7c5` FP (+15.280 s), `4983` FP (+16.277 s); window [8.455, 28.151] s

- `r-20261202T105522Z-b757` against slow-then-crash references at 0.25: `9dc0` TP (+15.863 s), `e7b7` TP (+19.508 s), `038d` TP (+19.541 s), `a747` TP (+18.050 s), `e840` TP (+16.766 s); window [10.863, 24.541] s

- `r-20261203T032753Z-a87c` against slow-then-crash references at 0.25: `9dc0` TP (+15.863 s), `e7b7` TP (+19.508 s), `038d` TP (+19.541 s), `a747` TP (+18.050 s), `e840` TP (+16.766 s); window [10.863, 24.541] s

### θ = 0.50

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 5 | 0 |
| crash | 0 | 5 | 0 | 0 |
| slow-recovers | 0 | 0 | 2 | 3 |
| slow-then-crash | 2 | 3 | 0 | 0 |
| all | 2 | 8 | 7 | 3 |

- FP rate: **0.700** = 7 / 10 (survived references); TP 2, FN 8, TP rate 0.200 of 10.
- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):
  - `r-20261202T121014Z-9132` (slow-then-crash): live crossed; replayed `9dc0` FN, `e7b7` TP, `038d` FN, `a747` TP, `e840` FN; live crossed, majority not crossed. The live result wins for this scenario and θ.

| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T105909Z-e7b7` | slow-then-crash | 44.515 s | 0.5033 | **23** | 22.923 | 0.0000018 s | -0.488 s | lock line |
| `r-20261202T102915Z-a747` | slow-then-crash | 48.054 s | 0.6728 | **19** | 19.178 | 0.0000025 s | 3.051 s | lock line |

Live runs at this θ, promotion − act: `r-20261202T121014Z-9132` 3.561 s

| FP (reference) | Scenario | Crossing (inj +) | Score | Fault end t_s | Crossing − fault end | Flags |
|---|---|---|---|---|---|---|
| `r-20261201T094513Z-ee8a` | slow-recovers | 65.894 s | 0.5036 | 245.129 | -54.106 s | – |
| `r-20261201T102229Z-b4f1` | blip | 11.267 s | 0.5056 | 136.567 | 3.263 s | – |
| `r-20261201T111149Z-91f1` | blip | 11.281 s | 0.5004 | 136.253 | 3.277 s | – |
| `r-20261201T160306Z-6198` | blip | 14.858 s | 0.5000 | 145.113 | 6.854 s | – |
| `r-20261202T104255Z-4c40` | blip | 15.668 s | 0.5024 | 136.164 | 7.664 s | – |
| `r-20261202T112103Z-e7c5` | slow-recovers | 30.283 s | 0.5275 | 245.175 | -89.717 s | – |
| `r-20261203T031526Z-a8cc` | blip | 13.338 s | 0.5000 | 150.005 | 5.334 s | – |

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 20.632 (20.151 to 21.188), n 5 | 22.664 (22.170 to 23.210), n 5 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| slow-then-crash | 19.460 (19.228 to 20.234), n 5 | 23.071 (22.415 to 23.444), n 5 | 3.065 (3.065 to 3.065), n 1 (`9132`); its replay check fails: 2 of 5 slow-then-crash references crossed 0.50 before detection (D339; p7-d.md:701) | 3.187 (3.187 to 3.187), n 1 (`9132`) |

| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |
|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T103408Z-8f44` | slow-then-crash | 1 | 70.406 | 25.403 | 3.632 | 0.5000 | switched | False | **pass** | live not crossed, majority not crossed |
| `r-20261201T104723Z-cd51` | slow-recovers | 0 | – | – | – | – | – | False | **pass** | live not crossed, majority not crossed |
| `r-20261201T163649Z-7bab` | slow-then-crash | 1 | 71.992 | 26.989 | 5.050 | 1.0000 | switched | False | **pass** | live not crossed, majority not crossed |
| `r-20261202T121014Z-9132` | slow-then-crash | 1 | 33.872 | -11.131 | – | 0.5152 | switched | True | **fail** | live crossed, majority not crossed |

- `r-20261201T103408Z-8f44` against slow-then-crash references at 0.50: `9dc0` FN, `e7b7` TP (+44.515 s), `038d` FN, `a747` TP (+48.054 s), `e840` FN

- `r-20261201T104723Z-cd51` against slow-recovers references at 0.50: `ee8a` FP (+65.894 s), `977d` TN, `4b68` TN, `e7c5` FP (+30.283 s), `4983` TN

- `r-20261201T163649Z-7bab` against slow-then-crash references at 0.50: `9dc0` FN, `e7b7` TP (+44.515 s), `038d` FN, `a747` TP (+48.054 s), `e840` FN

- `r-20261202T121014Z-9132` against slow-then-crash references at 0.50: `9dc0` FN, `e7b7` TP (+44.515 s), `038d` FN, `a747` TP (+48.054 s), `e840` FN

### θ = 0.75

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 0 | 5 |
| crash | 0 | 5 | 0 | 0 |
| slow-recovers | 0 | 0 | 0 | 5 |
| slow-then-crash | 1 | 4 | 0 | 0 |
| all | 1 | 9 | 0 | 10 |

- FP rate: **0.000** = 0 / 10 (survived references); TP 1, FN 9, TP rate 0.100 of 10.
- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):
  - `r-20261202T114444Z-4332` (slow-then-crash): live crossed; replayed `9dc0` FN, `e7b7` TP, `038d` FN, `a747` FN, `e840` FN; live crossed, majority not crossed. The live result wins for this scenario and θ.

| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T105909Z-e7b7` | slow-then-crash | 49.514 s | 0.7646 | **18** | 17.924 | 0.0000018 s | 4.511 s | lock line |

Live runs at this θ, promotion − act: `r-20261202T114444Z-4332` 18.635 s

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 20.632 (20.151 to 21.188), n 5 | 22.664 (22.170 to 23.210), n 5 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| slow-then-crash | 19.460 (19.228 to 20.234), n 5 | 23.071 (22.415 to 23.444), n 5 | not measured, n = 0 | not measured, n = 0 |

| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |
|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T145854Z-a83a` | slow-then-crash | 0 | – | – | – | – | – | False | **pass** | live not crossed, majority not crossed |
| `r-20261202T113252Z-7121` | slow-recovers | 0 | – | – | – | – | – | False | **pass** | live not crossed, majority not crossed |
| `r-20261202T114444Z-4332` | slow-then-crash | 1 | 48.694 | 3.691 | -18.617 | 0.7517 | cancelled | True | **fail** | live crossed, majority not crossed |
| `r-20261203T035515Z-473a` | slow-then-crash | 0 | – | – | – | – | – | False | **pass** | live not crossed, majority not crossed |

- `r-20261201T145854Z-a83a` against slow-then-crash references at 0.75: `9dc0` FN, `e7b7` TP (+49.514 s), `038d` FN, `a747` FN, `e840` FN

- `r-20261202T113252Z-7121` against slow-recovers references at 0.75: `ee8a` TN, `977d` TN, `4b68` TN, `e7c5` TN, `4983` TN

- `r-20261202T114444Z-4332` against slow-then-crash references at 0.75: `9dc0` FN, `e7b7` TP (+49.514 s), `038d` FN, `a747` FN, `e840` FN

- `r-20261203T035515Z-473a` against slow-then-crash references at 0.75: `9dc0` FN, `e7b7` TP (+49.514 s), `038d` FN, `a747` FN, `e840` FN

### Curve over the full grid

n is the number of counted references behind each rate: FP + TN for the FP rate, TP + FN for the TP rate.

░ marks a θ at or below the highest score before injection: would act before the fault (D338).

| θ | FP | TN | FP rate (n) | TP | FN | TP rate (n) | Mean lead time, s (n) |
|---|---|---|---|---|---|---|---|
| ░ 0.00 | 10 | 0 | 1.000 (10) | 10 | 0 | 1.000 (10) | 41.881 (10) |
| ░ 0.01 | 10 | 0 | 1.000 (10) | 7 | 3 | 0.700 (10) | 49.778 (7) |
| 0.02 | 10 | 0 | 1.000 (10) | 7 | 3 | 0.700 (10) | 49.778 (7) ″ |
| 0.03 | 10 | 0 | 1.000 (10) | 7 | 3 | 0.700 (10) | 49.063 (7) |
| 0.04 | 10 | 0 | 1.000 (10) | 7 | 3 | 0.700 (10) | 49.063 (7) ″ |
| 0.05 | 10 | 0 | 1.000 (10) | 7 | 3 | 0.700 (10) | 48.349 (7) |
| 0.06 | 10 | 0 | 1.000 (10) | 7 | 3 | 0.700 (10) | 48.349 (7) ″ |
| 0.07 | 10 | 0 | 1.000 (10) | 7 | 3 | 0.700 (10) | 48.349 (7) ″ |
| 0.08 | 10 | 0 | 1.000 (10) | 7 | 3 | 0.700 (10) | 46.920 (7) |
| 0.09 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 50.713 (6) |
| 0.10 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 50.713 (6) ″ |
| 0.11 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 49.879 (6) |
| 0.12 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 49.879 (6) ″ |
| 0.13 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 49.879 (6) ″ |
| 0.14 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 49.045 (6) |
| 0.15 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 49.045 (6) ″ |
| 0.16 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 48.211 (6) |
| 0.17 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 47.378 (6) |
| 0.18 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 46.545 (6) |
| 0.19 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 46.545 (6) ″ |
| 0.20 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 45.712 (6) |
| 0.21 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 45.712 (6) ″ |
| 0.22 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 45.712 (6) ″ |
| 0.23 | 10 | 0 | 1.000 (10) | 6 | 4 | 0.600 (10) | 44.879 (6) |
| 0.24 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 50.121 (5) |
| 0.25 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 49.121 (5) |
| 0.26 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 48.121 (5) |
| 0.27 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 47.120 (5) |
| 0.28 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 47.120 (5) ″ |
| 0.29 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 46.120 (5) |
| 0.30 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 46.120 (5) ″ |
| 0.31 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 46.120 (5) ″ |
| 0.32 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 45.120 (5) |
| 0.33 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 45.120 (5) ″ |
| 0.34 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 44.119 (5) |
| 0.35 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 43.120 (5) |
| 0.36 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 42.118 (5) |
| 0.37 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 42.118 (5) ″ |
| 0.38 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 42.118 (5) ″ |
| 0.39 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 41.117 (5) |
| 0.40 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 41.117 (5) ″ |
| 0.41 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 40.115 (5) |
| 0.42 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 40.115 (5) ″ |
| 0.43 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 40.115 (5) ″ |
| 0.44 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 39.117 (5) |
| 0.45 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 36.119 (5) |
| 0.46 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 36.119 (5) ″ |
| 0.47 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 36.119 (5) ″ |
| 0.48 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 36.119 (5) ″ |
| 0.49 | 10 | 0 | 1.000 (10) | 5 | 5 | 0.500 (10) | 30.117 (5) |
| 0.50 | 7 | 3 | 0.700 (10) | 2 | 8 | 0.200 (10) | 21.051 (2) |
| 0.51 | 2 | 8 | 0.200 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) |
| 0.52 | 2 | 8 | 0.200 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.53 | 1 | 9 | 0.100 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) |
| 0.54 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) |
| 0.55 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.56 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.57 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.58 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.59 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.60 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.61 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.62 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.63 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.64 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.65 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.66 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.67 | 0 | 10 | 0.000 (10) | 2 | 8 | 0.200 (10) | 18.551 (2) ″ |
| 0.68 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) |
| 0.69 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) ″ |
| 0.70 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) ″ |
| 0.71 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) ″ |
| 0.72 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) ″ |
| 0.73 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) ″ |
| 0.74 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) ″ |
| 0.75 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) ″ |
| 0.76 | 0 | 10 | 0.000 (10) | 1 | 9 | 0.100 (10) | 17.924 (1) ″ |
| 0.77 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) |
| 0.78 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.79 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.80 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.81 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.82 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.83 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.84 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.85 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.86 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.87 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.88 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.89 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.90 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.91 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.92 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.93 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.94 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.95 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.96 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.97 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.98 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 0.99 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |
| 1.00 | 0 | 10 | 0.000 (10) | 0 | 10 | 0.000 (10) | – (0) ″ |

### Replay checks at every live θ, with each reference's crossing (37.4.1)

- **θ 0.25, slow-recovers**: 5 of 5 references crossed: s6 `ee8a` (survived) +15.893 s, s6 `977d` (survived) +13.455 s, s7 `4b68` (survived) +23.151 s, s8 `e7c5` (survived) +15.280 s, s8 `4983` (survived) +16.277 s.
  - s7 `r-20261201T161838Z-90b8`: live crossed (act) at inj + 21.344 s: **pass**; live act at inj + 21.344 s, inside [8.455, 28.151]
- **θ 0.25, slow-then-crash**: 5 of 5 references crossed: s6 `9dc0` (failed) +15.863 s, s6 `e7b7` (failed) +19.508 s, s7 `038d` (failed) +19.541 s, s8 `a747` (failed) +18.050 s, s9 `e840` (failed) +16.766 s.
  - s6 `r-20261201T114751Z-421c`: live crossed (act) at inj + 17.570 s: **pass**; live act at inj + 17.570 s, inside [10.863, 24.541]
  - s8 `r-20261202T105522Z-b757`: live crossed (act) at inj + 15.889 s: **pass**; live act at inj + 15.889 s, inside [10.863, 24.541]
  - s9 `r-20261203T032753Z-a87c`: live crossed (act) at inj + 14.290 s: **pass**; live act at inj + 14.290 s, inside [10.863, 24.541]
- **θ 0.50, slow-recovers**: 2 of 5 references crossed: s6 `ee8a` (survived) +65.894 s, s6 `977d` (survived) none, s7 `4b68` (survived) none, s8 `e7c5` (survived) +30.283 s, s8 `4983` (survived) none.
  - s6 `r-20261201T104723Z-cd51`: live not crossed: **pass**; live not crossed, majority not crossed
- **θ 0.50, slow-then-crash**: 2 of 5 references crossed: s6 `9dc0` (failed) none, s6 `e7b7` (failed) +44.515 s, s7 `038d` (failed) none, s8 `a747` (failed) +48.054 s, s9 `e840` (failed) none.
  - s6 `r-20261201T103408Z-8f44`: live not crossed: **pass**; live not crossed, majority not crossed
  - s7 `r-20261201T163649Z-7bab`: live not crossed: **pass**; live not crossed, majority not crossed
  - s8 `r-20261202T121014Z-9132`: live crossed (act) at inj + 33.872 s: **fail**; live crossed, majority not crossed
- **θ 0.75, slow-recovers**: 0 of 5 references crossed: s6 `ee8a` (survived) none, s6 `977d` (survived) none, s7 `4b68` (survived) none, s8 `e7c5` (survived) none, s8 `4983` (survived) none.
  - s8 `r-20261202T113252Z-7121`: live not crossed: **pass**; live not crossed, majority not crossed
- **θ 0.75, slow-then-crash**: 1 of 5 references crossed: s6 `9dc0` (failed) none, s6 `e7b7` (failed) +49.514 s, s7 `038d` (failed) none, s8 `a747` (failed) none, s9 `e840` (failed) none.
  - s7 `r-20261201T145854Z-a83a`: live not crossed: **pass**; live not crossed, majority not crossed
  - s8 `r-20261202T114444Z-4332`: live crossed (act) at inj + 48.694 s: **fail**; live crossed, majority not crossed
  - s9 `r-20261203T035515Z-473a`: live not crossed: **pass**; live not crossed, majority not crossed

### D340's points: every live act before the freeze (37.4.2)

| θ | Scenario | n | Session | run_id | Act (inj +) | Act − freeze | action_result | MTTR | Disruption window | Failed transfers by status code (total) | Present, never acked | Reference MTTR (failed refs) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 0.25 | slow-then-crash | 3 | p7-s6 | `r-20261201T114751Z-421c` | 17.570 s | -27.433 | switched | **2.102 s** | 2.269 s | 503 UPSTREAM_UNAVAILABLE × 72, 503 DB_UNAVAILABLE × 3, 500 INTERNAL_ERROR × 1 (76) | 0 | 19.460 (19.228 to 20.234), n 5 |
| 0.25 | slow-then-crash | 3 | p7-s8 | `r-20261202T105522Z-b757` | 15.889 s | -29.114 | switched | **3.094 s** | 3.274 s | 503 UPSTREAM_UNAVAILABLE × 104, 503 DB_UNAVAILABLE × 3 (107) | 0 | 19.460 (19.228 to 20.234), n 5 |
| 0.25 | slow-then-crash | 3 | p7-s9 | `r-20261203T032753Z-a87c` | 14.290 s | -30.713 | switched | **3.085 s** | 3.202 s | 503 UPSTREAM_UNAVAILABLE × 120, 503 DB_UNAVAILABLE × 4 (124) | 0 | 19.460 (19.228 to 20.234), n 5 |
| 0.50 | slow-then-crash | 1 | p7-s8 | `r-20261202T121014Z-9132` | 33.872 s | -11.131 | switched | **3.065 s** (its replay check fails: 2 of 5 slow-then-crash references crossed 0.50 before detection (D339; p7-d.md:701)) | 3.187 s | 503 UPSTREAM_UNAVAILABLE × 118, 503 DB_UNAVAILABLE × 2 (120) | 0 | 19.460 (19.228 to 20.234), n 5 |

### False positives' acts and the survived references' costs (44.2)

A live act in a scenario not expected to fail prevented no failure, so it is not a D340 point. Its cost is the run's failed transfers and the disruption window of the promotion it caused.

| θ | Scenario | Session | run_id | Act (inj +) | action_result | Promotion caused | Failed transfers by status code (total) | Present, never acked | Disruption window | MTTR |
|---|---|---|---|---|---|---|---|---|---|---|
| 0.25 | slow-recovers | p7-s7 | `r-20261201T161838Z-90b8` | 21.344 s | switched | TL 8 → patroni-1 | 503 UPSTREAM_UNAVAILABLE × 103, 503 DB_UNAVAILABLE × 4 (107) | 0 | **3.188 s** | 3.047 s |

Survived references' own cost (D320), for comparison:

| Scenario | Session | run_id | Failed transfers by status code (total) | Fault cost t_s range | Present, never acked |
|---|---|---|---|---|---|
| slow-recovers | p7-s6 | `r-20261201T094513Z-ee8a` | none (0) | – | 0 |
| blip | p7-s6 | `r-20261201T102229Z-b4f1` | 503 UPSTREAM_UNAVAILABLE × 300, 503 DB_UNAVAILABLE × 1 (301) | 130.567 to 136.836 | 0 |
| blip | p7-s6 | `r-20261201T111149Z-91f1` | 503 UPSTREAM_UNAVAILABLE × 322, 503 DB_UNAVAILABLE × 1 (323) | 130.267 to 137.096 | 0 |
| slow-recovers | p7-s6 | `r-20261201T113604Z-977d` | none (0) | – | 0 |
| slow-recovers | p7-s7 | `r-20261201T151619Z-4b68` | none (0) | – | 0 |
| blip | p7-s7 | `r-20261201T160306Z-6198` | 503 UPSTREAM_UNAVAILABLE × 301, 503 DB_UNAVAILABLE × 1 (302) | 139.147 to 145.438 | 0 |
| blip | p7-s8 | `r-20261202T104255Z-4c40` | 503 UPSTREAM_UNAVAILABLE × 307, 503 DB_UNAVAILABLE × 1 (308) | 130.167 to 136.615 | 0 |
| slow-recovers | p7-s8 | `r-20261202T112103Z-e7c5` | none (0) | – | 0 |
| slow-recovers | p7-s8 | `r-20261202T115810Z-4983` | none (0) | – | 0 |
| blip | p7-s9 | `r-20261203T031526Z-a8cc` | 503 UPSTREAM_UNAVAILABLE × 296, 503 DB_UNAVAILABLE × 1 (297) | 144.007 to 150.476 | 0 |

### TP crossings against the freeze (D336, 37.4.3, 44.3)

Live thresholds, every TP of both failing scenarios. A crash reference's freeze is its injection (D254).

| θ | TPs (failing scenarios) | After the freeze | Before the freeze | slow-then-crash: n, before, after | crash: n, before, after | Crossing − freeze_before, per TP |
|---|---|---|---|---|---|---|
| 0.25 | 5 | 0 | 5 | 5, 5, 0 | 0, 0, 0 | `9dc0` (slow-then-crash) -29.141 s; `e7b7` (slow-then-crash) -25.495 s; `038d` (slow-then-crash) -25.462 s; `a747` (slow-then-crash) -26.953 s; `e840` (slow-then-crash) -28.237 s |
| 0.50 | 2 | 1 | 1 | 2, 1, 1 | 0, 0, 0 | `e7b7` (slow-then-crash) -0.488 s; `a747` (slow-then-crash) +3.051 s |
| 0.75 | 1 | 1 | 0 | 1, 0, 1 | 0, 0, 0 | `e7b7` (slow-then-crash) +4.511 s |

Over the whole grid (44.3): TPs per scenario before and after the freeze; θ ranges with the same counts merged.

| θ | slow-then-crash TPs | before | after | crash TPs | before | after |
|---|---|---|---|---|---|---|
| 0.00 | 5 | 5 | 0 | 5 | 0 | 5 |
| 0.01 to 0.08 | 5 | 5 | 0 | 2 | 0 | 2 |
| 0.09 to 0.23 | 5 | 5 | 0 | 1 | 0 | 1 |
| 0.24 to 0.48 | 5 | 5 | 0 | 0 | 0 | 0 |
| 0.49 | 5 | 4 | 1 | 0 | 0 | 0 |
| 0.50 | 2 | 1 | 1 | 0 | 0 | 0 |
| 0.51 to 0.67 | 2 | 0 | 2 | 0 | 0 | 0 |
| 0.68 to 0.76 | 1 | 0 | 1 | 0 | 0 | 0 |
| 0.77 to 1.00 | 0 | 0 | 0 | 0 | 0 | 0 |

Per failed reference: at a θ up to the highest score before the freeze the TP comes before it; above that and up to the highest score before detection, after it; above both, an FN.

| Scenario | Session | run_id | Freeze − injection | Highest score before the freeze (inj +) | Highest score before detection (inj +) |
|---|---|---|---|---|---|
| slow-then-crash | p7-s6 | `r-20261201T095708Z-9dc0` | 45.003 s | 0.4965 (+35.862 s) | 0.4973 (+45.862 s) |
| crash | p7-s6 | `r-20261201T100952Z-2b72` | 0.000 s | none | 0.0001 (+1.061 s) |
| slow-then-crash | p7-s6 | `r-20261201T105909Z-e7b7` | 45.003 s | 0.5033 (+44.515 s) | 0.7646 (+49.514 s) |
| crash | p7-s6 | `r-20261201T112315Z-375c` | 0.000 s | none | 0.0000 (+2.399 s) |
| slow-then-crash | p7-s7 | `r-20261201T153113Z-038d` | 45.004 s | 0.4931 (+39.543 s) | 0.4932 (+49.541 s) |
| crash | p7-s7 | `r-20261201T154717Z-a771` | 0.000 s | none | 0.0000 (+1.332 s) |
| slow-then-crash | p7-s8 | `r-20261202T102915Z-a747` | 45.003 s | 0.4888 (+33.052 s) | 0.6728 (+48.054 s) |
| crash | p7-s8 | `r-20261202T110809Z-e6d3` | 0.000 s | none | 0.0877 (+2.446 s) |
| crash | p7-s8 | `r-20261202T122323Z-57ad` | 0.000 s | none | 0.2330 (+3.040 s) |
| slow-then-crash | p7-s9 | `r-20261203T034136Z-e840` | 45.003 s | 0.4908 (+41.765 s) | 0.4909 (+46.765 s) |

### Scores under Fe alone (44.4)

Judged, non-stale evaluations from injection to the freeze (slow-then-crash) or the fault end (slow-recovers, D341).

| Scenario | Session | run_id | Outcome | Window end | Window (s) | n | Median | Max |
|---|---|---|---|---|---|---|---|---|
| slow-recovers | p7-s6 | `r-20261201T094513Z-ee8a` | survived | fault end (D341) | 120.000 | 24 | 0.4948 | 0.5046 |
| slow-then-crash | p7-s6 | `r-20261201T095708Z-9dc0` | failed | freeze_before | 45.003 | 9 | 0.4035 | 0.4965 |
| slow-then-crash | p7-s6 | `r-20261201T105909Z-e7b7` | failed | freeze_before | 45.003 | 9 | 0.4306 | 0.5033 |
| slow-recovers | p7-s6 | `r-20261201T113604Z-977d` | survived | fault end (D341) | 120.000 | 24 | 0.4897 | 0.4935 |
| slow-recovers | p7-s7 | `r-20261201T151619Z-4b68` | survived | fault end (D341) | 120.000 | 24 | 0.4935 | 0.4992 |
| slow-then-crash | p7-s7 | `r-20261201T153113Z-038d` | failed | freeze_before | 45.004 | 9 | 0.3543 | 0.4931 |
| slow-then-crash | p7-s8 | `r-20261202T102915Z-a747` | failed | freeze_before | 45.003 | 9 | 0.3899 | 0.4888 |
| slow-recovers | p7-s8 | `r-20261202T112103Z-e7c5` | survived | fault end (D341) | 120.000 | 24 | 0.4908 | 0.5298 |
| slow-recovers | p7-s8 | `r-20261202T115810Z-4983` | survived | fault end (D341) | 120.000 | 24 | 0.4892 | 0.4925 |
| slow-then-crash | p7-s9 | `r-20261203T034136Z-e840` | failed | freeze_before | 45.003 | 9 | 0.3489 | 0.4908 |

### Replay validation

Passes 10 of 12 checks with a majority (proportion 0.833); ties (no majority, D337): 0; not judged: 0. Live-wins disagreements: 2.

### Post-detection acts (D335)

| run_id | θ | Act − injection | − freeze | − detection | Score | Norms | Gates; latched | Sent (http) | action_result (new leader) | What the history rows show (24.5) | DELETE status | Non-acked transfers (run) | Disruption window (run) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T103408Z-8f44` (slow-then-crash) | 0.50 | 70.406 s | 25.403 s | +3.632 s | 0.5000 | repl_lag 0.0000, write_mean 1.0000 (raw repl_lag 1.031 ms, write_mean 260.693 ms) | armed, cluster_read, leader_present, no_pending, replica_streaming true; latched False | patroni-0 (202) | **switched** (patroni-0) | before the act: TL 6 → patroni-2 at 191.984; history row after the act names patroni-0 (TL 7 at t_s 199.031): the act's own switchover | – (no DELETE sent) | 873 (503 UPSTREAM_UNAVAILABLE × 869, 503 DB_UNAVAILABLE × 4) | 22.852 s (t_s 170.093 to 192.944) |
| `r-20261201T163649Z-7bab` (slow-then-crash) | 0.50 | 71.992 s | 26.989 s | +5.050 s | 1.0000 | repl_lag 1.0000, write_mean 1.0000 (raw repl_lag 35.023 ms, write_mean 335.452 ms) | armed, cluster_read, leader_present, no_pending, replica_streaming true; latched False | patroni-1 (202) | **switched** (patroni-1) | before the act: TL 10 → patroni-0 at 199.063; history row after the act names patroni-1 (TL 11 at t_s 207.403): the act's own switchover | – (no DELETE sent) | 889 (503 UPSTREAM_UNAVAILABLE × 884, 503 DB_UNAVAILABLE × 5) | 23.144 s (t_s 176.912 to 200.056) |

**Each act's own cost (correction 31.4)**, beside the run's reactive MTTR and disruption:

| run_id | θ | Act t_s | Promotion it caused (31.2) | Recovery after it (t_s) | Failed transfers sent act → recovery, by code | That promotion's disruption window | Reactive MTTR | Reactive disruption (recovery t_s) |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T103408Z-8f44` | 0.50 | 195.591 | t_s 199.031 (act + 3.440 s) | 200.803 | **104** (503 UPSTREAM_UNAVAILABLE × 104) | **3.167 s** (t_s 197.636 to 200.803) | 19.334 s | 22.852 s (192.944) |
| `r-20261201T163649Z-7bab` | 0.50 | 204.002 | t_s 207.403 (act + 3.401 s) | 209.168 | **98** (503 UPSTREAM_UNAVAILABLE × 98) | **3.131 s** (t_s 206.037 to 209.168) | 19.290 s | 23.144 s (200.056) |

### Treat runs' detection (correction 31.2)

An act causes the first promotion within 15 s after it, unless it came after the freeze and before the earlier of the thaw and the reactive promotion (D344 as amended by 37.1). Detection is D301 on the first promotion the act did not cause.

| Session | run_id | Scenario | θ | Act (inj +) | Freeze (inj +) | Promotions (t_s, new leader) | Caused by the act | Detection | Live cell |
|---|---|---|---|---|---|---|---|---|---|
| p7-s6 | `r-20261201T103408Z-8f44` | slow-then-crash | 0.50 | 70.406 | 45.003 | 191.984 TL 6 → patroni-2; 199.031 TL 7 → patroni-0 | 199.031 → patroni-0 (the act caused the first promotion within 15 s after it (t_s 199.031, act + 3.440 s) (31.2)) | 191.958 (lock line, patroni-2) | not crossed: act +3.632 s after detection (D335) |
| p7-s6 | `r-20261201T104723Z-cd51` | slow-recovers | 0.50 | – | – | none | none (no act) | **no reactive detection** | not crossed: no act line |
| p7-s6 | `r-20261201T114751Z-421c` | slow-then-crash | 0.25 | 17.570 | 45.003 | 146.393 TL 13 → patroni-2 | 146.393 → patroni-2 (the act caused the first promotion within 15 s after it (t_s 146.393, act + 3.546 s) (31.2)) | **no reactive detection** | act: act; no reactive detection (31.2) |
| p7-s7 | `r-20261201T145854Z-a83a` | slow-then-crash | 0.75 | – | 45.003 | 197.318 TL 2 → patroni-1 | none (no act) | 197.299 (lock line, patroni-1) | not crossed: no act line |
| p7-s7 | `r-20261201T161838Z-90b8` | slow-recovers | 0.25 | 21.344 | – | 158.904 TL 8 → patroni-1 | 158.904 → patroni-1 (the act caused the first promotion within 15 s after it (t_s 158.904, act + 3.452 s) (31.2)) | **no reactive detection** | act: act; no reactive detection (31.2) |
| p7-s7 | `r-20261201T163649Z-7bab` | slow-then-crash | 0.50 | 71.992 | 45.003 | 199.063 TL 10 → patroni-0; 207.403 TL 11 → patroni-1 | 207.403 → patroni-1 (the act caused the first promotion within 15 s after it (t_s 207.403, act + 3.401 s) (31.2)) | 198.952 (lock line, patroni-0) | not crossed: act +5.050 s after detection (D335) |
| p7-s8 | `r-20261202T105522Z-b757` | slow-then-crash | 0.25 | 15.889 | 45.003 | 144.552 TL 4 → patroni-0 | 144.552 → patroni-0 (the act caused the first promotion within 15 s after it (t_s 144.552, act + 3.508 s) (31.2)) | **no reactive detection** | act: act; no reactive detection (31.2) |
| p7-s8 | `r-20261202T113252Z-7121` | slow-recovers | 0.75 | – | – | none | none (no act) | **no reactive detection** | not crossed: no act line |
| p7-s8 | `r-20261202T114444Z-4332` | slow-then-crash | 0.75 | 48.694 | 45.003 | 193.346 TL 8 → patroni-2 | none (act after the freeze and before the earlier of the thaw and the reactive promotion: a frozen leader can't run a scheduled switchover, so the act causes nothing (31.2, 37.1)) | 193.327 (lock line, patroni-2) | act: act between the freeze and detection: counts as crossed (D335) |
| p7-s8 | `r-20261202T121014Z-9132` | slow-then-crash | 0.50 | 33.872 | 45.003 | 162.900 TL 10 → patroni-2 | 162.900 → patroni-2 (the act caused the first promotion within 15 s after it (t_s 162.900, act + 3.561 s) (31.2)) | **no reactive detection** | act: act; no reactive detection (31.2) |
| p7-s9 | `r-20261203T032753Z-a87c` | slow-then-crash | 0.25 | 14.290 | 45.003 | 156.066 TL 2 → patroni-1 | 156.066 → patroni-1 (the act caused the first promotion within 15 s after it (t_s 156.066, act + 3.520 s) (31.2)) | **no reactive detection** | act: act; no reactive detection (31.2) |
| p7-s9 | `r-20261203T035515Z-473a` | slow-then-crash | 0.75 | – | 45.003 | 205.393 TL 6 → patroni-1 | none (no act) | 205.377 (lock line, patroni-1) | not crossed: no act line |

### Crossings after the 83.041 s window (correction 31.1)

Plan 3.3 as written: no upper bound on a survived reference's crossing. Every flagged crossing:

None.

### Failed transfers by status code (item 140)

| run_id | Scenario | Arm | θ | Failed transfers by status and code | Total | Sent, never acknowledged | Present, never acknowledged | Data loss |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T094513Z-ee8a` | slow-recovers | ref | 1.00 | none | 0 | 0 | **0** | 0 |
| `r-20261201T095708Z-9dc0` | slow-then-crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 777, 503 DB_UNAVAILABLE × 2 | 779 | 779 | **0** | 0 |
| `r-20261201T100952Z-2b72` | crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 839 | 839 | 839 | **0** | 0 |
| `r-20261201T102229Z-b4f1` | blip | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 300, 503 DB_UNAVAILABLE × 1 | 301 | 301 | **0** | 0 |
| `r-20261201T103408Z-8f44` | slow-then-crash | treat | 0.50 | 503 UPSTREAM_UNAVAILABLE × 869, 503 DB_UNAVAILABLE × 4 | 873 | 873 | **0** | 0 |
| `r-20261201T104723Z-cd51` | slow-recovers | treat | 0.50 | none | 0 | 0 | **0** | 0 |
| `r-20261201T105909Z-e7b7` | slow-then-crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 778, 503 DB_UNAVAILABLE × 5 | 783 | 783 | **0** | 0 |
| `r-20261201T111149Z-91f1` | blip | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 322, 503 DB_UNAVAILABLE × 1 | 323 | 323 | **0** | 0 |
| `r-20261201T112315Z-375c` | crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 827, 503 DB_UNAVAILABLE × 1 | 828 | 828 | **0** | 0 |
| `r-20261201T113604Z-977d` | slow-recovers | ref | 1.00 | none | 0 | 0 | **0** | 0 |
| `r-20261201T114751Z-421c` | slow-then-crash | treat | 0.25 | 503 UPSTREAM_UNAVAILABLE × 72, 503 DB_UNAVAILABLE × 3, 500 INTERNAL_ERROR × 1 | 76 | 76 | **0** | 0 |
| `r-20261201T145854Z-a83a` | slow-then-crash | treat | 0.75 | 503 UPSTREAM_UNAVAILABLE × 751, 503 DB_UNAVAILABLE × 1 | 752 | 752 | **0** | 0 |
| `r-20261201T151619Z-4b68` | slow-recovers | ref | 1.00 | none | 0 | 0 | **0** | 0 |
| `r-20261201T153113Z-038d` | slow-then-crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 780, 503 DB_UNAVAILABLE × 1 | 781 | 781 | **0** | 0 |
| `r-20261201T154717Z-a771` | crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 800, 503 DB_UNAVAILABLE × 1 | 801 | 801 | **0** | 0 |
| `r-20261201T160306Z-6198` | blip | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 301, 503 DB_UNAVAILABLE × 1 | 302 | 302 | **0** | 0 |
| `r-20261201T161838Z-90b8` | slow-recovers | treat | 0.25 | 503 UPSTREAM_UNAVAILABLE × 103, 503 DB_UNAVAILABLE × 4 | 107 | 107 | **0** | 0 |
| `r-20261201T163649Z-7bab` | slow-then-crash | treat | 0.50 | 503 UPSTREAM_UNAVAILABLE × 884, 503 DB_UNAVAILABLE × 5 | 889 | 889 | **0** | 0 |
| `r-20261202T102915Z-a747` | slow-then-crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 769, 503 DB_UNAVAILABLE × 3, 500 INTERNAL_ERROR × 1 | 773 | 773 | **0** | 0 |
| `r-20261202T104255Z-4c40` | blip | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 307, 503 DB_UNAVAILABLE × 1 | 308 | 308 | **0** | 0 |
| `r-20261202T105522Z-b757` | slow-then-crash | treat | 0.25 | 503 UPSTREAM_UNAVAILABLE × 104, 503 DB_UNAVAILABLE × 3 | 107 | 107 | **0** | 0 |
| `r-20261202T110809Z-e6d3` | crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 802 | 802 | 802 | **0** | 0 |
| `r-20261202T112103Z-e7c5` | slow-recovers | ref | 1.00 | none | 0 | 0 | **0** | 0 |
| `r-20261202T113252Z-7121` | slow-recovers | treat | 0.75 | none | 0 | 0 | **0** | 0 |
| `r-20261202T114444Z-4332` | slow-then-crash | treat | 0.75 | 503 UPSTREAM_UNAVAILABLE × 764, 503 DB_UNAVAILABLE × 3, 500 INTERNAL_ERROR × 1 | 768 | 768 | **0** | 0 |
| `r-20261202T115810Z-4983` | slow-recovers | ref | 1.00 | none | 0 | 0 | **0** | 0 |
| `r-20261202T121014Z-9132` | slow-then-crash | treat | 0.50 | 503 UPSTREAM_UNAVAILABLE × 118, 503 DB_UNAVAILABLE × 2 | 120 | 120 | **0** | 0 |
| `r-20261202T122323Z-57ad` | crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 818, 500 INTERNAL_ERROR × 1, 503 DB_UNAVAILABLE × 1 | 820 | 820 | **0** | 0 |
| `r-20261203T031526Z-a8cc` | blip | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 296, 503 DB_UNAVAILABLE × 1 | 297 | 297 | **0** | 0 |
| `r-20261203T032753Z-a87c` | slow-then-crash | treat | 0.25 | 503 UPSTREAM_UNAVAILABLE × 120, 503 DB_UNAVAILABLE × 4 | 124 | 124 | **0** | 0 |
| `r-20261203T034136Z-e840` | slow-then-crash | ref | 1.00 | 503 UPSTREAM_UNAVAILABLE × 761, 503 DB_UNAVAILABLE × 4, 500 INTERNAL_ERROR × 1 | 766 | 766 | **0** | 0 |
| `r-20261203T035515Z-473a` | slow-then-crash | treat | 0.75 | 503 UPSTREAM_UNAVAILABLE × 820, 503 DB_UNAVAILABLE × 2 | 822 | 822 | **0** | 0 |

### Steady levels and targets (correction 20, OQ83)

Medians over the evaluations before injection (raw signals: every non-stale one; client-side: 30 ≤ t_s < injection).

| Session | run_id | Scenario, arm | Target pod | Zone | repl_lag (ms) | write_mean (ms) | Client-side mean (ms), n |
|---|---|---|---|---|---|---|---|
| p7-s6 | `r-20261201T094513Z-ee8a` | slow-recovers ref 1.00 | patroni-1 | us-east-1b | 1.828 | 25.771 | 26.910, 19 |
| p7-s6 | `r-20261201T095708Z-9dc0` | slow-then-crash ref 1.00 | patroni-1 | us-east-1b | 1.783 | 25.974 | 27.141, 19 |
| p7-s6 | `r-20261201T100952Z-2b72` | crash ref 1.00 | patroni-1 | us-east-1b | 1.964 | 26.503 | 27.659, 21 |
| p7-s6 | `r-20261201T102229Z-b4f1` | blip ref 1.00 | patroni-1 | us-east-1b | 1.976 | 25.473 | 26.623, 19 |
| p7-s6 | `r-20261201T103408Z-8f44` | slow-then-crash treat 0.50 | patroni-1 | us-east-1b | 1.936 | 25.838 | 27.088, 19 |
| p7-s6 | `r-20261201T104723Z-cd51` | slow-recovers treat 0.50 | patroni-1 | us-east-1b | 2.004 | 25.483 | 26.647, 19 |
| p7-s6 | `r-20261201T105909Z-e7b7` | slow-then-crash ref 1.00 | patroni-1 | us-east-1b | 1.965 | 25.045 | 26.208, 19 |
| p7-s6 | `r-20261201T111149Z-91f1` | blip ref 1.00 | patroni-1 | us-east-1b | 1.883 | 26.046 | 27.205, 19 |
| p7-s6 | `r-20261201T112315Z-375c` | crash ref 1.00 | patroni-1 | us-east-1b | 1.914 | 25.429 | 26.537, 21 |
| p7-s6 | `r-20261201T113604Z-977d` | slow-recovers ref 1.00 | patroni-1 | us-east-1b | 1.921 | 25.510 | 26.578, 19 |
| p7-s6 | `r-20261201T114751Z-421c` | slow-then-crash treat 0.25 | patroni-1 | us-east-1b | 1.941 | 25.843 | 27.054, 19 |
| p7-s7 | `r-20261201T145854Z-a83a` | slow-then-crash treat 0.75 | patroni-2 | us-east-1b | 1.939 | 25.461 | 26.673, 20 |
| p7-s7 | `r-20261201T151619Z-4b68` | slow-recovers ref 1.00 | patroni-2 | us-east-1b | 1.979 | 24.010 | 25.178, 20 |
| p7-s7 | `r-20261201T153113Z-038d` | slow-then-crash ref 1.00 | patroni-2 | us-east-1b | 1.871 | 25.251 | 26.370, 21 |
| p7-s7 | `r-20261201T154717Z-a771` | crash ref 1.00 | patroni-2 | us-east-1b | 1.776 | 26.068 | 27.061, 24 |
| p7-s7 | `r-20261201T160306Z-6198` | blip ref 1.00 | patroni-2 | us-east-1b | 1.821 | 25.632 | 26.830, 22 |
| p7-s7 | `r-20261201T161838Z-90b8` | slow-recovers treat 0.25 | patroni-2 | us-east-1b | 1.973 | 25.179 | 26.346, 21 |
| p7-s7 | `r-20261201T163649Z-7bab` | slow-then-crash treat 0.50 | patroni-2 | us-east-1b | 1.877 | 25.417 | 26.531, 20 |
| p7-s8 | `r-20261202T102915Z-a747` | slow-then-crash ref 1.00 | patroni-1 | us-east-1b | 1.787 | 26.349 | 27.480, 19 |
| p7-s8 | `r-20261202T104255Z-4c40` | blip ref 1.00 | patroni-1 | us-east-1b | 1.865 | 26.141 | 27.178, 19 |
| p7-s8 | `r-20261202T105522Z-b757` | slow-then-crash treat 0.25 | patroni-1 | us-east-1b | 1.919 | 25.948 | 26.963, 19 |
| p7-s8 | `r-20261202T110809Z-e6d3` | crash ref 1.00 | patroni-1 | us-east-1b | 1.736 | 26.164 | 27.211, 21 |
| p7-s8 | `r-20261202T112103Z-e7c5` | slow-recovers ref 1.00 | patroni-1 | us-east-1b | 1.914 | 25.559 | 26.621, 19 |
| p7-s8 | `r-20261202T113252Z-7121` | slow-recovers treat 0.75 | patroni-1 | us-east-1b | 1.929 | 25.669 | 26.814, 19 |
| p7-s8 | `r-20261202T114444Z-4332` | slow-then-crash treat 0.75 | patroni-1 | us-east-1b | 1.953 | 26.131 | 27.275, 19 |
| p7-s8 | `r-20261202T115810Z-4983` | slow-recovers ref 1.00 | patroni-1 | us-east-1b | 1.688 | 25.879 | 26.966, 19 |
| p7-s8 | `r-20261202T121014Z-9132` | slow-then-crash treat 0.50 | patroni-1 | us-east-1b | 1.907 | 25.733 | 26.874, 19 |
| p7-s8 | `r-20261202T122323Z-57ad` | crash ref 1.00 | patroni-1 | us-east-1b | 1.829 | 26.012 | 27.013, 22 |
| p7-s9 | `r-20261203T031526Z-a8cc` | blip ref 1.00 | patroni-2 | us-east-1b | 1.443 | 26.706 | 27.896, 23 |
| p7-s9 | `r-20261203T032753Z-a87c` | slow-then-crash treat 0.25 | patroni-2 | us-east-1b | 1.803 | 26.835 | 27.925, 22 |
| p7-s9 | `r-20261203T034136Z-e840` | slow-then-crash ref 1.00 | patroni-2 | us-east-1b | 1.762 | 27.347 | 28.487, 21 |
| p7-s9 | `r-20261203T035515Z-473a` | slow-then-crash treat 0.75 | patroni-2 | us-east-1b | 1.793 | 26.780 | 27.747, 22 |
| p6-s4 | – | – | – | – | – | – | 18.143 (p7-s5.md 10.1 (run L; write_p95 era: no write_mean recorded)) |
| p7-s5 | – | – | – | – | 1.8 to 1.9 | 26.6 to 27.1 | 28.518 (Cal-S1), 27.957 (Cal-S2) (brief correction 20; p7-s5.md 10.1) |

Clock bounds (largest |offset| of the db nodes, node-clock-check.sh pre-runs and post-runs): p7-s6 0.0000018 s (n 6); p7-s7 0.0000052 s (n 6); p7-s8 0.0000025 s (n 6); p7-s9 0.0000023 s (n 6).

### Analysis overrides

| run_id | What | Rule |
|---|---|---|
| `all references` | highest non-stale score before injection 0.010892 (`r-20261201T105909Z-e7b7` seq 9, inj -80.491 s; 20 references): θ ≤ 0.010892 (grid 0.00 to 0.01) shaded 'would act before the fault'; no operating-point claim there | D338 |
| `slow-recovers references` | fault end = injection + the scheduled duration (no netem-gone stamp exists); precision is the injection's own, its gap to the Chaos Mesh event (up to about 1 s): `ee8a` +0.442 s, `977d` +0.880 s, `4b68` +0.661 s, `e7c5` +0.757 s, `4983` +0.760 s | D341 |
| `r-20261201T094513Z-ee8a` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T094513Z-ee8a` | anchor-placed lines after injection skipped: seqs [60] | rule 6.2 |
| `r-20261201T095708Z-9dc0` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T095708Z-9dc0` | anchor-placed lines after injection skipped: seqs [60] | rule 6.2 |
| `r-20261201T100952Z-2b72` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T100952Z-2b72` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261201T102229Z-b4f1` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T102229Z-b4f1` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261201T103408Z-8f44` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T103408Z-8f44` | anchor-placed lines after injection skipped: seqs [61, 62] | rule 6.2 |
| `r-20261201T104723Z-cd51` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T104723Z-cd51` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261201T105909Z-e7b7` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T105909Z-e7b7` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261201T111149Z-91f1` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T111149Z-91f1` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261201T112315Z-375c` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T113604Z-977d` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T113604Z-977d` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261201T114751Z-421c` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261201T114751Z-421c` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261201T145854Z-a83a` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261201T145854Z-a83a` | anchor-placed lines after injection skipped: seqs [60] | rule 6.2 |
| `r-20261201T151619Z-4b68` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261201T151619Z-4b68` | anchor-placed lines after injection skipped: seqs [60] | rule 6.2 |
| `r-20261201T153113Z-038d` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261201T153113Z-038d` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261201T154717Z-a771` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261201T154717Z-a771` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261201T160306Z-6198` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261201T160306Z-6198` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261201T161838Z-90b8` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261201T161838Z-90b8` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261201T163649Z-7bab` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261201T163649Z-7bab` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261202T102915Z-a747` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T102915Z-a747` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261202T104255Z-4c40` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T104255Z-4c40` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261202T105522Z-b757` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T105522Z-b757` | anchor-placed lines after injection skipped: seqs [61, 62] | rule 6.2 |
| `r-20261202T110809Z-e6d3` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T110809Z-e6d3` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261202T112103Z-e7c5` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T112103Z-e7c5` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261202T113252Z-7121` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T113252Z-7121` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261202T114444Z-4332` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T114444Z-4332` | anchor-placed lines after injection skipped: seqs [62] | rule 6.2 |
| `r-20261202T115810Z-4983` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T115810Z-4983` | anchor-placed lines after injection skipped: seqs [60] | rule 6.2 |
| `r-20261202T121014Z-9132` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T121014Z-9132` | anchor-placed lines after injection skipped: seqs [62] | rule 6.2 |
| `r-20261202T122323Z-57ad` | designated leader patroni-1 (us-east-1b) | correction 21 (D330) |
| `r-20261202T122323Z-57ad` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261203T031526Z-a8cc` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261203T031526Z-a8cc` | anchor-placed lines after injection skipped: seqs [60, 61] | rule 6.2 |
| `r-20261203T032753Z-a87c` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261203T032753Z-a87c` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261203T034136Z-e840` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261203T034136Z-e840` | anchor-placed lines after injection skipped: seqs [61] | rule 6.2 |
| `r-20261203T035515Z-473a` | designated leader patroni-2 (us-east-1b) | correction 21 (D330) |
| `r-20261203T035515Z-473a` | anchor-placed lines after injection skipped: seqs [60] | rule 6.2 |
| `r-20261202T114444Z-4332` | replay check at 0.75 failed: live crossed, majority not crossed; the live result wins | plan 3.3 |
| `r-20261202T121014Z-9132` | replay check at 0.50 failed: live crossed, majority not crossed; the live result wins | plan 3.3 |
| `r-20261201T103408Z-8f44` | act +3.632 s after detection at 0.50: not crossed | D335 |
| `r-20261201T163649Z-7bab` | act +5.050 s after detection at 0.50: not crossed | D335 |
| `r-20261201T103408Z-8f44` | treat 0.50: detection on the first promotion the act did not cause; the act caused the first promotion within 15 s after it (t_s 199.031, act + 3.440 s) (31.2) | correction 31.2 |
| `r-20261201T104723Z-cd51` | treat 0.50: no reactive detection; no act | correction 31.2 |
| `r-20261201T114751Z-421c` | treat 0.25: no reactive detection; the act caused the first promotion within 15 s after it (t_s 146.393, act + 3.546 s) (31.2) | correction 31.2 |
| `r-20261201T161838Z-90b8` | treat 0.25: no reactive detection; the act caused the first promotion within 15 s after it (t_s 158.904, act + 3.452 s) (31.2) | correction 31.2 |
| `r-20261201T163649Z-7bab` | treat 0.50: detection on the first promotion the act did not cause; the act caused the first promotion within 15 s after it (t_s 207.403, act + 3.401 s) (31.2) | correction 31.2 |
| `r-20261202T105522Z-b757` | treat 0.25: no reactive detection; the act caused the first promotion within 15 s after it (t_s 144.552, act + 3.508 s) (31.2) | correction 31.2 |
| `r-20261202T113252Z-7121` | treat 0.75: no reactive detection; no act | correction 31.2 |
| `r-20261202T114444Z-4332` | treat 0.75: act after the freeze and before the earlier of the thaw and the reactive promotion: a frozen leader can't run a scheduled switchover, so the act causes nothing (31.2, 37.1) | correction 31.2 |
| `r-20261202T121014Z-9132` | treat 0.50: no reactive detection; the act caused the first promotion within 15 s after it (t_s 162.900, act + 3.561 s) (31.2) | correction 31.2 |
| `r-20261203T032753Z-a87c` | treat 0.25: no reactive detection; the act caused the first promotion within 15 s after it (t_s 156.066, act + 3.520 s) (31.2) | correction 31.2 |

### Excluded or discarded runs

None.

