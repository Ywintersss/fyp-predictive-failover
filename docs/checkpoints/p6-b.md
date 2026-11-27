# P6 Stop 2: Phase B, acceptance on `fyp`

Drafted unattended under correction 21 (H), reviewed by the user, completed
under correction 22. Tagged `p6-kind-acceptance` (annotated, not pushed).

Date: 27 Nov 2026. Brief `docs/briefs/CC_Brief_P6_ControlPlane.md` with
corrections 1 to 22. Every figure in this report is a kind timing and not a
measurement (D59). Evidence is in `docs/evidence/p6/b-*` unless a path says
otherwise; `docs/evidence/` is gitignored, so none of it is committed.

## UNATTENDED RUN SUMMARY

(Same block as at the top of the notes entry and at the end of the session.)

- **Verdicts.** Checks 4 to 15: PASS (check 9 under correction 20; check 14
  from the user's screenshot, correction 22).
- **Unattended (correction 21):** check 12 PASS, check 13 PASS, check 15 PASS.
  No stop rule fired. The Docker rule passed at every check, start and end.
- **Commits this session after Stop 1** (none pushed after `777f92b`):
  `c1abbf0`, `6e4e1dc`, `772661f`, `a0d8769`, `fad9665`, `892fcf6`,
  `777f92b` (pushed up to here), `2ef3e1e`, `c7e1e53`, `65174db`, `6af7f1a`,
  `e82c2ca` (Stop 2 draft), `86d58d6` (correction 22), and the Stop 2 commit
  that carries the tag.
- **Safe state at the end (C):** `kubectl get networkchaos -A` empty; tc
  qdisc `noqueue` on eth0 of patroni-0, -1 and -2; control plane log, 1.0,
  `kind-placeholder-2`, not armed, restart count 0; `/cluster` no
  `scheduled_switchover`, leader patroni-2 on timeline 13, patroni-0 and
  patroni-1 streaming, lag 0. No pod restarted since the check 5 baseline.
- **Decided by the user (correction 22):**
  1. Candidate (D263, no candidate, already decided, clarifying D271's wording): accepted as is. The switchover body
     carries no candidate; Patroni picks the promoted node at the scheduled
     time. `action.member` is the REST endpoint the request was sent to,
     never the promoted node (check 9: sent to patroni-0, patroni-1 promoted;
     check 13: sent to patroni-0, patroni-2 promoted).
  2. `write_p95`'s `c` in `kind-placeholder-2` (4.863) reflects a saturating
     fault: kept by correction 21 D, recorded under OQ69 and OQ70.
  3. recommend mode is dropped (D258).
- **Still open:** the user pushes `main` and the tag `p6-kind-acceptance`.

## 1. Commits

| Commit | What |
|---|---|
| `c1abbf0` | Correction 14: `cp-ctl.sh` disarm under `timeout 45`, "disarm unconfirmed", fetch retries; tests |
| `6e4e1dc` | Pin `fyp/control-plane` `0.1.0-98dc022` |
| `772661f`, `a0d8769` | Brief corrections 15, 16 and 17 |
| `fad9665` | Values: `kind-placeholder-1` (check 7) |
| `892fcf6` | Notes: check 8's test run id, check 7 |
| `777f92b` | Correction 18: `control-plane: act only while armed (D275)` (register ID D277; see the erratum in the notes) |
| `2ef3e1e` | Pin `fyp/control-plane` `0.1.0-777f92b` (the D277 build) |
| `c7e1e53` | Brief correction 20; notes on checks 8 and 9 |
| `65174db` | Brief correction 21 |
| `6af7f1a` | Values: `kind-placeholder-2` (check 12) |
| `e82c2ca` | Stop 2 draft; notes: unattended run summary |
| `86d58d6` | Brief correction 22 (D263 no candidate, clarifying D271; recommend dropped); draft revised |
| this commit | Stop 2 final: check 14 PASS; tag `p6-kind-acceptance` |

## 2. Checks

| Check | Section 5 item | Verdict | Evidence |
|---|---|---|---|
| 4 | Setup: C3, exporter Secret, `helm upgrade observability` (revision 2), exporter up, `helm install control-plane`, status log 1.0 `kind-placeholder-0` | PASS | `b-check4-00` to `-07`, `b-pin-*`, `b-check-eks-values.txt` |
| 5 | Check 1, placement and health; correction 15 reads | PASS | `b-check5-00` to `-02` |
| 6 | Check 2, log mode leaves the run alone (`r-20261127T051410Z-3797`, 600 s) | PASS | `b-check6-*`, `docs/evidence/runs/r-20261127T051410Z-3797/` |
| 7 | Placeholder 1 | PASS | `b-check7-*` |
| 8 | Check 6, configuration rules (test id `r-20000101T000000Z-0c08`) | PASS | `b-check8-*` |
| 9 | Check 3, forced trigger (`r-20261127T061631Z-8ef0`, act/0.0) | PASS under correction 20 | `b-check9-*`, `b-c18-*`, `docs/evidence/runs/r-20261127T061631Z-8ef0/` |
| 10 | Check 7, evidence (checks 6 and 9) | PASS | `b-check10-*` |
| 11 | Check 4, the slow fault moves the score (`r-20261127T064310Z-ea83`, 20 ms) | PASS | `b-check11-*`, `docs/evidence/runs/r-20261127T064310Z-ea83/` |
| 12 | Placeholder 2 | PASS | `b-check12-*` |
| 13 | Check 5, the slow fault triggers (`r-20261127T070610Z-4df2`, act/0.4, 20 ms) | PASS | `b-check13-*`, `docs/evidence/runs/r-20261127T070610Z-4df2/` |
| 14 | Grafana panels 13 and 14 | PASS | `check8-panels-2026-11-27.png` (the user's screenshot, file name as given in correction 22), `b-check14-howto.txt` |
| 15 | End state | PASS | `b-check15-*` |

### Check 4
`patroni-config.sh C3` PASS (REST `/config` on 3 members, etcd key and
lease TTL 20 s agree). `create-exporter-secret.sh` created
`monitoring/postgres-exporter`. One `helm upgrade observability` gave
revision 2 (exporter Deployment, Service and ConfigMap added; Prometheus
and Grafana rolled). `up{job="postgres-exporter"}` 1; three
`fyp_pg_replication_*` series for both replicas; 0 default collector series
(Stop 1 decision 8). `helm install control-plane` revision 1; control-plane-0
Ready on `fyp-control-plane` at the pinned digest; status log, 1.0,
`kind-placeholder-0`.

### Check 5
Spec and imageID equal the pinned digest. 15a: 43 pods, every restart before
check 4; loadgen-0 last terminated `Unknown`, exit 255, at 04:29:57Z (before
check 4 at 05:01:29Z); the 60 s second read is unchanged. 15b: history
baseline; the TL 10 row (04:30:42Z) matches the morning's Docker Desktop
restart.

### Check 6
STABLE PASS, ROWS BY ID PASS (21,101 ids), data loss 0, money conserved,
exit checks 1, 3, 4, 5 PASS. 120 lines, every one with the 23 fields; 119
`none`, 1 `skip_stale` (seq 1, `t_s` 3.06, write_p95 only), 0 `would_act`.
Both signals present on all 114 lines after the first 30 s.

### Check 7
`b` by correction 17 (inclusive 95th percentile of each signal's non-stale
window values in check 6's JSONL). See section 3.

### Check 8
Armed on `r-20000101T000000Z-0c08` (recorded in the notes before the arm):
`PUT /config` 409 twice (one a no-op). Outside a run: thresholds -0.1 and
1.1 and mode `recommend` each 422. The test file's 3 lines all carry mode
log and threshold 1.0. End: log, 1.0, `kind-placeholder-1`, not armed.

### Check 9 (PASS under correction 20)
One act (seq 2, 202, member patroni-0, body leader patroni-2 and
`scheduled_at` +2.000 s in +00:00 form); one `action_result` `switched`
(ref_seq 2, new leader patroni-1, timeline 11 as `/cluster` showed it 0.33 s
after promotion); history one new row (TL 11, 06:16:43.950Z, patroni-1),
within the confirm window; 58 later crossings all `skip_latched`; ROWS BY ID
PASS (10,419), data loss 0, money conserved. repl_lag back on the new
replica set at evaluation 2 after the leader change (6.2 s). D277 live: 4
idle lines between `config act 0.0` and the arm (all `skip_stale`), and 4
idle lines after the disarm with write_p95 fresh and crossed, all
`skip_gate` `not_armed`; no act in the idle log. Recorded, not counted:
STABLE FAIL, exit check 1 FAIL (112 503s), exit check 4 FAIL.

### Check 10
Both runs' JSONL match the pod (size, sha256, lines). `t_s` on every line:
check 6 120 near; check 9 61 near and 1 anchor (seq 62, the last line,
`skip_latched`, 1.087 s after the last send, so outside the send range
although 196 acks rows lie within 5 s; not the act line). Act line `t_s`
6.134, promotion `t_s` 9.821: gap 3.687 s (within 5 s). No clockwatch step
between the two stamps (the nearest: +3.011 s at 06:16:38.567Z, before the
act).

### Check 11 (20 ms, log mode)
Fault on patroni-1 (the leader at +120 s), netem seen on eth0 30 s in. Both
signals above `b` for all 24 evaluations during the fault (want 6); back
below `b` at evaluation 6 (repl_lag) and 7 (write_p95) after its end (want
12). No switchover: STABLE PASS, history unchanged, leader patroni-1 on
every 5 s read; ROWS BY ID PASS (9,198), data loss 0. NetworkChaos deleted;
qdisc back to `noqueue`. 50 ms not needed. Recorded: exit check 1 FAIL
(1,333 503s during the fault).

### Check 12
`c` by correction 21 D. See section 3. One `helm upgrade control-plane`
(revision 4, values only); control-plane-0 restart 0; status
`kind-placeholder-2` with the new `c`, log, 1.0, not armed; no other pod
restarted.

### Check 13 (20 ms, act/0.4)
Before: leader patroni-1, both replicas streaming, no
`scheduled_switchover`, history baseline 11 rows. No act before the apply
(max score 0.00058); exactly one act after it (seq 27, 202, member patroni-0,
the first streaming replica in `/cluster` order, not the leader); one
`action_result` `switched` (new leader patroni-2, timeline 12 per
correction 20); one new history row (TL 12, 07:08:30.708Z, patroni-2),
3.99 s after the send; 20 later crossings all `skip_latched`; ROWS BY ID
PASS (10,162), data loss 0, money conserved; no act in the idle log after
the disarm (30 lines: 5 `none`, 25 `skip_stale`). Recorded, not counted:
STABLE FAIL (patroni-1 TL 12 to patroni-2 TL 13), exit check 1 FAIL (369
503s), exit check 4 FAIL. Timings in section 4.

### Check 14
The user's screenshot of the whole dashboard (`Screenshot 2026-11-27
153716.png`, copied to `check8-panels-2026-11-27.png`, sha256 `9c338fd7…`)
covers 2026-11-27 06:15:00 to 07:15:00 UTC, the range in
`b-check14-howto.txt` (checks 9 to 13). Panels 13 "Predictive health score"
and 14 "Replication lag (leader's view)" are both visible over it: check 9
at about 06:16, check 11's fault from 06:45 to 06:48, check 13 at about 07:08
(threshold 0.4, score rising, patroni-2 leader after). The user's two
single-panel views (153744, 153819) show the same range but are cut off at
about 07:07 by Grafana's "View panel" pane, so they do not show check 13;
kept as supporting evidence.

### Check 15
No NetworkChaos; tc qdisc `noqueue` on eth0 of all three Patroni pods; REST
`/config` C3 on all three (ttl 20, loop_wait 1, retry_timeout 3,
`maximum_lag_on_failover` absent); control plane log, 1.0, restart 0 on the
current pod (started 07:04:40Z); no pod restarted against the check 5
baseline (only db-reset Job pods churned); Docker rule end record
`docker-desktop | Docker Desktop`, `fyp`, `https://127.0.0.1:37191`.

## 3. Placeholder sets (P4; kind values, never measurements, D59)

| Set | Signal | b (n, method) | c (n, method) | w |
|---|---|---|---|---|
| `kind-placeholder-1` (check 7, `fad9665`) | repl_lag | 0.005081508333333333 (n 120; inclusive 95th percentile, correction 17, check 6) | 0.2 (4.3 item 4; above 3b) | 0.5 |
| | write_p95 | 0.024355830642518318 (n 119, 1 stale; same) | 0.25 (4.3 item 4; above 3b) | 0.5 |
| `kind-placeholder-2` (check 12, `6af7f1a`) | repl_lag | as set 1 | 0.025028500000000002 (n 18; median, check 11 seq 31 to 48, correction 21 D) | 0.5 |
| | write_p95 | as set 1 | 4.863017632085429 (n 18; same; saturated, OQ69) | 0.5 |

Check 12's window start has two readings ("the first evaluation 30 s after
the apply" and "6 evaluations after", 16b); both pick seq 31.

## 4. Slow-fault figures (kind timings, D59)

Check 11 (20 ms, log, `kind-placeholder-1`): medians before / during /
after: repl_lag 0.00394 / 0.02453 / 0.00373; write_p95 0.02427 / 4.863 /
0.02435. write_p95's median during the fault is in bucket (2.5, 5.0]. Max
score 0.558 (threshold 1.0, no `would_act`).

Check 13 (20 ms, act/0.4, `kind-placeholder-2`), on the wall clock, the
laptop and pod monotonic clock (one kernel), and loadgen `t_s`:

| Event | Wall | t_s |
|---|---|---|
| Fault apply (`kubectl apply` returned) | 07:08:11.852Z | 120.659 |
| First crossing (= the act line, evaluation 3 after the apply, score 0.575) | 07:08:26.771Z | 135.579 |
| Switchover send (`action.wall_ns_before`) | 07:08:26.716Z | — |
| Promotion (history row, correction 20) | 07:08:30.708Z | 139.515 |

Differences, identical on wall, monotonic and `t_s` to the millisecond (the
run's clockwatch saw +0.57 s over 420 s): apply to crossing 14.920 s;
crossing to act 0 (same evaluation); act to promotion 3.936 s; apply to
promotion 18.856 s.

## 5. Check 11 against check 13 (n = 1 each)

The same fault in both: a 20 ms egress delay on the Patroni leader
(patroni-1), no target, 120 s, applied at +120 s of a 300 s steady run.
Check 11 (mode log, the reactive arm) had no failover by Patroni and 1,333
503s over `t_s` 130.3 to 237.5, the length of the fault. Check 13 (mode act,
threshold 0.4) switched at apply + 18.856 s and had 369 503s over `t_s`
122.72 to 141.02. This is one run each, the figures are kind timings (D59),
the fault saturates the system (OQ70), and a fault on the leader alone is
the best case for any switchover. The comparison shows only that the mechanism
works end to end on kind.

## 6. Corrections 14 to 23

14 `cp-ctl.sh` disarm timeout 45, "disarm unconfirmed", fetch retries.
15 Check 5 baseline reads; later restarts reported with reasons.
16 Clock drift accepted (D276): clock records, windows by evaluation count,
NetworkChaos stamps on both clocks, drift per check in Stop 2.
17 Check 7's `b` by inclusive 95th percentile.
18 Act mode acts only while armed (D277).
19 Raw output saved before filtering.
20 `action_result.timeline` meaning; check 9 judged from history.
21 Unattended run of checks 12, 13, 15 and this draft.
22 Candidate accepted as is (D263, no candidate, already decided, clarifying D271's wording); recommend dropped (D258); the check 11
against check 13 section; the decision list replaced.
23 Decision ID fix: clock drift D276, act only while armed D277, no
candidate D263 (clarifying D271's wording); the register wins.

recommend mode is dropped (D258): `PUT /config` refuses it (check 8, 422)
and no `/approve` route exists (Stop 1 decision 1).

## 7. For session 4 and phase 7

- **`action_result.timeline` (correction 20)** is the timeline `/cluster`
  showed on the first read with the new leader, which can still be the old
  one (check 9: 0.33 s after promotion, 11). Phase 7 analysis takes the
  promotion stamp and the timeline from the `patronictl history` row, not
  from `action_result`; `action_result.wall_ns` is when the control plane
  saw the new leader.
- **D277** (act only while armed) is live: check 9's four idle `skip_gate`
  `not_armed` lines (06:22:07Z to 06:22:23Z, write_p95 fresh, crossed) are
  its evidence; check 13's idle log has no act either.
- **Candidate (correction 22; D263, no candidate, already decided, clarifying D271's wording).** The switchover body
  carries no candidate; Patroni picks the promoted node at the scheduled
  time. `action.member` is the REST endpoint the request was sent to, never
  the promoted node (check 9: member patroni-0, promoted patroni-1; check
  13: member patroni-0, promoted patroni-2). Analysis takes the promoted
  node from `action_result.new_leader` and the history row, never from
  `action.member`.
- **recommend mode is dropped (D258).**
- **EKS session 4 moves to 29 Nov (D278)**, with 2 Dec as the fallback.
- **OQ69, write_p95's resolution.** It is a `histogram_quantile` over
  buckets 0.005, 0.01, 0.025, 0.05, 0.075, 0.1, 0.25, 0.5, 0.75, 1, 2.5, 5,
  7.5, 10: a staircase, linear inside a bucket. Placeholder 1's `b` sat 0.64
  ms below the 0.025 edge. In check 11 it rose to 7.24 and then held near
  4.86 for about a minute: requests stuck at the 5 s timeout, capped near
  the 5.0 edge. Its `c` in placeholder 2 measures that saturation.
- **20 ms on the leader's egress saturated kind**: 1,333 503s
  (`UPSTREAM_UNAVAILABLE` 1,330) and `in_flight` 191 in check 11; 369 503s
  and `in_flight` 189 in check 13. Calibration must pick faults below
  saturation (OQ70).
- **The anchor method's error under drift**: check 10, seq 62 got `t_s`
  328.46 by anchor, 32.4 s after the previous near-placed line 5 s earlier
  (about 27 s of drift since the start anchor). Prefer near; flag anchor.
- **422, not 400**, for refused configuration (thresholds outside 0..1,
  `recommend`); 409 while armed.
- **503s per switchover**: check 9 112 503s (111 `UPSTREAM_UNAVAILABLE`, 1
  `DB_UNAVAILABLE`), `t_s` 8.38 to 11.42, longest gap between acks 3.1 s;
  check 13 369 503s (322 `UPSTREAM_UNAVAILABLE`, 47 `DB_UNAVAILABLE`), `t_s`
  122.72 to 141.02 (fault and switchover together), longest gap between acks
  9.02 s.
- **Clock drift per check** (correction 16 d; wall minus monotonic from
  clockwatch; the HTTPS Date column is laptop minus the HTTPS header, whole
  seconds):

| Check | clockwatch | Laptop vs HTTPS Date |
|---|---|---|
| 6 | run: 44 steps, +60.5 s over 720 s | not recorded (before 16) |
| 7, 8 | 145 steps, +215.7 s over 2,400 s (check 7 +8.0 s / 94 s; check 8 +5.4 s / 66 s) | -0.3 to -1.3 s |
| 9 | run: 24 steps, +39.8 s over 420 s; session 124 steps, +160.2 s / 2,400 s (9 and 10) | -0.3 to -1.3 s start, -1.5 to -2.5 s end |
| 10 | +5.3 s over about 57 s | -0.7 to -1.7 s start, within 1 s end |
| 11 | run: 17 steps, +21.3 s over 420 s; session 56 steps, +44.4 s / 1,500 s | -2.3 to -3.3 s start, within 1 s end |
| 12 | +0.9 s over about 68 s | within 1 s |
| 13 | run: 5 steps, +0.57 s over 420 s | within 1 s |
| 15 | 10 steps, +1.8 s over about 700 s (12 to 15) | within 1 s |

  The wall clock stayed within about 3 s of the HTTPS Date throughout; the
  monotonic clock ran slow by up to about 8% until about 07:00Z and was
  nearly steady for checks 12 to 15.
