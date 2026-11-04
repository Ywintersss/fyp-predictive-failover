# Claude Code brief: phase 4, step 4, the thin `wallet` chart

Written 4 Nov 2026 in Chat 18 from the services phase plan v1.4, decision register Volume 2 v1.5 and the context pass `docs/checkpoints/p4-s4-context.md`. Where this brief and the register disagree, stop and ask. Repository facts come from the context pass, not from the register (D143).

## 1. What you are building and why

The wallet services image built in step 3 now gets deployed into the kind cluster. The image is `public.ecr.aws/i6w7o2q3/fyp/wallet-services:0.1.0-b38d8b3`, index digest `sha256:82f320065dc62c44d0d7f1e35926390a4353268eb15dba15ef9acb95560d8d93`. This step builds:

1. The IAM records and a rewritten `infra/iam/check-drift.sh` for the managed CI policy (D156, D171), plus a dispatch-only workflow that tells us which `sub` form this repository's CI token now carries.
2. `infra/charts/wallet`, release `wallet` in namespace `wallet`: Deployments and Services for the Account and Transaction services, and `db-init` as a pre-install and pre-upgrade hook Job.
3. A `wallet` step in `bootstrap-local.sh`, and a release-state check so a failed release stops the script instead of being skipped.
4. `infra/scripts/wallet-check.sh`, a committed probe for the exit checks, which runs short-lived pods from the same image the Deployments run.

Why it matters: this is the first time the services run inside the cluster, the first switchover through PgBouncer with real roles and pooled connections (OQ33), and the first from-scratch run of `db-init` with its counts recorded (D115 note). The step 4 exit is also the fallback for meeting 2 (D148).

Out of scope: any change to `data-layer` (D83), `db-routing` or `observability`; the Load Generator (step 5); the Query and Notification services, the Ingress, `db-reset` and scrape jobs (step 6); anything in the application repository.

## 2. Hard rules

1. Do not edit `infra/charts/data-layer/`, `infra/charts/db-routing/` or `infra/charts/observability/`, not even a comment. A changed `db-routing` ConfigMap changes its checksum and restarts PgBouncer on the next upgrade.
2. Never upgrade `data-layer`, `db-routing` or `observability`. The only release you may upgrade is `wallet`, and only where Phase B or C says so.
3. `bootstrap-local.sh` only installs. Never use `helm upgrade --install` in it, and never make it uninstall anything.
4. Images reach the cluster only by index digest from CI (D73, D136). No `kind load docker-image`, no tags in values files, no digests typed by hand. The user runs `pin-image.sh`.
5. Never print, log, commit or put into a pod spec any password, token or Secret value. Pods read passwords through `secretKeyRef`; probe pods read them from stdin. Print Secret key names only.
6. AWS: read-only calls only. The user makes every console change.
7. GitHub: commit, do not push. The user pushes and runs workflows.
8. Ask the user before any destructive step: `kind delete cluster`, `helm uninstall`, deleting a Job or pod by hand.
9. Helm is 4.2.2. Use Helm 4 flag names (`--rollback-on-failure`, not `--atomic`; `--wait` takes a strategy). Do not add `--wait` to the `wallet` install.
10. The probes never touch S1 or any path that reads the database. Pods probe `/healthz` only.
11. Every failover check uses a held or pooled connection, and every exit check records the environment it ran in (D145, D155). Laptop timings are not measurements (D59).
12. `docs/implementation-notes.md` is append-only. Add one entry per phase in its existing format (`## YYYY-MM-DD · P4-S4 · Phase X`).
13. Stop at the end of each phase, write its checkpoint report, and wait.

## 3. Values fixed by the decision register

### 3.1 Image and runtime (D121, D159, D169)

1. Image as in Section 1. It runs as uid and gid 10001, `ENTRYPOINT ["wallet-services"]`, no `CMD`, `WALLET_PORT=8000`, `EXPOSE 8000`. Subcommands: `account`, `transaction`, `db-init`, `self-check`.
2. The image index also lists two attestation manifests (`unknown/unknown`). `pin-image.sh` ignores them (context pass 4.2).
3. All kind nodes are amd64, so the arm64 manifest is never exercised locally. Say so in each report.

