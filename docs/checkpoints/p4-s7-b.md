# P4-S7 Phase B checkpoint: the scripts

Written 2026-11-15. Branch `main`. Nothing pushed. Phase B ran on the cluster rebuilt at `c62e3b1` in Phase A, with `observability` at revision 2 (brief correction 11). Evidence is in `docs/evidence/p4-s7/` (prefix `b`), plus the smoke run's files under `docs/evidence/20261115-0743*` and `docs/evidence/runs/r-20261115T074340Z-4d95/`. All of it is git-ignored. Timings are on the monotonic clock, kind timings, not measurements (D59). Read Section 6 item 1 before any timing here.

## 1. Summary

- 4.2: `gate-snapshot.sh` now uses the private kubeconfig, prints the context first, names files in UTC, and covers Patroni `/cluster`, HAProxy's Patroni servers, `wallet`, `loadgen status` and `helm list`. A failing section is reported and the snapshot goes on.
- 4.3: the new `pre-run-gate.sh`. All ten fake-`kubectl` tests pass.
- 4.4: `loadgen-run.sh` now runs reset, gate, snapshot and baselines before every run. It reads the counts and takes a snapshot again after the run, and adds five step 7 verdicts. The evidence prefix is `p4s7`.
- Exit check 5 (static): clean.
- Exit check 6 (standalone):
  - the gate passes, and the snapshot fills every section;
  - **item 67's answer: 10.0 s** from `switchover.sh` returning to `GATE: PASS`, with no load (Section 4);
  - the host's and `loadgen-0`'s monotonic clocks are the same clock.
- Exit check 7 (smoke run, `steady 60`): exit 0. The reset ran first, the gate passed, both snapshots exist, and every verdict passed.
- **Finding for Phase C (Section 6 item 1):** on this WSL instance, the kernel clock runs about 7% slow against the wall clock today. It is the same clock as the monotonic clock D178 relies on.

### Commits

| Commit | Item | Subject |
|---|---|---|
| `5418d41` | - | docs: P4-S7 brief corrections 10 and 11, never-sent requests and panel 12's legend |
| `186b0cd` | - | docs: P4-S7 Phase A, exit check 3 closed with panel 12's legend (D206), tagged `p4-s7-a-colours` |
| `8c49eb3` | 4.2 | gate-snapshot.sh: private kubeconfig and context first, UTC file name; adds Patroni /cluster, HAProxy Patroni servers, wallet, loadgen status and helm list; a failing section is reported and the snapshot goes on (D144, D208) |
| `66fe1fa` | 4.3 | pre-run-gate.sh: waits for three members, one running leader, two streaming replicas on its timeline with lag, receive_lag and replay_lag present and 0, and HAProxy UP on exactly those servers; two passing polls, read-only (D208) |
| `8409cd2` | 4.4 | loadgen-run.sh: reset, pre-run gate, snapshot, database and request baselines before every run; counts and snapshot again after; verdicts for services, money, rows, failures explained and recovery; evidence prefix p4s7 (D208, D205, D166) |

## 2. `gate-snapshot.sh` (4.2)

- **Context:** the first line printed is `Kubernetes context: ...`. It uses `KUBECONFIG` if it is set, as under `bootstrap-local.sh` (which exports its own) and `loadgen-run.sh`. Otherwise it uses a private kubeconfig for kind `fyp`.
- **File and path:** the file is `docs/evidence/<UTC yyyymmdd-HHMMSS>-<label>.txt`. The last line is still `Saved to <path>`, relative to the repo root. The "run from the repo root" check is unchanged, so `bootstrap-local.sh` still works when it is run from the root, as before.
- **Sections, in order:**
  - nodes and zones;
  - Patroni pods;
  - `patronictl list`;
  - etcd endpoint status (D81);
  - the leader key;
  - **Patroni `/cluster`** (API proxy, first member that answers);
  - **HAProxy Patroni servers** (backend, server, status, chkdown, lastchg, wretr, from the stats CSV);
  - **wallet** Deployments (ready, desired, image) and service pods (restarts, image ID);
  - **db-reset** CronJob `suspend` and Jobs with conditions;
  - **`loadgen status`**;
  - **`helm list -A`**.
