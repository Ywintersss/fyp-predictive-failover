# P4-S4 Phase C checkpoint: exit checks on a rebuilt cluster

Written 2026-11-04. Branch `main`. Nothing from `6404fb7` on is pushed, and neither are the tags `p4-s4-a-iam`, `p4-s4-b-chart` or `p4-s4-wallet`.

## 1. Summary

The kind cluster was deleted (approved by the user), and `bootstrap-local.sh` rebuilt it from scratch in 193 s. **All seven exit checks pass.**

Exit check 4 needed two runs:
- **Run 1 was not judged** under the user's stop rule. The held connection was answered by two replicas before the switchover.
- **The cause was the laptop VM's clock, not the chart.** The wall clock of the WSL2 VM that runs Docker Desktop, and so every kind node, steps back about 0.5 s and then forward about 3.25 s every ~32.7 s. PgBouncer closes idle server connections at each backward step (logged as `server idle timeout`, although the setting is 600 s). The new server connection goes through HAProxy's round-robin to whichever replica is next.
- **Run 2 started right after a forward step**, so no backward step fell inside the 20 s before the switchover. It was judged, and it passed.

Every timing in this report is a kind timing, not a measurement (D59). The clock finding is one more reason.

## 2. Commits

| Commit | Subject |
|---|---|
| `ed5c5ea` | wallet-check hold: summary lists every distinct server address before the first false |
| `051fe7f` | routing-check.sh: pgbouncer login line describes what it checks |
| (this report) | docs: P4-S4 Phase C checkpoint and implementation notes |

## 3. What changed, file by file

| File | Change |
|---|---|
| `infra/scripts/wallet-check/hold.py` | User addition 3. The summary prints every distinct server address seen before the first `false` (or all addresses, if there is no `false`). Committed on its own, before the exit checks |
| `infra/scripts/routing-check.sh` | User addition 4. The login line now reads `== Login as wallet_writer on wallet_rw through PgBouncer (prints the role name, or the login error)`. Nothing else changed |

The switchover drivers for checks 4 and 5 are not committed. They and their two clock helpers are copied into `docs/evidence/20261104-p4s4-c-driver-*`. Each driver records its exact switchover command in its evidence file (§8).

## 4. Evidence

All evidence files are in `docs/evidence/` (git-ignored).

### 4.1 Rebuild (`20261104-150312-p4s4-c-bootstrap-from-scratch.txt`)

```
$ kind delete cluster --name fyp           (approved by the user)
Deleted nodes: ["fyp-worker3" "fyp-control-plane" "fyp-worker2" "fyp-worker"]
$ infra/scripts/bootstrap-local.sh
steps 1/11 … 11/11; data-layer, observability, db-routing, wallet: STATUS deployed, REVISION 1
Patroni: 1 leader, 2 streaming replicas.
bootstrap exit=0 total=193s end 2026-11-04T07:06:25Z
```

### 4.2 Exit check 1, from-scratch `db-init` (`…150649-p4s4-c-check1-db-init-first.txt`, `…150703-p4s4-c-check1-upgrade.txt`)

**Every pod of Job `db-init` (user addition 2):**

```
db-init-bbxf4 phase=Succeeded exitCode=0 reason=Completed node=fyp-control-plane started=07:06:16Z finished=07:06:17Z
events: Scheduled 07:06:10, Pulling, Pulled in 5.775s, Created, Started 07:06:16; job: SuccessfulCreate, Completed 07:06:19
```

There was one pod and no failed attempt, so there is no `init.failed` line. The proof is that pod's log:

```
{"event_type":"init.completed","service":"db-init",…,"attrs":{"roles_created":3,"passwords_set":3,"settings_changed":2,
 "database_created":1,"database_fixes":3,"migrations_applied":1,"accounts_inserted":1000}}
```

| Count | Amended rule, first run | Found | Upgrade run: rule is 0 | Found |
|---|---|---|---|---|
| `roles_created` | 3 | **3** | 0 | **0** |
| `database_created` | 1 | **1** | 0 | **0** |
| `migrations_applied` | 1 | **1** | 0 | **0** |
| `accounts_inserted` | 1000 | **1000** | 0 | **0** |
| `passwords_set` | as found | 3 | 0 | **0** |
| `settings_changed` | as found | 2 | 0 | **0** |
| `database_fixes` | as found | 3 | 0 | **0** |

