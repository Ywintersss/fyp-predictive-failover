# P5-S2 context pass: the phase 4 stack on EKS

Written: 20 Nov 2026 (context pass requested 20 Nov 2026, Chat 29).
Scope: read-only. No credentialed AWS call, no `terraform`, no script that
calls `lab_guard`. Anonymous reads from `public.ecr.aws` only. The kind
cluster `fyp` was not touched (see A.1). One sandbox kind cluster,
`helm-schema-sandbox`, was created and deleted (Section S). No tracked file
changed; this report is the only file written in the repository.

Baseline for "unchanged": `docs/checkpoints/p5-s1-context.md` (written at
`61878b6`). `git diff --stat 61878b6 HEAD -- infra/` touches only
`infra/terraform/`, `infra/manifests/local-path-storage.yaml`,
`infra/scripts/eks-*`, `infra/scripts/lib/aws-lab.sh`,
`infra/scripts/tf-state-bucket.sh` and `infra/scripts/tests/aws-lab/`. No
chart, values file, `infra/ingress/` file, `bootstrap-local.sh`,
`loadgen-run.sh`, `switchover.sh`, `gate-snapshot.sh`, `pre-run-gate.sh`,
`routing-check.sh`, `db-reset.sh`, `pin-image.sh` or `infra/loadgen/` file
changed. Every file:line given for those files in `p5-s1-context.md` still
holds.

---

## A. Repository state

### A.1 Branch, HEAD, status, tags

```
$ git branch --show-current        -> main
$ git rev-parse HEAD               -> ad7db94ff11272fdedf835094df5c499c652b890
$ git log -1 --oneline
ad7db94 docs: P5-S1 Stop 3 accepted, step 1 closes; budget after cycle 3 left as a placeholder, OQ55 treated as a one-off VM pause, eks_apply temp-file trap carried to step 2 (D211)
$ git status --short               -> (empty, clean)
$ git tag --sort=-creatordate | head -10
p5-s1-terraform
p5-s1-b-first-cycle
p5-s1-a-code
p4-s7-acceptance
p4-s7-b-review
p4-s7-b-scripts
p4-s7-a-colours
p4-s6-plumbing
p4-s6-b-charts
p4-s6-a-loadgen
```

Kind clusters at the start of this pass: `fyp`. It was built earlier on
20 Nov in the same session by `infra/scripts/bootstrap-local.sh`, at the
user's request, before this pass was given. All 13 steps passed, and every
pod is Running or Completed. This pass did not read it or change it.

### A.2 Tag `p5-s1-terraform`

```
$ git cat-file -t p5-s1-terraform        -> tag   (annotated)
$ git rev-list -n1 p5-s1-terraform       -> ad7db94ff11272fdedf835094df5c499c652b890 (= HEAD)
```

It exists, and it points at HEAD `ad7db94`. The step 1 close has run.

### A.3 On origin (`git ls-remote`, no fetch)

```
ad7db94ff11272fdedf835094df5c499c652b890  refs/heads/main
133d6f34ef579d28709fbff28dfc46cd04bd58e0  refs/tags/p5-s1-a-code
5228ee018f08961f844ba1296e899d4d8d931f59  refs/tags/p5-s1-b-first-cycle
9ec3d324edb7e66fd5ef8fe683eb642a20e5c90c  refs/tags/p5-s1-terraform
ad7db94ff11272fdedf835094df5c499c652b890  refs/tags/p5-s1-terraform^{}
```

All four are on origin. `main` on origin = local `main` = `ad7db94`.
`p5-s1-a-code` and `p5-s1-b-first-cycle` are tags, not branches. No branch of
those names exists.

### A.4 Tools

| Tool | Version |
|---|---|
| helm | v4.2.2 (GitCommit b05881c, KubeClientVersion v1.36) |
| kubectl | client v1.36.2 (Kustomize v5.8.1) |
| kind | v0.33.0 go1.26.7 linux/amd64 |
| jq | 1.7 |
| shellcheck | 0.9.0 |
| kubeconform | v0.7.0 |
| docker | client 29.1.3 / server 29.1.3 |
| python3 | 3.12.3 |
| uv | 0.12.19 |
| docker buildx | **works now**: `github.com/docker/buildx v0.30.1-desktop.1` |
| crane, skopeo, regctl, oras, yq | all absent |
| `python3 -c 'import yaml'` | works (PyYAML 6.0.1) |

Changed since `p5-s1-context.md` Section B: `docker buildx` was missing on
19 Nov and is present now (Docker Desktop build). So `pin-image.sh:48` no
longer refuses to run.

## B. `infra/scripts/bootstrap-local.sh`, step by step

The file is unchanged since `p5-s1-context.md` Section E. Its line numbers
are the same.

| Step | Lines | What it does | Label |
|---|---|---|---|
| constants | 36-49 | `CLUSTER=fyp`, chart paths, `TRAEFIK_CHART` OCI digest (48), `PATRONI_WAIT_SECONDS=600` | reuse-with-change (the kind config path at 38 goes) |
| 0 checks | 86-90 | needs `docker kind kubectl helm openssl git jq`; `docker info` | reuse-with-change (docker and kind not needed on EKS) |
| 1 cluster | 93-98 | `kind create cluster --config infra/local/kind-fyp.yaml --wait 180s` unless `fyp` exists | kind-only |
| kubeconfig | 100-108 | `mktemp`; `kind get kubeconfig --name fyp >`; `export KUBECONFIG`; `kubectl wait --for=condition=Ready nodes --all --timeout=180s` | reuse-with-change (source becomes the EKS kubeconfig; `lib/aws-lab.sh:14` exports `EKS_KUBECONFIG=$HOME/.kube/fyp-eks`). Always overwrites a pre-set `KUBECONFIG` |
| 2 data secret | 111-112 | `create-secrets.sh` | reuse-with-change: it runs client-side `kubectl apply -f namespace-data.yaml` (`create-secrets.sh:26`), the call type that timed out in D221 |
| 3 data-layer | 115-120 | `helm install data-layer` | reuse-with-change (values file) |
| 4 Patroni wait | 123-148 | rollout status etcd (300 s), patroni (600 s); loop over `patroni-0..2` on `/api/v1/namespaces/data/pods/<pod>:8008/proxy/cluster` until 1 leader + 2 streaming | reuse (needs the API server to reach pod port 8008; `eks-smoke.sh` proved the pod proxy on 8080) |
| 5 grafana secret | 151-152 | `create-grafana-secret.sh` | reuse-with-change: client-side `kubectl apply` (`create-grafana-secret.sh:20`) |
| 6 observability | 155-161 | `helm install observability`; rollout prometheus, grafana | reuse-with-change (values file) |
| 7 ingress | 164-173 | `kubectl apply -f namespace-ingress.yaml` (165); `helm install traefik` (169); rollout | kind-only as configured (hostPort 8088, control-plane placement, `infra/local/kind-fyp.yaml` port mapping) |
| 8 experiment ns | 176-177 | `kubectl apply -f namespace-experiment.yaml` | reuse-with-change (client-side apply) |
| 9 wallet secrets | 180-182 | `create-wallet-secrets.sh` | reuse-with-change (client-side `kubectl apply`, `create-wallet-secrets.sh:46`) |
| 10 db-routing | 185-191 | `helm install db-routing`; rollout haproxy, pgbouncer | reuse-with-change (values file) |
| 11 wallet | 194-204 | `helm install wallet`; rollout 4 Deployments | reuse-with-change (values file) |
| 12 loadgen | 207-215 | `helm install loadgen`; rollout statefulset | reuse-with-change (values file) |
| 13 evidence | 218-219 | `gate-snapshot.sh bootstrap` | reuse (honours the exported `KUBECONFIG`) |
| closing text | 221-231 | `http://localhost:8088`, `--context kind-fyp` port-forwards | kind-only |

### B.1 Release state (D176)

- `release_state()` `bootstrap-local.sh:57-66`. It runs `helm status <name> -n <ns> -o json`.
  - On success it prints `.info.status`.
  - On output matching `release: not found` (`:62`) it prints `absent`.
  - On any other error it dies (`:65`).
- `needs_install()` `:70-83`:
  - `absent` returns 0 (install).
  - `deployed` prints "already deployed; skipping" and returns 1.
  - Anything else prints `helm status`, `helm history` and `helm uninstall` hints, then `exit 1` (`:76-81`).
- Section S shows that `helm status` never downloads the OpenAPI schema.

### B.2 `helm install` commands (exact)

```
118  helm install data-layer   infra/charts/data-layer    -n data       -f infra/charts/data-layer/values-local.yaml
157  helm install observability infra/charts/observability -n monitoring -f infra/charts/observability/values-local.yaml
169  helm install traefik "oci://ghcr.io/traefik/helm/traefik@sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d" \
       -n ingress --skip-crds -f infra/ingress/traefik-values.yaml -f infra/ingress/traefik-values-local.yaml --timeout 5m
187  helm install db-routing   infra/charts/db-routing    -n data       -f infra/charts/db-routing/values-local.yaml
199  helm install wallet       infra/charts/wallet        -n wallet     -f infra/charts/wallet/values-local.yaml --timeout 5m
212  helm install loadgen      infra/charts/loadgen       -n experiment -f infra/charts/loadgen/values-local.yaml --timeout 5m
```

- No `--set`, `--wait`, `--atomic`, `--rollback-on-failure`, `--create-namespace`, `--server-side`, `--disable-openapi-validation` anywhere.
- No `-f values.yaml`: the chart's own `values.yaml` applies as chart defaults.
- Helm 4's default `--wait` is `hookOnly`. The comment at `:196-198` relies on it for the wallet db-init hook.

### B.3 `kubectl apply` calls (all client-side)

| Where | What |
|---|---|
| `bootstrap-local.sh:165` | `infra/manifests/namespace-ingress.yaml` |
| `bootstrap-local.sh:177` | `infra/manifests/namespace-experiment.yaml` |
| `create-secrets.sh:26` | `infra/manifests/namespace-data.yaml` |
| `create-grafana-secret.sh:20` | `infra/manifests/namespace-monitoring.yaml` |
| `create-wallet-secrets.sh:46` | `infra/manifests/namespace-wallet.yaml` |

The Secrets themselves go through `kubectl create` (`create-secrets.sh:43`,
`create-grafana-secret.sh:34`, `create-wallet-secrets.sh:139`) and
`kubectl replace` (`create-wallet-secrets.sh:145`), never `apply`. Whether
`create`, `replace` or `label` fetch the schema was not measured. Step 1
(`lib/aws-lab.sh:159-170`) measured only `apply`.

### B.4 Helpers

All of them are still defined inside `bootstrap-local.sh`:

- `step` (51), `die` (52), `release_state` (57-66) and `needs_install` (70-83);
- the Patroni health loop (129-148), which is inline code, not a function.

`infra/scripts/lib/` now exists. It holds one file, `aws-lab.sh`, which
defines its own `step` (26), `die` (27), `need_tools`, `lab_get`,
`lab_guard`, `use_eks_kubeconfig`, `mono_ns`, `secs`, `wall_s`, `wsecs`,
`utc_stamp`, `confirm`, `tf_init` and `eks_apply` (list at `:16-17`).
`release_state` and `needs_install` are not in it. Sourcing `aws-lab.sh`
also sets `AWS_PROFILE` and `AWS_REGION` and unsets the AWS credential
variables (`:11-13`).

### B.5 Run time on kind (step 7)

`p4-s7-c.md:11, 40`: exit check 8 ran `bootstrap-local.sh` from no cluster,
at `b701d01`. It took **212 s on the monotonic clock** and exited 0 at
09:49:58Z on 15 Nov.

The script prints no per-step times, and `docs/evidence/p4-s7/c8-bootstrap.txt`
holds no timestamps. **Which step took longest is not recorded.** The only
time inside the log is kind's own "Ready after 6s" for the control plane.
The Patroni wait loop printed no retries (`grep -c 'retrying in 5 s'` = 0),
so Patroni was healthy by the time both rollouts had finished. Today's
rebuild (A.1) was not timed either.

## C. Releases and pod-producing objects

