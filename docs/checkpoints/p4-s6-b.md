# P4-S6 Phase B checkpoint: charts, Traefik, scrape config, dashboard, scripts

Written 2026-11-14. Branch `main`, 20 commits after `c55a872` (the user's loadgen pin). Nothing pushed, no cluster (none exists), no change to AWS or GitHub. Every check below is static: `helm template`, `helm lint`, `kubeconform` 0.7.0 with `-strict -kubernetes-version 1.36.4`, `shellcheck` 0.9.0, `jq`, and `promtool` from the pinned Prometheus image (v3.13.2, run with `--network none` and the file mounted read-only). `infra/charts/data-layer/` and `infra/charts/db-routing/` are unchanged.

## 1. Pins (Phase B item 1)

`git log -2 -- infra/charts/*/values-local.yaml`:

| Commit | Chart | Image | Digest |
|---|---|---|---|
| `c55a872` | loadgen | `fyp/loadgen:0.2.0-78bfa5a` | `sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce` |
| `26e5f71` | wallet | `fyp/wallet-services:0.2.0-256e24e` | `sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2` |

Each commit changes only its own `values-local.yaml` (3 lines). Both digests match the dry runs.

## 2. Commits

| Commit | Item | Subject |
|---|---|---|
| `31de7ae` | brief | docs: P4-S6 brief, exit check 7 records send lag and peak in_flight against step 5; Phase B notes started |
| `c56ad06` | 4.2.1 | namespace-ingress.yaml: namespace for the ingress controller, outside every chart (D79, D199) |
| `e844fa2` | 4.2.2 | traefik-values.yaml: Ingress provider only, wallet and experiment, strict prefixes, non-default class, no dashboard or version checks (D199) |
| `8330030` | 4.2.3 | traefik-values-local.yaml: ECR Public image pinned by hand, web on host port 8088, control-plane placement (D199, D200) |
| `9a51aa3` | 4.2.4 | kind-fyp.yaml: control plane maps 127.0.0.1:8088 to node port 8088 for Traefik; file ends with a newline (D200) |
| `d5e4f91` | 4.2.5 | bootstrap-local.sh: step 7/13 ingress namespace and traefik release from the pinned OCI chart, --skip-crds; wallet waits for all four Deployments (D176, D199, D200) |
| `46adcf6` | 4.3.1 | wallet chart: notification URL helper; guard refuses a missing or non-whole dbReset.replicas, 2 on kind (D190, D193, D205) |
| `f89578b` | 4.3.2 | wallet chart: Transaction gets WALLET_NOTIFICATION_URL (D187, D193) |
| `4c63b06` | 4.3.3 | wallet chart: Query Deployment and Service, reader password only (D185, D193) |
| `60d69d4` | 4.3.4 | wallet chart: Notification Deployment and Service, writer password (D187, D193) |
| `f4a094c` | 4.3.5 | wallet chart: values comments cover all four services, which keep component services (D175) |
| `c24b186` | 4.3.6 | wallet chart: db-reset as a CronJob suspended in the template, Job labels for db-reset.sh, history limits 5 (D118, D190, D205) |
| `01f5559` | 4.3.7 | wallet chart: Ingress wallet, class traefik, Exact S1 routes and Prefix public routers, nothing internal (D192, D199) |
| `15b4de7` | 4.3.8 | wallet chart: version 0.2.0, appVersion wallet-services-0.2.0-256e24e |
| `23f4b4a` | 4.4.1 | loadgen chart: Ingress loadgen-status, class traefik, one Exact rule for L1 (D199, D201) |
| `08f54d4` | 4.4.2 | loadgen chart: Service comment, it now also carries L1 for the Ingress (D201) |
| `cc5d667` | choice 5.2 | loadgen chart: version 0.2.0, appVersion loadgen-0.2.0-78bfa5a |
| `2f8646c` | 4.5 | prometheus.yml: scrape jobs wallet (four Services, /metrics/), loadgen and haproxy (D130, D203) |
| `a4561a7` | 4.6 | dashboard: row 'Services during a run' at y 21 (...) (D198, D204) |
| `1dc4edf` | 4.7 | db-reset.sh: one reset from the suspended CronJob, refused unless the Load Generator is idle and no reset Job is unfinished; keeps five Jobs (D118, D178, D190, D205) |

4.2.6, 4.3.10 and 4.4.4 are checks and have no commit.

## 3. Traefik render findings (4.2.6)

Chart pulled by digest `oci://ghcr.io/traefik/helm/traefik@sha256:89dc66ba...cbc9d` (version 42.3.2, appVersion v3.7.17). Rendered with `--skip-crds --kube-version 1.36.4 -n ingress` and both values files.

**Values keys.** Every key in both files exists in the chart's `values.yaml` and its `values.schema.json`, except `resources.*` and `nodeSelector.*`, whose defaults are `{}` and whose schema is an open object. The schema rejects nothing.

**Objects (6):**

| Kind | Namespace | Name |
|---|---|---|
| ServiceAccount | ingress | traefik |
| ClusterRole | - | traefik-ingress |
| ClusterRoleBinding | - | traefik-ingress |
| Service | ingress | traefik (`ClusterIP`, port 80 `web` to `targetPort: web`) |
| Deployment | ingress | traefik (`RollingUpdate`, `maxUnavailable: 1`, `maxSurge: 0`) |
| IngressClass | - | traefik |

**Args:**
```
--global.checkNewVersion=false
--entryPoints.metrics.address=:9100/tcp
--entryPoints.traefik.address=:8080/tcp
--entryPoints.web.address=:8000/tcp
--entryPoints.websecure.address=:8443/tcp
--api.dashboard=false
--ping=true
--metrics.prometheus=true
--metrics.prometheus.entrypoint=metrics
--providers.kubernetesingress
--providers.kubernetesingress.allowEmptyServices=true
--providers.kubernetesingress.strictPrefixMatching=true
--providers.kubernetesingress.namespaces=wallet,experiment
--entryPoints.websecure.http.tls=true
--log.level=INFO
```
- No `kubernetescrd`, `kubernetesgateway` or `--api.dashboard=true`.
- No `ingressendpoint.publishedservice` (correction 4).
- `sendAnonymousUsage: false` is the default, so the chart emits no flag for it.

**Container ports:** `metrics` 9100, `traefik` 8080, `web` 8000 with **`hostPort: 8088`**, `websecure` 8443. Only `web` is in the Service (correction 6).

**Image:** `public.ecr.aws/docker/library/traefik@sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a`. Re-inspected on 14 Nov 2026: the same index, listing linux/amd64 and linux/arm64/v8 among others.

**IngressClass:** annotation `ingressclass.kubernetes.io/is-default-class: "false"`.

**Placement:** `nodeSelector node-role.kubernetes.io/control-plane: ""`, with the control-plane `NoSchedule` toleration.

**Resources:** requests cpu 50m and memory 64Mi; limit memory 256Mi.

**Pod security:** the chart's defaults, as the brief asks. uid/gid 65532, `runAsNonRoot`, `seccompProfile`.

**kubeconform:** 6 resources, all valid.

**Finding, reported only.** The `ClusterRole` grants `get, list, watch` on `secrets`, `services` and `configmaps` in every namespace, although the provider watches only `wallet` and `experiment`.
- The chart's `rbac.namespaced: true` would switch to Roles.
- But its own documentation says `IngressClass` cannot be used with namespaced RBAC.
- I left it at the default. The cluster is local and the brief does not cover RBAC.

**Helm 4 behaviour:** `helm template` of an OCI chart prints `Pulled:` and `Digest:` lines on stdout, before the first `---`. Strip them before piping the render to `kubeconform`. They don't affect `helm install`.

## 4. Object lists

### wallet (`helm template wallet ... -n wallet -f values-local.yaml`)

| Kind | Name | Component | Notes |
|---|---|---|---|
| Service | account | services | |
| Service | notification | services | |
| Service | query | services | |
| Service | transaction | services | |
| Deployment | account | services | writer password |
| Deployment | notification | services | writer password |
| Deployment | query | services | **reader password only**, no writer or owner password |
| Deployment | transaction | services | writer password, `WALLET_ACCOUNT_URL`, **`WALLET_NOTIFICATION_URL=http://notification.wallet.svc.cluster.local:8000`** |
| CronJob | db-reset | db-reset | `suspend: true` (template), `concurrencyPolicy: Forbid`, history limits 5/5, `backoffLimit: 0`, `activeDeadlineSeconds: 120`, `WALLET_RESET_REPLICAS="2"`, superuser and owner passwords only |
| Ingress | wallet | ingress | class `traefik`, 4 Exact + 6 Prefix paths, backend port `http` |
| Job | db-init | db-init | hook `pre-install,pre-upgrade` (unchanged) |

The env vars per command match what the step 6 image's `settings.py` and `cli.py` require, which I read from the pinned image. The values listed are Secret key names, not values.

- `helm lint`: 0 failed (one INFO: icon recommended).
- `kubeconform`: 11 resources, all valid.

**Ingress paths:**

| Type | Path | Service |
|---|---|---|
| Exact | `/api/status/account` | account |
| Exact | `/api/status/transaction` | transaction |
| Exact | `/api/status/query` | query |
| Exact | `/api/status/notification` | notification |
| Prefix | `/api/accounts` | account |
| Prefix | `/api/transfers` | transaction |
| Prefix | `/api/topups` | transaction |
| Prefix | `/api/transactions` | transaction |
| Prefix | `/api/query` | query |
| Prefix | `/api/notifications` | notification |

### loadgen (`helm template loadgen ... -n experiment -f values-local.yaml`)

| Kind | Name |
|---|---|
| Service | loadgen (headless, port `http` 8080) |
| StatefulSet | loadgen |
| Ingress | loadgen-status (class `traefik`, Exact `/api/loadgen/status` to `loadgen:http`) |

- `helm lint`: 0 failed.
- `kubeconform`: 3 resources, all valid.

### observability (render check after 4.5 and 4.6)

- `kubeconform`: 7 resources, all valid.
- `promtool check config` on `prometheus.yml`: SUCCESS. 13 targets: prometheus 1, patroni 3, etcd 3, wallet 4, loadgen 1, haproxy 1.
- The `haproxy` job's port 8404 and `/metrics` exist in the `db-routing` chart (`haproxy.cfg:117`), which I read and did not change.

## 5. Guards' refusals

`wallet`, with `values-local.yaml` unless stated:

| Input | Result |
|---|---|
| `--set dbReset.replicas=null` | `dbReset.replicas must be a whole number, 0 or more (got '<nil>'). Set it per environment: ...` |
| `--set-string dbReset.replicas=2` | refused, `got '2'` (a string, not a number) |
| `--set dbReset.replicas=-1` | refused, `got '-1'` |
| `--set dbReset.replicas=1.5` | refused, `got '1.5'` |
| `values.yaml` only, with a digest set | refused, `got '<nil>'` (the default is empty) |
| `--set dbReset.replicas=0` | renders |

`loadgen` (unchanged guards, re-checked):

| Input | Result |
|---|---|
| `-n wallet` | `loadgen must be installed into namespace 'experiment' ...` |
| no `values-local.yaml` | `loadgen.image.digest must be sha256: followed by 64 hex ...` |

## 6. Dashboard layout (final)

`jq empty`: valid. The 12 panel ids are unique. The file is ASCII, 16,851 bytes. `promtool check rules` accepts all six PromQL expressions that changed or are new. Panel 3 now queries `up{job=~"prometheus|patroni|etcd"}`.

| id | Type | x,y | w x h | Title |
|---|---|---|---|---|
| 1 | stat | 0,0 | 6 x 5 | Current Patroni leader |
| 2 | timeseries | 6,0 | 6 x 5 | PostgreSQL timeline |
| 3 | state-timeline | 12,0 | 12 x 5 | Scrape health |
| 4 | state-timeline | 0,5 | 24 x 8 | Patroni role over time |
| 5 | timeseries | 0,13 | 12 x 8 | Replica replay lag |
| 6 | state-timeline | 12,13 | 12 x 8 | etcd leader |
| 7 | row | 0,21 | 24 x 1 | Services during a run |
| 8 | timeseries | 0,22 | 12 x 8 | Successful requests per second (unit reqps) |
| 9 | timeseries, `stepAfter` | 12,22 | 12 x 8 | Failed requests since start (cumulative) |
| 10 | timeseries, `drawStyle: bars` | 0,30 | 12 x 8 | Database errors |
| 11 | timeseries | 12,30 | 12 x 8 | Load Generator outcomes per second (unit reqps) |
| 12 | state-timeline | 0,38 | 24 x 5 | Scrape health, services |

The row is not collapsed, so its panels sit at the top level of `panels` (Grafana's layout for an open row). Every panel uses the existing datasource `{"type":"prometheus","uid":"prometheus"}`.

## 7. Owner references and history limits (4.7.6)

**What I can state now.** `db-reset.sh` prints the created Job's owner references. With a fake `kubectl` I could only test the script's handling of that output, not the API's behaviour.

**What I expect from reading the source, not yet observed:**
- `kubectl create job --from=cronjob/<name>` sets one owner reference, `CronJob/<name>` with `controller: true`. It also copies `jobTemplate.metadata.labels` and annotations, and adds `cronjob.kubernetes.io/instantiate: manual`.
- The CronJob controller adopts Jobs by that controller reference. It then applies `successfulJobsHistoryLimit` and `failedJobsHistoryLimit` to them, and I expect that to happen even while the CronJob is suspended.

**Not yet verified:** whether the controller prunes while the CronJob is suspended. Phase C (exit check 6) records the printed owner references and whether pruning happened. The limits are 5 and 5, so the script's keep-five pruning is a fallback either way.

## 8. db-reset.sh

- `shellcheck` is clean on `db-reset.sh` and `bootstrap-local.sh`. The executable bit is set (100755).
- **Kubeconfig:** uses `KUBECONFIG` if set, otherwise a private kubeconfig from `kind get kubeconfig --name fyp`. It prints the context.
- **Refusals** (exit 2, nothing created):
  - `loadgen status` cannot be read, or its `state` is not `idle`;
  - or a Job labelled `app.kubernetes.io/name=db-reset` has neither a `Complete` nor a `Failed` condition. This also catches a Job that hasn't started yet, which `.status.active` alone would miss.
- **Wait:** up to 150 s on `time.monotonic_ns()` (D178), polling once a second.
- **Output:** the `reset.completed` or `reset.failed` envelope line from the Job's log, picked out by `event_type`.
- **Exit:** 0 only when the Job is Complete and the event is `reset.completed`; 1 otherwise.
- **Pruning:** keeps the five newest `db-reset-*` Jobs by `creationTimestamp`.
- **Logic test**, against a fake `kubectl` in the scratchpad, not committed:

  | Case | Result |
  |---|---|
  | running | REFUSED, rc 2, nothing created |
  | unfinished Job | REFUSED, rc 2, nothing created |
  | success with six old `db-reset-*` Jobs and one other Job | PASS rc 0; deleted only the oldest `db-reset-*`; the other Job untouched |
  | failed Job | FAIL rc 1 |

## 9. Choices and conflicts the brief did not settle

1. **Conflict: the Job name stamp must be lowercase.** The brief says `db-reset-<UTC YYYYMMDDTHHMMSSZ>`. Kubernetes object names must be lowercase (RFC 1123), so `db-reset-20261114T080634Z` would be rejected. The script uses `date -u +%Y%m%dt%H%M%Sz`, which gives for example `db-reset-20261114t080634z`. The brief's pattern needs the same change.
2. **The `loadgen` chart's version** goes to 0.2.0 and its `appVersion` to `loadgen-0.2.0-78bfa5a`. The brief asks this only for `wallet` (4.3.8), but `appVersion` still named the 0.1.0 image.
3. **`dbReset.replicas` arrived in 4.3.1's commit**, not 4.3.6's, so every commit renders. `dbReset.resources` arrived in 4.3.6.
4. **Labels on the db-reset Job and pod templates.** They carry exactly the three labels from correction 5, plus `app.kubernetes.io/part-of`. They do not carry `managed-by: Helm` or `helm.sh/chart`: the Jobs are made by the script, not by Helm. The CronJob object itself has the chart's full labels.
5. **Bootstrap step 7** applies the namespace manifest with `kubectl apply`, like step 8 does for `experiment`. The Traefik pod's rollout wait is `kubectl -n ingress rollout status deployment/traefik --timeout=300s`.
6. **The Ingress objects** have component labels `ingress` (wallet) and `loadgen` (loadgen-status, the chart's common labels).
7. **The read-only root filesystem comment** in the Query and Notification Deployments says they are first checked in Phase C, not that Phase B checked them.
8. **Not changed, for the user to decide:**
   - `gate-snapshot.sh` (bootstrap step 13) still snapshots only namespace `data`.
   - The bootstrap's closing message does not mention `http://localhost:8088`.

## 10. Next

Tag `p4-s6-b-charts` (local, annotated). The user then confirms that `docs/evidence/` is backed up to Windows and approves the rebuild (Phase C). Phase C rebuilds the cluster from nothing with `bootstrap-local.sh`, then runs Section 5 in order.
