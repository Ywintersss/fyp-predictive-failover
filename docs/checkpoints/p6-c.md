# P6 Stop 3: Phase C, EKS session 4

Date: 28 Nov 2026 (UTC). Brief `docs/briefs/CC_Brief_P6_ControlPlane.md` with
corrections 1 to 30. Every figure is EKS, n = 1 per setting (28.8); the
control plane's params are the `eks-uncalibrated` placeholders, so the smoke
is judged on raw signal values, never on the score. Evidence is in
`docs/evidence/p6-s4/` and `docs/evidence/runs/<run_id>/` unless a path says
otherwise; `docs/evidence/` is gitignored, so none of it is committed.

## SESSION SUMMARY

- **Q1: YES.** `sch_netem` autoloads on an AL2023 EKS node (kernel
  6.18.62-127.179.amzn2023.aarch64): not in `/proc/modules` before, `netem`
  on the leader's eth0 9 s after the apply, `sch_netem ... Live` after. No
  preload needed.
- **Runs:** L (steady 600, log) PASS; F5 and F10 (5 and 10 ms on the leader,
  log) PASS, both signals moved, no saturation, no failover by Patroni; T
  (forced trigger, act 0.0) PASS as kind's check 9: one act, one `switched`,
  one history row, promotion 3.445 s after the act line. F20 not run (not
  eligible: F5 and F10 moved both signals; no `F20 GO`).
- **The link was the session's problem.** On the first carrier the laptop's
  route to us-east-1 ran at about 3 to 5 KB/s (S3 and the EKS API alike) and
  the server reset every stream at about 80 to 96 s; two bootstraps died at
  step 13 (Chaos Mesh, stream 105). On a second carrier (115.164.x) the same
  GET ran at about 390 KB/s and the third bootstrap took 284 s.
- **Decided by the user during the session:** clear the half-installed
  `chaos-mesh` release (`helm uninstall`, twice, then the release Secret
  deleted with `kubectl`), and a second bootstrap rerun beyond 29.2's one.
- **Safe state before teardown (29.13):** `netchaos.sh check` 0 objects;
  control plane log, 1.0, not armed, `eks-uncalibrated`; `/cluster` no
  `scheduled_switchover` (leader patroni-2, TL 2, patroni-0 and -1
  streaming). `eks-down.sh`: 13 destroyed, `LEFTOVERS: NONE`.
- **Commits:** `46eec0e` (corrections 26 to 30, Part A) and this report. No
  tag, no push.

## 1. Session times (item 26)

| | UTC |
|---|---|
| E (lab end, from "about 3.5 hours remaining" at 13:39:20) | 17:09:20 |
| Hard stop (E - 45) | 16:24:20 |
| `eks-down.sh` latest start (E - 25) | 16:44:20 |
| `eks-up.sh` Ready | 13:36:23 |
| Bootstrap 1 start / died | 13:39:30 / 13:52:07 |
| Bootstrap 2 start / died | 14:00:48 / 14:11:45 |
| Bootstrap 3 start / end | 14:40:27 / 14:45:11 |
| Run L | 14:49:42 to 14:59:46 |
| F5 | 15:05:21 to 15:10:21 |
| F10, aborted launch (no run started) | 15:14:15 |
| F10 | 15:20:31 to 15:25:33 |
| T | 15:31:47 to 15:36:48 |
| Exports done (29.12) | 15:41:28 |
| Safe state read (29.13) | 15:42:34 |
| `eks-down.sh` start (cluster not found at 15:54:56, apply 558.9 s) | about 15:45 |

Every run started inside 26.5's rule (C = 1 min from run L's copy-out): the
last run (T) started with 52 min left before the hard stop, against 16 needed.
Teardown started about 59 min before its deadline. No single bootstrap ran
past 25 min (757, 657 and 284 s), so 26.3's reports never triggered; from the
first bootstrap's start to the third's end took 65.7 min, including the link
diagnosis and the release cleanup.

## 2. Bootstrap: time per step against the readiness estimate

Readiness estimate (`p6-s4-readiness.md` section 1): 905 to 1,470 s for a
fresh cluster; Chaos Mesh dominated P5-S3's fresh runs (334.4 s and 208.1 s).

Step times, wall clock, seconds (from each `bootstrap-*.txt` header):

