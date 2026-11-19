# P5-S1 context pass: Terraform for EKS

Written: 19 Nov 2026 (context pass requested 18 Nov 2026, Chat 26).
Scope: read-only. No AWS API call, no `terraform init/plan/apply`, no kind
cluster, no credential values read or printed. The only file written is this
report.

Substitution made: `docker buildx` is not installed in WSL (question J), so
the image indexes were read with `docker manifest inspect`, which reads the
same registry index and needs no extra tool. Nothing was installed.

---

## A. Repository state

```
$ git branch --show-current            -> main
$ git log -1 --oneline
61878b6 docs: P4-S7 Phase C after review, panel 5 negatives are scrape-time skew, ...
$ git status --short                   -> (empty, clean)
$ git tag --sort=-creatordate | head -8
p4-s7-acceptance
p4-s7-b-review
p4-s7-b-scripts
p4-s7-a-colours
p4-s6-plumbing
p4-s6-b-charts
p4-s6-a-loadgen
p4-s5-loadgen
$ git ls-remote --tags --heads origin main p4-s7-acceptance
61878b687e33ab35e2c362fc1ec32b8ebf4d1599  refs/heads/main
5b4d615235faef4238be5515387ee7e18a9f3d9e  refs/tags/p4-s7-acceptance
$ git rev-parse p4-s7-acceptance            -> 5b4d6152... (annotated tag object)
$ git rev-parse p4-s7-acceptance^{commit}   -> 61878b68...
```

- `main` on origin = local `main` = `61878b6`.
- `p4-s7-acceptance` is on origin, same annotated tag object as local
  (`5b4d615`), pointing at `61878b6` (= HEAD).

## B. Tools in WSL

| Tool | Version |
|---|---|
| terraform | v1.15.7 |
| aws | aws-cli/2.35.15 Python/3.14.5 |
| kubectl | client v1.36.2 (Kustomize v5.8.1) |
| helm | v4.2.2+gb05881c |
| jq | 1.7 |
| shellcheck | 0.9.0 |
| kubeconform | v0.7.0 |
| docker | 29.1.3 (daemon reachable, server 29.1.3) |
| docker buildx | MISSING (`docker: unknown command: docker buildx`) |
| kind | not checked beyond the scripts; the cluster is deleted on purpose |

```
$ aws configure list-profiles
default
```

- Only one profile: `default`. **No `fyp-lab` profile exists.**
- `~/.aws/` holds `cli/`, `config`, `credentials` (names only; not opened).
- `pin-image.sh:48` refuses to run without buildx, so `pin-image.sh` cannot
  run in WSL as it stands.

## C. infra/terraform/

```
$ ls -laR infra/terraform
infra/terraform:
total 8
drwxr-xr-x  2 shawn shawn 4096 Oct  8 17:46 .
drwxr-xr-x 11 shawn shawn 4096 Nov 14 16:00 ..
$ git ls-files infra/terraform     -> (nothing)
```

Still empty, and untracked (git does not track empty directories, so on a
fresh clone the directory does not exist at all).

## D. .gitignore

Whole file:

```
1  docs/evidence
2
3  # Windows "downloaded from the internet" markers (NTFS alternate data streams
4  # copied into WSL). Never part of the project.
5  *:Zone.Identifier
```

None of `.terraform/`, `*.tfstate`, `*.tfstate.*`, `*.tfplan`, `crash.log`
is covered. `.terraform.lock.hcl` is also not mentioned (it is normally
committed, so that is correct by omission).

## E. infra/scripts/bootstrap-local.sh

Helpers and constants at the top: `CLUSTER="fyp"` (36), chart paths (37-45),
Traefik chart pinned by OCI digest (48), `PATRONI_WAIT_SECONDS=600` (49).