Releases installed by `bootstrap-local.sh`: **six**, as you counted.
`data-layer` (data), `observability` (monitoring), `traefik` (ingress),
`db-routing` (data), `wallet` (wallet), `loadgen` (experiment).

Method: `helm template <rel> infra/charts/<chart> -n <ns> -f values-local.yaml`
(chart `values.yaml` as defaults), parsed with PyYAML. No chart sets
`metadata.namespace`; Helm's `-n` decides it. No chart has a DaemonSet, a
bare Pod, a `helm test` pod or initContainers. No `affinity` anywhere.

| Object | Ns | nodeSelector / tolerations source | Other placement | Requests (cpu, mem) | Limits |
|---|---|---|---|---|---|
| StatefulSet `etcd` (3) | data | **absent**: no key in chart or values | `topologySpreadConstraints` fixed in template `etcd-statefulset.yaml:29-32` (zone, maxSkew 1, DoNotSchedule) | 50m, 128Mi | mem 512Mi |
| StatefulSet `patroni` (3) | data | **absent**: no key | tsc fixed in template `patroni-statefulset.yaml:41-47` | 100m, 256Mi | mem 1Gi (`/dev/shm` 256Mi emptyDir counts against it) |
| Deployment `haproxy` (1) | data | values `placement.nodeSelector` / `placement.tolerations` (`haproxy-deployment.yaml:26-33`) | - | 50m, 64Mi | mem 256Mi |
| Deployment `pgbouncer` (1) | data | values `placement.*` (`pgbouncer-deployment.yaml:26-33`) | - | 50m, 32Mi | mem 128Mi |
| StatefulSet `prometheus` (1) | monitoring | values `placement.*` (`prometheus-statefulset.yaml:36-43`) | - | 100m, 256Mi | mem 1Gi |
| Deployment `grafana` (1) | monitoring | values `placement.*` (`grafana-deployment.yaml:25-32`) | - | 50m, 128Mi | mem 1Gi |
| Deployment `account`, `transaction`, `query`, `notification` (1 each; `replicas: 1` fixed in templates) | wallet | values `placement.*` (`account-deployment.yaml:24-31`, `transaction-:26-33`, `query-:25-32`, `notification-:25-32`) | - | 50m, 128Mi each | mem 256Mi each |
| CronJob `db-reset` (suspend true, schedule `0 0 1 1 *`, Forbid) | wallet | values `placement.*` (`db-reset-cronjob.yaml:48-55`) | Jobs made by `db-reset.sh:82` (`create job --from=cronjob/db-reset`) inherit it | 50m, 128Mi (`dbReset.resources`) | mem 256Mi |
| Job `db-init`, hook `pre-install,pre-upgrade`, weight 0, delete policy `before-hook-creation` (`db-init-job.yaml:21-23`) | wallet | values `placement.*` (`db-init-job.yaml:36-43`) | - | 50m, 128Mi (`dbInit.resources`) | mem 256Mi |
| StatefulSet `loadgen` (1) | experiment | values `placement.*` (`loadgen-statefulset.yaml:37-44`) | - | 200m, 256Mi | mem 512Mi (no CPU limit, D184) |
| Deployment `traefik` (1), release `traefik` | ingress | Traefik chart keys `nodeSelector` / `tolerations`, set only in `traefik-values-local.yaml:78-83` | hostPort 8088 (`:74-76`) | 50m, 64Mi (`traefik-values.yaml:55-60`) | mem 256Mi |

With `values-local.yaml`, every object that has `placement.*` renders
`nodeSelector {node-role.kubernetes.io/control-plane: ""}` and the toleration
`{key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}`.

Pods made outside the charts:

- **`wallet-check.sh` probe pod.** It is created in `experiment` by
  `kubectl run` (`wallet-check.sh:124-128`). It copies `nodeSelector`,
  `tolerations`, securityContext and resources from the running
  `transaction` Deployment (`:86-101`), so it follows the wallet placement.
- **local-path helper pod** (`infra/manifests/local-path-storage.yaml:186-202`).
  It tolerates only `node.kubernetes.io/disk-pressure`. The provisioner
  binds it to the target node by name. `eks-smoke.sh` check 9 proved that a
  PVC on the tainted `instruments` node binds.
- **Pods with no placement key and no tolerations (the D216 risk):**
  - etcd and Patroni. On EKS they can only land on the untainted `db-*`
    nodes, which is intended. `eks-smoke.sh` check 5 showed that untargeted
    pods land on db nodes only.
  - Every other pod-producing object gets placement from values, so on EKS
    it lands wherever `values-eks.yaml` says. With empty placement it would
    land on the db nodes.
  - The db-reset Jobs and the db-init hook follow `placement.*`, so they are
    not orphans.

## D. Sizing against `m6g.large`

### Capacity and allocatable

- **Capacity:** `m6g.large` is 2 vCPU and 8 GiB (instance type; AMI
  `AL2023_ARM_64_STANDARD`, `infra/terraform/env/lab.tfvars.json:10-11`).
- **Allocatable: unknown.** No file under `docs/evidence/p5-s1/` records it.
  `grep -il allocatable` matches only the three
  `state-cluster-*.json` Terraform state copies, and they hold no node
  allocatable (only `capacity_type`).
- **The node layout** (`infra/terraform/cluster/main.tf:30-35`):
  - five node groups of one node each;
  - `db-a/b/c` in zones[0..2], untainted;
  - `instruments` and `workload` both in zones[0] (`us-east-1a`, the same
    zone as `db-a`), tainted `fyp.io/role=<role>:NoSchedule`;
  - every node labelled `fyp.io/role=<role>` (`:194-205`).

### DaemonSet requests

These are **not recorded** in repository evidence. The figures below are the
EKS add-on defaults as I know them. They are **not verified** against this
cluster: `aws-node` about 25m CPU per container (2 containers, `aws-node`
and the network-policy agent), `kube-proxy` 100m CPU, no memory requests.
CoreDNS is about 100m CPU and 70Mi memory per replica (also unverified).
`local-path-provisioner` sets no `resources` (`local-path-storage.yaml:88-130`).

Placement seen on 20 Nov (`smoke-20261120T095207Z.txt:56-59`): CoreDNS on
the db nodes in us-east-1a and us-east-1c, `local-path-provisioner` on the
db node in us-east-1b. That follows the scheduler, not a rule, and can differ
per cycle.

### Project requests per node (verified, from C)

| Node | Project pods | CPU req | Mem req | Mem limits |
|---|---|---|---|---|
| db-a | etcd, patroni, CoreDNS (as seen) | 150m + 100m* | 384Mi + 70Mi* | 1536Mi + 170Mi* |
| db-b | etcd, patroni, local-path-provisioner (as seen) | 150m | 384Mi | 1536Mi |
| db-c | etcd, patroni, CoreDNS (as seen) | 150m + 100m* | 384Mi + 70Mi* | 1536Mi + 170Mi* |
| instruments | prometheus, grafana, loadgen | 350m | 640Mi | 2560Mi |
| workload | 4 services, pgbouncer, haproxy, 1 db-reset Job at a time | 400m | 736Mi | 1664Mi |
| workload, extras | db-init hook (install/upgrade only), wallet-check probe (when run), Traefik (no node assigned in the plan) | +50m / +50m / +50m | +128Mi / +128Mi / +64Mi | +256Mi each |

`*` CoreDNS figures are unverified. Add the unverified DaemonSet CPU of about
150m to every node.

### Headroom against capacity

Allocatable is unknown, so these figures are against capacity: 2000m CPU
and 8192Mi memory.

| Node | CPU requested (with ~150m DaemonSets) | Memory requested |
|---|---|---|
| db-a | about 400m | about 454Mi |
| db-b | about 300m | 384Mi |
| db-c | about 400m | about 454Mi |
| instruments | about 500m | 640Mi |
| workload | about 550-700m, depending on extras | 736-1056Mi |

Every node's requests fit well inside capacity. The largest memory-limit
sum, `instruments` at 2560Mi, also fits. Real headroom needs the
allocatable, which must be read from a live node (`kubectl get node -o
json`, `.status.allocatable`). No new sizes are proposed here.

## E. `dbReset.replicas`

- The key exists:
  - `infra/charts/wallet/values.yaml:55-59`: `dbReset:` / `replicas:`
    (empty), with the comment "Streaming replicas db-reset waits for after
    the reset (WALLET_RESET_REPLICAS, D190). Set per environment; left
    empty here so a missing value fails at `helm template`."
  - `infra/charts/wallet/values-local.yaml:13-15`: `replicas: 2`, comment
    "Patroni on kind has two streaming replicas (patroni-0..2, D64)."
  - Used as env `WALLET_RESET_REPLICAS` at `db-reset-cronjob.yaml:73`.
  - Validated as a whole number of 0 or more (`values.yaml:13`).
- **What it controls:** after the reset, the db-reset program waits until
  this many streaming replicas exist. It is not a Job count and not a pod
  replica count.
- **Kind:** 2.
- **Why EKS needs 2:** EKS also runs 3 Patroni members (1 leader + 2
  replicas), and the key has no default, so `values-eks.yaml` must set it.
  If `values-eks.yaml` is layered over `values-local.yaml`, the kind value 2
  already carries over.

## F. Values files

### F.1 Files per chart

Every chart has exactly `values.yaml` and `values-local.yaml`. No
`values-eks.yaml` exists. Traefik has `infra/ingress/traefik-values.yaml`
and `traefik-values-local.yaml`. This is unchanged since `p5-s1-context.md`
Section F.

### F.2 Keys `values-local.yaml` sets, grouped (kind-specific marked K)

| Chart | image | placement | resources | storage | exposure | other |
|---|---|---|---|---|---|---|
| data-layer | `etcd.image.digest` (:10), `patroni.image.tag` (:18), `patroni.image.digest` (:19) | - | - | `etcd.storage.storageClassName: standard` (:12) K | - | - |
| db-routing | `haproxy.image.digest` (:11), `pgbouncer.image.digest` (:17) | `placement.nodeSelector` (:23-24) K, `placement.tolerations` (:25-28) K | - | - | - | - |
| loadgen | `loadgen.image.digest` (:11) | `placement.*` (:21-27) K | - | `storage.storageClassName: standard` (:16) K | - | - |
| observability | `prometheus.image.digest` (:9), `grafana.image.digest` (:18) | `placement.*` (:24-30) K | - | `prometheus.storage.storageClassName: standard` (:12) K | - | `grafana.anonymousViewer: true` (:20) K (comment: "only reachable through kubectl port-forward") |
| wallet | `services.image.digest` (:11) | `placement.*` (:20-26) K | - | - | - | `dbReset.replicas: 2` (:15), not kind-specific |
| traefik (`-local`) | `image.registry`, `.repository`, `.digest` (:5-8), `versionOverride: v3.7.17` (:11) | `nodeSelector` (:78-79) K, `tolerations` (:80-83) K | - | - | `ports.web.hostPort: 8088` (:74-76) K | - |

- **Storage class.** On EKS the default StorageClass is `local-path`
  (`local-path-storage.yaml:155-160`, `is-default-class: "true"`, applied
  by `eks-up.sh`). `gp2` also exists and is not the default
  (`smoke-20261120T095207Z.txt:67-68`). A class named `standard` does not
  exist on EKS, so every `storageClassName: standard` claim would stay
  Pending.
- **Patroni has no class set** even on kind, so it uses the default class.

### F.3 Can `bootstrap-eks.sh` layer `-f values.yaml -f values-local.yaml -f values-eks.yaml`?

I tested this with `helm template` (no cluster) on the observability chart.
A third file set `placement.nodeSelector.node-role.kubernetes.io/control-plane: null`,
`prometheus.storage.storageClassName: null` and a new tolerations list.

```
Deployment grafana nodeSelector {'fyp.io/role': 'instruments', 'node-role.kubernetes.io/control-plane': None}
StatefulSet prometheus pvc data: storageClassName present False
rendered text:
      nodeSelector:
        fyp.io/role: instruments
        node-role.kubernetes.io/control-plane: null
```