- **Failures:** each section runs through `section()`. A failure prints its own error and `(section failed, exit N)`, and the snapshot goes on. errexit is off inside a `||` list, so the section functions return their failures explicitly.
- **Checks** (`b1-gate-snapshot-checks.txt`):
  - `shellcheck` clean and `bash -n` ok;
  - a real run with no `KUBECONFIG` filled every section;
  - with a fake `kubectl` that refuses every `get --raw` (`b1-fake-kubectl-raw-fails.sh`), `/cluster` and HAProxy each printed `(section failed, ...)`. The other nine sections were filled, and the script exited 0 and printed the path.

## 3. `pre-run-gate.sh` (4.3)

**Conditions as built.** One poll passes when all of these hold, checked in this order; the first that fails is named:
1. `/cluster` has exactly three members.
2. Exactly one member has `role` `leader`, and its `state` is `running`.
3. The other two have `role` `replica`, `state` `streaming`, and the leader's `timeline`.
4. On both replicas, `lag`, `receive_lag` and `replay_lag` are present and equal to the integer 0. A missing field fails ("has no X field (never read as 0)"). The leader's missing fields are not looked at.
5. HAProxy's stats CSV: the `UP` servers of `patroni_primary` are exactly `[leader]`, and those of `patroni_replicas` are exactly the two replicas. `svname` is matched to the `/cluster` member name (brief correction 2). Only the status `UP` counts; for example `UP 1/2` or `DOWN` do not.

**Reads and timing.**
- `/cluster` comes from the first member that answers through the API proxy, and the CSV from the first Running HAProxy pod. Each read has a 5 s timeout.
- A failed read fails the poll as "read failure: ...".
- Polls run on a fixed 1 s grid from the start, on the monotonic clock. The gate passes after two consecutive passing polls.
- It prints a line whenever the state or the failing condition changes, with a `+s` offset.
- The timeout (default 120 s, `--timeout SECONDS`) gives `GATE: FAIL` with the last state and the failing condition, exit 1. A usage error exits 2.
- It is read-only: `kubectl get --raw` and `get pods` only.

**Tests** (`b2-gate-tests.txt`; the fake `kubectl`, scenario generator and scenarios are in `b2-gate-tests/`). They ran in the scratchpad, as for `db-reset.sh` in P4-S6, and are not committed.

| # | Case (4.3.5) | Result |
|---|---|---|
| 1 | settled cluster | PASS on poll 2, 1.0 s |
| 2 | replica on the old timeline, catches up at poll 4 | waits, PASS on poll 5, 4.0 s |
| 3 | replica with `replay_lag` 1992 (`lag`, `receive_lag` 0) | waits, exit 1, "patroni-0 replay_lag is 1992, not 0" |
| 4 | replica with no `lag` field | waits, exit 1, "patroni-2 has no lag field (never read as 0)" |
| 5 | leader with no lag fields | PASS on poll 2 |
| 6 | HAProxy writes still to the old leader, then corrected | waits, PASS on poll 5 |
| 7 | timeout (replica `stopped`) | exit 1, the condition named |
| 8 | `/cluster` unreadable (extra) | exit 1, "read failure: no Patroni member answered /cluster" |
| 9 | HAProxy has one replica UP (extra) | exit 1, the UP set named |
| 10 | HAProxy stats unreadable (extra) | exit 1, "read failure: HAProxy stats not readable ..." |

The first test pass had one failure. In test 3, my scenario had also set `lag` to 1992, so the gate named `lag`. That was the test data, not the script. The data was fixed to the brief's case (only `replay_lag` 1992) and the rerun passes. After the user stopped one command as unsafe, the rerun used fresh directories and no deletions.

`shellcheck` is clean, `bash -n` ok, and the file mode is 100755.

## 4. `loadgen-run.sh` (4.4)

**Step order as built** (line numbers at `8409cd2`, 488 lines):

