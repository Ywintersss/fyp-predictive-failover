# P5-S3 Phase C, session 2: C3 on EKS (Stop 3)

Date: 24 Nov 2026, 13:13 to 17:32Z (21:13 to 01:32 +08). One EKS session.
- **Candidate run:** C3 only, as a trial under the user's override of
  correction 41.4.
- **Results:** one steady run and one crash run, every verdict PASS,
  `SPURIOUS: 0`, data loss 0.
- **Not done:** crash runs 2 and 3 never ran (Section 4). C0 and the Grafana
  screenshots were dropped for tonight by the user.
- **Destroy:** the cluster was destroyed with `LEFTOVERS: NONE`.

The tag `p5-s3-baseline` waits for the user. C3 has one crash run of three,
so the baseline is provisional (Section 6).

## 1. Deviations from the brief (all on the user's decision unless marked)

| # | Deviation | Decided by |
|---|---|---|
| 1 | Correction 41.4 overridden for C3 only: the bootstrap probe's estimate with setup was 41.5 min per candidate, above 25.6 | user |
| 2 | C0 dropped tonight; Grafana screenshots (exit check 14.4, corrections 26 and 41.6) dropped and **still owed** | user |
| 3 | Two steady attempts died before their load started (Section 4); a mid-session commit `e674176` changed `loadgen-run.sh` and `gate-snapshot.sh` (option A, with the user's three changes), then the third attempt ran | user |
| 4 | Crash run 2's launch at 15:07Z was refused by Claude Code's permission check (auto-mode classifier: "Undermining Oversight"). I did not work around it; the user then chose step 4. Crash runs 2 and 3 never ran | user (after the refusal) |
| 5 | The hard stop moved from 16:07Z to 16:00Z, and crash rule 3 from the user's tonight message (not 25.2 alone) | user |
| 6 | `eks-down.sh` started at 17:03:57Z: 41 min after its 16:22Z deadline and 17 min after the 16:47Z lab end time given at the start | recorded only |
| 7 | Part B (copy-out over plain GETs) was not started: `EKS READY` came first; nothing to stash (40.7) | timebox |
| 8 | `bootstrap-eks.sh` exited 1 (its final `helm list -A` hit a reset); every step had passed and all six releases were `deployed` rev 1 (checked read-only) | recorded only |
| 9 | `eks-up.sh`'s `echo $?` was not given; its output ended with `Done.` and was taken as success | recorded only |

## 2. Exit checks 10 to 18

| Check | Result | Evidence |
|---|---|---|
| 10 Up | PASS. Cold start (apply to Ready) 981.3 s wall, 961.1 s monotonic; NAT created to Ready 959.2 s; 5 Ready nodes (instruments 1a, workload 1a, db 1a/1b/1c), arm64, v1.36.5; `local-path` default. **OQ61:** every node group `releaseVersion=1.36.5-20261119 amiType=AL2023_ARM_64_STANDARD` | `p5-s1/cold-start.txt` (line `2026-11-24T13:13:52Z`), `p5-s1/aws-times-up-20261124T131413Z.txt` |
| 11 Bootstrap | Steps 1 to 16 passed; exit 1 from step 17's final `helm list -A` (deviation 8); six releases rev 1 `deployed`. Total 1,367.3 s wall (budget 10 min) | `p5-s3/bootstrap-20261124T131729Z.txt` |
| 12 Chaos Mesh on EKS | `RENDER: OK`, `WEBHOOK: OK`, `DIGESTS: MATCH`; helm printed `failed to record the release` once (a reset) but the release is `deployed` rev 1. `CHECK: PASS` and `DRILL: PASS` on patroni-0: **the first cgroup v2 freeze and kill on AL2023 worked** | bootstrap log, `p5-s3/chaos-mesh-eks-*.txt` |
| 13 Clocks before | `NODE-CLOCK: PASS`; every node within 1.8 us of its reference (169.254.169.123), leap status Normal | `p5-s3/clock-pre-runs-20261124T135918Z.txt` |
| 14 C3 | See Section 3. 14.1 PASS; 14.2 PASS; 14.3 one crash run of three (PASS); 14.4 not done (deviation 2); 14.5 `SPURIOUS: 0`; 14.6 PASS | below |
| 15 C0 | Not run (deviation 2) | |
| 16 Clocks after | `NODE-CLOCK: PASS`. Error bound of the fault times (issuer node `ip-10-40-25-180` db 1b, plus the instruments node `ip-10-40-12-175`): before 1.800 + 0.291 = **2.09 us**; after 0.003 + 0.993 = **1.00 us** | `p5-s3/clock-post-runs-20261124T155206Z.txt` |
| 17 Evidence | Every run folder, `${EV}.*` file, Patroni log and export is local (Section 7) | |
| 18 Down | `eks-down.sh` (user): 13 destroyed; apply 521.1 s wall (501.9 s monotonic); cluster not found from 17:31:38Z; `LEFTOVERS: NONE` at 17:31:58Z. Exit code not given. Started 17:03:57Z (deviation 6) | `p5-s1/destroy.txt` (line `2026-11-24T17:31:38Z`), `p5-s1/down-pvs-20261124T170357Z.txt` |

### Bootstrap step times (wall s; session 1 in brackets where reached)

| 1 checks + probe | 2 values | 3 nodes | 4 data | 5 data-layer | 6 Patroni | 7 observability | 8 experiment |
|---|---|---|---|---|---|---|---|
| 100.1 (4.6) | 2.6 (3.9) | 18.3 (16.8) | 15.2 (15.4) | 32.6 (33.1) | 45.9 (44.7) | 75.8 (81.2) | 4.1 (5.4) |

| 9 db-routing | 10 wallet (D246) | 11 loadgen | 12 Chaos Mesh | 13 check + drill | 14 snapshot | 15 node record | 16 link probe |
|---|---|---|---|---|---|---|---|
| 79.8 (80.0) | 103.5 | 30.5 | 334.3 | 112.5 | 148.3 | 110.2 | 153.7 |

Step 1 holds the GET probe, which failed after 91.5 s. Step 10 (D246: the
hook through `eks_apply`, then `helm install --no-hooks`) passed on EKS for
the first time.

## 3. C3 results

C3 applied at **14:01:30Z** (`patroni-config.sh C3`):
- REST `/config` on 3 members, the etcd key and the leader lease all read
  ttl 20, loop_wait 1, retry_timeout 3;
- lease TTL 20 s;
- `maximum_lag_on_failover` default (1048576);
- leader patroni-2.

Evidence: `p5-s3/patroni-config-C3-20261124T140137Z.txt`.

### Steady run `r-20261124T143528Z-cef6` (600 s, third attempt)

Every verdict PASS:
- **exit check 1:** 30,000 rows, share 0.7034, lag p99 2.713 ms, max 9.047 ms;
  every outcome ack;
- **exit checks 3, 4 and 5:** PASS, with `routing-check.sh steady`
  `RESULT: PASS`;
- **`STABLE: PASS`:** patroni-2, timeline 1, before and after;
- **step 7 checks:** services served, money conserved, rows match;
- **`ROWS BY ID: PASS`:** 21,101 ids, data loss 0.

Evidence: `20261124-143145-p5s3-loadgen-steady.*`.

### Crash run 1 `r-20261124T145710Z-e9f0` (300 s)

| Item | Value (t_s, s) |
|---|---|
| frozen leader, issuer | patroni-2 on `ip-10-40-25-180` (db, us-east-1b), `chaos-daemon-rnqdd`, delay 30 s (ttl + 10) |
| freeze_before / confirmed | 140.622 / 140.626 (confirmation gap 0.004 s) |
| promotion (patroni-0) | 163.241, 7.388 s before the kill |
| kill_before | 170.629 (freeze-to-kill 30.007 s) |
| rejoin (patroni-2 streaming on TL2) | 176.047 |
| **envelope** | **22.976 s**, `ENVELOPE: OK` (judged on EKS) |
| MTTR (Table 3.3) | 20.950 s (first non-ack sent 140.642, a 503) |
| disruption window | 22.988 s |
| cross-check (step 2 method) | same request, difference 0.000 s |
| estimate (Section V.1) | 22.1 to 23.1 s; the envelope falls inside |
| transfer non-acks | 817: `UPSTREAM_UNAVAILABLE` 816, `DB_UNAVAILABLE` 1 |
| read non-acks | 21 balance reads, 503 `DB_UNAVAILABLE` |
| verdicts | exit checks 2, 3, 5; failover happened; old member back; envelope; services served; money conserved; rows match; failures explained (window 130.601 to 173.541 s); recovered; rows by id (9,714 ids, data loss 0): all PASS |
| `candidate-summary.sh C3 2026-11-24T14:01:30Z` | one timeline change (1 to 2, patroni-0), explained 22.619 s after the freeze; **`SPURIOUS: 0`** |
| `prom-export.sh p5-s3/c3 14:01:30Z 15:07:10Z` | 14 queries, 0 failed; panel 5 has 327 negative points (carried item) |

The run printed `exit check 1 (rate and lag): FAIL` only from the report's
steady-run check, which the script marks as not applying to crash runs. Its
exit code was 0.

Evidence:
- `20261124-145320-p5s3-loadgen-crash.*` (fault, issue-time, envelope,
  row-ids, `.patroni/`);
- `p5-s3/candidate-C3-20261124T154923Z.txt`;
- `p5-s3/c3/series/`.

**The 21 read 503s (correction 27).**
- **Timing:** all 21 were sent between 14:59:53.458Z and 14:59:55.278Z,
  starting 20 ms after patroni-0's promotion (14:59:53.437Z) and lasting
  1.84 s. That matches Stop 2's kind finding for 0b32: PgBouncer's read
  session sat on the replica that was promoted, and the Query Service refused
  (D185) until HAProxy marked that server DOWN on `/replica`.
- **What was not done:** correction 27's read-only checks on EKS (HAProxy's
  timestamped `patroni_replicas` log, `wallet_query_refused_total`, `scur`)
  were not done before the destroy. So on EKS this explanation rests on the
  timing alone; it is not confirmed.