Same result without `-f values.yaml`, and the same with
`--set 'placement.nodeSelector.node-role\.kubernetes\.io/control-plane=null'`.

What Helm v4.2.2 does with each kind key when layered:

| Kind-specific key | Type | Can `values-eks.yaml` remove or replace it? |
|---|---|---|
| `placement.nodeSelector.node-role.kubernetes.io/control-plane` (db-routing, loadgen, observability, wallet) | map key | **No.** `null` in a later user file does **not** remove a key that came from an earlier user file. It renders as the literal `node-role.kubernetes.io/control-plane: null`. `null` removes only keys present in the chart's own `values.yaml`, and that file holds `nodeSelector: {}`. What the API server does with the rendered `null` was not tested. |
| `placement.tolerations` (same charts) | list | Yes. A list is replaced as a whole by the later file. |
| `*.storage.storageClassName: standard` (etcd, prometheus, loadgen) | scalar | Yes. Replace it with another value, or `null`. In the test, `null` removed it (the chart default `""` holds the key), and the `with` block then omitted the field, which means the default class. |
| `grafana.anonymousViewer: true` | scalar | Yes. Set it to `false`. |
| Traefik `nodeSelector` map key `node-role.kubernetes.io/control-plane` | map key | Not tested. The Traefik chart is pulled from ghcr.io, which this pass does not read. The same rule should apply, because the chart default for `nodeSelector` is not known to hold this key. |
| Traefik `tolerations` | list | Replaceable as a whole. |
| Traefik `ports.web.hostPort: 8088` | scalar under a map | Can be overridden. Whether `null` removes it depends on whether the Traefik chart's default `ports.web` holds `hostPort`. Not tested. |

So pure layering cannot clear the kind `nodeSelector` key. One of these is
needed:

- a template change (for example a separate `nodeSelector` key per environment);
- not layering `values-local.yaml` for the placement charts;
- or keeping the kind map key and accepting that the rendered output names
  both keys.

This is one input to Q2 (Section G).

## G. Image digests (Q2)

### G.1 Every image reference outside `docs/`

Charts and values:

| File:line | As written |
|---|---|
| `infra/charts/data-layer/values.yaml:8-10` | `repository: gcr.io/etcd-development/etcd`, `tag: v3.6.14`, `digest: ""` |
| `infra/charts/data-layer/values-local.yaml:10` | `digest: "sha256:a491baeaa0cb0c9cd89c0062ac44ece53886e3e5bddad18d2daf36678ce665b6"` |
| `infra/charts/data-layer/values.yaml:30-32` | `repository: public.ecr.aws/i6w7o2q3/fyp/patroni`, `tag: ""`, `digest: ""` |
| `infra/charts/data-layer/values-local.yaml:18-19` | `tag: 17-4.1.5-e9ed956`, `digest: "sha256:f72885b5a2c87edd9ba4c2b8d9c14f8b1568dda6551350c5b021168cc63a3455"` |
| `infra/charts/db-routing/values.yaml:16` / `values-local.yaml:11` | `public.ecr.aws/docker/library/haproxy` / `sha256:c36e0dc11940da71f6b6c4fb264d6d4c56f28823ad339c05c9447fe90619bc74` |
| `infra/charts/db-routing/values.yaml:34` / `values-local.yaml:17` | `public.ecr.aws/i6w7o2q3/fyp/pgbouncer` / `sha256:de1e3306a5817dac1ef16786a427d44d87411a5e03ed065fb6bb9c61e12d246d` |
| `infra/charts/observability/values.yaml:11` / `values-local.yaml:9` | `quay.io/prometheus/prometheus` / `sha256:508729e0e2d18e11fd742a5a5ca70e557b940a93948c3c95fd0123a6fd538b69` |
| `infra/charts/observability/values.yaml:35` / `values-local.yaml:18` | `docker.io/grafana/grafana` / `sha256:dbbc38ea21103cefb50396340cd88afec779c7e070b0a7bf5a75b4ce46651d3f` |
| `infra/charts/wallet/values.yaml:30` / `values-local.yaml:11` | `public.ecr.aws/i6w7o2q3/fyp/wallet-services` / `sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2` |
| `infra/charts/loadgen/values.yaml:20` / `values-local.yaml:11` | `public.ecr.aws/i6w7o2q3/fyp/loadgen` / `sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce` |
| `infra/ingress/traefik-values-local.yaml:6-8` | `registry: public.ecr.aws/docker/library`, `repository: traefik`, `digest: sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a` |

Templates, which only reference values:

- `etcd-statefulset.yaml:39`, `patroni-statefulset.yaml:50`
  (`data-layer.image`);
- `haproxy-deployment.yaml:42`, `pgbouncer-deployment.yaml:45`
  (`db-routing.image`);
- `prometheus-statefulset.yaml:55`, `grafana-deployment.yaml:42`
  (`observability.image`);
- `loadgen-statefulset.yaml:57` (`loadgen.image`);
- `account-deployment.yaml:40`, `transaction-deployment.yaml:42`,
  `query-deployment.yaml:41`, `notification-deployment.yaml:41`,
  `db-init-job.yaml:52`, `db-reset-cronjob.yaml:64` (`wallet.image`).

Every helper refuses an empty or malformed digest (for example
`loadgen/templates/_helpers.tpl:10-11`, `data-layer/templates/_helpers.tpl:13-15`).

Outside the charts:

- `infra/scripts/bootstrap-local.sh:48`: Traefik chart
  `oci://ghcr.io/traefik/helm/traefik@sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d`.
- `infra/scripts/eks-smoke.sh:47` and `infra/manifests/local-path-storage.yaml:201`:
  `public.ecr.aws/docker/library/busybox@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec`.
- `infra/manifests/local-path-storage.yaml:105`:
  `docker.io/rancher/local-path-provisioner@sha256:e757967a5ec338f6a9b371c5a9688bedaa8c3578ea3dd4db329ea0084be0a86f`.
- `infra/local/kind-fyp.yaml:6,16,19,22`: `kindest/node:v1.36.4@sha256:099e0493...` (kind only).
- Dockerfile bases (build inputs, not deployed):
  - `infra/images/patroni/Dockerfile:10`
  - `infra/images/pgbouncer/Dockerfile:12`
  - `infra/loadgen/Dockerfile:15, 18`

### G.2 `pin-image.sh`

Unchanged since `p5-s1-context.md` (P13).

- **How it finds the digest:**
  - `docker buildx imagetools inspect <repo>:<tag> --format '{{json .Manifest}}' | jq -r .digest` (`:72`);
  - then `imagetools inspect --raw <repo>@<digest>`, and a check that the
    body hashes to the digest (`:74-77`);
  - then a refusal unless it is an index listing linux/amd64 and
    linux/arm64 (`:81-92`).
- **What it writes:** only `infra/charts/<chart>/values-local.yaml` (`:66`),
  for the four repositories in its table (`:26-29`: haproxy, fyp/pgbouncer,
  fyp/wallet-services, fyp/loadgen). Patroni is excluded on purpose (`:15-17`).
- **How it edits:** line-based, with `awk` (`:108-137`). It finds `<key>:`
  at column 0, then `image:`, then the first `digest:`, by indentation. It
  replaces the digest line and its two pin comments and keeps every other
  line byte for byte. It is not YAML-aware. It prints a diff and never commits.

### G.3 The three references

| Reference | In the repository? | Other digests of the same image? |
|---|---|---|
| `fyp/loadgen@sha256:3f0bf206...` | Yes, exactly: `infra/charts/loadgen/values-local.yaml:11` | None. Its comment names tag `0.2.0-78bfa5a`, which matches the last `infra/loadgen` commit `78bfa5a` (11 Nov). |
| `fyp/wallet-services@sha256:80f575a8...` | Yes, exactly: `infra/charts/wallet/values-local.yaml:11` | None. Comment names tag `0.2.0-256e24e`. |
| `docker/library/busybox@sha256:a7dbc319...` | Yes, exactly, twice: `infra/scripts/eks-smoke.sh:47` and `infra/manifests/local-path-storage.yaml:201` | None |

### G.4 Reading an index anonymously

All three methods work on the busybox reference:

1. **`docker buildx imagetools inspect <ref>`.** It printed `MediaType:
   application/vnd.oci.image.index.v1+json`, `Digest: sha256:a7dbc319...`,
   and the manifests with platforms (linux/amd64 first).
2. **`docker manifest inspect --verbose <ref>`.** It returned a JSON list of
   descriptors with platforms: linux/amd64, arm/v5, arm/v6, arm/v7,
   **arm64/v8**, 386, ..., plus `unknown/unknown` attestations.
3. **`curl` with an anonymous token.**
   - The token: `GET https://public.ecr.aws/token/?scope=repository:docker/library/busybox:pull`
     returned a token of length 1588.
   - The index: `GET https://public.ecr.aws/v2/docker/library/busybox/manifests/sha256:a7dbc319...`,
     with the OCI index and Docker list `Accept` types, returned
     `content-type: application/vnd.oci.image.index.v1+json`.
   - The body's sha256 is `a7dbc319...`, equal to the digest. Platforms (jq):
     linux/amd64, linux/arm/v5, linux/arm/v6, linux/arm/v7, **linux/arm64/v8**,
     linux/386, linux/ppc64le, linux/riscv64, linux/s390x, with
     `unknown/unknown` attestation entries between them.

None of the A.4 extra tools (crane, skopeo, regctl, oras) is present, and
none is needed.

### G.5 Since step 1 Section J

All nine chart and Traefik digests are byte-identical to those listed in
`p5-s1-context.md` Section J. Index digests are content addresses, so their
platform lists are **unchanged**: all list linux/arm64.

## H. Kind assumptions in the run scripts

| Script | Kubeconfig logic | Honours pre-set `KUBECONFIG`? | Kind mentions | Context-name check |
|---|---|---|---|---|
| `loadgen-run.sh` | `:103-107`: if `KUBECONFIG` is empty, `kind get kubeconfig --name fyp` into `$WORK/kubeconfig` and export | Yes | `:38` "kind timings" comment; `:104-105` fallback; `:173` printed "(kind timings, not measurements)"; `:56` `EV_TAG="p4s7"` (evidence prefix, see R) | None. `:174` prints the context; `:214` records it in meta as `kube_context` |
| `pre-run-gate.sh` | `:60-64` same | Yes | `:24`, `:28-29` comments; `:204` printed "a kind timing, not a measurement" | None (`:65` prints) |
| `gate-snapshot.sh` | `:43-47` same | Yes | `:20` "(docker pause)" comment; `:120` `kubectl get nodes -L topology.kubernetes.io/zone` (zone key only, display) | None (`:118` prints) |
| `routing-check.sh` | `:73-77` same | Yes | `:36-37` comments | None (`:78` prints) |
| `switchover.sh` | `:59-63` same | Yes | `:24-25` comment; `:155` printed "kind timings, not measurements" | None (`:64` prints) |
| `db-reset.sh` | `:50-54` same | Yes | `:23-24` comments; `:100` printed "a kind timing, not a measurement, D59" | None (`:55` prints) |

None of the six mentions `kind-fyp`, `fyp-control-plane`, `docker exec`,
`127.0.0.1`, `localhost` (beyond Prometheus's own target, which is not in
these scripts), Traefik, or a zone value. All of them keep `CLUSTER="fyp"`
only for the kind fallback. Each reaches the cluster through the API server:
pod proxy on Patroni 8008 and HAProxy 8404, service proxy, `kubectl exec`
and `kubectl cp`.

## I. Clocks

### I.1 How `loadgen-run.sh` times the switchover

- **`:232-234`.** `RUN_ID="$(kubectl exec -i loadgen-0 -- loadgen start ...)"`,
  then `T_START="$(mono_ns)"`. That is the **host** CLOCK_MONOTONIC (python3
  on WSL), read **after** the start command has returned, so after the
  `kubectl exec` round trip.
- **`:246-248`.** `sleep 120` on the host. It then prints
  `switchover.sh at <host wall>, +<host mono elapsed since T_START> s after the start returned`.
