# Demo console package I1: integration run on kind

Stop report, 9 Dec 2026, Claude Code in WSL with the user, infrastructure repository, worktree
`../fyp-predictive-failover-i1`, branch `demo/i1` (from main `4b328bb`). Prompt I1 v1.1 with the
user's rulings of 9 Dec on the conflict list (items 1 to 8). This report releases the kind lock.

## 0. State

- `git worktree list` at the start: main `4b328bb` only. After creation: plus
  `../fyp-predictive-failover-i1 4b328bb [demo/i1]`. At the end: main `7fba6da` (moved during the
  session by the user's wallet-services 0.2.2 commits `597a0e9`, `147df61`, `7fba6da`), i1 as above.
- `git branch --no-merged main`: empty at the start. Plan v1.4 on main.
- Untracked in the main folder and not touched: `CLAUDE.md`.
- Docker rule, start (04:39:13Z): `ps` found docker-desktop-user-distro (pid 3001);
  `docker-desktop | Docker Desktop`; `kind get clusters`: `fyp`; kind-fyp server
  `https://127.0.0.1:37191`.
- Docker rule, end (07:31:59Z): pid 3001; `docker-desktop | Docker Desktop`; `fyp`;
  `https://127.0.0.1:37191`. Same engine throughout. No docker command other than `docker info`.
- Kind lock: confirmed by the user at the start. Exception: at 05:31:51Z another Claude Code session,
  at the user's request, ran `helm upgrade` on release `wallet` (revision 2, wallet-services
  `0.2.2-a0f3b25`, index `sha256:1b2b17d5...a7f0`, accounts `q` name search). Steps 5 to 10 ran on it.
  main now pins the same digest in `values-local.yaml` and `values-eks.yaml`.
- Every kubectl and helm command named the context (`--context kind-fyp`, `--kube-context kind-fyp`);
  the current context was kind-fyp anyway.
- Network: HTTPS GETs to the three allowed hosts on unkeyed routes, and step 9's made-up keys to
  `/api/demo/auth`. No AWS, Cloudflare or Vercel API call. The real key and the tunnel token were
  never read or sent.
- Scratch: `/tmp/i1/` (X1 logs, manifests, notes). Nothing written inside any pod.
- Commits: `demo-i1/1` (this report and its implementation-notes entry). No push, no tag, no merge.

## 1. Steps 0 to 10

| Step | Result |
|---|---|
| 0 | PASS. Pins as stated (loadgen `86dd4f34...45ac1`, demo-control `9b358db4...994b`). 4 nodes Ready. Patroni 3 members, leader patroni-1 (not the designated patroni-0; run 1's preparing switched back), 2 streaming. control-plane-0 Running; cp-ctl status armed false, log 1.0, kind-placeholder-3. Chaos Mesh 4 pods Running. No NetworkChaos. L1 idle (0.2.0, no `mode`). No `tunnel` release. demo-control not installed. Vercel `/demo` 200 text/html (the app, not a login page) |
| 1 | PASS. See 1.1 |
| 2 | PASS, one expectation not observable. See 1.2 |
| 3 | PASS. `RBAC-CHECK: PASS (76 rows)`: 33 ALLOW PASS, 43 REFUSE PASS, exit 0 |
| 4 | PASS. See 1.3 |
| 5 | PASS (run after the tunnel, deviation 1). See 1.4 |
| 6 | PASS. See Section 4 |
| 7 | PASS. Four combinations completed, plus a repeat of slow-recovers reactive. Sections 2 and 3 |
| 8 | PASS. Section 5 |
| 9 | PASS. Section 6 |
| 10 | PASS. Section 7 |

### 1.1 Step 1, Load Generator 0.3.0

- Read-only check first: `helm get manifest loadgen` against
  `helm template loadgen infra/charts/loadgen -n experiment -f infra/charts/loadgen/values-local.yaml`.
  Only difference: the image digest (`3f0bf206...` to `86dd4f34...`), plus two trailing blank lines
  in helm's stored manifest. updateStrategy `RollingUpdate`, partition 0.
- Commands:
  ```
  helm --kube-context kind-fyp upgrade loadgen infra/charts/loadgen -n experiment -f infra/charts/loadgen/values-local.yaml --timeout 5m
  kubectl --context kind-fyp -n experiment rollout status statefulset/loadgen --timeout=300s
  ```
  04:39:38.856Z to 04:39:49.207Z (10.4 s). Release revision 2.
- loadgen-0's running container imageID `...@sha256:86dd4f3498f990044948b6c977484a3c796dfef25da6654a7535e653e6845ac1`
  = the pin. `/healthz` `{"status":"ok","version":"0.3.0"}`. `loadgen self-check`: ok true, loadgen
  0.3.0, wallet_contract 0.4.0 (`9ab12cbf...`). L1 idle, `"mode": null`.
- The release's chart label stays `loadgen-0.2.0` (Chart.yaml version not bumped; app version label
  still `loadgen-0.2.0-78bfa5a`).

