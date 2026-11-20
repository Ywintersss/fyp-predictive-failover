# P5-S1 Phase C: second cycle (Stop 3)

Date: 20 Nov 2026. Brief: `docs/briefs/CC_Brief_P5_S1_Terraform.md` with
Section 8 corrections 1 to 15. Lab account `548075865520`, profile `fyp-lab`,
region us-east-1. The user ran `eks-up.sh` twice and `eks-down.sh`; Claude ran
`eks-smoke.sh` once, with the user's approval, and no other AWS, kubectl, helm
or Terraform command between the up and the down. This report was written
from evidence files and the user's pasted terminal output; no AWS call.

Evidence (git-ignored) is in `docs/evidence/p5-s1/`.

**Summary: exit check 14 fails.** The first `eks-up.sh` run applied the
cluster and then died at the storage step: `kubectl apply` could not download
the OpenAPI schema for client-side validation (client timeout) and exited.
The second run, with no changes, finished the storage step. Smoke and down
passed. Because the first run never reached the cold-start step, cycle 2 has
no cold-start figure on either clock.

## 1. Exit check 14: up, smoke, down back to back

| Script | Verdict | Evidence |
|---|---|---|
| `eks-up.sh`, first run | **FAIL**: cluster root applied (13 added), 5 Ready nodes with the right roles and taints, then `error: error validating ".../local-path-storage.yaml": error validating data: failed to download openapi: unexpected error when reading response body. Please retry. Original error: net/http: request canceled (Client.Timeout or context cancellation while reading body)`. Nothing of the manifest was created. | `c-c14-eks-up-1.txt` (tail only; the scrollback was cut off), `state-cluster-20261120T082323Z.json` |
| `eks-up.sh`, second run | Completed: no changes in either root; storage applied (two `E1120` client timeouts printed, every object created); exactly one default class, `local-path` | `c-c15-eks-up-2.txt` |
| `eks-smoke.sh` | PASS, all ten checks | `smoke-20261120T083313Z.txt` |
| `eks-down.sh` | PASS: 13 destroyed, no PVs at the down | `c-c14-down.txt`, `destroy.txt`, `down-pvs-20261120T084226Z.txt` (empty) |

Leftovers, quoted from `eks-down.sh` at 2026-11-20T08:51:41Z: every count 0,

```
LEFTOVERS: NONE
```

Exit check 14 asks that all three pass with only the confirmations answered.
`eks-up.sh` needed a second run, so the check fails as written.

The cause is the same client timeout that printed harmless `E1119` lines in
cycle 1 (`eks-up.sh` storage step, smoke) and `E1120` lines in both cycle 2
up runs and the smoke. In cycle 2's first run it hit `kubectl apply`'s schema
download itself, which is fatal. The manifest is already validated statically
(kubeconform, exit check 3). Possible fixes, for the user to choose, not made:
`kubectl apply --validate=false` on this one manifest; or retry the apply up
to three times; or both. The same applies to the smoke's `kubectl apply`
calls, which printed the same `E1120` lines.

## 2. Exit check 15: a second eks-up.sh changes nothing and asks nothing

From `c-c15-eks-up-2.txt`:

- network: `No changes. Your infrastructure matches the configuration.` then `network: no changes.`
- cluster: `No changes. Your infrastructure matches the configuration.` then `cluster: no changes.`
- Node repair printed `enabled: false` for all five groups.
- Prompts: only `Continue? [yes/no]`, the session-timer question that always asks (correction 3). No `Apply network?` or `Apply cluster?`.
- `Cold start`: `cluster root unchanged: no cold-start line (brief Section 8 correction 7)`.

Verdict: the plan had no changes and no confirmation beyond the session timer
was asked: **PASS** on the behaviour. Caveat: the run came straight after a
failed first run, not a complete one, and it did real work (the storage step
the first run never finished), so it is not the idle rerun the check pictures.

## 3. Exit check 16: cycle 1 and cycle 2 side by side

Wall clock first, monotonic second, AWS cross-check third. "unrecorded" means
not stamped; nothing is back-filled.

| Measure | Cycle 1 (19 Nov) | Cycle 2 (20 Nov) |
|---|---|---|
| Cold start, apply-to-Ready, wall clock | unrecorded | unrecorded (first run died before the cold-start step) |
| Cold start, plan-to-Ready, wall clock | unrecorded | unrecorded |
| Cold start, apply-to-Ready, monotonic | 907.2 s | unrecorded |
| Cold start, plan-to-Ready, monotonic | 957.1 s | unrecorded |
| AWS cross-check: NAT gateway CreateTime to Ready | 1037.0 s | unrecorded (NAT CreateTime not captured; the NAT gateway is deleted) |
| Destroy apply, wall clock | unrecorded | 484.6 s |
| Cluster gone after destroy start, wall clock | unrecorded | 486.1 s |
| Destroy apply, monotonic | 558.4 s | 484.6 s |
| Cluster gone after destroy start, monotonic | 559.8 s | 486.1 s |
| Cluster not found from (WSL wall clock) | 11:54:20Z | 08:51:24Z |

