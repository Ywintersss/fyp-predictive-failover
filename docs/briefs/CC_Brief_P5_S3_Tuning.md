# Claude Code brief: AWS phase step 3, reactive baseline tuning on EKS

Save as `docs/briefs/CC_Brief_P5_S3_Tuning.md` in `fyp-predictive-failover` (WSL). Written 23 Nov 2026 (Chat 31) from the AWS phase plan v1.3 (Section 5, step 3), the decision register (Volume 3 v1.4 plus the Chat 30 and Chat 31 decisions in Section 2), and your context pass `docs/checkpoints/p5-s3-context.md` (Sections A to L, Section V and the Docker addendum). The plan and the register live in the project's knowledge base, not in this repository, so everything you need from them is in this brief. Where this brief and the register differ, the register wins. Where this brief and the repository differ, stop and report.

---

## 0. How to work through this brief

1. Read the whole brief before changing anything. List every point where it conflicts with the repository, with your context pass or with itself, and wait for an answer before Phase A. Section 8 lists five things to confirm in that list. If there are no conflicts, say so and start.
2. Work in the three phases of Section 6, in order. Each phase ends at a stop: write the checkpoint report, commit it, and wait. Tags are named in Section 6.
3. Commits follow this repository's style (`<area>: <what> (Dxxx)`), one per numbered section of Section 4, named paths only (never `git add -A` or `.`). Annotated tags. Notes go in `docs/implementation-notes.md` under headings `## YYYY-MM-DD · P5-S3 · <phase>`. Evidence goes in the git-ignored `docs/evidence/p5-s3/`.
4. **AWS changes are the user's.** The user runs `eks-up.sh`, `bootstrap-eks.sh` and `eks-down.sh` in their own terminal. You may run, without asking: `terraform fmt` and `validate`; `eks-leftovers.sh`; read-only `aws ... describe-*`, `list-*` and `get-*` calls with the `fyp-lab` profile; read-only `kubectl` and `helm` calls against EKS. You run any script against EKS only through `eks-run.sh` (D229), and only after the user approves that run by name. You never run `terraform apply` or `destroy`, never pass `-auto-approve`, never push, and never change GitHub.
5. **Docker.** Docker Desktop is the only Docker engine on this machine (D236). Before any `docker` or `kind` command, follow the Docker rule in Section 9, every time.
6. **The kind cluster `fyp` exists** and is needed for the meeting 2 reruns. Phase B uses it only for the runs Section 5 names, after the user approves them. Do not delete or rebuild it. The only cluster you may create is the sandbox in Phase A.
7. **`CLAUDE.md` in the repository root is the user's.** It holds the Docker Desktop guardrail. Leave it untracked: never edit it, never `git add` it.
8. Do not change: any template under `infra/charts/*/templates/`; any file under `infra/charts/*/files/`; any chart's `values.yaml`, `values-local.yaml` or `values-eks.yaml`; `infra/loadgen/`; `infra/local/kind-fyp.yaml`; `bootstrap-local.sh`; the `network` or `cluster` Terraform roots; `lab.tfvars.json`. Section 4 names every file you may change or add.
9. Files keep LF endings and plain ASCII punctuation: straight quotes, no em or en dashes. The one exception is the `·` in notes headings.
10. When you are unsure between two readings, pick none: ask, or record both in the stop report.
11. Tool behaviour that a step depends on, and that neither this brief nor your context pass has measured, is checked in the sandbox before you rely on it (Section 5, exit check 2). Report each check.
12. After every script the user runs, ask for its last 5 lines and `echo $?`. A non-zero exit stops the sequence. The one exception: after a failed `eks-up.sh`, the user still runs `eks-down.sh`.
13. **Never thaw a frozen container.** No code path, test or manual step in this brief writes `0` to any `cgroup.freeze`. A frozen container is ended only by SIGKILL (Section 4.4).

## 1. Where things stand

From your context pass, HEAD `af10f4b` on 22 Nov 2026:

1. `main` is at `af10f4b` (annotated tag `p5-s2-stack`). `main`, `p5-s2-a-code` and `p5-s2-stack` are on origin. The context-pass commits (`p5-s3/0: context pass`, `c38955a p5-s3/0b: context pass, Section V`) are local, not pushed, not tagged.
2. Tools unchanged since step 2: helm 4.2.2, kubectl 1.36.2, kind 0.33.0, docker 29.1.3, jq 1.7, python3 3.12.3. No `crane`, `skopeo`, `regctl`, `oras` or `yq`.
3. **The fault.** Section F and Section V settled it:
   - Chaos Mesh `pod-kill` with `gracePeriod: 0` is a forced delete. The kubelet sends SIGTERM with a 2 s minimum, Patroni deletes its leader key, and a replica leads 1.7 s later with no `ttl` involvement (F1, F4). Rejected.
   - `container-kill` is a SIGKILL. The same container restarts in about 1 s, finds its own name in the key, takes it back and promotes itself: no failover (F2, F5). Rejected.
   - A freeze that is later thawed lets the old leader commit one acknowledged write that `pg_rewind` then discards (F3). Rejected.
   - A network partition makes the old leader demote itself at +10 to +12 s, and `pg_rewind` discards every write it acknowledged meanwhile (V.2: 85 and 100). Moved to phase 7.
   - **Freeze-then-kill** (V.1) is the step 3 fault: freeze the leader container's cgroup, never thaw, SIGKILL its PID 1 after another member leads. In four kind cases the lease expired 19.98 to 21.09 s (C3) and 30.41 s (C0) after the last keepalive, the new leader took the key 2.1 s after expiry, the old member always rejoined through `pg_rewind`, and 0 acknowledged writes were lost.
4. **The issuer.** `chaos-daemon` (privileged, `hostPID: true`) can find a container's PID 1 and cgroup through `/proc/*/cgroup` by container ID, freeze it through `/host-sys/fs/cgroup/<path>/cgroup.freeze`, and SIGKILL it (V.1 items 1 to 4). This works under any cgroup path layout, on two conditions: the reader is in the host cgroup namespace, and the node uses cgroup v2. Each Patroni container has two `patroni` processes; PID 1 is the one whose parent's `comm` is `containerd-shim`.
5. **AL2023 is untested.** The step 2 nodes run containerd 2.3.7, kernel 6.18.62 and the systemd cgroup driver (tree under `kubepods.slice`). Nothing records the cgroup version.
6. **Patroni settings.** A fresh `data-layer` bootstraps with `ttl`, `loop_wait`, `retry_timeout` and `maximum_lag_on_failover` absent from the DCS; Patroni applies 30, 10, 10 and 1 MiB (G.2). `patronictl edit-config --force -q -s ttl=.. -s loop_wait=.. -s retry_timeout=..` applies live in about 0.1 s with no restart, and the leader lease's TTL follows. Patroni silently adjusts a set that breaks `loop_wait + 2*retry_timeout <= ttl`.
7. **Chaos Mesh 2.8.8** (6 Nov 2026). Chart tarball sha256 `35f3caded3d33428d0864eb6d6ece97a5d859a1c0a6e49020fb4d07dd3676bdf` (index and download agree). Images on `ghcr.io`, both amd64 and arm64, pinned through the `image.tag` fields as `v2.8.8@sha256:...` (C.3). The chart regenerates its CA and certificates on every render (no `lookup`), so install once per cluster and never upgrade. Webhooks use `failurePolicy: Fail`, timeout 5 s, Service 443 to pod port 10250; every PodChaos create is refused until a controller pod serves them (D.4).
8. **Helm and the schema download.** `--disable-openapi-validation` removes every `/openapi/` request only without `--create-namespace`; with it, helm reads 1.6 MB (D.1, D.1b). Create the namespace first. The `crds/` files (23, 3.1 MB) are server-side applied before anything else, never client-validated, and stay behind after a failed install. The release Secret is about 600 KB and is read by every `helm status` and `helm list -A` (D.3).
9. **`loadgen` accepts only scenarios `steady` and `switchover`** (`cli.py:145`, `server.py:44`, `run.py:65`). `acks.jsonl` has no field naming the member that committed a row (H.5).
10. **Verdicts.** Exit check 2 and "failures explained" assume `switchover.sh` (`SIDE_RC`) and a 503 window with a +/-10 s margin (`WINDOW_MARGIN_NS`, `loadgen-run.sh:736`); "recovered" is gated on `mode == "switchover"` (`:807`). H.2 lists each.
11. **Steady-run stability** is recorded, not judged: `gate-snapshot.sh` records the Patroni timeline before and after, and nothing compares them (H.4).
12. **The link to `us-east-1`** (item 97): `exec`, `cp` and `port-forward` streams are cut after about 17 s, and each `exec` costs about 2.9 s. Any long read is chunked; any long action runs detached inside the cluster.
13. **OQ61.** `eks-up.sh:209-213` already calls `describe-nodegroup`, without `releaseVersion` or `amiType` (B.2, B.3).
14. **Session time** (K): one candidate is about 51 min (a 10-minute steady run at about 976 s end to end, three crash runs at about 650 s each, the config step and an export). Two candidates with overheads come to about 146 min.

## 2. Decisions this brief rests on

Earlier entries: D59 (kind timings are not measurements), D68 (record what Patroni reports, not what was requested), D83 (`data-layer` never changed or upgraded), D133 and D208 (acceptance tests and verdicts), D143 (context pass first), D176 (install only, no `helm upgrade`), D209 (screenshots for dashboards), D216 (node layout), D220 (local-path storage; no change to `lab.tfvars.json` or the launch template between `eks-up` and `eks-down`), D221 and D226 (`eks_apply`), D222 (`--disable-openapi-validation`), D223 (standalone `values-eks.yaml`), D224 (fault times from cluster wall clocks, placed on `t_s`), D229 (`eks-run.sh`), D231 (chunked copy-out).

Chosen by the user on 22 Nov 2026 (Chat 30):

