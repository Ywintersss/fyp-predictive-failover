# P7 Stop D: replay, classification, reports and plots (interim 3, 18 of 25)

Date: 1 Dec 2026 (UTC); interim 3 on 2 Dec 2026. Brief `docs/briefs/CC_Brief_P7_Experiment.md` Section 5 and corrections 22 and 23 (`c2848d3`), with rulings D335 to D337; interim 2 applies correction 24 (`860a4e2`), rulings D338 to D341. Offline: no EKS session was running. `git worktree list` at the start: one worktree, `/home/shawn/projects/fyp-predictive-failover c2848d3 [main]`.

**Interim status.** This covers EKS sessions 6 and 7: 18 runs (11 + 7) of the committed 25. Session 8's 7 runs are still to come. Every figure is EKS, n = 1 per run. The counts are small: 6 failed and 6 survived references, and 6 live runs. Read every rate with its n.

**Interim 3 (correction 31, `446e1ee`).** Section 4's three open items are now ruled:
- **31.1:** plan 3.3 stands, with no upper bound. A crossing after inj + 83.041 s keeps its flag, and every flagged crossing is listed. There are none in sessions 6 and 7.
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
| `scripts/stop_d_checks.py` | The full checks over docs/evidence (correction 23.7), through the whole pipeline. |
| `pyproject.toml` | ruff: E501 ignored in `report.py` only (Markdown table rows). No dependency changed; `uv.lock` unchanged. |

**Tests:** `uv run --frozen pytest`: **99 passed** (52 Stop A + 47 Stop D). `ruff check` clean, `ruff format` applied.

**Outputs, all in `docs/evidence/p7/stop-d/` (git-ignored, like all evidence):**
- `p7-d-tables.md` (the tables below);
- `p7-d-report.json`;
- `stop-d-checks.txt`;
- `plots/<run_id>-<scenario>-<arm>.png` (18 plots; a treat run's plot marks its reactive detection under 31.2 and the promotion its act caused);
- `plots/rates.png`;
- `plots/tradeoff.png`.

**Backup (24.6), of interim 2's outputs:** copied to `D:\Projects\FYP\Backup\stop-d-20261201\`. That is 16 files, 1,766,829 bytes, with a sha256 manifest inside (`MANIFEST.sha256`) and beside it (`stop-d-20261201.sha256`). Re-hashing the copy: 0 mismatches.

## 3. Correction 23.7: what p7-s6.md implies, against the code

`scripts/stop_d_checks.py` over docs/evidence: **6 PASS, 1 DIFFERS (documented)** on session 6. Interim 3 adds 6 checks of correction 31 over sessions 6 and 7, all PASS (Section 5). The table below is session 6 alone, as 23.7 asked. With session 7's references added, runs 5 and 6's checks at 0.50 have a majority and pass (Section 8).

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
11. **D340's "acted before the freeze"** means a live act that counts under D335 and whose time is before the run's own freeze_before. For a scenario with no freeze, any counted act qualifies: session 7's run 6 (slow-recovers 0.25, 3.047 s, n 1).
12. **31.2's lock line for a later promotion** must come after the previous promotion's row. Otherwise a member promoted twice in one run would get its first promotion's lock line. No run in sessions 6 and 7 has that case; a pure test covers it.
13. **31.2 with an anchor-placed act line:** the cause is not judged and there is no detection (rule 6.2), and classify already leaves such a run "not judged". There are none.
14. **31.2's frozen gap has no end at the thaw.** The ruling says "after the freeze and before the reactive promotion". A `blip` treat run acting after its thaw would, read literally, cause nothing even though the leader is no longer frozen. No blip treat run is in the 25, so the code follows the ruling's words, and the case is noted here.
15. **31.3 with both a refusal and an act.** If a counted act follows an earlier `skip_gate`, the check keeps the act's time (D335's "first act line"), and the earlier refusal is listed under overrides. A refusal after the run's detection is not a crossing (D335 applied alike). If a refusal before detection is followed by an act after it, the run is "crossed, refused" and its act still goes in the post-detection table. There are none in sessions 6 and 7.
16. **31.4's recovery** is the wrapped end point for the promotion the act caused, as for every other non-crash run. If the reactive outage had not recovered by the act, the windows would overlap, so the reactive recovery time is shown beside them. Neither run overlaps.
17. **Interim 3 runs on sessions 6 and 7 together** (`--session p7-s6 --session p7-s7`). Session 7's three references per class give majorities where session 6 had ties.

