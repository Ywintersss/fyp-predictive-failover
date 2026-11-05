# P4-S5 Phase A checkpoint: Load Generator source, image, CI and scripts

Written 2026-11-05. Branch `main`. The user pushed up to `6dc5730`, and `loadgen-image` built and pushed `fyp/loadgen:0.1.0-6dc5730`. The pin commit `25a6722`, this report, the notes entry and the annotated tag `p4-s5-a-image` are local only, and the user pushes them. The five commits after `23876e7` follow the Phase A review (Section 6, items 5 to 9).

## 1. Summary

Built, with no change to the cluster:

- `infra/loadgen/`: the Load Generator as its own uv project (D181). It has an open-loop integer schedule, seeded draws, one `httpx2` client per run with the D182 settings, send times stamped from httpcore2's trace, a separate writer task with fsync, an atomic manifest, a FastAPI server whose run routes answer only `127.0.0.1`, a CLI, and `loadgen report`.
- 30 tests that need no cluster. They pass, and a mutation check shows the outcome mapping and the trace stamp are guarded.
- The Dockerfile has a BuildKit SSH mount for the contract and the committed GitHub host key (fingerprint checked). It was built locally for both platforms and `self-check` passed on each. Nothing was pushed.
- `.github/workflows/loadgen-image.yml` puts the deploy key in an ssh-agent and runs the tests before the push.
- `pin-image.sh` learns `fyp/loadgen`. A values skeleton gives it a file to pin into (user decision).
- `clockwatch.py` and `switchover.sh` are committed. `routing-check.sh steady` now judges `wretr`.

### Commits

| Commit | Item | Subject |
|---|---|---|
| `65446a0` | 4a.1 | docs: P4-S5 Load Generator brief |
| `201603b` | A1 | loadgen: uv project, Python 3.13, contract over SSH at contract-v0.3.0 (D152, D155, D157, D181) |
| `85c9c39` | A2 | loadgen: package, open-loop schedule, trace-stamped client, writer, server and CLI (D109 to D111, D180, D182) |
| `d8b314d` | A3 | loadgen: tests without a cluster (schedule, draws, outcomes, trace stamp, writer, manifest, records) |
| `51e3e12` | A4 | loadgen: Dockerfile with a BuildKit SSH mount for the contract, committed GitHub host key (D124, D169, D184) |
| `1cfdc17` | A5 | ci: loadgen-image workflow; deploy key through an ssh-agent and BuildKit SSH mount, tests gate the push (D124, D184) |
| `8f69fb6` | A5 | image-change-filter.sh: header names every image workflow, not only Patroni |
| `36748f4` | A6 | pin-image.sh: fyp/loadgen -> loadgen loadgen.image.digest (D184) |
| `83da890` | A7 | clockwatch.py: wall-clock steps against the monotonic clock, committed from the step 4 evidence (D178) |
| `35a34b2` | A8 | routing-check.sh: steady also fails on a wretr change between the window's ends (D137, D146, D184) |
| `efa46dd` | A9 | switchover.sh: one Patroni switchover, complete when /cluster shows the new leader and the old leader streaming (D179, D184) |
| `23876e7` | A6 (user decision) | loadgen chart: values-local.yaml skeleton so pin-image.sh has a file to pin into (D184) |
| `dcf1339` | review | docs: P4-S5 context pass (D143) |
| `4bb4707` | review 1 | loadgen: requests cancelled at the end of a run are timeouts; report counts unexpected exceptions and gives an exit check 1 verdict (D109) |
| `8acffe3` | review 2 | loadgen report: send rate is (sent - 1) / span, since N sends span N - 1 intervals |
| `90c868f` | review 3 | loadgen: manifest records the client timeout per phase, with its semantics, read back from the live client (D182) |
| `6dc5730` | review, 3.10 | ci: loadgen test step records its Python version in the job summary |
| `25a6722` | Phase A end | loadgen: pin fyp/loadgen 0.1.0-6dc5730 (pin-image.sh), committed by me at the user's request |

## 2. Environment