### 1.2 Step 2, demo-control

- Commands (bootstrap-local.sh step 14, ruling 1):
  ```
  kubectl --context kind-fyp apply -f infra/manifests/namespace-chaos-mesh.yaml          # unchanged
  helm --kube-context kind-fyp install demo-control infra/charts/demo-control -n experiment -f infra/charts/demo-control/values-local.yaml --timeout 5m
  kubectl --context kind-fyp -n experiment rollout status deployment/demo-control --timeout=300s
  ```
  04:40:00.754Z to 04:40:13.526Z (12.8 s).
- a. Pod Running, Ready, node fyp-control-plane.
- b. env exactly `DEMO_TARGET=incluster`, `FYP_TARGET=incluster`, `FYP_CLUSTER=kind`,
  `DEMO_KEY_FILE=/var/run/demo-key/key`; no KUBECONFIG. terminationGracePeriodSeconds 280; strategy
  Recreate; replicas 1.
- c. `demo-control self-check`: ok true, wallet_contract 0.4.0, files_checked 14, files_missing [],
  tools_missing [], kubectl v1.36.4, jq-1.7, uid 10001, kubeconfig_set false, home_kube_config false,
  fyp_image_rev `cdd5304cf994...`.
- d. `kubectl port-forward svc/demo-control 18091:8080`, first X1 at 04:40:19.269Z: already idle,
  message "No demo key is configured, so the controls are refused.". The process started at
  04:40:13.043Z and the startup check ended (idle `phase_since`) at 04:40:13.478Z: 0.435 s. "Startup
  check in progress" was not observed: the check ends before the readiness probe lets traffic in
  (the same in step 9b).
- After step 2, X1 was watched through the API server's service proxy
  (`kubectl get --raw /api/v1/namespaces/experiment/services/demo-control:8080/proxy/api/demo/status`,
  once a second), which survives pod replacement.

### 1.3 Step 4, staged NetworkChaos

- `data/i1-probe-20261209t044047z` (stamp lowercased: Kubernetes names), action delay 1ms, mode all,
  direction to, duration 10m (a safety limit), selector `namespaces: [data]`,
  `labelSelectors: {i1-probe: selects-nothing}`. `kubectl get pods -A -l i1-probe=selects-nothing`:
  No resources found. Accepted by the API server and the webhook. Status: Selected False,
  AllInjected False, no containerRecords.
- `rollout restart` at 04:41:11.742Z; new process 04:41:13.603Z; blocked at 04:41:14.117Z with
  "Blocked: NetworkChaos found, or the check failed (netchaos.sh check exit 1):
  data/i1-probe-20261209t044047z action delay latency 1ms duration 10m pods {}". Restart to blocked
  2.4 s.
- Deleted at 04:41:32.421Z; X1 idle `phase_since` 04:41:46.715Z: 14.3 s (the next 30 s recheck).

### 1.4 Step 5, freeze probe

- `loadgen start --help`: `--seconds`, `--rate`, `--seed`, `--scenario` required. Command:
  `kubectl --context kind-fyp -n experiment exec loadgen-0 -- loadgen start --mode evaluation --seconds 60 --rate 5 --seed 20261105 --scenario steady`
- Probe 1 `r-20261209T054941Z-d9f0` (05:49:40.983Z to return 05:49:41.566Z). L1 running, mode
  evaluation. Restart at 05:49:48.018Z; blocked at 05:49:50.763Z with "Load Generator is running
  (run r-20261209T054941Z-d9f0, mode evaluation)". `ends_at` 05:50:41.686Z; L1 idle by 05:50:45.4Z;
  X1 idle `phase_since` 05:50:55.396Z (13.7 s after the end).