## 7. What the interim numbers say (n small; indicative only)

Sessions 6 and 7 together, 18 runs.

- **References:** 6 failed (slow-then-crash ×3, crash ×3) and 6 survived (slow-recovers ×3, blip ×3). Validity passes in all 18 runs; nothing is excluded.
- **D338:** θ 0.00 and 0.01 would act before the fault. The highest steady score is unchanged by session 7: 0.0109, in session 6's run 7.
- **θ 0.25:**
  - TP 3: all slow-then-crash. Lead times 51, 48 and 47 s; crossings 29.1, 25.5 and 25.5 s before the freeze.
  - FN 3: crash.
  - **FP 6 of 6.** Blip crossings come 3.3, 3.3 and 6.9 s after the thaw. Slow-recovers crossings come 13.5 to 23.2 s after injection, during the fault.
  - Both live checks pass: session 6 run 11 (slow-then-crash, inj + 17.570 s) and session 7 run 6 (slow-recovers, inj + 21.344 s, a live false positive).
  - Proactive MTTR: slow-then-crash **2.102 s (n 1)** against the reference arm's 19.603 s (n 3); slow-recovers 3.047 s (n 1, a false positive's cost, no reference MTTR).
- **θ 0.50:**
  - TP 1: session 6 run 7, lead time 23 s, crossing 0.49 s before the freeze.
  - FN 5.
  - **FP 4 of 6:** the three blips and session 6 run 1.
  - All three live checks pass ("not crossed", majority "not crossed"). The two ties in interim 2 have majorities once session 7's references are in.
  - Session 6 run 5 and session 7 run 7 acted after their reactive detection (D335, 31.2), and each act cost about 3.1 s and about 100 transfers (Section 5).
  - Proactive MTTR: not measured, n = 0.
- **θ 0.75:**
  - TP 1: session 6 run 7, lead time 18 s, crossing 4.51 s *after* the freeze.
  - FN 5.
  - **FP 0 of 6.**
  - Session 7 run 1 did not act; its check passes.
  - Proactive MTTR: not measured, n = 0.
- **The curve:**
  - The FP rate is 6 of 6 from 0.01 to 0.49 and 4 of 6 at 0.50. It is 1 of 6 from 0.51 to 0.53 (session 6 run 4, a blip) and 0 from 0.54.
  - The TP rate is 3 of 6 from 0.01 to 0.49 and 1 of 6 from 0.50 to 0.76 (session 6 run 7 only); it is 0 from 0.77.
  - Session 7's slow-then-crash reference (run 3, `038d`) is FN from 0.50, like session 6's run 2.
  - Crash is FN at every unshaded θ.
- **Validation:** 6 of 6 checks with a majority pass; 0 ties; 0 live-wins disagreements.
- **Item 140:** 0 rows present but never acknowledged in every run. **Data loss:** 0 in every run.

## 8. To finish Stop D

- Section 4's seven items are all ruled (D338 to D341, correction 31).
- Session 8's 7 runs remain (p7-s7.md Section 10.1). Then re-run `fyp-analysis matrix --session p7-s6 --session p7-s7 --session p7-s8`, the plots and `scripts/stop_d_checks.py`; write the final `p7-d.md`; back up `docs/evidence/p7/stop-d/` as 24.6; and print `STOP D DONE`.
- Stop D does no work while session 8 runs (rule 0.1).

---

## 9. Tables (generated: `fyp-analysis matrix --session p7-s6 --session p7-s7`)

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

Rescoring under each run's own set: `ee8a` 0 of 60, `9dc0` 0 of 60, `2b72` 0 of 61, `b4f1` 0 of 61, `8f44` 0 of 61, `cd51` 0 of 61, `e7b7` 0 of 61, `91f1` 0 of 61, `375c` 0 of 60, `977d` 0 of 61, `421c` 0 of 60, `a83a` 0 of 60, `4b68` 0 of 60, `038d` 0 of 61, `a771` 0 of 61, `6198` 0 of 61, `90b8` 0 of 60, `7bab` 0 of 60 (lines whose recomputed score differs from the logged one, of every line with a t_s; Stop A's tolerance is exact equality).

