# P7 Stop B: corrections 1 and 2, and the harness for single-fault runs

Date: 30 Nov 2026. Brief `docs/briefs/CC_Brief_P7_Experiment.md` v1.0, Section 3 and
Section 10 corrections 1 and 2. Work on `main` (D306). Nothing was pushed. No EKS,
AWS or terraform call was made.

Commits, oldest first:

| Commit | What |
|---|---|
| `096a03f` | Brief corrections 1 and 2 (Section 10), before any code |
| `54fd004` | fyp-analysis: corrections 1 and 2 |
| `fb8b071` | `freeze-kill.sh --watch` (shared file, Section 6 item 1) and its tests |
| `cdc58e3` | `eks-run.sh` `ALLOWED` (shared file, Section 6 item 3) and a new test of the list |
| `0533209` | `experiment/scenario-run.sh`, the three scenario files, `experiment/lib/scenario.py`, the harness tests; `load.py` reads the harness's names |
| `cf82367` | fyp-analysis: a treatment run gets no D300 outcome (a bug the rehearsal found, Section 6.1) |

Start of session: `git worktree list` showed the main worktree only, at `504a48d`.
Before the kind work, `ListAgents` showed one other session,
`fyp-predictive-failover-a6`, **idle**. It was the same idle session the user said to
proceed with at Stop A, and none was working in the repository.

---

## 1. Correction 1: validity is a ceiling on scaled values

`fyp_analysis/validity.py` was rewritten.

- **The check.** On the last 6 near-placed evaluations before injection, each signal
  is scaled with the given parameter set: `s = fyp_control_plane.score.scale(raw, b,
  c)`. The run is valid if every `s` is at or below the ceiling (default 0.1). There
  is no lower bound.
- **Anchor lines** are left out and counted.
- **A stale value fails the check**, and so do fewer than 6 lines; the reason is given.
- **The band and margin are gone** from validity.
- **Which parameter set.** `fyp-analysis run` uses the run's own set from
  `${EV}.control-plane.json`. `--validity-params FILE` overrides it; the file can be a
  set or a calibration file's `params`. `--ceiling` overrides 0.1.

Tests (all pass):

- synthetic, `write_mean` at s = 0.09: valid;
- synthetic, s = 0.11: invalid, with the seqs and values named;
- synthetic, a stale `write_mean` on one of the 6: invalid;
- `repl_lag` far below `b` (s clamps to 0) is valid, and an anchor line among the last
  7 is skipped and counted.

**Kind run b against `kind-placeholder-3` does NOT pass, though 1.4 expected it to.**
The check takes seq 19 to 24, the 6 evaluations before run b's injection (t_s
120.524, the Chaos Mesh event):

| Signal (b, c) | raw, seq 19 → 24 | scaled s | Result |
|---|---|---|---|
| repl_lag (0.004964, 0.010604) | 0.016001, 0.013438, 0.006645, 0.0070565, 0.0050692, 0.0036237 | **1.0, 1.0**, 0.298, 0.371, 0.0187, 0.0 | **FAIL** (4 of 6 above 0.1) |
| write_mean (0.014945, 0.095383) | 0.021841, 0.022650, 0.021386, 0.020137, 0.018032, 0.016138 | 0.0857, 0.0958, 0.0801, 0.0645, 0.0384, 0.0148 | PASS (max 0.0958) |

Why repl_lag fails:
- Run b's `repl_lag` rose before the fault, from about 0.0067 at seq 14 to
  0.0133–0.0164 at seq 15 to 20.
- `kind-placeholder-3`'s `c` is only 0.0106: the 5 ms fault's median, against a
  steady `b` of 0.0050.
- So a pre-fault bump of twice the steady value reaches the `c` that a 5 ms fault
  produced, and scales to 1.0.

`write_mean` passes, but with little room: 0.0958 against 0.1. I recorded this and
did not tune it: `test_validity_of_run_b_under_placeholder_3` pins the computed
values, not the expectation.

What this means for session 5:
- With `c` this close to `b`, as `repl_lag`'s is on kind, a ceiling of 0.1 is about
  10% of a small span (0.0056 here).