| Step | 1 (13:39) | 2 (14:00) | 3 (14:40) |
|---|---|---|---|
| 1 checks + link probe | 121.2 | 84.2 | 7.5 |
| 2 check-eks-values | 3.4 | 3.3 | 3.2 |
| 3 nodes | 17.0 | 10.6 | 3.9 |
| 4 data + Secret | 11.2 | 6.9 | 3.3 |
| 5 data-layer | 29.2 | 30.8 (skip) | 4.1 (skip) |
| 6 etcd + Patroni | 31.6 | 6.4 | 5.3 |
| 7 monitoring + observability | 80.1 | 78.0 (skip) | 19.2 (skip) |
| 8 experiment | 4.6 | 3.5 | 1.6 |
| 9 wallet + db-routing | 80.2 | 56.4 (skip) | 18.7 (skip) |
| 10 wallet | 72.1 | 63.6 (skip) | 13.1 (skip) |
| 11 loadgen | 35.7 | 13.0 (skip) | 4.8 (skip) |
| 12 control-plane + status | 47.2 | 55.0 (skip) | 9.2 (skip) |
| 13 Chaos Mesh | 224 (died) | 245 (died) | 74.2 |
| 14 freeze-kill check + drill | | | 44.2 |
| 15 snapshot | | | 28.8 |
| 16 node record | | | 13.8 |
| 17 link probe | | | 29.4 |
| Total | about 757 (died) | about 657 (died) | 284.3 |

- Bootstrap 1 installed every release up to step 12 in 533.5 s, inside the
  estimate's pace (the estimate's 905 s is the whole run; 13 to 18 took
  190 s in bootstrap 3).
- Step 13 died twice with `stream error: stream ID 105; INTERNAL_ERROR;
  received from peer` after helm wrote the `pending-install` record (CRDs
  installed by the first attempt; no other Chaos Mesh object). Bootstrap 3
  installed it in 74 s (`RENDER: OK`, `WEBHOOK: OK`, `DIGESTS: MATCH`).
- **Step 12 retry (correction 24.2):** bootstrap 2: `cp-ctl.sh status: try 1
  of 2 failed (exit 124)`, `try 2 of 2 succeeded`; bootstraps 1 and 3: try 1
  succeeded. Every reading: log, 1.0, not armed, `eks-uncalibrated`.
- Step 14: replica patroni-0, `CHECK: PASS`, `DRILL: PASS`.
- Link probe: bootstraps 1 and 2 GET failed after 108.8 s and 78.9 s;
  bootstrap 3 GET 128.5 KB/s, EXEC 11.7 KB/s (1 stream), 44.1 KB/s (4);
  the 29.3 probe GET 498.8 KB/s.

Release cleanup between bootstraps (user's decisions, evidence
`c-chaos-mesh-uninstall-*.txt`, `-uninstall2-*`, `-purge-*`, `-purge2-*`):
`helm uninstall` failed on the link (release not loaded), the second moved the
release to `uninstalling` but failed to purge; `kubectl -n chaos-mesh delete
secret sh.helm.release.v1.chaos-mesh.v1` then made it absent (14:00:30 and
again at 14:40:10, after bootstrap 2).

## 3. Link diagnosis (for the record)

Read-only tests at 14:13 to 14:40 (no change on the cluster):

| Test | Result |
|---|---|
| 1.6 MB `kubectl get --raw /openapi/v3/api/v1`, HTTP/2 | 393 to 492 KB in 82 to 90 s, then `INTERNAL_ERROR` from the peer |
| same with `GODEBUG=http2client=0` | same (kubectl still used HTTP/2) |
| 2 MB from Cloudflare (local POP), WSL / Windows | 1,350 KB/s / 4,200 KB/s |
| 2 MB range from S3 us-east-1 (public NOAA object), WSL / Windows | 3.3 KB/s / 2.9 KB/s |
| first hotspot (exit 118.101.171.172, same ISP range as the home line) | S3 4.6 KB/s; EKS GET cut at 93 s |
| second carrier (exit 115.164.48.200) | S3 732 KB/s; EKS GET 1,591,581 B in 4.07 s |

WSL's eth0 has MTU 1280, inherited from a Tailscale adapter that was not
connected; Windows was as slow as WSL, so the cause was the ISP's route to
us-east-1, not WSL, EKS, kubectl or HTTP/2. A test that extracted an EKS
bearer token for curl was refused by the permission classifier and not
retried another way.

