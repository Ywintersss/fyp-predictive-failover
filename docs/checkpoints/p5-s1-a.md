# P5-S1 Phase A: code, no AWS (Stop 1)

Date: 19 Nov 2026. Brief: `docs/briefs/CC_Brief_P5_S1_Terraform.md` with
Section 8 corrections 1 to 10. Phase A made no AWS API call, no
`terraform plan` against a backend, no `apply`, and created no cluster. The
only network reads were the Terraform registry (provider download and version
list), the kubeconform schema download, and the anonymous `public.ecr.aws`
busybox pull allowed by correction 9.

Evidence (git-ignored), in `docs/evidence/p5-s1/`: `a-terraform.txt`,
`a-shell.txt`, `a-kubeconform.txt`, `a-busybox-check.txt`, `a-diffstat.txt`.

## 1. Commits

| Commit | Section |
|---|---|
| `6a99aca` | brief, with Section 8 corrections 1 to 10 |
| `0f7da70` | 4.1 `.gitignore`, notes start |
| `deefed4` | 4.2 `env/lab.tfvars.json`, `env/lab.s3.tfbackend` |
| `33d799c` | 4.3 `lib/aws-lab.sh` and its tests |
| `7875dce` | 4.4 `tf-state-bucket.sh` |
| `9fadd3b` | 4.5 root `network` |
| `99d9bc2` | 4.6 root `cluster` |
| `44f3775` | 4.7 `storageclass-gp3.yaml` |
| `cae4d56` | 4.8 `eks-up.sh` |
| `f5ba688` | 4.9 `eks-down.sh` |
| `bbb13e3` | 4.10 `eks-leftovers.sh` |
| `6a2b4d2` | 4.11 `eks-smoke.sh` and `eks-smoke/` templates |

One local amend: the first `eks-leftovers.sh` commit had a shellcheck
directive inside a `case` branch (shellcheck SC1124). It was fixed and the
commit amended before anything else was committed (nothing is pushed).

## 2. File tree under infra/terraform/

```
infra/terraform/
  env/
    lab.tfvars.json          committed settings (placeholders until Phase B)
    lab.s3.tfbackend         region, profile, use_lockfile, encrypt; no bucket, no key
  network/
    versions.tf              terraform >= 1.10, hashicorp/aws ~> 6.73, backend "s3" {}, provider
    variables.tf             every key of lab.tfvars.json
    main.tf                  VPC, 3 private /20, 1 public /24, IGW, route tables
    outputs.tf               vpc_id, vpc_cidr, private_subnet_ids (zone -> id), public_subnet_id, private_route_table_id
    .terraform.lock.hcl
  cluster/
    versions.tf              same pattern, Layer = "cluster"
    variables.tf             same declarations as network/variables.tf
    main.tf                  remote state, IAM role data sources, EIP + NAT + route, EKS cluster,
                             add-ons, launch template, five node groups
    outputs.tf               cluster_name, cluster_endpoint, cluster_version,
                             cluster_security_group_id, node_group_names
    .terraform.lock.hcl
```

Subnets from `vpc_cidr` 10.40.0.0/16: private 10.40.0.0/20, 10.40.16.0/20,
10.40.32.0/20 (zones[0..2]); public 10.40.48.0/24 (zones[0]). No overlap.

## 3. Provider version

`hashicorp/aws` **6.73.0**, the newest 6.x on the registry on 19 Nov 2026
(registry list ends 6.71.0, 6.72.0, 6.73.0). Constraint `~> 6.73`. Terraform
1.15.7 (it reports 1.17.2 as the latest; not upgraded, the brief names
1.15.7). Lock files: one `h1:` hash (linux_amd64, from this machine) and 16
`zh:` hashes per root.

## 4. Section 4 argument names against the provider

`terraform validate` passes in both roots with 0 warnings and 0 errors. No
argument name in Section 4 differs from provider 6.73.0. How the wording
maps to arguments, where it is not literal:

| Brief | Implemented as |
|---|---|
| 4.6 item 5 "private and public endpoint access both on" | `vpc_config { endpoint_private_access = true, endpoint_public_access = true }` |
| 4.6 item 7 "instance tags" | `tag_specifications { resource_type = "instance", tags = {...} }` (default_tags do not reach instances launched by a node group) |
| 4.6 item 8 "the launch template at its latest version" | `launch_template { id = ..., version = aws_launch_template.node.latest_version }` |
| 4.6 item 8 taint | `dynamic "taint"` with `key`, `value`, `effect = "NO_SCHEDULE"` |
| 4.6 item 6 add-on ordering | two `for_each` resources: `aws_eks_addon.before_nodes` (vpc-cni, kube-proxy) and `aws_eks_addon.after_nodes` (coredns, aws-ebs-csi-driver, `depends_on` the node groups); the node groups `depends_on` `before_nodes` and the NAT route |