- Probe 2 `r-20261209T055322Z-065d` (05:53:22.276Z, the user's request), no restart. L1 idle by
  05:54:24.8Z. X1 stayed idle through it (finding A5-1). The API received 57 X1 requests through the
  tunnel between 05:53:15Z and 05:54:35Z (about one a second, gaps up to 7 s).
- The user confirmed both times: the run-lock banner and paused reads and disabled actions on
  `/send`; on `/demo` Start disabled during the probe (probe 1 also showed Lost contact while the pod
  was replaced); after the end `/send` unfroze and refetched without a reload. On probe 2 `/demo`
  showed no visible change other than Start disabled (X1 stayed idle).
- Both probe run IDs stay inside loadgen-0 (`/runs`); nothing copied out.

## 2. The runs (step 7)

Run folders, all copied by `demo-fetch.sh` (ignored: `.gitignore:1:docs/evidence`), under
`/home/shawn/projects/fyp-predictive-failover-i1/docs/evidence/demo/`:

| Folder | Run ID | Case | Exit | End |
|---|---|---|---|---|
| 20261209T060335Z-5835 | r-20261209T060455Z-02f6 | 7 run 1: slow-recovers reactive | 0 | completed, no_failover |
| 20261209T060934Z-3bc6 | r-20261209T060945Z-b49d | 7 run 1 repeat: slow-recovers reactive | 0 | completed, no_failover |
| 20261209T062629Z-885a | r-20261209T062638Z-7898 | 8b: slow-recovers proactive, abort in fault_armed | 3 | aborted |
| 20261209T062855Z-502f | r-20261209T062907Z-48dc | 7 run 2: slow-recovers proactive | 0 | completed, false_failover |
| 20261209T063704Z-22ad | r-20261209T063713Z-148e | 7 run 3: slow-then-crash proactive | 0 | completed, failover |
| 20261209T064643Z-8505 | r-20261209T064652Z-9718 | 8b: slow-then-crash reactive, abort in fault_armed | 3 | aborted |
| 20261209T064857Z-7ff0 | r-20261209T064906Z-9bd5 | 7 run 4: slow-then-crash reactive | 0 | completed, failover |
| 20261209T065423Z-c1c7 | (none) | 8a: abort in preparing | 3 | aborted |
| 20261209T065505Z-fe2d | r-20261209T065514Z-9c37 | 8c: fault timeout | 3 | aborted |
| 20261209T071229Z-0cf0 | (none) | 8a again: abort in preparing | 3 | aborted |
| 20261209T071255Z-fae0 | r-20261209T071305Z-1ba3 | 8d: double Start, abort in warming_up | 3 | aborted |
| 20261209T071640Z-b027 | r-20261209T071652Z-aa3a | 8e: abort in observing before the freeze | 3 | aborted |
| 20261209T072110Z-3916 | r-20261209T072119Z-7ec1 | 8f: abort in observing after the freeze | 3 | aborted |

Every `demo-run.log` ends with `demo-control: demo-run.sh exit <n>: <end>` as listed. In all 13: no
"ignored stdout line", no error line.

### 2.1 Phases (phase_since, from X1)

| Run | preparing | warming_up | fault_armed | observing | reporting | resetting | idle |
|---|---|---|---|---|---|---|---|
| 1 (5835) | 06:03:35.301 | 06:04:53.216 | 06:05:35.713 | 06:05:45.276 | 06:07:09.306 | 06:07:15.928 | 06:08:16.908 |
| 1 rep (3bc6) | 06:09:34.694 | 06:09:45.352 | 06:10:25.997 | 06:10:36.791 | 06:12:00.676 | 06:12:07.272 | 06:13:07.802 |
| 2 (502f) | 06:28:55.097 | 06:29:06.862 | 06:29:42.322 | 06:29:46.198 | 06:31:10.014 | 06:31:18.895 | 06:32:26.572 |
| 3 (22ad) | 06:37:04.348 | 06:37:13.008 | 06:37:55.352 | 06:37:59.026 | 06:39:22.849 | 06:39:29.433 | 06:40:43.301 |
| 4 (7ff0) | 06:48:57.582 | 06:49:06.005 | 06:49:47.694 | 06:49:50.962 | 06:51:14.739 | 06:51:21.239 | 06:52:37.859 |

Run 1's preparing (77.9 s) includes the switchover from patroni-1 to patroni-0 and 57.4 s of quiet.

### 2.2 Milestones (t_inj_s; "late" = sent after the phase named)

| Milestone | Run 1 | Run 1 rep | Run 2 | Run 3 | Run 4 |
|---|---|---|---|---|---|
| load_started | -50.767 | -51.877 | -39.723 | -46.328 | -45.328 |
| fault_ready | -10.488 | -11.584 | -4.600 | -4.401 | -3.971 |
| fault_pressed | -0.935 | -0.800 | -0.733 | -0.736 | -0.712 |
| fault_injected | 0.000 | 0.000 | 0.000 | 0.000 | 0.000 |
| act | none | none | 14.588 (sent in reporting, 76.1 s late) | 18.144 (reporting, 70.4 s late) | none |
| first_failed_write | none | none | 16.814 (end of reporting) | 20.376 (end of reporting) | 48.742 (end of reporting) |
| promotion | none | none | 18.179 (history, reporting; /cluster 18.800 live in observing) | 21.730 (history; /cluster 21.608 live) | 70.585 (history; /cluster 71.017 live) |
| first_ack_after_promotion | none | none | 19.850 (end of reporting) | 23.441 (end of reporting) | 71.941 (end of reporting) |
| primary_frozen | none | none | none | 47.123 (reporting, 40.3 s late) | 45.004 (reporting) |
| window_closed | 83.041 | 83.041 | 83.041 | 83.041 | 83.041 |
| load_stopped | 83.554 | 83.466 | 83.464 | 83.552 | 83.477 |

"End of reporting": sent about 15 ms before the resetting line, so the 1 s X1 poll first saw them in
resetting. Every milestone was placed by its own `at`.

### 2.3 Reports (b)

All five validate as `DemoReport` (`wallet_contract.models.demo`, contract 0.4.0, the A5 venv).

| Run | outcome | failed | first_failed_at | first_ack_after_promotion_at | mttr_estimate_s | promoted | D389 |
|---|---|---|---|---|---|---|---|
| 1 | no_failover | 0 | null | null | null | null | held (no MTTR, 0 failed: null) |
| 1 rep | no_failover | 0 | null | null | null | null | held |
| 2 | false_failover | 109 | 06:30:03.740 | 06:30:06.776 | 3.036 | patroni-1 | held (MTTR >= 0, both milestones sent) |
| 3 | failover | 111 | 06:38:20.133 | 06:38:23.198 | 3.065 | patroni-2 | held |
| 4 | failover | 816 | 06:50:40.411 | 06:51:03.610 | 19.427 | patroni-2 | held |

Expected outcomes met: failover on both slow-then-crash runs, no_failover on slow-recovers reactive.
slow-recovers proactive on kind-placeholder-3: false_failover. Recorded runs for comparison: 90b8
107 failed, MTTR 3.047; a87c 124, 3.085; 038d 781, 19.277. Run 3, as a87c: the act's switchover
promoted another member first, so `role_at_freeze=replica` for patroni-0. Run 4: `role_at_freeze=primary`.
`basis` is `live_estimate` in all five.

### 2.4 Act against control-plane.jsonl (f, D386)

| Run | act milestone | jsonl line | Difference |
|---|---|---|---|
| 2 | 06:30:01.514Z | seq 11, wall_ns 1796797801514661325, score 0.2929, threshold 0.25, mode act | +0.000 ms (ms truncation of 0.661 ms) |
| 3 | 06:38:17.901Z | seq 12, wall_ns 1796798297901275269, score 0.3592 | +0.000 ms (0.275 ms truncation) |

Runs 1, 1 rep and 4 (reactive): no `decision == "act"` line, no act milestone. `primary_frozen` equals
the issuer's `freeze_wall_ns_before` (run 3 06:38:46.880585Z, run 4 06:50:36.673748Z) to the ms.

### 2.5 X1 at idle (h)

At idle after each run, X1 kept: run_id, milestones, arm, scenario, end_reason, message, report,
theta, fault_deadline (all nine as listed in the prompt). theta is null on the reactive arm by design
(`runner.py:50`). fault_enabled false. In blocked, X1 shows the block message (step 4). Difference:
replacing the pod (step 9b) drops everything (new pod: run_id null).

### 2.6 The user's answers (i, k)

- k (run 1): `/status` showed the demo-run banner, linking to `/demo`; no run-lock banner; nothing
  paused; after the run the banner went away without a reload.
- Lane: not sent in run 1; sent in the repeat and runs 2 to 4. Transfers outside the failover gap
  succeeded; inside it they failed; each showed an outcome.
- Live curve against the recorded run: run 1 identical (no failures in either). Runs 2 to 4: the
  spike pattern matched; the live failure bars sit 2 to 8 s to the left of their own live markers
  (Section 3.3). Run 2: live spike 7 to 9 s earlier than 90b8's (kind acted at +14.6 s, 90b8 at
  +21.3 s). Run 3: live bars about +15 to +18 s, a87c's about +16 to +19 s. Run 4: live failures
  about +41 to +64 s against live markers frozen +45.0, first fail +48.7, promoted +70.6.
