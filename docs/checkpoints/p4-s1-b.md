# P4-S1 Phase B checkpoint: the `db-routing` chart

Written 2026-10-30. Branch `main`, local only. The tag `p4-s1-b-chart` is created after approval.

## 1. Summary

The `db-routing` chart is written, statically checked and installed on kind, in namespace `data`.

- **HAProxy 3.4.7:**
  - `:5000` follows the Patroni leader through `GET /primary` on 8008.
  - `:5001` round-robins over replicas through `GET /replica`.
  - Health checks use `inter 1s fall 2 rise 1` with `timeout check 1s`.
  - Pod IPs are re-resolved every second through cluster DNS.
  - `:8404` serves `/healthz`, `/metrics` and `/stats`.
- **PgBouncer 1.26.1:** pools `wallet_rw` and `wallet_ro` in transaction mode and connects only to HAProxy's Service.
- **Placement:** both pods run on `fyp-control-plane`.
- **Bootstrap:** `bootstrap-local.sh` now creates the `experiment` namespace and the wallet Secrets, and installs `db-routing`. It only installs and never upgrades.
- **One bug on the first install:** a stripped final newline in `haproxy.cfg`. It was fixed and applied with `helm upgrade` (see §6).

## 2. Files

| Commit | File | Purpose |
|---|---|---|
| `d3c94bb` | `infra/charts/db-routing/values-local.yaml` | Both digests pinned by `pin-image.sh`: HAProxy 3.4.7 at your request, and `fyp/pgbouncer:1.26.1-d421fb6`, which you pinned |
| `2754dd1` | `infra/charts/db-routing/Chart.yaml` | Chart metadata. appVersion `haproxy-3.4.7_pgbouncer-1.26.1` (informational only) |
| `2754dd1` | `infra/charts/db-routing/values.yaml` | Defaults: repositories, empty digests (fail the guard), uids, resources, empty placement |
| `2754dd1` | `infra/charts/db-routing/values-local.yaml` | Adds the install comment and the control-plane `placement` |
| `2754dd1` | `infra/charts/db-routing/files/haproxy.cfg` | The HAProxy configuration (all D105, D106, OQ50 and chat 14 values) |
| `2754dd1` | `infra/charts/db-routing/files/pgbouncer.ini` | The PgBouncer configuration |
| `2754dd1` | `templates/_helpers.tpl` | `db-routing.guards`, `.image`, `.labels`, `.selectorLabels` |
| `2754dd1` | `templates/haproxy-{configmap,deployment,service}.yaml` | HAProxy objects |
| `2754dd1` | `templates/pgbouncer-{configmap,deployment,service}.yaml` | PgBouncer objects |
| `2754dd1` | `infra/scripts/bootstrap-local.sh` | New steps 7/10 (`experiment` namespace), 8/10 (`create-wallet-secrets.sh`) and 9/10 (install `db-routing` and wait for both rollouts). The snapshot stays last |
| `f85351e` | `templates/*-configmap.yaml`, `templates/*-deployment.yaml` | `\|` keeps each file's final LF. Checksums hash the rendered ConfigMap |
| this commit | `docs/implementation-notes.md`, `docs/checkpoints/p4-s1-b.md` | Notes and this report |

## 3. Objects explained

