# Claude Code brief: AWS phase step 1, Terraform for EKS

Save as `docs/briefs/CC_Brief_P5_S1_Terraform.md` in `fyp-predictive-failover` (WSL). Written 19 Nov 2026 (Chat 26) from the AWS phase plan v1.0 (`FYP_Part2_AWS_Phase_Plan.md`), the Learner Lab restrictions, and your context pass `docs/checkpoints/p5-s1-context.md`. The plan and the register live in the project's knowledge base, not in this repository, so everything you need from them is in this brief. Where this brief and the register differ, the register wins. Where this brief and the repository differ, stop and report.

---

## 0. How to work through this brief

1. Read the whole brief before changing anything. List every point where it conflicts with the repository or with itself, and wait for an answer before Phase A. If there are none, say so and start.
2. Work in the three phases of Section 6, in order. Each phase ends at a stop: write the checkpoint report, commit it, tag, and wait. Do not start the next phase until the user replies.
3. Commits follow this repository's style (`<area>: <what> (Dxxx)`), one per numbered item, named paths only (never `git add -A` or `.`). Annotated tags. Notes go in `docs/implementation-notes.md` under headings `## YYYY-MM-DD · P5-S1 · <phase>`. Evidence goes in the git-ignored `docs/evidence/p5-s1/`.
4. **AWS changes are the user's.** The user runs `tf-state-bucket.sh`, `eks-up.sh`, `eks-smoke.sh` and `eks-down.sh` in their own terminal, or approves you running one by name before you run it. You may run, without asking: `terraform fmt`, `init`, `validate` and `plan`; `eks-leftovers.sh`; and read-only `aws ... describe-*`, `list-*` and `get-*` calls with the `fyp-lab` profile. You never run `terraform apply` or `destroy` yourself, never pass `-auto-approve`, never push, and never change GitHub.
5. Do not change `infra/charts/`, any `values-local.yaml`, `infra/local/kind-fyp.yaml`, `infra/ingress/`, `bootstrap-local.sh`, or any phase 4 script. Step 1 adds files; it edits only `.gitignore` and the notes.
6. Files keep LF endings and plain ASCII punctuation: straight quotes, no em or en dashes. The one exception is the `·` in notes headings.
7. When you are unsure between two readings, pick none: ask, or record both in the stop report.
8. Terraform argument names in Section 4 are as Claude remembers the AWS provider. `terraform validate` is the check. Where the provider disagrees, follow the provider's documentation and list the difference in the stop report.
9. Credentials never enter the repository, a commit message, a report or evidence. Account IDs may; they are not secret.

## 1. Where things stand

From your context pass, HEAD `61878b6` on 19 Nov 2026:

1. `main` is clean and equal to origin. `p4-s7-acceptance` is on origin. The last notes entry (`## 2026-11-15 · P4-S7 · Phase C`) still says the tag will be created "once the user confirms"; it exists. Record that in the P5-S1 Phase A notes; do not edit the old entry.
2. `infra/terraform/` is empty and untracked. `.gitignore` has no Terraform patterns.
3. Tools: Terraform 1.15.7, aws-cli 2.35.15, kubectl 1.36.2, Helm 4.2.2, jq 1.7, shellcheck 0.9.0, kubeconform 0.7.0, docker 29.1.3. `docker buildx` is missing, so `pin-image.sh` cannot run; that is step 2's concern, not this step's.
4. Only the AWS profile `default` exists. It belongs to the user's personal account, which owns ECR Public and the CI role. There is no `fyp-lab` profile yet; the user creates it.
5. No script or chart names a zone value. `ap-southeast-1a` to `c` appear only in `infra/local/kind-fyp.yaml`.
6. No StorageClass object exists in the repository, and every chart's `values.yaml` leaves `storageClassName` empty, so on EKS every claim depends on a default StorageClass.
7. Scripts read Patroni and HAProxy through the API server's pod proxy (`/api/v1/namespaces/<ns>/pods/<pod>:<port>/proxy/...`, ports 8008 and 8404). On EKS the control plane must reach pod ports.
8. etcd and Patroni have no placement keys; every other chart takes `nodeSelector` and `tolerations` from values.
9. All nine pinned image indexes list `linux/arm64`.

## 2. Decisions this brief rests on

Earlier entries (Volume 2 and before): D59 (kind timings are not measurements), D60 (Kubernetes 1.36), D71 (images by digest from ECR Public), D75 (Graviton nodes), D83 (`data-layer` unchanged), D102 and D144 item 7 (private kubeconfig per script), D178 (time waits on the monotonic clock).

New in Chat 26, confirmed by the user on 18 and 19 Nov 2026. The register entries are written when the chat closes.

