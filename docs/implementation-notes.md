# Implementation notes

Append-only log. Never edit or delete an earlier entry. Correct a mistake with
a new entry that refers to the old one. Each entry gives the date, the phase,
what changed, and any choice the brief did not fix.

---

## 2026-10-29 · P4-S1 · before Phase A

- No implementation notes file existed, so this file was created (brief §4 item 2).
- The brief was saved unchanged to `docs/briefs/CC_Brief_P4_S1_Routing.md` and committed with the context pass (`ad33bd7`). The user agreed to this.
- **Environment change since the context pass:** the Docker engine behind `/var/run/docker.sock` is now Docker Desktop (`docker info` name `docker-desktop`). That brings `docker buildx` v0.30.1-desktop.1, so it did not need installing. The user installed `shellcheck` 0.9.0 (Ubuntu archive) and `kubeconform` v0.7.0 (GitHub release).
- **Bootstrap:** the user agreed, and `infra/scripts/bootstrap-local.sh` was run on a fresh kind cluster. All 7 steps succeeded. Evidence is in `docs/evidence/20261029-163121-bootstrap.txt` and `docs/evidence/20261029-163138-p4s1-phase-a-start.txt`. The leader after bootstrap is `patroni-2`.
- The cluster was recreated from nothing, so `patroni-credentials` and `grafana-admin` hold new values. No PVC from an earlier cluster survives.

## 2026-10-29 · P4-S1 · Phase A

**Commits:** `aea97d2` (hygiene), `ad33bd7` (docs), `37f8e91` (namespaces and secrets), `964dbe7` (PgBouncer image and workflow), `b349d43` (IAM records), `8283ca7` (pin-image and values skeleton).

**What changed:** everything in brief §5 Phase A items 1 to 7. See `docs/checkpoints/p4-s1-a.md`.

**Choices the brief did not fix:**

1. **Updating a Secret.** `kubectl create --dry-run=client -o yaml | kubectl replace -f -`. This avoids `kubectl apply` and its last-applied annotation, and the data never appears in argv. The data is compared as sorted `key base64` lines (a Go template), so a run with nothing missing makes no write. Only the data is compared, not the labels.
2. **Conflict handling.** If both Secrets hold a value for the same role and the values differ, the script writes nothing and exits 1. The brief says the Secrets must agree, but not which side wins. Guessing could silently break logins later.
3. **`pgbouncer_stats` lives only in `pgbouncer-auth`, and `owner-password` only in `wallet-db-credentials`.** Each is regenerated if its one Secret is deleted. That is correct for now. Once db-init creates `wallet_owner` (D114), deleting `wallet-db-credentials` would drift the owner password. This is noted in the script header.
4. **Base image registry.** The base is `public.ecr.aws/docker/library/debian:trixie-slim` rather than Docker Hub's `debian:trixie-slim`. It has the same index digest (`sha256:f6b08b09…`). This avoids Docker Hub's anonymous pull limit in CI, the same reason as D71 for HAProxy.
5. **PGDG signing key.** It is fetched in a separate build stage and refused unless its fingerprint is `B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8`, as published on postgresql.org. curl and gnupg never reach the final image. The repository line is the documented manual setup, not `apt.postgresql.org.sh`, because the script would also need `postgresql-common`'s helper and `lsb-release` at setup time.
6. **uid/gid gate.** The Debian package creates `postgres` as uid 100 and gid 102. These are dynamic system ids, not fixed ones. The build now fails unless the ids are exactly 100:102, so the chart's explicit `runAsUser` can never silently mismatch on either platform. Both the amd64 and arm64 builds (arm64 under QEMU, not pushed) passed the gate.
7. **Package sample config removed.** `/etc/pgbouncer/pgbouncer.ini` and `userlist.txt` are deleted from the image. A pod without the mounted ConfigMap then fails at start ("config not found") instead of running with Debian defaults.
8. **Workflow smoke test.** The version check compares the first line of `pgbouncer --version` with `PgBouncer $VERSION`. It also requires `/opt/pgbouncer/VERSION` to start with `$VERSION-`. The package version is `1.26.1-1.pgdg13+1`, so an exact match against `1.26.1` is not possible.
9. **`.gitattributes`.** `*.yml` and `*.json` were added beyond the brief's list (context pass item 9). The user agreed on 29 Oct 2026. No tracked file renormalises; this was checked against a throwaway index.
10. **pin-image.sh digest lookup.** This buildx build (v0.30.1-desktop.1) ignores `--format '{{.Manifest.Digest}}'` and prints the full text output. The script uses `--format '{{json .Manifest}}' | jq -r .digest` instead. It then reads the raw index by digest and checks that the raw bytes hash to that digest. `jq` is used; the brief rules out only `gh` and `yq`.
11. **pin-image.sh repository names.** The table accepts an alias (`haproxy`, `fyp/pgbouncer`) or the full repository name. The comment line always uses the full name.
12. **check-drift.sh** also calls `aws sts get-caller-identity`, which is read-only, to print which identity it is reading as. Exit status 0 means no drift, 1 means drift, and 2 means it could not read the role.

**Deviations:**

- `infra/charts/db-routing/values-local.yaml` was created in Phase A, as a skeleton holding only the two empty `image.digest` keys. The reason: the Phase A checkpoint asks the user to run `pin-image.sh` before Phase B, Phase B's entry condition is "both digests pinned in values-local.yaml", and `pin-image.sh` refuses to pin into a missing file.

**Noted, not changed (out of scope):**

- `gate-snapshot.sh` must be run from the repository root (context pass item 10).
- `docs/evidence/2026-10-08-gate1-etcd.txt` is tracked even though `docs/evidence` is git-ignored. It was committed before the ignore rule was added.
- The brief cites D99 for the explicit uid, but the repository's comment cites D83.

## 2026-10-29 · P4-S1 · Phase A (correction to choice 5 above)

- **Choice 5 is replaced.** The Dockerfile no longer fetches the PGDG key in a separate stage. It installs `postgresql-common` from Debian's signed archive, which `pgbouncer` depends on anyway, and runs its `/usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y`. That is the documented method the brief names, and it uses the keyring that ships in the package. The earlier reason given ("would also need lsb-release") was wrong: the script reads `/etc/os-release`. Trust now rests on Debian's archive key, not on a fingerprint typed into the Dockerfile. The resulting image is the same (PgBouncer 1.26.1, package `1.26.1-1.pgdg13+1`, uid 100 and gid 102, about 200 MB, no curl or gnupg), and both platforms pass the gates.

## 2026-10-30 · P4-S1 · Phase B

**User decisions on 30 Oct 2026:**
- Phase A approved, and the tag `p4-s1-a-image` placed on `d421fb6`.
- Skeleton values file approved. The 200 MB image accepted.
- For PgBouncer: an explicit `unix_socket_dir` (empty or /tmp), no logfile, and, if the auth volume has a `defaultMode`, `fsGroup 102` with mode 0440.
- `readOnlyRootFilesystem` stays off.

**Before the work started:**
- The user pinned `fyp/pgbouncer:1.26.1-d421fb6` but not HAProxy. At the user's request, `pin-image.sh haproxy 3.4.7` was run (commit `d3c94bb`, with both pins).
- The pinned PgBouncer image was pulled and checked: PgBouncer 1.26.1, package `1.26.1-1.pgdg13+1`, uid 100 and gid 102, index lists amd64 and arm64.

**What changed:** the `db-routing` chart (`2754dd1`), the newline and checksum fix (see below), and bootstrap steps 7 to 9. The release `db-routing` is installed on kind with the user's agreement.

**Choices the brief did not fix:**
1. **Routing values live in `files/haproxy.cfg` and `files/pgbouncer.ini`, not in `values.yaml`.** They are fixed by the register, so an environment's values file cannot change them by accident. `values.yaml` holds only images, uids, resources and placement.
2. **Resolvers:**
   - `timeout resolve 1s` and `timeout retry 1s`, which are the 3.4 defaults made explicit.
   - `hold nx`, `hold refused`, `hold timeout` and `hold other` are all 5s, so DNS alone marks a server DOWN only after 5 s of failures. That is longer than the health-check detection of about 2 s, so the checks decide.
   - `hold valid` is not set. Checked against the 3.4.7 manual (`doc/configuration.txt`, tag v3.4.7): `hold valid` "applies only to do-resolve actions... does not affect dynamic resolution of servers".
   - `resolve-prefer ipv4`, because kind is IPv4-only.
3. **No per-connection logs.** `log global` and `option log-health-checks` are set in `defaults`, and every frontend has `no log`.
4. **`global maxconn 1000`.** This bounds memory under the 256Mi limit. The only clients are PgBouncer (at most 20 server connections) and the check scripts.
5. **The stats frontend has its own short timeouts** (`timeout client 10s`, `timeout http-request 5s`), so the 30m TCP defaults don't apply to HTTP probes.
6. **The read backend has no `on-marked-down shutdown-sessions`.** D105 names it for the write backend only. A replica promoted to leader keeps serving existing read sessions correctly.
7. **PgBouncer pools:**
   - `default_pool_size 10` and `max_client_conn 200`.
   - `min_pool_size 0` and `reserve_pool_size 0`, so every server connection after a failover is opened on demand and is part of the measured recovery.
   - At most 20 server connections, against PostgreSQL's `max_connections` of 100 (the Patroni default; not set in `patroni.yaml`).
8. **No `admin_users`.** The admin console is read-only, through `stats_users = pgbouncer_stats`. A Secret update reaches the pod file, but PgBouncer rereads it only on RELOAD or restart. Without an admin user, that means a restart (`kubectl rollout restart deployment/pgbouncer`).
9. **PgBouncer keeps `log_connections` and `log_disconnections` at their defaults (on).** Unlike HAProxy, PgBouncer's connection lines show server logins and closes around a failover, which is the evidence wanted. The services pool their own connections, so the volume stays low.
10. **The ConfigMap is mounted as a directory at `/etc/pgbouncer`, and the Secret at `/etc/pgbouncer-auth`.** Keeping them separate means neither hides the other.
11. **HAProxy config at `/etc/haproxy/haproxy.cfg`, with `args` set,** rather than mounting over `/usr/local/etc/haproxy`, which holds the image's `errors/` directory. The image's entrypoint still adds `-W -db`.
12. **Probes:**
    - Readiness every 5 s.
    - Liveness after 10 s, every 10 s, with a 5 s timeout and 6 failures allowed, so about a minute of failure before a restart.
    - HAProxy probes `/healthz` (`monitor-uri`), which answers 200 whatever the backends' state. PgBouncer probes TCP 6432.

