# P4-S5 Phase C checkpoint: exit check on a rebuilt cluster

Written 2026-11-08. Branch `main`. Phase B (`aa1b259`, tag `p4-s5-b-chart`) was pushed at the start of this phase. This report, the notes entry and the annotated tag `p4-s5-loadgen` are the only commits of Phase C. No code changed.

## 1. Summary

- **C1:** the cluster was rebuilt from scratch with `bootstrap-local.sh`. After the PC restart no kind cluster existed, so `kind delete cluster --name fyp` had nothing to delete and was not run. The first `db-init` hook log is saved.
- **C2:** the 10-minute steady run `r-20261108T105421Z-926c`. Exit checks 1, 3, 4 and 5 pass.
- **C3:** after the user's go-ahead, the 5-minute switchover run `r-20261108T110908Z-8b20`, with the step's first `patronictl switchover` (`patroni-2` to `patroni-0`). Exit checks 2, 3 and 5 pass.
- **C4:** a second `bootstrap-local.sh` run changed nothing (exit check 6). The render guards refuse a wrong namespace, an empty digest and a bad one (exit check 7).

**All seven exit checks pass. Step 5 is done** (kind timings, not measurements).

Deliberate cluster commands (hard rule 4): two `bootstrap-local.sh` runs (from scratch, then the rerun), one `patronictl switchover` through `switchover.sh`. No `helm upgrade`. `infra/charts/data-layer/` and `infra/charts/db-routing/` are unchanged (`git diff --stat 36e2c46 HEAD` on both: empty).

### Commits

| Commit | Item | Subject |
|---|---|---|
| this commit | report | docs: P4-S5 Phase C checkpoint and implementation notes |

## 2. Environment

| Item | Value |
|---|---|
| Cluster | kind `fyp`, rebuilt 2026-11-08 10:50 to 10:54 UTC (18:50 to 18:54 +08), kind v0.33.0, 4 nodes. Every release at revision 1. Patroni leader `patroni-2` before the switchover, `patroni-0` after |
| Load Generator image | `public.ecr.aws/i6w7o2q3/fyp/loadgen@sha256:bc66f88708f7ce4bb7016e6d6286d921ba5257dc12b3c1d3a6063aa5b047e24f` (`0.1.0-6dc5730`), the running pod's `imageID` |
| Load Generator Python | 3.13.18 (`self-check` in `loadgen-0`: ok, contract 0.3.0 at `ddea2526…`, Starlette 1.7.0, no uvloop) |
| Wallet services image | `public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93` |
| Patroni image | `public.ecr.aws/i6w7o2q3/fyp/patroni@sha256:f72885b5a2c87edd9ba4c2b8d9c14f8b1568dda6551350c5b021168cc63a3455` |
| PgBouncer image | `public.ecr.aws/i6w7o2q3/fyp/pgbouncer@sha256:de1e3306a5817dac1ef16786a427d44d87411a5e03ed065fb6bb9c61e12d246d` |
| HAProxy image | `public.ecr.aws/docker/library/haproxy@sha256:c36e0dc11940da71f6b6c4fb264d6d4c56f28823ad339c05c9447fe90619bc74` |
| etcd image | `gcr.io/etcd-development/etcd@sha256:a491baeaa0cb0c9cd89c0062ac44ece53886e3e5bddad18d2daf36678ce665b6` |
| Every pod image | in each run's `meta.images` (12 containers) and manifest |
| Host tools | helm v4.2.2, kubectl 1.36.2, host python3 3.12.3 (clockwatch, switchover helpers) |
| Infrastructure commit in both runs | `aa1b259`, dirty false |

## 3. What was done

### C1 rebuild (`20261108-185008-p4s5-c1-bootstrap.txt`, `20261108-185408-p4s5-c1-db-init-first.txt`)

- `bootstrap-local.sh` exit 0, all 12 steps. `data-layer`, `observability`, `db-routing`, `wallet` and `loadgen` installed at revision 1. etcd and Patroni healthy (1 leader, 2 streaming replicas, timeline 1).
- **First `db-init` (pre-install hook):** Job `db-init` uid `ddbc0d13-…`, pod `db-init-clhd8` Succeeded, exit code 0, on `fyp-control-plane`, 10:53:34 to 10:53:35 UTC. One pod, no retries. Log:

