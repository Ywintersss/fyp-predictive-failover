# P4-S4 Phase B checkpoint: the chart, bootstrap, probes, first install

Written 2026-11-04. Branch `main`. The Phase A commits are pushed up to `91f3dcf`. Everything from `6404fb7` on, and the tags `p4-s4-a-iam` and `p4-s4-b-chart`, are local only.

## 1. Summary

Phase B added four things:
- **`infra/charts/wallet`**: the `account` and `transaction` Deployments and Services, plus `db-init` as a pre-install and pre-upgrade hook Job.
- **The D176 release-state check** in `bootstrap-local.sh`, for all four releases, and a new step 10/11 that installs `wallet`.
- **`infra/scripts/wallet-check.sh`**, with the modes `transfer`, `hold` and `burst`.
- **`SHOW POOLS`** in `routing-check.sh pgbouncer`.

On the current cluster, `bootstrap-local.sh` skipped the three existing releases and installed `wallet` at revision 1. `db-init`'s counts meet the amended exit check 1 rule. The first `transfer` returned 201 and was read back on the primary. `SHOW POOLS` lists `wallet_rw` with `wallet_writer`. A second bootstrap run changed nothing.

## 2. Commits

| Commit | Subject |
|---|---|
| `b786845` | wallet chart: account and transaction Deployments and Services, db-init pre-install/pre-upgrade hook Job (D172, D175) |
| `95e3ccb` | bootstrap-local.sh: release state check for all four releases (D176); step 10/11 wallet |
| `bb87454` | wallet-check.sh: in-cluster probes transfer, hold and burst (D177) |
| `efdcff4` | routing-check.sh: pgbouncer mode also prints SHOW POOLS |
| `cd0dbfe` | wallet-check: validate the T1 body with the contract model and send it as is; bare server address |
| (this report) | docs: P4-S4 Phase B checkpoint and implementation notes |

## 3. What changed, file by file

### 3.1 The chart

| File | What it holds |
|---|---|
| `infra/charts/wallet/Chart.yaml` | apiVersion v2, type application, version 0.1.0, appVersion `"wallet-services-0.1.0-b38d8b3"`, with the "informational only" comment |
| `templates/_helpers.tpl` | See below |
| `templates/account-deployment.yaml` | One replica, `args: ["account"]`. Env: `WALLET_POOL_HOST`, `WALLET_POOL_PORT`, and `WALLET_WRITER_PASSWORD` through `secretKeyRef` (`writer-password`). Port 8000 named `http`. Probes as in D175 item 6 |
| `templates/transaction-deployment.yaml` | The same, with `args: ["transaction"]`, plus `WALLET_ACCOUNT_URL=http://account.wallet.svc.cluster.local:8000` |
| `templates/account-service.yaml`, `templates/transaction-service.yaml` | ClusterIP, port 8000 named `http`, `targetPort: http` |
| `templates/db-init-job.yaml` | Job `db-init`, `args: ["db-init"]`. Annotations: `helm.sh/hook: pre-install,pre-upgrade`, weight `"0"`, delete policy `before-hook-creation` only. `backoffLimit: 2`, `activeDeadlineSeconds: 120`, `restartPolicy: Never`, no TTL. It reaches HAProxy :5000 as `postgres` and gets all four passwords through `secretKeyRef` |
| `values.yaml` | Header note: after a Secret change, run `helm upgrade wallet …` (db-init) and then `kubectl -n wallet rollout restart deploy/account deploy/transaction` |

`_helpers.tpl` has:
- `wallet.guards`: namespace `wallet`; `services.image.digest` must match `^sha256:[a-f0-9]{64}$`.
- `wallet.image`, `wallet.labels` and `wallet.selectorLabels` in the `db-routing` style. The component label is `services` or `db-init`.
- The register values: Secret name, pool host and port, init host and port, account URL.