| ID | Decision |
|---|---|
| D210 | Calendar: phase 5 steps 0 to 2 aim for 22 Nov; checkpoint Friday 20 Nov evening. If two clean build-and-destroy cycles have not passed by then, control plane work on kind starts on Saturday alongside this step |
| D211 | Phase 5 runs in an AWS Academy Learner Lab account first (budget USD 50). The personal account is the fallback, not the default |
| D212 | Region `us-east-1` |
| D213 | Terraform uses plain resources, not the community EKS module |
| D214 | Nodes in private subnets, one NAT gateway in one public subnet |
| D215 | Every node is On-Demand |
| D216 | Five node groups of one `large` Graviton node each: `db-a`, `db-b`, `db-c` (one per zone), `instruments` and `workload` (both in the first zone). Every node carries the label `fyp.io/role` (`db`, `instruments` or `workload`). The `instruments` and `workload` nodes carry the taint `fyp.io/role=<role>:NoSchedule`; the `db` nodes carry none. Patroni and etcd, which have no placement keys, can then land only on `db` nodes, and `data-layer` stays unchanged (D83). EKS system pods (CoreDNS, the EBS CSI controller) also land on `db` nodes; accepted and recorded |
| D217 | Patroni's `pg_hba` stays as it is on EKS (password logins from any address). It lives in `data-layer`, and the database is reachable only from inside the VPC: private subnets, no load balancer. Recorded as a limitation |
| D218 | Lab conventions (this brief, Sections 4.2 to 4.4): one committed settings file `infra/terraform/env/lab.tfvars.json` read by Terraform and by the scripts; profile `fyp-lab`; every script checks the caller's account against `lab_account_id` before any AWS call that changes something; Terraform's provider also sets `allowed_account_ids`; the EKS kubeconfig lives at `$HOME/.kube/fyp-eks` |

## 3. Scope

**In:** `.gitignore` Terraform patterns; the settings and backend files; the shared shell library and its tests; `tf-state-bucket.sh`; the `network` and `cluster` Terraform roots; the gp3 StorageClass manifest; `eks-up.sh`, `eks-down.sh`, `eks-leftovers.sh` and `eks-smoke.sh`; two live build-and-destroy cycles.

**Out:** any chart, values file or Helm release; `values-eks.yaml` (step 2); `bootstrap-eks.sh` (step 2); installing `docker buildx`; the item 84 script checks (step 2); Chaos Mesh (step 3); the application repository; the personal AWS account.

## 4. Specification

### 4.1 Repository hygiene

1. `.gitignore` gains: `.terraform/`, `*.tfstate`, `*.tfstate.*`, `*.tfplan`, `crash.log`, `crash.*.log`, `override.tf`, `override.tf.json`, `*_override.tf`, `*_override.tf.json`. `.terraform.lock.hcl` stays tracked.
2. The P5-S1 notes start with the context pass summary and the `p4-s7-acceptance` note from Section 1 item 1.

### 4.2 Settings: `infra/terraform/env/`

1. `lab.tfvars.json`, committed. Keys and Phase A values:

```json
{
  "aws_profile": "fyp-lab",
  "region": "us-east-1",
  "lab_account_id": "000000000000",
  "cluster_name": "fyp",
  "kubernetes_version": "1.36",
  "cluster_role_name": "FROM-STEP-0",
  "node_role_name": "FROM-STEP-0",
  "zones": ["us-east-1a", "us-east-1b", "us-east-1c"],
  "instance_type": "m6g.large",
  "ami_type": "AL2023_ARM_64_STANDARD",
  "vpc_cidr": "10.40.0.0/16",
  "addon_versions": {
    "vpc-cni": "FROM-PHASE-B",
    "kube-proxy": "FROM-PHASE-B",
    "coredns": "FROM-PHASE-B",
    "aws-ebs-csi-driver": "FROM-PHASE-B"
  }
}
```

   The placeholders are filled at the start of Phase B from the user's step 0 output and a read-only add-on query. Every script refuses to run while any value is `000000000000`, `FROM-STEP-0` or `FROM-PHASE-B`.
2. `lab.s3.tfbackend`, committed: `bucket = "fyp-tfstate-<lab_account_id>"`, `region = "us-east-1"`, `profile = "fyp-lab"`, `use_lockfile = true`, `encrypt = true`. No `key`: each root passes its own (`network/terraform.tfstate`, `cluster/terraform.tfstate`) with `-backend-config="key=..."`. Native S3 locking needs Terraform 1.10 or later; 1.15.7 is installed, so no DynamoDB table.
3. Both roots declare every key of `lab.tfvars.json` as a variable, so `-var-file` gives no undeclared-variable warnings. Variables a root does not use are fine.

### 4.3 Shared shell library: `infra/scripts/lib/aws-lab.sh`

Sourced, never run. Every new script in this step sources it. It:

