# Context pass, wallet live demo console: Part A (infrastructure)

Written 7 Dec 2026 by Claude Code in WSL, repository `fyp-predictive-failover`.
Read-only pass. The only file written is this report. Not committed (see A1).

## 0. Start record

Commands and trimmed output, 7 Dec 2026 about 05:50Z:

```
$ git status --short
?? CLAUDE.md
$ git worktree list
/home/shawn/projects/fyp-predictive-failover  db2e027 [main]
$ git log --oneline -5
db2e027 docs: P7 correction 49, IO latency block closed; wal_sync_method recorded, p7-s9 A.4 blip peaks, correction 46 placeholder line
53a2259 docs: P7 brief correction 49 (7 Dec, IO latency block closed)
a48e008 docs: P7 IO gate 2 report (correction 48): GATE2 NO-GO, arm64 chaos-daemon toda is x86-64; 48.4-48.10 not run
a5e1e14 docs: P7 brief correction 48 (5 Dec, IO gate 2, D358/D359), with a note on 48.1.1
236bebf docs: P7 IO-latency gate 1 report (correction 47, D357): IOChaos latency works on kind fyp; gate 2 proposed, not built
```

Commit rule: the tree is not clean (`CLAUDE.md` is untracked) and a second
Claude Code process (pid 784, started 11:32 local) has this repository as its
working folder. So the report is left uncommitted.

Docker rule (CLAUDE.md steps 2, 3, 6), start:

```
$ ps -eo pid,args | grep '[d]ocker-desktop-user-distro'
   1417 /mnt/wsl/docker-desktop/docker-desktop-user-distro proxy --distro-name Ubuntu ...
$ docker info --format '{{.Name}} | {{.OperatingSystem}}'
docker-desktop | Docker Desktop
$ kind get clusters
fyp
$ kubectl config view -o jsonpath='{.clusters[?(@.name=="kind-fyp")].cluster.server}'
https://127.0.0.1:37191
```

No docker command was run beyond these checks. Every kubectl call used a
private kubeconfig from `kind get kubeconfig --name fyp` in the scratch folder.
No AWS call, no terraform, nothing through `eks-run.sh`.

The end record is in Section 99.

---

## A1. Repository state

### A1.1 HEAD, commits, tags, correction 48

- `main` HEAD: `db2e0276b7cfcf8790387c4e0eadeb0da4799f2f` (2026-12-07 13:49:39 +0800).
- Last 10 commits (`git log --oneline -10`):
  ```
  db2e027 docs: P7 correction 49, IO latency block closed; ...
  53a2259 docs: P7 brief correction 49 (7 Dec, IO latency block closed)
  a48e008 docs: P7 IO gate 2 report (correction 48): GATE2 NO-GO, ...
  a5e1e14 docs: P7 brief correction 48 (5 Dec, IO gate 2, D358/D359), ...
  236bebf docs: P7 IO-latency gate 1 report (correction 47, D357): ...
  b991429 docs: P7 brief correction 47 (5 Dec, IO-latency gate 1, D357)
  e90b20a docs: P7 correction 46, session 9 close and fixes to Stop D's text and the results pack
  2a9da29 docs: P7 brief correction 46 (3 Dec, after session 9: ...)
  c009e5b docs: p7-s9.md teardown and Docker end check; session ledger row 9
  8dbd1d3 docs: P7 correction 45, results pack under docs/writeup/
  ```
- Last 10 tags (`git tag --sort=-creatordate | head -10`): `p7-score-freeze`,
  `p6-kind-acceptance`, `p5-s3-baseline`, `p5-s3-a-code`, `p5-s2-stack`,
  `p5-s2-a-code`, `p5-s1-terraform`, `p5-s1-b-first-cycle`, `p5-s1-a-code`,
  `p4-s7-acceptance`.
- **Correction 48 is committed and finished, and the IO block is closed.**
  48's brief is `a5e1e14`, its gate 2 report (NO-GO) is `a48e008`. Since then
  correction 49 (`53a2259` brief, `db2e027` report, both 7 Dec) closed the IO
  latency block: "Nothing in correction 48 will be built, no IO session will
  run on EKS" (`git show 53a2259`, brief text 49.1.2). **So the context pass's
  premise "The IO block runs on these before any demo image goes in" no longer
  holds. No IO session is planned.**
- Correction 49 also recorded two facts the demo brief needs (49.1.3):
  transfers run at about 35 a second (50 a second is the total request rate,
  70/30 mix), and the designated leader is the session's member, not
  `patroni-0`.

### A1.2 Image digests pinned in the EKS values today

Each EKS value file says its digest is the same as `values-local.yaml`'s.

| Release (namespace) | Image | Pin (file:line) |
|---|---|---|
| loadgen (experiment) | `public.ecr.aws/i6w7o2q3/fyp/loadgen` (`loadgen:0.2.0-78bfa5a` index) | `sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce` `infra/charts/loadgen/values-eks.yaml:15` |
| wallet (wallet): account, transaction, query, notification, db-init, db-reset | `public.ecr.aws/i6w7o2q3/fyp/wallet-services` (`0.2.0-256e24e` index) | `sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2` `infra/charts/wallet/values-eks.yaml:15` |
| control-plane (experiment) | `public.ecr.aws/i6w7o2q3/fyp/control-plane` (`0.2.0-afb108e`) | `sha256:cf7a58373ec71b76b9f378c0e855c415c9f247970bb0d16c75e415bcd26ca835` `infra/charts/control-plane/values-eks.yaml:15` |
| data-layer (data): Patroni | `public.ecr.aws/i6w7o2q3/fyp/patroni`, tag `17-4.1.5-e9ed956` | `sha256:f72885b5a2c87edd9ba4c2b8d9c14f8b1568dda6551350c5b021168cc63a3455` `infra/charts/data-layer/values-eks.yaml:24-25` |
| data-layer (data): etcd | `gcr.io/etcd-development/etcd:v3.6.14` index | `sha256:a491baeaa0cb0c9cd89c0062ac44ece53886e3e5bddad18d2daf36678ce665b6` `infra/charts/data-layer/values-eks.yaml:19` |
| db-routing (data): HAProxy | `public.ecr.aws/docker/library/haproxy:3.4.7` index | `sha256:c36e0dc11940da71f6b6c4fb264d6d4c56f28823ad339c05c9447fe90619bc74` `infra/charts/db-routing/values-eks.yaml:15` |
| db-routing (data): PgBouncer | `public.ecr.aws/i6w7o2q3/fyp/pgbouncer` (`1.26.1-d421fb6` index) | `sha256:de1e3306a5817dac1ef16786a427d44d87411a5e03ed065fb6bb9c61e12d246d` `infra/charts/db-routing/values-eks.yaml:20` |
| observability (monitoring): Prometheus | `quay.io/prometheus/prometheus:v3.13.2` index | `sha256:508729e0e2d18e11fd742a5a5ca70e557b940a93948c3c95fd0123a6fd538b69` `infra/charts/observability/values-eks.yaml:15` |
| observability: Grafana | `docker.io/grafana/grafana:13.2.4` index | `sha256:dbbc38ea21103cefb50396340cd88afec779c7e070b0a7bf5a75b4ce46651d3f` `infra/charts/observability/values-eks.yaml:20` |
| observability: postgres_exporter | `quay.io/prometheuscommunity/postgres-exporter:v0.21.1` index | `sha256:a88794758ad461c75f3825b51cde4bde730bdff04b3b24d00efe14217e41f615` `infra/charts/observability/values-eks.yaml:27` |
| chaos-mesh (chaos-mesh): controller | v2.8.8 | `v2.8.8@sha256:8d0cbda45236a51f8c1b572dd9abce990a086f3267ecd767a55b93ea57eb1595` `infra/chaos-mesh/values-eks.yaml:29` |
| chaos-mesh: chaos-daemon | v2.8.8 | `v2.8.8@sha256:adbc4fb417ff425a449e904de582acaf72a7add0b465ee1e0545f9be94564443` `infra/chaos-mesh/values-eks.yaml:42` |
| Traefik | **not on EKS** (A2.1). Kind only: `public.ecr.aws/docker/library/traefik` v3.7.17 | `sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a` `infra/ingress/traefik-values-local.yaml:8` (kind file only) |

The control plane's image and params are frozen by tag `p7-score-freeze`
(`infra/charts/control-plane/values-eks.yaml:21`).

---