| Item | Value |
|---|---|
| uv (WSL) | 0.11.26 at the start of 4a. Updated with `uv self update 0.12.19` on the user's instruction, so it is now **0.12.19**, the same as the image and the services' CI |
| Host Python for tests | uv-managed CPython **3.13.14** (`.python-version` `3.13`) |
| Image Python | **3.13.18** (base `python:3.13-slim-trixie@sha256:ae14d4ce…85d1`, same as the services) |
| uv in the image | `ghcr.io/astral-sh/uv:0.12.19@sha256:04d046b1…f424` (same as the services) |
| Resolved pins | wallet-contract 0.3.0 at `ddea2526…` (rev `contract-v0.3.0`), starlette 1.7.0, fastapi 0.141.1, pydantic 2.13.5, pydantic-core 2.46.5, httpx2 2.13.1, httpcore2 2.13.1, h11 0.16.0, uvicorn 0.54.0, prometheus-client 0.26.0, anyio 4.16.0, truststore 0.10.5 (an httpx2 dependency) |
| Cluster | kind `fyp`, rebuilt 2026-11-05 about 20:26 +08, all four releases at revision 1, untouched in this phase except read-only checks |
| Other tools | docker buildx v0.30.1-desktop.1, shellcheck 0.9.0, kubectl 1.36.2, helm 4.2.2; `yq`, `gh` and `actionlint` are still missing |

## 3. What was done

### 4a.3 Application repository at `p4-s3-backend` (`f27ae5f`), cloned read-only to `/tmp/p4s5-app.*` and deleted

- `services/Dockerfile`:
  - Base: `public.ecr.aws/docker/library/python:3.13-slim-trixie@sha256:ae14d4ce8771606477a81446e7ef429edd6762305fc50c84507c1041fa8285d1` (Python 3.13.18).
  - uv: `ghcr.io/astral-sh/uv:0.12.19@sha256:04d046b13e60d6bcec73cbc5e1cad25d680dea90c8573340950a0ac2d1aef424`.
  - Builder env: `UV_PYTHON_DOWNLOADS=never`, `UV_PYTHON=/usr/local/bin/python3.13`, `UV_COMPILE_BYTECODE=1`, `UV_LINK_MODE=copy`, `UV_PROJECT_ENVIRONMENT=/opt/venv`.
  - Build: `uv sync --frozen --no-dev --no-editable`. The final stage runs as uid 10001.
- `services/pyproject.toml` / `uv.lock`: `httpx2==2.13.1`, `uvicorn==0.54.0` (plain), `prometheus-client==0.26.0`. Starlette is pinned with `[tool.uv] constraint-dependencies = ["starlette==1.7.0"]`, not as a direct dependency.
- `self-check` is a subcommand of the `wallet-services` CLI. It prints sorted-key JSON (`python`, `wallet_contract`, `uvloop_importable`, `migrations`, `machine`, `failed`, `ok`) and exits 0 or 1. The workflow runs it per platform by manifest digest and checks it with `jq`.
- **Keep-alive:** the services call `uvicorn.run(..., loop="asyncio", http="h11", workers=1, access_log=False, lifespan="on")` with **no `timeout_keep_alive`**, so uvicorn 0.54.0's default of **5 s** applies (`uvicorn/config.py`: `timeout_keep_alive: int = 5`). The Load Generator uses `keepalive_expiry` **2.0 s** and records both values in the manifest.
- `wallet-services-image.yml`: same structure as here, plus a `test` job using `astral-sh/setup-uv@c771a70e6277c0a99b617c7a806ffedaca235ff9 # v9.0.0` with `version: "0.12.19"`. I checked that SHA with `git ls-remote --tags` (it is `refs/tags/v9.0.0`) and reused it.
- **`LoadgenStatus` (`contract/wallet_contract/models/loadgen.py`)** has `state` (`idle` / `running`), `run_id`, `ends_at`, `checked_at`. That fits `GET /runs/current` for the run state. It has no progress fields and nothing about the last run's ending, which `loadgen-run.sh` will need. So `/runs/current` returns `RunStatus(LoadgenStatus)`, which adds `started`, `finished`, `in_flight`, `last_run_id` and `last_end_reason`. A strict L1 client still validates it, because pydantic ignores the extra fields by default. L1's public path is `/api/loadgen/status` in the OpenAPI document. It is not served in this step.
- Other contract facts used: `RUN_ID_HEADER = "X-Run-Id"`, `REQUEST_ID_HEADER = "X-Request-Id"`, `new_run_id()`, `MONEY_IN_PATTERN`, and the error envelope `{"error": {"code": ...}}`.

