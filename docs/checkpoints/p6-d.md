# P6 correction 32: `write_mean` replaces `write_p95` (D305, closing OQ69)

Date: 30 Nov 2026 (UTC). Brief `docs/briefs/CC_Brief_P6_ControlPlane.md`
corrections 32 and 33. Main worktree, branch `main`; the phase 7 worktree and
`p7/experiment` were not touched. Every kind figure is a kind timing, n = 1,
never a measurement (D59). Evidence is in `docs/evidence/` (gitignored).

## SUMMARY

- **Gate (32.1): PASS on loadgen's means.** The histogram's `_sum` and
  `_count` were not exported in session 4, so there is no histogram set to
  compare (33.4). **Kind run b is the first histogram check of `write_mean`.**
- **Code:** control plane 0.2.0 (`afb108e`). The image is pinned at
  `sha256:cf7a58373ec71b76b9f378c0e855c415c9f247970bb0d16c75e415bcd26ca835`
  (`452f035`), and `check-eks-values.sh` passes.
- **Kind check (32.5):**
  - run a (steady 300, log) PASS;
  - run b (5 ms on the leader) PASS: `write_mean` rose from 0.0200 to 0.0954, then fell back;
  - `kind-placeholder-3` is set (`3c84a3e`) and deployed (revision 6).
- **For session 5:** steady `write_mean` moved between kind runs a and b
  (median 0.0122 and 0.0200). Run b's level before the fault was already
  above run a's maximum, so "above run a's max" is not a useful test
  (section 4). The laptop's wall clock gained 38 s in 420 s during the runs.
- **Commits:**
  - `d0c1f52`, `2291939`, `5605e9f` (the brief: corrections 32, 33, 34);
  - `afb108e` (the code);
  - `452f035` (the pin);
  - `3c84a3e` (`kind-placeholder-3`);
  - `49efe8a` (`prom-export.sh`, correction 34);
  - this report.
- **Pushes:** `afb108e` and the commits before it were pushed at the user's
  request. Every commit after it, including this report, is local. No tag.

## 1. Gate (32.1, 33.4)

**Source:** loadgen's acknowledgements, not `wallet_request_seconds_sum` and
`_count`. `docs/evidence/p6-s4/series/index.tsv` has no
`wallet_request_seconds` series, so the gate could not be recomputed from the
histogram. That leaves only the loadgen set below; the histogram set doesn't
exist.

**Method:** at each control plane evaluation, the window value is the mean
latency (`done_mono_ns - sent_mono_ns`) of acked transfers that finished in
the 30 s before it, placed on t_s. These are client-side figures; kind run b
puts them at about 0.75 ms above the histogram (section 4).
- **L:** every evaluation from t_s 30 (n 116, including 2 flagged `anchor` lines).
- **Before:** t_s 30 to 120.
- **During:** from the sixth evaluation after the apply to the fault's end
  (apply + 120 s, seq 32 to 49, as Stop 3). It does not run to the delete,
  which came about 250 s after the fault had ended.
- **After:** the evaluations after the fault's end.

Script and output: `p6-s4/d-gate32.py`, `p6-s4/d-gate32.txt`.

| Run | Window | n | min | Q1 | median | Q3 | p95 | max |
|---|---|---|---|---|---|---|---|---|
| L | t_s >= 30 | 116 | 0.01797 | 0.01810 | 0.01814 | 0.01822 | 0.01827 | 0.01840 |
| F5 | before | 18 | 0.01819 | 0.01820 | 0.01820 | 0.01822 | 0.01823 | 0.01825 |
| F5 | during | 18 | 0.10578 | 0.10592 | 0.10607 | 0.10643 | 0.10657 | 0.10669 |
| F5 | after | 11 | 0.01829 | 0.01831 | 0.02521 | 0.06243 | 0.09126 | 0.09846 |
| F10 | before | 18 | 0.01808 | 0.01810 | 0.01813 | 0.01816 | 0.01817 | 0.01818 |
| F10 | during | 18 | 0.18681 | 0.18758 | 0.18853 | 0.18920 | 0.18978 | 0.18980 |
| F10 | after | 11 | 0.01792 | 0.01796 | 0.04298 | 0.11608 | 0.17115 | 0.18480 |