## A2. Traefik and ingress on EKS

### A2.1 Does `bootstrap-eks.sh` install Traefik?

**No.** `infra/scripts/bootstrap-eks.sh:45`: "No Traefik and no ingress
namespace on EKS." Its 18 steps (`:5-43`, step headers `:295-411`) install
data-layer, observability, namespace experiment, db-routing, wallet, loadgen,
control-plane and Chaos Mesh; none is Traefik. Recorded as a decision in
`docs/briefs/CC_Brief_P5_S2_Stack.md:63` (P4): "the two Ingress objects stay
and are inert on EKS (no controller, no load balancer); Traefik is not
installed on EKS, which closes item 77"; and `:133` "No Traefik and no
`ingress` namespace."

### A2.2 What installing it on EKS would take

What `bootstrap-local.sh` does (`infra/scripts/bootstrap-local.sh:49-51,170-180`):

```
readonly TRAEFIK_CHART="oci://ghcr.io/traefik/helm/traefik@sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d"
kubectl apply -f "${MANIFESTS}/namespace-ingress.yaml"
helm install traefik "${TRAEFIK_CHART}" -n ingress --skip-crds \
  -f infra/ingress/traefik-values.yaml -f infra/ingress/traefik-values-local.yaml --timeout 5m
kubectl -n ingress rollout status deployment/traefik --timeout=300s
```

Chart 42.3.2, appVersion v3.7.17, OCI manifest digest pin. Shared values
(`infra/ingress/traefik-values.yaml`): 1 replica; IngressClass `traefik`, not
default; only the Ingress provider, watching namespaces `[wallet, experiment]`
(`:33`), strict prefix matching, CRD and Gateway providers off; dashboard off;
only port `web` exposed; `service.spec.type: ClusterIP` (`:52-54`); requests
50m CPU / 64Mi, limit 256Mi.

The kind file (`traefik-values-local.yaml`) holds three things an EKS layer
must replace:

1. **The image pin** (`:2-8`) and `versionOverride: v3.7.17` (`:11`). The pin
   exists only in the kind file, so an EKS install without a layer would pull
   the chart's default tag unpinned. The kind file says the index lists
   linux/amd64 and linux/arm64 (`:3`), so the same digest serves the m6g
   (arm64) nodes. `pin-image.sh` does not know this image (`:5`).
2. **`ports.web.hostPort: 8088`** (`:15`): kind only, drop on EKS.
3. **Placement**: `nodeSelector node-role.kubernetes.io/control-plane` plus
   its toleration (`:18-22`). On EKS this must be a `fyp.io/role` node. The
   node groups (`infra/terraform/cluster/main.tf:27-35`) are db-a/b/c
   (untainted, Patroni and etcd only by convention), `instruments` and
   `workload`, both in `us-east-1a` and tainted `fyp.io/role=<role>:NoSchedule`
   (`:199-205`). The instruments node holds Prometheus, Grafana, the Load
   Generator and the control plane, which share its clock (plan 3.1, D224;
   `infra/charts/control-plane/values-eks.yaml:28-30`). The workload node
   holds the wallet services. EKS needs:
   ```
   nodeSelector: {fyp.io/role: workload}     # or instruments: a decision
   tolerations: [{key: fyp.io/role, operator: Equal, value: workload, effect: NoSchedule}]
   ```
4. **Service type**: `ClusterIP` for a tunnel, `LoadBalancer` for the load
   balancer option (A3).

Namespace: `infra/manifests/namespace-ingress.yaml` already exists and is
applied by `bootstrap-local.sh:172`. On EKS it would go through `eks_apply`
(`lib/aws-lab.sh:210`), as namespace experiment does (bootstrap step 8).
`bootstrap-eks.sh` would need a new step with `helm install ... --disable-openapi-validation`
(D222, every EKS install passes it, `:46`), and `check-eks-values.sh` (D223)
does not cover Traefik today. `eks-down.sh` uninstalls every release it finds
in the release Secrets' label table (`:7-9`), so a Traefik release is removed
without a change there.

### A2.3 Ingress objects in the charts

Both are unconditional (no `if` in either template), so both render for EKS
and kind alike. On EKS they exist and are inert (no controller).

| Ingress | Namespace | File | Paths (pathType) | Backend |
|---|---|---|---|---|
| `wallet` | wallet | `infra/charts/wallet/templates/ingress.yaml:7-87` | `/api/status/account`, `/api/status/transaction`, `/api/status/query`, `/api/status/notification` (Exact); `/api/accounts`, `/api/transfers`, `/api/topups`, `/api/transactions`, `/api/query`, `/api/notifications` (Prefix) | account, transaction, query, notification Services, port `http` |
| `loadgen-status` | experiment | `infra/charts/loadgen/templates/ingress.yaml:1-25` | `/api/loadgen/status` (Exact) | Service `loadgen` (headless), port `http` |

No host rule in either; `ingressClassName: traefik`. Nothing else. On kind:

```
$ kubectl get ingress -A
NAMESPACE    NAME             CLASS     HOSTS   ADDRESS   PORTS   AGE
experiment   loadgen-status   traefik   *                 80      16d
wallet       wallet           traefik   *                 80      16d
```

A new demo route (`/api/demo/*`, live feed) in namespace experiment fits the
existing Traefik namespace list without a values change.

### A2.4 Has the wallet UI reached the services on EKS?

**No, only on kind.** Evidence: `docs/briefs/CC_Brief_P5_S3_Tuning.md:573`:
"The wallet UI isn't on EKS (D230). I'll record it on kind in Part D." The
P5-S2 brief record P4 above. `grep` over `docs/checkpoints/` finds no EKS
session where the UI was opened.

### A2.5 How Grafana on EKS was reached

`kubectl port-forward` from the laptop, port 3000, printed by
`infra/scripts/bootstrap-eks.sh:505-506`:

```
KUBECONFIG=$HOME/.kube/fyp-eks kubectl -n monitoring port-forward svc/grafana 3000:3000      # http://localhost:3000
KUBECONFIG=$HOME/.kube/fyp-eks kubectl -n monitoring port-forward svc/prometheus 9090:9090   # http://localhost:9090/targets
```

Grafana is ClusterIP with anonymous viewer on, reached only by port-forward
(P5-S2 brief P2, `CC_Brief_P5_S2_Stack.md:62`). The admin password command is
at `bootstrap-eks.sh:508`. There is no script that keeps it alive.

---

## A3. Reaching the cluster from the internet

### A3.1 Load balancer

Subnet tags (`infra/terraform/network/main.tf`):

- Three private subnets, one per zone (`:12-23`), tag
  `"kubernetes.io/role/internal-elb" = "1"` (`:21`). The nodes are here.
- **One** public subnet, in `zones[0]` = us-east-1a only (`:26-36`),
  `map_public_ip_on_launch = false`, tag `"kubernetes.io/role/elb" = "1"`
  (`:34`). Comment `:25`: "for the NAT gateway only". It has an internet
  gateway route (`:38-58`).
- No `kubernetes.io/cluster/fyp` tag on any subnet.

Does anything create a `LoadBalancer` Service? **No.** No chart template has
`type: LoadBalancer`; Traefik's shared values force `ClusterIP`
(`traefik-values.yaml:52-54`). D220/D230 record "no release creates an AWS
object (no load balancer, no EBS volume)" (`CC_Brief_P5_S3_Tuning.md:545`).

**`eks-down.sh` already refuses.** Step 2a (`infra/scripts/eks-down.sh:6,
97-112`): lists every Service with `.spec.type == "LoadBalancer"`; if any
exists it dies with "Services of type LoadBalancer exist (listed above). They
own load balancers outside Terraform's state. Nothing was deleted; remove them
first." It deletes nothing. The read is retried 3 times, 10 s apart; if all
three fail it carries on with a warning (`:109`), and `eks-leftovers.sh` lists
elbv2 and classic ELBs after the destroy (`eks-leftovers.sh:10,43-44`). So the
refusal the question asks for exists. What is missing is a delete step: the
user must remove the Service (or `helm uninstall` its release) before
`eks-down.sh`, and the uninstall in step 2b comes after the check in 2a, so a
Traefik release with a LoadBalancer Service would block step 2a on its own.
Options: delete the demo Service first in a tiny `demo-down` helper, or have
`eks-down.sh` uninstall a named, known release (traefik) before 2a. Either
touches a frozen-in-practice script.