| Step | Lines | What | Kind-specific? |
|---|---|---|---|
| 0 checks | 86-90 | requires `docker kind kubectl helm openssl git jq`; `docker info` ("Start Docker Desktop first") | Kind-specific (docker, kind). |
| 1 cluster | 93-98 | `kind create cluster --config infra/local/kind-fyp.yaml` unless `kind get clusters` lists `fyp` | Kind-specific. |
| kubeconfig | 102-108 | `mktemp`, `kind get kubeconfig --name fyp > tmp`, `export KUBECONFIG=tmp`, `kubectl wait --for=condition=Ready nodes --all` | Source is kind-specific; the private-kubeconfig pattern and the node wait are generic. |
| 2 data secret | 111-112 | `create-secrets.sh` | Generic. |
| 3 data-layer | 115-120 | `helm install data-layer ... -f values-local.yaml` | Generic command; the values file is kind (etcd `storageClassName: standard`). |
| 4 Patroni wait | 123-148 | rollout status etcd and patroni; loop over `patroni-0..2` reading `/api/v1/namespaces/data/pods/<pod>:8008/proxy/cluster` until 1 leader + 2 streaming | Generic, but needs the API server to reach pod port 8008 (see P). Pod names hard-coded (132). |
| 5 grafana secret | 151-152 | `create-grafana-secret.sh` | Generic. |
| 6 observability | 155-161 | `helm install observability ... -f values-local.yaml`; rollout prometheus, grafana | Generic command; values file is kind (control-plane placement, `standard`, anonymous viewer). |
| 7 ingress | 164-173 | apply `namespace-ingress.yaml`; `helm install traefik <OCI digest> --skip-crds -f traefik-values.yaml -f traefik-values-local.yaml`; rollout | Kind-specific: hostPort 8088 on the control-plane node, control-plane nodeSelector/toleration, and the image pin all live in `traefik-values-local.yaml`. |
| 8 experiment ns | 176-177 | apply `namespace-experiment.yaml` | Generic. |
| 9 wallet secrets | 180-182 | `create-wallet-secrets.sh` | Generic. |
| 10 db-routing | 185-191 | `helm install db-routing ... -f values-local.yaml`; rollout haproxy, pgbouncer | Generic command; values file is kind (control-plane placement). |
| 11 wallet | 194-204 | `helm install wallet ... -f values-local.yaml --timeout 5m`; rollout 4 Deployments | Generic command; values file is kind (control-plane placement, `dbReset.replicas: 2`). |
| 12 loadgen | 207-215 | `helm install loadgen ... -f values-local.yaml --timeout 5m`; rollout | Generic command; values file is kind (control-plane placement, `standard`). |
| 13 evidence | 218-219 | `gate-snapshot.sh bootstrap` | Generic (inherits KUBECONFIG). |
| closing text | 221-231 | `http://localhost:8088`, `--context kind-fyp` port-forwards | Kind-specific text. |

Kubeconfig and context (D102 pattern): the script never uses your current
context. After step 1 it writes a private kubeconfig from
`kind get kubeconfig --name fyp` (104), exports `KUBECONFIG` (105), and every
later `kubectl`, `helm` and child script inherits it (comment 29-30, 100-101).
Note: unlike the other scripts (Section I), `bootstrap-local.sh` does NOT
honour a pre-set `KUBECONFIG`; it always overwrites it with the kind one.

Reusable helpers, all defined **inside** `bootstrap-local.sh` (there is no
shared library file in `infra/scripts/`):

- `step()` 51, `die()` 52
- `release_state()` 57-66 (absent / `.info.status`, dies on other helm errors)
- `needs_install()` 70-83 (D176: install / skip / stop)
- the Patroni health loop 129-148 (inline, not a function)

A `bootstrap-eks.sh` would have to copy them or they would have to move to a
sourced file first.

## F. Charts

Charts: `data-layer`, `db-routing`, `loadgen`, `observability`, `wallet`
(no others). Every chart has exactly `values.yaml` and `values-local.yaml`.
**No `values-eks.yaml` exists anywhere.** Several `values.yaml` headers
already say "(and later values-eks.yaml)", e.g. `data-layer/values.yaml:3`,
`db-routing/values.yaml:3`.

No `affinity` appears in any values file or template. `topologySpreadConstraints`
appear only in templates (below), never in values. All paths below are under
`infra/charts/`.

**data-layer**

- `values.yaml:18-20` etcd `storage.size: 1Gi`, `storageClassName: ""`
- `values.yaml:21-26` etcd resources: req cpu 50m, mem 128Mi; limit mem 512Mi
- `values.yaml:39-41` patroni `storage.size: 2Gi`, `storageClassName: ""`
- `values.yaml:44` patroni `shmSize: 256Mi` (memory emptyDir, counts against the limit)
- `values.yaml:45-50` patroni resources: req cpu 100m, mem 256Mi; limit mem 1Gi
- `values-local.yaml:12` etcd `storageClassName: standard` (patroni SC not set locally)
- No nodeSelector/tolerations keys exist in this chart at all.
- Templates: `templates/etcd-statefulset.yaml:29-32` and
  `templates/patroni-statefulset.yaml:41-47`: `maxSkew: 1`,
  `topologyKey: topology.kubernetes.io/zone`, `whenUnsatisfiable: DoNotSchedule`.

