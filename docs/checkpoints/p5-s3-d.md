# P5-S3 Phase C, session 3: C3 finished and C0 on EKS (Stop 4)

Date: 25 Nov 2026, 05:49 to 09:41Z (13:49 to 17:41 +08). One EKS
session. Lab end time E = 09:53Z, taken as "4 hours from now" at 05:53Z.
- **C3 is finished:** three valid crash runs over the two sessions (e9f0 on
  24 Nov; b602 and 7b46 today). Largest envelope **23.041 s**; observation
  window **83.041 s**, **final for step 3**.
- **C0 ran in full:** one steady run and three valid crash runs, envelopes
  26.801 to 31.391 s, `SPURIOUS: 0`.
- **Data loss 0** in every run judged today.
- **Routing (correction 27):** confirmed on EKS in 6 crash runs of 6.
- **Grafana:** live viewing failed over the port-forward; the D209
  screenshot was taken as one whole-session view (Section 6).
- **Destroy:** `eks-down.sh` needed two runs. The first stopped in the PV wait
  loop on a `TLS handshake timeout`, after the new Helm step had carried on
  past one problem (Section 10). The second destroyed 13 resources:
  `LEFTOVERS: NONE` at 09:41:19Z.

The tag `p5-s3-baseline` waits for the user (correction 42: C3 now has three
crash runs).

## 1. Deviations from the brief

