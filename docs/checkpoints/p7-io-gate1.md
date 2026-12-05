# P7 IO-latency gate 1 (correction 47, D357)

5 Dec 2026, kind `fyp` only. Exploratory. Nothing here touches EKS, the frozen items, the
control plane's code or parameters, the analysis of sessions 6 to 9, or `docs/writeup/`. There
was no AWS call, no `eks-*.sh` and no terraform. Brief commit: `b991429`.

**Result: GATE 1 PASS.**
- IOChaos `latency` works on `fyp`: injected in 0.34 s, removed by its own `duration`.
- No member restarted and the timeline did not change.
- data loss 0, ROWS BY ID PASS, STABLE PASS.
- It moves `write_mean` (about 0.010 s to 3.86 s). It does not move `repl_lag`.
- At 5 ms on all methods it is far too strong for 50/s: 646 transfers failed (503
  `UPSTREAM_UNAVAILABLE`, all timeouts, no disk error).
- AL2023's FUSE support is unverified and is the first item of gate 2.

Kind timings are not measurements (D59).

## 0. Docker and cluster record

Docker rule steps 1, 2 and 5, bracket form (D273): `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'`.

| Record | Start (06:01:17Z) | End (06:13:07Z) |
|---|---|---|
| Docker Desktop's process | `docker-desktop-user-distro proxy`, pid 3523 | same, pid 3523 |
| `docker info` | `docker-desktop \| Docker Desktop` | `docker-desktop \| Docker Desktop` |
| `kind get clusters` | `fyp` | `fyp` |
| kind-fyp server | `https://127.0.0.1:37191` | `https://127.0.0.1:37191` |

- No sandbox was created or deleted.
- Docker Desktop had just started: every pod on `fyp` showed a restart about 2.5 min before the
  first read (06:01Z). Nothing was started, stopped or restarted by me. No sudo.
- Evidence: `docs/evidence/p7-io-gate1/docker-rule-start.txt` and `docker-rule-end.txt`.

## 1. Read-only facts (47.1)

Chart citations are to the cached tarball `infra/chaos-mesh/cache/chaos-mesh-2.8.8.tgz`
(gitignored; sha256 `35f3cade…` per `infra/chaos-mesh/values-local.yaml:5`), unpacked to a
scratch folder and read there. They are written `chart:<path>:<line>`.

### a. What phase 6's context pass found

- `docs/checkpoints/p6-context.md:776`: the G.1 table. IOChaos `latency` needs FUSE in the
  kernel and `/dev/fuse`, plus `ptrace`. The daemon's `toda` swaps the target's mount for a FUSE
  one. `volumePath` must be a mount in the container (Patroni: `/home/postgres/pgdata`).
  **Tested: no.** "Injection briefly stops the target's process to swap file descriptors;
  untested against Postgres."
- `p6-context.md:768-771`: the sandbox daemon had `toda` and `nsexec`, the node had `/dev/fuse`,
  and `/proc/filesystems` listed `fuse`.
- `p6-context.md:784`: the WSL2 kernel config has `CONFIG_FUSE_FS=y`, built in rather than a module.
- `p6-context.md:1155-1157` (decisions, item 5): "IOChaos latency on `/home/postgres/pgdata` is
  untested and intrusive (toda swaps the mount on a running Postgres). Test it in a sandbox before
  relying on it."
- Section H (`p6-context.md:830-936`) tested only NetworkChaos (H.3). **It never tested IOChaos.**
  `p6-context.md:972` (I.3) records 0 iochaos objects on `fyp`.

### b. How IOChaos injects (Chaos Mesh 2.8.8)

- **What the chart settles:**
  - **The CRD pair.** An `IOChaos` (chart:`crds/chaos-mesh.org_iochaos.yaml`) is turned into a
    per-pod `PodIOChaos` (chart:`crds/chaos-mesh.org_podiochaos.yaml`).
  - **toda.** PodIOChaos status holds `pid`, "a running toda process id", and `startTime`
    (`podiochaos.yaml:196-201`). Its `volumeMountPath` "must be a root of mount path now"
    (`podiochaos.yaml:181-185`).
  - **No sidecar, no webhook label, no restart.** The chart's mutating webhook acts only on the
    chaos CRDs themselves (chart:`templates/mutating-admission-webhooks.yaml:38-74`, with the list
    at chart:`values.yaml:556-574`, `iochaos` at line 558). It never acts on Pods.
    `enableFilterNamespace: false` (chart:`values.yaml:93-94`) means no namespace annotation is
    needed. Nothing in the chart restarts or labels the target.
  - **The daemon's privileges.** `chaos-daemon` runs privileged with `SYS_PTRACE` and
    `hostPID: true` (chart:`templates/chaos-daemon-daemonset.yaml:53, 110-116`). Our values keep
    the chart default `privileged: true` (chart:`values.yaml:193`; `values-local.yaml` and
    `values-eks.yaml` do not override it).
  - **The daemon's image.** `ghcr.io/chaos-mesh/chaos-daemon:v2.8.8@sha256:adbc4fb4…`
    (`infra/chaos-mesh/values-local.yaml:31-33`, `values-eks.yaml:40-42`), the same on kind and EKS.
