# P7 context pass (phase 7, experiment tooling)

Date: 30 Nov 2026. Prompt `claude/CC_ContextPass_P7.md` v1.1. Read-only
apart from step 0 and this report. Worktree
`/home/shawn/projects/fyp-predictive-failover-p7`, branch `p7/experiment`.
Evidence paths are in the main worktree's `docs/evidence/` (git-ignored, so
the p7 worktree has none of it); every offline computation below ran on
copies in the session scratchpad, with `python3 -I -B` so nothing was
written into either worktree.

No docker or kind command was run in this pass. So the Docker rule's
start and end records are partial: engine name and `kind get clusters` were
not read (each needs a forbidden command). The server address of `kind-fyp`
in `~/.kube/config` was `https://127.0.0.1:37191` at 07:01Z, and is
unchanged at the end. Every `fyp` read used `kubectl --context kind-fyp`
directly, never `kind get kubeconfig` (which is what the repo scripts call
when `KUBECONFIG` is unset).

## 0. Step 0, the worktree

1. Main worktree, before anything:
   - `git worktree list`: `/home/shawn/projects/fyp-predictive-failover 452f035 [main]`
   - `git status --short`: `?? CLAUDE.md`, `?? docs/plans/FYP_Part2_Experiment_Phase_Plan.md`
   - Nothing was changed there. The user had put the plan in the main
     worktree's `docs/plans/`, untracked.
2. `../fyp-predictive-failover-p7` did not exist. `git worktree add
   ../fyp-predictive-failover-p7 -b p7/experiment main` made it at `452f035`.
3. `git worktree list` after: main `452f035 [main]`, p7 `452f035 [p7/experiment]`.
4. The plan was copied (`cp`, not moved) from the main worktree into the p7
   worktree's `docs/plans/`. Its line 3 reads "Version 1.1, 30 November 2026,
   phase 7 chat". Committed alone as `348a53e docs: phase 7 experiment plan
   v1.1`. The untracked copy in the main worktree is still there (the user's
   to remove), and so is its `:Zone.Identifier` file, which was not copied.

**Important: `main` was not at `e5b9b08`.** At step 0 it was already at
`452f035`, with correction 32's code and pin committed (Section A.1). So the
p7 branch starts from code that has `write_mean` and refuses `write_p95`
sets at load.

## A. Repository state and the phase 6 boundary

### A.1 HEAD, commits, tags, corrections

`main` HEAD `452f035`. Last 15 on `main`, newest first:

```
452f035 control-plane: pin 0.2.0-afb108e (sha256:cf7a5837...ca835) in values-local and values-eks (P6 correction 32.4); check-eks-values.sh PASS
afb108e control-plane 0.2.0: write_mean replaces write_p95 (D305, P6 corrections 32 and 33)
2291939 docs: P6 brief correction 33 (amends 32.3 and 32.5.1: ...)
d0c1f52 docs: P6 brief correction 32 (write_mean replaces write_p95, D305, closing OQ69)
e5b9b08 docs: P6 correction 31 (write_p95 resolution, OQ69) and its appendix in p6-c.md ...
023dc3f docs: P6 Stop 3 (docs/checkpoints/p6-c.md): EKS session 4 ...
46eec0e docs: P6 brief corrections 26 to 30 ...
7c173e0 docs: P6 correction 25.5 live test on fyp ...
de77b45 infra: netchaos.sh (...) and loadgen-run.sh --cp-arm (P6 correction 25)
2306dda infra: eks-run.sh header lists every script in ALLOWED (P6 correction 24.4, readiness 7.9)
ab5318d infra: lib/aws-lab.sh evidence default p6-s4 (EV_TAG p6s4) ...
e60c6e6 infra: bootstrap-eks.sh step 12 retries cp-ctl.sh status once after 10 s ...
82ece8a docs: P6 readiness pass for EKS session 4 (read-only) ...
3aa372c docs: P6 brief correction 23 (decision ID fix ...) ...
e30c43f docs: P6 Stop 2 (docs/checkpoints/p6-b.md): check 14 PASS ...
```

Last 10 tags (newest first): `p6-kind-acceptance`, `p5-s3-baseline`,
`p5-s3-a-code`, `p5-s2-stack`, `p5-s2-a-code`, `p5-s1-terraform`,
`p5-s1-b-first-cycle`, `p5-s1-a-code`, `p4-s7-acceptance`, `p4-s7-b-review`.

Phase 6 brief corrections committed (`docs/briefs/CC_Brief_P6_ControlPlane.md`
Section 10, from line 291): 1 to 31, then `### 30 Nov 2026, correction 32` at
line 521 with corrections **32 and 33**. No commit message contains `CORR32`;
the code commit is `afb108e`, and correction 32.4's pin is `452f035`.

**Correction 32 has started and is past its code step.** Done: 32.1 (gate,
`docs/evidence/p6-s4/d-gate32.py`, `.txt`), 32.2 to 32.4 (code, image
`0.2.0-afb108e`, pin in both values files). In progress at the time of this
pass: 32.5, the kind check on `fyp`. Run a, `r-20261130T065329Z-583c`
(`docs/evidence/20261130-065310-p6d-loadgen-steady.*`), started 06:53Z and
ended about 07:01Z with every step 7 verdict PASS. Still to come: run b,
`kind-placeholder-3`, and the report `docs/checkpoints/p6-d.md`. **The plan
puts correction 32 on 1 Dec (Section 10 step 2, Section 11). It is running on
30 Nov.**

### A.2 Files phase 6 changed since `777f92b`, and correction 32's files

`git diff --stat 777f92b main`: 37 files.

```
docs/briefs/CC_Brief_P6_ControlPlane.md
docs/checkpoints/p6-b.md  p6-c.md  p6-s4-readiness.md
docs/implementation-notes.md
infra/charts/control-plane/Chart.yaml  templates/_helpers.tpl  values-eks.yaml  values-local.yaml
infra/control-plane/fyp_control_plane/cli.py  legacy_params.py (new)  loop.py  score.py  signals.py
infra/control-plane/pyproject.toml  uv.lock
infra/control-plane/tests/fixtures/check13-r-20261127T070610Z-4df2.jsonl (new)
infra/control-plane/tests/helpers.py  test_cli.py  test_legacy.py (new)  test_loop.py  test_records.py
infra/control-plane/tests/test_score.py  test_server.py  test_signals.py
infra/scripts/bootstrap-eks.sh  eks-run.sh  lib/aws-lab.sh  loadgen-run.sh  netchaos.sh (new)
infra/scripts/tests/cp-hook/run.sh (new)  cp-status/run.sh (new)
infra/scripts/tests/netchaos/fake-bin/kubectl  fake-bin/sleep  fake-bin/timeout  golden-apply-5-30.yaml  run.sh
```

