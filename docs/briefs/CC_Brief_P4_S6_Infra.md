# Claude Code brief: services phase step 6, infrastructure side

Save as `docs/briefs/CC_Brief_P4_S6_Infra.md` in `fyp-predictive-failover` (WSL). Written 11 Nov 2026 (Chat 22) from the decision register, plan v1.6 and your context pass `docs/checkpoints/p4-s6-context.md`. Where this brief and the register differ, the register wins. Where this brief and the repository differ, stop and report.

---

## 0. How to work through this brief

1. Read the whole brief before changing anything. List every point where it conflicts with the repository or with itself, and wait for an answer before Phase A. If there are none, say so and start.
2. Work in the three phases of Section 6, in order. Each phase ends at a stop: write the checkpoint report, commit it, tag, and wait. Do not start the next phase until the user replies.
3. Commits follow this repository's style (`<area>: <what> (Dxxx)`), one per numbered item, named paths only (never `git add -A` or `.`). Annotated tags. Notes go in `docs/implementation-notes.md` under headings `## YYYY-MM-DD · P4-S6 · <phase>`. Evidence goes in the git-ignored `docs/evidence/`.
4. The user pushes, runs workflows and runs `pin-image.sh`. You never push, tag remotely, or change AWS or GitHub.
5. Do not change `infra/charts/data-layer/` (D83) or `infra/charts/db-routing/`. Do not upgrade either release.
6. Files keep LF endings and plain ASCII punctuation: straight quotes, no em or en dashes. The one exception is the `·` in the notes headings, which follows the existing convention.
7. When you are unsure between two readings, pick none: ask, or record both in the stop report.
8. Timings on kind are not measurements (D59). Time every wait on the monotonic clock (D178).

## 1. Where things stand

From your context pass, HEAD `d5a707b` (`p4-s5-loadgen`) on 11 Nov 2026:

1. **The kind cluster `fyp` does not exist.** Phase C rebuilds it from scratch, so the database starts empty and the migration 002 concern (D115 note) no longer applies.
2. `docs/evidence/runs/` holds three run folders from step 5. They exist only on this disk. The user copies `docs/evidence/` to the Windows side before Phase C.
3. The `wallet` chart has Account and Transaction only. `transaction` lacks `WALLET_NOTIFICATION_URL`, and the step 6 image refuses to start without it. No `query`, `notification`, `db-reset` or Ingress template exists.
4. `prometheus.yml` has three jobs: `prometheus`, `patroni` and `etcd`. The dashboard `FYP failover overview` has six panels, and the lowest edge is `y + h = 21`.
5. The services' `wallet_requests_total` has labels `route` and `status` only. Scrapes of `/metrics/` count as `route="unmatched"`, probes as `route="/healthz"`. Labelled error counters exist at zero from start-up (D195); `wallet_requests_total` series appear only at their first request.
6. The Load Generator reads A2 (`settings.py:32`), and `READ_NOTE` (`run.py:51`) hard-codes that. Its run routes use the per-route `Local` dependency (`server.py:138`). It serves no L1 route. 34 tests pass.
7. `pin-image.sh --dry-run fyp/wallet-services 0.2.0-256e24e` resolves the expected digest `sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2`.
8. Traefik chart 42.3.2 (appVersion v3.7.17) is at `oci://ghcr.io/traefik/helm/traefik`, OCI manifest digest `sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d`. Its image index `sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a` is the same on ECR Public's mirror and Docker Hub, with `linux/amd64` and `linux/arm64/v8`.
9. Ports 80, 443, 8080 and 8088 are free in WSL and on Windows.
10. Tools: Helm 4.2.2, kubectl 1.36.2, kind 0.33.0, kubeconform 0.7.0, shellcheck 0.9.0, jq 1.7, uv 0.12.19. `yq`, `gh` and `actionlint` are missing.

## 2. Decisions this brief rests on