Every pod in the chart has:
- `automountServiceAccountToken: false` and `enableServiceLinks: false`;
- `runAsNonRoot`, uid and gid 10001, `seccompProfile: RuntimeDefault`;
- `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `drop: ["ALL"]`;
- requests of 50m CPU and 128Mi memory, a 256Mi memory limit, and no CPU limit;
- the D173 placement, from `values-local.yaml` only.

These settings are written out in each template, as in `db-routing`, so each object reads on its own.

**No `emptyDir` was needed.** Before relying on a read-only root, both services were started locally with `--read-only --cap-drop ALL --network none` and answered `GET /healthz` with 200. No module in the image opens a file for writing.

### 3.2 Scripts

`infra/scripts/bootstrap-local.sh`:
- `jq` added to the tool check.
- `release_state`: prints `.info.status` from `helm status -o json` (field checked on Helm 4.2.2 against `db-routing`), or `absent` on `Error: release: not found`. Any other helm error stops the script.
- `needs_install`, used for all four releases: absent installs, `deployed` skips, and any other state stops with the release name, its state, `helm status`/`helm history`, and `helm uninstall <name> -n <ns>`, which the script never runs.
- New step 10/11: `helm install wallet "${WALLET_CHART}" -n wallet -f …/values-local.yaml --timeout 5m` (no `--wait`), then `rollout status` for both Deployments (300 s each). The snapshot is now 11/11, and the header list is updated.

`infra/scripts/gate-snapshot.sh` is unchanged. It only snapshots Patroni and etcd in `data` and has no list of namespaces or releases to extend.

`infra/scripts/wallet-check.sh` (mode 100755):
- Kubeconfig per D144 item 7.
- The image comes from the running `transaction` Deployment and is refused unless it contains `@sha256:`.
- The probe pod copies `nodeSelector`, `tolerations`, the pod `securityContext`, and the container `securityContext` and `resources` from that same Deployment. The overrides also set `automountServiceAccountToken: false` and `enableServiceLinks: false`, and are applied with `--override-type=strategic` (`kubectl run`'s default `merge` would replace the container).
- The pod is named `wallet-check-<mode>-<time>-<random>`, in `experiment`, and runs `python -I -c "$(cat infra/scripts/wallet-check/<mode>.py)"`.
- The password goes from `kubectl get secret` straight to the pod's stdin.
- An EXIT trap deletes the pod (also on Ctrl-C), and the script reports any `wallet-check` pod left in `experiment`.
- `burst` also records the services' pod names, UIDs and restart counts before and after (criterion 5).

`infra/scripts/wallet-check/transfer.py`:
- T1 from seed account 1 to seed account 2, amount `"1.00"`, a fresh UUIDv4 as both `id` and `X-Request-Id`.
- The body is checked with `TransferCreate.model_validate` before sending.
- httpx2 with a 5 s timeout, `trust_env=False` and `AsyncHTTPTransport(retries=0)`.
- Then, as `wallet_writer` on `wallet_rw`, in one transaction: `host(inet_server_addr())`, `pg_is_in_recovery()`, and the row by `id`.

`infra/scripts/wallet-check/hold.py`:
- asyncpg to `wallet_ro` as `wallet_reader`, with `statement_cache_size=0` and `timeout=2`.
- Every 0.25 s on a monotonic schedule it runs `SELECT clock_timestamp(), host(inet_server_addr()), pg_is_in_recovery()`.
- The first answer's address is printed on its own line.
- A query error prints the class and SQLSTATE, and the same connection is used again. `RECONNECT` is printed only when the connection is closed.
- At the end it prints the counts and the first-to-last `false` span.

`infra/scripts/wallet-check/burst.py`:
- Reads `count(*)` and `sum(balance)` before.
- Then one asyncio task per request on a fixed schedule. Seed accounts come from a seeded shuffle (seed 20261104), two per request, all distinct while there are 500 requests or fewer (450 at the defaults).
- One line per reply.
- After the last reply it waits 5 s, looks up every 500, timeout and transport error by `id`, and reads the totals again.
- It prints criteria 1 to 4 and an overall result. Criterion 5 is checked by the host script.

`infra/scripts/routing-check.sh`: the `pgbouncer` mode also runs `SHOW POOLS`. Nothing else changed.

## 4. Evidence

All evidence files are in `docs/evidence/` (git-ignored).

### 4.1 Static checks (`20261104-144224-p4s4-b-static-checks.txt`)

```
$ helm lint infra/charts/wallet -f infra/charts/wallet/values-local.yaml
[INFO] Chart.yaml: icon is recommended
1 chart(s) linted, 0 chart(s) failed

