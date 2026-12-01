# P7 freeze: eks-cal-1

Tag `p7-score-freeze` (annotated, "Score frozen: eks-cal-1 (D329)") on
`d8bbfe0`, 2026-12-01T08:36:08Z. Calibration: EKS session 5, 1 Dec 2026
(`p7-s5.md`).

## 1. Parameter set

| Field | repl_lag | write_mean |
|---|---|---|
| b (s) | 0.002002916666666667 | 0.027495812987516154 |
| c (s) | 0.0119685 | 0.1980861755144348 |
| weight | 0.5 | 0.5 |

`params_id` `eks-cal-1`, `window_s` 30. Source: `docs/evidence/p7/s5-calibration.json`
`params` (equal to `signals.<name>.b.value` and `.c.value`), copied at full
precision. The rendered chart (`helm template`, `params.json`) carries the
same floats.

Set sha256 (as `cp-ctl.sh status` is hashed by the gate, `scenario.py
status-params`: canonical JSON, sorted keys, no spaces):
**`f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b`**. The
same hash comes from `values-eks.yaml` (`scenario.py expected-params`), from
`Params.from_dict(...).to_dict()`, and from the rendered `params.json`; it is
pinned in `infra/control-plane/tests/test_eks_cal_1.py`.

File: `infra/charts/control-plane/values-eks.yaml` at the tag, sha256
`0ff1771a7926f34fdfda21f14dcbc88f35aa94fe1d7bb223fda25e96dd92a21e`. The pin also
replaced the comment above the set, which described `eks-uncalibrated`;
nothing else in the file changed.

## 2. What is frozen with it

- **Signals** (`infra/control-plane/fyp_control_plane/signals.py`):
  - `repl_lag` (`signals.py:25`): `max(avg_over_time(fyp_pg_replication_replay_lag_seconds[30s]))`
  - `write_mean` (`signals.py:34-35`): `sum(rate(wallet_request_seconds_sum{job="wallet",service="transaction",route="/api/transfers"}[30s])) / sum(rate(wallet_request_seconds_count{job="wallet",service="transaction",route="/api/transfers"}[30s]))`
  - Staleness: samples and age per signal (`signals.py:26-27`, `:37-38`), stale
    after 10 s (`settings.py:21`, D260).
- **Window:** 30 s (`score.py:26`). **Evaluation interval:** 5 s (`settings.py:20`, D96).
- **Control plane image:** `public.ecr.aws/i6w7o2q3/fyp/control-plane:0.2.0-afb108e`,
  digest `sha256:cf7a58373ec71b76b9f378c0e855c415c9f247970bb0d16c75e415bcd26ca835`
  (values-local.yaml and values-eks.yaml). **Chart:** `control-plane` version
  `0.1.0` (`Chart.yaml`; its informational `appVersion` reads
  `control-plane-0.1.0-777f92b`, and the digest decides what runs).
- **Node AMI** `1.36.5-20261119`, kernel `6.18.62-127.179.amzn2023.aarch64` (D319).
- **Patroni at C3** (D254): ttl 20, loop_wait 1, retry_timeout 3,
  maximum_lag_on_failover absent. **Load:** 50 tx/s, 70/30, seed 20261105.
- **Faults:** Fc 10 ms and Fe 5 ms on all of the target's egress (D304).
- **Designated leader** `patroni-0`, switched back before every run (D309).
- **Scenario files** (`infra/scripts/experiment/scenarios/`):

  | File | sha256 |
  |---|---|
  | `blip.yaml` | `9b2864182ffb3ed4e1df9d0d79beba52ca77731172de26ac013f56d4d3132b29` |
  | `cal-fc.yaml` | `486cfe24e27e737d49e532c5b969082749963043d3939de2f10c9e933935486b` |
  | `cal-steady.yaml` | `62493fc02765acba915d930bca22cc22dfb6833f33c79823b149b4274288b917` |
  | `crash.yaml` | `f9381be7e41f21cff34f060547bc70ab4f28c2d7f2f630465331aa3c2a1e1e2a` |
  | `slow-recovers.yaml` | `819378af16cde361b332e47f727c57a13fd28e94d7441eeb1240456451cbd91c` |
  | `slow-then-crash.yaml` | `7c248f31f286bb210dc215999a97245b24cc1f07a36a1b1bcf0e19c32eb6f70f` |