- Nothing else looked wrong.

## 3. Times

### 3.1 The four runs (d), seconds, in-cluster stamps

| | Run 1 | Run 1 rep | Run 2 | Run 3 | Run 4 |
|---|---|---|---|---|---|
| Fault press (API access log) to injection | 1.125 | 0.912 | 0.820 | 0.907 | 0.908 |
| fault_pressed to injection | 0.935 | 0.800 | 0.733 | 0.736 | 0.712 |
| Injection to window_closed | 83.041 | 83.041 | 83.041 | 83.041 | 83.041 |
| window_closed to load_stopped | 0.513 | 0.425 | 0.423 | 0.511 | 0.436 |
| Drain wait (loadgen stop to the next step, status idle with this last_run_id) | 0.45 | 0.37 | 0.37 | 0.45 | 0.40 |
| reporting | 6.622 | 6.596 | 8.881 | 6.584 | 6.500 |
| resetting | 60.980 | 60.530 | 67.677 | 73.868 | 76.620 |
| Start (POST) to idle | 281.607 | 213.108 | 211.475 | 218.953 | 220.277 |

The fault press time is the demo-control access-log stamp (pod clock); injection is the netem-seen
stamp (chaos-daemon on the node). Both are in-cluster stamps on Docker Desktop's VM clock (ruling 8).
Every keyed POST arrived exactly once (6e): one `POST /api/demo/runs` and one `.../fault` per run,
each 202.