- **Seen on `fyp` today (read-only, before the test):**
  - chaos-daemon-9w8fm runs that image and has `/usr/local/bin/toda`, `/usr/local/bin/nsexec`
    and `/usr/sbin/tc`.
  - Its node fyp-worker3 has `/dev/fuse` (`crw-rw-rw- 10,229`), `/proc/filesystems` lists
    `nodev fuse`, and the kernel is `6.18.33.2-microsoft-standard-WSL2`.
- **What the repository does not settle (unverified):**
  - That toda ptrace-stops the target's processes to swap their open file descriptors onto the
    FUSE mount. The only source is p6-context's G.1 note. Section 3 shows what was seen on `fyp`.
  - **AL2023.** Whether `CONFIG_FUSE_FS` is built in or a module on the EKS node's kernel
    `6.18.62-127.179.amzn2023.aarch64` (`p6-context.md:799-801`), and whether `/dev/fuse` exists on
    the node. Section G.3 verified `sch_netem` only. EKS's chaos-daemon has the same image, the same
    privileges and the containerd runtime (`values-eks.yaml:38-44`). The repository holds no FUSE
    record for AL2023. **This is the main thing left for gate 2 (Section 5).**

### c. Fields for a latency fault

All are from chart:`crds/chaos-mesh.org_iochaos.yaml`.

| Field | Line | Meaning |
|---|---|---|
| `action: latency` | 49-58 | Enum latency / fault / attrOverride / mistake |
| `mode: one` | 188-198 | Enum one / all / fixed / fixed-percent / random-max-percent. **Required** (319-324) |
| `selector.pods: {data: [<leader>]}` | 213-308 | Namespace to pod names. **Required** |
| `volumePath` | 316-318 | "the mount path of injected volume". **Required** |
| `path` | 199-202 | Glob of files to inject. On PodIOChaos it is required (`podiochaos.yaml:149-151, 173-177`) |
| `methods` | 158-164 | List of I/O methods. "default: all I/O methods" |
| `percent` | 203-208 | 0-100, default 100 |
| `delay` | 135-142 | Go duration string, e.g. "5ms" |
| `containerNames` | 128-134 | "If not set, the first container will be injected". Patroni's pod has one container, `patroni` |
| `duration` | 143-151 | Go duration string |

- **Can a running IOChaos be edited? Not by the CRD text alone.** The mutating and validating
  webhooks cover UPDATE for `iochaos` (chart:`templates/mutating-admission-webhooks.yaml:59-66`).
  The same webhooks refused a spec change on a NetworkChaos ("Cannot update chaos spec",
  `p6-context.md:821-822`). That IOChaos is refused the same way is **unverified**, and was not
  tried here (one object, created once). A ramp would be delete-and-create, as for netem.

### d. Patroni's data and WAL

- **Data directory:** `data_dir: /home/postgres/pgdata/data` (`infra/charts/data-layer/files/patroni.yaml:45`).
- **WAL is in the data directory.** `initdb` sets only encoding and `data-checksums`
  (`patroni.yaml:38-41`), with no `waldir`. On `fyp`, `/home/postgres/pgdata/data/pg_wal` is a
  plain directory, not a link.
- **The volume:** `pgdata` mounted at `/home/postgres/pgdata`
  (`templates/patroni-statefulset.yaml:111-113`). It is one PVC per pod from
  `volumeClaimTemplates` (`patroni-statefulset.yaml:127-141`), 1Gi (`values.yaml:18-20`).
- **On kind:** `storageClassName: standard`, kind's local-path provisioner
  (`values-local.yaml:11-12`). In the container it is a bind mount of
  `…/local-path-provisioner/pvc-…_data_pgdata-patroni-1`, ext4 on `/dev/sdf` (mountinfo, Section 3).
  It is a mount root, as PodIOChaos requires.
- **On EKS:** no class, so the cluster default, `local-path` (`values-eks.yaml:9-10`; D220).
  local-path keeps it as a directory on the node's root volume under
  `/opt/local-path-provisioner`, a 40 GiB gp3 EBS volume (`infra/terraform/cluster/main.tf:105-106,
  129-140`). There is no EBS CSI driver. Postgres's data and WAL share one volume and one mount on
  both clusters, so the fault on `volumePath` hits WAL and table files alike.

### e. What records the injection