**db-routing**

- `values.yaml:24-29` haproxy resources: req cpu 50m, mem 64Mi; limit mem 256Mi
- `values.yaml:42-47` pgbouncer resources: req cpu 50m, mem 32Mi; limit mem 128Mi
- `values.yaml:52-54` `placement.nodeSelector: {}`, `tolerations: []`
- `values-local.yaml:22-28` nodeSelector `node-role.kubernetes.io/control-plane: ""` + toleration (Exists, NoSchedule)

**loadgen**

- `values.yaml:28-34` resources: req cpu 200m, mem 256Mi; limit mem 512Mi (no CPU limit, D184)
- `values.yaml:39-42` `storage.size: 1Gi`, `storageClassName: ""`
- `values.yaml:46-48` placement empty
- `values-local.yaml:16` `storageClassName: standard`
- `values-local.yaml:21-27` control-plane nodeSelector + toleration

**observability**

- `values.yaml:18-21` prometheus retention `time: 15d`, `size: 4GB`
- `values.yaml:22-25` prometheus `storage.size: 5Gi`, `storageClassName: ""`
- `values.yaml:26-31` prometheus resources: req cpu 100m, mem 256Mi; limit mem 1Gi
- `values.yaml:42` grafana `anonymousViewer: false`
- `values.yaml:43-48` grafana resources: req cpu 50m, mem 128Mi; limit mem 1Gi
- `values.yaml:53-55` placement empty
- `values-local.yaml:12` prometheus `storageClassName: standard`
- `values-local.yaml:20` grafana `anonymousViewer: true`
- `values-local.yaml:24-30` control-plane nodeSelector + toleration

**wallet**

- `values.yaml:40-45` services resources: req cpu 50m, mem 128Mi; limit mem 256Mi
- `values.yaml:47-53` dbInit resources: same
- `values.yaml:59` `dbReset.replicas:` empty (render fails until set per environment, D190)
- `values.yaml:60-65` dbReset resources: same
- `values.yaml:70-72` placement empty
- `values-local.yaml:14-15` `dbReset.replicas: 2`
- `values-local.yaml:20-26` control-plane nodeSelector + toleration

**Traefik** (not a chart in `infra/charts/`; values in `infra/ingress/`)

- `traefik-values.yaml:10-11` 1 replica; `:14-18` maxSurge 0; `:52-54` Service `ClusterIP`;
  `:55-60` resources req cpu 50m, mem 64Mi, limit mem 256Mi; `:31` watches only `wallet`, `experiment`.
- `traefik-values-local.yaml:5-8` **image pin** (registry, repository, digest);
  `:11` `versionOverride: v3.7.17`; `:14-16` `ports.web.hostPort: 8088`;
  `:18-23` control-plane nodeSelector + toleration.

## G. Zone names

Outside `docs/`, `ap-southeast-1*` occurs only in:

```
infra/local/kind-fyp.yaml:17    labels: { topology.kubernetes.io/zone: ap-southeast-1a }
infra/local/kind-fyp.yaml:20    labels: { topology.kubernetes.io/zone: ap-southeast-1b }
infra/local/kind-fyp.yaml:23    labels: { topology.kubernetes.io/zone: ap-southeast-1c }
```

These are the only places that set the zone VALUE, and only the kind node
config uses them. Nothing in scripts or charts names a zone value.

Zone KEY users (value-independent):

- `infra/charts/data-layer/templates/etcd-statefulset.yaml:31` (topologyKey)
- `infra/charts/data-layer/templates/patroni-statefulset.yaml:43` (topologyKey)
- `infra/scripts/gate-snapshot.sh:120` (`kubectl get nodes -L topology.kubernetes.io/zone`, display only)

`docs/` occurrences are records of past output (no dependency):
`p4-s1-a.md:97-99`, `p4-s1-context.md:1152-1154, 1164-1166, 1183-1185`,
`p4-s4-c.md:230`, `p4-s4-context.md:571-573`, `p4-s5-context.md:439`,
`p4-s6-context.md:124, 127, 130`, `docs/evidence/2026-10-08-gate1-etcd.txt:4-6`.