The first Job's log was saved before the upgrade.

```
$ helm upgrade wallet infra/charts/wallet -n wallet -f infra/charts/wallet/values-local.yaml --timeout 5m
STATUS: deployed  REVISION: 2  DESCRIPTION: Upgrade complete
pre-upgrade Job: new uid 2c0aa039-…, pod db-init-nqztq Succeeded exitCode=0, all seven counts 0
services' pods before == after:
  account-54745b6dbb-8sv8s      uid=8425d887-…  restarts=0
  transaction-677b7f98bd-8ttzd  uid=f96221f8-…  restarts=0
ReplicaSets unchanged (no rollout)
```

**Pass.**

### 4.3 Exit check 2, in-cluster transfer (`…150717-p4s4-c-check2-transfer.txt`; wallet revision 2 before and after)

```
status: 201
read back through pgbouncer.data.svc.cluster.local:6432/wallet_rw as wallet_writer: server 10.244.1.5 pg_is_in_recovery=False
RESULT: PASS
probe namespace experiment: no wallet-check pods left
```

`10.244.1.5` is `patroni-1`, the leader at that time. **Pass.**

### 4.4 Exit check 3, PgBouncer pools (`…150720-p4s4-c-check3-pgbouncer.txt`; revision 2 before and after)

```
 wallet_rw | wallet_writer | cl_active 3 | … | sv_idle 2 | … | transaction
== Login as wallet_writer on wallet_rw through PgBouncer (prints the role name, or the login error)
wallet_writer
```

**Pass.**

### 4.5 Exit check 4, held read connection through a promotion

**Run 1 (07:07, not judged):** `…150729-p4s4-c-check4-hold.txt`, `.hold.txt` and `…150946-p4s4-c-check4-logs.txt`.

```
first server address 10.244.3.5 -> pod patroni-0; leader patroni-1
switchover command: kubectl -n data exec patroni-2 -c patroni -- patronictl switchover --leader patroni-1 --candidate patroni-0 --force
switchover issued 07:07:51.353; Successfully switched over to "patroni-0" 07:07:53.919
counts: true=361 false=0 errors=0 reconnects=0
distinct server addresses (no false answers, so all answers): 3: 10.244.3.5 10.244.2.5 10.244.1.5
runs: 10.244.3.5 for 0–12.0 s, 10.244.2.5 for 12.25–72.0 s, 10.244.1.5 for 72.25–90 s
```

Two addresses appeared before the switchover, so I stopped and reported instead of judging (user addition 3).

PgBouncer's log for the same window:

```
07:07:31.213 S-…da90 wallet_ro … new connection to server
07:07:42.789 S-…da90 wallet_ro … closing because: server idle timeout (age=11s)
07:07:46.199 S-…da90 wallet_ro … new connection to server
07:08:15.518 … closing because: server idle timeout (age=29s);  07:08:18.928 new connection
07:08:48.245 … closing because: server idle timeout (age=29s);  07:08:51.660 new connection
```

`SHOW CONFIG` has `server_idle_timeout 600` and `server_lifetime 3600`, yet the client queried every 0.25 s.

**Root cause (`python3 -I clockwatch.py`, which compares `time.time()` with `time.monotonic()` every 0.25 s on the host):**

```
07:20:48Z  wall clock stepped -0.521 s
07:20:51Z  wall clock stepped +3.251 s
07:21:21Z  wall clock stepped -0.524 s
07:21:24Z  wall clock stepped +3.239 s
07:21:53Z  wall clock stepped -0.511 s
steps: 5, total wall-clock drift vs monotonic: +4.933 s over 100 s
```

- The cycle is ~32.7 s, the same as the spacing of the three PgBouncer closures. 07:20:48 − 07:07:42.8 = 785.2 s, which is 24.01 cycles.
- Every later closure in Phase C also coincides with a backward step.
- The "new connection" lines follow ~3.4 s later, at the forward step, and match the ~3 s jumps in the probe's `clock_timestamp()`, which the probe's monotonic clock did not see.
- How PgBouncer turns a backward step into an "idle timeout" is inferred (an elapsed-time calculation across a backward step). I did not check it in PgBouncer's source.