## 3. Calibration

- **Runs:** steady Cal-S1 `r-20261201T022756Z-ff33`, Cal-S2
  `r-20261201T024634Z-a258`; Fc Cal-F1 `r-20261201T030448Z-f9c0`, Cal-F2
  `r-20261201T031710Z-7c3c`, Cal-F3 `r-20261201T040838Z-3064`.
- **Figures** (`p7-s5.md` 8.1):

  | Figure | Value | n | Source runs and rule |
  |---|---|---|---|
  | repl_lag b | 2.003 ms | 242 | Cal-S1, Cal-S2: every non-stale line |
  | repl_lag c | 11.969 ms | 54 | Cal-F1, F2, F3: window lines |
  | write_mean b | 27.496 ms | 240 | Cal-S1, Cal-S2: every non-stale line |
  | write_mean c | 198.086 ms | 54 | Cal-F1, F2, F3 |
  | floor | 0 | 2 runs | Cal-S1, Cal-S2 |
  | range lo | 0.00139 | 228 | steady score p99 (inclusive), t_s ≥ 30 |
  | range hi | 0.99768 | 54 | median score under Fc |

- **Band:** repl_lag [1.323, 2.080] ms; write_mean [26.357, 27.906] ms (n 228,
  near lines with t_s ≥ 30).
- **Floor:** 0 failed transfers (D300).
- **D262 range:** lo 0.0013895913179014974, hi 0.9976830953667009.
- **Live thresholds:** 0.25, 0.50, 0.75.
- **Validity:** each signal's scaled value ≤ 0.1 on the 6 evaluations before
  injection, stale fails (D316). Raw equivalents: repl_lag ≤
  0.0029994750000000006 s and write_mean ≤ 0.044554849240208014 s.

## 4. Rescoring check

Information only, not judged. The set was read from `values-eks.yaml` at the
pin and scored with the control plane's `score.score`, over the evidence of
session 5:

| Figure | Value | n | Note |
|---|---|---|---|
| Steady score p99, Cal-S1 and S2, t_s ≥ 30 | 0.0013895913179014974 | 228 | equals range lo exactly |
| Median score under Fc, Cal-F1 to F3 | 0.9976830953667009 | 54 | equals range hi exactly |
| R2 (slow-recovers ref) median score during Fe | 0.4920 | 18 | seqs 33 to 50; min 0.4900, max 0.4943 |
| R1 (slow-then-crash ref) median score, 6 evaluations after injection to the freeze | 0.5419 | 3 | seqs 33 to 35; injection t_s 132.836, freeze t_s 177.839; min 0.5413, max 0.5434 |

## 5. Predictions recorded before session 6

- Fe scores about 0.49 (36.3), so θ 0.50 is expected to split across runs:
  some cross, some don't (item 138). The grid is not moved.
- At θ 0.25 both slow scenarios are expected to cross under Fe. At θ 0.75,
  neither is expected to cross before detection.

## 6. Deviations

1. The four calibration runs marked discarded count (D327); the cause was
   fixed by correction 15.1 (D328). Their matrix lines and harness folders
   stay as written (item 9.7). Read under 15.1's rule, each capture passes:
   0 rows at timeline 1.
2. Cal-F1's launch carried a redirect and `&`; its banner was lost; the
   harness record is complete.
3. Session 5 ran unattended (correction 14). E was set from the user's "about
   3.75 hours remaining".
4. Teardown, as the user supplied it: `eks-down.sh` cluster destroy, apply
   413.0 s wall clock (412.4 s monotonic), 13 resources destroyed; cluster not
   found from 2026-12-01T08:25:04Z (+414.9 s wall clock, so the destroy began
   about 08:18:09Z); leftovers check at 08:25:22Z: `LEFTOVERS: NONE` (0 EKS
   clusters, EC2 instances, EBS volumes, NAT gateways, Elastic IPs, load
   balancers, network interfaces in the fyp VPC).

## 7. After the tag

A change to anything in Sections 1 and 2 voids every run after it. Phase 6's
slip rule did not apply: calibration ran on EKS.
