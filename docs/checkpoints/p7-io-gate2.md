GATE2 NO-GO the arm64 chaos-daemon image has no aarch64 toda (its /usr/local/bin/toda is x86-64)

**Pool limit (48.3.4).** PgBouncer's `wallet_rw` pool (`default_pool_size = 10`) is shared by the
transfer commits and by notification's inserts, which also commit. At 113 ms and the brief's 50
transfers a second, its estimated demand is about 11.2, above 10. At the measured 35 transfers a
second it is about 7.9.

# P7 IO gate 2 (correction 48, D358)

7 Dec 2026. Brief commit `a5e1e14`, which records correction 48 and the user's note on 48.1.1.

- **Stopped at stop rule 48.3.** The work stopped there, as that rule says. 48.4 to 48.10 were
  not run, and nothing was built: no script, no test, no module and no prediction file.
- **Nothing was changed** on `fyp` or in any database. There was no EKS or AWS call.

## Stop rules (48.1.2)

| Rule | Threshold | Measured | Verdict |
|---|---|---|---|
| 48.3: `CONFIG_FUSE_FS` is absent | absent | `m`: `fuse.ko.zst` is in the base `kernel6.18` package (48.3.1) | NOT MET |
| 48.3: the arm64 image has no aarch64 `toda` | no aarch64 `toda` | `toda` in the arm64 image is `ELF 64-bit LSB pie executable, x86-64` (48.3.2) | **MET** |
| 48.10: a member restarts | any restart | not run (stopped at 48.3) | not evaluated |
| 48.10: the timeline or the leader changes during a run | any change | not run | not evaluated |
| 48.10: data loss above 0, or `ROWS BY ID` fails | > 0, or FAIL | not run | not evaluated |
| 48.10: `fuse=yes` on any member after a delete | any | not run | not evaluated |
| 48.10: a `toda` process is left in any chaos-daemon | any | not run | not evaluated |

## 48.1 Gate 1's deviations

- 48.1.1 is recorded in the brief as written.
- Under it, at the user's direction (7 Dec), is a note. It says the four items do not match
  correction 47 as committed in `b991429`, the text gate 1 ran:
  1. 5 ms for 60 s, with no Run A (brief line 934);
  2. no failed-transfer limit in 47.4 (line 938);
  3. a scratch table allowed (line 935);
  4. `GATE1 PASS`/`FAIL` and `p7-io-gate1.md` (line 947).
- 48.1.2's rules applied to this part.
- 48.1.2.3: this part made no database write. 48.10.3's probe did not run.

## 48.2 Scope

Nothing in 48.2.3's "never" list was touched. Nothing was built (48.4 to 48.7 not reached).

## 48.3 Offline checks

Evidence: `docs/evidence/p7-io-gate2/` (gitignored).

### 48.3.1 AL2023 FUSE: `CONFIG_FUSE_FS=m`

- **Source:** the AL2023 core repository's package file list for aarch64, the same kind of
  record G.3 used for `sch_netem`. It was fetched anonymously over HTTPS, streamed and not kept.
  There was no AWS API call.
  - `https://cdn.amazonlinux.com/al2023/core/mirrors/latest/aarch64/mirror.list`
    points to `https://cdn.amazonlinux.com/al2023/core/guids/88b759cd138c92f82e519161b155d2df2d2b04fb0ada8134e3bef45193ed1f6d/aarch64/`;
  - its `repodata/repomd.xml` is revision 1796330021;
  - its `repodata/filelists.xml.gz` has sha256 `80d9cc4c…71e7c9`, from repomd.
- **The lines that matter** (`al2023-fuse.txt`):

```
kernel6.18 aarch64 2eb93525bd1c 6.18.62-127.179.amzn2023 /boot/config-6.18.62-127.179.amzn2023.aarch64
kernel6.18 aarch64 2eb93525bd1c 6.18.62-127.179.amzn2023 /lib/modules/6.18.62-127.179.amzn2023.aarch64/kernel/fs/fuse/fuse.ko.zst
kernel6.18 aarch64 2eb93525bd1c 6.18.62-127.179.amzn2023 /lib/modules/6.18.62-127.179.amzn2023.aarch64/kernel/fs/fuse/cuse.ko.zst
kernel6.18-modules-extra aarch64 946812b32a7c 6.18.62-127.179.amzn2023 /lib/modules/6.18.62-127.179.amzn2023.aarch64/extra/fs/fuse/virtiofs.ko.zst
```