Other region strings: `us-east-1` appears only in the image workflows, for
the ECR Public API (`.github/workflows/loadgen-image.yml:17, 123`,
`oidc-claims.yml:58`, `patroni-image.yml:109`, `pgbouncer-image.yml:9, 114`).

## H. Kind assumptions in infra/scripts/ and infra/charts/

Matches of the word `kind` that are Kubernetes `kind:` fields, Python
variable names (`burst.py`, `make-scenario.py`) or SQL columns
(`transactions.kind`, `loadgen-run.sh:138`, `wallet-check/transfer.py:51`)
are left out.

Functional (code that would act differently off kind):

```
bootstrap-local.sh:38    KIND_CONFIG="${REPO_ROOT}/infra/local/kind-fyp.yaml"
bootstrap-local.sh:87    for tool in docker kind kubectl helm openssl git jq; do
bootstrap-local.sh:94    if kind get clusters 2>/dev/null | grep -qx "${CLUSTER}"; then
bootstrap-local.sh:97      kind create cluster --config "${KIND_CONFIG}" --wait 180s
bootstrap-local.sh:104   kind get kubeconfig --name "${CLUSTER}" > "${KUBECONFIG_TMP}"
switchover.sh:60-61      command -v kind ...; kind get kubeconfig --name "${CLUSTER}"   (only if KUBECONFIG unset)
gate-snapshot.sh:44-45   same fallback
db-reset.sh:51-52        same fallback
pre-run-gate.sh:61-62    same fallback
loadgen-run.sh:104-105   same fallback
routing-check.sh:74-75   same fallback
wallet-check.sh:73-74    same fallback
db-routing/values-local.yaml:24,26    node-role.kubernetes.io/control-plane nodeSelector / toleration
loadgen/values-local.yaml:23,25       same
observability/values-local.yaml:26,28 same
wallet/values-local.yaml:22,24        same
data-layer/values-local.yaml:12       storageClassName: standard   # kind's local-path provisioner
loadgen/values-local.yaml:16          storageClassName: standard
observability/values-local.yaml:12    storageClassName: standard
```

Text only (printed or comments):

```
bootstrap-local.sh:223-224  "Ingress (Traefik) answers on http://localhost:8088", WALLET_API_TARGET=http://localhost:8088
bootstrap-local.sh:227,228,230  kubectl --context kind-fyp port-forward / get secret (printed help)
switchover.sh:155     "(... kind timings, not measurements)"
loadgen-run.sh:173    "(kind timings, not measurements)"
db-reset.sh:100       "a kind timing, not a measurement, D59"
pre-run-gate.sh:204   "a kind timing, not a measurement"
wallet-check/burst.py:140, wallet-check/hold.py:88   "kind timing, not a measurement"
gate-snapshot.sh:20   "node is paused (docker pause)"
fyp-control-plane:    comments only, db-routing/values-local.yaml:20, loadgen/values-local.yaml:20,
                      observability/values-local.yaml:22, wallet/values-local.yaml:19
template comments "Placement: control-plane on kind (values-local.yaml), empty elsewhere":
  haproxy-deployment.yaml:25, pgbouncer-deployment.yaml:25, loadgen-statefulset.yaml:36,
  grafana-deployment.yaml:24, prometheus-statefulset.yaml:35, db-init-job.yaml:35,
  db-reset-cronjob.yaml:47, account/transaction/query/notification-deployment.yaml:23/25/24/24
patroni-statefulset.yaml:38  "kind's local-path volumes ignore it" (fsGroup)
observability/files/dashboards/failover-overview.json:4  description "... on the kind cluster ..."
tests/pre-run-gate/fake-kubectl/kubectl:23  echo kind-fake  (test fixture)
```

`127.0.0.1:8088` does not occur in scripts or charts; it is in
`infra/local/kind-fyp.yaml:11-13` (`listenAddress: "127.0.0.1"`, hostPort 8088)
and `infra/ingress/traefik-values-local.yaml:14-16`.

## I. kubectl / helm calls without an explicit cluster target

No script passes `--kubeconfig` or `--context` on a real call. Two groups:

1. **Never set a target; use whatever `KUBECONFIG` / current context the
   caller has** (correct when run from `bootstrap-local.sh`, which exports
   KUBECONFIG; wrong cluster if run by hand with another context active):
   - `create-secrets.sh:23, 26, 29, 43, 47`
   - `create-grafana-secret.sh:20, 22, 34` (does not even print the context)
   - `create-wallet-secrets.sh:43, 46, 62, 71, 126, 135, 139, 145`
     (`:127` is `kubectl label --local`, and `:126`, `:135` are
     `--dry-run=client` renders; they do not reach a cluster)