**Run 2 (07:23, judged):** `…152241-p4s4-c-check4-hold-run2.txt`, `.hold.txt`, `.clock.txt` and `…152455-p4s4-c-check4-run2-logs.txt`.

The driver waited for a forward step (07:23:02Z, +3.256 s) and started `hold 90` at once. The next backward step came at 07:23:31Z.

```
first server address 10.244.2.5 -> pod patroni-2; leader patroni-0
switchover command: kubectl -n data exec patroni-1 -c patroni -- patronictl switchover --leader patroni-0 --candidate patroni-2 --force
switchover issued 07:23:23.588; Successfully switched over to "patroni-2" 07:23:26.143; returned exit=0
counts: true=354 false=7 errors=0 reconnects=0
first-to-last false: 1.500 s  (kind timing, not a measurement)
distinct server addresses before the first false: 1: 10.244.2.5
runs: 10.244.2.5 true ×89 | 10.244.2.5 false ×7 (22.251–23.751 s) | 10.244.1.5 true ×140 | 10.244.3.5 true ×120 | 10.244.1.5 true ×5
after the last false: true 10.244.1.5 ×145, true 10.244.3.5 ×120 (both replicas after the switchover)
```

```
haproxy   07:23:27.444 Server patroni_replicas/patroni-2 is DOWN. … 1 sessions active …
pgbouncer 07:23:27.444 S-…da90 wallet_ro … closing because: server conn crashed? (age=23s)
pgbouncer 07:23:27.500 S-…da90 wallet_ro … new connection to server
pgbouncer 07:23:31.885 … closing because: server idle timeout (age=4s)    <- backward step 07:23:31Z, after the window
```

| Criterion | Result |
|---|---|
| 1. The `false` answers stop within about 2 s of the first `false` | 1.500 s: **ok** |
| 2. At most one query error; a `RECONNECT`, if any, follows it | 0 errors, 0 reconnects: **ok** |
| 3. Every answer after the last `false` is `true`, from a replica's address | 265 of 265: **ok** |

**Pass (run 2).** HAProxy's `shutdown-sessions` cut PgBouncer's server connection when it marked `patroni-2` DOWN in the read backend. PgBouncer opened a new one 56 ms later. The held client was between transactions, so it saw no error, as D177 expects for transaction pooling.

### 4.6 Exit check 5, switchover with pooled connections (`…152514-p4s4-c-check5-burst.txt`, `.burst.txt`, `.clock.txt`)

```
burst sending from 07:25:16.779; leader patroni-2, candidate patroni-0, runner patroni-1
switchover command: kubectl -n data exec patroni-1 -c patroni -- patronictl switchover --leader patroni-2 --candidate patroni-0 --force
switchover issued 07:25:46.782; Successfully switched over to "patroni-0" 07:25:49.288; returned exit=0
before: transactions=1 sum(balance)=10000000.0000
after:  transactions=440 sum(balance)=10000000.0000
responses: {'201': 439, '503 UPSTREAM_UNAVAILABLE': 11}
non-201 window (send times): 28.201s to 30.201s, 11 request(s)   (kind timing, not a measurement)
  141 sent 28.201s 503 UPSTREAM_UNAVAILABLE 2002.9 ms; 142–151 sent 28.400–30.201s 503 UPSTREAM_UNAVAILABLE 7.5–12.4 ms
services' pods before == after: criterion 5 ok
== SHOW POOLS:  wallet_rw | wallet_writer | cl_active 3 | sv_idle 2 | transaction;  login: wallet_writer
```

| Criterion | Result |
|---|---|
| 1. Every non-201 is 503 `DB_UNAVAILABLE`/`UPSTREAM_UNAVAILABLE`, or a reconciled 500 or timeout | 11 × 503 `UPSTREAM_UNAVAILABLE`: **ok** |
| 2. Every request in the last 20 s returns 201 | **ok** |
| 3. Sum RM 10,000,000.0000 before and after | **ok** |
| 4. Count delta = 201s + reconciled rows present | 439 = 439 + 0: **ok** |
| 5. Both services' pod UIDs and restart counts unchanged | **ok** |
| 6. `routing-check.sh pgbouncer` still shows `wallet_rw` served | **ok** |

**Pass.**