Earlier entries (Volume 2): D73 and D131 (digests from CI, pinning), D75 (multi-arch), D79 (namespaces outside charts), D95 and D96 (static scrape targets, 5 s), D97 (Grafana provisioning), D102 and D176 (install-only bootstrap, release-state check), D118 (reset never overlaps a run), D125 and D172 (wallet chart, hook pattern), D126 and D180 (Load Generator chart, localhost run routes), D128 (measured traffic bypasses the Ingress), D129 (Ingress on kind), D130 (scrape jobs), D139 and D173 (control-plane placement on kind), D175 (wallet chart names, pod settings), D184 (Load Generator image and scripts), D190 (`db-reset`), D192 (path-only Ingress rules), D193 (per-command settings), D195 (labelled counters at zero), D198 (meeting 2 shows the run in Grafana).

New in Chat 22 (11 Nov 2026), chosen by the user. The register entries are written when the step closes.

| ID | Decision |
|---|---|
| D199 | Traefik is the ingress controller on kind (closes OQ54). Release `traefik` in namespace `ingress`, chart 42.3.2 installed from `oci://ghcr.io/traefik/helm/traefik` pinned by OCI manifest digest, with `--skip-crds`. Image from ECR Public's mirror, pinned by hand in its values file (the D99 pattern). Only the Kubernetes Ingress provider is on; it watches `wallet` and `experiment`, uses strict prefix matching, and its IngressClass `traefik` is not the cluster default. No version checks, no dashboard. Only the `web` entry point is exposed; `websecure`, `traefik` and `metrics` keep listening inside the pod |
| D200 | On kind, Traefik's `web` entry point binds host port 8088 on `fyp-control-plane`, and kind maps `127.0.0.1:8088` to it. The Service is `ClusterIP`. The wallet UI's Vite target becomes `http://localhost:8088` |
| D201 | The Load Generator serves L1, `GET /api/loadgen/status`, returning the contract's `LoadgenStatus` to any client (closes OQ56). A second Ingress, in the `loadgen` chart, routes that one `Exact` path to Service `loadgen`. The run routes stay local-only |
| D202 | The Load Generator 0.2.0 reads through Q2 (`/api/query/accounts/{account_id}`) by program default, and its manifest note says so |
| D203 | Scrape jobs `wallet` (four static targets with a `service` label, path `/metrics/`), `loadgen` and `haproxy` (builds D130) |
| D204 | A new row on `FYP failover overview` for meeting 2 (D198): successful request rate by service, failed requests since start by service and status (cumulative), database errors by service and code, Load Generator outcomes, and scrape health of the new targets |
| D205 | `db-reset` is a suspended CronJob in the `wallet` chart, started only by `infra/scripts/db-reset.sh`, which refuses unless the Load Generator is idle. Wiring it into `loadgen-run.sh` waits for step 7 |

## 3. Scope

**In:** the Load Generator's L1 route, Q2 reads and version 0.2.0; the `wallet` chart's Query, Notification, `db-reset` CronJob and Ingress; the `loadgen` chart's Ingress; Traefik's namespace, values and bootstrap step; the kind port mapping; the scrape jobs and the dashboard row; `db-reset.sh`; a rebuild and the exit checks.

**Out:** switchover runs and the D133 tests (step 7); the pre-run gate and wiring the reset into `loadgen-run.sh` (step 7); analysis code; scraping Traefik; EKS values; the application repository; any change to `data-layer` or `db-routing`.

## 4. Specification

### 4.1 Load Generator 0.2.0 (D201, D202)

1. `server.py`: a new route `GET /api/loadgen/status` with `response_model=LoadgenStatus` (imported from `wallet_contract.models.loadgen`), built from `Controller.status()`. It has **no** `Local` dependency. Declaring the parent model as `response_model` makes FastAPI drop `RunStatus`'s extra fields, so only `state`, `run_id`, `ends_at` and `checked_at` leave the pod. Claude checked this with FastAPI 0.141.1 and pydantic 2.13.5: the route returned exactly those four keys, while a `Local` route returned 403 to a non-local client.
2. `settings.py`: `DEFAULT_READ_URL = "http://query.wallet.svc.cluster.local:8000/api/query/accounts/{account_id}"`, with the comment changed to Q2. Keep `LOADGEN_READ_URL` as an override.
3. `run.py`: `READ_NOTE` says balance reads call Q2 on the Query Service, which reads a replica through `wallet_ro` and refuses a primary with 503 (D185).
4. `pyproject.toml` version `0.2.0`, then `uv lock`.
5. Tests:
   - L1 answers a non-local client with exactly the four contract fields, `idle` before a run and `running` with a `run_id` during one;
   - every run route still answers 403 to a non-local client;
   - the default read URL is the Q2 form and contains `{account_id}`;
   - the manifest's read target and note match the Q2 URL.