**D338.** Highest non-stale score before injection across the 12 counted references: **0.010892** (`r-20261201T105909Z-e7b7` seq 9, inj -80.491 s). Every θ at or below it is shaded ░ *would act before the fault* (grid 0.00 to 0.01). No operating-point claim is made there.

### θ = 0.25

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 3 | 0 |
| crash | 0 | 3 | 0 | 0 |
| slow-recovers | 0 | 0 | 3 | 0 |
| slow-then-crash | 3 | 0 | 0 | 0 |
| all | 3 | 3 | 6 | 0 |

- FP rate: **1.000** = 6 / 6 (survived references); TP 3, FN 3, TP rate 0.500 of 6.
- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):
  none.

| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T095708Z-9dc0` | slow-then-crash | 15.863 s | 0.3129 | **51** | 51.437 | 0.0000018 s | -29.141 s | lock line |
| `r-20261201T105909Z-e7b7` | slow-then-crash | 19.508 s | 0.3381 | **48** | 47.930 | 0.0000018 s | -25.495 s | lock line |
| `r-20261201T153113Z-038d` | slow-then-crash | 19.541 s | 0.2628 | **47** | 47.008 | 0.0000052 s | -25.462 s | lock line |

Live runs at this θ, promotion − act: `r-20261201T114751Z-421c` 3.546 s, `r-20261201T161838Z-90b8` 3.452 s

| FP (reference) | Scenario | Crossing (inj +) | Score | Fault end t_s | Crossing − fault end | Flags |
|---|---|---|---|---|---|---|
| `r-20261201T094513Z-ee8a` | slow-recovers | 15.893 s | 0.3083 | 245.129 | -104.107 s | – |
| `r-20261201T102229Z-b4f1` | blip | 11.267 s | 0.5056 | 136.567 | 3.263 s | – |
| `r-20261201T111149Z-91f1` | blip | 11.281 s | 0.5004 | 136.253 | 3.277 s | – |
| `r-20261201T113604Z-977d` | slow-recovers | 13.455 s | 0.2521 | 245.956 | -106.545 s | – |
| `r-20261201T151619Z-4b68` | slow-recovers | 23.151 s | 0.3411 | 251.178 | -96.849 s | – |
| `r-20261201T160306Z-6198` | blip | 14.858 s | 0.5000 | 145.113 | 6.854 s | – |

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 20.750 (20.163 to 21.188), n 3 | 22.782 (22.218 to 23.210), n 3 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | 3.047 (3.047 to 3.047), n 1 (`90b8`) | 3.188 (3.188 to 3.188), n 1 (`90b8`) |
| slow-then-crash | 19.603 (19.277 to 20.234), n 3 | 23.270 (23.029 to 23.444), n 3 | 2.102 (2.102 to 2.102), n 1 (`421c`) | 2.269 (2.269 to 2.269), n 1 (`421c`) |

| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |
|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T114751Z-421c` | slow-then-crash | 1 | 17.570 | -27.433 | – | 0.3324 | switched | True | **pass** | live act at inj + 17.570 s, inside [10.863, 24.541] |
| `r-20261201T161838Z-90b8` | slow-recovers | 1 | 21.344 | – | – | 0.3196 | switched | True | **pass** | live act at inj + 21.344 s, inside [8.455, 28.151] |

- `r-20261201T114751Z-421c` against slow-then-crash references at 0.25: `9dc0` TP (+15.863 s), `e7b7` TP (+19.508 s), `038d` TP (+19.541 s); window [10.863, 24.541] s

- `r-20261201T161838Z-90b8` against slow-recovers references at 0.25: `ee8a` FP (+15.893 s), `977d` FP (+13.455 s), `4b68` FP (+23.151 s); window [8.455, 28.151] s

### θ = 0.50

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 3 | 0 |
| crash | 0 | 3 | 0 | 0 |
| slow-recovers | 0 | 0 | 1 | 2 |
| slow-then-crash | 1 | 2 | 0 | 0 |
| all | 1 | 5 | 4 | 2 |

