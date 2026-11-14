# P4-S6 Phase C checkpoint: rebuild and exit checks

Written 2026-11-14. Branch `main`. Before Phase C, at the user's request, I pushed `main` (`c55a872..03907ca`) and the tag `p4-s6-b-charts`. The Phase C commits below, this report and its notes are local only. Evidence is in `docs/evidence/p4-s6/` (git-ignored). Every timing is a kind timing, not a measurement (D59).

## 1. Summary

The cluster was rebuilt from nothing with `bootstrap-local.sh` (exit 0, about 224 s). **All nine exit checks pass.**

Exit check 8 first **failed**: every state timeline on the dashboard drew no bars.
- **Cause**, from the user's browser console: Grafana 13.2.4 rejects the colour name `grey`.
- This predates step 6. Panels 3, 4 and 6 have had it since the dashboard was written; panel 12 inherited it.
- **Fix:** `grey` becomes `#808080`, applied with two user-approved `helm upgrade observability` runs. The first upgrade tried a wrong theory (panel height) and was undone. Only Grafana restarted each time.

## 2. Commits

| Commit | Item | Subject |
|---|---|---|
| `6dda61d` | C.0 | docs: P4-S6 brief, lower-case db-reset Job name, panel 9 zero line, Phase C item 1; Phase C notes started |
| `2c0ff4f` | C.1 | dashboard: failed requests show one 0 line until the first failure (or on() vector(0)); bootstrap-local.sh names http://localhost:8088 as WALLET_API_TARGET (D200, D204) |
| `6386e86` | check 8 fix, attempt 1 (wrong) | dashboard: scrape-health state timelines 9 units tall ...; row at y 25 (D204) |
| `4ea261f` | check 8 fix | dashboard: state timelines' base colour #808080, Grafana 13.2.4 rejects 'grey' and drew no bars; layout back to 2c0ff4f, row at y 21 (D204) |

The net change of `6386e86` plus `4ea261f` is the four colour values. The layout is back to Phase B's, with the row at y 21.

## 3. Cluster commands made on purpose

- `bootstrap-local.sh` from no cluster (C.2). A second run for exit check 9.
- `wallet-check.sh burst` (exit check 6).
- `db-reset.sh` 8 times:
  - 2 for exit check 6;
  - 4 more to observe pruning (4.7.6);
  - 1 refused during the run;
  - 1 after the run.
- `loadgen-run.sh steady 120` (exit check 7).
- `helm upgrade observability` twice, approved by the user ("perform the upgrade"), to revision 3. No other release was upgraded.
- Port-forwards to Prometheus and Grafana, and read-only queries.

## 4. Exit checks

| # | Check | Verdict | Evidence |
|---|---|---|---|
| 1 | Bootstrap | PASS | `01-bootstrap.txt`, `02-check1-bootstrap.txt` |
| 2 | Services | PASS | `03-check2-services.txt` |
| 3 | Prometheus targets | PASS | `04-check3-targets.txt`, `.json` |
| 4 | Ingress from WSL | PASS | `05-check4-ingress-wsl.txt` |
| 5 | Ingress from Windows, wallet UI | PASS | `06-check5-ingress-windows.txt`, `06-check5-wallet-ui-status.png`, `06-check5-wallet-ui-home.png` |
| 6 | Reset | PASS | `07-check6-reset.txt`, `07-check6-burst.txt`, `07-check6-pruning.txt` |
| 7 | Load Generator 0.2.0 | PASS | `08-check7-loadgen-run.txt`, `08-check7-during-run.txt`, `08-check7-after-run.txt`, `docs/evidence/runs/r-20261114T102453Z-2499/` |
| 8 | Dashboard | PASS after fix (first FAIL) | `09-check8-dashboard-row.png`, `09-check8-dashboard-queries.txt`, `10-check8-observability-upgrade.txt` |
| 9 | Idempotence | PASS | `11-check9-before.txt`, `11-check9-after.txt`, `11-check9-bootstrap-rerun.txt` |