**Timing correction.** The driver's line "about 30.004 s after the first send" was measured with the wall clock. A forward step of +3.259 s (and a backward one of −0.510 s) fell inside that wait (`.clock.txt`). On the monotonic clock the probe pod uses, the switchover was issued about 27.3 s after the first send, so the first failure (sent at 28.2 s) came about 0.9 s after the switchover was issued. Check 4 run 2's 20 s wait had no step inside it.

All failures were `UPSTREAM_UNAVAILABLE`: T1 failed at its account check through A2 (D161), which in one case waited the full 2 s timeout. No request reached a write and failed there, so no `DB_UNAVAILABLE` and no 500 occurred.

### 4.7 Exit check 6, no drift (`…152808-p4s4-c-check6-drift.txt`)

```
OK: trust policy … OK: no inline policies … OK: exactly one attached policy: ecr-public-push-fyp
Policy ecr-public-push-fyp: default version v1, 1 version(s) stored
OK: managed policy ecr-public-push-fyp v1 matches ecr-public-push-policy.json
No drift.  exit=0
```

`infra/iam/README.md` lines 34–44 give both `sub` strings and the 4 Nov claims result (`d366207`). **Pass.**

### 4.8 Exit check 7, bootstrap still idempotent (`…152825-p4s4-c-check7-bootstrap-again.txt`)

Exit 0. All four releases printed "already deployed; skipping", and every Secret was unchanged. The diff before and after covered release revisions (data-layer 1, db-routing 1, observability 1, wallet 2), every pod's UID, restarts and node, Secret and namespace resourceVersions, and the `db-init` Job UID. Result: **no difference. Pass.**

## 5. Environment pinned (`…150648-p4s4-c-environment.txt`)

- **Tools:** helm v4.2.2, kubectl v1.36.2, server v1.36.4, kind v0.33.0.
- **Nodes:** all four amd64, kubelet v1.36.4. Workers are in zones ap-southeast-1a/b/c; the control plane has no zone. **The arm64 image is not exercised.**
- **Image of both running Deployments:** `public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93`.
- **`wallet` revision:** 1 after the rebuild, 2 after check 1's upgrade, and 2 through checks 2 to 7.
- **Leader history:** `patroni-1`, then `patroni-0` (check 4 run 1), then `patroni-2` (check 4 run 2), then `patroni-0` (check 5).
- **Host clock:** the WSL2 VM's wall clock steps −0.5 s and then +3.25 s every ~32.7 s, a drift of about +2.7 s per cycle against the monotonic clock (§4.5).

## 6. Deviations from the brief

1. **Check 4 needed two runs.** Run 1 was stopped under the user's rule. Run 2 was started right after a forward wall-clock step, so that a backward step would not replace PgBouncer's server connection inside the 20 s before the switchover. Its criteria are judged exactly as in Section 7. The user authorised the rerun ("do what's necessary, perform the check 4").
2. **Switchovers ran through scratch drivers** (`docs/evidence/20261104-p4s4-c-driver-*`), not inline commands. The switchover command is the step 1 Phase C one, recorded in each evidence file. The drivers time their waits with the wall clock, which mis-states check 5's "30 s" (§4.6). Check 4 run 2's wait had no step inside it.
3. **The runner pod for `patronictl`** was the Patroni member that was neither the leader nor the candidate, as in step 1.

## 7. Decisions needed from the user

1. **Record the clock finding in the decision register?** It affects every kind run: PgBouncer replaces idle server connections every ~32.7 s on this laptop, and wall-clock timings carry ~3 s steps. **I recommend yes**, as a note under D59, and timing future probes with the monotonic clock only.
2. **Commit a switchover driver?** The brief keeps methods in committed scripts. Steps 1 and 4 both drove switchovers by hand, and step 4's drivers are only in git-ignored evidence. **I recommend** a small committed `switchover` mode, in `routing-check.sh` or its own script, that times with the monotonic clock. It would come in a later step, because the brief allowed no other change to `routing-check.sh` here.

## 8. Open items and next step

- **Unpushed:** `6404fb7` through this report's commit, and the tags `p4-s4-a-iam`, `p4-s4-b-chart` and `p4-s4-wallet`.
- **PgBouncer's reaction to backward clock steps** is inferred from timing, not read from its source.
- **Next:** step 5 (the Load Generator), after review.