### Stability and the window

C3 meets 4.7.3 over the time it was applied:
- the steady run passed every step 2 verdict, `STABLE: PASS` and the routing
  check;
- `SPURIOUS: 0`.

It rests on **one crash run, not three**. So the largest envelope is 22.976 s
and the provisional observation window is **82.976 s** (largest envelope +
60 s), both from a single run. Proposal: the next session runs C3's two
missing crash runs, then C0.

## 4. Session events

| UTC | Event |
|---|---|
| 13:13:52 | `eks-up.sh` ready |
| 13:16 | `EKS READY` received; Part B not started; read-only step 1 checks pass |
| 13:17:29 to 13:40:16 | `bootstrap-eks.sh` (exit 1, deviation 8); probe 1 trips 41.4 |
| 13:56:39 | probe 2 (user's step 1); `COPY_WORKERS=6`, websockets set for the session |
| 13:59 to 14:01 | `node-clock-check.sh pre-runs` PASS |
| 14:01:30 | `patroni-config.sh C3` PASS |
| 14:03:29 | steady attempt 1: died in step 2 (meta) on `Unable to connect to the server: net/http: TLS handshake timeout`, before the load; `loadgen-0` idle, no run |
| 14:09:30 | steady attempt 2: died at `loadgen-run.sh:432` (`helm list -A`: `stream error ... INTERNAL_ERROR`), before the load; `loadgen-0` idle |
| 14:19 to 14:31 | option A: `e674176` (shellcheck clean, all 12 suites pass); `eks-down.sh` read for the user (exits before `terraform destroy` if its `helm list -A` fails; recovery steps given) |
| 14:31:45 | steady attempt 3: load 14:35:29 to 14:45:35; every verdict PASS |
| 14:53:20 to 15:07:10 | crash run 1: every crash verdict PASS |
| 15:07 | crash run 2's launch refused by the permission check (deviation 4) |
| 15:49 to 15:53 | user: step 4. `candidate-summary.sh` (`SPURIOUS: 0`), `prom-export.sh` (5 min cap), `node-clock-check.sh post-runs` PASS |
| 16:00 | hard stop: nothing running |
| 17:03:57 to 17:31:58 | `eks-down.sh` (user); `LEFTOVERS: NONE` |

The two failed steady attempts left only pre-run evidence:
`20261124-140329-p5s3-loadgen-steady.*` and
`20261124-140930-p5s3-loadgen-steady.*` (with snapshot
`20261124-141152-...-pre.txt`).

**The mid-session commit `e674176`:**
- On EKS, `loadgen-run.sh`'s meta and `gate-snapshot.sh`'s helm section read
  release name, namespace, revision and status from the release Secrets'
  labels (server-side table, no Secret data).
- Chart and app_version come from the repo's `Chart.yaml` at HEAD (Chaos
  Mesh: the pinned `VERSION`), labelled "from the repo at <commit>". kind
  keeps `helm list -A`.
