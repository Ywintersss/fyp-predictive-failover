# Claude Code brief: AWS phase step 2, the phase 4 stack on EKS

Save as `docs/briefs/CC_Brief_P5_S2_Stack.md` in `fyp-predictive-failover` (WSL). Written 20 Nov 2026 (Chat 29) from the AWS phase plan v1.2 (Section 5, step 2), the decision register (Volume 3 v1.3), and your context pass `docs/checkpoints/p5-s2-context.md` with its follow-up Sections T and U. The plan and the register live in the project's knowledge base, not in this repository, so everything you need from them is in this brief. Where this brief and the register differ, the register wins. Where this brief and the repository differ, stop and report.

---

## 0. How to work through this brief

1. Read the whole brief before changing anything. List every point where it conflicts with the repository or with itself, and wait for an answer before Phase A. If there are none, say so and start.
2. Work in the two phases of Section 6, in order. Each phase ends at a stop: write the checkpoint report, commit it, tag, and wait.
3. Commits follow this repository's style (`<area>: <what> (Dxxx)`), one per numbered section of Section 4, named paths only (never `git add -A` or `.`). Annotated tags. Notes go in `docs/implementation-notes.md` under headings `## YYYY-MM-DD · P5-S2 · <phase>`. Evidence goes in the git-ignored `docs/evidence/p5-s2/`.
4. **AWS changes are the user's.** The user runs `eks-up.sh`, `bootstrap-eks.sh` and `eks-down.sh` in their own terminal. You may run, without asking: `terraform fmt`, `validate` and `plan`; `eks-leftovers.sh`; read-only `aws ... describe-*`, `list-*` and `get-*` calls with the `fyp-lab` profile; read-only `kubectl` and `helm` calls against EKS. You run `loadgen-run.sh`, `switchover.sh`, `node-clock-check.sh` and `prom-export.sh` against EKS only after the user approves each by name. You never run `terraform apply` or `destroy`, never pass `-auto-approve`, never push, and never change GitHub.
5. **The kind cluster `fyp` exists** (built by the user on 20 Nov). Phase A may use it for the checks in Section 5 that name it, after the user approves each run. Do not delete or rebuild it.
6. Do not change: any `values-local.yaml`; any file under `infra/charts/*/templates/` or `infra/charts/*/files/`; any chart's `values.yaml`; `infra/local/kind-fyp.yaml`; `infra/ingress/`; `bootstrap-local.sh`; `infra/loadgen/`; the `network` or `cluster` Terraform roots; `lab.tfvars.json`. Section 4 names every file you may change or add.
7. Files keep LF endings and plain ASCII punctuation: straight quotes, no em or en dashes. The one exception is the `·` in notes headings.
8. When you are unsure between two readings, pick none: ask, or record both in the stop report.
9. Library and tool behaviour that a step depends on, and that neither this brief nor your context pass has measured, is checked in the kind sandbox before you rely on it (Section 5, exit check 2). Report each check.
10. After every script the user runs, ask for its last 5 lines and `echo $?`. A non-zero exit stops the sequence. The one exception: after a failed `eks-up.sh`, the user still runs `eks-down.sh`.

## 1. Where things stand

From your context pass, HEAD `ad7db94` on 20 Nov 2026:

1. `main` is clean and equal to origin. The annotated tag `p5-s1-terraform` is on `ad7db94`. All three `p5-s1-*` tags are on origin.
2. Tools: Helm 4.2.2, kubectl 1.36.2, kind 0.33.0, kubeconform 0.7.0, shellcheck 0.9.0, jq 1.7, python3 3.12.3 with PyYAML 6.0.1, docker 29.1.3 with `buildx` v0.30.1 (new since 19 Nov). No `yq`, `crane`, `skopeo`, `regctl` or `oras`.
3. `bootstrap-local.sh` installs six releases (Traefik included) with `-f values-local.yaml` only. No `--wait`, no `--atomic`. It always overwrites `KUBECONFIG`.
4. **Schema downloads** (Sections S and T):
   - `helm install` and `helm upgrade` download the OpenAPI v3 schema on every call (about 2.3 MB for `v1` and `apps/v1`). `--disable-openapi-validation` removes every `/openapi/` request and nothing else. Helm 4.2.2 applies server-side (manager `helm`) and always sends `fieldValidation=Strict`. `helm status` and `helm list` download nothing.
   - Of the 42 `kubectl` combinations in the scripts, only `apply -f`, `create -f` and `replace -f` download the schema (1,601,784 B cold, for core `v1`). `create secret generic` with flags, `label`, `create job --from`, `run`, `exec`, `cp`, `wait`, `rollout status`, `logs`, `delete` and `get` do not.
   - `--validate=false` stops the download for `create -f`, `replace -f`, and `apply -f` of a new object. For `apply -f` of an object that exists, it stops it only together with `--server-side`. `--server-side` alone still downloads. Every `--validate=false` changes the write to `fieldValidation=Ignore`.
   - The 1.6 MB document is cached on disk by its hash. Every session builds a new EKS endpoint, so every session starts with a cold cache.