### 3.2 Database routes and roles (D105, D114, D115, D144)

1. Services: PgBouncer `pgbouncer.data.svc.cluster.local:6432`, database `wallet_rw`, role `wallet_writer`. The services get the writer password and nothing else.
2. `db-init`: HAProxy write port `haproxy.data.svc.cluster.local:5000`, as superuser `postgres`. Never through PgBouncer: the roles do not exist yet on a fresh cluster, and the superuser is not in PgBouncer's user list.
3. Secret `wallet/wallet-db-credentials`, keys `owner-password`, `writer-password`, `reader-password`, `superuser-password` (D127, confirmed live). `db-init` gets all four.
4. Environment variables (from the application repository's `docs/checkpoints/p4-s3-d.md`, Section 8; Phase A item 3 verifies them inside the image):
   - Both services: `WALLET_POOL_HOST`, `WALLET_POOL_PORT`, `WALLET_WRITER_PASSWORD`. `WALLET_PORT` is already 8000 in the image.
   - Transaction only: `WALLET_ACCOUNT_URL`.
   - `db-init`: `WALLET_INIT_HOST`, `WALLET_INIT_PORT`, `WALLET_SUPERUSER_PASSWORD`, `WALLET_OWNER_PASSWORD`, `WALLET_WRITER_PASSWORD`, `WALLET_READER_PASSWORD`.
5. `/healthz` never touches the database (D167). A pool opens no connection at start (D164, `min_size=0`), so the services start and pass readiness before `db-init` has run.

### 3.3 Behaviour you will see in the exit checks (D161, D164, D166, D167, D168)

1. T1 checks both accounts through A2 with a 2 s timeout and no retry. Failure gives 503 `UPSTREAM_UNAVAILABLE`.
2. A database failure before COMMIT is sent gives 503 `DB_UNAVAILABLE`. A failure after COMMIT is sent gives 500 `INTERNAL_ERROR`, because the transfer may have committed.
3. Pool acquire and connect timeouts are 2 s; `max_size=10`.
4. Events are written for failures only. `db-init` writes `init.completed` with its counts (Phase A item 3 reads the attribute names).
5. The seed is 1,000 accounts at RM 10,000.0000 each, so the sum of all balances is RM 10,000,000.0000 and transfers can never change it.

### 3.4 Decided in Chat 18, 4 Nov 2026 (register numbers provisional, entered in Volume 2 v1.6 at close-out)

**D172, `db-init` hook timing and Job settings. Amends D125.**
1. `helm.sh/hook: pre-install,pre-upgrade`, `helm.sh/hook-weight: "0"`, `helm.sh/hook-delete-policy: before-hook-creation` and nothing else. Do not add `hook-succeeded`: it deletes the successful Job, and its log is exit check 1's evidence.
2. Job name `db-init`, `backoffLimit: 2`, `activeDeadlineSeconds: 120`, `restartPolicy: Never`, no `ttlSecondsAfterFinished`.
3. Why pre: on every upgrade the schema changes before the new code runs, and a failed migration stops the upgrade before any pod changes. Helm waits for a hook Job to finish and marks the release failed if it fails.

**D173, placement on kind.** The wallet pods, the hook Job and the probe pods run on `fyp-control-plane`, through the same `nodeSelector` and toleration that `infra/charts/db-routing/values-local.yaml` uses, set in `values-local.yaml` only (same reasoning as D139: a paused worker must not take a single-replica service down with its Patroni member).

**D174, OIDC claims workflow.** A dispatch-only workflow prints the decoded claims of this repository's CI token and tries the role. It answers whether this repository's token now carries the `@id` form before step 5 depends on it. It never prints the token.

**D175, names, values layout and pod settings.**
1. Deployments and Services `account` and `transaction`, Service type ClusterIP, port 8000 named `http`, `targetPort: http`. `WALLET_ACCOUNT_URL=http://account.wallet.svc.cluster.local:8000`.
2. `values.yaml` holds only what may differ between environments: `services.image.repository`, `services.image.digest: ""`, `services.uid`, `services.gid`, `services.resources`, `dbInit.resources`, `placement`. Hosts, ports, the Secret name and keys, and the hook settings are register values and are written in the templates or `_helpers.tpl`, never in `values.yaml` (D107 note).
3. `pin-image.sh` gets the row `fyp/wallet-services|public.ecr.aws/i6w7o2q3/fyp/wallet-services|wallet|services`, so the digest lives at `services.image.digest`.
4. Resources for each container: requests 50m CPU and 128Mi memory, memory limit 256Mi, no CPU limit.
5. Pod: `automountServiceAccountToken: false`, `enableServiceLinks: false`, `runAsNonRoot: true`, `runAsUser` and `runAsGroup` 10001, `seccompProfile: RuntimeDefault`. Container: `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`, `readOnlyRootFilesystem: true`. If a container fails because it needs a writable path, add an `emptyDir` at that path only, and record which path and why.
6. Probes: readiness `httpGet /healthz` on port `http`, `periodSeconds: 5`. Liveness `httpGet /healthz`, `initialDelaySeconds: 10`, `periodSeconds: 10`, `timeoutSeconds: 5`, `failureThreshold: 6`. `replicas: 1`.

**D176, bootstrap release state.** Before each `helm install`, `bootstrap-local.sh` reads the release state. Absent means install. `deployed` means skip. Any other state (`failed`, `pending-install`, `pending-upgrade` and so on) stops the script with the release name, its state, how to inspect it, and the command the user can run to remove it (`helm uninstall <name> -n <ns>`). The script never runs that command itself. This applies to all four releases.

**D177, probes and the restated exit checks 4 and 5.** `infra/scripts/wallet-check.sh` with modes `transfer`, `hold` and `burst` (Phase B item 4). Exit check 4 is restated for transaction pooling: through PgBouncer the client connection is not tied to a server connection, so HAProxy cuts PgBouncer's server connection, not the client's. Exit check 5 adds a money-conservation check. Both are in Section 7.

## 4. How to work

1. Work in three phases. Each ends with a checkpoint report in `docs/checkpoints/` (Section 8), an implementation-notes entry, a phase tag, and a stop.
2. Commits are small and named by what they change, in the repository's existing style.
3. Before naming any library or tool behaviour in code or a report, check it on this machine (`--help`, a test run, the library source inside the image) rather than relying on memory.
4. Keep evidence in `docs/evidence/` (git-ignored) with timestamped names, and quote the trimmed output in the report. The method lives in committed scripts, so a reader can rerun it.
5. When something in this brief turns out wrong, stop and report it. Do not work around it silently.

## 4a. Before Phase A

1. The user has made one uncommitted change: `infra/iam/github-oidc-trust.json` now matches the live trust policy (they edited it to match the AWS change from step 3). Commit it in Phase A item 2 as it is. Do not reformat it.
2. Use the private kubeconfig rule from D144 item 7 for every cluster command.
3. Tools present: helm 4.2.2, kubectl 1.36, kind 0.33, kubeconform 0.7.0, shellcheck 0.9.0, docker with buildx, aws-cli 2, jq 1.7, uv. Missing: `yq`, `gh`, `python3.13`. Do not depend on any of the missing ones.
4. The cluster was rebuilt at about 13:25 today and runs `data-layer`, `db-routing` and `observability`, all at revision 1. Namespace `wallet` holds only the Secret.

## 5. Phases

### Phase A: hygiene, IAM, CI identity, image facts, pin preparation

1. **Hygiene commit.** Add this brief and the context pass. Extend `.gitattributes` with `*.tpl text eol=lf` and `*.md text eol=lf`, then run `git add --renormalize .` and report whether any file changed. Commit only these.
2. **IAM commit (D156, D171).**
   1. Commit the user's `github-oidc-trust.json` change.
   2. Rewrite `infra/iam/check-drift.sh`. Order of work: print the caller identity; compare the trust policy with its record; check that `list-role-policies` is empty; check that `list-attached-role-policies` lists exactly one policy, named `ecr-public-push-fyp` (second argument, as today); read its `DefaultVersionId` with `get-policy`, print the number of versions from `list-policy-versions` (AWS keeps at most five), and compare `get-policy-version` with `ecr-public-push-policy.json`. Every comparison runs even when an earlier one fails. Exit 0 for no drift, 1 for drift, 2 if anything could not be read.
   3. Both sides are normalised with this filter, which sorts the `sub` list and nothing else (tested on the live document shape, a string `sub` and a statement with no condition):
      ```
      jq -S '(.Statement[]? | .Condition? | objects | .[]? | objects | .["token.actions.githubusercontent.com:sub"]?) |= (if type=="array" then sort else . end)'
      ```
      `jq -S` sorts object keys but keeps array order, which is why the `sub` list needs its own sort.
   4. Test the script against a stub `aws` on `PATH` for: no drift; trust drift; one inline policy present; two attached policies; an unreadable role. Then run it for real. Expected result: exit 0. `shellcheck` must be clean.
   5. Rewrite `infra/iam/README.md`: the managed policy and its ARN form, both `sub` forms with the exact strings and why they differ, the drift check's calls and exit codes, and how to use the claims workflow when a run fails with "Not authorized to perform sts:AssumeRoleWithWebIdentity".
3. **Image facts (local only, `docker run --rm --network none`, image by digest).**
   1. `self-check` and its output.
   2. With `--entrypoint python` and `-I -c`, read from the installed packages: every `WALLET_*` variable the code reads and its default; the JSON schema of the T1 request model; the attribute names of the `init.completed` event; the import name and version of the `httpx2` package; the asyncpg version; `wallet_contract.seed.seed_account_id(1)` and `(1000)`.
   3. If any variable name differs from Section 3.2, stop and report.
4. **Claims workflow commit (D174).** Add `.github/workflows/oidc-claims.yml`:
   1. Trigger `workflow_dispatch` only. Top-level `permissions: {}`. One job with `contents: read` and `id-token: write`, on the same runner label as the existing workflows.
   2. Step 1 requests a token with audience `sts.amazonaws.com` from `$ACTIONS_ID_TOKEN_REQUEST_URL` (which already has a query string, so append `&audience=...`), masks it with `::add-mask::`, decodes the payload (base64url: swap `-_` for `+/` and pad with `=` to a multiple of 4) and prints only `sub`, `aud`, `repository`, `repository_id`, `repository_owner`, `repository_owner_id`, `ref` and `job_workflow_ref`. No `set -x` anywhere in the file.
   3. Step 2 runs `aws-actions/configure-aws-credentials` pinned to the same SHA as the image workflows, with `role-to-assume: ${{ vars.AWS_CI_ROLE_ARN }}`, region `us-east-1`, and `continue-on-error: true`.
   4. Step 3 prints the step 2 outcome and, on success, `aws sts get-caller-identity --query Arn`.
   5. Run `actionlint` only if it is already installed; otherwise check the YAML with `python3 -c 'import yaml'` if available, or say it was not checked.
5. **Pin preparation.**
   1. Add the `pin-image.sh` table row from D175 item 3. Keep `fyp/patroni` out.
   2. Create `infra/charts/wallet/values.yaml` (D175 item 2) and `infra/charts/wallet/values-local.yaml` with `services.image.digest: ""` and the control-plane `placement`. Shape the digest block the way `infra/charts/db-routing/values-local.yaml` looked before its first pin (find it with `git log --follow`), so the awk replaces exactly the two comment lines and the digest line. No `Chart.yaml` or templates yet.
   3. Commit, then stop.
6. **Ask the user to:**
   1. Push `main`.
   2. Run `oidc-claims` from the Actions tab on branch `main`, and paste the claims and the step 2 outcome.
   3. Run `infra/scripts/pin-image.sh --dry-run fyp/wallet-services 0.1.0-b38d8b3`, then without `--dry-run`.
7. **After the user's results.**
   1. Check that the pin diff changed only the two comment lines and the digest line, and that the digest equals Section 1's. Commit it as `wallet: pin fyp/wallet-services 0.1.0-b38d8b3 (pin-image.sh)`.
   2. If this repository's `sub` is still the name form and the role was assumed, record that. If it is the `@id` form, stop: the user changes the trust policy in AWS, you update the record, the user reruns the workflow, and `check-drift.sh` must exit 0 again.
   3. Write `docs/checkpoints/p4-s4-a.md`, add the notes entry, tag `p4-s4-a-iam`. Stop.

### Phase B: the chart, bootstrap, probes, first install

1. **`infra/charts/wallet`.**
   1. `Chart.yaml`: apiVersion v2, type application, version 0.1.0, appVersion `"wallet-services-0.1.0-b38d8b3"` with the same "informational only" comment as the other charts.
   2. `templates/_helpers.tpl`: `wallet.guards` (namespace must be `wallet`; `services.image.digest` must match `^sha256:[a-f0-9]{64}$`), `wallet.image`, `wallet.labels` and `wallet.selectorLabels`, in the `db-routing` style. Component label `services` for the Deployments and `db-init` for the Job. Every template starts with the guards.
   3. `account-deployment.yaml`, `account-service.yaml`, `transaction-deployment.yaml`, `transaction-service.yaml`, `db-init-job.yaml`. Explicit files rather than a loop, so each object reads on its own. Container `args` set the subcommand (`["account"]`, `["transaction"]`, `["db-init"]`).
   4. Settings from D172 and D175. Passwords only through `env` with `secretKeyRef`; never mount the Secret as a volume.
   5. A header comment in `values.yaml` says that a changed Secret needs `db-init` (a `helm upgrade wallet`) and then `kubectl -n wallet rollout restart deploy/account deploy/transaction`, because nothing in the chart watches the Secret.
2. **Static checks.**
   1. `helm lint` with `values-local.yaml`.
   2. `helm template wallet infra/charts/wallet -n wallet -f infra/charts/wallet/values-local.yaml | kubeconform -strict -summary -kubernetes-version 1.36.0`. The hook Job renders too and must validate.
   3. The guards refuse: namespace `default`; an empty digest; a digest with a tag in it; 63 hex characters. Show each error message.
   4. `kubectl apply --dry-run=server -f -` on the rendered output.
3. **`bootstrap-local.sh` (D176).**
   1. Add `jq` to the tool check. Add one helper that prints a release's state from `helm status <name> -n <ns> -o json` (`.info.status`) or `absent`. Check the JSON field name against Helm 4.2.2 with an existing release first.
   2. Use the helper for all four releases.
   3. New step 10/11 after the `db-routing` rollout: `helm install wallet "${WALLET_CHART}" -n wallet -f "${WALLET_CHART}/values-local.yaml" --timeout 5m`, then `kubectl rollout status` for both Deployments (300 s each). The snapshot becomes step 11/11. Update the header list.
   4. If `gate-snapshot.sh` lists namespaces or releases explicitly, add `wallet` and say so in the report; otherwise leave it alone.
   5. `shellcheck` clean.
4. **`infra/scripts/wallet-check.sh` (D177).**
   1. Kubeconfig per D144 item 7. Reads the image from the running Deployment (`kubectl -n wallet get deploy transaction -o jsonpath=...`) and refuses unless it contains `@sha256:`, so probes always run the same image as the services.
   2. Each mode starts one pod in namespace `experiment` with `kubectl run --rm -i --restart=Never` and an `--overrides` JSON that sets the D173 placement and the D175 pod and container security settings. The Python program lives in `infra/scripts/wallet-check/<mode>.py` and is passed as `python -I -c "$(cat ...)"`. A password, when needed, is read by the script from `kubectl get secret` on the host and written to the pod's stdin, never as an argument or `--env`. The pod is deleted when the mode ends, also on Ctrl-C.
   3. `transfer`: one T1 from seed account 1 to seed account 2, RM 1.00, a fresh UUIDv4 `id` and the same value in `X-Request-Id`, body built from the schema read in Phase A. Prints the status and body. Then, as `wallet_writer` through `wallet_rw` (password on stdin), in one transaction: `SELECT inet_server_addr(), pg_is_in_recovery()` and the stored row by `id`.
   4. `hold [seconds]` (default 90): one asyncpg connection to `pgbouncer.data.svc.cluster.local:6432`, database `wallet_ro`, role `wallet_reader` (password on stdin), `statement_cache_size=0`, `timeout=2`. Every 0.25 s it runs `SELECT clock_timestamp(), inet_server_addr(), pg_is_in_recovery()` and prints one line with the elapsed time from a monotonic clock. The first line prints the server address on its own so the operator can find the replica. On a query error it prints the exception class and SQLSTATE and keeps going on the same connection. If the connection itself is closed, it prints `RECONNECT` and opens a new one. At the end it prints counts of `true`, `false`, errors and reconnects, and the time from the first to the last `false`.
   5. `burst [rate] [seconds]` (defaults 5 and 90): before sending, reads `count(*)` from `transactions` and `sum(balance)` from `accounts` as `wallet_writer` through `wallet_rw`. Then sends T1 requests on a fixed schedule at `rate` per second (one asyncio task per request, so a slow reply never delays the next send), with distinct seed accounts chosen by a seeded random generator, amount RM 1.00, a fresh UUIDv4 per request, and the `httpx2` client with a 5 s timeout, `trust_env=False` and no retries. Each request prints one line: elapsed send time, status, error code, latency. After the last reply it waits 5 s, then reconciles every 500 and every client timeout by looking up its `id`, reads the count and sum again, and prints a verdict against exit check 5's criteria.
   6. Probe results are kind timings and are labelled as such.
5. **`routing-check.sh`.** The `pgbouncer` mode also prints `SHOW POOLS`. No other change.
6. **First install on the current cluster.**
   1. Run `bootstrap-local.sh`. It must skip the existing releases and install only `wallet`.
   2. Record `helm list -A`, the hook Job's log (save it), pods, restart counts and node placement.
   3. Run `wallet-check.sh transfer` and `routing-check.sh pgbouncer`.
   4. Run `bootstrap-local.sh` once more and show that it changes nothing.
7. Write `docs/checkpoints/p4-s4-b.md`, add the notes entry, tag `p4-s4-b-chart`. Stop.

### Phase C: exit checks on a rebuilt cluster

1. Ask the user to approve `kind delete cluster --name fyp`. After approval, run it, then `bootstrap-local.sh` from scratch. Record the total time and every release at revision 1.
2. Run the exit checks in Section 7 in order. Save the hook log of check 1 before running the upgrade in that check, because `before-hook-creation` deletes the first Job when the second one starts.
3. Drive switchovers with the same `patronictl switchover` method as step 1 Phase C (`docs/checkpoints/p4-s1-c.md`), and record the command.
4. Write `docs/checkpoints/p4-s4-c.md`, add the notes entry, tag `p4-s4-wallet`. Stop.

## 6. Things that commonly go wrong here

1. Adding `hook-succeeded` to the delete policy, as the context pass suggested. The successful Job disappears and takes exit check 1's log with it.
2. Reading the first `db-init` log after the upgrade. By then `before-hook-creation` has deleted that Job.
3. Pointing `db-init` at PgBouncer. On a fresh cluster the roles it logs in as do not exist yet.
4. Giving the services the reader, owner or superuser password. In step 4 they get the writer password only.
5. Probing anything that touches the database. During a failover the kubelet would restart healthy services, and that restart would land inside the measured recovery.
6. A password in `--env`, a pod argument or a shell trace. `kubectl get pod -o yaml` shows all three.
7. A probe that stops at the first error, like psql's `\watch`. The error is the moment the check is about.
8. Switching over to the wrong replica in exit check 4. `wallet_ro` round-robins between two replicas, so read the probe's first line and promote that one.
9. Assuming `jq -S` sorts arrays. It sorts keys only.
10. Helm 3 habits: `--atomic` is gone, `--wait` now takes a strategy, and adding it to the `wallet` install would make it wait for Deployments that the bootstrap already waits for.
11. Treating `helm status` succeeding as "installed fine". A failed release answers too.
12. Editing `db-routing` to fix the stale `ignore_startup_parameters` comment. Step 3 showed PgBouncer accepts asyncpg's startup parameters; the comment waits for a planned `db-routing` upgrade.
13. Forgetting that kind is amd64 only. Nothing here proves the arm64 image runs.
14. Leaving probe pods behind in `experiment`. Check `kubectl -n experiment get pods` is empty after every mode.
15. Reporting kind timings as measurements (D59).

## 7. Exit check (Done when)

Record for the whole of Phase C: helm, kubectl, kind and server versions; node architecture; the image reference with digest from the running Deployments; the `wallet` release revision before and after each check.

1. **From-scratch `db-init`.** On the cluster rebuilt in Phase C item 1, the hook Job's first log shows `init.completed` with 3 roles created, 1 database created, 1 migration applied and 1,000 accounts inserted. Save it. Then `helm upgrade wallet infra/charts/wallet -n wallet -f infra/charts/wallet/values-local.yaml --timeout 5m` with no changes gives revision 2, the pre-upgrade Job logs zero for every count, and the two Deployments' pods keep their UIDs and restart counts.
2. **An in-cluster transfer.** `wallet-check.sh transfer` returns 201, and the stored row is read back through `wallet_rw` on a server where `pg_is_in_recovery()` is `false`.
3. **PgBouncer pools.** `routing-check.sh pgbouncer` shows `SHOW POOLS` listing `wallet_rw` with `wallet_writer`.
4. **Held read connection through a promotion (restated, D177).** Start `wallet-check.sh hold 90`. Find the pod behind its first server address. About 20 s in, switch over with that pod as the candidate. Pass when:
   1. the `false` answers stop within about 2 s of the first `false` (D137: `inter 1s`, `fall 2`);
   2. at most one query errors, and a `RECONNECT`, if any, follows that error;
   3. every answer after the last `false` is `true`, from a replica's address.
   Report the raw counts and the `false` span.
5. **Switchover with pooled connections (restated, D177).** Record both services' pod UIDs and restart counts. Start `wallet-check.sh burst 5 90`. About 30 s in, run a switchover. Pass when:
   1. every non-201 response is 503 `DB_UNAVAILABLE` or 503 `UPSTREAM_UNAVAILABLE`, or a 500 `INTERNAL_ERROR` or client timeout that the reconciliation resolves (row present or absent);
   2. every request in the last 20 s returns 201;
   3. the sum of all balances is RM 10,000,000.0000 before and after;
   4. the change in the `transactions` count equals the number of 201s plus the reconciled 500s and timeouts whose row exists;
   5. both services' pod UIDs and restart counts are unchanged;
   6. a following `routing-check.sh pgbouncer` still shows `wallet_rw` served.
   Report the failure window as a kind timing, not a measurement.
6. **No drift.** `infra/iam/check-drift.sh` exits 0, and the record and README describe both `sub` forms and the claims workflow's result.
7. **Bootstrap is still idempotent.** A second `bootstrap-local.sh` run changes nothing: identical release revisions, pod UIDs, restart counts and Secret resourceVersions. Brief-level addition, matching step 1's check 6.

## 8. Checkpoint report format

One file per phase: `docs/checkpoints/p4-s4-a.md`, `p4-s4-b.md`, `p4-s4-c.md`. Each has:

1. Summary: what was done, and the result in two or three lines.
2. Commits: hash and subject.
3. What changed, file by file.
4. Evidence: each command with its trimmed output, and the evidence file name.
5. Environment pinned: tool versions, node architecture, image digest, release revisions.
6. Deviations from this brief, each with its reason. Anything the brief got wrong.
7. Decisions needed from the user, each with options and your recommendation.
8. Open items and the next step.
