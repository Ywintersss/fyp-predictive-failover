# P5-S1 Phase B: first live cycle (Stop 2)

Date: 19 Nov 2026, updated 20 Nov under correction 15. Brief:
`docs/briefs/CC_Brief_P5_S1_Terraform.md` with Section 8 corrections 1 to 15. Lab account `548075865520`, profile `fyp-lab`,
region us-east-1. The user ran `tf-state-bucket.sh`, `eks-up.sh`,
`eks-smoke.sh` (twice) and `eks-down.sh`; Claude ran only `init`, `plan`,
`validate`, `eks-leftovers.sh` and read-only `describe-*`, `list-*`, `get-*`
calls. No apply or destroy by Claude, no `-auto-approve`, nothing pushed.

Evidence (git-ignored) is in `docs/evidence/p5-s1/`. Details are in
`docs/implementation-notes.md` under `## 2026-11-19 · P5-S1 · Phase B`.

## 1. Exit checks

| # | Check | Verdict | Evidence |
|---|---|---|---|
| 6 | Settings: account, roles, zones, instance type, version, add-on versions | PASS | `b-c6-account-zones.txt`, `b-c6-roles-addons.txt`, `c14-offerings-addons.txt` |
| 7 | Guards: provider refuses the personal account (local copy and real S3 backend); leftovers forces `fyp-lab`/us-east-1; ended session refused | PASS. Expired token: covered by library scenario 6. Ended session: seen live on 19 Nov (section 4 item 6); lab_guard now catches it (scenarios 10, 11) | `b-c7-provider-guard.txt`, `b-c7-provider-guard-s3.txt`, `b-c7-leftovers.txt`, `c-session-ended.txt` |
| 8 | State bucket: created; versioning Enabled; public access block all true; second run changes nothing | PASS | `b-c8-bucket.txt` |
| 9 | Up: 13 resources, 5 Ready arm64 nodes, roles/zones/taints per D216, `local-path` only default class | PASS | `state-network-20261119T092355Z.json`, `state-cluster-20261119T093948Z.json`, `cold-start.txt`, `aws-times-up-20261119T094223Z.txt` |
| 10 | No drift: `plan -detailed-exitcode` exits 0 in both roots | PASS | `b-c10-no-drift.txt` |
| 11 | Smoke | PASS on rerun (first run FAIL on check 4, fixed in `34c5d6b`) | `smoke-20261119T095042Z.txt` (FAIL), `smoke-20261119T100717Z.txt` (PASS) |
| 12 | Cluster facts | Recorded | `b-c12-cluster-facts.txt` |
| 13 | Down: `LEFTOVERS: NONE`, destroy time | PASS | `b-c13-down.txt`, `destroy.txt`, `down-pvs-20261119T114226Z.txt` |

## 2. Figures

**Cold start** (cluster root apply to 5 Ready nodes). Wall clock first,
monotonic second, AWS cross-check (correction 15 item 1):

| Measure | Seconds | Clock |
|---|---|---|
| NAT gateway CreateTime 09:25:06Z to 5 Ready nodes 09:42:23Z (the cold-start figure) | 1037 | AWS CreateTime to WSL wall clock (WSL about 1.5 s behind AWS) |
| apply-to-Ready | 907.2 (secondary) | WSL monotonic |
| plan-to-Ready | 957.1 (secondary) | WSL monotonic |
| cluster createdAt 09:26:54Z to Ready (cross-check) | 929 | AWS createdAt to WSL wall clock |

Cycle 1 took no wall-clock stamps at plan or apply start, so its wall-clock
figure is the NAT gateway's CreateTime to Ready; the apply started a few
seconds before that, so the true apply-to-Ready is slightly longer. Stop 2 as
first written said "about 1041 s": an arithmetic slip, 09:25:06Z to
09:42:23Z is 1037 s. Correction 15 quotes 1041; the evidence gives 1037.

The monotonic clock lost about 130 s (about 12.5%) against the wall clock
during the build, most likely while the WSL VM was paused. A 60 s check at
09:46Z showed no drift (`b-clock-drift-60s.txt`, `b-clock-vs-aws.txt`).
From cycle 2, `eks-up.sh` and `eks-down.sh` stamp both clocks at the same
points and `cold-start.txt` / `destroy.txt` carry both, wall clock first, plus
the NAT gateway CreateTime-to-Ready cross-check. The cycle 1 lines in both
files were rewritten in the new format (wall-clock fields `unrecorded`).