### A1, A2, A3

- Layout: `infra/loadgen/{pyproject.toml, uv.lock, .python-version, .gitignore, loadgen/, tests/}`. The modules are `settings`, `workload`, `schedule`, `client`, `records`, `writer`, `run`, `server`, `cli`, and also `metrics` and `report`.
- **End-to-end on the host** (scratch under `/tmp`, deleted): `loadgen serve` against a 20 ms stub, `start --seconds 5 --rate 50 --meta-stdin`, a second `start` (409), `status`, `stop` when idle (409), `/metrics`, and `report`. The run had 250 rows, `seq` 0..249 contiguous, rows matching the manifest, lag p50 1.37 ms, p99 2.89 ms, max 3.75 ms (host timing, not a measurement), and every outcome `ack`.
- **SIGTERM mid-run:** uvicorn shut down gracefully. The run ended with `end_reason: stopped`, 152 slots fired, 152 rows written and 152 lines on disk.
- **Tests:** `uv run pytest -q` gives `30 passed in 8.43s` (`…-p4s5-a-static-checks.txt`). They cover:
  - the schedule's integer arithmetic over 30,000 slots at rates 50, 3, 7 and 1000;
  - in-order and never-early firing, a late schedule sending at once, and stop;
  - seed determinism; amounts against `MONEY_IN_PATTERN` and within 1.00 to 100.00; sender never equal to receiver; a 70% share over 30,000 draws;
  - outcomes for 201, 200, 404, 409, 422, 500, 503 and a non-JSON 502; for ReadTimeout, PoolTimeout, ConnectTimeout, ConnectError and RemoteProtocolError; a real refused connect (`sent_mono_ns` null), a real read timeout and a real pool timeout (null send);
  - the trace stamp: 3 requests through a 2-connection pool to a 0.5 s stub, where the third's stamp is at about 0.5 s and every `done - sent` is at least 0.4 s;
  - client settings read back; a full run against the stub; a stopped run losing no rows; fresh uuid4 transfer IDs and the contract body; `AckRecord` field order and `extra="forbid"`; the atomic manifest under a failing `os.replace`; the run routes returning 403 for `10.244.0.9` and 200 for `127.0.0.1`.
- **Mutation check** (`…-p4s5-a-mutation.txt`, each mutant reverted with `git checkout`):

| Mutant | Result |
|---|---|
| 4xx counted as `server_error` | 3 failed |
| timeouts counted as `conn_error` | 5 failed |
| send stamped before the request (pool wait hidden) | 3 failed |
| stamp at `receive_response_headers.started` | **survived**: an equivalent mutant, because that event fires microseconds after the request is written |
| stamp at `receive_response_headers.complete` (after strengthening the test) | 2 failed |
| stamp at `response_closed.started` | 1 failed |
| send stamped before the request, rerun | 3 failed |

  I made the trace test stronger by adding the `done - sent >= 0.8 x delay` assertion and folded it into the A3 commit before any push.

### A4

- `github_known_hosts` holds the `ssh-ed25519` line from `https://api.github.com/meta`. `ssh-keygen -lf` gives `256 SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU github.com (ED25519)`, which matches the brief.
- **Local builds:** I built `linux/amd64` (27 s) and `linux/arm64` under QEMU (2 min 26 s) with `--ssh default`, using a temporary ssh-agent holding the user's own key on a socket under `/tmp`. The agent was killed, and the images were removed afterwards. Nothing was pushed.
  - `self-check` passed on both platforms (`machine` x86_64 and aarch64): python 3.13.18, wallet_contract 0.3.0 at `ddea2526…` and `contract-v0.3.0`, seed 1 `b26e716d-611b-5249-80e3-ef020da47b16`, starlette 1.7.0, `uvloop_importable` false.
  - The final stage runs as uid 10001 and has GNU tar 1.35, no git and no ssh. `LOADGEN_REVISION` is baked in. The history shows no key material. User `10001:10001`, `ENTRYPOINT ["loadgen"]`, `CMD ["serve"]`, about 49 MB.
  - With `--read-only --cap-drop ALL --security-opt no-new-privileges`, `/healthz` answers 200, `POST /runs` from the host answers 403, `/metrics` serves 46 `loadgen_` lines, and `loadgen status` through `docker exec` works.