| # | Deviation | Decided by |
|---|---|---|
| 1 | C3 crash run 1b11 invalid: the link reset `freeze-kill.sh --run`'s exec stream, so `loadgen-run.sh` recorded "the issuer did not start; nothing frozen" while the issuer ran in full on the node (freeze confirmed 06:38:45.051Z, kill 30.003 s later, exit 0). Not on 25.2's list; counted as **C3's one replacement** | user |
| 2 | 25.1 stop not taken for 1b11's "failover happened: FAIL" (the failover happened; the run has no freeze stamp) | user (with 1) |
| 3 | `candidate-summary.sh C3` printed **`SPURIOUS: 1`**: 1b11's timeline change (06:39:07.166Z), unexplained only because its fault file has no freeze stamp. Recorded as explained by the issuer's own record: **22.115 s after the freeze**, inside the +35 s window. The script's output is unchanged in the evidence; C3's adjusted count today is 0. 25.1 stop not taken | user |
| 4 | C0 crash run e516: the post-run database exec was reset (step 6a), so three step 7 checks were not judged. Finished with `loadgen-run.sh --finish` (not on 50's list; correction 14's mode), every verdict PASS | user |
| 5 | Grafana port-forward (48.1): live viewing failed (Section 6). I stopped my forward at 06:31Z to protect the copy-outs; the user ran their own later | Claude Code, then user |
| 6 | `bootstrap-eks.sh` exited 1, as on 24 Nov (Stop 3 deviation 8): step 17's final `helm list -A` hit an HTTP/2 reset. Steps 1 to 16 passed; six releases `deployed` rev 1 and every pod Running (read-only) | recorded only |
| 7 | Copy-out workers 6 for every run (correction 46's default), while two of three probes recommended 4 | brief (46) |

## 2. Exit checks

| Check | Result | Evidence |
|---|---|---|
| Up | PASS. Cold start (apply to Ready) 925.0 s wall, 850.4 s monotonic; NAT created to Ready 903.5 s; 5 Ready nodes (instruments 1a, workload 1a, db 1a/1b/1c), arm64, v1.36.5; `local-path` default. OQ61: all five node groups `releaseVersion=1.36.5-20261119 amiType=AL2023_ARM_64_STANDARD`. `eks-up.sh` `echo $?` 0 | `p5-s1/cold-start.txt` (line `2026-11-25T05:49:39Z`), `p5-s1/aws-times-up-20261125T054949Z.txt` |
| Bootstrap | Steps 1 to 16 passed in 860.5 s wall (804.2 s monotonic), budget 25 min; exit 1 from step 17 (deviation 6) | `p5-s3/bootstrap-20261125T055331Z.txt` |
| Chaos Mesh | `RENDER: OK`, `WEBHOOK: OK`, `DIGESTS: MATCH`; `CHECK: PASS` (3), `DRILL: PASS` | bootstrap log, `p5-s3/chaos-mesh-eks-20261125T055919Z.txt` |
| Clocks before | `NODE-CLOCK: PASS`; largest offset 1.274 us | `p5-s3/clock-pre-runs-20261125T060941Z.txt` |
| C3 | Section 3 | |
| C0 | Section 4 | |
| Clocks after | `NODE-CLOCK: PASS`; largest offset 5.848 us (db 1c) | `p5-s3/clock-post-runs-20261125T083917Z.txt` |
| Evidence | Every run folder, `${EV}.*` file, Patroni log and both exports are local | Section 8 |
| Down | `eks-down.sh` (user), two runs. Run 1 (about 09:07Z): `HELM: 1 problems` (chaos-mesh), PVCs deleted, then died in the PV wait on `TLS handshake timeout` before the destroy. Run 2: no PV left (09:21:56Z), destroy apply 09:30:58Z, 584.9 s wall (584.9 s monotonic); cluster not found from 09:40:48Z; 13 destroyed; `LEFTOVERS: NONE` 09:41:19Z. Exit code not given | `p5-s1/destroy.txt` |

### Bootstrap step times (wall s; 24 Nov in brackets)

| 1 checks + probe | 2 values | 3 nodes | 4 data | 5 data-layer | 6 Patroni | 7 observability | 8 experiment |
|---|---|---|---|---|---|---|---|
| 58.7 (100.1) | 2.3 (2.6) | 12.3 (18.3) | 10.8 (15.2) | 31.4 (32.6) | 42.6 (45.9) | 70.7 (75.8) | 3.4 (4.1) |

| 9 db-routing | 10 wallet (D246) | 11 loadgen | 12 Chaos Mesh | 13 check + drill | 14 snapshot | 15 node record | 16 link probe |
|---|---|---|---|---|---|---|---|
| 47.6 (79.8) | 49.4 (103.5) | 18.1 (30.5) | 208.1 (334.3) | 61.2 (112.5) | 69.7 (148.3) | 55.8 (110.2) | 118.3 (153.7) |

## 3. C3: all three crash runs, across two clusters

C3 (ttl 20, loop_wait 1, retry_timeout 3, `maximum_lag_on_failover` default
1048576) applied today at **06:13:18.470Z**; REST `/config` on 3 members, the
etcd key and the lease TTL (20 s) agree; leader patroni-2
(`p5-s3/patroni-config-C3-20261125T061306Z.txt`).

### Steady run `r-20261125T061702Z-e15e` (600 s): this session's stability run

Every verdict PASS: exit check 1 (30,000 rows, share 0.7034, lag p99
2.661 ms, max 18.307 ms), 3, 4 (`routing-check.sh steady` `RESULT: PASS`),
5; `STABLE: PASS` (patroni-2, TL1); services served, money conserved, rows
match; `ROWS BY ID: PASS` (21,101 ids), data loss 0. Copy-out 100.5 s, the
gate (44). Evidence `20261125-061408-p5s3-loadgen-steady.*`.

### The three crash runs (t_s from the run start; envelope = first transfer ack after the freeze, done - freeze_before)

| Item | e9f0 (24 Nov) | b602 | 7b46 |
|---|---|---|---|
| frozen leader, node | patroni-2, db 1b | patroni-0, db 1a (`ip-10-40-4-134`) | patroni-2, db 1b (`ip-10-40-30-47`) |
| freeze_before / confirmed (gap) | 140.622 / 140.626 (0.004) | 142.127 / 142.129 (0.002) | 153.240 / 153.242 (0.002) |
| promotion (new leader) | 163.241 (patroni-0) | 163.916 (patroni-2) | 174.762 (patroni-1) |
| promotion after freeze | 22.619 | 21.789 | 21.522 |
| kill_before (freeze to kill) | 170.629 (30.007) | 172.132 (30.005) | 183.245 (30.005) |
| rejoin (old leader streaming) | 176.047 | 177.169 (TL3) | 189.628 (TL4) |
| **envelope** | **22.976** | **22.714** | **23.041** |
| MTTR (Table 3.3) | 20.950 | 20.688 | 21.012 |
| disruption window | 22.988 | 22.724 | 23.070 |
| transfer non-acks | 817 | 812 | 828 |
| read non-acks (503) | 21 | 0 | 25 |
| data loss (rows by id) | 0 (9,714 ids) | 0 (9,719 ids) | 0 (9,703 ids) |
| copy-out | 61.2 s | 52.3 s | 46.8 s |
| evidence | `20261124-145320-…-crash.*` | `20261125-065120-…-crash.*` | `20261125-070513-…-crash.*` |

Every verdict PASS in all three: exit checks 2, 3, 5; failover happened; old
member back; `ENVELOPE: OK` (Section V.1 estimate 22.1 to 23.1 s; every
envelope inside it); services served; money conserved; rows match; failures
explained; recovered; rows by id.

| C3 over the three runs | min | max | mean |
|---|---|---|---|
| envelope (s) | 22.714 | **23.041** | 22.910 |
| MTTR (s) | 20.688 | 21.012 | 20.883 |
| disruption window (s) | 22.724 | 23.070 | 22.927 |
| promotion after freeze (s) | 21.522 | 22.619 | 21.977 |
| freeze to rejoin (s) | 35.042 | 36.388 | 35.618 |

Freeze to rejoin is rejoin minus freeze_before: 35.425 (e9f0), 35.042 (b602),
36.388 (7b46). The kill comes 30 s after the freeze, so the rejoin follows
the kill by 5.0 to 6.4 s.

**Data loss:** 0 in all three.

**The replacement:** 1b11 (deviation 1) counts as C3's one replacement
(25.2). From the issuer's record and the run's data: promotion of patroni-0
22.115 s after the confirmed freeze; 814 transfer non-acks, 0 read non-acks;
data loss 0 (9,717 ids). No envelope is judged for it.

### Stability and the window (49)

- **24 Nov:** `SPURIOUS: 0` over C3's time (14:01:30Z on); steady run cef6
  PASS (Stop 3).
- **25 Nov:** `SPURIOUS: 1` printed, 0 after deviation 3, over C3's time
  (06:13:18Z to C0 at 07:34:00Z), `p5-s3/candidate-C3-20261125T071857Z.txt`;
  steady run e15e PASS.
- **Largest envelope over the three runs: 23.041 s (7b46).**
- **Observation window: 83.041 s (23.041 + 60), final for step 3.**

`prom-export.sh p5-s3/c3b 06:13:18Z 07:19:30Z`: 14 queries, 0 failed; panel 5
has 490 negative points (carried item). `p5-s3/c3b/series/`.

## 4. C0

C0 (ttl 30, loop_wait 10, retry_timeout 10) applied at **07:34:00.623Z**,
45.5 allowing it (97 min before the hard stop when C3's block ended at
07:31Z); leader patroni-1 (`p5-s3/patroni-config-C0-20261125T073348Z.txt`).

**Steady run `r-20261125T073809Z-1d46`:** every verdict PASS (lag p99
2.139 ms, max 14.593 ms; `STABLE: PASS` patroni-1 TL4; `ROWS BY ID: PASS`
21,101 ids, data loss 0). Copy-out 114.8 s, the gate.

| Item | 6d08 | e516 | 84ae |
|---|---|---|---|
| frozen leader | patroni-1 | patroni-0 | patroni-1 |
| freeze_before / confirmed | 150.521 / 150.524 | 146.257 / 146.259 | 147.292 / 147.296 |
| promotion (new leader) | 176.126 (patroni-0) | 174.501 (patroni-1) | 178.195 (patroni-0) |
| promotion after freeze | 25.605 | 28.244 | 30.902 |
| kill_before (freeze to kill) | 190.527 (40.005) | 186.262 (40.006) | 187.299 (40.007) |
| rejoin | 197.921 (TL5) | 191.980 (TL6) | 193.109 (TL7) |
| **envelope** | **26.801** | **28.633** | **31.391** |
| MTTR | 24.776 | 26.624 | 29.337 |
| disruption window | 26.805 | 28.654 | 31.404 |
| transfer non-acks | 952 | 1,028 | 1,118 |
| read non-acks (503) | 33 | 0 | 0 |
| data loss | 0 (9,579 ids) | 0 (9,503 ids; after `--finish`, deviation 4) | 0 (9,413 ids) |
| copy-out | 58.2 s | 59.7 s | 38.8 s |
| evidence | `20261125-075255-…-crash.*` | `20261125-080656-…-crash.*` | `20261125-082529-…-crash.*` |

Every verdict PASS in all three; `ENVELOPE: OK` against Section V.1's 23.1 to
33.1 s (ttl 30, loop_wait 10). `candidate-summary.sh C0 07:34:00Z`:
**`SPURIOUS: 0`**, three timeline changes, each explained 25.6 to 30.9 s after
its freeze (`p5-s3/candidate-C0-20261125T083854Z.txt`). `prom-export.sh
p5-s3/c0 07:34:00Z 08:39:00Z`: 14 queries, 0 failed; panel 5 239 negative
points. No replacement used.

| | envelope min / max / mean (s) | MTTR mean (s) |
|---|---|---|
| C3 (3 runs) | 22.714 / 23.041 / 22.910 | 20.883 |
| C0 (3 runs) | 26.801 / 31.391 / 28.942 | 26.912 |

C0's envelope spreads over 4.6 s, C3's over 0.33 s: C0's loop_wait of 10 s
adds up to 10 s of chance in when the replicas notice the lease has gone.

## 5. The routing checks (correction 27, 47.2)

During 1b11 (the first crash run today), inside its window, short reads only
(`p5-s3/routing-1b11/`):
- **06:36:12Z, before the freeze, HAProxy stats `scur`:** patroni_primary
  patroni-2 UP scur 5; patroni_replicas patroni-0 UP **scur 0**, patroni-1 UP
  **scur 1**, patroni-2 DOWN. One HAProxy pod.
- **`wallet_query_refused_total`:** 0 on every route at 06:36:21Z and at
  06:40:51Z.
- **HAProxy's timestamped state changes** (`kubectl logs --since-time`):
  patroni-2 Layer7 timeouts from 06:38:46.8Z (frozen), `patroni_primary` has
  no server 06:38:48.770Z; patroni-0 UP in `patroni_primary` 06:39:07.356Z and
  DOWN in `patroni_replicas` 06:39:08.359Z with **0 sessions active**;
  patroni-2 ECONNREFUSED 06:39:15.8Z (the kill), back UP in
  `patroni_replicas` 06:39:19.874Z.
- **08:58Z, every run's DOWN line** from the same log:

| Run | Promoted | Sessions on it at its `patroni_replicas` DOWN | Read 503s |
|---|---|---|---|
| C3 1b11 | patroni-0 | 0 | 0 |
| C3 b602 | patroni-2 | 0 (06:57:42.489Z) | 0 |
| C3 7b46 | patroni-1 | **1** (07:11:51.090Z, 1.43 s after promotion) | **25** |
| C0 6d08 | patroni-0 | **1** (07:59:27.964Z, 1.81 s after promotion) | **33** |
| C0 e516 | patroni-1 | 0 (08:13:20.819Z) | 0 |
| C0 84ae | patroni-0 | 0 (08:31:55.130Z) | 0 |

**Conclusion, now confirmed on EKS:** balance reads go through PgBouncer's
single read session to HAProxy's `patroni_replicas`. They fail (503
`DB_UNAVAILABLE`, the Query Service's D185 refusal) only when that session
sits on the replica that is promoted, from the promotion until HAProxy's
`/replica` check marks the server DOWN (1.4 to 1.8 s), and the frozen
leader itself is never in `patroni_replicas`. Placement is chance: 2 of 6
runs today, as on kind (0b32) and in e9f0.

## 6. The recording (D250)

- **48.1:** the forward started 06:14Z during C3's steady run; the URL was
  given. Live viewing failed: each new browser connection's stream setup
  timed out (`error creating error stream ... Timeout occurred`), then the
  forward wedged with no request getting through. A restart-on-exit loop,
  then a 30 s health watchdog, did not help: the dashboard's first load
  (several MB of assets and a dozen queries) fills one tunnel on a 10 to
  50 KB/s link. I stopped it at 06:31Z so it could not slow the copy-outs.
- **48.2:** before each crash run the start, freeze and kill times were
  printed in UTC and +08, then the exact times from the run's start line.
  The user screen-recorded the terminal. For the recording run b602:
  start 06:54:57Z (14:54:57 +08), freeze confirmed 06:57:19.388Z
  (14:57:19 +08), kill 06:57:49.39Z (14:57:49 +08).
- **48.3, D209 screenshots** (panel 4, `Services during a run`): ranges
  given: b602 06:54:00 to 07:01:00Z; 7b46 07:08:00 to 07:15:00Z; C0 84ae
  08:28:00 to 08:35:00Z. Status: taken as one whole-session view (the user's screenshot, 14:10 to 17:07 +08, Grafana "Last 3 hours"): panel 4 shows all six leader changes, C3's at 14:39, 14:57 and 15:11 +08 and C0's at 15:59, 16:13 and 16:31 +08, and the `Services during a run` row shows the 8 load blocks and a database-error spike at each failover. The per-run zooms (one run's 7-min window) were not taken; whether they are still owed is the user's call.
- **48.4:** the wallet UI is for Part D on kind.

## 7. The link and every copy-out

### Probes (`link-probe.sh`, information only, 44)

| Probe | GET | websockets 1 stream (T first byte) | websockets 4 streams | SPDY 1 / 4 | Estimate with setup | Recommendation |
|---|---|---|---|---|---|---|
| bootstrap step 16, 06:05:53Z | failed after 70.34 s (`INTERNAL_ERROR`) | 11.3 KB/s (3.32 s) | 32.6 KB/s | 1.2 / 35.4 KB/s | 3.6 min (W4); 2.4 min (W6) | `COPY_WORKERS=4`, `COPY_EXEC_SPDY=0` |
| before C3, 06:10:58Z | failed after 68.62 s | 20.4 KB/s (4.22 s) | 53.9 KB/s | 7.4 / 17.9 KB/s | 3.4 min (W4); 2.3 min (W6) | `COPY_WORKERS=4`, `COPY_EXEC_SPDY=0` |
| before C0, 07:31:32Z | failed | 8.0 KB/s (6.12 s) | 50.3 KB/s | 5.2 / 17.5 KB/s | 4.0 min (W6) | `COPY_WORKERS=6`, `COPY_EXEC_SPDY=0` |

Settings for every run: exec, websockets, 6 workers (46).

### Copy-outs (the gate, 44: 25 min with every check passing)

| Run | Bytes gzipped | Wall | Rate | Retries, final chunk | Estimate (W6, pro rata of 4.6 MB) |
|---|---|---|---|---|---|
| C3 steady e15e | 1,861,111 | **100.5 s** | 18.5 KB/s | 1, 16 KiB | 0.9 to 1.0 min (probes 1, 2) |
| C3 crash 1b11 | 934,707 | 54.6 s | 17.1 KB/s | 1, 16 KiB | 0.5 min |
| C3 crash b602 | 930,848 | 52.3 s | 17.8 KB/s | 2, 16 KiB | 0.5 min |
| C3 crash 7b46 | 929,630 | 46.8 s | 19.9 KB/s | 2, 16 KiB | 0.5 min |
| C0 steady 1d46 | 1,848,405 | **114.8 s** | 16.1 KB/s | 1, 16 KiB | 1.6 min (probe 3) |
| C0 crash 6d08 | 923,500 | 58.2 s | 15.9 KB/s | 2, 16 KiB | 0.8 min |
| C0 crash e516 | 927,814 | 59.7 s | 15.5 KB/s | 3, 8 KiB | 0.8 min |
| C0 crash 84ae | 926,079 | 38.8 s | 23.9 KB/s | 0, 32 KiB | 0.8 min |

Every copy-out passed every integrity check. Measured rates were 15.5 to
23.9 KB/s against the latest probe's W6 estimate (33.8 KB/s for C3, 19.3 KB/s
for C0). Each copy-out took 0.8 to 2.0 times its estimated time, a far
tighter fit than 24 Nov's 14-fold spread between probes. Every
copy-out was under 2 min, against the 25 min gate. The crash-run time rule
(45.4) needed 16.8 min (C3) and 17.0 min (C0); it never bound.