`grep -rnc write_p95 infra/ docs/plans/` (non-zero only), on the p7 branch
(which already has correction 32's code):

| File | Count |
|---|---|
| `infra/control-plane/tests/fixtures/check13-r-20261127T070610Z-4df2.jsonl` | 60 |
| `docs/plans/FYP_Part2_Experiment_Phase_Plan.md` | 9 |
| `docs/plans/FYP_Part2_Control_Plane_Phase_Plan.md` | 6 |
| `infra/control-plane/fyp_control_plane/score.py` | 4 |
| `infra/control-plane/fyp_control_plane/legacy_params.py` | 4 |
| `infra/charts/control-plane/values-local.yaml` | 3 |
| `infra/control-plane/tests/test_legacy.py` | 3 |
| `infra/control-plane/tests/test_signals.py` | 1 |

What correction 32 still touches in the main worktree (32.5 to 32.6):
`infra/charts/control-plane/values-local.yaml` (`kind-placeholder-3`, the
params block), perhaps `values-eks.yaml`, `docs/checkpoints/p6-d.md` (new),
`docs/briefs/CC_Brief_P6_ControlPlane.md`, `docs/implementation-notes.md`,
and evidence under `docs/evidence/` (`p6-s4/d-*`, `p6/` or a new step
folder, `20261130-*-p6d-*`, `runs/r-20261130*`).

**Phase 7 must not touch, until the merge:** every file in the 37 above,
plus `infra/control-plane/**` and `infra/charts/control-plane/**` as a
whole, `docs/checkpoints/p6-d.md`, `docs/implementation-notes.md`, and the
plan files in `docs/plans/` other than its own. The shared scripts the plan
names (`loadgen-run.sh`, `netchaos.sh`, `freeze-kill.sh`, `cp-ctl.sh`,
`eks-run.sh`, `lib/aws-lab.sh`) are in this list or next to it.

### A.3 New directories

`ls infra/analysis infra/scripts/experiment`: both "No such file or
directory". Neither exists.

## B. Run evidence: what a run folder holds

Fixtures read: session 4 L `r-20261128T144942Z-2b42`, F5
`r-20261128T150521Z-4eb0`, F10 `r-20261128T152030Z-da14`, T
`r-20261128T153146Z-efac`; kind check 13 `r-20261127T070610Z-4df2` (armed,
act 0.4) and check 11 `r-20261127T064310Z-ea83` (armed, log); phase 5 EKS
crash b602 `r-20261125T065457Z-b602` (EV `20261125-065120-p5s3-loadgen-crash`),
with e9f0 (EV `20261124-145320`) and 7b46 (EV `20261125-070513`).

### B.1 Files

**A run is two places.** `docs/evidence/runs/<run_id>/` holds what loadgen
and the control plane wrote. The driver's files are siblings in
`docs/evidence/` under the prefix `${EV}` =
`<UTC yyyymmdd-hhmmss>-<EV_TAG>-loadgen-<mode>` (`loadgen-run.sh:195`). The
run folder has no back-pointer to `${EV}`: the only link is the line
`4. run <run_id> started at ...` in `${EV}.txt` (`loadgen-run.sh:598`).
Fault-driver files live in a third place, `docs/evidence/<EV_DIR_NAME>/`
(netchaos), with names that do not contain the run id.

Run folder (sizes from F5; L is twice as long):

| File | Format | Size (F5) | Written by |
|---|---|---|---|
| `acks.jsonl` | JSONL, one line per request | 6,006,766 B | loadgen in the pod (`infra/loadgen/loadgen/writer.py`); copied by `lib/copy_out.py` via `loadgen-run.sh:773-788` |
| `manifest.json` | JSON | 17,103 B | loadgen in the pod (`loadgen/records.py:131`); copied the same way |
| `control-plane.jsonl` | JSONL, one line per evaluation | 49,029 B | control plane in `control-plane-0` (`/data/evals/<run_id>.jsonl`); fetched by `cp-ctl.sh fetch` (`loadgen-run.sh:392-395`) |
| `control-plane-t_s.jsonl` | the same lines plus `t_s`, `t_s_method`, `t_s_rows`, `t_s_window` | 53,503 B | `lib/issue_time.py jsonl` (`loadgen-run.sh:394`) |
| `clockwatch.txt` | text | 2,112 B | `clockwatch.py` on the laptop, copied in at `loadgen-run.sh:813` |

Crash runs (e9f0, b602, 7b46) have no `control-plane*` files (not armed).

Sibling `${EV}.*` files (F5: `20261128-150326-p6s4-loadgen-steady.*`):

| File | Size | Written by (`loadgen-run.sh`) |
|---|---|---|
| `.txt` (driver log) | 10,679 | 222 (tee of everything) |
| `.meta.json` | 13,403 | 563-576, `cp_pre` 372-380 |
| `.reset.txt` | 705 | 438 (`db-reset.sh`) |
| `.gate.txt` | 430 | 441 (`pre-run-gate.sh`) |
| `-pre.txt`, `-post.txt` (snapshots, own timestamps) | 8,232 / 8,233 | 444, 952 (`gate-snapshot.sh`) |
| `.db-before.txt`, `.db-after.txt` | 139 / 151 | 446, 941 |
| `.services-before.txt`, `-after.txt` | 70 / 71 | 448, 947 |
| `.pods-before.txt`, `-after.txt` | 262 / 262 | 452, 973 |
| `.clock.txt` | 2,112 | 588 (clockwatch) |
| `.control-plane.json` (status right after the arm, full params) | 1,527 | 384 |
| `.control-plane-fetch.txt` | 1,037 | 790 |
| `.steady.txt` (routing check) | 2,184 | 612 |
| `.report.txt`, `.report.json` | 4,230 / 4,557 | 979-981 (`loadgen report`) |
| `.row-ids.txt` (+ `.row-ids/result.json`) | 237 | 1390-1391 (`row_identity.py`) |

Crash runs add `.fault.txt` (2,617; 629, 635, 316, 340), `.issue-time.txt`
and `.json` (828-829, 922-924), `.patroni/` (835-927: `cluster.json`,
`history.json`, `history.txt`, `history.err`, `patroni-<n>.log`,
`<old leader>-previous.log`, `<old leader>-current.log`, `pods.txt`,
`times.txt`), `.envelope.txt` and `.json` (930-933, 1403-1410). Switchover
runs add `.switchover.txt` and `.issue-time.txt`.

Session 4 F5 and F10 fault records (not written by any committed script
except netchaos): `docs/evidence/p6-s4/p6s4-delay-5ms-20261128t150729z.yaml`,
`-apply.txt`, `-delete.txt` (netchaos.sh), and `c-F5-fault-driver.txt`
(a scratch driver from the session, not in the repository). Run T's history
was read by hand: `p6-s4/c-T-00-history-before.txt`, `c-T-03-history-after.txt`.

### B.2 `acks.jsonl`

Fields (every line, 14): `run_id`, `seq`, `op` (`transfer` |
`balance_read`), `request_id` (uuid4, lower case), `scheduled_mono_ns`,
`sent_mono_ns`, `done_mono_ns` (loadgen-0's `CLOCK_MONOTONIC`, ns),
`scheduled_at`, `sent_at`, `done_at` (loadgen-0's wall clock, ISO 8601 with
microseconds and `Z`), `in_flight` (int), `outcome`, `http_status`,
`error_code`. `t_s` is not stored: it is `(x_mono_ns -
manifest.clocks.schedule_start_mono_ns) / 1e9`.

Outcomes (`infra/loadgen/loadgen/client.py:62-78`): `ack` (2xx), `rejected`
(4xx and anything not 2xx/5xx), `server_error` (5xx; `http_status` and
`error_code` from the body, e.g. `503 UPSTREAM_UNAVAILABLE`, `503
DB_UNAVAILABLE`), `timeout` (any httpx2 timeout, PoolTimeout included;
`http_status` null; a request cancelled at run end is `timeout` with
`error_code` `CancelledAtRunEnd`, `run.py:224-226`), `conn_error` (any
other exception). A request never sent has `sent_mono_ns` and `sent_at`
null. Run T's tally: transfer ack 201 10,456; transfer 503
UPSTREAM_UNAVAILABLE 75; balance_read ack 200 4,443; balance_read 503
DB_UNAVAILABLE 26.

`request_id` is also the transfer's database id (`row_identity.py` header;
`loadgen/run.py:179-182` sends it as body `id`). **Account ids are not in
`acks.jsonl`.** The body's `from_account_id` and `to_account_id` come from
`seed_account_id(draw.from_n)` (`run.py:182-183`), regenerable only from the
seed through `loadgen/workload.py`.

The manifest also has `pair`, `arm` (`"none"`), `fault_class`,
`threshold`, `repeat` (`loadgen/records.py:131-140`, "Placeholders until the
experiment runs (D110)"). Nothing sets them: neither the loadgen CLI nor
`loadgen-run.sh` has a flag for them.

### B.3 The control plane's JSONL

Every line of F5 (60 of 60) has exactly 23 keys: `action`, `cluster`,
`cluster_body`, `crossed`, `decision`, `gate`, `gates`, `leader`, `mode`,
`mono_ns`, `new_leader`, `params_id`, `ref_seq`, `result`, `run_id`,
`schema`, `score`, `seq`, `signals`, `threshold`, `timeline`, `wall_ns`,
`window_s`. That is D265's 23. `signals.<name>` has `age_s`, `norm`,
`query_error`, `raw`, `samples`, `stale`. `gates` has `armed`, `latched`,
`cluster_read`, `leader_present`, `replica_streaming`, `no_pending`.

**The gates the replay needs are not on `log`-mode lines.** In
`fyp_control_plane/loop.py:146-173` a `log` tick sets only `gates.armed` and
`gates.latched`. `/cluster` is read only in `_act` (`loop.py:189-201`), so
`cluster_read`, `leader_present`, `replica_streaming` and `no_pending` are
`null` on every `none`, `would_act` and `skip_stale` line. Checked: no line
of check 11 (log) has a non-null value in any of the four. A replay can
check gate 2 (staleness, per signal, `signals.<n>.stale`) and nothing of
gate 3. Plan Section 3.3 item 3 cannot be met from `log` evidence as the
control plane stands. See L and "Decisions" for the options. Changing it is
a control plane change, which the plan puts out of scope beyond D305.

Stale: `decision` `skip_stale`, `score` null, `signals.<n>.raw` null and
`stale` true on the stale signal. Every session 4 run's first line is
`skip_stale` (the window is not yet full).

### B.4 Run metadata

- `run_id`: loadgen's (`r-YYYYMMDDTHHMMSSZ-xxxx`), in `manifest.run_id`,
  every acks line, and every control plane line once armed.
- `EV_TAG`: only in the `${EV}` file names (`p6s4`), and `EV_DIR_NAME`
  (`p6-s4`) in netchaos's folder. Not in the manifest or the meta.
- Mode: `provenance.meta.mode` / `script_mode` (`steady`, `switchover`,
  `crash`), `loadgen_scenario`, `fault_mode` (`none`, `patroni-switchover`,
  `freeze-kill`); the manifest's own `scenario` is loadgen's (`steady` or
  `switchover`; a crash run says `switchover`, D238).
- Start and end: `manifest.clocks.start` and `.end` (`wall`, `wall_ns`,
  `mono_ns`), `clocks.schedule_start_mono_ns` (t_s = 0; F5: 100 ms after
  `start.mono_ns`), `ended_at`, `end_reason`.
- Control plane link (`--cp-arm`, `loadgen-run.sh:142, 372-395, 599-607`):
  before the start, `cp_pre` writes the pre-arm `{armed false, mode,
  threshold, params_id}` into `${EV}.meta.json` (so it is also in
  `manifest.provenance.meta.control_plane`); right after `loadgen start`
  returns the run id, `cp-ctl.sh arm <run_id>` and `${EV}.control-plane.json`
  (status, with the full `params` object). The control plane writes
  `/data/evals/<run_id>.jsonl`; `cp-ctl.sh fetch <run_id>` copies it into the
  run folder. A failed arm stops the run.
- Also in the meta: `patroni_config` (ttl, loop_wait, retry_timeout,
  maximum_lag_on_failover, from REST `/config`), `infra_commit`,
  `infra_dirty` (true in session 4 because of the untracked `CLAUDE.md`),
  images, helm releases, nodes.

### B.5 Fault stamps

NetworkChaos (F5, `p6-s4/p6s4-delay-5ms-20261128t150729z-apply.txt`):

```
apply_before wall_ns=1795878449386246968 mono_ns=12743608254349
networkchaos.chaos-mesh.org/p6s4-delay-5ms-20261128t150729z created
apply_after wall_ns=1795878451177820405 mono_ns=12745399874916
creationTimestamp=2026-11-28T15:07:31Z
event 2026-11-28T15:07:31Z Apply Succeeded
injected_at=2026-11-28T15:07:31Z (status.experiment.containerRecords[].events: Apply Succeeded)
```

- `injected_at` is the event's `timestamp` (`netchaos.sh:265-286`),
  RFC 3339 with **whole seconds**, from Chaos Mesh's controller (its node's
  wall clock). `apply_before`/`after` are the laptop's clocks
  (`netchaos.sh:145`), on EKS a cross-check only.
- Distance from the laptop's mark (the scratch driver's "+120 s"): F5 mark
  15:07:22.47Z; `apply_before` 15:07:29.39 (+6.9 s, `lab_guard` and the
  context checks); `injected_at` 15:07:31 (+8.5 s, 1.8 s after
  `apply_before`, 0.18 s before `apply_after` truncated). F10: `apply_before`
  15:22:41.11, `apply_after` 15:22:42.80, `injected_at` 15:22:43.