$ helm template wallet infra/charts/wallet -n wallet -f infra/charts/wallet/values-local.yaml | kubeconform -strict -summary -kubernetes-version 1.36.0
Summary: 5 resources found parsing stdin - Valid: 5, Invalid: 0, Errors: 0, Skipped: 0      <- includes the hook Job

-n default        -> wallet must be installed into namespace 'wallet' (got 'default'). Run infra/scripts/create-wallet-secrets.sh, then pass -n wallet.
empty digest      -> services.image.digest must be sha256: followed by 64 hex characters (got ''). Pin it with infra/scripts/pin-image.sh.
tag in digest     -> services.image.digest must be sha256: followed by 64 hex characters (got '0.1.0-b38d8b3@sha256:82f3…8d93'). Pin it with infra/scripts/pin-image.sh.
63 hex characters -> services.image.digest must be sha256: followed by 64 hex characters (got 'sha256:82f3…8d9'). Pin it with infra/scripts/pin-image.sh.

$ helm template … | kubectl apply --dry-run=server -n wallet -f -        (context kind-fyp)
service/account, service/transaction, deployment.apps/account, deployment.apps/transaction, job.batch/db-init created (server dry run)
```

### 4.2 Release-state helper (`20261104-144327-p4s4-b-bootstrap-release-state.txt`)

The functions were run exactly as they appear in the script, against a stub `helm` on `PATH`:

```
absent           -> would install, script continues                       exit 0
deployed         -> "Release wallet already deployed; skipping …", continues  exit 0
failed           -> ERROR: release wallet in namespace wallet is in state "failed", not deployed.
                      Inspect it:  helm status wallet -n wallet; helm history wallet -n wallet
                      Remove it, if you decide to (this script never does):  helm uninstall wallet -n wallet   exit 1
pending-install  -> the same, state "pending-install"                     exit 1
unreachable      -> ERROR: could not read the state of release wallet in namespace wallet: Error: Kubernetes cluster unreachable: …   exit 1
```

`shellcheck` is clean on `bootstrap-local.sh`, `wallet-check.sh` and `routing-check.sh`. `wallet-check.sh` has one scoped `SC2317` disable, for its trap-only `cleanup` function. The three `.py` programs compile under the image's Python 3.13.18.

### 4.3 First install (`20261104-144609-p4s4-b-bootstrap-first-wallet.txt`)

`bootstrap-local.sh` took 25 s, exit 0:

```
==> 3/11 Helm release 'data-layer'      Release data-layer already deployed; skipping …
==> 6/11 Helm release 'observability'   Release observability already deployed; skipping …
==> 8/11 …                              Secret wallet/wallet-db-credentials: unchanged.
==> 9/11 Helm release 'db-routing'      Release db-routing already deployed; skipping …
==> 10/11 Helm release 'wallet'         NAME: wallet  NAMESPACE: wallet  STATUS: deployed  REVISION: 1
                                        deployment "account" successfully rolled out
                                        deployment "transaction" successfully rolled out
==> 11/11 Evidence snapshot
```

```
$ helm list -A
data-layer     data        1  deployed  data-layer-0.1.0
db-routing     data        1  deployed  db-routing-0.1.0
observability  monitoring  1  deployed  observability-0.1.0
wallet         wallet      1  deployed  wallet-0.1.0   wallet-services-0.1.0-b38d8b3