| Object | One line | AWS comparison | Verify |
|---|---|---|---|
| ConfigMap `haproxy-config` | Holds `haproxy.cfg`, mounted read-only at `/etc/haproxy` | A config file in SSM Parameter Store, mounted into the task | `kubectl -n data get cm haproxy-config -o jsonpath='{.data.haproxy\.cfg}' \| head` |
| Deployment `haproxy` | Keeps one HAProxy pod running and replaces it if it dies. A config change rolls it, through the checksum annotation | An ECS service with desired count 1 | `kubectl -n data rollout status deploy/haproxy` |
| Service `haproxy` | A stable virtual IP and DNS name, `haproxy.data.svc.cluster.local`, with ports 5000, 5001 and 8404 in front of the HAProxy pod | An internal NLB with three listeners | `kubectl -n data get svc haproxy; kubectl -n data get endpointslices -l kubernetes.io/service-name=haproxy` |
| ConfigMap `pgbouncer-config` | Holds `pgbouncer.ini`, mounted at `/etc/pgbouncer` | As above | `kubectl -n data get cm pgbouncer-config -o jsonpath='{.data.pgbouncer\.ini}' \| grep timeout` |
| Deployment `pgbouncer` | One PgBouncer pod. The `pgbouncer-auth` Secret is mounted as a directory at `/etc/pgbouncer-auth`, mode 0440, group 102 | An ECS service, with a secret injected as a file | `kubectl -n data exec deploy/pgbouncer -- ls -lL /etc/pgbouncer-auth` |
| Service `pgbouncer` | `pgbouncer.data.svc.cluster.local:6432`, the services' only database endpoint | An internal NLB, or RDS Proxy's endpoint (the closest equivalent) | `kubectl -n data get svc pgbouncer` |
| HAProxy `resolvers k8s` | HAProxy's own DNS client, using the pod's `/etc/resolv.conf`. It re-resolves `patroni-N...` every 1 s, so a restarted pod's new IP is used | Route 53 health-checked records, re-read every second | Stats page `addr` column; the log line "changed its IP" after a pod restart |
| HAProxy frontends `pg_write` and `pg_read` | Listen on 5000 and 5001 and send everything to one backend. Connections are not logged | NLB listeners | `/stats` page |
| Backend `patroni_primary` | Three servers checked with `GET /primary` on 8008. Only the leader is UP, so **two DOWN servers is correct**. `on-marked-down shutdown-sessions` | A target group whose health check passes only on the writer | `curl -s 'http://haproxy:8404/stats;csv'` from a Patroni pod |
| Backend `patroni_replicas` | Three servers checked with `GET /replica`. Round-robin over the UP replicas | A reader target group | As above |
| Frontend `stats` (8404) | `/healthz` for probes (200 while HAProxy runs), `/metrics` (Prometheus exporter, scraped in step 6), `/stats` (HTML page) | A CloudWatch agent endpoint | `kubectl -n data port-forward svc/haproxy 8404:8404`, then open http://localhost:8404/stats |
| Probes | Readiness: HAProxy `/healthz` and PgBouncer TCP 6432, every 5 s. Liveness: the same targets, lenient (10 s period, 6 failures) | ECS container health checks | `kubectl -n data describe pod -l app.kubernetes.io/name=haproxy \| grep -A3 Liveness` |

## 4. Evidence

### 4.1 Pins (entry condition)

```
$ infra/scripts/pin-image.sh haproxy 3.4.7          # run at your request
  index digest sha256:c36e0dc11940da71f6b6c4fb264d6d4c56f28823ad339c05c9447fe90619bc74, lists linux/amd64 + linux/arm64
+    # public.ecr.aws/docker/library/haproxy:3.4.7, index lists linux/amd64 + linux/arm64.
+    # Checked with `docker buildx imagetools inspect` on 30 Oct 2026.
+    digest: sha256:c36e0dc1...

CI-built PgBouncer, pulled by the pinned digest sha256:de1e3306...:
platforms linux/amd64 linux/arm64 (+2 attestations)
PgBouncer 1.26.1 / 1.26.1-1.pgdg13+1 / uid=100(postgres) gid=102(postgres)

HAProxy image: user haproxy, uid=99 gid=99, HAProxy version 3.4.7-8872a26 2026/10/14
```

### 4.2 Static checks

```
$ helm lint infra/charts/db-routing -f values-local.yaml -n data
[INFO] Chart.yaml: icon is recommended
1 chart(s) linted, 0 chart(s) failed

$ helm template db-routing infra/charts/db-routing -n data -f values-local.yaml | kubeconform -strict -summary -kubernetes-version 1.36.0
Summary: 6 resources found in 1 file - Valid: 6, Invalid: 0, Errors: 0, Skipped: 0

$ helm template ... | kubectl apply --dry-run=server -f -
configmap/haproxy-config, configmap/pgbouncer-config, service/haproxy, service/pgbouncer,
deployment.apps/haproxy, deployment.apps/pgbouncer   created (server dry run)

rendered haproxy.cfg and pgbouncer.ini: byte-identical to files/* including the final LF

$ docker run --rm -u 99:99 -v <rendered>:/etc/haproxy:ro haproxy@sha256:c36e0dc1... haproxy -c -f /etc/haproxy/haproxy.cfg
[NOTICE] ... could not resolve address 'patroni-N.patroni.data.svc.cluster.local', disabling server.   (x6, expected
          outside the cluster: init-addr last,libc,none lets HAProxy start anyway)
exit=0
```

