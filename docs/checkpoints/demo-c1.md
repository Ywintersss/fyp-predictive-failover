# Demo console package C1: recorded-run export

Branch `demo/c1` in `../fyp-predictive-failover-c1`, from `main` at `39a4e8a`.
Plan: `docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md` v1.0 (Sections 4.4 and
12 unchanged in v1.2, per the user's answer 1). Contract 0.4.0 not depended on.

## 0. Records

- `git worktree list` at the start: `/home/shawn/projects/fyp-predictive-failover 39a4e8a [main]` only.
  After creating C1's: `-a1 39a4e8a [demo/a1]` (A1's session) and `-c1 [demo/c1]` had appeared.
  At the end: main `abaf0c5` (`demo-a3/4: RBAC inventory for A5`, docs/checkpoints/demo-a3.md only;
  nothing C1 reads), `-a1 39a4e8a [demo/a1]`, `-c1 9ce5333 [demo/c1]` before this report.
- No docker, kind, cluster, AWS, Cloudflare or Vercel command in this package. The Docker rule's
  socket checks (`docker info`, `kind get clusters`) were therefore not run, so no socket was touched
  for a record. What needs no socket, at the end (09:20Z): `ps` shows
  `docker-desktop-user-distro` (pid 1417); `~/.kube/config` kind-fyp server
  `https://127.0.0.1:37191`.
- Conflict list sent before any change; answers 1 to 10 received and applied as given.

## 1. What was built

Commits:

| Commit | What |
|---|---|
| `6c43e28` demo-c1/1 | `infra/analysis/fyp_analysis/ghost.py` (new), `fyp_analysis/cli.py` (subcommand `ghost`) |
| `9ce5333` demo-c1/2 | `infra/analysis/tests/test_ghost.py` (new, 25 cases) |
| this one, demo-c1/3 | this report |

`fyp-analysis ghost <run_dir> --ghost-id <scenario>-<arm> --out <file> [--pack <results-pack.md>]`
writes one GhostRun (plan 4.4 field names, in that order) and prints a summary JSON
(milestones on t_s, notes, role_at_freeze, run-record theta, checks, bytes, sha256). Exit 2 and
`refused: ...` on stderr on any refusal; nothing is written then.

- **seconds**: 151 buckets, k = -60..+90; bucket k holds transfers whose done time (scheduled
  when absent; none of the four runs has such a row) is in [inj + k, inj + k + 1). Any outcome
  other than ack is failed. Reads are not counted. Computed in integer ns on loadgen-0's
  monotonic clock with injection rounded to the ns (see deviation 3.1).
