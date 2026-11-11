# P4-S6 context pass: infrastructure side

Read-only context pass (D143) for services phase step 6. Run on 2026-11-11 in WSL at the repository root. Scratch work was in `/tmp/p4s6-ctx` (deleted afterwards). Nothing was written to the cluster, AWS or GitHub.

**Headline: the kind cluster `fyp` does not exist.** `kind get clusters` prints `No kind clusters found.` and no `fyp-*` container exists, running or stopped. Every check that needs the live cluster (sections 3, 4.2, 8.4, 8.5 live scrapes, 11.2 live Secrets, 11.3) could not be done. Wherever possible the report gives the equivalent from the repository or from offline tests instead, and says so. The P4-S5 Phase C notes record the same pattern: "no kind cluster existed after a PC restart".

Kubeconfig: `KUBECONFIG` was unset, so the private pattern was used (`kind get kubeconfig --name fyp > /tmp/p4s6-ctx/kubeconfig`). It failed: `ERROR: could not locate any control plane nodes for cluster named 'fyp'`. No context was used.

---

## 1. Repository state

### 1.1 Branch, HEAD, status, remote

```
$ git branch --show-current          -> main
$ git rev-parse HEAD                 -> d5a707b0df93f70d7cd674a62820a9ceb4343697
$ git status --short                 -> (empty)
$ git fetch -q origin; git rev-parse main origin/main
d5a707b0df93f70d7cd674a62820a9ceb4343697
d5a707b0df93f70d7cd674a62820a9ceb4343697
```

`main` matches `origin/main`.

### 1.2 Last 10 commits

```
$ git log --oneline -10
d5a707b docs: P4-S5 Phase C checkpoint and implementation notes
aa1b259 docs: P4-S5 Phase B checkpoint and implementation notes
a93ab0f loadgen-run.sh: drive one steady or switchover run end to end, copy it out, print a verdict per exit check (D133, D183)
0a422f0 bootstrap-local.sh: step 11/12 loadgen release with needs_install (D176, D180)
fc5ea0c loadgen chart: StatefulSet with a retained run volume, headless Service, guards (D180, D184)
b91e339 docs: P4-S5 Phase A checkpoint and implementation notes
25a6722 loadgen: pin fyp/loadgen 0.1.0-6dc5730 (pin-image.sh)
6dc5730 ci: loadgen test step records its Python version in the job summary
90c868f loadgen: manifest records the client timeout per phase, with its semantics, read back from the live client (D182)
8acffe3 loadgen report: send rate is (sent - 1) / span, since N sends span N - 1 intervals
```

### 1.3 `p4-s5-*` tags

```
$ for t in $(git tag -l 'p4-s5-*'); do echo "$t $(git rev-parse $t^{commit})"; done
p4-s5-a-image  b91e339e0ed343daa9fe64c834dd7e99e0665319
p4-s5-b-chart  aa1b2597f0fb0a808888af88844009c7941aa467
p4-s5-loadgen  d5a707b0df93f70d7cd674a62820a9ceb4343697

$ git ls-remote --tags origin 'p4-s5-*'
7afcd1ed...  refs/tags/p4-s5-a-image
b91e339e...  refs/tags/p4-s5-a-image^{}
3448c909...  refs/tags/p4-s5-b-chart
aa1b2597...  refs/tags/p4-s5-b-chart^{}
2dd26d67...  refs/tags/p4-s5-loadgen
d5a707b0...  refs/tags/p4-s5-loadgen^{}
```

All three are annotated, all three are on `origin`, and each peels to the same commit locally and remotely. `p4-s5-loadgen` is HEAD.

### 1.4 Last entry in `docs/implementation-notes.md`

```
$ grep -n '^## ' docs/implementation-notes.md | tail -1
338:## 2026-11-08 . P4-S5 . Phase C
```
(The separators in that heading are U+00B7 MIDDLE DOT; shown here as `.` to keep this file ASCII.)

---

## 2. Tools

| Tool | Version |
|---|---|
| helm | v4.2.2+gb05881c |
| kubectl | client v1.36.2 (Kustomize v5.8.1) |
| kind | v0.33.0 go1.26.7 linux/amd64 |
| docker | client 29.1.3 / server 29.1.3 |
| docker buildx | v0.30.1-desktop.1 |
| shellcheck | 0.9.0 |
| kubeconform | v0.7.0 |
| jq | 1.7 |
| uv | 0.12.19 |
| curl | 8.5.0 |

`yq`, `gh` and `actionlint` are still missing (`command -v` finds none).

---

## 3. Cluster state

**Not possible: the cluster does not exist.** Items 3.1 to 3.5 could not be checked.

- 3.1 nodes, 3.2 `helm list -A`, 3.3 pods, 3.4 running image digests: no API server.
- 3.5 `schema_migrations`: **cannot say whether migration 002 is recorded.** The database that recorded it (per the context section) went with the cluster. A fresh bootstrap starts from an empty data volume, so `db-init` from either image would meet an empty database. This changes the D115 concern in context item 6 (see section 12).
- 3.6 `/runs` in `loadgen-0`: the pod and its volume are gone. Local copies:

```
$ ls docs/evidence/runs/
r-20261105T152723Z-b9ce   (acks.jsonl, manifest.json, clockwatch.txt)
r-20261108T105421Z-926c   (acks.jsonl, manifest.json, clockwatch.txt)
r-20261108T110908Z-8b20   (acks.jsonl, manifest.json, clockwatch.txt)
```

Every run ID mentioned in `docs/checkpoints/*.md` is one of these three, so no run named in a checkpoint was lost with the cluster. Whether any later, unnamed run existed only in the cluster cannot be checked now.

**`docs/evidence/` is gitignored** (`.gitignore:1: docs/evidence`). `git ls-files docs/evidence/runs` is empty, so these three folders exist only on this disk.

---

## 4. kind config and host ports

### 4.1 `infra/local/kind-fyp.yaml` (full)

```yaml
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
name: fyp
nodes:
  - role: control-plane
    image: kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed
  - role: worker
    image: kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed
    labels: { topology.kubernetes.io/zone: ap-southeast-1a }
  - role: worker
    image: kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed
    labels: { topology.kubernetes.io/zone: ap-southeast-1b }
  - role: worker
    image: kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed
    labels: { topology.kubernetes.io/zone: ap-southeast-1c }
```

No `extraPortMappings` today, and no extra label on the control-plane node. The file has no trailing newline.

### 4.2 `docker port`

Not possible: no `fyp-control-plane` or `fyp-worker*` container exists.

### 4.3 Ports 80, 443, 8080, 8088

```
$ ss -ltnp | grep -E ':(80|443|8080|8088)\b'
(nothing)  -> none listening in WSL

$ powershell.exe -NoProfile -Command "foreach($p in 80,443,8080,8088){ Get-NetTCPConnection -State Listen -LocalPort $p -ErrorAction SilentlyContinue ... }"
80 not listening
443 not listening
8080 not listening
8088 not listening
```

The Windows check worked. The plain `Get-NetTCPConnection -LocalPort 80,443,8080,8088` form in the brief returned exit 1 with no output (the cmdlet errors when nothing matches), so the loop above was used to tell "none" from "failed".

### 4.4 `extraPortMappings` with `listenAddress` in kind v0.33.0

kind has no offline schema command (`kind create cluster --help` lists only `--config`). The field tags compiled into the `kind` binary give the accepted keys:

```
$ strings $(command -v kind) | grep -E 'extraPortMappings|listenAddress|containerPort|hostPort|protocol'
ExtraPortMappings  yaml:"extraPortMappings,omitempty"
ListenAddress      yaml:"listenAddress,omitempty"
ContainerPort      yaml:"containerPort,omitempty"
HostPort           yaml:"hostPort,omitempty"
Protocol           yaml:"protocol,omitempty"
```

The binary also contains the messages `invalid containerPort` and `invalid hostPort`. So in this version a node's `extraPortMappings` entry takes `containerPort`, `hostPort`, `listenAddress` and `protocol`. Default values and the documented example could not be checked offline.

---

## 5. `bootstrap-local.sh`

### 5.1 Steps as printed, with start line

