# AWS IAM records for GitHub Actions (OIDC)

The IAM console is the source of truth. The live role and policies exist only
in AWS. The JSON files here are records of what was pasted into the console,
so that the repository shows what CI is allowed to do (D124). Changing a file
here changes nothing in AWS. Make the change in the console, then run the
drift check.

## What is in AWS

| Object | Name |
|---|---|
| OIDC identity provider | `token.actions.githubusercontent.com`, audience `sts.amazonaws.com` |
| IAM role | `fyp-github-ci-ecr-public`, created in the IAM console on 14 Oct 2026 (D89) |
| Role ARN form | `arn:aws:iam::<account>:role/fyp-github-ci-ecr-public` (stored as the repository variable `AWS_CI_ROLE_ARN`) |
| Inline policy on the role | `ecr-public-push-fyp`. Before the P4-S1 console change it was `ecr-public-push-fyp-patroni` |

## Files

| File | What it records |
|---|---|
| `github-oidc-trust.json` | The role's trust policy: who may assume the role. Only the `main` branch of this repository and of `Ywintersss/fyp-predictive-failover-wallet-app`, through GitHub's OIDC provider. With `StringEquals`, the list of two `sub` values means "either". |
| `ecr-public-push-policy.json` | The role's inline permission policy: log in to ECR Public, and push to and describe `fyp/patroni`, `fyp/pgbouncer`, `fyp/wallet-services` and `fyp/loadgen` only. It has no delete action. |
| `check-drift.sh` | Read-only check that the live role matches these two files. |

The `sub` values use the repository-name form
(`repo:<owner>/<repo>:ref:refs/heads/main`).
If the application repository's first CI run fails with "Not authorized to perform sts:AssumeRoleWithWebIdentity", the likely cause is the `sub` claim form (for example a repository that sends a customised or ID-based claim). Fix it by reading the claim GitHub actually sent from the failed run, and put that exact value in the trust policy.

## Drift check

```bash
infra/iam/check-drift.sh                                    # role fyp-github-ci-ecr-public, policy ecr-public-push-fyp
infra/iam/check-drift.sh fyp-github-ci-ecr-public ecr-public-push-fyp-patroni   # the state before the rename
```

It uses your normal AWS CLI credentials (`AWS_PROFILE` picks a profile) and
calls only `sts get-caller-identity`, `iam get-role` and `iam get-role-policy`.
Both sides are normalised with `jq -S` and compared with `diff -u`, record first.
Exit status 0 means no drift, 1 means drift, and 2 means the live role or policy could not be read.