- **`switchover.sh:111-112`.** `t0=$(mono_ns)` (host monotonic) and
  `w0=$(wall)` (host `date -u`, ms) are read just before `kubectl exec ... patronictl switchover`.
- **`:152-155`.** The script prints only the wall times (issued,
  patronictl returned, complete) and the monotonic **deltas** from `t0`. It
  never prints `t0` itself.
- All of this goes to `<EV>.switchover.txt` and the main `<EV>.txt` (host files).

### I.2 Clocks in `acks.jsonl` and `report.py`

`acks.jsonl` carries both clocks for each row (`records.py:36-54`). Every one
of them is read **inside `loadgen-0`**:

- **Monotonic:** `scheduled_mono_ns`, `sent_mono_ns` and `done_mono_ns`.
- **Wall:** `scheduled_at` (derived as `due_ns + wall_offset`, `run.py:259`),
  `sent_at` (`time.time_ns()` at send, `client.py:116-117`) and `done_at`
  (`client.py:131-132`).
- Wall stamps are UTC with microseconds (`records.py:22-33`).

`report.py` computes `t_s` as `key - manifest.clocks.schedule_start_mono_ns`
(`report.py:100-103, 138`), where key is `sent_mono_ns`, or
`scheduled_mono_ns` for a request never sent. So **`t_s` is the pod's
monotonic clock**. Wall stamps are only labels (`report.py:4-5, 104`), except
in the offset check (`:154-162`, `sent_at - sent_mono_ns`).

### I.3 Does a verdict compare a host timestamp with a pod timestamp?

No verdict in `loadgen-run.sh` does.

- **Verdict 2** (`:339-357`) uses the order of the rows in `acks.jsonl` and `switchover.sh`'s exit code.
- **The step 7 verdicts** (`:375-489`) use only pod monotonic fields and
  `manifest.clocks.schedule_start_mono_ns`. The 503 window is built from
  pod `sent_mono_ns` (`:461-466`).
- **The run-end deadline** (`:258, 265`) is host-monotonic only.
- **Verdict 5** (`:364-365`) reads the host `clockwatch` file and the pod
  report fields side by side, without comparing them.

The only host-to-pod comparison was **exit check 12 / review 4, by hand**
(`docs/evidence/p4-s7/r4-issue-time.txt`). It converted the switchover's
**host wall** time to the pod monotonic scale using the wall-minus-monotonic
offsets of the nearest `acks.jsonl` records (spread 0.00088 ms). It gave
"switchover.sh called at t_s 119.931 s; patronictl switchover issued at
t_s 120.204 s".

That was valid on kind because host and pod shared one kernel, and so one
clock: `b6-clocks.txt` shows the pod's monotonic reading inside the host's
before and after bracket in 3 of 3 readings, and the same
`6.18.33.2-microsoft-standard-WSL2` kernel.

### I.4 Wall anchors in the run records

- **`manifest.json`** has `clocks.start` and `clocks.end`, each
  `{wall, wall_ns, mono_ns}`, plus `schedule_start_mono_ns`
  (`records.py:118-128`). These are taken on the **pod**, so they anchor the
  pod's monotonic clock to the pod's wall clock. Example from
  `runs/r-20261115T122000Z-6eb1`: `start.wall 2026-11-15T12:20:00.495173Z`,
  `start.mono_ns 11783251833089`, `schedule_start_mono_ns 11783351833089`.
- **`meta.json`** has no wall timestamp field. Its keys are in K.1. Only the
  `reset_job` name (`db-reset-YYYYMMDDtHHMMSSz`) and the `snapshot_pre`
  path contain host UTC time, in their names.
- **Host-side events** have only host wall times (`switchover.sh` output,
  `loadgen-run.sh` lines 236, 248, 268) and host monotonic deltas.

To place a host event on `t_s` on EKS, then, you need the host wall clock
compared with the node's wall clock. Nothing records that offset today. The
WSL clock has known faults:

- 15 Nov: about 8% slow;
- 19 Nov: one VM pause of about 130 s;
- 20 Nov: within 0.7 s;
- see also `docs/evidence/p5-s1/b-clock-vs-aws.txt` and `b-clock-drift-60s.txt`.

## J. Item 84 (no changes)

Unchanged since `p5-s1-context.md` Section M. Confirmed today:

1. **The rows verdict.**
   - `loadgen-run.sh:433-449`.
   - `:439-440`: `t_before = int(db0.get("transactions", "-1"))`,
     `t_after = int(db1["transactions"]) if db1 else None`.
   - `:441`: `ok = t_before == 0 and t_after is not None and acked <= t_after <= acked + len(maybe) and not rejected`.
   - It compares **all `transactions`**. `transfer_rows` is collected at
     `:138, 141` (`count(*) ... WHERE kind = 'transfer'`) but not used.
2. **`suspend` and `schedule`** are literals in
   `infra/charts/wallet/templates/db-reset-cronjob.yaml:23-24`:
   `suspend: true  # never runs on a schedule; db-reset.sh starts it (D125, D205)`,
   `schedule: "0 0 1 1 *"`.
   - Only read, at `gate-snapshot.sh:111`
     (`CronJob db-reset: suspend={.spec.suspend}`).
   - No script refuses a run on `suspend != true`. `loadgen-run.sh`,
     `db-reset.sh` and `pre-run-gate.sh` have no check.
3. **`switchover.sh` output.**
   - Lag per member before (`:83`) and after (`:150`):
     `lag=\(.lag // "-")`, the only lag field. Patroni's `/cluster`
     `lag`, in bytes. No `receive_lag` or `replay_lag`.
   - Times: `mono_ns` (`:66`), host CLOCK_MONOTONIC through python3; `wall`
     (`:67`), host `date -u`; `secs` (`:68`).
   - Issue `t0`/`w0` (`:111-112`); patronictl return (`:117-118`); poll
     lines (`:134`); summary (`:152-155`).
   - All are host clocks. The monotonic value of `t0` is never printed.

## K. Run manifests

### K.1 Where they are written, and the keys

- **On the pod:** the loadgen server writes `/runs/<run_id>/manifest.json`
  and `acks.jsonl` on the run volume (`loadgen/values.yaml:36-38`).
- **On the host:** `loadgen-run.sh:269-272` runs `kubectl cp` to
  `docs/evidence/runs/<run_id>/`, then copies clockwatch to
  `clockwatch.txt` (`:282`).
- **`<EV>.meta.json`** is written on the host at `docs/evidence/<UTC>-p4s7-loadgen-<mode>.meta.json`
  (`:84, 212-221`).

`manifest.json` top-level keys (`records.py:131-155`, and the real run
`r-20261115T122000Z-6eb1`): `run_id`, `schema_version`, `pair`, `arm`,
`scenario`, `fault_class`, `threshold`, `repeat`, `workload`, `client`,
`provenance`, `clocks`, `ended_at`, `end_reason`, `end_message`, `counts`,
`slots_fired`, `max_in_flight`, `max_writer_queue_depth`, `rows_written`.

- `provenance` holds `loadgen_version`, `loadgen_revision`,
  `wallet_contract`, `python` and `meta`.
- `clocks` holds `start`, `schedule_start_mono_ns` and `end`.
- All the models are `extra="forbid"` (`records.py:57-58`).

`meta.json` keys (`loadgen-run.sh:218-221`): `driver`, `mode`, `infra_commit`,
`infra_dirty`, `kube_context`, `images`, `helm_releases`,
`services_pods_before`, `reset_job`, `gate_pass_s`, `snapshot_pre`. The same
object is stored as `manifest.provenance.meta`.

### K.2 `--meta-stdin` and extra keys

It still accepts any JSON object with no image change:

- `cli.py:59-66` reads stdin, requires a dict, and posts it as `meta`;
- `server.py:45` declares `meta: dict[str, Any] | None`;
- `records.py:115` declares `Provenance.meta: dict[str, Any] | None`.

The pinned image tag `0.2.0-78bfa5a` matches the last `infra/loadgen` commit,
so the source read here is the image's source. `loadgen-run.sh` builds the
input at `:207-221` and sends it at `:232-233`:

```
212  jq -n \
213    --arg commit "$(git -C "${REPO_ROOT}" rev-parse HEAD)" --argjson dirty "${dirty}" \
214    --arg context "$(kubectl config current-context)" --arg mode "${MODE}" \
215    --slurpfile images "${WORK}/images.json" --slurpfile helm "${WORK}/helm.json" \
...
218    '{driver: "infra/scripts/loadgen-run.sh", mode: $mode, infra_commit: $commit, infra_dirty: $dirty,
219      kube_context: $context, images: $images[0], helm_releases: $helm[0], ...
232  RUN_ID="$(lg -i "${POD}" -- loadgen start ... --meta-stdin < "${EV}.meta.json")"
```

### K.3 Where `environment`, `instance_type`, `node_ami_release` and `kubernetes_version` could go

These are candidates only. Nothing was added.

1. **The `jq -n` object at `loadgen-run.sh:212-221`.** The values land in
   both `meta.json` and `manifest.provenance.meta`, with no image change.
   Sources:
   - `kubectl get node -o json` labels (`node.kubernetes.io/instance-type`,
     `fyp.io/role`, `topology.kubernetes.io/zone`);
   - `.status.nodeInfo.kubeletVersion` and `.osImage`;
   - the server version from `kubectl version -o json`.

   The AMI release version is not a standard node field. It would need the
   node group (an AWS call) or a label EKS sets. That label was not checked.
2. **`gate-snapshot.sh`.** It already prints nodes with the zone column
   (`:120`), so it could print these fields as text evidence.
3. **First-class fields in `Manifest`.** That would need a
   `records.py` change and a new image, because the model is `extra="forbid"`.

## L. Evidence export (step 7, correction 17)

It was done **by hand**. There is no committed script: `git grep
'query_range\|api/v1/query' -- infra` returns nothing.

- **The method,** from the file headers and `p4-s7-c.md:190, 207, 237`:
  `kubectl port-forward` to `monitoring/prometheus-0`, then
  `/api/v1/query_range` with step 5s over fixed UTC windows.
  - `c18-dashboard-series/index.tsv` line 2: "Prometheus /api/v1/query_range, step 5s, via a port-forward to monitoring/prometheus-0".
  - `c17-panel5-raw.json` field `source`: the same.
  - The expressions were copied verbatim from `failover-overview.json` at HEAD.
- `p4-s7-c.md:190`: "Every port-forward was stopped after its export."
- **The exact commands are not recorded** in the notes or the checkpoint.

## M. Secrets

| Secret | Namespace | Keys | Created by | Values |
|---|---|---|---|---|
| `patroni-credentials` | data | `superuser-password`, `replication-password` | `create-secrets.sh:43-45` | random, `openssl rand -hex 24`, generated only when the Secret is absent (`:29-32`); kept otherwise |
| `grafana-admin` | monitoring | `admin-user`, `admin-password` | `create-grafana-secret.sh:34-36` (file lines) | `admin-user` fixed `admin`; `admin-password` random hex 24, only when absent |
| `pgbouncer-auth` | data | `userlist.txt` (lines for `wallet_writer`, `wallet_reader`, `pgbouncer_stats`) | `create-wallet-secrets.sh:152-153` | each password reused from either Secret if present, else random hex 24 (`:94-110`) |
| `wallet-db-credentials` | wallet | `owner-password`, `writer-password`, `reader-password`, `superuser-password` | `create-wallet-secrets.sh:154-158` | owner, writer and reader as above; `superuser-password` always re-read from `data/patroni-credentials` (`:70-76`) |

No chart creates a Secret (`grep 'kind: Secret'` finds none). Helm's own
release Secrets (`sh.helm.release.v1.*`) are the only others.

Values held in more than one namespace:

- the PostgreSQL superuser password (`data/patroni-credentials` and `wallet/wallet-db-credentials`);
- the `wallet_writer` and `wallet_reader` passwords (`data/pgbouncer-auth`
  `userlist.txt` and `wallet/wallet-db-credentials`).

Nothing is read from a file in the repository. All values come from
`openssl rand` on the machine running the script.

## N. Observability on EKS

### N.1 Scrape jobs