2. **Use `KUBECONFIG` if set, else a private kind kubeconfig** (D144 item 7):
   `gate-snapshot.sh:43-46`, `db-reset.sh:50-53`, `pre-run-gate.sh:60-63`,
   `loadgen-run.sh:103-106`, `routing-check.sh:73-76`, `switchover.sh:59-62`,
   `wallet-check.sh:72-75`. All their calls come after that block. They are
   targeted, but only as well as the shell's `KUBECONFIG`: with it unset they
   go to kind (and die "kind not found" now).

`bootstrap-local.sh`: all calls after line 105 use the exported private
kubeconfig. Lines 227-230 are printed help text with `--context kind-fyp`.
`pin-image.sh` and `clockwatch.py` make no kubectl/helm calls.

## J. Image indexes (linux/arm64)

`docker buildx imagetools inspect` could not run (buildx missing). Docker
daemon is reachable, so `docker manifest inspect <image>@<digest>` was used
instead (registry read only). Platforms listed by each index (attestation
entries `unknown/unknown` omitted):

| Image (pinned in) | Index platforms | arm64 |
|---|---|---|
| `gcr.io/etcd-development/etcd@sha256:a491baea...` (data-layer/values-local.yaml:10) | amd64, arm64, ppc64le, s390x | yes |
| `public.ecr.aws/i6w7o2q3/fyp/patroni@sha256:f72885b5...` (data-layer/values-local.yaml:19) | amd64, arm64 | yes |
| `public.ecr.aws/docker/library/haproxy@sha256:c36e0dc1...` (db-routing/values-local.yaml:11) | amd64, arm/v5, arm/v7, arm64/v8, 386, ppc64le, riscv64, s390x | yes |
| `public.ecr.aws/i6w7o2q3/fyp/pgbouncer@sha256:de1e3306...` (db-routing/values-local.yaml:17) | amd64, arm64 | yes |
| `quay.io/prometheus/prometheus@sha256:508729e0...` (observability/values-local.yaml:9) | amd64, arm64, arm/v7, ppc64le, riscv64, s390x | yes |
| `docker.io/grafana/grafana@sha256:dbbc38ea...` (observability/values-local.yaml:18) | amd64, arm64, arm/v7 | yes |
| `public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:80f575a8...` (wallet/values-local.yaml:11) | amd64, arm64 | yes |
| `public.ecr.aws/i6w7o2q3/fyp/loadgen@sha256:3f0bf206...` (loadgen/values-local.yaml:11) | amd64, arm64 | yes |
| `public.ecr.aws/docker/library/traefik@sha256:f4bb143d...` (infra/ingress/traefik-values-local.yaml:8) | amd64, arm/v6, arm64/v8, ppc64le, riscv64, s390x | yes |

All nine are multi-platform indexes and all list linux/arm64. On kind only
amd64 was ever exercised (`p4-s4-c.md:230`). The kind node image
(`kindest/node:v1.36.4`, `infra/local/kind-fyp.yaml:6`) is not relevant to EKS
and was not checked.

## K. Data layer settings

The file is `infra/charts/data-layer/files/patroni.yaml` (`.yaml`, not
`.yml`; the brief's name does not exist). It is mounted as key `patroni.yml`
(`templates/patroni-configmap.yaml:15-16`).

- `bootstrap.dcs` (`patroni.yaml:25-37`) sets **none** of `ttl`, `loop_wait`,
  `retry_timeout`, `maximum_lag_on_failover`. Line 27-28:
  "ttl, loop_wait and retry_timeout are deliberately left at Patroni's
  defaults. Laptop timings are never used to tune the baseline."
  `maximum_lag_on_failover` is not mentioned at all. No `PATRONI_*`
  environment override for them exists in the StatefulSet (grep for
  TTL / LOOP_WAIT / RETRY_TIMEOUT / MAXIMUM_LAG: none). So the effective
  values are Patroni 4.1.5's defaults (per Patroni docs: ttl 30, loop_wait 10,
  retry_timeout 10, maximum_lag_on_failover 1048576 bytes; defaults taken
  from documentation, not read from a running cluster).
