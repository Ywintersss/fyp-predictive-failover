# P4-S1 Phase C checkpoint: routing exit checks

Written 2026-10-30. Branch `main`, local only. The tag `p4-s1-routing` is created after approval. Times below are UTC (local time is UTC+8).

## 1. Summary

- **Fresh cluster:** at your instruction (item 3), I ran `kind delete cluster --name fyp` and then a full `bootstrap-local.sh` (exit 0). All three releases are at revision 1, including `db-routing`. Every check below ran on that cluster.
- **New script:** `infra/scripts/routing-check.sh` checks routing from inside the cluster (psql in a Patroni pod). It has the brief's four modes plus `stats` and your `steady` rule.
- **All seven brief checks pass:**
  - guards
  - `write`
  - `read`
  - PgBouncer: config, plus a login refused by PostgreSQL
  - switchover (approved)
  - 10-minute steady state
  - bootstrap rerun idempotency
- **One script bug:** the first `steady` run hit an awk bug and printed FAIL, even though its tables showed no change. I fixed it, tested the verdict offline and re-ran the full 600 s window, which passed (§6).

## 2. Files

| Commit | File | Purpose |
|---|---|---|
| `3065d21` | `infra/scripts/routing-check.sh` | Modes `write`, `read`, `watch [s]`, `pgbouncer`, `stats`, `steady [s]`. Kubeconfig rule 2. Passwords reach the pod only on stdin |
| this commit | `docs/implementation-notes.md` | Phase C entry, including the `rollout restart` rule (item 6) |
| this commit | `docs/checkpoints/p4-s1-c.md` | This report |

Evidence (git-ignored, under `docs/evidence/`):
- `20261030-170941-p4s1-c-fresh-bootstrap.txt`: the fresh bootstrap.
- `20261030-171255-bootstrap.txt`: its gate snapshot.
- `20261030-171317-p4s1-c-checks.txt`: guards, `write`, `read`, `stats`, `pgbouncer`.
- `20261030-171446-p4s1-c-switchover.txt`
- `20261030-171605-p4s1-c-steady-run1-awk-bug.txt`: the failed run, kept.
- `20261030-172632-p4s1-c-steady.txt`: the passing run.
- `20261030-173700-p4s1-c-idempotency.txt`, plus the gate snapshot from the second bootstrap run.

No evidence file contains a 48-hex string (checked with grep).

## 3. Objects explained

Phase C adds no Kubernetes objects. The script reads these:

| Object | One line | AWS comparison | Verify |
|---|---|---|---|
| HAProxy stats CSV (`/stats;csv`) | One row per server, with status, `chkfail` (failed checks while UP), `chkdown` (UP→DOWN transitions) and `lastchg` (seconds since the last state change) | Target health in an ELB target group | `infra/scripts/routing-check.sh stats` |
| Pod proxy (`kubectl get --raw /api/v1/namespaces/data/pods/<pod>:8404/proxy/...`) | The API server forwards an HTTP request to a pod port, so no port-forward is needed | Session Manager port forwarding | the `stats` mode uses it |
| PgBouncer admin console (database `pgbouncer`) | A pseudo-database answering `SHOW ...`. `pgbouncer_stats` can only read | RDS Proxy's CloudWatch metrics, interactive | `routing-check.sh pgbouncer` |
| `kubectl exec -i` with stdin | Streams local stdin into a process in the pod. This is how the pgpass lines reach psql without ever being arguments | SSM Run Command with a parameter from Secrets Manager | `routing-check.sh write` |

## 4. Evidence

### 4.1 Fresh bootstrap (item 3)

