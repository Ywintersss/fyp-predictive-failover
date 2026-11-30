# P7 Stop A: analysis code for calibration

Date: 30 Nov 2026. Brief `docs/briefs/CC_Brief_P7_Experiment.md` v1.0, Section 2;
plan `docs/plans/FYP_Part2_Experiment_Phase_Plan.md` v1.2, Sections 3 to 5. Work on
`main` (D306). Code commit `500e985`. No docker, kind, kubectl, EKS or AWS command
was run, and nothing was pushed.

**The rule from correction 35 (accepted 30 Nov).** Calibration, validity and replay
read each signal's value from the control plane's JSONL: the raw window value logged
on each evaluation (`signals.<name>.raw`, with stale judged per signal). They never
read it from the `prom-export.sh` series. The export is for plots and cross-checks
only. At a 5 s step it cannot decide the value at an evaluation's own time
(correction 35.1(b): 6 of 71 points). `prom-export.sh` is unchanged. The rule is in
`calibrate.py`'s docstring (lines 4 to 9) and in `validity.py`'s.

## 0. Start of session

1. `git worktree list`: `/home/shawn/projects/fyp-predictive-failover 1ed6910 [main]`
   only. At the end: the same path at `500e985 [main]`.
2. On `main`, HEAD `1ed6910`. `git status --porcelain` showed
   `M docs/plans/FYP_Part2_Experiment_Phase_Plan.md` and
   `?? docs/briefs/CC_Brief_P7_Experiment.md` (plus `?? CLAUDE.md`, which is excluded).
3. One other Claude Code session, `fyp-predictive-failover-a6`, was open and idle.
   The user said to proceed.
4. Docs committed before any code, each on its own:
   - `5b96f6e docs: phase 7 brief v1.0` (header "Version 1.0");
   - `7e01803 docs: phase 7 experiment plan v1.2` (header "Version 1.2").
5. Docker rule records. Stop A needs no docker or kind command, so the engine name
   and `kind get clusters` were not read: each would need a docker or kind command.
   The server address of `kind-fyp` in `~/.kube/config` is `https://127.0.0.1:37191`
   at the start and at the end (read from the file).

## 1. Pre-flight (step 3, posted before any code)

**(a) Disagreements between the brief or plan and `p7-context.md` on a repository
fact: none.** Checked:

- `loadgen-run.sh:842-859` (brief 3.2.6) is still the history and Patroni-log capture.
  Context B.6 and B.7 give 842-848 and 851-859.
- `fault_timing.compute`'s rules (brief 2.2.4.3, plan 3.4) match the code: end
  selection at `fault_timing.py:99`, MTTR start at `:123`, disruption start at
  `:128`. This agrees with context C.2.
- `Params.for_rescoring` and the empty core `dependencies` in
  `infra/control-plane/pyproject.toml` agree with context E.1 and E.2.
- One wording point, not counted as a disagreement:
  - Brief 2.1.2 says "only `fyp_control_plane` and its standard-library `score.py`
    install".
  - Context E.2 says the whole package installs (`server.py` and the rest) with no
    third-party dependencies.
  - The `uv tree` check tests the third-party part.
- Crash injection is `freeze_before` in v1.2, so context L.12 is closed.

**(b) Fixtures.** All run folders are 5.9 to 12 MB, because `acks.jsonl` alone is
about 6 MB.

| Fixture | Run / `${EV}` | Committed (`infra/analysis/tests/fixtures/<run_id>/`) | Read from `docs/evidence/` |
|---|---|---|---|
| EKS s4 L, F5, F10, T | `2b42`, `4eb0`, `da14`, `efac` / `20261128-*-p6s4-loadgen-steady` | trimmed `control-plane.jsonl` + `params.json` | acks, manifest; F5 and F10 apply files in `p6-s4/` |
| kind checks 6, 9, 11, 13 | `3797`, `8ef0`, `ea83`, `4df2` / `20261127-*-p6kind-loadgen-steady` | same | acks, manifest; `p6/b-check11-20ms-fault.txt`, `b-check13-20ms-fault.txt` |
| kind runs a, b | `583c`, `8115` / `20261130-*-p6d-loadgen-steady` | same | acks, manifest; `runs/…8115/d-fault-driver.txt` |
| P5 crash e9f0, b602, 7b46 | `20261124-145320`, `20261125-065120`, `20261125-070513` `-p5s3-loadgen-crash` | none (no control plane lines) | acks, manifest, `.fault.txt`, `.issue-time.json`, `.patroni/`, `.row-ids/result.json` |