`infra/charts/observability/files/prometheus.yml`. All jobs use
`static_configs`; there is no service discovery. Interval 5s, timeout 3s
(`:13-16`).

| Job | Lines | Targets |
|---|---|---|
| prometheus | 20-24 | `localhost:9090` |
| patroni | 27-41 | `patroni-{0,1,2}.patroni.data.svc.cluster.local:8008` |
| etcd | 44-55 | `etcd-{0,1,2}.etcd.data.svc.cluster.local:2379` |
| wallet | 60-70 | `{account,transaction,query,notification}.wallet.svc.cluster.local:8000`, path `/metrics/` |
| loadgen | 73-77 | `loadgen.experiment.svc.cluster.local:8080` |
| haproxy | 80-84 | `haproxy.data.svc.cluster.local:8404` |

There is no Traefik job, no node job, no kubelet or cAdvisor job, and no
kind node address. Every target is a cluster DNS name or localhost, so all
13 targets would exist on EKS, provided the release and namespace names
stay the same.

### N.2 Service types

- **Grafana** (`grafana-service.yaml`): no `type`, so the default
  `ClusterIP`.
- **Prometheus** (`prometheus-service.yaml:13`): headless (`clusterIP: None`).
- **Wallet services:** `ClusterIP` (`account-service.yaml:11` and the others).
- **etcd, Patroni, loadgen:** headless.
- **Traefik:** `service.spec.type: ClusterIP` (`traefik-values.yaml:52-54`).

No `NodePort`, `nodePort` or `LoadBalancer` appears in any chart or values
file. Ingresses: `wallet/templates/ingress.yaml` and
`loadgen/templates/ingress.yaml`, both `ingressClassName: traefik`, with no
host. On kind they are reached through Traefik's hostPort 8088 only.

## O. Node clock checks

No committed script reads `chronyc`, `chrony`, `timedatectl`, `ntpq` or any
node clock source (`git grep` over `infra/` finds nothing).

Step 7's clock checks were all host-side:

- **`clockwatch.py`** (committed): host wall vs host monotonic every 0.25 s,
  with a 50 ms step threshold, run by `loadgen-run.sh:226`.
- **Exit check 6, `b6-clocks.txt`:** host monotonic before and after vs the
  pod's monotonic, through `kubectl exec`, 3 readings, plus the kernel
  release compared. There is no committed script for it; only the evidence.
- **`c0-drift-300s.txt`:** a 300 s host wall-vs-monotonic check after the
  WSL restart. It shows a 2179 ms step at about 30 s.
- **Step 1 host-vs-AWS checks:** `docs/evidence/p5-s1/b-clock-vs-aws.txt`
  and `b-clock-drift-60s.txt`.

## P. `eks_apply`

`infra/scripts/lib/aws-lab.sh:171-186`:

```
171 eks_apply() { # file|-
172   local tmp attempt rc=0
173   tmp="$(mktemp)"
174   if [[ "$1" == - ]]; then cat > "${tmp}"; else cat -- "$1" > "${tmp}"; fi
175   for attempt in 1 2 3; do
176     echo "kubectl apply --server-side: attempt ${attempt} of 3"
177     rc=0
178     kubectl apply --server-side --field-manager=fyp-eks --force-conflicts --validate=false \
179       -f "${tmp}" || rc=$?
180     if [[ "${rc}" -eq 0 ]]; then rm -f "${tmp}"; return 0; fi
181     echo "kubectl apply --server-side: attempt ${attempt} failed (exit ${rc})"
182     if [[ "${attempt}" -lt 3 ]]; then sleep 10; fi
183   done
184   rm -f "${tmp}"
185   return "${rc}"
186 }
```

- **Where the file is created:** `mktemp` at `:173`, in `$TMPDIR` or `/tmp`,
  with no template.
- **When it is removed:** only on the two normal returns (`:180`, `:184`).
- **No `trap` removes it.**
  - `grep -n trap` finds none in `lib/aws-lab.sh` or `eks-smoke.sh`.
  - `eks-up.sh:43` and `eks-down.sh:52` trap only their own `WORK` and plan files.
- **Ways it is left behind:**
  - `cat` failing at `:174` under `set -e` (for example, a missing file);
  - Ctrl-C or a kill during `kubectl` or `sleep 10`;
  - `die` from a caller while a pipe feeds it.

## Q. Item 83 (commit `61878b6`)

```
61878b687e33ab35e2c362fc1ec32b8ebf4d1599
Ywintersss Sun Nov 15 20:51:59 2026 +0800

docs: P4-S7 Phase C after review, panel 5 negatives are scrape-time skew, dashboard series exported, suspend true in both runs, the N1 drop was a Notification 503 at the switchover (D133, D187)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>

 docs/checkpoints/p4-s7-c.md | 99 +++++++++++++++++++++++++++++++++++++++++++++
```

Summary (`p4-s7-c.md` Section 14):

1. **Compared:** panel 5's expression, against the raw
   `patroni_xlog_location`, `patroni_xlog_replayed_location` and
   `patroni_replica` series and their sample `timestamp()`s, over both run
   windows.
2. **Found:** all 45 negative points sit where the leader's sample was
   older than the replica's, by 3.4 to 4.7 s. That is scrape-time skew, not
   real negative lag, and the panel is accurate to about one scrape interval.
3. **Also:** all 11 panels' queries were exported for both windows; `suspend=true` held in both runs.
4. **Also:** the N1 drop was one Notification 503 at 12:22:05Z, the
   switchover moment.
5. **Evidence:** `docs/evidence/p4-s7/c17-panel5-raw.json`,
   `c17-panel5-raw-steady.json`, `c17-panel5-analysis.txt`,
   `c18-dashboard-series/` (22 JSON files and `index.tsv`) and
   `c19-suspend.txt`. These are local only (see R1).

## R. Other surprises for `values-eks.yaml` and `bootstrap-eks.sh`

1. **`docs/evidence` is git-ignored** (`.gitignore:1`). Only
   `docs/evidence/2026-10-08-gate1-etcd.txt` is tracked. Everything under
   `docs/evidence/p4-s7/`, `p5-s1/` and `runs/` exists only on this machine.
   That includes three Terraform state copies (`p5-s1/state-cluster-*.json`)
   and the run folders.
2. **Helm `null` cannot clear a map key set by an earlier `-f` file** (F.3).
   Layering `values-local.yaml` under `values-eks.yaml` leaves
   `node-role.kubernetes.io/control-plane: null` in every rendered
   `nodeSelector`.
3. **`standard` does not exist on EKS.** The EKS default class is
   `local-path` (`eks-up.sh` applies `infra/manifests/local-path-storage.yaml`).
   - Its volumes are directories on one node, with reclaim `Delete`.
   - Each node group has exactly one node. Replacing a node deletes its data
     (`eks-up.sh:85`, D220).
   - Prometheus and loadgen PVCs are kept on uninstall
     (`whenDeleted: Retain`, `prometheus-statefulset.yaml:23`,
     `loadgen-statefulset.yaml:25`).
4. **`instruments` and `workload` share zone us-east-1a with `db-a`.** A
   zone-level fault in us-east-1a would hit monitoring, the Load Generator,
   all four services, HAProxy and PgBouncer together with one Patroni
   member.
5. **Five client-side `kubectl apply` calls** in the bootstrap path (B.3).
   This is the call type that timed out downloading the OpenAPI schema in
   step 1 cycle 2 (D221). Only `eks_apply` has the server-side fix, and it
   is in the AWS library.
6. **`loadgen-run.sh:56` hard-codes `EV_TAG="p4s7"`**, used for every
   evidence name and snapshot label. An EKS run would be labelled `p4s7-...`.
   Several printed lines also say "kind timings" (H).
7. **Every `loadgen-run.sh` step is a round trip to us-east-1.** That covers
   `kubectl exec` (start, status polls every 2 s), the API proxy reads and
   `kubectl cp`. The 120 s switchover delay starts after the start
   command's round trip returns (I.1).
8. **Traefik has no EKS shape yet.**
   - Its image pin and `versionOverride` are only in the `-local` file.
   - The chart is pulled from `ghcr.io`.
   - Both its placement and its exposure are kind-specific.
   - Any `LoadBalancer` would block `terraform destroy` (N.2).
   - The wallet UI target is `http://localhost:8088`, which is the kind
     port mapping.
9. **Grafana and the local-path provisioner pull from Docker Hub**
   (`docker.io/grafana/grafana`, `docker.io/rancher/local-path-provisioner`).
   EKS nodes pull through one NAT IP, which is subject to Docker Hub's
   anonymous rate limit. The other images come from ECR Public, quay.io and
   gcr.io.
10. **`bootstrap-local.sh` ignores a pre-set `KUBECONFIG`** (`:102-105`).
    The run scripts honour it (H). The secret scripts use whatever context
    is current and only print it.
11. **The Patroni checksum annotation still hashes a missing file.**
    `patroni-statefulset.yaml:30` uses `files/patroni.yml`; the real file is
    `files/patroni.yaml`. So a `pg_hba` change for EKS
    (`patroni.yaml:52` "Tighten before EKS.") would not roll the pods.
12. **The wallet db-init hook runs on `pre-install,pre-upgrade`.** Helm 4
    waits for it with a watch (`hookOnly`). Section S shows that `--wait`
    and uninstall `--wait` use long-lived watch requests. Over a slow link
    those count against `--timeout` (5m).
13. **`p5-s1-context.md` P items still open:** 2, 3, 5, 6, 8, 9, 11, 12, 14
    and 15. Item 7 is answered in E. Item 13 changed: buildx is present now.

---

## S. Sandbox: does helm download the API server's schema? (Q1)

### S.1 Flags (helm v4.2.2)

From `helm install --help` (`helm upgrade --help` is identical, except where
noted):

```
--disable-openapi-validation   if set, the installation process will not validate rendered templates against the Kubernetes OpenAPI Schema
--server-side                  object updates run in the server instead of the client (default true)
      upgrade:  --server-side string  must be "true", "false" or "auto". Object updates run in the server instead of the client ("auto" defaults the value from the previous chart release's method) (default "auto")
--force-conflicts              if set server-side apply will force changes against conflicts
--force-replace                force resource updates by replacement
--skip-schema-validation       if set, disables JSON schema validation          (chart values.schema.json, not OpenAPI)
--dry-run string[="unset"]     ... "none" (default), "client", or "server" ...
--take-ownership               if set, install will ignore the check for helm annotations and take ownership of the existing resources
--rollback-on-failure          ... The --wait flag will be default to "watcher" if --rollback-on-failure is set
--wait WaitStrategy[=watcher]  ... Default when flag is omitted: 'hookOnly'. (default hookOnly)
```

- There is no `--field-manager` flag. The field manager is `helm` (S.4).
- **This helm applies server-side by default:** install `--server-side`
  defaults to `true`, and upgrade's `auto` follows the previous release.

### S.2 Sandbox

- **Clusters before:** `kind get clusters` -> `fyp`.
- **Created:** `kind create cluster --name helm-schema-sandbox --kubeconfig <tmp>/kc/admin.yaml --image kindest/node:v1.36.4@sha256:099e0493...`.
  - The image is the one `fyp` uses, already local, so nothing was pulled.
  - It took 43.7 s; the node was Ready on v1.36.4.
- **Kubeconfigs untouched:** `~/.kube/config` was not written (mtime 17:15,
  before the pass; `grep -c helm-schema-sandbox` = 0).
- **Throwaway chart in the temporary directory:**
  - ConfigMap `probe` (`data.greeting` from values);
  - Deployment `probe` on the busybox reference above, running `sleep 3600`.
- **Fresh caches per case:** `HELM_CACHE_HOME`, `HELM_CONFIG_HOME`,
  `HELM_DATA_HOME` and `KUBECACHEDIR` (and also `HOME`) pointed at a new
  temporary directory for every case, removed afterwards.

### S.3 Method

- `kubectl proxy --port 18101` against the sandbox (admin kubeconfig).
- A stdlib-only Python forwarder on 127.0.0.1:18102 in front of it. It logs
  method, full path with query, status and response bytes per request.