### 4.2 Traefik (D199, D200)

1. `infra/manifests/namespace-ingress.yaml`: Namespace `ingress`, label `app.kubernetes.io/part-of: fyp-predictive-failover`.
2. `infra/ingress/traefik-values.yaml` (shared), with a header comment naming the chart reference and digest:

   ```yaml
   deployment:
     replicas: 1
   updateStrategy:
     type: RollingUpdate
     rollingUpdate:
       maxUnavailable: 1
       maxSurge: 0
   ingressClass:
     enabled: true
     isDefaultClass: false
   providers:
     kubernetesCRD:
       enabled: false
     kubernetesIngress:
       enabled: true
       namespaces: [wallet, experiment]
       strictPrefixMatching: true
       # The Service lives in `ingress`, outside the watched namespaces, so
       # Traefik could not read it to fill the Ingress status. An empty
       # ADDRESS in `kubectl get ingress` is expected.
       publishedService:
         enabled: false
     kubernetesGateway:
       enabled: false
   api:
     dashboard: false
   global:
     checkNewVersion: false
     sendAnonymousUsage: false
   ports:
     websecure:
       expose:
         default: false
   service:
     spec:
       type: ClusterIP
   resources:
     requests:
       cpu: 50m
       memory: 64Mi
     limits:
       memory: 256Mi
   ```

   Check every key against the pulled chart's `values.yaml` and `values.schema.json`, and report any the schema rejects. Leave the probes, security contexts and `log` at their defaults.
3. `infra/ingress/traefik-values-local.yaml` (kind only):

   ```yaml
   image:
     # public.ecr.aws/docker/library/traefik:v3.7.17, index lists linux/amd64 + linux/arm64.
     # Checked with `docker buildx imagetools inspect` on 11 Nov 2026.
     registry: public.ecr.aws/docker/library
     repository: traefik
     digest: sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a
   versionOverride: v3.7.17
   ports:
     web:
       hostPort: 8088
   nodeSelector:
     node-role.kubernetes.io/control-plane: ""
   tolerations:
     - key: node-role.kubernetes.io/control-plane
       operator: Exists
       effect: NoSchedule
   ```

   Re-run the `imagetools inspect` before committing and confirm the digest and both platforms.
4. `infra/local/kind-fyp.yaml`: on the control-plane node only, add

   ```yaml
   extraPortMappings:
     - containerPort: 8088
       hostPort: 8088
       listenAddress: "127.0.0.1"
       protocol: TCP
   ```

   End the file with a newline.
5. `bootstrap-local.sh`: a new step right after `observability`, "Namespace 'ingress' and Helm release 'traefik'". It applies the namespace manifest, then through `needs_install` runs

   ```bash
   helm install traefik "${TRAEFIK_CHART}" -n ingress --skip-crds \
     -f "${REPO_ROOT}/infra/ingress/traefik-values.yaml" \
     -f "${REPO_ROOT}/infra/ingress/traefik-values-local.yaml" --timeout 5m
   ```

   Then it runs `rollout status deployment/traefik --timeout=300s`. `TRAEFIK_CHART` is a `readonly` near the top of the script, set to `oci://ghcr.io/traefik/helm/traefik@sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d`, with a comment naming version 42.3.2. Renumber the steps (13 in all) and the header comment. The `wallet` step's rollout wait covers all four Deployments.