- What `bootstrap.dcs` does set: `use_pg_rewind: true` (30), `use_slots: true`
  (31), `wal_level: replica`, `hot_standby: "on"`, `max_wal_senders: 10`,
  `max_replication_slots: 10`, `wal_keep_size: 128MB` (33-37); initdb
  `UTF8`, `data-checksums` (38-41).
- `pg_hba` (`patroni.yaml:53-57`), with the comment at 52
  "Lab settings: password auth from any pod address. Tighten before EKS.":

```
54  - local all all trust
55  - host all all 127.0.0.1/32 scram-sha-256
56  - host replication replicator 0.0.0.0/0 scram-sha-256
57  - host all all 0.0.0.0/0 scram-sha-256
```

- Reminder (`patroni.yaml:12-14`): `bootstrap.dcs` is written to etcd once at
  first initialisation; later edits need `patronictl edit-config`.

## L. Volumes

| Workload | Claim (template) | Size (values) | storageClassName | Access |
|---|---|---|---|---|
| etcd StatefulSet, claim `data` | `etcd-statefulset.yaml:97-107` | 1Gi (`values.yaml:19`) | from values; `{{- with }}` omits the field when empty (`:102-104`), so `""` = cluster default. Local: `standard`. | RWO |
| Patroni StatefulSet, claim `pgdata` | `patroni-statefulset.yaml:129-141` | 2Gi (`values.yaml:40`) | from values, same `with` pattern (`:136-138`). Local: **not set** (default class). | RWO |
| Prometheus StatefulSet | `prometheus-statefulset.yaml:98-110` | 5Gi (`observability/values.yaml:23`) | from values, `with` pattern (`:105-107`). Local: `standard`. Retention policy at `:22`. | - |
| Load Generator StatefulSet | `loadgen-statefulset.yaml:91-103` | 1Gi (`loadgen/values.yaml:40`) | from values, `with` pattern (`:98-100`). Local: `standard`. Retention policy at `:24` (Retain). | - |
| Grafana Deployment | no PVC; `emptyDir: {}` (`grafana-deployment.yaml:107`) | - | - | - |
| Patroni `/dev/shm` | `emptyDir` Memory, `sizeLimit` = `shmSize` 256Mi (`patroni-statefulset.yaml:122-126`) | - | - | - |

No StorageClass object is defined anywhere in the repository. With empty
values every claim depends on the cluster having a **default** StorageClass.
Kind's local-path ignored sizes (`loadgen/values-local.yaml:14-15`,
`observability/values-local.yaml:11`); EBS will enforce them.

## M. Item 84 code locations (no changes made)

1. Rows verdict, `infra/scripts/loadgen-run.sh`:
   - DB counts read at `:137-142` (`transactions` = all rows, `transfer_rows`
     = `kind = 'transfer'`, both written to the before/after files).
   - Verdict "rows match acknowledgements" at `:433-449`. `t_before`/`t_after`
     come from **`transactions`** (all rows) at `:439-440`; the bound check
     `acked <= t_after <= acked + len(maybe)` is at `:441`, where `acked`
     counts acked transfers (`:434`). `transfer_rows` is collected but not
     used in the verdict (carried item: compare against `transfer_rows`).
2. `db-reset` CronJob, `infra/charts/wallet/templates/db-reset-cronjob.yaml`:
   `suspend: true` at `:23`, `schedule: "0 0 1 1 *"` at `:24`. Both are
   literals in the template, not values. Only read (not enforced) at
   `gate-snapshot.sh:111`; `loadgen-run.sh` has no suspend check.
3. `infra/scripts/switchover.sh`: lag printed per member at `:83` (before)
   and `:150` (after) (`lag=\(.lag // "-")`); clock helpers `mono_ns` `:66`,
   `wall` `:67`, `secs` `:68`; issue time `t0`/`w0` `:111-112`; patronictl
   return `:117-118`; poll line `:134`; summary `:152-155`. The monotonic
   ns of the issue (`t0`) is never printed, only wall times and deltas.

## N. Personal AWS account ID

One distinct 12-digit account ID appears, 13 times, always inside ARNs.

In infra:

- `infra/iam/github-oidc-trust.json:8` `Principal.Federated`:
  `arn:aws:iam::<personal-account-id>:oidc-provider/token.actions.githubusercontent.com`
- `infra/iam/ecr-public-push-policy.json:25-28` `Statement[].Resource`:
  `arn:aws:ecr-public::<personal-account-id>:repository/fyp/{patroni,pgbouncer,wallet-services,loadgen}`