| Lines | Step |
|---|---|
| 1-46 | Header, now listing 1a-e, 6a-c and the step 7 verdicts; `set -euo pipefail` at 47 |
| 56-57 | `readonly EV_TAG="p4s7"`; `WALLET_SERVICES` |
| 116-166 | Helpers: `db_counts` (123-144), `service_counts` (149-158), `snapshot` (162-166) |
| 172-177 | 1. `loadgen-0` Ready and idle (unchanged) |
| 179-191 | 1a `db-reset.sh` > `.reset.txt`, die on non-zero; 1b `pre-run-gate.sh` > `.gate.txt`, die; 1c `gate-snapshot.sh p4s7-loadgen-<mode>-pre`, die; 1d `.db-before.txt`, die; 1e `.services-before.txt`, die |
| 193-218 | 2. meta and pods. meta adds `reset_job`, `gate_pass_s`, `snapshot_pre` |
| 220-250 | 3. clockwatch, 4. start, 5. alongside (unchanged) |
| 252-277 | 6. wait and copy (unchanged). A die before the copy still skips it (4.4.7) |
| 279-295 | 6a `.db-after.txt`, 6b `.services-after.txt`, 6c snapshot `...-post`. No reset. A failure is recorded and fails the verdicts that need it |
| 297-312 | 7. pods after, `loadgen report`. For a switchover run the note line comes just before the report is printed (309-311) |
| 313-362 | Verdicts 1 to 5 and "services' pods unchanged" (unchanged) |
| 364-486 | 7a. step 7 verdicts, computed by an embedded Python program on the host from the copied `acks.jsonl` and `manifest.json` and the before/after files |
| 486-488 | A summary line (reset Job, gate time, both snapshot paths), then exit |

**Money check names** (from the image, `wallet_services/migrations/001_core.sql` and `002_notifications_and_indexes.sql`, copies in `b3-migration-*.sql`):
- database `wallet`;
- `accounts` (`balance numeric(19,4)`): `count(*)` and `sum(balance)`;
- `transactions`: `count(*)`, and `count(*) WHERE kind = 'transfer'`, which is recorded only;
- `notifications`: `count(*)`.

The read is psql in a Running Patroni pod (container `patroni`) through `haproxy.data.svc.cluster.local:5000` as `postgres`, with the password on stdin only, as `routing-check.sh` does. The answer must come from a server with `pg_is_in_recovery()` false.

**Request counts.** The four Services each have one port, named `http`. The count is `kubectl get --raw /api/v1/namespaces/wallet/services/<svc>:http/proxy/metrics/`, summing `wallet_requests_total` samples except `route="unmatched"` and `route="/healthz"`. The labels are `route` and `status` only. Prometheus' scrapes land on `unmatched`.

**Step 7 verdicts as built** (printed as `step 7 check, <name>: PASS|FAIL  <detail>`):
1. **services served requests:** each of `account`, `transaction`, `query` and `notification` has a higher count after than before.
2. **money conserved:** `accounts` count and `sum(balance)` are unchanged, compared as decimals.
3. **rows match acknowledgements:**
   - The rows: `transactions` before is 0, and acked transfers <= `transactions` after <= acked plus the transfers that may have committed. Those are `server_error` with `http_status` 500, a `timeout` that was sent, and `conn_error`.
   - Never-sent timeouts are counted separately and left out of the bound (correction 10).
   - Any `rejected` outcome, of either op, fails this verdict in both modes. That is how "in either mode" is met for steady runs; a switchover run also fails "failures explained".
   - The notification counts are printed, not judged.
4. **failures explained** (switchover only):
   - Every non-ack transfer is `server_error` 500 or 503, `timeout` or `conn_error`. Every non-ack balance read is `server_error` 503, `timeout` or `conn_error`.
   - One window, from the first transfer 503's `sent_mono_ns` minus 10 s to the last one's plus 10 s. Every `timeout` and `conn_error` of either op must fall inside it, placed by `sent_mono_ns`, or by `scheduled_mono_ns` if never sent.
   - At least one transfer 503.
   - No `rejected`.
   - The detail gives the window on the report's `t_s` scale, the non-ack counts by op, outcome and status, the rows outside, and the never-sent count.
5. **recovered** (switchover only): every row with `scheduled_mono_ns - schedule_start_mono_ns >= (workload.seconds - 60) * 1e9` is `ack`.