PgBouncer has **no check mode**. `pgbouncer --help` lists only `-d -q -u -v -V -h`. Instead, the pinned image was started with the rendered ini and a dummy user list, as uid 100:102:

```
LOG listening on 0.0.0.0:6432                          (no Unix socket listener)
LOG process up: PgBouncer 1.26.1, libevent 2.1.13-stable (epoll), adns: c-ares 1.34.5, tls: OpenSSL 3.5.7
LOG got SIGTERM, shutting down, waiting for all clients disconnect     (PID 1 receives SIGTERM)
LOG client connections dropped, exiting
```

### 4.3 Guard failures

```
$ helm template db-routing infra/charts/db-routing -n monitoring -f values-local.yaml
Error: execution error at (db-routing/templates/pgbouncer-service.yaml:1:4): db-routing must be installed into namespace 'data' (got 'monitoring'). Run infra/scripts/create-wallet-secrets.sh, then pass -n data.
exit=1
$ helm template db-routing infra/charts/db-routing -n data -f values-local.yaml --set haproxy.image.digest=3.4.7
Error: ... haproxy.image.digest must be sha256: followed by 64 hex characters (got '3.4.7'). Pin it with infra/scripts/pin-image.sh.
exit=1
$ helm template db-routing infra/charts/db-routing -n data -f values-local.yaml --set pgbouncer.image.digest=1.26.1-d421fb6
Error: ... pgbouncer.image.digest must be sha256: followed by 64 hex characters (got '1.26.1-d421fb6'). ...
exit=1
$ helm template db-routing infra/charts/db-routing -n data            # placeholder digest from values.yaml
Error: ... haproxy.image.digest must be sha256: followed by 64 hex characters (got ''). ...
exit=1
```

Helm 4 then prints "Use --debug flag to render out invalid YAML". That line is Helm's own trailer, and observability shows it too.

### 4.4 Install

Full output is in `docs/evidence/20261030-155121-p4s1-phase-b-installed.txt`.

```
$ helm history db-routing -n data
1  superseded  Install complete      (HAProxy crash-looped: "Missing LF on last line", see section 6)
2  deployed    Upgrade complete

$ kubectl get pods,svc -n data -o wide
pod/etcd-0                     1/1 Running 0  87m  10.244.2.4   fyp-worker2
pod/etcd-1                     1/1 Running 0  87m  10.244.1.5   fyp-worker3
pod/etcd-2                     1/1 Running 0  87m  10.244.4.5   fyp-worker
pod/haproxy-6bd4f97d56-xcn24   1/1 Running 0  8s   10.244.0.9   fyp-control-plane
pod/patroni-0                  1/1 Running 0  87m  10.244.1.4   fyp-worker3
pod/patroni-1                  1/1 Running 0  87m  10.244.4.4   fyp-worker
pod/patroni-2                  1/1 Running 0  87m  10.244.2.5   fyp-worker2
pod/pgbouncer-d56c45995-5mxkv  1/1 Running 0  8s   10.244.0.10  fyp-control-plane
service/haproxy    ClusterIP 10.96.244.15   5000/TCP,5001/TCP,8404/TCP
service/pgbouncer  ClusterIP 10.96.166.181  6432/TCP
service/etcd, service/patroni   (unchanged, headless)

patronictl list: patroni-0 Leader running TL1 | patroni-1 Replica streaming | patroni-2 Replica streaming

HAProxy server states (stats CSV):
patroni_primary   patroni-0  UP       <- the leader
patroni_primary   patroni-1  DOWN     <- expected (503 on /primary)
patroni_primary   patroni-2  DOWN     <- expected
patroni_replicas  patroni-0  DOWN     <- the leader is not a replica
patroni_replicas  patroni-1  UP
patroni_replicas  patroni-2  UP
/healthz 200; /metrics 774 haproxy_* series

HAProxy log (start-up; each line also appears a second time as "[WARNING] (13) : ...", see section 7):
Health check for server patroni_primary/patroni-0 succeeded, reason: Layer7 check passed, code: 200, check duration: 4ms, status: 2/2 UP.
Health check for server patroni_primary/patroni-1 failed, reason: Layer7 wrong status, code: 503, info: "Service Unavailable", ... status: 0/1 DOWN.
Server patroni_primary/patroni-1 is DOWN. 2 active and 0 backup servers left. ...
Server patroni_primary/patroni-2 is DOWN. 1 active and 0 backup servers left. ...
Server patroni_replicas/patroni-0 is DOWN. 2 active and 0 backup servers left. ...
Health check for server patroni_replicas/patroni-1 succeeded ... status: 2/2 UP.
Health check for server patroni_replicas/patroni-2 succeeded ... status: 2/2 UP.

PgBouncer: uid=100 gid=102; /etc/pgbouncer-auth/userlist.txt  -r--r----- root postgres
           log: listening on 0.0.0.0:6432 / process up: PgBouncer 1.26.1 ...
```