5. Placement: etcd and Patroni have no placement keys and land only on the untainted `db` nodes. Every other chart object, the `db-init` hook and the `db-reset` Jobs included, takes `placement.nodeSelector` and `placement.tolerations` from values.
6. Helm layering cannot remove a map key that an earlier values file set: `null` renders as `key: null`. So `values-local.yaml` cannot sit under `values-eks.yaml`.
7. `dbReset.replicas` is the number of streaming replicas `db-reset` waits for. It has no default and must be 2.
8. `standard` is a kind StorageClass only. On EKS, `local-path` is the only default class.
9. `t_s` in a run report is `loadgen-0`'s monotonic clock. `switchover.sh` and the 120 s delay use the host's clocks. On kind they shared a kernel; on EKS they share nothing.
10. Item 84: the rows verdict compares all `transactions` (`loadgen-run.sh:439-441`); `transfer_rows` is collected but unused. Nothing checks the `db-reset` CronJob's `suspend` before a run. `switchover.sh` prints only `lag`, and its times are host clocks.
11. Run path (U.b): a single failed status poll cannot skip the copy-out, but a poll that hangs past the deadline can, and a single failure of `kubectl cp` (`:271`) ends the script.
12. The `wallet` and `loadgen` charts each create an Ingress with `ingressClassName: traefik` and no switch to turn it off.
13. No committed script reads a node's clock, and the step 7 Prometheus exports were done by hand.

## 2. Decisions this brief rests on

Earlier entries: D59, D71, D75, D83 (`data-layer` never changed or upgraded), D102 and D144 item 7 (private kubeconfig), D118 (a reset never overlaps a run), D133 (the two acceptance tests), D137 and D146 (routing verdicts), D176 (install-only bootstrap), D178 (monotonic waits), D183, D205, D208 (reset, gate, snapshot, start), D209 (screenshots for dashboards), D216 (node layout), D217 (`pg_hba` unchanged), D218 (lab conventions), D220 (local-path storage), D221 (server-side apply in the EKS scripts).

New in Chat 29, chosen by the user on 20 Nov 2026. The register entries are written when the chat closes.

| ID | Decision |
|---|---|
| D222 | Every `helm install` in `bootstrap-eks.sh` passes `--disable-openapi-validation`. The server still validates (`fieldValidation=Strict`) |
| D223 | Each chart gets a standalone `values-eks.yaml`, not layered over `values-local.yaml`. Before any install, `bootstrap-eks.sh` checks that every chart renders the same images with either file, and refuses on any difference. `pin-image.sh` is not changed |
| D224 | The switchover's issue time is read from the cluster's wall clock, inside the same `kubectl exec` that runs `patronictl`, and placed on `t_s` through the run manifest's wall and monotonic anchors. Every node's chrony offset is recorded each session. The host's wall time stays as a cross-check. Replaces item 84.3's "monotonic issue time" |
| D225 | The three secret scripts gain one switch, `FYP_TARGET=eks`, set only by the EKS entry points. With it, each namespace manifest goes through `eks_apply`, and `create -f` and `replace -f` add `--validate=false`. Without it, the scripts behave exactly as today |
| D226 | D221's scope widens from "step 1 EKS manifests" to project-owned objects on EKS, which now include the four namespace manifests. Never on kind. D221's reason is corrected: `--validate=false` removes the download; `--server-side` is what lets it work on objects that exist |

Proposed in this brief by Claude, open to the user's veto at the conflict list:

| Item | Proposal |
|---|---|
| P1 | `values-eks.yaml` keeps every chart's `resources` as on kind. The largest node's requests are about 700m CPU and 1 GiB of 2 vCPU and 8 GiB (context pass D). Same sizes on both platforms keeps the comparison clean. Revisit only on an OOM kill, an eviction or a `Pending` pod |
| P2 | `grafana.anonymousViewer` stays `true` on EKS, as on kind: Grafana is `ClusterIP` and reached only through `kubectl port-forward` |
| P3 | Every phase 4 script runs against EKS through one wrapper, `eks-run.sh` (4.6), so a missing `KUBECONFIG` can never fall back to the kind cluster |
| P4 | Accepted and recorded, not fixed: the superuser, writer and reader passwords sit in two namespaces each (item 34); the two Ingress objects stay and are inert on EKS (no controller, no load balancer); Traefik is not installed on EKS, which closes item 77 |

## 3. Scope

