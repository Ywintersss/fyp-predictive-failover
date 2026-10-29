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