| ID | Decision |
|---|---|
| D232 | The step 3 fault is freeze-then-kill: write 1 to the leader container's `cgroup.freeze`, wait until another member holds the leader key, then SIGKILL the frozen PID 1. Never thaw. The partition and its lost acknowledgements are recorded as a finding and move to phase 7. Amends the plan's "pod kill, grace 0" |
| D233 | The issuer is a `kubectl exec` into the `chaos-daemon` pod on the leader's node. It finds PID 1 and the cgroup by container ID through `/proc/*/cgroup` |
| D234 | Candidate order: C3 first (one steady run and three crash runs), C0 as the reference; C2 and then C1 only if C3 is unstable. Amends the plan's "C0 towards C3" search |
| D235 | The fault change is recorded for the write-up only |
| D236 | Docker Desktop is the only Docker engine; the Docker rule goes into every context pass and brief |

Chosen by the user on 23 Nov 2026 (Chat 31):

| ID | Decision |
|---|---|
| D237 | The issuer kills after a fixed delay of `ttl + 10 s` from the freeze (30 s at C3, 40 s at C0), not on a poll. It runs as a detached process inside `chaos-daemon`, so the laptop link cannot delay or stop the kill. After the run, Patroni's history proves that another member led before the kill. This is how D232's "wait until another member holds the leader key" is met |
| D238 | `loadgen-run.sh` gets a script mode `crash`. It passes scenario `switchover` to `loadgen` (no image rebuild) and records `fault_mode: freeze-kill` in the run metadata |
| D239 | The envelope starts at the freeze stamp and ends at the *done* time of the first transfer acknowledgement whose request was *sent* after the freeze was confirmed (`cgroup.events` shows `frozen 1`), all on `t_s`, rows matched by `request_id`. Each crash run also records the thesis MTTR (Table 3.3: from the first rejected write to the first new-leader acknowledgement) and step 2's "first ack after the last non-ack" as a cross-check |
| D240 | Chaos Mesh 2.8.8 from the tarball with sha256 checked; both images as `tag@digest` through `image.tag`; one controller replica on `instruments`; `chaos-daemon` on `db` nodes only; namespace through `eks_apply`; wait for the controller rollout; then one PodChaos that selects no pod, created and deleted, to prove the EKS control plane reaches the webhook on pod port 10250 |

Proposed in this brief by Claude, open to the user's veto at the conflict list:

| Item | Proposal |
|---|---|
| P1 | **Preflight.** `freeze-kill.sh --check` runs on a replica as the last step of `bootstrap-eks.sh`, before any run, and every crash run repeats the same checks before it freezes (4.4) |
| P2 | **Stability over the whole candidate.** The steady run gains a judged verdict (leader and timeline unchanged). `candidate-summary.sh` then reads `patronictl history` over the whole time a candidate was applied and counts any leader change that no issued fault explains as a spurious promotion (4.7). One 10-minute run alone is thin evidence for "stable" |
| P3 | **MTTR start point.** The done time of the first transfer whose request was sent at or after the freeze stamp and that ended without an acknowledgement. The sent time of that request is recorded beside it (4.6 item 5) |
| P4 | **Kind testing.** The issuer and the Chaos Mesh values are checked in a sandbox first. The end-to-end crash rehearsal runs on `fyp`, which keeps Chaos Mesh installed afterwards (phases 6 and 7 need it on kind). `fyp` is set back to C0 at the end, so the meeting 2 reruns run Patroni's default timing |
| P5 | **Grafana screenshots** owed from step 2 are taken over the window of the first C3 crash run. No dedicated switchover run |
| P6 | **Explicit settings.** `patroni-config.sh` always writes all three values, C0 included (30/10/10, recorded as "explicit, equal to the defaults"). `maximum_lag_on_failover` is not set and is recorded as the default, 1,048,576 bytes |
| P7 | **Chaos Mesh render check** lives in `chaos-mesh-install.sh` itself. `check-eks-values.sh` stays as it is: its "exactly nodeSelector and one toleration" rule does not fit a `db`-only DaemonSet (I.3) |

## 3. Scope

**In:** the OQ61 fix in `eks-up.sh`; `patroni-config.sh`; `chaos-mesh-install.sh`, its two values files and namespace manifest; the Chaos Mesh steps in `bootstrap-eks.sh`; `freeze-kill.sh`; the crash mode in `loadgen-run.sh` with its timing module; the judged steady-run stability verdict; `candidate-summary.sh`; `eks-run.sh`'s list and `EV_TAG`; the stale header comment in `loadgen-run.sh` (L.11); a sandbox check, a kind rehearsal on `fyp`, and one EKS session with C3 and C0.

**Out:** any chart template, `values.yaml`, `values-local.yaml`, `values-eks.yaml` or `files/` change (item 94, the checksum of `files/patroni.yml`, stays recorded and unfixed); a new `loadgen` image; Chaos Mesh experiments of any kind other than the one no-op PodChaos (no `pod-kill`, `container-kill`, NetworkChaos or StressChaos); phase 6 and phase 7 work; the application repository; the personal AWS account.

## 4. Specification

### 4.1 `infra/scripts/eks-up.sh` (OQ61)