- **IOChaos status.** `status.conditions` (`iochaos.yaml:328-343`) and
  `status.experiment.containerRecords[].events[]` with `operation`, `type`, `message` and
  `timestamp` (`iochaos.yaml:347-399`). The timestamp is `format: date-time` (`iochaos.yaml:363-367`).
  This is the same record netchaos.sh reads for NetworkChaos (`netchaos.sh:24-30`), and for
  NetworkChaos it is whole seconds (item 113; `infra/analysis/fyp_analysis/injection.py:9-11`,
  `load.py:97`). That IOChaos's stamps are also whole seconds is confirmed in Section 3.
- **PodIOChaos status `startTime`** (`podiochaos.yaml:200-201`): on `fyp` it read `1796450748000`,
  which is Unix epoch milliseconds for 06:05:48.000Z, a whole second
  (`docs/evidence/p7-io-gate1/podiochaos-during.yaml`). So it is no finer than the event.
- **A watcher.** The FUSE swap shows in the target's mount table. With no fault,
  `/proc/<pid1>/mountinfo` of container `patroni` lists `/home/postgres/pgdata` as `ext4`; the
  fault replaces it with a `fuse` mount (Section 3). This is the IO counterpart of the qdisc read:
  - `freeze-kill.sh --watch` polls `nsenter -t <pid1> -n tc qdisc show` every 0.2 s
    (`freeze-kill.sh:49-62, 398-433`);
  - a mount watcher reads `/proc/<pid1>/mountinfo` from the chaos-daemon (`hostPID`), with no
    nsenter, every 0.2 s.

  **So a stamp finer than 1 s exists: 0.2 s polling against a whole-second event.** Section 3 used
  exactly that read.

### f. Removal, freeze and kill, and what is left

- **Removal:** `duration` ends it, or a delete. The controller recovers through the daemon, which
  ends toda and restores the mount. Section 3 records what happened.
- **Freeze and kill (compare item 139):**
  - netem lives in the pod's network namespace, which the sandbox (pause) container holds. That is
    why it survived the kill until the delete (`docs/checkpoints/p7-s5.md:236`, `p7-s6.md:238`,
    `p7-s9.md:136`).
  - A FUSE mount lives in container `patroni`'s mount namespace, and a kill restarts that
    container in a new mount namespace, so the swap would be gone after the kill. Whether the
    controller re-injects into the restarted container while the IOChaos still runs is
    **unverified**.
  - A cgroup freeze of the container stops Postgres but not toda. On `fyp`, toda ran as
    `nsexec -l -p /proc/844/ns/pid -m /proc/844/ns/mnt -- toda --path /home/postgres/pgdata`.
    That is a child of the chaos-daemon process (pid 965) in the daemon's own cgroup, entering
    only the target's pid and mount namespaces (`during.txt`). FUSE calls from frozen processes
    would simply wait. This is inferred and **unverified** by a test.
  - Neither was tested here: 47.3 has no freeze or kill.
- **Left after removal (Section 3):**
  - mountinfo is back to the original ext4 bind mount, with the same mount id 4355;
  - no toda process is left in the daemon;
  - after the delete, no IOChaos is left;
  - **a `PodIOChaos data/patroni-1` stays behind**, with no actions, no pid and `observedGeneration: 2`.
    Its owner is the Pod, so it goes when the Pod is deleted. A "no IOChaos left" check must not
    count it.

### g. Files a build would add or change (names only)

- **New:** `infra/scripts/iochaos.sh`; `infra/scripts/tests/iochaos/`;
  `infra/scripts/experiment/scenarios/io-slow-recovers.yaml` and `io-slow-then-crash.yaml`.
- **Changed:**
  - `infra/scripts/eks-run.sh` (`ALLOWED`, line 25; header line 21);
  - `infra/scripts/freeze-kill.sh` (a mount watcher beside `--watch`/`--watch-freeze`, lines 49-80
    and 398-433);
  - `infra/scripts/experiment/scenario-run.sh`: gate 1.1 at lines 422-441, apply/delete at 683-686
    and 732-745, after-kill reads at 656-674, run record at 347-377, verdicts at 926-928;
  - `infra/scripts/experiment/lib/scenario.py`: fault types at lines 37-46 and 63-66, allowed
    sequences at 139-162;
  - `infra/scripts/tests/scenario-run/`, `tests/freeze-kill/`, `tests/eks-run/`;
  - `infra/analysis/fyp_analysis/load.py` (lines 89-129, 222-257, 366-410),
    `injection.py` (lines 32-33, 80-142), `dataset.py` (lines 32-33), `report.py` (lines 554-556,
    682-690), `outcome.py` (lines 299-309), and the analysis tests.