Workflows (value NOT in the repo; GitHub repository variables):

- `vars.AWS_ACCOUNT_ID` as `allowed-account-ids` and `vars.AWS_CI_ROLE_ARN`
  as `role-to-assume`: `patroni-image.yml:107-108`,
  `pgbouncer-image.yml:112-113`, `loadgen-image.yml:121-122`,
  `oidc-claims.yml:56-57`.
- `infra/iam/check-drift.sh:117-118` derives the account at run time from
  the caller identity (no literal).

Docs (records): `docs/checkpoints/p4-s1-context.md:125, 165`,
`p4-s4-a.md:92, 172`, `p4-s4-context.md:8, 171, 192, 194`.

Related, not an account ID: the ECR Public registry alias `i6w7o2q3` in
every in-house image repository (`data-layer/values.yaml:30`,
`db-routing/values.yaml:34`, `loadgen/values.yaml:20`,
`wallet/values.yaml:30`). It belongs to the personal account, not the
Learner Lab account.

## O. docs/implementation-notes.md

Last entry heading (`docs/implementation-notes.md:545`):

```
## 2026-11-15 . P4-S7 . Phase C
```

(The separators are U+00B7 middle dots in the source; written as `.` here to
keep this file ASCII.) Its last line, `:586`, still reads
"**Tag:** `p4-s7-acceptance`, once the user confirms." although the tag now
exists and is on origin.

## P. Other things that would surprise a Terraform / bootstrap-eks.sh author

1. **Patroni config checksum reads a file that does not exist.**
   `patroni-statefulset.yaml:30`:
   `checksum/config: {{ .Files.Get "files/patroni.yml" | sha256sum }}`, while
   the file is `files/patroni.yaml` (the ConfigMap reads the right name,
   `patroni-configmap.yaml:16`). The annotation is always the hash of the
   empty string, so a config change never rolls the pods. Harmless under
   D83 (never upgrade data-layer), but a values-eks / config edit will not
   restart Patroni. Not previously recorded in `docs/` (grep found no mention).
2. **etcd and Patroni have no placement keys.** On kind they kept off the
   control plane only because of its taint. On EKS every node is a worker.
   The zone spread is `DoNotSchedule` with `maxSkew: 1`, so the node group
   must have schedulable nodes in 3 zones, or members stay Pending.
3. **"Off the Patroni nodes" has no EKS equivalent yet.** HAProxy,
   PgBouncer, Prometheus, Grafana, the wallet services, db-init, db-reset
   and the Load Generator all sit on the control-plane node on kind
   (D92, D173, D184) so that pausing a worker never takes them with a
   Patroni member. `values.yaml` keeps placement empty and says it "must
   never leak into EKS values". EKS needs a new decision (e.g. a separate
   labelled node group and a nodeSelector in `values-eks.yaml`); empty
   placement would mix them onto the Patroni nodes.
4. **Every PVC relies on a default StorageClass**, and none is defined in
   the repo. Whether the EKS cluster has one (and the EBS CSI driver it
   needs) must come from Terraform or the bootstrap; not checked here (no
   AWS calls). EBS volumes are zonal, so a Patroni or etcd pod is tied to the
   zone of its first volume after the first bind.
5. **The API server proxies to pod ports.** Scripts read Patroni REST and
   HAProxy stats through `/api/v1/namespaces/.../pods/<pod>:<port>/proxy/...`:
   port 8008 (`bootstrap-local.sh:133`, `gate-snapshot.sh:77`,
   `pre-run-gate.sh:74`, `switchover.sh:74`) and port 8404
   (`gate-snapshot.sh:88, 93`, `routing-check.sh:153`). On EKS the control
   plane must be able to reach those pod ports; node security groups written
   in Terraform must allow it.
6. **Traefik's image pin is in the kind-only file.** `traefik-values.yaml`
   has no image; the digest and `versionOverride` are in
   `traefik-values-local.yaml:5-11`. An EKS layer must repeat them or the
   chart's default image tag is used. The shared Service is `ClusterIP`
   (`traefik-values.yaml:52-54`); how the Ingress is reached on EKS is
   undecided in the repo.
7. **`dbReset.replicas` has no default** (`wallet/values.yaml:59`); any
   `values-eks.yaml` must set it (2 for three Patroni members), or the
   render fails.
8. **Grafana anonymous viewer** is `true` only in `values-local.yaml:20`
   ("only reachable through port-forward"). Keep it off on EKS if Grafana is
   ever exposed.