- **(a) PASS:** F5's median during the fault, 0.10607, is above L's maximum, 0.01840.
- **(b) PASS:** the interquartile ranges during the fault don't overlap. F5
  is 0.10592 to 0.10643; F10 is 0.18758 to 0.18920.
- **Bucket shares, one window each:**
  - L, ending at t_s 116.5: 99.44% (0.01, 0.025], 0.56% (0.025, 0.05].
  - F5, ending at t_s 202.7: 99.80% (0.1, 0.25], 0.20% (0.075, 0.1].
  - F10, ending at t_s 203.3: 99.61% (0.1, 0.25], 0.39% (0.25, 0.5].
- **"After" medians are high** because those windows still contain the end of the fault.

## 2. Files changed (`afb108e` unless stated)

**The expression lives in code** (`signals.py`), not in chart values. The
chart values hold only the parameter sets.

| File:line | Change |
|---|---|
| `infra/control-plane/fyp_control_plane/signals.py:32` | `write_mean`: `sum(rate(wallet_request_seconds_sum{...}[30s])) / sum(rate(wallet_request_seconds_count{...}[30s]))`, the brief's expression word for word; samples and age queries unchanged. 0/0 is NaN, which counts as stale. `write_p95` removed from `QUERIES`. |
| `fyp_control_plane/score.py:23-25` | `SIGNALS = (repl_lag, write_mean)`; `LEGACY_SIGNALS = (repl_lag, write_p95)` |
| `score.py:52-72` | `from_dict` allows only the live set by default and refuses a write_p95 set: "a write_p95 set is for offline rescoring of evidence from before correction 32 only" (33.1) |
| `score.py:95` | `Params.for_rescoring`: offline only, either set |
| `score.py:101, 118, 124` | `to_dict`, `norms`, `score` iterate over the set's own names. The form is unchanged; it is still standard library only. |
| `fyp_control_plane/legacy_params.py` (new) | `kind-placeholder-1` and `-2`, as `p6-b.md` section 3 |
| `fyp_control_plane/loop.py:30`, `cli.py:41,105` | import order, and an unused `noqa` (ruff only) |
| `tests/test_legacy.py:18-39` (new) | refused by `Params.from_dict` and by `Settings.from_env` (config load); rescoring accepts only the two sets; **check 13's JSONL rescores exactly under `kind-placeholder-2`** (59 scores and every norm, `==`), one act line |
| `tests/fixtures/check13-r-20261127T070610Z-4df2.jsonl` (new) | check 13's control plane log, 51,059 B, 61 lines (evidence is gitignored, so CI needs a copy) |
| `tests/test_signals.py:13, 34` | the new expression; `write_p95` not queried; zero count is stale |
| `tests/helpers.py`, `test_loop.py`, `test_server.py`, `test_score.py`, `test_cli.py` | `write_p95` renamed to `write_mean`; ruff fixes |
| `tests/test_records.py` | ruff fixes (files read without bare `open`) |
| `infra/control-plane/pyproject.toml:4`, `uv.lock` | 0.1.0 becomes 0.2.0 |
| `infra/charts/control-plane/templates/_helpers.tpl:16` | the guard requires `write_mean` |
| `infra/charts/control-plane/values-local.yaml:35-38` | `kind-mean-bootstrap` (33.2); then `kind-placeholder-3` (`3c84a3e`) |
| `infra/charts/control-plane/values-eks.yaml:25-28` | `eks-uncalibrated` `write_mean` {b 0.01827144706788519 (L's inclusive p95, n 116), c 0.1885300415545902 (F10's median during the fault, n 18)}; `repl_lag` unchanged |

The JSONL `signals` key, the `fyp_cp_signal{signal=...}` label and the
`cp-ctl.sh status` output all take the name from the code, so none needed an
edit. Panel 13 labels by `{{signal}}`, so the dashboard is unchanged. The
JSONL `schema` is still 1. No script in `infra/scripts` reads the signal key.

**Tests:**
- control plane 63 passed; loadgen 37 passed;
- all 21 `infra/scripts/tests` suites pass;
- `ruff check` (0.17.4) clean: the 19 findings it reported were the same at HEAD, and I fixed them;
- `shellcheck -x` clean (no shell script changed).

## 3. Image and pin (32.4)