1. Sets `REPO_ROOT`, `LAB_VARS=${REPO_ROOT}/infra/terraform/env/lab.tfvars.json`, and reads `aws_profile`, `region`, `lab_account_id` and `cluster_name` from it with `jq`.
2. Exports `AWS_PROFILE` and `AWS_REGION` from those values (overriding whatever the shell had), and `EKS_KUBECONFIG=${HOME}/.kube/fyp-eks`.
3. Provides `lab_guard`: refuses (exit 3) if any placeholder remains in `lab.tfvars.json`; calls `aws sts get-caller-identity`; on an expired or missing token, dies with "Learner Lab credentials in profile fyp-lab are missing or expired: paste fresh ones from AWS Details"; if the account is not `lab_account_id`, dies naming both accounts and saying no AWS change was made. On success it prints one line: account, profile, region.
4. Provides `use_eks_kubeconfig`: exports `KUBECONFIG=${EKS_KUBECONFIG}` and dies if the file does not exist. The phase 4 scripts honour a pre-set `KUBECONFIG` (context pass Section I), so step 2 can reuse them unchanged.
5. Provides `mono_ns` (Python `time.monotonic_ns()`, as the phase 4 scripts do) and `utc_stamp`, and `step` and `die` like `bootstrap-local.sh`'s.
6. Provides `confirm "<question>"`: prints the question, reads a line from the terminal, and returns 0 only for `yes`. Scripts that change AWS call it before every apply or destroy.
7. Tests in `infra/scripts/tests/aws-lab/` with a fake `aws` on `PATH`, in the style of the pre-run gate tests, and a runner that touches no AWS: a placeholder in the settings refuses; the lab account passes; another account refuses and names both; an `ExpiredToken` error refuses with the refresh message.

### 4.4 `infra/scripts/tf-state-bucket.sh`

1. `lab_guard`. If bucket `fyp-tfstate-<lab_account_id>` exists (`aws s3api head-bucket`), print so and exit 0.
2. Otherwise, after `confirm`: create it in `us-east-1` (no location constraint in that region), enable versioning, block all public access. Print each result.
3. Idempotent; `shellcheck` clean.

### 4.5 Terraform root `infra/terraform/network/` (long-lived)

1. `versions.tf`: `required_version = ">= 1.10"`; the `hashicorp/aws` provider pinned with `~>` to the newest 6.x release on the registry when you write it (report the version); `backend "s3" {}`.
2. Provider: `region = var.region`, `profile = var.aws_profile`, `allowed_account_ids = [var.lab_account_id]`, `default_tags` with `Project = "fyp"`, `ManagedBy = "terraform"`, `Layer = "network"`.
3. Resources:
   - `aws_vpc` with `var.vpc_cidr`, DNS support and DNS hostnames on, `Name = "fyp"`.
   - Three private subnets, `cidrsubnet(var.vpc_cidr, 4, i)` (a /20 each, handoff failure mode 3), one per entry of `var.zones`, named `fyp-private-<zone>`, tagged `kubernetes.io/role/internal-elb = "1"`.
   - One public subnet `cidrsubnet(var.vpc_cidr, 8, 48)` in `var.zones[0]`, `fyp-public-<zone>`, tagged `kubernetes.io/role/elb = "1"`, `map_public_ip_on_launch = false`.
   - Internet gateway; a public route table with `0.0.0.0/0` to it, associated with the public subnet.
   - One private route table, associated with all three private subnets, with no default route. The `cluster` root adds the NAT route.
4. Outputs: `vpc_id`, `vpc_cidr`, `private_subnet_ids` (a map from zone to ID), `public_subnet_id`, `private_route_table_id`.
5. Nothing here costs money while it sits idle. It stays between sessions.

### 4.6 Terraform root `infra/terraform/cluster/` (one per session)

1. Same `versions.tf` pattern and provider, with `Layer = "cluster"`.
2. `data "terraform_remote_state" "network"` from the same bucket, key `network/terraform.tfstate`, with `profile` and `region` from the variables.
3. `data "aws_iam_role"` for `var.cluster_role_name` and `var.node_role_name`. No `aws_iam_*` resource is created anywhere: Learner Lab refuses role creation.
4. NAT: `aws_eip` (`domain = "vpc"`), `aws_nat_gateway` in the public subnet, and `aws_route` `0.0.0.0/0` in the private route table to it.
5. `aws_eks_cluster` named `var.cluster_name`:
   - `role_arn` from the cluster role; `version = var.kubernetes_version`;
   - `vpc_config`: the three private subnets, private and public endpoint access both on, no `public_access_cidrs` (the default, open; the endpoint is IAM-authenticated and lives for one session; recorded as a limitation);
   - `access_config`: `authentication_mode = "API"`, `bootstrap_cluster_creator_admin_permissions = true`, so the lab role that creates the cluster is its admin;
   - `bootstrap_self_managed_addons = false`, because the add-ons are managed below;
   - no `encryption_config` (it would need a KMS key), no `enabled_cluster_log_types` (it would create a log group);
   - `depends_on` the NAT route.