```
{"event_type":"init.completed","service":"db-init",...,"attrs":{"roles_created":3,"passwords_set":3,"settings_changed":2,
 "database_created":1,"database_fixes":3,"migrations_applied":1,"accounts_inserted":1000}}
```

  The same seven counts as step 4's from-scratch install.
- `loadgen-0` Running on `fyp-control-plane`, 0 restarts, with a new PVC `runs-loadgen-0` (Bound, 1Gi, `standard`).

### C2 steady run: `loadgen-run.sh steady 600` (`20261108-105418-p4s5-loadgen-steady.*`, run `r-20261108T105421Z-926c`)

- Run 10:54:21.5 to 11:04:25.0 UTC, `end_reason: completed`.
- **Rows:** 30,000, `seq` 0..29999 contiguous, equal to the manifest's slots, fired and rows_written. Validation errors 0.
- **Rate:** 50.0/s, transfer share 0.7034.
- **Lag:** p50 1.067 ms, p99 2.446 ms, max 6.416 ms. Null `sent_mono_ns` 0. Per 10 s window: p99 2.34 to 2.61 ms, except the first window (p99 4.607 ms, max 6.416 ms). Window maxima stay under 6.5 ms.
- **In flight:** max 7, at 0.14 s. Max writer queue 52. PoolTimeout 0.
- **Outcomes:** transfers 21,101 ack, reads 8,899 ack, nothing else. Unexpected exceptions 0.
- **Longest gap between acks:** transfers 0.16 s, reads 0.58 s (random gaps between draws, not stalls).
- **`routing-check.sh steady 600`:** PASS. No state change on any server (last change 656 to 657 s before the end, so before the run), `wretr` 0 on all six servers at start and end, 0 HAProxy log lines.
- **Services' pods:** `account-54745b6dbb-tm699` and `transaction-677b7f98bd-zzqlq`, same UIDs and 0 restarts before and after.

```
exit check 1: PASS  rows 30000, share 0.7034, lag p99 2.446 ms max 6.416 ms, null sent 0, in_flight max 7, PoolTimeout 0, unexpected 0
exit check 3: PASS  end_reason completed, rows 30000 vs manifest 30000, validation errors 0
exit check 4: PASS  routing-check.sh steady 600: exit 0 (0 server FAIL lines)
exit check 5: PASS  clockwatch steps 13; step inside the run: yes (largest jump 62.296 ms, offset change 942.202 ms)
services' pods unchanged: true
```

### C3 switchover run: `loadgen-run.sh switchover 300` (`20261108-110905-p4s5-loadgen-switchover.*`, run `r-20261108T110908Z-8b20`)

Run after the user's go-ahead. Run 11:09:08.6 to 11:14:11.3 UTC, `end_reason: completed`.

- **`switchover.sh`** (started +120.016 s after the start command returned):
  - before: `patroni-2` leader, `patroni-0` and `patroni-1` streaming, timeline 1, lag 0;
  - command: `kubectl -n data exec patroni-1 -c patroni -- patronictl switchover --leader patroni-2 --candidate patroni-0 --force`;
  - issued 11:11:09.090Z; `patronictl` returned exit 0 at +2.569 s ("Successfully switched over to patroni-0");
  - +2.592 s: `patroni-0` leader, `patroni-2` stopped; +4.545 s: `patroni-2` streaming, so complete;
  - after: `patroni-0` leader on timeline 2, `patroni-1` streaming lag 0, `patroni-2` streaming (timeline 1, lag 1992 at that moment);
  - elapsed times from the monotonic clock, wall times for alignment only.
- **Rows:** 15,000, `seq` 0..14999 contiguous, equal to the manifest. Validation errors 0.
- **Rate:** 50.0/s, transfer share 0.7021. **Lag:** p50 1.087 ms, p99 2.467 ms, max 6.743 ms. Null `sent_mono_ns` 0. In flight max 3. PoolTimeout 0. Unexpected exceptions 0.
- **Outcomes:**
  - transfers: 10,412 ack, 119 `server_error` (HTTP 503: `DB_UNAVAILABLE` 1, then `UPSTREAM_UNAVAILABLE` 118), no timeout, no `conn_error`;
  - reads: 4,435 ack, 34 `server_error` (HTTP 503, all `DB_UNAVAILABLE`).
