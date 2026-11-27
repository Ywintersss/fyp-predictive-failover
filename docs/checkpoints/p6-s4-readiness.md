# P6: readiness for EKS session 4 (read-only pass)

Date: 27 Nov 2026, after correction 22. Read-only: no kubectl against any
context, no docker, no AWS. Sources are repository files and the P5-S3 EKS
evidence under `docs/evidence/p5-s3/` (gitignored; cited by file name).
Decision IDs follow correction 23 (act only while armed is D277; the request
asked about "the D275 build", which is the same image, `0.1.0-777f92b`).
Session 4 is on 29 Nov (D278), 2 Dec the fallback.

## 1. `bootstrap-eks.sh`: steps and time

The steps, in order (labels from `estep`, `infra/scripts/bootstrap-eks.sh`):

| N/M | Step | Line |
|---|---|---|
| 1/18 | Checks (tools, lab_guard, EKS kubeconfig, API server, link speed) | 264 |
| 2/18 | `check-eks-values.sh` | 274 |
| 3/18 | Wait up to 180 s for 5 Ready nodes | 280 |
| 4/18 | Namespace `data`, Patroni Secret | 292 |
| 5/18 | Helm release `data-layer` | 296 |
| 6/18 | Wait for etcd and Patroni | 304 |
| 7/18 | Namespace `monitoring`, Grafana Secret, **`create-exporter-secret.sh`** (330-333), Helm release `observability`, rollouts of prometheus, grafana and **postgres-exporter** (338-340) | 329 |
| 8/18 | Namespace `experiment` | 343 |
| 9/18 | Namespace `wallet`, wallet Secrets, Helm release `db-routing` | 347 |
| 10/18 | Helm release `wallet` (db-init through `eks_apply`, OQ64) | 357 |
| 11/18 | Helm release `loadgen` | 366 |
| 12/18 | **Helm release `control-plane`** (`--timeout 10m`, 378-379), rollout (381), **`cp-ctl.sh status`** must show mode log (383-385) | 375 |
| 13/18 | Chaos Mesh | 388 |
| 14/18 | `freeze-kill.sh --check` and `--drill` | 392 |
| 15/18 | Evidence snapshot | 409 |
| 16/18 | Node record | 413 |
| 17/18 | Link probe (advisory) | 462 |
| 18/18 | Done | 468 |

The header list matches (lines 5-40). P5-S3 had 17 steps; phase 6 added the
exporter Secret and rollout to step 7 and the new step 12.

**Budget.** D252's time plan budgets 25 min (1,500 s) for the bootstrap
(`docs/briefs/CC_Brief_P5_S3_Tuning.md:553-556`, correction 45 under D252).
The last three EKS bootstraps (17 steps):

| Evidence | Total (wall) | Step 7 | Step 11 (loadgen) |
|---|---|---|---|
| `bootstrap-20261124T131729Z.txt` (fresh cluster) | 1,367.3 s | 75.9 s | 30.4 s |
| `bootstrap-20261125T055331Z.txt` (fresh cluster) | 860.4 s | 70.7 s | 18.1 s |
| `bootstrap-20261125T164742Z.txt` (releases already there) | 607.2 s | 18.4 s | 7.1 s |

Estimate of what phase 6 adds:
- step 7: `create-exporter-secret.sh` is about 4 API calls through the link
  (namespace apply, Secret read, Secret create), about 10 to 30 s; the
  exporter's image pull and rollout run beside Prometheus and Grafana, about
  +10 to +30 s;
- step 12: like step 11 (one StatefulSet, one PVC on local-path, one image):
  18 to 30 s, plus one `cp-ctl.sh status` exec at 4 to 14 s start
  (`docs/checkpoints/p5-s3-c.md:238`): about 25 to 45 s;
- total: about **+45 to +105 s**.