**meta.json took the extra keys.** `loadgen start --meta-stdin` stores the object unchanged in the run manifest at `provenance.meta`. The smoke run's manifest has `reset_job` `db-reset-20261115t074327z`, `gate_pass_s` 1.0 and `snapshot_pre` `docs/evidence/20261115-074333-p4s7-loadgen-steady-pre.txt`. No image change was needed.

**Tests before the commit** (`b3-loadgen-run-static.txt`, `b3-loadgen-run-tests/`):
- **Offline, the step 5 switchover run** `r-20261108T110908Z-8b20`, with made-up before/after files: all five verdicts pass. The window is 110.962 to 133.961 s, with 119 transfer 503s and 34 read 503s, and 3000 rows in the last 60 s, all ack.
- **Failure cases on altered copies, each failing the expected verdict:**
  - a rejected transfer;
  - a timeout at about 20 s (outside the window);
  - a transfer 504;
  - no transfer 503;
  - a read 500;
  - a `conn_error` at 250 s (fails "recovered" and "failures explained");
  - `transactions` one above the bound;
  - a changed balance sum;
  - an idle `query`;
  - after-reads failed.

  A never-sent `PoolTimeout` inside the window passes "failures explained", and is counted and left out of the bound.
- **Live, read-only:** `db_counts`, `service_counts` and `snapshot` against the cluster.

## 5. Exit checks

| # | Check | Verdict | Evidence |
|---|---|---|---|
| 5 | Static: `shellcheck` and `bash -n` on the three changed scripts; the 4.3 tests | **PASS** | `b5-static.txt`, `b2-gate-tests.txt` |
| 6 | Standalone: gate passes; `gate-snapshot.sh test` fills every section | **PASS** (gate 1.0 s; 11 sections, 0 failed) | `b6-standalone.txt`, `docs/evidence/20261115-074224-test.txt` |
| 6 | Catch-up after a manual switchover, no load (item 67) | **10.0 s** | `b6-catchup.txt` |
| 6 | Host and `loadgen-0` monotonic clocks | **Same clock** | `b6-clocks.txt` |
| 7 | Smoke run `loadgen-run.sh steady 60` | **PASS**, exit 0 | `docs/evidence/20261115-074326-p4s7-loadgen-steady.*`, `runs/r-20261115T074340Z-4d95/` |

### Exit check 6, catch-up (item 67's answer)

- **Preconditions:** `loadgen status` was idle, and no db-reset Job was unfinished.
- **The switchover:** `switchover.sh` moved the leader from `patroni-1` to `patroni-0`, with timeline 2 -> 3. It completed 4.511 s after issue, and its `/cluster after` printed `patroni-1 ... lag=0`.
- **The gate:** `pre-run-gate.sh` started 0.011 s after `switchover.sh` returned. Its first poll:

  ```
  patroni-1 replica/streaming tl=3 lag=0/0/2048 -> patroni-1 replay_lag is 2048, not 0
  ```

  HAProxy already had `patroni-0` as the only primary and `patroni-1` and `patroni-2` as replicas. At +9.0 s every lag was 0, and the gate gave `GATE: PASS after 10.0 s` (poll 11).
- **Answer:** **10.0 s** from `switchover.sh` returning to `GATE: PASS`. The member that lagged was the old leader `patroni-1`. It was on the new timeline from the first poll, with `lag` and `receive_lag` at 0, but `replay_lag` was 2048 for about 9 s.
- **Finding:** `switchover.sh`'s summary prints only `lag`, which was already 0, so it showed the old leader as settled while it was still replaying. Only a check of all three fields catches this.

### Exit check 6, clocks

Three readings, each host `monotonic_ns` before, `loadgen-0`'s (`kubectl exec ... python3`), then host after. The pod's value fell inside the host's bracket every time: +185.6/-19.0 ms, +186.4/-16.7 ms, +183.4/-18.0 ms, where the bracket is the round trip of `kubectl exec`. Both report kernel `6.18.33.2-microsoft-standard-WSL2`. The pod reads the same `CLOCK_MONOTONIC` as the host, so exit check 12 can put the switchover's issue time straight onto the report's `t_s` scale.

### Exit check 7, smoke run (`r-20261115T074340Z-4d95`)