- helm used a kubeconfig whose only server is `http://127.0.0.1:18102`.
- Limitation: the forwarder buffers each response. Watch requests (only
  `uninstall --wait` used them) therefore hang until their timeout. That hit
  only the two clean-up uninstalls, not the measured cases.

### S.4 Results

Requests per case, grouped by path. Discovery is `/version`, `/api` and
`/apis`. Every `/openapi/` request is shown with its size.

**Case 1, `helm install` (default flags):** 14 requests, rc 0.

```
GET  /version, /version?timeout=32s, /api?timeout=32s (7052 B), /apis?timeout=32s (18189 B)
GET  /api/v1/namespaces/default/secrets?labelSelector=name=probe,owner=helm      (release lookup)
GET  /openapi/v3?timeout=32s                                     200   10203 B   <-- OPENAPI
GET  /openapi/v3/api/v1?hash=...&timeout=32s                     200 1591581 B   <-- OPENAPI
GET  /openapi/v3/apis/apps/v1?hash=...&timeout=32s               200  711332 B   <-- OPENAPI
GET  configmaps/probe 404, deployments/probe 404
POST secrets (release v1)
PATCH configmaps/probe?fieldManager=helm&fieldValidation=Strict&force=false     201
PATCH deployments/probe?fieldManager=helm&fieldValidation=Strict&force=false    201
PUT  secrets/sh.helm.release.v1.probe.v1
openapi: 3 requests, 2,313,116 bytes
```

**Case 2, `helm upgrade`, no change (default flags):** 17 requests, rc 0.
It is the same as case 1, plus a second `GET /openapi/v3` (304, 0 B), GET
and PATCH for each object (200), and PUTs of release v1 and v2. **openapi: 4
requests, 2,313,116 bytes.**

**Case 3, `helm upgrade --set greeting=bye` (default flags):** 17 requests,
rc 0. `/openapi/v3` was fetched twice (200, 10203 B each), plus `api/v1` and
`apps/v1`. **openapi: 4 requests, 2,323,319 bytes.**

**Case 4, cases 1 to 3 with `--disable-openapi-validation`** (after an
uninstall): 11, 13 and 13 requests, all rc 0. **Zero `/openapi/` requests in
each.** The rest is identical: same discovery, same release lookup, same
`PATCH ...?fieldManager=helm&fieldValidation=Strict&force=false`.

**Case 5:**

- `helm status probe`: 7 requests. `/version`, the release Secret lookup,
  `/api`, `/apis`, then `GET configmaps/probe?includeObject=Object`,
  `deployments/probe?includeObject=Object` and
  `pods?includeObject=Object&labelSelector=app=probe`. **No `/openapi/`.**
- `helm list -A`: 2 requests, `/version` and
  `GET /api/v1/secrets?labelSelector=owner=helm`. **No `/openapi/`.**

**`managedFields` after case 1:**

```
ConfigMap probe:  {"manager":"helm","operation":"Apply"}
Deployment probe: {"manager":"helm","operation":"Apply"}
                  {"manager":"kube-controller-manager","operation":"Update","subresource":"status"}
after case 3, ConfigMap probe: {"manager":"helm","operation":"Apply"}
```

So helm applies server-side with field manager `helm`, operation `Apply`.

**Extra case 6: an invalid field** (`notAField: oops` at the top of a
ConfigMap). This shows what the flag gives up.

- **Default flags:** 11 requests, including `/openapi/v3` and
  `/openapi/v3/api/v1` (1,601,784 B). helm still sent the PATCH.
- **With `--disable-openapi-validation`:** 9 requests, no `/openapi/`.
- **Both runs failed identically** at the server:

  ```
  Error: INSTALLATION FAILED: server-side apply failed for object default/probe-bad /v1, Kind=ConfigMap:
  failed to create typed patch object (...): .notAField: field not declared in schema
  PATCH .../configmaps/probe-bad?fieldManager=helm&fieldValidation=Strict&force=false -> 500
  ```

- In both, helm had already written a release record (POST, then PUT of
  `sh.helm.release.v1.<name>.v1`), so the release exists in state `failed`.

### S.5 Clean-up

- Killed the proxy and the forwarder.
- `kind delete cluster --name helm-schema-sandbox --kubeconfig <tmp>/kc/admin.yaml`
  printed `Deleted nodes: ["helm-schema-sandbox-control-plane"]`.
- **Clusters after:** `kind get clusters` -> `fyp`, which **matches the
  list before** (`diff` empty).
- No sandbox container is left (`docker ps | grep -c sandbox` = 0).
- The temporary directories were removed: forwarder, chart, kubeconfigs,
  caches and logs. The results above were copied from the logs before
  removal.

### S.6 Answer

`helm install` and `helm upgrade` both download the API server's OpenAPI v3
schema on every call. That is the root document plus one document per
group-version in the chart: about 2.3 MB for `v1` and `apps/v1` alone. Each
request carries a client timeout of 32 s. A no-change upgrade downloads it
too. `helm status` and `helm list` never do.

So an idempotent second run of a bootstrap that calls only `helm status`
fetches no schema. A first install does, once per release, and the
`wallet` chart adds `batch/v1` and `networking.k8s.io/v1`.

`--disable-openapi-validation` on install and upgrade removes every
`/openapi/` request and changes nothing else on the wire. This helm applies
server-side by default (field manager `helm`, operation `Apply`), and it
always sends `fieldValidation=Strict`. So the API server still validates
every object against its own schema.

In the one test made, an undeclared field, the client-side validation caught
nothing that the server did not. Both runs failed with the same server
error. The flag therefore did not let a bad template reach the cluster in
this test. Two points remain:

- a template the server rejects still leaves a release in state `failed`,
  which `needs_install` (D176) will refuse on the next run;
- other kinds of error (type mismatches, CRDs, `--server-side=false`) were
  not tested.

---

## Facts the brief must not get wrong

- HEAD is `ad7db94` on `main`, clean. The annotated tag `p5-s1-terraform` is on `ad7db94`. `main` and the three `p5-s1-*` tags are on origin. `p5-s1-a-code` and `p5-s1-b-first-cycle` are tags, not branches.
- `docker buildx` now works in WSL (v0.30.1-desktop.1), so `pin-image.sh` can run. No yq, crane, skopeo, regctl or oras. PyYAML is available to `python3`.
- `bootstrap-local.sh` installs six releases with only `-f values-local.yaml` (Traefik two files). There is no `--wait`, no `--atomic`, no `--disable-openapi-validation`. It always overwrites `KUBECONFIG`.
- The bootstrap path makes five client-side `kubectl apply` calls (B.3). They are the D221 failure type.
- Helm v4.2.2 applies server-side by default with `fieldValidation=Strict`. `install` and `upgrade` download `/openapi/v3` (about 2.3 MB for v1 + apps/v1). `--disable-openapi-validation` removes that and nothing else. `status` and `list` never download it.
- A `null` in a later values file does not remove a map key set by an earlier values file. It renders as `key: null`. Lists are replaced whole. A scalar set to `null` is removed when the chart default holds the key.
- The EKS default StorageClass is `local-path`. `standard` exists only on kind. Patroni sets no class anywhere.
- Node labels and taints are `fyp.io/role=db|instruments|workload`. Only `instruments` and `workload` are tainted (`NoSchedule`). Both are in us-east-1a with `db-a`.
- etcd and Patroni have no placement key. Every other chart object uses `placement.nodeSelector` / `placement.tolerations`. Traefik uses its chart's own `nodeSelector` / `tolerations`.
- `dbReset.replicas` is the number of streaming replicas db-reset waits for (`WALLET_RESET_REPLICAS`), not a Job or pod count. It must be set (2) or the render fails.
- The three reference digests are exactly the ones in the repository (G.3). No other digest of those images exists in it.
- `t_s` in the report is the loadgen pod's monotonic clock. `switchover.sh` and the 120 s delay use the host's clocks. No verdict compares them. Step 7's issue-time conversion was by hand and relied on kind's shared kernel.
- `--meta-stdin` accepts any JSON object. `manifest.json` models are otherwise `extra="forbid"`.
- `docs/evidence/` is git-ignored. Step 7 and step 1 evidence, including Terraform state copies, is local only.
- Node allocatable is not recorded anywhere in the repository.

## Decisions the brief has to make

### 1. Q1: how `bootstrap-eks.sh` calls helm

- **a. `--disable-openapi-validation` on every `helm install`** (and on any
  scripted upgrade).
  - Evidence: S.4 cases 4 and 6. No `/openapi/` traffic; the server still
    validates with `fieldValidation=Strict`; the same error for an
    undeclared field.
- **b. Leave the default and add retries around `helm install`.**
  - Evidence: S.4 cases 1 to 3. About 2.3 MB or more per install, with a
    32 s client timeout per request.
  - A failed attempt can leave a `failed` release, which `needs_install` refuses.
- **c. Either way, the namespace and Secret steps also need a server-side
  path.** `eks_apply`, or `kubectl apply --server-side`, for the five
  `kubectl apply` calls in B.3.

### 2. Q2: how the EKS digests stay equal to kind's

- **a. Layer `-f values-local.yaml -f values-eks.yaml`.** The digests are
  equal by construction.
  - Against: F.3. The kind `nodeSelector` key cannot be removed by values
    alone; it renders as `null`. `storageClassName`, tolerations and
    `anonymousViewer` can be overridden.
- **b. A standalone `values-eks.yaml` with the digests copied in, plus a
  check that they match.**
  - A comparison script reading both files with PyYAML; yq is absent.
  - `pin-image.sh` writes only `values-local.yaml`, line-based (G.2).
- **c. Extend `pin-image.sh` to write the same digest into both files.**
  - buildx is present now.
  - Its table has no etcd, Patroni, Prometheus, Grafana or Traefik entry;
    those were pinned by hand.
- **d. Move the digests into each chart's `values.yaml`.** They are the
  same in every environment.
  - Against: it contradicts the "set per environment" comments and the D131
    `values-local.yaml` target.

### 3. The switchover timing on EKS (Section I)

- **a. Keep the host timing, and place the issue on `t_s` through wall clocks.**
  - That is host wall vs the pod's `sent_at` and `manifest.clocks`. The
    error is the laptop-to-node wall offset, which nothing records today,
    and WSL drift is a known fault (I.4).
- **b. Measure the host-to-pod wall offset at run time.**
  - Use a bracket of host wall before and after `kubectl exec loadgen-0 -- python -c time.time_ns()`,
    the b6 method on the wall clock.
  - The error is about half the round trip to us-east-1, which was not
    measured here.
- **c. Take the issue time from the cluster side.**
  - Candidates: the runner pod's wall clock at `patronictl`, or Patroni's
    own history and log timestamps.
  - Both are on Amazon Time Sync, as is `loadgen-0`'s wall clock.
  - Pod monotonic clocks differ between nodes, so only wall clocks line up.
- **d. Leave item 84.3 (print `t0` in monotonic ns) as is.** Host monotonic
  has no relation to the pod's clock on EKS, so on its own it no longer
  places the issue on `t_s`.

### 4. Placement where values have no key (Section C)

- **a. etcd and Patroni.**
  - Option 1: leave them untargeted, relying on the taints.
    `eks-smoke.sh` check 5 showed that untargeted pods land on db nodes
    only; the zone spread puts one per db node.
  - Option 2: add `fyp.io/role=db` placement keys to the data-layer
    templates. That is a chart change, which needs a fresh install, not an
    upgrade (D83).
- **b. Traefik.** Which node (workload, instruments or db), and how it is
  reached without a hostPort and without a `LoadBalancer`. A
  `LoadBalancer` blocks `terraform destroy`.
- **c. Where every other placement goes** (`workload` vs `instruments`,
  per the plan). Set by `values-eks.yaml`, subject to Q2's layering finding.
  The wallet-check probe pod and the db-reset Jobs follow the wallet values
  automatically.

### 5. Storage class on EKS

- `storageClassName: ""` (the default, `local-path`), or an explicit
  `local-path`, for etcd, Prometheus and the Load Generator.
- Patroni already uses the default.

### 6. Run labels