6. Static checks: `helm template` of the pinned chart with both values files and `--kube-version 1.36.4`. Report:
   - the rendered objects;
   - the args;
   - the container ports with `hostPort`;
   - the image reference;
   - that no CRD-provider argument and no `--api.dashboard=true` remain;
   - the IngressClass annotation `is-default-class: "false"`;
   - `--providers.kubernetesingress.namespaces=wallet,experiment`.

   Then `kubeconform` on the render.

### 4.3 `wallet` chart (D193, D205, D192)

1. `_helpers.tpl`: add `wallet.notificationUrl` = `http://notification.wallet.svc.cluster.local:8000`. Add a guard: `dbReset.replicas` must be an integer of 0 or more, and the render fails if it is missing.
2. `transaction-deployment.yaml`: add `WALLET_NOTIFICATION_URL` from the helper.
3. `query-deployment.yaml` and `query-service.yaml`, copied from Account: `args: ["query"]`, `WALLET_POOL_HOST`, `WALLET_POOL_PORT` and `WALLET_READER_PASSWORD` from key `reader-password`. **No writer password** (D193).
4. `notification-deployment.yaml` and `notification-service.yaml`, copied from Account: `args: ["notification"]`, pool host and port, writer password.
5. Every Deployment keeps `app.kubernetes.io/component: services`, so `loadgen-run.sh` and `wallet-check.sh` find all four.
6. `db-reset-cronjob.yaml`: a plain resource, not a hook.

   ```yaml
   apiVersion: batch/v1
   kind: CronJob
   metadata:
     name: db-reset
   spec:
     suspend: true            # never runs on a schedule; db-reset.sh starts it (D125, D205)
     schedule: "0 0 1 1 *"    # required by the API, never used while suspended
     concurrencyPolicy: Forbid
     successfulJobsHistoryLimit: 5
     failedJobsHistoryLimit: 5
     jobTemplate:
       metadata:
         labels:              # copied to Jobs made by `create job --from=cronjob`
           app.kubernetes.io/name: db-reset
           app.kubernetes.io/instance: wallet
           app.kubernetes.io/component: db-reset
       spec:
         backoffLimit: 0
         activeDeadlineSeconds: 120
         template:
           spec:
             restartPolicy: Never
             # pod and container settings as db-init (D175 item 5, placement)
             containers:
               - name: db-reset
                 args: ["db-reset"]
                 env: WALLET_INIT_HOST, WALLET_INIT_PORT, WALLET_SUPERUSER_PASSWORD,
                      WALLET_OWNER_PASSWORD, WALLET_RESET_REPLICAS (from values)
   ```

   `suspend: true` is written in the template, never taken from values. `WALLET_RESET_TIMEOUT_S` is not set (default 60). `values.yaml` gets `dbReset.replicas` empty plus `dbReset.resources`; `values-local.yaml` sets `dbReset.replicas: 2`.
7. `ingress.yaml`: Ingress `wallet`, `ingressClassName: traefik`, no `host:`, backend port by name `http`:
   - `Exact`: `/api/status/account`, `/api/status/transaction`, `/api/status/query`, `/api/status/notification`;
   - `Prefix`: `/api/accounts` (account), `/api/transfers`, `/api/topups` and `/api/transactions` (transaction), `/api/query` (query), `/api/notifications` (notification);
   - nothing for `/internal`, `/healthz` or `/metrics/`.
8. `Chart.yaml`: version `0.2.0`, appVersion `wallet-services-0.2.0-256e24e`.
9. The digest: the user runs `pin-image.sh fyp/wallet-services 0.2.0-256e24e` after stop 1.
10. Static checks: `helm lint`, and `helm template` with `values-local.yaml` listing every object. Check that `query` has no writer password and `transaction` has the notification URL. Then `kubeconform`. Finally, the guard refusing a missing `dbReset.replicas`.

### 4.4 `loadgen` chart (D201)

1. `ingress.yaml`: Ingress `loadgen-status` in `experiment`, `ingressClassName: traefik`, no `host:`, one `Exact` rule `/api/loadgen/status` to Service `loadgen`, port `http`.
2. Update the Service's comment: it now also carries L1 for the Ingress.
3. After stop 1, the user runs `pin-image.sh fyp/loadgen 0.2.0-<sha7>`.
4. Static checks as in 4.3.

