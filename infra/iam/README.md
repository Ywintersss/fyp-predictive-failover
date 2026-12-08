# AWS IAM records for GitHub Actions (OIDC)

The IAM console is the source of truth. The live role and policy exist only
in AWS. The JSON files here are records of what was pasted into the console,
so that the repository shows what CI is allowed to do (D124). Changing a file
here changes nothing in AWS. Make the change in the console, update the
record, then run the drift check.

## What is in AWS

| Object | Name |
|---|---|
| OIDC identity provider | `token.actions.githubusercontent.com`, audience `sts.amazonaws.com` |
| IAM role | `fyp-github-ci-ecr-public`, created in the IAM console on 14 Oct 2026 (D89) |
| Role ARN form | `arn:aws:iam::<account>:role/fyp-github-ci-ecr-public` (stored as the repository variable `AWS_CI_ROLE_ARN`) |
| Permission policy | Customer managed policy `ecr-public-push-fyp`, the only policy attached to the role (D171). ARN form `arn:aws:iam::<account>:policy/ecr-public-push-fyp`. Created 30 Oct 2026; default version `v1` |
| Inline policies on the role | None. Before D171 the permissions were an inline policy (`ecr-public-push-fyp-patroni`, then `ecr-public-push-fyp`). Any inline policy now counts as drift |

## Files

| File | What it records |
|---|---|
| `github-oidc-trust.json` | The role's trust policy: who may assume the role. Only the `main` branch of this repository and of the application repository, through GitHub's OIDC provider. With `StringEquals`, the list of two `sub` values means "either". |
| `ecr-public-push-policy.json` | The default version of the managed policy `ecr-public-push-fyp`: log in to ECR Public, and push to and describe `fyp/patroni`, `fyp/pgbouncer`, `fyp/wallet-services`, `fyp/loadgen`, `fyp/control-plane` and `fyp/demo-control` only (the fifth added for phase 6, brief P6 4.5 item 3; the sixth for demo package A5; the console change and `check-drift.sh` are the user's). It has no delete action. |
| `check-drift.sh` | Read-only check that the live role and policy match these two files. |

## The two `sub` forms

The trust condition is `StringEquals` on `token.actions.githubusercontent.com:sub`,
so each value must match the claim in the CI token exactly:

| Repository | `sub` in the trust policy | Form |
|---|---|---|
| `Ywintersss/fyp-predictive-failover` (this one) | `repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main` | repository name |
| `Ywintersss/fyp-predictive-failover-wallet-app` | `repo:Ywintersss@115452231/fyp-predictive-failover-wallet-app@1388740858:ref:refs/heads/main` | owner and repository name, each followed by `@` and its numeric GitHub ID |

Why they differ: GitHub, not this project, chooses the claim's form when it
issues the token. In step 3 the application repository's token was found to
carry the ID form above, so that exact value went into the trust policy
(D171). Why GitHub sends it for that repository is not recorded here. This repository's token carried the
name form when the PgBouncer image was built on 30 Oct 2026 (the role was
assumed with the name-form value only), and still did on 4 Nov 2026: the
`oidc-claims` run on `main` (session `oidc-claims-41786355146`) printed
`sub` = `repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main`,
`repository_id` 1286404539, `repository_owner_id` 115452231, and assumed the
role. So the two repositories, under the same owner, receive different
forms. Do not change a value on a guess: a wrong `sub` locks that
repository's CI out.

## When a run fails with "Not authorized to perform sts:AssumeRoleWithWebIdentity"

The likely cause is a `sub` claim that no longer matches. Find the claim
GitHub actually sends:

1. In this repository, open Actions, choose `oidc-claims`, and run it on
   branch `main` (it has only a manual trigger).
2. Its first step prints the token's decoded claims (`sub`, `aud`,
   `repository`, `repository_id`, `repository_owner`, `repository_owner_id`,
   `ref`, `job_workflow_ref`). It never prints the token itself.
3. Its second step tries the role, and the third prints whether that worked.
4. If the role was refused, put the printed `sub` into the trust policy in the
   IAM console, copy the same change into `github-oidc-trust.json`, rerun the
   workflow, and run `check-drift.sh` until it exits 0.

For the application repository, read the claim from its own failed run.

## Drift check

```bash
infra/iam/check-drift.sh                                         # role fyp-github-ci-ecr-public, policy ecr-public-push-fyp
infra/iam/check-drift.sh fyp-github-ci-ecr-public <policy-name>  # another managed policy name
```

It uses your normal AWS CLI credentials (`AWS_PROFILE` picks a profile) and
makes only these read-only calls, in this order:

1. `sts get-caller-identity`, printed.
2. `iam get-role`: the trust policy is compared with `github-oidc-trust.json`.
3. `iam list-role-policies`: must be empty.
4. `iam list-attached-role-policies`: must list exactly one policy, the one named.
5. `iam get-policy` for its default version ID, `iam list-policy-versions` for
   the number of stored versions (printed; AWS keeps at most five), and
   `iam get-policy-version`: the default version is compared with
   `ecr-public-push-policy.json`.

Every check runs even when an earlier one fails. Both sides of a comparison
are normalised with `jq -S` (object keys sorted) plus a sort of the `sub` list,
because `jq -S` keeps array order, and compared with `diff -u`, record first.

| Exit status | Meaning |
|---|---|
| 0 | No drift |
| 1 | Drift found (details above the verdict) |
| 2 | Something could not be read. This wins over 1, since a partial read cannot prove there is no drift |