**Destroy:** cluster root apply 558.4 s, cluster not found from 11:54:20Z
(+559.8 s), WSL monotonic only (no wall-clock stamp at destroy start in
cycle 1).

**Lab budget:** USD 1.50 of 50 used after session 1, as read 20 Nov 2026
at about 15:50 MYT; meter may lag. (The page still showed USD 0 when read on
19 Nov, right after the down run.)

## 3. Cluster facts (exit check 12)

- EKS 1.36, platform eks.19; endpoints private and public (0.0.0.0/0); authentication mode API; cluster security group `sg-0192134718249c3f0`.
- Every node group: release 1.36.5-20261112, `ami-07b95eb1fb13fdf89`, launch template v1, node repair off; metadata hop limit 2, tokens required; root volume 40 GiB gp3 on `/dev/xvda`.
- Nodes: db-a `ip-10-40-9-81`, db-b `ip-10-40-18-111`, db-c `ip-10-40-44-85`, instruments `ip-10-40-10-52`, workload `ip-10-40-1-162`; kubelet v1.36.5.
- Add-ons ACTIVE at the pinned versions: vpc-cni `v1.22.4-eksbuild.14`, kube-proxy `v1.36.0-eksbuild.65`, coredns `v1.14.7-eksbuild.35`. CoreDNS on db-b and db-c, local-path-provisioner on db-a.
- EKS also creates StorageClass `gp2` (`kubernetes.io/aws-ebs`), not default; unusable here (D220) and left alone.

## 4. Findings and changes during Phase B

1. **Node role cannot use EBS** (exit check 6): correction 13, storage moved to local-path-provisioner v0.0.37 on the nodes' root volumes (D220), `88a06fc`.
2. **Node replacement and repair** (correction 14): eks-up warns before node group or launch template changes and refuses node repair; `node_repair_config { enabled = false }` on every group; smoke checks storage on the tainted instruments node; eks-down asks before destroying with PVs left (correction 12). `de16334`.
3. **Smoke check 4 on Kubernetes 1.36:** the scheduler event no longer names the taint ("2 node(s) had untolerated taint(s)"). The check now reads the taint from the selector-matching node. `34c5d6b`.
4. **`kubectl apply` client timeout:** `E1119 ... context deadline exceeded` printed once in eks-up and once in the first smoke run; every object was created. Harmless, recorded.
5. **WSL clock:** see section 2.
6. **Lab session end** (`c-session-ended.txt`): at 12:06:59Z, after the session ended, `sts get-caller-identity` still succeeded and lab_guard passed; the next call, `eks list-clusters`, was refused with `AccessDeniedException ... with an explicit deny in an identity-based policy: ...:policy/voc-cancel-cred`. Nothing refused at 11:54Z; the user's run at 11:54:37Z is the record. Correction 15 item 2: lab_guard now probes `eks list-clusters` after sts and dies with "Learner Lab session has ended: start the lab and paste fresh credentials into fyp-lab". On 20 Nov the item 4 rerun could not repeat the refusal: fresh credentials had been pasted 23 s earlier.

## 5. Commits in Phase B

| Commit | What |
|---|---|
| `302095a` | lab settings (exit check 6) |
| `192a7f2` | notes: exit checks 6 and 7, hold point |
| `88a06fc` | correction 13, local-path |
| `de16334` | corrections 11 to 14 |
| `34c5d6b` | smoke check 4 fix, notes for checks 9 to 12 |
| `7c38654` | notes for checks 11 (rerun) and 13, this report |
| `81121d7` | budget figure |
| correction 15 commit | wall-clock stamps, session-ended guard, operating rules, this update |

## 6. State now

- Network root up (VPC, subnets, IGW, route tables; no hourly cost). Cluster root destroyed; no NAT, no EIP, no instances, no volumes.
- State bucket `fyp-tfstate-548075865520` kept.
- Tag `p5-s1-b-first-cycle` on the correction 15 commit (moved from `81121d7`; nothing was pushed).
- Phase C (exit checks 14 to 16) waits for the user.