**In:** the `eks_apply` comment fix and its `trap`; the `FYP_TARGET` switch in the secret scripts; five `values-eks.yaml` files and their check; `bootstrap-eks.sh` and its helper library; `eks-run.sh`; the item 84 fixes; the D224 issue time; run-path hardening in `loadgen-run.sh`; `node-clock-check.sh`; `prom-export.sh`; one EKS session that builds, bootstraps, runs both D133 tests, exports the evidence and destroys.

**Out:** any template, `values.yaml` or `values-local.yaml` change in any chart; `data-layer` changes of any kind except its new `values-eks.yaml`; Traefik on EKS; a new Load Generator or wallet image; `pin-image.sh`; reactive tuning and Chaos Mesh (step 3); the application repository; the personal AWS account.

## 4. Specification

### 4.1 `infra/scripts/lib/aws-lab.sh`

1. Correct the comment at `:161-162` to what Section T measured: `--validate=false` removes the schema download, and `--server-side` is needed for it to hold on objects that already exist. Keep it to the facts, with the case IDs (s04, v03, v04).
2. `eks_apply`'s temporary file is removed on every exit path: success, failure, a `die` in the caller, and Ctrl-C. Do not replace any caller's `EXIT` trap (`eks-up.sh:43` and `eks-down.sh:52` set their own). Pick the mechanism and say why in the notes.
3. Test it with a fake `kubectl` in `infra/scripts/tests/aws-lab/`: success, three failures, and an interrupt during the `sleep 10` each leave no temporary file. Count files under a private `TMPDIR`.

### 4.2 The secret scripts (D225)

Files: `create-secrets.sh`, `create-grafana-secret.sh`, `create-wallet-secrets.sh`.

1. When `FYP_TARGET` is `eks`, each script sources `lib/aws-lab.sh` once, sends its namespace manifest through `eks_apply`, and adds `--validate=false` to `create -f` and `replace -f`. Any other value, or no value, keeps today's behaviour.
2. When `FYP_TARGET` is `eks`, the script prints the current context and refuses unless it names an EKS cluster (`arn:aws:eks:` prefix). When it is unset, it refuses a context with that prefix. A script meant for one platform never writes to the other.
3. Test with a fake `kubectl` that logs its arguments:
   - with `FYP_TARGET` unset, every script's argument log is byte-identical to the log from the same script at `ad7db94`;
   - with `FYP_TARGET=eks`, no logged call is `apply -f` without `--server-side --validate=false`, and no `create -f` or `replace -f` lacks `--validate=false`.
4. `kubeconform -strict` on the five `namespace-*.yaml` manifests, because `--validate=false` makes the server ignore unknown fields (`fieldValidation=Ignore`).

### 4.3 `values-eks.yaml` (D223, P1, P2)

One file in each of `data-layer`, `db-routing`, `observability`, `wallet` and `loadgen`. Each is complete on its own: it is used with the chart's `values.yaml` and nothing else.

1. **Images.** Every image key that `values-local.yaml` sets, with the same value (repository, tag and digest), with a comment pointing to `values-local.yaml` as the source.
2. **Placement.**
   - `db-routing` and `wallet`: `placement.nodeSelector` `{fyp.io/role: workload}` and one toleration `{key: fyp.io/role, operator: Equal, value: workload, effect: NoSchedule}`.
   - `observability` and `loadgen`: the same with `instruments`.
   - `data-layer`: no placement key. Patroni and etcd land on the `db` nodes through the taints (D216).
3. **Storage.** No `storageClassName` anywhere. The chart default `""` then resolves to `local-path` (D220).
4. **Other keys.** `dbReset.replicas: 2`. `grafana.anonymousViewer: true`. Every other key that `values-local.yaml` sets and Section F.2 of your context pass did not mark kind-specific is carried over with the same value. List each in the stop report.
5. **Resources.** None set, so the chart defaults apply, as on kind (P1).
6. `data-layer/values-eks.yaml` is a new file next to an unchanged chart. Templates, `values.yaml`, `files/` and `values-local.yaml` stay byte-identical (D83).

### 4.4 `infra/scripts/check-eks-values.sh` (D223)

1. For each of the five charts, render it twice with `helm template` (no cluster): once with `values-local.yaml`, once with `values-eks.yaml`, same release name and namespace as the bootstrap.
2. Extract every `image:` from every container, init container and hook in both renders with PyYAML. The two sets must be equal. Print `IMAGES: SAME` or `IMAGES: DIFFERENT` with the difference, per chart.
3. In the EKS render, also check:
   - every pod template except etcd and Patroni has exactly the `nodeSelector` and toleration of 4.3 item 2;
   - etcd and Patroni have none;
   - the string `node-role.kubernetes.io/control-plane` appears nowhere;
   - no `storageClassName` is set.
4. Exit 0 only when every chart passes. Read-only. `shellcheck` clean.

### 4.5 `infra/scripts/bootstrap-eks.sh` and `infra/scripts/lib/helm-release.sh`