- **Not `pre-run-gate.sh`:** it has no Chaos Mesh check. The harness's own gate 1.1
  (`scenario-run.sh:430-441`) is where a "no IOChaos left" check belongs.

## 2. Stop rule 47.2: not met

Nothing in 47.1 shows that IOChaos cannot work:
- **kind:** `fyp` has everything it needs: toda in the daemon, `/dev/fuse`, fuse in the kernel,
  and a mount-root volume.
- **AL2023:** FUSE on the EKS node is **unverified**, not shown absent. Gate 2 checks it first
  (Section 5).

Nothing was installed and no node setting was changed.

## 3. Live test on `fyp` (47.3)

### 3.1 Setup and command

- **Setup:**
  - C3 was already in force: Patroni `ttl 20`, `loop_wait 1`, `retry_timeout 3`
    (`patronictl show-config`).
  - The control plane was `log` 1.0, not armed, `kind-placeholder-3`.
  - The leader was patroni-1 on fyp-worker3 (ap-southeast-1c), TL 29, with two replicas streaming.
  - No IOChaos, PodIOChaos or NetworkChaos existed.
- **Load:** kind check 11's command (`CP_ARM=1 loadgen-run.sh steady 300`,
  `docs/evidence/p6/b-check11-20ms-loadgen-run.txt`), in the form Stop B's harness launches it
  (`p7-b.md:192`):
  `LOADGEN_SEED=20261105 EV_TAG=p7io infra/scripts/loadgen-run.sh --cp-arm steady 300`.
  - Run `r-20261205T060338Z-ed89`.
  - db-reset PASS, gate PASS after 1.0 s.
- **The driver:** a script, `docs/evidence/p7-io-gate1/driver.sh`.
  - It launched that run and read the leader from `/cluster`.
  - It started a mount watcher in chaos-daemon-9w8fm at driver t 60: `in-mount.sh`, every 0.2 s,
    reading `/proc/<pid1>/mountinfo` of container `patroni`.
  - It recorded the state before the fault at t 105, and created the IOChaos at t_s 120.2.
  - It polled the status every 1 to 2 s and ran a commit-latency probe at t 90, 145, 160 and 230.
  - The probe was 20 single-row commits into a scratch table `gate1_scratch` in database
    `postgres`, not the wallet's, with `SET track_wal_io_timing = on` for its own session only.
    The table was dropped at the end.
- **The manifest** (`p7io-latency-5ms-20261205t060531z.yaml`), created once with `kubectl create -f`:

```yaml
apiVersion: chaos-mesh.org/v1alpha1
kind: IOChaos
metadata: {name: p7io-latency-5ms-20261205t060531z, namespace: data}
spec:
  action: latency
  mode: one
  selector: {pods: {data: [patroni-1]}}
  containerNames: [patroni]
  volumePath: /home/postgres/pgdata
  path: /home/postgres/pgdata/**/*
  delay: 5ms
  percent: 100
  duration: 60s
```

- **Methods:** all. `methods` was left out, which the CRD defines as all I/O methods
  (`iochaos.yaml:158-164`). 47.1 gave no reason to narrow it:
  - WAL and table files share the one mount (1.d);
  - the read-only facts do not show which methods Postgres's commit path uses through FUSE.
  - The result (Section 3.4) argues for narrowing in gate 2.
- **Time base.** The WSL clock drifted again during the run: clockwatch saw 23 steps and wall
  minus monotonic changed by +25.2 s (`loadgen-run.out`, exit check 5). Every t_s below is placed
  through the shared monotonic clock (kind shares one kernel), not through wall stamps:
  - the driver's `create` stamps use Python `time.monotonic_ns()`;
  - the watcher uses `/proc/uptime` (CLOCK_BOOTTIME, 10 ms resolution);
  - the run's `schedule_start_mono_ns` is 1012501760442.

  The driver's own wall log says 06:05:48 for a create about 120 s after a 06:03:38 start line.
  The 10 s difference is that drift.

### 3.2 Before the fault (`before.txt`, 06:05Z)

- **Leader:** patroni-1.
- **restartCount:** patroni-0 19, patroni-1 13, patroni-2 13.
- **`/cluster`:** patroni-1 leader running TL 29; patroni-0 and patroni-2 replicas streaming,
  TL 29, lag 0.

### 3.3 The fault: injection, status, removal