- **Reading:**
  - `fuse.ko` is a module in the base kernel package, so FUSE is built as a module: `m`.
  - It is not in `modules-extra`, which holds only virtiofs.
  - The `/boot/config-…` file is in the same package, but its text is not in the file list.
    "m" is read from the module's presence.
  - Whether it autoloads on an EKS node is **not verified**. Planned: `iochaos.sh preflight`
    (48.4.1, not built).

### 48.3.2 `toda` on arm64: **x86-64, not aarch64**

**The index.** The index digest pinned at `infra/chaos-mesh/values-eks.yaml:42`
(`v2.8.8@sha256:adbc4fb417ff425a449e904de582acaf72a7add0b465ee1e0545f9be94564443`) was read
anonymously from `ghcr.io/v2/chaos-mesh/chaos-daemon/manifests/<digest>`, with curl and no docker
command (`arm64-index.json`; the sha256 computed over it equals the digest):
- `application/vnd.docker.distribution.manifest.list.v2+json`;
- linux/amd64 is `sha256:fb2b94e6…9466`;
- **linux/arm64 is `sha256:5a765c4fe3253e7104664cec6e0ceceb49f0fd6b615bac4a3e981636d9f62bc0`**.

The arm64 manifest's config says `"architecture":"arm64"`, `"os":"linux"`, created
2026-11-06T03:01:51Z. Its build history holds `debian.sh --arch 'arm64'` and
`COPY /tmp/bin/* /usr/local/bin/ # buildkit` (`arm64-config.json`).

**Docker rule** (CLAUDE.md, word for word, `docker-rule-offline.txt`): step 2
`ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` found pid 1417
(`docker-desktop-user-distro proxy`). Step 3 `docker info --format '{{.Name}} | {{.OperatingSystem}}'`
printed `docker-desktop | Docker Desktop`.

**The approved docker commands** (`arm64-toda.txt`):

```
$ docker pull --platform linux/arm64 ghcr.io/chaos-mesh/chaos-daemon@sha256:adbc4fb4…4443
Digest: sha256:adbc4fb4…4443
$ docker create --platform linux/arm64 ghcr.io/chaos-mesh/chaos-daemon@sha256:adbc4fb4…4443
0c0f5dd0909f…   (never started)
$ docker export 0c0f5dd0909f… | tar -x usr/local/bin/toda usr/local/bin/nsexec
usr/local/bin/toda:   ELF 64-bit LSB pie executable, x86-64, version 1 (SYSV), dynamically linked,
                      interpreter /lib64/ld-linux-x86-64.so.2, for GNU/Linux 3.2.0, with debug_info, not stripped
usr/local/bin/nsexec: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked,
                      interpreter /lib/ld-linux-aarch64.so.1, for GNU/Linux 3.7.0, with debug_info, not stripped
  sha256: toda 73ef0750…541e (120,520,912 bytes), nsexec b136df7b…c5ed (3,695,368 bytes)
$ docker rm 0c0f5dd0909f…
```

- `docker create` carried `--platform linux/arm64`, the same flag as the approved pull, so that
  it took the arm64 variant of the index. It is still `docker create`, never started.
- **The image's size**, from the registry manifest (no further docker command): 9 layers,
  187,645,121 bytes compressed. The pulled image stays in Docker Desktop's store. Its size there
  was not read, because `docker image ls` is not on the approved list.
- **What it means:**
  - The arm64 image's `nsexec` is aarch64, but its `toda` is an x86-64 binary.
  - On a Graviton node, the daemon's `nsexec … -- /usr/local/bin/toda` (the command line seen in
    gate 1) would have to execute an x86-64 file. The repository records no x86-64 emulation on
    AL2023 EKS nodes.
  - **IOChaos cannot inject on the EKS db nodes with this image. Stop rule 48.3 is MET.**
  - Gate 1 worked only because kind runs the amd64 variant.

### 48.3.3 Commits on a transfer's path: k = 1