- Every other helm call on the run path was checked: there are none in
  `freeze-kill.sh`, `patroni-config.sh`, `candidate-summary.sh`,
  `prom-export.sh` or `node-clock-check.sh`.
- The steady run's meta shows "6 releases".

## 5. The link

### Probes

| Probe | GET 1.6 MB | websockets 1 stream (T to first byte) | websockets 4 streams | SPDY 1 / 4 streams | Estimate (no setup) | Estimate with setup | Recommendation |
|---|---|---|---|---|---|---|---|
| 1, bootstrap step 16, 13:37:42Z | failed after 77.1 s (`INTERNAL_ERROR`) | 6.0 KB/s (T 12.61 s) | 36.9 KB/s; 2 of 4 complete (one killed at 20 s, one closed early) | 3.6 / 3.9 KB/s; 1 of 4 complete | 2.1 min | **41.5 min**, chunk 4096, workers 6 (no size fits 12 s) | `COPY_WORKERS=6`, `COPY_EXEC_SPDY=0` |
| 2, 13:56:39Z | failed after 79.5 s (`INTERNAL_ERROR`) | 12.1 KB/s (T 4.62 s) | 55.7 KB/s; 3 of 4 complete | 4.0 / 5.0 KB/s; 1 of 4 complete | 1.4 min | **2.9 min**, chunk 32768, workers 6 | `COPY_WORKERS=6`, `COPY_EXEC_SPDY=0` |

