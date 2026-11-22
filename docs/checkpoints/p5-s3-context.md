# P5-S3 context pass: reactive baseline tuning on EKS

Date: 22 Nov 2026 (Chat 30). Read-only pass, except the sandbox kind cluster
`p5s3-sandbox` (Sections D to G). No credentialed AWS call, no push, no tag.

Times in the sandbox sections are kind timings, not measurements (D59). They
show who becomes leader and why, not how long it takes on EKS.

Two things went wrong during the pass. Both are reported in full where they
happened, and summarised here:

1. **Docker Desktop took over the Docker socket at 15:15:45 +08 (07:15:45Z),
   in the middle of Section E.** I did not cause it. Since then
   `/var/run/docker.sock` (= `/run/docker.sock`) has been Docker Desktop's
   proxy. The native `dockerd` in this WSL distro, which runs the sandbox, can
   no longer be reached without root. So **the sandbox could not be deleted**
   (Section G.3); the user must delete it. There are now **two `fyp`
   clusters** (Section G.1). I touched neither.
2. **I ran `terraform version` once** (Section A.4, by habit, in the tool
   version check). It reads no state and calls no AWS API, but it is a
   `terraform` command, which the brief forbids. Nothing else of the kind ran.

---

## A. Repository state

### A.1 Branch, HEAD, status, tags

```
$ git branch --show-current            main
$ git rev-parse HEAD                   af10f4b8c8bbc7606a287e938c5a66e5440360d0
$ git status --short                   (empty)
$ git tag --sort=-creatordate | head -10
p5-s2-stack  p5-s2-a-code  p5-s1-terraform  p5-s1-b-first-cycle  p5-s1-a-code
p4-s7-acceptance  p4-s7-b-review  p4-s7-b-scripts  p4-s7-a-colours  p4-s6-plumbing
```

### A.2 Tags and origin

- `p5-s2-stack` is an **annotated tag** (`git cat-file -t` = `tag`), object
  `0f4d931a...`, on commit `af10f4b` ("docs: P5-S2 Stop 2 confirmed ...").
  Tagger line: "P5-S2: the phase 4 stack on EKS, Stop 2 confirmed".
- `git ls-remote origin main p5-s2-a-code p5-s2-stack` (no fetch):

  ```
  af10f4b8c8bbc7606a287e938c5a66e5440360d0  refs/heads/main
  d98e0bdeb668cddb13f0e99050cf944cf790b8ce  refs/tags/p5-s2-a-code
  0f4d931ac9c05a4cacf673939e4a6a5a9a407eeb  refs/tags/p5-s2-stack
  af10f4b8c8bbc7606a287e938c5a66e5440360d0  refs/tags/p5-s2-stack^{}
  ```

  All three are on origin. The local tag objects are identical
  (`git rev-parse p5-s2-a-code p5-s2-stack` gives the same two IDs).

### A.3 What the final Stop 2 commit recorded

| Item | Quote | Where |
|---|---|---|
| Exit check 14 | "PASS with a caveat: one screenshot over the last hour, covering both runs (`c14-grafana-overview-last-hour.png`). Switchover-window screenshots of panel 4 and the `Services during a run` row are retaken in step 3's first EKS session (section 6)" | `p5-s2-b.md:38`, section 6 at `:166-171`; notes `implementation-notes.md:837` |
| AMI (OQ61) | "The run metadata takes `node_image` from the node label `eks.amazonaws.com/nodegroup-image` ... `ami-07a6267da22636833` ... No label holds the node group's release version (`1.36.5-20261119`, from `describe-nodegroup`), and `cold-start.txt` has no AMI field ... For step 3: `eks-up.sh` records each node group's `releaseVersion` from `describe-nodegroup` (read-only) with the cold start." | `p5-s2-b.md:223-236`; notes `:838` |
| The 9 s switchover delay | "The switchover was issued at `t_s` 129.266 s, 9.27 s after the scheduled 120 s ... pre-reads ... took 3.52 s ... the remaining 5.73 s is split between `loadgen start`'s return trip ... and the patronictl `kubectl exec` setup ... about 2.9 s of exec overhead per call ... Step 3's crash timing relies on the measured issue time, not the scheduled one." | `p5-s2-b.md:128-142`; notes `:839` |
| Budget | "USD 2.10 of 50, read on the lab page at 02:43 on 22 Nov (+08). The meter lags, so this session may not be fully counted yet." | `p5-s2-b.md:205-206`; notes `:840` |
| Register IDs | "the brief's D222 to D226 keep their numbers; P1 to P4 are D227 to D230; correction 14 (chunked copy-out and `--finish`, with d50b accepted as D133 test 1) is D231." | notes `:841` (not in `p5-s2-b.md`) |

### A.4 Tools

Unchanged since `p5-s2-context.md` Section A.4: helm v4.2.2+gb05881c,
kubectl client v1.36.2, kind v0.33.0, docker 29.1.3, jq 1.7, python3 3.12.3.
crane, skopeo, regctl, oras and yq are still absent. Also seen: aws-cli
2.35.15, git 2.43.0, and Terraform v1.15.7 (`terraform version`, see the note
at the top).

---

## B. The AMI record (OQ61)

### B.1 Where `eks-up.sh` writes the cold-start record

`infra/scripts/eks-up.sh:198-199`, appended to
`docs/evidence/p5-s1/cold-start.txt`. It is one line per applied cluster root,
written right after 5 nodes are Ready, before storage (`:178-181`):

```
<stamp> apply_to_ready_wall_s= plan_to_ready_wall_s= apply_to_ready_mono_s=
plan_to_ready_mono_s= nat_created_to_ready_s= terraform= aws_provider=
```

Fields: stamp (wall at Ready, UTC), the four wall and monotonic spans, the NAT
CreateTime span, the Terraform version and the AWS provider version. There is
**no AMI field**.

Beside it, `eks-up.sh:203-214` writes
`docs/evidence/p5-s1/aws-times-up-<stamp>.txt`:

```
wsl_utc_ready=, nat_gateway createTime=, cluster <name> createdAt=,
nodegroup <name> createdAt= modifiedAt= status=   (one line per node group)
```

### B.2 Existing calls and records

- **`describe-nodegroup` is already called** at `eks-up.sh:210-212`, inside
  the cold-start block, with
  `--query 'nodegroup.[nodegroupName,createdAt,modifiedAt,status]'`. It does
  not ask for `releaseVersion` or `amiType`.