### 4.1 Bootstrap

- `bootstrap-local.sh` from no cluster: exit 0. Started 09:37:43Z, ended 09:41:50Z, about 224 s on the monotonic clock.
- All six releases `deployed` at revision 1:
  - `data-layer` and `db-routing` in `data`;
  - `observability` in `monitoring`;
  - `traefik` 42.3.2 in `ingress`;
  - `wallet` 0.2.0 in `wallet`;
  - `loadgen` 0.2.0 in `experiment`.
- `db-init`: `init.completed` with `migrations_applied` 2 and `accounts_inserted` 1000.
- `kubectl get crd` lists no CRD at all, so none from `traefik.io` or `hub.traefik.io`.
- IngressClass `traefik`: `ingressclass.kubernetes.io/is-default-class: "false"`.
- The Traefik pod runs on `fyp-control-plane`.
- `docker port fyp-control-plane`: `8088/tcp -> 127.0.0.1:8088` and kind's `6443/tcp -> 127.0.0.1:34983`, nothing else.
- Traefik's log since start: 9 INF and 5 WRN lines, **no ERR, FTL or PNC**.
  - The warnings are four `aliasHeadersStrategy is not configured` notices (one per entry point) and one encoded-characters notice.
  - The log is coloured, so levels were counted with the ANSI codes stripped.

### 4.2 Services

- `account`, `transaction`, `query` and `notification` are all 1/1 Ready, with 0 restarts, on `fyp-control-plane`.
- All four run the pinned digest `sha256:80f575a8...6dee2`.
- `kubectl -n wallet get cronjob db-reset -o jsonpath='{.spec.suspend}'` printed `true`.

### 4.3 Prometheus

`/api/v1/targets`: 13 active targets, all `up`, no `lastError`.

| Job | Targets | Up |
|---|---|---|
| prometheus | `localhost:9090` | 1/1 |
| patroni | patroni-0, -1, -2 `:8008/metrics` | 3/3 |
| etcd | etcd-0, -1, -2 `:2379/metrics` | 3/3 |
| wallet | account, transaction, query, notification `:8000/metrics/` | 4/4 |
| loadgen | `loadgen.experiment.svc.cluster.local:8080/metrics` | 1/1 |
| haproxy | `haproxy.data.svc.cluster.local:8404/metrics` | 1/1 |

### 4.4 Ingress from WSL (`http://127.0.0.1:8088`)

| Request | Got | Expected |
|---|---|---|
| `GET /api/status/account` | 200 (`db_role` primary) | 200 |
| `GET /api/status/transaction` | 200 (primary) | 200 |
| `GET /api/status/query` | 200 (replica) | 200 |
| `GET /api/status/notification` | 200 (primary) | 200 |
| Q2 `GET /api/query/accounts/b26e716d-611b-5249-80e3-ef020da47b16` | 200 (Aisyah Rahman, 10000.0000) | 200 |
| Q1 `GET /api/query/accounts` | 200; first six: Aisyah Rahman, Daniel Tan, Mei Ling Wong, Ravi Kumar, Nur Hana, Seed account 0006 | 200, five named first |
| N2 `GET /api/notifications?account_id=...` | 200 (`items` [], `unread_count` 0) | 200 |
| `POST /internal/notifications` | 404 | 404 |
| `GET /healthz` | 404 | 404 |
| `GET /metrics/` | 404 | 404 |
| `GET /api/accountsX` | 404 | 404 |
| `GET /api/loadgen/status` | 200, keys exactly `checked_at, ends_at, run_id, state`, `idle` | 200 |
| `GET /runs/current` | 404 | 404 |

### 4.5 Ingress from Windows

- `Invoke-RestMethod http://localhost:8088/api/loadgen/status` (the user): `state idle`, `checked_at 2026-11-14T09:44:27.299158Z`.
- Wallet UI with `WALLET_API_TARGET=http://localhost:8088`:
  - the Status page shows all four services Reachable (primary, primary, replica, primary) and the Load Generator Idle;
  - the Home page shows Aisyah Rahman's balance (RM 9,976.35 at 6:26 pm, during the step 7 run).