| Printed | Line |
|---|---|
| `Checking tools` | 81 |
| `1/12 kind cluster 'fyp'` | 88 |
| `2/12 Namespace 'data' and Patroni Secret` | 106 |
| `3/12 Helm release 'data-layer'` | 110 |
| `4/12 Waiting for etcd and Patroni` | 118 |
| `5/12 Namespace 'monitoring' and Grafana Secret` | 146 |
| `6/12 Helm release 'observability'` | 150 |
| `7/12 Namespace 'experiment'` | 159 |
| `8/12 Namespace 'wallet' and wallet Secrets` | 163 |
| `9/12 Helm release 'db-routing'` | 168 |
| `10/12 Helm release 'wallet'` | 177 |
| `11/12 Helm release 'loadgen'` | 189 |
| `12/12 Evidence snapshot` | 200 |

The header comment (lines 3 to 15) lists the same 12 steps. Step 1 runs `kind create cluster --config infra/local/kind-fyp.yaml --wait 180s` only if `kind get clusters` lacks `fyp`, so a changed kind config takes effect only on a new cluster. Namespaces: `data` and `wallet` come from the secret scripts, `experiment` from `kubectl apply -f infra/manifests/namespace-experiment.yaml` (line 161), and `monitoring` from `create-grafana-secret.sh`.

### 5.2 `needs_install` and the installs

`release_state` (lines 48 to 61) runs `helm status <name> -n <ns> -o json`. It prints `.info.status`, or `absent` on `release: not found`, and stops on any other error. `needs_install` (lines 65 to 77): `absent` returns 0 (install), `deployed` prints a skip line and returns 1, and anything else prints `helm status/history` and `helm uninstall` hints and exits 1. Releases are only ever installed, never upgraded (header lines 17 to 20).

| Release | Install command | Readiness wait after |
|---|---|---|
| `data-layer` | `helm install data-layer infra/charts/data-layer -n data -f values-local.yaml` (no `--timeout`, no `--wait`) | `rollout status statefulset/etcd --timeout=300s`, `statefulset/patroni --timeout=600s`, then a loop on Patroni REST `/cluster` through the API proxy until 1 leader + 2 streaming (600 s) |
| `observability` | `helm install observability infra/charts/observability -n monitoring -f values-local.yaml` | `rollout status statefulset/prometheus`, `deployment/grafana`, 300 s each |
| `db-routing` | `helm install db-routing infra/charts/db-routing -n data -f values-local.yaml` | `rollout status deployment/haproxy`, `deployment/pgbouncer`, 300 s each |
| `wallet` | `helm install wallet infra/charts/wallet -n wallet -f values-local.yaml --timeout 5m` (no `--wait`; Helm 4 waits for the pre-install hook, comment lines 178 to 180) | `rollout status deployment/account`, `deployment/transaction`, 300 s each |
| `loadgen` | `helm install loadgen infra/charts/loadgen -n experiment -f values-local.yaml --timeout 5m` | `rollout status statefulset/loadgen --timeout=300s` |

Tools checked at the start (line 82): `docker kind kubectl helm openssl git jq`, then `docker info`.

### 5.3 Remote chart: where a fetch would happen, and Helm 4.2.2 tests

Today every chart path is `${REPO_ROOT}/infra/charts/...` (lines 36 to 40). The script makes network fetches only through `kind create cluster` (node image) and image pulls by the kubelet. No step fetches a chart.

Tests were run with `HELM_CACHE_HOME`, `HELM_CONFIG_HOME` and `HELM_DATA_HOME` pointed into `/tmp/p4s6-ctx`, so the user's Helm config was not touched. `helm repo add` was not used.

```
$ helm show chart oci://ghcr.io/traefik/helm/traefik
Pulled: ghcr.io/traefik/helm/traefik:42.3.2
Digest: sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d
... version 42.3.2, appVersion v3.7.17

$ helm show chart oci://ghcr.io/traefik/helm/traefik --version 42.3.2
Pulled: ghcr.io/traefik/helm/traefik:42.3.2
Digest: sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d

$ helm show chart oci://ghcr.io/traefik/helm/traefik@sha256:89dc66ba...bbc9d
Pulled: ghcr.io/traefik/helm/traefik@sha256:89dc66ba...bbc9d       <- accepted
$ helm show chart oci://ghcr.io/traefik/helm/traefik:42.3.2@sha256:89dc66ba...bbc9d
Pulled: ghcr.io/traefik/helm/traefik@sha256:89dc66ba...bbc9d       <- tag@digest also accepted
$ helm show chart oci://ghcr.io/traefik/helm/traefik@sha256:0000...0000
Error: failed to perform "FetchReference" on source: ...: not found   <- a wrong digest is refused

$ helm pull oci://ghcr.io/traefik/helm/traefik@sha256:89dc66ba...bbc9d --untar -d /tmp/p4s6-ctx/chart
Pulled: ghcr.io/traefik/helm/traefik@sha256:89dc66ba...bbc9d
Digest: sha256:89dc66ba...bbc9d
$ ls /tmp/p4s6-ctx/chart
traefik
traefik@sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d   <- empty directory

$ helm pull oci://ghcr.io/traefik/helm/traefik --version 42.3.2 -d /tmp/p4s6-ctx/tgz
-> traefik-42.3.2.tgz, 279,272 bytes, sha256sum dbd2ab973f208b27991887f71cf532c309cc1df63bd31671b77a1f2603d339dd
```

Findings:
- Helm 4.2.2 accepts a chart reference pinned by digest, alone or after a tag, and refuses an unknown digest.
- The digest Helm reports, `sha256:89dc66ba...`, is the OCI manifest digest. It is not the sha256 of the `.tgz` (`dbd2ab97...`). A brief that pins one must not compare it with the other.
- `--untar` with a digest reference works, but also leaves an **empty directory named `traefik@sha256:<digest>`** beside `traefik/`. A vendoring step would need to remove it or untar elsewhere.
- The untarred chart is 1.9 MB (`du -sh`), mostly `crds/`.

### 5.4 Kubeconfig context selection (D144 item 7)

- `bootstrap-local.sh` (lines 95 to 100) **always** creates a private kubeconfig with `kind get kubeconfig --name fyp` into `mktemp` and exports `KUBECONFIG`. Unlike the other scripts, it **ignores an existing `KUBECONFIG`**. It prints `Using context: ...`.
- Child scripts it calls (`create-secrets.sh`, `create-grafana-secret.sh`, `create-wallet-secrets.sh`, `gate-snapshot.sh`) inherit that `KUBECONFIG`. `create-secrets.sh:23` and `create-wallet-secrets.sh:43` print the context.
- `loadgen-run.sh:88`, `switchover.sh:59`, `routing-check.sh:73` and `wallet-check.sh:72` use `KUBECONFIG` if set, otherwise `kind get kubeconfig --name fyp` into their own work directory, and print the context.
- The closing hints (lines 206 to 209) use `kubectl --context kind-fyp`, which reads the user's own kubeconfig.

---

## 6. Traefik chart and image facts (chart 42.3.2)

### 6.1 `Chart.yaml`

```
version: 42.3.2      (Chart.yaml name: traefik)
appVersion: v3.7.17
kubeVersion: '>=1.30.0-0'
annotations: traefik.io/proxy-min-version v3.6.0, proxy-max-version v3.7.17
```

### 6.2 CRDs

Yes, they are in `crds/` (25 files). Helm installs these only on first install and never upgrades them.
- `traefik.io` (10): ingressroutes, ingressroutetcps, ingressrouteudps, middlewares, middlewaretcps, serverstransports, serverstransporttcps, tlsoptions, tlsstores, traefikservices.
- `hub.traefik.io` (15): accesscontrolpolicies, aiservices, apiauths, apibundles, apicatalogitems, apiplans, apiportalauths, apiportals, apiratelimits, apis, apiversions, contentitems, managedapplications, managedsubscriptions, uplinks.

No Gateway API CRDs are shipped.

### 6.3 `values.yaml` defaults (listed, not judged)