### 3.2 Q1 delta (e)

delta = `load_started.at` minus the manifest's `clocks.start.wall`. Exec = the log line
`+ kubectl ... loadgen start` (written just after `LOAD_START_NS`, line 543) to `LOAD_UP_NS`
(`load_started.at`, lines 549 and 558).

| Run | clocks.start.wall | load_started.at | delta | exec |
|---|---|---|---|---|
| 1 | 06:04:55.410700Z | 06:04:55.439Z | +0.028 s | 2.217 s |
| 1 rep | 06:09:45.687673Z | 06:09:45.708Z | +0.020 s | 0.350 s |
| 2 | 06:29:07.182634Z | 06:29:07.203Z | +0.020 s | 0.336 s |
| 3 | 06:37:13.396280Z | 06:37:13.429Z | +0.033 s | 0.416 s |
| 4 | 06:49:06.318586Z | 06:49:06.341Z | +0.022 s | 0.330 s |

Against `schedule_start_mono_ns` by the start anchor (start + 100 ms, live `t_s` 0), each delta is
about 0.07 to 0.08 s negative. Run 1's exec was the first after the loadgen upgrade.

### 3.3 Clock finding on kind

Inside the kind node the wall clock gains on CLOCK_MONOTONIC:

| Run | manifest wall start to end | mono start to end | wall - mono | summary placement_gap_ms (near - anchor, at injection) |
|---|---|---|---|---|
| 1 | 134.411 | 125.360 | 9.051 (7.2 %) | 2137.474 |
| 1 rep | 135.426 | 127.302 | 8.124 (6.4 %) | 2050.304 |
| 2 | 123.209 | 115.985 | 7.224 (6.2 %) | 2410.467 |
| 3 | 129.904 | 120.466 | 9.438 (7.8 %) | 5495.993 |
| 4 | 128.815 | 120.567 | 8.248 (6.8 %) | 8248.048 |

The live feed's seconds are on loadgen-0's monotonic clock; milestones are wall time. On kind the
live bars are drawn left of their markers by about the gap at injection (the user's screenshots: 2 to
3 s in run 2, about 7 s in run 4). On EKS, A2 measured -0.001 ms (038d, a87c). No WSL time step was
seen in WSL-side readings; WSL stamps were used only for step 6a's latencies.

### 3.4 summary inside loadgen-0 (g)

"summary re-run, not the run's own execution": the same `loadgen summary` arguments, run while X1 was
idle, inside a `python3 -I` wrapper (`subprocess.run`, `time.monotonic`,
`resource.getrusage(RUSAGE_CHILDREN).ru_maxrss`; no `/usr/bin/time` in the image). Output fields
equal to the run's own `summary.json`.

| Run | acks.jsonl rows | wall | peak RSS |
|---|---|---|---|
| 1 | 6259 | 0.283 s | 33824 KiB |
| 1 rep | 6356 | 0.278 s | 34128 KiB |
| 2 | 5794 | 0.240 s | 32728 KiB |
| 3 | 6018 | 0.236 s | 33212 KiB |
| 4 | 6023 | 0.225 s | 33560 KiB |

The run's own execution, from `demo-run.log` (exec included): run 1 0.351 s. Pod peak since start
(cgroup `memory.peak`, includes the load runs): 98402304 bytes (93.8 MiB) after run 4, against
`memory.max` 536870912 (limit 512Mi; request 256Mi).

## 4. OQ91: latency and caching (step 6)

10 GETs each from WSL (`curl`), 05:56:4xZ, tunnel up, API idle:

| URL | Status, type | Median | Max |
|---|---|---|---|
| https://fyp-api.shawncloud.dev/api/loadgen/status | 10 x 200 application/json | 144 ms | 178 ms |
| https://fyp-control.shawncloud.dev/api/demo/status | 10 x 200 application/json | 115 ms | 153 ms |
| <vercel>/api/loadgen/status | 10 x 200 application/json | 98 ms | 146 ms |
| <vercel>/api/demo/status | 10 x 200 application/json | 100 ms | 374 ms |