1. `lib/helm-release.sh`: `release_state` and `needs_install`, with the same behaviour as in `bootstrap-local.sh:57-83`. `bootstrap-local.sh` itself is not changed.
2. `bootstrap-eks.sh`, in this order. Print a step header with the elapsed time (wall and monotonic) for every step, and write the same lines to `docs/evidence/p5-s2/bootstrap-<utc>.txt`.
   1. Source `lib/aws-lab.sh` and `lib/helm-release.sh`. Tools: `kubectl`, `helm`, `jq`, `python3`, `openssl`, `git`. `lab_guard`. `use_eks_kubeconfig`. Export `FYP_TARGET=eks`. Print the context and refuse unless it has the `arn:aws:eks:` prefix.
   2. `check-eks-values.sh`. Refuse on failure.
   3. Wait up to 180 s for 5 `Ready` nodes.
   4. `create-secrets.sh`.
   5. `helm install data-layer ... -n data -f infra/charts/data-layer/values-eks.yaml --disable-openapi-validation`, if `needs_install`.
   6. The Patroni wait, as `bootstrap-local.sh:123-148`: rollout status for etcd and Patroni, then one leader and two streaming members.
   7. `create-grafana-secret.sh`; `observability` install; rollout status for Prometheus and Grafana.
   8. `eks_apply infra/manifests/namespace-experiment.yaml`.
   9. `create-wallet-secrets.sh`; `db-routing` install; rollout status for HAProxy and PgBouncer.
   10. `wallet` install with `--timeout 10m`; rollout status for the four Deployments. The first pull of the wallet image goes through the NAT gateway, and the `db-init` hook has to finish inside the timeout.
   11. `loadgen` install with `--timeout 10m`; rollout status.
   12. `gate-snapshot.sh bootstrap-eks`.
   13. Node record to `docs/evidence/p5-s2/nodes-<utc>.txt`: for each node, its role, zone, instance type, `.status.allocatable`, the "Allocated resources" block of `kubectl describe node`, `.status.nodeInfo` (kubelet, OS image, kernel, container runtime), and every label whose key starts with `eks.amazonaws.com/`. Also every pod with its node, and `kubectl version -o json`.
   14. Print the total time, and the port-forward commands for Grafana and Prometheus with `KUBECONFIG=$HOME/.kube/fyp-eks`.
3. No Traefik and no `ingress` namespace.
4. Every `helm install` passes `--disable-openapi-validation` (D222). No `helm upgrade` anywhere. A release in any state other than absent or `deployed` stops the script with the hints `needs_install` prints (D176).
5. A second run with everything deployed installs nothing and changes no pod.
6. `shellcheck` clean.

### 4.6 `infra/scripts/eks-run.sh` (P3)

`eks-run.sh <script> [args...]`, where `<script>` is one of `loadgen-run.sh`, `pre-run-gate.sh`, `gate-snapshot.sh`, `routing-check.sh`, `switchover.sh`, `db-reset.sh`, `wallet-check.sh`, `node-clock-check.sh`, `prom-export.sh`. Anything else is refused.

1. Source `lib/aws-lab.sh` (which forces the `fyp-lab` profile and unsets credential variables). `lab_guard`. `use_eks_kubeconfig`. Refuse unless the context has the `arn:aws:eks:` prefix.
2. Export `FYP_TARGET=eks` and `EV_TAG=p5s2`.
3. `exec` the script with its arguments.

### 4.7 Item 84 and D224

1. **`suspend` before a run.** In `loadgen-run.sh`, before the reset: read `.spec.suspend` of CronJob `wallet/db-reset`. Anything but `true` is a `die`, naming the value. Record the value in the run's `meta.json`.
2. **Rows verdict on transfer rows.** The verdict at `:433-449` compares `transfer_rows` (rows with `kind = 'transfer'`) against the transfers. Before: `transfer_rows` is 0. After: acknowledged transfers <= `transfer_rows` <= acknowledged transfers plus those that may have committed (the same `maybe` set as today). Keep printing the total `transactions` count. Do not judge it.
3. **`switchover.sh`: three lag fields.** Before and after the switchover, print `lag`, `receive_lag` and `replay_lag` for every member, with `-` for a missing field. A missing field is never printed as 0.
4. **`switchover.sh`: cluster wall clock (D224).**
   - The `kubectl exec` that runs `patronictl switchover` runs a shell in the Patroni container. The shell prints the container's wall clock in nanoseconds just before `patronictl` and again just after it, then exits with `patronictl`'s exit code. First check that the Patroni image's `date` supports `+%s%N`; if not, use `python3 -c 'import time; print(time.time_ns())'` if the image has it, and report which.
   - Also print the pod name and its node.
   - Keep the host's wall-clock and monotonic lines as they are. They are the cross-check.
   - Output lines named `cluster_wall_ns_before=`, `cluster_wall_ns_after=`, `exec_pod=` and `exec_node=`, so `loadgen-run.sh` can parse them.