Not checkable without AWS: `terraform validate` does not check the keys of
`terraform_remote_state`'s `config` (`bucket`, `key`, `region`, `profile`),
nor that the IAM roles and add-on versions exist. The first `plan` in Phase B
checks those.

## 5. busybox (exit check 4)

- Image: `public.ecr.aws/docker/library/busybox:1.37.0`
- Index digest: `sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec`
  (OCI image index).
- Index platforms: linux/amd64, arm/v5, arm/v6, arm/v7, **arm64/v8**
  (`sha256:d82c2ab9...`), 386, ppc64le, riscv64, s390x.
- `busybox --list` in the amd64 variant includes `httpd` (`BusyBox v1.37.0
  (2024-09-26 21:31:42 UTC)`). **amd64 variant checked with `busybox --list`;
  arm64 present in the index.** The arm64 variant is proven live by exit check 11.
- No fallback to nginx was needed.
- Extra: the zone pod's exact command (from `pod-zone.yaml`) was run in that
  image locally with `--tmpfs /data`; `curl` of `/index.html` returned
  `zone=us-east-1a` and the UTC line.

## 6. Exit checks

| # | Check | Result | Evidence |
|---|---|---|---|
| 1 | `terraform fmt -check -recursive`; `init -backend=false` + `validate` in each root; lock files committed | PASS (fmt clean; both valid, 0 warnings) | `a-terraform.txt` |
| 2 | `shellcheck` and `bash -n` on every new script; library tests | PASS (8 files clean; 9/9 scenarios) | `a-shell.txt` |
| 3 | `kubeconform -strict` on `storageclass-gp3.yaml` and every smoke template rendered with sample values | PASS (7 resources valid, schema 1.36.0) | `a-kubeconform.txt` |
| 4 | busybox digest checks | PASS (Section 5) | `a-busybox-check.txt` |
| 5 | `git diff --stat 61878b6`: only new files, `.gitignore`, notes | PASS (62 files, 2750 insertions; only `.gitignore` and `docs/implementation-notes.md` are modified, everything else is added) | `a-diffstat.txt` |

Library tests (`infra/scripts/tests/aws-lab/run.sh`), each run in a temporary
copy with `HOME` empty, the fake `aws` first on `PATH`, and the shell starting
with `AWS_PROFILE=default`, `AWS_REGION=ap-southeast-1` and an
`AWS_ACCESS_KEY_ID` set:

```
1-placeholder-account    PASS  exit 3 (want 3), aws calls 0 (want 0)
2-placeholder-roles      PASS  exit 3 (want 3), aws calls 0 (want 0)
3-placeholder-addon      PASS  exit 3 (want 3), aws calls 0 (want 0)
4-lab-account            PASS  exit 0 (want 0), aws calls 1 (want 1)
5-other-account          PASS  exit 1 (want 1), aws calls 1 (want 1)
6-expired-token          PASS  exit 1 (want 1), aws calls 1 (want 1)
7-missing-profile        PASS  exit 1 (want 1), aws calls 1 (want 1)
8-other-error            PASS  exit 1 (want 1), aws calls 1 (want 1)
9-committed-settings     PASS  exit 3 (want 3), aws calls 0 (want 0)
all 9 scenarios passed
```

Every `aws` call in the tests saw `profile=fyp-lab region=us-east-1` and no
access key. Scenario 9 runs `lab_guard` on the committed `lab.tfvars.json`
and lists all seven placeholders. Each of `tf-state-bucket.sh`, `eks-up.sh`,
`eks-down.sh` and `eks-smoke.sh` was also run once as it stands: each stops at
`lab_guard` with exit 3 and "no AWS call was made".

`eks-leftovers.sh` was also exercised once against a throwaway fake `aws` in
the scratchpad (not committed): all empty gives `LEFTOVERS: NONE`, exit 0;
two volumes and one ENI give the retry lines, then `LEFTOVERS: FOUND`, exit 1.

## 7. Additions and readings beyond the brief

For the user to accept or reject; none changes a decision.