6. Add-ons (`aws_eks_addon`), each at `var.addon_versions[<name>]`, `resolve_conflicts_on_create = "OVERWRITE"`, and no `service_account_role_arn` (no IRSA; each uses the node role):
   - `vpc-cni` and `kube-proxy` after the cluster and before the node groups;
   - `coredns` and `aws-ebs-csi-driver` after the node groups (CoreDNS needs nodes to become active).
7. `aws_launch_template` for the nodes with only: `metadata_options` (`http_endpoint = "enabled"`, `http_tokens = "required"`, `http_put_response_hop_limit = 2`) and instance tags. No `image_id`, no security groups, no network interfaces, no key pair. The hop limit of 2 lets pods reach the node role's credentials through the metadata service; the EBS CSI controller depends on that, because there is no IRSA. Leaving out security groups lets EKS attach its cluster security group, which allows the control plane to reach pod ports (Section 1 item 7).
8. `aws_eks_node_group` for each of the five groups of D216, through one `for_each` map. Each: `node_role_arn` from the node role; `subnet_ids` = the one private subnet of its zone (`db-a`, `instruments` and `workload` in `var.zones[0]`, `db-b` in `[1]`, `db-c` in `[2]`); `ami_type = var.ami_type`; `instance_types = [var.instance_type]`; `capacity_type = "ON_DEMAND"`; `scaling_config` with `desired_size`, `min_size` and `max_size` all 1; `update_config { max_unavailable = 1 }`; the launch template at its latest version; `labels = { "fyp.io/role" = <role> }`; and for `instruments` and `workload` a `taint` with key `fyp.io/role`, value the role, effect `NO_SCHEDULE`. `depends_on` the `vpc-cni` and `kube-proxy` add-ons and the NAT route.
9. Outputs: `cluster_name`, `cluster_endpoint`, `cluster_version`, `cluster_security_group_id`, node group names.
10. Five instances and 10 vCPU in total, inside Learner Lab's limits of 9 instances and 32 vCPU. Nothing scales: no cluster autoscaler, and every group's `max_size` is 1.

### 4.7 `infra/manifests/storageclass-gp3.yaml`

StorageClass `gp3`: provisioner `ebs.csi.aws.com`, `volumeBindingMode: WaitForFirstConsumer`, `reclaimPolicy: Delete`, `allowVolumeExpansion: true`, parameter `type: gp3`, annotation `storageclass.kubernetes.io/is-default-class: "true"`. No encryption parameter: it would depend on a KMS key the lab may refuse. Recorded as a limitation. The charts' empty `storageClassName` then resolves to `gp3`.

### 4.8 `infra/scripts/eks-up.sh`

1. Source the library. Check tools: `terraform`, `aws`, `kubectl`, `jq`, `python3`. `lab_guard`.
2. Print: "The Learner Lab session needs at least 60 minutes left. Check the timer now." Then `confirm "Continue?"`.
3. Die unless the state bucket exists, naming `tf-state-bucket.sh`.
4. For `network`, then `cluster`: `terraform init` with the backend file and the root's key; `terraform plan -var-file=... -out=<root>.tfplan -detailed-exitcode`. Exit code 0: nothing to do. Exit code 2: show the plan summary, `confirm "Apply <root>?"`, then `terraform apply <root>.tfplan`. Any other exit code: die. Delete the plan file after use.
5. Take `mono_ns` just before the `cluster` plan, for the cold-start time.
6. After each apply, save `terraform state pull` to `docs/evidence/p5-s1/state-<root>-<utc>.json`.
7. Write the kubeconfig: `aws eks update-kubeconfig --name <cluster> --region <region> --profile fyp-lab --kubeconfig "${EKS_KUBECONFIG}" --alias fyp-eks`, then `chmod 600`. `use_eks_kubeconfig`.
8. Wait, up to 15 minutes, until 5 nodes are `Ready`. Print `kubectl get nodes -L topology.kubernetes.io/zone,kubernetes.io/arch,fyp.io/role` and each node's taints.
9. `kubectl apply -f infra/manifests/storageclass-gp3.yaml`. Die unless exactly one StorageClass is marked default.
10. Print the cold-start time (from the `cluster` plan to here, in seconds) and append one line to `docs/evidence/p5-s1/cold-start.txt`: UTC time, seconds, Terraform and provider versions.
11. Print the line to export the kubeconfig in the user's shell.
12. A second run with nothing to change finishes without asking anything, apart from step 2.

### 4.9 `infra/scripts/eks-down.sh`

1. Source the library; `lab_guard`.
2. If the cluster exists (`aws eks describe-cluster`) and its API answers through `${EKS_KUBECONFIG}`:
   1. If any `Service` of type `LoadBalancer` exists in any namespace, die and list them. Nothing is deleted.
   2. Uninstall every Helm release in every namespace (`helm list -A`), printing each. In step 1 there are none; step 2 will have five.
   3. Delete every PVC in every namespace. Wait, up to 5 minutes, until no PersistentVolume is left, and record the EBS volume IDs (`spec.csi.volumeHandle`) the PVs held before deletion.
   4. Delete namespace `p5-smoke` if present.