5. **`loadgen-run.sh`: the issue time on `t_s`.** For a switchover run, after the copy-out:
   - `issue_t_s = (cluster_wall_ns_before - start.wall_ns + start.mono_ns - schedule_start_mono_ns) / 1e9`, with `start` from `manifest.clocks.start`;
   - the same for `cluster_wall_ns_after`;
   - a cross-check: the wall-minus-monotonic offset of the `acks.jsonl` rows sent within 1 s of the issue, against `start.wall_ns - start.mono_ns`. Print the largest difference. A difference above 5 ms means the pod's wall clock stepped during the run: say so and do not judge it;
   - the host's issue time converted the same way, labelled "host clock, cross-check only".
   Print all four, and write them to `${EV}.issue-time.txt`. Commit the computation as part of the script, so a reader can rerun it.

### 4.8 `loadgen-run.sh`, other changes

1. `EV_TAG="${EV_TAG:-p4s7}"`, so kind runs keep their prefix and `eks-run.sh` sets `p5s2`.
2. The printed "kind timings" lines say "host timings are operational, not measurements" on both platforms.
3. **Environment metadata** in the `jq -n` object at `:212-221`:
   - `environment` (`eks` when `FYP_TARGET` is `eks`, otherwise `kind`);
   - `kubernetes_server_version` from `kubectl version -o json`;
   - for the nodes running `loadgen-0`, the current Patroni leader and the four services: instance type, zone, kubelet version, OS image, and the node image. Take the node image from the `eks.amazonaws.com/` labels if one names it; check in Phase B which labels exist. On kind these fields are the kind values, not blank.
   The step 1 cold-start record (`docs/evidence/p5-s1/cold-start.txt`) already holds the AMI release per session; Phase B's cold start writes a new line, and the stop report quotes it.
4. **Status poll:** wrap the `kubectl exec ... loadgen status` at `:260` in `timeout 20`. A timed-out poll counts as a failed poll, as today.
5. **Copy-out:**
   - Check `kubectl cp --help` for a `--retries` flag. If it has one, use it with 3 retries. Otherwise retry the whole `kubectl cp` up to 3 times, 10 s apart, removing a partial destination before each retry.
   - After the copy, compare the line count of `acks.jsonl` in the pod (`wc -l` through `exec`) with the local copy. Different counts are a failed copy.
   - If every attempt fails: print the exact manual copy command, say that the run's files are still in the pod, and exit non-zero. Do not print verdicts from a partial copy.
6. `shellcheck` clean. The step 7 verdict tests still pass on the step 7 run folders.

### 4.9 `infra/scripts/node-clock-check.sh`

1. For each node: start a short-lived pod pinned with `spec.nodeName` (pinning by name bypasses the scheduler, so the taints do not block it), using the busybox digest from `eks-smoke.sh:47`, with the host's root filesystem mounted read-only and the privileges `chroot` needs. Run `chroot /host chronyc tracking`. Delete the pod.
2. Create the pod with a `kubectl` verb that Section T showed makes no schema request (for example `kubectl run` with `--overrides`, case c37). If you use any other verb (`kubectl debug`, say), first show on kind with `-v=6` that it requests no `/openapi/` path.
3. Print one line per node: name, role, zone, reference ID, system time offset, RMS offset, leap status. Write the full output to `docs/evidence/p5-s2/clock-<label>-<utc>.txt`.
4. On kind, where nodes have no `chronyc`, print `chronyc: not available on <node>` and exit 0. On EKS, a node without a result is a failure.
5. Read-only apart from the probe pods. `shellcheck` clean.

### 4.10 `infra/scripts/prom-export.sh`

1. Arguments: `<label> <start-utc> <end-utc>`.
2. Start a port-forward to `monitoring/prometheus-0` on a free local port and stop it on every exit path.
3. For every panel query in `infra/charts/observability/files/dashboards/failover-overview.json`, and for the raw `patroni_xlog_location`, `patroni_xlog_replayed_location` and `patroni_replica` series, call `/api/v1/query_range` with step 5 s over the window. Write each result to `docs/evidence/<label>/series/` with an `index.tsv` (panel, expression, file, series count), as in step 7's `c18-dashboard-series/`.
4. Print the count of series per query, and a warning for any query that returned none.
5. Read-only. `shellcheck` clean.

## 5. Exit checks

Save every output under `docs/evidence/p5-s2/`. The user's screenshots go there too, named by check.

### Phase A, no AWS