### A5

- I parsed the workflow with PyYAML and ran shellcheck over all ten `run:` blocks: clean. actionlint is not installed.
- Every action is pinned by SHA: checkout v5.1.0, configure-aws-credentials v6.3.0, setup-qemu v4.4.0 and setup-buildx v4.4.1 (all as in the PgBouncer workflow), plus setup-uv v9.0.0.
- I checked locally that the tag expression gives `0.1.0` and that `printf '%s\n' "$KEY" | ssh-add -q -` loads a key from stdin. That check used a throwaway key that was generated for it and then deleted.
- `image-change-filter.sh HEAD~8 HEAD infra/loadgen` returns `build`.

### A6 to A9

- A6: the row was added and `pin-image.sh` was not run. I ran its awk program on a copy of the skeleton with a fake digest. It wrote the two comment lines and the digest under `loadgen.image`.
- A7: `clockwatch.py 40 <file>` printed one forward step of +0.064 s and wrote the same three lines to the file. A missing or non-positive SECONDS exits 2.
- A8: `routing-check.sh steady 30` gave PASS with `wretr=0` on all six servers (`…-p4s5-a-steady-30.txt`). The script's verdict awk, run on fabricated tables, fails a server whose `wretr` goes from 0 to 3 (exit 1) and passes when it is unchanged. `stats` output is unchanged.
- A9: `switchover.sh --dry-run` gave leader patroni-2, candidate patroni-0, runner patroni-1 (`…-p4s5-a-switchover-dry-run.txt`). `--candidate patroni-1` swaps the runner. `--candidate patroni-2` (the leader) is refused, and a bad flag exits 2. `patronictl switchover --help` in the container lists `--leader/--primary`, `--candidate` and `--force`. **No switchover was issued.**

### 3.10 CI and pin

From the `loadgen-image` run's job summary on the push of `6dc5730` (pasted by the user), then checked against the registry by me.

| Item | Value |
|---|---|
| Commit built | `6dc573054fd0fcab70513278c42b7ecc39777e66` (`origin/main`) |
| Test step Python | **3.13.15** (uv 0.12.19), from the summary line `Test step Python: 3.13.15 (uv 0.12.19)`. Locally it is 3.13.14, and in the image 3.13.18 |
| Test step result | passed (the build step ran after it, so the gate held). The pytest count was not pasted. Locally it is 34 passed |
| Tag | `0.1.0-6dc5730` (`project.version` 0.1.0) |
| **Index digest** | `sha256:bc66f88708f7ce4bb7016e6d6286d921ba5257dc12b3c1d3a6063aa5b047e24f` |
| linux/amd64 | `sha256:9bbd1058c2ee7f924419a51aa7f89dd8ac845ff3136aa99dc13a07a0aeb09e0e`. `self-check` ok: python 3.13.18, wallet_contract 0.3.0 at `ddea2526…` (`contract-v0.3.0`), seed 1 `b26e716d-611b-5249-80e3-ef020da47b16`, starlette 1.7.0, uvloop false |
| linux/arm64 | `sha256:ed54482eb91596eab99a18f90160f6a90d3189adbf2c9164033e4de7f763d88b`. `self-check` ok, the same values, machine aarch64 |

**Registry check (`docker buildx imagetools inspect`, read-only):**
- The tag resolves to the index digest above, `application/vnd.oci.image.index.v1+json`.
- The raw index read by digest hashes back to that digest.
- It lists linux/amd64 and linux/arm64 with the digests above, plus two attestation manifests.
- Both platform images have user `10001:10001`, label `org.opencontainers.image.revision` and `LOADGEN_REVISION` equal to `6dc5730…`.

**Pin:** the user ran `infra/scripts/pin-image.sh fyp/loadgen 0.1.0-6dc5730`. The diff replaces `digest: ""` under `loadgen.image` with the two pin comment lines and `digest: sha256:bc66f887…e24f`. Nothing else changed. I committed it at the user's request (`25a6722`).

## 4. Results against this brief's Phase A checks