### 4.5 Scrape jobs (D203)

Add to `files/prometheus.yml`, in the D95 style. Claude checked this block with `promtool` 3.13.2 (`check config`: valid):

```yaml
  # Wallet services (D130, D203). One target per Service; the `service` label
  # names the service in panels. Path with the trailing slash: /metrics is a
  # Starlette mount and answers 307.
  - job_name: wallet
    metrics_path: /metrics/
    static_configs:
      - targets: ["account.wallet.svc.cluster.local:8000"]
        labels: {service: account}
      - targets: ["transaction.wallet.svc.cluster.local:8000"]
        labels: {service: transaction}
      - targets: ["query.wallet.svc.cluster.local:8000"]
        labels: {service: query}
      - targets: ["notification.wallet.svc.cluster.local:8000"]
        labels: {service: notification}

  # Load Generator, headless Service, one pod (D180).
  - job_name: loadgen
    metrics_path: /metrics
    static_configs:
      - targets: ["loadgen.experiment.svc.cluster.local:8080"]
        labels: {pod: loadgen-0}

  # HAProxy's built-in exporter on the stats frontend, one replica (D105).
  - job_name: haproxy
    metrics_path: /metrics
    static_configs:
      - targets: ["haproxy.data.svc.cluster.local:8404"]
        labels: {service: haproxy}
```

### 4.6 Dashboard row (D204)

Edit `files/dashboards/failover-overview.json`:

1. Panel 3 (`Scrape health`) becomes `up{job=~"prometheus|patroni|etcd"}`, so its height still fits.
2. A `row` panel at `y: 21` titled `Services during a run`, then these panels with new unique ids. Use the existing datasource object, and `[20s]` rate windows, which give four scrapes (D96):

| Title | Type | Query | Notes |
|---|---|---|---|
| Successful requests per second | timeseries | `sum by (service) (rate(wallet_requests_total{job="wallet", status=~"2..", route!~"unmatched\|/healthz"}[20s]))` | One line per service |
| Failed requests since start | timeseries, stepped | `sum by (service, status) (wallet_requests_total{job="wallet", status=~"5..", route!~"unmatched\|/healthz"}) or on() vector(0)` | Cumulative on purpose, see below. `or on()`, not a bare `or`: one 0 line until the first failure, then the real series |
| Database errors | bars | `sum by (service, code) (increase(wallet_db_errors_total{job="wallet"}[20s]))` | Series exist at zero (D195) |
| Load Generator outcomes per second | timeseries | `sum by (op, outcome) (rate(loadgen_requests_total{job="loadgen"}[20s]))` | The instrument's own view |
| Scrape health, services | state-timeline | `up{job=~"wallet\|loadgen\|haproxy"}` | |

The `\|` in the table is Markdown escaping; the PromQL has a plain `|`. Claude checked these queries with `promtool check rules` 3.13.2 (valid syntax).

Why the failed-request panel is cumulative: a `wallet_requests_total{status="503"}` series is born at the first 503, during the outage. `rate()` and `increase()` take a new series' first sample as its baseline, so the first failover after a pod starts would show little or nothing. A cumulative count shows the step whatever its first sample was. The other two failure sources, `wallet_db_errors_total` and `loadgen_requests_total`, are pre-created at zero, so their rates are safe.

Validate the file with `jq`, check that ids are unique, and report the final `gridPos` of every panel.

### 4.7 `infra/scripts/db-reset.sh` (D205, D118)