1. **Static.** `shellcheck` and `bash -n` on every new and changed script. Every test of 4.1, 4.2 and 4.8 item 6 passes. `kubeconform -strict` on the five namespace manifests and on every chart rendered with `values-eks.yaml`.
2. **Sandbox checks** (kind sandbox, Section S rules, deleted after), each reported:
   - the verbs `node-clock-check.sh` uses, if any is outside Section T's list;
   - the `--retries` flag of `kubectl cp`, if you use it: one copy with it, showing the flag is accepted.
3. **Values.** `check-eks-values.sh` exits 0, and its output shows every check of 4.4.
4. **Kind regression** (on `fyp`, after the user approves):
   1. the three secret scripts with `FYP_TARGET` unset change nothing (the Secrets exist and are kept);
   2. `loadgen-run.sh steady 60`: the `suspend` check passes and is recorded, the reset and gate pass, the transfer-rows verdict passes, `environment` is `kind`;
   3. `loadgen-run.sh switchover 300`, labelled a rehearsal: `switchover.sh` prints the three lag fields and the cluster wall-clock lines, and every verdict passes;
   4. **the D224 conversion against ground truth:** on kind the host and the pod share a clock, so the host-based issue time is exact. Report `issue_t_s` (cluster) minus the host-based issue time. The difference should be the time from the host's stamp to the container's `date`, tens of milliseconds. Above 0.5 s, stop and report;
   5. `node-clock-check.sh` on kind: one `not available` line per node, exit 0, no probe pod left;
   6. `prom-export.sh` over the rehearsal's window: every panel query returns at least one series.
5. **Scope.** `git diff --stat ad7db94` lists only the files Section 4 names, the brief, the notes and the stop report. No template, `values.yaml`, `values-local.yaml`, `files/`, `bootstrap-local.sh`, `infra/loadgen/`, Terraform or kind config file appears.

### Phase B, one EKS session (user present; at least 2.5 hours on the timer)

6. **Up.** The user runs `eks-up.sh`. Record the cold start (wall, monotonic, AWS cross-check), the node table and the AMI release. This is step 1's confirming cycle (D210).
7. **Bootstrap.** The user runs `bootstrap-eks.sh`. Exit 0. Every release `deployed` at revision 1. Record the total time and each step's time. Name the slowest step.
8. **Placement.**
   - Patroni and etcd: one member each on `db-a`, `db-b` and `db-c`, in three zones.
   - Prometheus, Grafana and `loadgen-0` on `instruments`.
   - The four services, PgBouncer and HAProxy on `workload`.
   - Record where CoreDNS and the local-path provisioner landed (item 90), and each node's allocatable and allocated resources (from 4.5 item 2.13).
9. **Health on arm64.** Every pod `Ready` with 0 restarts. The running image digests equal the `values-eks.yaml` digests. 13 of 13 Prometheus targets `up`. Patroni: one leader, two `streaming`, one timeline. This is the project's first run on Graviton hardware (limitation 21).
10. **Idempotence.** The user runs `bootstrap-eks.sh` a second time: it installs nothing, and pod UIDs, restarts and Helm revisions are unchanged. It also runs every schema-sensitive call against a now-warm cache; record its time.
11. **Clocks before the runs.** `eks-run.sh node-clock-check.sh pre-runs` (with approval). Every node reports, and every leap status is `Normal`.
12. **Steady run, D133 test 1.** `eks-run.sh loadgen-run.sh steady 600` (with approval).
    - The `suspend` check, the reset and the gate pass.
    - 50 per second at 70/30; every request acknowledged.
    - `routing-check.sh steady`: `RESULT: PASS` (no HAProxy state change, `wretr` unchanged).
    - Every D208 verdict passes, the transfer-rows verdict included.
    - The services' pods did not restart.
13. **Switchover run, D133 test 2.** `eks-run.sh loadgen-run.sh switchover 300` (with approval).
    - Every D208 verdict passes: failures explained, recovered, every service served, money conserved, transfer rows bounded.
    - `${EV}.issue-time.txt`: the cluster issue time on `t_s`, the cross-check difference, and the host issue time as a cross-check.
    - Record the outage figures as in step 7's exit check 12: for `transfer` and `balance_read`, the count of non-acks, their error codes, first and last non-ack `t_s`, and the longest gap between acks. These are the first EKS numbers: one sample with untuned Patroni settings, not the baseline.
14. **Grafana (D209).** Start a port-forward and give the user the URL. The user sends screenshots over the switchover run's window: the role panel (panel 4) and the `Services during a run` row.
15. **Clocks after the runs.** `eks-run.sh node-clock-check.sh post-runs`. Report the error bound of the D224 issue time: the sum of the absolute offsets of the node that ran `patronictl` and the `instruments` node, before and after.
16. **Evidence.** `eks-run.sh prom-export.sh p5-s2/steady <start> <end>` and the same for the switchover window. Report the count of negative points in panel 5 for each window: item 83's second data point. Check that both run folders are under `docs/evidence/runs/`. Only then does the user go on.
17. **Down.** With at least 25 minutes on the timer, the user runs `eks-down.sh`. It uninstalls five releases, deletes every PVC, destroys the `cluster` root, and ends with `LEFTOVERS: NONE`. Record the destroy time.