| Key | Default |
|---|---|
| `image.registry` | empty; resolves to `docker.io` (rendered image `docker.io/traefik:v3.7.17`, without `library/`) |
| `image.repository` | empty; resolves to `traefik` |
| `image.tag` | empty; resolves to appVersion. Also accepts `<version>@<digest>` |
| `image.digest` | empty. Schema pattern `^sha256:[a-f0-9]{64}$`, overrides `tag`. The comment says to set `versionOverride` alongside it |
| `image.pullPolicy` | `IfNotPresent` |
| `deployment.kind` / `replicas` | `Deployment` / `1` |
| `deployment.terminationGracePeriodSeconds` | 60 |
| `updateStrategy` | `RollingUpdate`, `maxUnavailable: 0`, `maxSurge: 1` |
| `ingressClass` | `enabled: true`, `isDefaultClass: true`, `name: ""` (renders IngressClass `traefik`, controller `traefik.io/ingress-controller`) |
| `providers.kubernetesIngress` | `enabled: true`, `namespaces: []` (all namespaces), `ingressClass:` null, `allowEmptyServices: true`, `allowExternalNameServices: false`, `publishedService.enabled: true`, `strictPrefixMatching: false`, `nativeLBByDefault: false` |
| `providers.kubernetesCRD` | `enabled: true`, `namespaces: []` (all), `allowCrossNamespace: false`, `allowEmptyServices: true` |
| `providers.kubernetesGateway` | `enabled: false` |
| `providers.file`, `kubernetesIngressNGINX`, `knative` | all `enabled: false` |
| `gateway.enabled` / `gatewayClass.enabled` | `true` / `true`, but only used when `providers.kubernetesGateway.enabled` |
| `api.dashboard` | `true` (`--api.dashboard=true`), `api.insecure` null |
| `ingressRoute.dashboard.enabled` / `healthcheck.enabled` | `false` / `false` (entryPoints `["traefik"]`) |
| `ports.traefik` | `port: 8080`, `exposedPort: 8080`, `expose.default: false`, `hostPort:` null, `hostIP:` null |
| `ports.web` | `port: 8000`, `exposedPort: 80`, `expose.default: true`, `hostPort` only as a comment (`# hostPort: 8000`), `nodePort:` null, `transport.respondingTimeouts.{readTimeout,writeTimeout,idleTimeout}:` null, `lifeCycle.{requestAcceptGraceTimeout,graceTimeOut}:` null, `keepAliveMaxRequests/Time:` null, `forwardedHeaders.trustedIPs: []` |
| `ports.websecure` | `port: 8443`, `exposedPort: 443`, `expose.default: true`, `hostPort:` null, `http.tls.enabled: true`, `http3.enabled: false`, the same null transport keys |
| `ports.metrics` | `port: 9100`, `exposedPort: 9100`, `expose.default: false` |
| `service.enabled` / `service.spec.type` | `true` / `LoadBalancer`, `single: true` |
| `hostNetwork` | `false` |
| `nodeSelector` / `tolerations` / `affinity` / `topologySpreadConstraints` | `{}` / `[]` / `{}` / `[]` |
| `securityContext` | `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `readOnlyRootFilesystem: true` |
| `podSecurityContext` | `runAsUser: 65532`, `runAsGroup: 65532`, `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` |
| `resources` | `{}` (renders `resources: null`) |
| `readinessProbe` / `livenessProbe` | `/ping` on port 8080: readiness `failureThreshold 1`, `period 10`, `timeout 2`; liveness `failureThreshold 3`, `period 10`, `timeout 2` |
| `metrics.prometheus` | `entryPoint: metrics`; `addEntryPointsLabels`/`addServicesLabels` null (Traefik default true), `addRoutersLabels` null (default false); `buckets: ""` (Traefik default `0.1,0.3,1.2,5.0`); `service.enabled: false`; `serviceMonitor.enabled: false`. The pod gets `prometheus.io/scrape: "true"`, `port: "9100"`, `path: /metrics` annotations |
| `log` | `level: INFO`, `format:` null (common) |
| `accessLog` | `enabled: false` |
| `global.checkNewVersion` | `true` (the arg `--global.checkNewVersion=false` is added only when false) |
| `global.sendAnonymousUsage` | `false` |
| `rbac.enabled` / `rbac.namespaced` | `true` / `false` |
| `podDisruptionBudget.enabled`, `autoscaling.enabled`, `persistence.enabled` | `false` |
| Retry | No retry middleware or retry setting is defined by default. `retry` appears only in the NGINX provider keys and `accessLog.filters.retryAttempts: false` |

Rendered args with defaults (`helm template traefik ... -n ingress --kube-version 1.36.4`):

```
--entryPoints.metrics.address=:9100/tcp
--entryPoints.traefik.address=:8080/tcp
--entryPoints.web.address=:8000/tcp
--entryPoints.websecure.address=:8443/tcp
--api.dashboard=true
--ping=true
--metrics.prometheus=true
--metrics.prometheus.entrypoint=metrics
--providers.kubernetescrd
--providers.kubernetescrd.allowEmptyServices=true
--providers.kubernetesingress
--providers.kubernetesingress.allowEmptyServices=true
--providers.kubernetesingress.ingressendpoint.publishedservice=ingress/traefik
--entryPoints.websecure.http.tls=true
--log.level=INFO
```

Pod volumes: emptyDir `data` at `/data` and emptyDir `tmp` at `/tmp`.

Digest rendering, tested offline:
- `--set image.registry=public.ecr.aws/docker/library --set image.repository=traefik --set image.digest=sha256:f4bb...6f5a --set versionOverride=v3.7.17` renders `image: public.ecr.aws/docker/library/traefik@sha256:f4bb143d...86f5a`.
- `image.digest` without `versionOverride` also renders, as `docker.io/traefik@sha256:...`.

### 6.4 ClusterRole, webhook, Job, hooks

Objects rendered with defaults: `ServiceAccount traefik`, `ClusterRole traefik-ingress`, `ClusterRoleBinding traefik-ingress`, `Service traefik`, `Deployment traefik`, `IngressClass traefik`. The names come from release `traefik` in namespace `ingress`; the binding name is `<release>-<namespace>`.

- The **ClusterRole** is created by default (`rbac.namespaced: false`). It grants get/list/watch on configmaps, nodes, services, **secrets** and namespaces (list/watch), endpointslices, ingresses and ingressclasses; update on ingresses/status; get on pods; plus the `traefik.io` CRDs. `Role`/`RoleBinding` templates are used only with `rbac.namespaced: true`, which the chart says cannot be combined with IngressClass.
- **Webhooks:** `templates/hub-admission-controller.yaml` (two `MutatingWebhookConfiguration`) and `hub-secret-types-policy.yaml` (`ValidatingAdmissionPolicy`). Both are gated on `.Values.hub.token`, so neither renders by default.
- **Jobs and hooks:** none. No template contains `kind: Job`, `CronJob` or `helm.sh/hook`.

### 6.5 Kubernetes version against `kubeVersion`

Live version not available. The kind config pins `kindest/node:v1.36.4`, and `>=1.30.0-0` accepts it (`helm template --kube-version 1.36.4` renders). The gate works: `--kube-version 1.29.0` gives `Error: chart requires kubeVersion: >=1.30.0-0 which is incompatible with Kubernetes v1.29.0`.

### 6.6 Image index digests for `v3.7.17`

```
$ docker buildx imagetools inspect public.ecr.aws/docker/library/traefik:v3.7.17
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a
Platforms: linux/amd64, linux/arm/v6, linux/arm64/v8, linux/ppc64le, linux/riscv64, linux/s390x (+ unknown/unknown attestations)