Against the fresh-cluster runs that gives about 905 to 965 s (25 Nov's pace)
and **1,410 to 1,470 s (24 Nov's pace)**: inside 1,500 s, but on 24 Nov's
link the margin is under 90 s. The Chaos Mesh install dominated both fresh
runs (P5-S3's step 12/17, now 13/18: 334.4 s and 208.1 s).

## 2. `values-eks.yaml` for control-plane and observability

| Chart | Image | values-eks.yaml | values-local.yaml | Equal |
|---|---|---|---|---|
| control-plane | `fyp/control-plane` `0.1.0-777f92b` (D277 build) | `sha256:6c652bc1fca44e2bd0ba9d76292567fab04e6430671202c84d3901168cc45ee7` (`infra/charts/control-plane/values-eks.yaml:15`) | same (`values-local.yaml:13`) | yes |
| observability | prometheus v3.13.2 | `sha256:508729e0…538b69` (`infra/charts/observability/values-eks.yaml:15`) | `values-local.yaml:9` | yes |
| observability | grafana 13.2.4 | `sha256:dbbc38ea…51d3f` (`:20`) | `values-local.yaml:18` | yes |
| observability | postgres-exporter v0.21.1 | `sha256:a8879475…f615` (`:27`) | `values-local.yaml:26` | yes |

Placement: both files set `nodeSelector` `fyp.io/role: instruments` and the
toleration `fyp.io/role=instruments:NoSchedule`
(`infra/charts/control-plane/values-eks.yaml:28-34`,
`infra/charts/observability/values-eks.yaml:32-38`); the templates apply them
to the control-plane StatefulSet
(`infra/charts/control-plane/templates/control-plane-statefulset.yaml:34-38`)
and to the exporter Deployment
(`infra/charts/observability/templates/postgres-exporter-deployment.yaml:28-33`).
`storageClassName` appears in neither EKS file except in a comment
(`values-eks.yaml:9` in both): the PVCs take the default class, local-path
(D220). `check-eks-values.sh` passed on six charts with these digests
(`docs/evidence/p6/b-check12-02-check-eks-values.txt`).

The control-plane EKS params are `params_id: eks-uncalibrated` with
placeholder 0's numbers (`values-eks.yaml:18-19` and the lines after); kind's placeholders 1 and
2 are not carried to EKS (D59).

## 3. The instruments node's room for P2

From the last EKS node record (`docs/evidence/p5-s3/nodes-20261125T164742Z.txt:66-86`):
`ip-10-40-11-70`, role instruments, m6g.large (arm64), allocatable 1,930m CPU,
7,225,412 Ki (about 7,056 Mi) memory, 29 pods. Placed there: prometheus-0,
grafana, loadgen-0, chaos-controller-manager, aws-node, kube-proxy (6 pods).
Requests 525m (27%) and 896 Mi (12%); limits 2,560 Mi (36%).

P2 (`docs/briefs/CC_Brief_P6_ControlPlane.md:67`; values
`infra/charts/control-plane/values.yaml:25-30`,
`infra/charts/observability/values.yaml:90-93`) adds control-plane 100m and
128 Mi (limit 256 Mi) and the exporter 50m and 64 Mi (limit 128 Mi):

| | Before | Added | After | Of allocatable |
|---|---|---|---|---|
| CPU requests | 525m | 150m | 675m | 35% |
| Memory requests | 896 Mi | 192 Mi | 1,088 Mi | 15% |
| Memory limits | 2,560 Mi | 384 Mi | 2,944 Mi | 42% |
| Pods | 6 | 2 | 8 | 8 of 29 |

It fits with room to spare. Neither new pod has a CPU limit (P2), so neither
is throttled.

## 4. Q1: does `sch_netem` autoload on an AL2023 node?

Known: AL2023's base `kernel6.18` package ships
`/lib/modules/6.18.62-127.179.amzn2023.aarch64/kernel/net/sched/sch_netem.ko.zst`,
the exact kernel of the P5-S3 nodes (`docs/checkpoints/p6-context.md:793-806`, G.3);
autoload is untested (`docs/plans/FYP_Part2_Control_Plane_Phase_Plan.md:293`).
On kind the module autoloaded on the first NetworkChaos
(`p6-context.md:779-791`), and check 11 saw `qdisc netem … delay 20ms`.

There is no NetworkChaos dry run that reaches the kernel: a server-side dry
run only passes the webhook, and Chaos Mesh only calls `tc` when it injects.
The shortest test that answers Q1, with tools already on the cluster
(chaos-daemon is privileged, hostPID, with `nsenter` and `/usr/sbin/tc`, as
`freeze-kill.sh` and the check 11 qdisc read used it):

1. **Read-only, one exec** into the chaos-daemon on a `db` node:
   `grep sch_netem /proc/modules; cat /proc/sys/kernel/modprobe; nsenter -t 1 -m -- modprobe -n -v sch_netem`.
   `/proc/modules` is kernel-wide; the dry-run `modprobe -n` in the host's
   mount namespace shows whether the module resolves (it prints the `insmod`
   line) without loading it; the `modprobe` path is what the kernel calls to
   autoload.
2. **The real answer**: the session's first NetworkChaos (an approved one,
   e.g. a 1 ms, 30 s delay on a replica in log mode), then the same qdisc
   read as check 11 (`tc qdisc show dev eth0` in the target's netns) and the
   chaos-daemon log line for the injection; after it, `/proc/modules` shows
   `sch_netem … Live`.

What each answer means for phase 7:
- **netem appears**: NetworkChaos delay is usable on EKS as planned; the
  phase 7 fault ladder can proceed (and must stay below saturation, Stop 2
  section 7).
- **dry run resolves but injection fails** (chaos-daemon logs a `tc` error
  such as "Specified qdisc not found"): the module exists but autoload is
  blocked. Preloading it (`modprobe sch_netem` on each node, by a node
  bootstrap or a privileged one-off) is a node change that needs a decision
  (Terraform user data or a DaemonSet) before phase 7.
- **the module does not resolve**: the plan's fallback applies (risk 3,
  `FYP_Part2_Control_Plane_Phase_Plan.md:311`): IOChaos, untested and
  intrusive.

## 5. `cp-ctl.sh` through `eks-run.sh`: timeouts against the link

Item 97: exec setup 4 to 14 s within one probe; streams closed early at 9 to
14 s with TCP resets (`docs/checkpoints/p5-s3-c.md:238-243`); exec, cp and
port-forward streams cut after about 17 s (`CC_Brief_P5_S3_Tuning.md:43`).
`eks-run.sh` adds no timeout of its own (it sets the profile, kubeconfig,
`FYP_TARGET=eks`, `EV_TAG` and `EV_DIR_NAME`, then execs the script,
`infra/scripts/eks-run.sh:1-42`).

| Call | Timeout | Line | Work after the exec starts | Worst case on the link | Verdict |
|---|---|---|---|---|---|
| `status`, `config`, `arm` | `timeout 20` | `cp-ctl.sh:81, 86-91` | `fyp-cp ctl` start and one local HTTP call, about 1 s | 14 + 1 = 15 s | inside 20 s; inside the 17 s stream cut, but only just |
| `disarm` | `timeout 45` (correction 14) | `cp-ctl.sh:82, 93-110` | the pod waits for a pending confirm, up to about 16 s (Stop 1 decision 4) | 14 + 16 = 30 s | inside 45 s, **but past the 17 s stream cut** (see below) |
| `fetch`: status reads | `timeout 20` each, up to 4 reads, 3 waits of 10 s | `cp-ctl.sh:83-84, 120-129` | as status | 4 × 15 + 30 = 90 s | fine |
| `fetch`: copy-out | `copy_out.py` per chunk `TIMEOUT_S` 15, 5 tries, chunk 4 to 32 KiB | `lib/copy_out.py:35, 55-57` | a JSONL of about 100 KB | 4 chunks, each under 15 s | the method that worked on EKS (D247) |
| `fetch`: line count | `timeout 20` | `cp-ctl.sh:135` | `wc -l` | 15 s | fine |
| control plane's own HTTP client in the pod | 30 s | `infra/control-plane/fyp_control_plane/cli.py:52` | local | — | not on the link |

**The gap correction 14 does not close.** A disarm right after an act holds
the exec open while the pod waits up to about 16 s for the confirm. On EKS
the stream may be cut at 9 to 17 s by the link, not by `timeout`. Then
`kubectl` exits with its own error code, not 124, and `cp-ctl.sh disarm`
returns that code (`cp-ctl.sh:96`: only 124 leads to the status read and
"disarm unconfirmed"). `loadgen-run.sh` prints "6b. control plane disarm
FAILED (reported; the run's verdicts do not depend on it)" and carries on
(`loadgen-run.sh:729-733`); `fetch` then retries while the pod still shows
the run armed. The pod finishes the disarm on its own (decision 4), so
nothing is lost, but the run's report would say the disarm failed. Session 4's
prompt must say how to read that line (section 6), or a later correction
treats any non-zero disarm exit like 124. Not changed here (no code change
approved).

## 6. "For session 4 and phase 7" items in Stop 2, and what the session 4 prompt must say

From `docs/checkpoints/p6-b.md` section 7:

| Item | The session 4 prompt must say |
|---|---|
| `action_result.timeline` (correction 20) | Judge the new timeline and the promotion time from the `patronictl history` row, not from `action_result`. |
| D277, act only while armed | Set `act` only while idle before the arm; expect `skip_gate` `not_armed` idle lines after the disarm; an idle `act` line is a failure. Run `config log 1.0` straight after every act run. |
| Candidate (D263, clarifying D271) | `action.member` is the endpoint; take the promoted node from `action_result.new_leader` and history. Do not judge which replica wins. |
| recommend dropped (D258) | Never set or test `recommend` (refused, 422). |
| Session 4 on 29 Nov (D278), 2 Dec fallback | The lab end time and the D252 time plan for that date. |
| OQ69, write_p95's buckets | Report which bucket write_p95's `b` and the fault medians fall in; do not read sub-bucket movement as a signal. |
| 20 ms saturated kind | On EKS start the fault ladder below 20 ms, or treat 20 ms as an upper probe; record 503s and `in_flight` per fault. |
| Anchor method under drift | Prefer `near`; flag any `anchor` line and never judge a time on it. On EKS the control plane and loadgen share the instruments node's clock. |
| 422 rather than 400 | Expect 422 for refused config, 409 while armed. |
| 503s per switchover | Report the 503 count, the `t_s` range and the longest gap between acks for every switchover run. |
| Clock drift per check | The laptop's clock is not the cluster's on EKS (section 7): clock records stay, but drift figures come from the nodes (`node-clock-check.sh`) and the pods, not clockwatch on the laptop. |

## 7. Phase 6's EKS path that kind never exercised

1. **The exporter's EKS path**: `create-exporter-secret.sh` with
   `FYP_TARGET=eks` (`eks_apply`, `--validate=false`), the exporter on an
   arm64 node, its connection through HAProxy across nodes.
2. **The control plane on arm64 and local-path on EKS.** The image's arm64
   self-check passed in CI; the pod has never run on a node.
3. **`cp-ctl.sh` over the link**: every call is an exec (section 5); the
   disarm-after-act stream cut is new.
4. **Bootstrap step 12's `cp-ctl.sh status`** under `die`: one slow exec
   start stops the bootstrap (`bootstrap-eks.sh:383`). A retry is not there.
5. **`sch_netem` on AL2023** (section 4).
6. **Correction 16c's stamps.** On kind the laptop's monotonic clock was the
   pods' clock (one WSL kernel). On EKS it is not: NetworkChaos apply and
   delete stamps on the laptop are wall-only cross-checks; the monotonic
   figures must come from the instruments node (the control plane's
   `mono_ns`, loadgen's `t_s`), and Patroni's from the db nodes' wall clocks
   (chrony).
7. **The fault script and the qdisc read** used in checks 11 and 13 ran from
   the laptop as long-lived loops (a 5 s leader watch, kubectl per read). On
   the link each read costs an exec or a GET; they are scratch scripts, not in
   the repository, so session 4 needs them as approved scripts or as manual
   steps.
8. **`EV_TAG` and `EV_DIR_NAME`** default to `p5s3` and `p5-s3`
   (`infra/scripts/lib/aws-lab.sh:74-79`); session 4 must export
   `FYP_EV_STEP=p6-s4` before `eks-run.sh`, or its evidence lands under
   `p5-s3`.
9. **`eks-run.sh`'s header** lists the P5 scripts only
   (`eks-run.sh:17-20`); `cp-ctl.sh` and `create-exporter-secret.sh` are in
   `ALLOWED` (`eks-run.sh:23`), so they run; the comment is stale.
10. **Teardown**: `eks-down.sh` uninstalls every release from the label table
    and deletes every PVC (`eks-down.sh:7-10, 144-167, 210-215`), so the
    control-plane release and its retained `data-control-plane-0` PVC are
    covered; never run with them present.
11. **Grafana panels 13 and 14 on EKS**: the dashboard is shared, but the
    EKS port-forward is a long-lived stream (item 97's port-forward restart
    loop applies).