- On t_s (Stop 3, reproduced here through `issue_time.Placer.locate`, near):
  F5 129.816, F10 132.469. The true injection lies in [stamp, stamp + 1 s)
  (item 113).
- `netchaos.sh delete` records `target=`, `delete_before`/`delete_after`
  (laptop wall and mono ns), `delete_rc`, `gone=yes|no` with a stamp, then the
  qdisc read and `DELETE: CLEAN|NOT CLEAN`. **The fault's effective end is not
  the delete**: the object's `duration` (120 s) ended it at injection + 120 s;
  the delete came after the run (F5 15:13:34, run end 15:10:21). Nothing
  records the Recover event.
- The freeze issuer (crash, `${EV}.fault.txt`, b602): `fault_leader=`,
  `fault_timeline=`, the `--check` lines, `issuer_started_wall_ns=`, then
  from the issuer's own file: `freeze_wall_ns_before`, `freeze_write_rc`,
  `freeze_confirmed_wall_ns` (or `freeze_confirmed=no`), `kill_wall_ns_before`,
  `kill_wall_ns_after`, `kill_rc`, `pid_gone_wall_ns`, `exit_code`. Every
  stamp is the target node's wall clock in ns (`date +%s%N`, 19 digits,
  `freeze-kill.sh` detached block). On EKS the freeze landed 20 to 33 s after
  the laptop's +120 s mark (`freeze_before` t_s 140.6, 142.1, 153.2 for e9f0,
  b602, 7b46).

### B.6 `patronictl history`

Taken **only in crash mode**, after the copy-out (`loadgen-run.sh:842-848`,
`patronictl history -f json` and the table, into `${EV}.patroni/`). Steady
runs (L, F5, F10, every `--cp-arm` run) capture no history; session 4's run
T history was read by hand before and after (`c-T-00`, `c-T-03`). Format:
JSON list (or table) of `[TL, LSN, Reason, Timestamp, New Leader]`;
`Timestamp` is ISO 8601 with microseconds and offset `+00:00`
(`2026-11-25T06:57:41.173946+00:00`). Clock: written by the promoting
member, so its node's wall clock. On `fyp` today the history also has rows
where the leader did not change (TL 13 and 14, 28 Nov 12:39 and 30 Nov
05:30, both `patroni-2`, after cluster restarts), so "a row in the window"
must also mean a different member or a later timeline than at injection.

### B.7 Patroni logs and the lock line

- Copied per run, crash mode only (`loadgen-run.sh:851-859`, `kubectl logs
  --since-time` 60 s before the freeze; the frozen member `--previous` and
  current). Phase 5's crash runs have all three. **Session 4 has no Patroni
  logs** (no crash run; steady mode reads none). No switchover run anywhere
  in the evidence has Patroni logs.
- The line written when a replica takes the lock after the lease expires
  (b602, `20261125-065120-p5s3-loadgen-crash.patroni/patroni-2.log:82`):

  ```
  2026-11-25 06:57:41,148 INFO: promoted self to leader by acquiring session lock
  ```

  Format `YYYY-MM-DD HH:MM:SS,mmm` (milliseconds, no zone; the container's
  wall clock, UTC, as `loadgen-run.sh:910-912` parses it). The node's wall
  clock is the clock. The history row came 26 ms later (06:57:41.173946).
  Before it on the same member: `06:57:38,991 INFO: Got response from
  patroni-1 ...` and `06:57:40,983 WARNING: Request failed to patroni-0`
  (the health checks of the others). After it, `Lock owner: patroni-2; I am
  patroni-2` and `updated leader lock during promote`. The same line is in
  all nine phase 5 crash logs (e.g. e9f0 14:59:53,411, 7b46 07:11:49,640).