| What | Stamp | t_s |
|---|---|---|
| `kubectl create` before / after | 06:05:48.579Z / 06:05:48.763Z (wall) | 120.200 / 120.385 (monotonic) |
| Status read 1 (06:05:48.780Z) | `Selected True`, `AllInjected False`, record phase `Not Injected/Wait` | |
| Mount watcher: `/home/postgres/pgdata` `ext4` -> `fuse` (`fuse toda rw,...allow_other`, new mount id 3493) | uptime 1133.21 | **≈ 120.71** |
| Event Apply / Succeeded | `2026-12-05T06:05:49Z` (whole seconds) | |
| Kubernetes event `Applied`: "Successfully apply chaos for data/patroni-1/patroni" | | |
| Status read 2 (06:05:50.041Z) | `AllInjected True`, `injectedCount 1`, phase `Injected` | |
| Mount watcher: `fuse` -> `ext4` (mount id 4355 again) | uptime 1192.51 | **≈ 180.01** |
| Event Recover / Succeeded | `2026-12-05T06:06:53Z` (whole seconds) | |
| Conditions after the duration | `AllRecovered True`, `AllInjected False`, desiredPhase `Stop` | |

- The watcher saw the injection 0.33 s after `create` returned.
- The fault lasted 59.3 s on the monotonic clock, against 60 s requested.
- The watcher's 0.2 s stamp is consistent with the whole-second event. The wall and monotonic
  scales cannot be compared to better than the drift here.
- **toda during the fault** (`during.txt`): in chaos-daemon-9w8fm,
  `nsexec -l -p /proc/844/ns/pid -m /proc/844/ns/mnt -- /usr/local/bin/toda --path /home/postgres/pgdata --verbose info`
  (pid 3200, parent 965) and `toda` (pid 3201).
- **PodIOChaos during the fault:** one action, `latency: 5ms`, `path /home/postgres/pgdata/**/*`,
  `percent 100`, `faults [{errno 0, weight 1}]`, status `pid 3200`, `startTime 1796450748000`.
- **The object.** After the duration it stayed, Finished (`AllRecovered True`). I deleted it at
  06:12:38.579Z and it was gone by the first read at 06:12:38.812Z (`delete.txt`).
- **What is left:** the `PodIOChaos data/patroni-1` with an empty spec (no actions) and no pid.
  There is no toda process (`pgrep -x toda` rc 1). mountinfo is back to the ext4 bind mount, and
  there is no IOChaos or NetworkChaos (`end-state.txt`).
- **The pause on injection:** it was not visible as a restart or a Patroni failure.
  - Patroni on patroni-1 logged `Loop time exceeded, rescheduling immediately` every ~32 s.
    It did so from 06:00:25Z, before the run, and on through and after the fault at the same
    rhythm, so the fault did not cause it.
  - Postgres logged no error, warning or I/O message in the window.

### 3.4 Signals and the Load Generator

**The control plane's JSONL** (`docs/evidence/runs/r-20261205T060338Z-ed89/control-plane-t_s.jsonl`)
has 60 lines, with t_s placed by the near method on 59 and the start anchor on 1 (that one is
flagged). These are raw values, kind's `kind-placeholder-3`; the full table is in `cp.tsv`.

| Phase (t_s) | `repl_lag` raw (s): median / max | `write_mean` raw (s): median / max | Score |
|---|---|---|---|
| Before (< 120), n 23 / 22 | 0.0019 / 0.0022 | 0.0103 / 0.0106 | 0.0 |
| During (120 to 185), n 13 | 0.0020 / 0.0026 | **3.627 / 3.865** | 0.5 on every line from seq 25 |
| After (>= 185), n 24 | 0.0021 / 0.0027 | 0.0103 / 2.991 | 0.5 to seq 41 (t_s 205.4), then 0.0 |

- **`write_mean` rose** from 0.0100 at seq 24 (t_s 120.4) to 0.173 at seq 25 (t_s 125.4), and
  held about 3.83 to 3.86 s from t_s 155 to 180.
- It fell through the 30 s window after the removal, to 0.0104 at seq 42 (t_s 210.4).
- **`repl_lag` did not move.** The fault slows the leader's own commits, so it produces WAL
  more slowly. The replicas keep up, so the leader's view of lag stays near 0.002 s.
  Compare p6-context H.3: a delay on replication moved `repl_lag` and not write latency.
  This fault does the opposite.
- **The score was exactly 0.5000** on every line from seq 25 to 41: `write_mean` scaled 1.0 and
  `repl_lag` 0, with weights 0.5 and 0.5 (the fact correction 46.7.b records).
  - The decision was `none` throughout, as `log` 1.0 requires.
  - This is kind's parameter set, so it says nothing about θ on EKS. It does show the IO fault
    can drive only half of the score.