- FP rate: **0.667** = 4 / 6 (survived references); TP 1, FN 5, TP rate 0.167 of 6.
- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):
  none.

| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T105909Z-e7b7` | slow-then-crash | 44.515 s | 0.5033 | **23** | 22.923 | 0.0000018 s | -0.488 s | lock line |

| FP (reference) | Scenario | Crossing (inj +) | Score | Fault end t_s | Crossing − fault end | Flags |
|---|---|---|---|---|---|---|
| `r-20261201T094513Z-ee8a` | slow-recovers | 65.894 s | 0.5036 | 245.129 | -54.106 s | – |
| `r-20261201T102229Z-b4f1` | blip | 11.267 s | 0.5056 | 136.567 | 3.263 s | – |
| `r-20261201T111149Z-91f1` | blip | 11.281 s | 0.5004 | 136.253 | 3.277 s | – |
| `r-20261201T160306Z-6198` | blip | 14.858 s | 0.5000 | 145.113 | 6.854 s | – |

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 20.750 (20.163 to 21.188), n 3 | 22.782 (22.218 to 23.210), n 3 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| slow-then-crash | 19.603 (19.277 to 20.234), n 3 | 23.270 (23.029 to 23.444), n 3 | not measured, n = 0 | not measured, n = 0 |

| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |
|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T103408Z-8f44` | slow-then-crash | 1 | 70.406 | 25.403 | 3.632 | 0.5000 | switched | False | **pass** | live not crossed, majority not crossed |
| `r-20261201T104723Z-cd51` | slow-recovers | 0 | – | – | – | – | – | False | **pass** | live not crossed, majority not crossed |
| `r-20261201T163649Z-7bab` | slow-then-crash | 1 | 71.992 | 26.989 | 5.050 | 1.0000 | switched | False | **pass** | live not crossed, majority not crossed |

- `r-20261201T103408Z-8f44` against slow-then-crash references at 0.50: `9dc0` FN, `e7b7` TP (+44.515 s), `038d` FN

- `r-20261201T104723Z-cd51` against slow-recovers references at 0.50: `ee8a` FP (+65.894 s), `977d` TN, `4b68` TN

- `r-20261201T163649Z-7bab` against slow-then-crash references at 0.50: `9dc0` FN, `e7b7` TP (+44.515 s), `038d` FN

### θ = 0.75

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 0 | 3 |
| crash | 0 | 3 | 0 | 0 |
| slow-recovers | 0 | 0 | 0 | 3 |
| slow-then-crash | 1 | 2 | 0 | 0 |
| all | 1 | 5 | 0 | 6 |

- FP rate: **0.000** = 0 / 6 (survived references); TP 1, FN 5, TP rate 0.167 of 6.
- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):
  none.

| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T105909Z-e7b7` | slow-then-crash | 49.514 s | 0.7646 | **18** | 17.924 | 0.0000018 s | 4.511 s | lock line |

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 20.750 (20.163 to 21.188), n 3 | 22.782 (22.218 to 23.210), n 3 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| slow-then-crash | 19.603 (19.277 to 20.234), n 3 | 23.270 (23.029 to 23.444), n 3 | not measured, n = 0 | not measured, n = 0 |

| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |
|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T145854Z-a83a` | slow-then-crash | 0 | – | – | – | – | – | False | **pass** | live not crossed, majority not crossed |

- `r-20261201T145854Z-a83a` against slow-then-crash references at 0.75: `9dc0` FN, `e7b7` TP (+49.514 s), `038d` FN

### Curve over the full grid

n is the number of counted references behind each rate: FP + TN for the FP rate, TP + FN for the TP rate.

░ marks a θ at or below the highest score before injection: would act before the fault (D338).