| Check | Result | Evidence |
|---|---|---|
| 4a.1 brief committed alone | pass | `65446a0` |
| 4a.2 uv generation matches the image | pass (after update to 0.12.19) | Section 3 |
| 4a.3 app repo read, clone deleted | pass | Section 3 |
| A1 project, pins as the services | pass | `uv.lock` |
| A3 tests pass without a cluster | pass, 34 tests after the review changes (30 before) | `…-p4s5-a-static-checks.txt` |
| A3 mutation check, outcomes and trace stamp | pass | `…-p4s5-a-mutation.txt` |
| A4 host key fingerprint | pass | Section 3 |
| A4 tar in the final stage | pass | Section 3 |
| A4 local build and `self-check` on both platforms | pass | Section 3 |
| A5 workflow static checks | pass (actionlint not run) | Section 4 |
| A8 `steady` judges `wretr` | pass | `…-p4s5-a-steady-30.txt` |
| A9 `switchover.sh --dry-run` | pass | `…-p4s5-a-switchover-dry-run.txt` |
| CI build, tests, per-platform `self-check` | pass | Section 3.10 |
| User runs `pin-image.sh fyp/loadgen <tag>` | pass | `25a6722`, Section 3.10 |

## 5. Choices the brief did not fix

1. **1xx and 3xx responses** count as `rejected`. They are not an acknowledgement and not a 5xx. The exit check's "zero rejected" would flag them either way.
2. **`keepalive_expiry` 2.0 s**: the brief requires less than half of the server's 5 s.
3. **100 ms lead between the start manifest and slot 0** (`START_LEAD_NS`), so the fsync of the start manifest never makes the first slots late. The manifest records `clocks.schedule_start_mono_ns`, and `scheduled_at` is derived from it.
4. **`/runs/current` returns `RunStatus`**, which is `LoadgenStatus` plus progress and the last run's end reason (Section 3). `POST /runs` returns 201 with `run_id`. Stop returns 202. Both refuse with 409.
5. **End of a run:** requests still open 45 s after the schedule ends (four per-phase timeouts plus 5 s) are cancelled and recorded, so `seq` stays contiguous. *Changed in review:* they are now `timeout` / `CancelledAtRunEnd`, not `conn_error` (Section 6, item 5). Any unexpected exception in a request is recorded as `conn_error` with its class name, never as a lost row, and the report counts it separately.
6. **SIGTERM:** the server stops an active run and waits up to 20 s, so the manifest normally ends `stopped`. A `helm upgrade` during a run is still forbidden (mistake 9), because the run ends early.
7. **Report:** percentiles are nearest-rank. *Changed in review:* the send rate is (sent - 1) divided by the `sent_mono_ns` span (Section 6, item 6). Before, it was the brief's sent / span, which read 50.21/s for the 5 s host smoke run. Requests that were never sent are ordered by `scheduled_mono_ns` in item 6. `--json` prints the same figures for Phase B's driver. It exits 1 if any line fails validation.
8. **Metrics** use their own registry, so there are no default process metrics. Every label combination is created at zero.
9. **CI placement of the tests:** they run as a step in the `build` job, before the build and with the same agent, rather than as a separate job. The brief says "a test job step … with the same agent", and the agent lives inside one job.
10. **`switchover.sh`:** the 60 s limit counts from the moment the command is issued. It needs exactly three members and one leader.
11. **`routing-check.sh`:** `stats_table` also saves the raw CSV beside its table, so `steady` reads `wretr` from the same stats read as the other counters. `stats` mode writes this file too, inside the script's temp dir, but its output is unchanged.
12. **Builder `apt-get install git openssh-client`** is not version-pinned, as is usual for Debian packages. They are in the builder stage only.
13. `starlette==1.7.0` is a direct dependency, as the brief's A1 lists it. The services use a uv constraint instead. The effect is the same.
14. `infra/loadgen/.gitignore` covers `.venv/`, `.pytest_cache/` and `__pycache__/`.

**Review outcome:** the reviewer accepted the values skeleton, `keepalive_expiry` 2.0 s, `RunStatus` extending `LoadgenStatus`, tests inside the build job, and every other choice in this section. Choices 5 and 7 were changed as Section 6 describes.

**How unexpected exceptions are told apart:** a `conn_error` whose `error_code` is not the name of an `httpx2.RequestError` subclass (`client.is_unexpected_exception`). `CancelledAtRunEnd` is a `timeout`, so it is never counted as one.

## 6. Deviations from this brief