The only build figures both cycles have come from AWS timestamps in the saved
Terraform state against the WSL wall clock of the state save. They are not
the cold start and are given only for comparison:

| From cluster `createdAt` to | Cycle 1 | Cycle 2 | Change |
|---|---|---|---|
| vpc-cni add-on `created_at` | 609 s (09:26:54Z to 09:37:03Z) | 836 s (08:07:00Z to 08:20:56Z) | +37% |
| coredns add-on `created_at` (after the nodes) | 753 s (to 09:39:27Z) | 966 s (to 08:23:06Z) | +28% |
| cluster state saved after apply (file stamp) | 774 s (to 09:39:48Z) | 983 s (to 08:23:23Z) | +27% |

## 4. Wall clock against monotonic in cycle 2

- Destroy: wall 484.6 s against monotonic 484.6 s (apply), 486.1 s against 486.1 s (cluster gone). The gap is 0.0 s on both spans of about 8 minutes.
- Build: no gap can be given; neither clock's cold-start span was recorded.

For OQ55 (the WSL clock loss): in cycle 2's destroy the two clocks agreed to
0.1 s. In cycle 1 the build lost about 130 s. The data so far show the loss is
not present on every span.

## 5. Smoke

| Check | Verdict | Note |
|---|---|---|
| 1, zone pods | PASS | Ready in 2.9 s (cycle 1: 2.5 s) |
| 2, volumes | PASS | |
| 3, pod proxy | PASS | |
| 4, taints | PASS | |
| 5, untargeted | PASS | |
| 6, placement | Recorded | see below |
| 7, persistence | PASS | |
| 8, default class | PASS | `gp2` recorded |
| 9, instruments storage | PASS | Ready in 5.2 s (cycle 1: 4.5 s) |
| 10, clean-up | PASS | 7.3 s (cycle 1: 11.1 s) |

Check 6: CoreDNS on db-a (`ip-10-40-4-128`) and db-c (`ip-10-40-34-102`),
local-path-provisioner on db-b (`ip-10-40-23-210`). Cycle 1: CoreDNS on db-b
and db-c, provisioner on db-a. Different placement; recorded, not failed.

## 6. Differences from cycle 1

1. **eks-up.sh first run failed** at the storage step (section 1). In cycle 1 the same client timeout printed but did not fail.
2. **Node AMI release:** `1.36.5-20261119` in every group (cycle 1: `1.36.5-20261112`). AWS published a new EKS AL2023 arm64 image on or before 19 Nov; `ami_type` takes the latest. The AMI ID was not recorded (exit check 12 is not part of cycle 2). Kubelet `v1.36.5-eks-9adbfea` on all five nodes.
3. **Unchanged:** Kubernetes 1.36, platform eks.19, add-ons vpc-cni `v1.22.4-eksbuild.14`, kube-proxy `v1.36.0-eksbuild.65`, coredns `v1.14.7-eksbuild.35`, launch template version 1, node repair off, network root (no changes, same VPC `vpc-01a77fbf2d574d3fc`).
4. **Timings more than 10% apart:** cluster creation to the first add-on +37%, to coredns +28%, to the state save +27% (section 3); destroy 484.6 s (wall and monotonic) against 558.4 s (monotonic only), -13%; smoke check 9 +16% (0.7 s) and check 10 -34% (3.8 s), both seconds-scale.
5. **New in cycle 2:** lab_guard's `eks list-clusters` probe (correction 15) ran live in all three scripts and passed. `cold-start.txt` and `destroy.txt` carry both clocks; only `destroy.txt` got a cycle 2 line.
6. **New node and NAT IDs** (expected): NAT `nat-0c5bf4733c1ffb3ab`, EIP `eipalloc-00446afcd6643ef68`, launch template `lt-0d971331d9b6ba9e3`.

## 7. Lab budget

To be read by the user.

## 8. State now

- Cluster root destroyed, `LEFTOVERS: NONE` at 08:51:41Z. Network root and the state bucket kept.
- Exit check 14 fails, 15 passes with a caveat, 16 is incomplete for cycle 2's cold start. The tag `p5-s1-terraform` waits for the user's review; a fix for the storage step and a third cycle may be needed first.