### 4.5 `bootstrap-local.sh`

`shellcheck` is clean. The re-run on the running cluster is the Phase C idempotency check (item 2.7). The new steps were run by hand this time, in the same order and with the same commands:

```
namespace/experiment created
Kubernetes context: kind-fyp
namespace/wallet created
  owner: generated   writer: generated   reader: generated   stats: generated
Secret data/pgbouncer-auth: created.
Secret wallet/wallet-db-credentials: created.
```

## 5. Choices this brief did not fix

1. **Resolver values**, checked against the HAProxy 3.4.7 manual (`doc/configuration.txt` at tag v3.4.7):
   - `timeout resolve 1s` and `timeout retry 1s`. These are the defaults, made explicit. A new pod IP is picked up within about 1 s, and kind's CoreDNS serves `cluster.local` uncached.
   - `hold nx`, `hold refused`, `hold timeout` and `hold other` are all **5s**. That is short, but longer than the ~2 s health-check detection, so a DNS hiccup alone never marks the primary DOWN before the checks would. The alternative of 1 s holds would let one slow DNS answer flip a healthy primary. The default of 30 s would keep a deleted pod's server for 30 s.
   - `hold valid` is not set: in 3.4 it applies only to `do-resolve` actions, not to servers.
   - `resolve-prefer ipv4` because kind is IPv4-only, and `resolve_retries 3`, the default.
2. **Pool sizes for 50 requests a second:**
   - `default_pool_size 10` per pool, with two pools (`wallet_rw`/`wallet_writer` and `wallet_ro`/`wallet_reader`). That is at most 20 server connections, against `max_connections` 100.
   - By Little's law, 50 req/s × ~10–20 ms per transaction ≈ 0.5–1 connection busy on average. 10 per pool covers bursts and slow transactions with a wide margin, and is still small enough not to pressure PostgreSQL.
   - `max_client_conn 200` covers the services' own client pools.
   - `min_pool_size 0` and `reserve_pool_size 0`: no warm or reserve connections, so reconnects after a failover happen on demand and fall inside the measured recovery, the same in both arms.
3. **Resources:**
   - HAProxy requests 50m CPU and 64Mi, limit 256Mi, with `maxconn 1000` to bound buffer memory. It idles at a few MB.
   - PgBouncer requests 50m and 32Mi, limit 128Mi. It uses about 2 kB per connection plus buffers, so 200 clients and 20 servers fit easily.
   - No CPU limits, so CPU throttling never stretches a measured recovery. This matches observability.