- Steady-state wander of 2× fails it.
- Whether EKS has the same ratio is a calibration figure. On EKS session 4, L's
  `repl_lag` p95 was 0.0016 against F10's 0.0116.

## 2. Correction 2: which steady lines `calibrate` uses

- `b` keeps every non-stale line of each steady run.
- The band and the D262 range's low end use only near-placed, non-stale lines with
  t_s ≥ 30. Anchor-placed lines are left out and counted.
- The file records each n and the rule (`steady_rules`, `.band.rule`, `.b.rule`,
  `.range.lo.rule`).
- `kind-placeholder-3` still reproduces exactly: test 2.3.5 passes, comparing floats
  with `==`.

What changed, against Stop A:

| Figure | Kind cross-check (run a steady, run b Fc) | Dry calibration (L steady, F10 Fc) |
|---|---|---|
| `b`, `c` | unchanged | unchanged |
| band repl_lag | max 0.00529 → **0.0050643**; n 60 → 54 | min 0.00025267 → **0.00073917**; n 121 → 114 |
| band write signal | write_mean unchanged [0.011526, 0.015155]; n 59 → 54 | write_p95 max 0.0245856 → **0.0243813**; n 120 → 114; still (0.01, 0.025] |
| range low end (steady score p99) | 0.017304 → **0.0048750**; n 59 → 54 (steady max 0.0289 → 0.0089) | 0.0011942 → **0.0012401**; n 120 → 114 |
| range high end | 0.99340 (unchanged) | 0.99934 (unchanged) |
| thresholds | 0.26, 0.51, 0.75 → **0.25, 0.50, 0.75** (raw 0.2520, 0.4991, 0.7463) | 0.25, 0.50, 0.75 (unchanged) |

Files: `docs/evidence/p7/b-kind-cross-check-calibration.json` and
`b-dry-calibration-L-F10.json`. The Stop A files are kept beside them.

**A correction to p7-a.md.** Decision 13 there said "No fixture has one", meaning an
anchor-placed line. That is wrong:
- run L has two, seq 120 and 121, its last lines, after the last send;
- rehearsal run 1 has one, seq 121.

Under correction 2 they are left out of the band and range and listed in
`steady_rules.anchor_lines_left_out`. They are still in `b`, as 2.1 says.

---

## 3. Stop B: files

| File | What |
|---|---|
| `infra/scripts/experiment/scenario-run.sh` | The harness (Section 4) |
| `infra/scripts/experiment/lib/scenario.py` | Parses and checks the scenario file; reads a values file's `params:` block or a status answer's `body.params`; prints `params_id` and the set's sha256 |
| `infra/scripts/experiment/scenarios/cal-steady.yaml`, `cal-fc.yaml`, `slow-recovers.yaml` | Brief 3.1. Flat `key: value` lines: name, length_s, load_profile steady, rate_per_s 50, mix 70/30, seed 20261105, fault_count, then per fault: type `netchaos-delay`, target `target`, latency_ms, offset_s 120, duration_s 120 |
| `infra/scripts/tests/scenario-run/run.sh` | 31 offline cases (Section 5) |
| `infra/scripts/tests/eks-run/run.sh` | New: the `ALLOWED` list |
| `infra/scripts/freeze-kill.sh`, `tests/freeze-kill/run.sh` | `--watch` (Section 6, item 1) |
| `infra/scripts/eks-run.sh` | `ALLOWED` (Section 6, item 3) |
| `infra/analysis/fyp_analysis/load.py`, `injection.py`, `outcome.py` | The harness's names, the kind monotonic cross-check, the treatment fix |

Scenario sha256s:
- `cal-steady` 84ca9caa…68e9
- `cal-fc` da2ea3c3…489b
- `slow-recovers` 96b811d5…acd7

Every run records its file's sha256 in `scenario.sha256` and `run-record.json`.

**Harness file names (Stop A decision 11, confirmed or changed).** The harness writes
to `docs/evidence/<EV_DIR_NAME>/<harness id>-<scenario>-<arm>/`, then copies its
files into `docs/evidence/runs/<run_id>/`. The run-folder files, with what changed
from decision 11:

