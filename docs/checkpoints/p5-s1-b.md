# P5-S1 Phase B: first live cycle (Stop 2)

Date: 19 Nov 2026. Brief: `docs/briefs/CC_Brief_P5_S1_Terraform.md` with
Section 8 corrections 1 to 14. Lab account `548075865520`, profile `fyp-lab`,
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
| 7 | Guards: provider refuses the personal account (local copy and real S3 backend); leftovers forces `fyp-lab`/us-east-1 | PASS (expired token not testable live, correction 5; covered by library scenario 6) | `b-c7-provider-guard.txt`, `b-c7-provider-guard-s3.txt`, `b-c7-leftovers.txt` |
| 8 | State bucket: created; versioning Enabled; public access block all true; second run changes nothing | PASS | `b-c8-bucket.txt` |
| 9 | Up: 13 resources, 5 Ready arm64 nodes, roles/zones/taints per D216, `local-path` only default class | PASS | `state-network-20261119T092355Z.json`, `state-cluster-20261119T093948Z.json`, `cold-start.txt`, `aws-times-up-20261119T094223Z.txt` |
| 10 | No drift: `plan -detailed-exitcode` exits 0 in both roots | PASS | `b-c10-no-drift.txt` |
| 11 | Smoke | PASS on rerun (first run FAIL on check 4, fixed in `34c5d6b`) | `smoke-20261119T095042Z.txt` (FAIL), `smoke-20261119T100717Z.txt` (PASS) |
| 12 | Cluster facts | Recorded | `b-c12-cluster-facts.txt` |
| 13 | Down: `LEFTOVERS: NONE`, destroy time | PASS | `b-c13-down.txt`, `destroy.txt`, `down-pvs-20261119T114226Z.txt` |

## 2. Figures

**Cold start** (apply of the cluster root to 5 Ready nodes):

| Measure | Seconds | Clock |
|---|---|---|
| apply-to-Ready (the cold-start figure) | 907.2 | WSL monotonic |
| plan-to-Ready | 957.1 | WSL monotonic |
| NAT gateway CreateTime 09:25:06Z to Ready 09:42:23Z | about 1041 | AWS timestamp to WSL wall (WSL about 1.5 s behind AWS) |
| cluster createdAt 09:26:54Z to Ready | about 930 | same |

The monotonic clock lost about 134 s (about 13%) against AWS's timestamps
during the build. A 60 s check at 09:46Z showed no drift
(`b-clock-drift-60s.txt`, `b-clock-vs-aws.txt`), so the loss was
intermittent; cause not established (compare the 8% on 15 Nov). The monotonic
figures are operational times, not measurements; the AWS-anchored figure is
the better estimate of real cold start.

**Destroy:** cluster root apply 558.4 s; cluster not found from 11:54:20Z
(+559.8 s), WSL monotonic.

**Lab budget:** USD 0 used of 50, read by the user from the lab page on
19 Nov 2026 after the down run. The page has not yet counted this cycle (a
NAT gateway, five m6g.large nodes and the EKS control plane for about 2.5
hours); its billing figure lags. Re-read it at the start of Phase C and record
it there.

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
6. **Lab session end:** a read-only `eks-leftovers.sh` after the user's down run was refused by an explicit deny (`voc-cancel-cred`): the session had ended. The user's run at 11:54:37Z is the record.

## 5. Commits in Phase B

| Commit | What |
|---|---|
| `302095a` | lab settings (exit check 6) |
| `192a7f2` | notes: exit checks 6 and 7, hold point |
| `88a06fc` | correction 13, local-path |
| `de16334` | corrections 11 to 14 |
| `34c5d6b` | smoke check 4 fix, notes for checks 9 to 12 |
| this commit | notes for checks 11 (rerun) and 13, this report |

## 6. State now

- Network root up (VPC, subnets, IGW, route tables; no hourly cost). Cluster root destroyed; no NAT, no EIP, no instances, no volumes.
- State bucket `fyp-tfstate-548075865520` kept.
- Tag `p5-s1-b-first-cycle` on the commit that adds the budget figure.
- Phase C (exit checks 14 to 16) waits for the user.