```
==> 2/10  secret/patroni-credentials created
==> 3/10  data-layer     STATUS: deployed  REVISION: 1
==> 6/10  observability  STATUS: deployed  REVISION: 1
==> 7/10  namespace/experiment created
==> 8/10  namespace/wallet created; owner/writer/reader/stats: generated
          Secret data/pgbouncer-auth: created.  Secret wallet/wallet-db-credentials: created.
==> 9/10  db-routing     STATUS: deployed  REVISION: 1
          deployment "haproxy" / "pgbouncer" successfully rolled out
exit=0   (09:09:41Z → 09:12:56Z)

$ helm list -A
data-layer     data        1  deployed  data-layer-0.1.0     17-4.1.5
db-routing     data        1  deployed  db-routing-0.1.0     haproxy-3.4.7_pgbouncer-1.26.1
observability  monitoring  1  deployed  observability-0.1.0  prom-3.13.2_graf-13.2.4
```

HAProxy and PgBouncer run on `fyp-control-plane`. Patroni pods: `patroni-0` (fyp-worker3), `patroni-1` (fyp-worker2), `patroni-2` (fyp-worker), with leader `patroni-2`.

### 4.2 Guards (check 1)

```
-n default                                  → db-routing must be installed into namespace 'data' (got 'default') ...
--set haproxy.image.digest=3.4.7            → haproxy.image.digest must be sha256: followed by 64 hex characters (got '3.4.7') ...
--set pgbouncer.image.digest=1.26.1-d421fb6 → pgbouncer.image.digest must be sha256: ... (got '1.26.1-d421fb6') ...
no values-local (placeholder digest)        → haproxy.image.digest must be sha256: ... (got '') ...
-n data -f values-local.yaml                → renders: ok
```

### 4.3 `write` and `read` (checks 2 and 3)

```
patronictl list: patroni-2 Leader running; patroni-0, patroni-1 Replica streaming (TL 1)

write: haproxy.data.svc.cluster.local:5000 as postgres
patroni-2  (10.244.1.5)  in_recovery=f

read: 10 separate connections to :5001
 1 patroni-0 t   2 patroni-1 t   3 patroni-0 t   4 patroni-1 t   5 patroni-0 t
 6 patroni-1 t   7 patroni-0 t   8 patroni-1 t   9 patroni-0 t  10 patroni-1 t
per pod:  5 patroni-0 in_recovery=t   5 patroni-1 in_recovery=t
```

### 4.4 PgBouncer (check 4, item 5)

```
SHOW CONFIG (key, value, default):
 pool_mode               transaction    session
 server_login_retry      1              15
 query_wait_timeout      2              120
 server_connect_timeout  2              15
 auth_type               scram-sha-256  md5
 auth_file               /etc/pgbouncer-auth/userlist.txt
 max_client_conn 200 · default_pool_size 10 · listen_port 6432 · unix_socket_dir (empty)
 server_check_delay      30             30
 server_check_query      <empty>        <empty>
 server_idle_timeout     600            600
 server_lifetime         3600           3600
 server_reset_query      DISCARD ALL    DISCARD ALL

SHOW DATABASES:
 wallet_ro | haproxy.data.svc.cluster.local | 5001 | wallet | pool_size 10
 wallet_rw | haproxy.data.svc.cluster.local | 5000 | wallet | pool_size 10

Login as wallet_writer on wallet_rw:
 psql: error: ... port 6432 failed: FATAL:  password authentication failed for user "wallet_writer"
PgBouncer log:
 wallet_rw/wallet_writer@10.96.108.198:5000 new connection to server
 WARNING server login failed: FATAL password authentication failed for user "wallet_writer"
PostgreSQL log on the leader patroni-2:
 FATAL:  password authentication failed for user "wallet_writer"
 DETAIL:  Role "wallet_writer" does not exist.
```

PgBouncer accepted the client's SCRAM login, because the password matched `userlist.txt`, and then opened a server connection through HAProxy :5000. PostgreSQL refused that login because the role does not exist. This is an authentication failure from PostgreSQL, not a PgBouncer configuration error. It is expected until db-init (step 3/4) creates the role.

`userlist.txt` format (values never printed): 3 lines, `wallet_writer`, `wallet_reader` and `pgbouncer_stats`, each a **plaintext** 48-character password. There are no SCRAM verifiers and no md5 hashes.