- Switchover (no captured log exists). From Patroni 4.1.5's installed
  source in `fyp`'s `patroni-0` (`/opt/patroni/lib/python3.13/site-packages/
  patroni/ha.py`, read with one grep exec): the old leader logs `Manual
  scheduled switchover at <iso>` (`ha.py:1727`, or `Awaiting switchover at
  ... (in N seconds)`, 1713) and `switchover: demoting myself` (1762); the
  candidate logs `Cleaning up failover key after acquiring leader lock...`
  (1785) and then the same `promoted self to leader by acquiring session
  lock` (1796-1798). **So the lock line's text does not tell a lease-expiry
  promotion from a switchover.** For D301 that is fine in a reference run
  (no switchover is sent in `log` mode), but the analysis must not read the
  line alone as "reactive".

### B.8 `prom-export.sh`

Per session, not per run: one call over the whole session
(`prom-export.sh p6-s4 2026-11-28T14:49:00Z 2026-11-28T15:37:00Z`), Prometheus
`/api/v1/query_range` JSON (`{"status","data":{"resultType":"matrix",
"result":[{metric, values:[[unix_s, "str"],...]}]}}`), step 5 s, into
`docs/evidence/p6-s4/series/` with `index.tsv`. 23 queries: every panel of
`failover-overview.json` (panels 1 to 6, 8 to 14, including panel 13 A/B/C
`fyp_cp_score`, `fyp_cp_threshold`, `fyp_cp_signal{kind="norm"}`) and raw
`patroni_xlog_location`, `patroni_xlog_replayed_location`, `patroni_replica`,
`fyp_cp_score`, `fyp_cp_threshold`, `fyp_cp_signal`, `fyp_cp_armed`,
`fyp_pg_replication_replay_lag_seconds`. So yes, the control plane's metrics
are in (item 29.12). **Not in:** any `wallet_request_seconds_*` series (so
`write_mean`'s `_sum`/`_count` were never exported, correction 33.4).
Timestamps are Prometheus's (the instruments node's wall clock), whole
seconds at the 5 s step.

## C. Time base

### C.1 `lib/issue_time.py`

- Inputs: a file of `KEY=<wall ns>` lines (or a JSONL with `wall_ns`), the
  run's `manifest.json` and `acks.jsonl`. Outputs: text lines `<name>_t_s =
  X s (...)` plus a `_start_anchor` cross-check, optionally merged into a
  JSON `{name: t_s}` (`--json`); the `jsonl` mode copies lines adding `t_s`,
  `t_s_method`, `t_s_rows`, `t_s_window`. Modes `switchover`, `crash`,
  `keys SRC MANIFEST ACKS KEY...`, `jsonl RUN_DIR IN OUT`
  (`issue_time.py:17-36`). Importable: `Placer(manifest, acks)` with
  `.locate(wall_ns) -> (t_s, method, rows, window)` and `.place(...)`.
- `near`: t_s = (wall_ns - median(sent_at - sent_mono_ns over acks rows sent
  within 1 s of the stamp, 5 s if fewer than 10)) - schedule_start, /1e9
  (`issue_time.py:96-115`). `anchor`: through `manifest.clocks.start`'s
  wall-minus-mono, used by `locate` when no row lies within 5 s or the stamp
  is outside the first and last send (`issue_time.py:100-107`); `place`
  (the `keys` mode) prints no figure instead.
- A db node's stamp (a Patroni log line, a history row, an issuer stamp) is
  treated as if it were on loadgen-0's wall clock: there is no per-node
  correction in the code. The error is the node's offset from the
  instruments node plus the offset median's spread (ms, printed by `place`).
- `node-clock-check.sh` gives **no single error bound**. It writes each
  node's `chronyc tracking` (system time offset, RMS offset, root delay and
  dispersion, leap) to `docs/evidence/<EV_DIR_NAME>/clock-<label>-<utc>.txt`
  with a summary table. Session 4 (`p6-s4/clock-pre-runs-20261128T144535Z.txt`,
  `clock-post-runs-20261128T154138Z.txt`): all 5 nodes on 169.254.169.123,
  offsets within 2.4 us. The bound beside a lead time would be the largest
  |offset(db node) - offset(instruments node)| from the pre and post reads
  plus root dispersion (about 0.3 ms): sub-millisecond on EKS. On kind the
  nodes are containers on one kernel: no chronyc ("not available"), one
  wall clock, offset 0 by construction.

### C.2 `lib/fault_timing.py` (D239)

Functions: `read_issue(txt, js) -> dict`, `read_kv(path) -> dict`,
`compute(rows, manifest, issue, fault) -> dict`, `text(res) -> str`,
`main(argv)`. `compute` reads from `issue` exactly these keys:
`freeze_before_t_s` (the anchor: MTTR's search start, line 123, and the
disruption window's "last ack before", line 128), `freeze_confirmed_t_s`
(the end selection: the first transfer ack **sent after** it, line 99),
`promotion_t_s` (sanity: end > promotion, line 112), `kill_before_t_s`,
`rejoin_t_s` (reported only).

An arbitrary anchor works for the start: pass the injection as
`freeze_before_t_s`. The end does not generalise, because "first ack sent
after `freeze_confirmed`" is the new leader's only because the old leader is
frozen. What needs wrapping:

1. A separate "old primary can no longer acknowledge" time for the end
   selection: the confirmed freeze in `crash` and `slow-then-crash` (not the
   injection, which in `slow-then-crash` is Fe, 45 s earlier); the promotion
   (history row) for a switchover, with "first transfer ack sent after the
   promotion" as the end.
2. The disruption window's start for a switchover or an FP: plan 3.4 says
   "last ack before the first failed transfer", while `compute` uses "last
   ack done before the anchor". These differ when the anchor is the
   injection and the failures come 45 s later.
3. `status` returns `INVALID` without `freeze_confirmed_t_s`; a run with no
   freeze needs its own status.
4. `estimate_s` (ttl-based) is crash-only.

`compute` is pure (no I/O beyond its arguments), so the analysis can call
it with a built `issue` dict and wrap the rest.

### C.3 Kind clock drift (D276)

The WSL wall clock steps forward 2 to 3 s about every 30 s on bad days
while `CLOCK_MONOTONIC` runs slow by up to about 8% (Stop 2: check 6, 44
steps, +60.5 s over 720 s; check 13 only +0.57 s over 420 s). Carry it:
every wall stamp on kind (loadgen's `*_at`, control plane `wall_ns`, netchaos
and issuer `*_wall_ns`, Patroni log and history times, Prometheus
timestamps), because they all read the one host wall clock. Do not carry it
in their differences against each other (same clock), but do carry it
against monotonic durations. Monotonic stamps (`*_mono_ns`, `mono_ns`) carry
the rate error only. How Stop 2 compensated (correction 16, D276): every
`t_s` by the `near` method (all 120 lines of check 6), `anchor` lines
flagged and not judged (check 10 seq 62: anchor put it 32.4 s after a line
5 s earlier); windows counted in evaluations, not seconds; NetworkChaos
stamped on both clocks; drift per check reported from clockwatch. One gap
remains: `near` takes the median offset within +-1 s, so a stamp within 1 s
of a 2 to 3 s step can be off by up to the step (no case was measured).

## D. Data loss and per-row matching (D241)

1. `lib/row_identity.py main(--acks, --pod, --pass-file, --out-dir, --ns,
   --chunk)`; helpers `digest(ids)`, `Db.query`, `fetch_ids`. It compares
   count and md5 of the acknowledged transfers' `request_id`s with count and
   md5 of `transactions.id WHERE kind='transfer'` read live through HAProxy
   :5000 (the current primary); on a difference it fetches every id in keyset
   chunks and lists acked-but-missing (data loss) and present-not-acked.
   Output: `ROWS BY ID: PASS|FAIL`, `data_loss=<n>`, `<out>/result.json`
   (`acked_transfers`, `acked_md5`, `db_transfer_rows`, `db_md5`, verdict,
   data_loss, ...), and on a difference `chunk-NNNN.txt`, `acked-missing.txt`,
   `present-not-acked.txt`. `loadgen-run.sh:1306-1379` runs it with its own
   chunked fetch.
   **It cannot run offline**: the database side is a live exec. Offline, the
   analysis can (a) recompute the acks digest and compare it with the saved
   `db_md5`/`db_transfer_rows` in `${EV}.row-ids/result.json` (and the line
   in `${EV}.row-ids.txt`), which settles data loss 0 exactly, and (b) on a
   difference, re-derive the lists from the saved chunk files. Session 4 F5:
   `result.json` 271 B, digest equal, no chunks.
2. Nothing is dumped during the run. The read is after the run (step 7a,
   after the copy-out, the reads of Patroni's side and the post snapshot),
   from whatever primary HAProxy routes to then, i.e. the promoted primary
   in a failover run. With no reset in between it is that run's rows. Only
   ids are fetched, never row contents.

## E. The score module and the parameter set

### E.1 Public API, stdlib only

`fyp_control_plane/score.py`: `SIGNALS = ("repl_lag", "write_mean")`,
`LEGACY_SIGNALS = ("repl_lag", "write_p95")`, `SIGNAL_SETS`, `WINDOW_S = 30`,
`ParamsError`, `SignalParams(b, c, w)`, `Params(params_id, window_s,
signals)` with `.names`, `Params.from_dict(d, allowed=(SIGNALS,))`,
`Params.for_rescoring(d)` (accepts either set), `.to_dict()`,
`scale(x, b, c)`, `norms(values, params)`, `score(values, params)` (a
`math.fsum` of w * clamp), `crossed(score, threshold)` (>=). Imports:
`math`, `collections.abc`, `dataclasses`, `typing`. `legacy_params.py`:
`LEGACY_PARAMS` (dict of `kind-placeholder-1`, `-2`), stdlib only. The test:
`infra/control-plane/tests/test_score.py:80-88`
(`test_score_imports_without_the_server_extra`, runs `python -I -S`, asserts
no starlette, uvicorn, httpx2, prometheus_client in `sys.modules`).
`fyp_control_plane/__init__.py` is a docstring only, so importing the
package pulls in nothing.

### E.2 uv path dependency

`infra/control-plane/pyproject.toml`: `dependencies = []` (with the comment
"so infra/analysis can depend on this project without pulling in the
server"), `[project.optional-dependencies] server = [starlette==1.7.0,
uvicorn==0.54.0, httpx2==2.13.1, prometheus-client==0.26.0]`,
`requires-python = "==3.13.*"`, hatchling 1.32.4 builds `fyp_control_plane`.
Nothing blocks `fyp-control-plane = { path = "../control-plane" }` (editable
or not) without the extra. Two things to know: the dependency is on the
whole package, so `cli.py`, `server.py` etc. are installed too but never
imported; and the analysis project must also be `==3.13.*` (host Python is
3.12.3; uv has cpython 3.13.14 and 3.14.6 installed). `lib/issue_time.py`,
`lib/fault_timing.py` and `lib/row_identity.py` are not a package (no
`__init__.py`, no `pyproject.toml`); `loadgen-run.sh:1309-1310` imports
`row_identity` by `sys.path.insert(0, lib)` with `sys.dont_write_bytecode`.

### E.3 How the control plane loads its parameters

- `settings.py:55-58`: `CP_PARAMS_FILE` (default
  `/etc/control-plane/params.json`), `Params.from_dict(json.load(...))`,
  live set only (correction 33.1).
- Chart: `templates/control-plane-configmap.yaml` renders ConfigMap
  `control-plane-params` with `params.json` = `toPrettyJson .Values.params`
  (`_helpers.tpl:48-49`); `_helpers.tpl:16-18` fails a render without
  `params_id`, `window_s`, `repl_lag`, `write_mean`; the StatefulSet mounts
  it (`control-plane-statefulset.yaml:99-105`), sets `CP_PARAMS_FILE`
  (63-64), and carries `checksum/params` (line 29), so a params change
  restarts `control-plane-0`. `b`, `c`, `w`, `params_id` all come from the
  values file's `params:` block. Nothing is baked into the image.
- EKS: `infra/charts/control-plane/values-eks.yaml` `params:` (now
  `eks-uncalibrated` with `write_mean`). `bootstrap-eks.sh:409-411` installs
  the chart with that file on every fresh session cluster.

Files a parameter-set change touches at the freeze: `values-eks.yaml`
(params block and its comment) only, for EKS. **No new image.** No helm
upgrade either, as long as the change lands before the session's
`bootstrap-eks.sh` (each session is a new cluster); a change mid-session
would be `helm upgrade` with values only (correction 8). `check-eks-values.sh`
compares images only, not params (`check-eks-values.sh` has no params
check), so it passes regardless; the freeze record must hash the params
itself. Optional, for offline rescoring and the record: a copy of the set in
the analysis project (and `legacy_params.py` is not the place: it is a
control plane file). If kind should run the frozen set too: `values-local.yaml`.

### E.4 The kind and EKS sets

| Set | Where | repl_lag b / c / w | write signal b / c / w |
|---|---|---|---|
| `kind-placeholder-1` | `legacy_params.py:13-18` | 0.005081508333333333 / 0.2 / 0.5 | write_p95 0.024355830642518318 / 0.25 / 0.5 |
| `kind-placeholder-2` | `legacy_params.py:20-25` | 0.005081508333333333 / 0.025028500000000002 / 0.5 | write_p95 0.024355830642518318 / 4.863017632085429 / 0.5 |
| `kind-mean-bootstrap` (live on `fyp` now) | `values-local.yaml:34-38` | as `-2` | write_mean 0.01827144706788519 / 0.1885300415545902 / 0.5 |
| `eks-uncalibrated` (current) | `values-eks.yaml` `params:` | 0.01 / 0.2 / 0.5 | write_mean 0.01827144706788519 / 0.1885300415545902 / 0.5 |
| `eks-uncalibrated` (session 4) | `git show e5b9b08:infra/charts/control-plane/values-eks.yaml`; also every session 4 `${EV}.control-plane.json` `.params` | 0.01 / 0.2 / 0.5 | write_p95 0.05 / 0.25 / 0.5 |

**`params_id` `eks-uncalibrated` now names two different sets.** Session 4's
lines say `eks-uncalibrated` and were scored with the `write_p95` set, which
is in neither `legacy_params.py` nor any values file at HEAD. Rescoring by
`params_id` alone would pick the wrong set (and the live loader would refuse
it anyway). The session 4 set is recoverable from each run's
`${EV}.control-plane.json`; rescoring every session 4 line with it
reproduces the logged score exactly (Section F.1).

### E.5 Signal sets per parameter set

The module already handles it: `Params.for_rescoring` accepts a set whose
signals are exactly `SIGNALS` or exactly `LEGACY_SIGNALS`, and `score` /
`norms` iterate `params.names`, so a `write_p95` set scores a line's
`signals.write_p95.raw` and a `write_mean` set scores `signals.write_mean.raw`.
What the analysis code has to do: (1) resolve the set per run from the run's
own `${EV}.control-plane.json` `.params` (or from a table keyed by
`(params_id, signal set)`), never from `params_id` alone; (2) read raw values
by the set's names, and treat a line that lacks one of them as not
rescorable under that set (an old line cannot be scored under `eks-cal-1`
except by mapping `write_p95` to `write_mean`, which is not the same
quantity); (3) use `for_rescoring`, not `from_dict`. The current fixture test
is `tests/test_legacy.py` (check 13 under `kind-placeholder-2`).

## F. Replay test on kind evidence (offline)

Script `code/replay.py` in the scratchpad, output `replay-out.txt` there.
Kind timings, n = 1, and both kind faults saturated (D59, OQ70): method only.

### F.1 Rescoring is exact

- Check 11 (60 lines, `log`, logged under `kind-placeholder-1`): rescored
  under `kind-placeholder-1` equals the logged `score` on every line (0
  differ; stale lines null on both sides).
- Also exact (0 lines differ): check 13 under `kind-placeholder-2` (61
  lines), and session 4 L, F5, F10, T (121, 60, 60, 61 lines) under the
  session 4 `eks-uncalibrated` (`write_p95`) set from `${EV}.control-plane.json`.
- Check 11 rescored under `kind-placeholder-2` (scores differ from the
  logged ones by design): seq 24 to 30 from the apply: 0.006, 0.093, 0.391,
  0.679, 0.826, 0.922, 0.994.

### F.2 First gated crossing at 0.4, check 11 under `kind-placeholder-2`

Apply (kind: `kubectl create` returned; laptop and pod share one monotonic
clock): check 11 t_s 120.431, check 13 t_s 120.659. Check 11's first line
at or after the apply with score >= 0.4 and no stale signal: **seq 27, t_s
134.148 (near), apply + 13.716 s, the 3rd evaluation after the apply, score
0.6792**. No line in [apply, apply + 120] was stale (24 lines).

### F.3 Against check 13's live act at 0.4

Check 13's act line: seq 27, t_s 135.579, score 0.5754, apply + 14.920 s,
the 3rd evaluation after the apply, all gates true. The replay and the live
run cross on **the same evaluation (0 apart)**; the 1.2 s difference is the
phase of each run's 5 s grid against its apply. Check 13's scores (logged)
after its apply: 0.0, 0.241, 0.575 (act); check 11's rescored: 0.093, 0.391,
0.679. The live run's second evaluation was lower (0.241 against 0.391), even though its grid sat 1.2 s later relative to its
apply. That is run-to-run variation (n = 1), not a method difference.

### F.4 0.2 and 0.6, and the gates

- 0.2: seq 26, t_s 129.148, apply + 8.716 s (evaluation 2), score 0.3914.
- 0.6: seq 27, apply + 13.716 s (evaluation 3), same line as 0.4 (score
  jumps 0.391 to 0.679).
- Gates: nothing could be blocked, and nothing can be checked. Every line in
  check 11 has `cluster_read`, `leader_present`, `replica_streaming`,
  `no_pending` = null (B.3). The only gate the replay applies is staleness.

### F.5 Dry calibration on EKS evidence (`write_p95`)

Trial set `trial-dry-1`, weights 0.5 / 0.5:

| | repl_lag | write_p95 |
|---|---|---|
| `b`: run L, inclusive p95 (`statistics.quantiles(n=20, method="inclusive")[18]`), t_s >= 30, n 116 | 0.0015525833 | 0.0243650 |
| (same over all 121 / 120 non-stale lines) | 0.001552 | 0.0243834 |
| run L min / max (t_s >= 30) | 0.00073917 / 0.00158683 | 0.02425 / 0.02451177 |
| `c`: F10 median from 6 evaluations after the injection event (t_s 163.33) to the fault's end (injection + 120 s, t_s 252.47), n 18 | 0.0115674 | 0.2431702 |
| (same to the run's end, since the delete came after the run, n 29) | 0.0114243 | 0.2431507 |

F5 rescored under it, measured from F5's injection event (t_s 129.816):

- During the fault (6 evaluations after the injection to its end, n 18):
  score median **0.7561** (min 0.7498, max 0.7640).
- Contributions (0.5 x scaled), median: repl_lag **0.258** (scaled 0.516);
  write_p95 **0.498** (scaled 0.996, i.e. clamped at the bucket edge).
- Steady: run L's score p99 0.0012, max 0.0017; F5 before the fault max
  0.0034. D262 range under the trial: [0.0012, 0.9993] (upper = F10's median
  under the trial, near 1 by construction); 25/50/75% = 0.25, 0.50, 0.75.
- First gated crossing (no stale lines in the window):

| theta | seq | from injection | evaluation | score | repl_lag part | write_p95 part |
|---|---|---|---|---|---|---|
| 0.25 | 27 | +7.861 s | 2 | 0.3653 | 0.0388 | 0.3265 |
| 0.50 | 28 | +12.864 s | 3 | 0.5366 | 0.0803 | 0.4563 |
| 0.75 | 32 | +32.861 s | 7 | 0.7504 | 0.2520 | 0.4983 |

- Trace from the injection: +2.9 s 0.000; +7.9 0.365; +12.9 0.537; +17.9
  0.605; +22.9 0.656; +27.9 0.704; +32.9 0.750; then 0.750 to 0.751 flat.
- **The step of item 112 is the whole story at the low thresholds.**
  write_p95 goes 0.0245 -> 0.167 -> 0.224 -> 0.242 and clamps, so it alone
  carries 0.25 and 0.5 within 13 s. repl_lag rises slowly (window filling)
  and only adds the last quarter. F5 sits at 0.75 +- 0.01, so a 0.75 live
  threshold lands on the plateau: whether it crosses depends on the third
  decimal. With `write_p95`, Fe does not land mid-range (plan 6.1 note 1
  assumes about 0.5). With `write_mean` the same arithmetic on loadgen's
  means (steady 0.018, F5 0.106, F10 0.189 s, `p6-c.md` appendix) gives
  write_mean scaled about 0.51 and a score about 0.51, which is the plan's
  assumption; that is not measured yet (correction 32's run b is kind).

## G. Scheduling faults in the cluster

### G.1 How crash mode starts the issuer

`loadgen-run.sh:616-662`: `sleep 120` on the laptop; read `/cluster`
(`patroni_cluster`, 293-299) for the leader and timeline into `${EV}.fault.txt`;
`freeze-kill.sh --run <leader> --delay <ttl+10> --label <run_id>` (635). That
is one exec into the chaos-daemon on the leader's node which runs the
`--check` assertions and starts `setsid nohup sh -c ... detached ...
</dev/null >/tmp/fyp-fk-<label>.out 2>&1 &` (the `start` block), and returns.
Stamps come back by polling `freeze-kill.sh --result <run_id> <leader>` every
5 s (`fault_result`, 304-319) until `exit_code=` (up to delay + 60 s), each
read appended to `${EV}.fault.txt`; on a failed `--run` exec the issuer's
record is read first (`issuer_record`, 335-350, correction 53.3). Then
`issue_time.py crash` places the stamps (828).

### G.2 `freeze-kill.sh` modes

`--check <pod>` (preflight), `--run <pod> --delay <s> --label <id>` (refuses
unless the pod is the current leader, 1 <= delay <= 49), `--result <label>
<pod>`, `--drill <pod>` (refuses the leader; real freeze-then-kill on a
replica, delay 5, then waits for the restart), `--kill-frozen <pod>`
(recovery). **No thaw.** The header says "Nothing here writes 0 to any
cgroup.freeze (brief 0 item 13): a frozen container is ended only by
SIGKILL." `blip` needs a rule change as well as code.

Smallest addition for `blip`: a mode `--blip <pod> --hold <s> --label <id>`
(or `--thaw-after <s>` on `--run` in place of the kill) that reuses `start`
and the detached block with one branch: after the hold, `echo 0 >
cgroup.freeze`, poll `cgroup.events` for `frozen 0` (stamp
`thaw_confirmed_wall_ns`), write `thaw_wall_ns_before`/`after`, no kill.
Same refusal rules (leader at start, hold <= 49). About 40 lines of sh in the
in-pod script and 10 in the argument parsing, plus test cases in
`tests/freeze-kill/`. A container frozen for 8 s is under the liveness
probe's about 55 s.

### G.3 Freeze timed from the delay's event

Constraint found here: `--run` refuses unless the target is the leader **at
the moment it starts**. In a `treat` run at a low theta the control plane
switches about 8 to 15 s after the injection (F.5; check 13: 18.9 s to
promotion), so any design that starts the issuer after the injection can be
refused on the very runs the plan most wants (the freeze must land on the
old leader, now a replica, plan 3.1 item 3). The issuer must be started
before the fault, or the leader check relaxed for a pinned target.

Options:

1. **Issuer started before the run, watching the qdisc itself (proposed).**
   The detached issuer already runs in the chaos-daemon on the target's node
   with hostPID, and `netchaos.sh qdisc` already does `nsenter -t <pid1> -n tc
   qdisc show dev eth0` from that container. A new mode (say `--run-after-netem
   <pod> --after <s> --delay <s> --label <id>`) starts the issuer at pre-run
   (target is the leader then, so every check passes), and the issuer polls
   the target's qdisc every 0.1 to 0.2 s for `qdisc netem`, stamps
   `netem_seen_wall_ns`, sleeps `--after` (45 s), then runs today's freeze
   and kill unchanged. No RBAC, no new image, no laptop timing. Error: the
   poll interval (0.1 to 0.2 s) plus one `nsenter tc` (ms), on the node's own
   clock. Against Chaos Mesh's event the error is the event's 1 s truncation.
   It also gives an injection stamp 5 to 10 times finer than the event's
   (item 113), which the brief can record as a cross-check or adopt. Needs: a
   timeout (give up and exit if no netem within N s, so no orphan freezes a
   later run), a guard that the pid is still the container's (exists), and
   the 49 s cap must apply to the kill delay only, not to `--after`.
   Changes: `freeze-kill.sh` and `tests/freeze-kill/` only.
2. **Laptop reads the event, issuer waits for an absolute time.** Issuer
   started at pre-run with `--at-wall-ns`; the laptop passes
   `injected_at + 45 s` after `netchaos.sh apply` returns. The issuer cannot
   be told after it starts without another exec (a file write in the daemon,
   4 to 14 s per exec on EKS, item 97). Error: the event's truncation, 0 to
   1 s (the freeze lands 45 to 46 s after the true injection, never early by
   more than 0); plus the exec latency risk if the second exec is late (apply
   returned 8 to 10 s after the mark in session 4, and the second exec adds
   4 to 14 s: about 20 to 25 s of the 45 s used). Changes: `freeze-kill.sh`,
   its tests, and the harness.
3. **An in-cluster watcher Pod with kubectl** (a Job that watches the
   `networkchaos` object and then execs into the chaos-daemon): needs a
   ServiceAccount with `get/watch` on `networkchaos.chaos-mesh.org` in `data`
   and `create` on `pods/exec` in `chaos-mesh`, a kubectl image pinned by
   digest (D131), a new manifest and its RBAC in `infra/manifests/` or a
   chart. Error: the event's 1 s plus the exec's start on the in-cluster
   network (under 1 s). Most files, new image pin, new RBAC: not worth it.
4. **Laptop mark only** (freeze at a fixed t_s): error equals the variable
   apply lateness, 7 to 10 s (plan 6.2). Rejected by the plan.

The issuer's stamps and the netem stamp are node wall clock; they reach t_s
through `issue_time.py keys` like today's (G.5).

### G.4 `netchaos.sh` as built (`de77b45`)

- Targets the current leader at apply time: `leader()` (`netchaos.sh:189-202`)
  reads `/cluster` and requires exactly one leader; the manifest selects
  `pods: {data: [<leader>]}` with `mode: one` (301-321).
- Refuses a second object: `list_all` over every namespace, non-zero count
  dies (290-294).
- Latency 1 to 50 ms, duration 30 to 300 s, whole numbers (75-76, 99-106).
- **It cannot take a target pod.** `apply` takes only `<latency_ms>
  <duration_s>` (100). The harness has to read `leader=` from the apply
  output (and from the object's `spec.selector.pods`) and compare it with its
  recorded target; if it differs the fault is already live and must be
  deleted. Adding an optional third argument `[<pod>]` that refuses unless
  that pod is the leader (or simply targets it) is a small change to a shared
  file (`netchaos.sh`, its tests and golden file).
- If the pod stops being leader during the run, nothing changes: the
  selector is by pod name, so the delay stays on that pod (now a replica)
  until `duration` ends or the delete. Not measured: in `slow-then-crash` the
  kill restarts the patroni container, but the pod's network namespace
  belongs to the sandbox, so the netem qdisc on eth0 probably survives the
  restart and the old leader rejoins with 5 ms on its egress. The rehearsal
  should read the qdisc after the kill.

### G.5 One t_s origin

t_s is loadgen-0's monotonic clock from `schedule_start_mono_ns`, read only
from the run's own manifest and acks. Anything started separately shares it
by stamping its node's wall clock in ns and being placed afterwards through
`issue_time.py keys SRC MANIFEST ACKS KEY...` (or `Placer.locate`), near
method. Nothing has to be synchronised at start. Steady mode calls
`issue_time.py` only for the JSONL (`loadgen-run.sh:394`), so the harness
must place every fault stamp itself.

### G.6 `eks-run.sh`'s `ALLOWED`

`eks-run.sh:24` is a space-separated list; `:29-32` matches the first
argument exactly; `:47` execs `${REPO_ROOT}/infra/scripts/${SCRIPT}`. Adding
`experiment/scenario-run.sh` works with the current match (a slash is fine
in the pattern) and the exec path; the header comment (17-21) lists the
scripts and correction 24.4 kept it in step. **No test covers the list**
(`grep -rl ALLOWED` finds only `eks-run.sh`; no `tests/eks-run/`). One point
the brief should use: when the harness itself runs under `eks-run.sh`, its
children inherit `FYP_TARGET=eks`, `KUBECONFIG`, `EV_TAG`, `EV_DIR_NAME`, so
it calls `netchaos.sh` and `loadgen-run.sh` directly and pays `lab_guard`
once per run, not once per fault (the 7 to 10 s of D280). D252's bare-command
allow rule then has to match `eks-run.sh experiment/scenario-run.sh <args>`.

## H. The reset between runs

### H.1 What is checked before a run today

`loadgen-run.sh` step 1: loadgen-0 Ready and `idle` (404-408); CronJob
`wallet/db-reset` `.spec.suspend` true (410-412, D118 item 84.1); Patroni
`/config` readable (416-430). Then D208's sequence (437-449): `db-reset.sh`
(refuses unless loadgen idle and no unfinished reset Job, D118; creates the
Job from the CronJob, waits up to 150 s; the reset waits for both replicas to
catch up, `replicas_caught_up 2`); `pre-run-gate.sh` (1 s polls of `/cluster`
and HAProxy stats: 3 members, one leader running, two replicas streaming on
its timeline, lag, receive_lag, replay_lag present and 0, HAProxy primary
backend = leader and replica backend = both replicas; two consecutive passes,
timeout 120 s; `pre-run-gate.sh:6-20`); `gate-snapshot.sh`; db counts;
service counts. With `--cp-arm`, `cp_pre` requires the control plane idle
(372-380). Durations: kind reset Job 3.6 to 4.8 s, gate 1.0 s, launch to run
start 14 to 16 s (check 6 to 13); EKS session 4 reset 4.3 to 4.8 s, gate 4.9
to 5.5 s, launch to run start 100 to 115 s (exec latency); EKS phase 5 crash
runs, gate after the previous crash 6.0 to 28.3 s, launch to run start 210 to
235 s. Not checked today: Chaos Mesh objects, frozen cgroups, the control
plane's mode and threshold (only `armed`), the leader's identity,
`scheduled_switchover`.

### H.2 After a crash run

Phase 5 EKS (`${EV}.patroni/times.txt`): promotion to the old member's
first "a secondary, and following a leader" line: 12.3, 13.3, 14.9, 21.8,
17.5, 14.9 s (runs at 06:39, 06:57, 07:11, 07:59, 08:13, 08:31 on 25 Nov).
Lag back to 0 is shown only by the next run's gate: 18.7, 8.8, 28.3, 16.7,
6.0, 14.9 s of gate wait at the next launch, several minutes after the
rejoin. The rejoined member restarts with restartCount + 1 (kill).

### H.3 Switching back to a named member

`switchover.sh --candidate patroni-N` (`switchover.sh:5-15`) does a planned
switchover to a named streaming replica and waits until it leads and the
old leader streams (60 s limit). Nothing in phase 5 or 6 assumes a designated
start member: phase 5's crash runs rotated the leader (patroni-0, -2, -1,
-0, -1, -0), session 4 started on patroni-1 and ended on patroni-2 after T,
and `fyp` leads with patroni-2 now. On EKS each Patroni pod sits on its own
db node in its own zone, so a designated member also fixes the zone the
leader is in.

### H.4 Session 4: back inside run L's band (OQ72)

Run L's [min, max] over t_s >= 30: repl_lag [0.00073917, 0.00158683];
write_p95 [0.02425, 0.02451177]. (All non-stale lines: repl_lag min
0.00025267, because the first window is partly idle.)

- F5: from the fault's end (injection + 120 s; the delete came after the
  run), both signals first inside the band 32.9 s later; 6 consecutive
  evaluations inside were not reached in the 11 evaluations that remained.
- F10: write_p95 first inside at 30.9 s, repl_lag at 35.9 s; 6 consecutive
  not reached in the 11 remaining. Its last values: repl_lag 0.00158 to
  0.00162, above L's max.
- Idle lines between runs were not fetched in session 4 (Stop 3 item 13),
  so "back" after the delete cannot be judged for any run. The next runs'
  first lines: F10 seq 1 to 8 (t_s 8 to 43) repl_lag 0.0003 to 0.00162,
  write_p95 0.0249 to 0.0244 (the window filling from idle); seq 6 (t_s 33)
  is above L's max. T seq 1 repl_lag 0.00025.
- Wall gaps from the delete to the next start: F5 delete gone 15:13:38 to
  F10 start 15:20:30 (6.9 min, with an aborted launch); F10 gone 15:28:55 to
  T start 15:31:47 (2.9 min). Whether a run started before the signals were
  back: unknown (no idle lines).
- **What the idle lines would show anyway:** between runs there is no load,
  so the write signal has no requests in its 30 s window. The idle line
  before F5's arm (`${EV}.control-plane.json`, `last_evaluation`) has
  `write_p95` `stale: true`, `raw: null`, and repl_lag 0.00082 (idle lag).
  `write_mean` is a rate ratio with a zero denominator at idle, so it will
  be stale too (correction 32.2: NaN or empty is stale). So plan 7.2 item 5
  ("both signals inside the band on the control plane's idle lines for 6
  evaluations") cannot pass as written; and idle repl_lag sits below L's
  minimum.

### H.5 Proposal: the shortest reset gate

1. `netchaos.sh check` exit 0, and no `frozen 1` cgroup on the db nodes
   (`freeze-kill.sh --check` on each member, which already asserts "no
   cgroup.events on the node shows frozen 1"); and no issuer file without
   `exit_code=` for the previous run.
2. `cp-ctl.sh status`: armed false, mode `log`, threshold 1.0, the expected
   `params_id`.
3. `/cluster`: no `scheduled_switchover`. (Members and streaming are in
   `pre-run-gate.sh` already.)
4. Leader is the designated member, else `switchover.sh --candidate <it>`
   while idle in `log`, then wait for item 5.
5. Replace "6 idle lines in band" with what can be measured: (a)
   `pre-run-gate.sh` (lag 0 on both replicas, HAProxy right), plus (b) a
   minimum quiet time since the last fault ended or the last promotion (say
   60 s, two windows), plus (c) a post hoc validity check on the run itself:
   both signals inside the steady band for the 6 evaluations before the
   injection (t_s about 90 to 120), else the run is discarded. (c) uses the
   run's own loaded lines, which is what the band was measured on. The band
   itself should be [min, max] over t_s >= 30 of Cal-S widened by a margin,
   since F10's first loaded window already read above L's max.
6. `db-reset.sh` and the D208 sequence, unchanged (in `loadgen-run.sh`).

Estimate: kind, items 1 to 3 about 5 s, item 4 about 10 s when needed
(switchover plus gate), item 5b 60 s from the previous run's end (usually
already spent by the copy-out and analysis), item 6 as today (about 15 s):
**under 1.5 min**. EKS: items 1 to 3 are 4 to 6 execs/GETs at 4 to 14 s each
(about 30 to 60 s; the `freeze-kill.sh --check` is one exec per db node),
item 4 about 30 to 40 s when needed, item 6 as today (100 to 115 s of launch):
**about 2.5 to 3.5 min**, against plan Section 8's "about 13 min per run
with the reset gate" (11 min without).

## I. Plots and analysis dependencies

1. D257's own text is in the register (not in the repository). In the
   repository it appears as: "EKS dashboard evidence comes from exported
   series" (`FYP_Part2_Control_Plane_Phase_Plan.md:31`), "No Grafana
   port-forward: dashboard evidence comes from `prom-export.sh`" (P6 brief
   correction 29), and panel 13's query B exported so the threshold is in the
   series (P6 brief Section 4 item 4). The plan's ask (5.1 `plots.py`): score
   with theta, both signals with `b` and `c`, fault and promotion marks,
   transfer acks and 503s on one t_s axis, plus the trade-off curve. **No
   plotting code exists anywhere** (`grep -rli 'plot|png|svg' --include=*.py
   infra` finds nothing). Note that the exported series are per session on
   Prometheus's clock with whole-second stamps, so putting them on a run's
   t_s needs `Placer.locate` per point (or per run, an offset from the
   control plane's own lines, which are in the run).
2. Pinned Python libraries: only the web and test stack (`starlette 1.7.0`,
   `uvicorn 0.54.0`, `httpx2 2.13.1`, `prometheus-client 0.26.0`,
   `pytest 9.1.1`, `hatchling 1.32.4`), in `infra/loadgen` and
   `infra/control-plane`, both `requires-python ==3.13.*`. **No matplotlib,
   numpy or pandas anywhere. No `ruff` anywhere** (not pinned, not on PATH,
   never run in a recorded report, although P6 correction 32.4 and plan 5.2
   require "`ruff` clean"). Host: python3 3.12.3, uv 0.12.19, cpython 3.13.14
   available to uv, shellcheck at `/usr/bin/shellcheck`.
   Suggestion for `infra/analysis/pyproject.toml`: `requires-python =
   "==3.13.*"`; dependencies `fyp-control-plane` (path `../control-plane`,
   no extra) and `matplotlib` pinned exactly (it brings numpy, pillow,
   contourpy, kiwisolver, fonttools, cycler, pyparsing, python-dateutil;
   pin through `uv.lock`); no pandas (the data is small JSONL, the stdlib
   `statistics` already gives the inclusive quantiles the calibration uses);
   dev group `pytest==9.1.1` (the repo's pin) and `ruff` pinned exactly; the
   versions to be chosen from what uv resolves on 1 Dec and recorded in the
   lock. Plots written as PNG and SVG with the `Agg` backend, so no display.

## J. Chapter 5 acceptance tests (Q6)

Facts only; last recorded results from the reports.

| Suite or check | What it tests | How it runs | Cases | Last recorded result |
|---|---|---|---|---|
| D133 test 1, steady run | 600 s at 50/s, exit checks 1, 3, 4, 5 (rate and lag, copy and rows, routing check, clockwatch) + step 7 verdicts + STABLE + rows by id | `loadgen-run.sh steady` | 1 run, about 10 verdicts | P4-S7 check 10 PASS (`r-20261115T115001Z-4e53`); P5-S2 EKS PASS (`d50b`); P6 check 6 kind PASS; session 4 L PASS; correction 32 run a PASS (30 Nov) |
| D133 test 2, switchover run | gap then acks on the new primary, failures explained, recovered | `loadgen-run.sh switchover` | 1 run | P4-S7 check 11 PASS (`6eb1`); P5-S2 EKS PASS (`0e96`) |
| Phase 5 crash acceptance (C3 candidate) | freeze-then-kill: failover happened, old member back, envelope OK (EKS), data loss 0 | `loadgen-run.sh crash`, `candidate-summary.sh` | 3 runs per candidate | P5-S3: e9f0, b602, 7b46 envelope OK, MTTR 20.950 / 20.688 / 21.012 s, disruption 22.988 / 22.724 / 23.070 s, data loss 0 (`*.envelope.json`) |
| P6 Phase B checks 6 to 15 (kind) | log mode leaves the run alone (6), forced trigger (9), slow fault moves the score (11), slow fault triggers (13), unattended (12, 13, 15), dashboard (14) | `loadgen-run.sh --cp-arm` + `cp-ctl.sh`, NetworkChaos | 10 checks | all PASS, tag `p6-kind-acceptance` (`p6-b.md`) |
| P6 session 4 runs L, F5, F10, T (EKS) | as above on EKS | `eks-run.sh loadgen-run.sh --cp-arm` | 4 runs | all PASS (T: STABLE, exit 1, exit 4 FAIL as expected) (`p6-c.md` Section 6) |
| `infra/control-plane/tests` (pytest) | score, legacy rescoring, signals, loop, Patroni client, records, server, CLI | `uv run --extra server pytest -q`; CI gate in `.github/workflows/control-plane-image.yml:148-156` | 46 `def test_` (parametrised, so more cases) | 56 passed at Stop 1 (`p6-a.md` exit check 1); after correction 32: not yet recorded (p6-d.md pending) |
| `infra/loadgen/tests` (pytest) | client outcomes, run records, schedule and workload | `uv run --frozen pytest -q`; CI gate in `loadgen-image.yml:171-182` | 26 `def test_` | 37 passed (`p6-a.md`) |
| `infra/scripts/tests/*/run.sh` (bash, offline, fake kubectl) | 21 suites with a `run.sh`: aws-lab, candidate-summary, copy-out, cp-ctl, cp-hook, cp-status, eks-down, eks-up, fault-timing, freeze-kill, issue-time, issuer-record, link-probe, netchaos, pre-run-gate, release-table, report-print, row-identity, secret-scripts, step7-verdicts, wallet-hook (`link-sim/` has no `run.sh`) | `bash infra/scripts/tests/<s>/run.sh` | per suite | "All 19 script suites pass" at Stop 1 (`p6-a.md`); cp-status and netchaos added later (correction 25), passed in that commit's run; `shellcheck -x` clean |
| Infra smoke | `eks-smoke.sh`, `wallet-check.sh`, `routing-check.sh`, `check-eks-values.sh`, `node-clock-check.sh` | per script | per script | session 4 bootstrap 3: every step PASS; `CHECK-EKS-VALUES: PASS` at `452f035` |

Not run in this pass.

## K. `fyp` as it stands (07:01 to 07:02Z, between correction 32's runs a and b)

1. Patroni (`/cluster`, `patronictl list` on patroni-2): leader patroni-2,
   running, **TL 15**; patroni-0 and patroni-1 streaming, lag 0;
   `scheduled_switchover` none. `/config` and `show-config`: `ttl 20`,
   `loop_wait 1`, `retry_timeout 3`, `maximum_lag_on_failover` absent: **C3**
   (D254, D267). History's last rows: TL 10 (27 Nov 04:30, patroni-2), 11
   (06:16, patroni-1, check 9), 12 (07:08:30.707590, patroni-2, check 13),
   13 (28 Nov 12:39:05, patroni-2), 14 (30 Nov 05:30:20, patroni-2). Rows 13
   and 14 keep the same leader (cluster restarts; etcd and HAProxy show
   restart 9, 92 min before).
2. Control plane (`fyp-cp ctl status` in `control-plane-0`): mode `log`,
   threshold 1.0, armed false, run_id null, `params_id`
   **`kind-mean-bootstrap`** (correction 33.2), image `0.2.0-afb108e`.
3. Chaos Mesh: `kubectl get networkchaos -A`: none; podchaos, iochaos,
   stresschaos, timechaos: none. loadgen-0 idle, last run
   `r-20261130T065329Z-583c` completed.

## L. Anything else

1. **Correction 32 is a day early and live on `fyp` now.** Any kind work by
   phase 7 must wait for its run b and `p6-d.md`; the "no kind run while
   another session runs" rule (plan 1.4) applies to two Claude sessions too.
2. **The replay cannot apply gate 3 (B.3).** Plan 3.3 item 3 and the
   common-mistake note 1 rely on gates logged on reference lines; `log`
   mode never logs them. Either the control plane reads `/cluster` in `log`
   mode (out of the plan's scope), or the replay applies staleness only and
   the write-up says so, with the live runs as the check.
3. **`params_id` collision (E.4).** Session 4 lines say `eks-uncalibrated`
   with the `write_p95` set; HEAD's `eks-uncalibrated` is a `write_mean`
   set. The freeze's `eks-cal-1` must never reuse an id, and the analysis
   must take sets from each run's `${EV}.control-plane.json`.
4. **Plan 6.1 note 1 does not hold for `write_p95` evidence**: under the
   trial set F5's score is 0.756, not 0.5 (F.5), because write_p95 clamps.
   It probably holds for `write_mean` (estimate 0.51), unmeasured on EKS.
5. **Reset gate item 5 cannot pass on idle lines** (H.4): no load, stale
   write signal, idle repl_lag below the band. And run L's [min, max] is
   tight enough that F10's first loaded window already left it.
6. **Steady-mode runs capture no `patronictl history` and no Patroni logs**
   (B.6, B.7). D300 and D301 both depend on them, so every harness run must
   capture both (plan 12 item 4 says so); session 4 has none for L, F5, F10,
   and only hand reads for T. So none of session 4's runs can be classified
   by D300 from its own evidence; STABLE PASS (leader and TL equal before and
   after) is the only proxy.
7. **The lock line is the same text for a switchover** (B.7).
8. **`fault_timing.py` assumes the freeze for its end point** (C.2); a
   proactive run and an FP need a wrapper, and the disruption window's start
   differs from plan 3.4 when the anchor is a slow fault.
9. **The fault's end is the object's duration, not the delete** (B.5).
   `calibrate.py`'s "to the removal" should read "to injection + duration";
   in session 4 they differed by about 3 to 4 min.
10. **`freeze-kill.sh --run` refuses a non-leader** (G.3): in `treat` runs the
    leader may already have changed when a late-started issuer is called.
11. **The netem qdisc probably survives the kill** (G.4).
12. **Plan 3.1 item 2's injection for `crash` is "the freeze issuer's
    confirmed-freeze stamp"**, but `fault_timing.py` anchors MTTR's search
    and the disruption window at `freeze_before` (the write), 0 to 2 s
    earlier (confirmation gap); D254's figures use `freeze_before`. The
    brief should say which one is "injection" for the window and which one
    anchors MTTR, so test 5 still reproduces D254 to the millisecond.
13. **Account ids are not in the acks** (B.2); harmless for D241 (by id).
14. **No test covers `eks-run.sh`'s `ALLOWED`** (G.6).
15. **`ruff` is required but absent** (I.2).
16. The manifest's `pair`, `arm`, `fault_class`, `threshold`, `repeat`
    placeholders exist but nothing sets them (B.2). The harness can carry them
    in its own record instead of touching loadgen.
17. History rows with an unchanged leader exist after cluster restarts (K.1);
    D300's "promotion" should mean a different member (as
    `loadgen-run.sh:899` already does for crash runs).
18. `infra_dirty` is true in every session 4 meta because `CLAUDE.md` is
    untracked in the main worktree (Stop 3 item 14); the p7 worktree has no
    `CLAUDE.md`, so a run from the p7 worktree would differ.

## Facts the brief must not get wrong

1. `main` is at `452f035`: correction 32's code (`afb108e`) and pin are
   committed; its kind check and `p6-d.md` are in progress on 30 Nov. The p7
   branch starts from `452f035`, so it already has `write_mean` and
   `legacy_params.py`.
2. A run's evidence is in three places: `runs/<run_id>/`, `${EV}.*` siblings
   (linked only by `${EV}.txt`'s "4. run <id> started" line), and netchaos's
   `docs/evidence/<EV_DIR_NAME>/` files (no run id in their names).
3. `log`-mode lines carry no `cluster_read`, `leader_present`,
   `replica_streaming` or `no_pending` (all null): only staleness can be
   replayed.
4. Rescoring is exact for every kind and EKS line under its own set; session
   4's set must come from `${EV}.control-plane.json`, not from `params_id`.
5. The injection event has whole-second resolution and the true injection is
   in [stamp, stamp + 1 s); F5 129.816, F10 132.469 on t_s.
6. The fault ends at injection + `duration`; the delete is after the run.
7. Steady and `--cp-arm` runs capture neither `patronictl history` nor
   Patroni logs.
8. The lock line is `<YYYY-MM-DD HH:MM:SS,mmm> INFO: promoted self to leader
   by acquiring session lock`, node wall clock, UTC, ms; about 25 ms before
   the history row; the same line follows a switchover.
9. `freeze-kill.sh` never thaws, by rule; `--run` refuses a non-leader and a
   delay over 49 s.
10. `netchaos.sh apply` takes no target; it resolves the leader itself.
11. No idle line has a usable write signal (stale at zero load).
12. A params change at the freeze touches `values-eks.yaml` only, needs no
    image, and is installed by the next session's bootstrap.
13. D254's crash figures to reproduce: e9f0 MTTR 20.950 s, disruption 22.988
    s; b602 20.688 / 22.724; 7b46 21.012 / 23.070; data loss 0.
14. No matplotlib and no ruff are pinned anywhere; the analysis project must
    be `==3.13.*`.

## Decisions the brief has to make

1. **Analysis layout and imports.** Options: (a) `infra/analysis/` uv project
   `fyp-analysis`, package `fyp_analysis`, path dependency on
   `../control-plane` (no extra) for `score` and `legacy_params`, and the
   three `lib/*.py` loaded by path (`sys.path` insert of `infra/scripts/lib`
   with bytecode off, as `loadgen-run.sh:1309-1311` does), unchanged; (b) the
   same, but copy `issue_time.py`, `fault_timing.py` and the digest part of
   `row_identity.py` into the package (no coupling, two copies to keep in
   step); (c) make `infra/scripts/lib` a package (touches shared files).
   Evidence: (a) needs no shared-file change and the functions are already
   pure (`Placer`, `compute`, `digest`); (c) conflicts with A.2. Leaning (a).
2. **The in-cluster issuer for compound and `blip` scenarios** (G.2, G.3).
   Options 1 to 4 of G.3, plus a thaw mode for `blip`. Evidence: option 1
   uses tools already proven in the chaos-daemon, needs no RBAC or image, is
   started while the target is surely the leader, and is timed to about 0.2 s;
   option 2 carries 0 to 1 s and a second exec in the 45 s; option 3 adds
   RBAC and an image. Both changes are to `freeze-kill.sh` (shared file),
   with the "never writes 0" rule lifted for `blip` only, by name.
3. **Which stamp is "injection".** Chaos Mesh's event (plan 3.1, +-1 s) or the
   issuer's netem-seen stamp (if option 1, about 0.2 s), and for `crash`
   `freeze_before` or `freeze_confirmed` (L.12).
4. **Rescoring before and after correction 32** (E.5). Options: (a) set per
   run from `${EV}.control-plane.json`, with a local table for named sets
   keyed by `(params_id, signal names)`; (b) a new unique id for session 4's
   set in the analysis's own table (e.g. `eks-uncalibrated-p95`), mapping run
   ids to it. Evidence: (a) worked on all six fixtures (F.1). And: old lines
   are never scored under `eks-cal-1` (different signal).
5. **The reset gate** (H.5). Options: plan 7.2 as written (item 5 cannot pass
   at idle); H.5's version (pre-run gate + quiet time + in-run validity on
   the 6 pre-injection evaluations); or a low-rate probe load between runs
   so idle lines have a write signal (changes loadgen use, adds load the
   evidence does not show). Also the band's width (L's [min, max] is too
   tight, H.4) and the designated start member (H.3: nothing assumes one;
   `switchover.sh --candidate` exists).
6. **A field the replay needs that the JSONL lacks (proposal to phase 6).**
   Options: (a) control plane reads `/cluster` on every `log` tick (or on
   `would_act` and every line with score >= the lowest grid theta) and logs
   the four gates without acting; cost one `/cluster` read per 5 s within the
   2 s budget; a control plane change, so a new image and pin before session
   5; (b) leave it, and derive `leader_present`/`replica_streaming` offline
   from the exported `patroni_primary`, `patroni_replica` and lag series
   (5 s step, per session), `no_pending` true by construction in `log`
   references, `cluster_read` unknowable; (c) apply staleness only and state
   it. Evidence: B.3, F.4; plan scope excludes control plane changes beyond
   D305.
7. **Where the Patroni lock line comes from, and the fallback.** The harness
   captures `kubectl logs --since-time=<run start>` for all three members
   after every run (and `--previous` for a killed one), plus `patronictl
   history -f json`, as crash mode already does (`loadgen-run.sh:842-859`).
   Fallback when the line is missing: the history row's timestamp, flagged
   (D301); in phase 5 it was 16 to 26 ms after the line (six runs on 25 Nov). Decide whether
   this lives in the harness or in `loadgen-run.sh` for steady runs too
   (shared file).
8. **Target pinning in `netchaos.sh`.** Add an optional target argument
   (shared-file change) or check `leader=` after the apply and delete on a
   mismatch (plan 3.1 item 3 as written).
9. **Files touched at the freeze:** `infra/charts/control-plane/values-eks.yaml`
   (params), the record `docs/checkpoints/p7-freeze.md`, the analysis's own
   copy of the set; `values-local.yaml` only if kind runs it. Tag on the pin
   commit; params hash computed by the record, since `check-eks-values.sh`
   does not look at params.
10. **The 0.75 threshold and the write signal.** With `write_p95` the D262
    range's 75% point falls on F5's plateau (F.5). The brief should say that
    thresholds are fixed only from `write_mean` calibration (session 5), and
    what happens if `write_mean` also clamps under Fe.
11. **Estimates (hours, Claude Code time, excluding waits):**

| Part | Hours | Notes |
|---|---|---|
| Analysis code (load, outcome, replay, metrics wrapper, classify, calibrate, report, cli) | 8 to 10 | load.py's three-place evidence join and the metrics wrapper are the largest |
| Its tests (synthetic cells, exact rescoring on 6+ fixtures, check 11/13 replay, dry calibration, D254 to the ms) | 4 to 5 | fixtures are copies of real runs; size them down (acks 6 to 12 MB) |
| Plots (per run, trade-off curve) | 2 to 3 | matplotlib Agg; Prometheus series placed on t_s |
| Harness (`scenario-run.sh`, scenarios YAML, manifest line, captures) | 5 to 7 | plus `eks-run.sh` ALLOWED and a test for it |
| Issuer (netem-watch mode, blip thaw mode, tests) | 3 to 4 | `freeze-kill.sh` in-pod sh and `tests/freeze-kill/` |
| Reset gate | 1.5 to 2 | mostly composition of existing checks |
| Kind rehearsal (6 runs per plan 7.3, about 8 to 9 min each with reset, plus fixes) | 3 to 4 | only after correction 32 finishes on `fyp` |
| **Total** | **27 to 35** | against 1 to 2 Dec in the plan |