$ docker buildx imagetools inspect docker.io/library/traefik:v3.7.17
Digest:    sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a   (identical)
```

The tag without `v` (`3.7.17`) resolves to the same digest on both registries. The ECR Public mirror has the tag and both required platforms (`linux/amd64`, `linux/arm64/v8`).

---

## 7. The `wallet` chart

### 7.1 Files

```
infra/charts/wallet/Chart.yaml                       (version 0.1.0, appVersion "wallet-services-0.1.0-b38d8b3")
infra/charts/wallet/values.yaml
infra/charts/wallet/values-local.yaml
infra/charts/wallet/templates/_helpers.tpl
infra/charts/wallet/templates/account-deployment.yaml
infra/charts/wallet/templates/account-service.yaml
infra/charts/wallet/templates/db-init-job.yaml
infra/charts/wallet/templates/transaction-deployment.yaml
infra/charts/wallet/templates/transaction-service.yaml
```

### 7.2 `values.yaml` and `values-local.yaml` (full)

`values.yaml`:

```yaml
# Defaults shared by every environment.
# Environment-specific values (the digest, kind-only placement) live in
# values-local.yaml (and later values-eks.yaml).
#
# Only what may differ between environments is here (D175 item 2). Hosts,
# ports, the Secret name and keys, and the db-init hook settings are fixed by
# the decision register and are written in the templates, so they cannot be
# changed per environment by accident (D107 note).
#
# The chart refuses to render unless:
#   - the release namespace is `wallet` (D79 pattern), and
#   - services.image.digest is `sha256:` followed by 64 hex characters (D64 pattern).
#
# Passwords come from the Secret wallet/wallet-db-credentials
# (infra/scripts/create-wallet-secrets.sh, D127). Nothing in this chart
# watches that Secret. After it changes:
#   1. helm upgrade wallet infra/charts/wallet -n wallet \
#        -f infra/charts/wallet/values-local.yaml --timeout 5m
#      so the pre-upgrade db-init sets the new role passwords, then
#   2. kubectl -n wallet rollout restart deploy/account deploy/transaction
#      so the services read the new writer password.

services:
  image:
    # In-house image (D121), built in the application repository. One image
    # for account, transaction and db-init; the container args pick the command.
    repository: public.ecr.aws/i6w7o2q3/fyp/wallet-services
    # Set per environment. Left empty here so a missing digest fails at
    # `helm template`, not at image pull.
    digest: ""
  # The image runs as `wallet`, uid 10001 / gid 10001. Set explicitly instead
  # of relying on the image default (same approach as D83).
  uid: 10001
  gid: 10001
  # Each of the account and transaction containers (D175 item 4).
  resources:
    requests:
      cpu: 50m
      memory: 128Mi
    limits:
      memory: 256Mi

dbInit:
  resources:
    requests:
      cpu: 50m
      memory: 128Mi
    limits:
      memory: 256Mi

# Pod placement for the services, the db-init Job and the probe pods.
# Empty by default. The control-plane placement is kind-only (D173), so it is
# set in values-local.yaml and must never leak into EKS values.
placement:
  nodeSelector: {}
  tolerations: []
```

`values-local.yaml`:

```yaml
# kind cluster values for the wallet chart (D175).
# Skeleton created in P4-S4 Phase A so that infra/scripts/pin-image.sh has a
# file to pin into; Chart.yaml and the templates arrive in Phase B.
#
# Digests are written only by infra/scripts/pin-image.sh (D131), never by hand.

services:
  image:
    # public.ecr.aws/i6w7o2q3/fyp/wallet-services:0.1.0-b38d8b3, index lists linux/amd64 + linux/arm64.
    # Checked with `docker buildx imagetools inspect` on 4 Nov 2026.
    digest: sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93