### 4.5 Patroni Service and readiness probe (item 4, read-only)

```
NAME      CLUSTERIP  PUBLISH_NOT_READY  PORTS
patroni   None       true               5432,8008
etcd      None       true               2379,2380,2381

patroni StatefulSet (serviceName=patroni) readinessProbe:
 httpGet /readiness on port patroni-api (8008), initialDelaySeconds 5, periodSeconds 10,
 timeoutSeconds 5, failureThreshold 3, successThreshold 1
```

The `patroni` Service is headless with `publishNotReadyAddresses: true`. So `patroni-N.patroni.data.svc.cluster.local` resolves even while a pod is not Ready, and HAProxy's server list never depends on Kubernetes readiness. Only HAProxy's own `/primary` and `/replica` checks decide routing.

### 4.6 Switchover `patroni-2` → `patroni-0` (check 5, approved)

`kubectl -n data exec patroni-1 -c patroni -- patronictl switchover --leader patroni-2 --candidate patroni-0 --force` (flags checked with `--help`: `--leader/--primary`, `--candidate`, `--force`). `watch` ran from `patroni-1`.

```
switchover issued at 09:14:46.019
2026-10-30 09:14:48.60703 Successfully switched over to "patroni-0"
switchover returned at 09:14:48.653 exit=0

watch (one query per second on :5000):
09:14:44.798  patroni-2  (10.244.1.5)  in_recovery=f
09:14:45.832  patroni-2  (10.244.1.5)  in_recovery=f
09:14:46.861  psql: error: connection to server at "haproxy.data.svc.cluster.local" (10.96.108.198), port 5000 failed: timeout expired
09:14:49.891  patroni-0  (10.244.3.4)  in_recovery=f
09:14:50.921  patroni-0  (10.244.3.4)  in_recovery=f
  ... patroni-0 f every second to 09:15:45

HAProxy log (unprefixed stream, kubelet timestamps):
09:14:48.353942  Health check for server patroni_primary/patroni-0 succeeded ... status: 2/2 UP.
09:14:48.353977  Server patroni_primary/patroni-0 is UP. 2 active and 0 backup servers online.
09:14:48.651288  Health check for server patroni_primary/patroni-2 failed, reason: Layer7 wrong status, code: 503 ... status: 1/2 UP.
09:14:48.875172  Health check for server patroni_replicas/patroni-0 failed ... 503 ... status: 1/2 UP.
09:14:49.652799  Health check for server patroni_primary/patroni-2 failed ... 503 ... status: 0/1 DOWN.
09:14:49.652853  Server patroni_primary/patroni-2 is DOWN. 1 active and 0 backup servers left. 0 sessions active ...
09:14:49.878401  Server patroni_replicas/patroni-0 is DOWN.
09:14:51.155702  Server patroni_replicas/patroni-2 is UP.
```

**Overlap in `patroni_primary` (your item 2):**
- New leader `patroni-0` UP: **09:14:48.354**.
- Old leader `patroni-2` DOWN: **09:14:49.653**.
- Both were UP for **≈ 1.30 s**. That is `rise 1` for the new leader, against `fall 2` × `inter 1s` for the old one, starting at its first 503.

One write attempt failed: the attempt that started at 09:14:46.861 hit psql's 2 s `PGCONNECT_TIMEOUT`. The first write after it, at 09:14:49.891, landed on `patroni-0` with `f`. These are kind timings, reported but not interpreted.

After the switchover (TL 2):

```
write: patroni-0 (10.244.3.4) in_recovery=f
read:  5 patroni-1 t, 5 patroni-2 t
```

### 4.7 Steady state, 10 idle minutes (check 6, your rule)

