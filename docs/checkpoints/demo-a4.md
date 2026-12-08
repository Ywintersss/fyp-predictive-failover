# Demo console, package A4: stop report

Package A4: `infra/scripts/experiment/demo-run.sh`, its offline tests and its
`eks-run.sh` entry. Brief A4 v1.0 (7 Dec 2026), the user's eight answers
(7 Dec), plan v1.3 Sections 5.3 and 6. Branch `demo/a4`, worktree
`../fyp-predictive-failover-a4`, from main `a3f3f1e`. Offline only: no
cluster, no AWS, no kind call.

Commits (no push, merge or tag):

| Commit | What |
|---|---|
| `9ada8e4` demo-a4/1 | demo-run.sh, and its eks-run.sh ALLOWED entry and header line |
| `0ad0fc2` demo-a4/2 | tests/demo-run (run.sh, fake/fake.py, fake/check_out.py) |
| `33004ad` demo-a4/3 | wait for the run to end before `loadgen summary` (A2's drain, see 3 item 4) |
| this commit demo-a4/4 | this report and the implementation-notes entry |

## 1. What was built

`demo-run.sh --arm reactive|proactive --scenario slow-then-crash|slow-recovers --dir <repo>/docs/evidence/demo/<folder> [--designated patroni-N] [--fault-timeout-s 30..180]`

- Arguments: checked against fixed lists. `--fault-timeout-s` defaults to 180.
  `--dir` must be an existing folder directly under `<repo root>/docs/evidence/demo/`,
  with a name matching `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`, and no `inject` file in it yet.
  The script exports `EV_TAG=demo` and `EV_DIR_NAME=demo/<folder>` (answer 5), so
  `netchaos.sh` writes its manifest into the run folder.
- Target: `FYP_TARGET=incluster|eks|kind` is required.
  - incluster: `lib/target.sh` `fyp_incluster_check`, and `FYP_CLUSTER=kind|eks` is required
    (answer 2). Unset or any other value exits 1.
  - eks and kind: the cluster is the target. eks needs `KUBECONFIG` and an EKS API server,
    as `eks-run.sh` gives. kind without `KUBECONFIG` uses `kind get kubeconfig --name fyp`.
  - The cluster picks the values file and the expected parameter set: `eks-cal-1` from
    `values-eks.yaml` on eks, `kind-placeholder-3` from `values-local.yaml` on kind.
    `FYP_VALUES` is ignored, and zone labels are never used to infer the cluster.
- stdout: only the 5.3 JSON lines (run_id, phase, milestone, injection, report, error),
  built with `jq -c` and written straight to fd 3, which is the original stdout. Everything
  else goes to stderr with a timestamp. Times are ISO 8601 UTC with milliseconds.
- Phases, in plan Section 6 order: preparing, warming_up, fault_armed, observing,
  reporting, resetting. The time of each step is in Section 9.
- Exit codes: 0 completed, 1 error, 2 gate failed, 3 aborted (SIGTERM, SIGINT, or the
  fault timeout).
- Abort trap (TERM and INT). From the moment the trap runs, later signals are ignored.
  It runs every step below whatever any one of them returns, emits the phase line
  `resetting` with `aborted: SIGTERM in phase <p>`, and exits 3. It never thaws: no
  `--blip`, no `--kill-frozen`, and no thaw exists in any script it calls.
  1. Waits for a background apply or result read; it never kills one (see 3 item 6).
  2. `loadgen stop`. If that fails, a `loadgen status` reporting idle counts as stopped.
  3. Deletes this run's NetworkChaos. Then `netchaos.sh check`; if anything remains, it
     deletes only `data/demo-delay-*` and reports any other NetworkChaos as
     "NetworkChaos ns/name is not a demo fault: left alone", without touching it (answer 8).
  4. `cp-ctl.sh disarm`, then `config log 1.0` and a status readback.
  5. Settles the issuer. If a watch-freeze was started after an apply began, it polls
     `--result` every 5 s until `exit_code=` (the freeze and kill run to the end).
     Otherwise it reads the result once.
  6. Reset: the killed member back (Ready and streaming), the cluster healthy, the
     switchback to the designated leader, then 60 s of quiet.

  An abort before the apply has no issuer to settle (answer 3).
- Run ID: the Load Generator's, from `loadgen start` in warming_up (answer 1). It is checked
  against cp-ctl.sh:41's regex, emitted as the run_id line, and written as `run_id=` into
  `<dir>/demo-run.state`.
- Quiet state (answer 7): `<dir>/demo-run.state`, seeded read-only from the newest sibling
  `docs/evidence/demo/*/demo-run.state` with its run_id lines dropped. It is updated through
  `scenario.py state-set`, and the quiet time comes from `scenario.py quiet`.
- Issuer (answer 3), for both scenarios: started in observing, immediately before
  `netchaos.sh apply`, with `--timeout 60`.
  - slow-then-crash: `--watch-freeze <leader> --delay 45 --kill-delay <ttl+10>`.
  - slow-recovers: `--watch`.
  - `WATCH-FREEZE: OK` or `WATCH: OK` must appear before the apply; if it doesn't, an error
    line and exit 1, with nothing applied.
- The `act` milestone is a stated deviation (answer 4); see Section 7.

## 2. Tests and results

`infra/scripts/tests/demo-run/run.sh`: 72 PASS offline. With
`FYP_EVIDENCE=<main checkout>/docs/evidence/runs` it is 74 PASS (the two evidence cases);
without it, one SKIP line. Commit demo-a4/2's message says 73 cases; that number counted the
"ALL PASS" line, and the real count was 72.

How the tests run:

- Virtual clock: a fake `date +%s%N` prints a clock file and a fake `sleep` advances it. A
  full run takes about 2 s of real time; the whole suite takes about 45 s.
- Scratch repository: copies of demo-run.sh, scenario.py, the two scenarios, lib/target.sh
  and both values files.
  - The six leaf scripts and kubectl are wrappers around `fake/fake.py`, a scripted Patroni,
    Chaos Mesh, control plane and Load Generator.
  - Every other `infra/scripts/*.sh`, `experiment/*.sh` and `lib/*`, and `aws` and `kind`, is
    a fake that logs a forbidden call and exits 99.
- Each run uses `setsid env -i`, and signals go to the whole process group, as the API sends
  them.

| Group | Cases |
|---|---|
| A1 | kind, slow-then-crash, proactive, leader patroni-1: switchback in preparing; exact phase and milestone order; every leaf call in order with its arguments (5 ms 180 s, freeze 45, kill 30 = ttl 20 + 10, rate 50, seed 20261105, issuer `--timeout 60`); window_closed = injection + 83.041 s; fault_pressed 3.0 to 3.3 s after fault_ready; act +14.290, promotion +17.810, primary_frozen +45.000; report failover, theta 0.25, promoted patroni-1, 124 failed, MTTR 3.085; `--from`/`--promotion` arguments; the issuer starts after the inject file and the arm, before the apply; writes only in its folder; run_id in demo-run.state; no thaw-capable call |
| A2 | incluster, FYP_CLUSTER=eks, slow-recovers, reactive: designated by the us-east-1b zone (no switchover); `--watch`; apply 5 120; `--promotion none`; no frozen/act/promotion/failure milestones; report no_failover, theta null; gate takes eks-cal-1 |
| A3 | eks, slow-recovers, proactive, `--designated patroni-0` (no node reads): act +21.344, report false_failover |
| A4 | stdout closed after one line (the API dies): the run, cleanup and reset go on, exit 0, report.json written. Mutation-checked: without `trap '' PIPE` it exits 141 |
| B | fault timeout 30 s: exit 3, resetting "Inject fault not pressed within 30 s"; stop, disarm, log 1.0; no issuer, no apply; the script never creates `inject` |
| C | SIGTERM in preparing (held in pre-run-gate.sh): nothing to undo, no load/config/arm/fault/issuer, no warming_up. SIGTERM in fault_armed (held in the inject poll): stop, disarm, log 1.0, no issuer, no NetworkChaos call. SIGTERM in observing at injection + 10 s (before the freeze) and + 60 s (after it), with a foreign `chaos-testing/other-x` and a stale `data/demo-delay-5ms-old`: trap order stop, delete, check, delete old, check, disarm, log 1.0, issuer result, switchback; the freeze (+45 s) and kill run out; other-x reported and left alone; the reset waits for the killed member. Every case exits 3 and never thaws |
| D | gate fails (frozen cgroup on patroni-1): exit 2, no load, no config. FYP_CLUSTER=kind with a control plane on eks-cal-1: exit 2. pre-run-gate.sh fails: exit 2. loadgen start fails: exit 1, no run_id, config back to log 1.0. issuer does not start: exit 1, nothing applied. apply fails: exit 1, trap waits for the issuer's own end (exit_code 8). Only skip_stale evaluations: no fault_ready, exit 1 at 90 s |
| E | refusals, each exit 1 with one error line and no call: --dir outside, nested, through `..`, missing; --arm both; --scenario crash; --fault-timeout-s 500; --designated patroni-7; extra argument; FYP_TARGET unset; incluster without KUBERNETES_SERVICE_HOST (target.sh's reason); incluster without FYP_CLUSTER, and FYP_CLUSTER=prod; eks without KUBECONFIG; an existing inject file |
| F | every stdout line of all 31 runs is a valid 5.3 line (`fake/check_out.py`: exact keys, types, ISO ms, phase and kind sets, report fields); forbidden.log empty (no scenario-run.sh, loadgen-run.sh, other script, lib/aws-lab.sh, aws or kind); the code runs only the six leaf scripts and sources only lib/target.sh; no aws in the code |
| G | the extracted `nonstale evaluations` and `act line` blocks (unit cases); with FYP_EVIDENCE, the act time on a87c and 90b8 (Section 7) |

shellcheck (`-x`): `demo-run.sh`, `eks-run.sh` and `tests/demo-run/run.sh` are clean.
`py_compile` of both fakes: OK.

Suites before and after (exit code, PASS lines):

| Suite | Before | After |
|---|---|---|
| aws-lab | 0, 11 | 0, 11 |
| candidate-summary | 0, 16 | 0, 16 |
| copy-out | 0, 17 | 0, 17 |
| cp-ctl | 0, 53 | 0, 53 |
| cp-hook | 0, 38 | 0, 38 |
| cp-status | 0, 6 | 0, 6 |
| demo-run | (new) | 0, 72 (74 with FYP_EVIDENCE) |
| eks-down | 0, 152 | 0, 152 |
| eks-run | 0, 10 | 0, 10 (ALLOWED 17 -> 18 entries; header lists every entry) |
| eks-up | 0, 4 | 0, 4 |
| fault-timing | 0, 13 | 0, 13 |
| freeze-kill | 0, 50 | 0, 50 |
| incluster | 0, 35 | 0, 35 |
| issue-time | 2, 0 | 2, 0 (evidence is in the main checkout only; same before and after) |
| issuer-record | 0, 27 | 0, 27 |
| link-probe | 0, 7 | 0, 7 |
| link-sim | no run.sh | no run.sh |
| netchaos | 0, 51 | 0, 51 |
| pre-run-gate | 0, 10 | 0, 10 |
| prom-export | 0, 3 | 0, 3 |
| release-table | 0, 29 | 0, 29 |
| report-print | 0, 10 | 0, 10 |
| row-identity | 0, 24 | 0, 24 |
| scenario-run | 0, 86 | 0, 86 |
| secret-scripts | 0, 43 | 0, 43 |
| step7-verdicts | 0, 0 (SKIP) | 0, 0 (SKIP) |
| tunnel | 0, 84 | 0, 84 |
| wallet-hook | 0, 17 | 0, 17 |

A2: not merged. Main is still `a3f3f1e`, so the tests could not be rerun against A2's merged
code. A2's branch `demo/a2` (`aa4ecc4`, with its stop report) was read, not run. Its CLI
matches every call here:

- `start --mode demo --seconds --rate --seed --scenario` prints the run ID; exit 1 on refusal.
- `stop`.
- `status` prints JSON with `state` and `last_run_id` (server.py RunStatus).
- `summary --run --from --promotion` takes ISO with Z and at most microseconds; demo-run.sh
  passes microseconds.
- The `summary` output keys used are `failed_transfers`, `first_failed_at`,
  `first_ack_after_promotion_at` and `mttr_estimate_s`.

## 3. Deviations

1. `fault_ready` is emitted together with the `fault_armed` phase line, once the warm-up has
   given 6 non-stale evaluations. The brief groups `fault_ready` with warming_up. This way the
   API's fault route can never be pressed before the warm-up ends.
2. The act milestone comes from `cp-ctl.sh fetch`, at the line's wall_ns, not from a near
   placement (answer 4). See Section 7.
3. A second `promotion` milestone. In observing, a live one comes from /cluster (the first read
   that shows another leader, so the console can show it at once). In reporting, the
   authoritative one comes from the Patroni history row (D300 rule), at the row's Timestamp.
   Consumers take the last milestone of each kind. If the history can't be read, the observed
   promotion is used, with an error line.
4. Before `loadgen summary`, the script polls `loadgen status` until it shows `state` idle and
   `last_run_id` equal to this run, for up to 60 s. Reason: A2's report 4.1 says that after
   `stop`, open requests drain for up to 45 s and summary counts only what is on disk. If the
   poll runs out, an error line, and the summary goes ahead.
5. SIGPIPE is ignored. If the API dies, writes to fd 3 fail and the run, cleanup and reset go
   on; plan 5.3 item 5 says the run is not left half-done. Tested (A4).
6. The trap waits for a background `netchaos.sh apply` or `--result` rather than killing it.
   Killing the subshell would leave its netchaos.sh running beside the cleanup. Both are
   bounded: kubectl under `timeout 20`, and the apply's record poll at 30 s.
7. A warm-up that doesn't reach 6 non-stale evaluations within 90 s of the load start exits 1
   (error), not 2. The gate had already passed.

## 4. Facts for the next package

- Exact invocation on EKS. Run from the repo root on the laptop, with the folder created first:

  ```
  mkdir -p docs/evidence/demo/<folder>
  infra/scripts/eks-run.sh experiment/demo-run.sh --arm proactive --scenario slow-then-crash --dir "$PWD/docs/evidence/demo/<folder>" [--designated patroni-N] [--fault-timeout-s 180]
  ```

  eks-run.sh exports `FYP_TARGET=eks` and its own `EV_TAG` and `EV_DIR_NAME`; demo-run.sh
  overrides the last two with `demo` and `demo/<folder>`. In the cluster (A5's pod), the
  environment needs `FYP_TARGET=incluster FYP_CLUSTER=eks`.
- The API's side (A3):
  - Create `<dir>` before launch and create `<dir>/inject` on the fault press. The script
    polls it every 0.2 s and refuses to start if `inject` already exists.
  - Stop the run with SIGTERM to the process group.
  - Exit codes are 0, 1, 2 and 3.
  - The fault route is valid only between `fault_ready` and `fault_pressed`.
- Files written in `<dir>`:
  - `demo-run.state`, `report.json`, `control-plane.jsonl`, `history.json` and `issuer.txt`;
  - the netchaos manifest `demo-delay-<ms>ms-<stamp>.yaml`;
  - `gate-*`, `cp-*` and `loadgen-*` outputs;
  - `designated.txt` (eks or incluster on eks, without `--designated`).

  The script writes nothing outside `<dir>` except its `mktemp` work folder, which it
  removes.
- Tools the image needs: bash, GNU `date` (`%N`, `-d @s.n`), `timeout`, `kubectl`, `jq`,
  `python3`. `kind` only for FYP_TARGET=kind without KUBECONFIG.
- Constants: window 83.041 s; load 420 s; quiet 60 s; warm-up at most 90 s; 6 evaluations;
  issuer timeout 60 s; netem wait 90 s; issuer end wait 120 s; rejoin wait 150 s; drain wait
  60 s; designated zone us-east-1b.

### 4.1 Gate checks and the scenario-run.sh lines they copy

| Check | demo-run.sh | scenario-run.sh |
|---|---|---|
| 1.1 netchaos.sh check | 454 | 430 |
| 1.1 freeze-kill.sh --check on 3 members | 457 | 434, 439 |
| 1.1 netchaos.sh qdisc netem=no on 3 members | 459 | 436-437, 440 |
| 1.2 cp-ctl.sh status: params_id and sha (scenario.py status-params), mode log, threshold 1.0, not armed | 464-474 | 443-455 |
| 1.3 /cluster: 3 members, 2 streaming, no scheduled_switchover | 475-476, 251 | 458-467 |
| designated leader (zone on eks, else patroni-0, `--designated` wins) | 482-495 | 484, DESIGNATED_LEADER rule in header 44 |
| 1.4 switchover.sh --candidate, then gate items again (b) | 497-504 | 489-501 |
| target = leader; ttl from /proxy/config, kill ttl + 10 | 505-517 | 516-534 |
| 1.6 quiet window (scenario.py quiet, history age) | 518 (quiet_wait 278) | 564-584 |
| db-reset.sh | 520 | loadgen-run.sh:438 (scenario-run.sh calls it through loadgen-run.sh) |
| 1.5 pre-run-gate.sh | 521 | 585-587 |
| cp-ctl.sh config MODE THETA and readback | 524-530 | 544-552 |
| cluster_read (members in order, named one last) | 238-249 | 408-417 |
| member_back (Ready and streaming) | 255-260 | 651-655 |
| issuer start check `WATCH-FREEZE: OK` / `WATCH: OK` | 583, 587 | 619, 624 |

### 4.2 Where each value comes from

| Value | Source |
|---|---|
| latency, duration, freeze delay, rate, seed | `experiment/scenarios/<scenario>.yaml` through `scenario.py shell` (5 ms, 180 or 120 s, 45 s, 50/s, 20261105) |
| MODE, THETA | `--arm`: reactive = log 1.0, proactive = act 0.25 (plan 5.3) |
| expected params_id and sha | `scenario.py expected-params` on values-eks.yaml (eks) or values-local.yaml (kind) |
| designated leader | `--designated`, else the member on a us-east-1b node (eks), else patroni-0 |
| kill delay | Patroni `/proxy/config` ttl + 10 |
| run_id | `loadgen start` stdout |
| injection | issuer `--result` `netem_seen_wall_ns` (D313) |
| window_closed | injection + 83.041 s |
| primary_frozen | issuer `freeze_wall_ns_before` |
| act | first `decision == "act"` line of `cp-ctl.sh fetch`, wall_ns inside [load start, load stop] |
| promotion, promoted_member | first `patronictl history` row in [injection, injection + 83.041 s] with a new leader (D300) |
| failed_transfers, first_failed_at, first_ack_after_promotion_at, mttr_estimate_s | `loadgen summary` (A2) |
| outcome | promotion: failover (slow-then-crash) or false_failover (slow-recovers); else no_failover |
| non-stale evaluations | `cp-ctl.sh status` `body.evaluations`, minus skip_stale and action_result (Section 8) |

## 5. Every repo file read at run time (for A5's image)

- `infra/scripts/experiment/demo-run.sh`
- `infra/scripts/experiment/lib/scenario.py` (answer 6)
- `infra/scripts/experiment/scenarios/slow-then-crash.yaml`, `slow-recovers.yaml`
- `infra/charts/control-plane/values-eks.yaml`, `values-local.yaml`
- `infra/scripts/lib/target.sh` (incluster, and sourced by each leaf script)
- the six leaf scripts: `infra/scripts/cp-ctl.sh`, `netchaos.sh`, `freeze-kill.sh`,
  `switchover.sh`, `pre-run-gate.sh`, `db-reset.sh`
- `infra/scripts/lib/copy_out.py` (read by `cp-ctl.sh fetch`, cp-ctl.sh:150)
- `docs/evidence/demo/*/demo-run.state` (the newest sibling, read only)

The leaf scripts' own reads were found by grep for `source`, `.yaml`, `.py` and `REPO_ROOT`.
pre-run-gate.sh writes its judge.py into its work folder; db-reset.sh reads no repo file.

## 6. Every kubectl call (demo-run.sh)

All calls go through `timeout 20 kubectl` (`k`, line 112), except 243, which takes its own
timeout.

| Line | Subcommand | Resource | Namespace | Names |
|---|---|---|---|---|
| 183 | config view --minify | kubeconfig server (eks and kind only) | - | - |
| 243 | get --raw | pods/proxy `:8008/proxy/cluster` | data | patroni-0, -1, -2 |
| 256 | get pod -o jsonpath Ready | pod | data | the killed member |
| 264 | exec -c patroni `sh -c 'date +%s%N; patronictl history -f json'` | pod | data | patroni-0, -1, -2 |
| 309 | exec `loadgen stop` | pod | experiment | loadgen-0 |
| 312 | exec `loadgen status` | pod | experiment | loadgen-0 |
| 486 | get pod -o jsonpath spec.nodeName (eks without --designated) | pod | data | patroni-0, -1, -2 |
| 487 | get node -o jsonpath zone label | node | - | the three nodes |
| 510 | get --raw | pods/proxy `:8008/proxy/config` | data | patroni-0, -1, -2 |
| 537 | exec `loadgen start --mode demo ...` | pod | experiment | loadgen-0 |
| 660 | exec -c patroni `patronictl history -f json` | pod | data | leader first, then the others |
| 691 | exec `loadgen status` (drain wait) | pod | experiment | loadgen-0 |
| 698 | exec `loadgen summary ...` | pod | experiment | loadgen-0 |

The leaf scripts make their own kubectl calls, unchanged:

- `cp-ctl.sh` lines 464, 524, 526, 545-546, 555, 347-348, 354 and 649;
- `netchaos.sh` lines 454, 459, 324, 328, 332, 339 and 591;
- `freeze-kill.sh` lines 457, 581, 586, 363 and 620;
- `switchover.sh` lines 499 and 408;
- `pre-run-gate.sh` line 521;
- `db-reset.sh` line 520.

So A5's RBAC is the union of theirs and the table above: pods get and exec in data and
experiment; pods/proxy get in data; nodes get; the NetworkChaos verbs that netchaos.sh uses;
and whatever cp-ctl.sh, freeze-kill.sh and db-reset.sh need.

## 7. The act line on a87c and 90b8 (answer 4)

Method: the first line of `control-plane.jsonl` with `decision == "act"` and `wall_ns` in
[`manifest.clocks.start.wall_ns`, `manifest.clocks.end.wall_ns`], timed at wall_ns, measured
from injection (`analysis.injection.wall_ns`). This is compared with the near-placed act
(`control-plane-t_s.jsonl`, `t_s_method == "near"`) minus `analysis.injection.t_s`.

| Run | demo-run.sh (wall_ns) | near-placed | Difference |
|---|---|---|---|
| r-20261203T032753Z-a87c | 14.289713 s | 14.289713 s | +0.000 ms |
| r-20261201T161838Z-90b8 | 21.344452 s | 21.344452 s | +0.000 ms |

The test (G, read only) runs with `FYP_EVIDENCE=<main checkout>/docs/evidence/runs` and skips
without it. It fails if the difference reaches 50 ms.

## 8. body.evaluations

- Defined: `infra/control-plane/fyp_control_plane/loop.py:77`, as
  `self.evaluations: Counter[str] = Counter()`.
- Returned in the status at loop.py:123 (`"evaluations": dict(self.evaluations)`).
- Incremented once per emitted line at loop.py:140 (`self.evaluations[rec["decision"]] += 1`),
  so its keys are the decisions: skip_stale, none, would_act, skip_gate, skip_latched, act,
  action_result.
- demo-run.sh line 293 (block `nonstale evaluations`) sums every key except `skip_stale`
  and `action_result`. That is D312's rule: `infra/analysis/fyp_analysis/validity.py:4-16`
  and `:30` (N_BEFORE = 6), where a stale signal on any of the 6 makes the run invalid (`:63-64`).
  `action_result` is the outcome of an act, not an evaluation.
- The count is taken since the arm, as status minus the value read right after the arm.
- Test G checks it: of 13, the 4 skip_stale and 1 action_result are left out, giving 8.

## 9. Expected time of each step (EKS)

| Step | Expected | Basis |
|---|---|---|
| preparing | 60-120 s; plus up to 60 s of quiet after a switchback | p7-s9 durations: gate_to_launch 63.5 s without and 120.2 s with a switchover (10.8 s) |
| warming_up | 35-45 s, at most 90 s | 6 non-stale evaluations at the control plane's 5 s tick (a87c: 61 lines in 300 s), polled every 5 s |
| fault_armed | up to `--fault-timeout-s` (180) | the user |
| observing | about 8.5-11 s to injection, then 83.041 s | Section 10 |
| reporting | 15-75 s | stop, drain (up to 45 s by A2), NetworkChaos delete and check, cp back, fetch, history, summary |
| resetting | 75-100 s (slow-then-crash); 60-75 s otherwise | rejoin 7.9 to 8.6 s after the kill (p7-s9), switchback about 11 s, quiet 60 s |

Load budget: 90 s warm-up + 180 s wait + 11 s issuer and apply + 83.041 s window = 364 s,
under the 420 s of load.

## 10. Expected extra delay from fault_pressed to injection on EKS

About 8.5 to 11 s, and 9 s typical.

| Part | Time | Source |
|---|---|---|
| inject poll | up to 0.2 s | 0.2 s poll |
| issuer start (`freeze-kill.sh --watch-freeze`, until `WATCH-FREEZE: OK`) | about 6.1-6.5 s | p7-s9 `issuer-start.txt`: header to `issuer_started_wall_ns` 6.452 s (3f99) and 6.058 s (ed50) |
| apply start to netem-seen | 1.9-4.5 s | `fault-apply.txt` apply_before to `netem_seen_wall_ns`: a87c 4.516, 90b8 4.341, 038d 2.534, ee8a 1.869 s |

These are laptop-through-eks-run.sh figures. In the cluster, kubectl round trips are shorter,
so the issuer start should be faster (not measured).

## 11. Requests to other packages

- A2: none. Merge so I1 can run against the real CLI. demo-run.sh relies on `status`
  carrying `last_run_id` and `state`.
- A3:
  - take the last milestone of each kind (promotion appears twice);
  - accept the fault press only between `fault_ready` and `fault_pressed`;
  - send SIGTERM to the process group;
  - expect up to about 3 min between SIGTERM and exit, because the trap lets the freeze and
    kill run out and then resets;
  - map exit codes 0, 1, 2 and 3.
- A5:
  - the image holds the files in Section 5 and the tools in Section 4;
  - the chart sets `FYP_TARGET=incluster` and `FYP_CLUSTER=eks`;
  - RBAC as in Section 6;
  - `docs/evidence/demo/` sits under the repo root the image uses (or `FYP_REPO_ROOT`).
- I1: the first live run.
  - Check the act milestone against the near placement.
  - Measure fault_pressed to injection in the cluster.
  - Check that the drain wait ends well under 60 s.

## 12. Start and end records

- Start (7 Dec, 18:27:19Z):
  - Docker Desktop: proxy pid 1417, `docker-desktop | Docker Desktop`.
  - `kind get clusters`: fyp. kind-fyp server: https://127.0.0.1:37191.
  - main `a3f3f1e`.
- End (8 Dec, 02:34:40Z):
  - Docker Desktop: proxy pid 1010, `docker-desktop | Docker Desktop`.
  - `kind get clusters`: fyp. kind-fyp server: https://127.0.0.1:37191.
  - main `a3f3f1e`.
  - The proxy pid changed, so Docker Desktop restarted during the session. This package made
    no docker or kind call between the two records.
- Worktrees at the end: main a3f3f1e; a1 c6357d6; a2 aa4ecc4; a4 33004ad; a5 f441cba;
  c1 2159396.

## 13. Follow-up (review of 8 Dec: accepted, F1-F6)

Code commit `92b0773` demo-a4/5. Before it, `demo/a4` was fast-forwarded to main `5b820a3`
(A2 and A5 merged), with no history rewritten. The rulings accept deviations 1 to 7,
Section 7, the test count of 72 and the issue-time baseline.

### Label fix (ruling 6)

The Control API is package A5, not A3:

- Section 4, "The API's side (A3)", should read "(A5)".
- Section 11, the "A3:" list, should read "A5 (Control API)". The "A5:" list below it (image,
  chart, RBAC) stays with A5 as its Part 2.

Sections 4 and 11 are left as committed.

### F1. Summary without an MTTR (A2's report 3 item 3 and Section 5)

With S the summary output:

- S.mttr_estimate_s a number >= 0: `first_failed_write` and `first_ack_after_promotion` are
  emitted at S's times, and the report copies S.
- Otherwise:
  - neither milestone is emitted;
  - report `mttr_estimate_s` is null;
  - `first_failed_at` is as S gives it when S.failed_transfers > 0, else null;
  - `first_ack_after_promotion_at` is as S gives it;
  - one stderr line, `summary: no MTTR (mttr_estimate_s <v>, failed_transfers <n>): ...`,
    and no error line.

The code is demo-run.sh, after `norm`, at the `MTTR=` and `NFAIL=` lines; the report takes
`--argjson mttr`.

Tests:

- H F1 cancel: reactive slow-recovers, with a fake summary giving `failed_transfers` 0, a
  run-end `first_failed_at` (injection + 83.041 s), no MTTR, and promotion none. Result: no
  failure milestones; report `first_failed_at` null, `first_ack_after_promotion_at` null,
  `mttr_estimate_s` null.
- H F1 negative: reactive slow-then-crash with a promotion and `mttr_estimate_s` -3.29.
  Result: no failure milestones; report mttr null, `failed_transfers` 3, `first_failed_at` at
  promotion + 5.000 s and `first_ack_after_promotion_at` at + 1.710 s, as S gives them.
- Mutation check: with the rule removed, both cases fail.

### F2. The trap before the first write to fd 3

- Before the change, the TERM/INT trap was set at line 439 (now 447). The first possible fd-3
  write was the argument checks' `usage_error`, now line 131. So a SIGTERM during the
  argument, target or values checks killed bash with no line (exit 143).
- Now: `early_signal` (line 122) is trapped on TERM and INT at lines 123-124, before the
  argument checks. Above line 123 there are only `exec 3>&1 1>&2`, `trap '' PIPE` and
  function definitions, with no write to fd 3.
- `early_signal` emits one `phase` line, `resetting`, with the message
  `aborted: SIG... before preparing: nothing started, nothing to reset`, and exits 3. The EXIT
  trap removes the work folder.
- The full trap (`on_signal`, lines 447-448) replaces it before the first line of a normal
  run, `emit_phase preparing` at line 458.
- Test H F2: SIGTERM while held in `kubectl config view` (the target check) gives exit 3, one
  resetting line, and no other call. Mutation check: without the early trap, the result is
  exit 143.

### F3. A5's parser rules (demo-a5.md 4 item 4), each confirmed

- Every `at` is timezone-aware with a Z. All come from `iso_ms` (`date -u ... +%Y-%m-%dT%H:%M:%S.%3NZ`)
  or `norm` (UTC, ends in Z). Example from a test run (golden/a1.jsonl, line 2):
  `{"type":"phase","phase":"warming_up","at":"2026-12-03T03:21:00.000Z",...}`.
- Phases are only preparing to resetting. The script's `emit_phase` calls are preparing,
  warming_up, fault_armed, observing, reporting and resetting (three sites: the end, the abort
  and the early trap). Never idle or blocked.
- Milestone kinds are only the contract's 11, checked against
  `wallet_contract.models.demo.MilestoneKind` at contract-v0.4.0. The script sends 10:
  load_started, fault_ready, fault_pressed, act, primary_frozen, promotion, first_failed_write,
  first_ack_after_promotion, window_closed and load_stopped.
- The anchor goes out as an `injection` line (line 625), never as a `fault_injected`
  milestone; the string does not occur in the script.
- `fault_pressed` is sent by the script, at the time it saw `inject`.
- One object per line, from `jq -cn` plus `printf '%s\n'`.
- `fake/check_out.py` now holds every line of every run to these rules: the 6 phases only;
  the 11 kinds less fault_injected; the ms Z pattern; under 1 MiB.

### F4. A press inside the last poll interval

At the deadline, `<dir>/inject` is checked once more; if it exists, the run goes on as
pressed, with the stderr line `inject found at the deadline: pressed`.

The loop already checked the file after every 0.2 s sleep. The new check closes the gap
between that check and the deadline test.

Test H F4: `--fault-timeout-s 30`. A fake `date` creates `inject` at the first clock read
after 30.0 s of polls, which falls between the two checks. Result: fault_pressed is exactly
fault_ready + 30.000 s, and exit 0. Mutation check: without the recheck, exit 3.

Remaining gap: the API counts its 180 s from when the `fault_ready` line reaches it, a few ms
after the script's own `at`. A press accepted in those ms after the script's deadline still
ends the run with exit 3.

### F5. In the pod on kind

Test H F5:

- Setup: FYP_TARGET=incluster, KUBERNETES_SERVICE_HOST set, FYP_CLUSTER=kind,
  slow-recovers, proactive.
- The gate expects `kind-placeholder-3` and the control plane reports it.
- The designated member is patroni-0, with no node or kubeconfig read.
- Phase order and report: act, promotion, false_failover, theta 0.25, exit 0.

### F6. Golden stdout

`infra/scripts/tests/demo-run/golden/`:

| File | Case | Lines |
|---|---|---|
| `a1.jsonl` | A1 | 20 |
| `a2.jsonl` | A2 | 14 |
| `a3.jsonl` | A3 | 19 |
| `b-fault-timeout.jsonl` | B | 8 |
| `incluster-kind.jsonl` | F5 | 19 |
| `sigterm-observing-after-freeze.jsonl` | SIGTERM in observing after the freeze | 14 |

The lines are deterministic, and run.sh compares each one byte for byte on every run
(`FYP_GOLDEN_WRITE=1` rewrites them).

Determinism needed one fix in the tests. The quiet window mixes the real monotonic clock
(`scenario.py state-set`) into a state seeded from a sibling run, which moved one case by
0.1 s between runs. So the six golden cases start with no sibling `demo-run.state`
(`FRESH_STATE=1`). The run IDs, NetworkChaos names and every `at` come from the virtual clock.

Checked over three runs in a row: identical, 83 PASS each.

### Counts and checks

- tests/demo-run: 83 PASS offline (plus 1 SKIP line), 85 PASS with FYP_EVIDENCE. Was 72 and 74.
  The 11 new cases are H F1 x2, F4, F5, F2 and F6 x6.
- The act comparison on a87c and 90b8 is unchanged: +0.000 ms.
- tests/eks-run: ALL PASS (10).
- shellcheck `-x` is clean on demo-run.sh, eks-run.sh and tests/demo-run/run.sh.

### Request

A5 (Control API): to close the gap left after F4, stop accepting the fault press at the
script's own `fault_ready.at` + 180 s, rather than at the line's arrival + 180 s.