**Source.** The services' code is not in this repository: the image is built in the application
repository (`infra/charts/wallet/values.yaml:27-29`). It was read read-only from the running
image on `fyp`, `public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:80f575a8…dee2`, the digest at
`values-local.yaml:11`, package `wallet_services` 0.2.0. Copies of the files cited are in
`docs/evidence/p7-io-gate2/wallet_services-0.2.0/`, and the line numbers are theirs.

**One `POST /api/transfers`, in order** (`transaction/app.py:66-80`):
1. **Existence check:** two `GET /api/accounts/{id}` calls to account, in parallel
   (`transaction/logic.py:101-107`, `app.py:71`). Account runs one `SELECT` on the writer pool in
   autocommit (`account/app.py:46-47`, `db.py:117-137`). A read-only statement gets no
   transaction id, so it writes no commit record and waits for no WAL flush. **0 commits.**
2. **The transfer:** one transaction on the writer pool (`logic.py:186-199`, `app.py:72`). It
   takes two `SELECT … FOR UPDATE` locks, then an existence read, a debit, a credit and an insert
   (`logic.py:131-158`), then **one `COMMIT`** (`logic.py:163-166`). **1 commit**, which the
   response waits for.
3. **The notification:** added as a FastAPI background task, which "runs this after the body is
   sent" (`app.py:77-78`). The acknowledgement does not wait for it. It is one `INSERT` with its
   own commit in the notification service, on the writer pool (`notification/app.py:23, 32, 110, 128`).

**So k = 1.**

**Pools and timeouts on the path:**

| Item | Value | Source |
|---|---|---|
| transaction -> account HTTP pool | httpx2 2.13.1 default: `max_connections=100`, `max_keepalive_connections=20` (no `limits=` passed) | `http.py:10-18`; `httpx2/_config.py:219` (`httpx2-2.13.1-_config.py-155-220.txt`) |
| transaction -> account HTTP timeout | 2.0 s, for connect, read, write and pool; `retries=0` | `http.py:7, 14, 17` |
| asyncpg pool, each service (account, transaction, notification) | `max_size=10`, `min_size=0` | `db.py:19, 45-46` |
| asyncpg connect timeout / acquire timeout | 2 s / 2 s | `db.py:17-18, 47, 126` |
| PgBouncer pool, `wallet_rw` (shared by every writer) | `pool_mode = transaction`, `default_pool_size = 10`, `reserve_pool_size = 0`, `max_client_conn = 200` | `infra/charts/db-routing/files/pgbouncer.ini:14, 37, 44-45, 49` |
| PgBouncer `query_wait_timeout` / `server_connect_timeout` | 2 s / 2 s | `pgbouncer.ini:55, 57` |
| HAProxy | `timeout connect 2s`, `timeout client 30m`, `timeout server 30m` | `infra/charts/db-routing/files/haproxy.cfg:31, 34-35` |
| Load Generator client | 10.0 s | `infra/loadgen/loadgen/settings.py:14` |
| Notification HTTP client | 2 s, no retries | `transaction/app.py:53-54`, `http.py` |

The code sets no statement or lock timeout on the database side.

### 48.3.4 Where the cliff sits (arithmetic only)

**The rate.** `write_mean` is the 30 s mean server-side duration of transaction's
`/api/transfers` (`infra/control-plane/fyp_control_plane/signals.py:21, 29-38`). The load is 50
requests a second with 70% transfers. Gate 1 measured 35.1 transfers a second (transfer share
0.7021; 10,531 transfers in 300 s, `docs/evidence/p7-io-gate1/loadgen-run.out`). The brief's 50
a second is the total request rate. Both are shown.