```
steady: HAProxy pod haproxy-6bd4f97d56-wschp; window 600 s from 2026-10-30T09:26:32Z
-- end 2026-10-30T09:36:33Z
BACKEND           SERVER     STATUS  CHKFAIL  CHKDOWN  LASTCHG_S  CHECK
patroni_primary   patroni-0  UP      1        1        1303       L7OK
patroni_primary   patroni-1  DOWN    1        1        1422       L7STS
patroni_primary   patroni-2  DOWN    2        1        1302       L7STS
patroni_replicas  patroni-0  DOWN    2        1        1302       L7STS
patroni_replicas  patroni-1  UP      0        0        1423       L7OK
patroni_replicas  patroni-2  UP      1        1        1301       L7OK
-- verdict per server
  all six: ok (lastchg >= 600, chkdown and status unchanged, no MAINT)
HAProxy log lines in the window (unprefixed): 0
DNS or maintenance log lines: 0
RESULT: PASS
```

- **Health-check state changes in the window: 0.**
- **Single failed checks below `fall`: 0** (chkfail identical at start and end on all six servers).
- The start-of-window chkfail and chkdown values come from the initial start-up and the switchover, all more than 600 s before the end.

### 4.8 Idempotency (check 7)

```
==> 1/10  Cluster 'fyp' already exists; skipping create.
==> 2/10  Secret data/patroni-credentials already exists, left unchanged.
==> 3/10  Release data-layer already installed; skipping (never upgraded here, D83).
==> 5/10  Secret monitoring/grafana-admin already exists; leaving it unchanged.
==> 6/10  Release observability already installed; skipping
==> 7/10  namespace/experiment unchanged
==> 8/10  owner/writer/reader/stats: reused; both Secrets unchanged.
          Nothing missing; no write made to the API server.
==> 9/10  Release db-routing already installed; skipping
exit=0

kubectl get pods -n data, before and after: identical names, ages (24m/26m) and 0 restarts.
Pod UIDs (all namespaces), restart counts, Secret resourceVersions
(pgbouncer-auth 1251, wallet-db-credentials 1252, grafana-admin 1054, patroni-credentials)
and Helm revisions (all 1): diff empty.
```

### 4.9 shellcheck

`shellcheck infra/scripts/routing-check.sh`: clean.

## 5. Choices this brief did not fix

1. **Extra modes `stats` and `steady [s]`.** You asked for the steady logic in the script. `stats` prints the same table once and was used around the switchover.
2. **DNS changes are detected from the log.** The stats CSV `addr` column is empty: HAProxy fills it only with `stats show-legends`, and adding that would restart HAProxy (revision 2). So `steady` also fails on any unprefixed log line matching `changed its IP|resolution|DNS|maintenance`. A resolution failure would also show as status `MAINT (resolution)`, which fails the CSV rule.
3. **`chkfail` increases are reported as notes, not failures.** Your rule names `lastchg` and `chkdown`. The brief asks for single failed checks to be reported. None occurred.
4. **Passwords reach the pod on stdin, into a mode-0600 pgpass file there**, removed on exit. The other allowed route, a temp file in the pod, is the same file written from stdin. Nothing is stored locally.
5. **`watch` ends on its own after 300 s by default**, because a non-TTY `kubectl exec` that is interrupted can leave the remote loop running.
6. **`watch` ran from `patroni-1`** (`PSQL_POD`), not from either pod involved in the switchover.

## 6. Deviations from this brief

1. **`kind delete cluster --name fyp`** ran at your explicit instruction (Phase C item 3). This overrides the brief's rule 3 for this one action. It deleted the old cluster's PVCs and Secrets along with it. New Secrets were generated by the bootstrap.
2. **The first `steady` run failed on a script bug,** not on the cluster. gawk refuses `continue` outside a loop, so the verdict step errored and the script printed `RESULT: FAIL`. Its tables show no change.
   - **Fix:** `continue` became `next`. Offline, the real tables pass, and synthetic changes (chkdown, a missing server, MAINT) fail.
   - **Re-run:** the full 600 s window passed. The failed run is kept in evidence.

## 7. Open questions for you