- **Pattern, in send order** (counted from `acks.jsonl` by the driver, and checked again by grouping consecutive outcomes):
  - transfers: 4,274 ack, then 119 non-ack, then 6,138 ack to the end. Three blocks, nothing interleaved;
  - reads: 1,774 ack, then 34 non-ack, then 2,661 ack to the end. Three blocks, nothing interleaved.
  - No non-ack transfer appears after acks resumed, so there are no rows to report under the user's rule for exit check 2.
- **Times** (`t_s` = run's monotonic clock since its start; wall `at` for alignment):

| | transfers | reads |
|---|---|---|
| last ack before | seq 6046, 120.921 s (11:11:09.781Z) | seq 6047, 120.941 s (11:11:09.802Z) |
| first non-ack | seq 6048, 120.962 s, `DB_UNAVAILABLE` (11:11:09.823Z) | seq 6049, 120.981 s, `DB_UNAVAILABLE` (11:11:09.841Z) |
| last non-ack | seq 6198, 123.961 s, `UPSTREAM_UNAVAILABLE` (11:11:12.821Z) | seq 6200, 124.001 s, `DB_UNAVAILABLE` (11:11:12.861Z) |
| first ack after | seq 6201, 124.021 s (11:11:12.882Z) | seq 6203, 124.061 s (11:11:12.921Z) |
| longest gap between acks | 3.101 s (seq 6046 to 6201) | 3.119 s (seq 6047 to 6203) |

- The first non-ack came 0.73 s after `switchover.sh` issued the command and acks resumed 3.79 s after it (by wall time, which no clock step crossed: the nearest steps were at 11:10:58.6 and 11:11:28.7).
- **Services' pods:** same UIDs and 0 restarts before and after. Patroni pods also kept 0 restarts (C4 snapshot).
- The report's own "exit check 1" block prints FAIL on "every outcome ack" for this run. Exit check 1 applies only to the steady run, and the driver prints verdicts 2, 3 and 5 for switchover mode, as designed in Phase B.

```
exit check 2: PASS  switchover.sh exit 0; transfers acked before 4274, non-ack 119 (codes {"DB_UNAVAILABLE":1,"UPSTREAM_UNAVAILABLE":118}), acked after 6138; first non-ack 120.962 s, last non-ack 123.961 s, first ack after 124.021 s, longest ack gap 3.101 s; reads non-ack 34; service pods unchanged true
exit check 3: PASS  end_reason completed, rows 15000 vs manifest 15000, validation errors 0
exit check 5: PASS  clockwatch steps 10; step inside the run: yes (largest jump 61.79 ms, offset change 541.76 ms)
services' pods unchanged: true
```

### C4 second bootstrap run (`20261108-191639-p4s5-c4-check6-bootstrap-again.txt`)

- A state snapshot before and after: Helm revisions, every pod's UID, restart count and node in `data`, `wallet`, `monitoring` and `experiment`, every PVC's UID, volume and resourceVersion, the Secrets' and namespaces' resourceVersions, and the `db-init` Job UID.
- `bootstrap-local.sh` exit 0. Every release printed "already deployed; skipping", `loadgen` included.
- `diff` of the two snapshots: **no difference**. All five releases at revision 1, every restart count 0.

### C4 render guards (`20261108-191700-p4s5-c4-check7-render-guards.txt`)

| Case | Result |
|---|---|
| `-n default` with `values-local.yaml` | exit 1, "loadgen must be installed into namespace 'experiment' (got 'default')" |
| `-n wallet` with `values-local.yaml` | exit 1, the same message with 'wallet' |
| `-n experiment`, `values.yaml` only (empty digest) | exit 1, "loadgen.image.digest must be sha256: followed by 64 hex characters (got '')" |
| `-n experiment`, `--set loadgen.image.digest=` | exit 1, the same, got '' |
| `-n experiment`, `--set loadgen.image.digest=sha256:abc` | exit 1, the same, got 'sha256:abc' |
| control: `-n experiment` with `values-local.yaml` | exit 0, 2 objects |

## 4. Results against the brief's exit check (Section 7)

| Exit check | Result | Evidence |
|---|---|---|
| 1 Rate and lag (10-minute steady run) | pass | `20261108-105418-p4s5-loadgen-steady.{txt,report.txt,report.json}`, `runs/r-20261108T105421Z-926c/` |
| 2 Switchover under load (5-minute run) | pass | `20261108-110905-p4s5-loadgen-switchover.{txt,switchover.txt,report.txt}`, `runs/r-20261108T110908Z-8b20/` |
| 3 Copy-out (both runs) | pass | both run folders; both `end_reason: completed`, rows match, 0 validation errors |
| 4 Steady-state guard | pass | `20261108-105418-p4s5-loadgen-steady.steady.txt` |
| 5 Clock (both runs) | pass | `….clock.txt` of both runs and the report's clock lines (Section 7 below) |
| 6 Bootstrap rerun | pass | `20261108-191639-p4s5-c4-check6-bootstrap-again.txt` |
| 7 Render guards | pass | `20261108-191700-p4s5-c4-check7-render-guards.txt` |
| C1 first `db-init` log | saved | `20261108-185408-p4s5-c1-db-init-first.txt` |

Evidence under `docs/evidence/` is git-ignored, as in earlier steps.

## 5. Choices the brief did not fix

1. **The C4 state snapshot** covers the brief's list (revisions, pod UIDs, restarts, the PVC) plus what step 4's bootstrap check compared (pod nodes, Secret and namespace resourceVersions, the `db-init` Job UID), and every PVC's resourceVersion.
2. **The render guard cases** add `-n wallet`, an empty digest set by override, and a short digest to the brief's two cases, with a passing control render.

## 6. Deviations from this brief

1. **C1 did not run `kind delete cluster --name fyp`.** The user gave the go-ahead, but after the PC restart `kind get clusters` listed none, so the bootstrap created the cluster from nothing. The result is the same from-scratch cluster.

## 7. Findings that may affect the register or later steps

1. **Clock steps, both runs (reported only).** The host clock now steps forward +0.050 to +0.063 s every 30 to 60 s, against +0.11 to +0.14 s every 30 s on 5 Nov. Steady run: 10 steps inside the run, wall-minus-monotonic offset changed +942.2 ms, largest jump between consecutive sends 62.3 ms at 545.1 s, matching clockwatch's step at that moment. Switchover run: 7 steps inside the run, offset change +541.8 ms, largest jump 61.8 ms at 19.5 s. No step fell inside the outage window. All intervals in this report use the monotonic clock.
2. **The two services name the same outage differently.** The Account Service returned `DB_UNAVAILABLE` for all 34 failed reads. The Transaction Service returned `DB_UNAVAILABLE` for its first failure and `UPSTREAM_UNAVAILABLE` for the other 118. All were fast HTTP 503s (in flight never passed 3), with no timeout and no `conn_error`. Which code maps to which failure path is for the analysis step to read from the application; nothing here depends on it.
3. **The unavailable window was about 3.1 s** for both transfers and reads (longest ack gap 3.101 s and 3.119 s), inside the 4.5 s that `switchover.sh` took to see the old leader streaming. A single kind run, not a measurement.
4. **The first 10 s carry the highest lag** (steady run: p99 4.6 ms in the first window, 2.3 to 2.6 ms after), as noted in Phase B. With 600 s it does not move the overall p99. In flight peaked at 7, against 21 in Phase B's smoke run.
5. **`patroni-2` rejoined on timeline 1 with lag 1992** at the moment `switchover.sh` saw it streaming; `patroni-1` was already on timeline 2. It catches up after. The driver's completion rule (candidate leader, old leader streaming) does not wait for the timeline, which is the rule the brief gives.

## 8. What the user must do next

1. Step 5 is done: all seven exit checks pass. You can book meeting 2 (D148).
2. Phase C is pushed with this commit and the tag `p4-s5-loadgen` (you allowed pushing for this phase). Nothing under `infra/loadgen/**` changed, so no image workflow runs.
3. The cluster is left running with `patroni-0` as leader.
