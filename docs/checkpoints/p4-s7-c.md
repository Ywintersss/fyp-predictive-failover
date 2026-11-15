# P4-S7 Phase C checkpoint: rebuild and acceptance

Written 2026-11-15. Branch `main`. The runs are at HEAD `b701d01` (clean). The cluster was rebuilt from nothing after the user deleted the Phase A/B cluster, restarted WSL and backed up `docs/evidence/`. Evidence is in `docs/evidence/p4-s7/` (prefix `c`), the run files `docs/evidence/20261115-1149*` and `20261115-1219*`, and `docs/evidence/runs/r-20261115T115001Z-4e53/` and `r-20261115T122000Z-6eb1/`, all git-ignored. Timings are kind timings, not measurements (D59), on the monotonic clock (D178), with the clock caveat in Section 2.

## 1. Summary

Exit checks 8 to 16 all pass. Both D133 acceptance tests pass on a cluster rebuilt from nothing, with every release at revision 1 and the D206 dashboard installed by the bootstrap (D207). The tag `p4-s7-acceptance` waits for the user's confirmation.

| # | Check | Verdict | Evidence |
|---|---|---|---|
| 8 | Rebuild: `bootstrap-local.sh` from no cluster | **PASS**: exit 0, 212 s; every release `deployed` at revision 1; 17 project pods, 0 restarts; 13 of 13 targets `up` | `c8-bootstrap.txt`, `c8-bootstrap-snapshot.txt`, `c8-state.txt`, `c8-targets.json` |
| 9 | Colours after the bootstrap | **PASS** (user's screenshot) | `c9-colours-after-bootstrap.png` |
| 10 | Steady run, D133 test 1 | **PASS**: every verdict | `20261115-114948-p4s7-loadgen-steady.*`, `runs/r-20261115T115001Z-4e53/` |
| 11 | Switchover run, D133 test 2 | **PASS**: every verdict | `20261115-121947-p4s7-loadgen-switchover.*`, `runs/r-20261115T122000Z-6eb1/` |
| 12 | Read-path contrast | Recorded (not judged): reads 0 non-acks, transfers 114 | `c12-read-path-contrast.txt` |
| 13 | Settled after the switchover | **PASS**: gate 1.0 s; upper bound about 306.9 s | `c13-gate-after-run.txt` |
| 14 | Grafana over both run windows | **PASS** (user's screenshots); one flag on panel 5 | `c14-grafana-steady-window.png`, `c14-grafana-switchover-window.png` |
| 15 | Wallet UI read freeze (D198) | **PASS on the user's statement**, with after-run screenshots | `c15-wallet-after-steady.png`, `c15-wallet-after-switchover.png` |
| 16 | Idempotence: a second bootstrap | **PASS**: 34 pod UIDs and restart counts and 6 Helm revisions identical | `c16-bootstrap-again.txt`, `c16-diff.txt`, `c16-state-before.txt`, `c16-state-after.txt` |

## 2. Before the checks

- **Pushes and tags:**
  - At the user's request: `main` up to `8cb2962`, and `p4-s7-a-colours`, `p4-s7-b-scripts` (on `9272f9e`) and `p4-s7-b-review` (on `8cb2962`).
  - The user chose to keep the pushed `p4-s7-b-scripts` and add `p4-s7-b-review` for the review work.
- **Cluster delete:** `kind delete cluster --name fyp`, user-approved, after the review items.
- **Clock after the WSL restart** (`c0-clock-after-restart.txt`, `c0-drift-300s.txt`; Phase C notes in `docs/implementation-notes.md`, commit `b701d01`):
  - No kind cluster or node containers. Clock source `tsc`, 3792.808 MHz.
  - A 300 s drift check gave a slope of 7.96% (wall minus monotonic +23.759 s), with a step of 2.2 to 2.6 s every 30 s.
  - The **user accepted the drift and had it recorded.**
  - **In both acceptance runs the drift did not show:**
    - steady run: clockwatch 0 steps, offset change 365.516 ms over the run;
    - switchover run: 0 steps, 266.351 ms.

    The clock behaved, as it did before 15 Nov, from some point between the drift check (09:05Z) and the steady run (11:49Z). I don't know why.
- **No two-hour jump:** a two-hour gap between 09:50Z and 11:49Z was the time between the user's messages, not a clock jump. Grafana's axis is UTC+8, as in Phase A.

## 3. Exit check 8: rebuild

- **Bootstrap:** `bootstrap-local.sh` with no cluster, at `b701d01`. It exited 0 after 212 s on the monotonic clock, at 09:49:58Z.
- **Releases** (`helm list -A`): `data-layer`, `db-routing`, `loadgen`, `observability`, `traefik` and `wallet` are all `deployed` at revision 1, with app versions as in the context pass.
- **Pods:** 17 project pods (data, wallet, experiment, monitoring, ingress), all Running or Succeeded, with 0 restarts. Read from the API as JSON. A first awk count matched the Helm and targets lines by mistake; the JSON count replaces it.
- **Dashboard:** the file in the Grafana pod has sha256 `e8745e34...`, which equals HEAD's file minus its final newline.
- **Targets** (`/api/v1/targets` through a port-forward, then stopped): 13 of 13 `up`: etcd 3, haproxy 1, loadgen 1, patroni 3, prometheus 1, wallet 4.
- **Leaders after the bootstrap:** `patroni-0` is the Patroni leader, and `etcd-2` the etcd leader.

## 4. Exit check 9: colours after the bootstrap

The user's screenshot over 19:33 to 19:48 +08, at revision 1 with no upgrade:
- **Panel 3:** all green, legend `Up`.
- **Panel 4:** `patroni-0` green and `patroni-1` and `patroni-2` blue; legend `Leader`, `Replica`.
- **Panel 6:** `etcd-2` purple and `etcd-0` and `etcd-1` blue; legend `Follower`, `etcd leader`.
- **Panel 12:** all green, legend `Up`. There was no `Down` in that window, so the legend lists `Up` only.

D206 holds on a fresh install, and D207's rebuild requirement is met.

## 5. Exit check 10: steady run, D133 test 1

Run `r-20261115T115001Z-4e53`: `loadgen-run.sh steady 600`, exit 0. The load ran from 11:50:01.758Z to 12:00:03.944Z (19:50:02 to 20:00:04 +08).

- **The reset ran first and succeeded; the gate passed:**
  - 1a: `db-reset: PASS`, Job `db-reset-20261115t114950z`;
  - 1b: gate PASS after 1.0 s;
  - 1c: pre snapshot `docs/evidence/20261115-114956-p4s7-loadgen-steady-pre.txt`;
  - 1d: on the primary (`10.244.1.4`, `patroni-0`): accounts 1000, sum 10000000.0000, transactions 0, notifications 0.
- **50 TPS at 70/30, every request acknowledged:** 30000 rows, send rate 50.0/s (target 50), transfer share 0.7034. Exit check 1 PASS: every outcome `ack`, 0 null sent, in_flight max 3, 0 PoolTimeout, 0 unexpected exceptions.
- **Send lag:** p50 1.051 ms, p99 2.379 ms, max 7.592 ms. That is in line with step 6 (1.022 / 2.439 / 16.285) and step 5 (1.067 / 2.446 / 6.416).
- **`routing-check.sh steady 600`:** `RESULT: PASS`, with 0 server FAIL lines: no HAProxy state change and `wretr` unchanged (D137, D146). Exit check 4 PASS.
- **Step 7 verdicts:**
  - Services served requests: PASS. account 1 -> 42204, transaction 0 -> 21101, query 4 -> 8907, notification 2 -> 21105. One ready replica each. The small "before" counts are probably the wallet UI's requests.
  - Money conserved: PASS (1000 accounts, sum 10000000.0000 before and after).
  - Rows match acknowledgements: PASS. Transactions 0 before and 21101 after, equal to 21101 acked transfers. May have committed 0; never sent 0; rejected 0. `transfer_rows` 21101, so every transaction is a transfer. Notifications 21101 (recorded).
- **Other exit checks:** 3 PASS (completed, 30000 = manifest, 0 validation errors). 5 PASS (clockwatch 0 steps).
- **Services' pods did not restart:** `services' pods unchanged: true`.
- **Post snapshot:** `docs/evidence/20261115-120203-p4s7-loadgen-steady-post.txt`.

## 6. Exit check 11: switchover run, D133 test 2

Run `r-20261115T122000Z-6eb1`: `loadgen-run.sh switchover 300`, exit 0. The load ran from 12:20:00.526Z to 12:25:01.937Z (20:20:01 to 20:25:02 +08).

- **The reset between the two runs succeeded, and the gate passed:**
  - 1a: `db-reset: PASS`, Job `db-reset-20261115t121949z`;
  - 1b: gate PASS after 1.0 s;
  - 1d: accounts 1000, sum 10000000.0000, transactions 0, notifications 0.
- **`switchover.sh` completed:**
  - called 120.016 s after `loadgen start` returned;
  - `patronictl switchover` issued at 12:22:00.962Z and returned after 2.915 s;
  - complete after 6.199 s: `patroni-1` leader, `patroni-0` streaming, timeline 1 -> 2. `/cluster after` showed both replicas at lag 0.
- **Transfers show a gap, then acknowledgements resume on the new primary** (exit check 2 PASS):
  - acked before 4293, non-ack 114, acked after 6124;
  - first non-ack 121.401 s, last 124.441 s, first ack after 124.461 s;
  - longest ack gap 3.08 s;
  - the primary after the run was `10.244.4.5` (`patroni-1`).
- **Failures explained:** PASS. Every non-ack is `transfer server_error 503` (114, code `UPSTREAM_UNAVAILABLE`). The window is 111.401..134.441 s (114 transfer 503s, first 121.401 s, last 124.441 s). Timeout and conn_error 0, outside the window 0, never sent 0, rejected 0.
- **Recovered:** PASS. All 3000 rows scheduled at or after 240 s of 300 s are `ack`.
- **Step 7 verdicts:**
  - Services served requests: PASS. account 42205 -> 63268, transaction 21101 -> 31632, query 8910 -> 13383, notification 21106 -> 31524. One ready replica each.
  - Money conserved: PASS.
  - Rows match acknowledgements: PASS. Transactions 0 -> 10417, equal to 10417 acked transfers. May have committed 0; never sent 0; rejected 0. `transfer_rows` 10417.
  - Notifications 10416: one fewer than the transfers. N1 may drop (D187); recorded, not judged.
- **Other exit checks:** 3 PASS (15000 = manifest). 5 PASS (0 steps).
- **The note line** for the report's exit check 1 came just before the report.
- **Services' pods did not restart:** true.
- **Post snapshot:** `docs/evidence/20261115-122701-p4s7-loadgen-switchover-post.txt`.

## 7. Exit check 12: read-path contrast

From the switchover run's report JSON (`c12-read-path-contrast.txt`):

| | transfer | balance_read |
|---|---|---|
| rows | 10531 | 4469 |
| non-acks | 114 | **0** |
| error codes | `UPSTREAM_UNAVAILABLE` 114 | none |
| first non-ack t_s | 121.401 | - |
| last non-ack t_s | 124.441 | - |
| first ack after t_s | 124.461 | - |
| longest gap between acks | 3.08 s (121.381 -> 124.461) | 0.58 s (204.501 -> 205.081, away from the switchover) |

- **Recorded, not judged:** reads to Q2 on a replica (D202) did not fail at all, while transfers failed for about 3 s. In step 5's switchover run, before Q2, 34 reads failed with 503 between 120.981 and 124.001 s. The rehearsal (`p4-s7-b.md` 8.4) also had 0 read failures.
- **The switchover on the report's `t_s` scale:**
  - Exit check 6 showed that the host and `loadgen-0` read the same `CLOCK_MONOTONIC`. `switchover.sh` prints wall times only, so each one is converted with the wall-minus-monotonic offset of the six records sent nearest to it. The offsets agree to 0.001 ms, and clockwatch saw no wall step in this run.
  - `switchover.sh` called at **t_s 119.934 s**.
  - `patronictl switchover` issued at **t_s 120.237 s**.
  - `patronictl` returned at **t_s 123.151 s**.
  - The first transfer 503 came 1.164 s after the issue.

## 8. Exit check 13: settled after the switchover

- **The gate after the run:** `pre-run-gate.sh` started at 12:27:13.225Z, after `loadgen-run.sh` ended. Its first poll:

  ```
  patroni-0 replica/streaming tl=2 lag=0/0/0; patroni-1 leader/running tl=2; patroni-2 replica/streaming tl=2 lag=0/0/0; HAProxy primary UP=[patroni-1] replicas UP=[patroni-0,patroni-2]
  ```

  It gave `GATE: PASS after 1.0 s` (poll 2). Every member is on the new timeline with lag 0.
- **Time since `switchover.sh` returned** (complete at 12:22:07.308Z) to `GATE: PASS`: about **306.9 s by the wall clock**, which had no steps in this run. That is an **upper bound only**: the gate cannot run under load, so the figure mostly measures the rest of the run, the drain and the script's clockwatch wait.
- **Item 67's catch-up comes from Phase B:** Postgres catches up in at most 0.2 s after `switchover.sh` returns, and Patroni shows it after 10.0 s, one `loop_wait` (`p4-s7-b.md` 8.1).

## 9. Exit check 14: Grafana

Both are the user's screenshots, on a UTC+8 axis.

- **Steady run** (`c14-grafana-steady-window.png`, 19:49 to 20:01):
  - panel 4 shows `patroni-0` green throughout, with the timeline flat at 1;
  - successes steady at about 70/s for account and 35/s for transaction and notification, with query about 15/s;
  - failed requests 0 and database errors 0;
  - Load Generator outcomes only `transfer ack` (about 35/s) and `balance_read ack` (about 15/s);
  - panels 3 and 12 all `Up`;
  - replica replay lag mostly near 0, with spikes up to about 2.3 MiB on `patroni-2`.
- **Switchover run** (`c14-grafana-switchover-window.png`, 20:03 to 20:32):
  - **panel 4 shows the leader change in green**: `patroni-0` green until about 20:22, then blue, and `patroni-1` blue, then green. The timeline steps from 1 to 2 at the same moment;
  - **the "Services during a run" row** shows the dip in successes at about 20:22 and the recovery after it;
  - "Failed requests since start" steps once, `transaction 503` to about 115 (114 at the Load Generator) and `account 503` to about 230;
  - "Database errors" shows a burst of `account DB_UNAVAILABLE` at about 20:22;
  - Load Generator outcomes show a short `transfer server_error` blip.
- **Flag, as the user asked:** panel 5 (Replica replay lag) shows **negative values inside the switchover run window**: about -100 to -150 KiB on `patroni-1` and `patroni-2`, from about 20:20 to 20:22, before the switchover. A spike of about 1.4 MiB follows at about 20:22:30. The steady window has no negative values. Not looked into.

## 10. Exit check 15: wallet UI (D198)

- The user ran the UI with `WALLET_API_TARGET=http://localhost:8088` through both runs. They report that it held its read freeze during each run and showed the experiment banner ("Wallet all works as expected with the service freezes and the banner notifying of experiment"; "the wallet UI works the same as the steady run").
- **After-run screenshots:** Aisyah Rahman's balance is RM 10,539.32 "As of 15 Nov 2026, 7:59 pm" after the steady run (`c15-wallet-after-steady.png`), and RM 10,267.75 "As of 8:24 pm" after the switchover run (`c15-wallet-after-switchover.png`). Both show recent transfers with seed accounts.
- **Caveats:**
  - No screenshot shows the freeze itself, so the freeze rests on the user's statement, as in P4-S6.
  - Both "As of" times fall inside their run windows (19:50 to 20:00 and 20:20 to 20:25 +08). The screenshots alone don't show whether "As of" is the time of the fetch or the time of the latest transaction.

## 11. Exit check 16: idempotence

- **Before:** every pod's namespace/name, UID and restart counts (34 pods), and the 6 Helm releases' revisions and status, recorded (`c16-state-before.txt`).
- **The second run:** `bootstrap-local.sh` at `b701d01` exited 0. It printed "Cluster 'fyp' already exists; skipping create", left both Secrets unchanged, and printed "already deployed; skipping" for all six releases.
- **After:** the same record taken again. `diff` shows the two identical, 40 lines (`c16-diff.txt`). The bootstrap's own snapshot is `c16-bootstrap-snapshot.txt`.

## 12. Findings

1. **The clock was well behaved during Phase C** (0 steps in both runs), after the 7.96% drift measured at 09:00Z. I don't know why it changed. The accepted-drift record stands in the notes.
2. **Panel 5 shows negative replay lag inside the switchover run window** (Section 9). Flagged, not investigated.
3. **N1 dropped one notification** in the switchover run (10416 for 10417 transfers). Allowed by D187.
4. **Two Account calls per transfer** (D161): Account's count rose by 42203 for 21101 transfers in the steady run.
5. **Read path:** 0 read failures across a switchover, on Q2 (D202).
6. **The proposals from `p4-s7-b.md` 8.5 are still open:** a `suspend` check before a run; `transactions == transfer_rows` in the rows verdict; `switchover.sh` printing the monotonic time of the issue.

## 13. Next

- **Tag:** `p4-s7-acceptance`, annotated and local, on the commit that holds this report, once the user confirms.
- **Credentials:** the cluster was rebuilt, so rerun the dev-loop credentials snippet. The Grafana admin password and the wallet Secrets are new.
- The Grafana port-forward on `localhost:3000` is still running for the user.

## 14. After review

The reviewer accepted exit checks 8 to 16 on 15 Nov 2026 and asked for six read-only items on the current cluster before the tag. The user confirms separately. Evidence: `docs/evidence/p4-s7/c17-*`, `c18-dashboard-series/`, `c19-suspend.txt`. Every port-forward was stopped after its export.

### 14.1 Panel 5's negative lag

**a. The query.** Panel 5 ("Replica replay lag", unit bytes) has one target, refId A:

```
(scalar(max(patroni_xlog_location)) - patroni_xlog_replayed_location) and on(pod) (patroni_replica == 1)
```

- **Where the data comes from:** Patroni's own REST API metrics, `/metrics` on port 8008 of each member (Prometheus job `patroni`, three static targets with a `pod` label, scraped every 5 s with a 3 s timeout). No separate exporter is involved.
- **The metrics:**
  - `patroni_xlog_location`: the member's current WAL position. In this export it is 0 on members that are not the leader.
  - `patroni_xlog_replayed_location`: the member's replayed position.
  - `patroni_replica`: 1 on a replica.
- **What the query does:** it takes the largest `patroni_xlog_location`, which is the leader's, as a scalar. It subtracts each member's replayed position, and keeps only members with `patroni_replica == 1`.

**b. Raw export** (`c17-panel5-raw.json`): `/api/v1/query_range`, step 5s, from 2026-11-15T12:15:00Z to 12:30:00Z.
- **Exported:** `patroni_xlog_location`, `patroni_xlog_replayed_location`, `patroni_xlog_received_location`, `patroni_replica` and `patroni_primary` on their own, before any subtraction; `timestamp()` of `patroni_xlog_location`, `patroni_xlog_replayed_location` and `patroni_replica`; and the panel's own expression for comparison.
- **Result:** every query `success`, three series each (181 steps). The panel expression has 360 points.
- **Steady window:** the same raw metrics, for 11:48Z to 12:04Z, are in `c17-panel5-raw-steady.json`.
- **Analysis:** `c17-panel5-analysis.txt`.

**c. The finding: the negative values are a scrape-time artefact.**
- **Where they are:**
  - In the switchover window, panel 5 has 45 negative points out of 360, from -56 B to -427.1 KiB.
  - `patroni-1` has 21 negative points from 12:20:20 to 12:22:00Z. `patroni-2` has 24 from 12:20:20 to 12:28:40Z. 42 of the 45 fall before the leader change at 12:22:05Z.
  - The other three are on `patroni-2` after the run, at -152, -176 and -56 bytes (12:27:05, 12:28:35, 12:28:40Z).
- **Every one of the 45 lines up with the scrape times.** At each negative step, the leader's `patroni_xlog_location` sample is **older** than the replica's `patroni_xlog_replayed_location` sample.
  - Until 12:22:05Z the leader is `patroni-0`. Its sample was taken 4.7 s before `patroni-1`'s and 3.4 s before `patroni-2`'s. For example, the step at 12:21:00Z used `patroni-0` at :55.052, `patroni-1` at :59.748 (panel -250.5 KiB) and `patroni-2` at :58.418 (-178.1 KiB).
  - Under about 35 writes per second, a replica replays past where the leader was 3 to 5 s earlier. Leader-then minus replica-now is then negative.
  - The query compares samples taken at different moments, and nothing in it aligns them.
- **After the switchover:**
  - The new leader `patroni-1` is scraped after both replicas: :29.857 against `patroni-0` :25.161 and `patroni-2` :28.527 at 12:23:30Z. So the difference is positive (247.6 and 60.0 KiB at that step).
  - After the run, `patroni-2` is scraped about 3.7 s after the leader. With almost no writes, that gives the three small negative points of tens to hundreds of bytes.
- **The steady window shows none for the same reason, the other way round.** There, the leader `patroni-0` was scraped at about 3.5 s into each 5 s cycle, after `patroni-1` (about 3.2 s) and `patroni-2` (about 1.9 s). Its sample was always the newer one, so the difference stayed at 0 or above (0 to 2329.0 KiB, 0 negatives out of 386).
- **The cause is the targets' order within the scrape cycle.**
  - In the steady window the leader was scraped last of the three. In the switchover window the old leader was scraped first and the replicas 3.4 and 4.7 s later.
  - The targets' positions in the 5 s cycle (taken as the timestamp mod 5 s) also differ between the two windows: `patroni-0` was at about 3.5 s in the steady window and about 0.0 s in the switchover window. I did not establish why they moved between 12:04Z and 12:15Z.
  - The panel is still accurate to about one scrape interval of WAL.
- **Not changed:** the dashboard. A possible fix, for later, would compare samples aligned in time, or show each replica's replayed position against its own received position.

### 14.2 Every panel query over both run windows

`c18-dashboard-series/` holds 22 JSON files, one per panel, target and window, plus `index.tsv`:
- **Panels:** the 11 panels with targets (1 to 6 and 8 to 12; panel 7 is the row), refId A each.
- **Windows:** steady 11:48Z to 12:04Z (193 steps) and switchover 12:18Z to 12:30Z (145 steps), on 15 Nov 2026.
- **Query:** `/api/v1/query_range`, step 5s. The expressions are copied verbatim from `failover-overview.json` at HEAD and use no Grafana variables.
- **Status:** every response `success`.
- **Index:** `index.tsv` gives the file, panel, refId, title, window, status, series count, point count and expression.
- **Why:** this is the only copy of these series outside the cluster's Prometheus.

### 14.3 The db-reset CronJob's `suspend` in both runs

From the pre snapshots' section "wallet: db-reset CronJob and Jobs" (`c19-suspend.txt`):
- `docs/evidence/20261115-114956-p4s7-loadgen-steady-pre.txt`, line 109: `CronJob db-reset: suspend=true` (Jobs: 1).
- `docs/evidence/20261115-121955-p4s7-loadgen-switchover-pre.txt`, line 109: `CronJob db-reset: suspend=true` (Jobs: 2).

Both are `true`, so D118 held for both runs. It is recorded here, not checked by the script (proposal 8.5a, still open).

### 14.4 N1 and the missing notification (recorded, not judged)

| Run | Notification Service requests (`services-*`) | Notification rows | Acked transfers |
|---|---|---|---|
| Steady | +21103 (2 -> 21105) | 21101 | 21101 |
| Switchover | +10418 (21106 -> 31524) | 10416 | 10417 |

**What the totals can tell:**
- The request count is `sum(wallet_requests_total)` over every route and status except `unmatched` and `/healthz`. It counts N1's calls from the Transaction Service, the wallet UI's own calls (for example N2), and failed requests alike.
- Requests exceeding rows by 2 in each run means at most two calls in each run wrote no row. That holds whatever the source of the extra calls.

**What the totals cannot tell:**
- They do not split by route or status, and the wallet UI was running throughout. So from the totals alone, these two readings of the switchover run cannot be told apart:
  - (i) the Transaction Service called N1 for all 10417 acked transfers, one call wrote no row, and the 10418th request was the UI's;
  - (ii) the Transaction Service skipped N1 for one acked transfer, and two requests were the UI's.

**The dashboard export settles it.** Panel 9 in `c18-dashboard-series/panel09-A-failed-requests-since-start-switchover.json` shows exactly one `{service="notification", status="503"}`, first present in the 12:22:05Z sample, the moment of the switchover. Panel 10 shows `notification DB_UNAVAILABLE` at the same samples.
- So one request reached the Notification Service during the outage and was refused for lack of a database (503). No row was written.
- That fits reading (i): N1 was called, and the drop happened at the Notification Service's write during the switchover.
- That the 503 request was the N1 call of the 10417th acked transfer, rather than a UI call, is an inference. The service log or a per-route count would confirm it, and neither was read.
- In the steady run no Notification 5xx appears (panel 9 holds only the zero line), and the +2 are consistent with UI calls.

### 14.5 Proposals left unchanged

The three proposals in `p4-s7-b.md` 8.5 stay as proposals and wait for phase 5:
- a `suspend` check before a run;
- `transactions == transfer_rows` in the rows verdict;
- `switchover.sh` printing the monotonic time of the issue.

The scripts tagged at `p4-s7-acceptance` are therefore exactly the ones that ran the acceptance runs (`loadgen-run.sh` at `5b9af10`, `pre-run-gate.sh` at `66fe1fa`, `gate-snapshot.sh` at `8c49eb3`, unchanged since). Nothing in `infra/` was changed in this section.

### 14.6 State and next

- **Cluster:** left up for meeting 2. Grafana's port-forward on `localhost:3000` is still running.
- **Commits:** this section is one commit, with named paths.
- **Tag:** `p4-s7-acceptance` waits for the user's confirmation.