1. **The failed write during the switchover was a 2 s connect timeout, not an immediate error.** It started at 09:14:46.861, while `patroni-2` was still UP in `patroni_primary` and demoting. I'm reporting it, not drawing a conclusion. Whether the services' 2 s connect timeout is what bounds this case is for the measurement steps.
2. **PgBouncer's server-side defaults are live:** `server_lifetime 3600`, `server_idle_timeout 600`, `server_check_delay 30` and an empty `server_check_query`. You asked for no changes. Should any of them go into the decision register before step 3?
3. Shall I put the tag `p4-s1-routing` on this report's commit once you approve?

## 8. Next manual steps

1. Review commits `3065d21` and the report commit, then push `main` yourself.
2. Approve, and I'll create the tag `p4-s1-routing`.
3. Any future change to Secret `data/pgbouncer-auth` must be followed by `kubectl -n data rollout restart deploy/pgbouncer` (implementation notes, item 6).

## 9. Phase C2

Written 2026-10-30, after you accepted the Phase C checks. You approved two `db-routing` changes and three switchovers (steps 2, 7 and 8) in the same message. All times are UTC.

### 9.1 Summary

- **Before any change:** the revision-1 HAProxy had made **3 hidden connect retries** (`wretr 3`) to `patroni_primary/patroni-2` during the Phase C switchover. That is the default `retries 3`. The Phase B config comment claimed the default was safe; it was not, and this broke rule 8 / D22 (see the correction in the implementation notes).
- **Reproduced on revision 1:** a held read session through :5001 survived the promotion of its replica and went on answering from the new primary with `f`.
- **Changes:** `retries 0` in `defaults`, which covers both backends, and `on-marked-down shutdown-sessions` on `patroni_replicas`. Applied with `helm upgrade db-routing` (revision 2). Only the HAProxy pod rolled; `data-layer` is untouched.
- **On revision 2:**
  - The held session is closed by HAProxy about 1 s after the promotion.
  - A write-port switchover gives 3 fast errors (22 to 38 ms), with no 2 s timeouts.
  - `wretr` is 0 on every server.
- **PgBouncer:** `server_check_query <empty>` means an empty query is sent as the check. The check is not disabled.

### 9.2 Files

| Commit | File | Purpose |
|---|---|---|
| `1ad3797` | `infra/charts/db-routing/files/haproxy.cfg` | `retries 0` with the D22 comment, and `on-marked-down shutdown-sessions` on `patroni_replicas` |
| `689347c` | `infra/scripts/routing-check.sh` | `awk 'NR == 1'` instead of `head -n 1` under `pipefail`. The HAProxy pod must be Running (§9.6) |
| `21cbf91` | `infra/scripts/routing-check.sh` | `watch` prints each attempt's duration in ms |
| this commit | `docs/checkpoints/p4-s1-c.md`, `docs/implementation-notes.md` | This section, plus the notes entry with its Phase B correction |

Evidence, under `docs/evidence/`:
- `20261030-175404-p4s1-c2-step1-counters.txt` (the step 1 file; its name is the time it was written)
- `20261030-175448-p4s1-c2-step2-held-rev1.txt`
- `20261030-1755*-p4s1-c2-step6-rev2.txt`
- `20261030-175658-p4s1-c2-step7-held-rev2.txt`
- `20261030-175755-p4s1-c2-step8-9-switchover-rev2.txt`
- `20261030-180000-p4s1-c2-step11-server-check-query.txt`

### 9.3 Before the change (steps 1 and 2, revision 1)

**Step 1.** Counters from pod `haproxy-6bd4f97d56-wschp`, read-only. That pod had lived through the Phase C switchover `patroni-2` → `patroni-0`.

```
pxname            svname     status  wretr  wredis  econ  eresp  cli_abrt  srv_abrt
patroni_primary   patroni-0  UP      0      0       0     0      0         0
patroni_primary   patroni-1  DOWN    0      0       0     0      0         0
patroni_primary   patroni-2  DOWN    3      0       0     1      0         1
patroni_replicas  patroni-0  DOWN    0      0       0     0      0         0
patroni_replicas  patroni-1  UP      0      0       0     0      0         0
patroni_replicas  patroni-2  UP      0      0       0     0      0         0

$ grep -n -E "retries|redispatch" infra/charts/db-routing/files/haproxy.cfg
39:    # Rule 8, no retries on the write path: `retries` stays at its default and
40:    # `option redispatch` is deliberately absent, so a failed connect to the
48:    resolve_retries 3          (DNS resolver setting, not a connection retry)
```