4. **Fixed values live in `files/`, not `values.yaml`,** so a future `values-eks.yaml` can't change a decision-register value by accident.
5. **Connection logs:** HAProxy logs none (`no log` on every frontend). PgBouncer keeps its default connect and disconnect logs, which show server logins and closes around a failover.
6. **No PgBouncer `admin_users`.** The console is read-only through `stats_users`. Picking up a changed `userlist.txt` needs a pod restart, because RELOAD would need an admin user.
7. **The read backend has no `shutdown-sessions`.** D105 names it for writes only.
8. **The stats frontend has short HTTP timeouts** (10 s client, 5 s request), so the 30m TCP defaults don't apply there.
9. **HAProxy's `/healthz` ignores backend state,** so losing the primary never makes Kubernetes restart HAProxy or remove it from the Service.
10. **The checksum annotations hash the rendered ConfigMap template,** not `files/*`. The brief asked for a checksum of `haproxy.cfg` and of `pgbouncer.ini`. The rendered ConfigMap contains exactly that file, and hashing it also covers template-only changes like the one that broke the first install.
11. **Labels:** `app.kubernetes.io/component: routing` on every object, and `name: haproxy` or `name: pgbouncer` per component. This doesn't overlap with Patroni's or etcd's Service selectors.

You asked for these, and they are applied:
- `unix_socket_dir =` (empty), so no Unix socket.
- `logfile =` and `pidfile =`, so output goes to stderr only.
- Secret `defaultMode: 0440` with `fsGroup: 102`.
- `readOnlyRootFilesystem` left off.

## 6. Deviations from this brief

1. **The release is at revision 2, not a single `helm install`.**
   - Revision 1 crash-looped HAProxy: "Missing LF on last line ... file might have been truncated". The ConfigMap templates used YAML `|-`, which strips the final newline, and HAProxy 3.4 refuses a config without one.
   - My static `haproxy -c` passed, because the Python extraction I used added the newline back. The check now compares the extracted bytes with `files/*` exactly.
   - The fix (`|`, and the checksum of the rendered ConfigMap) was committed, then applied with `helm upgrade db-routing` to this release only. `data-layer` and `observability` were not touched.
2. **The wallet Secrets were recreated.** The cluster had been rebuilt on 30 Oct at 14:25, by the bootstrap from before steps 7 to 9 existed, so the Phase A Secrets no longer existed. `create-wallet-secrets.sh` generated new values. No database role uses them yet.

## 7. Open questions for the user

1. **HAProxy log lines appear twice in `kubectl logs`.** One copy comes from `log stdout`, and the second is the same text with a `[WARNING] (pid) :` prefix, printed on stderr because HAProxy runs in the foreground. My plan for the Phase C steady-state count is to count only the unprefixed lines (`grep -v '^\[WARNING\]'`). Alternatives:
   - add `quiet` to `global`, which also hides start-up NOTICE lines
   - drop `log stdout` and rely on the stderr copies, which lose `log-health-checks` detail for checks that don't change state
   
   Do you want a change, or is counting one stream fine?
2. **During a switchover, both old and new leader can be UP in the write backend for up to about 2 s.** The new leader answers 200 at once (`rise 1`). The old one is marked DOWN only after two failed checks (`fall 2`), and only then does `shutdown-sessions` close its sessions. Writes routed to the old leader in that window fail as read-only transactions. That is exactly the "failed writes" the research measures, and it follows from OQ50. I'm noting it here, not changing it.
3. **May I tag `p4-s1-b-chart` on this report's commit once you approve?**

## 8. Next manual steps for the user

1. Review the commits since `p4-s1-a-image`:
   ```bash
   git log --oneline p4-s1-a-image..HEAD
   git diff p4-s1-a-image..HEAD -- infra/charts/db-routing infra/scripts/bootstrap-local.sh
   ```
2. Optional: look at the HAProxy stats page:
   ```bash
   kubectl -n data --context kind-fyp port-forward svc/haproxy 8404:8404    # http://localhost:8404/stats
   ```
3. Approve Phase B and answer §7. Phase C needs your yes before the switchover (item 2.5).
4. Push only when you want CI. Nothing in this phase touches `infra/images/`, so no image workflow will start.