| File | Status |
|---|---|
| `scenario.yaml`, `scenario.sha256` | as decision 11 |
| `run-record.json` | as decision 11. It holds the designated member, target `{pod, node, zone}`, the gate, durations, harness and loadgen verdicts, and status |
| `gate.txt` | new |
| `fault-apply.txt`, `fault-delete.txt` | netchaos.sh's own output. Load finds them with the `*fault*.txt` glob it already had |
| `netem-seen.txt` | the watcher's `--result`: `netem_seen_wall_ns`, `netem_seen_mono_ns`, `mono_source` |
| `patroni/` | `history.json`, `history.txt`, `cluster.json`, `<member>.log`, and `<member>-previous.log` when a restartCount rose |
| `analysis.json` | `fyp-analysis run` output |

Changed from decision 11:
- **`issuer.txt` is Stop C's.**
- **`row-ids/` and `control-plane.json` are not copied.** They stay as
  loadgen-run.sh's `${EV}.row-ids/` and `${EV}.control-plane.json`, which load finds
  through `${EV}.txt` (unchanged). The run-folder names are still read first if they
  are ever present.

`load.py`'s docstring now lists these names.

## 4. `scenario-run.sh`

Usage:

```
scenario-run.sh [--dry-run] [--designated patroni-N] <scenario> ref
scenario-run.sh [--dry-run] [--designated patroni-N] <scenario> treat <theta>
```

On EKS it is called as `eks-run.sh experiment/scenario-run.sh …`. Its children
inherit `FYP_TARGET`, `KUBECONFIG`, `EV_TAG` and `EV_DIR_NAME`, so `lab_guard` runs
once per run.

What it does, in the order it does it:

1. **Gate items 1.1 to 1.4.**
   - 1.1: `netchaos.sh check`, plus `freeze-kill.sh --check` on all three members.
   - 1.2: `cp-ctl.sh status` must show idle, `log` 1.0, the expected `params_id`, and
     the set's sha256. Both come from `values-local.yaml` on kind or `values-eks.yaml`
     on EKS, or from `EXPECTED_PARAMS_ID` and `EXPECTED_PARAMS_SHA256`.
   - 1.3: `/cluster` shows 3 members, 2 streaming, and no `scheduled_switchover`.
   - 1.4: if the leader is not the designated member, `switchover.sh --candidate
     <designated>`, then items 1.1 to 1.3 again (suffix `b`), then 1.4.
   - Any failure aborts the run with the item named, and writes a matrix line with
     `run_id` null.
2. **The target** is the leader's pod, node and zone (zone on EKS), read once.
   The restartCounts are read too.
3. **`cp-ctl.sh config log 1.0`** (ref) or **`act θ`** (treat), then the status is
   read back.
4. **Gate 1.6, the quiet window, then gate 1.5, `pre-run-gate.sh`.** The window waits
   until 60 s have passed since the later of two times:
   - the harness's own last change (switchover, config, apply or delete, kept in
     `docs/evidence/<EV_DIR_NAME>/scenario-run.state` with the boot id);
   - the last `patronictl history` row, aged on the cluster's clock in one exec
     (`date +%s%N; patronictl history -f json`).
5. **The watcher.** `freeze-kill.sh --watch <target> --timeout <length + 240>
   --label w-<harness id>`.
6. **The run.**
   - `LOADGEN_SEED=<seed> loadgen-run.sh --cp-arm steady <length>` runs in the
     background, unchanged, with its own db-reset, gate, arm and copy-out.
   - At the offset after its "4. run … started" line: `netchaos.sh apply`. Its
     `leader=` must equal the target. On a mismatch, `netchaos.sh delete` at once and
     the run is "aborted: target mismatch".
   - After loadgen-run.sh prints its line `6b. control plane disarm…`:
     `cp-ctl.sh config log 1.0` at once.
7. **After the run.**
   - The status is read back.
   - `netchaos.sh delete`, then `netchaos.sh check`.
   - The watcher's `--result`, every 5 s until `exit_code=`, up to 60 s.
   - `/cluster`, `patronictl history` (json and table), and the three members' logs
     from run start − 60 s (`--previous` if a restartCount rose).