9. **`pg_hba` is wide open** (`0.0.0.0/0`, `patroni.yaml:56-57`) with an
   explicit "Tighten before EKS." (`:52`). Pod CIDR on EKS (VPC CNI) is the
   VPC CIDR, so a tighter rule depends on the Terraform VPC CIDR. `pg_hba`
   sits in the local `postgresql:` section, not `bootstrap.dcs`, so it is not
   frozen in etcd; but a ConfigMap change alone will not roll the pods
   (item 1).
10. **Kubeconfig fallback goes to kind.** Seven scripts use `KUBECONFIG` if
    set, else `kind get kubeconfig` (Section I). On EKS, `KUBECONFIG` must be
    exported explicitly, or they die with "kind not found". The secret
    scripts use the current context with no check. `bootstrap-local.sh`
    ignores any pre-set KUBECONFIG.
11. **Hard-coded names**: `CLUSTER="fyp"` in every script, members
    `patroni-0 patroni-1 patroni-2` (`bootstrap-local.sh:132`,
    `gate-snapshot.sh:33`, `pre-run-gate.sh:37`, `switchover.sh:33`).
    Harmless if the EKS stack keeps the same release and StatefulSet names.
12. **Patroni tag line does not match the digest.**
    `data-layer/values-local.yaml:16` comment names `17-4.1.5-4ee3b14`, `:18`
    `tag: 17-4.1.5-e9ed956`; the digest wins. Already recorded in
    `p4-s4-context.md:787-789`. Copy the digest, not the tag, into EKS values.
13. **`pin-image.sh` writes only `values-local.yaml`** (`pin-image.sh:2, 35`)
    and needs buildx, which is missing in WSL now (B). Pinning into a
    `values-eks.yaml` needs either a change to it or a decision that EKS
    reuses the local digests.
14. **Grafana pulls from Docker Hub** (`docker.io/grafana/grafana`,
    `observability/values.yaml:35`); all other images come from ECR Public,
    quay.io or gcr.io. Anonymous Docker Hub pulls are rate-limited per source
    IP (a NAT gateway is one IP).
15. **No PodDisruptionBudgets** in any chart (grep: none). Managed node
    group updates drain nodes without any PDB limit.
16. **Script output says "kind timings"** in several printed lines
    (Section H, text only). On EKS those labels become wrong; they are text,
    not logic.
17. **AWS profile**: only `default` exists; `fyp-lab` does not. The CI
    trust policy and ECR Public repositories are in the personal account,
    not the Learner Lab account; images are public, so EKS nodes can pull
    them anonymously, but nothing in `infra/iam/` applies to the lab account.

---

## Facts the brief must not get wrong

- HEAD is `61878b6` on `main`, clean; `main` and `p4-s7-acceptance` are both on origin.
- `infra/terraform/` exists locally but is empty and untracked.
- `.gitignore` has no Terraform patterns at all.
- No `fyp-lab` AWS profile; only `default`. `docker buildx` is missing, so `pin-image.sh` cannot run.
- There is no `values-eks.yaml` in any chart. Five charts: data-layer, db-routing, loadgen, observability, wallet. Traefik values are in `infra/ingress/`, with the image pin only in the `-local` file.
- The Patroni config file is `files/patroni.yaml`, not `patroni.yml`; its checksum annotation points at the wrong name.
- `ttl`, `loop_wait`, `retry_timeout`, `maximum_lag_on_failover` are not set anywhere; Patroni defaults apply.
- No script or template names a zone value; only the zone key is used. `ap-southeast-1a/b/c` live only in `infra/local/kind-fyp.yaml`.
- etcd and Patroni have no nodeSelector or tolerations; everything else is pinned to the control plane only through `values-local.yaml`.
- All storage classes are empty in `values.yaml` (default class); sizes etcd 1Gi, Patroni 2Gi, Prometheus 5Gi, loadgen 1Gi; Grafana has no PVC.
- All nine pinned image indexes list linux/arm64.
- `bootstrap-local.sh` helpers (`step`, `die`, `release_state`, `needs_install`) are inside the script; there is no shared library.
- `dbReset.replicas` must be set per environment; the CronJob's `suspend: true` is a template literal.
- The rows verdict compares all `transactions`, not `transfer_rows` (`loadgen-run.sh:439-441`).
- The personal account ID is only in `infra/iam/*.json` ARNs and docs; workflows read it from GitHub variables.