| θ | FP | TN | FP rate (n) | TP | FN | TP rate (n) | Mean lead time, s (n) |
|---|---|---|---|---|---|---|---|
| ░ 0.00 | 6 | 0 | 1.000 (6) | 6 | 0 | 1.000 (6) | 41.956 (6) |
| ░ 0.01 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 62.123 (3) |
| 0.02 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 62.123 (3) ″ |
| 0.03 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 62.123 (3) ″ |
| 0.04 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 62.123 (3) ″ |
| 0.05 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 60.457 (3) |
| 0.06 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 60.457 (3) ″ |
| 0.07 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 60.457 (3) ″ |
| 0.08 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 58.790 (3) |
| 0.09 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 57.125 (3) |
| 0.10 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 57.125 (3) ″ |
| 0.11 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 57.125 (3) ″ |
| 0.12 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 57.125 (3) ″ |
| 0.13 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 57.125 (3) ″ |
| 0.14 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 55.456 (3) |
| 0.15 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 55.456 (3) ″ |
| 0.16 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 55.456 (3) ″ |
| 0.17 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 53.790 (3) |
| 0.18 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 52.124 (3) |
| 0.19 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 52.124 (3) ″ |
| 0.20 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 52.124 (3) ″ |
| 0.21 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 52.124 (3) ″ |
| 0.22 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 52.124 (3) ″ |
| 0.23 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 50.458 (3) |
| 0.24 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 50.458 (3) ″ |
| 0.25 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 48.792 (3) |
| 0.26 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 48.792 (3) ″ |
| 0.27 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 47.125 (3) |
| 0.28 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 47.125 (3) ″ |
| 0.29 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 47.125 (3) ″ |
| 0.30 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 47.125 (3) ″ |
| 0.31 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 47.125 (3) ″ |
| 0.32 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 45.458 (3) |
| 0.33 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 45.458 (3) ″ |
| 0.34 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 43.789 (3) |
| 0.35 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 43.789 (3) ″ |
| 0.36 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 42.120 (3) |
| 0.37 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 42.120 (3) ″ |
| 0.38 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 42.120 (3) ″ |
| 0.39 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 42.120 (3) ″ |
| 0.40 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 42.120 (3) ″ |
| 0.41 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 40.450 (3) |
| 0.42 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 40.450 (3) ″ |
| 0.43 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 40.450 (3) ″ |
| 0.44 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 38.786 (3) |
| 0.45 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 37.121 (3) |
| 0.46 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 37.121 (3) ″ |
| 0.47 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 37.121 (3) ″ |
| 0.48 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 37.121 (3) ″ |
| 0.49 | 6 | 0 | 1.000 (6) | 3 | 3 | 0.500 (6) | 32.119 (3) |
| 0.50 | 4 | 2 | 0.667 (6) | 1 | 5 | 0.167 (6) | 22.923 (1) |
| 0.51 | 1 | 5 | 0.167 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) |
| 0.52 | 1 | 5 | 0.167 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.53 | 1 | 5 | 0.167 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.54 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) |
| 0.55 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.56 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.57 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.58 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.59 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.60 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.61 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.62 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.63 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.64 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.65 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.66 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.67 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.68 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.69 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.70 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.71 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.72 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.73 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.74 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.75 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.76 | 0 | 6 | 0.000 (6) | 1 | 5 | 0.167 (6) | 17.924 (1) ″ |
| 0.77 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) |
| 0.78 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.79 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.80 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.81 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.82 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.83 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.84 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.85 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.86 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.87 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.88 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.89 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.90 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.91 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.92 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.93 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.94 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.95 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.96 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.97 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.98 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 0.99 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |
| 1.00 | 0 | 6 | 0.000 (6) | 0 | 6 | 0.000 (6) | – (0) ″ |

### Replay validation

Passes 6 of 6 checks with a majority (proportion 1.000); ties (no majority, D337): 0; not judged: 0. Live-wins disagreements: 0.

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

An act causes the first promotion within 15 s after it, unless it came after the freeze and before the reactive promotion. Detection is D301 on the first promotion the act did not cause.