There was no `retries` line and no `option redispatch`. So the default `retries 3` applied, and HAProxy retried the connect to the old leader 3 times. This is the most likely reason the single failed write in §4.6 took the whole 2 s `PGCONNECT_TIMEOUT` (Phase C open question 1).

**Step 2.** One psql session as `postgres` through `haproxy:5001`, held open. It was run from `patroni-0`, the leader. HAProxy placed it on `patroni-1`, so I switched over `patroni-0` → `patroni-1`.

```
09:54:48.754  09:54:48.751 10.244.2.5 t 475         <- held session on patroni-1, replica (backend pid 475)
switchover issued 09:54:48.987, "Successfully switched over to patroni-1" 09:54:51.521
09:54:51.586  09:54:51.585 10.244.2.5 f 475         <- SAME session (pid 475), now the primary
  ... every 0.25 s, f, pid 475, until the script stopped sending at 09:55:02.897
09:55:03.150  psql exit 0

HAProxy:
09:54:52.782 Server patroni_replicas/patroni-1 is DOWN. 1 active and 0 backup servers left. 1 sessions active, ...
```

Your expectation is confirmed. HAProxy marked the server DOWN in `patroni_replicas` but left the one active session open. The read session kept answering from the new primary with `f` for more than 11 s, until the client closed it.

### 9.4 The changes (steps 3 to 5)

`files/haproxy.cfg`, `defaults` section:

```
    # D22 forbids hidden retries: a failed connect must reach the client as
    # an error, not be retried inside HAProxy. The default is `retries 3`
    # (seen as wretr 3 during a switchover), so it is set to 0 here, for both
    # backends. `option redispatch` is deliberately absent, so a connection is
    # never quietly re-sent to another server either.
    retries 0
```

In `backend patroni_replicas`:

```
    default-server check port 8008 inter 1s fall 2 rise 1 on-marked-down shutdown-sessions resolvers k8s resolve-prefer ipv4 init-addr last,libc,none
```

**Checks before the upgrade:**
- `helm lint` passed. kubeconform found 6 of 6 valid.
- The rendered `haproxy.cfg` is byte-identical to `files/haproxy.cfg`.
- `haproxy -c` in the pinned image exits 0. Its only NOTICEs say the Patroni names cannot be resolved outside the cluster, which `init-addr none` allows.
- `helm template` against `helm get manifest` (revision 1) differs only in those two config hunks and the `checksum/haproxy-config` annotation.

**Upgrade:**

```
$ helm upgrade db-routing infra/charts/db-routing -n data -f infra/charts/db-routing/values-local.yaml --wait --timeout 300s
STATUS: deployed   REVISION: 2
helm list -A: data-layer 1, db-routing 2, observability 1
```

Only HAProxy rolled: `haproxy-6bd4f97d56-wschp` was replaced by `haproxy-54957d658b-t8zb5` (10.244.0.10, `fyp-control-plane`). PgBouncer, Patroni and etcd kept their pods (0 restarts).

### 9.5 Re-checks on revision 2

**Step 6:** with `patroni-1` as leader (left by step 2):

```
write: patroni-1 (10.244.2.5) in_recovery=f
read:  5 patroni-0 t, 5 patroni-2 t
stats: patroni_primary   patroni-1 UP, patroni-0/2 DOWN
       patroni_replicas  patroni-0/2 UP, patroni-1 DOWN
```

**Step 7:** the held read session. It landed on `patroni-0`, so I switched over `patroni-1` → `patroni-0`. Queries went on the same session every 0.25 s from the moment the switchover was issued.