## 4. Nodes, kernel and AMI (29.1, correction 24.5)

`docs/evidence/p6-s4/a-step1-nodes-*.txt` and `nodes-20261128T144027Z.txt`:
all 5 nodes Amazon Linux 2023.12.20261118, kernel
**6.18.62-127.179.amzn2023.aarch64**, kubelet v1.36.5-eks-9adbfea, containerd
2.3.7: the same as P5-S3's three node records. `eks-up.sh`: every node group
`releaseVersion=1.36.5-20261119`, `amiType=AL2023_ARM_64_STANDARD`.

Correction 24.5's answer stands: the image is chosen only by `ami_type`
(`infra/terraform/cluster/main.tf:168`, `env/lab.tfvars.json:11`); no
`release_version`, no launch template `image_id`, no SSM parameter, so a new
node group can land on a newer AMI in any session. It did not move this time.

## 5. Q1: does `sch_netem` load on an AL2023 node? YES

- **Step 1 (29.4, read-only),** `c-q1-kernel-check-*.txt`, all three db nodes
  (ip-10-40-6-200, -23-30, -43-51): `grep sch_netem /proc/modules` rc=1 (not
  loaded); `/proc/sys/kernel/modprobe` = `/sbin/modprobe`; `nsenter -t 1 -m
  -- modprobe -n -v sch_netem` = `insmod
  /lib/modules/6.18.62-127.179.amzn2023.aarch64/kernel/net/sched/sch_netem.ko.zst`
  rc=0.
- **The real test (F5),** `c-F5-fault-driver.txt`: `apply 5 120` on leader
  patroni-1 (node ip-10-40-43-51), created, event `Apply Succeeded`
  15:07:31Z (`injected_at`); qdisc 9 s later: `qdisc netem 1: root refcnt 3
  limit 1000 delay 5ms`.
- **chaos-daemon lines for the injection,** `c-q1-chaos-daemon-*.txt`
  (chaos-daemon-zjgcc): `handling tc request ... netem:{time:"5ms"}`, `build
  command ... nsexec -n /proc/6321/ns/net -- tc qdisc del dev eth0 ...`, `add
  tc ... device:"eth0"`, `adding netem ... parent root handle 1:`, `build
  command ... tc qdisc add dev eth0 ...`; no `tc` error.
- **After:** `sch_netem 20480 1 - Live` in `/proc/modules` on that node.
- F10 confirmed it: `qdisc netem 1: root refcnt 3 limit 1000 delay 10ms`.
  Every delete: `DELETE: CLEAN` (qdisc `noqueue`), `check` 0.

## 6. Runs

Common to every run: launched as `infra/scripts/eks-run.sh loadgen-run.sh
--cp-arm steady <s>` from the repository root (27; no launch refused);
`EV_TAG=p6s4`; reset PASS, gate PASS; `COPY_WORKERS` 6; every copy-out's
size, sha256 and line counts match the pod.

| Run | run_id | Seconds | Copy-out (acks + manifest) | Verdicts |
|---|---|---|---|---|
| L | r-20261128T144942Z-2b42 | 600 | 1,852,649 B gz in 36.6 s | exit 1, 3, 4, 5 PASS; STABLE PASS; ROWS BY ID PASS, data loss 0; money conserved |
| F5 | r-20261128T150521Z-4eb0 | 300 | 933,839 B gz in 21.1 s | same, all PASS |
| F10 | r-20261128T152030Z-da14 | 300 | 935,933 B gz in 20.8 s | same, all PASS |
| T | r-20261128T153146Z-efac | 300 | 932,967 B gz in 21.3 s | exit 3, 5 PASS; ROWS BY ID PASS, data loss 0; money conserved; STABLE, exit 1, exit 4 FAIL (expected, not counted) |

Copy-out gate (26.4): every one under 1 min against 25. C = 1 min.

The aborted F10 launch (`docs/evidence/20261128-151415-p6s4-loadgen-steady.*`)
died at step 1e (`dial tcp: lookup ...eks.amazonaws.com ... i/o timeout`,
"no run started") when the phone hotspot left the room; no fault was applied
(the fault driver never saw a start line) and the control plane was never
armed. The next launch is F10.

### Run L (29.5)