3. If the cluster does not exist or its API does not answer, say so and go straight to Terraform.
4. `cluster` root: `terraform plan -destroy -out=...`, `confirm "Destroy cluster?"`, apply. The `network` root stays. With `--all`, the `network` root is destroyed afterwards, after its own `confirm`. `--all` is for the end of the project, not for a session.
5. Run `eks-leftovers.sh` and exit with its code.

### 4.10 `infra/scripts/eks-leftovers.sh`

Read-only. `lab_guard`. Counts and lists, in `us-east-1`:

1. EKS clusters;
2. EC2 instances in any state except `terminated`;
3. EBS volumes, all of them (the lab account holds nothing else);
4. NAT gateways not in state `deleted`;
5. Elastic IPs;
6. load balancers (`elbv2` and classic `elb`);
7. network interfaces in the `fyp` VPC.

One line per kind with its count, the IDs if any, then `LEFTOVERS: NONE` with exit 0, or `LEFTOVERS: FOUND` with exit 1. Right after a destroy, a NAT gateway or ENI may still be deleting: retry every 15 s for up to 5 minutes before reporting `FOUND`.

### 4.11 `infra/scripts/eks-smoke.sh`

Proves storage, placement and the API proxy on a fresh cluster. `lab_guard`, `use_eks_kubeconfig`. It changes the cluster and, through the EBS CSI driver, creates and deletes three EBS volumes. Manifests are templates under `infra/scripts/eks-smoke/`.

1. Image: `public.ecr.aws/docker/library/busybox`, pinned by index digest. In Phase A, check that the index lists `linux/arm64` and that `busybox --list` in the image includes `httpd`. If it does not, use `public.ecr.aws/nginx/nginx` by digest, serving from the volume, and report it.
2. Namespace `p5-smoke`. For each zone in `zones`: a 1Gi PVC with no `storageClassName` (so the default class is exercised) and a pod with `nodeSelector` on that zone and `fyp.io/role: db`. The pod writes `zone=<zone>` and the UTC time to `index.html` on the volume, then serves the volume over HTTP on port 8080.
3. Checks, each printing PASS or FAIL with evidence:
   1. every pod `Ready` within 5 minutes, on a `db` node in its zone;
   2. every PVC `Bound`, its PV's node affinity naming the pod's zone, StorageClass `gp3`;
   3. `kubectl get --raw /api/v1/namespaces/p5-smoke/pods/<pod>:8080/proxy/index.html` returns that pod's zone line (the control plane reaches a pod port, as `switchover.sh` needs);
   4. a pod with `nodeSelector` `fyp.io/role: workload` and no toleration stays `Pending` for 60 s, with an event naming an untolerated taint; the same pod with the toleration runs on the `workload` node. The same pair for `instruments`;
   5. a pod with no `nodeSelector` and no toleration, three replicas of a Deployment, lands only on `db` nodes;
   6. where CoreDNS and the EBS CSI controller pods are running (node and role): recorded, not judged.
4. Clean up: delete the namespace, wait until the three PVs are gone, then check with `aws ec2 describe-volumes` that their volume IDs no longer exist (up to 5 minutes).
5. Write everything to `docs/evidence/p5-s1/smoke-<utc>.txt`. Print `SMOKE: PASS` or `SMOKE: FAIL` last. Exit 0 only on pass.

## 5. Exit checks

### Phase A, no AWS calls

1. `terraform fmt -check -recursive infra/terraform`. In each root, `terraform init -backend=false` and `terraform validate`. Commit both `.terraform.lock.hcl` files.
2. `shellcheck` and `bash -n` on every new script; the library's tests pass.
3. `kubeconform -strict` on `storageclass-gp3.yaml` and on every smoke template rendered with sample values.
4. The busybox digest checks of 4.11 item 1.
5. `git diff --stat 61878b6` lists only new files, `.gitignore` and the notes.

### Phase B, the first live cycle (user present; session with at least 90 minutes left)

6. **Settings.** The user pastes the step 0 output and fresh `fyp-lab` credentials. You fill `lab.tfvars.json`: `lab_account_id`, the two role names, the three zones (none of them with zone ID `use1-az3`; report the zone IDs), `instance_type` (`m6g.large` if the dry run allowed it, else `t4g.large`, and record it), and the four add-on versions from `aws eks describe-addon-versions --kubernetes-version 1.36 --addon-name <name>`, taking each add-on's default version for 1.36. Commit. Report the role names, their trust policies and attached policies as step 0 showed them, and whether the node role's policies cover EBS volume creation and the VPC CNI.
7. **Guards.** Read-only: with the personal profile (`terraform plan` in `network` with `-var aws_profile=default`), the provider refuses with its allowed-account error. If the previous session's credentials are still in `fyp-lab` before the user refreshes them, `eks-leftovers.sh` refuses with the refresh message; if not, say so.
8. **State bucket.** The user runs `tf-state-bucket.sh`. A second run says the bucket exists.
9. **Up.** The user runs `eks-up.sh`. Record the cold-start time, the node table and the taints.
10. **No drift.** `terraform plan -detailed-exitcode` in both roots exits 0.
11. **Smoke.** The user runs `eks-smoke.sh`, or approves you running it. `SMOKE: PASS`.
12. **Cluster facts.** Record `aws eks describe-cluster` (version, platform version, endpoint access, cluster security group), the AMI of each node group, `kubectl get nodes -o wide`, and the add-on versions in force.
13. **Down.** The user runs `eks-down.sh`. `LEFTOVERS: NONE`. Record the destroy time.