- `loadgen-run.sh:56` `EV_TAG="p4s7"` and the "kind timings" text (R6).
- Where `environment`, `instance_type`, `node_ami_release` and
  `kubernetes_version` go (K.3).

---

## T. kubectl schema downloads (follow-up, 20 Nov 2026)

Same rules as Section S. Read-only in the repository, no credentialed AWS
call, `fyp` not touched. kubectl v1.36.2 (client), kind v0.33.0, node
v1.36.4.

### T.1 Every kubectl verb and flag combination in the eleven scripts

Paths are under `infra/scripts/`. "pod proxy" and "service proxy" mean a
`/api/v1/namespaces/<ns>/{pods,services}/<name>:<port>/proxy/...` path.
`config current-context` makes no request (T.3, case c01).

| # | Combination | file:line |
|---|---|---|
| 1 | `config current-context` | `bootstrap-local.sh:106`, `create-secrets.sh:23`, `create-wallet-secrets.sh:43`, `loadgen-run.sh:174`, `loadgen-run.sh:214`, `pre-run-gate.sh:65`, `gate-snapshot.sh:118`, `routing-check.sh:78`, `switchover.sh:64`, `db-reset.sh:55`, `wallet-check.sh:77` |
| 2 | `wait --for=condition=Ready nodes --all --timeout=180s` | `bootstrap-local.sh:108` |
| 3 | `-n NS rollout status statefulset/X --timeout=Ns` | `bootstrap-local.sh:124`, `:125`, `:160`, `:215` |
| 4 | `-n NS rollout status deployment/X --timeout=300s` | `bootstrap-local.sh:161`, `:173`, `:190`, `:191`, `:203` |
| 5 | `get --raw` pod proxy | `bootstrap-local.sh:133`, `pre-run-gate.sh:74`, `pre-run-gate.sh:88`, `gate-snapshot.sh:77`, `gate-snapshot.sh:93`, `routing-check.sh:153`, `switchover.sh:74` |
| 6 | `get --raw` service proxy | `loadgen-run.sh:158` |
| 7 | `apply -f <namespace manifest>` (client-side) | `bootstrap-local.sh:165`, `:177`, `create-secrets.sh:26`, `create-grafana-secret.sh:20`, `create-wallet-secrets.sh:46` |
| 8 | `-n NS get secret NAME` (table, to /dev/null) | `create-secrets.sh:29`, `create-grafana-secret.sh:22`, `create-wallet-secrets.sh:71` |
| 9 | `-n NS create secret generic NAME --from-file=K=F ...` | `create-secrets.sh:43`, `create-grafana-secret.sh:34` |
| 10 | `-n NS label secret NAME k=v` | `create-secrets.sh:47` |
| 11 | `-n NS get secret NAME -o go-template=...` | `create-wallet-secrets.sh:62`, `loadgen-run.sh:129`, `routing-check.sh:98`, `routing-check.sh:104`, `wallet-check.sh:105` |
| 12 | `-n NS create secret generic NAME --from-file... --dry-run=client -o yaml` | `create-wallet-secrets.sh:126` |
| 13 | `label --local -f - -o yaml k=v` | `create-wallet-secrets.sh:127` |
| 14 | `-n NS create secret generic NAME --from-file... --dry-run=client -o go-template=...` | `create-wallet-secrets.sh:135` |
| 15 | `create -f FILE` (a Secret) | `create-wallet-secrets.sh:139` |
| 16 | `replace -f FILE` (a Secret) | `create-wallet-secrets.sh:145` |
| 17 | `-n NS exec POD -- CMD` | `loadgen-run.sh:180` and `:260` (via `lg`, `:114`), `gate-snapshot.sh:54` (under `timeout`), `gate-snapshot.sh:130`, `db-reset.sh:69` |
| 18 | `-n NS exec -i POD -- CMD` (stdin) | `loadgen-run.sh:232` (via `lg -i`) |
| 19 | `-n NS exec -i POD -c C -- sh -c ...` (stdin) | `loadgen-run.sh:131`, `routing-check.sh:124` |
| 20 | `-n NS exec POD -c C -- patronictl switchover ...` | `switchover.sh:102` (run at `:114`) |
| 21 | `-n NS get pods -l L --field-selector=status.phase=Running -o go-template=...` | `loadgen-run.sh:125`, `pre-run-gate.sh:84` (under `timeout`), `gate-snapshot.sh:89`, `routing-check.sh:91`, `routing-check.sh:148` |
| 22 | `-n NS get pods [-l L] -o go-template=...` | `loadgen-run.sh:200`, `routing-check.sh:83`, `wallet-check.sh:111` |
| 23 | `-n NS get deployment X -o jsonpath=...` | `loadgen-run.sh:157` |
| 24 | `-n NS get pod X -o jsonpath=` with a `[?()]` filter | `loadgen-run.sh:178` |
| 25 | `-n NS get cronjob X -o jsonpath=...` | `gate-snapshot.sh:111` |
| 26 | `-n NS get pods -o json` | `loadgen-run.sh:207` |
| 27 | `-n NS get jobs -l L -o json` | `gate-snapshot.sh:112`, `db-reset.sh:61`, `db-reset.sh:114` |
| 28 | `-n NS get job X -o json` | `db-reset.sh:83`, `db-reset.sh:92` |
| 29 | `-n NS get deploy X -o json` | `wallet-check.sh:80` |
| 30 | `-n NS get deployments -o custom-columns=...`, `get pods -l L -o custom-columns=...` | `gate-snapshot.sh:103`, `gate-snapshot.sh:106` |
| 31 | `get nodes -L topology.kubernetes.io/zone` | `gate-snapshot.sh:120` |
| 32 | `-n NS get pods -l L -o wide` | `gate-snapshot.sh:121` |
| 33 | `-n NS get pods -l L -o name` | `wallet-check.sh:147` |
| 34 | `-n NS get cronjob X` (table, to /dev/null) | `db-reset.sh:76` |
| 35 | `-n NS create job X --from=cronjob/Y` | `db-reset.sh:82` |
| 36 | `-n NS logs job/X` | `db-reset.sh:103` |
| 37 | `-n NS logs POD --since-time=T --timestamps` | `routing-check.sh:283` |
| 38 | `-n NS cp -c C POD:/path DEST` | `loadgen-run.sh:271` |
| 39 | `-n NS delete job A B ... --ignore-not-found` | `db-reset.sh:119` |
| 40 | `-n NS delete pod X --ignore-not-found --wait=false` | `wallet-check.sh:66` |
| 41 | `-n NS delete pod X --ignore-not-found --wait=true` | `wallet-check.sh:145` |
| 42 | `run X -n NS --image=I --restart=Never --rm -i --quiet --labels=... --override-type=strategic --overrides=JSON --command -- ...` (stdin) | `wallet-check.sh:124` |

Not executed by any script: `port-forward` and
`get secret -o jsonpath` at `bootstrap-local.sh:227`, `:228` and `:230`.
They are `echo` text for the operator, like `kubectl ... exec ... loadgen
stop` at `loadgen-run.sh:99` and the hint at `create-secrets.sh:51`.
`helm` calls are not listed; Section S covers them.

### T.2 Sandbox and method

- **Clusters before:** `kind get clusters` -> `fyp`.
- **Created:** `kind create cluster --name helm-schema-sandbox --kubeconfig <scratchpad>/kc/admin.yaml --image kindest/node@sha256:099e0493...` (the cached `fyp` image, nothing pulled). 36.1 s; node Ready on v1.36.4.
- **Fixtures**, in throwaway namespace `t-probe`, created with a separate
  setup cache that no case used:
  - Deployment and Service `web`: busybox `httpd` on 8080, with a file
    under `/runs/r1` for `cp`;
  - a suspended CronJob `cj` for `create job --from`;
  - two bare pods for the two `delete pod` cases.
  - The busybox image is the public.ecr.aws reference from G.3, pulled
    anonymously by the sandbox node.
  - Namespaces `t-new`, `t-new2`, `t-new3` were created by the apply cases.
  - The Secret contents were the literal strings `dummy-a` and `dummy-b`.