| Session | run_id | Scenario | θ | Act (inj +) | Freeze (inj +) | Promotions (t_s, new leader) | Caused by the act | Detection | Live cell |
|---|---|---|---|---|---|---|---|---|---|
| p7-s6 | `r-20261201T103408Z-8f44` | slow-then-crash | 0.50 | 70.406 | 45.003 | 191.984 TL 6 → patroni-2; 199.031 TL 7 → patroni-0 | 199.031 → patroni-0 (the act caused the first promotion within 15 s after it (t_s 199.031, act + 3.440 s) (31.2)) | 191.958 (lock line, patroni-2) | not crossed: act +3.632 s after detection (D335) |
| p7-s6 | `r-20261201T104723Z-cd51` | slow-recovers | 0.50 | – | – | none | none (no act) | **no reactive detection** | not crossed: no act line |
| p7-s6 | `r-20261201T114751Z-421c` | slow-then-crash | 0.25 | 17.570 | 45.003 | 146.393 TL 13 → patroni-2 | 146.393 → patroni-2 (the act caused the first promotion within 15 s after it (t_s 146.393, act + 3.546 s) (31.2)) | **no reactive detection** | act: act; no reactive detection (31.2) |
| p7-s7 | `r-20261201T145854Z-a83a` | slow-then-crash | 0.75 | – | 45.003 | 197.318 TL 2 → patroni-1 | none (no act) | 197.299 (lock line, patroni-1) | not crossed: no act line |
| p7-s7 | `r-20261201T161838Z-90b8` | slow-recovers | 0.25 | 21.344 | – | 158.904 TL 8 → patroni-1 | 158.904 → patroni-1 (the act caused the first promotion within 15 s after it (t_s 158.904, act + 3.452 s) (31.2)) | **no reactive detection** | act: act; no reactive detection (31.2) |
| p7-s7 | `r-20261201T163649Z-7bab` | slow-then-crash | 0.50 | 71.992 | 45.003 | 199.063 TL 10 → patroni-0; 207.403 TL 11 → patroni-1 | 207.403 → patroni-1 (the act caused the first promotion within 15 s after it (t_s 207.403, act + 3.401 s) (31.2)) | 198.952 (lock line, patroni-0) | not crossed: act +5.050 s after detection (D335) |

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
| p6-s4 | – | – | – | – | – | – | 18.143 (p7-s5.md 10.1 (run L; write_p95 era: no write_mean recorded)) |
| p7-s5 | – | – | – | – | 1.8 to 1.9 | 26.6 to 27.1 | 28.518 (Cal-S1), 27.957 (Cal-S2) (brief correction 20; p7-s5.md 10.1) |

Clock bounds (largest |offset| of the db nodes, node-clock-check.sh pre-runs and post-runs): p7-s6 0.0000018 s (n 6); p7-s7 0.0000052 s (n 6).

### Analysis overrides

| run_id | What | Rule |
|---|---|---|
| `all references` | highest non-stale score before injection 0.010892 (`r-20261201T105909Z-e7b7` seq 9, inj -80.491 s; 12 references): θ ≤ 0.010892 (grid 0.00 to 0.01) shaded 'would act before the fault'; no operating-point claim there | D338 |
| `slow-recovers references` | fault end = injection + the scheduled duration (no netem-gone stamp exists); precision is the injection's own, its gap to the Chaos Mesh event (up to about 1 s): `ee8a` +0.442 s, `977d` +0.880 s, `4b68` +0.661 s | D341 |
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
| `r-20261201T103408Z-8f44` | act +3.632 s after detection at 0.50: not crossed | D335 |
| `r-20261201T163649Z-7bab` | act +5.050 s after detection at 0.50: not crossed | D335 |
| `r-20261201T103408Z-8f44` | treat 0.50: detection on the first promotion the act did not cause; the act caused the first promotion within 15 s after it (t_s 199.031, act + 3.440 s) (31.2) | correction 31.2 |
| `r-20261201T104723Z-cd51` | treat 0.50: no reactive detection; no act | correction 31.2 |
| `r-20261201T114751Z-421c` | treat 0.25: no reactive detection; the act caused the first promotion within 15 s after it (t_s 146.393, act + 3.546 s) (31.2) | correction 31.2 |
| `r-20261201T161838Z-90b8` | treat 0.25: no reactive detection; the act caused the first promotion within 15 s after it (t_s 158.904, act + 3.452 s) (31.2) | correction 31.2 |
| `r-20261201T163649Z-7bab` | treat 0.50: detection on the first promotion the act did not cause; the act caused the first promotion within 15 s after it (t_s 207.403, act + 3.401 s) (31.2) | correction 31.2 |

### Excluded or discarded runs

None.