- **CI build:** tag `0.2.0-afb108e`. The index digest is
  `sha256:cf7a58373ec71b76b9f378c0e855c415c9f247970bb0d16c75e415bcd26ca835`.
  Its self-check passes on both linux/amd64 and linux/arm64.
- **Pin:** `pin-image.sh fyp/control-plane 0.2.0-afb108e` wrote it into
  `values-local.yaml`, and I copied it into `values-eks.yaml`. Commit `452f035`.
- **`check-eks-values.sh`:** `CHECK-EKS-VALUES: PASS`.

## 4. Kind check on `fyp` (32.5, 33.3)

**Docker rule, start record:** `docker-desktop | Docker Desktop`; `kind get
clusters` lists `fyp`; kind-fyp's server is `https://127.0.0.1:37191`.

**Upgrade:** `helm upgrade control-plane` went to revision 5, with the user's approval.
- Only control-plane-0 was replaced (restarts 0); every other pod's UID and
  restart count stayed the same.
- **5.1:** status showed the image `cf7a5837...ca835`, `log` 1.0,
  `kind-mean-bootstrap`, not armed. `write_mean` was stale while idle, because
  no transfer had run since the services started.

**Run a (`r-20261130T065329Z-583c`, steady 300, log):**
- **Verdicts:** exit checks 1, 3, 4 and 5 PASS; `STABLE: PASS` (patroni-2, TL 15);
  `ROWS BY ID: PASS` (10,531), data loss 0; money conserved.
- **Control plane:** 60 lines (59 `none`, 1 `skip_stale` at seq 1), all
  `near`. `write_mean` is present on every line after the first transfer + 30 s.
- 0 503s; longest gap between transfer acks 0.160 s; in_flight at most 12.
- Analysis: `runs/r-20261130T065329Z-583c/d-analysis.txt`.

| Signal | n | min | median | p95 | max |
|---|---|---|---|---|---|
| write_mean | 59 | 0.011526 | 0.0121757 | 0.0149453 | 0.0151552 |
| repl_lag | 60 | 0.0019995 | 0.002972 | 0.00496392 | 0.00529 |

**Run b (`r-20261130T070232Z-8115`, as run a with `netchaos.sh apply 5 120`):**
- **Verdicts:** all PASS as run a; `STABLE: PASS`, so no failover.
- **Fault:** on leader patroni-2, `qdisc netem ... delay 5ms` 26 s after the
  apply. `delete` reported `DELETE: CLEAN` (`noqueue`), and `check` exited 0
  after the run.
- **Placing the apply:** by the monotonic clock (one kernel on kind), the apply
  call ran at t_s 120.794 to 121.080. The wall clock was unusable for this
  (see below).
- **Control plane:** 60 lines, all `none` and `near`; max score 0.420 (threshold 1.0).
- 0 503s; longest gap between transfer acks 0.349 s; in_flight at most 14.
- Driver output and analysis: `runs/r-20261130T070232Z-8115/d-fault-driver.txt`, `d-analysis.txt`.

| Signal | Before (t_s 30-120, n 18) | During (seq 31-48, n 18) | After (n 12) |
|---|---|---|---|
| write_mean | 0.020026 | 0.095383 | 0.013711 |
| repl_lag | 0.006647 | 0.010604 | 0.003552 |

- **Above run a's maximum for 6 consecutive evaluations: yes, 52.** The test
  says nothing here: run b's `write_mean` was already above run a's maximum
  (0.01516) before the fault (for example 0.0213 at seq 21). During the fault
  it held at 0.0950 to 0.0960 from seq 30 to 48. It was back to 0.0137 by
  seq 53, 22 s after the fault's end.
- **The first histogram check (33.4).**
  - In steady state, loadgen's mean is above the histogram's by 0.75 ms
    (median; run a 0.50 to 1.82 ms). That's the hop from loadgen to the
    transaction service.
  - In run b the median difference is also 0.77 ms. It reaches -8.1 and
    +22.0 ms only at the fault's edges, where the two 30 s windows don't line up.
  - So session 4's loadgen figures are about 0.75 ms above what `write_mean`
    will read; that's 4% of a steady value and under 1% during a fault.
  - Output: `runs/r-20261130T070232Z-8115/d-histogram-vs-loadgen.txt`.