1. **uv was updated by me**, with `uv self update 0.12.19`, after I stopped and asked as 4a.2 says (the user chose this option).
2. **`infra/charts/loadgen/values-local.yaml` skeleton in Phase A** (`23876e7`), approved by the user. Without it, the Phase A step "the user has run `pin-image.sh fyp/loadgen <tag>`" would fail, because `pin-image.sh` exits 1 when the values file is missing. It holds only `loadgen.image.digest: ""` and the D173 placement block. Chart.yaml, values.yaml and the templates come in Phase B.
3. **A3 commit amended before push** to fold in the stronger trace assertion (Section 3).
4. **Local image builds** used a temporary ssh-agent holding the user's own key. They were never pushed, and the images were deleted. The brief does not mention local builds. They checked the Dockerfile, tar and both platforms before CI.
5. **Review 1, cancelled requests are `timeout`** (`4bb4707`). The brief leaves this case open. The service may still commit a request cancelled at the end of a run, so its outcome is unknown: the D109 `timeout` case (a possible late commit), not `conn_error`. Tests: `test_requests_cancelled_at_run_end_are_timeouts` (drain limit patched to 0.3 s, stub delay 5 s; all 10 rows are `timeout` / `CancelledAtRunEnd`, `seq` contiguous). Recording `conn_error` again makes it fail.
6. **Review 1, unexpected exceptions get their own line** (`4bb4707`). `loadgen report` prints `unexpected exceptions: N` with their codes. The report also prints an **exit check 1 verdict**, with one line per criterion of brief Section 7 item 1, plus `zero unexpected exceptions`. The verdict fails if N > 0. Tests: `test_unexpected_exceptions_are_counted_and_fail_exit_check_1` (a mock transport raises `RuntimeError` on every tenth request; 5 counted and the verdict fails) and `test_unexpected_exception_keeps_its_class_name`. Counting every `conn_error` as unexpected makes 2 tests fail.
7. **Review 2, send rate over N - 1 intervals** (`8acffe3`). The brief's "sent requests divided by the span" was off by one. No committed test expected 50.21/s, because that figure came from the host smoke run. So I added `test_send_rate_counts_intervals_not_sends` (50 sends exactly 20 ms apart must give exactly 50.0/s; the old formula fails it), and the full-run test now checks a rate within 1/s of 50.
8. **Review 3, timeout per phase** (`90c868f`). The manifest's `client.timeout` is now `{"connect": 10.0, "read": 10.0, "write": 10.0, "pool": 10.0, "semantics": "per phase, not a total deadline"}`. The four values are read back from the live client (a `TimeoutSettings` model with `extra="forbid"`), and the semantics string is fixed. The tests check the read-back and the JSON on disk.
9. **Python version in the CI summary** (`6dc5730`). This was not asked for. I added it so that Section 3.10 records the test step's Python patch as printed, not as inferred from uv's download log.

## 7. Findings that may affect the register or later steps

1. The services do not set `timeout_keep_alive`, so they depend on uvicorn's default (5 s). If a later services image sets it, the manifest's `server_keepalive_s` and `KEEPALIVE_EXPIRY_S` must follow.
2. CI's test step ran on uv-managed Python **3.13.15** (uv 0.12.19), the host on 3.13.14, and the image on 3.13.18. `==3.13.*` admits both. The image's own Python is checked by `self-check`.
3. Today's host clock steps are small and forward-only (+0.05 to +0.07 s), as the context pass found.
4. `LoadgenStatus` alone cannot tell a script how the last run ended. If L1 should carry that, it is a contract change for the application repository.
5. **For Phase B (from the review):** the StatefulSet sets `terminationGracePeriodSeconds: 30` explicitly. That covers the server's 20 s stop wait on SIGTERM (`SHUTDOWN_WAIT_S`) plus the final manifest write, instead of relying on the default.

## 8. What the user must do next

1. Push `main` and the tag: `git push origin main p4-s5-a-image`. The push changes only the chart values and docs, so `loadgen-image` does not run (its path filter is `infra/loadgen/**`).
2. Reply to start Phase B: the `loadgen` chart, the bootstrap step, `loadgen-run.sh`, then the install and the 60 s smoke run. The StatefulSet will set `terminationGracePeriodSeconds: 30` (Section 7, item 5).
