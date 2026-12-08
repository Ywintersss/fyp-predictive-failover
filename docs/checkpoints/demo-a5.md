# Demo console package A5: Experiment Control API (Parts 1 and 2)

Stop report, 8 Dec 2026, Claude Code in WSL, infrastructure repository,
worktree `../fyp-predictive-failover-a5`, branch `demo/a5`.
Scope: brief A5 v1.0 Part 1 (items 1 to 7), plan v1.3 Sections 4.3, 5, 9,
with the user's answers of 8 Dec to the conflict list (items 1 to 11 and the
note from A4). Part 2 (image, CI, chart, RBAC, scripts) has not started.

## 0. Records

- `git worktree list` at the start: main `129dbc8`; `demo/a1`
  (`../fyp-predictive-failover-a1`, `d423406`); `demo/c1`
  (`../fyp-predictive-failover-c1`, `2159396`). The worktree was created
  after the answers, from main at `a3f3f1e` (main had moved on: A1 merged).
- Plan on main: v1.3. Contract tag: `git ls-remote --tags` shows
  `contract-v0.4.0` (peeled `9ab12cbf79a8`).
- Docker rule record. Start (02:03:57Z): `ps` found
  docker-desktop-user-distro (pid 1010); `docker-desktop | Docker Desktop`;
  `kind get clusters`: `fyp`; kind-fyp server `https://127.0.0.1:37191`.
  End (02:14:30Z): the same three values. No other docker, kind or
  cluster command was run; the kind cluster was not touched.
- No AWS, Cloudflare or Vercel call. Network use: `uv sync` (PyPI and the
  contract over SSH from GitHub) and `git ls-remote`.
- Commits: `eea8b90 demo-a5/1` (package), `326c749 demo-a5/2` (tests),
  and this report with the dev note, alone. No push, no tag, no merge.
- Untracked in the main folder and not touched: `CLAUDE.md`.

## 1. What was built (`infra/demo/`)

uv project `fyp-demo-control` 0.1.0, Python 3.13. Entry point `demo-control`
(`demo_control.main:main`).

| Dependency | Pin | Why |
|---|---|---|
| wallet-contract | git+ssh tag `contract-v0.4.0` (lock: `9ab12cbf`) | models, errors, `error_responses` (D370) |
| starlette | 1.7.0 | as loadgen (D157) |
| httpx2 | 2.13.1 | repository HTTP client (D182); Starlette's TestClient also uses it, so plain httpx is not needed |
| uvicorn | 0.54.0 | plain, no uvloop (D159) |
| dev: pytest, ruff | 9.1.1, 0.17.6 | loadgen's and analysis's pins |

There is no dependency log in this repository (answer 3); the reasons are
comments in `pyproject.toml`. FastAPI comes with the contract (0.141.1 in the
lock).

| Module | What |
|---|---|
| `settings.py` | `DEMO_TARGET` incluster, eks or kind (default incluster), and per-target defaults (table in 1.1) |
| `keyguard.py` | key file read on every keyed request, whitespace stripped, `hmac.compare_digest`; 5 wrong keys within 60 s locks every keyed route for 60 s |
| `app.py` | the seven routes; the contract's validation-error handler copied; 500 handler with the envelope; decorators copied from the contract's stubs |
| `runner.py` | lock, run folder, `demo-run.sh` child, stdout parser, fault, abort, exit handling, recovery integration, shutdown |
| `recovery.py` | the four read-only checks, run together |
| `live.py` | the live cache and its 1 s reader |
| `portforward.py` | laptop only: `kubectl port-forward svc/loadgen`, kept alive |
| `procs.py` | short commands with a timeout (SIGTERM to their group on timeout) |

### 1.1 Settings