Facts to check before choosing this option (not verifiable read-only; no AWS
call was made):

- The in-tree service controller would create a classic ELB in the one
  tagged public subnet (us-east-1a). Its back ends would be the nodes; only
  us-east-1a nodes (instruments, workload, db-a) are in a zone the ELB has a
  subnet in. With `externalTrafficPolicy: Cluster` that is enough.
- Whether the Learner Lab cluster role (`LabEksClusterRole-...`,
  `infra/terraform/env/lab.tfvars.json`) may create ELBs and security groups
  is unknown. `eks-smoke.sh` never tested it.
- The ELB is billed while it exists and is open to the whole internet, unlike
  the IAM-authenticated API endpoint.

### A3.2 Tunnel

- `command -v cloudflared`: nothing, exit 1. **cloudflared is not installed
  in WSL.** Not installed (rule 7).
- Other tools present: `aws` (`/usr/local/bin/aws`), `kubectl` v1.36.2,
  `helm`, `jq`, `uv`, `python3`, `curl`.
- A helper that restarts a dropped port-forward: **none as a script.** The
  only one is embedded in `infra/scripts/prom-export.sh:65-110`: a Python class
  that starts `kubectl -n monitoring port-forward pod/prometheus-0` on a free
  port and restarts it when a query fails, at most 3 times per query. It is a
  usable pattern, not a reusable tool.
- What `kubectl port-forward` to a Service in `ingress` needs from
  `~/.kube/fyp-eks`: the exec credential plugin `aws ... eks get-token
  --cluster-name fyp` with `AWS_PROFILE=fyp-lab` (`~/.kube/fyp-eks:18-31`;
  server `https://6CEC...gr7.us-east-1.eks.amazonaws.com`, from 3 Dec; the
  file is rewritten each session by `use_eks_kubeconfig`, `lib/aws-lab.sh:145`).
  The lab role is cluster admin (`bootstrap_cluster_creator_admin_permissions`,
  `cluster/main.tf:81-84`), so `pods/portforward` is allowed. Each reconnect
  needs a fresh token, so the Learner Lab session's credentials must still be
  valid; when the lab session ends, the next reconnect fails. A port-forward
  to a Service picks one pod at start and does not follow it if the pod
  restarts.
- Today there is no Service in `ingress` on EKS (A2.1), so the tunnel option
  also needs Traefik on EKS (or a port-forward straight to one Service, which
  would cover one back end, not `/api/*`).

### A3.3 Estimates