No HTML challenge page. Vercel routes, all 20 answers: `cache-control: public, max-age=0,
must-revalidate`; no `age` header; `x-vercel-cache: MISS`; `cf-cache-status: DYNAMIC`; `checked_at`
different on every answer. No HIT.

- 6c: `<vercel>/demo` 200 text/html. Ghost files, each 200 `application/json; charset=utf-8`:
  slow-then-crash-reactive 13313 bytes `47856458...7648`; slow-then-crash-proactive 13938
  `6c9d3bd9...12a8`; slow-recovers-proactive 13516 `0428e28f...a42e`; slow-recovers-reactive 12343
  `e51317ae...b018`. All equal to demo-b3.md Section 2.
- 6d: "Key accepted"; the API logged one `GET /api/demo/auth` 204 at 05:58:09.679Z.
- 6e: every keyed POST arrived once (3.1). No retry seen. Vercel's proxy timeout was not exercised
  (no request ran long).

## 5. Abort and timeout cases (step 8)

Times from the abort POST (access log) to X1 idle `phase_since`. In every case X1 showed the
script's phase (resetting) until the script exited, and idle only after.

| Case | Folder | Press | Phase at press | Trap steps in demo-run.log | Exit | Press to idle | End reason, message |
|---|---|---|---|---|---|---|---|
| 8a | c1c7 | 06:54:28.754 | preparing (in db-reset.sh) | ABORT; resetting; quiet 0 s | 3 at 06:54:29.265 | 0.88 s | aborted, "aborted: SIGTERM in phase preparing" |
| 8a again | 0cf0 | 07:12:32.546 | preparing (in db-reset.sh) | as above | 3 at 07:12:33.156 | 1.01 s | the same |
| 8b | 885a (SR proactive) | 06:28:09.115 | fault_armed, 50 s in | loadgen stop; disarm; config log 1.0; status; quiet 0 s | 3 at 06:28:11.083 | 2.33 s | aborted, "aborted: SIGTERM in phase fault_armed" |
| 8b | 8505 (STC reactive) | 06:48:32.620 | fault_armed, 59 s in | as above | 3 at 06:48:34.702 | 2.45 s | the same |
| 8c | fe2d | none | fault_armed 180.163 s | ABORT at 06:58:51.836 (fault_ready + 180.152 s); loadgen stop; disarm; config log 1.0; status | 3 at 06:58:53.899 | idle 06:58:54.315 | aborted, "aborted: Inject fault not pressed within 180 s" |
| 8d | fae0 | 07:13:23.340 | warming_up | loadgen stop; disarm; config log 1.0; status | 3 at 07:13:25.276 | 2.31 s | aborted, "aborted: SIGTERM in phase warming_up" |
| 8e | b027 | 07:18:04.656 | observing, inj + 27.4 s | loadgen stop; NetworkChaos delete; check; disarm; config log 1.0; status; issuer settle (polls every 5 s); member back; switchover to patroni-0; 59.5 s quiet | 3 at 07:20:27.942 | 143.7 s | aborted, "aborted: SIGTERM in phase observing" |
| 8f | 3916 | 07:23:39.657 | observing, inj + 63.9 s (frozen at +46.35) | as 8e; no thaw | 3 at 07:25:31.286 | 112.0 s | the same |

- 8a: both aborts landed while `db-reset.sh` ran (`Terminated` in the log). The Jobs still
  completed: `db-reset-20261209t065426z` `reset.completed` 06:54:27.794 (before the press);
  `db-reset-20261209t071232z` `reset.completed` 07:12:33.362, Job complete 07:12:36, 2.4 s after X1
  idle (request A4-1).