### 4.6 Reset

All reads were made on the primary through HAProxy `:5000` from a Patroni pod (`in_recovery=false`). The superuser password went in on stdin as a pgpass line.

| Point | `accounts` md5 (every column, ordered by `id`) | transactions | notifications |
|---|---|---|---|
| fresh | `6512082060c7e39e84637794d53d0f5a` | 0 | 0 |
| after `wallet-check.sh burst` (450 x 201, RESULT PASS) | `1b5e92f4cb52a916ca9be3aa016ccc8a` | 450 | 450 |
| after `db-reset.sh` 1 | `6512082060c7e39e84637794d53d0f5a` | 0 | 0 |
| after `db-reset.sh` 2 | `6512082060c7e39e84637794d53d0f5a` | 0 | 0 |

- **Reset 1:** `reset.completed` with `transactions_removed` 450, `notifications_removed` 450, `accounts_restored` 900, `replicas_caught_up` 2 of 2, `wait_ms` 260. The Job took 4.7 s.
- **Reset 2:** every count 0, `replicas_caught_up` 2.

**Owner reference and history limits (4.7.6, correction 5), observed:**
- A Job from `kubectl create job --from=cronjob/db-reset` carries:
  - `ownerReferences: [{kind: CronJob, name: db-reset, controller: true}]`;
  - the four `jobTemplate` labels;
  - the annotation `cronjob.kubernetes.io/instantiate: manual`.
- The CronJob controller logs `UnexpectedJob` ("Saw a job that the controller did not create or forgot") for each one. It still applies `successfulJobsHistoryLimit` to them **while suspended**.
- With the sixth Job, the controller deleted the oldest (`SuccessfulDelete`, 10:20:56Z), and `db-reset.sh` found nothing older to delete itself. The script's keep-five pruning is only the fallback.

### 4.7 Load Generator 0.2.0

**Run:** `loadgen-run.sh steady 120`, run `r-20261114T102453Z-2499`, `end_reason completed`.
- 6000 rows, contiguous, at 50.006/s; transfer share 0.7067.
- Every transfer (4240) and every `balance_read` (1760) was `ack`.
- Verdicts 1, 3, 4 and 5 PASS. `routing-check.sh steady 120` PASS. The services' pods were unchanged.

**Checks:**
- **Manifest:** the `balance_read` target is `GET http://query.wallet.svc.cluster.local:8000/api/query/accounts/{account_id}`. The note is "Balance reads call Q2 on the Query Service, which reads a replica through wallet_ro and refuses a primary with 503 (D185)." Provenance: `loadgen_version` 0.2.0, revision `78bfa5a`.
- **Query Service:** 0 `query.refused` events in its log; `wallet_query_refused_total` 0 on every route.
- **During the run:**
  - L1 through the Ingress showed `running` with run ID `r-20261114T102453Z-2499`;
  - the user confirmed the UI showed the run;
  - `db-reset.sh` refused with rc 2 ("the Load Generator is not idle"), and the Job list didn't change.
- **After the run:**
  - L1 went back to `idle`, and the user's reload showed it idle;
  - `db-reset.sh` passed: 4240 transactions and 4240 notifications removed, 1000 accounts restored, `replicas_caught_up` 2.
- The run folder is copied to `docs/evidence/runs/r-20261114T102453Z-2499/`. The driver's own evidence files still use their `p4s5` name prefix (`docs/evidence/20261114-102451-p4s5-loadgen-steady.*`).

**Send lag and peak in_flight**, with the wallet UI polling L1 throughout (correction 9):

| Run | rows | p50 | p99 | max | peak in_flight |
|---|---|---|---|---|---|
| step 5 steady `r-20261108T105421Z-926c` (600 s) | 30000 | 1.067 ms | 2.446 ms | 6.416 ms | 7 |
| step 6 steady `r-20261114T102453Z-2499` (120 s) | 6000 | 1.022 ms | 2.439 ms | **16.285 ms** | 2 |