1. It follows D144 item 7's kubeconfig rule and prints the context.
2. It refuses, writing nothing, if `kubectl -n experiment exec loadgen-0 -- loadgen status` does not show `idle`, or if a Job with label `app.kubernetes.io/name=db-reset` is still active.
3. It creates `db-reset-<UTC yyyymmddthhmmssz>` (lower case, RFC 1123) with `kubectl -n wallet create job --from=cronjob/db-reset`.
4. It waits for `Complete` or `Failed`, up to 150 s.
5. It prints the `reset.completed` or `reset.failed` line from the Job's log, and exits 0 or 1.
6. It keeps the five newest `db-reset-*` Jobs and deletes older ones, as a fallback to the CronJob's own history limits. Report whether `kubectl create job --from=cronjob` sets an owner reference to the CronJob, and whether the CronJob's history limits then apply.
7. `shellcheck` clean, executable bit set.

## 5. Exit checks (Phase C, on a cluster rebuilt from scratch)

Save every output under `docs/evidence/p4-s6/`.

1. **Bootstrap.**
   - `bootstrap-local.sh` from no cluster exits 0, with every release `deployed` at revision 1.
   - The `db-init` log shows `migrations_applied` 2 and `accounts_inserted` 1000.
   - `kubectl get crd` lists no `traefik.io` or `hub.traefik.io` CRD.
   - IngressClass `traefik` has `is-default-class: "false"`.
   - The Traefik pod runs on `fyp-control-plane`.
   - `docker port fyp-control-plane` shows 8088 bound to 127.0.0.1 only, and the only other mapping is kind's own 6443.
   - Traefik's log since start has no error-level lines.
2. **Services.** All four wallet Deployments are Ready with 0 restarts. `kubectl -n wallet get cronjob db-reset -o jsonpath='{.spec.suspend}'` prints `true`.
3. **Prometheus.** Through a port-forward, `/api/v1/targets` shows every target `up`, 13 in all: 1 prometheus, 3 patroni, 3 etcd, 4 wallet, 1 loadgen, 1 haproxy. List them.
4. **Ingress, from WSL** against `http://127.0.0.1:8088`. Record every status code.

   | Request | Expected |
   |---|---|
   | each of the four S1 paths | 200 |
   | Q2 for seed account 1, `b26e716d-611b-5249-80e3-ef020da47b16` | 200 |
   | Q1 | 200, five named accounts first |
   | N2 for that account | 200 |
   | `POST /internal/notifications` | 404 |
   | `/healthz` and `/metrics/` | 404 |
   | `/api/accountsX` | 404 (strict prefix) |
   | `/api/loadgen/status` | 200, exactly four fields, `idle` |
   | `/runs/current` | 404 |

5. **Ingress, from Windows.** Ask the user to run `Invoke-RestMethod http://localhost:8088/api/loadgen/status`. Then they start the wallet UI with `WALLET_API_TARGET=http://localhost:8088` and confirm that balances load (a screenshot goes to evidence).
6. **Reset.**
   - Take a snapshot hash of `accounts` (every column, ordered by `id`) and the counts of `transactions` and `notifications`, read on the primary through a Patroni pod.
   - Dirty the database with `wallet-check.sh burst` (transfers, so N1 writes notifications) and confirm the counts are above zero.
   - Run `db-reset.sh`: the hash equals the fresh one, both counts are 0, and the event shows `replicas_caught_up` 2.
   - A second run reports zeros.
   - Record whether the CronJob controller pruned `db-reset-*` Jobs while the CronJob was suspended.
7. **Load Generator 0.2.0.** Run `loadgen-run.sh steady 120`.
   - The manifest's read target is the Q2 URL with the new note.
   - Every `balance_read` is `ack`, and no `query.refused` appears in the Query Service log.
   - While it runs, `/api/loadgen/status` through the Ingress shows `running` with the run ID. The user confirms the wallet UI shows its frozen state, then reloads after the run.
   - While it runs, `db-reset.sh` refuses without creating a Job.
   - Record the run's send lag (p50, p99, max) and peak `in_flight` from `loadgen report`, with the wallet UI polling L1 throughout, and compare them with step 5's steady run (p99 2.446 ms, max 6.416 ms).
   - After the run, `db-reset.sh` succeeds.
   - Copy the run folder out as usual.