### Phase C, the second cycle

14. In the same session if at least 60 minutes remain, otherwise the next: the user runs `eks-up.sh`, `eks-smoke.sh` and `eks-down.sh` back to back, answering only the confirmations, with no other command in between. All three pass, and `LEFTOVERS: NONE`.
15. A second `eks-up.sh` straight after the first (before the smoke) asks nothing and changes nothing.
16. Both cold-start and destroy times are in the report, side by side.

## 6. Phases and stops

### Phase A: code, no AWS

1. Commit this brief and the context pass; start the P5-S1 notes (4.1 item 2).
2. 4.1 to 4.11, one commit per numbered section, each with its static checks.
3. Exit checks 1 to 5.

**Stop 1:** report `docs/checkpoints/p5-s1-a.md`: the file tree under `infra/terraform/`, the provider version, every difference between Section 4's argument names and the provider's, the busybox (or nginx) digest and its checks, and the library test results. Tag `p5-s1-a-code`. The user pushes.

### Phase B: the first live cycle

1. Exit checks 6 to 13, in order. Stop at the first failure, report it with its evidence, and wait. If the session timer runs low, the user runs `eks-down.sh` first; a half-finished Phase B is resumed in a new session, never left up.

**Stop 2:** report `docs/checkpoints/p5-s1-b.md` with every check, its evidence path and its verdict, plus the lab's budget figure the user reads from the lab page. Tag `p5-s1-b-first-cycle`.

### Phase C: the second cycle

1. Exit checks 14 to 16.

**Stop 3:** report `docs/checkpoints/p5-s1-c.md`. Tag `p5-s1-terraform` once the user confirms. This is the Friday 20 Nov checkpoint of D210.

## 7. Common mistakes

1. **Running Terraform against the personal account.** The default profile is the personal one. The scripts force `fyp-lab` and check the account, and the provider has `allowed_account_ids`; do not bypass either, not even for a quick `plan`.
2. **Creating IAM roles, an OIDC provider, a KMS key or a log group.** Learner Lab refuses the first three, and each needs to stay out of every resource, including through defaults (`encryption_config`, `enabled_cluster_log_types`).
3. **Security groups in the launch template.** EKS then does not attach its cluster security group to the nodes, and the control plane cannot reach pod ports (exit check 11.3) or, in some setups, the nodes cannot join.
4. **Instance metadata hop limit 1.** The EBS CSI controller then cannot reach the node role's credentials, and PVCs stay `Pending` with no clear error. Look at `kubectl describe pvc` and the controller's logs, not the pod's.
5. **`max_size` above `desired_size`, or an autoscaler.** Learner Lab deletes the account at 20 running instances.
6. **Destroying the cluster with PVCs still present.** Their EBS volumes outlive the cluster and keep costing money. `eks-down.sh` deletes PVCs first; `eks-leftovers.sh` proves it.
7. **A `Service` of type `LoadBalancer`.** It creates a load balancer outside Terraform's state, and the VPC cannot be deleted while it exists.
8. **Leaving a cluster up when the session ends.** The nodes stop and the control plane keeps billing.
9. **Zone names as if they were zone IDs.** `us-east-1a` maps to different physical zones in different accounts. Check the zone ID, and keep `use1-az3` out (EKS does not place its control plane there).
10. **`kubectl` with no `KUBECONFIG`.** The phase 4 scripts then fall back to kind and die. Every EKS command uses `${EKS_KUBECONFIG}`.
11. **`-auto-approve`, or running `apply` or `destroy` yourself.**
12. **Editing charts, `values-local.yaml`, the kind config or phase 4 scripts.**
13. **Committing with `git add -A`.**

## 8. Brief corrections

### 19 Nov 2026, after your conflict list