**Session plan.** About 18 minutes for `eks-up.sh`, then the bootstrap and checks 7 to 11, the steady run (about 13 minutes with reset and gate), the switchover run (about 8 minutes), the exports, and about 9 minutes for `eks-down.sh`. If 25 minutes remain at any point before check 17, stop what is running and go straight to check 16 (whatever can still be exported) and check 17.

## 6. Phases and stops

### Phase A: code, no AWS

1. Commit this brief; start the P5-S2 notes with the context pass summary.
2. 4.1 to 4.10, one commit per section, each with its static checks.
3. Exit checks 1 to 5. Ask the user before each kind run in check 4.

**Stop 1:** report `docs/checkpoints/p5-s2-a.md`:
- the `eks_apply` trap mechanism and its test;
- the secret scripts' argument logs, both modes;
- every key carried into each `values-eks.yaml` (4.3 item 4);
- the `check-eks-values.sh` output;
- the Patroni image's clock command (4.7 item 4);
- the `kubectl cp` retry method;
- the kind regression results, with the D224 difference;
- any sandbox check made.

Tag `p5-s2-a-code`. The user pushes.

### Phase B: the EKS session

1. Exit checks 6 to 17, in order. Stop at the first failure, report it with its evidence, and wait. If the stack cannot be fixed inside the session, the user runs `eks-down.sh`; a cluster is never left up at session end.

**Stop 2:** report `docs/checkpoints/p5-s2-b.md` with every check, its evidence path and its verdict, the lab budget figure the user reads the next day (left as "to be read" until then), and a "for step 3" list of anything that surprised you. Tag `p5-s2-stack` once the user confirms.

## 7. Common mistakes

1. **Layering `values-local.yaml` under `values-eks.yaml`.** The kind `nodeSelector` key survives as `null` (Section 1 item 6).
2. **A client-side `apply -f`, `create -f` or `replace -f` against EKS without `--validate=false`.** It downloads 1.6 MB from `us-east-1` on a cold cache: the step 1 failure.
3. **Trusting `--server-side` alone to avoid the download.** It does not (Section T, s02 and s03).
4. **`helm upgrade` on EKS.** The bootstrap installs only (D176). `data-layer` is never upgraded (D83).
5. **Running a phase 4 script against EKS without `eks-run.sh`.** With `KUBECONFIG` unset, the scripts fall back to the kind cluster `fyp`, which exists.
6. **Using the host's monotonic clock to place an EKS event on `t_s`.** It has no relation to any clock in the cluster. Only wall clocks, through chrony, line up across machines.
7. **Reading a missing lag field as 0.**
8. **Setting `storageClassName: standard`, or `local-path` explicitly.** The default class is the contract (D220).
9. **A `Service` of type `LoadBalancer`, or installing Traefik.** A load balancer blocks `terraform destroy`.
10. **Placement keys in the `data-layer` templates.** D83.
11. **`eks-down.sh` before the evidence export.** Metrics and run files die with the cluster.
12. **Starting `eks-down.sh` with under 25 minutes left, or leaving a cluster up.**
13. **Changing `lab.tfvars.json` or the launch template between `eks-up.sh` and `eks-down.sh`.** A node replacement wipes that member's data (D220).
14. **Committing with `git add -A`.**

## 8. Brief corrections

### 21 Nov 2026, after your conflict list