8. **The record.**
   - The files go into the run folder.
   - `uv run --project infra/analysis --frozen fyp-analysis run` writes
     `analysis.json`.
   - The first `act` line is read from the control plane's JSONL (seq, t_s, time from
     injection, score).
   - One line is appended to `docs/evidence/matrix/<SESSION>.jsonl` with: scenario,
     arm, θ, run id, params_id, harness and loadgen verdicts, outcome, validity,
     injection, acted, status, reasons.
9. **Discarded** if a harness verdict fails. Never repaired.

`--dry-run` prints every command in order and calls nothing. It writes no file, and
with `FYP_TARGET=eks` it shows the EKS path. Output:
`docs/evidence/p7/b-dry-run-eks-slow-recovers-treat.txt` and
`b-dry-run-eks-cal-fc-ref.txt`, 62 lines each. Excerpt of the first (paths shortened):

```
# EKS: launched as infra/scripts/eks-run.sh experiment/scenario-run.sh slow-recovers treat 0.5; eks-run.sh has run lab_guard, use_eks_kubeconfig and require_eks_context once
+ kubectl config view --minify -o jsonpath={.clusters[0].cluster.server}   # must be an EKS endpoint
== 1. pre-run gate
+ infra/scripts/netchaos.sh check
+ infra/scripts/freeze-kill.sh --check patroni-0      (… patroni-1, patroni-2)
+ infra/scripts/cp-ctl.sh status
+ kubectl get --raw /api/v1/namespaces/data/pods/<first member that answers>:8008/proxy/cluster
  (if the leader is not patroni-0, D309:)
+ infra/scripts/switchover.sh --candidate patroni-0 > …/gate-switchover.txt 2>&1
== 2. target
+ kubectl -n data get pod patroni-0 -o json   # node, patroni restartCount
+ kubectl get node <node> -o jsonpath={.metadata.labels.topology\.kubernetes\.io/zone}
== 3. control plane: act 0.5
+ infra/scripts/cp-ctl.sh config act 0.5
== 1.6 quiet 60 s before the start
+ kubectl -n data exec patroni-0 -c patroni -- sh -c 'date +%s%N; patronictl history -f json'
+ infra/scripts/pre-run-gate.sh > …/gate-pre-run-gate.txt 2>&1
== 4. watcher on patroni-0
+ infra/scripts/freeze-kill.sh --watch patroni-0 --timeout 540 --label w-s20261130T110817Z-6a44
== 5. run: loadgen-run.sh --cp-arm steady 300
+ LOADGEN_SEED=20261105 infra/scripts/loadgen-run.sh --cp-arm steady 300 > …/loadgen-run.out 2>&1 &
+ infra/scripts/netchaos.sh apply 5 120 > …/fault-apply.txt 2>&1
+ infra/scripts/cp-ctl.sh config log 1.0 > …/cp-config-after.json 2>&1
== 6. after the run
+ infra/scripts/netchaos.sh delete <name> …;  netchaos.sh check;  freeze-kill.sh --result w-… patroni-0
+ kubectl -n data exec <leader> -c patroni -- patronictl history -f json > …/patroni/history.json
+ kubectl -n data logs patroni-{0,1,2} -c patroni --since-time=<run start - 60 s> > …/patroni/<m>.log
== 7. record
+ uv run --project infra/analysis --frozen fyp-analysis run docs/evidence/runs/<run_id> > …/analysis.json
# dry run: nothing was called
```

On EKS the expected set is `eks-uncalibrated`, sha256 291e66eb…ef0d, from
`values-eks.yaml`.

## 5. Shared-file changes and their tests