| Variable | incluster | eks, kind (laptop) |
|---|---|---|
| `DEMO_KEY_FILE` | `/var/run/demo-key/key` | `~/.fyp-demo-key` |
| `DEMO_LOADGEN_URL` | `http://loadgen.experiment.svc.cluster.local:8080` | `http://127.0.0.1:<DEMO_PF_PORT>` |
| `DEMO_PF_PORT` | not used | 18080 |
| `FYP_REPO_ROOT` | `/opt/fyp` | the checkout the package is in |
| `DEMO_EVIDENCE_ROOT` | `<repo root>/docs/evidence` | same |
| `DEMO_RUN_SCRIPT` | `<repo root>/infra/scripts/experiment/demo-run.sh` | same (kind); eks always uses `eks-run.sh experiment/demo-run.sh` |
| `DEMO_BIND`, `DEMO_PORT` | 0.0.0.0, 8080 | 127.0.0.1, 8090 |
| `FYP_CLUSTER` | from the chart (A4's request), passed on | same |
| `EKS_KUBECONFIG` | not used | `~/.kube/fyp-eks` (eks only) |

A bad `DEMO_TARGET`, `FYP_CLUSTER` (not kind or eks) or port: exit 2.

### 1.2 Routes

| Route | Answers as built |
|---|---|
| `GET /healthz` | 200 `ok`, always, also during the startup check; not in openapi.json |
| `GET /api/demo/status` | 200 `DemoStatus` |
| `GET /api/demo/live?after_s=` | 200 `LiveFeed` from the cache; 404 `DEMO_NOT_RUNNING` unless a run is held, its phase is warming_up to reporting, and the cache has had one good read; 422 for a non-integer `after_s` |
| `GET /api/demo/auth` | 204; 401 `DEMO_BAD_KEY`; 429; 422 |
| `POST /api/demo/runs` | 202 `DemoStatus` (phase preparing); 409 `DEMO_BUSY`; 503 `DEMO_BLOCKED`; 500 `INTERNAL_ERROR` if the script cannot be started; 401, 429, 422 |
| `POST /api/demo/runs/current/fault` | 202; 409 `DEMO_WRONG_PHASE` outside fault_armed, when pressed already, or after the fault deadline; 401, 429, 422 |
| `POST /api/demo/runs/current/abort` | 202; 409 `DEMO_NOT_RUNNING` when no child is running or the phase is idle, blocked or resetting; 401, 429, 422 |

Order on a keyed route: FastAPI's header and body validation (422) first,
then the lockout (429), then the key (401), then the route. Every error is
`make_error(...)` in a JSONResponse, so each has a fresh UUID `request_id`.
The 422 message names fields only (`header.X-Demo-Key: Field required`),
never values.

### 1.3 The key

- Correct key: file content and the header value, both stripped, equal under
  `hmac.compare_digest`.
- No file, or an empty one: every keyed route 401 with "No demo key is
  configured on the server."; `/api/demo/status` message ends "No demo key is
  configured, so the controls are refused." Not counted toward the lockout.
- Wrong key: 401, counted. The fifth wrong key inside 60 s is still a 401;
  from then on every keyed route answers 429 for 60 s, a correct key
  included. After that the count starts from zero.
- Missing header: 422, not counted, also during a lockout.
- Nothing logs a key. The log line for a wrong key is "wrong demo key".

### 1.4 The runner

- Start: busy -> 409; blocked -> 503 with the blocked message; arm and
  scenario checked again against the fixed lists; report, milestones,
  run ID, end reason, message and live cache cleared; folder
  `<evidence root>/demo/<YYYYMMDDTHHMMSSZ>-<4 hex>/` created (must not exist);
  child started; phase preparing.
- The child: `asyncio.create_subprocess_exec`, `start_new_session=True`
  (its own process group, pgid = its pid), stdin `/dev/null`, stdout a pipe
  (line limit 1 MiB), stderr appended to `<run_dir>/demo-run.log`, cwd the
  repository root.
- Stdout lines: as plan 5.3 item 1. A phase line must name one of preparing
  to resetting and carry a timezone-aware `at`; `phase_since` is that `at`.
  A phase line's `message`, or an error line's, becomes `message`. Phase
  lines before the run_id line are taken (answer 1). A run_id must match
  `^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$`. A report line must validate as
  `DemoReport`. Anything else: one warning in the API log and
  `demo-control: ignored stdout line: <line>` in the run's log; the run goes on.
- Milestones: one per kind, the later line replacing the earlier; listed in
  time order. `t_inj_s = round(at - injection, 3)` once an injection line
  has arrived, for every milestone held, including those that came before
  it; null until then. The injection line also sets `fault_injected` at its
  `at`.
- `fault_enabled`: a run is held, phase fault_armed, the fault not pressed,
  and the deadline not passed. `fault_deadline` = the fault_ready
  milestone's `at` + 180 s.
- Fault: creates `<run_dir>/inject` with `O_CREAT|O_EXCL` once. The API adds
  no milestone; the script sends `fault_pressed`.
- Abort: `os.killpg(pid, SIGTERM)`; the phase stays as the script reports
  it; `message` becomes "Abort requested; the run is stopping and resetting."
  until the script sends another.
- Exit: 0 completed, 1 error, 2 gate_failed, 3 aborted, anything else
  (including death by a signal) error, with the exit in `message`. After any
  exit other than 0 or 2, one recovery check runs before the phase leaves the
  run (answer 5); a finding gives blocked, otherwise idle. The lock is
  released after that check. The report stays until the next Start.
- Shutdown (uvicorn's lifespan end, e.g. SIGTERM to the pod): SIGTERM to a
  running group, wait up to 30 s, then leave it to plan 5.3 item 5's safety
  limits. The API never sends SIGKILL. uvicorn's graceful timeout is 40 s;
  the chart's termination grace period must be above that (Part 2).

### 1.5 Recovery check

At startup the phase is blocked with "Startup check in progress", answered at
once; Start gets 503 with that message (answer 6). The first round starts at
startup; then a round every 30 s while blocked and no run is held. All four
checks run concurrently:

| Check | Command | Clear when |
|---|---|---|
| NetworkChaos | `netchaos.sh check` | exit 0 (it lists every namespace, data included) |
| Frozen member | `freeze-kill.sh --check patroni-0`, `-1`, `-2` | exit 0 and `CHECK: PASS` |
| L1 | `GET <loadgen>/api/loadgen/status` | `state` idle |
| Control plane | `cp-ctl.sh status` | last JSON line of stdout has `http_status` 200 and `body.armed` false |

The message is "Blocked: " plus one entry per finding or failed check, joined
by "; ", for example "patroni-2: CHECK: FAIL target cgroup.events shows
frozen 1 (a frozen container is cleared only by freeze-kill.sh
--kill-frozen)". Each script has a 150 s timeout. Environment: incluster
`FYP_TARGET=incluster`, kind `FYP_TARGET=kind`, both with `FYP_REPO_ROOT`;
eks runs each through `eks-run.sh <script>`.

**AWS calls per recovery round in eks mode (answer 4): 21.** `eks-run.sh`
runs 5 times (netchaos check, 3 freeze checks, cp-ctl status), and each
runs `lab_guard`: `aws sts get-caller-identity` and
`aws eks list-clusters`, 10 calls. kubectl talks to the API server 11 times:
netchaos `get networkchaos -A` 1, freeze-kill `--check` 3 each (get pod,
list daemon pods, exec), cp-ctl status 1. The EKS kubeconfig is written by
`aws eks update-kubeconfig` (`eks-up.sh:142`), so each kubectl process
runs `aws eks get-token`, 11 calls. More if `netchaos.sh`'s read retries.
L1 goes through the port-forward (no AWS call per round). While blocked,
that is one round every 30 s, about 42 AWS calls a minute. The startup round
and the check after a failed run are one round each. kind and incluster
modes make none.

### 1.6 Live cache

Reader task per run: every 1 s while the phase is warming_up to reporting,
`GET <loadgen>/api/loadgen/live` with `after_s` = the highest second held (no
`after_s` before the first good read), timeout 2 s. Seconds are merged by
`t_s`; samples and totals replaced. A read that fails (HTTP error, not 200,
not a `LiveFeed`) keeps the cache. A feed for a run ID other than the
script's is ignored. The route filters the cache by the caller's `after_s`.

### 1.7 Port-forward (eks, kind)

`kubectl -n experiment port-forward --address 127.0.0.1 svc/loadgen
<DEMO_PF_PORT>:8080`, restarted 2 s after it exits. eks: `KUBECONFIG` =
`EKS_KUBECONFIG`; refused unless the file exists and its server matches
`*.eks.amazonaws.com`. kind: `KUBECONFIG` if set, else
`kind get kubeconfig --name fyp` into a private temporary file, removed on
stop; refused if the server is an EKS endpoint. A refusal is logged and
retried every 2 s; meanwhile L1 cannot be read, so the API stays blocked.

## 2. Tests

`cd infra/demo && uv run pytest`: **50 passed** (about 4.5 s; three
consecutive runs, all 50). `uv run ruff check .`: All checks passed.

| File | Cases | What |
|---|---|---|
| `test_routes.py` | 11 | healthz during the startup check; status "Startup check in progress" and Start 503 with it; idle answers of every route; 422 envelopes for bad bodies and `after_s` (no `detail`); fresh request IDs; missing key 422 on all four keyed routes, 12 times, not counted; 5 wrong keys then 429 on all four routes with the correct key, still 429 at 59.9 s, 204 at 60 s, count restarted; wrong keys spread over more than 60 s never lock; missing and wrong keys mixed; no key file and empty file 401 (not counted) and the status message; key file changed between requests; no key in any body or log line |
| `test_run.py` | 13 | full run from Start to idle (phase lines before the run ID; fault_armed; deadline = fault_ready + 180 s; t_inj_s null before the injection; 409 on a second Start; fault 202 then 409; t_inj_s after the injection for milestones held before it; negative t_inj_s; promotion replaced; milestones in time order; report; arguments, environment, cwd and log; report kept until the next Start, which clears it); fault in preparing; abort when idle; abort kills the group (a grandchild `sleep 300` ends) and ends as aborted, with the recovery check; abort refused while resetting; fault deadline passed; exit 1 with an error line; exit 1 with a finding (blocked, then Start 503); exit 2 (no recovery check); exit 7; 9 kinds of malformed line; a script that cannot start; shutdown sends SIGTERM and the child exits 3; the fixture report validates as `DemoReport` |
| `test_recovery.py` | 14 | all clear (the five calls, `FYP_TARGET=incluster`); each of the four findings; each of the four checks failing; a missing script; eks through `eks-run.sh` (5 calls, cp-ctl's JSON found after the wrapper's header lines); the controller blocked by a finding, Start 503, then unblocked by the next round; a check raising an exception; no destructive mode in the module |
| `test_live.py` | 2 | merge, repeated second replaced, `after_s` sent and kept through failed reads and a foreign run, route filtering, cache kept through failed reads, 404 in preparing, before the first good read and after the run; unit test of view and of a new run ID clearing the cache |
| `test_portforward_settings.py` | 7 | kind: restarted after exit, one `kind get kubeconfig`, private file removed; kind refuses an EKS server; eks refuses without its kubeconfig and with a non-EKS server, then runs with `KUBECONFIG=EKS_KUBECONFIG` and never calls kind; settings defaults per target, eks argv through `eks-run.sh experiment/demo-run.sh`; three bad settings |
| `test_openapi.py` | 3 | the six `/api/demo/*` path items equal the contract app's exactly (`/healthz` excluded); every schema component equal to the contract's; response models are the contract's `DemoStatus` and `LiveFeed` classes and the three POSTs are 202 |

Fakes: `tests/fake-demo-run.sh` (runs a plan file: emit, stderr, sleep,
wait_inject, child, exit; TERM trap prints resetting and exits 3);
`tests/fake-scripts/` (netchaos.sh, freeze-kill.sh, cp-ctl.sh, eks-run.sh,
driven by `FAKE_*` variables); `tests/fake-bin/` (kubectl, kind); L1 and the
live route through `httpx2.MockTransport`.

A smoke run of the real entry point (`uv run demo-control`, incluster
settings pointed at the fake scripts, port 18999, Load Generator URL
unreachable): healthz 200, status blocked with the L1 finding, auth 204,
clean shutdown on SIGTERM, the key absent from the log.

Not tested before I1: the real `demo-run.sh` (A4's) and its timings; the
real A3 scripts' outputs in the checks (the fakes copy their documented
lines: `CHECK: PASS` and `CHECK: FAIL ...`, cp-ctl's `{"http_status",
"body": {"armed", ...}}`); a real port-forward and the real Load
Generator's live route (A2); the pod's ServiceAccount; uvicorn under the
pod's SIGTERM with a run in progress; the 21 AWS calls on EKS.

## 3. Deviations

1. After an exit other than 0 or 2, one recovery check before idle (answer 5).
2. Nothing waits for the startup check: blocked, "Startup check in progress"
   (answer 6).
3. Fault is refused (409 `DEMO_WRONG_PHASE`) once the deadline has passed,
   even if the script still reports fault_armed.
4. The NetworkChaos check is `netchaos.sh check`, which lists every
   namespace: a NetworkChaos anywhere blocks, not only in data.
5. `freeze-kill.sh --check` fails for reasons other than a freeze (patroni
   not PID 1, no daemon on the node). Each such failure blocks with its
   `CHECK: FAIL` line, as a failed check.
6. L1: any state other than idle blocks, whatever its `mode`.
7. A no-key-file 401 does not count toward the lockout (nothing to guess).
8. A request for an unknown path keeps FastAPI's default 404 or 405 body:
   the contract has no code for it. Unhandled exceptions answer 500
   `INTERNAL_ERROR` in the envelope.
9. ruff 0.17.6 is a dev dependency with line length 120, as `infra/analysis`.
10. Live feed answers for another run ID are ignored once the script has sent
    its run ID.

## 4. Facts for the next package (A4, A5 Part 2, I1)

1. **How the API calls demo-run.sh.**
   incluster and kind: `<repo root>/infra/scripts/experiment/demo-run.sh
   --arm <arm> --scenario <scenario> --dir <run_dir> --fault-timeout-s 180`.
   eks: `<repo root>/infra/scripts/eks-run.sh experiment/demo-run.sh` and the
   same arguments. No `--designated`. Environment: the API's own, plus
   `FYP_REPO_ROOT` (always), `FYP_CLUSTER` (when the API has it),
   `FYP_TARGET=incluster` or `kind` (eks: removed; `eks-run.sh` exports
   `eks`). cwd: the repository root. stdin: `/dev/null`. Own process group.
2. **Run folder.** `<repo root>/docs/evidence/demo/<YYYYMMDDTHHMMSSZ>-<4 hex>/`
   (UTC at Start), created empty by the API before the child starts. The
   API writes `demo-run.log` (the child's stderr and the API's own
   `demo-control:` notes: ignored lines, the exit) and `inject` (empty, on
   the fault route). Everything else in the folder is the script's.
3. **Milestones to t_inj_s.** `t_inj_s = round((milestone.at -
   injection.at).total_seconds(), 3)`, computed on every status read from
   the latest injection line; null while no injection line has arrived.
   Times are the script's own `at` values, so a milestone that arrives late
   (exec latency on EKS) still lands at its own time.
4. **What the parser needs from demo-run.sh** (A4): every `at`
   timezone-aware ISO 8601 (`Z` or an offset; naive times are refused);
   phases only preparing to resetting (the API owns idle and blocked);
   milestone kinds only the contract's 11; send `injection`, not a
   `fault_injected` milestone, for the anchor; send `fault_pressed`
   yourself; one JSON object per line, under 1 MiB.
5. **Set the TERM trap before the first line of output.** A SIGTERM that
   arrives before the trap kills bash with signal 15; the API records
   `error` and runs the recovery check (seen in a test with the fake).
6. Abort is refused while the script reports resetting, so the trap is not
   sent a second SIGTERM by the API during the reset. It may get more than
   one before that (two presses).
7. The recovery check calls `netchaos.sh check`, `freeze-kill.sh --check
   patroni-N` and `cp-ctl.sh status` in the pod, and L1 over HTTP. Part 2's
   RBAC must allow those; they are already rows of A3's inventory.
8. In laptop modes the API needs the port-forward's local port (18080) free.

## 5. Requests to other packages

1. **A4:** items 4 and 5 of Section 4. The folder is not named by the run ID
   (answer 1), so `demo-run.sh` should accept any new, empty folder under
   `<repo root>/docs/evidence/demo/`.
2. **Plan owner:** plan 6 rule 4 still says the run's folder is
   `docs/evidence/demo/<run_id>/`; 5.3 and answer 1 say `<stamp>-<4 hex>`.
   Plan 5.2 rule 5 could record the startup behaviour of answer 6 and the
   check after a failed run of answer 5.
3. None for A1 in Part 1 (answer 9 gives A5 three spots in A1's files for
   Part 2).

---

# Part 2: image, CI, chart, RBAC, scripts (brief items 8 to 14)

Rulings P1 to P11 and conflict notes 1 to 9 of 8 Dec. Sections 6 to 14.
Waiting for the user (P10): the seam test (P11) and a second local build with
the real `demo-run.sh`; both need main (A2, A4) merged into `demo/a5`.

## 6. Records (Part 2)

- Base: `demo/a5` at `f441cba`; main not merged in (`demo-run.sh` absent).
- Docker rule record.
  - Start: `ps` found docker-desktop-user-distro (pid 1010);
    `docker-desktop | Docker Desktop`; `kind get clusters`: `fyp`; kind-fyp
    server `https://127.0.0.1:37191`.
  - Before the build and before the image delete: both checks repeated, same
    engine.
  - End: the same three values. The kind cluster was not touched.
- Builder `default` (docker driver, local only); `desktop-linux` builder
  shows `error` in `docker buildx ls` (not used).
- SSH: an agent on a scratch socket, key added by the user (`ssh-add`), used
  only by `--ssh default` for the contract fetch.
- No AWS, Cloudflare or Vercel call. Network use: PyPI (`uv add` PyYAML),
  the build's base images, apt, dl.k8s.io and GitHub over SSH.
- Commits: `a6308c7 demo-a5/4` (image), `5dfaa22 demo-a5/5` (chart, RBAC),
  `41a837c demo-a5/6` (A1's three spots), `81a3e4b demo-a5/7` (launcher,
  fetch), and this report with the dev note. No push, no tag, no merge.

## 7. What was built

| Item | Path |
|---|---|
| 8 image | `infra/demo/Dockerfile`, `infra/demo/Dockerfile.dockerignore`, `infra/demo/github_known_hosts`, `demo_control/selfcheck.py` |
| 9 CI | `.github/workflows/demo-control-image.yml`; `pin-image.sh` row `fyp/demo-control` |
| 10 chart | `infra/charts/demo-control/` (values, values-local, values-eks, 5 templates) |
| 11 RBAC | `templates/rbac.yaml`; `infra/scripts/rbac-check-demo.sh kind|eks` |
| 12 launcher | `infra/scripts/demo-control-local.sh kind|eks` |
| 13 fetch | `infra/scripts/demo-fetch.sh kind|eks [--skip-existing] [<run>...]` |
| P1 | `check-eks-values.sh` RELEASES row and header; step 14 of both bootstraps |

### 7.1 Image

- Build: repo root context, `-f infra/demo/Dockerfile`, allow-list
  `infra/demo/Dockerfile.dockerignore` (note 1); no root `.dockerignore`.
- Base: the Load Generator's pinned Python 3.13 slim digest; uv 0.12.19 by
  digest.
- kubectl v1.36.4 (P7) by `ADD --checksum`, one stage per architecture:
  - amd64 `8b8f088da2dab964f853b38464033b1be15ede2839eca751482357c45abdd05a`
  - arm64 `0ecf44450ee6063bf19dd166a103ee6df4a9034455c2abce626e6eea657d73fb`
- Contract over the SSH mount, builder stage only (`uv sync --frozen
  --no-dev --no-editable` into `/opt/venv`).
- Final stage: jq (apt), user `demo` uid/gid 10001, home `/home/demo`; the
  14 files of `REQUIRED_FILES` under `/opt/fyp` in the repo layout (A3's 8,
  A4's 6 per demo-a4.md Section 5); `infra/demo` sources; empty
  `/opt/fyp/docs/evidence/demo` owned by 10001.
- ENV: `FYP_REPO_ROOT=/opt/fyp`, `FYP_TARGET=incluster`,
  `DEMO_TARGET=incluster`, `HOME=/home/demo`, `TMPDIR=/tmp`,
  `FYP_IMAGE_REV` (build arg). No `KUBECONFIG`, no `~/.kube/config`.
- `demo-control self-check`: one JSON object; exit 0 only if every file
  present (scripts executable), every tool present (bash kubectl jq python3
  date timeout sed grep awk mktemp tee tar ls), uid not 0, both targets
  incluster, no KUBECONFIG, no `~/.kube/config`, HOME and TMPDIR writable,
  `date +%N` 9 digits, a kubectl version.
- Shutdown (P6): uvicorn graceful 40 s; then SIGTERM to a running
  `demo-run.sh` group and up to 210 s (`SHUTDOWN_WAIT_S`); pod grace 280 s
  (`POD_GRACE_S` = 40 + 210 + 30; a test ties the chart value to it).

### 7.2 CI (`demo-control-image.yml`)

- Push paths: `infra/demo/**`, the 14 files, the workflow.
- `decide`: `image-change-filter.sh` once per line of `INPUTS` (note 1).
- `build`: OIDC credentials, tag-exists check, QEMU, buildx, ssh-agent with
  `WALLET_APP_DEPLOY_KEY`, uv 0.12.19, `azure/setup-helm@1a275c3b69536ee54be43f2070a358922e12c8d4`
  (v4.3.1, checked with `git ls-remote`) with helm v4.2.2, pytest, ECR
  Public login, `buildx build --platform linux/amd64,linux/arm64 --push`,
  index check (both platforms), self-check per platform.
- Self-check condition per platform: `.ok == true`, python `3.13.*`,
  `.wallet_contract == "0.4.0"` (P9), `.kubectl == "v1.36.4"`,
  `.uid == 10001`, `.files_missing == []` (note 6),
  `.fyp_image_rev == env.GITHUB_SHA`.

### 7.3 Chart

| Object | Value |
|---|---|
| Deployment | `demo-control`, 1 replica, `Recreate`, grace 280 s |
| Pod | SA `demo-control`, automount true, `enableServiceLinks: false`, runAsNonRoot 10001/10001, fsGroup 10001, seccomp RuntimeDefault |
| Container | read-only root, no privilege escalation, drop ALL; requests cpu 100m mem 192Mi, limit mem 512Mi |
| Env | `DEMO_TARGET=incluster`, `FYP_TARGET=incluster`, `FYP_CLUSTER` kind or eks (P2), `DEMO_KEY_FILE=/var/run/demo-key/key` (P3) |
| Volumes | emptyDir at `/opt/fyp/docs/evidence/demo`, `/home/demo`, `/tmp`; Secret `demo-key` at `/var/run/demo-key`, optional, no items |
| Probes | readiness and liveness `GET /healthz` on 8080 |
| Service | `demo-control`, ClusterIP, 8080 -> http |
| ServiceAccount | `demo-control`, automount false (the pod opts in) |
| Placement kind | nodeSelector `node-role.kubernetes.io/control-plane: ""`, toleration Exists NoSchedule (P1) |
| Placement EKS | nodeSelector `fyp.io/role: instruments`, toleration Equal instruments NoSchedule (P1) |
| Guards | namespace `experiment`; digest `sha256:` + 64 hex; cluster kind or eks |
| Digest | all-zero placeholder in both values files until CI |

### 7.4 Bootstrap step 14 (P1, note 3)

- One block, `# >>> demo-control functions` to `# <<<`, the same in both
  scripts (a test compares them); called after loadgen (12) and the control
  plane (13).
- Placeholder digest: prints exactly
  `SKIPPED: demo-control image digest is the placeholder; pin it first`;
  installs nothing; the closing summary prints it again.
- Pinned: applies `infra/manifests/namespace-chaos-mesh.yaml` (kind:
  `kubectl apply -f`; EKS: `eks_apply`), `helm install` once
  (`needs_install`), rollout wait (kind 300s, `--timeout 5m`; EKS 600s,
  `--timeout 10m --disable-openapi-validation`).
- `check-eks-values.sh`: RELEASES `demo-control demo-control experiment
  instruments`; header "eight". Its run on this branch: demo-control IMAGES
  SAME, PLACEMENT PASS, CONTROL-PLANE PASS, STORAGE-CLASS PASS;
  `CHECK-EKS-VALUES: PASS`.

### 7.5 Scripts

- `rbac-check-demo.sh kind|eks`: `kubectl auth can-i ... --as=system:serviceaccount:experiment:demo-control`
  for 33 ALLOW rows and 43 REFUSE rows; one line per row;
  `RBAC-CHECK: PASS (76 rows)` or `FAIL (<n> of 76 rows)`; exit 0, 1, 2.
  Read-only. Needs impersonation rights (cluster admin).
- `demo-control-local.sh kind|eks`:
  - refuses: deploy/demo-control with replicas > 0 (prints the
    `kubectl -n experiment scale deployment/demo-control --replicas=0`
    hint), or 0 replicas with pods still present, or the read failing;
    `~/.fyp-demo-key` or `~/.fyp-laptop-tunnel-token` missing, empty, not
    yours, group/other bits, wrong shape (content never printed);
    cloudflared not on PATH (note 8);
  - starts the API (`DEMO_TARGET=FYP_CLUSTER=<target>`, 127.0.0.1:8090) and
    `cloudflared tunnel --no-autoupdate run` with `TUNNEL_TOKEN` in its
    environment only, each with `setsid`;
  - stop (Ctrl-C, SIGTERM, or a child ending): SIGTERM to the API, wait up
    to 280 s, then SIGTERM to cloudflared, up to 10 s; never SIGKILL;
  - cloudflared log `docs/evidence/demo-local/<utc>-cloudflared.log`. No
    prompts.
- `demo-fetch.sh kind|eks [--skip-existing] [<run>...]`: one Running pod;
  run folder names `<YYYYmmddTHHMMSSZ>-<4 hex>` only; refuses before copying
  if a selected folder exists under `docs/evidence/demo/` (without
  `--skip-existing`); `kubectl exec ... tar -cf -` into a private temp
  folder, then `mv -nT`. Runs with the caller's kubeconfig.

## 8. RBAC as built (P8)

ServiceAccount `experiment/demo-control`. Source per row: A3 = demo-a3.md
Section 6; A4 = demo-a4.md Section 6; R = the API's recovery check (all
already in A3's rows).

| Kind | Namespace | API group | Resource | Verbs | Names | Source |
|---|---|---|---|---|---|---|
| Role | data | "" | pods | get, list | | A3, A4 |
| Role | data | "" | pods/proxy | get | | A3 |
| Role | data | "" | pods/exec | get, create | patroni-0, patroni-1, patroni-2 | A3, A4, R |
| Role | data | chaos-mesh.org | networkchaos | get, create, delete | | A3 |
| Role | experiment | "" | pods | get | control-plane-0, loadgen-0 | A3, A4 |
| Role | experiment | "" | pods/exec | get, create | control-plane-0, loadgen-0 | A3, A4, R |
| Role | chaos-mesh | "" | pods | get, list | | A3 |
| Role | chaos-mesh | "" | pods/exec | get, create | | A3, R |
| Role | wallet | batch | cronjobs | get | db-reset | A3 |
| Role | wallet | batch | jobs | get, list, create, delete | | A3 |
| Role | wallet | "" | pods | get, list | | A3 |
| Role | wallet | "" | pods/log | get | | A3 |
| ClusterRole | cluster | chaos-mesh.org | networkchaos | list | | A3, R |
| ClusterRole | cluster | "" | nodes | get | | A4 (demo-run.sh line 487) |

Against plan Section 9:

| Change | Plan row | Built | Reason |
|---|---|---|---|
| Dropped | data networkchaos `list` | get, create, delete | the ClusterRole's `list` covers every namespace |
| Narrowed | experiment pods get, no names | names control-plane-0, loadgen-0 | A3 reads only these two pods |
| Split | wallet "pods, pods/log: get, list" | pods get, list; pods/log get | `list` on pods/log is unused (`kubectl logs` is get) |
| Added | none | | |

No Secrets, ConfigMaps, watch, patch, update, create or delete on pods,
port-forward or RBAC objects (a test checks every rendered rule). Limit
(plan 9, item 152): exec into chaos-daemon is root on the nodes; exec into
Patroni is superuser on the database.

Must-refuse list in `rbac-check-demo.sh` (43 rows): get secrets in data,
wallet, experiment, chaos-mesh, ingress, monitoring, kube-system, default;
list secrets in all namespaces; exec into etcd-0, haproxy, pgbouncer,
demo-control, a wallet pod, prometheus-0, kube-system; get demo-control's
own pod; list pods in experiment and all namespaces; delete pods in data,
experiment, wallet, chaos-mesh; create pods in experiment and data; list and
delete nodes; patch deployments, patch, update and delete statefulsets,
patch daemonsets; networkchaos create in wallet and experiment, patch in
data; configmaps; port-forward on loadgen-0 (get, create); create
rolebindings and clusterrolebindings; impersonate serviceaccounts; a
cronjob other than db-reset; patch cronjobs.

## 9. Image check outputs (first local build, stub demo-run.sh)

- Build: `docker buildx build --builder default --platform linux/amd64
  --ssh default --file infra/demo/Dockerfile --build-arg
  FYP_IMAGE_REV=81a3e4b... -t fyp/demo-control:local-a5 --load .` exit 0;
  image `sha256:b18c2cc937c9...`, 67550049 bytes, amd64.
- Stub (P10): `infra/scripts/experiment/demo-run.sh`, 4 lines, exit 2,
  created before the build and deleted after it; never staged.
- Every check ran with `docker run --rm --network none`.

```
$ id
uid=10001(demo) gid=10001(demo) groups=10001(demo)
$ kubectl version --client
Client Version: v1.36.4
Kustomize Version: v5.8.1
$ jq --version
jq-1.7
$ python3 import wallet_contract
wallet_contract 0.4.0
$ ls -la ~/.kube; KUBECONFIG
ls: cannot access '/home/demo/.kube': No such file or directory
KUBECONFIG=<unset>
$ env (sorted; HOSTNAME, GPG_KEY, PYTHON_SHA256 omitted)
DEMO_TARGET=incluster
FYP_IMAGE_REV=81a3e4bdc78de871a312fff9422f43ded20693a6
FYP_REPO_ROOT=/opt/fyp
FYP_TARGET=incluster
HOME=/home/demo
LANG=C.UTF-8
PATH=/opt/venv/bin:/usr/local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
PYTHONDONTWRITEBYTECODE=1
PYTHONUNBUFFERED=1
PYTHON_VERSION=3.13.18
TMPDIR=/tmp
$ bash /opt/fyp/infra/scripts/lib/target.sh
lib/target.sh is a library: source it, do not run it.
target.sh exit 2
$ demo-control self-check
{"date_ns_digits": true, "demo_control": "0.1.0", "demo_target": "incluster", "files_checked": 14, "files_missing": [], "fyp_image_rev": "81a3e4bdc78de871a312fff9422f43ded20693a6", "fyp_repo_root": "/opt/fyp", "fyp_target": "incluster", "home_kube_config": false, "home_writable": true, "jq": "jq-1.7", "kubeconfig_set": false, "kubectl": "v1.36.4", "ok": true, "python": "3.13.18", "tmp_writable": true, "tools_missing": [], "uid": 10001, "wallet_contract": "0.4.0"}
self-check exit 0
$ demo-control bogus
usage: demo-control [self-check]
exit 2
```

P5, kubectl once then `fyp_incluster_check`. Plain `docker run` (not a
pod): `fyp_incluster_check` exits 1, "KUBERNETES_SERVICE_HOST is not set:
this is not a pod". Rerun pod-like: `--read-only`, tmpfs (uid 10001) on
`/home/demo`, `/tmp` and `/opt/fyp/docs/evidence/demo`,
`KUBERNETES_SERVICE_HOST=10.96.0.1`, `KUBERNETES_SERVICE_PORT=443`, no
network, no ServiceAccount token:

```
fyp_incluster_check (before) exit 0
kubectl get ns --request-timeout=2s
  -> The connection to the server localhost:8080 was refused
kubectl exit 1
find ~ -mindepth 1        (no output: nothing created in HOME)
no ~/.kube/config
fyp_incluster_check (after) exit 0 FYP_VALUES=eks
evidence writable
touch: cannot touch '/opt/fyp/x': Read-only file system
```

kubectl falls back to localhost:8080 because no token is mounted outside a
pod; in the pod it uses the ServiceAccount. Image deleted after the checks
(`docker image rm`; 0 demo-control images left).

## 10. Tests (Part 2)

| File | Tests | What |
|---|---|---|
| `test_image_files.py` | 22 (1 skipped) | REQUIRED_FILES = Dockerfile COPY sources = dockerignore allow-list = workflow paths and INPUTS; layout under /opt/fyp; kubectl pins; self-check conditions; each file in the repo (skip: `demo-run.sh`, arrives with main) |
| `test_selfcheck.py` | 12 | pass; a missing A4 file; no execute bit; `~/.kube/config`; KUBECONFIG; wrong targets; read-only HOME; no kubectl; CLI exit 0, 1, 2 |
| `test_chart.py` | 20 | RBAC rule by rule (both values files); no secrets, watch, writes; bindings; inventory; Deployment; placement; placeholder; 5 guards; rbac-check-demo ALLOW rows cover the table |
| `test_bootstrap_step.py` | 12 | block equal in both; no PLACEHOLDER left; call site and order; summary repeat; placeholder path (exact line, no calls); pinned path (apply, helm install, rollout); already installed; rollout failure |
| `test_scripts.py` | 38 | rbac-check-demo: pass kind and eks, missing grant, extra grant, error, usage, refuse list; launcher: 2 replica refusals, read failure, 6 secret-file refusals, no cloudflared, run and stop order kind and eks, never SIGKILL, either child ending, usage; fetch: copy all, refuse overwrite, --skip-existing, one named, pod count, nothing to copy, usage |

- Fakes: `tests/script-fakes/` (kubectl, kind, aws, helm, uv, cloudflared,
  fake API). PATH in script tests: fakes plus `/usr/bin:/bin` (real
  kubectl, helm, kind, aws live in `/usr/local/bin`).
- `infra/demo`: 153 passed, 1 skipped (Part 1: 50). ruff clean.
- shellcheck: every file in `infra/scripts/*.sh` and `infra/scripts/lib/*.sh`
  (`shellcheck -x`), and every test fake, clean.
- Existing suites, `run.sh` exit code and PASS count, before and after Part 2:
  identical for all 26.

| Suite | Before | After |
|---|---|---|
| aws-lab | 0 / 11 | 0 / 11 |
| candidate-summary | 0 / 16 | 0 / 16 |
| copy-out | 0 / 17 | 0 / 17 |
| cp-ctl | 0 / 53 | 0 / 53 |
| cp-hook | 0 / 38 | 0 / 38 |
| cp-status | 0 / 6 | 0 / 6 |
| eks-down | 0 / 152 | 0 / 152 |
| eks-run | 0 / 10 | 0 / 10 |
| eks-up | 0 / 4 | 0 / 4 |
| fault-timing | 0 / 13 | 0 / 13 |
| freeze-kill | 0 / 50 | 0 / 50 |
| incluster | 0 / 35 | 0 / 35 |
| issue-time | 2 / 0 | 2 / 0 |
| issuer-record | 0 / 27 | 0 / 27 |
| link-probe | 0 / 7 | 0 / 7 |
| netchaos | 0 / 51 | 0 / 51 |
| pre-run-gate | 0 / 10 | 0 / 10 |
| prom-export | 0 / 3 | 0 / 3 |
| release-table | 0 / 29 | 0 / 29 |
| report-print | 0 / 10 | 0 / 10 |
| row-identity | 0 / 24 | 0 / 24 |
| scenario-run | 0 / 86 | 0 / 86 |
| secret-scripts | 0 / 43 | 0 / 43 |
| step7-verdicts | 0 / 0 | 0 / 0 |
| tunnel | 0 / 84 | 0 / 84 |
| wallet-hook | 0 / 17 | 0 / 17 |

`issue-time` (exit 2) and `step7-verdicts` (0 PASS) need git-ignored evidence
that exists only in the main folder; the same in both runs.

## 11. Deviations (Part 2)

1. Step 14 applies `namespace-chaos-mesh.yaml` before the install (pinned
   path only): the chart has a Role in `chaos-mesh`, and on EKS Chaos Mesh is
   step 15. `chaos-mesh-install.sh` applies the same manifest again
   (idempotent).
2. RBAC changes against plan Section 9: Section 8 (one dropped, one
   narrowed, one split, none added).
3. kind placement is the control-plane node with its toleration (P1); plan
   9.2 says "any node on kind".
4. The launcher also refuses while deploy/demo-control is at 0 replicas but
   still has pods (a run's trap may still be running, up to 280 s).
5. `demo-fetch.sh` has `--skip-existing`; without it, one existing folder
   refuses the whole copy.
6. The self-check's tools include `tar` and `ls` (`demo-fetch.sh` runs both
   in the pod).
7. PyYAML 6.0.4 is a dev dependency (tests parse `helm template` output and
   the workflow); not in the image (`--no-dev`).
8. ServiceAccount `automountServiceAccountToken: false`; the Deployment sets
   it true (only this pod gets the token).
9. The launcher's cloudflared log goes to `docs/evidence/demo-local/`
   (git-ignored); the API logs to the terminal.

## 12. Corrections and confirmations

1. **AWS count (correction to Section 1.5 and the Part 1 dev note).** One
   recovery round in eks mode makes 10 AWS API calls (`lab_guard`'s two
   read-only calls in each of 5 `eks-run.sh` runs) and 11 local
   `aws eks get-token` runs, which sign locally and make no network call.
   Part 1 said "21 AWS CLI calls a round".
2. **Fault deadline.** The refusal compares with exactly
   `fault_ready.at + 180 s`: `runner.py` line 321 sets
   `self.fault_deadline = at + timedelta(seconds=FAULT_TIMEOUT_S)` when the
   `fault_ready` milestone arrives (`at` is the script's own time,
   `FAULT_TIMEOUT_S = 180`); line 250 refuses when
   `self.now() >= self.fault_deadline`. No change.

## 13. Facts for I1 and E1, and requests

1. **I1, ECR (note 2).** Repository name in ECR Public: `fyp/demo-control`
   (image `public.ecr.aws/i6w7o2q3/fyp/demo-control`). Add this line to
   the `Resource` list of statement `PushAndCheckFypServicesImages` in
   `infra/iam/ecr-public-push-policy.json`:

   ```json
           "arn:aws:ecr-public::149536466796:repository/fyp/demo-control"
   ```

   The resulting list:

   ```json
         "Resource": [
           "arn:aws:ecr-public::149536466796:repository/fyp/patroni",
           "arn:aws:ecr-public::149536466796:repository/fyp/pgbouncer",
           "arn:aws:ecr-public::149536466796:repository/fyp/wallet-services",
           "arn:aws:ecr-public::149536466796:repository/fyp/loadgen",
           "arn:aws:ecr-public::149536466796:repository/fyp/control-plane",
           "arn:aws:ecr-public::149536466796:repository/fyp/demo-control"
         ]
   ```

2. **I1, order.** Policy and repository first; then the workflow on main
   (push or manual run); then `pin-image.sh fyp/demo-control <tag>` (writes
   values-local.yaml); copy the same digest into values-eks.yaml by hand
   (`check-eks-values.sh` requires the same image); commit. Until then both
   bootstraps print the SKIPPED line.
3. **I1, kind.** After the install: `infra/scripts/rbac-check-demo.sh kind`
   (expects `RBAC-CHECK: PASS (76 rows)`); the pod's own self-check:
   `kubectl -n experiment exec deploy/demo-control -- demo-control self-check`.
4. **I1/E1, EKS.** Step 14 runs before Chaos Mesh (step 15; note 5, no
   change): the pod starts, its recovery check reports blocked, and it stays
   blocked until about 30 s (one recheck period) after Chaos Mesh is ready.
5. **E1, laptop mode.** `demo-control-local.sh` needs cloudflared in WSL and
   `~/.fyp-laptop-tunnel-token` (mode 600). Scale the in-cluster API to 0
   first. Switching the `fyp-control` hostname between tunnels is a
   dashboard change (plan 10.3).
6. **Run folders** live in the pod's emptyDir: run `demo-fetch.sh` before
   scaling down, uninstalling or `eks-down.sh`.
7. Requests to A1: none (P1). Requests to A4: none new.

## 14. What remains

1. Done after this section was written: the merge of main (Section 15), the
   seam test (Section 16), the second local build (Section 17).
2. I1: Section 13 items 1 to 3.

## 15. Merge of main into demo/a5 (user request, 8 Dec)

- `git merge --no-ff main` (main at `d22393e`, A2 and A4 merged): 28 files.
  Merge commit `1bf911e`.
- Conflict: `docs/implementation-notes.md` only (both sides appended after A5
  part 1). Kept both: A4's review follow-up (from main), then A5 part 2.
- After the merge, before the merge commit: infra/demo 154 passed (the
  `demo-run.sh` presence test runs now).

## 16. Seam test (P11)

`infra/demo/tests/test_seam_demo_run.py`, commit `0d3ef20`. Reads A4's
`infra/scripts/tests/demo-run/golden/*.jsonl` (read only; the table must name
every file there).

| Golden file | Exit | Arm at Start | Phases | Milestones at the end | Report | End reason |
|---|---|---|---|---|---|---|
| a1 | 0 | proactive | preparing, warming_up, fault_armed, observing, reporting, resetting | 11: all but false_failover (kinds as in the file) | yes | completed |
| a2 | 0 | reactive | the same six | load_started, fault_ready, fault_pressed, fault_injected, window_closed, load_stopped | yes | completed |
| a3 | 0 | proactive | the same six | a1's less primary_frozen (10) | yes | completed |
| b-fault-timeout | 3 | reactive | preparing, warming_up, fault_armed, resetting | load_started, fault_ready, load_stopped | no | aborted |
| incluster-kind | 0 | proactive | the same six | as a3 (10) | yes | completed |
| sigterm-observing-after-freeze | 3 | reactive | preparing, warming_up, fault_armed, observing, resetting | load_started, fault_ready, fault_pressed, fault_injected, load_stopped, primary_frozen | no | aborted |

- Part 1, per file: every line through `Controller.handle_line`, none
  refused; after each phase line, phase and phase_since as the line says;
  the phase sequence as the table.
- Part 2, per file: Start through the API, the fake `demo-run.sh` replaying
  the file as the child's stdout and exiting with the case's code; then
  `ignored_lines == 0` and no "ignored stdout line" in `demo-run.log`; run ID;
  each milestone's `at` and `t_inj_s = round(at - injection.at, 3)` computed
  from the file itself (all null without an injection line); `fault_injected`
  0.0; `fault_deadline` = fault_ready + 180 s; report equal to the file's
  report, both validated as `DemoReport`; end reason; last message (b: the
  resetting message; sigterm: the last `error` line).
- Result: 13 passed (6 + 6 + the table check).
- Mutation check (not committed): `"act"` changed to `"acted"` in every
  line; the 3 files with an act milestone (a1, a3, incluster-kind) fail
  part 1, the other 3 pass.
- infra/demo after the seam test: 167 passed, 0 skipped; ruff clean.

## 17. Second local build (real demo-run.sh)

- Docker rule: both checks before the build and before the delete, same
  engine. Build at `0d3ef20`, same command as Section 9
  (`-t fyp/demo-control:local-a5b`), exit 0; image `sha256:a0768a00e0f7...`,
  67563958 bytes, amd64. Deleted after the checks; 0 demo-control images
  left.
- Same checks as Section 9, same results: uid 10001; kubectl v1.36.4; jq-1.7;
  wallet_contract 0.4.0; self-check `ok: true`, `files_checked: 14`,
  `files_missing: []`, `fyp_image_rev` `0d3ef201d704...`; pod-like
  `fyp_incluster_check` exit 0 before and after one kubectl run, no
  `~/.kube/config`.
- New checks with the real script:

```
$ sha256sum (image)
639d24caa9b00b6b25987955b5c690d8935e0409e98b59c012cdf2ee37d72052  /opt/fyp/infra/scripts/experiment/demo-run.sh
c88a2d92df71e987674f47cb9b463f5a787acd8cc6cb4d46ce962803a5ac3091  /opt/fyp/infra/scripts/experiment/lib/scenario.py
$ sha256sum (repo, 0d3ef20): the same two values
$ ls -l demo-run.sh
-rwxr-xr-x 1 root root 43674 ... /opt/fyp/infra/scripts/experiment/demo-run.sh
$ scenario.py imports (ast, checked against sys.stdlib_module_names)
imports: hashlib json re shlex sys
non-stdlib: none
$ demo-run.sh (no arguments)
{"type":"error","message":"usage: --arm must be reactive or proactive (...)"}
exit 1
$ demo-run.sh --arm reactive --scenario slow-then-crash --dir <existing> (plain container)
ERROR: FYP_TARGET=incluster but KUBERNETES_SERVICE_HOST is not set: this is not a pod; nothing done
{"type":"error","message":"FYP_TARGET=incluster refused (see stderr)"}
exit 1   (run folder left empty)
$ the same, pod-like, FYP_CLUSTER unset
{"type":"error","message":"FYP_TARGET=incluster needs FYP_CLUSTER=kind or eks, got ''"}
exit 1
```

- The chart sets `FYP_CLUSTER` (Section 7.3), so the last refusal does not
  happen in the pod.
- Docker record at the end: `docker-desktop | Docker Desktop`; `fyp`;
  kind-fyp server `https://127.0.0.1:37191`.

## 18. Addendum: first CI build pinned (8 Dec)

- Merge of `demo/a5` into main `cdd5304`, pushed by request (origin
  `5b820a3..cdd5304`, also carrying A2 and A4's merge `d22393e`). ECR Public
  repository `fyp/demo-control` added by the user.
- Workflow `demo-control-image.yml` on `cdd5304` (build summary from the
  user): tag `0.1.0-cdd5304`; index digest
  `sha256:9b358db4ba04861767b820dcb07477f37e111585cb70ff5d7f47b0e1de83994b`;
  linux/amd64 `sha256:bec591aedcb9...` and linux/arm64
  `sha256:2181065f18c4...`, self-check `ok: true` on both (python 3.13.18,
  wallet_contract 0.4.0, kubectl v1.36.4, uid 10001, 14 files, none missing,
  fyp_image_rev `cdd5304cf994...`).
- `infra/scripts/pin-image.sh fyp/demo-control 0.1.0-cdd5304` (Docker rule
  checks first): index digest as above, lists linux/amd64 + linux/arm64;
  wrote values-local.yaml. values-eks.yaml: the same digest copied by hand
  (as loadgen). The placeholder notes are removed from both files.
- `check-eks-values.sh`: demo-control IMAGES SAME, PLACEMENT PASS;
  `CHECK-EKS-VALUES: PASS`. tests/tunnel: exit 0, 84 PASS.
- Tests changed: the placeholder test is now "both values files hold the same
  pinned digest" (test_chart.py); the bootstrap step test sets the digest of
  its scratch copy whatever it is. infra/demo: 166 passed; ruff clean.
- Effect: the next bootstrap installs demo-control at step 14 (no SKIPPED
  line). Still for I1: `infra/iam/ecr-public-push-policy.json` in the repo
  does not list `fyp/demo-control` (Section 13 item 1; the push worked, so
  the policy in AWS allows it); `rbac-check-demo.sh kind` after the install.

## 19. Addendum: policy copy and first RBAC check on kind (8 Dec)

- `infra/iam/ecr-public-push-policy.json`: `fyp/demo-control` added to the
  push statement's Resource list (commit `f26ac2c`); README row updated.
  `check-drift.sh` not run (it calls AWS).
- `infra/scripts/rbac-check-demo.sh kind` at the user's request, read-only.
  Docker rule checks first; kind-fyp server `https://127.0.0.1:37191`.
  demo-control is not installed on kind yet (no ServiceAccount, RoleBinding
  or ClusterRole `demo-control`), so no grant exists:

| Rows | Result |
|---|---|
| ALLOW (33) | 0 PASS, 33 FAIL (answer no: the chart is not installed) |
| REFUSE (43) | 43 PASS |
| ERROR | 0 (every resource name resolves on the real API server) |
| Last line | `RBAC-CHECK: FAIL (33 of 76 rows)`, exit 1 |

- Still for I1: install demo-control on kind (bootstrap-local.sh step 14, now
  pinned), then `rbac-check-demo.sh kind` again; expected
  `RBAC-CHECK: PASS (76 rows)`.