| Option | Work | Risk |
|---|---|---|
| Public load balancer | 4 to 6 h: Traefik EKS values and a bootstrap step (2 h, shared with the tunnel), Service type LoadBalancer, ELB health and security group checks on the first session (1 to 2 h), a delete step before `eks-down.sh` and a leftovers check (1 h), docs | Unverified that the lab role can create an ELB; a forgotten ELB blocks teardown (eks-down refuses) and bills; an open internet endpoint to the wallet, the control API and L1; the DNS name changes every session |
| Port-forward plus quick tunnel | 3 to 4 h: Traefik EKS values and bootstrap step (2 h, shared), a keep-alive wrapper for the port-forward modelled on `prom-export.sh` (1 h), cloudflared install and a run script (0.5 h, needs the user's approval to install) | Depends on the laptop, WSL and the lab credentials for the whole demo; a WSL pause or clock step (memory: 19 Nov ~130 s pause) drops it; quick tunnels have no uptime guarantee and a new URL each start; port-forward does not follow a restarted Traefik pod. Nothing to clean up in AWS |

---

## A4. What the demo runner will call

### A4.1 Kubernetes access per script

All paths are under `infra/scripts/`. "data" = namespace data, etc.

| Script | kubectl verb, resource, namespace, name (file:line) | Other tools |
|---|---|---|
| `experiment/scenario-run.sh` | `config view` / `current-context` (`:256`); `get --raw /api/v1/namespaces/data/pods/patroni-N:8008/proxy/cluster` (`:411`) and `/proxy/config` (`:527`); `get pod` data patroni-N (`:517,521`, and `:652` Ready); `get node <node>` zone label (`:519`, cluster-scoped); `exec` data patroni-N `-c patroni` `patronictl history` (`:565`, `:895-897`); `logs` data patroni-N `-c patroni`, `--since-time`, `--previous` (`:909-911`); `kind get kubeconfig` if no KUBECONFIG (`:253`) | `jq`, `python3` (stdlib), `uv` (`:245`; `fyp-analysis run`, `:382`), `date`, `od`, `timeout`, `tee`, `sed`; reads `/proc/sys/kernel/random/boot_id` (`:273`) |
| `experiment/lib/scenario.py` | none | python3 stdlib only (`:54-58`) |
| `cp-ctl.sh` | `exec` experiment control-plane-0 `-c control-plane -- fyp-cp ctl ...` (`:88`); same, `wc -l` on `/data/evals/<run>.jsonl` (`:135`); `lib/copy_out.py` exec for fetch | `jq`, `python3`, **`git`** (`:58`), `timeout` |
| `loadgen-run.sh` | `exec` experiment loadgen-0 `loadgen status/start/stop` (`:226,406,594,604,691,727`); `exec -c loadgen` loadgen-0 `wc -l` (`:784`); copy-out exec loadgen-0 (`:776` via `lib/copy_out.py:53`); `get pods -l app.kubernetes.io/name=patroni` data (`:237,1384`); `get secret patroni-credentials` data (`:241,1386`); `exec -i` data patroni-N `-c patroni` psql (`:243`; `lib/row_identity.py:66`; `:1322`); `get deployment` wallet account/transaction/query/notification (`:269`); `get --raw /api/v1/namespaces/wallet/services/<svc>:http/proxy/metrics/` (`:270`); `get pods -l app.kubernetes.io/component=services` wallet (`:279`); pods/proxy patroni:8008 cluster and config (`:296,418,465`); `get pod` loadgen-0 (`:404`); `get cronjob db-reset` wallet (`:410`); `get pods -o json` in data, wallet, experiment (`:455`); `version` (`:461`); `get nodes` (`:462`); **`get secrets -A -l owner=helm`** (`:533`, EKS) or `helm list -A` (`:561`, kind); `get jobs -l app.kubernetes.io/name=db-reset` wallet (`:695`); exec patronictl history and logs (`:843-863`) | `jq`, `git` (`:188`, REPO_ROOT from `git rev-parse` and `infra_commit`), `python3`, `uv` (`loadgen report`, `:979-981`), `clockwatch.py` on the host (`:588`) |
| `db-reset.sh` | `get jobs -l app.kubernetes.io/name=db-reset` wallet (`:61`); `exec` experiment loadgen-0 `loadgen status` (`:69`); `get cronjob db-reset` wallet (`:76`); **`create job --from=cronjob/db-reset`** wallet (`:82`); `get job` (`:83,92`); `logs job/<name>` (`:103`); `delete job` (`:119`) | `jq`, `python3` |
| `pre-run-gate.sh` | pods/proxy data patroni-N:8008 cluster (`:74`); `get pods -l app.kubernetes.io/name=haproxy` data (`:84`); `get --raw .../pods/<haproxy>:8404/proxy/stats;csv;norefresh` (`:88`) | `python3`, `awk`, `timeout` |
| `gate-snapshot.sh` (called by loadgen-run.sh `:288`) | `exec` data patroni-N `patronictl list`, etcd-N `etcdctl` (`:55,124-126`); pods/proxy patroni and haproxy (`:78,94`); `get deployments`, `get pods`, `get cronjob`, `get jobs` wallet (`:104-113`); `get nodes` (`:121`); `get pods` data (`:122`); `exec` loadgen-0 (`:131`); `get secrets -A -l owner=helm` (`:136`) | writes `docs/evidence/` relative to the working folder |
| `routing-check.sh` (steady side check, loadgen-run.sh `:612`) | `get pods` data (`:96,104,161`); `get secret patroni-credentials`, `get secret pgbouncer-auth` data (`:111,117`); `exec -i` patroni `-c patroni` (`:137`); pods/proxy haproxy:8404 (`:166`); `logs` haproxy `--since-time --timestamps` (`:230`) | `awk`, `base64` |
| `netchaos.sh` | `get networkchaos -A` (`:160`); `get networkchaos <name>` data (`:268`); **`create`** NetworkChaos `chaos-mesh.org/v1alpha1` in data (`:305-329`); **`delete networkchaos`** data (`:371`); `get pod` data patroni-N (`:176`); `get pods -l app.kubernetes.io/component=chaos-daemon` chaos-mesh by node (`:170`); **`exec` chaos-mesh chaos-daemon** for `nsenter ... tc qdisc show` (qdisc mode, `:218`); pods/proxy patroni (`:193`) | `jq`, `python3`, `timeout` |
| `freeze-kill.sh` | `get pod` data patroni-N (`:666,791`); `get pods -l app.kubernetes.io/component=chaos-daemon` chaos-mesh by node (`:680`); **`exec` chaos-mesh chaos-daemon `-c chaos-daemon -- sh -c ...`** (`:687`): freeze, kill, watch, result; pods/proxy patroni cluster (`:693`) | `jq`, `python3` |
| `switchover.sh` | pods/proxy patroni cluster (`:86`); `get pod` (`:114`); **`exec` data patroni-N `-c patroni` `patronictl switchover --force`** (`:127`) | `jq`, `python3` |
| `lib/copy_out.py` | `exec -c <container> <pod> -- sh -c` (chunked reads) (`:53`) | python3 stdlib |
| `lib/row_identity.py` | `exec -i` data patroni-N `-c patroni` psql (`:66`) | python3 stdlib |
| `lib/issue_time.py`, `lib/fault_timing.py`, `clockwatch.py` | none | python3 stdlib |
| `fyp-analysis` (`infra/analysis`) | none | `uv`, its own venv |

### A4.2 RBAC a ServiceAccount would need

If the runner keeps the whole harness unchanged (loadgen-run.sh included):

| API group | Resource | Verbs | Namespace | resourceNames |
|---|---|---|---|---|
| "" | pods | get, list | data, wallet, experiment, chaos-mesh | (list needs none) |
| "" | pods/exec | create (and get for older kubectl) | data | patroni-0, patroni-1, patroni-2, etcd-0..2 (gate-snapshot) |
| "" | pods/exec | create | experiment | loadgen-0, control-plane-0 |
| "" | pods/exec | create | **chaos-mesh** | chaos-daemon pods (names change per DaemonSet rollout: no fixed names) |
| "" | pods/proxy | get | data | patroni-0..2 (port 8008), haproxy pod (name varies) |
| "" | pods/log | get | data | patroni-0..2, haproxy pod |
| "" | services/proxy | get | wallet | account, transaction, query, notification |
| "" | secrets | get | data | patroni-credentials, pgbouncer-auth |
| "" | secrets | list (label owner=helm) | **all namespaces** | none (only for loadgen-run.sh's meta on EKS) |
| "" | nodes | get, list | cluster | none |
| apps | deployments | get, list | wallet | |
| batch | cronjobs | get | wallet | db-reset |
| batch | jobs | create, get, list, delete | wallet | create cannot be name-limited |
| batch | jobs/log via pods/log | get | wallet | |
| chaos-mesh.org | networkchaos | create, get, list, delete | data (list is `-A`: cluster-wide) | |

Read on this: **`pods/exec` on the chaos-daemon is root on every node**
(the daemon is privileged with hostPID, `freeze-kill.sh:6-12`). Any pod that
holds this SA can freeze or kill any container. `pods/exec` on patroni-N is
superuser on the database. The secret list across all namespaces exposes
every Secret's metadata. A demo runner that drops loadgen-run.sh, gate-snapshot
and routing-check removes the all-namespace secret list, `nodes list`,
services/proxy and the deployments read; the chaos-daemon exec stays as long as
`slow-then-crash` uses `freeze-kill.sh --watch-freeze` and NetworkChaos needs
the netem-seen watcher.

Today no chart defines a ServiceAccount, Role or RoleBinding, and every
in-house pod sets `automountServiceAccountToken: false`
(`control-plane-statefulset.yaml:32`, `loadgen-statefulset.yaml:33`, the
wallet and db-routing deployments). No NetworkPolicy exists anywhere
(`grep -rl NetworkPolicy infra/charts infra/manifests infra/scripts`: none).

### A4.3 How `cp-ctl.sh` changes mode and threshold

By `kubectl exec`, not HTTP or port-forward: `timeout 20 kubectl -n experiment
exec control-plane-0 -c control-plane -- fyp-cp ctl <args>`
(`infra/scripts/cp-ctl.sh:37-39,86-89`). The header (`:8-11`): "The control
routes answer only 127.0.0.1 inside the pod, so the exec is the only way in."
`config` is refused while armed (D264, `fyp_control_plane/loop.py:85-86`).
`disarm` uses a 45 s timeout because one EKS exec can take 4 to 14 s to start
(`:12-16`). An in-cluster runner needs `pods/exec` on control-plane-0, or a
control plane image with a non-local route (a change to a frozen image).

### A4.4 Laptop dependencies

| Dependency | Where | In a pod |
|---|---|---|
| `lab_guard`, AWS CLI, `EKS_KUBECONFIG`/`~/.kube/fyp-eks`, `use_eks_kubeconfig`, `require_eks_context` | `eks-run.sh:33-37`, `lib/aws-lab.sh:111-167` | drop; the pod uses its SA token |
| **EKS endpoint check**: every script refuses unless the API server matches `^https://...\.eks\.amazonaws\.com` when `FYP_TARGET=eks`, and refuses an EKS URL otherwise | `scenario-run.sh:257-262`, `cp-ctl.sh:72-79`, `netchaos.sh:132-145`, `freeze-kill.sh:235-...`, others | in a pod the server is `https://10.100.0.1:443` (or `kubernetes.default.svc`): with `FYP_TARGET=eks` every script dies; without it they run in "kind" mode and pick kind paths and values (`scenario-run.sh:173-179`: `values-local.yaml`, EV_TAG p7kind). Must be replaced by an in-cluster mode |
| `KUBECONFIG` unset -> `kind get kubeconfig --name fyp` | `scenario-run.sh:250-255`, `cp-ctl.sh:66-70`, same in each script | in-cluster config; kubectl uses the SA token if no kubeconfig and `KUBERNETES_SERVICE_HOST` is set |
| `git rev-parse --show-toplevel` for REPO_ROOT, `git` as a required tool, `infra_commit` and dirty flag in meta | `cp-ctl.sh:58,64`, `loadgen-run.sh:188,534` | no git tree in the image: replace with a fixed path and an image revision label |
| `docs/evidence/<EV_DIR_NAME>/...`, `docs/evidence/runs/<run_id>/`, `docs/evidence/matrix/<SESSION>.jsonl`, `scenario-run.state` | `scenario-run.sh:127,180,264,272,402`, `loadgen-run.sh` `${EV}` paths, `netchaos.sh:79` | a PVC or emptyDir under a demo folder; never `matrix/` |
| `mono_ns` from host Python (laptop monotonic clock), quiet window state keyed by the laptop's `boot_id` | `scenario-run.sh:196-203,273,580` | works in a pod (the node's monotonic clock); `boot_id` becomes the node's |
| `clockwatch.py` on the host | `loadgen-run.sh:588` | drop (laptop clock watch only) |
| Copy-outs over exec | `lib/copy_out.py`, `cp-ctl.sh fetch`, `loadgen-run.sh:776` | could read the files in-cluster or drop; the demo report needs only counts |
| `fyp-analysis run` through `uv --project infra/analysis` | `scenario-run.sh:382` | needs the analysis package and its deps in the image, or drop for demo |
| `loadgen report` through `uv --project infra/loadgen` | `loadgen-run.sh:979-981` | ditto |
| `EV_TAG`, `EV_DIR_NAME`, `FYP_EV_STEP` | `lib/aws-lab.sh:76-81` (default `p7-s9`) | set by the runner |
| Run ID regex `^r-...` | `loadgen-run.sh:597,679`, `cp-ctl.sh:41`, `candidate-summary.sh:105`, control plane `settings.py:18` | see A6.2: `demo-` IDs fail all of these |

### A4.5 A base image for the control pod

There is **no image in either repository's build with kubectl**
(`grep -l kubectl infra/*/Dockerfile infra/images/*/Dockerfile`: none).

- `wallet-check` is not an image: `wallet-check.sh` starts a short-lived pod
  on the **wallet-services** image that the `transaction` Deployment runs
  (`wallet-check.sh:2-4,82-83`) and pipes a Python program into it. That image
  has Python, no kubectl, no jq.
- loadgen and control-plane images: base
  `public.ecr.aws/docker/library/python:3.13-slim-trixie@sha256:ae14d4ce...`
  (`infra/loadgen/Dockerfile`, `infra/control-plane/Dockerfile`), built for
  linux/amd64 and linux/arm64 by the CI workflows
  (`.github/workflows/loadgen-image.yml:192`, `control-plane-image.yml`).
  Debian slim has bash; it has no jq, kubectl or uv.
- So the control pod needs a new image: python 3.13 slim (multi-arch) plus a
  pinned kubectl arm64/amd64 binary, jq, and the scripts. A new
  `demo-runner-image.yml` workflow modelled on `control-plane-image.yml`.

---

## A5. Timing of one scenario

### A5.1 Steps of `scenario-run.sh` on EKS

Source: `durations_s` and `recorded_at` in `docs/evidence/matrix/p7-s6..s9.jsonl`
(32 runs), and the a87c run's `loadgen-run.sh` log
(`docs/evidence/20261203-032614-p7s9-loadgen-steady.txt`). Operational host
timings, not measurements. Session 7 ran slower throughout (exec latency).

| Step | Time on EKS |
|---|---|
| Gate 1.1 to 1.3 (netchaos check, 3 x freeze-kill --check, 3 x qdisc, cp-ctl status, /cluster) plus steps 2 and 3 (target, cp config) | `gate_to_launch` 63.5 to 76.9 s when no switchback is needed (s6/s8/s9) |
| Switchback (gate 1.4, `switchover.sh`) | `switchover` 10.5 to 13.8 s; with the gate repeated after it, `gate_to_launch` 115.6 to 145.4 s (s7: 183 to 221 s) |
| Quiet wait (1.6, 60 s since the last database change) | `quiet_wait` 0.0 s in 30 of 32 runs, 2.8 and 3.2 s in s9 (the gate's own time usually covers it) |
| `loadgen-run.sh` launch to "4. run started": its own idle checks, Patroni /config, `db-reset.sh` (Job Complete 1.4 to 4.3 s, median 3.7 s, n 32), `pre-run-gate.sh` (a87c: PASS after 4.2 s), gate-snapshot pre, db and services reads, meta (pods, nodes, helm table) | `launch_to_start` 85.9 to 104.3 s (s7: 146 to 182 s). a87c: launch 03:26:14.9, reset 03:26:30, snapshot 03:26:48, start 03:27:51.5 |
| Arm after start | a87c: start 03:27:51.5, armed 03:27:57.6 (6.1 s) |
| Load | 300 s (`length_s: 300` in both scenario files) |
| Post-run: drain, disarm, copy-out of acks (about 6 MB), cp fetch, row identity, snapshot post, report, verdicts, Patroni logs, `fyp-analysis run`, matrix line | start to `recorded_at` 498 to 556 s, so about 200 to 255 s after the load (s7: 575 to 622) |
| Whole run, harness start to `recorded_at` | 684 to 805 s (11.4 to 13.4 min); s7 858 to 1048 s |

### A5.2 Where the fault's start mark is set; earliest safe mark

- `fault_1_offset_s: 120` (`experiment/scenarios/slow-then-crash.yaml:16`,
  `slow-recovers.yaml:14`). `scenario-run.sh:731` sleeps until
  `TS + SC_F1_OFFSET_S` where TS is the laptop monotonic time of the
  "4. run <id> started" line, then `netchaos.sh apply` (`:733`).
- Injection as `fyp-analysis` defines it is **netem-seen** (the watcher's
  stamp on the node clock, D313), not the apply. In s6 to s9 injection t_s was
  125.1 to 138.3 s for slow-then-crash and slow-recovers, so 5 to 18 s after
  the 120 s mark.
- Control plane: evaluations every 5 s (`INTERVAL_S = 5.0`,
  `fyp_control_plane/settings.py:20`), `window_s: 30`
  (`values-eks.yaml:24`), Prometheus scrape 5 s
  (`infra/charts/observability/files/prometheus.yml:14`), stale after 10 s
  (`settings.py:21`). The arm lands about 6 s after the start line.
- Earliest mark: load start + 30 s window fill + 6 evaluations x 5 s = 60 s,
  plus the 6 s arm delay = 66 s. With a 5 s margin, **about 70 s after the
  start line** for the apply; injection (netem-seen) then lands at about 75 to
  88 s. This is arithmetic from the settings, not a measured rule; Stop D's
  replay used whatever came before injection. The brief should make the
  console's "fault armed" state depend on a check (for example 6 non-stale
  evaluation lines since the arm in `cp-ctl.sh status`), not only on time.

### A5.3 `slow-recovers` fault duration and an early stop

- Duration: `fault_1_duration_s: 120` (`slow-recovers.yaml:15`), passed as
  `netchaos.sh apply <ms> <duration>` (`scenario-run.sh:733`), which writes the
  NetworkChaos `spec.duration: "<n>s"` (`netchaos.sh:320`); bounds 30 to 300 s
  (`netchaos.sh:76,105`). Chaos Mesh removes the netem itself at the end.
  `slow-then-crash` uses 180 s (`slow-then-crash.yaml:17`, "to the end of the
  run"), freeze 45 s after netem-seen (`:20`), kill ttl + 10 = 30 s after the
  confirmed freeze (ttl 20 on EKS, a87c log line 6), so the kill is at about
  injection + 75 s.
- Can the load stop at injection + 83.041 s and the fault be deleted then,
  without changing anything before? **Yes for everything before that point,
  with two changes in how the run ends:**
  1. The load length is fixed at `loadgen start --seconds` (`cli.py:142`,
     `server.py:41`) and injection is not known in advance (a button press,
     then 5 to 18 s to netem-seen). So start with a long length and end with
     `loadgen stop` (`POST /runs/current/stop`, `server.py:165-167`), which
     gives `end_reason: "stopped"`. `loadgen-run.sh`'s exit check 3 wants
     "completed" (matrix verdict text "end_reason completed"), so a demo run
     cannot use `loadgen-run.sh`'s verdicts unchanged.
  2. `netchaos.sh delete <name>` (`:371`) removes the fault early.
     `scenario-run.sh` already deletes after every run (`:862`). For
     slow-recovers this cuts the visible fault from 120 s to about 83 s; the
     outcome window (D254, `[inj, inj + 83.041]`) is unchanged.
  For slow-then-crash, injection + 83.041 s is about 8 s after the kill; the
  killed member is still rejoining (about 15.8 s after the kill, a747
  `rejoin_after_kill_s`). The reset must wait for it.

### A5.4 What a demo run must keep and can drop; estimate

Keep: gate 1.1 to 1.3 (no NetworkChaos, no frozen cgroup, no netem, control
plane idle in log 1.0 with params `eks-cal-1`, three members, two streaming);
1.4 the designated leader (the session's us-east-1b member, A1.1; the script's
default is `patroni-0`, `scenario-run.sh:138`), switchback if not; 1.6 the
60 s quiet window; `pre-run-gate.sh`; `db-reset.sh`; cp config and arm; the
watcher and the issuer; the fault; the disarm and cp back to log 1.0; delete
and check of the NetworkChaos; issuer result.

Can drop for a demo: gate-snapshot pre and post, meta collection (pods, nodes,
helm table), `clockwatch.py`, `routing-check.sh steady`, the acks copy-out,
row identity and money check (or keep a cheap count), `loadgen report`,
Patroni logs and `--previous`, `fyp-analysis run`, the matrix line.

Estimate on EKS (s6/s8/s9 figures):

| Phase | Estimate |
|---|---|
| Start to warm-up: gate 65 to 75 s (plus 50 to 70 s when a switchback is needed), reset about 10 s with its checks, pre-run-gate about 5 s, cp config and start, arm 6 s | 1.5 to 2.5 min |
| Warm-up to "fault armed" | about 70 s |
| Fault to end of observation (netem-seen lag 5 to 18 s plus 83.041 s) | about 1.5 to 1.7 min |
| Stop, drain (up to 45 s, `run.py:57`), disarm, delete, counts for the report | 0.5 to 1 min |
| **Start to report** | **about 5 to 6.5 min** |
| Reset after: wait for the killed member to stream (slow-then-crash only, about 15 s after the kill), switchback to the designated member (11 to 14 s), 60 s quiet, cp back to log 1.0 | **about 1.5 to 2 min** (if the reset is done at the end rather than at the next Start) |

---

## A6. Load Generator

### A6.1 `loadgen start` and the run ID

- Arguments (`infra/loadgen/loadgen/cli.py:141-147`): `--seconds` (int),
  `--rate` (int), `--seed` (int), `--scenario {steady,switchover}`,
  `--meta-stdin`. Sent as `POST /runs` to 127.0.0.1:8080 (`cli.py:58-72`).
  `StartRequest` (`server.py:38-45`) has `extra="forbid"`, `seconds` 1 to
  86400, `rate` 1 to 10000, `scenario` Literal steady|switchover, `meta`
  free dict.
- The run ID: `Run.__init__` calls `new_run_id()` from
  `wallet_contract.events` (`run.py:24,102`), which returns
  `f"r-{now.strftime('%Y%m%dT%H%M%SZ')}-{secrets.token_hex(2)}"` (contract
  `events.py:110-119`).
- `--mode demo` needs: a `mode` field in `StartRequest` (extra is forbidden,
  so a new field, not meta), a `mode` on `Run` and `RunParams`, in the manifest,
  and in `Controller.status()` so L1 shows it; a new run ID function or a
  prefix argument; `cli.py` argument. Every `^r-` check in the harness and the
  control plane must also accept the new form (A6.2).

### A6.2 Run ID pattern

- Contract, as installed in the Load Generator's venv
  (`infra/loadgen/.venv/lib/python3.13/site-packages/wallet_contract/events.py:40`):
  `RUN_ID_PATTERN: Final = r"^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$"`, compiled at
  `:49`, used by `RunId` (`:77`) for the envelope's `run_id` (`:99`) and by
  `run_id_from_header` (`:122-129`), which returns None for anything that does
  not match. Installed from `contract-v0.3.0`, commit `ddea2526`
  (`direct_url.json`).
- `demo-<rest>` **does not pass.** Effects today: the services' events would
  carry `run_id: null` for demo requests (no failure; the header is dropped).
- Other places that reject a `demo-` ID in this repository:
  - control plane `RUN_ID_RE = re.compile(r"^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$")`
    (`infra/control-plane/fyp_control_plane/settings.py:18`), enforced by
    `arm` (`loop.py:95-96`): **the control plane cannot be armed for a demo
    run ID without a new control-plane image**, and that image is under
    `p7-score-freeze`.
  - `cp-ctl.sh:41,53-54` (arm and fetch usage check).
  - `loadgen-run.sh:597` (dies "unexpected run ID") and `:679`.
  - `candidate-summary.sh:105`.
  - `AckRecord.run_id` is a plain `str` (`records.py:41`): no check.

### A6.3 Acknowledgements, counts and the cost of a 1 s GET

- Per request: `_record` (`run.py:231-267`) decrements `in_flight`,
  increments `finished`, bumps `self.counts[op][outcome]` (a dict of dicts,
  cumulative, `run.py:109,245`), bumps the Prometheus counter
  `REQUESTS{op,outcome}` (`:246`), and puts an `AckRecord` on an
  `asyncio.Queue` (`writer.py:27-31`). The writer task wakes once a second,
  drains the queue and writes the batch with flush and fsync in a thread
  (`writer.py:33-68`). So acknowledgements are in memory (queue, under 1 s)
  then in `/runs/<run_id>/acks.jsonl`; cumulative counts stay in memory.
- Outcomes: `ack`, `rejected`, `server_error`, `timeout`, `conn_error`
  (`records.py:16-17`); ops `transfer`, `balance_read` (`:18`).
- Event loop: one asyncio loop in uvicorn, **no uvloop** (the self-check fails
  if uvloop is importable, `cli.py:105,116-117`). The scheduler creates one
  task per slot and never waits for replies (`run.py:3-9,140-143`). Request
  rate 50/s.
- Per-second ok and failed counts are cheap: either diff the cumulative
  `counts` once a second, or keep a small ring buffer of per-second buckets
  keyed by `done_mono_ns // 1e9` in `_record` (a dict increment per request).
  A "few recent requests" buffer is a `collections.deque(maxlen=N)` append of
  the AckRecord already built. A 1 s GET from the control pod is one more
  FastAPI request on the same loop: serialising a few dozen numbers and N
  records, well under 1 ms of loop time; at 50 req/s with 10 s client timeouts
  it does not move the schedule lag. The existing L1 route is already polled by
  the wallet UI on the same loop. The route must not be local-only
  (`local_only`, `server.py:124-127`) if the control pod reads it over the
  `loadgen` Service; the Ingress exposes only Exact `/api/loadgen/status`, so a
  new path stays private unless an Ingress rule is added.

### A6.4 `LoadgenStatus` and `RunStatus`

- `LoadgenStatus` (contract `models/loadgen.py:13-17`): `state: RunState`
  (`idle`, `running`, `:8-10`), `run_id: str | None`,
  `ends_at: AwareDatetime | None`, `checked_at: AwareDatetime`. **No
  `model_config`**: pydantic's default `extra="ignore"`. Extra fields are
  dropped silently on input, not forbidden. `run_id` here is a plain `str`.
- `RunStatus(LoadgenStatus)` (`infra/loadgen/loadgen/server.py:52-59`) adds
  `started`, `finished`, `in_flight`, `last_run_id`, `last_end_reason`, all
  optional. No `model_config` either.
- L1 is declared with `response_model=LoadgenStatus` (`server.py:153`), which
  strips `RunStatus`'s extra fields, so only the four contract fields leave
  the pod. A `mode` field must therefore be added to the contract model
  (v0.4.0) to appear on L1.

### A6.5 Contract pin `contract-v0.3.0` in this repository

- `infra/loadgen/pyproject.toml:32` (the git dependency, `rev = "contract-v0.3.0"`)
  and `:35` (comment on pytest's pin).
- `infra/loadgen/uv.lock:93` and `:315` (`...rev=contract-v0.3.0#ddea2526009c4faa9013d4bdb8ff54915666bb8f`).
- **`infra/loadgen/loadgen/cli.py:110`**: `if report["wallet_contract"] != "0.3.0"`
  (the self-check). Note: the context pass says `cli.py:53`; line 53 is
  `_control`'s `r.json()`. The pin is at `:110`.
- `.github/workflows/loadgen-image.yml:257`: `and .wallet_contract == "0.3.0"`
  in the per-platform self-check step (`:223-261`).
- `infra/loadgen/tests/test_run_records.py:136`: a fixture with
  `"version": "0.3.0"`.
- `infra/loadgen/Dockerfile:5`: the contract is fetched over SSH in the build
  (needs the deploy key in CI).
- Control plane and analysis do not depend on the contract
  (`grep contract infra/control-plane/pyproject.toml infra/analysis/pyproject.toml`: none).
- Historical mentions only (no change needed): `docs/checkpoints/p4-s4..p6`
  context files and two run manifests under the ignored `docs/evidence/`.

---

## A7. Database reset and demo accounts

### A7.1 What `db-reset` does

- `infra/scripts/db-reset.sh:1-27`: refuses unless `loadgen status` is idle
  and no db-reset Job is unfinished (`:61-76`); creates Job
  `db-reset-<utc>` from the suspended CronJob `wallet/db-reset` (`:81-82`);
  waits up to 150 s for Complete or Failed (`:92`); prints the
  `reset.completed` event from the Job's log (`:103`); keeps the 5 newest Jobs
  (`:114-119`).
- The Job runs the **wallet-services image** with `args: ["db-reset"]`
  (`infra/charts/wallet/templates/db-reset-cronjob.yaml:64-66`), connecting to
  HAProxy's write port as the superuser, `WALLET_RESET_REPLICAS` from
  `dbReset.replicas` (2 on EKS, `values-eks.yaml:19`), timeout 60 s (image
  default). The reset logic lives in the **application repository**, not here.
- What it leaves (a87c's reset event and log line 1d): transactions and
  notifications removed, `accounts_deleted 0`, `accounts_restored 1000`,
  balance sum 10,000,000.0000 (so 10,000.0000 each), transactions 0,
  replicas caught up 2 of 2. Account IDs are the contract's
  `seed_account_id(n)` (deterministic UUIDs, n 1 to 1000; the Load Generator
  uses the same function, `run.py:26,182-183`).
- Time: EKS Job Complete 1.4 to 4.3 s, median 3.7 s (n 32, `*p7s[6-9]*reset.txt`);
  kind 3.6 to 4.7 s, median 3.6 s (n 9). With the script's checks about 10 to
  15 s on EKS (a87c: launch 03:26:14.9 to reset Job 03:26:30).

### A7.2 Three named accounts with fixed IDs

Possible, but not in this repository: the seed and the reset are the
wallet-services image's `db-reset` command and the contract's `seed.py`. It
would touch: the application's db-reset and db-init (and the seed), possibly
the contract (a `demo_account_id(k)` beside `seed_account_id`), a new
wallet-services image and its digest in `infra/charts/wallet/values-eks.yaml:15`
and `values-local.yaml`. Here: the reset verification (`loadgen-run.sh`
expects `accounts=1000`, `balance_sum=10000000.0000` in step 1d and the money
check in its verdicts; the demo runner would need the new totals). Simplest
alternative with no image change: name three of the existing seed accounts
(fixed IDs `seed_account_id(1..3)`) in the console; but the Load Generator's
workload draws from all 1000, so supervisors' balances would move during a
run.

---

## A8. Ghost export (offline)

### A8.1 Where the evidence is, and completeness

- **Folder:** `docs/evidence/runs/<run_id>/`. **All of `docs/evidence` is
  git-ignored** (`.gitignore:1: docs/evidence`; `git ls-files
  docs/evidence | grep -c runs/` gives 0). The evidence exists only on this
  laptop (and in the user's backups). An export step must run here.
- Each folder below has: `acks.jsonl`, `analysis.json`, `clockwatch.txt`,
  `control-plane.jsonl`, `control-plane-t_s.jsonl`, `fault-apply.txt`,
  `fault-delete.txt`, `gate.txt`, `manifest.json`, `netem-seen.txt`,
  `patroni/`, `run-record.json`, `scenario.yaml`, `scenario.sha256`; the
  slow-then-crash ones also `issuer.txt`, `qdisc-after-kill.txt`,
  `qdisc-after-rejoin.txt`. About 6.1 to 6.2 MB each. **All complete.**

| Run | Scenario, arm | Session | Folder |
|---|---|---|---|
| 9dc0 | slow-then-crash ref | s6 | `r-20261201T095708Z-9dc0` |
| e7b7 | slow-then-crash ref | s6 | `r-20261201T105909Z-e7b7` |
| 038d | slow-then-crash ref | s7 | `r-20261201T153113Z-038d` |
| a747 | slow-then-crash ref | s8 | `r-20261202T102915Z-a747` |
| e840 | slow-then-crash ref | s9 | `r-20261203T034136Z-e840` |
| 421c | slow-then-crash treat 0.25 | s6 | `r-20261201T114751Z-421c` |
| b757 | slow-then-crash treat 0.25 | s8 | `r-20261202T105522Z-b757` |
| a87c | slow-then-crash treat 0.25 | s9 | `r-20261203T032753Z-a87c` |
| 90b8 | slow-recovers treat 0.25 | s7 | `r-20261201T161838Z-90b8` |
| ee8a, 977d, 4b68, e7c5, 4983 | slow-recovers ref | s6, s6, s7, s8, s8 | `r-20261201T094513Z-ee8a`, `r-20261201T113604Z-977d`, `r-20261201T151619Z-4b68`, `r-20261202T112103Z-e7c5`, `r-20261202T115810Z-4983` |

(Session 5's `b321` slow-then-crash ref and `6b24` slow-recovers ref also
exist and are complete, but are outside the 32-run data set.)

### A8.2 Injection, MTTR and the closest runs

From each run's matrix line (`fyp-analysis run` output) and Stop D
(`docs/checkpoints/p7-d.md:713-715,840-875`):

| Run | Injection t_s | MTTR s | Failed transfers |
|---|---|---|---|
| 9dc0 ref | 125.327 | 19.299 | 779 |
| e7b7 ref | 125.252 | 20.234 | 783 |
| 038d ref | 130.940 | 19.277 | 781 |
| a747 ref | 125.537 | 19.228 | 773 |
| e840 ref | 137.657 | 19.263 | 766 |
| 421c 0.25 | 125.277 | 2.102 | 76 |
| b757 0.25 | 125.154 | 3.094 | 107 |
| a87c 0.25 | 138.257 | 3.085 | 124 |
| 90b8 slow-recovers 0.25 | 134.107 | 3.047 (disruption 3.188) | 107 |
| ee8a, 977d, 4b68, e7c5, 4983 | 125.129, 125.956, 131.178, 125.175, 127.128 | none (survived) | 0 each |

**Correction to the context pass: 19.460 s and 2.760 s are means, not
medians.** (19.299 + 20.234 + 19.277 + 19.228 + 19.263) / 5 = 19.460;
(2.102 + 3.094 + 3.085) / 3 = 2.760. The results pack writes "19.460 s (19.228
to 20.234), n 5" without naming the statistic (`results-pack.md:33,107`). The
medians are 19.277 s (038d) and 3.085 s (a87c).

- Closest reactive reference to the 19.460 mean: **9dc0** (19.299, 0.161
  away); 038d (19.277, 0.183) is next and is the median.
- Closest of 421c, b757, a87c to 2.760: **a87c** (3.085, 0.325 away); b757
  (3.094, 0.334) is a hair further; 421c (2.102, 0.658). a87c is also the
  median. Note a87c's injection is 138.3 s against 125.3 s for 9dc0; aligning
  at injection handles that.

### A8.3 What `infra/analysis` would need for the export

`fyp_analysis` already loads a run (`load.py:299 load_run`), places every
ack on the run's t_s axis (`load.py:160 t_of_mono`), finds injection
(`injection.py`), promotion rows from `patroni/history.json` (`load.py:261`),
the first failed transfer after a time (`metrics.py:59`), the act from
`control-plane-t_s.jsonl`, and the freeze stamps (`analysis.json` `freeze`,
`metrics.disruption_start`, `metrics.end`). A new `fyp-analysis ghost
<run_dir>` subcommand would:

1. bucket acks by `floor(done_t_s - injection_t_s)` from -60 to +90, split ok
   (`outcome == "ack"`) and failed (transfers not acked), maybe reads too;
2. write milestones relative to injection: act (control plane line with
   `action_result`), freeze (`freeze_wall_ns_before` from `issuer.txt`),
   promotion (history row), first failed write (`metrics.py:59`), first ack
   after promotion (`metrics.end`);
3. write one JSON per run in the contract's `ghost` model (v0.4.0), plus a
   sha256 and the source `analysis.json` hash so the console can show where
   it came from.

Estimate: 3 to 4 h with tests on the existing fixtures
(`infra/analysis/tests/fixtures`), plus 1 h to agree the model with the
contract.

### A8.4 `docs/writeup/results-pack.md` sections for Appendix B

File: `docs/writeup/results-pack.md` (tracked).

| Appendix B figure | Section, line |
|---|---|
| slow-then-crash reactive MTTR 19.460 s (n 5) | Section 2 "Reference outcomes and their costs", `:33` |
| failed transfers 766 to 783 | Section 2, `:37` (779, 783, 781, 773, 766) |
| slow-then-crash proactive at 0.25: MTTR 2.760 s (n 3) | Section 7 "The live runs and proactive MTTR", `:107` |
| failed transfers 76, 107, 124 | Section 7, `:112` |
| threshold 0.25: TP 5, FN 5, FP 10, TN 0; FP rate 1.000 | Section 3 "Detection: the confusion matrix at the live thresholds", `:48` (counts) and `:49` (rates) |
| slow-recovers 0.25 `90b8`: 107 failed, 3.188 s disruption | Section 7, `:114` |
| the references lost 0 | Section 2, `:40` ("Survival cost, slow-recovers references: 0 in each of 5") |

---

## A9. Anything else

Surprises for the brief writer:

1. **The IO block is already closed** (A1.1); there is no IO session to
   run before demo images.
2. **The frozen control plane rejects `demo-` run IDs** (`settings.py:18`,
   `loop.py:95`). Either the demo keeps `r-` IDs and marks the demo by
   `mode`, or a new control-plane image goes in after the freeze tag. Same for
   `cp-ctl.sh:41` and `loadgen-run.sh:597`.
3. **Every harness script refuses an in-cluster API server under
   `FYP_TARGET=eks`** (the `*.eks.amazonaws.com` regex). Without
   `FYP_TARGET=eks` they silently take the kind paths, including
   `values-local.yaml`'s params for the gate's expected params_id. A pod
   runner must set an explicit in-cluster mode.
4. **The RBAC is close to cluster-admin in effect**: exec into the
   privileged chaos-daemon (root on the nodes) and into Patroni (DB superuser),
   plus Secrets. Anyone who can reach the control API's start and inject
   routes can trigger these. The closed menu and a demo key matter.
5. **`docs/evidence` is not in git.** Ghost files must be generated here and
   committed (or shipped) as small JSON files; the raw runs cannot be fetched
   from the repository.
6. **The results pack's 19.460 and 2.760 are means.** A brief that says
   "median" would be wrong.
7. **`slow-then-crash`'s injection is netem-seen, 5 to 18 s after the apply
   mark.** The console's injection marker should be the watcher's stamp, not
   the button press. The freeze is at injection + 45 s and the kill at about
   + 75 s, so the 83.041 s window ends about 8 s after the kill.
8. The designated leader: the script defaults to `patroni-0`
   (`scenario-run.sh:138`); the session's us-east-1b member must be passed
   with `--designated` (memory and correction 49.1.3).
9. **`loadgen-run.sh` cannot run a demo unchanged**: it requires `git`, the
   `r-` ID, `end_reason completed`, a host clockwatch, and the copy-out; and it
   spends 86 to 104 s before the load on meta and snapshots. A trimmed
   `demo-run.sh` should call `loadgen start` and `loadgen stop` itself.
10. The Load Generator's `StartRequest` forbids extra fields, so `mode`
    must be a declared field; `LoadgenStatus` ignores extras, so a `mode` sent
    by a v0.4.0 server is read as absent by a v0.3.0 client (good for the
    "missing means evaluation" rule).
11. Traefik on EKS shares a node with something. Instruments holds the
    measurement clocks; workload holds the services. Both nodes are
    m6g.large in us-east-1a.
12. Nodes are arm64 (`ami_type AL2023_ARM_64_STANDARD`, `m6g.large`,
    `lab.tfvars.json`). Every new image needs an arm64 build; the existing
    workflows already build both platforms.

Estimates for Session A (hours, with tests and docs):

| Part | Hours |
|---|---|
| Control pod and Experiment Control API (FastAPI, single-run lock, start/inject/abort/status, live relay, demo key check), image and CI workflow | 8 to 12 |
| `demo-run.sh` (trimmed harness: in-cluster mode, gate, reset, arm, warm-up check, inject on request, stop at inj + 83.041, delete, disarm, reset after, abort path) | 8 to 10 |
| RBAC (SA, Roles in data, wallet, experiment, chaos-mesh; RoleBindings; automount on only for this pod) and a test that lists `kubectl auth can-i` | 2 to 3 |
| Load Generator `mode` and live feed (contract v0.4.0 bump, StartRequest, status, per-second buckets, recent ring, route, tests, self-check and CI pin) | 4 to 6 |
| Ingress and exposure (Traefik on EKS values and bootstrap step; Ingress rule for `/api/demo`; tunnel helper or LB plus delete step) | 4 to 6 |
| Charts (new `demo-control` chart or a template in loadgen; values-local and values-eks; placement) | 2 to 3 |
| CI and pins (contract 0.4.0 in pyproject, uv.lock, cli.py, workflow, test fixture; new image workflow; pin-image.sh entries) | 2 to 3 |
| Tests (kind end-to-end demo run both arms, abort, double start refused, freeze rule with L1 `mode`) | 4 to 6 |
| Ghost export in `infra/analysis` (A8.3) | 4 to 5 |
| **Total** | **38 to 54** |

---

## Facts the brief must not get wrong

1. Traefik is not on EKS; both Ingress objects are rendered there but inert.
   The Traefik image pin lives only in `traefik-values-local.yaml:8`.
2. `eks-down.sh` already refuses to tear down while a LoadBalancer Service
   exists, and deletes nothing (`:97-112`).
3. Only one public subnet exists, in us-east-1a, tagged `kubernetes.io/role/elb`.
4. cloudflared is not installed in WSL.
5. `cp-ctl.sh` works only by `kubectl exec` into control-plane-0; the control
   routes are local to the pod.
6. The run ID pattern `^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$` is enforced by the
   contract (`events.py:40`), the frozen control plane (`settings.py:18`),
   `cp-ctl.sh:41`, `loadgen-run.sh:597`. `demo-...` fails all of them.
7. `LoadgenStatus` has no `model_config` (extra ignored); `StartRequest` forbids
   extras.
8. The contract self-check pin is `cli.py:110`, not `:53`; also
   `loadgen-image.yml:257`, `pyproject.toml:32`, `uv.lock:93,315`,
   `test_run_records.py:136`.
9. Injection is netem-seen, 5 to 18 s after the 120 s apply mark on EKS.
10. 19.460 s and 2.760 s are means; medians are 19.277 s and 3.085 s.
11. Closest runs: reactive 9dc0, proactive a87c.
12. `docs/evidence/` is git-ignored; run folders exist only on this laptop.
13. The IO latency block is closed (correction 49); nothing runs before the
    demo images.
14. Transfers are about 35/s; 50/s is the total request rate.
15. EKS nodes are arm64 m6g.large; no current image has kubectl or jq.
16. A full evaluation run takes 11.4 to 13.4 min on EKS (s7: up to 17.5).
17. The db reset seeds 1000 accounts of 10,000.0000 from `seed_account_id`,
    and lives in the application's wallet-services image.

## Decisions the brief has to make

1. **Exposure: load balancer or tunnel.**
   - LB: no laptop in the path; unverified that the lab role may create an
     ELB; a teardown step needed (A3.1); open to the internet; bills.
   - Port-forward plus quick tunnel: no AWS objects; cloudflared must be
     installed; depends on WSL and lab credentials; URL changes per start
     (A3.2).
2. **Run IDs: `demo-` prefix or `r-` with `mode`.**
   - `demo-`: clear separation; needs a new control-plane image after
     `p7-score-freeze`, contract regex change, harness regex changes (A6.2).
   - `r-` plus `mode` in L1, manifest and the demo folder: no frozen image
     change; separation is by folder and field only.
3. **Who stops the load.** `loadgen stop` at inj + 83.041 (end_reason
   "stopped") versus a fixed `--seconds` computed at the fault press (cannot
   be set at start, A5.3).
4. **How much of the harness the demo keeps.** Reuse `scenario-run.sh` with an
   in-cluster mode (most code, slowest, keeps verdicts) or a new trimmed
   `demo-run.sh` calling the leaf scripts (A5.4).
5. **Traefik node:** workload (with the services) or instruments (with the
   clocks) (A2.2, A9.11).
6. **RBAC scope.** Accept chaos-daemon exec (needed for netem-seen and the
   slow-then-crash freeze) or drop the watcher and use the apply time as the
   demo's injection mark (then the demo's injection differs from the
   evaluation's definition).
7. **Live feed source.** A new non-local route on the Load Generator (image
   change, contract v0.4.0) or the control pod reads the Prometheus
   `REQUESTS{op,outcome}` counter (no Load Generator change, 5 s scrape
   resolution, no recent-request list).
8. **Demo accounts.** Three existing seed accounts (no image change, balances
   move under load) or new fixed accounts in the application's seed and reset
   (new wallet-services image, A7.2).
9. **Reset placement.** At the end of each demo run (console waits about 1.5
   to 2 min in "resetting") or at the next Start (faster report, slower start).
10. **Where demo evidence goes.** A PVC in the control pod, or copied to the
    laptop; never `docs/evidence/matrix/`.
11. **Ghost run choice.** By closeness to the mean (9dc0, a87c) or to the
    median (038d, a87c).

---

## 99. End record

7 Dec 2026 06:02Z, after the report was written:

```
$ ps -eo pid,args | grep '[d]ocker-desktop-user-distro'
   1417 /mnt/wsl/docker-desktop/docker-desktop-user-distro proxy --distro-name Ubuntu ...
$ docker info --format '{{.Name}} | {{.OperatingSystem}}'
docker-desktop | Docker Desktop
$ kind get clusters
fyp
$ kubectl config view -o jsonpath='{.clusters[?(@.name=="kind-fyp")].cluster.server}'
https://127.0.0.1:37191
$ git status --short
?? CLAUDE.md
?? docs/checkpoints/demo-context-infra.md
```

Same engine, cluster and server as at the start. No tracked file changed.
Report not committed: the tree was not clean and another Claude Code session
works in this repository (Section 0).