```
09:56:58.336  10.244.3.4 t 622      <- held session on patroni-0, replica (pid 622)
switchover issued 09:56:58.561; "Successfully switched over" 09:57:01.166; returned 09:57:01.202
09:57:00.650  10.244.3.4 t 622
09:57:00.902  10.244.3.4 f 622      <- promoted; same session now on the primary
09:57:01.153  ... f 622
09:57:01.404  ... f 622
09:57:01.655  ... f 622
09:57:01.907  server closed the connection unexpectedly
              	This probably means the server terminated abnormally
              	before or while processing the request.
09:57:01.910  connection to server was lost
09:57:01.912  psql exit 2

HAProxy:
09:57:00.796 Health check for server patroni_replicas/patroni-0 failed, ... 503 ... status: 1/2 UP.
09:57:01.798 Server patroni_replicas/patroni-0 is DOWN. 1 active and 0 backup servers left. 1 sessions active, ...
```

HAProxy closed the session when it marked `patroni-0` DOWN at 09:57:01.798. The error reached the client at 09:57:01.907, on the next query after the close. That is:
- **0.71 s** after `patronictl` returned,
- **1.0 s** after the session first answered `f`,
- **3.35 s** after the switchover command was issued.

Between 09:57:00.902 and 09:57:01.655, four queries on the held read session answered from the new primary with `f`. That is the `fall 2` × `inter 1s` detection window and cannot be shorter with these check values.

**Step 8:** one switchover, `patroni-0` → `patroni-2`, with `watch` on :5000 running from `patroni-1`. Columns: attempt start, duration (connect + query), result.

```
switchover issued 09:57:55.952; "Successfully switched over to patroni-2" 09:57:58.590; returned 09:57:58.627
09:57:55.655   29ms  patroni-0 (10.244.3.4) in_recovery=f
09:57:56.687   38ms  FATAL:  terminating connection due to administrator command
                     server closed the connection unexpectedly ... connection to server was lost
09:57:57.728   22ms  psql: error: connection to server at "haproxy.data.svc.cluster.local" (10.96.108.198),
                     port 5000 failed: server closed the connection unexpectedly ...
09:57:58.753   25ms  psql: error: connection to server at "haproxy.data.svc.cluster.local" (10.96.108.198),
                     port 5000 failed: server closed the connection unexpectedly ...
09:57:59.781   29ms  patroni-2 (10.244.1.5) in_recovery=f
  ... patroni-2 f, 26 to 34 ms each, to 09:58:25

HAProxy:
09:57:58.546 Health check for server patroni_primary/patroni-0 failed ... status: 1/2 UP.
09:57:58.872 Server patroni_primary/patroni-2 is UP.
09:57:59.547 Server patroni_primary/patroni-0 is DOWN. ... 0 sessions active
```

| Attempt | Duration | Error | What it was |
|---|---|---|---|
| 09:57:56.687 | 38 ms | `FATAL: terminating connection due to administrator command` | Connected to `patroni-0` while PostgreSQL was shutting down for the demotion. The FATAL is PostgreSQL's own |
| 09:57:57.728 | 22 ms | `server closed the connection unexpectedly` at connect | HAProxy accepted, then its connect to `patroni-0` (PostgreSQL stopped) failed with no retry, so HAProxy closed the client connection |
| 09:57:58.753 | 25 ms | same | same. `patroni-0` was still UP in `patroni_primary` until 09:57:59.547 |

All three are fast errors and none is a 2 s timeout, as you expected.
- **Overlap in `patroni_primary`:** `patroni-2` UP at 09:57:58.872, `patroni-0` DOWN at 09:57:59.547, so **≈ 0.68 s**.
- **Write gap:** last good write on `patroni-0` at 09:57:55.655 (attempt start), first on `patroni-2` at 09:57:59.781. These are kind timings, not measurements.

**Step 9:** counters on `haproxy-54957d658b-t8zb5` after both revision-2 switchovers:

