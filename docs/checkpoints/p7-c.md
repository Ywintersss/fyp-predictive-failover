# P7 Stop C: corrections 3 and 4, and the freeze scenarios

Date: 30 Nov 2026. Brief `docs/briefs/CC_Brief_P7_Experiment.md` v1.0, Section 4 and
Section 10 corrections 3 and 4. Work on `main` (D306). Nothing was pushed. No EKS,
AWS or terraform call was made, and terraform was not run in any form.

Commits, oldest first:

| Commit | What |
|---|---|
| `91158cc` | Brief corrections 3 and 4 (Section 10), before any code |
| `638849b` | `terraform: pin node release_version 1.36.5-20261119 (OQ71)`, on its own |
| `d298f6e` | `freeze-kill.sh --watch-freeze` and `--blip` (shared file, Section 6 item 2) and their tests |
| `9bd9a42` | `scenario-run.sh`: the freeze scenarios and correction 3; the three scenario files; fyp-analysis: blip is not the crash method |
| `0b8f771` | `scenario-run.sh` `kv()`: a fix the rehearsal found (Section 6.2) |

Start of session (11:24Z):
- `git worktree list` showed the main worktree only.
- `ListAgents` showed one other session, `fyp-predictive-failover-a6`, **idle**, as
  at Stops A and B.

---

## 1. Correction 3: the quiet window restarts on database changes only