- 8c: X1 milestones load_started, fault_ready, load_stopped; the page showed "Last run: Aborted" and
  "aborted: Inject fault not pressed within 180 s" (the user's screenshot).
- 8d: two tabs, both with the key. `POST /api/demo/runs` 202 at 07:12:55.439, 409 at 07:12:55.867
  (0.43 s apart). The 409 tab showed inline "Another run is in progress. Wait for it to finish.".
  Both tabs then showed the same run.
- 8e: the freeze still came (by design: the trap lets the issuer run out): freeze due 07:18:22.244,
  role read 07:18:25.420 (3.2 s after due), `primary_frozen` +48.185 as primary, kill 07:18:58.351,
  issuer exit_code 0. 117 X1 reads in resetting, then idle.
- 8f: the trap waited for the kill (07:23:55.034, +79.2 s), never thawed. Patroni history: patroni-1
  promoted 07:23:47.155; the killed patroni-0 restarted (restart count 26), rejoined streaming, and
  the reset's switchover made it leader at 07:24:22.818. 95 X1 reads in resetting.
- After every case: recovery check idle, no NetworkChaos, `cp-ctl.sh status` armed false, log 1.0,
  kind-placeholder-3, Patroni patroni-0 leader with 2 streaming, L1 idle.
- All 13 folders were copied before step 9 (ruling 3).

## 6. Keys and contact (step 9)

- a. `GET https://fyp-control.shawncloud.dev/api/demo/auth` with made-up keys
  (`i1-wrong-<12 hex>`): 07:27:25.29 to 07:27:26.00, five 401 `DEMO_BAD_KEY` "Wrong demo key.";
  sixth 07:27:26.144 429 `DEMO_RATE_LIMITED` "Too many wrong demo keys; the controls are locked for
  60 s."; no header 07:27:26.295 422 `VALIDATION_ERROR` "header.X-Demo-Key: Field required". The
  user's Check key at 07:27:42.595: 429, the page showed "Too many wrong keys". At 07:28:45.347:
  204, "Key accepted".
- b. Done twice (the user asked to see it again).
  - First: scale 0 at 07:29:01.732, pod gone 07:29:02.595, scale 1 at 07:29:22.598, Ready
    07:29:28.657. Public X1 answered Cloudflare 502 ("error code: 502") or timed out from 07:29:02.9
    to 07:29:27.8, then idle (`phase_since` 07:29:24.378). New process 07:29:23.873, startup check
    done before readiness.
  - Second: scale 0 at 07:30:46.539, gone 07:30:48.049, scale 1 at 07:31:08.051, Ready
    07:31:12.404, public X1 idle by 07:31:23. The public poll log of this repeat is unusable (a
    scripting error); server-side times only.
  - The user: "Lost contact with the control API" appeared and then the page returned to normal.
    Idle during the gap was not specifically confirmed. "Startup check in progress" was not seen
    (the check ends before the pod is Ready).

## 7. End (step 10)

- The user ran `infra/scripts/tunnel-down.sh kind`. After it: no `tunnel` release, no tunnel pod,
  Secret `experiment/demo-key` NotFound; `https://fyp-control.shawncloud.dev/api/demo/status` 530.
- The key file stayed in the pod's mount for about 1 to 2 min after the Secret was deleted (present
  at 07:32:0x, gone by 07:33:0x); then X1 "No demo key is configured, so the controls are refused."