$ kubectl -n wallet get pods -o wide
account-54745b6dbb-vttss       1/1  Running    0 restarts  fyp-control-plane
transaction-677b7f98bd-cwb74   1/1  Running    0 restarts  fyp-control-plane
db-init-bd6bl                  0/1  Completed  0 restarts  fyp-control-plane
```

Before and after the install, nothing in `data` or `monitoring` changed: pod UIDs, restart counts and Secret resourceVersions are identical. Only `wallet` objects were added.

### 4.4 db-init (`20261104-144641-p4s4-b-db-init-first-install.txt`)

```
job db-init: hook pre-install,pre-upgrade, delete policy before-hook-creation, weight 0,
  backoffLimit 2, activeDeadlineSeconds 120, succeeded 1, failed null,
  start 06:46:14Z, completion 06:46:25Z
{"event_type":"init.completed","service":"db-init",…,"attrs":{"roles_created":3,"passwords_set":3,"settings_changed":2,
 "database_created":1,"database_fixes":3,"migrations_applied":1,"accounts_inserted":1000}}
```

Against the amended exit check 1 rule (user, 4 Nov):

| Count | Required | Found |
|---|---|---|
| `roles_created` | 3 | **3** |
| `database_created` | 1 | **1** |
| `migrations_applied` | 1 | **1** |
| `accounts_inserted` | 1000 | **1000** |
| `passwords_set` | record as found | 3 |
| `settings_changed` | record as found | 2 |
| `database_fixes` | record as found | 3 |

The upgrade half of the rule (all seven counts 0) is Phase C's exit check 1, and was not run here.

### 4.5 `wallet-check.sh transfer` (`…144651…-transfer.txt` and `…144731…-transfer-2.txt`)

```
T1 POST http://transaction.wallet.svc.cluster.local:8000/api/transfers
status: 201
body: {"id":"613feac5-…","from_account_id":"b26e716d-…","to_account_id":"059bc9e8-…","amount":"1.0000",…,"from_balance_after":"9999.0000",…}
read back through pgbouncer.data.svc.cluster.local:6432/wallet_rw as wallet_writer: server 10.244.2.5 pg_is_in_recovery=False
RESULT: PASS
probe namespace experiment: no wallet-check pods left
```

The first run printed a Pydantic serializer warning and the address `10.244.2.5/32`. Both are fixed in `cd0dbfe` (§6, items 6 and 7), and the second run is clean. `10.244.2.5` is `patroni-1`, the current leader.

### 4.6 Probe smoke runs, no switchover (`20261104-144738-p4s4-b-wallet-check-smoke.txt`; kind timings)

```
$ wallet-check.sh hold 3
first server address: 10.244.1.4                     <- patroni-0, a replica
   0.000s  2026-11-04 06:47:39.749118+00  10.244.1.4  true   … 13 lines
counts: true=13 false=0 errors=0 reconnects=0

$ wallet-check.sh burst 2 6
before: transactions=2 sum(balance)=10000000.0000
12 × 201, latency 11–31 ms
after:  transactions=14 sum(balance)=10000000.0000
criteria 1–4 ok; criterion 5 pod UIDs and restart counts unchanged: ok
RESULT: PASS
```

### 4.7 `routing-check.sh pgbouncer` (`20261104-144808-p4s4-b-routing-check-pgbouncer.txt`)

```
== SHOW POOLS
 database  |     user      | cl_active | … | sv_idle | … | pool_mode
 wallet_ro | wallet_reader |         0 | … |       1 | … | transaction
 wallet_rw | wallet_writer |         3 | … |       2 | … | transaction