1. **`freeze-kill.sh --watch <pod> --timeout <s> --label <id>`** (`fb8b071`).
   - The laptop side refuses a non-leader, a timeout outside 30 to 3600 s, and a
     missing label.
   - It runs `--check` in the same exec, then starts a detached `watcher` process
     with `setsid nohup`, exactly as `--run` starts its issuer. The output goes to
     `/tmp/fyp-fk-<label>.out`, read with `--result`.
   - The watcher polls `nsenter -t <pid1> -n tc qdisc show dev eth0` every 0.2 s. It
     checks the PID still holds the container each time.
   - On netem, it writes:
     - `netem_seen_wall_ns` (`date +%s%N`, after the detecting read);
     - `netem_seen_mono_ns`, from `/proc/timer_list`'s `now at` (ktime_get, i.e.
       CLOCK_MONOTONIC), else `/proc/uptime`, named by `mono_source`;
     - `detecting_poll_wall_ns_before` and `last_clean_poll_wall_ns_before` (the
       bracket);
     - the `qdisc_line`, `polls` and `read_errors`.
   - It then exits 0. On timeout it writes `netem_seen=no`, exit 8. If the target is
     lost, `watch_lost=`, exit 9.
   - It never writes to any cgroup file and signals no process.
   - **Tests** (`tests/freeze-kill/run.sh`, all PASS):
     - laptop side: the exec arguments, plus refusal of a replica, timeouts 29 and
       3601, and no label;
     - in-container, under dash with an `nsenter` shim: netem seen 135 ms after the
       switch, with the last clean poll before it, `timer_list` mono and nothing
       frozen;
     - the `/proc/uptime` fallback;
     - a timeout (exit 8) and a lost target (exit 9);
     - every key present, `exit_code=` last.
   - Section C (the only `cgroup.freeze` write is `echo 1 >`) still passes.
   - **The tests caught a real bug first:** `$(mono)` ran in a subshell and lost
     `MONO_SRC`. It was fixed before the commit.
2. **`eks-run.sh` `ALLOWED`** (`cdc58e3`). Line 25 now ends `… netchaos.sh
   experiment/scenario-run.sh"`, and header line 22 lists it. Nothing else changed.
   - New test `tests/eks-run/run.sh` (all PASS):
     - every entry is an executable under `infra/scripts/`;
     - the entry is present, and the header lists every entry;
     - `scenario-run.sh`, `experiment/../eks-up.sh`, `eks-up.sh` and
       `experiment/scenario-run.shx` are refused with exit 2 before `aws` is called.

**Every script suite:** all 24 `infra/scripts/tests/*/run.sh` pass (`scenario-run` and
`eks-run` are new). `shellcheck -x` is clean on every script and suite.

The `scenario-run` suite has 31 cases, all PASS:
- **dry runs:** 3 scenarios × ref and treat × kind and EKS. Each exits 0, calls
  nothing (fakes of kubectl, kind, aws and uv first on PATH log any call), writes
  nothing under `docs/evidence`, and prints the commands in order with the
  scenario's numbers.
- **refusals:** 7. θ 1.5 or 0.123, treat without θ, ref with θ, an unknown scenario,
  `--designated patroni-7`, an unknown arm.
- **`scenario.py`:** the three files parse, and 7 refusals: unknown key, name not
  the file's, rate 40, mix 60/40, a fault past the end, latency 51, two faults.
- **parameter hash:** `values-local.yaml`'s hash equals a status answer with the same
  set, and differs if one number moves by 1e-12.

`infra/analysis`: 46 tests pass, ruff clean.

## 6. Kind rehearsal on `fyp`

**Docker rule** (brief 0.5, word for word):

| Record | Start (10:27Z) | End (11:08Z) |
|---|---|---|
| Docker Desktop's process (step 1) | `docker-desktop-user-distro proxy` found, pid 6399 | same pid 6399 |
| `docker info` | `docker-desktop \| Docker Desktop` | `docker-desktop \| Docker Desktop` |
| `kind get clusters` | `fyp` | `fyp` |
| kind-fyp server address | `https://127.0.0.1:37191` | `https://127.0.0.1:37191` |

No sandbox was created or deleted.

**`fyp` before the runs:**
- control plane `log` 1.0, not armed, `kind-placeholder-3`;
- 0 NetworkChaos;
- leader patroni-2 (TL 15), two replicas streaming;
- loadgen-0 idle.