**Mistake and fix:**
- **The first install (revision 1) crash-looped HAProxy:** "Missing LF on last line". The ConfigMap templates used `|-`, which strips the file's final newline, and HAProxy 3.4 refuses that. My static check missed it, because the Python extraction I used to pull the file out of the render added a newline back.
- **The fix:** `|` instead of `|-`, and the checksum annotations now hash the rendered ConfigMap template (Grafana's pattern) instead of `files/*`. That way a template-only change also rolls the pods. Applied with `helm upgrade db-routing` (revision 2) to the release just installed. `data-layer` and `observability` were not touched.
- **The re-check:** it now compares the extracted file byte for byte with `files/*` (both identical) and runs `haproxy -c` on that exact file (exit 0).

**Found during the install:**
- The kind cluster had been recreated on 30 Oct 2026 at 14:25, by the bootstrap from before steps 7 to 9 existed (`docs/evidence/20261030-142531-bootstrap.txt`). So the `wallet` namespace and both wallet Secrets from Phase A were gone, and PgBouncer waited on a missing `pgbouncer-auth`.
- `namespace-experiment.yaml` was applied and `create-wallet-secrets.sh` was run (all four passwords generated, both Secrets created), exactly as the new bootstrap steps 7 and 8 do.
- The current leader is `patroni-0`.

**Observation for Phase C:** `kubectl logs deploy/haproxy` shows every health-check line twice. One copy comes from the stdout logger. The other is the same message as `[WARNING] (pid) :` on stderr, which HAProxy prints because it runs in the foreground. The Phase C count must use one of the two, not both.

**Deviations:**
- Release `db-routing` is at revision 2 (`helm upgrade`), not revision 1 from a single `helm install`, because of the fix above.

## 2026-10-30 · P4-S1 · Phase C

**Approved before this phase:** Phase B. Tag `p4-s1-b-chart` on `9e92856`. No logging change; the steady-state check uses HAProxy's stats CSV, not log counts.

**What changed:**
- `infra/scripts/routing-check.sh` (new). Modes `write`, `read`, `watch [s]`, `pgbouncer` (from the brief), plus `stats` and `steady [s]` (the user's steady-state rule).
  - psql runs in a Patroni pod, container `patroni`. Passwords are piped from the Secrets into the pod on stdin and live only in a mode-0600 pgpass file there, removed on exit. They are never a local file, an argument or output.
  - Kubeconfig rule 2: `KUBECONFIG` if set, otherwise a private kubeconfig from `kind get kubeconfig --name fyp`, removed by a trap.
  - `PSQL_POD` picks the pod psql runs in. The switchover `watch` ran from `patroni-1`, which took no part in it.
  - shellcheck clean.

**Cluster rebuilt at the user's instruction:** `kind delete cluster --name fyp`, then a fresh `bootstrap-local.sh` (exit 0). This overrides the brief's rule 3 for this one action only. All Phase C checks ran on that cluster, and `db-routing` is at revision 1.

**New rule (user, Phase C item 6):** after any change to Secret `data/pgbouncer-auth`, run `kubectl -n data rollout restart deploy/pgbouncer`. PgBouncer reads `userlist.txt` only at start and on RELOAD, and this chart has no `admin_users`, so a restart is the only way the new file is read.

**Choices this brief did not fix:**
1. **`steady` pass rule:** the user set the rule. It passes when, for every server in `patroni_primary` and `patroni_replicas`, `lastchg` at the end is at least the window and `chkdown` and the status are unchanged, with no MAINT status, on the same HAProxy pod (UID compared). An increase in `chkfail` (failed checks that did not reach `fall`) is printed as a note, not a failure. The brief asks for such checks to be reported, and the user's rule did not make them fail.
2. **DNS changes come from the log, not the CSV.** HAProxy fills the CSV `addr` column only with `stats show-legends`. Adding that would change `haproxy.cfg` and restart HAProxy (revision 2). So `steady` fails if any unprefixed log line in the window matches `changed its IP|resolution|DNS|maintenance`. A resolution failure also shows as `MAINT (resolution)` in the status, which the CSV rule already catches.
3. **The unprefixed log stream** is the lines that do not start with `[`. The `[WARNING] (pid) :` stderr copies are excluded (Phase B open question 1).
4. **`watch` defaults to 300 s** and its loop runs inside the pod with its own end time. An interrupted `kubectl exec` without a TTY can leave the remote process running, so the time limit keeps it from outliving the interruption for long.
5. **`pgbouncer` mode also tries one `wallet_writer` login** on `wallet_rw`, so check 4's error comes from the same script.

**Mistake and fix:**
- The first `steady` run used `continue` outside a loop in awk, which gawk refuses. The verdict step failed and printed `RESULT: FAIL`, even though the tables showed no change.
- I replaced it with `next` and tested the verdict offline: the real tables pass, and synthetic changes (chkdown, MAINT, a missing server) fail. Then I re-ran the full 600 s window, which passed.
- The failed run is kept as `docs/evidence/20261030-171605-p4s1-c-steady-run1-awk-bug.txt`.

**Results** (evidence under `docs/evidence/20261030-17*-p4s1-c-*.txt`):
- Guards: wrong namespace, a tag for each image, and an empty digest are all refused.
- `write`: leader `patroni-2`, `f`.
- `read`: 5 + 5 over `patroni-0` and `patroni-1`, all `t`.
- `pgbouncer`: config values as set. `wallet_rw` uses port 5000 and `wallet_ro` uses 5001. The `wallet_writer` login is refused by PostgreSQL: PgBouncer logs `server login failed: FATAL password authentication failed`, and PostgreSQL logs `Role "wallet_writer" does not exist`.
- Switchover `patroni-2` → `patroni-0` (approved): one failed write (a 2 s connect timeout), then `patroni-0` `f`. In `patroni_primary`, `patroni-0` went UP at 09:14:48.354 and `patroni-2` went DOWN at 09:14:49.653, an overlap of about 1.30 s. These are kind timings, not measurements.
- Steady 600 s: PASS, with zero log lines and no chkfail change.
- Idempotency: second bootstrap exit 0. Pod UIDs, restarts, Secret resourceVersions and Helm revisions are identical, and the wallet secrets report "no write made".

**Read-only reports (user items 4 and 5):**
- The `patroni` Service is headless with `publishNotReadyAddresses: true`. The Patroni readiness probe is `GET /readiness` on `patroni-api`, with initial delay 5 s, period 10 s, timeout 5 s, failureThreshold 3 and successThreshold 1.
- PgBouncer: `auth_type scram-sha-256`. `userlist.txt` holds plaintext passwords (3 users, 48 characters each, no SCRAM verifiers).
- PgBouncer live values: `server_check_delay 30`, `server_check_query` empty, `server_idle_timeout 600`, `server_lifetime 3600`, `server_reset_query DISCARD ALL`. All of these are the defaults.

## 2026-10-30 · P4-S1 · Phase C2

**Approved by the user:** two `db-routing` changes and three switchovers. Details are in `docs/checkpoints/p4-s1-c.md` §9.

**Correction to the Phase B entry and to `haproxy.cfg` as of `2754dd1`:**
- The Phase B config said "`retries` stays at its default" under rule 8. HAProxy's default is `retries 3`, so connect retries were happening inside HAProxy. That broke rule 8 / D22.
- It was seen as `wretr 3` on `patroni_primary/patroni-2` after the Phase C switchover. It is the probable cause of the 2 s connect timeout reported in Phase C.
- **Fixed in `1ad3797`:** `retries 0` in `defaults`, covering both backends, still with no `option redispatch`.

**What changed:**
- `haproxy.cfg`: `retries 0`, and `on-marked-down shutdown-sessions` on `patroni_replicas`. A held read session on a replica that gets promoted is now closed when HAProxy marks it DOWN in the read backend. Before, it went on answering from the new primary. Applied with `helm upgrade db-routing` (revision 2). Only HAProxy rolled; `data-layer` is untouched.
- `routing-check.sh`:
  - `awk 'NR == 1'` instead of `head -n 1` (a possible SIGPIPE under pipefail; one silent `read` exit that was not reproduced).
  - HAProxy pod selection is limited to Running pods.
  - `watch` prints each attempt's duration.

**Results on revision 2:**
- A held read session is closed about 1 s after the promotion (error `server closed the connection unexpectedly`).
- A write-port switchover gave 3 errors of 22 to 38 ms, with no 2 s timeouts.
- `wretr` is 0 everywhere.

**PgBouncer `server_check_query`:**
- Its live value is the literal default `<empty>`. Per `pgbouncer(5)` in the 1.26.1 package, that sends an empty query as the sanity check; an empty string would disable it.
- The image has no man pages, so the package was downloaded inside a throwaway run of the pinned image to read them.
- No change.

## 2026-11-04 · P4-S4 · Phase A

**Commits:** `d08cece` (hygiene), `5960417` (trust record), `a19e430` (check-drift.sh, README), `208ee7d` (oidc-claims workflow), `91f3dcf` (pin-image.sh row, wallet values skeleton), `6404fb7` (wallet pin), `d366207` (README records the claims result). Details are in `docs/checkpoints/p4-s4-a.md`.

**What changed:**
- `.gitattributes`: LF for `*.tpl` and `*.md`. `git add --renormalize .` changed no file.
- `infra/iam/github-oidc-trust.json`: the user's edit, committed unchanged. The application repository's `sub` is the `@id` form (D171).
- `infra/iam/check-drift.sh`: rewritten for the managed policy (D156). It checks the trust policy, that there are no inline policies, that exactly one policy is attached, and the default version's document. Every check runs. The `sub` list is sorted before comparing, because `jq -S` keeps array order. Exit 2 wins over 1.
- `.github/workflows/oidc-claims.yml` (D174): dispatch only. It prints eight claims, never the token, and tries the role with `continue-on-error`.
- `infra/scripts/pin-image.sh`: row `fyp/wallet-services` → `infra/charts/wallet`, key `services`.
- `infra/charts/wallet/values.yaml` and `values-local.yaml` (D175 item 2, D173 placement).

**Results:**
- `check-drift.sh` exits 0 live, before and after the claims run.
- This repository's CI token carries `repo:Ywintersss/fyp-predictive-failover:ref:refs/heads/main` (the repository-name form) and assumed the role on 4 Nov 2026 (session `oidc-claims-41786355146`). No trust policy change.
- Image facts: every `WALLET_*` name matches the brief. `httpx2` is 2.13.1 and `asyncpg` 0.32.0. Seed account 1 is `b26e716d-611b-5249-80e3-ef020da47b16`.
- The pin diff is two inserted comment lines and one replaced digest line. The digest equals the brief's.

**Choices the brief did not fix:**
- `check-drift.sh` compares the managed policy's document even when the policy is not attached, using the caller's account to build the ARN.
- `oidc-claims.yml` copies `allowed-account-ids` and `role-session-name` from the image workflows, and has no main-only guard.
- The image's CLI also lists `query` and `notification` (step 6). The brief named four subcommands.
- Kind and this laptop are amd64 only; nothing in this phase exercises the arm64 image.

## 2026-11-04 · P4-S4 · Phase B

**Commits:** `b786845` (wallet chart), `95e3ccb` (bootstrap release state, step 10/11), `bb87454` (wallet-check.sh), `efdcff4` (routing-check.sh SHOW POOLS), `cd0dbfe` (probe fixes). Details are in `docs/checkpoints/p4-s4-b.md`.

**Amendment to exit check 1, from the user (Phase A review, 4 Nov 2026). Phase C uses this rule.** `init.completed` reports seven counts.
- **First run on the rebuilt cluster:** `roles_created` 3, `database_created` 1, `migrations_applied` 1 and `accounts_inserted` 1000 must match. `passwords_set`, `settings_changed` and `database_fixes` are recorded as found.
- **Second run (the upgrade):** all seven counts are 0.

The same rule applies to the Phase B first install. Its results: 3, 1, 1 and 1000 match. Found: `passwords_set` 3, `settings_changed` 2, `database_fixes` 3.

**Note from the user:** brief Section 3.1 lists four subcommands; the image has six. Nothing in step 4 uses `query` or `notification`.

**What changed:**
- `infra/charts/wallet`:
  - Chart.yaml, `_helpers.tpl` (guards, image, labels, register values), two Deployments, two Services, and the `db-init` hook Job (pre-install and pre-upgrade, `before-hook-creation` only, `backoffLimit` 2, `activeDeadlineSeconds` 120).
  - Passwords reach pods through `secretKeyRef` only: `writer-password` for the services, all four for db-init.
  - `readOnlyRootFilesystem` with no `emptyDir`. Both services were checked locally on a read-only root.
- `bootstrap-local.sh` (D176):
  - `release_state` and `needs_install` for all four releases. `.info.status` was checked on Helm 4.2.2, and `release: not found` means absent.
  - Any other state stops the script with inspect and uninstall hints; the script never uninstalls.
  - New step 10/11 installs `wallet` with `--timeout 5m` and no `--wait`.
- `wallet-check.sh` and `wallet-check/{transfer,hold,burst}.py` (D177):
  - The probe pods copy image, placement, security settings and resources from the running `transaction` Deployment.
  - `kubectl run --override-type=strategic`.
  - Passwords go on stdin; the pod is cleaned up on exit and on Ctrl-C.
- `routing-check.sh pgbouncer` also prints `SHOW POOLS`.

**Results on the current cluster (kind timings):**
- **First install:** bootstrap installed only `wallet` (revision 1), in 25 s. Nothing in `data` or `monitoring` changed.
- **`transfer`:** 201, read back on `10.244.2.5` with `pg_is_in_recovery=False`.
- **`SHOW POOLS`:** lists `wallet_rw` / `wallet_writer`. The `wallet_writer` login now succeeds.
- **Smoke runs, no switchover:** `hold 3` gave 13 × `true` from a replica. `burst 2 6` gave 12 × 201, with the sum unchanged at RM 10,000,000.0000.
- **Second bootstrap:** no difference in revisions, pod UIDs, restarts, Secret and namespace resourceVersions, or the Job UID.

**Choices the brief did not fix:**
- `burst` gives every request its own two seed accounts while there are 500 requests or fewer, so no row-lock waits fall inside the failure window.
- `burst` also reconciles transport errors. They still fail criterion 1.
- `hold` puts a 2 s timeout on each query as well as on connect.
- The T1 body is a plain dict checked with `TransferCreate.model_validate`, because the contract model only accepts the amount as a string and then warns when it serializes it.
- Server addresses use `host(inet_server_addr())`.
- `gate-snapshot.sh` is unchanged: it lists no releases or namespaces.
- Kind is amd64 only; the arm64 image is not exercised.

## 2026-11-04 · P4-S4 · Phase C

**Commits:** `ed5c5ea` (hold summary: distinct addresses before the first false; user addition 3), `051fe7f` (routing-check.sh login line wording; user addition 4). Details are in `docs/checkpoints/p4-s4-c.md`.

**Approved by the user:** `kind delete cluster --name fyp`. The rebuild with `bootstrap-local.sh` took 193 s, and every release was at revision 1.

**Results (kind timings, not measurements). All seven exit checks pass.**
1. **db-init:** one pod, first attempt succeeded, no `init.failed`. Counts 3/1/1/1000 match; found `passwords_set` 3, `settings_changed` 2, `database_fixes` 3 (amended rule, Phase B entry). The upgrade went to revision 2, with all seven counts 0 and the services' pod UIDs and restarts unchanged.
2. **Transfer:** 201, read back on the leader with `pg_is_in_recovery=False`.
3. **Pools:** `SHOW POOLS` lists `wallet_rw` / `wallet_writer`.
4. **Held read connection:**
   - Run 1 was not judged: two addresses appeared before the switchover.
   - Run 2: one address before the first `false`. `false` span 1.5 s, 0 errors, 0 reconnects, and all 265 later answers `true` from replicas.
5. **Burst 5/s for 90 s with a switchover:** 439 × 201 and 11 × 503 `UPSTREAM_UNAVAILABLE`. Sum RM 10,000,000.0000 before and after, count delta 439, pod UIDs and restarts unchanged, `wallet_rw` still served.
6. **Drift:** `check-drift.sh` exit 0.
7. **Second bootstrap:** no difference.

**Finding: the laptop VM's wall clock steps.**
- **What:** the WSL2 VM that runs Docker Desktop, and so every kind node, steps its wall clock −0.5 s and then +3.25 s every ~32.7 s. That is a drift of about +2.7 s per cycle against the monotonic clock.
- **Effect on PgBouncer:** at each backward step, PgBouncer closes idle server connections with "server idle timeout" (age 4–32 s, against a `server_idle_timeout` of 600). A held `wallet_ro` client is then moved to whichever replica HAProxy's round-robin picks next. That caused check 4 run 1's second address.
- **Mechanism:** inferred from exact timing, not from PgBouncer's source.
- **Effect on timings:** wall-clock timings on this laptop carry ~3 s steps, so probes should time with the monotonic clock.

**Choices the brief did not fix:**
- Check 4 run 2 was started right after a forward clock step.
- The switchovers ran through scratch drivers, kept in `docs/evidence/20261104-p4s4-c-driver-*`, using the step 1 `patronictl switchover --leader --candidate --force` command.
- Check 5's driver timed its 30 s wait with the wall clock. On the monotonic clock the switchover was issued at about 27.3 s.

## 2026-11-05 · P4-S5 · Phase A

**Commits:** `65446a0` (brief), then `201603b` A1, `85c9c39` A2, `d8b314d` A3, `51e3e12` A4, `1cfdc17` and `8f69fb6` A5, `36748f4` A6, `83da890` A7, `35a34b2` A8, `efa46dd` A9, `23876e7` values skeleton. Details are in `docs/checkpoints/p4-s5-a.md`.

**Approved by the user:**
- `uv self update 0.12.19` in WSL (it was 0.11.26). The lock now comes from the same uv as the image.
- A `infra/charts/loadgen/values-local.yaml` skeleton in Phase A, so the Phase A pin has a file to write into.

**Results (host and kind timings, not measurements):**
- 30 tests pass without a cluster.
- The mutation check guards the outcome mapping and the trace stamp. One equivalent mutant (stamping at `receive_response_headers.started`) survived until the test also required `done - sent` to cover the reply delay.
- The local builds for amd64 and arm64 pass `self-check` (Python 3.13.18). The final stage has tar and no git or ssh.
- `routing-check.sh steady 30` passes with `wretr` 0 everywhere.
- `switchover.sh --dry-run` gives patroni-2 to patroni-0, with patroni-1 as runner.
- No switchover, no Helm command and no cluster write.

**Facts read from the application repository at `p4-s3-backend`:**
- The services do not set `timeout_keep_alive`, so uvicorn's 5 s default applies. The client uses `keepalive_expiry` 2.0 s.
- `LoadgenStatus` lacks progress and last-run fields, so `/runs/current` returns a subclass that adds them.

**Choices the brief did not fix:** listed in the checkpoint, Section 5 (14 items). The main ones:
- 1xx and 3xx responses count as `rejected`.
- There is a 100 ms lead before slot 0.
- Requests still open 45 s after the schedule ends are recorded (as `timeout` after the review).
- On SIGTERM the server writes a `stopped` manifest.
- The CI tests run as a step in the build job, with the same agent.

**Review changes (new commits, no amend):**
- `dcf1339`: the context pass is committed on its own.
- `4bb4707`: requests cancelled at the end of a run are `timeout` / `CancelledAtRunEnd` (D109: outcome unknown, possible late commit). Unexpected exceptions stay `conn_error`, but the report counts them on their own line, and its new exit check 1 verdict fails if any exist.
- `8acffe3`: the report's send rate is (sent - 1) / span. The brief's formula was off by one.
- `90c868f`: the manifest records the timeout per phase, with `"semantics": "per phase, not a total deadline"`, read back from the live client.
- `6dc5730`: CI's test step prints its Python version to the job summary.
- 34 tests pass.
- **For Phase B:** the StatefulSet sets `terminationGracePeriodSeconds: 30` explicitly. That covers the 20 s stop wait plus the manifest write.

**Accepted by the reviewer:** the values skeleton, `keepalive_expiry` 2.0 s, `RunStatus` extending `LoadgenStatus`, tests inside the build job, and the other Section 5 choices.

**CI and pin:**
- The user pushed up to `6dc5730`. `loadgen-image` built `fyp/loadgen:0.1.0-6dc5730`, index `sha256:bc66f88708f7ce4bb7016e6d6286d921ba5257dc12b3c1d3a6063aa5b047e24f`.
- `self-check` passed on linux/amd64 and linux/arm64 (Python 3.13.18). The test step ran on Python 3.13.15 (uv 0.12.19).
- I checked the registry: the tag resolves to the index, the index hashes to its digest, both platforms are listed, and both carry revision `6dc5730`.
- The user ran `pin-image.sh fyp/loadgen 0.1.0-6dc5730`. I committed the pin at the user's request (`25a6722`).
- Tag `p4-s5-a-image`.

## 2026-11-05 · P4-S5 · Phase B

**Commits:** `fc5ea0c` B1 (chart), `0a422f0` B2 (bootstrap step 11/12), `a93ab0f` B3 (`loadgen-run.sh`). Details are in `docs/checkpoints/p4-s5-b.md`.

**Deliberate cluster commands (named per hard rule 4):**
- `helm install loadgen infra/charts/loadgen -n experiment -f infra/charts/loadgen/values-local.yaml --timeout 5m`, the bootstrap's exact command, at revision 1.
- One `bootstrap-local.sh` rerun, which skipped every release and changed nothing.
- No `helm upgrade`, no switchover.

**Results (kind timings, not measurements):**
- `loadgen-0` runs on fyp-control-plane with the pinned digest. PVC `runs-loadgen-0` is Retain/Retain, grace 30.
- `/runs` is writable as uid 10001: local-path makes it 0777, so `fsGroup` does not apply.
- The run routes answer 403 through the API proxy.
- 60 s steady smoke run `r-20261105T152723Z-b9ce`:
  - 3000 rows, contiguous, 50.006/s, share 0.7103;
  - lag p99 3.0 ms, max 8.6 ms; every outcome ack;
  - `routing-check.sh steady 60` PASS with `wretr` 0;
  - verdicts 1, 3, 4 and 5 pass, and the services' pods are unchanged.
- **Clock:** forward steps of +0.11 to +0.14 s about every 30.1 s. Two fell inside the run and show in the manifest's offset change (+253.6 ms).

**Choices the brief did not fix:** Section 5 of the checkpoint. The main ones:
- `storage` is a top-level values key, as the brief writes it.
- Exit check 2's pattern is counted by the driver from `acks.jsonl`, not by `loadgen report`, so the pinned image does not lag its source.

**Tag:** `p4-s5-b-chart`.

## 2026-11-08 · P4-S5 · Phase C

**Commits:** this report only; no code changed. Details are in `docs/checkpoints/p4-s5-c.md`.

**Deliberate cluster commands (named per hard rule 4):**
- `bootstrap-local.sh` from scratch (no kind cluster existed after a PC restart, so `kind delete cluster` had nothing to delete), then one rerun for exit check 6.
- One `patronictl switchover` through `switchover.sh` (`patroni-2` to `patroni-0`), after the user's go-ahead.
- No `helm upgrade`.

**Results (kind timings, not measurements):**
- First `db-init`: one pod, exit 0, the same seven counts as step 4.
- Steady run `r-20261108T105421Z-926c`: 30,000 rows, 50.0/s, share 0.7034, lag p99 2.45 ms, max 6.42 ms, every outcome ack; `routing-check.sh steady 600` PASS with `wretr` 0.
- Switchover run `r-20261108T110908Z-8b20`: `switchover.sh` complete at +4.5 s. Transfers 4,274 ack, 119 non-ack (HTTP 503), 6,138 ack; reads 1,774 / 34 / 2,661. Nothing interleaved. Longest ack gap 3.1 s. Service pods unchanged.
- Bootstrap rerun changed nothing; the render guards refuse a wrong namespace, an empty digest and a bad digest.
- All seven exit checks pass. Step 5 is done.

**Findings:** the clock steps +0.05 to +0.06 s every 30 to 60 s (reported only). The Transaction Service reports the outage mostly as `UPSTREAM_UNAVAILABLE`, the Account Service as `DB_UNAVAILABLE`.

**Tag:** `p4-s5-loadgen`.

## 2026-11-11 · P4-S6 · Phase A

**Commits:** `dec3adf` (brief), `fc32c83` (context pass).

**Brief corrections, 11 Nov 2026** (raised before Phase A, all accepted by the user and applied to the committed brief):
1. Section 1 item 7: the wallet-services digest is `sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2`. The brief's `...6dea2` was a typo.
2. Exit check 1: `docker port fyp-control-plane` shows 8088 bound to 127.0.0.1 only, and the only other mapping is kind's own 6443. New line: Traefik's log since start has no error-level lines.
3. 4.2 item 5: both `-f` paths are `"${REPO_ROOT}/infra/ingress/..."`, like every other path in `bootstrap-local.sh`.
4. 4.2 item 2: `providers.kubernetesIngress.publishedService.enabled: false`, with a comment that the Service lives outside the watched namespaces. An empty ADDRESS in `kubectl get ingress` is expected.
5. 4.3 item 6: the CronJob carries `app.kubernetes.io/name: db-reset`, `instance: wallet`, `component: db-reset` under `jobTemplate.metadata.labels`, and sets `successfulJobsHistoryLimit: 5` and `failedJobsHistoryLimit: 5`. `db-reset.sh` keeps its keep-five pruning as a fallback. Phase C records whether the controller pruned Jobs while the CronJob was suspended.
6. D199: only `web` is exposed. `websecure`, `traefik` and `metrics` keep listening inside the pod; no attempt to remove `websecure`.
7. The `·` stays in notes headings only. The context report's non-ASCII characters were converted to ASCII before it was committed.
8. Both Ingresses refer to the backend port by name `http`.

**Tool check (11 Nov 2026, WSL):** Helm v4.2.2, kubectl client v1.36.2, kind v0.33.0, kubeconform v0.7.0, shellcheck 0.9.0, jq 1.7, uv 0.12.19, Docker Engine 29.1.3. `yq`, `gh`, `actionlint` and `promtool` are missing. `kind get clusters`: no clusters.

**Code commits:** `1dca608` 4.1.1 (L1), `2d85e5d` 4.1.2 (Q2 default), `1086c87` 4.1.3 (note), `78bfa5a` 4.1.4 (0.2.0, lock). Details are in `docs/checkpoints/p4-s6-a.md`.

**Results (host, no cluster):**
- 37 tests pass (34 before). L1 gives a non-local client exactly `state`, `run_id`, `ends_at`, `checked_at`; the run routes give it 403.
- `uv lock` changed only `fyp-loadgen`'s version line.

**Push:** the user asked me to push this once (brief rule 0.4 says the user pushes). I pushed `main` only, `d5a707b..78bfa5a`, no tags.

**CI and image:** `loadgen-image` passed on the first run (1 CI loop). `fyp/loadgen:0.2.0-78bfa5a`, index `sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce`. `self-check` ok on linux/amd64 and linux/arm64 (Python 3.13.18). I checked the registry: tag to index, index hash, both platforms, both with revision `78bfa5a`. `pin-image.sh --dry-run` resolves the same digest.

**Choice the brief did not fix:** `ends_at` stays `null` until the run's start manifest is written (unchanged), so the L1 test does not assert it.

**Tag:** `p4-s6-a-loadgen`.

## 2026-11-14 · P4-S6 · Phase B

**Pins (checked first):** `git log -2 -- infra/charts/*/values-local.yaml` shows the user's `26e5f71` (wallet, `fyp/wallet-services:0.2.0-256e24e`, `sha256:80f575a8...6dee2`) and `c55a872` (loadgen, `fyp/loadgen:0.2.0-78bfa5a`, `sha256:3f0bf206...d3ce`). Each changes only its own `values-local.yaml`, and both digests match the dry runs. The user pushed `main` and `p4-s6-a-loadgen`.

**Brief corrections, 14 Nov 2026:**
9. Exit check 7 also records the run's send lag (p50, p99, max) and peak `in_flight` from `loadgen report`, with the wallet UI polling L1 throughout, compared with step 5's steady run (p99 2.446 ms, max 6.416 ms).

**Commits:** `c56ad06` to `1dc4edf`, one per item of 4.2 to 4.7 (19), plus `cc5d667` (loadgen chart version, a choice). Details are in `docs/checkpoints/p4-s6-b.md`.

**Static checks (no cluster):**
- Traefik render (6 objects): `hostPort` 8088 on `web`, the ECR image by digest, `is-default-class: "false"`, `namespaces=wallet,experiment`, strict prefix matching, no CRD or Gateway provider, no dashboard, no published service. kubeconform 6/6.
- wallet (11 objects): Query has the reader password only, Transaction has the notification URL, db-reset is suspended in the template. kubeconform 11/11.
- loadgen (3 objects): kubeconform 3/3. observability: kubeconform 7/7.
- `promtool` from the pinned Prometheus v3.13.2 image: the config is valid with 13 targets, and all six dashboard queries parse.
- shellcheck is clean on `bootstrap-local.sh` and `db-reset.sh`. `db-reset.sh` passed refusal, success, prune and failure cases against a fake `kubectl`.

**Findings:**
- The Traefik chart's ClusterRole reads Secrets in every namespace. Namespaced RBAC would rule out the IngressClass. Left at the default and reported.
- Helm 4 prints `Pulled:`/`Digest:` on stdout for an OCI `helm template`; strip them before kubeconform.

**Conflict with the brief:** Job names must be lowercase, so `db-reset.sh` names Jobs `db-reset-<yyyymmddthhmmssz>` (for example `db-reset-20261114t080634z`), not with an uppercase T and Z.

**Owner reference (4.7.6):** expected from reading the source: `controller: true` to the CronJob, and the history limits apply. Phase C records what happens on the cluster.

**Tag:** `p4-s6-b-charts`.

## 2026-11-14 · P4-S6 · Phase C

**Before Phase C:** at the user's request I pushed `main` (`c55a872..03907ca`) and the tag `p4-s6-b-charts`. The user has backed up `docs/evidence/` to Windows and approved the rebuild.

**Rulings on the Phase B report, Section 9:** 1 and 2 accepted. 3 to 7 accepted as built. `gate-snapshot.sh` stays as it is (step 7). The closing message gets port 8088. The Traefik ClusterRole finding goes in the register as a limitation.

**Brief corrections, 14 Nov 2026 (Phase C):**
10. 4.7 item 3: the Job name is `db-reset-<UTC yyyymmddthhmmssz>`, lower case (RFC 1123).
11. 4.6 panel 9: the query ends with `or on() vector(0)`, so it shows one 0 line until the first failure, then the real series. Exit check 8 now expects that 0 line, and Database errors at its pre-created zeros.
12. Phase C item 1, before the rebuild, in one commit: the panel 9 query change, re-checked with `jq` and `promtool check rules`, and the bootstrap's closing message naming `http://localhost:8088` as the wallet UI's `WALLET_API_TARGET`.

**Commits:** `6dda61d` (brief corrections 10 to 12), `2c0ff4f` (C.1: panel 9 zero line, closing message), `6386e86` and `4ea261f` (exit check 8 fix). Details are in `docs/checkpoints/p4-s6-c.md`.

**Deliberate cluster commands:**
- `bootstrap-local.sh` from no cluster, then a second run for exit check 9.
- `wallet-check.sh burst`.
- `db-reset.sh` 8 times (one of them refused during the run).
- `loadgen-run.sh steady 120`.
- `helm upgrade observability` twice, user-approved, to revision 3. Only Grafana restarted.

**Results (kind timings, not measurements):**
- Bootstrap exit 0 in about 224 s. All nine exit checks pass.
- 13/13 targets up. Every Ingress status code is as expected.
- The reset returns the `accounts` hash to the fresh `6512...0f5a`, with `replicas_caught_up` 2.
- Run `r-20261114T102453Z-2499`: every outcome ack, Q2 target and note in the manifest, no `query.refused`. Lag p50 1.022 ms, p99 2.439 ms, max 16.285 ms (first 10 s), peak in_flight 2. Step 5: p50 1.067, p99 2.446, max 6.416, peak 7.
- The bootstrap rerun changed nothing.

**Findings:**
- Exit check 8 first failed. Every state timeline (panels 3, 4, 6 and 12) drew no bars. The user's browser console showed Grafana 13.2.4 rejecting the colour name `grey` (`Unsupported 'grey' color`, timeline.ts:564). This was in the dashboard since it was first written.
- Fixed with `#808080`. A first attempt on a wrong theory (panel height, `6386e86`) was undone, and the row stays at y 21.
- `kubectl create job --from=cronjob` sets a controller owner reference to the CronJob. The controller logs `UnexpectedJob` and still prunes those Jobs to `successfulJobsHistoryLimit` while suspended (observed with the sixth Job).
- Traefik logs 5 WRN lines (`aliasHeadersStrategy` on each entry point, plus an encoded-characters notice) and no errors.

**Tag:** `p4-s6-plumbing`, once the user confirms.

**Review amendments (user's Phase C review, 14 Nov 2026):**
- **Rebuild caveat, accepted by the user instead of a rebuild:** checks 1 to 7 and 9 ran on the cluster rebuilt from nothing. Check 8 passed on `observability` revision 3 after two upgrades, and `4ea261f` reached the cluster by `helm upgrade`, not by bootstrap.
- **Check 5/7 wallet UI:** the Home screenshot is the user's reload after exit check 7's run ended. During the run, the user confirmed the UI showed its frozen state.
- **Q2 from other clients:** the Query Service log has no per-request lines, so this was not countable and was skipped. Logging was not changed.
- **L1 polling:** no log records L1 requests (no uvicorn or Traefik access log), so "polling throughout" rests on the user's statement.
- **Lag spike (Q1, register item 79):** step 6's 16.285 ms is seq 0, the first transfer at t 0.000 s. Step 5 (no L1) also peaks at the start (6.416 ms at seq 4, 6.078 ms at seq 0); its later windows peak 2.521 to 6.341 ms. Verdict: warm-up, a larger first-request cost in step 6.
- **`grey` and D97:** observed on 13.2.4 on 14 Nov. Git shows the same Grafana digest and the same panel 4 config from `a059385` (26 Oct) to before `4ea261f`. The 21 Oct observation in D97 predates the first commit, so git cannot settle it. The conflict with D97 is open; I make no "never rendered" claim.
- **Pushes:** the pre-Phase-C push of `main` and `p4-s6-b-charts` was a one-off at the user's request. Brief section 0 item 4 still stands.
- **Check 8 closed with a known defect (user's decision, fix deferred).** After `4ea261f` the state timelines draw bars, but every bar is the base colour `#808080`, and their legends show `-(infinity)+`. The value mappings are stored intact in Grafana (API check) but not applied by the browser, so panel 4 cannot show a leader change. The cause is open. The fix needs a dashboard change and a user-approved upgrade before meeting 2 (D198). Evidence: `09-check8-dashboard-row-fixed.png`, `-fixed-2.png`.

**Tag:** `p4-s6-plumbing` (local), on the review-amendments commit.

## 2026-11-15 · P4-S7 · Phase A

**Context pass:** `docs/checkpoints/p4-s7-context.md` (15 Nov 2026), read-only. Raw outputs in `docs/evidence/p4-s7/context/`.

**Pushes, not shown in `p4-s6-c.md` Section 6:** `git ls-remote --heads --tags origin` on 15 Nov shows `main` at `58e0e68`, and `p4-s6-a-loadgen`, `p4-s6-b-charts` and `p4-s6-plumbing` on origin with the same tag objects as local. `p4-s6-c.md` Section 6 still says the user pushes `main` and the tag. That report is left as it is.

**Brief:** `docs/briefs/CC_Brief_P4_S7_Acceptance.md`, the corrected version with Section 8 (corrections 1 to 8, 15 Nov 2026, after my conflict list). The user's rulings on that list:
- 1 to 5: accepted as proposed. The upgrade is timed from the command to the end of the rollout; HAProxy `svname` is matched to the `/cluster` member name; the upgrade command is given in full, after a `helm get values` check; snapshot labels carry no stamp; exit check 13's time is an upper bound.
- 6: the rows upper bound is acked transfers plus `http_status` 500, `timeout` and `conn_error`. Every `timeout` and `conn_error` must fall inside one outage window for both ops, from 10 s before the first transfer 503 to 10 s after the last, by `sent_mono_ns`. A switchover run with no transfer 503 fails. Any `rejected` outcome fails in both modes.
- 7: "every request scheduled in the last 60 s is ack" is a committed verdict in `loadgen-run.sh` for switchover runs.
- 8: Phase A's manual switchover is not timed. Exit check 6 adds a second manual switchover, timed by the real `pre-run-gate.sh`; that is item 67's answer.

**Open for Phase B:** a `timeout` with no `sent_mono_ns` (a request never sent, for example a `PoolTimeout`) cannot be placed in the window by `sent_mono_ns`. Proposed: place it by `scheduled_mono_ns`, as the report's `transitions()` does. Awaiting the user's answer.

**Cluster rebuilt before exit check 1 (deviation):** namespace `monitoring` was missing. The `fyp` cluster then running was the 5 Nov one (no releases), and the 14 Nov cluster was gone. The user had deleted it, then deleted the 5 Nov one too, and chose to bootstrap at `c62e3b1` so the grey dashboard came back for exit check 1. `bootstrap-local.sh` ran from a detached worktree at `c62e3b1` and exited 0 in 228 s, every release at revision 1. The worktree was removed afterwards. Exit check 2 therefore upgrades to revision 2, not 4.

**Commits:** `c62e3b1` (A.1), `158b61d` (4.1, D206).

**Deliberate cluster commands:**
- `bootstrap-local.sh` from no cluster, at `c62e3b1`.
- `helm upgrade observability`, user-approved ("upgrade it"), to revision 2, after `helm get values` matched `values-local.yaml`. Only Grafana was replaced.
- `switchover.sh` once (`patroni-0` -> `patroni-1`), with the Load Generator idle and no `db-reset` Job.

**Results (kind timings, not measurements):**
- Exit check 1: panel 4 all grey, legend `-(infinity)+`.
- Exit check 2: 12.1 s from the upgrade command to the end of the rollout; the dashboard in the new pod matches HEAD.
- Exit check 3: panels 3, 4 and 6 draw their mapping colours and legends. Panel 12's bars draw `Down` and `Up`; its legend was not in a screenshot.
- Exit check 4: switchover complete in 4.536 s, with the old leader at lag 1784. Untimed, it was at lag 0 by 07:13:05Z with no writes. Panel 4's green bar moves to `patroni-1`.

**Finding:** `switchover.sh` declares completion while the old leader still has non-zero lag (1784 here), as in the step 5 C3 switchover. That is item 67's case, which the Phase B gate covers.

**Tag:** `p4-s7-a-colours`, once the user has decided on panel 12's legend.

## 2026-11-15 · P4-S7 · Phase B

**Before Phase B:** the user sent panel 12's legend (`Down`, `Up`), and `p4-s7-a-colours` was tagged on `186b0cd`. Brief corrections 10 (never-sent requests: placed by `scheduled_mono_ns`, out of the rows bound, counted separately) and 11 (panel 12's legend; Phase B on the Phase A cluster) were appended to the brief (`5418d41`).

**Commits:** `8c49eb3` (4.2 gate-snapshot.sh), `66fe1fa` (4.3 pre-run-gate.sh), `8409cd2` (4.4 loadgen-run.sh). Details in `docs/checkpoints/p4-s7-b.md`.

**Deliberate cluster commands:**
- `switchover.sh` once (`patroni-1` -> `patroni-0`, timeline 3) for exit check 6, with the Load Generator idle and no db-reset Job.
- `loadgen-run.sh steady 60` (smoke run), which ran `db-reset.sh` once.
- Everything else was read-only: the gate, snapshots, psql SELECTs on the primary, `/metrics/` reads.

**Results (kind timings, not measurements):**
- 4.3 tests: 10 of 10 against a fake `kubectl`, after one test-data fix (test 3 also had `lag` 1992).
- Item 67: 10.0 s from `switchover.sh` returning to `GATE: PASS`, no load. The old leader had `replay_lag` 2048 for about 9 s while `lag` was already 0.
- The host's and `loadgen-0`'s monotonic clocks are the same clock.
- Smoke run `r-20261115T074340Z-4d95`: exit 0, every verdict PASS, 2131 transfers = 2131 transactions, sum unchanged.

**Findings:**
- On this WSL instance today, the kernel clock (`tsc`) runs about 7% slow against the wall clock. Hyper-V TimeSync steps the wall clock forward every 30 s (+0.3 s then +2.0 s). Monotonic durations read about 7% short. The user decides before Phase C.
- `switchover.sh` prints only `lag`; the old leader's `replay_lag` is invisible there.
- The user stopped one test command as unsafe (it deleted scenario files with a glob). The rerun used fresh directories and no deletions.

**Tag:** `p4-s7-b-scripts`.

### 2026-11-15 · P4-S7 · Phase B, after review

**Context:** the user's review of `p4-s7-b.md` arrived after the report was committed, tagged `p4-s7-b-scripts` and pushed (at the user's request, `58e0e68..9272f9e`, with `p4-s7-a-colours` and `p4-s7-b-scripts`). The answers are in the report's Section 8, as a new commit. The pushed tag was not moved; the user chooses how to tag.

**Commits:** `5b9af10` (services verdict fails above one ready replica), `578d5b0` (gate tests committed), and the report and notes commit.

**Deliberate cluster commands:**
- `switchover.sh` once (`patroni-0` -> `patroni-1`, timeline 4), with a read-only Postgres poller on the old leader and the gate.
- `loadgen-run.sh switchover 300` as a **rehearsal**, not acceptance, which ran `db-reset.sh` once and `switchover.sh` once (`patroni-1` -> `patroni-0`, timeline 5).
- Everything else was read-only.

**Results (kind timings, not measurements; finding 1's clock caveat applies):**
- `loop_wait` 10, `ttl` 30 (Patroni 4.1.5 defaults; the chart leaves them unset).
- Item 67: Postgres catch-up at most 0.2 s after `switchover.sh` returns. Patroni-visible catch-up 10.0 s, both times, which is one `loop_wait` of member-data refresh.
- The wallet Deployments have 1 replica each.
- On `r-20261108T110908Z-8b20`, no non-ack falls outside the window.
- Rehearsal `r-20261115T082812Z-1c6f`: every verdict PASS. 121 transfer 503s, 0 read failures, window 110.961..134.041 s, never sent 0. Issued at t_s 120.204 s.

**Why the gate tests are committed now, unlike P4-S6's `db-reset.sh` tests:** the user asked for it in the review. The gate's tests depend only on files in the repository (a fake `kubectl` and generated scenario data), so they can be rerun by anyone. The `loadgen-run.sh` verdict tests stay in evidence, because they read git-ignored run data under `docs/evidence/runs/`.

**Proposals, not done:**
- refuse a run unless the db-reset CronJob has `suspend: true`;
- the rows verdict checks `transactions == transfer_rows`;
- `switchover.sh` prints the monotonic time of the issue.

**Tag:** waiting for the user. Either a new tag (for example `p4-s7-b-review`) or moving `p4-s7-b-scripts`.

## 2026-11-15 · P4-S7 · Phase C

**Before Phase C:**
- At the user's request I pushed `main` (`58e0e68..9272f9e`, then `9272f9e..8cb2962`) and the tags `p4-s7-a-colours`, `p4-s7-b-scripts` and `p4-s7-b-review`.
- The user chose a new tag, `p4-s7-b-review` on `8cb2962`, for the review work. `p4-s7-b-scripts` stays on `9272f9e`. `p4-s7-b.md` Section 8.7 still shows the choice as open.
- The user backed up `docs/evidence/` to Windows (twice), approved the cluster delete (done after the review items: `kind delete cluster --name fyp`) and restarted WSL.

**Clock after the WSL restart (finding 1 of `p4-s7-b.md`), accepted and recorded (user's decision, 15 Nov 2026):**
- `kind get clusters`: none. No kind node containers.
- Clock source `tsc` (`tsc: Detected 3792.808 MHz processor`). Available: `hyperv_clocksource_tsc_page`, `hyperv_clocksource_msr`, `acpi_pm`. Evidence: `c0-clock-after-restart.txt`.
- 300 s drift check (`c0-drift-300s.txt`): wall minus monotonic grew 23.759 s over 300 s monotonic, a slope of 7.96%. Ten forward steps of 2.2 to 2.6 s, one every 30 s. Between steps the wall clock keeps exact pace with the monotonic clock.
- The restart did not change it (before: about 7.1 to 7.8%).
- **Decision:** Phase C goes ahead on this clock. Every monotonic duration in Phase C (switchover and gate times, the run's schedule, lag, the 120 s switchover delay, the 10 s window margins, the last-60-s window) reads about 8% short of wall time. That assumes the Windows clock that TimeSync follows is right, which was not checked against an outside reference.
- The verdicts' pass/fail rules do not depend on absolute time, except the window margins and the last-60-s window, which are about 8% shorter in real time.
- Earlier runs (5 to 14 Nov) drifted 0.1 to 0.9 s per run.

**Commits:** `b701d01` (notes start, clock recorded) and the Phase C report commit. Details are in `docs/checkpoints/p4-s7-c.md`.

**Deliberate cluster commands:**
- `bootstrap-local.sh` from no cluster at `b701d01` (exit check 8), and again for exit check 16.
- `loadgen-run.sh steady 600` and `loadgen-run.sh switchover 300`, each running `db-reset.sh` first and the second running `switchover.sh` (`patroni-0` -> `patroni-1`).
- `pre-run-gate.sh` after the switchover run.
- Port-forwards to Grafana and Prometheus.
- Everything else was read-only.

**Results (kind timings, not measurements). Exit checks 8 to 16 pass:**
- **8, rebuild:** exit 0 in 212 s, every release at revision 1, 13/13 targets up, 0 restarts.
- **9, colours:** panels 3, 4, 6 and 12 draw their mappings on a fresh install (user's screenshot).
- **10, steady run `r-20261115T115001Z-4e53`:** 30000 rows at 50.0/s, share 0.7034, lag p50/p99/max 1.051/2.379/7.592 ms, every request acked. `routing-check.sh steady 600` PASS. 21101 transactions = 21101 acked transfers. Money conserved, pods unchanged.
- **11, switchover run `r-20261115T122000Z-6eb1`:** 114 transfer 503s from 121.401 to 124.441 s, 0 read failures, every verdict PASS. 10417 transactions = acked transfers, 10416 notifications.
- **12:** issued at t_s 120.237 s; reads 0 non-acks against transfers 114.
- **13:** gate PASS in 1.0 s after the run; about 306.9 s since `switchover.sh` returned, an upper bound only.
- **14:** Grafana shows the leader change and the dip and recovery.
- **15:** wallet UI freeze and banner, as stated by the user, with after-run screenshots.
- **16:** a second bootstrap changed nothing (34 pods, 6 releases identical).

**Findings:**
- No clock steps in either acceptance run (offset change 0.37 s and 0.27 s), after 7.96% drift at 09:00Z.
- Panel 5 shows negative replay lag inside the switchover run window (flagged, as the user asked).
- N1 dropped one notification (D187).

**Tag:** `p4-s7-acceptance`, once the user confirms.

## 2026-11-19 · P5-S1 · Phase A

**Context pass (`docs/checkpoints/p5-s1-context.md`, commit `5a395d0`):**
- HEAD was `61878b6`, clean; `main` and `p4-s7-acceptance` (tag object `5b4d615`) are on origin.
- `infra/terraform/` was empty and untracked. `.gitignore` had no Terraform patterns.
- Tools: Terraform 1.15.7, aws-cli 2.35.15, kubectl 1.36.2, Helm 4.2.2, jq 1.7, shellcheck 0.9.0, kubeconform 0.7.0, docker 29.1.3. `docker buildx` is missing, so `pin-image.sh` cannot run (step 2's concern).
- Only the AWS profile `default` (the personal account) exists; no `fyp-lab`.
- No script or chart names a zone value; every chart leaves `storageClassName` empty; no StorageClass object exists in the repository.
- Scripts read Patroni (8008) and HAProxy (8404) through the API server's pod proxy.
- All nine pinned image indexes list `linux/arm64`.
- New finding: `patroni-statefulset.yaml:30` hashes `files/patroni.yml`, which does not exist, so the config checksum never changes. Not fixed (D83, charts are out of scope).

**Note on P4-S7:** the last P4-S7 entry above ends with "**Tag:** `p4-s7-acceptance`, once the user confirms." The tag exists and is on origin (tag object `5b4d615` on `61878b6`). The old entry is left as it was.

**Brief:** `docs/briefs/CC_Brief_P5_S1_Terraform.md` (`6a99aca`), with Section 8 corrections 1 to 10 after the conflict list of 19 Nov 2026.

**Phase A work (no AWS):**
- Commits `0f7da70` to `6a2b4d2`, one per section 4.1 to 4.11. One local amend: the first `eks-leftovers.sh` commit had a shellcheck directive inside a `case` branch; fixed before the next commit.
- `hashicorp/aws` 6.73.0 (`~> 6.73`), Terraform 1.15.7. Both roots validate with 0 warnings. No argument name in Section 4 differs from the provider.
- Library tests: 9/9 scenarios, with the shell starting on the personal profile and an access key set. Every script stops at `lab_guard` (exit 3) on the committed placeholders.
- busybox 1.37.0, index `sha256:a7dbc319...`, lists linux/arm64/v8; amd64 variant checked with `busybox --list` (has `httpd`); arm64 present in the index.
- Additions beyond the brief (Section 7 of `p5-s1-a.md`): the library unsets `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and `AWS_SESSION_TOKEN`; `confirm` reads only `/dev/tty`, so apply and destroy must run in the user's terminal; `eks-down.sh` deletes `p5-smoke` before waiting for the PVs and stops if PVs remain; `eks-smoke.sh` judges clean-up as check 7.
- Exit checks 1 to 5 pass. Report: `docs/checkpoints/p5-s1-a.md`.

**Tag:** `p5-s1-a-code` on the Phase A report commit.

## 2026-11-19 · P5-S1 · Phase B

**Exit check 6, settings (`302095a`):**
- Step 0 values from the user: lab account `548075865520`; cluster role `c232792a5860119l17240511t1w548075-LabEksClusterRole-wcWZeBSne6NJ`; node role `c232792a5860119l17240511t1w548075865-LabEksNodeRole-4cMN9YOtBAXm` (the two prefixes differ; copied exactly).
- Read-only checks with `fyp-lab` (`b-c6-account-zones.txt`, `b-c6-roles-addons.txt`): caller account `548075865520`. Zones us-east-1a/b/c = use1-az4, use1-az6, use1-az1; us-east-1e = use1-az3, left out. `m6g.large` offered in use1-az6, az4, az5, az2, az1, so all three are covered. `m6g.large` kept (the user's dry run allowed it; `m6g.xlarge` was refused by an explicit deny in `Pvoclabs2`).
- `iam get-role` resolves both roles. Cluster role: trust `eks.amazonaws.com` (`sts:AssumeRole`, `sts:TagSession`); attached `AmazonEKSClusterPolicy`, `AmazonEKSNetworkingPolicy`, `AmazonEKSComputePolicy`, `AmazonEKSBlockStoragePolicy`, `AmazonEKSLoadBalancingPolicy`; no inline policies. Node role: trust `ec2.amazonaws.com` (`sts:AssumeRole`); attached `AmazonEKS_CNI_Policy`, `AmazonEC2ContainerRegistryReadOnly`, `AmazonEKSWorkerNodePolicy`; no inline policies.
- VPC CNI: covered by `AmazonEKS_CNI_Policy` on the node role. EBS volume creation and attachment: **not covered** by the node role. The EBS CSI controller uses the node role (no IRSA, 4.6 item 6), so as committed, PVCs would stay Pending. Hold point: storage is open until the user sends "storage: EBS as briefed" or correction 13.
- EKS 1.36: `STANDARD_SUPPORT`, end of standard support 2 Aug 2027. Add-on default versions for 1.36 (`defaultVersion: true`, exactly one each): vpc-cni `v1.22.4-eksbuild.14` (newest is `v1.23.3-eksbuild.1`, not the default), kube-proxy `v1.36.0-eksbuild.65`, coredns `v1.14.7-eksbuild.35`, aws-ebs-csi-driver `v1.68.0-eksbuild.1` (the default is also the newest).
- Library test scenario 9 tested the committed placeholders; it now runs `lab_guard` on the filled settings and expects a pass. 9/9.

**Exit check 7, guards:**
- Provider guard (`b-c7-provider-guard.txt`): the state bucket does not exist yet (`head-bucket` 404), so `init` against the real backend could not run. The check ran in a temporary copy of `infra/terraform/network` (identical `.tf` files) with a `backend_override.tf` selecting the local backend: `terraform plan -var-file=lab.tfvars.json -var aws_profile=default` failed with `Error: AWS account ID not allowed: <personal-account-id>` at `provider "aws"`, exit 1, no state written. The copy was deleted.
- Expired token: not testable live: no earlier credentials in `fyp-lab` (correction 5). Covered by library scenario 6.
- `eks-leftovers.sh` run from a shell with `AWS_PROFILE=default` and `AWS_REGION=ap-southeast-1` (`b-c7-leftovers.txt`): `AWS: account 548075865520, profile fyp-lab, region us-east-1`; every count 0; `LEFTOVERS: NONE`.
- Correction 12 does not exist: the brief's Section 8 holds corrections 1 to 10 (one brief commit, `6a99aca`).

**Correction 13, storage on local-path (D220):**
- Why: the lab node role cannot create or attach EBS volumes, and attaching `AmazonEBSCSIDriverPolicy` was refused (AccessDenied on `iam:AttachRolePolicy`). Volumes now live on each node's root gp3 volume through rancher local-path-provisioner. Correction 13 is in the brief's Section 8 word for word.
- `aws-ebs-csi-driver` is gone from `lab.tfvars.json`, the test fixtures and the cluster root's add-ons. `addon_versions` is validated to hold exactly vpc-cni, kube-proxy and coredns (both roots).
- Launch template: root volume `/dev/xvda`, 40 GiB gp3, `delete_on_termination = true`. The device name was read with `aws ec2 describe-images` on `ami-07b95eb1fb13fdf89` (`amazon-eks-node-al2023-arm64-standard-1.36-v20261112`, RootDeviceName `/dev/xvda`, default 20 GiB gp3), which is also the SSM recommended image for 1.36 arm64 (`c13-ami.txt`). Hop limit 2 kept; storage no longer needs it.
- `infra/manifests/local-path-storage.yaml` replaces `storageclass-gp3.yaml`: upstream `deploy/local-path-storage.yaml` at v0.0.37 (file sha256 `9781b39c...`) with three edits: provisioner image `docker.io/rancher/local-path-provisioner@sha256:e757967a5ec338f6a9b371c5a9688bedaa8c3578ea3dd4db329ea0084be0a86f` (index lists linux/amd64 and linux/arm64), helper image the pinned busybox 1.37.0, `local-path` marked default. Namespace `local-path-storage` kept.
- Applied in `eks-up.sh` step 6 only (where `storageclass-gp3.yaml` was), now followed by a rollout wait for the provisioner.
- kind today (read-only, private kubeconfig; a kind cluster `fyp` exists again): StorageClass `standard`, provisioner `rancher.io/local-path`, default, WaitForFirstConsumer, Delete; image `docker.io/kindest/local-path-provisioner:v20260820-69b56db7` (`c13-kind-storageclass.txt`).
- `eks-down.sh` records each PV's node and path instead of an EBS volume ID, and still waits for the PVs to go. `eks-leftovers.sh` is unchanged.
- `eks-smoke.sh`: check 2 now checks local-path, the PV's hostname affinity against the pod's node, and the node's zone; new check 7 (persistence: delete and recreate the first zone's pod, `index.html` unchanged; the pod writes the file only if it is missing); new check 8 (exactly one default class, others recorded); check 6 records CoreDNS and local-path-provisioner; clean-up is check 9, without `describe-volumes`.
- Checks (`c13-checks.txt`): fmt clean; both roots valid, 0 warnings; shellcheck clean; library tests 9/9 (scenario 3 now uses coredns); kubeconform 15 resources valid (local-path manifest plus rendered smoke templates). The pod command run twice in busybox on one directory served the same file.

**Review of `88a06fc` and corrections 11 to 14:**
- The chat accepted `88a06fc` as built. Node replacement losing local-path data is accepted under D220 (the cluster is per session, the data is rebuilt each session).
- Brief Section 8 now holds 11 and 12 under "19 Nov 2026, after Stop 1", and 13 and 14 under "19 Nov 2026, Phase B storage" (13's text unchanged, moved under the new heading).
- Correction 12, `eks-down.sh`: PVs left after the 5-minute wait no longer stop the script. They are listed with node and host path, written to `orphan-volumes-<utc>.txt`, and `confirm "Destroy the cluster anyway? Data on these volumes is deleted with the nodes."` decides; no destroys nothing. The later `p5-smoke` namespace wait no longer ends the script on a timeout.
- Correction 14 item 2, `eks-up.sh`: `cluster_plan_checks` reads `terraform show -json` of the saved cluster plan. When the cluster already exists, every `aws_eks_node_group` or `aws_launch_template.node` the plan updates or deletes is listed under "WARNING: node replacement deletes local-path data on that node (D220)" before the apply confirm. Tested on three made-up plans (new cluster: no warning; existing cluster with a node group and the launch template updated: warning naming both; repair enabled: stops).
- Item 3: `node_repair_config { enabled = false }` is now explicit on every node group (provider 6.73.0: an optional block, `enabled` optional, so unset left it to EKS). `eks-up.sh` prints each group's value from the plan and stops if any is enabled. The real cluster root cannot plan before the network root is applied, so the value was read from a plan of a scratch copy (local backend, `terraform_remote_state` overridden to a fake network state, real provider with `fyp-lab`, read-only): all five groups `enabled: false`; plan 13 to add; root volume `/dev/xvda` 40 GiB gp3; add-ons coredns `v1.14.7-eksbuild.35`, kube-proxy `v1.36.0-eksbuild.65`, vpc-cni `v1.22.4-eksbuild.14` (`c14-node-repair-plan.txt`).
- Item 4, `eks-smoke.sh`: new check 9, storage on the tainted instruments node (`eks-smoke/instruments-pvc-pod.yaml`: PVC with no class, pod with the instruments toleration and nodeSelector, Ready within 5 min, PV hostname affinity on the instruments node). Clean-up is now check 10 and waits for four PVs.
- Item 5, exit check 7 against the real S3 backend (`b-c7-provider-guard-s3.txt`): `init` (network root, `tf_init`) succeeded; `plan -var aws_profile=default` failed with `Error: AWS account ID not allowed: <personal-account-id>`, exit 1, "Releasing state lock". The bucket was empty before; after, it holds one version of `network/terraform.tfstate.tflock` (08:57:51Z) and a delete marker on it (08:57:55Z): use_lockfile wrote the lock and removed it. No state object was written.
- Re-read 08:58Z: `m6g.large` offered in use1-az6, az2, az1, az4, az5 (all three chosen zones). Default add-on versions for 1.36 unchanged.
- Static checks (`c14-checks.txt`): fmt clean, both roots valid with 0 warnings, shellcheck clean, library tests 9/9, kubeconform 17 resources valid.

**Exit checks 9 to 12, first live cycle (19 Nov 2026):**
- 9: `eks-up.sh` applied network and cluster (13 added); 5 Ready arm64 nodes (kubelet v1.36.5), roles, zones and taints as D216; `local-path` the only default class (EKS also creates `gp2`, `kubernetes.io/aws-ebs`, not default). Cold start: apply-to-Ready 907.2 s, plan-to-Ready 957.1 s (WSL monotonic). AWS-anchored: NAT gateway CreateTime 09:25:06Z to Ready 09:42:23Z (WSL wall, about 1.5 s behind AWS's Date header) is about 1041 s; cluster createdAt 09:26:54Z to Ready about 930 s. The monotonic clock lost about 134 s (about 13%) during the build; a 60 s check at 09:46Z showed no drift, so the loss was intermittent; cause not established.
- 10: `plan -detailed-exitcode` exits 0 in both roots (`b-c10-no-drift.txt`).
- 12: EKS 1.36 platform eks.19; endpoints private and public (0.0.0.0/0); authentication API; cluster SG `sg-0192134718249c3f0`; all groups release 1.36.5-20261112, `ami-07b95eb1fb13fdf89`, launch template v1, node repair false; hop limit 2, tokens required; root volumes 40 GiB gp3 `/dev/xvda`; add-ons at the pinned versions, ACTIVE; CoreDNS on db-b and db-c, provisioner on db-a (`b-c12-cluster-facts.txt`).
- 11, first run (`smoke-20261119T095042Z.txt`): SMOKE: FAIL on check 4's two untolerated pods only. Both stayed Pending and the tolerated pods ran on their nodes, but the Kubernetes 1.36 event reads "2 node(s) had untolerated taint(s), 3 node(s) didn't match Pod's node affinity/selector" without naming the taint, and the check required `fyp.io/role` in the text. Every other check passed (persistence, instruments storage and clean-up included). User chose to fix and rerun on the same cluster.
- Fix: check 4 now passes on Pending after 60 s, "untolerated taint" in the event, and the selector-matching node carrying `fyp.io/role=<role>:NoSchedule` (read from the node). Tested read-only on the live cluster: workload and instruments true; db and an unknown role false.
- `kubectl apply` printed `E1119 ... context deadline exceeded (Client.Timeout ...)` once in `eks-up.sh` and once in `eks-smoke.sh`; every object was created both times. Likely the client-side schema fetch; harmless, recorded.
- 11, rerun (`smoke-20261119T100717Z.txt`): SMOKE: PASS, all ten checks; check 4 refused both untolerated pods with `fyp.io/role=<role>:NoSchedule` on the matching node. No `E1119` this time.

**Exit check 13, down (19 Nov 2026):**
- The user ran `eks-down.sh` (`b-c13-down.txt`). No Helm releases, no PVs (`down-pvs-20261119T114226Z.txt` empty). Cluster root: 13 destroyed; apply 558.4 s, cluster not found from 11:54:20Z (+559.8 s, WSL monotonic; `destroy.txt`). Network root kept. `eks-leftovers.sh` at 11:54:37Z: every count 0, `LEFTOVERS: NONE`.
- A later read-only `eks-leftovers.sh` by Claude was refused (explicit deny in `voc-cancel-cred`): the lab session had ended. The user's run above is the record.
- Lab budget after the down run: USD 0 of 50 on the lab page (19 Nov 2026). The page lags; re-read at the start of Phase C.

## 2026-11-20 · P5-S1 · Phase B, correction 15

**Item 1, cold start on the wall clock:**
- Cycle 1's cold start is 1037 s: NAT gateway CreateTime 09:25:06Z (AWS) to 5 Ready nodes at 09:42:23Z (WSL wall clock). Stop 2 and correction 15 said about 1041 s; that was an arithmetic slip. Monotonic 907.2 s apply-to-Ready and 957.1 s plan-to-Ready are secondary: the monotonic clock lost about 130 s, most likely while the WSL VM was paused.
- `lib/aws-lab.sh`: `wall_s` (`date -u +%s.%N`) and `wsecs`. `eks-up.sh` stamps both clocks at plan start, apply start and Ready; prints wall clock first, monotonic second, then the NAT gateway CreateTime-to-Ready cross-check; `cold-start.txt` lines carry `*_wall_s`, `*_mono_s` and `nat_created_to_ready_s`; `aws-times-up-*.txt` also holds the NAT gateway CreateTime. `eks-down.sh` stamps both clocks at destroy start, apply end and cluster gone; `destroy.txt` carries both.
- The cycle 1 lines of `cold-start.txt` and `destroy.txt` were rewritten in the new format, wall-clock fields `unrecorded`.

**Item 2, session-ended guard:**
- Which call refused: on 19 Nov at 12:06:59Z (not 11:54Z; the user's run at 11:54:37Z passed), `sts get-caller-identity` succeeded and the first later call, `eks list-clusters`, was refused by an explicit deny in `voc-cancel-cred` (`c-session-ended.txt`).
- `lab_guard` now probes `aws eks list-clusters --max-results 1` after the account check. `eks list-clusters` rather than `ec2 describe-regions` because it is the call proven refused in that state; every script that runs lab_guard needs EKS read access anyway. A `voc-cancel-cred` deny from sts or the probe dies with "Learner Lab session has ended: start the lab and paste fresh credentials into fyp-lab". Any other probe failure dies with the first lines of the error, the session name in assumed-role ARNs replaced by `<session>`. lab_guard now makes two read-only calls on success.
- fake `aws` answers `eks list-clusters` (empty list, or `probe.err`/`probe.rc`). New scenarios 10 (sts passes, probe denied by voc-cancel-cred) and 11 (sts itself denied); scenarios 4 and 9 now expect 2 calls. 11/11 pass. shellcheck clean. Live lab_guard on 20 Nov: passes.

**Item 3, operating rules:**
- Start `eks-down.sh` with at least 25 minutes left on the session timer (the cycle 1 destroy took about 9.5 minutes of Terraform plus the leftovers wait).
- If a session ends during an apply or destroy: start the lab, paste fresh credentials into `fyp-lab`, then before anything else check the state bucket for a leftover `.tflock` object (`aws s3api list-object-versions --bucket fyp-tfstate-548075865520 --prefix <root>/terraform.tfstate.tflock`) and tell the user. The user decides on `terraform force-unlock` and reruns `eks-down.sh`.

**Item 4, Phase C start:**
- `eks-leftovers.sh` at 07:42:14Z passed: LEFTOVERS: NONE. The credentials in `fyp-lab` were not the stale ones: `~/.aws/credentials` had been modified at 07:41:51Z. The refusal could not be repeated; the 19 Nov refusal is the record. Correction 5's "not testable live" is replaced by it.

**Item 5:** lab budget after session 1: USD 1.50 of 50, as read 20 Nov (about 15:50 MYT); meter may lag. The USD 0 above was the 19 Nov reading, before the meter caught up. Tag `p5-s1-b-first-cycle` moved from `81121d7` to the correction 15 commit (never pushed).

## 2026-11-20 · P5-S1 · Phase C

- Cycle 2: the user ran `eks-up.sh`; it applied the cluster root (state saved 08:23:23Z) and died at the storage step: `kubectl apply` failed to download the OpenAPI schema for client-side validation (client timeout), so nothing of `local-path-storage.yaml` was created and the cold-start step was never reached (`c-c14-eks-up-1.txt`). The same client timeout had printed harmless `E1119` lines in cycle 1.
- Second `eks-up.sh`: no changes in either root, only the session-timer prompt; finished the storage step (`c-c15-eks-up-2.txt`). By design it wrote no cold-start line, so cycle 2 has none.
- `eks-smoke.sh` (run by Claude with approval, nothing else between up and down): SMOKE: PASS, 10/10 (`smoke-20261120T083313Z.txt`). CoreDNS on db-a and db-c, provisioner on db-b.
- `eks-down.sh`: 13 destroyed; apply 484.6 s on both clocks, cluster gone +486.1 s on both clocks, 08:51:24Z; LEFTOVERS: NONE at 08:51:41Z (`c-c14-down.txt`).
- Node AMI release moved to `1.36.5-20261119` (cycle 1: `1.36.5-20261112`). Cluster creation to the first add-on 836 s (cycle 1: 609 s).
- Exit check 14 FAIL (eks-up needed a second run), 15 PASS on behaviour, 16 has no cycle 2 cold start. Fix options for the storage step (not made): `--validate=false` on the statically validated manifest, a retry, or both. Stop 3 report `docs/checkpoints/p5-s1-c.md`.

**Fix after Stop 3, before cycle 3 (20 Nov 2026):**
- Sandbox check on kind (kubectl v1.36.2, `--dry-run=server`, nothing changed): `kubectl apply --validate=false -v=6` on a new Namespace sent GET (404) and POST, no schema request. On an existing Namespace it sent GET, `GET /openapi/v3`, `GET /openapi/v3/api/v1`, PATCH: client-side apply fetches the schema to build the patch even with validation off. `kubectl apply --server-side --validate=false` sent only PATCH requests in every case (new, existing, the local-path manifest), no `/openapi` request.
- Decision (user): server-side apply. `lib/aws-lab.sh` `eks_apply`: `kubectl apply --server-side --field-manager=fyp-eks --force-conflicts --validate=false`, up to 3 attempts 10 s apart, each attempt logged; input read once into a temp file so a retry from a pipe resends the same text. Used by `eks-up.sh`'s storage step and every apply in `eks-smoke.sh` (9 calls). No manifest uses `generateName`. kubeconform -strict stays the validation. Tested with a fake `kubectl` (success at attempt 3; failure after 3 attempts returns non-zero).
- `--force-conflicts` is for the step 1 EKS manifests only, where every object is ours (field manager `fyp-eks`). Never copy it to kind or to shared objects: on kind the local-path objects belong to another manager and the server-side dry run reported conflicts.
- The server-side choice rests on the kind dry runs only; cycle 3 is its first live test.
- `eks-up.sh` writes the cold-start record (wall clock, monotonic, NAT gateway cross-check) as soon as 5 nodes are Ready, before the storage step, so a later failure cannot lose it. A later failure still ends the script non-zero.
- For step 2 (no code now): `bootstrap-eks.sh` may hit the same schema download through helm. Check how helm validates (install against upgrade of an existing release, and whether it fetches OpenAPI) before the step 2 brief names a flag (Q7).

**Cycle 3 (20 Nov 2026):**
- `eks-up.sh` (user): 13 added; cold start 979.7 s wall clock, 979.0 s monotonic, NAT CreateTime to Ready 968.6 s; storage server-side on attempt 1; no `E1120`. Second `eks-up.sh`: no changes, only the session-timer prompt; 9 existing objects re-applied server-side, no conflict.
- `eks-smoke.sh` (Claude, approved): SMOKE: PASS 10/10, 13 server-side applies all on attempt 1 (`smoke-20261120T095207Z.txt`). Placement as cycle 2.
- `eks-down.sh` (user): 13 destroyed; apply 520.5 s wall clock, 520.0 s monotonic; cluster gone 10:06:41Z; LEFTOVERS: NONE at 10:07:03Z.
- Wall clock against monotonic: within 0.7 s on every cycle 2 and 3 span (OQ55).
- Cycle 2 cold start reconstructed from CloudTrail `CreateNatGateway` 08:05:08Z (read-only lookup-events) and local bounds on Ready: 1095 to 1143 s, about 1110 s; labelled reconstructed.
- Exit checks 14 to 16 pass in cycle 3. Stop 3 report `p5-s1-c.md` section 9.

**Stop 3 accepted; step 1 closes (20 Nov 2026):**
- Lab budget after cycle 3: placeholder in `p5-s1-c.md` 9.8; the user reads it from the AWS console on 21 Nov.
- Carried to step 2 (no code now): `eks_apply` in `lib/aws-lab.sh` needs a trap so its temporary file is removed on exit (today an interrupt or `set -e` exit inside the loop leaves it in `$TMPDIR`).
- OQ55: wall and monotonic clocks agreed within 0.7 s on every span in cycles 2 and 3; cycle 1's loss is treated as a one-off VM pause.

## 2026-11-21 · P5-S2 · Phase A

Brief: `docs/briefs/CC_Brief_P5_S2_Stack.md`, Section 8 corrections 1 to 11 (21 Nov, after the conflict list).

**Context pass summary** (`docs/checkpoints/p5-s2-context.md`, commits `4875b24`, `b98ddb7`):
- `bootstrap-local.sh` installs six releases with `-f values-local.yaml` only; no `--wait`, `--atomic` or `--disable-openapi-validation`; it always overwrites `KUBECONFIG`. Its path makes five client-side `kubectl apply` calls, the call type that timed out in step 1 cycle 2.
- Helm 4.2.2 applies server-side with `fieldValidation=Strict`; `install` and `upgrade` download `/openapi/v3` (about 2.3 MB); `--disable-openapi-validation` removes that and nothing else (Section S).
- Of 42 kubectl combinations in the scripts, only `apply -f`, `create -f` and `replace -f` download the schema (1,601,784 B cold). `--validate=false` stops it for `create`, `replace` and a new-object `apply`; for an existing object only `apply --server-side --validate=false` (s04) avoids it (Section T).
- A later values file cannot remove a map key with `null`, so `values-local.yaml` cannot sit under an EKS file (F.3).
- etcd and Patroni have no placement keys; every other chart object takes `placement.*` from values (C). `dbReset.replicas` must be 2 (E). `standard` exists only on kind; EKS's default class is `local-path`.
- `t_s` is `loadgen-0`'s monotonic clock; `switchover.sh` uses host clocks; step 7's issue-time conversion relied on kind's shared kernel (I).
- Run path: a hanging status poll or one failed `kubectl cp` can lose the copy-out (U.b). The two Ingress templates have no off switch (U.a).

**4.1, `eks_apply` (`lib/aws-lab.sh`):**
- Comment rewritten to Section T's measurements (s03, s04, v03, v04) and D226's scope: `--validate=false` removes the download for a new object; on an existing object only `--server-side --validate=false` together request no `/openapi/` path.
- Trap mechanism: the function body is a subshell, `eks_apply() ( ... )`, with its own `EXIT` trap that removes the temporary file, and `INT`/`TERM` traps that `exit 130`/`143` so the `EXIT` trap runs on a signal too. Why: a trap set in a subshell never touches the caller's traps, so `eks-up.sh:43` and `eks-down.sh:52` keep theirs without the library having to save and restore them; and a `set -e` exit or a signal inside the body still leaves through the subshell's `EXIT`. The function sets no variable the callers read, so the subshell changes nothing for them. Input reads now `exit 1` explicitly, because `set -e` is off when a function is called on the left of `||`.
- Test `infra/scripts/tests/aws-lab/eks-apply.sh` (fake `kubectl` and fake `sleep` in `tests/aws-lab/fake-kubectl/`, private `TMPDIR` per case): success, retry then success, three failures, stdin, missing input file, caller `die` after the call, SIGINT to the process group during the `sleep 10`. 7/7 pass; each leaves 0 files and the caller's `EXIT` trap runs. The same test against the `ad7db94` library fails `missing-file` and `interrupt` (1 file left each), so the test detects the leak (`docs/evidence/p5-s2/a-4.1-eks-apply-tests.txt`). `run.sh` 11/11 still pass; shellcheck clean.

**4.2, the secret scripts (D225):**
- `create-secrets.sh`, `create-grafana-secret.sh`, `create-wallet-secrets.sh` each read the context once (`CONTEXT=...`, printed as before) and branch on `FYP_TARGET`. `eks`: source `lib/aws-lab.sh`, refuse unless the context starts `arn:aws:eks:`, namespace through `eks_apply`; `create-wallet-secrets.sh` also adds `--validate=false` to `create -f` and `replace -f`. Any other value (or none): refuse an `arn:aws:eks:` context, then exactly today's calls (correction 4). A refusal prints "Nothing written" after the one `config current-context` call.
- `create-grafana-secret.sh` did not read the context before; it now prints it like the other two, which adds the one `config current-context` call that correction 3 allows.
- Test `infra/scripts/tests/secret-scripts/run.sh` (fake `kubectl` with a store of Secrets, fake `mktemp` with deterministic names, scripts run in a scratch repository so paths match): unset mode, three stores (empty, complete, differ) per script against the `ad7db94` copy: create-secrets and create-wallet-secrets byte-identical, create-grafana-secret identical plus one leading `config current-context`; eks mode: every `apply` is `--server-side ... --validate=false`, every `create -f`/`replace -f` has `--validate=false`; 9 refusal cases. All pass (`docs/evidence/p5-s2/a-4.2-secret-scripts-tests.txt`).
- `kubeconform -strict` (schema 1.36.0) on the five `namespace-*.yaml`: 5/5 valid (`a-4.2-kubeconform-namespaces.txt`).

**4.3, `values-eks.yaml` (D223, P1, P2):** five standalone files, used with each chart's `values.yaml` only. Keys `values-local.yaml` sets, and what each EKS file does with them:

| Chart | Carried with the same value | Replaced | Dropped (kind-specific, F.2 K) |
|---|---|---|---|
| data-layer | `etcd.image.digest`, `patroni.image.tag`, `patroni.image.digest` | - | `etcd.storage.storageClassName: standard` |
| db-routing | `haproxy.image.digest`, `pgbouncer.image.digest` | `placement` -> `fyp.io/role: workload` + toleration | control-plane `placement` |
| observability | `prometheus.image.digest`, `grafana.image.digest`, `grafana.anonymousViewer: true` (P2, K in F.2 but set by 4.3 item 4) | `placement` -> `instruments` | `prometheus.storage.storageClassName: standard`, control-plane `placement` |
| wallet | `services.image.digest`, `dbReset.replicas: 2` | `placement` -> `workload` | control-plane `placement` |
| loadgen | `loadgen.image.digest` | `placement` -> `instruments` | `storage.storageClassName: standard`, control-plane `placement` |

- `values-local.yaml` sets no image repository, so the repositories come from each `values.yaml`, the same for both files. No `resources` and no `storageClassName` are set; every template omits `storageClassName` when it is `""` (`{{- with ... }}`), so the claims take the default class (`local-path` on EKS). data-layer has no placement key (D216); no chart file other than the new `values-eks.yaml` changed (D83).

**4.4, `check-eks-values.sh` (D223):** renders each chart with `values-local.yaml` and with `values-eks.yaml` (release and namespace as the bootstrap), compares the image sets of every container and init container in every pod template (hooks included), and in the EKS render checks placement per pod template, the absence of `node-role.kubernetes.io/control-plane` and of any `storageClassName`. Exit 0, 5/5 charts PASS, 13 containers (`a-c3-check-eks-values.txt`). Negative control on a scratch copy (changed loadgen digest, a `storageClassName: standard`, a wrong toleration value): all three caught, exit 1 (`a-c3-check-eks-values-negative.txt`). kubeconform -strict on the five EKS renders: 32/32 valid (`a-c1-kubeconform-eks-renders.txt`).

**4.5, `bootstrap-eks.sh` and `lib/helm-release.sh` (D176, D222):**
- `lib/helm-release.sh`: `release_state` and `needs_install` copied from `bootstrap-local.sh:57-83`, with the one `die` written out so the library needs no caller function. Against the original with a fake `helm` (absent, deployed, failed, pending-install, unreachable): same output and exit code in all five (`a-4.5-helm-release-lib.txt`). `bootstrap-local.sh` unchanged.
- `bootstrap-eks.sh`: the 14 steps of 4.5 item 2 in order. Each header shows elapsed wall and monotonic time since the start, and the previous step's own time; the whole output (headers included) is teed to `docs/evidence/p5-s2/bootstrap-<utc>.txt`, the `check-eks-values.sh` output to `check-eks-values-<utc>.txt`. Five `helm install` calls, each with `--disable-openapi-validation`, none with `upgrade`; `wallet` and `loadgen` `--timeout 10m`, their rollouts 600 s. The Patroni wait counts leaders and streaming members with `jq` on `/cluster` instead of `grep -o` (same rule: 1 leader, 2 streaming). It `cd`s to the repository root because `gate-snapshot.sh` writes under `docs/evidence` relative to the working directory. Node record from `kubectl get nodes -o json`, `kubectl describe nodes` (the "Allocated resources" block), `kubectl get pods -A -o wide` and `kubectl version -o json`; `describe` and `version` are checked in the sandbox (correction 5) before Phase B.

**4.6, `eks-run.sh` (P3):** checks the script name against the nine allowed names before anything else (a refused name or no argument exits 2 with no AWS call; checked with `bootstrap-local.sh` and with no argument), then `lib/aws-lab.sh`, `lab_guard`, `use_eks_kubeconfig`, the `arn:aws:eks:` context check, exports `FYP_TARGET=eks` and `EV_TAG=p5s2`, `cd`s to the repository root (the scripts write `docs/evidence` relative paths) and `exec`s the script. Not run with an allowed name in Phase A: that needs the lab and an EKS kubeconfig.

**Note on `fyp` (21 Nov 2026):** at 16:12 MYT a read-only look through a private kubeconfig found `fyp` with no releases, no project namespaces and no PVCs (nodes aged 15 d). Claude stopped and reported. The user then said "fyp is back up"; at the next look `helm list -A` showed the six releases of 20 Nov 17:15 to 17:18 (+08), every pod Running with 1 restart. Nothing was installed or changed by Claude.

**4.7 and 4.8, `switchover.sh` and `loadgen-run.sh` (item 84, D224):** one commit for both sections, because both change `loadgen-run.sh` and the hunks interleave (the brief asks one commit per section; recorded as a deviation).
- Clock command (correction 5, read-only exec into `fyp`'s `patroni-0`): GNU coreutils `date` 9.7, `date +%s%N` works (Debian 13, `/bin/sh` is dash); `python3` is `/opt/patroni/bin/python3` but not needed (`a-4.7-patroni-clock-command.txt`).
- `switchover.sh`: `/cluster` lines print `lag`, `receive_lag`, `replay_lag` with `-` for a missing field (`//` in jq replaces only null/false, so a 0 stays 0). Prints `exec_pod=`, `exec_node=` before the issue. The exec runs `sh -c` in the runner's Patroni container: `cluster_wall_ns_before=$(date +%s%N)`, `patronictl switchover --leader "$1" --candidate "$2" --force`, `cluster_wall_ns_after=...`, exit with patronictl's code; leader and candidate are passed as arguments, not spliced into the script. The host lines are kept; `host_wall_ns_issue=` (host wall clock in ns at the issue) is added for the cross-check. The output is captured and printed after patronictl returns (cluster lines plain, the rest prefixed `patronictl:`). The closing label says "host timings are operational, not measurements". `--dry-run` on `fyp` (read-only): three lag fields, leader `-`.
- `loadgen-run.sh`:
  - `.spec.suspend` of `wallet/db-reset` read before the reset; anything but `true` is a `die`; `db_reset_suspend` in meta.
  - Rows verdict renamed "transfer rows match acknowledgements": before `transfer_rows` = 0, after within [acked, acked + maybe]; `transactions` printed, not judged.
  - `EV_TAG="${EV_TAG:-p4s7}"` (lower-case letters and digits only); `environment` = `eks` when `FYP_TARGET=eks`, else `kind`.
  - Meta: `kubernetes_server_version` (`kubectl version -o json`); `nodes` for `loadgen`, `patroni_leader` (from `/cluster`) and the four services: node, role, zone, instance type, kubelet, OS image, node image, and every `eks.amazonaws.com/` label. Node image = an `eks.amazonaws.com/` label with `image` in its key if there is one, else `no eks.amazonaws.com image label; osImage ...`; instance type on kind = `kind node (no instance-type label)`. Phase B checks which EKS labels exist.
  - Status poll: `timeout 20 kubectl -n experiment exec loadgen-0 -- loadgen status` (correction 10).
  - Copy-out: `kubectl cp --retries=3` (the flag exists in v1.36.2: "number of retries to complete a copy operation from a container"), then `wc -l` of `acks.jsonl` in the pod (exec under `timeout 20`) against the copy. On failure: the partial copy is moved to `<dest>.partial-<utc>`, the manual command is printed, no verdicts, exit 1.
  - Issue time (switchover runs, after the copy-out): `${EV}.issue-time.txt` with `issue_t_s` and `return_t_s` from the cluster clock through the start anchors, the cross-check (largest |offset - start offset| of rows sent within 1 s of the issue, flagged above 5 ms, not judged), the host issue time (cross-check only) and cluster minus host in ms.
  - "kind timings" text replaced by "host timings are operational, not measurements".
- Check on step 7 data (`a-4.7-issue-time-step7-check.txt`): the issue-time code on run `r-20261115T122000Z-6eb1`, with the step 7 host wall times standing in for the cluster clock, gives `issue_t_s` 120.367 s, and the cross-check flags 130.0 ms: loadgen-0's wall-minus-monotonic offset had drifted by then (the report gives 266 ms over the run, the 15 Nov WSL clock). So the start-anchor conversion carries the drift since the start. Under rule 8, an extra line prints the alternative, the issue time converted with the offset measured near the issue (median of the rows within 1 s): 120.237 s. The brief's figure stays `issue_t_s`; the choice goes to Stop 1.
- 4.8 item 6 (`a-4.8-step7-verdict-tests.txt`): the step 7 verdict code at `ad7db94` and now, on the four step 7 runs: same names and results except the renamed rows verdict, which passes on all four (`transfer_rows` = `transactions` there). The first steady run's "services served requests" is false with both (its service files predate the ready column).

**4.9, `node-clock-check.sh`:** one probe pod per node in `experiment`, label `app.kubernetes.io/name=node-clock-check` (correction 7), created with `kubectl run --override-type=strategic --overrides` (Section T c37 verb; no `-i`, no `--rm`): `spec.nodeName`, busybox by the `eks-smoke.sh:47` digest, `hostPath /` read-only at `/host`, `privileged` (chroot), `hostNetwork` (so `chronyc` can fall back to UDP 127.0.0.1:323 if its Unix socket is not usable through the read-only mount; untested until Phase B), command `chroot /host chronyc tracking`. The override container keeps the pod's name: strategic merge matches containers by name, so another name would add a second container (checked with `--dry-run=client -o json`: one container, no request sent). All pods are started, then each is polled with `get` (120 s overall), its log read with `logs`; then `delete -l ... --wait=true` and a wait until `get pods -l` is empty. Summary per node: name, role, zone, reference ID, signed system-time offset (+ = node fast), RMS offset, leap status. Kind (FYP_TARGET not eks): "chronyc: not available on <node>" when the log says chroot/chronyc was not found, exit 0. EKS: any node without a parsed result fails. Full output teed to `docs/evidence/p5-s2/clock-<label>-<utc>.txt`. It refuses to start if probe pods are left from an earlier run, and refuses an EKS context without FYP_TARGET=eks (and the reverse).

**4.10, `prom-export.sh`:** `<label> <start-utc> <end-utc>` (label a lower-case path under `docs/evidence`, refuses an existing `series/` folder). Free local port from a bound-and-released socket; `kubectl -n monitoring port-forward pod/prometheus-0 PORT:9090 --address 127.0.0.1` in the background, ready when `/-/ready` answers 200 (30 s), killed and reaped by the `EXIT` trap (and `INT`/`TERM` exit through it). Queries every panel target `expr` of `failover-overview.json` (11 panels, nested rows walked) plus raw `patroni_xlog_location`, `patroni_xlog_replayed_location`, `patroni_replica`, `query_range` step 5 s, with python `urllib` (no curl dependency). One JSON per query and `index.tsv` (file, panel, refId, title, expression, status, series, points); prints series per query, a warning for none, and panel 5's negative point count. Exit 1 only if a query fails. Smoke run on `fyp` (read-only, last 10 min, stack idle): 14 queries, 0 failed, panel 8 no series (no traffic), panel 5 negative points 1; no port-forward left (`docs/evidence/p5-s2/a-prom-export-smoke/`).

**4.2 test fix (exit check 1):** the full rerun at `3ec2c19` failed 1 of 27 cases. In create-wallet-secrets.sh with store=differ, the two log lines of the pipeline `create ... --dry-run=client -o yaml | label --local -f -` came out in the other order: both fake processes append to the log at once. It was a harness race, not a script difference. The fake `label --local` now logs only after reading all its input, so the order is the pipeline order on every run: 5 runs in a row, ALL PASS.

**Exit checks 2 to 5 and Stop 1 (21 Nov 2026):**
- Sandbox `p5s2-sandbox`: 12 cases (`describe node(s)`, `version -o json`, `cp --retries=3`, `exec ... wc -l`, the node-clock-check commands, `get nodes -o json`, `get pods -A -o wide`), 0 `/openapi/` requests; deleted, `~/.kube/config` untouched.
- Kind regression on `fyp`, items 1 to 6 all pass: secret scripts change no resourceVersion; `steady 60` (`r-20261121T162315Z-81a3`) and the `switchover 300` rehearsal (`r-20261121T162641Z-daec`) pass every verdict; node-clock-check gives 4 "not available" lines, 0 pods left; prom-export gives 14 queries with series, panel 5 37 negative points.
- D224: cluster minus host 148 ms (below 0.5 s). Ground truth from clockwatch (same kernel clocks on kind): the start-anchor `issue_t_s` is +496 ms off, because WSL's wall clock stepped +0.496 s between the start and the issue (15 steps, +2.637 s over 420 s, the 15 Nov pattern). The near-issue-offset alternative is exact. The choice goes to the user (p5-s2-a.md section 4).
- Stop 1 report `docs/checkpoints/p5-s2-a.md`; tag `p5-s2-a-code`.

**Stop 1 accepted; correction 12 (21 Nov 2026):**
- The user accepted Stop 1 and the three deviations (shared 4.7/4.8 commit, `tests/secret-scripts/`, the fake kubectl fix in `becbfdf`). The user pushes `main` and `p5-s2-a-code`.
- Correction 12 (option 2): `loadgen-run.sh` section "6. issue time on t_s" now places each stamp (cluster before, cluster after, host) through loadgen-0's offset near it: the median of `sent_at - sent_mono_ns` over rows with a non-null `sent_at` whose `sent_at` is within 1 s of the stamp, or 5 s if fewer than 10 rows (said in the output). "Within 1 s" is measured on the wall clock (`sent_at` against the stamp), so it does not depend on the conversion it feeds. Each figure is printed with the window, row count and the offsets' spread, then `<name>_start_anchor` as the cross-check with "start anchor minus near offset" in ms (flagged above 5 ms, not judged). `cluster minus host` is now computed from the two near-offset figures.
- Test `infra/scripts/tests/issue-time/run.sh`: extracts that block from `loadgen-run.sh` and runs it on the kind rehearsal (`r-20261121T162641Z-daec`, git-ignored evidence): `issue_t_s` 120.497 s, expected 120.497 s, +0.000 ms (tolerance 1 ms), PASS; the start anchor gives 120.993 s (+496.0 ms). Widening check on a copy with every 20th row: 25 rows within 5 s, same 120.497 s (`a-c12-issue-time-test.txt`). shellcheck clean.

## 2026-11-21 · P5-S2 · Phase B

**Exit check 6 (user ran `eks-up.sh`, exit 0):** cold start 902.0 s wall, 893.1 s monotonic, NAT gateway CreateTime to Ready 888.3 s (`cold-start.txt` line 2026-11-21T17:00:14Z; plan to Ready 924.6 s wall). Five Ready m6g.large arm64 nodes, kubelet v1.36.5-eks-9adbfea; db in us-east-1a, 1b, 1c; instruments and workload in us-east-1a, tainted `fyp.io/role=<role>:NoSchedule`, db untainted (D216). `local-path` the only default class (gp2 also present, not default); storage applied on the first attempt (user). AMI release `1.36.5-20261119` on all five node groups, `AL2023_ARM_64_STANDARD` (`b-c6-up.txt`). This is step 1's confirming cycle (D210).

**Correction 13, the EKS guards:** read-only check: `bootstrap-eks.sh:76`, `eks-run.sh:35`, the three secret scripts and `node-clock-check.sh:74-76` all keyed on an `arn:aws:eks:` context name, and `eks-up.sh:143` names the context `fyp-eks`, so every guard would have refused the real cluster (and the secret scripts would have treated it as kind). Now each decides by the current context's cluster server URL (`*.eks.amazonaws.com`): `lib/aws-lab.sh` gains `EKS_SERVER_RE`, `kube_server` and `require_eks_context` (used by `bootstrap-eks.sh` and `eks-run.sh`); the secret scripts and `node-clock-check.sh` carry the same regex inline (the secret scripts must not source the AWS library on kind). The secret-script test now gives each target a context name and a server: unset-mode logs equal `ad7db94` plus the `config view` line (grafana: plus both config lines); EKS mode as before; 12 refusals including an `arn:aws:eks:` name on a kind server under `FYP_TARGET=eks`. ALL PASS (`b-c13-secret-scripts-tests.txt`). Decisions against the live `fyp-eks` and `kind-fyp` kubeconfigs: `b-c13-guards.txt`.

**`prom-export.sh`, retry on a dropped port-forward (user instruction for item 5, 21 Nov):** the user's own port-forward from 01:22 (+08) hit a stream timeout on this link. The python part now owns the port-forward (`Forward` class: free port, `/-/ready` wait, terminate in `finally`; SIGTERM raised as an exception so the `finally` runs). A query that fails with a connection error, a timeout or an unreadable body restarts the forward and retries that query, at most 3 times, each retry printed as `RETRY n/3 for <file>: <error>; port-forward alive|exited`; an HTTP error from Prometheus is an answer, not retried. `index.tsv` and the summary record the number of forward starts and retries. Kind tests (`b-prom-export-retry-test.txt`): normal, 1 start, 0 retries, 14/14; the test killed the `kubectl` process right after its ready line: `RETRY 1/3 for panel10-A-database-errors.json: RemoteDisconnected(...)`, 2 starts, 14/14, exit 0, no port-forward left. A kill before readiness ends the script with exit 1 ("did not become ready"), as intended.

**Item 2, first attempt (aborted):** `eks-run.sh loadgen-run.sh steady 600` started 17:31:20Z; reset PASS, gate PASS after 5.2 s, run `r-20261121T173343Z-d50b` started 17:33:43Z; the driver was stopped by the user at about 17:35Z (the background task was killed when the user revised the instructions). The run continued in `loadgen-0` to 17:43:43Z, as designed; no verdicts. The user chose to wait for its end rather than stop it. Metadata from this attempt: `environment eks`, server `v1.36.5-eks-91f89a9`, `node_image ami-07a6267da22636833` from the node label `eks.amazonaws.com/nodegroup-image` (the labels also carry `capacityType`, `sourceLaunchTemplateId`, `sourceLaunchTemplateVersion`). The cold-start line holds no AMI field.

**Copy-out failure and correction 14 (21 Nov 2026, 17:43 to 18:00Z):**
- Run `r-20261121T173343Z-d50b` (the aborted steady attempt) completed in the pod: manifest `end_reason completed`, 30000 of 30000 slots fired and written, transfer 21101 ack, balance_read 8899 ack, no other outcome, max in flight 6. Only the driver had stopped.
- `kubectl cp --retries=3` of its folder failed 4 of 4 (`i/o timeout`, `close 1006 unexpected EOF`; at most 990 KB of 12,024,486 B). Exec streams returned 160 KB of 200 KB and 430 KB of 1 MB, cut at about 17 to 18 s; a 256 KiB chunk gzipped to 40.6 KB took 6 to 11 s. From WSL: 25,000,000 B from speed.cloudflare.com in 1.03 s; `kubectl get --raw /openapi/v3/api/v1` from the EKS endpoint 1,591,581 B in 8.16 s. So the WSL path is fast, plain GETs to EKS work, and exec/cp streams to EKS are slow and cut.
- Correction 14 built: chunked gzip fetch in `loadgen-run.sh`, `--finish EV_PREFIX`, `routing-check.sh steady-finish FILE` (the `steady` end read factored into `steady_end`, shared by both). Fetch test on `d50b` into a scratch folder (`b-c14-fetch-test.txt`): acks.jsonl 12,024,486 B (1,844,504 gzipped, 57 chunks) and manifest.json 14,288 B, sha256 match the pod, 30000 lines both sides, 79.5 s, 0 retries. `steady-finish`'s parsing checked on the run's `steady.txt` (pod haproxy-5c7859df8b-p72sr, start 17:33:45Z, 600 s, six start rows, six wretr rows). shellcheck clean.

**Correction 15 (user, 21 Nov, 02:01 +08; lab ends about 03:50, eks-down.sh by 03:25):** `prom-export.sh` falls back to plain GETs through the pod proxy after two port-forward failures before the first answer; `PROM_EXPORT_VIA=proxy` forces it. Kind tests (`b-c15-prom-export-proxy-test.txt`): forced pod proxy 14/14, port-forward 14/14, the `data` of all 14 answers identical between the two paths. The user accepted d50b as D133 test 1 with step 7's exit check 5 (host clockwatch) NOT JUDGED, and correction 14 including the `routing-check.sh` change.

**Exit check 12, D133 test 1 = run `r-20261121T173343Z-d50b` (finished with `--finish`, 18:03 to 18:08Z):**
- First `--finish` (18:03Z): fetch verified (57 chunks, 73.8 s, 0 retries), `steady-finish` RESULT: PASS, db-after, services-after and the post snapshot taken, then exit 127 at step 7: `service_pods` was defined inside the step 2 block that `--finish` skips. Fixed (function moved above the block) and `--finish` now reuses an existing run folder only if every file matches the pod's size and sha256.
- Second `--finish` (18:06Z), exit 0: both files "already copied", sha256 match; `steady-finish` RESULT: PASS (same HAProxy pod, lastchg covering the time since 17:33:45Z, chkdown and wretr unchanged, 0 log lines); database after: accounts 1000, balance sum 10000000.0000, transactions 21101, transfer rows 21101, notifications 21101; requests account 0->42202, transaction 0->21101, query 0->8899, notification 0->21101; services' pods unchanged.
- Verdicts: exit check 1 PASS (30000 rows, share 0.7034, rate 50.001/s, lag p99 1.941 ms, max 10.451 ms, in flight max 6, PoolTimeout 0); 3 PASS; 4 PASS (steady-finish); 5 NOT JUDGED (host clockwatch stopped with the driver; loadgen-0's own clock: offset change -0.0 ms, largest jump 0.016 ms); step 7 services served, money conserved, transfer rows match: PASS. Every request acknowledged.
- In `--finish` the line "6. run ended at <time>" gives the time the status was read, not the run's end (manifest `ended_at` 17:43:43.91Z).

**Exit check 13, D133 test 2 = run `r-20261121T181040Z-0e96` (`eks-run.sh loadgen-run.sh switchover 300`, 18:08:07 to 18:18Z), exit 0:**
- suspend true, reset PASS (`db-reset-20261121t180825z`), gate PASS after 8.4 s; run start 18:10:40.31Z, end 18:15:40.42Z.
- Switchover `patroni-1` -> `patroni-0`, runner `patroni-2` on `ip-10-40-46-48` (db-c, us-east-1c); patronictl returned +5.679 s and complete +8.269 s after the host issue (host monotonic, operational). After: timeline 2, `patroni-2` lag/receive_lag/replay_lag 472 at the after read.
- `${EV}.issue-time.txt`: `issue_t_s` 129.266 s, `return_t_s` 132.005 s (loadgen-0 offset near the stamp, 100 rows, spread 0.001 ms); start-anchor cross-check -0.0 ms (on EKS the two agree, unlike kind). Host cross-check `host_issue_t_s` 126.075 s; cluster minus host 3190.5 ms: the host stamp is taken before `kubectl exec` starts, plus the WSL wall clock's own error (clockwatch saw 25 steps over the run). Host only, not a measurement.
- Outage, transfers: 107 non-acks, all HTTP 503 `UPSTREAM_UNAVAILABLE`; first non-ack 130.101 s, last 133.102 s, first ack after 133.121 s; longest gap between acks 3.04 s (130.081 to 133.121 s). Balance reads: 0 non-acks, longest gap 0.58 s. First non-ack 0.835 s after `issue_t_s`. One sample, untuned Patroni settings, not the baseline.
- Verdicts: exit check 2, 3, 5 PASS (clockwatch present; loadgen-0 offset change -0.0 ms, largest jump 0.164 ms); step 7: services served, money conserved, transfer rows 10424 = acked, failures explained (window 120.101..143.102 s, 0 outside), recovered (3000 rows in the last 60 s, 0 non-ack): PASS. The report's "exit check 1" FAIL applies to steady runs only (the script says so). Copy-out: 929,349 B gzipped, 38.7 s, 0 retries.

**Exit check 16, exports (`eks-run.sh prom-export.sh`):** steady window 17:31:00Z..17:46:00Z and switchover window 18:08:00Z..18:18:00Z, both by port-forward, 1 start, 0 retries, 14/14 queries with series (`docs/evidence/p5-s2/steady/series/`, `.../switchover/series/`). Panel 5 negative points: steady 120, switchover 27 (item 83's second data point). Both run folders are in `docs/evidence/runs/`.

**Exit check 15, clocks after the runs (`clock-post-runs-20261121T182051Z.txt`):** all five nodes report, leap Normal, Amazon Time Sync. D224 error bound, runner node (db-c) plus instruments node: before the runs |+0.668| + |+0.314| = 0.982 us; after |+0.361| + |0.000| = 0.361 us.

**Exit check 14:** Grafana port-forward on 127.0.0.1:3001 (restarting loop), dashboard `fyp-failover-overview`, window 18:10:30Z..18:16:00Z (02:10:30..02:16:00 +08:00), for the user's screenshots.

**Exit checks 14 and 17, Stop 2 (21 Nov 2026):**
- Exit check 14: the user's Grafana screenshot ("Last 1 hour", both runs) saved from the chat as `docs/evidence/p5-s2/c14-grafana-overview-last-hour.png`; role change `patroni-1` -> `patroni-0` at about 02:12:50 +08; failed requests: transaction 503 = 107, account 503 = 214 (the exported panel 9 series agrees).
- Exit check 17 (user ran `eks-down.sh`): 13 destroyed, apply 488.0 s wall clock (474.8 s monotonic), cluster gone 18:38:49Z (+490.9 s); LEFTOVERS: NONE at 18:39:07Z (user) and 18:40:16Z (Claude, `eks-leftovers.sh`). The Grafana port-forward loop was ended (no kubectl port-forward left).
- Stop 2 report `docs/checkpoints/p5-s2-b.md`; lab budget to be read on 22 Nov; tag `p5-s2-stack` waits for the user.

**Stop 2 confirmed (22 Nov 2026), changes before the tag:**
- Exit check 14: PASS with a caveat. One screenshot over the last hour, covering both runs (`c14-grafana-overview-last-hour.png`); switchover-window screenshots of panel 4 and the `Services during a run` row are retaken in step 3's first EKS session.
- AMI: the run metadata's `node_image` comes from the label `eks.amazonaws.com/nodegroup-image` = `ami-07a6267da22636833` (meta.json of d50b and 0e96, every recorded node). The bootstrap node record file has that label for all five nodes; only its terminal summary (`bootstrap-eks.sh:229`, grep `nodegroup=`) omitted it. No label holds the release version (`1.36.5-20261119`). For step 3: `eks-up.sh` records each node group's `releaseVersion` from `describe-nodegroup` (read-only) with the cold start.
- Issue time: 129.266 s, 9.27 s after the scheduled 120 s. Host log: switchover.sh began 120.016 s (host monotonic) after `loadgen start` returned; its pre-reads took 3.52 s (18:12:42.963 to 18:12:46.484 host wall); the remaining 5.73 s is the start command's return trip plus the patronictl exec setup (that exec took 5.68 s on the host against 2.74 s between the container's stamps, about 2.9 s of exec overhead). No verdict changes; step 3's crash timing relies on the measured issue time.
- Lab budget: USD 2.10 of 50, read on the lab page at 02:43 on 22 Nov (+08); the meter lags, so this session may not be fully counted yet.
- Register IDs: the brief's D222 to D226 keep their numbers; P1 to P4 are D227 to D230; correction 14 (chunked copy-out and `--finish`, with d50b accepted as D133 test 1) is D231.
- Tag `p5-s2-stack` on this commit. The user pushes `main` and the p5-s2 tags; step 3 starts with a new context pass in the next chat.

## 2026-11-23 · P5-S3 · Phase A

**Context pass (`docs/checkpoints/p5-s3-context.md`, commits `5ec2434` and `c38955a`), summary:**
- Pod-kill with `gracePeriod: 0` is a forced delete: SIGTERM, Patroni deletes its leader key, a replica leads about 1.7 s later at C0 and C3 alike, so `ttl` plays no part (F1, F4). Container-kill (SIGKILL) restarts the same container in about 1 s; it finds its own name in the key and promotes itself, no failover (F2, F5).
- Only a stall that outlives the lease exercises `ttl`. A freeze then thaw lost one acknowledged write in `pg_rewind` (F3). Freeze-then-kill, never thawed, from `chaos-daemon` on the leader's node (PID 1 and cgroup found by container ID through `/proc/*/cgroup`): lease expiry 19.98 to 21.09 s (C3) and 30.41 s (C0) after the last keepalive, new leader 2.1 s later, old member back through `pg_rewind`, 0 acknowledged writes lost in four cases (V.1).
- A network partition made the old leader demote itself at +10 to +12 s and `pg_rewind` discarded every write it acknowledged meanwhile (85 and 100, V.2): moved to phase 7.
- Chaos Mesh 2.8.8 (chart sha256 `35f3cade...3676bdf`), images pinned as `v2.8.8@sha256:...` through `image.tag`; certificates regenerated on every render (install once, never upgrade); `--create-namespace` brings back the 1.6 MB schema download; every PodChaos is refused until a controller pod serves the webhook.
- A fresh `data-layer` bootstraps with `ttl`, `loop_wait`, `retry_timeout` absent (Patroni defaults 30/10/10); `patronictl edit-config --force` applies live, the lease TTL follows.
- `loadgen` accepts only scenarios `steady` and `switchover`; `acks.jsonl` has no committing-member field; row ids are reused across a failover, so matching is by `request_id`.
- Docker: Docker Desktop is the only engine since 22 Nov (addendum); `fyp` is Docker Desktop's, kind-fyp server `https://127.0.0.1:37191`.

**Brief:** `docs/briefs/CC_Brief_P5_S3_Tuning.md`, saved with Section 10 (corrections 1 to 15) as the user gave it. Phase A runs without the user present (correction 15).

**Code (commits `2e6726b` to `2ef07a4`):**
- 4.1 `eks-up.sh`: `describe-nodegroup` now asks for `releaseVersion` and `amiType`; the awk prints `-` for a `None` or missing field. Offline test `tests/eks-up/run.sh` (both set, release missing, trailing field absent): ALL PASS.
- 4.2 `patroni-config.sh C0..C3`: refuses a set breaking `ttl >= 20`, `loop_wait >= 1`, `retry_timeout >= 3`, `loop_wait + 2*retry_timeout <= ttl`; run check per correction 3; applies with `patronictl edit-config --force -q`; polls REST `/config` on 3 members, the etcd config key and the leader lease TTL every 2 s for up to 40 s.
- 4.3 Chaos Mesh: `values-local.yaml`, `values-eks.yaml`, `namespace-chaos-mesh.yaml`, `chaos-mesh-install.sh` (sha256 every time, render check incl. the daemon's label and container name, namespace first, install once, rollout, no-op PodChaos webhook check, record with `DIGESTS: MATCH`); `--render-only local|eks`. Cache path in `.gitignore`.
- 4.4 `freeze-kill.sh`: `--check`, `--run`, `--result`, `--drill` (correction 6), `--kill-frozen`. The in-container script is POSIX sh passed through `sh -c` with itself as `$1`, so `--run` starts `setsid nohup sh -c "$script" ... </dev/null >/tmp/fyp-fk-<label>.out 2>&1 &` without copying anything into the pod. The only `cgroup.freeze` write is `echo 1 >`. Offline tests `tests/freeze-kill/run.sh` (fake kubectl for the laptop side; the in-container script under dash against a fake /proc and cgroup tree with a real `sleep` as the target): ALL PASS. Fix `9a99f2f`: `--result` needs only the node (it runs while the killed container restarts).
- 4.5/4.6 `loadgen-run.sh crash`: scenario switchover, meta `script_mode`, `loadgen_scenario`, `fault_mode`, `patroni_config` (from REST `/config`, all modes; crash refuses without `ttl`); freeze at +120 s, `--delay ttl+10`, `--result` every 5 s; `${EV}.fault.txt`; fault times through `lib/issue_time.py` (correction 1); `${EV}.patroni/` (history json and table, `/cluster`, logs from freeze - 60 s, old leader `--previous` and current); promotion and rejoin times on `t_s`; `lib/fault_timing.py` (envelope, MTTR, disruption window, cross-check, estimate, gaps, non-acks); crash verdicts. `tests/issue-time/run.sh` now runs the module: daec 120.497 s PASS, 0e96 output byte-identical PASS. `tests/fault-timing/run.sh` (cases a, b, c, invalid, unconfirmed, disruption window): ALL PASS. `tests/step7-verdicts/run.sh` (correction 2): the four step 2 runs reproduce every recorded step 7 line exactly; P4-S7 runs by name and verdict, one known difference printed (4d95, files predate the ready column); SKIP path checked.
- 4.7 `STABLE` for steady runs (leader and timeline from the pre and post snapshots' `/cluster`); on the recorded runs it gives PASS for every steady run and FAIL for every switchover. `candidate-summary.sh`.
- 4.8 `FYP_EV_STEP` in `lib/aws-lab.sh` (default `p5-s3`; `EV_DIR_NAME`, `EV_TAG`), exported by `eks-run.sh` and `bootstrap-eks.sh`; `eks-run.sh` allows the three new scripts; `bootstrap-eks.sh` steps 12 (Chaos Mesh) and 13 (`--check` and `--drill` on a streaming replica), 16 steps; `node-clock-check.sh` folder from `EV_DIR_NAME`; the stale copy-out comment (L.11) and the `p5s2` comments updated.

**Exit checks 1 to 3 (sandbox `p5s3-sandbox`, Docker Desktop, 23 Nov 00:55 to 01:08Z):** all pass; details and outputs in `docs/checkpoints/p5-s3-a.md`. Points worth keeping:
- The first install hit the brief's 300 s rollout timeout: the daemon image pull on one worker took 5 min 10 s (35 s on the others), and the controller waited behind it on that node. The second run installed nothing and passed. Proposal in Stop 1: 600 s.
- With the controller scaled to 0 the webhook check fails after 3 attempts (`failed calling webhook "mpodchaos.kb.io"`), so `WEBHOOK: OK` proves the path.
- `--run` on the leader with C3 and delay 30: the start exec returned and no kubectl process remained; the detached issuer froze (confirmed 3.5 ms after the write), `patroni-0` was promoted at 01:05:37.58 (history), the kill came at 01:05:45.28, exit_code=0, `pg_rewind` and rejoin by 01:05:50, no `frozen 1` left. `/cluster` showed the frozen member as leader `running` until its key expired. The kill came 31.54 s after the confirmed stamp on the node's wall clock for a 30 s monotonic sleep: a WSL wall step (kind timing, D59).
- `patronictl history -f json` works on Patroni 4.1.5: `[{"TL", "LSN", "Reason", "Timestamp", "New Leader"}]`, Timestamp ISO 8601 with microseconds and `+00:00`. Patroni log lines start `2026-11-23 01:05:50,047 INFO:` (UTC, ms). `loadgen-run.sh`'s promotion and rejoin parser gave the right values on that history and log.
- Correction 7: no wallet column named for a request id or idempotency key, but `transactions.id` (uuid, no default) is the client's `request_id`: the load generator sends it as the transfer body's `"id"` (`run.py:179-182`). On `fyp`, whose database still holds run daec: 10413 transfer rows = 10413 acked request_ids, 0 missing, 0 extra.

**Stop 1 reviewed (user, 23 Nov 2026), corrections 16 to 21:**
- 16: the reading of corrections 12 to 14 stands. 17: both Chaos Mesh rollout waits 600 s (`1ed6fe7`). 20: bootstrap budget 10 min; two candidates about 149 min; the 165-minute rule stands; C0 stays in the EKS session.
- 18: with `FYP_TARGET=eks` the crash verdict "envelope" is judged: `ENVELOPE:` anything but OK is a FAIL (INVALID and NONE as the correction says; NOT COMPUTED and UNCHECKED too, the safer reading), the run exits non-zero and is not one of the candidate's three. On kind it is printed only.
- 19, rows by id (`d76c724`): first confirmed (item 6) that every recorded run starts from `transactions=0` (all kinds) after its reset, kind and EKS alike, and that Postgres prints a uuid as lower-case 8-4-4-4-12, the same form as the load generator's `str(uuid.uuid4())` (the daec check of Stop 1 matched all 10413 strings exactly). `lib/row_identity.py`: one digest exec (count, md5 of `string_agg(lower(id::text), E'\n' ORDER BY id)`; uuid order is the text order of the lower-case form), the same over the acked transfers' request_ids; on a difference a keyset fetch (`id > last ORDER BY id LIMIT 2000`, timeout 20, 3 attempts) into `${EV}.row-ids/`, acked-but-missing (data loss) and present-but-never-acked listed, FAIL on either a missing id or an extra id that is not a transfer the run sent and saw end without an ack. Verdict line `step 7 check, rows by id` in every mode, `data_loss=` in it, and `data_loss = n` appended to a crash run's envelope (and its JSON). Tests `tests/row-identity/run.sh` (equal, missing, committed-not-acked, never sent, foreign id, chunks 3/3/2 and 3/3/0): ALL PASS. Read-only on `fyp` against run daec: digests equal on the first exec (10413 ids, md5 `d0a8b951...`); with run 81a3's acks instead, the fetch ran in 6 chunks and failed as it should (`c19-row-identity-fyp-daec.txt`).
- 21: Phase B approved in advance, unattended (correction 15's rule).

## 2026-11-23 · P5-S3 · Phase B

Kind rehearsal on `fyp`, unattended (corrections 15 and 21), 11:08 to 11:30Z, every check PASS; report `docs/checkpoints/p5-s3-b.md`. Kind timings, not measurements (D59).
- Before: Docker rule (Docker Desktop proxy PID 1851, unchanged), `kubectl --context kind-fyp get pods -A`: the full stack Running (`b-stack-before.txt`).
- 4: Chaos Mesh installed in about 1 min (`RENDER: OK`, `WEBHOOK: OK`, `DIGESTS: MATCH`); `--check` and `--drill` on `patroni-0`: PASS, streaming again after 17.5 s, restartCount 3 to 4.
- 5: steady 60 (run a870), bootstrapped settings (no `ttl` in the DCS): every verdict PASS, `STABLE: PASS` (patroni-1, TL5), `ROWS BY ID: PASS` (2131).
- 6: switchover 300 (run 88aa): every verdict PASS, 70 transfer 503s, longest ack gap 1.84 s, `ROWS BY ID: PASS` (10461); issue-time file of step 2's form.
- 7: C3, crash 300 (run 0b32): every crash verdict PASS; promotion of patroni-2 7.389 s before the kill; envelope 23.720 s, MTTR 21.715 s, disruption window 23.723 s, cross-check 0.000 s, estimate 22.1 to 23.1 s; 867 transfer 503s; `ROWS BY ID: PASS` (9664), data loss 0.
- 8: `candidate-summary.sh C3 2026-11-23T11:21:53Z`: one change explained 22.991 s after the freeze, `SPURIOUS: 0`. 9: `fyp` back on C0 (lease TTL 30 s), all members streaming on TL7.

**Stop 2 confirmed (user, 23 Nov 2026):** tag `p5-s3-a-code` (annotated) on `dcea94a`; the user pushes `main` and the tag. For Stop 3, explain run 0b32's 25 balance-read 503s and do the same for the EKS crash runs. Read-only on `fyp` (`b-reads-explanation.txt`, `b-reads-haproxy-checks.txt`):
- They are the Query Service's D185 refusals (`wallet_query_refused_total`, route q2: 0 at 11:24:30Z, 25 at 11:25:30Z), not a freeze effect. During the freeze reads kept being acknowledged (hot-standby replicas; the frozen leader was never in `patroni_replicas`).
- They fell between patroni-2's promotion (t_s 143.55) and HAProxy marking `patroni_replicas/patroni-2` DOWN on its second failed `/replica` check (145.18, "1 sessions active", closed by `shutdown-sessions`): the read session sat on the replica that was promoted.
- In switchover 88aa the promoted candidate went DOWN in `patroni_replicas` with "0 sessions active", hence no read failures.
- So read failures depend on where PgBouncer's one read session sits at the promotion, in a crash or a switchover alike. Whether that placement is systematic is open: the step 2 switchovers left no HAProxy log.
- For Phase C, per EKS crash run (read-only): the read non-acks against the promotion, HAProxy's timestamped `patroni_replicas` checks (`logs --since-time`), `wallet_query_refused_total` from Prometheus, and the read backend's sessions per server (`scur` in the stats CSV) once mid-run before the freeze.

## 2026-11-24 · P5-S3 · after c1

Session 1 (23 Nov) aborted at bootstrap step 10; record `docs/checkpoints/p5-s3-c1.md`. Brief Section 10 gains corrections 32 to 37 (24 Nov, after c1).
- Register IDs: OQ64 (the wallet `db-init` hook rendered on its own, applied through `eks_apply` and waited for, then `helm install wallet --no-hooks --disable-openapi-validation`; commit `84a5f97`) is accepted as D246 (correction 32). This repository keeps no separate decision log; register IDs are recorded here, as D227 to D231 were.
- `wallet` is never upgraded on EKS (D176, D246). The release records the `db-init` hook, so `helm upgrade wallet` would run it as a `pre-upgrade` hook, and Helm 4.2.2 builds every hook with schema validation forced on (`pkg/action/hooks.go:84`), which brings back the OpenAPI schema download that failed on 23 Nov. An upgrade made on purpose passes `--no-hooks` and runs `db-init` the way `bootstrap-eks.sh` step 10 does: render the hook with `--show-only templates/db-init-job.yaml`, apply it through `eks_apply`, wait for the Job to complete.

**Corrections 33 to 37 (24 Nov 2026), unattended; report `docs/checkpoints/p5-s3-c2.md`:**
- Correction 34 written and tested offline:
  - copy-out in byte ranges: 32 KiB halving to 4 KiB after a chunk over 10 s or a failed try; 15 s per exec; 5 tries; `COPY_WORKERS` 1 to 8;
  - keyset 500 halving to 100 ids, 15 s, in `loadgen-run.sh`'s `rows_by_id` over the unchanged `lib/row_identity.py`;
  - Patroni logs `timeout 90` with sizes;
  - `link-probe.sh`; bootstrap step 16/17; the step 1 timed-out line.
  
  All 11 suites pass. **Not committed:** correction 35's rehearsal failed on `worst` (35.7).
- Rehearsal in kind sandbox `p5s3-link` behind `tests/link-sim/linksim.py` (client, simulator, `kubectl proxy`, API server):
  - `21nov`: old and new pass, about 18 KB/s effective.
  - `slow`: old fails, new passes at about 2.0 KB/s (2.7 KB/s with 6 workers).
  - `worst`: both fail. The new code fails because every exec's pod GET (6.2 KB) is paced at R, so a 4 KiB chunk needs 16.7 s against the 15 s timeout. With plain GETs unpaced (diagnostic) the new code passes `worst`.
- Through `kubectl proxy`, a kubectl 1.36 websocket exec whose output backlogs is closed about 10.35 s after it starts (`close 1006`); SPDY is not. The closer is unverified (kubectl's own timers ruled out).
- The probe's stream rates were within 0 to 5% of the settings. Its copy-out estimate was 24% to 67% low, because it leaves out per-exec setup.
- Docker rule passed at start, before creating and before deleting the sandbox; `fyp` not touched; kind-fyp server `https://127.0.0.1:37191` throughout.

**Corrections 38 and 39 (24 Nov 2026, Part A, offline):**
- 38.1: the c2 code was committed as it stood (`cd88702`), with correction 39 on top. The `worst` failure belongs to correction 35's simulator spec, which throttled plain GETs per connection, against 21 Nov's 195 KB/s GET; `tests/link-sim/README.md` records this.
- 38.5: the keyset fetch stays in `loadgen-run.sh` (`rows_by_id`, which imports `lib/row_identity.py` unchanged and replaces its `fetch_ids`). A later step may move it into the library.
- 38.6: D246 stays on the "Register IDs" line above.
- 38.9: C0 starts only if at least 90 + (E - 3) min remain when C3's block ends. The 165-minute check before `eks-up.sh` stays at 165.
- 39.1: copy-out and keyset halve only on a failed try; a slow success keeps its size and is counted. Tests: copy-out `slow`, `slow-all`, `floor` (by cuts); keyset `slow`, `floor` (by failures).
- 39.3: `COPY_EXEC_SPDY=1` sets `KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false` on every copy-out and keyset exec; the default stays websockets, and each prints its protocol. `link-probe.sh` runs its 1-stream and 4-stream sets over both protocols, with each stream's end reason.
- 39.2 and 39.4: `link-probe.sh` prints `COPY-OUT ESTIMATE (with setup)` and `RECOMMEND: COPY_WORKERS=` and `COPY_EXEC_SPDY=` lines. New suite `tests/link-probe/` (fake kubectl, and `estimate()` cut out of the script).
- 39.2, recomputed from c2's probe files (`docs/evidence/p5-s3/c2-link/c2-estimate-with-setup.txt`); minutes per candidate:

  | Profile | Old estimate | With setup, W=4 | With setup, recommended W | Measured, 4 workers |
  |---|---|---|---|---|
  | 21nov | 3.2 | 4.1 | 3.2 (W=6) | 4.3 |
  | slow | 12.8 | 26.1 | 17.4 (W=6) | 38.7 (6 workers: 28.8), under the old rule that shrank 8 KiB chunks to 4 KiB |
  | worst | 25.6 | 79.9 (no size fits 12 s) | 53.3 (W=6) | failed |
  | worst-diag | 25.6 | 39.3 | 26.2 (W=6) | 33.7 |

  With W=4 the setup estimate is within 5% (21nov) and 17% high (worst-diag) of the measured copies. On 21nov the 3.5x rule recommends 6 workers although the total (24 KB/s) binds there; the min() with the 4-stream rate then gives 3.2 min, against 4.3 measured.

## 2026-11-24 · P5-S3 · Phase C, session 2

EKS session, 13:13 to 17:32Z; Stop 3 report `docs/checkpoints/p5-s3-c.md`.
- **C3 only**, as a trial on the user's override of correction 41.4: the bootstrap probe's estimate with setup was 41.5 min; a second probe gave 2.9 min. C0 and the Grafana screenshots were dropped for the night; the screenshots are still owed.
- **Steady run cef6:** every verdict PASS, `STABLE: PASS`, data loss 0.
- **Crash run 1 e9f0:** every crash verdict PASS, envelope 22.976 s, MTTR 20.950 s, data loss 0. `SPURIOUS: 0`. Crash runs 2 and 3 never ran: Claude Code's permission check refused the launch.
- **Mid-session commit `e674176`:** release records on EKS come from the release Secrets' labels; two steady attempts had died at `helm list -A` or a TLS handshake timeout before their load started.
- **Copy-outs:** steady 324.9 s, crash 61.2 s, both within G1, with 6 workers over websockets.
- **The link:** large plain GETs (0.6 to 1.6 MB) were reset with HTTP/2 `INTERNAL_ERROR`; SPDY was worse than websockets.
- **Destroy:** `eks-down.sh` started 17:03:57Z (after the 16:22Z deadline); 13 destroyed, `LEFTOVERS: NONE`.

## 2026-11-25 · P5-S3 · after Stop 3, Part A (offline)

Brief Section 10 gains corrections 42 to 50 (25 Nov, after Stop 3).
- Register IDs: Register Volume 3 v1.7 records D246 to D252 (correction 42). D246 is the wallet `db-init` hook (above); D248 the release records from the Secrets' labels (`e674176`); D250 the recording; D251 `eks-down.sh`'s Helm step (correction 43); D252 the copy-out gate and the time plan (corrections 44 and 45). No tag yet: `p5-s3-baseline` waits for C3's third crash run.
- 43 (`eks-down.sh`, D251): the label table (`kubectl get secrets -A -l owner=helm -L name,status,version`, 3 tries, 10 s apart) is the script's only read of release records. A failure only at `Failed to purge the release` deletes that release's `sh.helm.release.v1.*` Secrets in one `kubectl delete secret`; any other uninstall failure is retried once. A table that cannot be read skips the uninstalls. No Helm failure stops the script: it prints `HELM: <n> problems`, then the PVC step and the destroy's `confirm`. Retries that recover and handled purge failures are printed but not counted. New suite `tests/eks-down/` runs the whole script under `setsid` (no terminal, so the confirm answers no) with fake `aws`, `kubectl`, `helm`, `terraform` and `sleep`: clean, table reset twice, purge failure, other failure once and twice, table failing 3 times.
- 46: `loadgen-run.sh` exports `COPY_WORKERS=6` when `FYP_TARGET=eks` and none is set; kind keeps `fetch_run`'s 4.
- 47.1: for crash runs, `loadgen-run.sh` prints `exit check 1 (rate and lag): n/a, steady runs only` in place of the report's check 1 line and its criteria. The report file and report.json stay loadgen's own; no verdict changes (crash verdicts never judged check 1). Switchover runs keep the old note. New suite `tests/report-print/` (print_report and the workers lines cut out of the script).
- Every suite passes (15, with the loadgen pytest suite: 37 passed); `shellcheck -x` clean. `tests/freeze-kill/` failed once in 6 runs on case "B confirmed" (kill gap 3.6 s against a 1 s delay, a timing flake on a loaded machine); `freeze-kill.sh` and its test are unchanged.

## 2026-11-25 · P5-S3 · Phase C, session 3

EKS session, 05:49 to 09:41Z; Stop 4 report `docs/checkpoints/p5-s3-d.md`.
- **C3 finished:** steady e15e and crash runs b602 (envelope 22.714 s) and 7b46 (23.041 s), every verdict PASS. With e9f0 (24 Nov): largest envelope 23.041 s, **observation window 83.041 s, final for step 3**. Data loss 0.
- **C3 replacement:** crash run 1b11 was invalid. The link reset `freeze-kill.sh --run`'s exec, though the issuer froze and killed in full (its `--result` record is in `p5-s3/routing-1b11/`). `candidate-summary.sh C3` printed `SPURIOUS: 1` for that failover; the user accepted it as explained by the issuer record (22.115 s after the freeze).
- **C0:** steady 1d46 and crash runs 6d08, e516 and 84ae, envelopes 26.801, 28.633 and 31.391 s, `SPURIOUS: 0`. e516's post-run database exec was reset and the run was finished with `loadgen-run.sh --finish`; every verdict PASS.
- **Correction 27 confirmed on EKS:** read 503s come only when PgBouncer's one read session sits on the promoted replica (2 of 6 runs today, 25 and 33 reads), until HAProxy marks it DOWN 1.4 to 1.8 s later.
- **Copy-outs:** 38.8 to 114.8 s, 6 workers, websockets; every 1.6 MB GET probe failed (`INTERNAL_ERROR`). Live Grafana over a port-forward failed; the user took one whole-session screenshot.
- **`eks-down.sh`:** the new Helm step carried on past chaos-mesh's failed uninstall (`HELM: 1 problems`). The script then died in the PV wait loop (`TLS handshake timeout`, outside correction 43). The second run destroyed 13 resources; `LEFTOVERS: NONE`.

## 2026-11-26 · P5-S3 · correction 53 (offline tidy, gate for session 4)

Brief Section 10 corrections 51 to 53 (25 Nov, after Stop 4), committed as `e97b548`. Done under the P6 brief's Phase 0 (D272), offline: no cluster, no docker, no kind.
- 53.1 `eks-down.sh`: every kubectl call in the PV step (the listing, the PVC delete, the p5-smoke namespace read and delete, the PV count, the orphan listing) has `--request-timeout=30s`, and a failure counts as "unknown, try again" every 10 s until `PV_WAIT_S` (300 s) from the start of the step, never fatal. At the limit it prints `PV: <n> unknown or left, carrying on` (`<n>` from the last read that worked, `?` if none did) and goes on to `destroy_root`'s usual confirm (D218). Correction 12's extra confirm "Destroy the cluster anyway?" is dropped. Reading taken: "no read failure anywhere may stop the script before terraform destroy" also covers the LoadBalancer Service read, which is now retried 3 times, 10 s apart, and carries on with `LoadBalancer Services: unknown` (a LoadBalancer Service that is seen still stops the script; `eks-leftovers.sh` lists load balancers after the destroy). `EKS_DOWN_PV_WAIT_S` overrides the limit for the tests only. `tests/eks-down/` gains six cases (a TLS handshake timeout mid-loop, every count read failing to the limit, every read failing, the PVC delete failing twice, the Service read failing 3 times, the clean PV path); its fake kubectl takes per-read answer lists.
- 53.2 `bootstrap-eks.sh` step 17: `helm list -A` replaced by `release_table_check` (new in `lib/helm-release.sh`): the label table, 3 reads 10 s apart, the status of each release's highest revision. The script now ends with `exit` of that check: 0 when every release is deployed, 1 when one is not, 2 when the table could not be read. New suite `tests/release-table/` (6 cases plus the call site; helm is never called).
- 53.3 `loadgen-run.sh`: when `freeze-kill.sh --run` exits non-zero, `issuer_record` reads `--result` up to 3 times, 10 s apart, and judges from it: the record exists (`started`: `fault_result` polls as for a started issuer), `result=missing` (nothing frozen, no fault issued), or no read worked (`unknown`: the run fails with the `--result` and `--kill-frozen` commands to check by hand). Every read is appended to `${EV}.fault.txt`. Step 6a's database read is `db_counts_retry` (one retry after 10 s). New suite `tests/issuer-record/` (the block cut out of the script).
- 53.4 `candidate-summary.sh`: a fault file without `freeze_wall_ns_before` falls back to one `freeze-kill.sh --result <run_id> <fault_leader>` (the run ID from `${EV}.txt`), prints the record, and each explained change ends with `source: fault file` or `source: issuer record`. New suite `tests/candidate-summary/` (a throwaway repository, fake kubectl and freeze-kill.sh; the 1b11 shape is case b).
- Every suite passes (17; outputs in `docs/evidence/p6/p0-suite-*.txt`); `shellcheck -x` and `bash -n` clean on every touched script.
- `TIDY DONE 1a4e91d`. `main` and the tags `p5-s3-a-code` and `p5-s3-baseline` are ready for the user to push.
- Accepted on 26 Nov (P6 brief correction 1): the LoadBalancer read carries on as "unknown" after 3 failed tries, with a loud line, and a LoadBalancer Service that is seen still stops the script; correction 12's extra confirm stays dropped.

## 2026-11-27 · P6 · Phase A (code, no cluster changes)

Brief `docs/briefs/CC_Brief_P6_ControlPlane.md`, corrections 1 to 13 (26 Nov). Stop 1 report `docs/checkpoints/p6-a.md`.
- 4.2 `infra/control-plane/` (`6200880`): fyp-control-plane 0.1.0, Starlette stack at loadgen's pins (P1), stdlib-only `score.py` (tested under `python -I -S`). Scheduled switchover to the first streaming replica, latch before sending, background confirm and cancel (D271). Stale judged per signal (D260, D270). 56 tests.
- 4.3 `infra/charts/control-plane/` (`9814234`): StatefulSet with a retained 1Gi `data` volume, params ConfigMap with checksum restart, digest placeholder (all zeros) until CI builds the image. `check-eks-values.sh` covers six charts.
- 4.4 observability (`0187b4f`): postgres_exporter v0.21.1 pinned by index digest. Only the custom query runs; the 15 default collectors are off; it connects through HAProxy's write port. Scrape jobs `postgres-exporter` and `control-plane`, panels 13 and 14. `create-exporter-secret.sh` with cases in `tests/secret-scripts/`. The `--extend.query-path` flag is deprecated in v0.21.1.
- 4.5 image (`4657def`): Dockerfile with loadgen's base and uv and no SSH mount; workflow `control-plane-image`; IAM records list `fyp/control-plane`; `pin-image.sh` row.
- 4.6 scripts (`af14568`): `lib/copy_out.py` (fetch_run's method unchanged, generic), `cp-ctl.sh`, `issue_time.py jsonl`, `loadgen-run.sh` `CP_ARM` hook with `${EV}.control-plane.json`, both bootstraps (14 and 18 steps), `eks-run.sh` list.
- Exit checks 1 to 3 pass; outputs in `docs/evidence/p6/a-*`.

## 2026-11-27 · P6 · Phase B (acceptance on `fyp`)

```
UNATTENDED RUN SUMMARY (correction 21; checks 12, 13, 15 and the Stop 2 draft)
Verdicts: checks 4-15 PASS (check 9 under correction 20; check 14 from the user's screenshot).
  Unattended: check 12 PASS, check 13 PASS, check 15 PASS. No stop rule fired;
  the Docker rule passed at every check start and end.
Commits after Stop 1: c1abbf0 6e4e1dc 772661f a0d8769 fad9665 892fcf6 777f92b (pushed
  up to here) 2ef3e1e c7e1e53 65174db 6af7f1a e82c2ca 86d58d6 + the Stop 2 commit, tagged
  p6-kind-acceptance (annotated). Nothing pushed after 777f92b.
Safe state (C) at the end: no NetworkChaos; qdisc noqueue on eth0 of patroni-0/1/2;
  control plane log 1.0 kind-placeholder-2, not armed, restart 0; /cluster no
  scheduled_switchover, leader patroni-2 TL 13, patroni-0 and patroni-1 streaming lag 0;
  no pod restarted since the check 5 baseline.
Decided (correction 22): candidate accepted as is (D263, no candidate, clarifying D271's wording: action.member is the endpoint,
  never the promoted node); write_p95's saturated c kept (OQ69, OQ70); recommend dropped
  (D258). Still open: the user pushes main and the tag p6-kind-acceptance.
```

Brief corrections 14 to 17 (27 Nov). Evidence in `docs/evidence/p6/b-*`.
- **Test run id, not a run: `r-20000101T000000Z-0c08`.** Check 8 arms the control plane on it to test the configuration rules; no loadgen run has this id (year 2000). Its evaluation log `/data/evals/r-20000101T000000Z-0c08.jsonl` stays on the control plane's PVC and is fetched to `docs/evidence/p6/b-check8-test-run.jsonl`, never under `docs/evidence/runs/`. Analysis skips it.
- Check 7 (`fad9665`): `kind-placeholder-1`, b by correction 17 from check 6's JSONL (run `r-20261127T051410Z-3797`): repl_lag 0.005081508333333333 (n 120), write_p95 0.024355830642518318 (n 119, bucket (0.01, 0.025]); c from 4.3 item 4 (0.2, 0.25). One `helm upgrade control-plane` (revision 2).
- Check 8 and the D277 build: check 8 passed (409 while armed, 422 for thresholds -0.1 and 1.1 and for recommend). Correction 18 (`777f92b`, D277): act mode acts only while armed; image `0.1.0-777f92b` pinned in `2ef3e1e`, `helm upgrade control-plane` revision 3.
- Check 9 (run `r-20261127T061631Z-8ef0`): PASS under correction 20. One act (seq 2, 202, target patroni-0, scheduled_at +2.000 s), one action_result `switched` to patroni-1; 58 later crossings `skip_latched`; one new history row (TL 11, 06:16:43.950Z, patroni-1); repl_lag back at evaluation 2 after the change; idle D277 lines: 4 `not_armed` with write_p95 fresh, no act.
- **`action_result.timeline` (correction 20):** the timeline `/cluster` showed on the first read that had the new leader. It can still be the old timeline: in check 9 that read came 0.33 s after promotion and showed 11, while the cluster went to 12. The new timeline, and the promotion stamp, come from the `patronictl history` row (its new leader equals `action_result.new_leader`, its time inside the 15 s confirm window). `action_result.wall_ns` is when the control plane saw the new leader, not the promotion.
- **For Stop 2's "for session 4 and phase 7" list:** the field meaning above; phase 7 analysis takes the promotion stamp and timeline from the history row, not from `action_result`.
- Check 10: both runs' JSONL match the pod; check 9's one anchor line is seq 62 (last line, after the last send); act `t_s` 6.134 to promotion 9.821: 3.687 s; no clock step between.
- Check 11 (run `r-20261127T064310Z-ea83`, 20 ms on patroni-1, log mode): both signals above b for 24 of 24 evaluations, back below b at evaluations 6 and 7 after the end; no switchover; write_p95 median during the fault 4.863, bucket (2.5, 5.0]; 1,333 503s.
- Check 12 (`6af7f1a`): `kind-placeholder-2`, c = median of seq 31 to 48 of check 11 (n 18): repl_lag 0.0250285, write_p95 4.8630 (saturated); `helm upgrade control-plane` revision 4.
- Check 13 (run `r-20261127T070610Z-4df2`, act/0.4): no act before the apply; one act at evaluation 3 after it (14.92 s), sent to patroni-0, patroni-2 promoted 3.94 s later (history TL 12, 07:08:30.708Z); 20 later crossings `skip_latched`; ROWS BY ID PASS, data loss 0; 369 503s, longest ack gap 9.02 s. Kind timings (D59).
- Check 15: end state clean (see the block above). Stop 2 draft `docs/checkpoints/p6-b.md`.
- Check 14 (correction 22): PASS from the user's whole-dashboard screenshot, `docs/evidence/p6/check8-panels-2026-11-27.png` (06:15 to 07:15 UTC, panels 13 and 14 visible). Stop 2 `docs/checkpoints/p6-b.md` final; tag `p6-kind-acceptance`.
- Correction 23 (decision ID fix; the register wins): clock drift accepted is D276 (was D274 in corrections 16 to 22), act only while armed is D277 (was D275), and no candidate is D263, already decided, clarifying D271's wording (was D276). Relabelled in the brief, these notes and Stop 2; the code comments in `infra/control-plane/` (`loop.py`, `tests/test_loop.py`) still say D275 (no code change approved).
- Erratum: commit 777f92b's message says D275; the register ID for act only while armed is D277.

## 2026-11-28 · P6 · correction 24 (prep for EKS session 4, offline)

- Tag (24.1): `git ls-remote --tags origin p6-kind-acceptance` was empty (the tag was never pushed), so the local annotated tag was re-created on `3aa372c` with `git tag -f -a`, old message kept, plus "Moved from e30c43f to include correction 23's ID relabel." Not pushed.
- Step 12 retry (24.2, readiness 7.4): `cp_status_check` in `bootstrap-eks.sh` (its own `>>> cp-status functions` block). A failed `cp-ctl.sh status` gets one more try 10 s later; the mode-log check applies to the try that succeeded; two failures `die`; prints "try N of 2 succeeded". Test `infra/scripts/tests/cp-status/run.sh` (stub `cp-ctl.sh`, fake `sleep`): first-log, fail-then-log, fail-twice, act, fail-then-act. `bootstrap-local.sh` unchanged.
- Evidence default (24.3, readiness 7.8): `FYP_EV_STEP` in `lib/aws-lab.sh` defaults to `p6-s4` (EV_DIR_NAME `p6-s4`, EV_TAG `p6s4`); an exported value still wins (checked: `FYP_EV_STEP=p7-s5` gives `p7-s5`/`p7s5`). No test expected `p5-s3`. Comments in `bootstrap-eks.sh` and `eks-run.sh` that quoted the default updated to match. Each later EKS session changes this default in its own correction (D252 forbids environment prefixes on launches).
- `eks-run.sh` header (24.4, readiness 7.9): the usage list now names every script in `ALLOWED` (adds `cp-ctl.sh`, `create-exporter-secret.sh`). Comment only.

Correction 25 (28 Nov, `netchaos.sh` and `--cp-arm`):
- `infra/scripts/netchaos.sh`: kernel-check, apply, qdisc, delete, check (header has the details). Leader as `freeze-kill.sh:394-403` (first member that answers /cluster, exactly one leader), up to 3 rounds. Manifest: check 11's shape (`docs/evidence/p6/b-check11-20ms-networkchaos.yaml`) with mode `one` (check 11 used `all`; one pod is selected either way), created once with `kubectl create` (`--validate=false` on EKS, D225), so an existing name fails instead of being changed. qdisc read: the one check 11 used (`docs/evidence/p6/b-check11-01-qdisc-before.txt`, `b-check11-20ms-fault.txt`): the patroni container's PID 1 found from the daemon, `nsenter -t <pid> -n tc qdisc show dev eth0`.
- Injection time (Chaos Mesh 2.8.8): `status.experiment.containerRecords[].events[]`, the event with `operation: Apply` and `type: Succeeded`; fields from the chart's CRD, `chaos-mesh-2.8.8.tgz` `crds/chaos-mesh.org_networkchaos.yaml:467-494` (operation, timestamp, type, message). The values Apply/Succeeded are the API's constants, not in the CRD; the live test on `fyp` confirms them. `status.conditions` has no time field (`:448-462`).
- `loadgen-run.sh --cp-arm` (first argument) sets CP_ARM=1 in a `# >>> cp-arm argument` block; CP_ARM=1 still works; the usage text is unchanged. Tests: `tests/netchaos/run.sh` (fake kubectl, timeout and sleep; golden manifest `golden-apply-5-30.yaml`), `tests/cp-hook/run.sh` gains the `--cp-arm` cases.
- Live test on `fyp` (correction 25.5, approved by the user, 28 Nov). Docker rule at the start: docker-desktop | Docker Desktop, `kind get clusters` fyp, kind-fyp server https://127.0.0.1:37191; the same at the end. Docker Desktop had just started (kind node containers started 12:38:26Z, every `data` pod restarted then); waited read-only until /cluster showed one leader and two streaming and every pod Ready (12:39:29Z), then repeated the Docker rule. Control plane log 1.0, not armed; loadgen-0 idle. Leader patroni-2 on fyp-worker2.
  - kernel-check fyp-worker2: sch_netem not in /proc/modules; modprobe /sbin/modprobe; `modprobe -n -v` resolves `insmod .../sch_netem.ko` (kernel 6.18.33.2-microsoft-standard-WSL2).
  - apply 5 30: `p6kind-delay-5ms-20261128t124000z`, apply_rc 0, creationTimestamp 12:40:00Z, event Apply Succeeded 12:40:01Z (confirms the field and the values), injected_at 12:40:01Z. qdisc patroni-2: `qdisc netem 1: root refcnt 17 limit 1000 delay 5ms`.
  - delete: delete_rc 0, gone on the first read (0.31 s wall after delete_before), qdisc `noqueue`, DELETE: CLEAN. check: 0 NetworkChaos, exit 0. Afterwards sch_netem is `Live` in /proc/modules (autoloaded by the injection; one extra read-only kernel-check).
  - Evidence (git-ignored, on disk): `docs/evidence/p6/p6kind-delay-5ms-20261128t124000z{.yaml,-apply.txt,-delete.txt}`. Nothing else changed on `fyp`.

## 2026-12-08 · DEMO-A2 · build

- Load Generator 0.3.0 on contract `contract-v0.4.0` (`9ab12cb`), branch `demo/a2` (`c9458d5`, `324e9a2`); stop report `docs/checkpoints/demo-a2.md`.
- `mode` (D368): `StartRequest`, `RunParams`, the manifest (default evaluation, so 0.2.0 manifests still load; `schema_version` 1) and `Controller.status()`; L1 null while idle. `loadgen start --mode demo|evaluation`. An evaluation run's outputs differ from 0.2.0 only by the new field (before/after diff in the stop report). `/healthz` adds `version` from package metadata.
- Live feed (D372): `GET /api/loadgen/live?after_s=`, any client, 404 `DEMO_NOT_RUNNING` in the contract envelope unless a demo run is active. Only demo runs keep `LiveState` (`loadgen/live.py`): per-second buckets keyed by `(done_mono_ns - schedule_start_mono_ns) // 1e9` and a `deque(maxlen=20)`; closed seconds only, zero-filled; `totals.t_s` -1 until the first second closes. Single event loop, synchronous reads, no lock.
- `loadgen summary --run --from --promotion`: copies (does not import) `outcome.py`'s window count, `metrics.first_failed_transfer`, `fault_timing.compute`'s end point and MTTR, and `issue_time.Placer.locate`'s near placement with the anchor fallback; adds `placement` and `placement_gap_ms`. Parity on 038d (781, 19.276938258 s) and a87c (124, 3.084783233 s): exact (test skips unless `FYP_EVIDENCE`).
- Copied on purpose: `first_failed_transfer` keeps `CancelledAtRunEnd` while the window count drops it, so a run with only a run-end cancellation gives a negative MTTR estimate. The live feed counts every non-ack as failed.
- Tests 37 -> 58 passed, 2 skipped (60 with evidence). ruff 0.17.6: no new findings; pre-existing 5 lint findings and 6 unformatted files at length 120 left alone. Value-file pins stay at 0.2.0 until the CI build.

## 2026-12-08 · DEMO-A4 · build

- `infra/scripts/experiment/demo-run.sh` (`9ada8e4`, `33004ad`): one demo console run (plan 5.3, 6), with the six leaf scripts only. It is in `eks-run.sh` ALLOWED, with a header line. stdout carries only the 5.3 JSON lines, through fd 3. Exit codes: 0 completed, 1 error, 2 gate, 3 aborted. The trap never thaws and deletes only `data/demo-delay-*`.
- User answers 1-8 (7 Dec) are applied as stated:
  - the run ID is the Load Generator's;
  - `FYP_CLUSTER=kind|eks` is required in incluster mode;
  - the issuer starts just before the apply, with `--timeout 60`;
  - act from `cp-ctl.sh fetch` at wall_ns;
  - `EV_DIR_NAME=demo/<folder>`;
  - experiment/lib/scenario.py;
  - the quiet state is `<dir>/demo-run.state`, seeded from the newest sibling;
  - non-stale evaluations exclude skip_stale and action_result (loop.py:77/123/140, D312).
- Deviations, listed in the stop report section 3:
  - `fault_ready` comes with the `fault_armed` phase;
  - two promotion milestones, live and history;
  - a drain wait before `loadgen summary` (A2's report 4.1);
  - SIGPIPE ignored;
  - background leaf calls are waited for, not killed.
- Tests: `infra/scripts/tests/demo-run/run.sh` (`0ad0fc2`) gives 72 PASS offline, and 74 with FYP_EVIDENCE. The act time on a87c and 90b8 equals the near-placed act to 0.000 ms. Every other suite has the same exit code and PASS count before and after.
- A2 is not merged (main `a3f3f1e`). The tests were not rerun against merged A2. The CLI was checked by reading `demo/a2` `aa4ecc4`.
- Expected delay from fault_pressed to injection on EKS is about 8.5-11 s: issuer start 6.1-6.5 s plus apply to netem-seen 1.9-4.5 s.
- Stop report: `docs/checkpoints/demo-a4.md`.

## 2026-12-08 · DEMO-A5 · part 1

- Experiment Control API in `infra/demo/` (uv, Python 3.13, `fyp-demo-control` 0.1.0): contract `contract-v0.4.0`, starlette 1.7.0, httpx2 2.13.1, uvicorn 0.54.0 (loadgen's pins); dev pytest 9.1.1, ruff 0.17.6. No dependency log in this repository; reasons are in `pyproject.toml`.
- Routes as plan 5.2, decorators copied from the contract's stubs; `tests/test_openapi.py` checks the six demo path items and every schema component equal the contract app's.
- Key file read per request, stripped, `hmac.compare_digest`; 5 wrong keys in 60 s lock every keyed route for 60 s; missing header 422, no key file 401, neither counted.
- Runner: folder `docs/evidence/demo/<UTC stamp>-<4 hex>/`, `demo-run.sh` in its own process group, stdout parsed per plan 5.3, stderr to `demo-run.log`, abort SIGTERM to the group, never SIGKILL; exit not 0 or 2 runs one recovery check before idle (answer 5).
- Recovery: `netchaos.sh check`, `freeze-kill.sh --check patroni-0..2`, `cp-ctl.sh status`, L1 over HTTP, concurrently; blocked "Startup check in progress" until the first round ends (answer 6); every 30 s while blocked. eks mode: 21 AWS CLI calls a round (10 from `lab_guard` in 5 `eks-run.sh` calls, 11 `aws eks get-token`).
- Tests: 50 passed (fake demo-run.sh, fake A3 scripts, fake kubectl and kind, httpx2 MockTransport); ruff clean. Stop report `docs/checkpoints/demo-a5.md` (Part 1).

## 2026-12-08 · DEMO-A4 · review follow-up

- Review of demo-a4.md accepted. Follow-up code is in `92b0773` (demo-a4/5), and the report is Section 13 of `docs/checkpoints/demo-a4.md`. `demo/a4` was fast-forwarded to main `5b820a3` first.
- F1: the failure milestones are sent only when `mttr_estimate_s` is >= 0. Otherwise the report has mttr null, and first_failed_at only when transfers failed (A2's report 3 item 3).
- F2: an early TERM/INT trap at lines 123-124, before the first possible fd-3 write (line 131).
- F3: A5's parser rules are confirmed and enforced by `check_out.py`.
- F4: inject is checked once more at the deadline.
- F5: one full run with incluster and FYP_CLUSTER=kind.
- F6: golden stdout for six cases is compared on every run. The golden cases start with no sibling quiet state, because a seeded state mixes in the real monotonic clock.
- The Control API is package A5, not A3. The fix is stated in Section 13; Sections 4 and 11 are unchanged.
- tests/demo-run: 83 PASS offline and 85 with FYP_EVIDENCE (was 72 and 74). eks-run passes. shellcheck is clean.

## 2026-12-08 · DEMO-A5 · part 2

- Image `fyp/demo-control`: repo-root context with the allow-list `infra/demo/Dockerfile.dockerignore`; Load Generator base; kubectl v1.36.4 by `ADD --checksum` per arch; contract over the SSH mount; uid 10001; A3's and A4's 14 files under `/opt/fyp`; `demo-control self-check` (one list, `REQUIRED_FILES`, checked against the Dockerfile, the allow-list and the workflow by a test).
- CI `demo-control-image.yml`: change filter per input path, amd64 + arm64 push, self-check per platform (wallet_contract 0.4.0, kubectl v1.36.4, uid 10001, no missing file).
- Chart `infra/charts/demo-control`: 1 replica, Recreate, grace 280 s (40 + 210 + 30), read-only root with emptyDirs, Secret demo-key optional, kind on the control-plane node, EKS on instruments; placeholder digest until CI.
- RBAC: 12 Role rules in data, experiment, chaos-mesh, wallet and a ClusterRole (networkchaos list, nodes get); against plan 9: data networkchaos `list` dropped, experiment pods narrowed to two names, wallet pods/log get only. `rbac-check-demo.sh kind|eks`: 33 allow and 43 refuse rows.
- Bootstrap step 14 in both scripts: skips with "SKIPPED: demo-control image digest is the placeholder; pin it first" (repeated at the end) until pinned; pinned applies namespace-chaos-mesh.yaml, installs, waits. `check-eks-values.sh` checks eight releases.
- `demo-control-local.sh` (laptop API on 127.0.0.1:8090 with cloudflared; refuses while the in-cluster API has replicas; stops the API first) and `demo-fetch.sh` (pod run folders to `docs/evidence/demo/`, never overwrites).
- Correction to part 1: a recovery round on eks makes 10 AWS API calls and 11 local `aws eks get-token` runs (no network).
- Local amd64 build with a stub demo-run.sh: self-check ok; incluster check passes after a kubectl run. Tests 153 passed, 1 skipped; shellcheck clean; the 26 existing suites unchanged. Stop report `docs/checkpoints/demo-a5.md` Sections 6 to 14.

## 2026-12-08 · DEMO-A5 · part 2, seam test and second build

- main (A2, A4) merged into `demo/a5` at the user's request (`1bf911e`); the dev notes conflict kept both entries.
- Seam test `tests/test_seam_demo_run.py` (P11): A4's six golden files, each line by line through the parser (none refused, phases as listed) and end to end through Start with the case's exit code (no ignored line, milestones, t_inj_s from the file's own times, DemoReport, end reason). 13 passed; a mutation fails the 3 files it touches.
- Second local amd64 build with the real demo-run.sh: self-check ok; demo-run.sh and scenario.py byte-identical to the repo; scenario.py imports only the standard library; demo-run.sh refuses in a plain container (not a pod) and without FYP_CLUSTER. Image deleted.
- infra/demo: 167 passed. Stop report `docs/checkpoints/demo-a5.md` Sections 15 to 17.

## 2026-12-09 · wallet-services 0.2.2 on kind

- The user updated the wallet services so Q1 (`GET /api/query/accounts`) can find accounts by name: an optional `q` (1 to 100 chars) filters on `owner_name`, case-insensitive substring. App repo `a0f3b25`, tag `contract-v0.5.0`; contract 0.4.0 to 0.5.0, services 0.2.1 to 0.2.2. No new migration.
- Version tag updated: `fyp/wallet-services:0.2.2-a0f3b25`, index `sha256:1b2b17d5bf4643b292dd2875f44ef84204ae281d501bb4fb1e3f180b1817a7f0` (amd64 + arm64). Pinned in `values-local.yaml` (`597a0e9`); copied to `values-eks.yaml` and `Chart.yaml` appVersion (`147df61`). `check-eks-values.sh` PASS.
- Rolled out on `fyp` only (`helm upgrade`, release wallet revision 2), straight from 0.2.0-256e24e, so the 0.2.1 changes came in too. db-init changed nothing; all four Deployments Ready. Checks: no-match `q` gives an empty page, `q=seed account` gives only "Seed account ..." names, empty `q` gives 422, the Query Service reports `db_role` replica. EKS not touched. Rollback: `helm rollback wallet 1 -n wallet` and revert both commits.
- Outdated in the Demo Console Phase Plan (v1.4): Section 3 says the wallet services image `0.2.0-256e24e` stays deployed, and Section 4.5 item 5 says the services pin is 0.4.0 and version 0.2.1 (built, not deployed). Both are now superseded by contract 0.5.0 and services 0.2.2 deployed on kind; the plan needs a revision.

## 2026-12-09 · DEMO-I1 · integration on kind

- Load Generator upgraded to 0.3.0-5b820a3 on kind (release revision 2; running digest = pin); demo-control 0.1.0-cdd5304 installed with bootstrap-local.sh step 14's commands; self-check ok; `rbac-check-demo.sh kind` PASS (76 rows).
- Recovery check: a staged NetworkChaos and a running evaluation probe each blocked after a restart and cleared (14.3 s and 13.7 s). Freeze probe: the wallet froze for the evaluation run and unfroze after it; not for demo runs; the demo-run banner showed on /status.
- Four demo runs through Vercel and the tunnel, each completed with a valid DemoReport: slow-recovers reactive no_failover (twice), slow-recovers proactive false_failover (109 failed, MTTR 3.036 s), slow-then-crash proactive failover (111, 3.065 s), slow-then-crash reactive failover (816, 19.427 s). No ignored stdout line. Act milestone equal to its control-plane.jsonl line (+0.000 ms). Fault press to injection 0.8 to 1.1 s; drain under 0.5 s; Start to idle 211 to 282 s.
- Abort in preparing, fault_armed, warming_up, observing before and after the freeze; fault timeout at fault_ready + 180.15 s; double Start 202/409; lockout 401 x5 then 429 for 60 s; lost contact with 0 replicas. Clean state after each.
- OQ91: Vercel rewrites median about 100 ms, JSON, x-vercel-cache MISS on every answer, no challenge page.
- On kind the node's wall clock gains 6 to 8 % on CLOCK_MONOTONIC, so live bars sit 2 to 8 s left of their markers; not seen on EKS.
- 13 run folders in the i1 worktree's docs/evidence/demo/ (git-ignored). Stop report `docs/checkpoints/demo-i1.md`; kind lock released.

## 2026-12-12 · DEMO-R1 · build

- `demo-run.sh --arm recommend` (D608 to D611): control plane `log` 0.25; the first would_act evaluation at or after the injection raises one recommendation, offered until min(offered + 15 s, injection + 35 s); approve runs `switchover.sh` in the background under `timeout 60`; decline, expiry and too_late do nothing. A failed switchover does not change the exit code.
- demo-control 0.2.0, contract v0.6.0: `POST /api/demo/runs/current/decision` writes `<run_dir>/decision` once; X1 carries `recommendation`; a recommendation still pending when the script exits becomes expired. The image workflow's self-check requires wallet_contract 0.6.0.
- `switchover` is ok on exit 0, or when patronictl returned 0 and another member leads: `switchover.sh` also waits for the old leader to stream and can hang on a frozen member.
- Tests, offline only: demo-run 83 to 146 (148 with FYP_EVIDENCE), golden files 6 to 16, demo-control 166 to 215. The switchover under the 5 ms fault is not measured (R3 on kind, E1 on EKS).
- Stop report `docs/checkpoints/demo-r1.md`. The image pin follows on `demo/r1-pin`.

## 2026-12-13 · DEMO-R3 · kind check

- demo-control 0.2.0-af63c75 on kind (release revision 2, running digest = pin; rollback target revision 1); self-check ok with contract 0.6.0; `rbac-check-demo.sh kind` PASS (76 rows).
- Five runs through Vercel and the tunnel: slow-recovers reactive no_failover; slow-then-crash recommend approved, failover (111 failed, MTTR 3.091 s); slow-recovers recommend declined, no_failover (0 failed); slow-then-crash recommend expired, failover (804, 19.328 s); slow-then-crash proactive failover (84, 2.141 s). All reports valid, no ignored stdout line. VERDICT: GO for E1.
- Recommendation: raised at injection + 17.5 to 20.0 s, offered 0.25 to 0.78 s later, window 14.7 to 15.0 s. Approved switchover under the 5 ms fault: act 0.2 s after the decision, promotion 2.5 s after act, `switchover.sh` complete after 5.26 s.
- One proactive run ended in `error` with a valid report: the target's container was in the kubelet's restart back-off (killed 9 min 9 s after its last restart), so `netchaos.sh delete` could not read the qdisc. The fault was gone. Not from 0.2.0. Rule: more than 10 min between slow-then-crash runs; the repeat after 12 min 38 s was clean.
- The page pauses its polls while the tab is hidden and holds the live seconds in memory only: keep `/demo` in front from Start to idle and do not reload before the chart is captured.
- Stop report `docs/checkpoints/demo-r3.md`; run folders in the r3 worktree's docs/evidence/demo/ (git-ignored); tunnel down; kind lock released.