8. **Dashboard.** A screenshot of the new row after the run. The success and Load Generator panels show traffic. The failure panels stay flat (no fault was injected): Failed requests since start shows its single 0 line, and Database errors shows its pre-created zeros.
9. **Idempotence.** A second `bootstrap-local.sh` run changes nothing: same pod UIDs, restarts and Helm revisions.

## 6. Phases and stops

### Phase A: Load Generator 0.2.0

1. Commit this brief and the context pass report, and start the P4-S6 notes.
2. Record the tool check in the notes.
3. 4.1, with its tests, in commits per item.
4. Stop and ask the user to push `main`. The push triggers `loadgen-image`. When they report the run, record the tag `0.2.0-<sha7>` and the index digest. A failed run is fixed and pushed again; count the CI loops.

**Stop 1:** report `docs/checkpoints/p4-s6-a.md`, with:
- the route table as built;
- one L1 response body;
- test counts;
- the image tag and digest.

Tag `p4-s6-a-loadgen`. Then the user runs both `pin-image.sh` commands (4.3 item 9, 4.4 item 3) and commits nothing else.

### Phase B: charts, Traefik, scrape config, dashboard, scripts

1. Check that both pins landed (`git log -2 -- infra/charts/*/values-local.yaml`).
2. 4.2 to 4.7, one commit per item, with every static check in its section.
3. `shellcheck` on `bootstrap-local.sh` and `db-reset.sh`.

**Stop 2:** report `docs/checkpoints/p4-s6-b.md`, with:
- the Traefik render findings;
- the object lists of all three charts;
- the guards' refusals;
- the final dashboard layout;
- the owner-reference finding from 4.7.

Tag `p4-s6-b-charts`. The user then confirms `docs/evidence/` is backed up to Windows and approves the rebuild.

### Phase C: rebuild and exit checks

1. Before the rebuild, in one commit: the panel 9 query change (4.6), re-checked with `jq` and `promtool check rules`, and the bootstrap's closing message naming `http://localhost:8088` as the wallet UI's `WALLET_API_TARGET`.
2. `bootstrap-local.sh` from no cluster.
3. Section 5, in order. Stop at the first failure, report it with its evidence, and wait.

**Stop 3:** report `docs/checkpoints/p4-s6-c.md` with every check, its evidence path and its verdict. Tag `p4-s6-plumbing` once the user confirms.

## 7. Common mistakes

1. **Leaving the default rolling update on a host-port pod.** With `maxSurge: 1`, the new Traefik pod cannot schedule on the node whose port 8088 the old pod still holds, and a later `helm upgrade` waits forever. Use `maxSurge: 0, maxUnavailable: 1`.
2. **Leaving `listenAddress` at its default.** kind then binds `0.0.0.0:8088`, which exposes the cluster, and Grafana's anonymous viewer (D97), to the local network.
3. **Skipping the CRDs but leaving the CRD provider on, or the other way round.** Traefik then logs errors for resources it cannot watch. Both go together.
4. **Leaving `strictPrefixMatching` off.** Traefik then matches `/api/accounts` against `/api/accountsX`, which the Ingress specification does not allow.
5. **Turning on native load balancing.** `loadgen` is a headless Service with no cluster IP, so Traefik must route to its endpoints, which is the default.
6. **Pointing an Ingress at a Service in another namespace.** The field does not exist. That is why L1 has its own Ingress in `experiment`.
7. **Plotting `rate()` of a series born during the outage.** It shows little or nothing, so failed requests are plotted cumulatively (4.6).
8. **Giving the Query pod the writer password** (D193).
9. **Comparing the chart's OCI manifest digest with the `.tgz` checksum.** The two differ by design.
10. **Taking `suspend` from values, or dropping it.** A CronJob that runs on a schedule wipes the database under a run.
11. **Running a reset during a run or a check** (D118). `db-reset.sh` refuses during a run; do not work around it.
12. **Confusing the ports.** The `web` entry point listens on 8000 inside the pod. 8088 is the host port on the node and on the machine. 8080 is the Load Generator.
13. **Editing `data-layer` or `db-routing`, or upgrading either release.**
14. **Committing with `git add -A`.**
