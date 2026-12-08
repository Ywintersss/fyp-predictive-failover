# Demo console package A5: Experiment Control API (Part 1)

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