**(c) Loaded by path, unchanged** (`fyp_analysis/libs.py`, bytecode off):
- `issue_time.Placer(manifest, acks).locate(wall_ns)`;
- `fault_timing.compute(rows, manifest, issue, fault)` and `fault_timing.read_kv(path)`;
- `row_identity.digest(ids)` (the D241 matcher's digest). `main()` needs a live exec
  and is never called.

## 2. Files

All new, under `infra/analysis/` (D315). No shared file changed. Brief Section 6
lists none for Stop A.

| File | What |
|---|---|
| `pyproject.toml`, `uv.lock`, `.gitignore` | uv project `fyp-analysis`, `requires-python = "==3.13.*"`, script `fyp-analysis` |
| `fyp_analysis/libs.py` | Loads the three shared helpers by path |
| `fyp_analysis/load.py` | One run: run folder, `${EV}` siblings (found through `${EV}.txt`'s "4. run <id> started"), fault-driver files; every stamp on t_s through `Placer.locate` |
| `fyp_analysis/injection.py` | Injection with its source (2.2.2) |
| `fyp_analysis/outcome.py` | D300 outcome, D301 detection |
| `fyp_analysis/metrics.py` | MTTR, disruption window (through `fault_timing.compute`), data loss (D241) |
| `fyp_analysis/calibrate.py` | `b`, `c`, band, D262 range, floor, live thresholds, `write_p95` buckets, one JSON file |
| `fyp_analysis/validity.py` | D312's check on the 6 evaluations before injection |
| `fyp_analysis/cli.py` | `fyp-analysis run <folder>` and `fyp-analysis calibrate --steady … --fc …` |
| `tests/runs.py`, `tests/conftest.py` | Fixture table; synthetic run builder |
| `tests/test_layout.py`, `test_synthetic.py`, `test_rescoring.py`, `test_evidence.py` | 41 tests |
| `tests/fixtures/make_fixtures.py` and 10 × `<run_id>/{control-plane.jsonl,params.json}` | Trimmed rescoring fixtures, 464 KB in all (largest file 60 KB) |

How the fixtures are trimmed: each JSONL line keeps only the fields rescoring reads
(`seq`, `run_id`, `params_id`, `mode`, `threshold`, `decision`, `crossed`, `score`,
`wall_ns`, `mono_ns`, `window_s`, `signals`). So no `cluster_body` and no member
addresses are committed. `params.json` is the `.params` object of the run's own
`${EV}.control-plane.json`.

## 3. Pinned versions (`uv.lock`)

| Package | Version | Group |
|---|---|---|
| matplotlib | 3.11.2 (`==` in `pyproject.toml`) | main |
| numpy, pillow, contourpy, kiwisolver, fonttools, cycler, pyparsing, packaging, python-dateutil, tzdata | 2.5.5, 13.0.0, 1.4.0, 1.5.1, 4.69.1, 0.12.1, 3.3.3, 26.4, 4.0.0, 2026.6 | via matplotlib |
| fyp-control-plane | 0.2.0 (path `../control-plane`, no extra, no dependencies) | main |
| pytest | 9.1.1 (the repo's pin) | dev |
| ruff | 0.17.6 | dev |

CPython 3.13.14 (uv). `uv tree --frozen` has 0 lines matching `starlette|uvicorn`
(`docs/evidence/p7/a-uv-tree.txt`). `test_layout.py` checks this.

## 4. Tests

`cd infra/analysis && uv run pytest -q`: **41 passed** (`docs/evidence/p7/a-pytest.txt`).
`uv run ruff check .`: all checks passed. `uv run ruff format --check .`: 16 files
already formatted. With `FYP_EVIDENCE=/nonexistent`: 28 passed and 13 skipped, each
skip naming the absent run folder.

| Test | Brief | Data | Result |
|---|---|---|---|
| `test_layout::test_uv_tree_has_no_web_stack` | 2.1.2 | none | PASS |
| `test_layout::test_score_imports_without_the_server` | 2.1.2 | none | PASS |
| `test_layout::test_shared_helpers_load_by_path_unchanged` | 2.1.3 | none | PASS |
| `test_layout::test_matplotlib_is_pinned_and_agg_works` | 2.1.4 | none | PASS |
| `test_synthetic::*` (13 tests): each outcome; promotion at exactly +83.041 s (failed) and +83.042 s (survived, reported outside); unchanged-leader row ignored; lock line before injection and from the old leader ignored; missing lock line falls back to the row and flags; anchor-only stamp flagged and not judged (outcome and MTTR None); no watcher, so event fallback, flagged; watcher wins, cross-checked, flagged at 2 s; crash end to end; slow-fault wrapper; no history means no outcome; validity band and margin | 2.3.1 | synthetic folders | PASS |
| `test_rescoring::test_rescore_equals_logged` × 10 (L, F5, F10, T, checks 6, 9, 11, 13, runs a, b) | 2.3.2 | **committed** | PASS: every line equal, stale lines null on both sides |
| `test_rescoring::test_params_id_eks_uncalibrated_names_two_sets` | rule 6.4 | committed | PASS |
| `test_evidence::test_d254_to_the_millisecond` × 3 | 2.3.3 | evidence | PASS (Section 6) |
| `test_evidence::test_session4_injection_is_the_event_flagged` (F5, F10) | 2.2.2.3 | evidence | PASS: 129.816, 132.469 |
| `test_evidence::test_kind_checks_without_an_event_use_apply_after` (11, 13) | 2.2.2 | evidence | PASS: 120.431, 120.659 |
| `test_evidence::test_kind_runs_a_and_b_reproduce_placeholder_3_exactly` | 2.3.5 | evidence | PASS (Section 5) |
| `test_evidence::test_dry_calibration_on_eks_evidence` | 2.3.4 | evidence | records the values, asserts only their shape |
| `test_evidence::test_validity_of_run_b_against_run_a_band` | 2.2.6 | evidence | PASS: fails on `write_mean`, as expected |
| `test_evidence::test_cli_run` (kind run b, EKS crash b602) | 2.4 | evidence | PASS |
| `test_evidence::test_cli_calibrate` | 2.2.7 | evidence | PASS |

The rescoring check covers kind check 6 too, which was logged under
`kind-placeholder-0`. That set is in no repository file, only in its
`${EV}.control-plane.json`. It is rescored through that file, as rule 6.4 requires.

**`fyp-analysis run` on one kind folder and one EKS folder:**

- **Kind run b** (`docs/evidence/p7/a-run-kind-b.json`):
  - injection t_s 120.524, from the Chaos Mesh event only (±1 s), flagged;
  - fault end 240.524;
  - outcome `null`: no `patronictl history` in its evidence;
  - data loss 0 (digest equal);
  - 60 lines, all `near`.
- **EKS crash b602** (`a-run-eks-b602.json`):
  - injection t_s 142.127 (`freeze_before`);
  - outcome `failed`: leader at injection patroni-0, promoted patroni-2;
  - detection is the patroni-2 lock line at t_s 163.890;
  - MTTR 20.688 s, disruption window 22.724 s, data loss 0.

## 5. Kind cross-check (2.3.5)

`calibrate` with run a (`583c`) as steady and run b (`8115`) as the Fc stand-in
reproduces `kind-placeholder-3` (`values-local.yaml`) **exactly**. The test compares
the floats with `==`.

| Signal | b (n) | c (n) | values-local.yaml |
|---|---|---|---|
| repl_lag | 0.004963916666666667 (60) | 0.01060425 (18) | 0.004963916666666667 / 0.01060425 |
| write_mean | 0.014945326460996139 (59) | 0.09538297851177814 (18) | 0.014945326460996139 / 0.09538297851177814 |

- Run b's injection is the Chaos Mesh event, `07:04:44Z`, placed `near` at t_s
  120.524.
  - That is 0.27 s before netchaos's `apply_before` (t_s 120.794), because the event is
    truncated to the second.
  - `p6-d.md` placed the apply by the monotonic clock (120.794 to 121.080).
  - Either way, `c`'s window is seq 31 to 48. The "skip 6 evaluations" and "30 s after
    injection" readings pick the same lines.
- The other figures, recorded:
  - band repl_lag [0.0019995, 0.00529], write_mean [0.011526, 0.015155];
  - D262 range [0.01730, 0.99340];
  - thresholds 0.26, 0.51, 0.75;
  - floor 0.
- File: `docs/evidence/p7/a-kind-cross-check-calibration.json`.

## 6. D254 to the millisecond (2.3.3)

| Run | MTTR | Disruption window | Data loss | Promoted (from history) / leader at injection |
|---|---|---|---|---|
| e9f0 | 20.950 s | 22.988 s | 0 | patroni-0 / patroni-2 |
| b602 | 20.688 s | 22.724 s | 0 | patroni-2 / patroni-0 |
| 7b46 | 21.012 s | 23.070 s | 0 | patroni-1 / patroni-2 |

All three runs:
- detection is the lock line;
- the issue dict built from the raw stamps through `Placer.locate` equals phase 5's
  saved `${EV}.issue-time.json` key for key, so `compute` gets the same inputs phase 5
  gave it.

## 7. Dry calibration on EKS evidence (2.3.4): L steady, F10 as if it were Fc

Recorded, not asserted (`docs/evidence/p7/a-dry-calibration-L-F10.json`, params_id
`dry-eks-l-f10`). F10's injection is its Chaos Mesh event, t_s 132.469 (event only,
flagged). The `c` window is seq 32 to 49 (n 18), and both readings agree.

| | repl_lag | write_p95 |
|---|---|---|
| `b` (inclusive p95, correction 17, every non-stale line of L) | 0.001552 (n 121) | 0.024383418087465494 (n 120), bucket (0.01, 0.025] |
| `c` (F10 median, 6 evaluations after injection to injection + 120 s) | 0.011567416666666667 (n 18) | 0.2431701942351559 (n 18), bucket (0.1, 0.25] |
| band [min, max] over L | [0.00025266666666666666, 0.0015868333333333333] | [0.02425, 0.024585561162922858], both in (0.01, 0.025] |

- D262 range:
  - L's score p99 is 0.0011941590048674968 (n 120, max 0.00174);
  - F10's median score is 0.9993410653285668 (n 18).
- Live thresholds: 0.25, 0.50, 0.75 (raw 0.25073, 0.50027, 0.74980).
- Floor: 0. L had no failed transfer.

Item 112's step shows here. `write_p95`'s `c` is the bucket plateau at about 0.243,
inside (0.1, 0.25]. Its `b` and band sit in one bucket. So the range's top is close
to 1 by construction: F10 is scored against its own `c`. The three thresholds are
then just 0.25, 0.50 and 0.75. These figures test the code path. They are not
calibration figures.

- The `b` values match context pass F.5's "all non-stale lines" variant (0.001552 and
  0.0243834). F.5's own figure used t_s ≥ 30 (n 116).
- The `c` values match F.5's (0.0115674 and 0.2431702).

## 8. Where `metrics.py` wraps `fault_timing.py`

Both paths call `fault_timing.compute` unchanged (`metrics.py:131`). The branch is at
`metrics.py:111`:

- **crash** (injection is `freeze_before`): `_crash_issue` (`metrics.py:46`) passes the
  issuer's stamps, the promotion row and the rejoin on t_s. This is phase 5's call
  (`loadgen-run.sh:930`).
- **Any other anchor**: `_wrapped_issue` (`metrics.py:68`, overrides at lines 73-74)
  changes two inputs.
  - **End.** `freeze_confirmed_t_s` becomes the promotion row's t_s. `compute`'s end
    selection (`fault_timing.py:99`, "first ack sent after `freeze_confirmed`") then
    picks the first ack sent after the promotion row.
  - **Start.** `freeze_before_t_s` becomes the sent time of the first transfer, sent at
    or after injection, that ended without an ack (`first_failed_transfer`,
    `metrics.py:55`). This changes two things in `compute`:
    - MTTR's start (`fault_timing.py:123`) becomes that transfer's done time;
    - the disruption window's start (`fault_timing.py:128`, "last ack done before the
      anchor") becomes the last ack done before that transfer was sent.

  With Fe as the anchor, the two definitions differ in their start: failures begin
  well after injection. `test_slow_fault_metrics_use_the_wrapper` shows it. Injection
  is at 120 s and the failures start at 150 s. The disruption window starts at
  149.96 s, not at 119.96 s.

## 9. Decisions taken alone

1. **Injection with no event** (checks 11 and 13 were applied by their own drivers,
   which logged no event): netchaos's `apply_after`, on the laptop's clock, flagged.
   On kind the laptop and the pods share one clock. On EKS it would be a cross-check
   only. No EKS run is in this case.
2. **What "from 6 evaluations after injection" means** for `c`:
   - the evaluations at or after injection are counted, the first 6 are skipped, and
     the window starts at the 7th;
   - it ends at the last evaluation at or before injection + duration;
   - the "first evaluation 30 s after" reading is computed beside it, and it agrees on
     run b and F10.
3. **`b` and the band use every non-stale line** of each steady run (correction 17's
   method), not t_s ≥ 30.
   - So the band includes the first, partly idle window. On L that puts repl_lag's
     minimum at 0.00025, against 0.00074 from t_s ≥ 30 (context H.4).
   - This widens the low side of validity's band. The freeze may prefer t_s ≥ 30 for
     the band. That is the user's call, and so is the margin.
4. **A failed transfer** is a transfer that ended without an ack, counted at its done
   time (at its scheduled time if it was never done).
   - Requests cancelled at the run's end (`CancelledAtRunEnd`) are excluded.
   - The same count feeds the D300 window and the floor.
   - The floor's span is 83.041 s, the observation window's length. The brief says
     "83 s".
5. **The live thresholds** are lo + p × (hi − lo) for p = 0.25, 0.50, 0.75, rounded
   half up to 0.01.
6. **The D262 range** uses an inclusive p99, `statistics.quantiles(n=100,
   method="inclusive")[98]`. Only lines where no signal is stale are scored. Weights
   are 0.5 and 0.5.
7. **The wrapper's MTTR start** is the first non-ack *sent* at or after injection,
   which is `compute`'s own rule. The disruption window's start is the last ack done
   before that transfer was sent.
8. **A lock line counts as detection** only from the promoted member, at or after
   injection, and no more than 5 s after the history row. Later lines are listed as
   ignored.
9. **History rows placed by the anchor:**
   - a row outside the run's send span (from days earlier, for instance) is ignored as
     outside every window;
   - a row inside the span means no outcome (rule 6.2).
10. **Leader at injection**, in this order:
    - the harness's recorded target (Stop B);
    - the issuer's `fault_leader` for a freeze;
    - netchaos's `leader=` for a slow fault.
11. **Harness file names** that `load.py` expects in the run folder: `scenario.yaml`
    and `scenario.sha256`, `run-record.json`, `netem-seen.txt`
    (`netem_seen_wall_ns=`), `issuer.txt`, `patroni/` (`history.json`, `<member>.log`),
    `row-ids/result.json`, `control-plane.json`, and `*fault*.txt` or `*-apply.txt`
    for netchaos output. Stop B confirms or changes them.
12. **Old fault files with no run id** in their names (session 4's `p6-s4/*-apply.txt`,
    the checks' `p6/b-check*-fault.txt`) are given explicitly: `--fault-file` on the
    command line, and the fixture table in tests.
13. **Lines placed by the anchor are left out** of `c`'s window, of validity's 6, and
    of every time-based selection, and they are counted. No fixture has one.
14. **Data loss offline:**
    - the digest of the acked ids is compared with the saved database digest
      (`row-ids/result.json`);
    - when the digests differ, the saved chunk files give the ids;
    - with neither, data loss is unknown.
15. **`calibrate`'s default `params_id`** is `calibration-draft`. The freeze names the
    real, new id (rule 6.4: never reused).
16. **Test-only overrides:** `FYP_EVIDENCE` (to show the skips) and `FYP_SCRIPTS_LIB`.

## 10. For the user

1. **None of the steady-mode runs can get a D300 outcome from its own evidence:**
   session 4's runs, kind checks 6 to 13 and kind runs a and b. None has a
   `patronictl history` capture (context B.6). They load with `outcome: null` and the
   reason. The harness's capture (D314) fixes this from Stop B on.
2. **Run b fails validity against run a's band on `write_mean`**, even with the 20%
   margin. Before the fault, run b sat at about 0.020 against run a's maximum of
   0.0152 (`p6-d.md` 5.1). If session 5 shows the same spread between its two steady
   runs, the margin or the band's span (decision 3) will decide how many evaluation
   runs are discarded.
3. `docs/evidence/p7/` has this stop's outputs: `a-pytest.txt`, `a-ruff.txt`,
   `a-uv-tree.txt`, `a-run-kind-b.json`, `a-run-eks-b602.json`,
   `a-kind-cross-check-calibration.json`, `a-dry-calibration-L-F10.json`.