**The link today:** every 1.6 MB GET failed with HTTP/2 `INTERNAL_ERROR`
after 68 to 70 s, as on 24 Nov. Exec streams were reset now and then: one or
two copy-out chunks per run, and two single short execs that mattered, the
issuer's launch in 1b11 and the database read in e516. Each was a one-shot
exec with no retry.

## 8. Evidence

- Runs: `docs/evidence/runs/r-20261125T061702Z-e15e`, `…063606Z-1b11`,
  `…065457Z-b602`, `…070854Z-7b46`, `…073809Z-1d46`, `…075629Z-6d08`,
  `…081025Z-e516`, `…082854Z-84ae`.
- Drivers: `docs/evidence/20261125-{061408,063211,065120,070513,073501,075255,080656,082529}-p5s3-loadgen-*`
  (fault, issue-time, envelope, row-ids, `.patroni/`, snapshots); e516's
  `--finish` adds its own post snapshot `20261125-082359-…-post.txt`.
- `docs/evidence/p5-s3/`: bootstrap, chaos-mesh, nodes, three link probes,
  clocks pre and post, patroni-config C3 and C0, candidate C3 and C0,
  `c3b/series/`, `c0/series/`, `routing-1b11/` (scur, Prometheus, HAProxy
  logs, the issuer's record for 1b11).

## 9. Session events

| UTC | Event |
|---|---|
| 05:49:39 | `eks-up.sh` ready (exit 0) |
| 05:53 | `EKS READY`; E = 09:53Z; step 1 read-only checks pass |
| 05:53:31 to 06:07:51 | `bootstrap-eks.sh` (exit 1, deviation 6) |
| 06:09 to 06:13 | clocks pre PASS; probe 2; C3 applied 06:13:18 |
| 06:14 to 06:31 | C3 steady e15e PASS; Grafana forward fails (Section 6) |
| 06:32 to 06:47 | C3 crash 1b11 invalid (deviation 1); routing reads |
| 06:48 to 07:04 | C3 crash b602 PASS (the recording run) |
| 07:04 to 07:18 | C3 crash 7b46 PASS |
| 07:18 to 07:31 | candidate-summary C3 (`SPURIOUS: 1`, deviation 3), prom-export c3b |
| 07:31 to 07:34 | probe 3; C0 applied 07:34:00 |
| 07:35 to 07:52 | C0 steady 1d46 PASS |
| 07:52 to 08:06 | C0 crash 6d08 PASS |
| 08:06 to 08:25 | C0 crash e516; `--finish` (deviation 4) PASS |
| 08:25 to 08:38 | C0 crash 84ae PASS |
| 08:38 to 08:41 | candidate-summary C0 (`SPURIOUS: 0`), prom-export c0, clocks post PASS |
| 08:58 | read-only HAProxy log read for Section 5 |
| 09:08 | hard stop: nothing running |
| about 09:07 to 09:09 | `eks-down.sh` run 1: Helm step `HELM: 1 problems`; PVCs deleted (`p5-s1/down-pvs-20261125T090808Z.txt`, 8 PVs); died in the PV wait (`TLS handshake timeout`) |
| about 09:11 to 09:41 | `eks-down.sh` run 2: no PV left (09:21:56); destroy 09:30:58 to 09:40:43; `LEFTOVERS: NONE` 09:41:19 |

## 10. `eks-down.sh` (correction 43, D251)

**Run 1** (output pasted by the user):
- The Helm step read the releases from the label table: 6 releases. Five
  uninstalled. chaos-mesh failed twice with `Error: uninstall: Release not
  loaded: chaos-mesh: query: failed to query with labels: ... INTERNAL_ERROR`:
  Helm itself downloads the release record (about 600 KB), the read size that
  failed all day. That is a failure other than the purge, so the script
  retried once, printed `PROBLEM: ... failed twice; carrying on`, then `HELM:
  1 problems, see above`. **Correction 43 worked as written:** on 24 Nov this
  read stopped the script.
- The PVC step listed 8 PVs and deleted the 8 PVCs. At `3 PV(s) left, +1.7
  s`, the next `kubectl get pv -o name` failed with `Unable to connect to the
  server: net/http: TLS handshake timeout`, and under `set -euo pipefail` the
  script ended **before `terraform destroy`**. The PV wait loop is outside
  correction 43 (43.5: nothing else changes), so this read was still fatal.

**Run 2:** the user ran it again at once. Its Helm output was not pasted (the
user said chaos-mesh's uninstall took long); its PV record is empty (no PV
left at 09:21:56Z). Destroy: apply 584.9 s wall (584.9 s monotonic), cluster
not found from 09:40:48Z, 13 destroyed, then `eks-leftovers.sh`: 0 EKS
clusters, EC2 instances, EBS volumes, NAT gateways, Elastic IPs, load
balancers and fyp-VPC network interfaces; **`LEFTOVERS: NONE`** at 09:41:19Z.

**Timing:** run 1 started before the 09:28Z deadline (45.2). The destroy
itself began at 09:30:58Z, 3 min after it, and finished 12 min before the
09:53Z lab end.

**Proposal:** give `eks-down.sh`'s other reads the same treatment as 43:
the PV wait loop's `kubectl get pv` (and the PV listing before it) should
count a failed read as "unknown, try again" until the 5-min limit, never
fatal. Then no read failure can stop the script before the destroy.

## 11. Stop 4 summary

- **C3:** three valid crash runs over two clusters; largest envelope
  23.041 s; MTTR 20.688 to 21.012 s; data loss 0; `SPURIOUS: 0` on 24 Nov
  and, with deviation 3, on 25 Nov; stability runs cef6 and e15e PASS.
  **Observation window 83.041 s, final for step 3.**
- **C0:** envelope 26.801 to 31.391 s, MTTR 24.776 to 29.337 s, data loss 0,
  `SPURIOUS: 0`.
- **Still owed:** the per-run Grafana zooms, if the user wants them beyond
  the whole-session screenshot (Section 6); the user's lab budget reading;
  the tag `p5-s3-baseline` (user).
- **Proposals for the next step:**
  1. `loadgen-run.sh`: when `freeze-kill.sh --run`'s exec fails, read
     `--result` before judging "nothing frozen" (1b11 lost a valid fault to
     a reset). Same for the step 6a database read: retry once (e516).
  2. `candidate-summary.sh`: fall back to the issuer's `--result` record
     when a fault file has no freeze stamp.
  3. `eks-down.sh`: the PV wait loop's reads must not be fatal (Section 10).
  4. Live Grafana on EKS needs a lighter path than a port-forward on this
     link; screenshots of a past window are the practical form.