121 lines (>= 114); decisions none 120, skip_stale 1 (line 1); every line log
/ 1.0 / `eks-uncalibrated`; placement near 119, **anchor 2 (lines 120, 121,
flagged, not judged on)**. Both signals present on every line after the
first transfer + 30 s. Signals (window values, non-stale), `c-runL-analysis.txt`:

| Signal | n | min | median | p95 | max |
|---|---|---|---|---|---|
| repl_lag | 121 | 0.000252667 | 0.001277 (0, 0.005] | 0.001552 | 0.00158683 |
| write_p95 | 120 | 0.02425 | 0.0243132 (0.01, 0.025] | 0.0243834 | 0.0245856 |

0 503s; longest gap between transfer acks 0.160 s; largest in_flight 8.

### F5 and F10 (29.6, 29.7)

Fault placed on t_s from the cluster's `Apply Succeeded` timestamp through the
acks' near offset; the fault ends at apply + 120 s (its `duration`); each
object was deleted after its run ended (cleanly). The apply call started about
7 s after the driver's +120 s mark (`eks-run.sh`'s `lab_guard`), so the faults
sit at t_s 129.82 (F5) and 132.47 (F10). "During" is from 6 evaluations after
the apply to the fault's end. `c-F5-analysis.txt`, `c-F10-analysis.txt`.

| | Signal | Before (t_s 30-120) | During | After | Above L p95, consecutive | Back at or below L p95 after the end |
|---|---|---|---|---|---|---|
| F5 | repl_lag | 0.00146375 (0, 0.005] | 0.00671967 (0.005, 0.01] | 0.0021995 | 23 | evaluation 7 |
| F5 | write_p95 | 0.0243398 (0.01, 0.025] | 0.24239 (0.1, 0.25] | 0.16169 | 24 | evaluation 7 |
| F10 | repl_lag | 0.00153917 (0, 0.005] | 0.0115674 (0.01, 0.025] | 0.0032405 | 24 | not within the 11 evaluations observed (see below) |
| F10 | write_p95 | 0.0243555 (0.01, 0.025] | 0.24317 (0.1, 0.25] | 0.210652 | 23 | evaluation 7 |

- **F10 repl_lag after the fault:** from evaluation 7 after the end (t_s 283)
  it holds at 0.00157 to 0.00162, F10's own before median (0.00154) and run
  L's max (0.00159), but just above run L's p95 (0.001552). By the rule as
  written, NOT back within 12; on any baseline reading, back at evaluation 7.
  Only 11 evaluations follow the fault's end in a 300 s run.
- **write_p95 (OQ69):** both faults' during medians are in the same bucket
  (0.1, 0.25], 0.24239 and 0.24317; the difference is movement within a
  bucket and is not read as a signal.
- 503 figures (28.7): F5 and F10 0 503s; longest gap between transfer acks
  0.161 s and 0.159 s; largest in_flight 7 and 12.
- No failover by Patroni in either (STABLE PASS, leader patroni-1 on TL 1).
- Placement: the last line of each run (seq 60) is `anchor`, flagged.

### Run T (29.8), judged as kind's check 9

`cp-ctl.sh config act 0.0` while idle (200, act, 0.0, not armed;
`c-T-01-config-act.txt`); baseline `patronictl history` empty (TL 1, leader
patroni-1; `c-T-00-history-before.txt`). 61 lines: act 1, action_result 1,
skip_latched 58, skip_stale 1.

- **Act line:** seq 1, t_s 6.827 (near), score 0, `http_status` 202, "Switchover
  scheduled", `scheduled_at` 15:31:55.865Z (2.0 s after the send), sent to
  `action.member` patroni-0 (the endpoint, never the promoted node, 22a).
- **action_result:** seq 2, t_s 10.852, `switched`, new_leader patroni-2,
  timeline 2, 4 confirm reads.
- **History (28.1):** exactly one new row, `| 1 | 158600128 | no recovery
  target specified | 2026-11-28T15:31:57.366650+00:00 | patroni-2 |`
  (`c-T-03-history-after.txt`); new leader = `action_result.new_leader`. The
  promotion and the new timeline (2) are taken from this row.
- **Promotion on t_s:** 10.272 (near, 2,014 acks); **act line to promotion
  3.445 s** (kind check 10: 3.687 s).