- **1a:** `db-reset: PASS`, Job `db-reset-20261115t074327z`.
- **1b:** gate PASS after 1.0 s.
- **1c:** pre snapshot `docs/evidence/20261115-074333-p4s7-loadgen-steady-pre.txt`.
- **1d, before:** via `patroni-0`, server `10.244.3.5` (the leader since exit check 6), `in_recovery=f`, accounts 1000, sum 10000000.0000, transactions 0, notifications 0.
- **1e, before:** every service at 0.
- **Run:** started 07:43:40Z and ended `completed`. The copy-out holds `acks.jsonl`, `manifest.json` and `clockwatch.txt`.
- **6a, after:** accounts 1000, sum 10000000.0000, transactions 2131, notifications 2131.
- **6b, after:** account 4262, transaction 2131, query 869, notification 2131.
- **6c:** post snapshot `docs/evidence/20261115-074654-p4s7-loadgen-steady-post.txt`. Neither snapshot has a failed section.
- **Verdicts:**
  - exit check 1: PASS. 3000 rows, share 0.7103, lag p99 2.396 ms, max 11.843 ms, in_flight max 10, no PoolTimeout.
  - exit check 3: PASS.
  - exit check 4: PASS (`routing-check.sh steady 60`, `RESULT: PASS`).
  - exit check 5: PASS.
  - services' pods unchanged: true.
  - step 7 services served requests: PASS.
  - step 7 money conserved: PASS.
  - step 7 rows match acknowledgements: PASS. Bound [2131, 2131], 0 never sent, 0 rejected.
- Account's count is twice the transfers (4262 = 2 x 2131): two Account calls per transfer. This is recorded, not judged (D161).

## 6. Findings and questions

1. **The kernel clock on this WSL instance runs about 7% slow against the wall clock today. Decide before Phase C.**
   - The smoke run's clockwatch (`docs/evidence/20261115-074326-p4s7-loadgen-steady.clock.txt`) shows a regular pattern: every 30 s, the wall clock steps forward about +0.3 s and then about +2.0 s. The total is +13.978 s over 180 s monotonic (12 steps, all forward). The report gives a 4682.571 ms offset change over the run.
   - `uptime -s` (wall minus monotonic) moved from 14:13:51 at about 07:01Z to 14:17:06 at 07:47Z: 195 s over about 46 min, about 7%.
   - Clock source: `tsc` (available: `tsc hyperv_clocksource_tsc_page hyperv_clocksource_msr acpi_pm`). `hv_utils: TimeSync IC version 4.0` is loaded.
   - My reading, which I have not verified against an outside reference: the TSC-based kernel clock runs slow after this WSL start (14:13 today), and Hyper-V TimeSync steps the wall clock back to the Windows time. `CLOCK_MONOTONIC` is not stepped, so every monotonic duration now reads about 7% short. That covers the switchover times, the gate's 10.0 s, the Load Generator's schedule (50/s monotonic is about 46.5/s by the wall clock), and the timings in Phase C.
   - Earlier step 5 and P4-S6 runs show offset changes of 0.12 to 0.94 s per run, much smaller.
   - Exit check 5 passes (clockwatch ran), and the report's lag and rate are internally consistent on the monotonic clock. But D178's "intervals on the monotonic clock" would carry this error into the acceptance runs.
   - Options, all the user's: `wsl --shutdown` and start again, then re-check clockwatch; or a different clock source (root, system change); or accept it and record it.
2. **Exit check 6 timing above is under the same clock.** The 10.0 s may be about 10.7 s by the wall clock, if finding 1 holds.
3. **`switchover.sh` prints only `lag`** in its before/after tables and judges completion without lag (item 67). Not changed in step 7, recorded.
4. **Post-run reads wait for clockwatch.** `loadgen-run.sh` waits for clockwatch's full window (run length plus 120 s) before 6a to 6c, as it did before step 7. In the smoke run the post reads came about 2 min after the run ended. This doesn't matter for the counts, because nothing writes in between.
5. **The tests are not committed**, as in P4-S6. They are in evidence. If the user wants them in the repository, say where.

## 7. Next

Tag `p4-s7-b-scripts` (annotated, local) on the commit that holds this report. Then the user pushes, backs up `docs/evidence/` to Windows, decides on finding 1, and approves the cluster delete for Phase C.