| Pool (size) | What occupies it per transfer | At 113 ms, 50/s : 35/s | At 198 ms, 50/s : 35/s |
|---|---|---|---|
| httpx2 to account (100) | 2 short reads, not fsync-bound | far below | far below |
| account asyncpg (10) | 2 reads, not fsync-bound | far below | far below |
| transaction asyncpg (10) | the DB transaction, at most `write_mean` | ≤ 5.6 : ≤ 4.0 | ≤ 9.9 : ≤ 7.0 |
| notification asyncpg (10) | 1 insert and commit, fsync-bound | ≈ 5.6 : ≈ 4.0 (if its commit costs as much as a transfer's) | ≈ 9.9 : ≈ 7.0 |
| **PgBouncer `wallet_rw` (10 server connections, shared)** | the transfer's transaction + notification's insert + account's reads | **≈ 11.2 : ≈ 7.9** | **≈ 19.8 : ≈ 13.9** |

- Once the `wallet_rw` pool is full, a client waits at most `query_wait_timeout` 2 s and then
  fails. The services' acquire and HTTP timeouts are also 2 s.
- So in the upper part of the band, 0 failed transfers cannot be expected:
  - at 198 ms, the shared pool is over 10 at either rate;
  - at 113 ms, it is over 10 only at 50 transfers a second.
- **These are estimates.** They assume a notification commit costs about as much as a transfer's
  database time. That is unmeasured, and fsync delays per commit can be merged by group commit.

### 48.3.5 Postgres

- **Version:** PostgreSQL 17.11 (`infra/charts/data-layer/values-local.yaml:16`; read live on
  5 Dec as `17.11 (Debian 17.11-1.pgdg13+2)`). The same image is on EKS
  (`values-eks.yaml:23-25`).
- **`wal_sync_method`:** not set anywhere in `infra/charts/data-layer/files/patroni.yaml`, so
  PostgreSQL 17's default on Linux applies: `fdatasync`. It read `fdatasync` live on 5 Dec
  (`pg_settings` on patroni-1, before gate 1's run). That read was shown in the session but saved
  to no evidence file.
- **The WAL sync counter:** `pg_stat_wal.wal_sync`, with `wal_sync_time` when
  `track_wal_io_timing` is on. In 17, `pg_stat_io` does not track WAL; WAL I/O moved to
  `pg_stat_io` in 18. Gate 1 read `pg_stat_wal.wal_sync` on 17.11
  (`docs/evidence/p7-io-gate1/probe.txt`).
- **Methods:** `methods: [fsync]` assumes `fdatasync` reaches FUSE as the `fsync` method. That
  was to be the R1 method check (48.10.3, not run).

### 48.3.6 The run's form

- **Sessions 6 to 9's EKS references** ran through the harness:
  `eks-run.sh experiment/scenario-run.sh --designated patroni-N <scenario> ref`
  (`p7-s6.md:23`, `p7-s7.md:23`, `p7-s8.md:115`, `p7-s9.md:94`).
- **The harness launches the load** as
  `LOADGEN_SEED=${SC_SEED} loadgen-run.sh --cp-arm steady <length>`
  (`infra/scripts/experiment/scenario-run.sh:679, 710`). `SC_SEED` is `seed: 20261105` from the
  scenario file (`scenarios/slow-recovers.yaml:8`). The form for `io-run.sh` would be
  `LOADGEN_SEED=20261105 EV_TAG=p7io loadgen-run.sh --cp-arm steady 300`.
- **The switchback:** the harness's gate item 1.4 switches to the designated member with
  `switchover.sh --candidate <designated>` while the control plane is idle in `log`
  (`scenario-run.sh:489-500`; designated from `--designated`, else `DESIGNATED_LEADER`, else
  `patroni-0`, at `:138, 143`).
  - `switchover.sh [--dry-run] [--candidate patroni-N]` is a script of its own
    (`infra/scripts/switchover.sh:35, 45, 52`) and is in `eks-run.sh`'s `ALLOWED` (line 25).
  - **It can be called on its own without editing `scenario-run.sh`.**
- **For the session prompt:** sessions 6 to 9 designated patroni-1 or patroni-2, never patroni-0.
  The member is chosen by zone under D330 and D334. 48.6.1's "the leader is `patroni-0`" would
  need the session's designated member instead.

**OFFLINE PASS was not printed:** stop rule 48.3 is MET (48.3.2).

## 48.4 to 48.10: not run

Stopped at 48.3 as it directs.
- **Not built:** `iochaos.sh`, `freeze-kill.sh --watch-io`, `io-run.sh`, `io_report.py`, the
  `eks-run.sh` change and their tests.
- **No `freeze-kill.sh` diff exists.**
- **`docs/checkpoints/p7-io-prediction.md` was not written.**
- **No kind runs:** R1 and R2 were not run, there are no `io_report` tables, and there is no W for
  an IO run.
- **k and rung 1** (48.9.1): k = 1, so rung 1 would be 80 / 1 = **80 ms**. That is within 5 to
  200, and already a multiple of 5.

## 48.11 Report, state and backup

**Files.**
- **Added:** this report.
- **Changed:** the brief (`a5e1e14`). No code was added or changed.

**State.** `fyp` was read only:
- the service code was read with `kubectl exec … cat` in the transaction pod;
- there is no IOChaos and no NetworkChaos (`chaos-objects-end.txt`).

**Docker record** (CLAUDE.md step 6):

| Record | Start (03:25:25Z) | End (03:28:03Z) |
|---|---|---|
| Docker Desktop process | pid 1417 | pid 1417 |
| `docker info` | `docker-desktop \| Docker Desktop` | `docker-desktop \| Docker Desktop` |
| `kind get clusters` | `fyp` | `fyp` |
| kind-fyp server | `https://127.0.0.1:37191` | `https://127.0.0.1:37191` |

- 48.10 says "its step 5 record". The record is CLAUDE.md's step 6; step 5 is the never-start
  rule. Both were followed.

**What would change the session prompt, or gate 2 itself:**
1. **The arm64 `toda`.** As long as `ghcr.io/chaos-mesh/chaos-daemon:v2.8.8` ships an x86-64
   `toda` in its arm64 variant, IOChaos cannot run on Graviton nodes. The options are the user's
   to rule on:
   - another Chaos Mesh version whose arm64 `toda` is aarch64, checked the same way;
   - x86-64 db nodes;
   - or no IO scenario on EKS.
2. **The pool cliff in 48.3.4** at the top of the band (`wallet_rw` shared by notification writes).
3. **The designated leader** is the session's member, not `patroni-0` (48.3.6).
4. **The rate** is about 35 transfers a second, not 50.

**Backup.** `docs/evidence/p7-io-gate2/` to `D:\Projects\FYP\Backup\p7-io-gate2-20261205\`:
- 21 files, with repository-relative paths, 61,939 bytes including the manifest;
- `MANIFEST.sha256` is inside the copy and beside it, as `p7-io-gate2-20261205.sha256`, whose
  sha256 is `02aee561…2785`;
- re-hash: 21 files, 0 mismatches; the source files match the manifest.

No push and no tag.

## Addenda

Added by correction 49 (7 Dec 2026). Nothing above is changed.

**A.1 `wal_sync_method`.**
- **Docker rule first:** CLAUDE.md, word for word, at 05:48:50Z (`docker-rule-corr49.txt`).
  - Step 2 `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` found pid 1417.
  - Step 3 printed `docker-desktop | Docker Desktop`.
  - Step 6 record: `kind get clusters` printed `fyp`, and the kind-fyp server was
    `https://127.0.0.1:37191`.
- **The read:** read-only on `fyp`'s leader. The leader was patroni-1, from `/cluster`. The output
  is in `docs/evidence/p7-io-gate2/wal-sync-method.txt`:

```
# 2026-12-07T05:48:58.802Z kind fyp, leader from /cluster: patroni-1
$ kubectl -n data exec patroni-1 -c patroni -- psql -U postgres -d postgres -X -c 'SHOW wal_sync_method;'
 wal_sync_method 
-----------------
 fdatasync
(1 row)
```

- **A second read-only query** in the same file: `select version()` returned
  `PostgreSQL 17.11 (Debian 17.11-1.pgdg13+2) on x86_64-pc-linux-gnu …`.
- **48.3.5's 5 Dec read** stays as it is labelled there: shown in the session, saved to no
  evidence file.

**A.2 Closure.**
- On 7 Dec 2026 the user closed the IO latency block. Gate 2 is NO-GO because chaos-daemon
  2.8.8's arm64 image ships an x86-64 `toda` (48.3.2).
- IO latency is recorded as attempted and stopped at gate 2.
- Nothing in correction 48 will be built. No IO session will run on EKS, and
  `p7-io-prediction.md` will not be written.
- The arm64 image pulled for 48.3.2 stays in Docker Desktop's store, and no command removes it.

**A.3 What the report corrected in the brief.** Recorded only; nothing is rerun.
- Transfers run at about 35 a second. 50 a second is the total request rate (48.3.4).
- The designated leader is the session's member, not `patroni-0` (48.3.6).
- The Docker record is step 6 of `CLAUDE.md` (48.11).