**`fyp` after the runs:**
- `log` 1.0, not armed, `kind-placeholder-3`;
- 0 NetworkChaos;
- leader patroni-2 (TL 17, after run 4's proactive switchover).

C3, `kind-placeholder-3`, kind timings only (D59). `DESIGNATED_LEADER` patroni-0 (the
default). Matrix: `docs/evidence/matrix/p7.jsonl`, 4 lines.

| # | Scenario, arm | Run id | Harness id | Status |
|---|---|---|---|---|
| 1 | cal-steady ref | `r-20261130T102911Z-3ac3` | `s20261130T102740Z-386f` | ok |
| 2 | cal-fc ref | `r-20261130T104254Z-7fc5` | `s20261130T104130Z-e1c1` | ok |
| 3 | slow-recovers ref | `r-20261130T105134Z-d0e8` | `s20261130T105011Z-397c` | ok |
| 4 | slow-recovers treat 0.5 | `r-20261130T110014Z-2e7d` | `s20261130T105852Z-1c65` | ok |

### 6.1 Per run

**Gate, per item:**
- every item passed on every run;
- run 1 found patroni-2 leading, so 1.4 switched over to patroni-0 in 5.5 s, then
  1.1b to 1.3b passed;
- runs 2 to 4 found patroni-0 leading;
- the quiet wait was 58.5 to 58.8 s every time (the config change in step 3 restarts
  it);
- `pre-run-gate.sh` passed after 1.0 s (2 polls) each time.

**Reset time, per run (kind):**

| Run | Gate start → launch | Launch → "run started" | Total | Of which |
|---|---|---|---|---|
| 1 | 76.0 s | 14.9 s | 90.9 s | switchover 5.5 s, quiet 58.5 s |
| 2 | 66.7 s | 15.8 s | 82.5 s | quiet 58.8 s |
| 3 | 66.7 s | 14.7 s | 81.4 s | quiet 58.8 s |
| 4 | 66.8 s | 14.5 s | 81.3 s | quiet 58.8 s |

**The netem-seen stamp against the Chaos Mesh event, and the watcher:**

| Run | Injection t_s (netem-seen) | − event | Netem-seen on the node's monotonic clock | Wall − mono | Poll bracket | Polls |
|---|---|---|---|---|---|---|
| 2 cal-fc | 121.157 | +0.510 s | 121.158 | −1.6 ms | 0.209 s | 658 |
| 3 slow-recovers | 120.903 | +0.559 s | 120.904 | −1.4 ms | — | 652 |
| 4 slow-recovers treat | 121.005 | +0.139 s | 121.006 | −1.4 ms | — | 651 |

- No flags: all three differences are in [0, 1 s), as an event truncated to the
  second requires. The flag line is 1.5 s.
- On kind the node and loadgen-0 share one kernel. So the watcher's monotonic stamp
  is on t_s's own clock, and it agrees with the wall-clock placement to 1.6 ms.
- Every fault was applied on the recorded target, patroni-0 (target_match PASS).
  Every delete was CLEAN, and `netchaos.sh check` exited 0 after.

**Outcome and validity** (validity under correction 1, `kind-placeholder-3`, the
runs' own set, ceiling 0.1):

| Run | Outcome | Validity, seq 19–24 | Data loss |
|---|---|---|---|
| 1 | — (no fault) | — | 0 |
| 2 | `survived` (0 failed transfers, floor 0) | PASS: s = 0.0 on all 6, both signals | 0 |
| 3 | **`survived`, as expected** | PASS: s = 0.0 on all 6, both signals | 0 |
| 4 | none: a treatment run (after the fix below) | PASS: s = 0.0 on all 6, both signals | 0 |

In all three fault runs, every s is 0. The steady levels on these runs (repl_lag about
0.003, write_mean about 0.012) are below `kind-placeholder-3`'s `b` (0.0050, 0.0149).
So s clamps to 0, and validity is not tested hard here. Run b in Section 1 shows the
case where it bites.

**Run 3's score under `kind-placeholder-3`** (log mode, threshold 1.0), by seq from
injection: 25 0.016, 26 0.118, 27 0.256, 28 0.412, **29 0.670**, 30 0.803, then
0.73–0.79 to the fault's end. A reference at θ 0.5 would first cross at seq 29, about
22.5 s after injection.

**The treat run, run 4 (θ 0.5): it acted.**

- **The act.** The first `act` line was seq 29, t_s 143.332, **22.33 s after
  injection**, at score 0.620. The switchover was accepted, sent to `patroni-1`
  (`action.member`, the runner, not the new leader: rule 6.1).
- **The promotion.** The history row TL 16 promotes **patroni-2** at t_s 147.013
  (+26.01 s). Its lock line is at +25.93 s.
- **The cost.** 109 transfer non-acks: 106 × 503 UPSTREAM_UNAVAILABLE, 2 × 503
  DB_UNAVAILABLE and 1 × 500 INTERNAL_ERROR.
  - The first failure was sent at t_s 145.481.
  - Wrapped metrics: MTTR **3.065 s**, disruption window **3.152 s**.
  - Data loss 0. The 500 "may have committed", and rows by id pass.
- **Its own replay.** It crossed on seq 29, the same evaluation as run 3's reference
  replayed at 0.5 (seq 29).
- **Status `ok`.** The harness verdicts all pass.
  - loadgen-run.sh exited 1: exit check 1 FAIL (not every outcome ack), exit check 4
    FAIL (routing-check.sh saw 5 FAIL lines), STABLE FAIL (patroni-0 TL 16 →
    patroni-2 TL 17).
  - These are recorded, not discarded: a treat run that acts fails them by design.
- **The control plane went back to `log` 1.0** at 11:05:18.373Z, right after
  loadgen-run.sh's disarm line, before its copy-out. The status after showed `log`
  1.0, not armed.

**A bug the rehearsal found (fixed in `cf82367`).**
- Run 4's first analysis applied D300 to the treatment run. It said "failed", with
  patroni-2's lock line as D301 "detection". That lock line follows the planned
  switchover, which is exactly rule 6.5's warning.
- `outcome.py` now reads `arm` from `run-record.json`. A treat run gets `outcome:
  null` and `detection: null`, with the reason given. The promotion stays, since
  metrics end at it, and `d300_if_read_as_reference` is kept for reference.
- The test is `test_treatment_run_gets_no_d300_outcome`.
- Run 4's matrix line and its `analysis.json` were written before the fix, and are
  left as they are (rule 8: never repaired). The re-analysis is in
  `docs/evidence/p7/b-run4-reanalysis.json`: outcome null, promoted patroni-2,
  MTTR 3.065 s, unchanged.

### 6.2 `fyp-analysis calibrate` on runs 1 and 2 (session 5's path)

`docs/evidence/p7/b-rehearsal-calibration.json`, params_id `rehearsal-kind-b`:

| | repl_lag | write_mean |
|---|---|---|
| `b` (run 1, every non-stale line) | 0.0039663 (n 121) | 0.0134921 (n 120) |
| `c` (run 2, seq 31–48, injection = netem-seen) | 0.0141471 (n 18) | 0.1777397 (n 18) |
| band (run 1, t_s ≥ 30) | [0.00097767, 0.0051058] (n 114) | [0.0113597, 0.0136791] (n 114) |
| c > b | yes | yes |

- Range [0.04538, 0.99505]; thresholds 0.28, 0.52, 0.76; floor 0.
- Run 1's anchor line, seq 121, was left out of the band and range.
- The "skip 6" and "30 s after" readings of `c`'s window agree.

The path from two harness runs to a full calibration file works end to end. The
numbers are kind timings, not session 5's.

## 7. For session 5 and the user

1. **The reset is longer than the plan's estimate, and the quiet window is most of
   it.**
   - On kind, gate start to run start was 81 to 91 s, and 58.5 to 58.8 s of that was
     the 60 s quiet wait.
   - The wait restarts on the harness's own `cp-ctl.sh config` in step 3, which D312
     item 6 counts as a config change.
   - On EKS, estimated: items 1.1 to 1.3 are 4 execs plus 2 reads (about 30 to 80 s);
     the quiet wait is about 60 s, since the exec latency mostly runs inside it; the
     launch to start is 100 to 115 s (session 4).
   - That gives about **3.5 to 4.5 min per run, against the plan's 2.5 to 3.5**.
   - The quiet wait could drop by about 60 s if an idle control-plane config change
     did not restart the 60 s window. That is the user's call (D312), so I did not
     change it.
2. **Validity under correction 1 depends on how far `c` is above `b` on each
   signal.** On kind, `repl_lag`'s gap is small, and run b fails on it (Section 1).
   Session 5's two steady runs will show whether EKS has the same problem.
3. The watcher's injection stamp worked on all three fault runs. It was 0.14 to
   0.56 s after the Chaos Mesh event, which is truncated to the second, and the poll
   bracket was 0.21 s.

## 8. Decisions taken alone

1. **`--watch` syntax** is `--watch <pod> --timeout <s> --label <id>`, in the flag
   style of the existing modes. The brief writes `watch <pod>`.
   - It refuses a non-leader, as `--run` does.
   - The timeout is 30 to 3600 s. The harness passes length + 240 s, the run length
     plus a launch margin, since the watcher starts before the up to 115 s EKS launch.
2. **The watcher's monotonic clock** is `/proc/timer_list` ("now at"; the daemon is
   root), else `/proc/uptime` at 10 ms, named by `mono_source`. Its stamp is taken
   after the detecting read, and both bracket stamps are recorded.
3. **Order of the gate.**
   - The config (step 3) comes *before* the quiet window, then `pre-run-gate.sh`
     (1.5), so the 60 s also covers the config change.
   - The watcher start is not counted as a change: it never alters anything.
   - The item numbers are the brief's.
4. **The quiet window** runs from the later of the harness's own last change (a state
   file, valid within one boot) and the last history row's age on the cluster's clock.
   A fault ending is covered by the delete, which the harness logs as a change.