- Final: demo-control 1 replica, idle; loadgen 0.3.0 idle; no NetworkChaos; control plane armed
  false, log 1.0, kind-placeholder-3; Patroni patroni-0 (designated) leader, patroni-1 and patroni-2
  streaming, lag 0. Releases: loadgen revision 2, demo-control revision 1, wallet revision 2 (the
  other session's). kind left running.
- Docker end records: Section 0.

## 8. Deviations

1. Step order: the user ran `demo-key.sh new` and `tunnel-up.sh kind --other-unreachable-ok` before
   step 5 (tunnel up 05:04:44Z). Without the tunnel the wallet on Vercel could not reach the API and
   no account could be opened. Step 6's checks ran after step 5 as written.
2. Step 5: the probe ran twice (the user's request); the second without a restart.
3. Step 7: slow-recovers reactive ran twice (both completed). The user did not send a lane transfer
   in run 1.
4. Step 8b: covered by two deliberate aborts in fault_armed (the user forgot to inject in time):
   slow-recovers proactive and slow-then-crash reactive, not slow-recovers reactive. 8a was done
   twice (the second before 8d). 8e's abort came at inj + 27.4 s, not about +20 s.
5. Step 9b done twice; the second public poll log is unusable.
6. Steps 2d and 9b: "Startup check in progress" not observable on kind.
7. Step 4: the NetworkChaos name is lowercased (`...t044047z`), and it has `duration: 10m`.
8. Kind lock: the wallet release was upgraded by another session at the user's request (Section 0).
9. Twice a `pkill -f` of mine matched its own shell and ended that command; the cluster was not
   affected (the first time it stopped my port-forward; the restart then ran in the next command).
10. Step 0: Patroni's leader was patroni-1 at the start; run 1's preparing switched back to patroni-0.

## 9. Facts for E1

Commands used (from the worktree; `--context kind-fyp` dropped on EKS, which uses its own context):

```
helm upgrade loadgen infra/charts/loadgen -n experiment -f infra/charts/loadgen/values-local.yaml --timeout 5m
kubectl -n experiment rollout status statefulset/loadgen --timeout=300s
kubectl apply -f infra/manifests/namespace-chaos-mesh.yaml
helm install demo-control infra/charts/demo-control -n experiment -f infra/charts/demo-control/values-local.yaml --timeout 5m
kubectl -n experiment rollout status deployment/demo-control --timeout=300s
kubectl -n experiment exec deploy/demo-control -- demo-control self-check
infra/scripts/rbac-check-demo.sh kind
kubectl get --raw /api/v1/namespaces/experiment/services/demo-control:8080/proxy/api/demo/status
kubectl -n experiment exec loadgen-0 -- loadgen start --mode evaluation --seconds 60 --rate 5 --seed 20261105 --scenario steady
infra/scripts/demo-key.sh new                                   # the user
infra/scripts/tunnel-up.sh kind --other-unreachable-ok          # the user
infra/scripts/demo-fetch.sh kind --skip-existing
kubectl -n experiment exec loadgen-0 -- cat /runs/<run_id>/manifest.json
kubectl -n experiment scale deploy/demo-control --replicas=0|1
infra/scripts/tunnel-down.sh kind                               # the user
```

- Kind times: loadgen upgrade 10.4 s; demo-control install to Ready 12.8 s; startup check 0.4 to
  0.5 s; demo-control pod replacement 2 to 7 s; Start to idle 211 to 220 s (282 s with a
  switchback); fault press to injection 0.8 to 1.1 s; reporting 6.5 to 8.9 s; resetting 60.5 s
  (slow-recovers reactive) to 76.6 s (slow-then-crash); abort in observing to idle 112 to 144 s.
- On EKS: open the tunnel before any wallet check (the wallet on Vercel needs it). Expect exec
  latency of 4 to 14 s per call (plan 16.1): longer phases, later milestones, and possibly a visible
  "Startup check in progress", which kind never showed. The startup check stays blocked until Chaos
  Mesh is up (A5 13.4).
- The wallet now runs wallet-services 0.2.2-a0f3b25 (contract 0.5.0, `1b2b17d5...a7f0`), pinned on
  main for kind and EKS. The Load Generator and demo-control carry wallet_contract 0.4.0; on kind all
  runs passed with that mix.
- `demo-fetch.sh` before anything that replaces the demo-control pod (rollout restart, scale, helm
  upgrade, eks-down.sh): the run folders are in its emptyDir, and X1's last run goes with the pod.
- After `tunnel-down.sh` the key file can stay in the pod for 1 to 2 min.
- The kind clock gap (3.3) should not appear on EKS; if live bars sit left of their markers there,
  compare summary's `placement_gap_ms`.
- Each keyed POST through Vercel arrived once; Vercel served `x-vercel-cache: MISS` on every X1 and
  L1 answer.
- The trap never cancels the issuer: an abort after injection on slow-then-crash still freezes and
  kills the target (8e, 8f). Plan for 2 to 2.5 min of reset after such an abort.

## 10. Requests to other packages

- A5:
  1. X1 stays idle during an evaluation run that starts while the API is idle (probe 2): the
     recovery check runs only at startup, after a failed exit, and every 30 s while blocked. A keyed
     Start during such a run would be accepted and would fail later in the script. Consider
     refusing Start while L1 is not idle.
  2. "Startup check in progress" is never visible on kind (the check ends before readiness). Plan
     15.4 ("up to about a minute") describes EKS only.
  3. The key stays valid in the pod for 1 to 2 min after `tunnel-down.sh` (kubelet sync of a deleted
     optional Secret). Harmless with no tunnel; a note for the checklist.
- A4:
  1. The trap does not wait for a `db-reset` Job started by `db-reset.sh`: on abort in preparing the
     Job can run on after X1 shows idle (07:12:36, 2.4 s after idle). Consider waiting for the Job in
     the trap.
  2. The reset's message "killed member back, switchback to patroni-0, 60 s of quiet" is X1's
     message at idle after every completed run, also on slow-recovers runs with no kill and no
     switchback.
- A2 and B3: on kind, live seconds (monotonic) and milestones (wall) drift apart by 2 to 8 s at
  injection (3.3). EKS is not affected. A note for the write-up, or a placement by summary's near
  offset if kind is ever the demo.
- B1: Vercel retries on external rewrites: none seen (each keyed POST once). The proxy timeout was
  not exercised.
- B2: none. The user reported no fault in the states seen (each phase, last run with its end
  reason, Lost contact, the 409 alert, Too many wrong keys, Key accepted).
- B3: none beyond the clock note.
- C1: none.
- Plan owner: plan 3 and 4.5 name wallet-services 0.2.0 and contract 0.4.0 for the wallet; kind and
  main now carry 0.2.2 and contract 0.5.0 (the user's notes of 9 Dec already say so).