**Load Generator** (`loadgen-run.out`; phases by each request's `sent_mono_ns` against the
watcher's injection and removal):

| Phase | Transfers | Acked | Non-ack by code | Acked latency, ms: p50 / p95 / max |
|---|---|---|---|---|
| Before (t_s < 120.39) | 4,254 | 4,254 | none | 10.6 / 12.5 / 81.1 |
| During (120.39 to 180.01) | 2,150 | 1,504 | **646 × 503 `UPSTREAM_UNAVAILABLE`** | **4,055.9 / 4,267.0 / 4,630.9** |
| After (> 180.01) | 4,127 | 4,127 | none | 10.6 / 12.9 / 363.1 |

- **Failed transfers:** non-ack sent from t_s 121.183 to 177.581.
- **Reads:** balance reads 4,469, all ack.
- **in_flight:** max 154 at t_s 157.62, with 0 PoolTimeout in the Load Generator.
- **The cause of the 503s, from the services' logs:**
  - transaction logged 695 `upstream.failed` (timeout, `PoolTimeout`), 138 (timeout,
    `ReadTimeout`) and 5 (`status_503`) on its calls to account, and 646 `transfer.failed`
    with `UPSTREAM_UNAVAILABLE`;
  - account logged 17 `db.failed` `DB_UNAVAILABLE` with `TimeoutError`.
  - **These are all timeouts. None is a disk or I/O error.**
- **Verdicts:**
  - exit check 1 FAIL: "every outcome ack". That was expected under a fault. The rest of check 1
    passed: lag p99 2.801 ms, max 20.882 ms.
  - Exit checks 3 and 4 PASS. Exit check 5 PASS, with the drift recorded.
  - STABLE PASS (patroni-1, TL 29, before and after); services' pods unchanged.
  - Money conserved; transfer rows 9,885 = acks 9,885.
  - **ROWS BY ID PASS (9,885 ids), data loss 0.**

**The delay measured, against the 5 ms requested** (`probe.txt`; each probe started at the driver's t 90, about 145, 160 and 230, and the driver's
t is t_s minus about 0.2 s):

| Probe | Single-row commit, ms: median / min / max (n 20) |
|---|---|
| Before (t_s ≈ 90, under load) | 3.857 / 1.276 / 7.952 |
| During 1 (t_s ≈ 145 to 147) | **43.873 / 20.590 / 264.565** |
| During 2 (t_s ≈ 160) | **43.325 / 20.111 / 182.588** |
| After (t_s ≈ 230) | 7.151 / 2.201 / 11.139 |

- **About +40 ms per commit at the median, and +19 ms at the minimum.** At 5 ms for each
  operation on the volume, the 20 ms floor is about four delayed operations per commit. The
  median adds queueing behind other committing backends.
- **The delay for each operation was not isolated:**
  - `track_wal_io_timing` was on only in the probe's own sessions;
  - pg_stat_wal's totals mix sessions and are flushed late. They rose from write 0.168 ms and
    sync 66.279 ms (before) to 240.716 ms and 311.103 ms (after), so timed WAL writes went from
    about 0 to milliseconds.
- So the fault is real and its per-commit cost is several times the 5 ms requested, because it
  applies to every method on every file in the volume.

### 3.5 After the fault (`after.txt`, `end-state.txt`)

- **restartCount:** patroni-0 19, patroni-1 13, patroni-2 13, unchanged. The pod UIDs are unchanged.
- **`/cluster`:** patroni-1 leader running TL 29; patroni-0 and patroni-2 streaming, TL 29, lag 0.
  - One read at 06:12:45Z showed lag 56,736 bytes on both replicas, just after the scratch table's
    `DROP`. The next read at 06:12:54Z showed 0.
- **Control plane:** `log` 1.0, not armed, `kind-placeholder-3`.
- **The object:** Finished, then deleted, as in 3.3.

## 4. Stop rules 47.4: none met

- No member restarted.
- The timeline stayed 29.
- The object recovered by itself and was deleted.
- No write failed with a disk error: the failures were HTTP and pool timeouts (3.4).

`fyp` was not rebuilt or repaired.


## 5. Gate 2 proposal (47.5). Not built.

### 5.1 First, on EKS, read-only: can the node do FUSE?

- **What to run:** a `kernel-check`-style read in the chaos-daemon on a db node:
  `ls -l /dev/fuse`, `grep fuse /proc/filesystems`, `grep -w fuse /proc/modules`, and
  `nsenter -t 1 -m -- modprobe -n -v fuse`.
- **Why:** the AL2023 kernel `6.18.62-127.179.amzn2023.aarch64` is unverified for FUSE (1.b).
  It can be checked offline beforehand in the AL2023 package file lists, as G.3 did for
  `sch_netem`.
- **If it is absent:** gate 2 stops there.

### 5.2 `infra/scripts/iochaos.sh` (D280's pattern)

Each mode mirrors netchaos.sh's, under `timeout 20`, with read retries and no retry of a create or
delete.

- **`apply <delay_ms> <duration_s> [<methods>]`:**
  - **Size refusal:** whole numbers in a range set by 5.4 (for example 1 to 5 ms and 30 to 300 s),
    and methods only from a fixed list.
  - It refuses if any IOChaos with actions exists.
  - It reads the leader from `/cluster` (netchaos.sh's `leader()`).
  - The manifest is the one in 3.1, named `<EV_TAG>-io-<ms>ms-<utc>`. It is written to the
    evidence folder and created once.
  - It stamps both clocks around the create, then reads back the Apply/Succeeded event (whole
    seconds).
- **`mount <pod>`:** read-only. The pod's PID 1 mountinfo line for `/home/postgres/pgdata`,
  read from its node's daemon, prints `fuse=yes|no`. This is the counterpart of `qdisc`.
- **`delete <name>`:** delete, wait until gone, then `mount` on the target. Exit 0 only if it is
  gone and `fuse=no`.
- **`check`:** exit 0 only if there is no IOChaos in any namespace, and every PodIOChaos has an
  empty `spec.actions`. An empty PodIOChaos stays behind (3.3) and must not fail the check.
- **Stamp:** the injection stamp comes from the watcher (5.3), not from iochaos.sh.
- **`eks-run.sh`:** add `iochaos.sh` to `ALLOWED` (`eks-run.sh:25`) and to header line 21.
- **Tests:** `infra/scripts/tests/iochaos/`, as `tests/netchaos/`: limits, refusal on an existing
  object, the manifest's shape, never retrying a create, and delete leaving no fuse.

### 5.3 The watcher (D313's pattern)

- **`freeze-kill.sh --watch-io` and `--watch-io-freeze`:** the same detached process and
  `--result`, polling mountinfo every 0.2 s until `fuse` appears, as Section 3's `in-mount.sh`
  did.
- **Result keys:** `fuse_seen_wall_ns`, `fuse_seen_mono_ns` and `mono_source`. Then, for the
  compound scenario, freeze-then-kill 45 s after that stamp (D308).
- **Tests** in `tests/freeze-kill/`.

### 5.4 Sizing on EKS from raw signals with zero failed transfers (D281)

- **Why it is needed:** at 5 ms on all methods, kind lost 646 transfers and `write_mean` reached
  3.9 s. EKS needs a ladder on bare `loadgen-run.sh --cp-arm steady 300` runs at `log` 1.0.
- **The ladder:** with fault from t_s 120 for 60 s, try in order:
  1. `methods: [fsync]` at 1, 2, 3 and 5 ms;
  2. then `[write, fsync]`;
  3. and only then all methods.

  Alternatively, `path: /home/postgres/pgdata/data/pg_wal/**/*`. Postgres's method names
  through FUSE would first be checked on kind, as one more kind run.
- **The choice:** the largest step whose run has zero non-ack transfers and `write_mean` raw
  clearly above its pre-fault median (for example, every during-fault line above the pre-fault
  max). It is chosen from the raw JSONL, as D281 did for netem, and recorded in a sizing report.
- **The cost:** each step is one 300 s run with the harness gate (about 12 min, as W in session 5).
- **`repl_lag` stays flat,** so the score tops out at 0.5 with weights 0.5/0.5 (3.4). Whether
  0.5 crosses the frozen θ is for the user to read from p7-freeze.md. Nothing here changes it.

### 5.5 Scenario files (guard on, D320)

- **`io-slow-recovers.yaml`:** `fault_1_type: iochaos-latency`, with latency_ms, methods,
  offset_s 120 and duration_s 120, from 5.4. `mis_size_guard: on`.
- **`io-slow-then-crash.yaml`:** the same IO fault lasting to the end of the run, then
  `fault_2_type: freeze-after-io` 45 s after the fuse-seen stamp, with the kill ttl + 10 s after
  the confirmed freeze (D308). `mis_size_guard: on`.
  - **Note on the kill (1.f):** a kill restarts the container in a new mount namespace, so the
    FUSE swap is probably gone after the kill, unlike netem (item 139). Whether Chaos Mesh
    re-injects is unverified. The harness must read `mount` after the kill and after the rejoin,
    and record it rather than assume.

### 5.6 The pre-run gate

- **Where:** the harness's gate 1.1 (`scenario-run.sh:430-441`) adds `iochaos.sh check`, and
  `iochaos.sh mount` on all three members, wanting `fuse=no`.
- **`pre-run-gate.sh`:** has no Chaos Mesh check today, so it is not changed.

### 5.7 What the analysis needs

- **`load.py`:**
  - parse `iochaos.sh` apply output (a new `IOChaos` record beside `NetChaos`, lines 89-129 and
    222-257);
  - and `fuse-seen.txt` (beside `netem-seen.txt`, lines 366-410).
- **`injection.py`:** `SLOW_SCENARIOS` (line 33) gains the io names. Injection is the fuse-seen
  stamp, cross-checked against the event (the same 1.5 s flag).
- **`dataset.py`:** today `EVAL_SCENARIOS` and `FAILS` (lines 32-33) would leave io runs out. Gate
  2 reports them in their own table, never pooled into D303's replay curve or its confusion
  matrix. The frozen analysis of sessions 6 to 9 is untouched.
- **`report.py`:**
  - a separate section for io runs: injection, fault size, `write_mean` and `repl_lag` raw,
    failed transfers by code, outcome and lead time per run;
  - the slow-recovers-only blocks (lines 554-556, 682-690) stay as they are.
- **`outcome.py`:** the fault leader comes from the IO apply's `leader=` (line 309 reads only
  `run.netchaos`).
- **Tests:** new fixtures for an io run in each.

### 5.8 Everything in the harness that assumes a NetworkChaos and would break

| Where | What breaks with an IOChaos |
|---|---|
| `experiment/lib/scenario.py:37-46, 63-66, 139-162` | Fault types and the allowed sequences are only netchaos-delay / freeze-after-netem. An io scenario file is refused |
| `scenario-run.sh:165-166` | `HAS_NC` and `HAS_WF` key on those type names |
| `scenario-run.sh:422-441` | Gate 1.1 checks only `netchaos.sh check` and netem. A leftover IOChaos passes the gate |
| `scenario-run.sh:683-686, 732-745` | The apply calls `netchaos.sh apply`. `NC_NAME` and `NC_LEADER` are parsed from its output. The target-mismatch delete calls `netchaos.sh delete` |
| `scenario-run.sh:616-617, 827-829, 872-887` | The watcher and issuer are `freeze-kill.sh --watch` / `--watch-freeze` (qdisc). The result keys are `netem_seen_*`, in `netem-seen.txt` |
| `scenario-run.sh:656-674` | After the kill and rejoin it reads qdisc, which is meaningless for IO |
| `scenario-run.sh:347-377` | The run record's `networkchaos` and `qdisc_netem_after_*` fields |
| `scenario-run.sh:859-867, 926-928` | `delete_clean`, `netem_seen` and `target_match` verdicts are built on netchaos.sh |
| `freeze-kill.sh:398-433, 556-560` | The watcher polls only `tc qdisc`. On an IO fault it times out (exit 8) and the compound scenario never freezes |
| `eks-run.sh:25` | `iochaos.sh` is not allowed |
| `fyp_analysis/load.py:89-129, 222-257, 366-410` | Only `# netchaos.sh apply` and `netem_seen_*` are parsed. An io run has no injection |
| `fyp_analysis/injection.py:32-33, 80-142` | io names are not in `SLOW_SCENARIOS`, so there is no injection; the source labels say netem |
| `fyp_analysis/dataset.py:32-33` | io runs are not evaluated |
| `fyp_analysis/outcome.py:299-309` | The fault leader comes from `run.netchaos` |
| `fyp_analysis/report.py:554-556, 682-690` and `metrics.py:184` | Slow-recovers-specific text, and "no netem-gone stamp" |

### 5.9 Estimate (Claude Code time; user steps and EKS hours not included)

| Item | Hours |
|---|---|
| 5.1 AL2023 FUSE: the offline package check, and the read-only mode | 1 |
| 5.2 iochaos.sh and its tests | 4 |
| 5.3 the mount watcher in freeze-kill.sh and its tests | 3 |
| 5.5 and 5.6: scenario.py, scenario-run.sh generalised over the two fault kinds, two scenario files, tests | 6 |
| 5.7 analysis: load, injection, dataset, outcome, report and tests | 5 |
| A kind rehearsal: both io scenarios, ref and treat, plus one methods check | 2.5 |
| 5.4 sizing: procedure, sizing report template, and reading the results | 1.5 |
| **Total** | **about 23** |

On EKS, the sizing ladder needs about 4 to 6 runs (about 12 min each), before any io runs are
counted.

## 6. Evidence and backup (47.6)

- **Evidence (gitignored):**
  - `docs/evidence/p7-io-gate1/`: driver, helpers, manifest, status and mount logs, probes,
    before / during / after / end state, Docker records;
  - `docs/evidence/runs/r-20261205T060338Z-ed89/`;
  - `docs/evidence/20261205-06*-p7io-loadgen-steady*`.
- **Backup:** 47 files to `D:\Projects\FYP\Backup\p7-io-gate1-20261205\`, with repository-relative
  paths, 6,257,286 bytes including the manifest.
  - `MANIFEST.sha256` is inside the copy and beside it, as `p7-io-gate1-20261205.sha256`, whose
    sha256 is `f601520198da0bb7…`.
  - Re-hash: 47 files, 0 mismatches; the source files match the manifest.
- No push and no tag.
