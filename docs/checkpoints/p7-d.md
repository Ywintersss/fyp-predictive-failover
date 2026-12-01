# P7 Stop D: replay, classification, reports and plots (interim 2, 11 of 25)

Date: 1 Dec 2026 (UTC). Brief `docs/briefs/CC_Brief_P7_Experiment.md` Section 5 and corrections 22 and 23 (`c2848d3`), with rulings D335 to D337; interim 2 applies correction 24 (`860a4e2`), rulings D338 to D341. Offline: no EKS session was running. `git worktree list` at the start: one worktree, `/home/shawn/projects/fyp-predictive-failover c2848d3 [main]`.

**Interim status.** This covers EKS session 6's 11 runs, 11 of the committed 25. Every figure is EKS, n = 1 per run. The counts are small: 4 failed and 4 survived references, and 3 live runs. Read every rate with its n.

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
| `fyp_analysis/plots.py` | D257's per-run plots (four panels on one t_s axis, no second y-scale; act marks ▲ before detection, ✕ after). `rates.png`: the replay's FP and TP rates over the full grid, with D338's shading. `tradeoff.png`: FP rate against proactive MTTR at D340's points only (D340: separate figures). |
| `fyp_analysis/cli.py` (added to) | `fyp-analysis matrix | pair | plot --session S...` (plan 5.1). |
| `tests/test_stop_d.py` | 37 tests (5 added for correction 24: D338, D339, D340, D341, 24.5, over docs/evidence): synthetic (every cell, a stale-gated crossing, a crossing after detection, anchor, θ 0.00, D335's three cases, D337's tie, the check's window and majority, lead time, fault end); session 6 fixtures (correction 23.7); docs/evidence (the kind replay sanity check; plots on one kind and one EKS folder). |
| `tests/fixtures/s6/*.json`, `tests/fixtures/make_stop_d_fixtures.py` | Session 6's 11 runs cut to their trimmed control plane lines and run facts (about 30 KB each, 356 KB in all). |
| `scripts/stop_d_checks.py` | The full checks over docs/evidence (correction 23.7), through the whole pipeline. |
| `pyproject.toml` | ruff: E501 ignored in `report.py` only (Markdown table rows). No dependency changed; `uv.lock` unchanged. |

**Tests:** `uv run --frozen pytest`: **89 passed** (52 Stop A + 37 Stop D). `ruff check` clean, `ruff format` applied.

**Outputs, all in `docs/evidence/p7/stop-d/` (git-ignored, like all evidence):**
- `p7-d-tables.md` (the tables below);
- `p7-d-report.json`;
- `stop-d-checks.txt`;
- `plots/<run_id>-<scenario>-<arm>.png` (11 plots);
- `plots/rates.png`;
- `plots/tradeoff.png`.

**Backup (24.6):** copied to `D:\Projects\FYP\Backup\stop-d-20261201\`. That is 16 files, 1,766,829 bytes, with a sha256 manifest inside (`MANIFEST.sha256`) and beside it (`stop-d-20261201.sha256`). Re-hashing the copy: 0 mismatches.

## 3. Correction 23.7: what p7-s6.md implies, against the code

`scripts/stop_d_checks.py` over docs/evidence: **6 PASS, 1 DIFFERS (documented)**.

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

Open, unchanged; recommendations are in the reply to correction 24.7:

- **Item 2,** no upper bound for a survived reference's crossing.
- **Item 5,** the live run's "own detection" under D335.
- **Item 7,** a gate-refused crossing in a live run.

The interim 1 wording of all seven items is kept below for the record.

### Interim 1 wording

1. **θ at or below the steady score.** The replay looks only at or after injection. A live arm at θ 0.00 would cross on its first armed evaluation, before any fault, because steady scores are 0 to 0.0014 (`eks-cal-1`'s range lo). So the replayed cells at θ 0.00 (and at any θ at or below the steady 99th percentile) do not describe what a live arm would do: every reference is TP or FP there. The curve shows θ 0.00 as computed. It needs a ruling, for example starting the grid above range lo, or replaying from the arm.
2. **No upper bound for a survived reference's crossing.** Plan 3.3 writes "the first evaluation at or after injection" with no end, and D254's 83.041 s window bounds only the outcome. The code keeps any later crossing and flags it if it falls after inj + 83.041 s. None did in session 6: the latest FP crossing was run 1 at 0.50, inj + 65.894 s.
3. **"The live result wins for that scenario and θ"** does not say what changes in the confusion matrix. The code keeps the replayed cells and lists every disagreement (with the ties, whose live result also "stands" under D337). Session 6 has no disagreement: 1 check passes, 2 are ties.
4. **Treatment-arm MTTR at θ.** Plan 3.3 gives a TP its MTTR from "live runs only", and an FN the reference's own MTTR. It does not say what a TP gets when no live run at that θ and scenario crossed before its detection (θ 0.50 and 0.75 in session 6). The report counts those apart ("TP with no live MTTR") and gives the treatment MTTR over the known ones, with n.
5. **The live run's "own detection" (D335)** is D301 applied to the treat run: the first promotion of another member in the window and its lock line. When the act's own switchover is that first promotion (run 11), the act always precedes it, so the act counts. That is D335 as ruled, but in a treat run "detection" is the act's promotion, not a reactive one.
6. **The netem-gone stamp (23.4)** does not exist in any harness file. The watcher exits at netem-seen; Chaos Mesh removes the delay itself at the object's duration without a stamp; and the delete's `gone=yes` comes after the run. So every slow-recovers FP uses injection + duration (rule 6.3), flagged.
7. **A gate-refused crossing in a live run** (`skip_gate`) is reported against the replay (plan 3.3) but has no cell of its own. None occurred in session 6.

## 5. Decisions taken alone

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
11. **D340's "acted before the freeze"** means a live act that counts under D335 and whose time is before the run's own freeze_before. For a scenario with no freeze, any counted act qualifies; none occurred in session 6.

## 6. What the interim numbers say (n small; indicative only)

- **References:** 4 failed (slow-then-crash ×2, crash ×2) and 4 survived (slow-recovers ×2, blip ×2). Validity passes everywhere; nothing is excluded.
- **D338:** θ 0.00 and 0.01 would act before the fault. The highest steady score, 0.0109, is in run 7's steady period.
- **θ 0.25:**
  - TP 2: both slow-then-crash, lead times 51 and 48 s, crossing 29.1 and 25.5 s before the freeze.
  - FN 2: crash.
  - **FP 4 of 4.**
  - The one live run (run 11) passes its check and acted 27.4 s before its freeze: proactive MTTR **2.102 s (n 1)** against the reference arm's 19.766 s (n 2).
- **θ 0.50:**
  - TP 1: run 7, lead time 23 s, crossing 0.49 s before the freeze.
  - FN 3.
  - **FP 3 of 4:** both blips, about 3.3 s after the thaw, and run 1.
  - Both live checks are ties (D337).
  - Run 5's act came 3.632 s after detection (D335). The history rows confirm it was the act's own switchover: TL 6 → patroni-2 before the act, TL 7 → patroni-0 after it, as action_result says.
  - Proactive MTTR: not measured, n = 0.
- **θ 0.75:**
  - TP 1: run 7, lead time 18 s, crossing 4.51 s *after* the freeze.
  - FN 3.
  - **FP 0 of 4.**
  - Proactive MTTR: not measured, n = 0 (no live run yet).
- **The curve:**
  - The FP rate falls to 0 at θ 0.54, and the TP rate falls to 0 at θ 0.77.
  - Between 0.54 and 0.76, only run 7 is a TP. At 0.75 its crossing comes from the freeze itself (write_mean capped), not from the slow fault.
  - Crash is FN at every unshaded θ.
- **Item 140:** 0 rows present but never acknowledged in every run. **Data loss:** 0 in every run.

## 7. To finish Stop D

- Paused until the user says (session 7 runs on 2 Dec).
- Then re-run `fyp-analysis matrix --session p7-s6 --session p7-s7 ...` and the checks once sessions 7 and 8 are in, and rule on Section 4's open items 2, 5 and 7.
- Then write the final `p7-d.md` and `STOP D DONE`.

---

## 8. Tables (generated: `fyp-analysis matrix --session p7-s6`)

### Runs

| Session | run_id | Scenario | Arm | θ | Status | Outcome | Validity | Target (zone) | Injection source | Detection | Excluded |
|---|---|---|---|---|---|---|---|---|---|---|---|
| p7-s6 | `r-20261201T094513Z-ee8a` | slow-recovers | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | netem-seen | – | – |
| p7-s6 | `r-20261201T095708Z-9dc0` | slow-then-crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |
| p7-s6 | `r-20261201T100952Z-2b72` | crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | freeze_before | lock line | – |
| p7-s6 | `r-20261201T102229Z-b4f1` | blip | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | freeze_before | – | – |
| p7-s6 | `r-20261201T103408Z-8f44` | slow-then-crash | treat | 0.50 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |
| p7-s6 | `r-20261201T104723Z-cd51` | slow-recovers | treat | 0.50 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | – | – |
| p7-s6 | `r-20261201T105909Z-e7b7` | slow-then-crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |
| p7-s6 | `r-20261201T111149Z-91f1` | blip | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | freeze_before | – | – |
| p7-s6 | `r-20261201T112315Z-375c` | crash | ref | 1.00 | ok | failed | PASS | patroni-1 (us-east-1b) | freeze_before | lock line | – |
| p7-s6 | `r-20261201T113604Z-977d` | slow-recovers | ref | 1.00 | ok | survived | PASS | patroni-1 (us-east-1b) | netem-seen | – | – |
| p7-s6 | `r-20261201T114751Z-421c` | slow-then-crash | treat | 0.25 | ok | – | PASS | patroni-1 (us-east-1b) | netem-seen | lock line | – |

Rescoring under each run's own set: `ee8a` 0 of 60, `9dc0` 0 of 60, `2b72` 0 of 61, `b4f1` 0 of 61, `8f44` 0 of 61, `cd51` 0 of 61, `e7b7` 0 of 61, `91f1` 0 of 61, `375c` 0 of 60, `977d` 0 of 61, `421c` 0 of 60 (lines whose recomputed score differs from the logged one, of every line with a t_s; Stop A's tolerance is exact equality).

**D338.** Highest non-stale score before injection across the 8 counted references: **0.010892** (`r-20261201T105909Z-e7b7` seq 9, inj -80.491 s). Every θ at or below it is shaded ░ *would act before the fault* (grid 0.00 to 0.01). No operating-point claim is made there.

### θ = 0.25

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 2 | 0 |
| crash | 0 | 2 | 0 | 0 |
| slow-recovers | 0 | 0 | 2 | 0 |
| slow-then-crash | 2 | 0 | 0 | 0 |
| all | 2 | 2 | 4 | 0 |

- FP rate: **1.000** = 4 / 4 (survived references); TP 2, FN 2, TP rate 0.500 of 4.
- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):
  none.

| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T095708Z-9dc0` | slow-then-crash | 15.863 s | 0.3129 | **51** | 51.437 | 0.0000018 s | -29.141 s | lock line |
| `r-20261201T105909Z-e7b7` | slow-then-crash | 19.508 s | 0.3381 | **48** | 47.930 | 0.0000018 s | -25.495 s | lock line |

Live runs at this θ, promotion − act: `r-20261201T114751Z-421c` 3.546 s

| FP (reference) | Scenario | Crossing (inj +) | Score | Fault end t_s | Crossing − fault end | Flags |
|---|---|---|---|---|---|---|
| `r-20261201T094513Z-ee8a` | slow-recovers | 15.893 s | 0.3083 | 245.129 | -104.107 s | – |
| `r-20261201T102229Z-b4f1` | blip | 11.267 s | 0.5056 | 136.567 | 3.263 s | – |
| `r-20261201T111149Z-91f1` | blip | 11.281 s | 0.5004 | 136.253 | 3.277 s | – |
| `r-20261201T113604Z-977d` | slow-recovers | 13.455 s | 0.2521 | 245.956 | -106.545 s | – |

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 21.043 (20.898 to 21.188), n 2 | 23.064 (22.918 to 23.210), n 2 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| slow-then-crash | 19.766 (19.299 to 20.234), n 2 | 23.390 (23.336 to 23.444), n 2 | 2.102 (2.102 to 2.102), n 1 (`421c`) | 2.269 (2.269 to 2.269), n 1 (`421c`) |

| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |
|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T114751Z-421c` | slow-then-crash | 1 | 17.570 | -27.433 | -3.528 | 0.3324 | switched | True | **pass** | live act at inj + 17.570 s, inside [10.863, 24.508] |

- `r-20261201T114751Z-421c` against slow-then-crash references at 0.25: `9dc0` TP (+15.863 s), `e7b7` TP (+19.508 s); window [10.863, 24.508] s

### θ = 0.50

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 2 | 0 |
| crash | 0 | 2 | 0 | 0 |
| slow-recovers | 0 | 0 | 1 | 1 |
| slow-then-crash | 1 | 1 | 0 | 0 |
| all | 1 | 3 | 3 | 1 |

- FP rate: **0.750** = 3 / 4 (survived references); TP 1, FN 3, TP rate 0.250 of 4.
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

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 21.043 (20.898 to 21.188), n 2 | 23.064 (22.918 to 23.210), n 2 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| slow-then-crash | 19.766 (19.299 to 20.234), n 2 | 23.390 (23.336 to 23.444), n 2 | not measured, n = 0 | not measured, n = 0 |

| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |
|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T103408Z-8f44` | slow-then-crash | 1 | 70.406 | 25.403 | 3.632 | 0.5000 | switched | False | **no majority** | the references split evenly (D337): the live result stands |
| `r-20261201T104723Z-cd51` | slow-recovers | 0 | – | – | – | – | – | False | **no majority** | the references split evenly (D337): the live result stands |

- `r-20261201T103408Z-8f44` against slow-then-crash references at 0.50: `9dc0` FN, `e7b7` TP (+44.515 s)

- `r-20261201T104723Z-cd51` against slow-recovers references at 0.50: `ee8a` FP (+65.894 s), `977d` TN

### θ = 0.75

| Fault class | TP | FN | FP | TN |
|---|---|---|---|---|
| blip | 0 | 0 | 0 | 2 |
| crash | 0 | 2 | 0 | 0 |
| slow-recovers | 0 | 0 | 0 | 2 |
| slow-then-crash | 1 | 1 | 0 | 0 |
| all | 1 | 3 | 0 | 4 |

- FP rate: **0.000** = 0 / 4 (survived references); TP 1, FN 3, TP rate 0.250 of 4.
- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):
  none.

| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |
|---|---|---|---|---|---|---|---|---|
| `r-20261201T105909Z-e7b7` | slow-then-crash | 49.514 s | 0.7646 | **18** | 17.924 | 0.0000018 s | 4.511 s | lock line |

| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |
|---|---|---|---|---|
| blip | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| crash | 21.043 (20.898 to 21.188), n 2 | 23.064 (22.918 to 23.210), n 2 | not measured, n = 0 | not measured, n = 0 |
| slow-recovers | n 0 | n 0 | not measured, n = 0 | not measured, n = 0 |
| slow-then-crash | 19.766 (19.299 to 20.234), n 2 | 23.390 (23.336 to 23.444), n 2 | not measured, n = 0 | not measured, n = 0 |

### Curve over the full grid

n is the number of counted references behind each rate: FP + TN for the FP rate, TP + FN for the TP rate.

░ marks a θ at or below the highest score before injection: would act before the fault (D338).

| θ | FP | TN | FP rate (n) | TP | FN | TP rate (n) | Mean lead time, s (n) |
|---|---|---|---|---|---|---|---|
| ░ 0.00 | 4 | 0 | 1.000 (4) | 4 | 0 | 1.000 (4) | 42.433 (4) |
| ░ 0.01 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 64.684 (2) |
| 0.02 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 64.684 (2) ″ |
| 0.03 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 64.684 (2) ″ |
| 0.04 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 64.684 (2) ″ |
| 0.05 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 62.184 (2) |
| 0.06 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 62.184 (2) ″ |
| 0.07 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 62.184 (2) ″ |
| 0.08 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 59.684 (2) |
| 0.09 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 59.684 (2) ″ |
| 0.10 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 59.684 (2) ″ |
| 0.11 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 59.684 (2) ″ |
| 0.12 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 59.684 (2) ″ |
| 0.13 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 59.684 (2) ″ |
| 0.14 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 57.181 (2) |
| 0.15 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 57.181 (2) ″ |
| 0.16 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 57.181 (2) ″ |
| 0.17 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 54.682 (2) |
| 0.18 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 54.682 (2) ″ |
| 0.19 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 54.682 (2) ″ |
| 0.20 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 54.682 (2) ″ |
| 0.21 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 54.682 (2) ″ |
| 0.22 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 54.682 (2) ″ |
| 0.23 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 52.183 (2) |
| 0.24 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 52.183 (2) ″ |
| 0.25 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 49.684 (2) |
| 0.26 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 49.684 (2) ″ |
| 0.27 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 49.684 (2) ″ |
| 0.28 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 49.684 (2) ″ |
| 0.29 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 49.684 (2) ″ |
| 0.30 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 49.684 (2) ″ |
| 0.31 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 49.684 (2) ″ |
| 0.32 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 47.183 (2) |
| 0.33 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 47.183 (2) ″ |
| 0.34 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 44.680 (2) |
| 0.35 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 44.680 (2) ″ |
| 0.36 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 44.680 (2) ″ |
| 0.37 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 44.680 (2) ″ |
| 0.38 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 44.680 (2) ″ |
| 0.39 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 44.680 (2) ″ |
| 0.40 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 44.680 (2) ″ |
| 0.41 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 42.175 (2) |
| 0.42 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 42.175 (2) ″ |
| 0.43 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 42.175 (2) ″ |
| 0.44 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 39.678 (2) |
| 0.45 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 39.678 (2) ″ |
| 0.46 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 39.678 (2) ″ |
| 0.47 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 39.678 (2) ″ |
| 0.48 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 39.678 (2) ″ |
| 0.49 | 4 | 0 | 1.000 (4) | 2 | 2 | 0.500 (4) | 32.175 (2) |
| 0.50 | 3 | 1 | 0.750 (4) | 1 | 3 | 0.250 (4) | 22.923 (1) |
| 0.51 | 1 | 3 | 0.250 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) |
| 0.52 | 1 | 3 | 0.250 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.53 | 1 | 3 | 0.250 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.54 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) |
| 0.55 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.56 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.57 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.58 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.59 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.60 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.61 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.62 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.63 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.64 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.65 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.66 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.67 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.68 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.69 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.70 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.71 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.72 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.73 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.74 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.75 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.76 | 0 | 4 | 0.000 (4) | 1 | 3 | 0.250 (4) | 17.924 (1) ″ |
| 0.77 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) |
| 0.78 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.79 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.80 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.81 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.82 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.83 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.84 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.85 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.86 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.87 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.88 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.89 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.90 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.91 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.92 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.93 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.94 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.95 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.96 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.97 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.98 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 0.99 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |
| 1.00 | 0 | 4 | 0.000 (4) | 0 | 4 | 0.000 (4) | – (0) ″ |