**`kind-placeholder-3` (5.4, `3c84a3e`):**

| Signal | b (method) | c (method) |
|---|---|---|
| repl_lag | 0.004963916666666667 (run a, n 60, inclusive 95th percentile, correction 17) | 0.01060425 (run b median, seq 31 to 48, n 18, check 12) |
| write_mean | 0.014945326460996139 (run a, n 59, same) | 0.09538297851177814 (same) |

- Weights are 0.5 each, and c > b for both signals. The two readings of
  check 12's window start ("30 s after the apply" and "6 evaluations after")
  both pick seq 31.
- **Both signals are set from runs a and b, as `-1` and `-2` were each set
  whole from their runs. The user accepted this on 30 Nov, and it stays.**
  `repl_lag`'s c is now a 5 ms figure (0.0106); in `-2` it was a 20 ms one
  (0.0250).
- **Deployed:** `helm upgrade` revision 6, values only, and control-plane-0
  restarts 0. `cp-ctl.sh status`: `log`, 1.0, not armed, run_id null,
  `kind-placeholder-3` with the values above, image `cf7a5837...ca835`.

**Docker rule, end record:** `docker-desktop | Docker Desktop`; `fyp`;
`https://127.0.0.1:37191`. `netchaos.sh check`: 0 objects.

## 5. For session 5 (3 Dec)

1. **Steady `write_mean` moves between runs.** Kind run a's median was
   0.0122; run b's, before the fault, was 0.0200 (1.6x).
   - `repl_lag` moved more: 0.00297 and 0.00665 (2.2x). So `write_mean` does
     not wander more than `repl_lag` here, but both baselines shift from run
     to run.
   - On EKS, session 4's runs were much steadier on the loadgen proxy:
     0.01814, 0.01820 and 0.01813.
   - A fall-back or "above steady" rule should be judged against each run's
     own before-window, not against another run's maximum.
2. **`write_mean` separates fault sizes where `write_p95` couldn't.** EKS
   (loadgen proxy): 5 ms 0.106 s, 10 ms 0.189 s. Kind 5 ms: 0.0954 (histogram).
3. **`eks-uncalibrated`'s `write_mean` placeholders come from loadgen, so
   they read about 0.75 ms high.** b 0.01827 will sit just above the true
   steady p95 (about 0.0175). That's harmless for a rehearsal; calibration
   replaces them.
4. **The laptop's wall clock gained +38.4 s over 420 s** in run b (24 steps,
   about +2.6 s every 30 s), and run a showed the same.
   - The run's laptop-side stamps (the driver's wall times) were off by about
     10 s, so I placed the fault by the monotonic clock instead.
   - Prometheus queries run on the cluster's wall clock (the same kernel on
     kind), so a 30 s window may cover about 27 s of real time. A ratio such
     as `write_mean` is barely affected by that.
   - On EKS the nodes keep their own clocks.
5. **The histogram series are now exported (correction 34, `49efe8a`).**
   `prom-export.sh` now also writes three files:
   - `signal-write_mean.json`: the control plane's expression, checked equal
     to `signals.py`'s;
   - `raw-wallet_request_seconds_sum-transfers.json` and
     `raw-wallet_request_seconds_count-transfers.json`.

   Session 5 can recompute `write_mean` from the export, not only read it from
   the JSONL. `shellcheck -x` is clean. No test or golden file lists the
   export queries, so none needed an update.
6. **The EKS fault-timing issue still stands** (Stop 3 section 10 item 5).
   Run b's fault was applied by a scratch driver. It took the run's output
   path as an argument and applied at t_s 120.8, but it is not committed.

## 6. Correction 35 (30 Nov 2026)

### 35.1 Live check of `prom-export.sh` on `fyp`

**Docker rule, start record:** `pgrep` found Docker Desktop;
`docker-desktop | Docker Desktop`; `kind get clusters` lists `fyp`;
kind-fyp's server is `https://127.0.0.1:37191`. Prometheus has run since
27 Nov 05:02Z, so run b's range was still in Prometheus. No new run was started.