```
pxname            svname     status  wretr  wredis  econ  eresp  cli_abrt  srv_abrt
patroni_primary   patroni-0  DOWN    0      0       2     1      0         1
patroni_primary   patroni-1  DOWN    0      0       0     0      0         0
patroni_primary   patroni-2  UP      0      0       0     0      0         0
patroni_primary   BACKEND    UP      0      0       2     1      0         1
patroni_replicas  patroni-0  UP      0      0       0     0      0         0
patroni_replicas  patroni-1  UP      0      0       0     0      0         0
patroni_replicas  patroni-2  DOWN    0      0       0     0      0         0
patroni_replicas  BACKEND    UP      0      0       0     0      0         0
```

**`wretr` is 0 on all six servers and both backends,** and `wredis` is 0. `econ 2` on `patroni_primary/patroni-0` is the two connect failures in the table above, each reported once and never retried.

After step 8: `patroni-2` is leader (TL 5). `write` returns `patroni-2 f`, and `read` gives 5 `patroni-0 t` and 5 `patroni-1 t`.

**Step 10:** no 10-minute steady-state rerun, as instructed.

### 9.6 Step 11: `server_check_query <empty>`

The image has no PgBouncer docs, because its dpkg path excludes strip `/usr/share/doc` and `/usr/share/man`. So I downloaded the exact package, `pgbouncer_1.26.1-1.pgdg13+1_amd64.deb`, with `apt-get download` inside a throwaway `--user 0` run of the pinned image, and read its `pgbouncer(5)` man page:

```
server_check_query
  Simple do-nothing query to check if the server connection is alive.
  If an empty string, then sanity checking is disabled.
  If <empty> then send empty query as sanity check.
  Default: <empty>
server_check_delay
  How long to keep released connections available for immediate re-use,
  without running server_check_query on it. If 0 then the check is always run.
  Default: 30.0
```

`SHOW CONFIG` shows `server_check_query | <empty> | <empty>`, the literal default for both the value and the default. In the same output, settings that really are empty strings (`auth_dbname`, and `unix_socket_dir`, which we set to empty) show as blank. So:
- **PgBouncer sends an empty query as the sanity check.** The check is not disabled.
- It runs on a server connection taken from the pool after more than 30 s idle (`server_check_delay 30`).

No change was made.

### 9.7 Also found, and deviations

1. **`routing-check.sh read` once exited silently** during step 6, right after the HAProxy rollout. It printed its header and nothing else, not even "psql runs in pod". The next run, and six more runs in the same construct, all worked.
   - The silent exit narrows it to `runner_pod`. My probable cause is `kubectl … | head -n 1` under `set -o pipefail`: if `head` exits first, kubectl dies of SIGPIPE, and `set -e` stops the script without a message. **Not reproduced, so not proven.**
   - Fixed in `689347c`: `awk 'NR == 1'` reads all of its input. `haproxy_pod` also now selects only Running pods, because during a rollout the old, Completed pod could be picked first.
   - The failed run and the rerun are both in the step 6 evidence file.
2. **`watch` now prints each attempt's duration** (`21cbf91`), which step 8 needed. This is a small change to the Phase C script.
3. **Rule 8 / D22 was broken from Phase B until revision 2.** The Phase B config relied on the default `retries`, which is 3. It is now explicitly 0. The implementation notes carry a correction entry for the Phase B record. No other deviations.

### 9.8 Open questions

1. **Held read sessions after a promotion:** with `shutdown-sessions` on the read backend, a read session on a promoted replica still answers from the new primary for up to about 1 s (`fall 2` × `inter 1s`) before HAProxy closes it (§9.5, step 7). Is that acceptable for the experiment's read path, or should it be recorded in the decision register?
2. **The Phase C open question 1 (the 2 s connect timeout)** now has a probable cause: `retries 3` (§9.3). Revision 2 shows fast errors instead. I'm closing it unless you want it kept.

The tag `p4-s1-routing` goes on the commit that adds this section, as you instructed.