# D173: every worker hosts a Patroni pod, so a crash test that pauses a worker
# must not take a single-replica service down with its Patroni member. Run on
# fyp-control-plane, which hosts no Patroni or etcd pod (same as D139).
placement:
  nodeSelector:
    node-role.kubernetes.io/control-plane: ""
  tolerations:
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
```

### 7.3 `_helpers.tpl` (full) and guards

```
{{/*
Guards, checked on every render (D64 and D79 patterns):
  1. The release namespace must be `wallet`.
  2. services.image.digest must be `sha256:` plus 64 hex characters.
*/}}
{{- define "wallet.guards" -}}
{{- if ne .Release.Namespace "wallet" -}}
{{- fail (printf "wallet must be installed into namespace 'wallet' (got '%s'). Run infra/scripts/create-wallet-secrets.sh, then pass -n wallet." .Release.Namespace) -}}
{{- end -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" (toString .Values.services.image.digest)) -}}
{{- fail (printf "services.image.digest must be sha256: followed by 64 hex characters (got '%s'). Pin it with infra/scripts/pin-image.sh." (toString .Values.services.image.digest)) -}}
{{- end -}}
{{- end -}}

{{/* Image reference pinned by index digest only (R5, D71). */}}
{{- define "wallet.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{/*
Common labels. `name` tells account, transaction and db-init apart;
`component` is `services` for the Deployments and `db-init` for the Job.
*/}}
{{- define "wallet.labels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
app.kubernetes.io/part-of: fyp-predictive-failover
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end -}}

{{- define "wallet.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end -}}

{{/*
Register values (D105, D114, D127, D175): written here, never in values.yaml,
so they cannot change per environment by accident (D107 note).
*/}}
{{- define "wallet.credentialsSecret" -}}wallet-db-credentials{{- end -}}
{{- define "wallet.poolHost" -}}pgbouncer.data.svc.cluster.local{{- end -}}
{{- define "wallet.poolPort" -}}6432{{- end -}}
{{- define "wallet.initHost" -}}haproxy.data.svc.cluster.local{{- end -}}
{{- define "wallet.initPort" -}}5000{{- end -}}
{{- define "wallet.accountUrl" -}}http://account.wallet.svc.cluster.local:8000{{- end -}}
```

Every template starts with `{{- include "wallet.guards" . -}}` (line 1 of each). No `notificationUrl` helper exists.

### 7.4 Account and Transaction Deployments

`templates/account-deployment.yaml`:
- `replicas: 1` (l.11). Pod: `automountServiceAccountToken: false` (l.20), `enableServiceLinks: false` (l.22), `nodeSelector`/`tolerations` from `.Values.placement` (l.24 to 31). Pod `securityContext`: `runAsNonRoot`, `runAsUser/Group` from values, `seccompProfile: RuntimeDefault` (l.32 to 37).
- Container `account`, image `wallet.image`, `args: ["account"]` (l.42).
- Env (l.43 to 52): `WALLET_POOL_HOST=pgbouncer.data.svc.cluster.local`, `WALLET_POOL_PORT=6432`, `WALLET_WRITER_PASSWORD` from Secret `wallet-db-credentials` key **`writer-password`**.
- Port `http` 8000 (l.53 to 55).
- Readiness `GET /healthz` port `http`, period 5 (l.58 to 62). Liveness `GET /healthz`, initialDelay 10, period 10, timeout 5, failureThreshold 6 (l.63 to 70).
- Container `securityContext`: `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `capabilities.drop: [ALL]` (l.73 to 79).

`templates/transaction-deployment.yaml`: the same structure. `args: ["transaction"]` (l.43). Env (l.44 to 55): pool host and port, `WALLET_ACCOUNT_URL=http://account.wallet.svc.cluster.local:8000`, `WALLET_WRITER_PASSWORD` from key `writer-password`. Probes l.61 to 73, security context l.76 to 82.

Services (`account-service.yaml`, `transaction-service.yaml`): `ClusterIP`, port `http` 8000 to `targetPort: http`.

### 7.5 `db-init` hook Job (pattern for a `db-reset` CronJob)

`templates/db-init-job.yaml`:

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: db-init
  labels: {wallet.labels name=db-init component=db-init}
  annotations:
    helm.sh/hook: pre-install,pre-upgrade
    helm.sh/hook-weight: "0"
    helm.sh/hook-delete-policy: before-hook-creation   # never hook-succeeded: the log is exit check 1's evidence
spec:
  backoffLimit: 2
  activeDeadlineSeconds: 120
  template:
    spec:
      restartPolicy: Never
      automountServiceAccountToken: false
      enableServiceLinks: false
      nodeSelector/tolerations: from .Values.placement
      securityContext: runAsNonRoot, uid/gid from values, seccomp RuntimeDefault
      containers:
        - name: db-init
          image: {{ wallet.image }}
          args: ["db-init"]
          env:
            WALLET_INIT_HOST = haproxy.data.svc.cluster.local
            WALLET_INIT_PORT = 5000
            WALLET_SUPERUSER_PASSWORD <- secret key superuser-password
            WALLET_OWNER_PASSWORD     <- owner-password
            WALLET_WRITER_PASSWORD    <- writer-password
            WALLET_READER_PASSWORD    <- reader-password
          resources: .Values.dbInit.resources
          securityContext: allowPrivilegeEscalation false, readOnlyRootFilesystem true, drop ALL
```

The comment at lines 11 to 13: it connects to HAProxy's write port as the superuser, never to PgBouncer.

### 7.6 Rendered objects (`values-local.yaml`, current pin `sha256:82f32006...8d93`)

```
$ helm template wallet infra/charts/wallet -n wallet -f infra/charts/wallet/values-local.yaml
Service     account
Service     transaction
Deployment  account
Deployment  transaction
Job         db-init
```

All three images render as `public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93`.

### 7.7 Chart environment compared with the D193 table

| Command | Difference |
|---|---|
| `account` | None. Sets pool host, port 6432 and writer password; `WALLET_PORT` not set (default 8000 is in the image env: `WALLET_PORT=8000`). |
| `transaction` | **`WALLET_NOTIFICATION_URL` missing.** Tested: the step 6 image refuses to start without it: `transaction: missing required environment variable WALLET_NOTIFICATION_URL`. |
| `query` | **No Deployment or Service.** Needs pool host, port and `WALLET_READER_PASSWORD` (key `reader-password`) only. Tested: with only a writer password it refuses: `query: missing required environment variable WALLET_READER_PASSWORD`. |
| `notification` | **No Deployment or Service.** |
| `db-init` | None. Sets init host, port 5000 and all four passwords. |
| `db-reset` | **No template.** Tested: without `WALLET_RESET_REPLICAS` the image emits a `reset.failed` event (`step: settings`, `SettingsError`) and prints `db-reset: missing required environment variable WALLET_RESET_REPLICAS`. |
| Image | Pinned to `0.1.0-b38d8b3`, not `0.2.0-256e24e`. `Chart.yaml` `appVersion` still says `wallet-services-0.1.0-b38d8b3`. |

The image's CLI usage line: `wallet-services {account|transaction|query|notification|db-init|db-reset|self-check}`. **`self-check`** is a command that the context table does not mention.

---

## 8. Observability chart and live metrics

### 8.1 `infra/charts/observability/files/prometheus.yml` (full)

```yaml
# Prometheus configuration, mounted from ConfigMap `prometheus-config`.
# A change to this file changes the pod's checksum annotation, so
# `helm upgrade` restarts Prometheus. Its data stays on the volume.
#
# Targets are static (Q3 Option 1): the six StatefulSet pod DNS names are
# stable (D77, D83) and the cluster always has exactly 3 Patroni + 3 etcd pods.
# Each target gets a `pod` label so panels can show "patroni-0" instead of
# the full DNS name.

global:
  # 5 s so a leader change shows on the dashboard within about 5 to 10 s.
  scrape_interval: 5s
  # Below the interval, so a scrape of a paused node gives up before the next one starts.
  scrape_timeout: 3s
  evaluation_interval: 5s

scrape_configs:
  # Prometheus watching itself (TSDB size, scrape durations).
  - job_name: prometheus
    static_configs:
      - targets: ["localhost:9090"]
        labels:
          pod: prometheus-0

  # Patroni REST API, port 8008 (D83).
  - job_name: patroni
    metrics_path: /metrics
    # Prometheus 3 refuses a scrape whose Content-Type it cannot read unless a
    # fallback is set. Patroni sends plain text, so name that format explicitly.
    fallback_scrape_protocol: PrometheusText0.0.4
    static_configs:
      - targets: ["patroni-0.patroni.data.svc.cluster.local:8008"]
        labels:
          pod: patroni-0
      - targets: ["patroni-1.patroni.data.svc.cluster.local:8008"]
        labels:
          pod: patroni-1
      - targets: ["patroni-2.patroni.data.svc.cluster.local:8008"]
        labels:
          pod: patroni-2

  # etcd client port, plain HTTP on 2379 (D77).
  - job_name: etcd
    metrics_path: /metrics
    static_configs:
      - targets: ["etcd-0.etcd.data.svc.cluster.local:2379"]
        labels:
          pod: etcd-0
      - targets: ["etcd-1.etcd.data.svc.cluster.local:2379"]
        labels:
          pod: etcd-1
      - targets: ["etcd-2.etcd.data.svc.cluster.local:2379"]
        labels:
          pod: etcd-2
```

**Only three jobs: `prometheus`, `patroni`, `etcd`. No HAProxy, wallet services or loadgen job exists** (see section 12, item 1). Prometheus args: `--config.file`, `--storage.tsdb.path=/prometheus`, retention 15d / 4GB, `--web.listen-address=:9090`. There is no `--web.enable-lifecycle`, so a config change takes effect only through the checksum-triggered restart.

### 8.2 Dashboards

One file: `infra/charts/observability/files/dashboards/failover-overview.json`, 9,468 bytes. Title `FYP failover overview`, uid `fyp-failover-overview`, schemaVersion 39, no template variables, **no `row` panels**.

| id | Title | Type | gridPos | Datasource (panel and targets) | Expr |
|---|---|---|---|---|---|
| 1 | Current Patroni leader | stat | h5 w6 x0 y0 | `{"type":"prometheus","uid":"prometheus"}` | `patroni_primary == 1` |
| 2 | PostgreSQL timeline | timeseries | h5 w6 x6 y0 | same | `max(patroni_postgres_timeline)` |
| 3 | Scrape health | state-timeline | h5 w12 x12 y0 | same | `up` |
| 4 | Patroni role over time | state-timeline | h8 w24 x0 y5 | same | `patroni_primary` |
| 5 | Replica replay lag | timeseries | h8 w12 x0 y13 | same | `(scalar(max(patroni_xlog_location)) - patroni_xlog_replayed_location) and on(pod) (patroni_replica == 1)` |
| 6 | etcd leader | state-timeline | h8 w12 x12 y13 | same | `etcd_server_is_leader` |

**Largest `y + h` = 21**, so a new row can start at `y: 21`. Panel 3 (`up`, no filter) will pick up every new scrape job automatically.

### 8.3 How dashboards reach Grafana

`templates/grafana-configmap.yaml` renders two ConfigMaps:
- `grafana-provisioning`: `datasources.yaml` (Prometheus, uid `prometheus`, `http://prometheus.<ns>.svc.cluster.local:9090`, `timeInterval: 5s`) and `dashboards.yaml` (provider `fyp`, folder `FYP`, `allowUiUpdates: false`, `disableDeletion: true`, `updateIntervalSeconds: 30`, path `/etc/grafana/dashboards`).
- `grafana-dashboards`: `{{ range $path, $_ := .Files.Glob "files/dashboards/*.json" }}`, with one key per file named by `base $path`, loaded with `.Files.Get`.

Checksums:
- `grafana-deployment.yaml:21`: `checksum/provisioning: {{ include (print $.Template.BasePath "/grafana-configmap.yaml") . | sha256sum }}`. This covers both ConfigMaps, so a dashboard change restarts Grafana on upgrade.
- `prometheus-statefulset.yaml:31`: `checksum/config: {{ .Files.Get "files/prometheus.yml" | sha256sum }}`.

Rendered sizes against the 1 MiB (1,048,576-byte) object limit:

| ConfigMap | Rendered YAML bytes |
|---|---|
| `grafana-provisioning` | 1,401 |
| `grafana-dashboards` | 11,490 |
| `prometheus-config` | 2,562 |

### 8.4 Live release revision and values

Not possible: no cluster. The repository values are `values.yaml` and `values-local.yaml`:
- Prometheus `quay.io/prometheus/prometheus@sha256:508729e0...8b69` (v3.13.2).
- Grafana `docker.io/grafana/grafana@sha256:dbbc38ea...51d3f` (13.2.4), `anonymousViewer: true`.
- `storageClassName: standard`.
- Control-plane placement (D92).

Chart `observability` 0.1.0, appVersion `prom-3.13.2_graf-13.2.4`.

### 8.5 Metric names from live targets

Live scraping was not possible (no cluster). What the repository shows:

- **HAProxy** (`infra/charts/db-routing/files/haproxy.cfg:108-120`): `frontend stats`, `bind :8404`, `monitor-uri /healthz`, `http-request use-service prometheus-exporter if { path /metrics }`, `stats uri /stats`. Service `haproxy` exposes port `stats` 8404 (`haproxy-service.yaml:22-23`). `replicas: 1` (`haproxy-deployment.yaml:11`). Metric names were not read.
- **Load Generator** (`infra/loadgen/loadgen/metrics.py`, its own `CollectorRegistry`, so no `process_`/`python_` metrics):
  - `loadgen_requests_total{op, outcome}`, pre-created for `op` in {transfer, balance_read} x `outcome` in {ack, rejected, server_error, timeout, conn_error}
  - `loadgen_schedule_lag_seconds` histogram, buckets 0.0005 ... 10.0 (14), no labels
  - `loadgen_in_flight` gauge
  - `loadgen_writer_queue_depth` gauge
  - `loadgen_runs_total{end_reason}`, pre-created for completed, stopped, error

  Path `/metrics` with no trailing slash (`server.py:144`).
- **Running `account`/`transaction` pods**: none running. See 8.6 for the step 6 image instead.

### 8.6 Step 6 image metrics before any request

```
$ docker pull public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2
entrypoint ["wallet-services"], user 10001:10001, env WALLET_PORT=8000, PYTHON_VERSION=3.13.18,
label org.opencontainers.image.revision=256e24eaaccaf6505978473d91130bbadb633e8b

$ docker run --rm -d --network none --name p4s6ctx-<cmd> -e WALLET_POOL_HOST=127.0.0.1 -e WALLET_POOL_PORT=6432 \
    <dummy password env per D193 table> <image> <cmd>
$ docker exec -i p4s6ctx-<cmd> python - < fetch.py    # urllib GET http://127.0.0.1:8000/metrics/
```

All four started (`Uvicorn running on http://0.0.0.0:8000`, `service.started` event) and answered `STATUS 200`, 98 lines each. With values and `_created` lines removed, **the metric sets of `account`, `transaction`, `query` and `notification` are identical** (diff empty). Every service exposes every family, including `wallet_query_refused_total` and `notifications_dropped_total`.

Families and label values present at zero:

| Metric | Type | Labels at start-up |
|---|---|---|
| `wallet_requests_total` | counter | **no series yet** (HELP/TYPE only). Label keys `route`, `status` (see below) |
| `wallet_request_seconds` | histogram | **no series yet**. Label key `route`, buckets 0.005, 0.01, 0.025, 0.05, 0.075, 0.1, 0.25, 0.5, 0.75, 1.0, 2.5, 5.0, 7.5, 10.0, +Inf |
| `wallet_db_errors_total` | counter | `code` in {DB_UNAVAILABLE, INTERNAL_ERROR} |
| `wallet_upstream_errors_total` | counter | `reason` in {timeout, connect, transport, bad_body} ("Failed Account Service calls by reason") |
| `wallet_events_dropped_total` | counter | no labels |
| `wallet_query_refused_total` | counter | `route` in {q1 ... q7} ("refused because the server was not a replica (D185)") |
| `notifications_dropped_total` | counter | `reason` in {timeout, connect, status, other} ("N1 calls that did not get a 204 (D187)") |
| `python_gc_*`, `python_info`, `process_*` | default collectors | |

Each counter also has a matching `*_created` gauge.

After the capture, one extra `/healthz` and two more `/metrics/` requests were made on `account` to learn the request label keys:

```
wallet_requests_total{route="unmatched",status="200"} 2.0
wallet_requests_total{route="/healthz",status="200"} 1.0
wallet_request_seconds_count{route="unmatched"} 2.0
```

Findings for the brief:
- **Scrapes of `/metrics/` count as `route="unmatched"`** in `wallet_requests_total`. `/healthz` probes count under `route="/healthz"`. Other unknown paths were not tested. A request-rate panel would include scrape and probe traffic unless it filters `route`.
- `wallet_requests_total` has **no `code` (error code) label**. Error codes appear only on `wallet_db_errors_total{code}`. Upstream failures are by `reason`, not code. There is no `service` label either; the service has to come from the scrape job or target labels.
- All four containers were stopped. `docker ps --filter name=p4s6ctx` shows 0.

---

## 9. The Load Generator

### 9.1 Files and version

```
infra/loadgen/: .dockerignore .gitignore .python-version Dockerfile github_known_hosts pyproject.toml uv.lock
  loadgen/{__init__,cli,client,metrics,records,report,run,schedule,server,settings,workload,writer}.py
  tests/{__init__,stub,test_client,test_run_records,test_schedule_workload}.py
infra/charts/loadgen/: Chart.yaml values.yaml values-local.yaml
  templates/{_helpers.tpl,loadgen-service.yaml,loadgen-statefulset.yaml}
```

`pyproject.toml`: `name = "fyp-loadgen"`, `version = "0.1.0"`. The comment: "The image tag is <this version>-<sha7> (D184); bump it when the program changes."

### 9.2 Routes (`infra/loadgen/loadgen/server.py`)

| Line | Route | Local only |
|---|---|---|
| 140 | `GET /healthz` | no |
| 144 | `GET /metrics` | no |
| 148 | `POST /runs` (201) | yes |
| 152 | `GET /runs/current` -> `RunStatus` | yes |
| 156 | `POST /runs/current/stop` (202) | yes |

The localhost rule is **a per-route FastAPI dependency**, not middleware. `local_only(request)` (l.122 to 125) raises 403 `"run control is local to the pod"` unless `request.client.host == "127.0.0.1"` (`LOCAL`, l.30). It is bound as `Local = Annotated[None, Depends(local_only)]` (l.138) and added as a `_: Local` parameter on each run route. The app is built with `docs_url=None, redoc_url=None, openapi_url=None` (l.136).

### 9.3 `RunStatus` and `LoadgenStatus`

`RunStatus(LoadgenStatus)` at `server.py:50` adds `started`, `finished`, `in_flight`, `last_run_id`, `last_end_reason` (all `int|str | None = None`). It is built in `Controller.status()` (l.89 to 108): `RUNNING` with run ID, `ends_at` and progress, or `IDLE` with `run_id=None, ends_at=None`. Both carry `checked_at=now` and the last run's ID and end reason.

From the installed contract (`infra/loadgen/.venv/.../wallet_contract/models/loadgen.py`, `wallet-contract` 0.3.0 at `contract-v0.3.0`, commit `ddea2526...`):

```python
class RunState(StrEnum):
    IDLE = "idle"
    RUNNING = "running"

class LoadgenStatus(BaseModel):
    state: RunState
    run_id: str | None
    ends_at: AwareDatetime | None
    checked_at: AwareDatetime
```

`LoadgenStatus` sets no `extra="forbid"`, so the subclass's extra fields are allowed by the model.

### 9.4 L1 and Q2 in the contract (`wallet_contract/app.py`)

- **L1**: router `system = APIRouter(prefix="/api", tags=["status"])` (l.292), `@system.get("/loadgen/status", response_model=LoadgenStatus, description="L1. Run state from memory. Never touches a database (G8).", responses=error_responses({}))` (l.294 to 299). Full path **`GET /api/loadgen/status`**. Documented responses: 200 and the always-added 500 `INTERNAL_ERROR`.
- **Q2**: router `query = APIRouter(prefix="/api/query")` (l.168), `@query.get("/accounts/{account_id}", response_model=Account, description="Q2. Account and balance from the replica. May lag; compare updated_at.", responses=error_responses(ACCOUNT_READ_ERRORS))` (l.185 to 190). Full path **`GET /api/query/accounts/{account_id}`** (`account_id: UUID`). Errors: 404 `ACCOUNT_NOT_FOUND`, 422 `VALIDATION_ERROR`, 503 `DB_UNAVAILABLE`, 500 `INTERNAL_ERROR`.
- `Account` (`models/accounts.py:24`, "A1 and A2 response (primary), Q2 response (replica)"): `id: UUID`, `owner_name: str`, `currency: Literal["MYR"]`, `balance: MoneyOut`, `created_at: AwareDatetime`, `updated_at: AwareDatetime`.

### 9.5 Read target

- `infra/loadgen/loadgen/settings.py:32`: `DEFAULT_READ_URL: Final = "http://account.wallet.svc.cluster.local:8000/api/accounts/{account_id}"` (comment l.31: "(A2)"). Line 30 has `DEFAULT_TRANSFER_URL = "http://transaction.wallet.svc.cluster.local:8000/api/transfers"`.
- `settings.py:52-54`: overridable by env `LOADGEN_READ_URL`, which must contain `{account_id}`. `LOADGEN_TRANSFER_URL` likewise (l.56). The chart sets neither; it sets only `LOADGEN_RUNS_DIR=/runs`. The header comment at `settings.py:3` says "the two target URLs" are what may differ between environments, while the chart's `values.yaml` says the target URLs are "written in the templates or the program".
- Used at `run.py:188` (`self.cfg.read_url.format(account_id=seed_account_id(draw.from_n))`).
- The manifest records it at `run.py:288-291`: `Target(op="transfer", method="POST", url=cfg.transfer_url)`, `Target(op="balance_read", method="GET", url=cfg.read_url)`, `note=READ_NOTE`. **`READ_NOTE` (`run.py:51`) = "Balance reads call A2 on the Account Service, which reads the primary until step 6."**, a fixed string that will be wrong after the move to Q2.

### 9.6 Tests

```
$ cd infra/loadgen && uv run --frozen --offline pytest -q
34 passed in 10.95s
```

Run from `infra/loadgen/` (`[tool.pytest.ini_options] testpaths = ["tests"]`). Dev dependency `pytest==9.1.1`.

### 9.7 `loadgen` chart as rendered

```
$ helm template loadgen infra/charts/loadgen -n experiment -f infra/charts/loadgen/values-local.yaml
```

- `Service loadgen`: `clusterIP: None` (headless), selector `app.kubernetes.io/name: loadgen, instance: loadgen`, port `http` 8080 to `targetPort: http`. Comment: "the address the step 6 scrape job uses for GET /metrics ... this Service exposes /healthz and /metrics only."
- `StatefulSet loadgen`: `serviceName: loadgen`, `replicas: 1`, `persistentVolumeClaimRetentionPolicy` Retain/Retain. Pod: `automountServiceAccountToken: false`, `enableServiceLinks: false`, control-plane nodeSelector and toleration, `runAsUser/Group 10001`, `fsGroup 10001`, seccomp RuntimeDefault, `terminationGracePeriodSeconds: 30`. Container: image `public.ecr.aws/i6w7o2q3/fyp/loadgen@sha256:bc66f88708f7ce4bb7016e6d6286d921ba5257dc12b3c1d3a6063aa5b047e24f` (0.1.0-6dc5730), `args: ["serve"]`, env `LOADGEN_RUNS_DIR=/runs`, port `http` 8080. Probes `/healthz` (readiness period 5; liveness 10/10/5/6). Requests cpu 200m / mem 256Mi, limit mem 512Mi, read-only root, drop ALL. `volumeClaimTemplates` `runs`, 1Gi, `storageClassName: standard`.
- **No Ingress** in the chart today.

### 9.8 `loadgen-image` workflow

`.github/workflows/loadgen-image.yml`:
- Trigger: `push` to `main` with `paths: ["infra/loadgen/**"]`, plus `workflow_dispatch` (bypasses the filter). The `decide` job refuses non-`main` refs.
- Change filter: `.github/scripts/image-change-filter.sh "$BEFORE" "$GITHUB_SHA" infra/loadgen` prints `build` or `skip`. Comment-only lines, blank lines, trailing whitespace and `*.md` count as cosmetic; added, deleted or chmod-changed files always build; when unsure it builds.
- Tag rule: `project.version` from `infra/loadgen/pyproject.toml` (must match `^\d+\.\d+\.\d+$`) + `-` + `GITHUB_SHA::7`. It refuses to overwrite an existing tag in ECR Public.
- Builds with `--build-arg LOADGEN_REVISION=$GITHUB_SHA` (l.194). The Dockerfile sets `ENV LOADGEN_REVISION`.

So any non-cosmetic source change under `infra/loadgen/` pushed to `main` builds `fyp/loadgen:<version>-<sha7>`. If `pyproject.toml`'s version is not bumped, the tag still differs by sha.

---

## 10. Scripts

### 10.1 `pin-image.sh`

Table (`infra/scripts/pin-image.sh:26-29`):

```
haproxy|public.ecr.aws/docker/library/haproxy|db-routing|haproxy
fyp/pgbouncer|public.ecr.aws/i6w7o2q3/fyp/pgbouncer|db-routing|pgbouncer
fyp/wallet-services|public.ecr.aws/i6w7o2q3/fyp/wallet-services|wallet|services
fyp/loadgen|public.ecr.aws/i6w7o2q3/fyp/loadgen|loadgen|loadgen
```

It always writes `infra/charts/<chart>/values-local.yaml` at `<key>.image.digest`.

```
$ infra/scripts/pin-image.sh --dry-run fyp/wallet-services 0.2.0-256e24e
public.ecr.aws/i6w7o2q3/fyp/wallet-services:0.2.0-256e24e
  index digest sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2, lists linux/amd64 + linux/arm64
--- a/infra/charts/wallet/values-local.yaml
+++ b/infra/charts/wallet/values-local.yaml
-    # public.ecr.aws/i6w7o2q3/fyp/wallet-services:0.1.0-b38d8b3, index lists linux/amd64 + linux/arm64.
-    # Checked with `docker buildx imagetools inspect` on 4 Nov 2026.
-    digest: sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93
+    # public.ecr.aws/i6w7o2q3/fyp/wallet-services:0.2.0-256e24e, index lists linux/amd64 + linux/arm64.
+    # Checked with `docker buildx imagetools inspect` on 11 Nov 2026.
+    digest: sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2
(dry run) infra/charts/wallet/values-local.yaml not written.
```

**The digest matches the context section.**

Third-party images: the script handles them only through the table. `haproxy` (Docker official image on ECR Public) is already a row, so a third-party image is not refused as such. **Traefik is refused today:** `Refusing: traefik is not in this script's table.` A Traefik row would need a chart directory under `infra/charts/<chart>/values-local.yaml` with a `<key>:` / `image:` / `digest:` layout. The Traefik chart's image keys are `image.registry`, `image.repository` and `image.digest` at top level, not under a component key, so the script's awk edit (which looks for `<key>:` at column 0, then `image:` inside it) would not match a top-level `image:` without a change.

### 10.2 `loadgen-run.sh`

Steps (header lines 9 to 21, sections at the lines shown):
1. (l.105) `loadgen-0` Ready, and `loadgen status` shows `idle`.
2. (l.112) Meta: infra commit and dirty flag, images of every pod in data/wallet/experiment, `helm list -A`, the services' pod names, UIDs and restarts (`-l app.kubernetes.io/component=services` in `wallet`).
3. (l.137) `clockwatch.py` on the host.
4. (l.143) `kubectl exec -i loadgen-0 -- loadgen start --seconds --rate --seed --scenario --meta-stdin`.
5. (l.150) steady: `routing-check.sh steady`; switchover: sleep 120 then `switchover.sh`.
6. (l.169) Poll status, then `kubectl cp` to `docs/evidence/runs/<run_id>/`.
7. (l.196) Compare pods, `loadgen report`, verdicts.

A reset step would fit between step 1 (idle check) and step 2 (meta), so the meta and pods-before reflect the post-reset state. **The script checks nothing about the database before starting.** `grep -i 'psql|patroni|schema_migrations|seed|database'` finds only the RNG seed (`LOADGEN_SEED`, l.23, 40, 60). The only database-adjacent element is `routing-check.sh steady` in step 5.

### 10.3 Job from a CronJob

None. `grep -rn -E 'create job|--from=cronjob|CronJob' infra/scripts infra/charts .github` finds nothing.

### 10.4 Modes

- `routing-check.sh`: `write` (one superuser connection to HAProxy :5000, shows answering pod and `pg_is_in_recovery()`); `read` (ten connections to :5001); `watch [SECONDS]` (the write query once a second); `pgbouncer` (SHOW CONFIG/DATABASES/POOLS as `pgbouncer_stats` plus one `wallet_writer` login attempt); `stats` (HAProxy server table); `steady [SECONDS]` (HAProxy stats at start and end of an idle window, PASS/FAIL on lastchg, chkdown, status, wretr, MAINT, and DNS changes from the log). psql runs in a Patroni pod; passwords go in on stdin.
- `wallet-check.sh`: `transfer` (one T1 plus read-back through `wallet_rw`); `hold [SECONDS]` (one held `wallet_ro` connection as `wallet_reader`, queried every 0.25 s); `burst [RATE] [SECONDS]` (T1 at a rate, then reconciliation and exit check 5, plus a pod UID and restart comparison). Each mode **creates a short-lived probe pod in `experiment`** on the running `transaction` Deployment's image and placement, so it is not read-only. The Python programs are in `infra/scripts/wallet-check/{transfer,hold,burst}.py`.

---

## 11. Namespaces and Secrets

### 11.1 `infra/manifests/`

```
namespace-data.yaml        Namespace data        label app.kubernetes.io/part-of: data-layer
namespace-experiment.yaml  Namespace experiment  label app.kubernetes.io/part-of: fyp-predictive-failover
namespace-monitoring.yaml  Namespace monitoring  label app.kubernetes.io/part-of: fyp-predictive-failover
namespace-wallet.yaml      Namespace wallet      label app.kubernetes.io/part-of: fyp-predictive-failover
```

No namespace manifest for an ingress controller yet.

### 11.2 Secrets

Live check not possible (no cluster). As the scripts create them (names and keys only):

| Namespace/Secret | Keys | Created by |
|---|---|---|
| `data/patroni-credentials` | `superuser-password`, `replication-password` | `create-secrets.sh:43-45` |
| `data/pgbouncer-auth` | `userlist.txt` (wallet_writer, wallet_reader, pgbouncer_stats) | `create-wallet-secrets.sh:153` |
| `wallet/wallet-db-credentials` | `owner-password`, `writer-password`, `reader-password`, `superuser-password` | `create-wallet-secrets.sh:155-158` |
| `monitoring/grafana-admin` | `admin-user`, `admin-password` | `create-grafana-secret.sh:34-36` |
| `experiment/*` | none created by any script | |

`wallet/wallet-db-credentials` is written with all four expected keys. `superuser-password` is always re-read from `data/patroni-credentials`.

### 11.3 NetworkPolicy

Live check not possible. `grep -rn NetworkPolicy infra` finds none in the repository.

---

## 12. Anything else

### Conflicts with the context section

1. **"built on the D130 scrape jobs" (context item 5):** `prometheus.yml` has no scrape job for HAProxy, the wallet services or the loadgen. Only `prometheus`, `patroni` and `etcd` exist. "D130" does not appear anywhere in the repository; the decision register is not in this repo. Comments in `haproxy.cfg:5` ("scraped from step 6") and `loadgen-service.yaml` ("the address the step 6 scrape job uses") show the jobs were meant to be added in step 6, so they are step 6 work, not existing jobs.
2. **"failures by service and error code" (context item 5):** the services' request counter `wallet_requests_total` has labels `route` and `status` only, with no error code and no service. Error codes exist only on `wallet_db_errors_total{code}` (two values). Upstream failures are by `reason`. A per-service split needs a scrape-side label (job or target label).
3. **Context item 6 (migration 002 and the D115 note):** the cluster whose database recorded 002 no longer exists, so a fresh bootstrap starts with an empty database. The rebuild is now forced by the cluster's absence, not only by the port mapping.
4. **D193 table vs. image:** the image also has a `self-check` command that the table does not cover.
5. **`transaction` needs `WALLET_NOTIFICATION_URL`** and refuses to start without it. The chart does not set it today, so pinning `0.2.0` alone, without the template change, would break `transaction`.

### Files the brief should not touch (or touch with care)

- `infra/charts/data-layer/**`: any upgrade rolls Patroni (D83). `pin-image.sh` deliberately excludes `fyp/patroni`.
- `docs/evidence/**`: gitignored and local only. The three run folders exist nowhere else.
- `infra/local/kind-fyp.yaml`: changing it affects only a newly created cluster (`bootstrap-local.sh` skips create when `fyp` exists).
- `docs/briefs/*:Zone.Identifier`: Windows artefacts, already ignored by `.gitignore:5`.

### Other observations

- Traefik's default IngressClass is `isDefaultClass: true`, and the Ingress provider watches all namespaces. The default Service type is `LoadBalancer`, which kind leaves `<pending>` without a load-balancer provider. `global.checkNewVersion` defaults to `true` (outbound call from the pod).
- The Traefik chart's default image is `docker.io/traefik:<tag>`. The ECR Public mirror path needs `image.registry: public.ecr.aws/docker/library`. Both registries serve the same index digest `sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a`.
- `helm pull --untar` with a digest reference leaves an empty `traefik@sha256:<digest>` directory beside the chart.
- `wallet` scrape path `/metrics/` counts every scrape as `route="unmatched"`. The loadgen's path is `/metrics` with no slash.
- `READ_NOTE` in `run.py:51` hard-codes "A2 ... until step 6".
- Grafana restarts on any dashboard change (checksum covers both ConfigMaps). Prometheus restarts on any `prometheus.yml` change (no lifecycle reload).
- `bootstrap-local.sh` ignores an existing `KUBECONFIG`, unlike the other scripts.

### Open questions (not answered here)

1. Does the user want the cluster rebuilt from scratch in step 6 regardless (it must be, since it is gone), and should the brief include a pre-rebuild step at all?
2. Where should the Traefik chart come from at bootstrap: an OCI fetch by digest (`oci://ghcr.io/traefik/helm/traefik@sha256:89dc66ba...`) at install time, or vendored into the repository (1.9 MB untarred, 279 KB `.tgz`)? Which digest is recorded: the OCI manifest digest or the `.tgz` sha256?
3. Should `pin-image.sh` gain a Traefik row, given its awk edit expects `<key>:` / `image:` / `digest:` and Traefik's values use top-level `image.digest` (plus `image.registry`, `versionOverride`)? Or is Traefik's digest pinned by hand under a different rule?
4. Traefik's 25 CRDs (15 of them `hub.traefik.io`) install on first install and never upgrade. Should the brief skip CRDs (`--skip-crds`) since only the `kubernetesIngress` provider is needed, and disable `providers.kubernetesCRD`?
5. Should the Traefik `IngressClass` be the cluster default, given D192 sets `ingressClassName` explicitly?
6. The kind port mapping: which host ports (80/443/8080/8088, all free on WSL and Windows today) and which `containerPort`s, given `ports.web.hostPort` is unset by default and `service.type` would need to change from `LoadBalancer` (for example to `hostPort` on the control-plane pod, or `NodePort` with a fixed `nodePort`)?
7. Where should the request-rate panel's "by service" label come from (job per service, or a target label), and should it exclude `route="unmatched"` and `route="/healthz"`?
8. What does "failures by error code" mean given the metrics available: `wallet_db_errors_total{code}`, `wallet_requests_total{status=~"5.."}`, `wallet_upstream_errors_total{reason}`, or all three?
9. HAProxy is one replica behind Service `haproxy`. Should its scrape target be the Service DNS (`haproxy.data.svc.cluster.local:8404`) or the pod?
10. Should the loadgen's `LOADGEN_READ_URL` change via the program default (`settings.py:32`, which rebuilds the image) or via chart env (no rebuild for the URL itself)? The L1 route needs a rebuild in any case. And should `READ_NOTE` be replaced by something derived from the URL?
11. `db-reset` as a CronJob: is it suspended (`suspend: true`) and only ever run as `kubectl create job --from=cronjob/...`? No script does that today. Does `loadgen-run.sh` gain a reset step between its steps 1 and 2?
12. Is the `self-check` command in scope for step 6 (for example as a probe or hook)?
13. Should `docs/evidence/runs/` stay gitignored, given those run folders are now the only copy of P4-S5's evidence?