**Export:** `prom-export.sh p6-d 2026-11-30T07:02:00Z 2026-11-30T07:09:00Z`
(run b's wall range is 07:02:33 to 07:08:00, with a margin either side).
26 queries, 0 failed, none empty, one port-forward start, 0 retries. Written
to `docs/evidence/p6-d/series/`. Check script and output:
`p6-d/c35-live-check.py`, `.txt`.

| | Criterion | Result |
|---|---|---|
| a | the three new files non-empty | **PASS**: `signal-write_mean.json`, `raw-wallet_request_seconds_sum-transfers.json`, `raw-wallet_request_seconds_count-transfers.json`, 1 series and 85 points each |
| b | `write_mean` recomputed from the raw exports equals `signal-write_mean.json`, relative difference < 1e-9 | **FAIL as written** (see below): max 1.59e-01. 65 of 71 points agree to 2.3e-16; the 6 others agree exactly (< 1.2e-16) only with a different first sample |
| c | medians within 5% of 0.0200 / 0.0954 / 0.0137 | **PASS**: 0.019915 (-0.42%, n 19) / 0.095383 (-0.02%, n 20) / 0.013812 (+0.81%, n 12) |

**Why (b) fails, and what it shows.**
- **The recompute.** rate()'s window (t-30, t] starts at the first raw scrape
  after t-30. `_sum` and `_count` are scraped together, so rate()'s
  extrapolation cancels in the ratio. The ratio is then (S(t) - S(first)) /
  (C(t) - C(first)).
- **The export loses the sample times.** It is a 5 s `query_range`, so each
  point is the latest sample at or before the step, and the scrape times are
  gone.
  - When a scrape landed in (t-30, t-25], the first sample is the value at
    t-25. That covers 65 of 71 points, which agree to 2.3e-16.
  - At 6 points (07:03:05, 07:03:40, 07:04:45, 07:05:50, 07:06:55,
    07:08:15Z) no scrape landed there, so the first sample is the value at
    t-20. With that choice all 6 agree exactly. With t-25 they differ by
    1.3e-04 to 1.59e-01.
- **The step values can't decide which case applies.** A missing scrape and a
  flat counter (before the run's first transfer) look the same in them. So no
  rule that uses only this export can pick the right sample every time, and
  I'm not claiming a PASS.
- **Clock steps.** Each of the 6 points falls a few seconds after one of
  clockwatch's 28 wall-clock steps in that range. Most steps didn't cause one,
  so the link is plausible, not shown.
- **NaN points.** 14 points are NaN: no transfer in the window, before the
  run and after it. That's stale by design (32.2).
- **Conclusion.** The export is consistent with Prometheus's own
  `write_mean` at every point; the step grid alone can't prove it at 6 of them.
- **To make (b) checkable exactly** (needs your decision):
  - export the raw samples with their timestamps (an instant query of
    `wallet_request_seconds_sum{...}[<range>]`); or
  - use a step well below the scrape interval.

### 35.2 Test

`infra/scripts/tests/prom-export/run.sh` (`d47dc4d`):
- **How it reads the expressions:** it parses both expressions out of the
  source with `ast`, evaluating each with its own `WRITE_SEL`. That is the
  Python block in `prom-export.sh`, and `QUERIES["write_mean"]["value"]` in
  `signals.py`, which is not imported.
- **Cases:** `same` checks the two are equal after collapsing whitespace.
  `detects` checks that a `[60s]` copy compares unequal.
- **Results:** `PROM-EXPORT WRITE_MEAN: ALL PASS`. Run against a scratch copy
  with a drifted export expression, it exits 1. `shellcheck -x` is clean.

### 35.3 Phase 7 worktree

| Step | Output |
|---|---|
| `git worktree list` (before) | `/home/shawn/projects/fyp-predictive-failover d47dc4d [main]`; `/home/shawn/projects/fyp-predictive-failover-p7 3a79d8e [p7/experiment]` |
| `git -C .../fyp-predictive-failover-p7 status --porcelain` | empty (0 lines) |
| `git worktree remove /home/shawn/projects/fyp-predictive-failover-p7` | rc 0 |
| `git branch -d p7/experiment` | `Deleted branch p7/experiment (was 3a79d8e).` (merged in `6b35d6a`) |
| `git worktree list` (after) | `/home/shawn/projects/fyp-predictive-failover d47dc4d [main]` |

Correction 35's commits:
- `3050751` (the brief);
- `d47dc4d` (the test);
- this report section.

Not pushed.