Also, bootstrap step 1's GET probe failed after 91.5 s with the same reset.

**Settings used for every run tonight:**
- **method:** exec (Part B's GET method does not exist);
- **protocol:** websockets;
- **workers:** 6.

### Copy-outs against the estimates

| Run | Bytes gzipped | Wall | Rate | Retries, final chunk | Probe 1 estimate (pro rata) | Probe 2 estimate (pro rata) |
|---|---|---|---|---|---|---|
| steady cef6 | 1,862,312 | **324.9 s** | 5.7 KB/s | 7 retries (resets, two 15 s timeouts, one TLS handshake timeout), 32 to 4 KiB, 29 slow chunks | 16.8 min | 1.2 min |
| crash e9f0 | 929,898 | **61.2 s** | 15.2 KB/s | 2 retries, 32 to 16 KiB | 8.4 min | 0.6 min |

The two probes, 19 minutes apart, differed 14-fold. The copy-outs fell between
them: 4.6 and 1.7 times slower than probe 2's estimate, and 3 and 8 times faster
than probe 1's. On this link a single probe does not predict a copy-out to
better than about a factor of 5 either way. Both copy-outs finished well inside
G1's 25 min, with every integrity check passing.

**What the link did tonight:**
- **Plain GETs:** the large ones (1.6 MB) failed with HTTP/2 stream resets
  (`INTERNAL_ERROR`) after 77 to 92 s.
- **Mid-size reads:** reads of about 0.6 MB (the Chaos Mesh release Secret
  inside `helm list -A`) failed the same way.
- **Small requests:** one TLS handshake timed out.
- **Small reads** (status, `/cluster`, the Secret-label table, `kubectl
  logs`, Prometheus queries through the port-forward) worked.
- **Exec streams:** they mostly worked, with occasional resets.
- **SPDY:** worse than websockets on both probes (mostly 0 bytes or early
  closes).

This contradicts 33.4's premise that plain GETs are the fast path; Part B's
GET copy-out would have met the same resets on files of 0.9 to 1.9 MB.

## 6. Stop 3 summary

- **C3 is stable** by 4.7.3, on one steady run and one crash run.
- **Largest envelope:** 22.976 s (1 run).
- **Provisional observation window:** 82.976 s.
- Not judged as final: two crash runs are missing.
- **Lab budget:** to be read (the user reads it the next day).
- **Still owed:**
  - the Grafana screenshots (panel 4 and `Services during a run`) over a C3
    crash run's window;
  - correction 27's read-only routing checks on EKS;
  - C3 crash runs 2 and 3;
  - C0.

## 7. For phase 6 and 7: what surprised me

1. **The link resets large responses, not only slow ones.**
   - Three separate reads of 0.6 to 1.6 MB failed with HTTP/2
     `INTERNAL_ERROR`, and the one timed read failed after 77 to 92 s.
   - Every tool that downloads release Secrets (`helm list -A`, `helm
     status`) is exposed, `eks-down.sh:96` included.
   - Proposal for the next step: give `eks-down.sh` the same label-table read
     as `e674176` and retry the uninstall. It is not on any list tonight.
2. **Exec setup time swings from 4 to 14 s within one probe.** That is longer
   than the data transfer for a 32 KiB chunk at 6 KB/s.
3. **SPDY was worse than websockets on EKS**, the reverse of the kind sandbox
   behind `kubectl proxy` (c2). The sandbox's 10 s websocket close did not
   show on EKS. Streams closed early at 9 to 14 s with TCP resets, a different
   signature.
4. **The first AL2023 freeze worked first time.** cgroup v2, `chaos-daemon`
   on `db` nodes, a confirmation gap of 4 ms, and the kill 30.007 s after the
   freeze. The envelope matched the Section V.1 estimate (22.1 to 23.1 s).
5. **Read 503s follow the promotion within 20 ms and last under 2 s.** This
   matches kind (Stop 2), so it looks systematic, not chance placement. The
   EKS confirmation is still owed.
6. **The bootstrap took 23 min against a 10-min budget.** The extra time was
   in Chaos Mesh (334 s), the snapshot (148 s), the node record (110 s) and
   the probes (254 s), all on the slow link. The session plan's 7 to 10 min
   for the bootstrap should be about 25 min on a link like tonight's.
7. **A permission check refused a pre-approved run** mid-session. Next time,
   ask the user beforehand to allow `infra/scripts/eks-run.sh loadgen-run.sh`
   in the session's Bash permission rules, so a refusal cannot cost a crash
   run.