1. 4.2 item 2: `lab.s3.tfbackend` has no `bucket`. The scripts pass `-backend-config="bucket=fyp-tfstate-${lab_account_id}"` together with `key`, reading the account ID from `lab.tfvars.json`. The `cluster` root's `terraform_remote_state` builds the bucket name from `var.lab_account_id` the same way. The account ID has one source.
2. Section 1: HEAD is `5a395d0` (`p5-s1/0: context pass`). Phase A item 1 commits the brief only. Exit check 5 still diffs against `61878b6`.
3. 4.8 item 12 and exit check 15: the session-timer confirm (4.8 item 2) always asks. Check 15 means no prompt other than that one.
4. Section 0 item 3 for this brief: one commit per section, 4.1 to 4.11, plus the brief. Section 6 wins.
5. Exit check 7, expired token: Phase B records "not testable live: no earlier credentials in `fyp-lab`". The library test with the fake `aws` (4.3 item 7) covers it. If Phase C starts in a new session, run `eks-leftovers.sh` before the user pastes fresh credentials and record the refusal; if Phase C runs in the same session, record "not testable live" again.
6. 4.8 items 5 and 10: take a second `mono_ns` after the `cluster` apply is confirmed. Record both times, plan-to-Ready and apply-to-Ready. Apply-to-Ready is the cold-start figure; plan-to-Ready includes the user's thinking time.
7. 4.8 item 10: append to `cold-start.txt` only when the `cluster` root actually applied.
8. 4.8 and 4.9: also record AWS's own timestamps as a cross-check of the WSL clock, which drifted about 8% on 15 Nov: the cluster's and each node group's `createdAt` from `describe-*`, and for the destroy, the time the cluster stops being found. These are operational times, not measurements.
9. Exit check 4: the anonymous pull from `public.ecr.aws` is a registry read, allowed in Phase A. Record "amd64 variant checked with `busybox --list`; arm64 present in the index". The arm64 variant is proven live by exit check 11.
10. Tool checks: `eks-down.sh` checks `terraform`, `aws`, `kubectl`, `helm`, `jq`; `eks-smoke.sh` checks `aws`, `kubectl`, `jq`; `eks-leftovers.sh` checks `aws`, `jq`.

### 19 Nov 2026, after Stop 1

11. Section 7 of p5-s1-a.md, additions 1 to 10: accepted.
12. eks-down.sh, PVs left after the 5-minute wait: do not stop. Print each remaining
    PV with its node and host path, write them to
    docs/evidence/p5-s1/orphan-volumes-<utc>.txt, and ask
    confirm "Destroy the cluster anyway? Data on these volumes is deleted with the nodes."
    Answering no destroys nothing. A cluster left up costs about USD 0.55 an hour
    and its stopped nodes may be replaced when the lab session ends. With local-path
    nothing needs deleting by hand; eks-leftovers.sh still proves the root volumes
    are gone.

### 19 Nov 2026, Phase B storage

#### 13. Storage moves from the EBS CSI driver to local-path

Why: the Lab node role has only AmazonEKSWorkerNodePolicy, AmazonEKS_CNI_Policy and
AmazonEC2ContainerRegistryReadOnly. None allows ec2:CreateVolume or ec2:AttachVolume.
The user's attempt to attach AmazonEBSCSIDriverPolicy was refused (AccessDenied,
iam:AttachRolePolicy, no identity-based policy allows it). IRSA and Pod Identity need
roles the lab will not let us create. Volumes therefore live on each node's root gp3
volume through rancher local-path-provisioner. The IR's four fault classes (process
kill, network delay, network partition, storage IO latency) remove no node, so
node-bound data is acceptable. The chat records this as D220, a deviation from IR
Figure 2.4.

Changes:
1. 4.2 and 4.6: remove aws-ebs-csi-driver from addon_versions in lab.tfvars.json,
   from the variable declarations, and from the cluster root's add-ons. vpc-cni,
   kube-proxy and coredns stay. Exit check 6 now fills three add-on versions.
2. 4.6 launch template: add a root block device mapping, gp3, 40 GiB,
   delete_on_termination true. Read the root device name of the EKS 1.36 AL2023 arm64
   AMI (ami-07b95eb1fb13fdf89) with aws ec2 describe-images (read-only) instead of
   assuming /dev/xvda. Keep the metadata hop limit at 2; note that storage no longer
   needs it.
3. 4.7: replace storageclass-gp3.yaml with infra/manifests/local-path-storage.yaml,
   based on deploy/local-path-storage.yaml from rancher/local-path-provisioner v0.0.37.
   Sandbox check, 19 Nov 2026: provisioner image
   docker.io/rancher/local-path-provisioner:v0.0.37; helper image
   docker.io/library/busybox (unpinned); StorageClass local-path,
   WaitForFirstConsumer, reclaimPolicy Delete; path /opt/local-path-provisioner;
   no default-class annotation. Edits:
   a. pin the provisioner image by index digest; confirm the index lists linux/arm64;
      report the digest;
   b. set the helper image to the busybox already pinned for the smoke test:
      public.ecr.aws/docker/library/busybox@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec
   c. add storageclass.kubernetes.io/is-default-class: "true" to the StorageClass;
   d. keep the upstream namespace local-path-storage.
   Apply it wherever step 1 now applies storageclass-gp3.yaml, and report where that
   is. Also report, read-only, which StorageClass kind uses today (name and
   provisioner).