- **What the state file holds.** `scenario-run.sh` now records two kinds of change in
  `docs/evidence/<EV_DIR_NAME>/scenario-run.state`. This is done by
  `experiment/lib/scenario.py state-set`; a new boot id clears the file.
  - **db:** a switchover (the gate's own), a NetworkChaos apply or delete, and a
    freeze, thaw or kill (after the issuer's result shows it).
  - **config:** each `cp-ctl.sh config`.
- **How the wait is computed** (`scenario.py quiet`):
  - wait = 60 s minus the younger of the last db change's age and the last `patronictl
    history` row's age (cluster clock), at least 0;
  - the full 60 s if neither is known;
  - the config change's age and what it was are printed and logged, never used.
- **Every run's record** has a `changes` list (wall time, kind, what) and the quiet
  wait in `durations_s`.
- **Tests** (`tests/scenario-run/run.sh` section D, all PASS):
  - **the correction's case:** a config change 5 s old with the last db change 175 s
    old gives **no wait**;
  - the config change is still logged;
  - a db change 20 s old gives 40 s; a history row 10 s old gives 50 s;
  - nothing known gives 60 s; a state file from another boot is ignored.

**Reset time per run in the Stop C kind runs** (gate start to "run started"):

| Run | Gate start → launch | Of which: switchover / quiet wait | Launch → start | Total |
|---|---|---|---|---|
| slow-then-crash ref | 73.8 s | 5.3 s / 51.3 s | 14.7 s | 88.5 s |
| crash ref (the run that recorded) | **11.9 s** | — / **1.2 s** | 15.0 s | **26.9 s** |
| blip ref | 74.0 s | 6.5 s / 51.6 s | 14.7 s | 88.7 s |
| slow-then-crash treat 0.5 | **10.5 s** | — / **0.0 s** | 15.2 s | **25.7 s** |

When the leader was already the designated member, the wait fell to 0 to 1.2 s. In
Stop B it was about 59 s every time, because the config change restarted it.

When the gate itself switches over (after any run that failed over), that switchover
is a database change, so about 51 s of wait follows it. That is the correction's
design, not a leftover. On EKS it will apply to every run that comes after a
failover.

## 2. Correction 4: the EKS node image is pinned

Files and lines changed (`638849b`, alone):

| File:line | Change |
|---|---|
| `infra/terraform/cluster/main.tf:169` | `release_version = var.node_release_version # OQ71: the pinned node image`, in `aws_eks_node_group.this`, after `ami_type = var.ami_type` (line 168) |
| `infra/terraform/cluster/variables.tf:65-73` | `variable "node_release_version"`: string, with a description and a validation `^[0-9]+\.[0-9]+\.[0-9]+-[0-9]{8}$` |
| `infra/terraform/network/variables.tf:65-73` | The same declaration. Its header (`network/variables.tf:1-3`) says every key of `lab.tfvars.json` is declared in both roots, so `-var-file` gives no undeclared-variable warning: "keep the two in step" |
| `infra/terraform/env/lab.tfvars.json:12` | `"node_release_version": "1.36.5-20261119"` |

**Nothing else chooses the image.**
- `grep` over `infra/terraform/**/*.tf` (outside `.terraform/`) finds no `image_id`,
  no `aws_ami` data source and no SSM parameter.
- The only launch template is `aws_launch_template.node` (`cluster/main.tf:126`).
  Its comment at `:119-120` says "No image_id (ami_type picks the AMI)". It sets
  only the root volume, metadata options and tags.
- The node group uses it at `:190-192`.

So `ami_type` plus `release_version` select the AMI.

**Where `eks-up.sh` passes the tfvars:** `infra/scripts/eks-up.sh:104`,
`-var-file="${LAB_VARS}"` on `terraform plan` for each root. `LAB_VARS` is
`infra/terraform/env/lab.tfvars.json` (`lib/aws-lab.sh:42`). `eks-down.sh:281`
passes the same file.

**Tests that read the tfvars or the Terraform files,** run after the change, all
PASS:
- `tests/aws-lab/run.sh`: 11 scenarios, including `9-committed-settings`, which
  starts from the committed `lab.tfvars.json`;
- `tests/secret-scripts/run.sh`: copies the committed `lab.tfvars.json`;
- `tests/eks-down/run.sh`;
- `tests/eks-up/run.sh` (the describe-nodegroup line, `releaseVersion` and
  `amiType`).

Also checked: every key of `lab.tfvars.json` is declared in both roots, and every
variable declared in either root is in the file (0 missing either way).

---

## 3. Stop C: files

| File | What |
|---|---|
| `infra/scripts/freeze-kill.sh` | `--watch-freeze` and `--blip` (Section 4) |
| `infra/scripts/tests/freeze-kill/run.sh` | Their tests; section C rewritten |
| `infra/scripts/experiment/scenarios/crash.yaml`, `blip.yaml`, `slow-then-crash.yaml` | Brief 4.1 (below) |
| `infra/scripts/experiment/lib/scenario.py` | Fault types `crash`, `blip`, `freeze-after-netem` (fault 2 after a `netchaos-delay`); `state-set` and `quiet` |
| `infra/scripts/experiment/scenario-run.sh` | The freeze scenarios, correction 3, the gate's qdisc read, the new verdicts |
| `infra/scripts/tests/scenario-run/run.sh` | Dry runs of all six scenarios × ref/treat × kind/EKS, the quiet window, `kv`, refusals of the new types |
| `infra/analysis/fyp_analysis/metrics.py`, `outcome.py`, `cli.py` | Blip is not the crash method; the blip issuer's `target_pod` as the leader at injection; `freeze` in the `run` output |

The scenario files (flat keys; rate 50, mix 70/30, seed 20261105):

| File | sha256 | Faults |
|---|---|---|
| `slow-then-crash.yaml` | eea6a058…867c | `netchaos-delay` 5 ms at +120 s for 180 s, to the run's end; `freeze-after-netem` 45 s after netem-seen; kill ttl + 10 s after the confirmed freeze |
| `crash.yaml` | ce7265b6…1550 | `crash` at +120 s (offset must be 120: crash mode's `FAULT_AFTER_S`, `loadgen-run.sh:126`) |
| `blip.yaml` | 29dea0a7…6e25 | `blip` at +120 s, 8 s freeze |

## 4. The `freeze-kill.sh` changes and their tests

1. **`--run`'s steps moved into shared functions, unchanged.**
   - `freeze_now` (`freeze-kill.sh:363`): the freeze write at `:366` and the
     confirmation poll.
   - `freeze_then_kill` (`:388`): `freeze_now`, the wait from the confirmed stamp,
     the PID check, `kill_and_wait`.
   - `--run`'s detached issuer now calls `freeze_then_kill "$delay"` (`:497`) in
     place of the same lines inline.
   - `watch_loop` (`:399`) is `--watch`'s poll; `sleep_until` is at `:343`.
   - Phase 5's freeze path does the same steps in the same order with the same
     output. The existing `--run` test (confirmed and unconfirmed issuers, every key,
     `exit_code=` last) passes unchanged. The rehearsal's crash run produced a
     `${EV}.fault.txt` that `fault_timing.py` read to `ENVELOPE: OK`.
2. **`--watch-freeze <pod> --delay <s> --kill-delay <s> --timeout <s> --label <id>`**
   (laptop side `:190`, `:741`; in-container `watchfreeze` `:530`, `wfissuer` `:541`).
   - The leader check runs at start only. Refusals: a replica at start,
     `--kill-delay` ≥ 50, `--delay` ≥ `--timeout`, a missing argument.
   - The issuer runs `watch_loop`. At netem it writes `freeze_due_wall_ns` = netem
     stamp + delay.
   - At due − 1.5 s it reads **`role_at_freeze`** from the target's own
     `/patroni`. This uses bash `/dev/tcp` inside its network namespace (`role_now`,
     `:353`); the chaos-daemon has no curl, wget or nc. The probe on kind read
     `"role": "primary"` in 12 ms.
   - At due, after the PID check, it runs `freeze_then_kill <kill-delay>`. The freeze
     lands on the pod whatever its role, which is plan 3.1 item 3.
   - No netem before the timeout means `freeze_skipped`, exit 8, nothing frozen.
3. **`--blip <pod> --freeze <s> --label <id>`** (laptop `:206`, `:751`; `blipstart`
   `:575`, `blipissuer` `:586`).
   - Refuses a non-leader and a freeze ≥ 50 s or not whole.
   - It reads `role_at_freeze`, runs `freeze_now`, waits `<s>` from the confirmed
     stamp, then `thaw_wall_ns_before` and `echo 0 > "$DIR/cgroup.freeze"`
     (`:612`).
   - It then polls for `frozen 0`: `thaw_confirmed_wall_ns`, else
     `thaw_confirmed=no` and exit 10.
   - **The rule against writing 0 is lifted for this mode only, by name**, in the
     code comment at `:610-611` and in the header ("The one exception, by name, is
     mode --blip").
4. **Tests** (`tests/freeze-kill/run.sh`, `FREEZE-KILL TESTS: ALL PASS`):
   - **laptop side:** both modes' exec arguments and 7 refusals;
   - **watch-freeze in-container:** the `nsenter` shim answers `/patroni` with role
     replica. Netem is seen, the freeze comes 1003 ms after it with
     `role_at_freeze=replica`, the kill 1003 ms after the confirmed freeze, exit 0.
     No netem gives exit 8 with nothing frozen;
   - **blip in-container:** frozen 1041 ms from the confirmed stamp, thawed (frozen
     0 seen 17 ms after the write), no kill, target alive, role primary;
   - **section C:** every `cgroup.freeze` write under `infra/scripts` is one
     `echo 1 >` (`freeze-kill.sh:366`) and one `echo 0 >` (`:612`), and the test
     checks that `:612` lies inside the blip issuer's block (lines 586–625). So
     `--run`, `--watch-freeze`, `--drill` and `--kill-frozen` still never thaw.

**How each scenario is driven (decisions b and c):**

- **crash: `loadgen-run.sh --cp-arm crash 300`, its own crash mode, unchanged.**
  - That *is* phase 5's freeze path: `sleep "${FAULT_AFTER_S}"` (`loadgen-run.sh:618`),
    the `/cluster` leader read (`:621-624`), `freeze-kill.sh --run <leader> --delay
    <ttl+10> --label <run_id>` (`:636`), the `--result` polls, `issue_time.py crash`,
    the `.patroni/` reads and `fault_timing.py`.
  - A steady run plus `--run` would have rebuilt that sequence in the harness, a
    second copy that could drift.
  - Crash mode re-reads the leader at +120 s. So the harness checks its
    `fault_leader=` against the recorded target, and a mismatch would abort the run.
  - Injection is `freeze_before`, and the metrics use the D254 method (Section 6.2).
- **blip: timed as crash mode times its freeze.** `<offset>` s after the run's start
  line, on the laptop's monotonic clock, `freeze-kill.sh --blip` freezes at once in
  the detached issuer. This reuses `loadgen-run.sh:618` (the sleep) and `:636` (an
  issuer that freezes as soon as it starts).
- **slow-then-crash:** `--watch-freeze` replaces the watcher, started before the
  load, with `--delay 45 --kill-delay <ttl+10>`. ttl comes from Patroni's REST
  `/config`, as `loadgen-run.sh` step 1 reads it. Then the NetworkChaos is applied
  at +120 s for 180 s.

**New gate check (brief 4.2 item 4).** Gate item 1.1 now also runs `netchaos.sh qdisc`
on all three members and requires `netem=no`. A qdisc that survives would be caught
before the next run.

**New harness verdicts for freeze scenarios (f):**
- `issuer_result` (`exit_code=0`);
- `freeze_stamps` (`freeze_wall_ns_before` and `freeze_confirmed_wall_ns`);
- `kill_confirmed` (`kill_rc=0` and `pid_gone_wall_ns`) for crash and
  slow-then-crash, or `thaw_confirmed` for blip;
- `previous_logs` (`patroni/<target>-previous.log` non-empty and not a failed read);
- `target_match` (crash: `fault_leader`; blip: the issuer started on the target).

**After a kill** the harness reads the target's qdisc at once
(`qdisc-after-kill.txt`). It then polls every 5 s, up to 150 s, until the target is
Ready and streaming in `/cluster`, and reads it again (`qdisc-after-rejoin.txt`).

The dry runs of all six scenarios (ref and treat, kind and EKS) call nothing and print
their commands in order (`tests/scenario-run/run.sh` section A: 24 dry runs, plus the
check that nothing was written; 58 cases in the whole suite, all PASS). The EKS dry
runs of the three freeze scenarios are saved in the format of `p7-b.md` Section 4:
`docs/evidence/p7/c-dry-run-eks-slow-then-crash-ref.txt`, `c-dry-run-eks-crash-ref.txt`
and `c-dry-run-eks-blip-ref.txt`.

**Suites:** all 24 `infra/scripts/tests/*/run.sh` pass, and `shellcheck -x` is clean
on every script and suite. `infra/analysis`: 48 tests pass, ruff clean.

## 5. The qdisc after the kill (brief 4.2 item 4; note d)

| Run | At once after the kill | After the rejoin | End-of-run delete |
|---|---|---|---|
| slow-then-crash ref | read failed: the container was restarting (`pid1_count=0`) | **netem=yes**, `qdisc netem 1: root refcnt 17 limit 1000 delay 5ms`; patroni-0 back 27.0 s after the kill | `DELETE: CLEAN`, `qdisc noqueue`; next gate `netem=no` on all three |
| crash ref | read failed (restarting) | netem=no, `noqueue` (no NetworkChaos in this scenario) | — |
| slow-then-crash treat 0.5 | read failed (restarting) | **netem=yes**, `delay 5ms`; patroni-0 back 21.7 s after the kill | `DELETE: CLEAN`, `qdisc noqueue`; `netchaos.sh check` 0 |

- **The netem qdisc survives the kill.** The pod's network namespace belongs to the
  sandbox, not to the killed container, as context pass G.4 expected. The old leader
  rejoins with 5 ms still on its egress until the NetworkChaos is deleted.
- In `slow-then-crash` that is the scenario as written (the fault lasts to the run's
  end), and the scenario was not changed.
- Chaos Mesh's delete still cleans it after a kill and restart, both times. The
  gate's new qdisc check stands ready if it ever does not.
- A read straight after the kill can't see the qdisc at all: there is no PID 1 for
  `nsenter` while the container restarts. The after-rejoin read is the one that
  answers the question.

## 6. Kind rehearsal on `fyp`

**Docker rule** (brief 0.5, word for word):

| Record | Start (11:24Z) | End (13:06Z) |
|---|---|---|
| Docker Desktop's process (step 1) | `docker-desktop-user-distro proxy`, pid 6399 | pid 6399 |
| `docker info` | `docker-desktop \| Docker Desktop` | `docker-desktop \| Docker Desktop` |
| `kind get clusters` | `fyp` | `fyp` |
| kind-fyp server address | `https://127.0.0.1:37191` | `https://127.0.0.1:37191` |

No sandbox was created or deleted.

- **Before the runs:** `fyp` led by patroni-2, `log` 1.0, `kind-placeholder-3`.
- **After the runs:** `log` 1.0, not armed, `kind-placeholder-3`; 0 NetworkChaos;
  leader patroni-1 (after run 4's proactive switchover).

C3, `kind-placeholder-3`, kind timings only (D59). Designated member patroni-0.
Matrix: `docs/evidence/matrix/p7.jsonl`, lines 5 to 8 are Stop C.

| # | Scenario, arm | Run id | Harness id | Status |
|---|---|---|---|---|
| 1 | slow-then-crash ref | `r-20261130T114006Z-e764` | `s20261130T113835Z-25f9` | ok |
| 2 | crash ref | `r-20261130T115743Z-0137` | `s20261130T115716Z-df49` | ok |
| 3 | blip ref | `r-20261130T122908Z-50e0` | `s20261130T122739Z-8d37` | ok |
| 4 | slow-then-crash treat 0.5 | `r-20261130T125831Z-cb67` | `s20261130T125804Z-4807` | ok |

Every gate item passed on every run, and every harness verdict passed on all four.
Validity passed on all four, under correction 1, `kind-placeholder-3`, ceiling 0.1:
s = 0.0 on all 6 evaluations for both signals.

### 6.1 Per run

**1. slow-then-crash ref.**
- **Injection.** netem-seen at t_s 121.038; the Chaos Mesh event +0.541 s
  before it; the node's monotonic stamp agrees to 1.6 ms.
- **Freeze.** Confirmed **45.008 s after the netem-seen stamp** (brief check: 45 ± 1
  s), with `role_at_freeze=primary`. Kill 30 s later (ttl 20 + 10).
- **Outcome `failed`, as expected.** The promotion of patroni-2 came at t_s 188.179,
  **injection + 67.142 s**, inside the 83.041 s window; detection is the patroni-2
  lock line, t_s 188.129.
- **Metrics (wrapped).** The first failure was sent at t_s 165.961, which is the
  freeze. MTTR **20.432 s**, disruption window **23.797 s**, 810 transfer non-acks,
  data loss 0.
- loadgen-run.sh: exit check 1, exit check 4 and STABLE FAIL, as in any failover.
  These are recorded, not discarded.

**2. crash ref** (`r-20261130T115743Z-0137`).
- **Injection** is `freeze_before`, t_s 122.706.
- **Outcome `failed`.** patroni-1 was promoted at injection + 22.474 s; detection is
  its lock line.
- **Metrics use the D254 method,** through `fault_timing.compute` called as phase 5
  did: MTTR **20.894707 s**, disruption window **22.923470 s**, status OK, data loss
  0.
  - These equal crash mode's own `${EV}.envelope.json` (`20261130-115729-p7kind-loadgen-crash`)
    to the last digit.
  - `fault_leader=patroni-0`, the target. loadgen-run.sh exited 0, with its crash
    checks "failover happened" and "old member back" PASS.
- **Rejoin.** patroni-0 back 37.1 s after the kill.

**3. blip ref.**
- **Injection** is `freeze_before`, t_s 121.230. `role_at_freeze=primary`.
- **Thaw** confirmed **8.009 s** after the confirmed freeze. No promotion.
- **Outcome: `mis-sized`, not the `survived` brief 4.3 expected.**
  - There were 306 failed transfers in the window: 305 × 503 UPSTREAM_UNAVAILABLE and
    1 × 500. The floor is 0.
  - While Patroni's leader is frozen, HAProxy's health check marks the primary down
    and the transaction service answers 503.
  - **I reported it and did not tune it away.** Under D300 with floor 0, any blip
    that HAProxy notices is `mis-sized`. Whether that is the intended reading of a
    blip, or whether the blip should be shorter than HAProxy's check, is the user's
    call. I did not change the scenario.
- **Metrics:** no promotion, so no MTTR. This is the new rule: blip is not the crash
  method. Data loss 0.

**4. slow-then-crash treat 0.5 (note e).**
- **Injection.** netem-seen at t_s 121.232; the Chaos Mesh event +0.689 s before it.
- **It acted, before the freeze.**
  - The first `act` line was seq 29, t_s 145.552, **24.32 s after injection**, at
    score 0.642.
  - The switchover promoted **patroni-1** at t_s 149.165 (injection + 27.93 s).
- **The freeze landed on a replica.**
  - Issued at t_s 166.107 (45.004 s after the netem-seen stamp, injection +
    44.875 s), with **`role_at_freeze=replica`**, read at t_s 164.735.
  - Kill at t_s 196.115; patroni-0 rejoined 21.7 s later, netem still on.
  - This is plan 3.1 item 3's prevented failure.
- **Metrics.** From the proactive switchover, through the wrapper: MTTR **2.066 s**,
  disruption window **2.182 s**.
  - 77 transfer non-acks (74 × 503 UPSTREAM_UNAVAILABLE, 3 × 503 DB_UNAVAILABLE), all
    between t_s 147.8 and 149.8.
  - **None after the freeze**: freezing and killing the replica cost no transfer.
  - Data loss 0.
- **Outcome.** None, because it is a treatment run (Stop B's fix). For the record, a
  reference reading would say `failed`, but the promotion is the treatment's own
  switchover.
- **Against run 1 (its reference):** MTTR 20.43 s → 2.07 s, disruption window 23.80 s
  → 2.18 s, non-acks 810 → 77. These are kind timings, n = 1.

### 6.2 Two harness faults in the rehearsal

1. **The first crash run's record was never written.**
   - The run was `r-20261130T114857Z-87b1`, harness `s20261130T114727Z-f304`.
   - After the run, `scenario-run.sh` exited 2 at `NETEM_SEEN="$(kv … netem-seen.txt)"`.
     A crash run has no `netem-seen.txt`; `sed` failed; under `set -e` and
     `pipefail` the assignment ended the script.
   - The run itself was complete: crash mode's envelope OK, MTTR 21.735 s,
     disruption window 23.764 s; failover happened and old member back both PASS.
     Its evidence is kept and not repaired.
   - **Fixed in `0b8f771`:** `kv` returns an empty value for an absent file. The
     regression test is `tests/scenario-run/run.sh` section E. The crash run was
     repeated as run 2 above.
2. **The first blip attempt was stopped in its gate.**
   - Harness `s20261130T115614Z-ae1d`. The `kv` bug would also have hit it, so I
     stopped it in its gate, before any launch or fault.
   - By then it had switched patroni-1 back to patroni-0 and written step 3's config
     (`log` 1.0, unchanged).
   - Checked afterwards: no harness or loadgen process left, the control plane idle
     in `log` 1.0, loadgen-0 idle, 0 NetworkChaos, patroni-0 leading.
   - It was re-run as run 3 above.

Neither has a matrix line.

## 7. For the user

1. **blip comes out `mis-sized` under floor 0** (Section 6.1, run 3). An 8 s freeze of
   the leader causes 503s through HAProxy even with no failover. As defined, blip
   tests the guard, not a survivable fault. A shorter freeze, or a floor that allows
   a blip's failures, would change that. I changed neither.
2. **The netem qdisc survives the kill.** A rejoining old leader carries the slow
   fault until the delete. The end-of-run delete cleans it, and the gate now checks
   the qdisc on every member.
3. **On kind, `kind-placeholder-3` at θ 0.5 acted 22 to 24 s after injection** (Stop B
   run 4 and this run 4). So the 45 s freeze of `slow-then-crash` lands on a replica,
   as plan 3.1 expects.
4. **Correction 3's effect:** the reset is about 26 s on kind when no switchover is
   needed. A gate switchover still costs about 51 s, by design.

## 8. Decisions taken alone

1. **`--watch-freeze` takes `--kill-delay`.** It needs both the freeze delay (45) and
   the kill delay (ttl + 10). The brief's example named only `--delay`. The harness
   passes ttl + 10 from Patroni's `/config`, as crash mode does (D237).
2. **`role_at_freeze` is read 1.5 s before the freeze** (a frozen Patroni cannot
   answer), from the target's own `/patroni`, through bash `/dev/tcp` in its network
   namespace. The read is recorded with its own wall stamp.
3. **`--blip` reads the role, then freezes at once.** The role read takes about
   12 ms; `freeze_before` is stamped after it.
4. **The crash scenario's offset is fixed at 120** in `scenario.py`, since crash mode
   cannot take another. The kill delay is crash mode's own ttl + 10.
5. **`target_match` for crash** compares crash mode's `fault_leader` (read at +120 s)
   with the recorded target. A mismatch aborts the run; the freeze has already
   happened by then.
6. **Metrics:** the D254 crash method applies only to runs that froze *and killed*
   with `freeze_before` as injection (crash). A blip, with no kill, goes through the
   wrapper and needs a promotion. `slow-then-crash` is wrapped, because its anchor is
   the slow fault.
7. **The leader at injection for a blip** is the issuer's `target_pod` when there is
   no `fault_leader` line. The issuer refuses unless that pod leads at its start.
8. **After a kill, the "back" condition** is the target Ready *and* `streaming` in
   `/cluster`, polled every 5 s for up to 150 s. The qdisc is read once at once and
   once when back.
9. **What counts as a db change in the state file:**
   - a freeze and a kill are marked when the harness sees them (the blip's start; the
     issuer's kill in its result);
   - a thaw is marked from the blip's result.

   These marks come slightly after the event, so the wait errs long.
10. **The gate's qdisc read on all three members** adds 3 execs per pass: about 12
    to 40 s on EKS.
11. **The first crash run's evidence is kept and reported, not recorded or
    repaired,** and the crash scenario was run again.

---

## 9. Correction 5: the mis-size guard is set per scenario

Brief Section 10 correction 5 (`54b745e`); code `17e0c8d`. Nothing was pushed, and no
docker, kind or cluster command was run for it.

### 9.1 What changed

- **The scenario files** each gain `mis_size_guard: on|off`, just after `seed`.
  `blip.yaml` is **off**, with a comment saying why; the other five are on.
  `experiment/lib/scenario.py` refuses a file without the key or with any other
  value, and exports it as `SC_MIS_SIZE_GUARD`.
- **New sha256 of every scenario file.** Each changed, because the key is a new
  line. Runs keep the sha256 of their own copy in their run folder.

  | File | Guard | sha256 |
  |---|---|---|
  | `blip.yaml` | **off** | **9b2864182ffb3ed4e1df9d0d79beba52ca77731172de26ac013f56d4d3132b29** |
  | `cal-fc.yaml` | on | 486cfe24e27e737d49e532c5b969082749963043d3939de2f10c9e933935486b |
  | `cal-steady.yaml` | on | 62493fc02765acba915d930bca22cc22dfb6833f33c79823b149b4274288b917 |
  | `crash.yaml` | on | f9381be7e41f21cff34f060547bc70ab4f28c2d7f2f630465331aa3c2a1e1e2a |
  | `slow-recovers.yaml` | on | 819378af16cde361b332e47f727c57a13fd28e94d7441eeb1240456451cbd91c |
  | `slow-then-crash.yaml` | on | 7c248f31f286bb210dc215999a97245b24cc1f07a36a1b1bcf0e19c32eb6f70f |

- **`load.py`** reads `mis_size_guard` from the run's own `scenario.yaml`
  (`run.scenario["mis_size_guard"]`). It is None when the file predates the key.
- **`outcome.py`**:
  - **Where the guard comes from** (`guard_of`), in order: an explicit override
    (`fyp-analysis run --mis-size-guard on|off`), then the run's own
    `scenario.yaml`, else on. "Else on" covers no scenario file, and a file that
    predates the key. Every outcome carries `mis_size_guard: {on, source}`.
  - **With the guard off,** no promotion in the window gives `survived`, whatever the
    failed transfers. Those transfers are reported as `fault_cost`:
    - `count`;
    - `first_t_s` and `last_t_s`;
    - `by_status_and_code`, counts by "outcome http_status error_code".
  - A promotion in the window is still `failed` with the guard off.
  - **With the guard on,** D300 is unchanged.
  - The failed transfers are the same set as before: transfers that ended without an
    ack, at their done time, excluding `CancelledAtRunEnd`.

### 9.2 Tests (all PASS)

`infra/analysis`: 52 tests (48 before), ruff clean. The new ones:

| Test | Case | Result |
|---|---|---|
| `test_blip_guard_off_is_survived_with_its_cost` | synthetic blip, 8 s of 503s at 20/s, no promotion, `mis_size_guard: off` | `survived`; cost 160, first t_s 120.01, last 127.96, `{"server_error 503 UPSTREAM_UNAVAILABLE": 160}`; guard source "the run's scenario.yaml (off)" |
| `test_blip_guard_on_is_mis_sized` | the same run, `mis_size_guard: on` | `mis-sized`, no `fault_cost` |
| `test_guard_defaults_on_and_override` | no scenario file; a file without the key; an override off | on, on (predates the key), then `survived` (override) |
| `test_guard_off_never_hides_a_promotion` | `decide` with the guard off, with and without a promotion | `failed`; `survived` with cost 2 |

`tests/scenario-run/run.sh`: all PASS, 66 cases. The new ones check each file's guard
value (blip off, the other five on) and refuse a file with no `mis_size_guard`, or
with `maybe`.

### 9.3 Stop C run 3 re-analysed

Run `r-20261130T122908Z-50e0` (blip ref). Output:
`docs/evidence/p7/c-run3-reanalysis.json`.

- **Why an override was needed.** The run's own `scenario.yaml` predates correction
  5 and has no `mis_size_guard`, so on its own it counts as on. The re-analysis
  passes `--mis-size-guard off`, which is `blip.yaml`'s value under 5.1. The output
  records it as `"source": "override (off)"`.
- **Outcome: `survived`, as 5.4 expected.**
- **Cost 306**, as expected:
  - 305 × `server_error 503 UPSTREAM_UNAVAILABLE` and 1 × `server_error 500
    INTERNAL_ERROR`;
  - first t_s 123.245, last t_s 129.568 (injection at t_s 121.230);
  - the same 306 failed transfers that made it `mis-sized` under the guard.
- Unchanged: no promotion, no MTTR, data loss 0, validity PASS.

**Untouched, as 5.4 requires.**
- Run 3's `analysis.json` (which says `mis-sized`) still has sha256
  `1760674950993c3ba0379336fa1b6ae9e49679aca0408e262a7b08856b7e5874`, before and
  after.
- `docs/evidence/matrix/p7.jsonl` hashes the same before and after
  (`ca7436ca…b716`).
- Every file in the run folder kept its modification time.
- The re-analysis wrote only `docs/evidence/p7/c-run3-reanalysis.json`.

### 9.4 Decisions taken alone

1. **A run whose own `scenario.yaml` predates the key counts as on.** This extends
   "evidence with no scenario file counts as on" to the older files. Run 3's
   re-analysis therefore needs the explicit `--mis-size-guard off`, recorded as the
   source. The alternative, looking up the guard in today's repository file by
   scenario name, would let a later edit of a scenario file change old verdicts
   silently.
2. **`fault_cost` keys the counts as "outcome http_status error_code"**, the same
   form as `fault_timing.py`'s `transfer_non_acks`.
3. **`fault_cost` is reported only when the guard is off** and the run is `survived`
   for that reason. With the guard on, the existing `failed_transfers_in_window`
   count stays as it was.
