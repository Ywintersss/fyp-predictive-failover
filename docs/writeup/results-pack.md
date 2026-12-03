# Results pack for Chapter 5 (P7 correction 45)

Every figure Chapter 5 will cite, each with its source. Nothing here is new analysis. Each figure is copied from Stop D's final outputs or from a session report.

**Sources.**
- `p7-d.md` means `docs/checkpoints/p7-d.md` at `48ad5e4` (Stop D final, correction 44). Line numbers refer to that commit.
- `report.json` means `docs/evidence/p7/stop-d/p7-d-report.json`. A key is given as `key[…]`. `docs/evidence/` is gitignored. The file is backed up in `D:\Projects\FYP\Backup\stop-d-final-20261203\` (37 files, manifest sha256 `b18463388434efe3cc9595117bb282fd665f2bb057fd6588f6093f2307dd9845`).
- `pNN-sN.md` means `docs/checkpoints/<name>.md`.

Every figure is EKS, n = 1 per run. The counts are small, so quote every rate with its n.

## 1. The data set

| Figure | Value | Source |
|---|---|---|
| Runs analysed | 32 (sessions 6, 7, 8, 9: 11 + 7 + 10 + 4) | `p7-d.md:418`; `report.json` `runs` (32), `sessions` |
| References, failed | 10: slow-then-crash 5, crash 5 | `p7-d.md:405-418`; `report.json` `counts` |
| References, survived | 10: slow-recovers 5, blip 5 | `p7-d.md:405-418`; `report.json` `counts` |
| Live (treat) runs | 12: slow-then-crash 3 at each of 0.25, 0.50 and 0.75; slow-recovers 1 at each | `p7-d.md:405-418`; `report.json` `counts` |
| Runs excluded or discarded | 0 | `p7-d.md:1004`; `report.json` `excluded` (empty) |
| Matrix lines that are not runs | 0 (session 8's run 11 has no matrix line) | `p7-d.md:420`; `report.json` `not_runs` (empty); `p7-d.md` decision 30 |
| Validity (D316) | passes in all 32 runs | `p7-d.md` header, final status; `p7-s6.md` to `p7-s9.md` session summaries |
| Parameter set | `eks-cal-1`, sha256 `f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b`, every run | `p7-freeze.md` Sections 1 and 2 |
| Calibration b values | repl_lag 2.003 ms, write_mean 27.50 ms | `p7-s5.md` session summary |
| Calibration c values | repl_lag 11.97 ms, write_mean 198.1 ms | `p7-s5.md` session summary |
| Data loss | 0 in every run | `p7-d.md:840-875`; `report.json` `transfers[].data_loss` |
| Rows present but never acknowledged (item 140) | 0 in every run | `p7-d.md:840-875`; `report.json` `transfers[].present_not_acked` |

## 2. Reference outcomes and their costs

| Figure | Value | Source |
|---|---|---|
| Reference MTTR, slow-then-crash | 19.460 s (19.228 to 20.234), n 5 | `p7-d.md:466`; `report.json` `per_theta["0.25"].arms` |
| Reference disruption, slow-then-crash | 23.071 s (22.415 to 23.444), n 5 | `p7-d.md:466` |
| Reference MTTR, crash | 20.632 s (20.151 to 21.188), n 5 | `p7-d.md:464` |
| Reference disruption, crash | 22.664 s (22.170 to 23.210), n 5 | `p7-d.md:464` |
| Failed transfers, slow-then-crash references | 779, 783, 781, 773, 766 | `p7-d.md:840-875`; `report.json` `transfers` |
| Failed transfers, crash references | 839, 828, 801, 802, 820 | `p7-d.md:840-875`; `report.json` `transfers` |
| Survival cost, blip references (D320) | 301, 323, 302, 308, 297 failed transfers (all 503, one DB_UNAVAILABLE each) | `p7-d.md:728-739`; `report.json` `survival_costs` |
| Survival cost, slow-recovers references | 0 in each of 5 | `p7-d.md:728-739`; `report.json` `survival_costs` |
| Failed transfers, all 32 runs, by code | 503 UPSTREAM_UNAVAILABLE 14,082; 503 DB_UNAVAILABLE 54; 500 INTERNAL_ERROR 5 | sum over `report.json` `transfers[].failed_by_code` |
| Runs with a 500 INTERNAL_ERROR | 5, one each: s6 run 11, s8 runs 1, 7 and 10, s9 run 3 | `p7-d.md` Section 7; `p7-d.md:840-875` |

## 3. Detection: the confusion matrix at the live thresholds

| Figure | Value | Source |
|---|---|---|
| θ 0.25: TP, FN, FP, TN | 5, 5, 10, 0 | `p7-d.md:432`; `report.json` `per_theta["0.25"].confusion` |
| θ 0.25: FP rate; TP rate | 1.000 (10/10); 0.500 (5/10) | `p7-d.md:434` |
| θ 0.50: TP, FN, FP, TN | 2, 8, 7, 3 | `p7-d.md:491`; `report.json` `per_theta["0.50"].confusion` |
| θ 0.50: FP rate; TP rate | 0.700 (7/10); 0.200 (2/10) | `p7-d.md:493` |
| θ 0.75: TP, FN, FP, TN | 1, 9, 0, 10 | `p7-d.md:544`; `report.json` `per_theta["0.75"].confusion` |
| θ 0.75: FP rate; TP rate | 0.000 (0/10); 0.100 (1/10) | `p7-d.md:546` |
| θ 0.25 TPs | all 5 slow-then-crash references; crash 0 of 5 | `p7-d.md:426-432` |
| θ 0.25 FPs | all 5 blips (3.3 to 7.7 s after the thaw) and all 5 slow-recovers (inj + 13.5 to 23.2 s, during the fault) | `p7-d.md:448-459` |
| θ 0.50 TPs | `e7b7` (s6), `a747` (s8) | `p7-d.md` θ = 0.50 TP table (483-533) |
| θ 0.50 FPs | 5 blips; slow-recovers `ee8a` (s6, +65.894 s) and `e7c5` (s8, +30.283 s) | `p7-d.md` θ = 0.50 FP table (483-533) |
| θ 0.75 TP | `e7b7` (s6) only | `p7-d.md` θ = 0.75 table (536-576) |
| Blip references' maximum score (inj to inj + 83.041 s; no detection), and both signals' scaled values at that evaluation | `b4f1` (s6) 0.5390: write_mean 1.0000, repl_lag 0.0781; `91f1` (s6) 0.5032: 1.0000, 0.0064; `6198` (s7) 0.5000: 1.0000, 0.0000; `4c40` (s8) 0.5042: 1.0000, 0.0083; `a8cc` (s9) 0.5000: 1.0000, 0.0000. With weights 0.5 and 0.5, write_mean scaled at 1.0 and repl_lag at 0 give a score of exactly 0.5 × 1.0 + 0.5 × 0 = 0.5000; every blip maximum is 0.5000 plus half its repl_lag scaled value. | Maxima: `report.json` `runs[].max_score_to_detection` (score, seq 30; seq 31 for `a8cc`). Scaled values: not in `p7-d.md` or `report.json`; read from the same seq's line in `docs/evidence/runs/<run_id>/control-plane-t_s.jsonl` (`signals.*.norm`; line 30, line 31 for `a8cc`). Weights: `p7-freeze.md:13`. |

## 4. The curve over the full grid (D303)

| Figure | Value | Source |
|---|---|---|
| FP rate, θ 0.00 to 0.49 | 1.000 (10/10) | `p7-d.md:578-686` (e.g. `:611`, `:635`); `report.json` `curve` |
| FP rate, θ 0.50 | 0.700 (7/10) | `p7-d.md:636` |
| FP rate, θ 0.51 and 0.52 | 0.200 (2/10) | `p7-d.md:637-638` |
| FP rate, θ 0.53 | 0.100 (1/10) | `p7-d.md:639` |
| FP rate, θ 0.54 to 1.00 | 0.000 | `p7-d.md:640-686` |
| TP rate, θ 0.00 | 1.000 (10/10) | `p7-d.md:578-686`; `report.json` `curve` |
| TP rate, θ 0.01 to 0.08 | 0.700 (7/10) | `p7-d.md:578-686` |
| TP rate, θ 0.09 to 0.23 | 0.600 (6/10) | `p7-d.md:578-686` |
| TP rate, θ 0.24 to 0.49 | 0.500 (5/10) | `p7-d.md:611`, `:635` |
| TP rate, θ 0.50 to 0.67 | 0.200 (2/10) | `p7-d.md:636-653` |
| TP rate, θ 0.68 to 0.76 | 0.100 (1/10) | `p7-d.md:654-662` |
| TP rate, θ 0.77 to 1.00 | 0.000 | `p7-d.md:663-686` |
| D338: highest score before injection over the 20 references | 0.010892 (`e7b7`, seq 9, inj − 80.491 s); θ 0.00 and 0.01 shaded | `p7-d.md:422`; `report.json` `pre_fault_max` |

## 5. Lead time (D336)

| Figure | Value | Source |
|---|---|---|
| θ 0.25 lead times, slow-then-crash TPs | 51, 48, 47, 49, 50 s (`9dc0`, `e7b7`, `038d`, `a747`, `e840`); mean 49.121 s, n 5 | `p7-d.md:440-444`, `:611`; `report.json` `per_theta["0.25"].tps[].lead_time` |
| θ 0.25 crossings, inj + | 15.863 to 19.541 s | `p7-d.md:440-444` |
| θ 0.50 lead times | 23 s (`e7b7`), 19 s (`a747`); mean 21.051 s, n 2 | `p7-d.md:636`; `report.json` `per_theta["0.50"].tps` |
| θ 0.75 lead time | 18 s (`e7b7`), n 1 | `p7-d.md:661`; `report.json` `per_theta["0.75"].tps` |
| Clock bound on lead time | 1.8 to 5.2 µs | `p7-d.md:440-444` |

## 6. TPs against the freeze (44.3)

| Figure | Value | Source |
|---|---|---|
| θ 0.25: TPs before the freeze | 5 of 5, crossing − freeze_before −29.141, −25.495, −25.462, −26.953, −28.237 s | `p7-d.md:747`; `report.json` `tp_vs_freeze[0]` |
| θ 0.50: TPs before the freeze | 1 of 2: `e7b7` −0.488 s before, `a747` +3.051 s after | `p7-d.md:748` |
| θ 0.75: TPs before the freeze | 0 of 1: `e7b7` +4.511 s after | `p7-d.md:749` |
| Crash TPs at the live thresholds | 0 | `p7-d.md:747-749` |
| Crash TPs over the grid | all after the freeze (its injection): 5 at 0.00, 2 at 0.01 to 0.08, 1 at 0.09 to 0.23, none from 0.24 | `p7-d.md:753-763`; `report.json` `tp_vs_freeze_grid.grid` |
| slow-then-crash TPs over the grid | 5 before at 0.00 to 0.48; 4 before and 1 after at 0.49; 1 and 1 at 0.50; 0 and 2 at 0.51 to 0.67; 0 and 1 at 0.68 to 0.76; none from 0.77 | `p7-d.md:753-763` |
| Highest score before the freeze, slow-then-crash references | 0.4888 to 0.5033 | `p7-d.md:769-778`; `report.json` `tp_vs_freeze_grid.references` |
| Highest score before detection, slow-then-crash references | 0.4909 to 0.7646 | `p7-d.md:769-778` |
| Highest score before detection, crash references | 0.0000 to 0.2330 | `p7-d.md:769-778` |

## 7. The live runs and proactive MTTR (D340, as amended by 44.2)

| Figure | Value | Source |
|---|---|---|
| Proactive MTTR at θ 0.25, slow-then-crash | 2.760 s (2.102 to 3.094), n 3 (`421c` s6, `b757` s8, `a87c` s9) | `p7-d.md:466`, `:713-715`; `report.json` `d340_points` |
| Proactive disruption at θ 0.25, slow-then-crash | 2.915 s (2.269 to 3.274), n 3 | `p7-d.md:466` |
| Proactive MTTR at θ 0.50, slow-then-crash | 3.065 s, n 1 (`9132` s8); its replay check fails: 2 of 5 slow-then-crash references crossed 0.50 before detection (D339; p7-d.md:701) | `p7-d.md:519`, `:716` |
| Proactive MTTR at θ 0.75 | not measured, n = 0 | `p7-d.md:561` |
| Live acts at 0.25, act − injection | 17.570 s, 15.889 s, 14.290 s (−27.433, −29.114, −30.713 s from the freeze) | `p7-d.md:713-715` |
| Failed transfers in the D340 runs | 76, 107, 124 (0.25); 120 (0.50) | `p7-d.md:713-716` |
| Promotion − act, live runs at 0.25 | 3.546 s (`421c`, s6 run 11); **3.452 s (`90b8`, s7 run 6, slow-recovers: the false positive's act, 44.2)**; 3.508 s (`b757`, s8 run 3); 3.520 s (`a87c`, s9 run 2) | `p7-d.md:446` |
| False positive's act (44.2): s7 run 6, slow-recovers treat 0.25 | act inj + 21.344 s; 107 failed transfers (103 UPSTREAM_UNAVAILABLE, 4 DB_UNAVAILABLE); disruption 3.188 s; MTTR 3.047 s; TL 8 → patroni-1 | `p7-d.md:724`; `report.json` `fp_act_costs` |
| Post-detection acts (D335) | 2: `8f44` (s6, 0.50, act − detection +3.632 s) and `7bab` (s7, 0.50, +5.050 s) | `p7-d.md:801-806`; `report.json` `post_detection` |
| Post-detection acts' own cost | 104 and 98 failed transfers; 3.167 and 3.131 s | `p7-d.md:808-813` |
| Live runs that did not act | s7 run 1 and s9 run 4 (slow-then-crash 0.75); slow-recovers 0.50 and 0.75 | `p7-d.md:688-707` |
| s9 run 4 reactive MTTR (0.75, no act) | 20.319 s | `p7-s9.md` session summary |

## 8. Replay validation (D303, D337, D339)

| Figure | Value | Source |
|---|---|---|
| Replay checks with a majority that pass | 10 of 12 (0.833); ties 0; not judged 0 | `p7-d.md:799`; `report.json` `validation` |
| Live-wins disagreements (D339) | 2: s8 run 9 (`9132`) at 0.50, s8 run 7 (`4332`) at 0.75 | `p7-d.md:701`, `:706`; `report.json` `live_wins` |
| References crossed at 0.50, slow-then-crash | 2 of 5 | `p7-d.md:688-707`; `report.json` `replay_checks` |
| References crossed at 0.75, slow-then-crash | 1 of 5 | `p7-d.md:688-707` |
| Flagged crossings (past inj + 83.041 s, 31.1) | 0 | `p7-d.md:834`; `report.json` `flagged_crossings` |

## 9. Scores under Fe alone, and the predictions (44.4)

| Figure | Value | Source |
|---|---|---|
| slow-recovers references, median score during the fault | 0.4892 to 0.4948 (n 24 each). Of each window's 24 evaluations, 6 fall in the first 30 s after injection (the 30 s window's fill), in all five | `p7-d.md:785-795`; `report.json` `fe_scores`; the fill count: `fe_scores`' own selection, counted read-only on 3 Dec (correction 46.7c), nothing written |
| slow-recovers references, max score during the fault | 0.4925 to 0.5298 | `p7-d.md:785-795` |
| slow-then-crash references, max score injection to the freeze | 0.4888 to 0.5033 (n 9 each) | `p7-d.md:785-795` |
| slow-then-crash references, median score injection to the freeze | 0.3489 to 0.4306. Of each window's 9 evaluations, 6 fall in the first 30 s after injection (the window's fill), in all five | `p7-d.md:785-795`; the fill count as the row above |
| Predictions, word for word, and their outcomes | Section 5b's table | `p7-d.md:244-279`; `p7-freeze.md` Section 5 |

## 10. Steady levels and placement

| Figure | Value | Source |
|---|---|---|
| repl_lag steady median, per session (ms) | s6 1.783 to 2.004; s7 1.776 to 1.979; s8 1.688 to 1.953; s9 1.443 to 1.803 | `p7-d.md:877-918`; `report.json` `steady` |
| write_mean steady median, per session (ms) | s6 25.045 to 26.503; s7 24.010 to 26.068; s8 25.559 to 26.349; s9 26.706 to 27.347 | `p7-d.md:877-918`; `report.json` `steady` |
| Client-side steady mean, per session (ms) | s6 26.208 to 27.659; s7 25.178 to 27.061; s8 26.621 to 27.480; s9 27.747 to 28.487 | `p7-d.md:877-918`; `report.json` `steady` |
| Target per session | s6 patroni-1, s7 patroni-2, s8 patroni-1, s9 patroni-2; all us-east-1b | `p7-d.md:877-918`; `docs/writeup/session-ledger.md` |
| Transaction service zone | us-east-1a in every session | `p7-s6.md` to `p7-s9.md` placement |

## 11. Index of Stop D's plots

All in `docs/evidence/p7/stop-d/plots/` (gitignored; backed up in `D:\Projects\FYP\Backup\stop-d-final-20261203\`). Made by `fyp-analysis plot --session p7-s6 --session p7-s7 --session p7-s8 --session p7-s9`.

Each run plot shows:
- the recomputed score, with lines at θ 0.25, 0.50 and 0.75 and at the run's own θ;
- each signal (repl_lag, write_mean, 30 s window) with its b and c, plus each replica's replay lag;
- acknowledged and failed transfers per second;
- marks for the injection, freeze, thaw, promotion and act.

| File | Session | Caption |
|---|---|---|
| `plots/rates.png` | 6 to 9 | Replay FP rate and TP rate against θ over the full grid (D303); θ 0.00 and 0.01 shaded (D338). |
| `plots/tradeoff.png` | 6 to 9 | FP rate against proactive MTTR (D340), slow-then-crash only: θ 0.25 (n 3) and 0.50 (n 1); the reference arm's MTTR as a line. The 0.50 point: its replay check fails: 2 of 5 slow-then-crash references crossed 0.50 before detection (D339; p7-d.md:701). |
| `plots/r-20261201T094513Z-ee8a-slow-recovers-ref.png` | p7-s6 | slow-recovers ref; target patroni-1 (us-east-1b); survived. |
| `plots/r-20261201T095708Z-9dc0-slow-then-crash-ref.png` | p7-s6 | slow-then-crash ref; target patroni-1 (us-east-1b); failed. |
| `plots/r-20261201T100952Z-2b72-crash-ref.png` | p7-s6 | crash ref; target patroni-1 (us-east-1b); failed. |
| `plots/r-20261201T102229Z-b4f1-blip-ref.png` | p7-s6 | blip ref; target patroni-1 (us-east-1b); survived. |
| `plots/r-20261201T103408Z-8f44-slow-then-crash-treat.png` | p7-s6 | slow-then-crash treat 0.50; target patroni-1 (us-east-1b); act after detection (D335). |
| `plots/r-20261201T104723Z-cd51-slow-recovers-treat.png` | p7-s6 | slow-recovers treat 0.50; target patroni-1 (us-east-1b); no act. |
| `plots/r-20261201T105909Z-e7b7-slow-then-crash-ref.png` | p7-s6 | slow-then-crash ref; target patroni-1 (us-east-1b); failed. |
| `plots/r-20261201T111149Z-91f1-blip-ref.png` | p7-s6 | blip ref; target patroni-1 (us-east-1b); survived. |
| `plots/r-20261201T112315Z-375c-crash-ref.png` | p7-s6 | crash ref; target patroni-1 (us-east-1b); failed. |
| `plots/r-20261201T113604Z-977d-slow-recovers-ref.png` | p7-s6 | slow-recovers ref; target patroni-1 (us-east-1b); survived. |
| `plots/r-20261201T114751Z-421c-slow-then-crash-treat.png` | p7-s6 | slow-then-crash treat 0.25; target patroni-1 (us-east-1b); act 27.433 s before the freeze. |
| `plots/r-20261201T145854Z-a83a-slow-then-crash-treat.png` | p7-s7 | slow-then-crash treat 0.75; target patroni-2 (us-east-1b); no act. |
| `plots/r-20261201T151619Z-4b68-slow-recovers-ref.png` | p7-s7 | slow-recovers ref; target patroni-2 (us-east-1b); survived. |
| `plots/r-20261201T153113Z-038d-slow-then-crash-ref.png` | p7-s7 | slow-then-crash ref; target patroni-2 (us-east-1b); failed. |
| `plots/r-20261201T154717Z-a771-crash-ref.png` | p7-s7 | crash ref; target patroni-2 (us-east-1b); failed. |
| `plots/r-20261201T160306Z-6198-blip-ref.png` | p7-s7 | blip ref; target patroni-2 (us-east-1b); survived. |
| `plots/r-20261201T161838Z-90b8-slow-recovers-treat.png` | p7-s7 | slow-recovers treat 0.25; target patroni-2 (us-east-1b); act, a false positive (44.2). |
| `plots/r-20261201T163649Z-7bab-slow-then-crash-treat.png` | p7-s7 | slow-then-crash treat 0.50; target patroni-2 (us-east-1b); act after detection (D335). |
| `plots/r-20261202T102915Z-a747-slow-then-crash-ref.png` | p7-s8 | slow-then-crash ref; target patroni-1 (us-east-1b); failed. |
| `plots/r-20261202T104255Z-4c40-blip-ref.png` | p7-s8 | blip ref; target patroni-1 (us-east-1b); survived. |
| `plots/r-20261202T105522Z-b757-slow-then-crash-treat.png` | p7-s8 | slow-then-crash treat 0.25; target patroni-1 (us-east-1b); act 29.114 s before the freeze. |
| `plots/r-20261202T110809Z-e6d3-crash-ref.png` | p7-s8 | crash ref; target patroni-1 (us-east-1b); failed. |
| `plots/r-20261202T112103Z-e7c5-slow-recovers-ref.png` | p7-s8 | slow-recovers ref; target patroni-1 (us-east-1b); survived. |
| `plots/r-20261202T113252Z-7121-slow-recovers-treat.png` | p7-s8 | slow-recovers treat 0.75; target patroni-1 (us-east-1b); no act. |
| `plots/r-20261202T114444Z-4332-slow-then-crash-treat.png` | p7-s8 | slow-then-crash treat 0.75; target patroni-1 (us-east-1b); act 3.691 s after the freeze. |
| `plots/r-20261202T115810Z-4983-slow-recovers-ref.png` | p7-s8 | slow-recovers ref; target patroni-1 (us-east-1b); survived. |
| `plots/r-20261202T121014Z-9132-slow-then-crash-treat.png` | p7-s8 | slow-then-crash treat 0.50; target patroni-1 (us-east-1b); act 11.131 s before the freeze. |
| `plots/r-20261202T122323Z-57ad-crash-ref.png` | p7-s8 | crash ref; target patroni-1 (us-east-1b); failed. |
| `plots/r-20261203T031526Z-a8cc-blip-ref.png` | p7-s9 | blip ref; target patroni-2 (us-east-1b); survived. |
| `plots/r-20261203T032753Z-a87c-slow-then-crash-treat.png` | p7-s9 | slow-then-crash treat 0.25; target patroni-2 (us-east-1b); act 30.713 s before the freeze. |
| `plots/r-20261203T034136Z-e840-slow-then-crash-ref.png` | p7-s9 | slow-then-crash ref; target patroni-2 (us-east-1b); failed. |
| `plots/r-20261203T035515Z-473a-slow-then-crash-treat.png` | p7-s9 | slow-then-crash treat 0.75; target patroni-2 (us-east-1b); no act. |