- **Per case:** fresh `KUBECACHEDIR` and `HOME` in a new directory,
  `KUBECONFIG` = the private sandbox kubeconfig, `kubectl -v=7` (the -v=6
  request lines plus each request's `Accept` header). Every round trip
  appears as a `"Request" verb=... url=...` line with a matching
  `"Response" status=...` line.
- **Forwarder:** used only for the warm-cache test (T.5). -v=7 hid no
  request: its request lists matched the forwarder's for that test.
- **Bytes:** -v=7 logs no sizes. Each `/openapi/` path seen was fetched again
  with curl and the sandbox client certificate, with
  `Accept-Encoding: identity` and then `gzip`. The server sent the same
  bytes both times (no `Content-Encoding`), so the size is the wire size.
  - `GET /openapi/v3`: **10,203 B**, `Cache-Control: no-cache, private`.
  - `GET /openapi/v3/api/v1?hash=B6B6A956...`: **1,591,581 B**,
    `Cache-Control: public, immutable`.
  - Total per cold-cache call: **1,601,784 B**. Every object in these
    cases is core `v1`, so no other group's document was fetched. An
    `apps/v1` object would add that group's document (711,332 B, S.4).
- **No case requested `/openapi/v2`** (0 of 48 case logs).

### T.3 Results, one run per combination

"openapi" is the number of `/openapi/` requests; when it is 2 they are
always `GET /openapi/v3` and `GET /openapi/v3/api/v1?hash=...` (both 200),
1,601,784 B in total. The T.1 row each case stands for is given.

| Case | Command as run (in `t-probe` unless named) | T.1 row | rc | Requests | openapi |
|---|---|---|---|---|---|
| c01 | `config current-context` | 1 | 0 | 0 | 0 |
| c02 | `apply -f ns.yaml` (namespace `t-new`, new) | 7 | 0 | 6 | **2** |
| c03 | `apply -f ns.yaml` again (exists, unchanged) | 7 | 0 | 5 | **2** |
| c04 | `apply -f ns2.yaml` (exists, label changed) | 7 | 0 | 6 | **2** |
| c05 | `get secret s1` (not there yet) | 8 | 1 | 4 | 0 |
| c06 | `create secret generic s1 --from-file=a-key=a --from-file=b-key=b` | 9 | 0 | 1 | 0 |
| c07 | `label secret s1 app.kubernetes.io/part-of=data-layer` | 10 | 0 | 4 | 0 |
| c08 | `get secret s1 -o go-template=...` | 11 | 0 | 3 | 0 |
| c09 | `create secret generic s2 --from-file=... --dry-run=client -o yaml` | 12 | 0 | 0 | 0 |
| c10 | the same with `-o go-template=...` | 14 | 0 | 0 | 0 |
| c11 | `label --local -f - -o yaml k=v` (stdin from c09) | 13 | 0 | 0 | 0 |
| c12 | `create -f s2.yaml` (output of c11) | 15 | 0 | 5 | **2** |
| c13 | `replace -f s2.yaml` (data changed) | 16 | 0 | 6 | **2** |
| c14 | `get cronjob cj` | 34 | 0 | 3 | 0 |
| c15 | `get cronjob cj -o jsonpath=...` | 25 | 0 | 3 | 0 |
| c16 | `create job j1 --from=cronjob/cj` | 35 | 0 | 4 | 0 |
| c17 | `get job j1 -o json` | 28 | 0 | 3 | 0 |
| c18 | `get jobs -l ... -o json` | 27 | 0 | 3 | 0 |
| c19 | `wait --for=condition=Ready nodes --all --timeout=180s` | 2 | 0 | 4 | 0 |
| c20 | `logs job/j1` | 36 | 0 | 5 | 0 |
| c21 | `rollout status deployment/web --timeout=60s` | 4 | 0 | 4 | 0 |
| c22 | `get deployment web -o jsonpath={.status.readyReplicas}` | 23 | 0 | 3 | 0 |
| c23 | `get pod P -o jsonpath={.status.conditions[?(@.type=="Ready")].status}` | 24 | 0 | 3 | 0 |
| c24 | `get pods -o json` | 26 | 0 | 3 | 0 |
| c25 | `get pods -l app=web --field-selector=status.phase=Running -o go-template=...` | 21, 22 | 0 | 3 | 0 |
| c26 | `get deploy web -o json` | 29 | 0 | 3 | 0 |
| c27 | `get deployments -o custom-columns=...` | 30 | 0 | 3 | 0 |
| c28 | `get nodes -L topology.kubernetes.io/zone` | 31 | 0 | 3 | 0 |
| c29 | `get pods -l app=web -o wide` | 32 | 0 | 3 | 0 |
| c30 | `get pods -l app=web -o name` | 33 | 0 | 3 | 0 |
| c31 | `get --raw` pod proxy | 5 | 0 | 1 | 0 |
| c32 | `get --raw` service proxy (`web:http`) | 6 | 0 | 1 | 0 |
| c33 | `exec P -- echo hi` | 17, 20 | 0 | 4 | 0 |
| c34 | `exec -i P -c web -- sh -c cat` (stdin) | 18, 19 | 0 | 4 | 0 |
| c35 | `cp -c web P:/runs/r1 ./dest` | 38 | 0 | 2 | 0 |
| c36 | `logs P --since-time=2026-01-01T00:00:00Z --timestamps` | 37 | 0 | 4 | 0 |
| c37 | `run t-run --image=busybox... --restart=Never --rm -i --quiet --labels=... --override-type=strategic --overrides=JSON --command -- sh -c cat` (stdin) | 42 | 0 | 9 | 0 |
| c38 | `port-forward svc/web 18200:8080`, one curl, then killed | (echo text only) | 143 (killed, as intended) | 6 | 0 |
| c39 | `delete job j1 --ignore-not-found` | 39 | 0 | 4 | 0 |
| c40 | `delete pod t-del1 --ignore-not-found --wait=false` | 40 | 0 | 3 | 0 |
| c41 | `delete pod t-del2 --ignore-not-found --wait=true` | 41 | 0 | 5 | 0 |

Rows 3 (`rollout status statefulset/X`) and 20 (`exec ... patronictl`)
were not run separately. Rows 4 and 17 use the same request path (a GET of
the object, then a watch or an exec upgrade) for a different resource or
command, and neither showed an `/openapi/` request.

Notes on the request lists:

- **Only `-f` with a server write downloads the schema:** `apply -f`,
  `create -f` and `replace -f`. `create secret generic` with flags (c06),
  `label` (c07), `create job --from` (c16) and `run --overrides` (c37) do
  not. The two `/openapi/` requests come first, before discovery, and the
  write carries `fieldValidation=Strict`.
- `--dry-run=client` and `--local` (c09 to c11) make no request at all.
- `wait` and `rollout status` GET the object, then open one watch
  (`watch=true&sendInitialEvents=true`). `run --rm -i` opens two watches,
  reads the log, attaches (101), then GETs and DELETEs the pod.
- `exec`, `cp` and `port-forward` GET the pod (or Service, then pods), then
  upgrade (`101 Switching Protocols`). `cp` is `exec tar cf - /runs/r1`.
- `get --raw` makes exactly one request: no discovery.

### T.4 `--validate=false` on the cases that downloaded

Fresh objects, so each case has the same starting state as its original:
namespace `t-new2` for the apply cases, Secret `s3` for create and replace.

| Case | Command | openapi | Write sent |
|---|---|---|---|
| v02 | `apply --validate=false -f` (namespace new) | **0** | `POST ...?fieldManager=kubectl-client-side-apply&fieldValidation=Ignore` |
| v03 | `apply --validate=false -f` (exists, unchanged) | **2** | none (unchanged) |
| v04 | `apply --validate=false -f` (exists, label changed) | **2** | `PATCH ...?fieldManager=kubectl-client-side-apply&fieldValidation=Ignore` |
| v12 | `create --validate=false -f` (Secret) | **0** | `POST ...?fieldManager=kubectl-create&fieldValidation=Ignore` |
| v13 | `replace --validate=false -f` (Secret) | **0** | `PUT ...?fieldManager=kubectl-replace&fieldValidation=Ignore` |

In v03 and v04 the `/openapi/` requests come after the GET of the existing
object, not first. So:

- **`--validate=false` stops the download for `create -f`, `replace -f`
  and client-side `apply -f` of a new object.**
- **It does not stop it for client-side `apply -f` of an object that
  exists, changed or not.** That matches the step 1 note at
  `lib/aws-lab.sh:163-164`. On a second run of the bootstrap, all five
  namespaces exist.
- `--validate=false` also changes what the server is asked to do:
  `fieldValidation=Ignore` instead of `Strict`. Unknown or duplicate fields
  are dropped silently instead of being rejected.

Server-side apply of the same namespace manifest, for comparison (not one
of the scripts' combinations):

| Case | Command | openapi |
|---|---|---|
| s02 | `apply --server-side -f` (namespace `t-new3`, new) | **2** |
| s03 | `apply --server-side -f` (exists) | **2** |
| s04 | `apply --server-side --validate=false -f` (exists) | **0** (`PATCH ...?fieldManager=kubectl&fieldValidation=Ignore&force=false`) |
| s05 | `apply --server-side -f` on `t-new`, last applied client-side | **2**, then four PATCHes migrating the field managers |
| w01 | `apply --server-side --validate=warn -f` (exists) | **2** |

- **`--server-side` alone still downloads `/openapi/v3`.** The download is
  removed by `--validate=false`, with or without `--server-side`.
- The comment at `lib/aws-lab.sh:161-162` says "--server-side: the server
  computes the patch, so kubectl fetches no schema". As measured here,
  `eks_apply` fetches no schema because of its `--validate=false`. Without
  it, `--server-side` would fetch one. (Measured without
  `--field-manager=fyp-eks --force-conflicts`.)
- `--validate=warn` still downloads.
- **s05:** switching an existing client-side-applied object to server-side
  apply sends three extra PATCHes the first time, to move field ownership.

### T.5 Warm cache

Two client-side `apply -f ns.yaml` (namespace exists) in a row with the
same `KUBECACHEDIR`, through `kubectl proxy` and the logging forwarder:

```
run 1: GET /openapi/v3 200 10203 B; GET /openapi/v3/api/v1?hash=... 200 1591581 B;
       GET /api 7052 B; GET /apis 18189 B; GET /api/v1/namespaces/t-new 1030 B
run 2: GET /openapi/v3 200 10203 B; GET /api/v1/namespaces/t-new 1030 B
```

- With a warm cache, the 1.59 MB document comes from the disk cache under
  `KUBECACHEDIR/http/`, because its response is `public, immutable` and
  keyed by `hash`. Only the 10 KB index goes over the network.
- -v=7 still logs `GET /openapi/v3/api/v1` on run 2 (8 ms), so -v=6/7
  alone cannot tell a cache hit from a download.
- The scripts use the default cache, `~/.kube/cache`, which is per API
  server address. So a schema download happens on the first such call
  against a new EKS endpoint, and again whenever the server's document hash
  changes. The step 1 timeout (D221) was a cold-cache download.

### T.6 Clean-up

- `kubectl proxy` and the forwarder were stopped.
- `kind delete cluster --name helm-schema-sandbox` -> `Deleted nodes:
  ["helm-schema-sandbox-control-plane"]`. No container named `*sandbox*`
  is left.
- The scratchpad directory with the kubeconfigs, the extracted sandbox
  client certificate, caches and logs was removed.
- **Clusters after:** `kind get clusters` -> `fyp`, the same as before.
- `~/.kube/config` mtime is unchanged at 2026-11-20 17:15:25 +0800.

### T.7 Answer

| Combination | Downloads the schema | Stopped by `--validate=false` |
|---|---|---|
| `apply -f`, object new (T.1 row 7) | yes, `/openapi/v3` + group doc, 1,601,784 B cold | **yes** |
| `apply -f`, object exists (T.1 row 7, every rerun) | yes, same bytes | **no** |
| `create -f` (row 15) | yes, same bytes | **yes** |
| `replace -f` (row 16) | yes, same bytes | **yes** |
| every other row in T.1 | no | n/a |

No combination requests `/openapi/v2`. On the five namespace applies,
three ways remove the download in every case tested: `apply --server-side
--validate=false` (s04, the `eks_apply` method), `create --validate=false
-f` when the object is absent (v12), or a warm cache (T.5, which keeps
only the 10 KB index). Each `--validate=false` changes the write to
`fieldValidation=Ignore`.

## U. Two run-path reads

### U.a Can the two Ingress templates be turned off?

**No. Neither has a values key that turns it off.**

- `infra/charts/wallet/templates/ingress.yaml:1-14`: `{{- include
  "wallet.guards" . -}}`, then `apiVersion: networking.k8s.io/v1`, `kind:
  Ingress` and `ingressClassName: traefik` with no `{{ if }}` around any
  of it. The guards (`wallet/templates/_helpers.tpl:8-19`) check the
  namespace, the image digest and `dbReset.replicas` only.
- `infra/charts/loadgen/templates/ingress.yaml:1-16`: the same shape,
  `{{- include "loadgen.guards" . -}}` then the Ingress `loadgen-status`,
  no `{{ if }}`. The guards (`loadgen/templates/_helpers.tpl:6-13`) check
  the namespace and the image digest only.
- `grep -n -i 'ingress\|traefik'` over `wallet/values*.yaml` and
  `loadgen/values*.yaml` finds nothing.
- The class name `traefik` is hard-coded at `wallet/templates/ingress.yaml:14`
  and `loadgen/templates/ingress.yaml:16`.

### U.b kubectl calls between `loadgen start` returning and the copy-out

`infra/scripts/loadgen-run.sh` runs under `set -euo pipefail` (`:47`).
`loadgen start` returns at `:232-233`; the copy-out is `:271`.

| Line | Call | What a failure does |
|---|---|---|
| `:234` | none (`mono_ns`, python3) | |
| `:235` | none (run ID check) | `die`, but only if the start returned a malformed ID |
| `:241` (steady) | `routing-check.sh steady` in the background; its kubectl calls (T.1 rows 1, 5, 11, 19, 21, 22, 37) run in that child | recorded in `SIDE_RC` at `:277`, after the copy-out; no `die` |
| `:247` (switchover) | none (`sleep 120`) | |
| `:249-252` (switchover) | `switchover.sh` under `set +e`; its kubectl calls (rows 1, 5, 20) | recorded in `SIDE_RC`; no `die` |
| `:260` | `lg POD -- loadgen status` = `kubectl -n experiment exec loadgen-0 -- loadgen status` (row 17), every `POLL_S=2` s | `2>/dev/null \|\| echo '{}'`: the failure is replaced by `{}`, the state is not `idle`, and the loop polls again |
| `:265` | none | `die "run ... has not ended ..."` once `mono_ns` passes `deadline` (`:258`: `T_START + (SECONDS + END_MARGIN_S) s`, `END_MARGIN_S=120` at `:59`) |
| `:270` | none | `die` if `docs/evidence/runs/<run_id>` already exists |
| `:271` | `kubectl -n experiment cp -c loadgen loadgen-0:/runs/<run_id> DEST` (row 38) | not wrapped: under `set -e` one failure exits the script at `:271` (EXIT trap only), with no retry; nothing after it runs |

So:

- **One failed status poll cannot reach a `die` by itself.** It turns into
  `{}` and the next poll comes 2 s later. The only `die` in the loop is the
  deadline at `:265`, which needs the run to look not-idle on every poll
  until `SECONDS + 120 s` after `T_START`.
- **Two exceptions:**
  - A single poll that **hangs** rather than fails. `kubectl exec` there
    has no `timeout` and no `--request-timeout`. If it returns, failed,
    only after the deadline, the next line it reaches is `:265`, and that
    one failure leads to `die` and skips the copy-out.
  - The **copy-out itself** (`:271`): a single failure of `kubectl cp`
    ends the script there.
- When `die` or `:271` ends the script, the run's files stay in the pod at
  `/runs/<run_id>` (`loadgen-run.sh:27` header).
- Nothing else between `:233` and `:271` can `die` on a kubectl failure:
  the side scripts' exits are recorded, not acted on.