The p50 and p99 match. The max is higher. It falls in the first 10 s window; every later 10 s window peaks between 2.524 and 3.558 ms. That's within the limits (p99 <= 25 ms, max <= 250 ms), but it is not unchanged.

### 4.8 Dashboard

**First result: FAIL.**
- The user's screenshot (`09-check8-dashboard-row.png`) showed the four time-series panels as expected.
- "Scrape health, services" showed six row labels, no bars, no tooltip, and a `-(infinity)+` legend. Prometheus had `up=1` for all six targets.
- Panels 3, 4 and 6 (the other state timelines) were also blank. Grafana's `/api/ds/query` returned normal frames: 361 points per series.

**Cause**, from the user's browser console:
```
Uncaught Error: Unsupported 'grey' color. The following formats are supported: #nnn, #nnnnnn, rgb(), rgba(), hsl(), hsla(), color()
    c colorManipulator.ts:149  ...  kt timeline.ts:564
```
Every state timeline used `grey` as its base threshold colour. Grafana 13.2.4's timeline renderer throws on it. The defect is in the dashboard as written before step 6; Phase B's static checks (`jq`, `promtool`) cannot see it.

**Fix:**
- `4ea261f`: `grey` becomes `#808080` in panels 3, 4, 6 and 12.
- The first attempt, `6386e86`, made the panels taller on a wrong theory. It was deployed and then undone; the layout is back to Phase B's, with the row at y 21.
- Both upgrades took `observability` from revision 1 to 3. Only the Grafana pod was replaced each time; every other pod's UID and restart count stayed the same.

**After the fix:** the user confirmed "Bars all draw".

**Panel values over the run window**, from Prometheus (`09-check8-dashboard-queries.txt`):

| Panel | Values |
|---|---|
| Successful requests per second | up to about 72/s account, 36/s transaction and notification, 14.5/s query |
| Failed requests since start | one series `{}` at 0 (the `or on() vector(0)` line) |
| Database errors | 8 series (4 services x DB_UNAVAILABLE, INTERNAL_ERROR), all 0 |
| Load Generator outcomes per second | `transfer ack` up to 36.7/s and `balance_read ack` up to 14.6/s; the other 8 series 0 |
| Scrape health, services | 6 targets, `up` 1 throughout |

### 4.9 Idempotence

The second `bootstrap-local.sh` exited 0. It skipped the cluster create and every release, and it reported every namespace and Secret as unchanged.

The before and after snapshots are **identical**:
- 52 lines covering every pod's UID, phase and restart count;
- every Helm release revision (`observability` 3, the others 1);
- every Job and CronJob.

## 5. Choices and findings

1. **Exit check 8 failed and was fixed by upgrading `observability`,** with the user's approval. The register should record that the state timelines' `grey` threshold colour never rendered on Grafana 13.2.4, from the dashboard's first version until `4ea261f`.
2. **The Traefik ClusterRole limitation** (Phase B report, Section 3) stands, per the user's ruling. It goes in the register.
3. **Traefik warns about `aliasHeadersStrategy`.** It isn't configured, so header names that alias Traefik's own headers (for example `X_Auth_User`) are forwarded as they are. No backend here derives variables from header names. Reported only.
4. **The `loadgen-run.sh` evidence prefix** is still `p4s5`. Left as it is.
5. **`accounts_restored` 900 after a 450-transfer burst.** That's the image's own count of rows it rewrote to the seed. The hash shows the table is back to the fresh seed.
6. **The cluster is left running,** with the database at the fresh seed (the last reset ran after the run). Seven db-reset-related objects remain: the CronJob, `db-init`, and five `db-reset-*` Jobs.

## 6. Next

The user confirms, then I tag `p4-s6-plumbing` (local, annotated). The user pushes `main` and the tag.