4. eks-down.sh: after deleting PVCs, wait until their PVs are gone. There are no
   separate EBS volumes to wait for. eks-leftovers.sh is unchanged: its EBS volume
   check now catches node root volumes that outlive their instances.
5. eks-smoke.sh:
   - check 2: PVC Bound, StorageClass local-path, PV node affinity names the node the
     pod runs on, and that node's zone label equals the pod's zone;
   - new check, persistence: delete one pod, recreate it on the same PVC, read
     index.html back unchanged. A Patroni process kill relies on exactly this;
   - new check: exactly one StorageClass is marked default; record any other class
     EKS created;
   - check 6: record where the local-path-provisioner and CoreDNS pods run, instead
     of the EBS CSI controller;
   - clean-up (item 4): wait until the three PVs are gone; drop the describe-volumes
     step.
6. Run the Phase A checks on the changed files: fmt, validate in both roots,
   shellcheck, the library tests, kubeconform -strict on local-path-storage.yaml.
   One commit for this correction. Then stop and report. The user runs eks-up.sh
   only after the chat reviews your report.

Not changed: charts, values-local.yaml, the kind config, phase 4 scripts, data-layer.

#### 14. Node replacement warning, node repair, instruments storage, live guard

1. Append corrections 11, 12 (as above), 13 and 14 to Section 8 of the repo copy of
   the brief: 11 and 12 under "19 Nov 2026, after Stop 1", 13 and 14 under a new
   heading "19 Nov 2026, Phase B storage". The chat updates its copy to match.
2. eks-up.sh: when the cluster already exists and the cluster plan updates or
   replaces any aws_eks_node_group or the launch template, print
   "WARNING: node replacement deletes local-path data on that node (D220)"
   with the resource addresses, before the apply confirm. Warning only; the confirm
   still decides. Read it from terraform show -json on the saved plan.
3. Report the node_repair_config value of each node group from the plan. It must
   not be enabled: an automatic node repair is a node replacement.
4. eks-smoke.sh, new check: a pod with the instruments toleration and nodeSelector
   fyp.io/role: instruments, on a 1Gi PVC with no storageClassName, reaches Ready
   within 5 minutes and its PV's node affinity names the instruments node. Upstream
   helper pods tolerate every taint (provisioner.go v0.0.37, checked in a sandbox),
   so this should pass. It proves step 2's Prometheus storage will provision.
   Cleaned up with the rest.
5. Exit check 7 against the real S3 backend: approved, init and plan only. Record
   that use_lockfile writes and removes a lock object during the plan.
6. Static checks on the changed files, one commit, then report:
   - the m6g.large zone offering result (use1-az4, use1-az6, use1-az1);
   - the three default add-on versions for 1.36;
   - the exit check 7 result;
   - the commit hash.
   Stop. The user runs eks-up.sh after the chat's go.

### 19 Nov 2026, after Stop 2

#### 15. Cold start on the wall clock, session-ended guard, operating rules

Accepted after Stop 2. Lab budget used after session 1: USD 1.50 of 50, as read 20 Nov; meter may lag.

1. Cold start. Cycle 1's figure is the wall-clock one: about 1041 s from the first resource's AWS CreateTime to 5 Ready nodes. The monotonic 907.2 s lost 134 s while the WSL VM was likely paused, so record it as secondary. From now on, eks-up.sh and eks-down.sh also take UTC wall-clock stamps (`date +%s.%N`) at the same points as `mono_ns`, and the report gives wall-clock first, monotonic second, and the AWS cross-check. Fix the Stop 2 report and `cold-start.txt` for cycle 1.
2. lab_guard: when an AWS call fails with an explicit deny naming `voc-cancel-cred`, die with "Learner Lab session has ended: start the lab and paste fresh credentials into fyp-lab". Find out which call refused at 11:54Z (sts or a later one). If `sts get-caller-identity` still succeeds in that state, probe one read-only call inside lab_guard (for example `ec2 describe-regions`) so the guard catches it before any work. Add a fake-aws scenario for it; all scenarios must pass.
3. Notes, operating rules (no code):
   - start eks-down.sh with at least 25 minutes left on the session;
   - if a session ends during an apply or destroy: start the lab, paste fresh credentials, check for a leftover `.tflock` object in the state bucket and tell the user before anything else; the user decides on force-unlock and reruns eks-down.sh.
4. Phase C start: the fyp-lab credentials are still the stale ones from session 1. Run eks-leftovers.sh now and record the session-ended refusal (the exact error and which call produced it). This replaces correction 5's "not testable live". Do not ask the user for fresh credentials yet.
5. One commit. Append correction 15 to Section 8. Update p5-s1-b.md with the budget figure and item 1, then tag p5-s1-b-first-cycle. Stop; the user pushes.