5. **The expected parameter set and its hash.**
   - The set is the target's values file: `values-local.yaml` on kind,
     `values-eks.yaml` on EKS. `EXPECTED_PARAMS_ID` and `EXPECTED_PARAMS_SHA256`
     override it (both or neither).
   - The hash is the sha256 of canonical JSON, with keys sorted and Python float
     reprs.
6. **Scenario files are flat `key: value` lines** (no YAML library), checked by
   `scenario.py`.
   - Rate 50 and mix 70/30 must match what loadgen-run.sh and loadgen do. They cannot
     be set, so a file that differs is refused.
   - The seed goes in through `LOADGEN_SEED`.
   - Offset and duration are within netchaos.sh's limits, and the fault ends inside
     the run.
7. **The harness's own verdicts, the ones that discard a run:**
   - fault applied and on the target; netem-seen stamp present; delete clean and
     check 0 (slow scenarios);
   - copied out with verdicts printed; exit check 3; money conserved;
   - control plane JSONL fetched; history captured; control plane back in `log` 1.0.

   loadgen-run.sh's other verdicts are recorded only. Validity is its own field, not a
   discard. A run is usable when its status is `ok` and validity passes.
8. **On an apply failure or a target mismatch,** the load is not stopped. The run
   goes on in loadgen-0 to its end, and the evidence is kept, marked aborted.
9. **The fault's offset** is timed from when the harness sees the "4. run … started"
   line (laptop monotonic). Injection itself comes from the watcher, so this only
   places the apply.
10. **A gate abort** writes a matrix line with `run_id` null and the item named.
11. **Patroni logs** are fetched from run start − 60 s. `--previous` is fetched only
    for a member whose restartCount rose (Stop C's kill).
12. **Kind defaults:** `EV_TAG` p7kind, `EV_DIR_NAME` p7, `SESSION` = `EV_DIR_NAME`.
    On EKS these come from eks-run.sh.
13. **A new test folder, `tests/eks-run/`,** for the `ALLOWED` list. Context pass G.6
    found none.
14. **On kind, `injection.py` adds the watcher's monotonic stamp** as a cross-check
    beside the wall-clock one. It is used only when the manifest says kind and
    `mono_source` is `timer_list`.
15. **A treatment run gets no D300 outcome** (Section 6.1, the bug fix).
16. **Run 4's pre-fix matrix line and `analysis.json` are kept**, and the
    re-analysis is a separate file.