== Login as wallet_writer on wallet_rw (…)
wallet_writer
```

### 4.8 Second bootstrap run (`20261104-144821-p4s4-b-bootstrap-second-run.txt`)

Exit 0. All four releases printed "already deployed; skipping", and the Secrets were unchanged.

The state before and after was diffed: release revisions, every pod's UID, restart count and node, Secret and namespace resourceVersions, and the `db-init` Job UID. Result: **no difference**.

## 5. Environment pinned

- **Tools:** helm v4.2.2, kubectl v1.36.2 (server v1.36.4), kind v0.33.0, kubeconform v0.7.0, shellcheck 0.9.0, docker 29.1.3 with buildx v0.30.1-desktop.1, jq 1.7.
- **Nodes:** all four amd64. **The arm64 image is not exercised.** The services, the hook Job and the probe pods all ran on `fyp-control-plane` (D173).
- **Image** (from the running Deployments): `public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93`.
- **Releases:** `data-layer` 1, `db-routing` 1, `observability` 1, `wallet` 1, all `deployed`.
- **Patroni:** leader `10.244.2.5` (`patroni-1`) during these runs.
- **Rows** after Phase B: 14 transfers and 1,000 accounts. The sum of balances is RM 10,000,000.0000.

## 6. Deviations from the brief

1. **Probe pod settings are copied from the running `transaction` Deployment** instead of being written into `wallet-check.sh`. The brief asks for the D173 placement and the D175 security settings, and these are exactly the Deployment's. Copying them means kind's control-plane placement never appears outside `values-local.yaml`, and the probe can never drift from the services.
2. **`kubectl run --override-type=strategic`.** The default, `merge`, is a JSON merge patch that would replace the container list built by `kubectl run` (checked with `kubectl run --help`).
3. **`burst` account choice.** I read "distinct seed accounts chosen by a seeded random generator" as: no account appears in two requests while that is possible (500 requests or fewer). That keeps row-lock waits out of the failure window. Above 500 requests, accounts are reused in the same shuffled order.
4. **`burst` also looks up transport errors** (connection refused or reset) by `id`, in addition to 500s and timeouts. They still count as criterion 1 failures, since the brief's list does not include them, but they enter the count reconciliation (criterion 4) when their row exists.
5. **`hold` uses `timeout=2` on each query**, as well as on connect. Without it, a query on a half-open server connection could hang the probe past the switchover. A query timeout is reported as `ERROR TimeoutError sqlstate=None` on the same connection.
6. **The T1 body is a plain dict, checked with `TransferCreate.model_validate`**, not built with the model and dumped. The contract's T1 model only accepts the amount as a decimal string (`Decimal("1.00")` is refused with "money must be a decimal string"), and its own serializer then warns about that string. The first transfer printed that warning, and `cd0dbfe` removes it.
7. **`host(inet_server_addr())`** instead of `inet_server_addr()::text`, so the address matches `kubectl get pods -o wide` without `/32`.
8. **Smoke runs of `hold 3` and `burst 2 6`, with no switchover**, beyond item 6, so that Phase C does not discover a broken probe during a switchover. They moved RM 12.00 between 24 seed accounts. The sum is unchanged, and the Phase C rebuild discards it.
9. **`release_state` runs in a command substitution**, so its `die` only ends that subshell. `needs_install` adds `|| exit 1`, so an unreadable state stops the script with the helm error rather than a blank state.

## 7. Decisions needed from the user

None. Items 3 to 5 in §6 are interpretations of the brief that Phase C will rely on. Say if any should change.

## 8. Open items and next step

- **The amended exit check 1 rule**, recorded here and in the notes entry for Phase C:
  - The first run must show `roles_created` 3, `database_created` 1, `migrations_applied` 1 and `accounts_inserted` 1000. Record `passwords_set`, `settings_changed` and `database_fixes` as found. On this cluster they were 3, 2 and 3.
  - The second run (the upgrade) must show all seven counts at 0.
  - Exit check 1 also says to save the first Job's log before running the upgrade.
- **`routing-check.sh pgbouncer`'s login line** still says "(fails until the role exists, step 3/4)". It now succeeds. The brief allowed only the `SHOW POOLS` change, so the wording is left as it is.
- **Unpushed:** `6404fb7` through this report's commit, plus the tags `p4-s4-a-iam` and `p4-s4-b-chart`.
- **Next:** Phase C, after your go-ahead. It starts by asking you to approve `kind delete cluster --name fyp`.