- Every later crossing `skip_latched` (seq 3 and 5 to 61; seq 4 `skip_stale`).
- 503s (28.7): **101** (transfers 75, balance reads 26), t_s 8.901 to 12.181;
  longest gap between transfer acks 2.06 s (from t_s 8.881); largest
  in_flight 3.
- `cp-ctl.sh config log 1.0` straight after the run (200, log, 1.0, not armed;
  `c-T-02-config-log.txt`).
- Idle lines after the disarm: the idle log was not fetched. The history shows
  exactly one row and the leader was unchanged at the safe-state read, so no
  idle act followed.

## 7. Disarm lines (28.4)

| Run | 6b line | 28.4 reading |
|---|---|---|
| L | `6b. control plane disarmed: {"lines":121, ...}` | clean disarm |
| F5 | `6b. control plane disarmed: {"lines":60, ...}` | clean disarm |
| F10 | `6b. control plane disarmed: {"lines":60, ...}` | clean disarm |
| T | `6b. control plane disarmed: {"lines":61, ...}` | clean disarm (after an act, the case 28.4 was written for) |

No disarm exited non-zero; no "disarm unconfirmed" and no "6b. control plane
disarm FAILED" line.

## 8. Clocks (28.5)

`node-clock-check.sh` pre-runs (14:45:35) and post-runs (15:41:38): PASS; all
5 nodes on 169.254.169.123, system time offsets within 2.4 us, leap Normal.
The laptop's stamps (`netchaos.sh`, the fault driver) are wall-clock cross-
checks only; every t_s above comes from the cluster's own stamps through the
acks' near offset. Clockwatch: no step inside any run.

## 9. Exports (29.12)

`prom-export.sh p6-s4 2026-11-28T14:49:00Z 2026-11-28T15:37:00Z`: 23 queries,
0 failed, none empty, one port-forward start, 0 retries, including
`raw-fyp_cp_score`, `-threshold`, `-signal`, `-armed` and
`raw-fyp_pg_replication_replay_lag_seconds`; panel 5 has 363 negative points
(its known skew). Written to `docs/evidence/p6-s4/series/`.

## 10. For session 5 (calibration) and phase 7

1. **OQ70, fault sizes below saturation on EKS:** 5 ms and 10 ms on the
   leader's egress stayed below saturation: 0 503s, longest ack gap 0.16 s,
   in_flight at most 12, `STABLE` held, no failover by Patroni. 20 ms was not
   tested on EKS (on kind it saturated: 1,333 503s, write_p95 capped near the
   5.0 edge). The calibration ladder can start at 5 and 10 ms; 20 ms is the
   first unknown.
2. **write_p95 cannot tell 5 ms from 10 ms (OQ69):** both during medians sit
   in (0.1, 0.25] at about 0.242 to 0.243, a plateau inside one bucket. A
   threshold between them on write_p95 is meaningless at these buckets;
   repl_lag separates them (0.0067 against 0.0116, about 1.7x).