### Replay validation

Passes 1 of 1 checks with a majority (proportion 1.000); ties (no majority, D337): 2; not judged: 0. Live-wins disagreements: 0.

### Post-detection acts (D335)

| run_id | θ | Act − injection | − freeze | − detection | Score | Norms | Gates; latched | Sent (http) | action_result (new leader) | What the history rows show (24.5) | DELETE status | Non-acked transfers | Disruption window |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `r-20261201T103408Z-8f44` (slow-then-crash) | 0.50 | 70.406 s | 25.403 s | +3.632 s | 0.5000 | repl_lag 0.0000, write_mean 1.0000 (raw repl_lag 1.031 ms, write_mean 260.693 ms) | armed, cluster_read, leader_present, no_pending, replica_streaming true; latched False | patroni-0 (202) | **switched** (patroni-0) | before the act: TL 6 → patroni-2 at 191.984; history row after the act names patroni-0 (TL 7 at t_s 199.031): the act's own switchover | – (no DELETE sent) | 873 (503 UPSTREAM_UNAVAILABLE × 869, 503 DB_UNAVAILABLE × 4) | 22.852 s (t_s 170.093 to 192.944) |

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
| p6-s4 | – | – | – | – | – | – | 18.143 (p7-s5.md 10.1 (run L; write_p95 era: no write_mean recorded)) |
| p7-s5 | – | – | – | – | 1.8 to 1.9 | 26.6 to 27.1 | 28.518 (Cal-S1), 27.957 (Cal-S2) (brief correction 20; p7-s5.md 10.1) |

Clock bounds (largest |offset| of the db nodes, node-clock-check.sh pre-runs and post-runs): p7-s6 0.0000018 s (n 6).

### Analysis overrides

| run_id | What | Rule |
|---|---|---|
| `all references` | highest non-stale score before injection 0.010892 (`r-20261201T105909Z-e7b7` seq 9, inj -80.491 s; 8 references): θ ≤ 0.010892 (grid 0.00 to 0.01) shaded 'would act before the fault'; no operating-point claim there | D338 |
| `slow-recovers references` | fault end = injection + the scheduled duration (no netem-gone stamp exists); precision is the injection's own, its gap to the Chaos Mesh event (up to about 1 s): `ee8a` +0.442 s, `977d` +0.880 s | D341 |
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
| `r-20261201T103408Z-8f44` | replay check at 0.50: no majority (1 crossed, 1 not); the live result stands | D337 |
| `r-20261201T104723Z-cd51` | replay check at 0.50: no majority (1 crossed, 1 not); the live result stands | D337 |
| `r-20261201T103408Z-8f44` | act +3.632 s after detection at 0.50: not crossed | D335 |

### Excluded or discarded runs

None.