1. Widen the existing `describe-nodegroup` loop at `:209-213`: add `releaseVersion` and `amiType` to `--query` and `releaseVersion=%s amiType=%s` to the awk format at `:212`. The values land in `aws-times-up-<stamp>.txt`, written with the cold start, after the Ready wait and before storage (D221's order).
2. No other change to `eks-up.sh`. `cold-start.txt` keeps its format.
3. `shellcheck` clean. Test the awk line offline against a saved `describe-nodegroup` JSON with both fields set and with one missing (prints `-`, never empty).

### 4.2 `infra/scripts/patroni-config.sh` (P6)

`patroni-config.sh <C0|C1|C2|C3>`.

1. Named sets, in the script:

   | Name | `ttl` | `loop_wait` | `retry_timeout` |
   |---|---|---|---|
   | C0 | 30 | 10 | 10 |
   | C1 | 20 | 5 | 5 |
   | C2 | 20 | 2 | 3 |
   | C3 | 20 | 1 | 3 |

   Before applying, refuse unless `ttl >= 20`, `loop_wait >= 1`, `retry_timeout >= 3` and `loop_wait + 2*retry_timeout <= ttl`.
2. Refuse while a run is in progress (`loadgen status` on `loadgen-0` is not idle). Check this with one short exec, wrapped in `timeout 20`.
3. Apply with one short exec into the current Patroni leader's container: `patronictl edit-config --force -q -s ttl=<t> -s loop_wait=<l> -s retry_timeout=<r>`.
4. Then poll, every 2 s for up to 40 s (a C0 loop is 10 s), until all three agree with the set:
   - Patroni's REST `/config` on every member, through the pod proxy (as `bootstrap-eks.sh` reads `/cluster`);
   - the etcd key `/service/fyp-pg/config` (`etcdctl get ... --print-value-only`, short exec into an etcd pod; the image has no shell);
   - the leader lease: `etcdctl get /service/fyp-pg/leader -w json` gives the lease ID, `etcdctl lease timetolive <hex id>` gives its granted TTL, which must equal `ttl`.
5. Record to `docs/evidence/p5-s3/patroni-config-<name>-<utc>.txt`: the set requested, `patronictl show-config`, the three readings above, the leader name, and `maximum_lag_on_failover` as read from `/config`, or `default (1048576)` when absent. The recorded values are what Patroni reports, not what was requested (D68).
6. Exit non-zero if any reading disagrees after 40 s. `shellcheck` clean.

### 4.3 Chaos Mesh (D240, P7)

Files: `infra/chaos-mesh/values-eks.yaml`, `infra/chaos-mesh/values-local.yaml`, `infra/manifests/namespace-chaos-mesh.yaml`, `infra/scripts/chaos-mesh-install.sh`. The chart tarball is cached under a git-ignored `infra/chaos-mesh/cache/` (add the path to `.gitignore`).

1. **Values.** Each file is standalone (D223). Both set `dashboard.create: false`, `dnsServer.create: false`, `chaosDaemon.runtime: containerd`, `chaosDaemon.socketPath: /run/containerd/containerd.sock`, `controllerManager.replicaCount: 1`, and the two image tags from Section 9 (`v2.8.8@sha256:...`). `values-eks.yaml` adds:
   - `controllerManager.nodeSelector: {fyp.io/role: instruments}` and one toleration `{key: fyp.io/role, operator: Equal, value: instruments, effect: NoSchedule}`;
   - `chaosDaemon.nodeSelector: {fyp.io/role: db}`, no toleration.

   `values-local.yaml` sets no placement. Everything else stays at the chart default; list in the stop report any default you considered changing and why you did not.
2. **`chaos-mesh-install.sh`**, with the `FYP_TARGET` switch of D225 (`eks`, or anything else meaning kind, with the same context refusals as the secret scripts):
   1. Fetch `https://charts.chaos-mesh.org/chaos-mesh-2.8.8.tgz` into the cache if it is not there. Check its sha256 against Section 9 every time, cached or not. Refuse on any difference.
   2. Render with `helm template` and the platform's values file. Refuse unless: the only images are the two pinned references; no Service has type `NodePort` or `LoadBalancer`; on EKS, the controller Deployment has exactly the placement of item 1 and the DaemonSet has exactly `nodeSelector {fyp.io/role: db}` and no toleration. Print `RENDER: OK` or the difference.
   3. Create the namespace from `namespace-chaos-mesh.yaml`: through `eks_apply` on EKS (D221, D226); with `kubectl apply -f` on kind. Never `--create-namespace`.
   4. If `needs_install` (`lib/helm-release.sh`) says so, `helm install chaos-mesh <tgz> -n chaos-mesh -f <values> --disable-openapi-validation`. No `helm upgrade` anywhere (D176): the chart regenerates its certificates on every render.
   5. `kubectl -n chaos-mesh rollout status deploy/chaos-controller-manager --timeout 300s`, then `rollout status ds/chaos-daemon`.
   6. **Webhook check.** Create one PodChaos (`action: pod-kill`, `mode: one`) in namespace `experiment` whose label selector matches no pod (for example `fyp.io/none: none`), through `eks_apply` on EKS and `kubectl apply --server-side` on kind. Success means the API server reached the webhook (a failure reads like D.4's `failed calling webhook`). Then delete it and print `WEBHOOK: OK`. Retry the create up to 3 times, 10 s apart, before failing.
   7. Record the release revision, the running image digests, and each Chaos Mesh pod with its node to `docs/evidence/p5-s3/chaos-mesh-<platform>-<utc>.txt`.
3. A second run with the release `deployed` installs nothing and still runs the webhook check. `shellcheck` clean.

### 4.4 `infra/scripts/freeze-kill.sh` (D232, D233, D237, P1)

The issuer. Every call is a short `kubectl exec` into the `chaos-daemon` pod on the target's node (`-c chaos-daemon`), with the in-container script passed through `sh -c`. Nothing is copied into the pod. Find the daemon pod by its label and `--field-selector spec.nodeName=<node>`; confirm the label and container name from the render.

Target checks, common to every mode: the pod is in namespace `data` and named `patroni-<n>`; take its node and container ID (`containerd://` stripped) from its status. Inside the daemon, find the process whose `/proc/<pid>/cgroup` contains the container ID and whose parent's `comm` is `containerd-shim`. Its cgroup directory is `/host-sys/fs/cgroup` plus the `0::` path from that file.

1. **`--check <pod>`** (preflight, freezes nothing). Prints and asserts:
   - `stat -fc %T /host-sys/fs/cgroup` is `cgroup2fs`;
   - exactly one PID 1 found, with `comm` `patroni`;
   - the daemon's own `/proc/self/cgroup` is a full path from the root (the host cgroup namespace, condition 1 of V.1);
   - `cgroup.freeze` and `cgroup.events` exist in the target directory, and `cgroup.events` shows `frozen 0`;
   - no `cgroup.events` on the node shows `frozen 1` (`grep -rl '^frozen 1'` over every `cgroup.events` under `/host-sys/fs/cgroup`; the tree's top differs between kind and AL2023, V.1);
   - the tools the detached script needs exist: `date +%s%N` (19 digits), `setsid`, `nohup`, a fractional `sleep`, and a writable `/tmp`.

   Prints `CHECK: PASS` or the first failure, and exits accordingly. On EKS it also records the node's cgroup facts (kernel, cgroup driver path prefix, the `0::` path) for the write-up.
2. **`--run <pod> --delay <s> --label <id>`.** Refuses unless the target is the current leader (Patroni `/cluster` through the pod proxy) and `--check`'s assertions pass in the same exec. Then it starts a detached process (`setsid nohup sh -c '...' </dev/null >/tmp/fyp-fk-<id>.out 2>&1 &`) and returns at once. The detached process, in order:
   1. re-reads the PID's cgroup line and refuses if it no longer holds the container ID;
   2. `freeze_wall_ns_before=$(date +%s%N)`, then `echo 1 > <dir>/cgroup.freeze`;
   3. polls `cgroup.events` every 10 ms for up to 2 s; on `frozen 1`, `freeze_confirmed_wall_ns=$(date +%s%N)`. If it never confirms, writes `freeze_confirmed=no` and continues: it still kills at the deadline and never thaws, and the run is invalid;
   4. `sleep <delay>` from the confirmed stamp (from the first stamp if unconfirmed);
   5. `kill_wall_ns_before=$(date +%s%N)`, `kill -KILL <pid>`, `kill_rc=$?`, `kill_wall_ns_after=$(date +%s%N)`;
   6. waits up to 5 s for `/proc/<pid>` and the cgroup directory to disappear, and prints `pid_gone_wall_ns=`;
   7. prints `exit_code=<n>` last (0 only if every step succeeded).

   Every line is `key=value`. The output also carries `target_pod=`, `target_node=`, `daemon_pod=`, `container_id=`, `pid=`, `cgroup_dir=` and `delay_s=`.
3. **`--result <label> <pod>`.** One short exec that prints the output file. `loadgen-run.sh` calls it every 5 s until `exit_code=` appears, up to `delay + 60 s`, and then stops waiting and fails the run.
4. **`--kill-frozen <pod>`.** Recovery only: if the target's cgroup shows `frozen 1` and no issuer is running for it, SIGKILL its PID 1 and print the same kill lines. This is the only way to end a frozen container that an interrupted issuer left behind. Never write 0 to `cgroup.freeze` instead.
5. The delay comes from the caller. `loadgen-run.sh` passes `ttl + 10` with `ttl` read from `/config` at the start of the run (D237). The delay must be below 50 s (the liveness probe can restart a frozen container from about 55 s, V.1); the script refuses anything larger.
6. Test without a cluster where you can: a fake `kubectl` that logs its arguments checks the exec targets and refusals; `grep` shows no `> *cgroup.freeze` write other than `echo 1`. `shellcheck` clean.

### 4.5 `loadgen-run.sh`: crash mode (D238)

1. New mode `crash`: `loadgen-run.sh crash [SECONDS]`, default 300. `--finish` re-reads it from the evidence file, as for the other modes.
2. Passes `--scenario switchover` to `loadgen start`. The run metadata records `script_mode: crash`, `fault_mode: freeze-kill`, `loadgen_scenario: switchover`, and the Patroni settings in force (`ttl`, `loop_wait`, `retry_timeout`, `maximum_lag_on_failover`) read from `/config` at the start of the run. Refuse if `/config` lacks `ttl`: run `patroni-config.sh` first.
3. At `FAULT_AFTER_S=120` (same guard as `SWITCHOVER_AFTER_S`), read the current leader, run `freeze-kill.sh --run <leader> --delay <ttl+10> --label <run id>`, then poll `--result`. Write every line to `${EV}.fault.txt`. `SIDE_RC` takes the issuer's `exit_code`.
4. **Fault times on `t_s` (D224).** Turn the conversion block at `:544-630` into a function that takes a file and a list of keys, unchanged in its method. Switchover runs pass `${EV}.switchover.txt` with `cluster_wall_ns_before` and `cluster_wall_ns_after`. Crash runs pass `${EV}.fault.txt` with `freeze_wall_ns_before`, `freeze_confirmed_wall_ns`, `kill_wall_ns_before` and `kill_wall_ns_after`. Both write `${EV}.issue-time.txt`. The switchover output must stay identical: rerun the function on the step 2 switchover run's evidence (0e96) and show the same numbers.
5. **Patroni's side, after the copy-out** (short reads only): `patronictl history` and `/cluster`; `kubectl logs --previous --since-time=<freeze - 60 s>` of the old leader's container (its lines up to the freeze); `kubectl logs --since-time` for the other two members, windowed from 60 s before the freeze to the end of the run. Write them to `${EV}.patroni/`. The new-leader row of `patronictl history` gives the promotion time; convert it to `t_s` with the same function. Confirm the timestamp's format and precision first.
6. **Verdicts for crash runs**, replacing the switchover-specific ones of H.2:
   - exit check 2: acknowledged before the fault, non-acks after it, acknowledged again; `SIDE_RC` 0; `freeze_confirmed_wall_ns` present; the services' pods unchanged;
   - **failover happened:** the leader after the run differs from the leader at the freeze, and the promotion time (item 5) is earlier than `kill_wall_ns_before`. If not, the old member may have reclaimed its key: FAIL;
   - **old member back:** by the end of the run it is a streaming replica on the new timeline;
   - failures explained: as for switchover runs, with the same allowed codes and the +/-10 s margin; report the window it found;
   - transfer rows match acknowledgements: unchanged, and a hard FAIL. A lost acknowledged write means the never-thaw guarantee broke;
   - money conserved, services served, recovered (last 60 s all ack): unchanged; "recovered" applies to `crash` as well as `switchover`.
7. The step 2 verdict tests still pass on the step 2 run folders.

### 4.6 `infra/scripts/lib/fault_timing.py` (D239, P3)

The envelope computation, in its own file so it can be tested. `loadgen-run.sh` calls it with `python3 -I` after the conversion. Input: `acks.jsonl`, the run manifest, `${EV}.issue-time.txt`. Output: `${EV}.envelope.txt` and a JSON copy.

1. Transfers only (`op` is the transfer op; confirm the field values).
2. **Selection:** the first transfer acknowledgement whose `sent` time on `t_s` is later than `freeze_confirmed` on `t_s`. The old leader is frozen from that point, so no later acknowledgement can be its (V.5).
3. **Envelope** = that acknowledgement's `done` time minus `freeze_before`, both on `t_s`. Print the `request_id`, the sent time and the done time.
4. **Sanity:** the selected acknowledgement's done time is later than the promotion time on `t_s` (4.5 item 5). If not, print `ENVELOPE: INVALID` and why.
5. **MTTR (Table 3.3, P3):** start = the done time of the first transfer whose sent time is at or after `freeze_before` and that ended without an acknowledgement; end = the envelope's end. Print the start request's sent time beside it.
6. **Cross-check:** step 2's method, the first transfer acknowledgement after the last transfer non-ack (`report.py:113-129`). Print it and its difference from item 3.
7. **Estimate:** print `ttl - loop_wait + 3.1` to `ttl + 3.1` seconds, labelled "estimate from Section V.1, not a measurement".
8. Also print the freeze-to-kill time, the freeze-confirmation gap (`freeze_confirmed - freeze_before`, expected well under a second) and the count of transfer non-acks by error code.
9. Tests in `infra/scripts/tests/fault-timing/`: synthetic acks with known answers, including (a) an acknowledgement sent between `freeze_before` and `freeze_confirmed` (must not be selected), (b) a request sent before the freeze and acknowledged after it (must not be selected), and (c) no new-leader acknowledgement at all (must report it, not crash).

### 4.7 Stability evidence (P2)

1. **Steady runs:** a judged verdict in `loadgen-run.sh steady`: the Patroni leader and timeline in the post-run snapshot equal those in the pre-run snapshot (`gate-snapshot.sh` already records both, H.4). Print `STABLE: PASS` or the change.
2. **`infra/scripts/candidate-summary.sh <name> <from-utc>`**: reads `patronictl history` (one short exec) and every `${EV}.fault.txt` from `<from-utc>` onward. For each timeline change since `<from-utc>`, prints its time, the new leader, and whether a crash run's freeze explains it (the change comes within `ttl + 15 s` after a freeze stamp). Any unexplained change is a spurious promotion. Prints `SPURIOUS: 0` or the list. Writes to `docs/evidence/p5-s3/candidate-<name>-<utc>.txt`.
3. A candidate is **stable** when its steady run passes every step 2 verdict, `STABLE: PASS` and `routing-check.sh steady`, and `candidate-summary.sh` reports `SPURIOUS: 0` over the whole time the candidate was applied.

### 4.8 `eks-run.sh`, `bootstrap-eks.sh` and the comment

1. `eks-run.sh`: add `patroni-config.sh`, `freeze-kill.sh` and `candidate-summary.sh` to the allowed list; `EV_TAG` becomes `p5s3`.
2. `bootstrap-eks.sh`, after the `loadgen` install and before the snapshot:
   1. `chaos-mesh-install.sh` with `FYP_TARGET=eks`;
   2. `freeze-kill.sh --check` on one Patroni replica (P1). Refuse on failure.

   Every other step stays as it is. A second run installs nothing and passes both new steps again.
3. `loadgen-run.sh` header lines 30-34: describe the chunked copy-out as the code and lines 68-74 do (L.11).

## 5. Exit checks

Save every output under `docs/evidence/p5-s3/`. The user's screenshots go there too, named by check.

### Phase A: code and sandbox, no AWS

1. **Static.** `shellcheck` and `bash -n` on every new and changed script. Every test of 4.1, 4.4, 4.5 item 4 and item 7, and 4.6 passes.
2. **Sandbox** (Docker rule first; `p5s3-sandbox` as in V.0: one control plane and three workers labelled with zones `sb-1a/1b/1c` and `fyp.io/role: db`; its own kubeconfig; `data-layer` and Chaos Mesh only; deleted at the end with the Docker rule repeated). Report each:
   1. `chaos-mesh-install.sh` with `values-local.yaml`: `RENDER: OK`, sha256 matched, `WEBHOOK: OK`; a second run installs nothing;
   2. the same render with `values-eks.yaml` (`helm template` only): the placement of 4.3 item 1;
   3. `patroni-config.sh C3`, then `C0`: every reading agrees, and the lease TTL follows (20, then 30);
   4. `freeze-kill.sh --check` on a replica: `CHECK: PASS`, with every tool present;
   5. `freeze-kill.sh --run` on the leader with C3 and `--delay 30`, with no exec open on the laptop side after the start: the detached process completes, `exit_code=0`, the confirmation gap is printed, another member leads, the old member rejoins through `pg_rewind`, and no `frozen 1` is left on the node;
   6. `--kill-frozen` on a replica you froze by hand for the test with `echo 1` (never thawed): the container is killed and restarts.
3. **Scope.** `git diff --stat af10f4b` lists only the files Section 4 names, the brief, the notes, `.gitignore` and the stop reports.

### Phase B: kind rehearsal on `fyp` (each run approved by the user; Docker rule first)

4. `chaos-mesh-install.sh` on `fyp`: `RENDER: OK`, `WEBHOOK: OK`. `freeze-kill.sh --check` on a replica: `CHECK: PASS`.
5. `EV_TAG=p5s3kind loadgen-run.sh steady 60` with `fyp` at its bootstrapped settings: every verdict passes, `STABLE: PASS`.
6. `EV_TAG=p5s3kind loadgen-run.sh switchover 300`: every verdict passes, and `${EV}.issue-time.txt` has the same form as step 2's.
7. `patroni-config.sh C3`, then `EV_TAG=p5s3kind loadgen-run.sh crash 300`: every crash verdict of 4.5 item 6 passes, and `${EV}.envelope.txt` is complete. Kind timings are not measurements (D59), and the WSL clock steps, so the envelope is printed and not judged.
8. `candidate-summary.sh C3 <from>`: one explained change, `SPURIOUS: 0`.
9. `patroni-config.sh C0` on `fyp`, so the meeting 2 reruns use the default timing. Record it.

### Phase C: one EKS session (user present)

**Before `eks-up.sh`,** the user reads the lab timer. Two candidates need at least 165 minutes; with 112 to 164 minutes, run C3 only; with less, do not start a run session. Every phase 4 script runs through `eks-run.sh`, each run approved by name.

10. **Up.** The user runs `eks-up.sh`. Record the cold start and the node table. `aws-times-up-*.txt` carries `releaseVersion` and `amiType` for all five node groups: OQ61 closed.
11. **Bootstrap.** The user runs `bootstrap-eks.sh`. Exit 0. Six releases at revision 1. Record each step's time; name the Chaos Mesh install's time.
12. **Chaos Mesh on EKS.** The controller on `instruments`, one `chaos-daemon` on each `db` node and none elsewhere, the running digests equal to Section 9, `WEBHOOK: OK`, `CHECK: PASS`. Record the AL2023 cgroup facts from the check. This is the first test of cgroup v2 freezing on AL2023.
13. **Clocks before.** `node-clock-check.sh pre-runs`. Every node reports, every leap status `Normal`.
14. **C3.**
    1. `patroni-config.sh C3`; record the start time of the candidate.
    2. `loadgen-run.sh steady 600`: every step 2 verdict, `STABLE: PASS`, `routing-check.sh steady` `RESULT: PASS`.
    3. `loadgen-run.sh crash 300`, three times. Each: every crash verdict passes, and `${EV}.envelope.txt` gives the envelope, MTTR, cross-check and estimate.
    4. **Grafana (D209, P5):** during the first crash run, a port-forward and the URL for the user. The user sends screenshots of the role panel (panel 4) and the `Services during a run` row over that run's window.
    5. `candidate-summary.sh C3 <start>`: `SPURIOUS: 0`.
    6. `prom-export.sh p5-s3/c3 <start> <end>`.
15. **C0**, only if the timer allows (the rule below): the same as check 14 with `C0`, without the screenshots.
16. **Clocks after.** `node-clock-check.sh post-runs`. Report the error bound of the fault times: the sum of the absolute offsets of the `db` node that ran the issuer and the `instruments` node, before and after.
17. **Evidence.** Every run folder under `docs/evidence/runs/`, every `${EV}.*` file, the Patroni logs and the exports are local before the user goes on.
18. **Down.** With at least 25 minutes on the timer, the user runs `eks-down.sh`: `LEFTOVERS: NONE`. Record the destroy time.

**Results to report at Stop 3,** per candidate: the `show-config` evidence; the steady run's verdicts; for each crash run, the envelope, MTTR, cross-check, freeze-to-kill time, promotion time, rejoin time and non-ack counts; the spurious count. Then: whether C3 is stable; if it is, its largest envelope and the provisional observation window (largest envelope + 60 s). If C3 is unstable, say so and stop: C2, then C1, go to a later session (D234).

**Session plan.** About 18 min up, 7 min bootstrap with Chaos Mesh, 2 min clocks, 51 min per candidate, 5 min screenshots, 9 min down: about 146 min for two candidates. If, when C3's block ends, less than 90 minutes remain, skip C0, go to checks 16 and 17, and destroy. At any point, if 25 minutes remain before check 18, stop what is running, export what you can, and destroy.

## 6. Phases and stops

### Phase A: code and sandbox

1. Commit this brief; start the P5-S3 notes with a summary of the context pass.
2. Commits in this order: 4.1 and 4.2 first (the OQ61 fix and `patroni-config.sh`, together or as two commits), then 4.3, 4.4, 4.5 with 4.6, 4.7, 4.8.
3. Exit checks 1 to 3.

**Stop 1:** `docs/checkpoints/p5-s3-a.md`: each sandbox check with its output; the detached-process method and how you confirmed it survived the exec; the Chaos Mesh defaults you kept; the five confirmations of Section 8. No tag.

### Phase B: kind rehearsal

1. Exit checks 4 to 9, each run approved by the user, stopping at the first failure.

**Stop 2:** `docs/checkpoints/p5-s3-b.md`: every check, its evidence path and verdict; the kind envelope figures labelled as kind timings. Tag `p5-s3-a-code`. The user pushes.

### Phase C: the EKS session

1. Exit checks 10 to 18, in order. Stop at the first failure, report it with its evidence, and wait. If it cannot be fixed inside the session, the user runs `eks-down.sh`. A cluster is never left up at session end.

**Stop 3:** `docs/checkpoints/p5-s3-c.md` with every check, its evidence path and verdict, the results above, the lab budget figure the user reads the next day ("to be read" until then), and a "for phase 6 and 7" list of anything that surprised you. Tag `p5-s3-baseline` once the user confirms.

## 7. Common mistakes

1. **Thawing a frozen container.** It commits acknowledged writes that `pg_rewind` then discards (F3). End a frozen container only with SIGKILL.
2. **Using `pod-kill` or `container-kill` for the envelope.** The first never involves `ttl`; the second never fails over.
3. **Killing before another member leads.** The restarted container finds its own name in the key and takes it back (F2). The delay is `ttl + 10 s`, and the "failover happened" verdict checks it.
4. **Freezing for 50 s or more.** The liveness probe restarts a frozen container from about 55 s, which turns the run into a different fault.
5. **Starting the envelope from the kill, or ending it at an acknowledgement's sent time.** It runs from the freeze to the done time.
6. **Matching rows by serial id.** After a failover the new leader reuses ids the old one acknowledged (V.0). Match by `request_id`.
7. **Reading a timeline change as a failover.** F2 and F5 changed the timeline with the same leader. Use the leader's name.
8. **`helm install --create-namespace`.** It brings back the 1.6 MB schema download.
9. **`helm upgrade` on Chaos Mesh.** It rotates every certificate.
10. **A long exec, watch or log stream from the laptop to EKS.** It is cut after about 17 s. Short reads, windowed with `--since-time`, or work done detached in the cluster.
11. **Assuming `ttl` from the candidate's name.** Read it from `/config` at the start of each run.
12. **Leaving `fyp` on C3.** The meeting 2 reruns expect Patroni's default timing.
13. **Any `docker` or `kind` command without the Docker rule.**
14. **Changing `lab.tfvars.json` or the launch template between `eks-up.sh` and `eks-down.sh`** (D220).
15. **Committing `CLAUDE.md`, or using `git add -A`.**

## 8. Confirm in your conflict list

1. `loadgen`'s scenario is only a label: `switchover` and `steady` produce the same load and the same report, apart from the name. If not, say what differs.
2. No verdict or report code assumes an outage of about 3 s (a constant, a window size, a gap limit). The 503 window is found from the data.
3. The `chaos-daemon` pod's label, container name and image: `setsid`, `nohup`, fractional `sleep`, a writable `/tmp`. If any is missing, propose the replacement before Phase A.
4. The `image.tag` keys for both images in the 2.8.8 `values.yaml`, and the PodChaos fields for a selector that matches nothing.
5. The `acks.jsonl` values for a transfer and for an acknowledgement, and the format of `patronictl history`'s timestamp.

## 9. Verbatim

```
DOCKER RULE (check before any docker or kind command)
1. Run `pgrep -f docker-desktop-user-distro` first. Do not touch the socket
   until it shows Docker Desktop is running. If it finds nothing, stop and ask
   the user to start Docker Desktop. Wait for the reply, then check again.
2. `docker info --format '{{.Name}} | {{.OperatingSystem}}'` must print
   "docker-desktop | Docker Desktop". Anything else: stop and report.
3. Repeat 1 and 2 before creating the sandbox and before deleting it. If the
   engine changed between checks, stop.
4. Never start, stop or restart Docker Desktop or any docker service. Never
   use sudo.
5. Record at the start and at the end: the engine name, `kind get clusters`,
   and the server address of kind-fyp in ~/.kube/config.

public.ecr.aws/i6w7o2q3/fyp/loadgen@sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce
public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2
public.ecr.aws/docker/library/busybox@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec

Chaos Mesh 2.8.8 chart tarball https://charts.chaos-mesh.org/chaos-mesh-2.8.8.tgz sha256 35f3caded3d33428d0864eb6d6ece97a5d859a1c0a6e49020fb4d07dd3676bdf
ghcr.io/chaos-mesh/chaos-mesh:v2.8.8@sha256:8d0cbda45236a51f8c1b572dd9abce990a086f3267ecd767a55b93ea57eb1595
ghcr.io/chaos-mesh/chaos-daemon:v2.8.8@sha256:adbc4fb417ff425a449e904de582acaf72a7add0b465ee1e0545f9be94564443
```

## 10. Brief corrections

### 23 Nov 2026, after your conflict list

1. 4.5 item 4: move the D224 conversion into `infra/scripts/lib/issue_time.py`, called by both run modes. You may edit `infra/scripts/tests/issue-time/run.sh` to point at it. The test must still reproduce the 0e96 issue times to the same digits. `lib/fault_timing.py` (4.6) stays a separate file.
2. 4.5 item 7: add the step 7 verdict tests as a committed test under `infra/scripts/tests/step7-verdicts/`. The run folders it reads are git-ignored, so when they are missing the test prints `SKIP: evidence not present` and exits 0. It never passes silently on missing data.
3. Exit check 2, the sandbox:
   1. create namespace `experiment` there with `kubectl create ns experiment`, for the webhook check only;
   2. `patroni-config.sh`'s run check (4.2 item 2): when `FYP_TARGET` is not `eks`, a NotFound for `experiment/loadgen-0` prints `no load generator: treated as idle`. On EKS a missing `loadgen-0` means a broken stack, so any error, NotFound included, refuses. Any other error refuses on both platforms.
4. Evidence paths: `bootstrap-eks.sh` and `node-clock-check.sh` take their folder from `EV_DIR_NAME` (default `p5-s2`), which `eks-run.sh` and `bootstrap-eks.sh` set to `p5-s3`. `node-clock-check.sh` joins Section 4's list for this change only. Before Phase A, `grep -rn 'p5-s2' infra/scripts` and list every other hard-coded step 2 path with your proposal; change none without an answer.
5. Exit check 3: diff from `af10f4b`. `docs/checkpoints/p5-s3-context.md` is an expected file.
6. A real freeze on AL2023 before any run. `freeze-kill.sh` gains a mode `--drill <pod>`. It refuses the current leader. It freezes the replica through the same detached path as `--run`, waits for `frozen 1`, kills after 5 s, and then waits up to 120 s for the member to stream again. It prints the same `key=value` lines and `DRILL: PASS`. `bootstrap-eks.sh` runs `--check` and then `--drill` on the same replica, and refuses on failure. Exit checks 2 (replacing item 6's manual freeze), 4 and 12 run the drill too. That replica's `restartCount` of 1 is expected: record it, do not count it as a fault. `--kill-frozen` stays for recovery only.
7. D239 and `request_id`: matching by `request_id` applies inside `acks.jsonl` only (selection and cross-check). "Transfer rows match acknowledgements" stays a count. Its weakness goes in the Stop 1 notes: one lost acknowledged write and one committed write that was never acknowledged cancel out, and the count still passes. Phase 7's partition fault loses writes by design, so the thesis's data-loss metric needs a per-row identity. Read-only on `fyp`, with `psql \d`: does any wallet table carry the client's request id or an idempotency key? Report the column names. Change nothing.
8. 4.6, a third thesis metric: also print the disruption window (Table 3.3). It runs from the done time of the last transfer acknowledged before `freeze_before` to the envelope's end. Add it to the tests.
9. `loadgen-run.sh:662-664`: the "exit check 1 applies to steady runs" note covers `crash` as well.
10. Phase B starts with the Docker rule and a read-only `kubectl --context kind-fyp get pods -A`. Report the stack's state before exit check 4.
11. P1 to P7 stand as written.

### 23 Nov 2026, after your grep list

12. Step folder names come from one place. `lib/aws-lab.sh` sets `: "${FYP_EV_STEP:=p5-s3}"`, and `EV_DIR_NAME` and `EV_TAG` both derive from it (`p5-s3` and `p5s3`). `eks-run.sh` and `bootstrap-eks.sh` export both. `lib/aws-lab.sh` joins Section 4's list for this change only. A later step then changes one line. `node-clock-check.sh` and `bootstrap-eks.sh` keep the default `p5-s2` when nothing sets `EV_DIR_NAME`.
13. Grep rows 2, 4, 6 and 7: yes, update each comment in the same commit as its code. Rows 8, 9 and 10: leave them.
14. The `p5-s1` paths stay as they are. `cold-start.txt` and `destroy.txt` are shared, append-only records across cycles, and the stop reports cite their paths. `eks-up.sh` changes only as 4.1 says. `eks-down.sh` and `eks-smoke.sh` do not change.
12. The `p5-s2` grep (answer to correction 4): update the comments at `node-clock-check.sh:21`, `bootstrap-eks.sh:19` and `:31`, `eks-run.sh:11`, and `loadgen-run.sh:49` and `:88`, in the same commits as the code they describe. `eks-run.sh` also exports `EV_DIR_NAME=p5-s3`. Leave the `p4s7` default, the `--finish` example, the `prom-export.sh` examples and the `tests/issue-time` fixture as they are. `eks-up.sh` and `eks-down.sh` keep writing to `docs/evidence/p5-s1/`: `cold-start.txt` and `destroy.txt` are append-only logs across every cycle. The stop reports cite those paths.

### 23 Nov 2026, after your grep list

12. Step folder names come from one place. `lib/aws-lab.sh` sets `: "${FYP_EV_STEP:=p5-s3}"`, and `EV_DIR_NAME` and `EV_TAG` both derive from it (`p5-s3` and `p5s3`). `eks-run.sh` and `bootstrap-eks.sh` export both. `lib/aws-lab.sh` joins Section 4's list for this change only. A later step then changes one line. `node-clock-check.sh` and `bootstrap-eks.sh` keep the default `p5-s2` when nothing sets `EV_DIR_NAME`.
13. Grep rows 2, 4, 6 and 7: yes, update each comment in the same commit as its code. Rows 8, 9 and 10: leave them.
14. The `p5-s1` paths stay as they are. `cold-start.txt` and `destroy.txt` are shared, append-only records across cycles, and the stop reports cite their paths. `eks-up.sh` changes only as 4.1 says. `eks-down.sh` and `eks-smoke.sh` do not change.
15. Phase A runs without the user present. Stop only for: the Docker rule failing; a conflict that would change a file outside Section 4 and these corrections, or a decision in Section 2; or Stop 1. For any other question, record it with your proposed answer in the Stop 1 report, take the safer reading, and carry on with work it does not block.

### 23 Nov 2026, after Stop 1

16. Your reading of corrections 12 to 14 is right; the repeat came from two sessions writing the same answers.
17. Both Chaos Mesh rollout waits become 600 s.
18. Judge the envelope on EKS: when FYP_TARGET=eks, ENVELOPE: INVALID or NONE is a FAIL verdict, the run exits non-zero and does not count as one of the candidate's three. On kind it stays printed, not judged.
19. Build the per-row loss check now, before Phase B. New verdict in loadgen-run.sh for all three modes; the count verdict stays.
    1. Database, one short exec in timeout 20 on the rows verdict's path: count and md5 of the sorted lower-case transactions.id of every kind='transfer' row.
    2. acks.jsonl: the same over the acknowledged transfers' request_id.
    3. Equal: ROWS BY ID: PASS, data loss 0.
    4. Different: fetch the DB ids in chunks (keyset by id, at most 2,000 per exec, each in timeout 20) into ${EV}.row-ids/, then compute (a) acked but missing (the thesis data-loss metric) and (b) present but never acked. FAIL if (a) is not empty, or if any id in (b) is not a transfer the run sent and saw end without an ack. Print both counts; write both lists to evidence.
    5. Record data_loss per run in ${EV}.envelope.txt for crash runs and in the verdict output for every run.
    6. First confirm the reset leaves transactions holding only the current run's rows, and that the id format matches request_id (case, hyphens). If either is false, stop and report.
    7. Tests in infra/scripts/tests/row-identity/: equal sets; one acked id missing (FAIL); one committed id never acked (PASS); one DB id the run never sent (FAIL); a chunked fetch across a chunk boundary.
20. Bootstrap budget is 10 min. Two candidates come to about 149 min; the 165-minute rule stands. C0 stays in the EKS session.
21. Phase B is approved in advance: exit checks 4 to 9 on fyp, in order, stopping at the first failure, after the item 19 commit and its tests pass. ROWS BY ID: PASS is required on the steady, switchover and crash runs. Correction 15's unattended rule applies to Phase B too. Then Stop 2 as written.

### 23 Nov 2026, Phase C (EKS session)

22. For this session only, Claude Code runs bootstrap-eks.sh itself (exit checks 11 and 12). eks-up.sh and eks-down.sh stay the user's.
23. Approved in advance, in order: bootstrap-eks.sh; then through eks-run.sh: node-clock-check.sh pre-runs; for C3: patroni-config.sh C3, loadgen-run.sh steady 600, loadgen-run.sh crash 300 three times, candidate-summary.sh C3 <start>, prom-export.sh p5-s3/c3 <start> <end>; the same for C0 if the timer rule allows; node-clock-check.sh post-runs. Read-only kubectl, helm and aws calls and the Grafana port-forward need no approval.
24. Time comes from the lab end time. eks-down.sh must start by end minus 25 minutes. C0 starts only if at least 90 minutes remain when C3's block ends. Tell the user in plain words when to run eks-down.sh, at the latest 35 minutes before the end.
25. Failures, while the user is away:
    1. Stop every run, export what exists (exit check 17) and report for: a failed bootstrap, check or drill; data loss above 0; "failover happened" or "old member back" failing; SPURIOUS above 0; a frozen container that --kill-frozen cannot end.
    2. One replacement crash run per candidate (at most four crash runs for that candidate) is allowed when a run fails only on ENVELOPE not OK, on the copy-out, or on a pre-run gate that passes on a second try. Report the failed run in Stop 3.
    3. If the user has not answered a stop within 15 minutes and the eks-down deadline is less than 45 minutes away, finish the exports and tell the user to run eks-down.sh.
26. The Grafana screenshots (exit check 14.4) do not block the session. Start the port-forward, give the user the URL and the first C3 crash run's exact window in UTC and +08, and remind them before telling them to run eks-down.sh. If none are taken, Stop 3 records them as still owed.
27. Stop 3 also explains the balance-read 503s of kind run 0b32 and the EKS crash runs: where balance reads are routed (service, PgBouncer pool, HAProxy backend), read-only, and why a frozen leader makes them fail.

### 23 Nov 2026, after Phase C session 1 (aborted at bootstrap step 10)

eks-down.sh finished: 13 destroyed, apply 579.7 s wall clock, output ends with LEFTOVERS: NONE. Correction 15's unattended rule applies: stop only for the Docker rule failing, a change outside the files named below, or the stop report. No AWS calls except read-only ones. Do not touch fyp.

28. Abort record. Write docs/checkpoints/p5-s3-c1.md: the timeline (eks-up, bootstrap steps 1 to 9 with times, the step 10 failure, the destroy), evidence paths, cluster time used, and OQ61: quote the releaseVersion and amiType lines from tonight's aws-times-up-*.txt. If all five node groups have both fields, say "OQ61 closed".
29. The hook gap, in order:
    a. Confirm from Helm 4.2.2's source (file:line) that hooks are built with schema validation forced on, whatever --disable-openapi-validation says, and that wallet's db-init is the only hook in any chart bootstrap-eks.sh installs.
    b. The fix in bootstrap-eks.sh only (no chart, values or bootstrap-local.sh change): render only the hook (helm template ... --show-only templates/db-init-job.yaml with values-eks.yaml, same release name and namespace), apply it through eks_apply, wait for the Job to complete (timeout 10 min, the first wallet image pull goes through NAT), then helm install wallet --no-hooks --disable-openapi-validation. First list every object the hook uses and show none comes from the wallet release's main manifest; if one does, stop and report. Rerun behaviour: release deployed, skip both; release absent and a completed db-init Job from the same render present, skip the Job and install; a failed Job, stop with the recovery commands. Clean up the Job after success the way the hook's delete policy did, and say how.
    c. Kind sandbox (Docker rule first; p5s3-sandbox with the five charts' dependencies as needed, behind the logging forwarder of step 2's Section S): the whole wallet step makes 0 /openapi/ requests; db-init's work is done; the four services are Ready; a second run installs nothing. Delete the sandbox at the end, Docker rule again.
    d. Pre-approved: if a, b and c all pass, commit the change (one commit, "bootstrap-eks: wallet hook through eks_apply (OQ64)") with a fake-kubectl/fake-helm argument test under infra/scripts/tests/. If any fails, commit nothing and report.
30. Link probe, pre-approved, read-only: as bootstrap-eks.sh's first step after the context check, one timed `kubectl get --raw` of about 1 to 2 MB (your choice of path, request timeout 120 s). Print the size, the seconds and KB/s, and write them to the bootstrap log. Advisory only: it never fails the bootstrap. Below 100 KB/s, print a warning that copy-outs and exports will be slow. Same commit as 29d or its own.
31. In the same report, your view on the slow link: tonight's 30 to 70 KB/s against 195 KB/s on 22 Nov. Which Phase C steps read a lot over it (copy-outs, exports, logs), and does any need a longer timeout or smaller chunks? Propose; change nothing for this item.

Corrections 22 to 27 still stand for the next EKS session, which starts from a fresh eks-up and a full bootstrap. Report 28 to 31 in p5-s3-c1.md, commit it, and wait.

### 24 Nov 2026, after c1

32. **OQ64 is accepted as D246.** Commit `84a5f97` stands. In the docs commit:
    1. add D246 to the repository's decision log (your parked item 2);
    2. add a line to `docs/implementation-notes.md` saying that `wallet` is never upgraded on EKS. An upgrade on purpose passes `--no-hooks` and runs db-init the way step 10 does (parked item 1).

33. **The 17 s cut, and changes to c1 Section 3.**
    1. Exec, cp and port-forward streams are cut after about 17 s (item 97), so a longer client timeout cannot help them. Plain GETs are not cut: on 23 Nov the `/openapi/v2` GETs took 35 s and 85 s and finished. `kubectl logs` without `-f`, `get --raw` and pod-proxy GETs count as plain GETs. Each exec has to be small enough to finish well inside the cut.
    2. Exec throughput is limited per stream. On 21 Nov one stream got about 5 KB/s and four together got 23.9 KB/s. Never reduce the number of workers because the link is slow.
    3. Proposal 1 (`TIMEOUT_S` 90, 2 workers) and proposal 2 (`timeout 60`) are rejected. Correction 34 replaces them. Proposal 3 (Patroni logs, `timeout 90`, print each file's size) is accepted. Proposal 5 (open Grafana early in the steady run) is accepted as a session procedure. Proposal 6 stands.
    4. The step 1 GET probe (correction 30) measures the wrong rate for copy-outs: on 21 Nov a GET ran at 195 KB/s while each exec stream ran at about 6 KB/s. Keep it as written, with one change: when it fails at its 120 s timeout, print `LINK PROBE: below 13 KB/s (timed out)` and the warning, instead of an empty rate.

34. **Size-based reads over exec**, in `loadgen-run.sh` and a new `infra/scripts/link-probe.sh`:
    1. **Copy-out (`fetch_run`).** The aim is that each exec finishes in about 10 s. Chunks start at 32 KiB and never grow beyond that. If a chunk takes longer than 10 s, or fails on a cut or a timeout, later chunks use half the size, down to a floor of 4 KiB. A chunk that is retried uses the current size, so chunks are byte ranges, not fixed indices. Set the per-chunk timeout to 15 s, below the cut. Keep 5 tries per chunk, 4 workers, and the existing integrity check on the assembled file. A `COPY_WORKERS` env override (1 to 8, default 4) is allowed for the rehearsal. Print the final chunk size, the number of retries and the total bytes per second.
    2. **Keyset fetch (correction 19.4).** Start at 500 ids per exec (about 18 KB), with `timeout 15`, and apply the same halving rule down to a floor of 100 ids.
    3. **Patroni logs.** `timeout 90`, and print each file's size (proposal 3).
    4. **`link-probe.sh`** runs through `eks-run.sh` (add it to the allowed list) and on kind. It reports two figures:
       - the plain GET rate (as correction 30);
       - the exec rate: one exec stream, then 4 at once, each reading 32 KiB of incompressible data from `experiment/loadgen-0` through the same read path the copy-out uses. Confirm that the pod has the tools first.

       It prints `LINK PROBE: GET <x> KB/s; EXEC 1 stream <y> KB/s, 4 streams <z> KB/s together` and a `COPY-OUT ESTIMATE: <m> min per candidate` computed from the 4-stream figure and 4.6 MB gzipped per candidate. Advisory only; it always exits 0.
    5. `bootstrap-eks.sh` runs `link-probe.sh` once as its last step, after the drill. It is advisory and never fails the bootstrap.
    6. Every existing suite still passes: the step 2 and step 7 verdict tests, row identity, fault timing, issue time, wallet hook. Add fake-kubectl tests for the halving rule (a slow chunk, a cut chunk, the floor, a retry at a smaller size across a range boundary) and for the keyset sizes.

35. **Rehearsal behind a simulated slow link, in a kind sandbox.** Pre-approved; nothing in it touches AWS.
    1. Docker rule first, before creating the sandbox and before deleting it (Section 9). `fyp` is not touched: no command against `kind-fyp` other than the Docker rule's records.
    2. Sandbox `p5s3-link`: one control plane and one worker. Use its own kubeconfig file in a scratch directory, never `~/.kube/config`. Namespace `experiment`. A pod `loadgen-0` running the pinned loadgen image (Section 9) with its command replaced by a sleep, so the tools match the real pod. Copy in, at full speed, a real run folder from `docs/evidence/runs/`: the largest steady run you have, and a crash run (0b32). If the folder layout `fetch_run` expects needs more than that, cut `fetch_run` out into a harness the way `wallet-step.sh` was cut, and say so.
    3. **The link simulator**, committed under `infra/scripts/tests/link-sim/`. Python stdlib only, no sudo, no `tc`. The path is client, then the simulator, then `kubectl proxy`, then the API server. The simulator:
       - limits each TCP connection to R KB/s each way;
       - caps the total of all connections at A KB/s;
       - closes any connection whose first request asks for an HTTP upgrade (exec, cp, port-forward) 17 s after it opened, and leaves plain GETs uncut;
       - logs one line per connection: path, upgrade yes or no, bytes, seconds, and whether it was cut.

       First confirm that exec works through `kubectl proxy` at all. If it doesn't, stop the rehearsal, report, and commit only what correction 34 has already passed.
    4. **Profiles:**

       | Profile | R per stream | A total | Like |
       |---|---|---|---|
       | 21nov | 6 KB/s | 24 KB/s | the 21 Nov copy-out |
       | slow | 1.5 KB/s | 8 KB/s | about 4 times slower |
       | worst | 0.75 KB/s | 4 KB/s | about 8 times slower, as the 23 Nov GETs suggest |

    5. **For each profile:**
       1. run `link-probe.sh`, and check that its exec figures are within 25% of R and A;
       2. copy out the steady folder and the crash folder with the old code (a control taken from `p5-s3-a-code`, capped at 15 min) and with the new code;
       3. record pass or fail, wall time, retries, final chunk size, and whether the checksum matches;
       4. on `slow`, also run the new code with `COPY_WORKERS` set to 4 and to 6.

       What the arithmetic expects: the old code fails on `worst`, because 32 KiB at 0.75 KB/s takes about 43 s, longer than the cut. The new code passes all three profiles. If either result differs, explain why before committing.
    6. Delete the sandbox, with the Docker rule repeated. Stop the simulator and `kubectl proxy` by pid only. Never use `pkill -f` patterns, which ended your own shell on 23 Nov.
    7. **Commit.** If corrections 34 and 35 pass, make one commit for the code, the tests and `link-sim`. Otherwise commit nothing from 34 and 35, and report.

36. **Session 2 changes** (they stand for the next EKS session, which still starts from a fresh `eks-up.sh` and a full bootstrap):
    1. Correction 23's list gains `link-probe.sh`, run through `eks-run.sh` before each candidate's `patroni-config.sh`.
    2. **Time rule.** Each candidate's block is 51 min plus (`COPY-OUT ESTIMATE` minus 3 min), taken from the probe just before that candidate. Correction 24's rules apply to that larger block. If the 4-stream exec rate is below 3 KB/s, start no candidate, finish the exports, and tell me to run `eks-down.sh`.
    3. When a stop ends the session, the message that reports it also gives me the `eks-down.sh` command and the deadline (your parked item 4).

37. **How to work today.**
    1. Correction 15's unattended rule applies. Stop only if the Docker rule fails, or if a change would touch a file outside this list or a decision in Section 2. Record any other question with your proposed answer, take the safer reading, and carry on.
    2. Files you may change or add: `loadgen-run.sh`, `bootstrap-eks.sh`, `link-probe.sh` (new), `eks-run.sh`, the test folders named above, `docs/implementation-notes.md`, the decision log, the brief's Section 10 and the checkpoint. Nothing under `infra/charts/` and no values files (D83).
    3. No push and no tag. `CLAUDE.md` stays untracked.
    4. **End at `docs/checkpoints/p5-s3-c2.md`.** It has:
       - each correction and its result;
       - the profile table with every figure;
       - how accurate the probe was;
       - the defaults you settled on;
       - the time-rule table for 4-stream rates of 24, 10, 5 and 3 KB/s;
       - the fidelity gap: what the simulator assumes about the real link, which is unmeasured;
       - every parked question with your proposed answer.

       Commit it and wait.

### 24 Nov 2026, after c2

38. **Answers to c2's parked questions.**
    1. Option (a): commit the c2 code, with correction 39 on top. The `worst` failure comes from correction 35's simulator spec, which throttled plain GETs per connection. That contradicts 21 Nov, when a plain GET ran at 195 KB/s beside exec streams at about 6 KB/s. Record this in the `link-sim` README.
    2. The 10 s websocket close: the probe measures both protocols (39.3). `kubectl proxy` was in the sandbox path but is not in the EKS path, so the close may be a sandbox effect.
    3. Yes, an estimate that includes setup (39.2). Correction 36.2 uses it.
    4. Workers come from the probe's recommendation (39.4).
    5. The keyset fetch stays in `loadgen-run.sh` for now. Note it in the implementation notes.
    6. D246 stays in the notes' "Register IDs" line. Correction 32.1 assumed a decision-log file that does not exist.
    7, 8, 10, 13 and 14: keep as proposed. 11: noted.
    9. Your reading is confirmed for C0: it starts only if at least 90 + (E - 3) min remain when C3's block ends. The 165-minute check before `eks-up.sh` stays at 165, because E only exists after the bootstrap's probe.
    12. Confirmed: judge the 4-stream figure against min(4R, A).

39. **Part A, offline, before anything else.**
    1. **Halve only on a failed try** (a cut, a timeout, a short read, a kubectl error). A slow success keeps its size. This applies to both the copy-out (floor 4 KiB, timeout 15 s) and the keyset (floor 100). On `slow`, 8 KiB chunks took 11.2 s and succeeded, and pushing them down to 4 KiB cut throughput from about 2.9 to 2.0 KB/s. Update the tests: a slow chunk keeps its size, a failed chunk halves.
    2. **Estimate with setup.** From the 1-stream probe, take the time to first byte T and the stream rate r. Choose S as the largest of 32, 16, 8 and 4 KiB with T + S/r <= 12 s. The total rate is min(W * S / (T + S/r), the measured 4-stream rate). Print `COPY-OUT ESTIMATE (with setup): <m> min per candidate, chunk <S>, workers <W>` beside the old line. Recompute it offline from c2's probe files for every profile and compare it with the measured copy-outs. Report both columns.
    3. **Protocol.** The probe runs its 1-stream and 4-stream exec sets twice: over websockets (the default) and over SPDY (`KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false`). It prints both, with each stream's end reason. Setting `COPY_EXEC_SPDY=1` makes every copy-out and keyset exec use SPDY. The default stays websockets. The copy-out prints which protocol it used.
    4. **Workers.** The probe prints `RECOMMEND: COPY_WORKERS=6` when the 4-stream rate is at least 3.5 times the 1-stream rate (the total is not binding). Otherwise it prints `COPY_WORKERS=4`. It also prints `RECOMMEND: COPY_EXEC_SPDY=1` when SPDY's 4-stream rate beats websockets' by 20% or more.
    5. Every suite passes and `shellcheck` is clean. Commit the c2 code as it is, then 39 on top. Commit `link-sim`, with `--plain-unpaced` and a README stating what it models and what contradicts it (38.1).
    6. Then print `PART A DONE <commit>`. That is my signal to start the lab and run `eks-up.sh`.

40. **Part B, copy-out over plain GETs, time-boxed.** The reason: every exec figure we have is 2 to 24 KB/s, every plain GET figure is 30 to 195 KB/s, and plain GETs are not cut at 17 s.
    1. **Serve.** One short exec into `loadgen-0` starts a detached job (`setsid nohup`) that:
       - gzips each file of the run folder to `/tmp/fyp-get-<run>/`, as `fetch_run` gzips them;
       - writes a size and sha256 list;
       - starts `python3 -m http.server <port> --bind 0.0.0.0 --directory /tmp/fyp-get-<run>`, with its pid in a file.

       Choose the port from evidence, read-only:
       - how `prom-export.sh` reached Prometheus on EKS in step 2 (pod proxy or port-forward);
       - the node security group rules in the `cluster` Terraform root for traffic from the control plane;
       - any NetworkPolicy in namespace `experiment`.

       If no port is shown to be reachable from the EKS control plane, report that and stop Part B.
    2. **Fetch.** `kubectl get --raw "/api/v1/namespaces/experiment/pods/loadgen-0:<port>/proxy/<file>" --request-timeout=600s`, up to 4 files at a time, 3 tries each, written to the local file. Run the same integrity checks as `fetch_run` against the pod's list. First confirm in the sandbox that `get --raw` passes binary bytes unchanged (the sha256 of a urandom file).
    3. **Stop the server.** Always end it by its pid file, with one short exec, pass or fail, and delete `/tmp/fyp-get-<run>`. Never use `pkill`.
    4. **Selection.** `COPY_METHOD=auto|get|exec`, default `auto`: try GET. On any failure, print why and copy that run with the exec path. Nothing else in the run's verdicts changes.
    5. **Probe.** `link-probe.sh` adds a pod-proxy GET of 1 MB of urandom, served the same way, and prints its time and KB/s. The estimate in 39.2 then uses the method the copy-out will use.
    6. **Tests.** A fake kubectl for the fallback cases. The kind sandbox `p5s3-link` (Docker rule first; its own kubeconfig; no simulator needed): both c2 run folders with matching checksums, no server process left afterwards, and a fallback to exec forced by a wrong port.
    7. **Timebox.** Part B ends at the earlier of two events: it passes and is committed, or I send `EKS READY`. If it isn't committed by then:
       - run `git stash push -u -m p5s3-c2-get-wip -- <Part B paths>`;
       - confirm with `git status` that the tree equals Part A's commit;
       - delete the sandbox with the Docker rule repeated;
       - go to Part C.

       Never run unfinished Part B code against EKS.

41. **Part C, EKS session 2 (exit checks 10 to 18).**
    1. My `EKS READY` message carries the lab end time and the last 5 lines of `eks-up.sh` with `echo $?`. Corrections 22 to 27 and 36 stand, with 38.9 and 39.2.
    2. Before the bootstrap, run session 1's read-only step 1 checks: the new cold-start line, the `aws-times-up` file with both OQ61 fields, 5 Ready nodes, `local-path` as the default.
    3. Run `bootstrap-eks.sh`: step 10 is D246's, the probe is step 1 and step 16.
    4. After the bootstrap, read `link-probe.sh` and set `COPY_METHOD`, `COPY_WORKERS` and `COPY_EXEC_SPDY` from its figures and recommendations. Record them, and use them for the whole session. If the estimate for the chosen method is above 25.6 min per candidate, start no candidate: finish the exports and tell me to run `eks-down.sh`.
    5. Run the probe again before C0's `patroni-config.sh` (36.1). If the link changed, recompute C0's block.
    6. Open the Grafana port-forward and give me its URL during C3's steady run, so the browser loads the assets before the first crash run (proposal 5).
    7. Stop 3 as written. Add the link figures from both probes, the copy method, protocol and workers each run used, and every copy-out's wall time against its estimate.

### 25 Nov 2026, after Stop 3

42. **Stop 3 is accepted.** So far C3 has steady run cef6 and crash run e9f0, every verdict PASS. Register Volume 3 v1.7 (Project Knowledge) records D246 to D252; add those IDs to the notes' "Register IDs" line. There's no tag yet: `p5-s3-baseline` waits until C3 has three crash runs.

43. **`eks-down.sh` (D251; reopens correction 14 for this change only).** On 24 Nov the script stopped before `terraform destroy` because one Helm purge read was reset.
    1. Read the releases with D248's label table (`kubectl get secrets -A -l owner=helm -L name,status,version`), up to 3 tries, 10 s apart. Make it the script's only read of release records.
    2. Uninstall each release as now. If an uninstall fails only at `Failed to purge the release`, delete that release's `sh.helm.release.v1.<name>.v<rev>` Secrets with one short `kubectl delete secret` and carry on. On any other uninstall failure, retry once, then print it and carry on.
    3. If the table read fails 3 times, skip the uninstalls and say so. No release creates an AWS object (no load balancer, no EBS volume; D220, D230), and `eks-leftovers.sh` still runs after the destroy.
    4. No Helm read or uninstall failure stops the script before `terraform destroy`. It prints `HELM: <n> problems, see above`, then runs the PVC step and the destroy behind the usual `confirm` (D218).
    5. Tests with a fake `helm` and `kubectl`: the clean path; the table read reset twice, then succeeding; a purge failure; the table read failing 3 times, with the destroy still offered. `shellcheck` clean. Nothing else in `eks-down.sh` changes.

44. **The copy-out gate replaces correction 41.4 (D252).**
    - `link-probe.sh` stays in the bootstrap and before each candidate, for information only. Its estimate no longer stops anything; on 24 Nov two probes 19 min apart differed 14-fold.
    - The gate is each candidate's steady copy-out. It must finish within 25 min with every integrity check passing. If it doesn't, stop the candidate, export what is local, and tell me to run `eks-down.sh`.

45. **Time plan (D252),** measured from the lab end time E that I give you:
    1. **The hard stop is E minus 45 min.** No run starts after it, and a running one is stopped. Then do the step 4 exports.
    2. **`eks-down.sh` must start by E minus 25 min.** Tell me at the hard stop, and again at E minus 30 min, even if exports are still running.
    3. Budget 25 min for the bootstrap.
    4. A crash run starts only if the time left before the hard stop is at least 11 + 0.5 * C + 5 min, where C is that candidate's steady copy-out wall time in minutes.
    5. C0 starts only if at least 75 min remain before the hard stop when C3's block ends.

46. **Permissions and workers.** Before this session I'll add one allow rule: `Bash(infra/scripts/eks-run.sh loadgen-run.sh:*)`.
    - So a launch matches it, make `COPY_WORKERS` default to 6 when `FYP_TARGET` is `eks` (both EKS copy-outs used 6, and both probes recommended it). Kind keeps 4.
    - Launch every run as the bare command from the repository root, with no `cd` and no environment prefix.
    - If a launch is still refused, stop and tell me. Don't try another form of the command, and don't change any permission setting.

47. **Crash-run output and the routing checks.**
    1. For crash runs, print `exit check 1 (rate and lag): n/a, steady runs only` instead of `FAIL`. No verdict changes. Add a test.
    2. During today's first crash run, do correction 27's read-only checks inside the run's window, with short reads only: HAProxy's timestamped state changes for `patroni_replicas`, `wallet_query_refused_total`, and `scur` for each backend server. Report them in Stop 4.

48. **The recording (D250).**
    1. When C3's steady run starts, start the Grafana port-forward (restart it whenever it's cut) and give me the URL, so my browser caches the dashboard before the crash run.
    2. Before today's first C3 crash run, print in plain words, in UTC and +08: the run's start time, the freeze time (start + 120 s), the kill time (freeze + 30 s), and the two Grafana views to watch (panel 4 and the `Services during a run` row). I'll screen-record the terminal and Grafana.
    3. After that run, give me the time range for the D209 screenshots and remind me to take them. If I don't, record them as still owed.
    4. The wallet UI isn't on EKS (D230). I'll record it on kind in Part D.

49. **C3 across two clusters.** C3's three crash runs are e9f0 (24 Nov) and today's two.
    - Each session's `SPURIOUS: 0` covers the time C3 was applied in that session, and both must hold.
    - Stop 4 gives the largest envelope over all three runs and the observation window (largest envelope + 60 s), marked final for step 3.
    - Today's C3 steady run counts as that session's stability run.

50. **Session runs, approved in advance, in order.** Corrections 22 to 27, 36 and 41 stand except where 43 to 49 change them; 41.4 is replaced by 44.
    1. The read-only step 1 checks.
    2. `bootstrap-eks.sh`.
    3. Through `eks-run.sh`:
       - `node-clock-check.sh pre-runs`, then `link-probe.sh`;
       - **C3:** `patroni-config.sh C3`; `loadgen-run.sh steady 600` (gate 44); `loadgen-run.sh crash 300` twice, plus one replacement under correction 25.2; `candidate-summary.sh C3 <today's C3 start>`; `prom-export.sh p5-s3/c3b <start> <end>`;
       - **C0, if 45.5 allows:** `link-probe.sh`; `patroni-config.sh C0`; `loadgen-run.sh steady 600`; `loadgen-run.sh crash 300` three times, plus one replacement; `candidate-summary.sh C0 <start>`; `prom-export.sh p5-s3/c0 <start> <end>`;
       - `node-clock-check.sh post-runs`.

    Read-only `kubectl`, `helm` and `aws` calls and the Grafana port-forward need no approval.

### 25 Nov 2026, after Stop 4

51. **OQ66 decided: C3's baseline pools e9f0 (24 Nov) with b602 and 7b46 (25 Nov).** The envelopes span 0.327 s (22.714 to 23.041 s), under the 5 s limit: POOLING: OK. Deviation-log line: "C3's crash runs come from two cluster builds of the same Terraform, launch template and image digests."

52. **Stop 4 accepted; step 3 closed.** C3 is the tuned baseline: largest envelope 23.041 s, observation window 83.041 s, final. 25 Nov's SPURIOUS: 1 is explained by 1b11's freeze (issuer record 06:38:45.051Z, corroborated by HAProxy's Layer7 timeouts from 06:38:46.8Z); the adjusted count 0 stands and the raw output stays in the evidence. The per-run Grafana zooms are not owed: they will be plotted from the exported series in c3b/ and c0/. Tag `p5-s3-baseline` on Stop 4's commit. Don't push.

53. **Offline tidy, before the next EKS session (gate for session 4, 2 Dec).** No cluster, no docker, no kind.
    1. eks-down.sh: in the PV listing and the PV wait loop, a failed kubectl read counts as "unknown, try again" until the existing 5-min limit, never fatal. At the limit, print `PV: <n> unknown or left, carrying on` and go on to the destroy behind the usual confirm (D218). Local-path PVs live on node root volumes that the destroy removes (D220). Tests with a fake kubectl: a TLS handshake timeout mid-loop; reads failing until the limit; the clean path. No read failure anywhere may stop the script before terraform destroy.
    2. bootstrap-eks.sh step 17: replace `helm list -A` with D248's label table read (3 tries, 10 s apart). The script exits 0 when every release is deployed.
    3. loadgen-run.sh: if `freeze-kill.sh --run`'s exec fails, read `--result` (up to 3 tries, 10 s apart) before judging "nothing frozen", and judge from the record. The step 6a database read retries once.
    4. candidate-summary.sh: when a fault file has no freeze stamp, fall back to the issuer's --result record and print which source explained each change.
    5. Every suite passing, shellcheck clean, one commit. Print `TIDY DONE <commit>`.