3. **The fall-back rule against run L's p95 is too tight for repl_lag:** L's
   p95 (0.001552) sits below L's own max and below F10's before median plus
   noise. Session 5 should define "back" against the run's own before median
   (or L's max) and decide it before the runs.
4. **Room after the fault:** a 300 s run with the apply at about t_s 130 and a
   120 s fault leaves only 11 evaluations after the end, so "within 12" cannot
   be judged. Use 360 s runs, or apply at t_s 120 exactly (see 5).
5. **The apply lands about 7 to 10 s late:** `eks-run.sh netchaos.sh apply`
   runs `lab_guard` (an STS call) and the context checks first. A fault
   driver for session 5 should be a committed script, take the run's output
   path as an argument (my scratch driver once watched its own output file:
   caught before the start line, nothing applied), and either start the call
   early or record the offset.
6. **The link:** check the route before the session (a 2 MB S3 us-east-1 read
   and the 1.6 MB EKS GET), and use a carrier whose route works (this
   session: 115.164.x good, the home ISP and its hotspot not). A link drop
   killed one launch before any run started; keep the hotspot in range.
7. **Recovery from a half-installed release** needs a decided procedure:
   `helm uninstall` failed twice on the bad link; deleting the release Secret
   with `kubectl` (only when the release has no objects) worked in one call.
   The bootstrap could detect `pending-install` with no objects and print
   that command.
8. **Step 12 retry worked as designed** (bootstrap 2: try 1 exit 124, try 2
   succeeded).
9. **Q1 YES:** no module preload decision is needed for phase 7.
10. **AMI not pinned (24.5):** unchanged this session (1.36.5-20261119);
    pinning `release_version` would keep the kernel fixed across sessions.
11. **Run T on EKS:** act line to promotion 3.445 s, 101 503s over 3.28 s,
    longest ack gap 2.06 s. Phase 7 takes the promotion from the history row
    (28.1), as here.
12. **Anchor lines:** every run's last control plane line was placed by
    `anchor` (L had 2); flagged, never judged on. Same as kind.
13. **Idle log after an act run:** not fetched this session; session 5 should
    fetch it after run T's equivalent to show the `not_armed` lines (D277)
    directly rather than inferring them from the history.
14. **Meta `dirty true`:** every run's meta shows the tree dirty because
    `CLAUDE.md` is untracked; decide whether to commit or ignore it.

## Appendix: write_p95 resolution (correction 31, OQ69)

Written 29 Nov 2026, offline and read-only. **Source: loadgen's own records.**
The export (`series/index.tsv`) has no `wallet_request_seconds` series, so
the shares and the means come from each run's `acks.jsonl`: transfers with
outcome `ack`, latency `done_mono_ns - sent_mono_ns`, placed on t_s by
`done_mono_ns - schedule_start_mono_ns`, against the wallet's bucket edges
(0.005, 0.01, 0.025, 0.05, 0.075, 0.1, 0.25, 0.5, ...). Steady window t_s
30-120. Fault window: the 18 evaluations from the sixth after the apply to
the fault's end (F5 t_s 162.68 to 247.68, F10 163.33 to 248.33). The
transfers counted are the ones those evaluations' 30 s rate windows cover
(F5 132.68 to 247.68, F10 133.33 to 248.33). "Observed" is the control
plane's `write_p95` over the same evaluations. Script and output:
`p6-s4/c-oq69-write-p95.py`, `.txt`.

| Run, window | Transfers | Share in the main bucket | Other buckets | lower + 0.95 x width | Observed write_p95, median (min to max), n | Quantile of loadgen's buckets | Mean, loadgen records |
|---|---|---|---|---|---|---|---|
| L steady | 3,170 | 99.21% (0.01, 0.025] | 0.79% (0.025, 0.05] | 0.02425 | 0.024299 (0.024266 to 0.024330), 18 | 0.02436 | 0.01813 s |
| F5 steady | 3,170 | 99.05% (0.01, 0.025] | 0.95% (0.025, 0.05] | 0.02425 | 0.024340 (0.024314 to 0.024398), 18 | 0.02439 | 0.01822 s |
| F5 fault | 4,028 | 99.93% (0.1, 0.25] | 0.07% (0.075, 0.1] | 0.2425 | 0.24239 (0.242272 to 0.242450), 18 | 0.24249 | 0.10620 s |
| F10 steady | 3,170 | 98.90% (0.01, 0.025] | 1.10% (0.025, 0.05] | 0.02425 | 0.024355 (0.024282 to 0.024411), 18 | 0.02441 | 0.01811 s |
| F10 fault | 4,033 | 99.28% (0.1, 0.25] | 0.72% (0.25, 0.5] | 0.2425 | 0.24317 (0.242828 to 0.244094), 18 | 0.24353 | 0.18873 s |

- **The explanation holds.** Each observed median is within 0.3% of lower +
  0.95 x width (L +0.20%, F5 fault -0.05%, F10 fault +0.28%). It moves only by
  the small share outside the main bucket: requests above the bucket raise it
  (every steady window, and F10's 0.72% in (0.25, 0.5]), requests below lower
  it (F5's share under 0.1). The fault medians match Stop 3 (0.24239,
  0.24317).
- **The means separate the faults where the p95 cannot.** F5 0.106 s, F10
  0.189 s (1.78x), steady about 0.018 s. Both fault windows sit in one bucket,
  so `histogram_quantile` returns nearly the same value for both.
- **The exact mean, `rate(_sum[30s]) / rate(_count[30s])`, is not
  available:** `_sum` and `_count` were not exported. The means above are
  from loadgen's records. They are client-side, so they include the hop from
  loadgen to the transaction service, and the bucket shares are approximate
  for the same reason. No code or values were changed.