1. **`aws-lab.sh` unsets `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and
   `AWS_SESSION_TOKEN`.** Credentials in the environment beat a profile in the
   AWS CLI, so without this a key exported in the shell could point the
   scripts at another account. `lab_guard` would still catch it; this stops it
   earlier. It also exports `AWS_DEFAULT_REGION`.
2. **Extra library helpers:** `need_tools`, `lab_get` (one value from
   `lab.tfvars.json`), `secs`, `tf_init` (init with the backend file plus
   `bucket=` and `key=`, correction 1), and `LAB_STATE_BUCKET`, `TF_DIR`.
   `REPO_ROOT` comes from the library's own path, not `git rev-parse`, so the
   tests run in a temporary copy.
3. **`confirm` reads `/dev/tty` only, never stdin.** A pipe (`yes yes | ...`)
   cannot answer, and with no terminal the answer is no. When I run a script
   with the user's approval, every confirm therefore refuses; the apply and
   destroy scripts have to run in the user's terminal.
4. **`tf-state-bucket.sh` finishes a half-made bucket.** If the bucket exists
   but versioning or the public access block is missing, it offers (with
   confirm) to set them, instead of exiting 0. With both set it exits 0 at
   once. A 403 on `head-bucket` (name taken by another account) stops it.
5. **`eks-down.sh`:**
   - writes `~/.kube/fyp-eks` first if the cluster exists and the file is
     missing, so the PVC step is never skipped by accident;
   - deletes `p5-smoke` right after the PVCs (both without waiting), then
     waits for the PVs: the smoke pods hold their PVCs, so waiting before the
     namespace goes would time out (4.9 lists the namespace as item 4);
   - stops without destroying if PVs remain after 5 min (their EBS volumes
     would outlive the cluster);
   - `helm uninstall --wait --timeout 5m`;
   - after the destroy, polls `describe-cluster` until the cluster is gone
     (up to 10 min) and appends `destroy_apply_s`, `cluster_gone_s` and
     `cluster_gone_utc` to `docs/evidence/p5-s1/destroy.txt` (correction 8).
6. **`eks-up.sh`:** init output goes to a temporary log and is shown only on
   failure; the plan summary is a count of resources by action from
   `terraform show -json`; AWS timestamps (cluster `createdAt`, each node
   group's `createdAt`, `modifiedAt`, `status`) go to
   `docs/evidence/p5-s1/aws-times-up-<utc>.txt`, only when the cluster root
   applied (corrections 7 and 8).
7. **`eks-smoke.sh`:**
   - stops if `p5-smoke` already exists, rather than reusing it;
   - the clean-up is judged as check 7 and counts towards `SMOKE: PASS`;
   - check 2 accepts the PV zone under `topology.kubernetes.io/zone` or
     `topology.ebs.csi.aws.com/zone` (the key the EBS CSI driver writes has
     changed between versions) and prints which one it found;
   - check 4 creates both untolerated pods first and waits 60 s once, not
     twice;
   - the pod's date is in backticks because Kubernetes reads `$(...)` in
     `args` as a variable reference;
   - templates are rendered with `sed`, not `envsubst`, so the tool list stays
     as correction 10 has it. `render` was fixed during exit check 3: with no
     KEY=VALUE, `sed` took the file name as its script (only `namespace.yaml`,
     which the script applies directly, was affected).
8. **`eks-leftovers.sh`** takes `LEFTOVERS_RETRY_S` and `LEFTOVERS_EVERY_S`
   from the environment, for tests only (defaults 300 and 15).
9. **Variable validation:** `lab_account_id` must be 12 digits, `zones` three
   different names. `000000000000` passes this check on purpose; `lab_guard`
   catches placeholders.
10. **The node launch template tags instances only.** The node root volumes
    are EBS volumes without the `Project` tag; `eks-leftovers.sh` counts every
    volume regardless, so nothing is missed.

## 8. Open for Phase B

- Whether EKS offers Kubernetes 1.36 in `us-east-1`: the add-on query in
  exit check 6 shows it first.
- Whether the node role allows EBS volume creation (`AmazonEBSCSIDriverPolicy`
  or equivalent) and the VPC CNI: reported from step 0 in exit check 6.
- `terraform_remote_state` config and IAM data sources: checked by the first
  `plan`.
- Expired-token message live: "not testable live: no earlier credentials in
  `fyp-lab`" (correction 5).

## 9. Tag

`p5-s1-a-code` (annotated) on the commit of this report. Not pushed: the user
pushes.