- No script records `releaseVersion` or `amiType`. The step 2 values
  (`1.36.5-20261119`, `AL2023_ARM_64_STANDARD`) came from a manual read-only
  call recorded in `docs/evidence/p5-s2/b-c6-up.txt:21-26` ("== node groups:
  AMI release").
- `osImage`, `kernelVersion` and `containerRuntimeVersion` are recorded by
  `bootstrap-eks.sh:219` in the node record, and `loadgen-run.sh:306-308`
  writes `os_image` into the run metadata.
- The step 2 node record has them for each node, for example
  `docs/evidence/p5-s2/nodes-20261121T170645Z.txt:3-11`:

  ```
  == ip-10-40-29-48.ec2.internal
  role db  zone us-east-1b  instance type m6g.large  arch arm64
  nodeInfo kubelet v1.36.5-eks-9adbfea, OS image Amazon Linux 2023.12.20261118,
    kernel 6.18.62-127.179.amzn2023.aarch64, runtime containerd://2.3.7+unknown
  label eks.amazonaws.com/nodegroup=db-b
  label eks.amazonaws.com/nodegroup-image=ami-07a6267da22636833
  label eks.amazonaws.com/sourceLaunchTemplateId=lt-06df552afe61234a7
  ```

### B.3 Where the read would go

The natural place is the existing loop at `eks-up.sh:209-213`. Widen its
`--query` to
`'nodegroup.[nodegroupName,createdAt,modifiedAt,status,releaseVersion,amiType]'`
and add `releaseVersion=%s amiType=%s` to the awk format at `:212`.

That keeps it:
- inside the cold-start block (`:174-217`);
- after the Ready wait (`:158-169`);
- before storage (`:219`), as D221 orders it;
- in a file written with the cold start (`aws-times-up-*.txt`).

If the brief wants the release in `cold-start.txt` itself, `:198` is the line
to extend. It would need one more `describe-nodegroup` call before it, because
`:198` runs before the loop at `:209`. Nothing was added.

---

## C. Chaos Mesh: version, images, objects (Q2)

### C.1 Current stable release

| Source | Newest stable | Date | appVersion |
|---|---|---|---|
| `charts.chaos-mesh.org/index.yaml` (81,060 B) | **2.8.8** | created 2026-11-06T03:24:19Z | 2.8.8 |
| GitHub releases, highest non-prerelease version | **v2.8.8** | published 2026-11-06T02:58:33Z | |

- GitHub's newest release **by date** is the backport **v2.7.4**, published
  2026-11-17T03:43:45Z, prerelease=false. 2.7.4 is also in the index
  (`index.yaml:369`).
- The index digest for 2.8.8 is
  `35f3caded3d33428d0864eb6d6ece97a5d859a1c0a6e49020fb4d07dd3676bdf`.
- I downloaded `https://charts.chaos-mesh.org/chaos-mesh-2.8.8.tgz` (317,871 B)
  into a temporary directory. `sha256sum` gives the same value: **match**.
- **OCI: not found.** These anonymous manifest GETs for tag 2.8.8 all returned
  404: `ghcr.io/chaos-mesh/charts/chaos-mesh`, `ghcr.io/chaos-mesh/chaos-mesh-chart`
  and `ghcr.io/chaos-mesh/helm-charts/chaos-mesh`. The chart README has no
  `oci://`. The v2.8.8 GitHub release assets are an SBOM, `cosign.pub` and
  cosign `.sig` files for the four images; there is no chart asset.

### C.2 Images in the renders

`helm template` with the chart tarball, release `cm`, namespace `chaos-mesh`.

| Render | Images |
|---|---|
| Defaults | `ghcr.io/chaos-mesh/chaos-mesh:v2.8.8`, `ghcr.io/chaos-mesh/chaos-daemon:v2.8.8`, `ghcr.io/chaos-mesh/chaos-dashboard:v2.8.8`, `ghcr.io/chaos-mesh/chaos-coredns:v0.2.8` |
| Candidate | `ghcr.io/chaos-mesh/chaos-mesh:v2.8.8`, `ghcr.io/chaos-mesh/chaos-daemon:v2.8.8` |

- All four candidate keys are correct for 2.8.8 (`values.yaml`:
  `chaosDaemon.runtime`, `chaosDaemon.socketPath`, `dashboard.create`,
  `dnsServer.create`).
- The chart renders the daemon's socket as hostPath `/run/containerd` mounted
  at `/host-run`, with `--runtime-socket-path /host-run/containerd.sock`.
- Not an `image:` field, but in the controller's env: `POD_FAILURE_PAUSE_IMAGE
  = gcr.io/google-containers/pause:latest`. It is used only by
  `action: pod-failure`.

### C.3 Index digests (anonymous `ghcr.io` token, method of `p5-s2-context.md` G.4.3)

| Image | Index digest (body sha256 equals `docker-content-digest`) | Platforms |
|---|---|---|
| `ghcr.io/chaos-mesh/chaos-mesh:v2.8.8` | `sha256:8d0cbda45236a51f8c1b572dd9abce990a086f3267ecd767a55b93ea57eb1595` | linux/amd64, linux/arm64 |
| `ghcr.io/chaos-mesh/chaos-daemon:v2.8.8` | `sha256:adbc4fb417ff425a449e904de582acaf72a7add0b465ee1e0545f9be94564443` | linux/amd64, linux/arm64 |
| `ghcr.io/chaos-mesh/chaos-dashboard:v2.8.8` (defaults only) | `sha256:c03c58c8d5223caab9bb3abea93eaebd8dea1d65b35646f40be0651b31ce4ab9` | linux/amd64, linux/arm64 |
| `ghcr.io/chaos-mesh/chaos-coredns:v0.2.8` (defaults only) | `sha256:38bfdf5e37749a097873d226351013c34ba74174a8ddcfbe2871ec952af2d7b3` | linux/amd64, linux/arm64 |

All four are Docker manifest lists
(`application/vnd.docker.distribution.manifest.list.v2+json`).

**Pinning by digest.** The image helpers
(`templates/_helpers.tpl:141-143` and peers) print
`registry/repository:tag` with no digest key. Setting
`controllerManager.image.tag='v2.8.8@sha256:8d0c...'` and
`chaosDaemon.image.tag='v2.8.8@sha256:adbc...'` renders
`ghcr.io/chaos-mesh/chaos-mesh:v2.8.8@sha256:8d0c...`, a valid tag-plus-digest
reference (checked with `helm template`).

### C.4 Objects in the candidate render

| Kind | Name | Namespace |
|---|---|---|
| ServiceAccount | chaos-daemon, **chaos-dashboard**, chaos-controller-manager | chaos-mesh |
| Secret | chaos-mesh-webhook-certs, chaos-mesh-daemon-certs, chaos-mesh-daemon-client-certs, chaos-mesh-chaosd-client-certs | chaos-mesh |
| ClusterRole | cm-chaos-dashboard-cluster-level, cm-chaos-dashboard-target-namespace, cm-chaos-controller-manager-target-namespace, cm-chaos-controller-manager-cluster-level | - |
| ClusterRoleBinding | the same four names | - |
| Role, RoleBinding | cm-chaos-controller-manager-control-plane | chaos-mesh |
| Service | chaos-daemon, chaos-mesh-controller-manager | chaos-mesh |
| DaemonSet | chaos-daemon | chaos-mesh |
| Deployment | chaos-controller-manager | chaos-mesh |
| MutatingWebhookConfiguration | chaos-mesh-mutation | - |
| ValidatingWebhookConfiguration | chaos-mesh-validation, chaos-mesh-validation-auth | - |

The dashboard's ServiceAccount, ClusterRoles and bindings are rendered even
with `dashboard.create=false`.

**Services.** Both are ClusterIP with `clusterIP: None` (headless):
- `chaos-daemon`: grpc 31767, http 31766;
- `chaos-mesh-controller-manager`: webhook 443 -> targetPort `webhook`
  (container port **10250**), pprof 10081, http 10080.

No NodePort or LoadBalancer. The default render adds
`Service chaos-dashboard` of type **NodePort**; the candidate removes it.

**Webhooks.**
- `chaos-mesh-mutation`: 19 webhooks, one per CRD in `webhook.CRDS`,
  path `/mutate-chaos-mesh-org-v1alpha1-<kind>`, CREATE and UPDATE.
- `chaos-mesh-validation`: 19 webhooks, path `/validate-...`.
- `chaos-mesh-validation-auth`: `vauth.kb.io`, path `/validate-auth`, rules on
  apiGroup `chaos-mesh.org` only.

All of them:
- point to service `chaos-mesh-controller-manager` with no port in
  clientConfig, so 443;
- `failurePolicy: Fail` (value `webhook.FailurePolicy`);
- `timeoutSeconds: 5`;
- no namespaceSelector and no objectSelector.

They match only `chaos-mesh.org` resources, so they cannot block other
workloads.

**TLS.** The certificates are generated in the templates with Sprig `genCA`
and `genSignedCert`:
- CA "chaos-mesh-ca", 1825 days, `_certs.tpl:21, 38`; webhook cert `:59, 80`;
  daemon certs `:96-141`;
- chaosd CA `secrets-configuration.yaml:67-68`.

The caBundle is inlined into the webhook configurations (1680 chars). There is
**no `lookup`**, so every `helm template`, install or upgrade generates new
keys. No hook Job and no cert-manager unless `webhook.certManager.enabled`.

**Helm hooks and test pods:** none.

**ClusterRoles, verbs on `pods`:**
- `cm-chaos-controller-manager-target-namespace`: pods, configmaps, secrets:
  get, list, watch, **delete**, update, **patch**; pods: create; pods/log: get;
  events: patch, create, watch, list, get; `chaos-mesh.org` `*`: `*`.
- `cm-chaos-controller-manager-cluster-level`: nodes, persistentvolumes,
  persistentvolumeclaims, namespaces, services: get, list, watch;
  subjectaccessreviews: create.
- `cm-chaos-dashboard-target-namespace`: pods get, list, watch; events;
  `chaos-mesh.org` `*`. `cm-chaos-dashboard-cluster-level`: namespaces read,
  subjectaccessreviews create.
- Role `control-plane` in chaos-mesh: services, secrets read; endpointslices;
  **pods/exec create**; leases `*`; configmaps `*`.

With `clusterScoped: true` (default) the target-namespace roles are bound
cluster-wide.

**Workloads (candidate):**

| | chaos-controller-manager (Deployment) | chaos-daemon (DaemonSet) |
|---|---|---|
| replicas | 3 (`controllerManager.replicaCount`; forced to 1 only if leader election is off) | one per eligible node |
| securityContext | pod `{}`, container none | container `privileged: true`, capabilities add SYS_PTRACE (the `chaosDaemon.capabilities` list is used only when `privileged: false`) |
| hostPID / hostNetwork | no / no (`controllerManager.hostNetwork` false) | **hostPID: true** / no (`chaosDaemon.hostNetwork` false) |
| hostPath | none | `/run/containerd` (socket), `/sys` -> `/host-sys`, `/lib/modules` |
| resources | requests 25m / 256Mi, no limits (`controllerManager.resources`) | none (`chaosDaemon.resources: {}`) |
| nodeSelector, tolerations, affinity | from values: `controllerManager.nodeSelector`, `.tolerations`, `.affinity` (`controller-manager-deployment.yaml:214-223`), default empty | from values: `chaosDaemon.nodeSelector`, `.affinity`, `.tolerations` (`chaos-daemon-daemonset.yaml:206-215`), default empty |
| priorityClassName | from values, empty | from values, empty |

### C.5 Values keys

| Concern | Keys and chart defaults |
|---|---|
| Controller replicas and leader election | `controllerManager.replicaCount: 3`; `controllerManager.leaderElection.enabled: true`, `leaseDuration: 15s`, `renewDeadline: 10s`, `retryPeriod: 2s` (Lease `chaos-mesh/chaos-mesh`) |
| Which namespaces experiments may target | `clusterScoped: true`; `controllerManager.targetNamespace: chaos-mesh` (used only when `clusterScoped` is false); `controllerManager.enableFilterNamespace: false`. README: "If enabled, only pods in the namespace annotated with `"chaos-mesh.org/inject": "enabled"` could be injected" |
| Limit chaos-daemon to some nodes | `chaosDaemon.nodeSelector: {}`, `chaosDaemon.affinity: {}`, `chaosDaemon.tolerations: []` |
| Also relevant | `controllerManager.enabledControllers: ["*"]`, `enabledWebhooks: ["*"]`, `webhook.timeoutSeconds: 5`, `webhook.FailurePolicy: Fail`, `controllerManager.chaosdSecurityMode: true`, `enableProfiling: true` |

The chart ships `values.schema.json`; its top-level properties are bpfki,
chaosDaemon, chaosDlv, clusterScoped, controllerManager, customLabels,
dashboard, dnsServer, enableProfiling, extraObjects, fullnameOverride,
imagePullSecrets, images, nameOverride, prometheus, rbac, timezone, webhook.

A render with `replicaCount=1`, a nodeSelector and toleration for
`instruments`, and `chaosDaemon.nodeSelector={fyp.io/role: db}` gave exactly
those fields (checked).

### C.6 CRDs

- In `crds/`, not templates: **23 files, 3,106,472 bytes**.
- The three largest are workflownodes (1,327,368 B), schedules (861,939 B) and
  workflows (650,304 B).
- Helm 4 applied them server-side (Section D).

---

## D. Helm, CRDs and the schema download (Q3)

**Method** (as `p5-s2-context.md` S.3):
- `kubectl proxy --port 18201` against the sandbox;
- a stdlib Python forwarder on 127.0.0.1:18202. Unlike step 2's, it
  **streams** bodies, so watches pass through; it logs method, path, status
  and response bytes;
- helm used a kubeconfig whose only server is the forwarder;
- a fresh `HOME`, `HELM_*_HOME` and `KUBECACHEDIR` for every case.

Byte counts are response bodies only; request bodies (the CRDs and release
Secrets that helm uploads) are not counted.

**First attempt failed, my bug.**
- The forwarder sent a chunked body on a `304`, and helm failed at its
  second discovery (`malformed HTTP response "0"`), after it had already
  applied all 23 CRDs. No release record and no namespace were left.
- So **a failed install leaves the `crds/` CRDs behind** (helm never deletes
  `crds/`).
- I fixed the forwarder, deleted the 23 CRDs and reran.

### D.1 `helm install` with the candidate values and `--disable-openapi-validation`

`helm install chaos-mesh <tgz> -n chaos-mesh --create-namespace --set ...
--disable-openapi-validation`: rc 0, 4.9 s, **83 requests**. In order:

```
0.38 s  GET /version; GET secrets?labelSelector=name=chaos-mesh,owner=helm   (release lookup)
0.43 s  GET /api (7052 B), /apis (18189 B)
0.53-1.98 s  23 x PATCH /apis/apiextensions.k8s.io/v1/customresourcedefinitions/<name>
        ?fieldManager=helm&fieldValidation=Strict&force=false   201   (one every ~55 ms)
2.11 s  GET /version, /api (304), /apis (24328 B: the new group is now listed)
        -- no GET on any CRD, no wait on its Established condition: helm only
           refreshed discovery, 0.12 s after the last CRD --
2.83-3.82 s  21 x GET <each template object> 404
3.868 s GET /openapi/v3                       200     10,433 B   <-- OPENAPI
3.912 s GET /openapi/v3/api/v1?hash=...       200  1,591,581 B   <-- OPENAPI
3.946 s PATCH /api/v1/namespaces/chaos-mesh?fieldManager=helm...   201   (--create-namespace)
4.146 s POST  secrets (release v1)            201    613,369 B (response)
4.17-4.64 s 25 x PATCH <template objects>     201
4.831 s PUT   secrets/sh.helm.release.v1.chaos-mesh.v1   200   613,338 B
openapi: 2 requests, 1,602,014 bytes
```

**Extra case D.1b, the same with the namespace created first**
(`kubectl create ns chaos-mesh`, no `--create-namespace`): rc 0, 4.5 s, 80
requests, **0 `/openapi/` requests**. So the two `/openapi/` reads in D.1 come
from `--create-namespace`, which validates the Namespace object even when
`--disable-openapi-validation` is set. D.1b is the release the rest of the
pass used.

### D.2 The same with default validation

After `helm uninstall --wait`, deleting the 23 CRDs and the namespace: rc 0,
5.0 s, 87 requests.

```
GET /openapi/v3                                         10,433 B
GET /openapi/v3/api/v1                               1,591,581 B
GET /openapi/v3/apis/rbac.authorization.k8s.io/v1      304,280 B
GET /openapi/v3/apis/apps/v1                           711,332 B
GET /openapi/v3/apis/admissionregistration.k8s.io/v1   467,640 B
GET /openapi/v3   (again, before the namespace)         10,433 B
openapi: 6 requests, 3,095,699 bytes
```

The CRDs were PATCHed exactly as in D.1, with no `/openapi/v3/apis/apiextensions...`
read. So helm does not client-validate the `crds/` files with the schema; it
validates only the templates.

### D.3 `helm status` and `helm list -A`

- `helm status chaos-mesh -n chaos-mesh`: 30 requests, no `/openapi/`. It
  includes **one GET of the release Secret list: 613,499 B**, plus a GET of
  every resource and two pod lists.
- `helm status -o json`: the same 30.
- `helm list -A`: 2 requests, `/version` and `GET /api/v1/secrets?labelSelector=owner=helm`
  (**613,499 B** with only this release in the sandbox), no `/openapi/`.

The Chaos Mesh release Secret is about 600 KB because it carries the CRDs.
Every `helm status` (the `needs_install` check, `lib/helm-release.sh:22`) and
the bootstrap's final `helm list -A` (`bootstrap-eks.sh:235`) will fetch it
over the laptop link.

### D.4 One PodChaos with `eks_apply`'s flags

The flags are `lib/aws-lab.sh:206`. Fresh `KUBECACHEDIR`:

| Command | Requests | `/openapi/` |
|---|---|---|
| `kubectl apply --server-side --field-manager=fyp-eks --force-conflicts --validate=false -f pc.yaml` | GET /api, GET /apis (25,181 B), PATCH `/apis/chaos-mesh.org/v1alpha1/namespaces/default/podchaos/d4-noop` 201 | 0 |
| `kubectl delete -f pc.yaml` | GET, DELETE | 0 |
| `kubectl get podchaos -A` | GET `/apis/chaos-mesh.org/v1alpha1/podchaos` | 0 |

- The discovery cache has 26 files, 65,900 B, and includes
  `discovery/.../chaos-mesh.org/v1alpha1/serverresources.json`.
- Aggregated `/apis` grew from 18,189 B to 25,181 B with the new group.

**Webhook not ready.** With the controller scaled to 0, the same apply failed
in 0.13 s:

```
Error from server (InternalError): Internal error occurred: failed calling webhook
"mpodchaos.kb.io": failed to call webhook: Post "https://chaos-mesh-controller-manager.chaos-mesh.svc:443/
mutate-chaos-mesh-org-v1alpha1-podchaos?timeout=5s": dial tcp 10.96.251.253:443: connect: connection refused
```

### D.5 Answer

`--disable-openapi-validation` still removes every schema download when a
chart ships CRDs, **but only without `--create-namespace`**. With
`--create-namespace`, helm 4.2.2 reads `/openapi/v3` and `/openapi/v3/api/v1`
(1.6 MB) to validate the Namespace, even with the flag.

The flag does not change how CRDs are installed:
- the `crds/` files are server-side applied (`fieldManager=helm`,
  `fieldValidation=Strict`) before anything else, with or without the flag;
- they are never client-validated;
- helm does not wait on their Established condition, only refreshes
  discovery (0.12 s here);
- a failed install leaves them in place, and `uninstall` never removes them.

For the brief:
- create the namespace through `eks_apply` (as `create-secrets.sh` does for
  `data`), not `--create-namespace`;
- every PodChaos create or update is refused at once until a
  controller-manager pod serves the webhook. So wait for
  `rollout status deploy/chaos-controller-manager` before the first experiment
  (about 90 s in the sandbox, mostly image pulls);
- `eks_apply`'s 3 attempts would cover only a brief gap.

---

## E. Signals on a throwaway pod (H1)

### Setup

- StatefulSet `default/sig`, 1 replica, on `p5s3-sandbox-worker`.
- The pinned busybox `public.ecr.aws/docker/library/busybox@sha256:a7dbc319...`.
- `terminationGracePeriodSeconds: 30`.
- PID 1 is `sh` with traps on TERM and INT. Each signal appends
  `<signal> <date +%s> up=<uptime> uid=<pod uid>`, then
  `alive+1..5` once a second, then exits.
- The lines go to a hostPath `/var/log/sigtest/sig.log` on the node and to
  stdout.

Two deviations from the brief:
1. Busybox `date` has no `%N`, so each line carries `/proc/uptime`
   (10 ms resolution, the same kernel clock in every container). The node
   shell paired it with GNU `date +%s.%N` before and after each case.
2. After 07:15:45Z I could not `docker exec` into the kind node (see the note
   at the top). The node clock and file were read through privileged
   node-shell pods (`kube-system/ns-worker*`: busybox, `hostPID`, hostPath
   `/` at `/host`, `chroot /host`).

**The wall clock stepped during the cases.** wall-minus-uptime moved by +2.2 s
and +3.3 s within two minutes (WSL TimeSync, memory note "WSL clock drift"). So
all intervals below are on uptime, relative to the issue stamp.

### E.1 Results

| Case | Signals seen by the process | Life after the first signal | Same pod or new | New container running |
|---|---|---|---|---|
| 1. PodChaos `pod-kill`, `gracePeriod: 0` | TERM at +0.17 s | `alive+1` at +1.01 s after TERM, no `alive+2`: killed between +1.0 and +2.0 s after TERM | **New pod** (uid 808ff51c, was bf940417) | `start` at +0.75 s (**0.58 s after TERM, while the old container was alive**); Running at the next 0.5 s poll |
| 2. PodChaos `container-kill` | **none** (SIGKILL) | 0 | **Same pod**: restartCount 0->1, lastState.terminated exitCode **137**, reason Error, startedAt 07:19:59Z, finishedAt 07:21:01Z | `start` at **+0.91 s** |
| 3. `kubectl delete pod --grace-period=0 --force` | TERM at +0.13 s | `alive+1` at +1.01 s, no `alive+2` | **New pod** (uid 20dc3146) | `start` at +0.70 s (**0.57 s after TERM, old still alive**) |
| 4. API delete with `gracePeriodSeconds: 1` (`kubectl delete --grace-period=1`) | TERM at +0.16 s | `alive+1` at +1.01 s, no `alive+2` | New pod (uid d67b5ddb), created only after the old one ended (deletionTimestamp 07:22:55Z) | `start` at +3.19 s; Running at +3.55 s |

Overlap in cases 1 and 3:
- the new pod's first line came before the old container's `alive+1`
  (case 1: 5632.47 vs 5632.90 uptime; case 3: 5746.66 vs 5747.10);
- the old one was then killed at most 2 s after TERM.

So **for up to about 1.4 s two copies of the StatefulSet member ran at once.**
In case 4 there was no overlap.

### E.2 The code

- **Chaos Mesh pod-kill** deletes the pod through the API with the
  experiment's grace period. `controllers/chaosimpl/podchaos/podkill/impl.go:49-51`
  (v2.8.8):

  ```go
  err = impl.Delete(ctx, &pod, &client.DeleteOptions{
      GracePeriodSeconds: &podchaos.Spec.GracePeriod, // PeriodSeconds has to be set specifically
  })
  ```

  With 0, that is a forced delete: the API object goes at once, the
  StatefulSet controller creates a new pod with the same name, and the kubelet
  stops the old container on its own schedule.
- **Chaos Mesh container-kill** goes through `chaos-daemon`:
  - `controllers/chaosimpl/podchaos/containerkill/impl.go:51-56` calls
    `pbClient.ContainerKill(... ContainerAction_KILL ...)`;
  - `pkg/chaosdaemon/container.go:28-40` calls
    `s.crClient.ContainerKillByContainerID`;
  - `pkg/chaosdaemon/crclients/containerd/client.go:84-99` does
    `task.Kill(ctx, syscall.SIGKILL)`.
- **The kubelet** (v1.36.4, the sandbox's version):
  - `pkg/kubelet/kuberuntime/kuberuntime_manager.go:83-84`:

    ```go
    // A minimal shutdown window for avoiding unnecessary SIGKILLs
    minimumGracePeriodInSeconds = 2
    ```

  - `pkg/kubelet/kuberuntime/kuberuntime_container.go:905-908`, in
    `killContainer` (starts at `:862`):

    ```go
    // always give containers a minimal shutdown window to avoid unnecessary SIGKILLs
    if gracePeriod < minimumGracePeriodInSeconds {
        gracePeriod = minimumGracePeriodInSeconds
    }
    ```

Observation and code agree. Cases 1, 3 and 4 got TERM, then SIGKILL within
2 s. Case 2 got SIGKILL with no TERM.

---

## F. What a real Patroni does after a kill (H1 and H2)

### F.1 Setup

**Secrets.** `create-secrets.sh` ran with `KUBECONFIG` = the sandbox's own
kubeconfig (one context, `kind-p5s3-sandbox`, server
`https://127.0.0.1:43103`) and `FYP_TARGET` unset. Its check
(`create-secrets.sh:31-49`) only refuses an EKS server URL. It uses the
current context of whatever `KUBECONFIG` names, so with that file it could
not reach `fyp`. It accepted the sandbox unchanged:

```
Kubernetes context: kind-p5s3-sandbox
namespace/data created
secret/patroni-credentials created
```

**Install.** `helm install data-layer infra/charts/data-layer -n data -f values.yaml
-f values-local.yaml --disable-openapi-validation`. Images:
- `public.ecr.aws/i6w7o2q3/fyp/patroni:17-4.1.5-e9ed956@sha256:f72885b5...`
  (Patroni 4.1.5, PostgreSQL 17.11);
- etcd v3.6.14.

No other chart from `infra/charts/` was installed. The pods were Ready after
about 60 s:

```
patroni-0 Leader running TL1; patroni-1, patroni-2 Replica streaming TL1, lag 0
```

**Observers in every case (my scripts):**
- `etcdctl watch /service/fyp-pg/leader --prev-kv` (exec in `etcd-1`);
- `kubectl logs -f` on all three members;
- `/cluster` through the pod proxy once a second;
- a host wall/uptime pair every second.

Each line is stamped on receipt with host wall and uptime.

**Wall-clock steps landed inside F3, F4 and F5:**
- +0.29 and +2.38 s, 0.9 to 1.9 s after the freeze;
- +2.25 s, 1.0 to 1.3 s after the F4 kill;
- +2.44 s, 4 to 5 s after the F5 kill.

So those intervals are given on uptime.

Before each case I recorded:
- `patronictl list`;
- the leader key and its lease (`etcdctl get -w json`, `etcdctl lease timetolive`);
- `patronictl show-config` and REST `/config`.

C0 before F1:

```
leader key /service/fyp-pg/leader = patroni-0, lease 4aa7a20225284f03, version 1, mod_revision 12
lease 4aa7a20225284f03 granted with TTL(30s), remaining(28s)
```

The key's `version` stays 1: Patroni's etcd3 mode keeps the key and refreshes
the lease.

### F.2 Results

**F1, C0 (30/10/10), Chaos Mesh `pod-kill` `gracePeriod: 0` on leader `patroni-0`.**

Issue 07:26:40.813 (host wall; no step in this window). Relative times:

| t | Event | Source |
|---|---|---|
| +0.17 | controller `apply chaos` (07:26:40.984) | controller-manager log |
| +0.45 | old Postgres `received fast shutdown request` | old leader's log |
| +0.50 | old Postgres `database system is shut down` (shutdown checkpoint 0.03 s) | old leader's log |
| +0.94 | **new `patroni-0` container's first log line** (pod status: started 07:26:41Z) | new pod's log |
| +1.07 | new `patroni-0`: `WARNING: I am the leader but not owner of the lease` | new pod's log |
| +1.51 | **leader key DELETE** (value was `patroni-0`) | etcd watch |
| +1.62 | new `patroni-0`: `Lock owner: None; I am patroni-0` ... `starting as a secondary` | new pod's log |
| +1.71 | **leader key PUT `patroni-2`** | etcd watch |
| +1.76 | `patroni-2`: `promoted self to leader by acquiring session lock` | replica's log |
| +1.84 | `patroni-2`: `database system is ready to accept connections`; timeline 2 | replica's log |
| +2.0 | new `patroni-0` streaming from `patroni-2` on TL2 (`/cluster`) | poll |

- The key was **deleted by the old leader on SIGTERM**, not left to expire.
- In Patroni 4.1.5 `Ha.shutdown` (`patroni/ha.py:2404-2450`) stops Postgres.
  Its `_on_shutdown` callback does `time.sleep(1)  # give replicas some more
  time to catch up` and then `self.dcs.delete_leader(...)`. The DELETE came
  1.0 s after `database system is shut down`, which matches.
- The old container's Patroni lines after the Postgres shutdown were not
  captured. The forced delete removed the pod object, which ends
  `kubectl logs -f`, and the container's log was gone after the SIGKILL.
- A replica's lines over the window (`patroni-2`): `replication terminated by
  primary server` at +0.50; `Request failed to patroni-0: GET .../patroni`
  (the dying member) at +1.62; then promotion at +1.76.
- No `pg_rewind` and no reinit: the old leader shut down cleanly. Timeline
  1 -> 2. Leader afterwards: `patroni-2`.

**F2, C0, Chaos Mesh `container-kill` on leader `patroni-2`.** Issue 07:29:05.683.

| t | Event | Source |
|---|---|---|
| +0.22 | `chaos-daemon`: `Container Kill {"namespacedName": "data/f2-c0-ckill", ...}` (07:29:05.904) | daemon log |
| +0.26 | replicas: `could not receive data from WAL stream`, then `Connection refused` | replica logs |
| (1 s res.) | lastState.terminated exitCode 137, reason Error, finishedAt 07:29:05Z | pod status |
| +1.06 | **same pod's new container: first log line** (restartCount 0 -> 1) | log |
| +1.21 | `WARNING: I am the leader but not owner of the lease` (twice) | log |
| +1.31 | **leader key PUT `patroni-2`** (same value, new lease; **no DELETE**) | etcd watch |
| +1.37 | `doing crash recovery in a single user mode` (until +2.24) | log |
| +2.29 | **`starting as readonly because i had the session lock`** | log |
| +2.76 | **`promoted self to leader because I had the session lock`**; `selected new timeline ID: 3` | log |
| +2.82 | `database system is ready to accept connections` | log |
| +5.36 | replicas `restarted WAL streaming ... on timeline 3` | replica logs |

- The replicas never saw the key missing. Their only lines are WAL-stream
  errors, then `following a leader (patroni-2)`.
- Leader afterwards: **`patroni-2` again**. Timeline 2 -> 3. No `pg_rewind`
  or reinit.
- `/cluster` showed the replicas as `running` (not streaming) with lag
  16,777,048 B for about 10 s, until they switched to TL3. That lag is above
  the default `maximum_lag_on_failover` of 1 MiB.
- The mechanism, Patroni 4.1.5:
  - `Ha.has_lock` (`patroni/ha.py:404-408`) compares only the key's value with
    the member's name;
  - `Etcd3._update_leader` (`patroni/dcs/etcd3.py:1031-1053`) puts the key
    with the member's new lease when `compare VALUE == name`. A restarted
    member that finds its own name in the key therefore re-takes it under a
    new lease;
  - `ha.py:678-681` gives the "starting as readonly because i had the session
    lock" path; `ha.py:1846-1849` gives the promotion;
  - the warning is `etcd3.py:880-881`.

**F3, C0, freeze instead of kill** (F2 showed the old leader coming back).

Method:
- The sandbox uses cgroup v2 (`stat -fc %T /sys/fs/cgroup` = `cgroup2fs` on
  the node).
- From `kube-system/ns-worker3`: `echo 1 > .../kubelet-kubepods-burstable-pod<uid>.slice/cri-containerd-<cid>.scope/cgroup.freeze`
  (cgroup.events: frozen 1), on leader `patroni-2`'s container. After 45 s
  (`ttl` + 15), `echo 0`.
- A writer in `patroni-1` inserted one row every 0.2 s straight into
  `patroni-2`'s IP (`connect_timeout=1`, `statement_timeout=1000`).

Times are on uptime from the freeze:

| t | Event |
|---|---|
| -4.8 | the leader's last HA loop before the freeze (`no action. I am (patroni-2), the leader with the lock`, 07:31:29.593); last good insert id 58 at -0.1 |
| 0 to 45.2 | every insert: `timeout expired` (37 attempts) |
| **+25.36** | **leader key DELETE**: the lease expired, 30.2 s after the last keepalive |
| +27.45 | **key PUT `patroni-1`**; `patroni-1`: `Request failed to patroni-2: GET .../patroni` (the frozen member's REST, about 2 s of retries) then `promoted self to leader by acquiring session lock`, `selected new timeline ID: 4` |
| +45.17 | thaw (`cgroup.events` frozen 0) |
| thaw +0.015 | **insert id 59 committed on `patroni-2`** (`pg_is_in_recovery = f`, server time 07:32:24.562) |
| thaw +0.14 | `patroni-2`: `Lock owner: patroni-2; I am patroni-2` (stale view), `ERROR: failed to update leader lock`, `Demoting self (immediate-nolock)` |
| thaw +0.17 | `received immediate shutdown request` ... `database system is shut down` |
| thaw +1.2 to +2.5 | `starting after demotion in progress`; Postgres in standby; inserts get `cannot execute INSERT in a read-only transaction` |
| thaw +2.64 to +4.94 | `running pg_rewind from patroni-1` ... `pg_rewind exit code=0` (`servers diverged at WAL location 0/5030800 on timeline 3`) |
| thaw +6.5 | `following a leader (patroni-1)` |

Probes during the freeze: Liveness failed 4 times (threshold 6, so no
restart) and Readiness 5 times.

**The old leader's Postgres was primary from the new promotion until thaw +0.17 s:
17.7 s, all frozen except the last 0.17 s.** In that 0.17 s it accepted
**one acknowledged write (id 59) that `pg_rewind` then discarded**. After the
rewind, `select count(*), max(id) from fz` on `patroni-1` returned `58|58`.

**F4, C3 (20/1/3), `pod-kill` `gracePeriod: 0` on leader `patroni-1`.**

The same as F1:
- old Postgres fast shutdown at +0.26 (`shut down` +0.33);
- new `patroni-1` container's first line `I am the leader but not owner of
  the lease` at about +1.0;
- **key DELETE +1.33** (uptime), **PUT `patroni-2` +1.52**;
- `patroni-2` `promoted self to leader by acquiring session lock` about +1.57;
- timeline 4 -> 5;
- new `patroni-1` `starting as a secondary` and streaming;
- no rewind.

`ttl` played no part, as in F1.

**F5, C3, `container-kill` on leader `patroni-2`.** This was the container's
second kill within 10 minutes (the first was F2 at 07:29:05).

| t (uptime) | Event |
|---|---|
| +0.27 | `chaos-daemon` `Container Kill` (07:36:51.070) |
| 0 | Event `BackOff: Back-off restarting failed container patroni` (07:36:51Z); finishedAt 07:36:51Z, exit 137 |
| **+9.6** | new container's first line (`I am the leader but not owner of the lease`); restartCount 1 -> 2 |
| +9.81 | key PUT `patroni-2` (same value, new lease; no DELETE) |
| +10.7 | `starting as readonly because i had the session lock` |
| +11.09 | `promoted self to leader because I had the session lock`, timeline 5 -> 6 |
| +11.14 | ready to accept connections |

- The kubelet's crash back-off (10 s for this restart) delayed the restart.
- The C3 lease (`ttl` 20) had not expired, so the old leader **again
  reclaimed its own key**. No failover.

### F.3 Reset between cases

No reset was needed. After each case `patronictl list` showed one leader and
two replicas streaming on the new timeline, lag 0, before the next case.

Leaders: patroni-0 (TL1) -> patroni-2 (TL2) -> patroni-2 (TL3) -> patroni-1
(TL4) -> patroni-2 (TL5) -> patroni-2 (TL6). `patronictl history` records each
switch.

Between F3 and the C3 edit I stopped the writer. Its remote `sh -s` loop kept
running in `patroni-1` after the local `kubectl exec` was killed; I found it
by `/proc/*/cmdline` (PID 98, not PID 1) and killed it.

### F.4 H1 and H2

**H1: confirmed, with an exception that depends on the shutdown time.**
- Chaos Mesh `pod-kill` with `gracePeriod: 0` is a forced API delete. The
  kubelet sends SIGTERM and raises the grace period to its 2 s minimum.
- Patroni stopped Postgres in about 0.05 s, slept its fixed 1 s and deleted
  the leader key. A replica was leader 1.7 s after the issue, at C0 and C3
  alike. Lease expiry and `ttl` played no part.
- It would leave the key to expire only if the shutdown checkpoint plus the
  1 s sleep took more than 2 s, so that SIGKILL came first. That was not seen
  on this idle cluster; under load it is possible.
- Side effect: the StatefulSet started a new pod with the same name 0.5 to
  0.6 s after SIGTERM, while the old Patroni was still alive, on the same PVC.
  The new one saw its own name in the key with a foreign lease and waited
  until the old one deleted it.

**H2: confirmed.**
- `container-kill` (SIGKILL through containerd) restarted the same pod's
  container in about 1 s. Patroni found the key still holding its own name,
  re-took it under a new lease, logged "starting as readonly because i had the
  session lock", ran single-user crash recovery and promoted itself. No
  failover; the timeline still advanced.
- The outage was the restart plus crash recovery: 2.8 s at C0 on first kill,
  11.1 s at C3 on the second kill within 10 minutes (kubelet back-off 10 s).
- It **depends on the restart delay against the time left on the lease.**
  Back-off doubles (10, 20, 40 s ...) and resets after 10 minutes of running.
  So a third kill within 10 minutes at C3 (`ttl` 20) would probably let the
  lease expire and fail over. The outcome of a crash run would then depend on
  the history of earlier runs.

**Only the freeze exercised lease expiry.** The key expired 30.2 s after the
last keepalive. A replica led 2.1 s later, that time spent waiting on the
frozen member's REST API. The thawed old leader accepted one write before it
demoted itself, and the write was lost in the rewind.

---

## G. Sandbox, Patroni settings, clean-up

### G.1 The sandbox

**Before anything was created (15:07 +08):**

```
$ kind get clusters
fyp
$ free -m
Mem: total 15543  used 2510  free 11356  shared 38  buff/cache 1927  available 13032
$ docker stats --no-stream (fyp nodes)
fyp-control-plane 13.31% 574.2MiB / 15.18GiB
fyp-worker 1.65% 141.1MiB;  fyp-worker3 1.50% 146.3MiB;  fyp-worker2 1.48% 130.3MiB
```

That was 11 GiB free, so I went ahead. `fyp` was not stopped or paused.

**Templates.**
- `data-layer` uses `topologySpreadConstraints` on
  `topology.kubernetes.io/zone`, `maxSkew: 1`, `whenUnsatisfiable:
  DoNotSchedule`, for etcd (`etcd-statefulset.yaml:29-31`) and Patroni
  (`patroni-statefulset.yaml:41-43`).
- There is no anti-affinity and no nodeSelector.
- Three zone-labelled workers are needed.

**Created.**
- `kind create cluster --config <tmp>/kind.yaml --kubeconfig <tmp>/kubeconfig`,
  name `p5s3-sandbox`.
- One control plane and 3 workers labelled `topology.kubernetes.io/zone`
  `sb-1a/1b/1c`, on `fyp`'s node image
  `kindest/node:v1.36.4@sha256:099e0493...`.
- `~/.kube/config` md5 was identical before and after
  (`a04a1bea1d1777c66b96e4ff743e0fc8`).

**Runtime.**
- Inside `p5s3-sandbox-worker`: `/run/containerd/containerd.sock` exists
  (`srw-rw---- root root`), `containerd v2.3.4`, `/sys/fs/cgroup` is
  `cgroup2fs`.
- **The path matches** the candidate `chaosDaemon.socketPath` and EKS's
  containerd default.
- Chaos Mesh was installed with the candidate values (D.1, then D.1b). It was
  Ready after about 90 s: 3 controller-manager pods, one per worker, and 3
  daemons.

**The Docker Desktop event (07:15:45Z).**
- `ps` shows `/mnt/wsl/docker-desktop/docker-desktop-user-distro proxy
  --distro-name Ubuntu ...` started 15:15:45 +08, with
  `/run/docker-desktop-proxy.pid`. `/run/docker.sock` was recreated at 15:15.
- `docker info` now reports `name=docker-desktop`, `os=Docker Desktop`.
- The native `dockerd` (pid 273, started 13:46, `-H fd://`, socket-activated by
  `docker.socket` on `/run/docker.sock`) is still running. It holds the
  sandbox (API `127.0.0.1:43103`, still answering) and a `fyp` whose API is on
  `127.0.0.1:37047`.
- Docker Desktop's engine has its own `fyp-*` containers. They all started at
  07:15:35Z (restart policy), with the API on `127.0.0.1:37191`.
  **`~/.kube/config` points `kind-fyp` at `https://127.0.0.1:37191`**, which
  is Docker Desktop's copy.
- I can't tell which `fyp` the user means for the meeting 2 reruns. I touched
  neither.
- From then on `kind get clusters` and `docker` see only Docker Desktop's
  engine. `sudo` needs a password, so I could not reach the native engine.

### G.2 Patroni settings

1. **Running `patronictl`.**
   - The image sets `PATRONICTL_CONFIG_FILE=/etc/patroni/patroni.yml`
     (`patroni-statefulset.yaml:84-85`) and
     `PATRONI_CONFIG=/etc/patroni/patroni.yml`; the binary is
     `/opt/patroni/bin/patronictl`.
   - The etcd hosts come from `PATRONI_ETCD3_HOSTS` (etcd-0..2.etcd.data.svc:2379).
   - Command: `kubectl -n data exec patroni-0 -- patronictl list` (add
     `-c patroni` to be explicit). The image has `sh`, `psql` and GNU `date`.
   - The etcd image has `etcdctl` 3.6.14 but **no shell**:
     `kubectl -n data exec etcd-1 -- etcdctl ...`.
2. **`show-config` as bootstrapped:**

   ```
   postgresql:
     parameters: {hot_standby: 'on', max_replication_slots: 10, max_wal_senders: 10, wal_keep_size: 128MB, wal_level: replica}
     use_pg_rewind: true
     use_slots: true
   ```

   - **`ttl`, `loop_wait`, `retry_timeout` and `maximum_lag_on_failover` are
     absent** from the DCS. Patroni applies its built-in defaults
     `'ttl': 30, 'loop_wait': 10, 'retry_timeout': 10` (`patroni/config.py:89-90`).
   - The values come from `files/patroni.yaml:36-46` (`bootstrap.dcs`, with the
     comment at `:37-38`: "ttl, loop_wait and retry_timeout are deliberately
     left at Patroni's defaults").
   - `bootstrap.dcs` is written to etcd once at initdb (`:13-15`), and the
     lease was `TTL(30s)` (F.1). So **every fresh install starts at C0**, and
     step 3 must apply its candidate after each bootstrap.
3. **`patronictl edit-config --help`:**

   ```
   Usage: patronictl edit-config [OPTIONS] [CLUSTER_NAME]
     Edit cluster configuration
   Options:
     --group INTEGER  Citus group
     -q, --quiet      Do not show changes
     -s, --set TEXT   Set specific configuration value. Can be specified multiple times
     -p, --pg TEXT    Set specific PostgreSQL parameter value. Shorthand for -s postgresql.parameters. ...
     --apply TEXT     Apply configuration from file. Use - for stdin.
     --replace TEXT   Apply configuration from file, replacing existing configuration. Use - for stdin.
     --force          Do not ask for confirmation at any point
     --help           Show this message and exit.
   ```

   The non-interactive C3 command:

   ```
   kubectl -n data exec patroni-0 -- patronictl edit-config --force -s ttl=20 -s loop_wait=1 -s retry_timeout=3
   ```

   It printed a diff (`+loop_wait: 1`, `+retry_timeout: 3`, `+ttl: 20`) and
   `Configuration changed`, and returned in 0.59 s. Afterwards `show-config`
   lists `loop_wait: 1`, `retry_timeout: 3` and `ttl: 20` beside the
   `postgresql` block. The etcd key `/service/fyp-pg/config` =
   `{..., "ttl":20, "loop_wait":1, "retry_timeout":3}`.
   - Patroni enforces `loop_wait + 2*retry_timeout <= ttl` and silently
     adjusts otherwise (`config.py:300-321`, a warning log line). C0 (10+20=30)
     and C3 (1+6=7) both satisfy it.
4. **No restart is needed.**
   - At INFO level there is no "ttl changed" line. Each member logged `No
     PostgreSQL configuration items changed, nothing to reload.` 2 to 8 ms
     after the edit returned (07:34:23.990 / .995 / .991).
   - The HA loop went from every 10 s to every 1 s at once (`no action` at
     23.988, 24.106, 25.536 on patroni-0; the same on the others).
   - The leader logged `WARNING: I am the leader but not owner of the lease`
     and `ERROR: Error while sending keepalive: Setting timeout is not
     supported on NullWatchdog` (harmless, no watchdog) while it re-created its
     lease. The new lease shows `granted with TTL(20s)`.
   - `restartCount` did not change. Visible effect within about 0.1 s on every
     member.
5. **`db-reset.sh` does not touch the DCS.** `grep -n -i 'patronictl|edit-config|show-config|/config|ttl|loop_wait|dcs|8008|etcd'`
   on `infra/scripts/db-reset.sh` and the CronJob template finds nothing.
   - The Job runs the wallet image's `db-reset` entry point
     (`wallet/templates/db-reset-cronjob.yaml:66`) against
     `WALLET_INIT_HOST`/`PORT`.
   - Its code is outside this repository; its env gives it no DCS address.
6. **`maximum_lag_on_failover`** is not in `show-config` (neither as
   bootstrapped nor after C3). Patroni's default applies, 1,048,576 bytes.
   This is from Patroni's documented default, not read from the 4.1.5 source
   in this pass.

### G.3 Clean-up

Done:
- the proxy (`kubectl proxy` on 18201) and the forwarder (18202);
- all my background `kubectl logs -f`/`watch` streams (two had outlived their
  cases; killed by PID);
- the writer loop in `patroni-1`;
- the scratch directories under the session scratchpad: the chart tarball and
  extract, the renders, helm/kube caches, the sandbox kubeconfig copy, logs.
  Evidence excerpts were copied into this report first.

**Not done: `kind delete cluster --name p5s3-sandbox`.** `kind` now talks to
Docker Desktop's engine, which does not have the sandbox:

```
$ kind get nodes --name p5s3-sandbox
No kind nodes found for cluster "p5s3-sandbox".
$ kind get clusters        # Docker Desktop's engine
fyp
```

`kind get clusters` shows `fyp`, the same list as before, but only because
the native engine is hidden. **The sandbox is still running in the native
`dockerd`** (4 containers, Chaos Mesh, data-layer, about 4 to 5 GB of the WSL
VM's memory).

To delete it, the user must reach the native engine. One way:
1. quit Docker Desktop (or turn off its WSL integration for this distro);
2. `sudo systemctl restart docker.socket` to recreate `/run/docker.sock`. This
   may restart `docker.service` and with it the native containers, including
   the native `fyp`;
3. `kind delete cluster --name p5s3-sandbox`.

The sandbox kubeconfig I used is deleted, but `kind` can regenerate it. I
did not take these steps because they change the user's Docker set-up and may
restart a `fyp`.

---

## H. The crash mode in the run scripts (Q4)

### H.1 Mode, schedule, issue time

| What | Where |
|---|---|
| Mode | positional argument: `loadgen-run.sh steady\|switchover [SECONDS]`, `loadgen-run.sh:109-114` (`steady` default 600 s, `switchover` default 300 s); `--finish` re-reads it from the evidence file, `:99-108` |
| Guard | `:117-119`: a switchover run must last longer than `SWITCHOVER_AFTER_S` |
| Schedule | `SWITCHOVER_AFTER_S=120` (`:86`); `sleep` then `switchover.sh` at `:367-377` (output to `${EV}.switchover.txt`, exit code in `SIDE_RC`) |
| Issue stamp | `switchover.sh:117-144`: the runner container prints `cluster_wall_ns_before=$(date +%s%N)`, runs patronictl, prints `cluster_wall_ns_after=`; the host prints `host_wall_ns_issue=` (`:135-138`), `exec_pod=`, `exec_node=` (`:115-116`) |
| Conversion to `t_s` (D224) | `loadgen-run.sh:544-630`, an inline Python block: it parses those keys from `${EV}.switchover.txt` (`:564-568`), takes the median `sent_at - sent_mono_ns` of acks rows within 1 s of the stamp (5 s if fewer than 10), subtracts `schedule_start_mono_ns`, and prints the start-anchor cross-check |
| Scenario label | `loadgen start ... --scenario "${MODE}"` at `:354-355` |

**The loadgen program accepts only two scenarios:**
- `infra/loadgen/loadgen/cli.py:145`: `choices=["steady", "switchover"]`;
- `server.py:44` and `run.py:65`: `Literal["steady", "switchover"]`.

A `crash` mode passed through `--scenario` would be refused unless the
loadgen image is rebuilt and repinned. The alternative is to run crash runs
under scenario `switchover` and record the real mode elsewhere (meta).

### H.2 Verdicts

| Verdict | Where | Switchover-specific? | Would a crash use it unchanged? |
|---|---|---|---|
| exit check 1 (rate and lag, from `loadgen report`) | `:683-686`, criteria `report.py:29-41` | steady only | not used for a fault run |
| exit check 2 (acked, non-ack, acked again; `switchover.sh` exit 0; pods unchanged) | `:687-706` | **yes**: needs `SIDE_RC` from `switchover.sh` | the shape (before > 0, non-ack > 0, after > 0) applies; `SIDE_RC` would come from the crash issuer |
| exit check 3 (copy and rows, `end_reason completed`) | `:707` | no | yes |
| exit check 4 (`routing-check.sh steady`) | `:708-712` | steady only | no |
| exit check 5 (clockwatch) | `:713-718` | no | yes |
| services' pods unchanged | `:651-654`, `:719-720` | no | yes; a Patroni kill does not touch wallet pods |
| step 7: services served requests | `:769-777` | no | yes |
| step 7: money conserved | `:779-784` | no | yes; a lost transfer keeps the sum |
| step 7: transfer rows match acks, bound `[acked, acked + maybe]` | `:786-805` | no | yes. **A lost acknowledged write (F3) makes it FAIL** (rows < acked), as it should |
| step 7: failures explained | `:807-836` | **yes** in practice: needs at least one transfer 503 and puts every timeout and conn_error within +/-10 s of the 503s (`WINDOW_MARGIN_NS`, `:736`); allowed: transfer 500/503, read 503 | a crash with a longer outage, or one seen as timeouts rather than 503s, may fail it |
| step 7: recovered (last 60 s all ack) | `:838-844` | gated on `mode == "switchover"` (`:807`) | yes if the run is long enough after the fault |

### H.3 A 10-minute steady run

- **Yes**, and it already is one: `steady` defaults to 600 s (`:111`).
- `d50b` was `steady 600` (manifest `workload`: `seconds 600, slots 30000`).
  **The brief's "12,024,486 bytes for 5 minutes" is a 10-minute figure.**
- The length comes only from `SECONDS`. 30,000 rows = 600 s x 50/s, not a
  constant: exit check 1 compares rows with the manifest's slots
  (`report.py:35`).
- The copy-out is per file, chunked (`:68-74`), with no size assumption.
- `END_MARGIN_S=120` (`:94`) and `LAST_S=60` (`:737`) are fixed, not tied to
  5 minutes.
- `routing-check.sh steady SECONDS` gets the same length (`:363`).
- Nothing assumes 300 s, except the switchover default and
  `SWITCHOVER_AFTER_S=120`.

### H.4 Stability evidence for a steady run

**Patroni timeline unchanged:**
- `pre-run-gate.sh:133, 159-160` checks members against the leader's
  timeline before the run;
- `gate-snapshot.sh` pre and post (`loadgen-run.sh:647`) record `patronictl
  list` and `/cluster` with TL, but **nothing compares pre with post**;
- Prometheus has `max(patroni_postgres_timeline)` (panel 2) and
  `patroni_primary` (panels 1, 4), exported by `prom-export.sh` as
  `panel02-A-postgresql-timeline.json` and `panel04-...json`;
- the run meta records the Patroni leader's node.

So: **recorded, not judged.**

**HAProxy shows no state change:** judged. `routing-check.sh steady SECONDS`
(header `:16-27`) passes only when `lastchg >= SECONDS` and `chkdown`,
`status` and `wretr` are unchanged on the same HAProxy pod. Its exit code is
exit check 4 (`loadgen-run.sh:708-712`). `up{job="haproxy"}` (panel 12) is
recorded too.

### H.5 Can a row tell which member committed it?

No. An `acks.jsonl` row has exactly these fields: `run_id`, `seq`, `op`,
`request_id`, `scheduled_mono_ns`, `sent_mono_ns`, `done_mono_ns`,
`scheduled_at`, `sent_at`, `done_at`, `in_flight`, `outcome`, `http_status`,
`error_code`. There is no server address, timeline or service field.

Ways to tell a new leader's acks from the old one's:
1. **Time order against a cluster event.** Any ack sent after the old
   leader's Postgres stopped accepting writes must come from the new leader:
   - pod-kill: the fast shutdown completed about +0.5 s after the issue (F1, F4);
   - container-kill: at the SIGKILL;
   - freeze: not safe, since the old leader committed a write after the thaw
     (F3).

   The first ack with `sent_mono_ns` after that event's `t_s` is the first
   new-leader ack. This needs that event on `t_s` (H.6, H.7).
2. **The transfer-503 window.** As in step 2, the first transfer ack after
   the last 503 (`first_ack_after_last_non_ack`, `report.py:113-129`). It
   assumes the outage shows as 503s and nothing old-leader is acked inside
   it.
3. **Database side.** The new leader's timeline switch LSN is in
   `patronictl history`. Without `track_commit_timestamp` or an LSN per row
   (the wallet schema is in another repository), rows cannot be mapped to
   LSNs. This would need an application change.

### H.6 In-cluster sources for the kill time (from the sandbox)

| Source | Where read | Resolution | Offset from the kill seen in the sandbox |
|---|---|---|---|
| PodChaos `status.experiment.containerRecords[].events[].timestamp` | `kubectl get podchaos -o json` | **1 s** (`2026-11-22T07:36:51Z`) | truncated second |
| Kubernetes Events (`Applied`, `Killing`, `BackOff`) | `kubectl get events` | **1 s** (`lastTimestamp`; `eventTime` is nil) | truncated second |
| controller-manager log `records/controller.go:152 apply chaos` | `kubectl logs` of the Lease holder | **1 ms** | pod-kill: +0.17 s after the host issue (07:26:40.984 vs 40.813); SIGTERM effects (Postgres fast shutdown) 0.28 s later |
| `chaos-daemon` log `chaosdaemon/server.go:187 Container Kill` | `kubectl logs` of the daemon on the target node | **1 ms** | +0.22 s (F2) and +0.27 s (F5) after the host issue; the SIGKILL follows the log line (replicas saw the stream close 0.04 s later in F2) |
| `containerStatuses[].lastState.terminated.finishedAt` | pod status | **1 s** | `07:29:05Z` for a kill at 05.90 |
| `metadata.deletionTimestamp` | pod status, graceful delete only | 1 s; not seen for forced deletes (the object is gone at once); in E case 4 `07:22:55Z` | truncated second |
| replicas' Patroni logs (`replication terminated by primary server`, `Connection refused`) | `kubectl logs` | 1 ms | +0.04 s after the daemon's line (F2); for pod-kill they mark the Postgres shutdown (+0.5 s), not the kill |
| a stamp from whatever issues the kill, D224 pattern | the issuer's output | 1 ns | see below |

**`kubectl exec` into a Patroni container.**
- `kill -KILL 1` from inside returns 0 and is ignored. Tested on replica
  `patroni-0`: PID 1 (`/opt/patroni/bin/python3 /opt/patroni/bin/patroni
  /etc/patroni/patroni.yml`) still running 3 s later, restartCount still 0.
  The kernel does not deliver SIGKILL from inside a PID namespace to its init.
- `kill -TERM 1` would be handled by Patroni: a graceful shutdown that
  releases the key, then a container restart. Not a crash.
- Killing the postmaster with SIGKILL would leave Patroni alive to restart
  Postgres as leader. Not tested.

**`kubectl exec` into `chaos-daemon`** (privileged, `hostPID: true`, Debian
12) can do it:
- it has `date +%s%N`, `kill`, `pgrep`, `ps` and `nsenter`, and sees the
  node's Patroni processes;
- **each Patroni container shows two `patroni` processes** (Patroni as PID 1
  forks a child), so the issuer must pick the container's PID 1 (the parent);
- `date +%s%N; kill -KILL <pid>` would give a real SIGKILL with an in-cluster
  nanosecond stamp from the node's clock. Not executed in this pass.

### H.7 Placing a crash time on `t_s`

- The switchover's stamp is the runner container's wall clock. On EKS that
  is a chrony-synced node clock, error bound below 1 us (`p5-s2-b.md:126`).
- `loadgen-run.sh:556-628` places any `cluster_wall_ns_before=<ns>` line found
  in `${EV}.switchover.txt` through loadgen-0's own wall-minus-monotonic
  offset near that stamp.
- **A crash time from any EKS node clock goes through the same conversion
  unchanged**, if it is written as a nanosecond wall stamp under that key or
  the block is pointed at another file or key. Examples: a `chaos-daemon`
  exec stamp, or a millisecond daemon or controller log time converted to ns.
- One-second sources (status, events, `finishedAt`) would carry up to 1 s of
  truncation.

---

## I. EKS-specific checks for Chaos Mesh

### I.1 Webhook reachability

- `infra/terraform/cluster/main.tf:121-125` (comment on the launch template):
  "No image_id (ami_type picks the AMI), **no security groups (EKS then
  attaches its cluster security group, which lets the control plane reach pod
  ports)**, no network interfaces, no key pair."
- `aws_launch_template.node` (`:126-163`) has no `vpc_security_group_ids` and
  no `network_interfaces`. The saved state agrees:
  `state-cluster-20261121T170002Z.json` has launch template
  `vpc_security_group_ids: None`, `network_interfaces: []`.
- `aws_eks_cluster.this.vpc_config` (`:72-78`) sets no `security_group_ids`
  (state: `None`). The cluster security group is EKS-created
  (`cluster_security_group_id` `sg-05da172248f978487` in that state; output
  `outputs.tf:13-14`).
- No security group or rule is defined in `infra/terraform/cluster/` or
  `infra/terraform/network/` (grep: none).
- So the nodes get **only the EKS cluster security group**. Its rules are
  AWS's defaults and are not in Terraform or in any evidence file. I could not
  read them without a credentialed call. AWS's documented default for this
  group is all traffic inbound from itself.
- **The webhook port** is Service 443 -> pod port 10250 (C.4). The control
  plane calls the pod IP on 10250 (VPC CNI gives pods VPC addresses).
- **Indirect evidence the path is open:** in step 2 the API server proxied to
  pod ports 8008 (Patroni) and 8404 (HAProxy) on these nodes
  (`bootstrap-eks.sh` `/cluster` poll; `routing-check.sh`), the same
  control-plane-to-pod path. Facts only; not tested for 10250.

### I.2 The container runtime on the step 2 nodes

- `containerd://2.3.7+unknown` on all five nodes
  (`nodes-20261121T170645Z.txt:6, 27, 48, 69, 90`), Amazon Linux
  2023.12.20261118, kernel 6.18.62.
- **Nothing is recorded about the cgroup version** on AL2023.

### I.3 Placement

The figures are the per-node requests from `p5-s2-b.md:65-73` (allocatable
1930m CPU, 7225412Ki, about 7056Mi).

- **controller-manager:** any node. By default it has no tolerations, so on
  EKS it can land only on the untainted `db` nodes. Keys:
  `controllerManager.nodeSelector`, `.tolerations`, `.affinity`,
  `.replicaCount`.
- **chaos-daemon:** needed only for `container-kill` and on the nodes running
  Patroni (the untainted `db` nodes). With no tolerations it already avoids
  the tainted `instruments` and `workload` nodes. Keys:
  `chaosDaemon.nodeSelector` (`fyp.io/role: db`), `.tolerations`,
  `.affinity`. It has no resource requests.

| Option | Adds to |
|---|---|
| controller-manager x3 on `instruments` (nodeSelector + toleration) | instruments: 500m -> 575m (30%), 640Mi -> 1408Mi (20%) |
| controller-manager x1 on `instruments` | instruments: 525m (27%), 896Mi (13%) |
| controller-manager x3 by default (lands on `db-a/b/c`) | each db node +25m, +256Mi: db-a 425m / 710Mi, db-c 325m / 640Mi |
| chaos-daemon on `db` only | 0 requests; privileged, hostPID |

The memory limits for the db nodes in `p5-s2-b.md` (1706Mi / 1536Mi) are
unaffected, since neither pod sets limits.

`check-eks-values.sh` covers the five project charts only. Its rule "exactly
nodeSelector {fyp.io/role: <role>} and the one toleration" would not fit a
db-only DaemonSet (nodeSelector, no toleration) if Chaos Mesh were added to
it.

### I.4 Registries

- Every candidate image is on **`ghcr.io`**: chaos-mesh, chaos-daemon (and
  chaos-dashboard and chaos-coredns in the defaults). **None is on Docker
  Hub.**
- The only other reference is the pod-failure pause image
  `gcr.io/google-containers/pause:latest`, unused by pod-kill and
  container-kill.
- The existing values files pin third-party images by a separate `digest` key
  with the tag kept in `values.yaml`. The templates render
  `repository:tag@digest`, for example `data-layer/_helpers.tpl` "repo:tag@sha256:...
  keeps the tag readable; the digest decides what is pulled". See
  `data-layer/values-eks.yaml:18-25` and `db-routing/values-eks.yaml:14-20`.
  So: **tag plus digest**.
- The Chaos Mesh chart has no digest key; the tag field can carry
  `v2.8.8@sha256:...` (C.3).

---

## J. Long reads (item 97)

Threshold: more than about 17 s or more than about 80 KB in one stream from
the laptop to EKS.

| Read | Size and time estimate | Covered today? |
|---|---|---|
| `acks.jsonl` of a 10-minute steady run | d50b *is* the 10-minute figure: 12,024,486 B (1,844,504 gzipped, 57 chunks), fetched in **73.8 s** | yes, chunked gzip copy-out (correction 14, D231) |
| `acks.jsonl` of a 300 s crash run | about 6.0 MB (0e96: 6,009,655 B), **38.7 s** | yes, the same |
| `kubectl logs` of Patroni members for evidence (non-follow) | C3 `loop_wait` 1 gives one `no action` line (about 110 B) per second per member: about 66 KB per 10 minutes, plus Postgres lines; from container start it exceeds 80 KB | plain GET, but untested over the link; **new**: window with `--since-time` per run, or chunk |
| `kubectl logs -f` on the old leader across a kill (to catch its last lines; F1 shows the forced delete ends the stream and the log is gone) | long-lived stream | **new**: exec and stream reads were cut at about 17 s; needs an in-cluster recorder or reliance on replicas' logs and etcd history |
| etcd leader-key watch | long-lived exec | **new**. Alternative: a short `etcdctl watch --rev=<start rev> /service/fyp-pg/leader` after the run replays the history (retention 1 h periodic compaction, `data-layer/values.yaml:13-17`), or `etcdctl get -w json` for `mod_revision` |
| `patronictl list`, `history`, `show-config`, `edit-config` | under 5 KB; about 3 to 6 s per exec (2.9 s exec overhead, `p5-s2-b.md:139-140`) | yes, short exec; wrap in `timeout 20` like the polls |
| Chaos Mesh controller-manager log | about 20 lines (300 to 1000 B) per experiment plus webhook lines; grows over a session | **new**: `--since-time`, from the Lease holder only |
| `chaos-daemon` log | small (one line per kill) | short GET |
| PodChaos status and events | under 10 KB | yes |
| `prom-export.sh` over a longer window (one per candidate, about 55 min, step 5 s) | about 660 points per series x about 50 series; several hundred KB to about 2 MB | yes: port-forward with restart and retry, pod-proxy GET fallback (correction 15) |
| Grafana port-forward for screenshots | long-lived | held in step 2 (port-forward loop) |
| `helm install chaos-mesh` | uploads 23 CRDs (3.1 MB YAML as JSON) and the 613 KB release Secret twice (POST and PUT) | **new risk**: upload direction untested over the link |
| `helm status chaos-mesh` (in `needs_install`), final `helm list -A` | GET of a 613 KB Secret, plus about 1 MB for the other five releases | plain GETs (1.6 MB in 8.2 s, `p5-s2-b.md:196`); probably fine, untested |
| node record (`describe nodes`) | 54.7 s in step 2 (`p5-s2-b.md:237-238`) | existing, slow but completes |

---

## K. Session time

From step 2:
- `eks-up.sh`: cold start 902.0 s apply-to-Ready; plan-to-Ready 924.6 s; the
  brief allowed about 18 min with storage;
- bootstrap 383.6 s; destroy 488.0 s;
- steady 600 s run, end to end: pre-run 143 s (17:31:20.7 -> 17:33:43.6:
  reset Job 5.8 s, gate 5.2 s, snapshot, baselines, meta), run 600 s + drain,
  copy 73.8 s, after-copy work about 154 s. **About 976 s (16.3 min).**
- switchover 300 s run, end to end: 18:08:07.6 -> 18:18:58 = **650 s
  (10.8 min)**: pre 152 s, run and drain 305 s, copy 38.7 s, after-copy about
  154 s.

A crash run of 300 s costs the same as a switchover run, about 650 s. Add
`patroni-config.sh` (one `edit-config` exec plus a check, about 30 s) and one
`prom-export.sh` per candidate (about 120 s, an estimate).

```
one candidate = 976 + 3 x 650 + 30 + 120 = 3076 s = 51.3 min
```

One session with two candidates:

| Item | Minutes |
|---|---|
| `eks-up.sh` (incl. storage) | 18.0 |
| bootstrap 383.6 s | 6.4 |
| Chaos Mesh install and rollout (sandbox: 4.5 s helm + about 90 s rollout; EKS upload path unknown) | 3.0 (estimate) |
| clock checks before and after | 2.0 |
| two candidates | 102.6 |
| Grafana switchover-window screenshots (first session only) | 5.0 if taken during a crash run's window; **+10.8 more** if a real switchover run is needed for them |
| `eks-down.sh` 488 s + leftovers check | 9.1 |
| **Total** | **146.1 min** (156.9 with a dedicated switchover run) |

Rules:
- **25-minute destroy rule:** `eks-down.sh` must start with at least 25 min
  left. Everything before it is 146.1 - 9.1 = 137.0 min, so the session needs
  at least 137.0 + 25 = **162 min** (172.8 with the extra switchover run).
- **60-minute start rule:** met at session start.
- **Two sessions** (C0 + C1, then C2 + C3): about 146 + 141 = 287 min of
  sessions; the second has no screenshots.

**`LearnerLabLimits.txt` has no session length.**
- It is not in the repository. Two identical copies (md5 `94a6ad22...`) are
  on the user's D: drive (`/mnt/d/NASCloud/DevAppCloud/Assignment/` and
  `/mnt/d/Projects/PadiWatch/docs/specs/`).
- `grep -i 'session|hour|timer'` finds only instance stop and start
  behaviour.
- It gives EC2 limits: at most 9 concurrent instances, 32 vCPU, sizes up to
  `large`. Five `m6g.large` (10 vCPU) is within them.
- Step 2's brief asked for "at least 2.5 hours on the timer" (150 min,
  `CC_Brief_P5_S2_Stack.md:215`).
- **162 min is above 150.** If the lab session is 4 hours (the usual Learner
  Lab setting, but not recorded in this repository), two candidates fit with
  about 78 min to spare. A third candidate (213.4 min, needing 229.3 min)
  would leave about 11 min.

---

## L. Anything else

1. **Docker Desktop and two `fyp` clusters** (G.1, G.3). Whoever runs kind
   next gets Docker Desktop's engine and its `fyp` copy (API 37191, which
   `~/.kube/config` points at). The native `fyp` (37047) and the sandbox sit
   in the native engine, unreachable without root. This also matters for
   `loadgen-run.sh`'s kind default (`kind get kubeconfig --name fyp`, `:149-153`).
2. **`--create-namespace` defeats `--disable-openapi-validation`** (D.1 vs
   D.1b): 1.6 MB of schema per install.
3. **Chaos Mesh regenerates its CA and certificates on every render.** There
   is no `lookup`. Any `helm upgrade` rotates the webhook and daemon
   certificates, and two `helm template` runs never match.
4. **A crash's outcome depends on run history.** Kubelet back-off: the first
   restart is immediate (about 1 s); within 10 minutes of the last restart it
   was 10 s (F5) and doubles after that. Across three crash runs per
   candidate the restart delay can cross `ttl`, and the run changes from
   "the old leader reclaims" to "lease expiry and failover".
5. **A timeline change does not mean failover.** F2 and F5 advanced the
   timeline with the same leader. Use the leader name (`patronictl history`
   "New Leader", `/cluster`), not the timeline, to tell them apart.
6. **pod-kill with `gracePeriod: 0` briefly runs two Patroni processes with
   the same name on the same PVC** (E.1, F1). It worked here because the old
   one held a lease the new one did not own.
7. **A freeze can lose an acknowledged write** (F3). D208's "transfer rows
   match acknowledgements" would then fail. Under load that could be many
   rows, and money stays conserved.
8. **`show-config` hides the defaults.** C0 is "nothing set", not "30/10/10
   written". `patroni-config.sh` should record REST `/config` or the etcd
   `config` key, plus the lease TTL, as proof.
9. **`maximum_lag_on_failover` versus the restart.** After a container-kill
   reclaim (F2), the replicas reported lag of about 16 MiB for about 10 s
   while switching timeline. That is above the 1 MiB default; it did not
   matter because no election ran.
10. **Pre-existing: `patroni-statefulset.yaml:30` checksums
    `files/patroni.yml`, but the file is `files/patroni.yaml`**
    (`patroni-configmap.yaml:16`). The annotation is the checksum of an empty
    string, so a change to `patroni.yaml` does not roll the pods.
11. **`loadgen-run.sh` header lines 30-34** still describe step 6 as
    `kubectl cp --retries=3`. The code and the header at `:68-74` use the
    chunked copy (correction 14). A stale comment.
12. **The webhook port is 10250** on the pod IP, the same number as the
    kubelet's port on the node IP. No conflict (different IPs, no
    hostNetwork), but confusing in security-group discussions.
13. **The Chaos Mesh release Secret is about 600 KB** (D.3). It sits in
    `chaos-mesh` and is read by every `helm status` and `helm list -A`.
14. **Patroni's leader race waits on unreachable members' REST** (about 2 s
    in F3). A frozen or partitioned old leader adds that to the envelope; a
    dead one (connection refused, F1) adds almost nothing.
15. **v2.7.4 is the newest GitHub release by date** (17 Nov), but it is a
    backport. 2.8.8 is the newest version.

---

## Facts the brief must not get wrong

1. Chaos Mesh 2.8.8 (6 Nov 2026), chart sha256 `35f3cade...3676bdf` (index and
   download agree). Images `ghcr.io/chaos-mesh/chaos-mesh@sha256:8d0cbda4...1595`
   and `chaos-daemon@sha256:adbc4fb4...4443`, both amd64 and arm64. Not on
   Docker Hub. No OCI chart found.
2. The candidate value keys are right for 2.8.8. Socket
   `/run/containerd/containerd.sock` matches kind's nodes.
3. `pod-kill` with `gracePeriod: 0` is a forced delete. The kubelet sends
   SIGTERM and gives at least 2 s. Patroni releases the key, and failover
   takes about 1.7 s **with no `ttl` involvement** (F1, F4).
4. `container-kill` is SIGKILL. The same container restarts (back-off
   permitting), and Patroni **reclaims its own key and promotes itself**. No
   failover; the timeline still increments (F2, F5).
5. Only a stall that outlives the lease (the freeze, F3) exercised lease
   expiry: expiry 30.2 s after the last keepalive at C0, a new leader 2.1 s
   later.
6. A fresh `data-layer` always bootstraps at C0, with nothing in the DCS.
   `edit-config --force -s ttl=.. -s loop_wait=.. -s retry_timeout=..` applies
   live in about 0.1 s with no restart. The lease TTL follows.
7. `d50b` was a **600 s** run: 12,024,486 B and 73.8 s copy-out are
   10-minute figures.
8. `loadgen` accepts only scenarios `steady` and `switchover`.
9. `acks.jsonl` has no field identifying the committing member.
10. `--disable-openapi-validation` does not help with `--create-namespace`.
11. Webhooks have `failurePolicy: Fail` and 5 s timeout. PodChaos creation is
    refused until a controller-manager pod is Ready.
12. EKS nodes carry only the EKS cluster security group (no Terraform-managed
    group or rule). The webhook is pod port 10250.
13. The sandbox `p5s3-sandbox` still exists in the native `dockerd` (G.3).

## Decisions the brief has to make

1. **Fault action.**
   - (a) `pod-kill` `gracePeriod: 0`: a fast graceful failover through key
     deletion. It measures Patroni's shutdown path, not lease expiry, and
     briefly runs two copies of the member (F1, F4).
   - (b) `container-kill`: the old leader reclaims; no failover. The outage is
     restart plus crash recovery, and it depends on back-off (F2, F5).
   - (c) Freeze (cgroup v2 `cgroup.freeze` from a privileged pod on the node,
     or Chaos Mesh's own pause-style actions, which were not tested): the only
     tested action that exercises lease expiry. It risks lost acknowledged
     writes (F3).
   - (d) Other options, untested: a network partition of the leader
     (NetworkChaos) also forces expiry; kill and keep the container from
     restarting quickly.

   Evidence: Section F.
2. **What the envelope measures.**
   - If the step keeps "time from the pod kill to the first transfer the new
     leader acknowledges": with (a) it is about 2 s plus routing, independent
     of `ttl`, so C0 to C3 would not be separated. With (b) there is no new
     leader.
   - Tuning `ttl`, `loop_wait` and `retry_timeout` needs an action where the
     old leader can neither release nor reclaim its key: (c) or (d).
   - The protocol's "new leader" clause needs restating either way.
3. **Version and pinning.** 2.8.8 from the tarball, with sha256 checked
   against `index.yaml`, versus the 2.7.4 backport. Pin the images as
   `tag@digest` through the `image.tag` fields (C.3), or with a post-render.
   Also decide how to live with regenerated certificates (never `helm
   upgrade`; D176's install-once fits).
4. **Placement and reachability.**
   - Controller: 1 or 3 replicas on `instruments` (nodeSelector and
     toleration), or the default spread onto `db` nodes.
   - `chaos-daemon` on `db` only (needed only for container-kill).
   - The namespace via `eks_apply`, not `--create-namespace`.
   - Wait for the webhook before the first experiment.
   - Webhook reachability on 10250 is expected through the cluster security
     group (I.1); verify once on EKS with a no-op PodChaos.
5. **Source of the kill time and its `t_s` conversion.**
   - (a) a D224-style in-cluster stamp: `kubectl exec` into the target node's
     `chaos-daemon`, `date +%s%N; kill -KILL <Patroni PID 1>` (H.6), parsed
     as `cluster_wall_ns_before` by the existing block (H.7);
   - (b) the `chaos-daemon` or controller log line (1 ms);
   - (c) the host stamp, cross-check only;
   - avoid the 1 s fields.

   For a freeze, the stamp is the `cgroup.freeze` write.
6. **The first new-leader acknowledgement.**
   - (a) first ack sent after the old leader's write-stop event on `t_s`;
   - (b) first ack after the last 503 (step 2's method);
   - (c) an application change to record the server or timeline per row.

   (a) is unsafe for a freeze (F3).
7. **`patroni-config.sh`.**
   - Apply with `patronictl edit-config --force -s ttl=.. -s loop_wait=.. -s
     retry_timeout=..`, run in a Patroni pod (short exec), after every
     bootstrap.
   - Record REST `/config` (via the pod proxy), the etcd `config` key and the
     leader lease's `timetolive`.
   - Check `loop_wait + 2*retry_timeout <= ttl` before applying, since Patroni
     silently adjusts otherwise.
   - Decide whether `maximum_lag_on_failover` is set explicitly.
8. **The crash mode in `loadgen-run.sh`.**
   - A new mode name needs a loadgen image change, or crash runs reuse
     scenario `switchover` with the real mode in the meta.
   - Exit check 2 and "failures explained" need a crash variant. The 503-only
     window and `SIDE_RC` from `switchover.sh` are switchover assumptions.
9. **Back-off between crash runs.** Wait at least 10 minutes of uptime after
   a container restart, or vary the target, or accept history-dependent
   results.
10. **Session plan.** About 146 min for two candidates (needs a session of at
    least 162 min with the 25-minute rule). Decide whether the Grafana
    switchover-window screenshots need a real switchover run (+10.8 min).

---

## Addendum: Docker (22 Nov 2026, after the first commit)

The Docker incident in Sections G.1 and G.3 is resolved:
- the user deleted `p5s3-sandbox` from the native engine;
- the user then disabled the native `dockerd` (`docker.socket` and
  `docker.service`). `systemctl is-active` showed both `inactive` at the start
  of Section V;
- Docker Desktop is now the only engine;
- the kind cluster `fyp` is Docker Desktop's: `kind-fyp` in `~/.kube/config`,
  server `https://127.0.0.1:37191`.

---

## V. Second sandbox pass: freeze-then-kill and a network partition

Same rules as the context pass, plus the Docker rule.
- Kind timings, not measurements (D59).
- Each case was run once (except where noted).
- Times are seconds on the case's stamp scale (`+` after, `-` before). Wall
  stamps from all sources (one kernel clock on kind) were converted to the
  host's monotonic clock through wall/monotonic pairs taken every 0.5 s. WSL
  wall steps of 0.1 to 3.8 s landed in every case.
- A point within 0.5 s after a step can be off by up to the step. Where that
  mattered I checked the raw stamps (stated).

### V.0 Sandbox

**Docker rule, at the start (16:24 +08):**
- `pgrep -f docker-desktop-user-distro` found PID 147921:
  `/mnt/wsl/docker-desktop/docker-desktop-user-distro proxy --distro-name Ubuntu ...`,
  started 16:16:02 +08. A second PID was my own shell; I confirmed with
  `ps ... | grep '[d]ocker-desktop-user-distro'`.
- `docker info --format '{{.Name}} | {{.OperatingSystem}}'` printed
  `docker-desktop | Docker Desktop`.
- `kind get clusters` listed `fyp`.
- kind-fyp server: `https://127.0.0.1:37191`.
- `~/.kube/config` md5 `a04a1bea1d1777c66b96e4ff743e0fc8`.

The same checks before creating the sandbox gave the same PID and engine.
`free -m` showed 10,725 MiB free, so I went ahead.

**Sandbox:**
- `p5s3-sandbox` as in G.1: one control plane and 3 workers on
  `kindest/node:v1.36.4@sha256:099e0493...`, kubeconfig in the session
  scratchpad. The workers were labelled `topology.kubernetes.io/zone`
  `sb-1a/1b/1c` and `fyp.io/role: db`.
- `~/.kube/config` was unchanged afterwards (same md5).
- **Kind's kubelet uses the systemd cgroup driver** (`cgroupDriver: systemd` in
  `/var/lib/kubelet/config.yaml`) on cgroup v2 (`cgroup2fs`).

**Installs:**
- namespaces `chaos-mesh` with `kubectl create ns` and `data` through
  `create-secrets.sh` (`kubectl apply`); no `--create-namespace`;
- `data-layer` as in F.1;
- Chaos Mesh 2.8.8 from the tarball, sha256 `35f3cade...3676bdf` (matches
  C.1), with:
  - the candidate values;
  - `controllerManager.replicaCount=1`;
  - `chaosDaemon.nodeSelector={fyp.io/role: db}`, so one daemon on each
    worker and none on the control plane;
  - both images pinned as `v2.8.8@sha256:...` through the `image.tag` fields
    (C.3).
- All pods were Ready. Patroni: one leader and two replicas streaming on TL1.
- C3 was applied with `patronictl edit-config --force -q -s ttl=20 -s loop_wait=1 -s retry_timeout=3`
  (REST `/config`: `ttl 20, loop_wait 1, retry_timeout 3`).
- **C0** was set as `-s ttl=30 -s loop_wait=10 -s retry_timeout=10`. These
  are explicit values equal to the defaults; the DCS was not emptied.

**db-routing was skipped.** It needs more than `create-secrets.sh` creates:
- PgBouncer mounts Secret `pgbouncer-auth` (`authSecretName`,
  `db-routing/values.yaml:41`; `pgbouncer-deployment.yaml:86-87`), which only
  `create-wallet-secrets.sh` makes;
- its `[databases]` point at database `wallet` (`files/pgbouncer.ini`),
  whose roles only the wallet chart's db-init creates.

V.3 is answered from the templates.

**Writers.** One pod, `data/writer`, on the control-plane node (not a Patroni
node, and never partitioned), with the Patroni image (psql, GNU date) and the
superuser password from the Secret. Two loops, each attempting one
`insert ... returning id, inet_server_addr(), pg_is_in_recovery()` every
0.2 s with `connect_timeout=1` and `statement_timeout=1000`:
- **A** connects to the current leader's pod DNS name, set before each case.
  This is the "straight to the leader" writer.
- **B** connects with libpq multi-host `host=patroni-0,patroni-1,patroni-2
  target_session_attrs=read-write`. It is not the HAProxy path (which could
  not be installed). It is a leader-following client added so the first
  new-leader acknowledgement could be seen at all.

Each line records the writer, case, seq, send and end wall ns, and the result.
Every row carries `(cas, w, seq, sent_ns)` and `srv` (the default
`inet_server_addr()`).

**A trap I hit:** after a failover the new leader's `bigserial` reused ids
the old leader had already acknowledged. The sequence advanced in WAL-logged
steps of 32, so new rows took ids 2327 onward that the old leader had
returned in V.2a. Matching by `id` first reported only 14 of 85 lost acks.
All results below match by `(cas, w, seq)`. Matching by id is invalid across
a failover; the run scripts must match by `request_id`.

### V.1 Freeze-then-kill, issued from `chaos-daemon` on the leader's node

**1. Finding the target.** I took the container ID from the pod status, then
did the rest inside `chaos-daemon`:
- scan `/proc/*/cgroup` for the container ID;
- PID 1 is the `patroni` process whose parent's `comm` is `containerd-shim`
  (Section H.6's two `patroni` processes are PID 1 and its child; the child's
  parent is `patroni`);
- the cgroup directory is `/host-sys/fs/cgroup` + the `0::` path from that
  PID's `/proc/<pid>/cgroup`.

Example, leader `patroni-1` on worker2:

```
pid=1690 comm=patroni ppid=1262 parent_comm=containerd-shim
cgroup=0::/kubelet.slice/kubelet-kubepods.slice/kubelet-kubepods-burstable.slice/
       kubelet-kubepods-burstable-pod6fe90cb2_....slice/cri-containerd-92c90b56....scope
pid=1706 comm=patroni ppid=1690 parent_comm=patroni
self cgroup: 0::/kubelet.slice/.../cri-containerd-df93976c....scope   (the daemon's own: a full path)
```

**Is this independent of the cgroup layout?** Yes, with two conditions:
- **It matches on the container ID**, which appears in the leaf name under
  both the systemd driver (`cri-containerd-<id>.scope`) and cgroupfs
  (`.../pod<uid>/<id>`). The directory comes from the process's own
  `/proc/<pid>/cgroup`, so no layout is assumed. EKS AL2023 also uses the
  systemd driver; its tree starts at `kubepods.slice`, not
  `kubelet.slice/kubelet-kubepods.slice` as on kind. The method does not care
  about that difference.
- **Condition 1: the reader must be in the host cgroup namespace.**
  `chaos-daemon` (privileged) is: its own `/proc/self/cgroup` shows the full
  path from the root. A reader in a private cgroup namespace would see a
  relative path.
- **Condition 2: cgroup v2** (`0::` line and `cgroup.freeze`).

AL2023 itself is not tested here.

**2 and 3. Method.**
- One exec into the daemon:
  `s=$(date +%s%N); echo 1 > <dir>/cgroup.freeze; echo "freeze_wall_ns=$s pid=<pid> dir=<dir>"`.
  Then `cgroup.events` showed `populated 1 frozen 1`.
- Then `etcdctl get /service/fyp-pg/leader --print-value-only` in short
  execs every 0.5 s, until it named another member.
- Then one exec: `s=$(date +%s%N); kill -KILL <pid>; echo "kill_wall_ns=$s rc=$?"`.
- Never thawed.

**4. The kill works on a frozen cgroup v2 container** (every case):
- `kill` rc 0;
- one second later PID 1 is gone (`/proc/<pid>` absent) and the `.scope`
  directory is gone;
- lastState.terminated exitCode **137**, reason Error;
- restartCount +1;
- afterwards `grep -l '^frozen 1'` over every `cgroup.events` on the node
  found **none**, and no directory with the old container ID remained.

**5 and 6. Cases.** The cases ran C3 on `patroni-1`, then C3 on `patroni-2`,
then C3 on `patroni-1` again, then C0 on `patroni-2`.
- The second C3 case (b) failed over to `patroni-1`. The third (c) therefore
  hit `patroni-1`'s container, which had restarted at 08:30:42, 4 min 55 s
  earlier.
- The kubelet's back-off is per container, so **b (a fresh container) showed
  no back-off, and c is the back-off case** I added for that.
- d (C0) also hit a container that had restarted within 10 minutes
  (`patroni-2`, 08:33:40), so it also shows back-off.

| | a: C3 patroni-1 | b: C3 patroni-2 | c: C3 patroni-1 again | d: C0 patroni-2 again |
|---|---|---|---|---|
| last keepalive (old leader's last `no action ... the leader with the lock`) | -0.41 | -0.90 | -0.71 | -1.17 |
| **key DELETE (lease expiry)** | **+19.57** | **+20.19** | **+19.32** | **+29.24** |
| expiry minus last keepalive | 19.98 | 21.09 | 20.03 | 30.41 |
| replicas: `Request failed to <old>: GET .../patroni` | +21.58 | +22.19 | +21.33 | +31.24 |
| **key PUT (new leader)** | +21.67 patroni-2 | +22.29 patroni-1 | +21.42 patroni-2 | +31.33 patroni-1 |
| `promoted self to leader by acquiring session lock`; ready | +21.72; +21.78 | +22.34; +22.42 | +21.47; +21.52 | +31.38; +31.44 |
| **wait on the frozen member's REST** (DELETE to PUT) | 2.10 | 2.10 | 2.10 | 2.09 |
| `kill_wall_ns` | +22.27 | +22.52 | +22.22 | +31.95 |
| restart delay after the kill (first log line of the new container) | 0.44 s | 1.22 s | **13.33 s** (BackOff event) | **13.56 s** (BackOff event) |
| old member back | `pg_rewind` +23.94 to +25.05 (diverged at 0/5098EF0 on TL1), `starting as a secondary` +25.09 | `pg_rewind` +24.87 to +25.90, secondary +25.94 | `pg_rewind` +36.66 to +37.70, secondary +37.75 | `pg_rewind` +46.55 to +47.51, secondary +47.56 |
| liveness failures during the freeze (`context deadline exceeded`) | 2 | 2 | 2 | 3 |
| new timeline | 2 | 3 | 4 | 5 |

- **The restart delay changed nothing but timing.** With or without back-off
  the old member found another leader in the key, so it ran `pg_rewind`
  (never a reinit) and came back as a replica. Back-off only delayed the
  rejoin by about 13 s.
- The REST wait is the replicas' leader race. They ask every member's
  `/patroni` before taking the key, and the frozen member's port accepts but
  never answers. About 2.0 s from DELETE to `Request failed`, then about 0.1 s
  to the PUT.

**Probe settings** (`patroni-statefulset.yaml:101-108`, liveness): `httpGet
/liveness :8008`, `initialDelaySeconds 10`, `periodSeconds 10`,
`timeoutSeconds 5`, `failureThreshold 6`.
- The kubelet restarts the container at the 6th consecutive failure. The
  first failing probe starts 0 to 10 s after the freeze and each one fails at
  its 5 s timeout, so the 6th failure lands 55 to 65 s after the freeze
  starts.
- **A freeze shorter than about 55 s never triggers it; one of 65 s or more
  always does.** The 22 s freezes saw 2 failures and the 32 s freeze 3.
- With C0, a freeze-then-kill needs about 32 s, inside that window.

**Writers** (on the freeze scale; acks matched by `(cas, w, seq)`):

| | a | b | c | d |
|---|---|---|---|---|
| A (to the old leader): acks before the stamp | 19 | 19 | 20 | 18 |
| A after the stamp | 36 connect timeouts to +26.10, then `read-only transaction` | 38 timeouts to +26.84, then read-only | 92 timeouts to +38.58, then read-only | 100 timeouts to +48.32, then read-only |
| B (leader-following): errors | +0.16 to +19.88 (17) | +0.18 to +21.14 (18) | +0.20 to +21.27 (18) | +0.17 to +31.11 (26) |
| B first new-leader ack (sent / done) | +21.11 / +22.15 | +22.37 / +22.42 | +22.43 / +22.46 | +32.16 / +32.21 |
| **acks by the old leader sent after the freeze stamp** | **0** | **0** | **0** | **0** |
| acknowledged writes sent after the stamp, all on the new leader? | yes, 464 | yes, 296 | yes, 305 | yes, 309 |
| **rows for the case on the new leader vs acknowledged attempts** | **606 = 606** | **334 = 334** | **345 = 345** | **345 = 345** |
| acked but missing; committed without an ack | 0; 0 | 0; 0 | 0; 0 | 0; 0 |

- B's first new-leader ack can be *sent* before the PUT (a: +21.11 vs
  +21.67): the send stamp is taken before libpq tries the hosts, including
  1 s on the frozen one. Its *done* time is after the promotion.
- In case a my first fetch showed 2 committed-but-unacknowledged rows. That
  was my error: the writer log was read before the rows. After the fix
  (writer relabelled before every fetch), 606 = 606.
- Every case needed `pg_rewind`. The old leader had WAL the replicas never
  received, but **no acknowledged row was in it**.

### V.2 Network partition with Chaos Mesh NetworkChaos

**1. Spec.** `action: partition`, `mode: all`, `direction: both`.
- Selector: the leader pod by name.
- Target, `mode: all`: `etcd-0`, `etcd-1`, `etcd-2` and the other two Patroni
  pods by name.
- Duration: `ttl + 30` (50 s at C3, 60 s at C0).
- Applied with `eks_apply`'s flags.
- The writer pod is in neither set.
- Status after the run: every record shows `Apply Succeeded` and `Recover
  Succeeded`. `AllInjected: False` and `phase: Not Injected` are the
  post-recovery state, not a failure.

**2. Results.** Stamp = the `chaos-daemon` log line for the first
`iptables -w -A INPUT/... -j DROP` on the leader's node (V.2.4).

| | a: C3, leader patroni-1 | b: C0, leader patroni-0 |
|---|---|---|
| host `kubectl apply` issued | -0.40 | -0.24 |
| old leader's last completed keepalive | -0.94 | -9.85 (08:44:09.757; C0 loops every 10 s) |
| first sign: old leader `ERROR: Request to server http://etcd-2...:2379 failed: ReadTimeoutError` | +0.97 | +3.34 |
| old leader still logs `no action. I am (patroni-1), the leader with the lock` | +6.99 | - |
| **old leader: `Exceeded retry deadline`, `Error communicating with DCS`, `demoting self because DCS is not accessible and I was a leader`, `Demoting self (offline)`** | **+9.99** | **+11.69** |
| old Postgres `received fast shutdown request` | +10.01 | +11.71 |
| **key DELETE (expiry)** | **+20.19** (21.1 after the keepalive) | **+20.13** (29.98 after the keepalive) |
| demoted before expiry? | **yes, by 10.2 s** | **yes, by 8.4 s** |
| replicas: `Request failed to <old>` (the only earlier sign on the replicas) | +22.19 | +22.13 |
| key PUT, promotion | +22.29 patroni-0, `promoted` +22.34 | +22.23 patroni-2, `promoted` +22.28 |
| partition removed (daemon `flush ipset`) | +51.91 | +59.50 |
| old Postgres back read-only | +53.52 | +57.86 (still partitioned; `demoted self because DCS is not accessible` +57.88) |
| old member after the heal | `pg_rewind` +53.73 to +55.97 (diverged at 0/5183040 on TL5), `starting as a secondary` +56.02 | `pg_rewind` +59.95 to +62.08 (diverged at 0/51EB188 on TL6), secondary +62.18 |
| liveness | 3 failures, `HTTP probe failed with statuscode: 503`; restartCount unchanged | 3 failures, 503; restartCount 0 |

**Writes the old leader acknowledged after the partition started:**

| | a: C3 | b: C0 |
|---|---|---|
| A acks by the old leader after the stamp (last sent) | 43 (+9.78) | 50 (+11.54, checked on raw stamps: last at wall ...073.531 = 13.922 s after the stamp minus a +2.382 s step) |
| B acks by the old leader after the stamp | 42 | 50 |
| **of those, present on the new leader after recovery** | **0 of 85** | **0 of 100** |
| rows for the case vs acknowledged attempts | **557 vs 642 (85 missing)** | **405 vs 505 (100 missing)** |
| old-leader rows on the new leader | all with `t` before the partition (latest 08:40:24.43) | the same |
| A after demotion | connection errors to the heal, then `read-only transaction` | the same |
| B after demotion | errors to +22.36, then acks by `patroni-0` (first done +22.62) | errors to +22.28, then acks by `patroni-2` (first done +22.56) |

- **`pg_rewind` discarded every write the old leader acknowledged during the
  partition.** That is 9.8 s (C3) and 11.5 s (C0) of normal-looking
  acknowledgements, from both writers.
- The writers stayed connected to the old leader because they were not
  partitioned from it, as HAProxy would not be.
- When the partition was removed, the old member (already demoted and
  stopped or read-only) saw the new leader, ran `pg_rewind` and joined as a
  replica. No restart, no reinit.

**3. How partition works, Chaos Mesh 2.8.8.**

`controllers/chaosimpl/networkchaos/partition/impl.go`:
- `:147-171`: for `direction: to|both`, `SetDrop` on the **source** pods for
  `Output`, and for `from|both` for `Input`, with the target IP set;
- `:194-218`: the mirror image on the **target** pods with the source IP set;
- `SetDrop` (`:324-383`) builds hash:net and hash:net,port sets and a
  `list:set` (`ipset.BuildIPSets`, `BuildSetIPSet`, `:363-364`), and a
  `RawIptables` chain referencing it (`:372-380`).

So with `both`, rules go into the leader's netns and into every target pod's
netns, each by the daemon on that pod's node. The events show the targets on
other nodes applied up to 1 s later (`Applied ... patroni-0` at 08:40:25 vs
08:40:24).

`chaos-daemon`:
- `pkg/chaosdaemon/ipset_server.go:122-124` runs `ipset create <name> <type>`
  with `SetNS(pid, bpm.NetNS)`; `:157-159` `ipset add`; `:177-179` `rename`;
  `:194-196` `swap`;
- `pkg/chaosdaemon/iptables_server.go:32` (`iptablesCmd = "iptables"`) and
  `:147-148` build `-A <chain> <iface> -m set --match-set <set> <src|dst> -j
  DROP -w 5`; `:195-197` `iptables -w -N <chain>` with `SetNS(..., NetNS)`.

The daemon log shows them run as `/usr/local/bin/nsexec -n /proc/<pid>/ns/net
-- ipset ...` and `iptables -w -A INPUT/v2a-c_..._ -i eth0 -m set
--match-set v2a-c_..._set_tgt src,dst -j DROP -w 5`. No `tc`.

**Kernel features:**
- network namespaces (entered with nsexec);
- netfilter `x_tables` with the filter table. The daemon image's `iptables`
  is **v1.8.9 (legacy)** (`iptables --version` in the daemon), so `ip_tables`
  and `iptable_filter`, not nf_tables;
- `ip_set` with `hash:net`, `hash:net,port` and `list:set`; the `xt_set`
  match. The daemon has `ipset v7.17, protocol version: 7`.

**It worked on the kind node** (WSL2 kernel 6.18.33.2). The kind node's own
`iptables` is v1.8.11 (nf_tables). The legacy rules live only in the pod's
netns, and the two did not conflict. **AL2023 itself is not tested here**
(kernel 6.18.62, whose `iptables` backend and module availability were not
checked).

**4. Stamp for the partition's start.**
- The `chaos-daemon` log on the source pod's node has millisecond lines from
  `iptables_server.go` `build command`; the first `... -j DROP` was at
  08:40:24.538 (a) and 08:44:19.609 (b).
- That is 0.40 s and 0.24 s after the host issued `kubectl apply`. The first
  `flush ipset` came 0.13 s earlier, and the DROP rules finished 0.13 s later.
- The first sign of the partition was the old leader's first etcd
  `ReadTimeoutError`: **+0.97 s (C3) and +3.34 s (C0)**. That offset is the
  old leader's next etcd request plus its read timeout, so it depends on the
  loop phase and on `retry_timeout`.
- **The replicas show nothing** until the leader race after the expiry
  (+22 s): no WAL-stream error. The walreceiver sees no TCP close in a
  partition.
- The other nodes' daemons apply the target side up to about 1 s later, so
  for a both-direction partition the stamp is the start of an about 1 s
  ramp, not a single instant.

### V.3 What clients see (read-only, from `infra/charts/db-routing/files/`)

**HAProxy** (`haproxy.cfg`), write backend `patroni_primary`:
- `option httpchk`, `http-check send meth GET uri /primary`,
  `http-check expect status 200`;
- `default-server check port 8008 inter 1s fall 2 rise 1 on-marked-down shutdown-sessions resolvers k8s ...`;
- in `defaults`: `timeout check 1s`, `timeout connect 2s`, `retries 0`, no
  `option redispatch`, `timeout client/server 30m`;
- resolvers: `hold nx/refused/timeout/other 5s`;
- **`on-marked-down shutdown-sessions` and no `on-marked-up` option.** The
  read backend has the same check on `/replica`.

**PgBouncer** (`pgbouncer.ini`):
- `server_connect_timeout = 2`, `server_login_retry = 1`,
  `query_wait_timeout = 2`;
- **`query_timeout` is not set** (default 0, no limit);
- `pool_mode = transaction`; `min_pool_size = 0` and `reserve_pool_size = 0`;
  `server_check_delay` and `server_check_query` not set (defaults).

PgBouncer does not see HAProxy's backend state. It only sees the TCP close
that `shutdown-sessions` causes, and drops that server connection. A client
whose transaction was on it gets an error. Later clients need a new server
connection through HAProxy, which fails while no backend is UP.

**Frozen leader (from the config, not measured):**
- Its REST port accepts but does not answer, so each `/primary` check times
  out at 1 s. With `inter 1s, fall 2` it is marked DOWN about 2 to 3 s after
  the freeze, and `shutdown-sessions` closes every session to it.
- Until then, queries in flight on it **hang** (PgBouncer has no
  `query_timeout`). After that they get errors.
- New requests find no UP server until the new leader passes `/primary`
  (`rise 1`, within about 1 s of the promotion). HAProxy closes the
  connection; PgBouncer's server connect fails and the client waiting for a
  server gets an error after at most `query_wait_timeout` 2 s.
- So: **hangs of up to about 3 s, then errors for about 19 s at C3 and 29 s
  at C0** (V.1: promotion at +21.5 to +22.3 and +31.4), then success.
- Writer B (no HAProxy) saw the same shape: errors from +0.2 s to the
  promotion. It never hung longer than its 1 s connect timeout.

**Partitioned leader (from the config):**
- HAProxy is not partitioned from it, and Patroni answers `/primary` 200
  until it demotes (+10.0 s C3, +11.7 s C0). So HAProxy keeps routing writes
  to it, and **clients get normal acknowledgements that are later discarded**
  (V.2: all 85 and 100).
- After the demotion `/primary` stops answering 200; DOWN about 2 s later;
  `shutdown-sessions`.
- Then errors (each at most about 2 s) until the new leader at about +22.3 s.
- So: about 10 to 12 s of doomed acks, about 10 s of errors, then success on
  the new leader. Writers A and B both showed exactly that.

**What each fault breaks in exit check 2 and "failures explained"** (H.2,
`loadgen-run.sh:687-706`, `:807-836`):

| Assumption | Freeze-then-kill | Partition |
|---|---|---|
| `SIDE_RC` from `switchover.sh` | there is no `switchover.sh`; it needs the issuer's exit code (the daemon execs and the key poll) | the same (the `kubectl apply` and a status check) |
| shape: acked, non-ack, acked | holds | holds, but the first "acked" stretch includes about 10 s of acks that are later lost |
| 503-only window, first to last 503 +/-10 s (`WINDOW_MARGIN_NS`) | the window is about 20 s (C3) or 30 s (C0), not about 3 s. In-flight requests may end as timeouts or connection errors at the start of the freeze; they fall inside the 10 s margin because the first 503s should follow within about 2 to 3 s | non-acks start only at the demotion (+10 to +12 s) and end at the promotion (+22 s), well inside. The trouble is not the window |
| transfer rows match acknowledgements | holds (0 lost in V.1) | **fails**: rows < acked by the discarded acks. Money is still conserved (each transfer is atomic) |
| recovered (last 60 s all ack) | holds if the run continues long enough after the rewind | the same |

### V.4 Clean-up

- **Docker rule before deleting:** the same PID 147921, `docker-desktop |
  Docker Desktop`, `kind get clusters` = `fyp`, `p5s3-sandbox`.
- `kind delete cluster --name p5s3-sandbox --kubeconfig <tmp>` printed
  `Deleted nodes: ["p5s3-sandbox-worker3" "p5s3-sandbox-control-plane"
  "p5s3-sandbox-worker2" "p5s3-sandbox-worker"]`.
- **At the end:**
  - engine `docker-desktop | Docker Desktop`;
  - `kind get clusters` = `fyp`, matching the start;
  - no `p5s3` container (`docker ps -a`);
  - kind-fyp server `https://127.0.0.1:37191`;
  - `~/.kube/config` md5 unchanged (`a04a1bea...`).
- My background log streams, the etcd watches and the clock loggers ended
  with their cases (checked: no `kubectl logs -f` or `watch` left).
- The scratch directories (chart tarball, sandbox kubeconfig, case logs,
  scripts) were removed after this report was written.
- `fyp` was not touched. No Docker service was started, stopped or
  restarted, and no `sudo` was used.

### V.5 Per fault

**Freeze-then-kill.**
- **It exercises lease expiry.** The key expired 20 to 21 s (C3) and 30.4 s
  (C0) after the last keepalive, the old leader neither released nor
  reclaimed it, and a replica led about 2.1 s later. Those 2.1 s are spent
  on the frozen member's REST.
- **It did not lose acknowledged writes** in four cases. The old leader
  acknowledged nothing after the freeze stamp, and every acknowledged write
  was on the new leader. The kill came before any thaw, so F3's post-thaw
  write cannot happen. `pg_rewind` was still needed every time.
- **The first new-leader acknowledgement** is the first ack with
  `sent_mono_ns` after the freeze stamp on `t_s`: the old leader is frozen
  from the stamp, so no later ack can be its. Matched by `request_id`, never
  by serial id.
- **What the brief needs from the run scripts:**
  - an issuer that execs into the leader node's `chaos-daemon` and finds PID
    1 and the cgroup by container ID;
  - `freeze_wall_ns` (the stamp for D224's conversion, H.7) and
    `kill_wall_ns`;
  - a short-exec key poll between them;
  - an exit code to replace `SIDE_RC`;
  - a non-ack window of about `ttl` + 2 s instead of about 3 s;
  - a kill well before the liveness limit (about 55 s);
  - restart back-off now changes only the rejoin time, not the outcome.

**Network partition.**
- **It exercises lease expiry for the replicas**: the key expired at +20 s,
  and a replica led about 2.1 s later, again waiting on the unreachable
  member's REST.
- But **the old leader demotes itself first** (+10 s at C3, +11.7 s at C0),
  from `retry_timeout` and its etcd timeouts. The envelope then has two
  parts, both set by the C settings:
  - a stretch of acknowledgements on a doomed leader;
  - an error stretch from the demotion to the expiry plus promotion.
- **It loses acknowledged writes, systematically:** every write the old
  leader acknowledged during the partition (85 and 100 here). "Transfer rows
  match acknowledgements" will fail by design.
- **The first new-leader acknowledgement** cannot be found by time alone,
  because the old leader keeps acknowledging after the stamp. It needs the
  promotion time on `t_s` (from Patroni's log or the etcd PUT), or a
  per-row server identity (H.5).
- **What the brief needs:**
  - the NetworkChaos object and its `duration`;
  - the stamp from the source node's `chaos-daemon` DROP line (ms), aware of
    the about 1 s ramp on the target side;
  - a verdict that expects and counts the discarded acknowledgements rather
    than failing on them;
  - a decision on whether that loss is a result to report;
  - a check that `ipset` and legacy `iptables` work on AL2023 before any EKS
    session.