1. Section 1 item 1: `main` is 2 commits ahead of origin (`4875b24` and `b98ddb7`, the context pass and its follow-up). The user pushes; Phase A does not depend on it.
2. Exit check 5: `docs/checkpoints/p5-s2-context.md` is an allowed file.
3. 4.2 item 3: with `FYP_TARGET` unset, `create-grafana-secret.sh`'s log equals its `ad7db94` log plus exactly one `config current-context` line before the first call (no request to the cluster, Section T case c01). The other two scripts reuse their existing call and stay byte-identical.
4. 4.2 items 1 and 2: any value of `FYP_TARGET` other than `eks` is treated exactly as unset, including the refusal of an `arn:aws:eks:` context.
5. Exit check 2 adds, in the kind sandbox with `-v=6`: `kubectl describe node`, `kubectl version -o json`, and `kubectl cp --retries` (that the flag exists, and the requests of one copy with it). `port-forward` is already measured (Section T, case c38: no `/openapi/` request); a pod target only skips the Service GET, so it is not measured again. Approved: the sandbox, and one read-only `kubectl exec` into `fyp`'s Patroni container to check `date +%s%N` (4.7 item 4).
6. Exit check 4, items 2 and 3: kind regression runs start as `EV_TAG=p5s2kind infra/scripts/loadgen-run.sh ...`. Approved in advance: the kind runs of exit check 4 items 1 to 6, on `fyp`, in order, stopping at the first failure.
7. 4.9: the probe pods run in namespace `experiment`, labelled `app.kubernetes.io/name=node-clock-check`, and the script waits until no pod with that label is left. `node-clock-check.sh` runs only between runs, never during a run, a reset or a switchover, so its pods never appear in a run's snapshots.
8. `${EV}.*` files, `${EV}.issue-time.txt` included, stay where `loadgen-run.sh` writes them (`docs/evidence/`, prefix from `EV_TAG`). Run folders stay in `docs/evidence/runs/`. Everything else goes under `docs/evidence/p5-s2/`.
9. 4.8 item 6: the step 7 verdict tests are `docs/evidence/p4-s7/b3-loadgen-run-tests/step7.py`, git-ignored, and stay there. The transfer-rows verdict is tested on the step 7 `db-*` files, which hold `transfer_rows`.
10. 4.8 item 4: `timeout 20 kubectl -n experiment exec loadgen-0 -- loadgen status` at `:260`, called directly, not through `lg`.
11. 4.1 item 1: the comment is at `aws-lab.sh:160-170`.

### 21 Nov 2026, after Stop 1

12. 4.7 item 5 (D224), the issue time on `t_s`: option 2 of `p5-s2-a.md` section 4. `issue_t_s` comes from loadgen-0's own wall-minus-monotonic offset: the median over `acks.jsonl` rows with a non-null `sent_at`, sent within 1 s of the cluster stamp. If fewer than 10 rows qualify, the window widens to 5 s and the output says so. The start-anchor value is printed beside it as the cross-check, with the difference. The same for the after stamp. One commit, with a test on the kind rehearsal's run folder that reproduces 120.497 s to within 1 ms. Reason: on kind on 21 Nov the start-anchor conversion was 496 ms off against the clockwatch ground truth (WSL wall-clock steps), and the near-issue offset was exact.

### 21 Nov 2026, Phase B, after exit check 6

13. `eks-up.sh` writes the kubeconfig with `--alias fyp-eks`, so the current context is `fyp-eks`, not an `arn:aws:eks:` name. Every EKS guard (4.2 item 2, 4.5 item 2.1, 4.6 item 1, and `node-clock-check.sh`) decides by the API server URL of the current context's cluster instead: EKS when it matches `^https://<host>.eks.amazonaws.com(:443)?/?$`, read with `kubectl config view --minify -o jsonpath={.clusters[0].cluster.server}` (kubeconfig only, no request). Each secret script's argument log with `FYP_TARGET` unset therefore gains that one `config view` line after its `config current-context` line (create-grafana-secret.sh: both lines before its first call), on top of correction 3.

### 21 Nov 2026, Phase B, after the failed copy-out

14. From this machine on 21 Nov, `kubectl exec` and `kubectl cp` streams to the EKS endpoint were slow (about 5 KB/s) and were cut after about 17 s, and `kubectl cp --retries=3` failed every time on a 12 MB run; plain GETs worked (1.6 MB in 8.2 s) and the WSL internet path was fast (25 MB in 1.0 s). Three changes:
    - `loadgen-run.sh` copy-out: each file of `runs/<run_id>` is fetched gzipped in 32 KiB chunks, one short `kubectl exec` per chunk (`gzip -nc FILE | tail -c +OFFSET | head -c 32768`), 4 at a time, each chunk retried up to 5 times; then every file's size and sha256 and the `acks.jsonl` line count are checked against the pod. Replaces `kubectl cp --retries=3` (4.8 item 5). A failed copy prints the `--finish` command instead of a manual copy.
    - `loadgen-run.sh --finish EV_PREFIX`: finishes a run whose driver stopped after the start (step 6 onwards), refusing unless loadgen-0 is idle with that run as its last run and no db-reset Job was created after the run started. Host clockwatch cannot be resumed: its exit check 5 is printed as NOT JUDGED.
    - `routing-check.sh steady-finish FILE` (a file Section 4 did not name): the end of an interrupted `steady` check, read later on the same HAProxy pod, with lastchg required to cover the time since the window start.

### 21 Nov 2026, Phase B, before the switchover run

15. `prom-export.sh`: if the port-forward fails twice before the first query is answered (two failed starts, or the first query failing twice), every query goes as a plain GET through the API server's pod proxy (`/api/v1/namespaces/monitoring/pods/prometheus-0:9090/proxy/api/v1/query_range`), which survives this link; up to 3 retries per query there too, each printed. `PROM_EXPORT_VIA=proxy` starts on the pod proxy. The final path is recorded in the summary and in `index.tsv`.