- **milestones**, from the evidence, in time order, `t_inj_s` rounded to 1 us:
  `fault_injected` 0 (injection.py, netem-seen); `act` = the first control-plane line with
  `decision == "act"` (by seq), only if near-placed (classify.py's act); `primary_frozen` =
  issuer.txt `freeze_wall_ns_before` whatever the role; `promotion` = outcome.py's
  `promotion_t_s`; `first_failed_write` = done time of `metrics.first_failed_transfer` from
  injection (asserted to be the same request as metrics' `mttr_start`); `first_ack_after_promotion`
  = `metrics.end.done_t_s`. An absent milestone is left out and named in the summary's notes.
- **run_figures**, from the run's analysis.json, stat single_run, n 1: MTTR, disruption (when not
  null), failed transfers in the 83.041 s window, data loss. Values unrounded.
- **pack_figures**: Appendix A mapped as answered (answers 2 and 3), hard-coded in `ghost.PACK`.
  Each figure's text must be found verbatim in its numbered section of
  `docs/writeup/results-pack.md` and the value must be written there as given; any miss refuses.
- **source_sha256**: sha256 of the run's analysis.json bytes.
- **Refusals**: `--ghost-id` not `<scenario>-<arm>` of the run (arm from run-record: ref ->
  reactive, treat -> proactive); scenario not slow-then-crash or slow-recovers; params_id not
  eks-cal-1; proactive theta not 0.25; no judged injection; any difference from analysis.json in
  injection t_s, promotion t_s, MTTR, disruption, failed transfers in the window, metrics
  `mttr_start` and `end` done times, and the act where analysis.json has `act_t_s` (tolerance
  1e-6 s; counts exact); a pack miss; `--out` inside the run folder's parent (`runs/`).
- `theta`: null for reactive (run-record.json says 1.0 for 038d and ee8a: log mode at 1.0),
  0.25 for proactive (run-record 0.25).

## 2. Tests

ruff check and ruff format --check over infra/analysis: clean (26 files).

| Suite | Before (main `39a4e8a`, main worktree) | After, FYP_EVIDENCE set | After, no evidence (C1 worktree) |
|---|---|---|---|
| infra/analysis, all | 107 passed | 132 passed | 100 passed, 32 skipped |
| of which test_ghost.py | - | 25 passed | 17 passed, 8 skipped |

FYP_EVIDENCE = `/home/shawn/projects/fyp-predictive-failover/docs/evidence`. The 24 existing
skips without evidence are the existing evidence tests (unchanged); the 8 new skips are the
recorded-run tests.

test_ghost.py, synthetic (no evidence): bucket edges (a transfer done exactly at inj + k is in
bucket k; 20 per bucket; failures in exactly buckets 10 and 11), buckets past the load are 0,
reads not counted, milestone order and signs (all positive after injection, gap = MTTR exactly),
an act before injection is negative and first, no promotion, no promotion but failures, no act,
an anchor-placed act gives no milestone, pack figures found for all four ids (4 cases), the
mapping as answered, a pack miss refuses (changed value, text removed, unknown id), section
parsing, `--out` in `runs/` refuses and writes nothing.
With evidence: the four recorded runs (field order, ghost_id, theta, source_sha256, 151 buckets,
window failures bracket analysis.json's count, none before injection, milestones sorted, gap =
MTTR, run figures single_run n 1) (4 cases); acts match the pack (a87c inj + 14.290 s, 90b8 inj +
21.344 s, results pack Section 7); a wrong ghost id refuses; a changed analysis.json value
(MTTR, promotion, failed transfers, injection) refuses; the CLI refusal writes nothing and exits 2.

## 3. Deviations

1. Buckets in integer ns, not float seconds. The first test run showed that `floor(t - inj)` in
   floats puts a transfer done exactly at an edge one bucket early. Integer ns on the monotonic
   clock (the clock t_s is defined on) fixes it; injection is rounded to the ns. On the four
   recorded runs the two forms give identical buckets (compared: 0 of 151 differ in each).
2. `ruff format` applied to ghost.py and test_ghost.py (`ruff format --check .` over
   infra/analysis: 26 files already formatted).
3. Docker records: see Section 0 (no socket touched).
4. No other deviation from the answers.

## 4. Facts for the next package

### 4.1 The four files (for the user to copy to the application repository's `frontend/public/ghosts/`)

In `/home/shawn/projects/fyp-predictive-failover/docs/evidence/ghosts/` (git-ignored). ASCII,
`json.dumps(indent=1)` plus a newline. Re-running gives the same bytes (a87c checked: same sha256
as a trial run to the scratchpad).

| File | Run | Bytes | sha256 | Injection t_s (netem-seen, near) | analysis.json sha256 |
|---|---|---|---|---|---|
| slow-then-crash-reactive.json | r-20261201T153113Z-038d | 13313 | `47856458c561276fd60c826cd3557a97f334d4f4e812c19ed2e205c31f717648` | 130.93982105 | `9615c9935fb1aa2722ff8a1cb45c12f3d0eb6d18546dc2f7d82b76a7be0f6813` |
| slow-then-crash-proactive.json | r-20261203T032753Z-a87c | 13739 | `b03b7c5ec44105c9b95e45d827374b282e2304a8b1bcce793f8ff0191c1ebf7a` | 138.2567032 | `df344bc614197bbbe8517d062ffcaa7944f0696a65bac3275646333f4b3bb88d` |
| slow-recovers-proactive.json | r-20261201T161838Z-90b8 | 13323 | `48745974b36fd3050023b5bd23e4e5304ac26d5b50899a7b4c197e46736bc633` | 134.107368695 | `2d66d68d832ffd819e64a2d23f106a11ef13c681eea9affaadd7bcf1663ad401` |
| slow-recovers-reactive.json | r-20261201T094513Z-ee8a | 12343 | `e51317aefdde6a03239b4cce888bce1617a66a58c61fa7ecacb81dae4205b018` | 125.128800848 | `3cfe48fccc12ffe0c31333ac7c26a0fdce7558bf726550583bffd9b5089b43b5` |

Commands that wrote them (from the C1 worktree's `infra/analysis`):

```
E=/home/shawn/projects/fyp-predictive-failover/docs/evidence
uv run --offline fyp-analysis ghost $E/runs/r-20261201T153113Z-038d --ghost-id slow-then-crash-reactive  --out $E/ghosts/slow-then-crash-reactive.json
uv run --offline fyp-analysis ghost $E/runs/r-20261203T032753Z-a87c --ghost-id slow-then-crash-proactive --out $E/ghosts/slow-then-crash-proactive.json
uv run --offline fyp-analysis ghost $E/runs/r-20261201T161838Z-90b8 --ghost-id slow-recovers-proactive   --out $E/ghosts/slow-recovers-proactive.json
uv run --offline fyp-analysis ghost $E/runs/r-20261201T094513Z-ee8a --ghost-id slow-recovers-reactive    --out $E/ghosts/slow-recovers-reactive.json
```

Nothing was written under `docs/evidence/runs/` (a `find -newer` over it after the export
lists no file).

### 4.2 Milestones (t_inj_s, s from injection)

| Milestone | 038d STC reactive | a87c STC proactive | 90b8 SR proactive | ee8a SR reactive |
|---|---|---|---|---|
| fault_injected | 0.000 | 0.000 | 0.000 | 0.000 |
| act | none (no act line) | +14.290 | +21.344 | none (no act line) |
| first_failed_write | +48.684 | +16.435 | +23.465 | none (no failed transfer) |
| promotion | +66.579 | +17.810 | +24.797 | none |
| first_ack_after_promotion | +67.961 | +19.520 | +26.511 | none |
| primary_frozen | +45.004 | +45.003 | none (no issuer.txt) | none (no issuer.txt) |

Order in each file is by time: 038d puts primary_frozen second; a87c puts it last.

### 4.3 The gap first_ack_after_promotion - first_failed_write against MTTR

| Run | Gap s | analysis.json MTTR s |
|---|---|---|
| 038d | 19.276938258 | 19.276938258 |
| a87c | 3.084783233 | 3.084783233 |
| 90b8 | 3.046672932 | 3.046672932 |
| ee8a | none | null (no promotion) |

### 4.4 role_at_freeze (issuer.txt)

| Run | role_at_freeze | Note |
|---|---|---|
| 038d | primary | frozen at +45.004, promotion at +66.579 |
| a87c | replica | the act's switchover promoted patroni-1 at +17.810, 27.193 s before patroni-2 was frozen at +45.003 |
| 90b8 | none | slow-recovers: no issuer.txt, no freeze |
| ee8a | none | slow-recovers: no issuer.txt, no freeze |

### 4.5 Checks against analysis.json

All equal in all four runs: injection t_s, promotion t_s, MTTR, disruption, metrics `mttr_start`
and `end` done times, failed transfers in the window (781, 124, 107, 0).
Act: equal in a87c (152.546416096). **90b8's analysis.json has no `act_t_s`** (its `outcome` has
no `treat_detection`), so its act (t_s 155.451821303, inj + 21.344 s) is checked only against the
results pack Section 7 ("act inj + 21.344 s"), in the test, not in the export. 038d and ee8a have
no act line and no `act_t_s`.

### 4.6 For B3 (GhostOverlay, MilestoneMarkers)

- Bucket sums of `transfers_failed` equal the window counts: 781, 124, 107, 0. None before
  injection in any run.
- The first bucket with failures and the first_failed_write marker: 038d bucket 47 against the
  marker at +48.684 (transfers sent later than the MTTR-start transfer fail and finish before it:
  the first red bar comes up to about 1.7 s before the marker); a87c 16 against +16.435; 90b8 23
  against +23.465.
- Totals in the 151 s: 038d 4532 ok, 781 failed; a87c 5195, 124; 90b8 5202, 107; ee8a 5307, 0.
- `run_figures` values are unrounded (e.g. 19.276938258); format them in the console. `pack_figures`
  values are as the pack writes them (19.46 serialises as `19.46`; the label and stat carry the rest).
- Units used: `s`, `transfers`, `ratio` (for the two rates).
- `pack_figures` per file: STC reactive 3 (mean MTTR; lowest and highest failed); STC proactive 5
  (mean MTTR; values 1 to 3 of 3: 76, 107, 124; TP rate 0.500, n 10, Section 3); SR proactive 3
  (90b8 failed 107; 90b8 disruption 3.188; FP rate 1.000, n 10, Section 3); SR reactive 1 (0 in
  each of 5, count, n 5).
- The pack row "76, 107, 124 (0.25)" ties no value to a run, so they are "value i of 3"
  (answer 2). The context pass ties them to 421c, b757 and a87c; the pack does not.
- The TP rate is stated in Section 3 as "0.500 (5/10)": 5 of 10 failing references (5
  slow-then-crash and 5 crash), not 5 of 10 slow-then-crash references. The label says "5 of 10
  failing references".

## 5. Requests to other packages

None. (B3 and the user: the four files in 4.1 go to the application repository's
`frontend/public/ghosts/`, as plan Section 12 says.)
