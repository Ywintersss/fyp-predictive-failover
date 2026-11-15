# Claude Code brief: services phase step 7, full acceptance

Save as `docs/briefs/CC_Brief_P4_S7_Acceptance.md` in `fyp-predictive-failover` (WSL). Written 15 Nov 2026 (Chat 24) from the decision register (Volume 2 v1.11), plan v1.7 Section 5 step 7, and your context pass `docs/checkpoints/p4-s7-context.md`. The plan and the register live in the project's knowledge base, not in this repository, so everything you need from them is in this brief. Where this brief and the register differ, the register wins. Where this brief and the repository differ, stop and report.

---

## 0. How to work through this brief

1. Read the whole brief before changing anything. List every point where it conflicts with the repository or with itself, and wait for an answer before Phase A. If there are none, say so and start.
2. Work in the three phases of Section 6, in order. Each phase ends at a stop: write the checkpoint report, commit it, tag, and wait. Do not start the next phase until the user replies.
3. Commits follow this repository's style (`<area>: <what> (Dxxx)`), one per numbered item, named paths only (never `git add -A` or `.`). Annotated tags. Notes go in `docs/implementation-notes.md` under headings `## YYYY-MM-DD · P4-S7 · <phase>`. Evidence goes in the git-ignored `docs/evidence/`, which the user backs up to Windows.
4. The user pushes, approves every `helm upgrade`, approves the cluster delete, and looks at Grafana and the wallet UI in a browser. You never push, tag remotely, or change AWS or GitHub.
5. Do not change `infra/charts/data-layer/` (D83) or `infra/charts/db-routing/`. Do not upgrade either release. Do not change `infra/loadgen/`: step 7 needs no new Load Generator image.
6. Files keep LF endings and plain ASCII punctuation: straight quotes, no em or en dashes. The one exception is the `·` in notes headings.
7. When you are unsure between two readings, pick none: ask, or record both in the stop report.
8. Timings on kind are not measurements (D59). Time every wait on the monotonic clock (D178). A reset never overlaps a run, a switchover or a check (D118).
9. You have no browser. Any check that needs one names what the user must look at, starts the port-forward for them, and waits for their screenshot.

## 1. Where things stand

From your context pass, HEAD `58e0e68` on 15 Nov 2026:

1. `main`, `p4-s6-a-loadgen`, `p4-s6-b-charts` and `p4-s6-plumbing` are all on origin. `p4-s6-c.md` Section 6 still says the user has to push. Do not edit that report; record the push in the Phase A notes instead.
2. The cluster is up. Every release is `deployed`: `observability` at revision 3, the other five at 1. Every pod has 0 restarts. 13 of 13 scrape targets are `up`. The wallet and Load Generator pods run the pinned digests. `loadgen status` is `idle`.
3. Patroni 4.1.5. `patroni-1` is leader (`running`, timeline 1). `patroni-0` and `patroni-2` are replicas (`streaming`, timeline 1, `lag`, `receive_lag` and `replay_lag` all 0). The leader's `/cluster` entry has no `lag`, `receive_lag` or `replay_lag` field.
4. Five `db-reset-*` Jobs exist. The next reset prunes the oldest; that is expected.
5. Grafana 13.2.4 serves `failover-overview.json` from HEAD unchanged, at `schemaVersion` 39, with `allowUiUpdates: false`. The ConfigMap's hash differs from the file's only because the template's `|-` drops the final newline.
6. Panels 3, 4, 6 and 12 are state timelines with value mappings, `color.mode` `thresholds`, one threshold step `#808080`, `mergeValues: true`, and no `pluginVersion`. Every bar draws grey (item 81).
7. `loadgen-run.sh` has no pre-run gate, does not call `db-reset.sh` or `gate-snapshot.sh`, and names evidence `p4s5`. The switchover fires 120 s after `loadgen start` returns, on the host's clock.
8. `gate-snapshot.sh` covers namespace `data` only, has no kubeconfig handling, prints no context, and names files in local time. Only `bootstrap-local.sh` calls it.
9. `switchover.sh` completes when the candidate is `leader` and the old leader is `streaming` (line 137). It does not check timeline or lag (item 67).
10. `loadgen report` prints its "exit check 1 (rate and lag)" verdict for every run, and per operation the first and last non-ack, the first ack after them, and the longest gap between acks.
11. Tools: Helm 4.2.2, kubectl 1.36.2, kind 0.33.0, kubeconform 0.7.0, shellcheck 0.9.0, jq 1.7, uv 0.12.19, docker 29.1.3, python3 3.12.3. `promtool`, `yq`, `gh` and `actionlint` are missing. 37 Load Generator tests pass.

## 2. Decisions this brief rests on

Earlier entries (Volume 2): D83 (`data-layer` never upgraded), D96 (5 s scrapes), D97 (Grafana provisioning), D118 (a reset never overlaps a run), D133 (the acceptance tests), D137 (zero HAProxy state changes in the steady run), D144 item 7 (private kubeconfig in every script), D146 (`wretr` 0), D161 (T1 checks accounts through A2), D166 (a 500 after COMMIT is reconciled), D176 (install-only bootstrap), D178 (monotonic clock), D179 and D184 (`switchover.sh`), D183 (a 600 s steady run and a 300 s switchover run at 120 s), D187 (N1), D190 and D205 (`db-reset`), D198 (the wallet holds its read freeze during runs; Grafana shows the run), D202 (reads on Q2), D204 (the dashboard row).

New in Chat 24 (15 Nov 2026), chosen by the user. The register entries are written when the step closes.

| ID | Decision |
|---|---|
| D206 | The state timelines (panels 3, 4, 6 and 12) use colour mode `fixed` with `fixedColor: "#808080"` and have no `thresholds` block. Their mappings and `mergeValues: true` stay. Cause, from Grafana 13.2.4's source (`public/app/core/components/TimelineChart/utils.ts`): when `mergeValues` is true and the colour mode is `thresholds`, `prepareTimelineFields` replaces each number field with its threshold labels (`mergeThresholdValues`), and the replacement's `display` returns the threshold colour, so value mappings never run. With one step, every bar is the base step in `#808080`. Rejected: `mergeValues: false`, because the panel then draws a segment per sample and the threshold path stays a trap. Closes item 81 once a browser confirms it |
| D207 | Step 7 rebuilds the cluster from nothing after the colour fix is confirmed on the current cluster, so the acceptance runs start with every release at revision 1 and the fix is installed by a bootstrap. This clears the step 6 caveat that `4ea261f` reached the cluster only through upgrades |
| D208 | `loadgen-run.sh` resets the database before every run, then waits for the pre-run gate, then starts the run: reset, gate, snapshot, start. A run after a crash or a Ctrl-C still starts from the seed. Builds D205 and item 67 |
| D209 | The user checks Grafana and the wallet UI by eye and supplies the screenshots. Claude Code gets no browser in step 7 |

## 3. Scope

**In:** the dashboard fix and its upgrade; `infra/scripts/pre-run-gate.sh`; `gate-snapshot.sh` extended; `loadgen-run.sh` with the reset, the gate, the snapshots, the per-service check and the money check; a smoke run; the rebuild; both D133 runs and the exit checks.

**Out:** any change to `infra/loadgen/` and a new Load Generator image (the report's label waits, Q5); analysis code (OQ32); EKS values; the application repository; any change to `data-layer` or `db-routing`; scraping Traefik.

## 4. Specification

### 4.1 The state-timeline colours (D206)

1. In `infra/charts/observability/files/dashboards/failover-overview.json`, for panels 3, 4, 6 and 12 only:
   - set `fieldConfig.defaults.color` to `{"mode": "fixed", "fixedColor": "#808080"}`;
   - remove `fieldConfig.defaults.thresholds`;
   - change nothing else.
2. Before editing, confirm all four panels have `options.mergeValues: true` (or no key, which Grafana reads as true) and a value mapping, and report each panel's mappings. Panel 6 (`etcd leader`) was not shown in the context pass.
3. Checks:
   - `jq` parses the file;
   - a `jq -S` diff of the whole dashboard against HEAD shows only those two keys, in those four panels;
   - every other panel is identical after `jq -S`.
4. Update panel 4's `description` only if it now says something untrue. It says the green bar moves to another member, which is the behaviour this fix restores, so leave it.

### 4.2 `infra/scripts/gate-snapshot.sh`

1. Adopt the private kubeconfig pattern of the other scripts (D144 item 7) and print the context as the first line. It must still work under `bootstrap-local.sh`.
2. Name the file in UTC: `docs/evidence/<UTC yyyymmdd-HHMMSS>-<label>.txt`.
3. Keep the `data` sections. Add:
   - Patroni `/cluster` JSON, read through the API proxy as `switchover.sh` reads it;
   - HAProxy's per-server status for `patroni_primary` and `patroni_replicas` (name, `status`, `chkdown`, `lastchg`, `wretr`), from the stats CSV as `routing-check.sh` reads it;
   - `wallet`: Deployments with ready count, image digest and restarts; `db-reset-*` Jobs with conditions; the CronJob's `suspend`;
   - `experiment`: `loadgen status`;
   - `helm list -A` with revisions.
4. A failing section prints its error and the script goes on, as `exec_any` does today. The last line prints the path, unchanged, so callers can capture it.
5. `shellcheck` clean.

### 4.3 `infra/scripts/pre-run-gate.sh` (D208, item 67)

A new script. It waits until the database and the routing layer have settled, and refuses to let a run start otherwise.

1. Arguments: `[--timeout SECONDS]` (default 120). Exit 0 on pass, 1 on timeout or a read failure that persists to the timeout, 2 on a usage error. Private kubeconfig and context print, as the other scripts.
2. Every 1 s, on the monotonic clock, it reads Patroni's `/cluster` (API proxy, first member that answers) and HAProxy's stats CSV. One poll passes when all of these hold:
   - exactly three members;
   - exactly one member with `role` `leader` and `state` `running`;
   - the other two have `role` `replica` and `state` `streaming`, and `timeline` equal to the leader's;
   - on both replicas, `lag`, `receive_lag` and `replay_lag` are present and equal 0. A missing field on a replica fails the poll; it is never read as 0. The leader's missing lag fields are expected;
   - in HAProxy, backend `patroni_primary` has exactly one server `UP`, and it is the leader; backend `patroni_replicas` has exactly two servers `UP`, and they are the two replicas. Both backends name their servers after the pods (`haproxy.cfg`), so match the stats CSV's `svname` to the member `name` in `/cluster`.
3. The gate passes after two consecutive passing polls. It prints one line per change in state (members with role, state, timeline and the three lags, and the HAProxy UP sets), with a `+s` offset from its start, then `GATE: PASS after N.N s` or `GATE: FAIL` with the last state and the condition that failed.
4. Read-only. It never restarts, reinitialises or switches anything.
5. Tests against a fake `kubectl`, as you did for `db-reset.sh`:
   - a settled cluster passes on the second poll;
   - a replica on the old timeline waits, then passes when it catches up;
   - a replica with `replay_lag` 1992 waits;
   - a replica with no `lag` field waits;
   - a leader with no lag fields passes;
   - HAProxy still sending writes to the old leader waits;
   - the timeout exits 1 with the failing condition named.
6. `shellcheck` clean, executable bit set.

### 4.4 `infra/scripts/loadgen-run.sh` (D208, D205)

1. Evidence prefix `p4s7` instead of `p4s5`, through one `readonly` near the top.
2. After the existing check that `loadgen-0` is Ready and `idle`, and before the pods-before capture, add in this order:
   1. `db-reset.sh`, output to `${EV}.reset.txt`. Any exit other than 0 is a `die`, and no run starts.
   2. `pre-run-gate.sh`, output to `${EV}.gate.txt`. Any exit other than 0 is a `die`.
   3. `gate-snapshot.sh` with label `p4s7-loadgen-<mode>-pre` (the script adds the UTC stamp). Record the path it prints in `${EV}.txt`.
   4. The database baseline, read on the primary through a Patroni pod as in step 6 exit check 6: the sum of all account balances, the count of accounts, and the counts of transactions and notifications. Write it to `${EV}.db-before.txt`. Take the table and column names from migration 001 in the image or in step 6's evidence; report them.
   5. Each wallet service's request count: from each service's `/metrics/` through the API proxy, `sum(wallet_requests_total)` excluding `route="unmatched"` and `route="/healthz"`, per service. Write it to `${EV}.services-before.txt`.
3. Keep `meta.json` as it is unless `loadgen start --meta-stdin` accepts extra keys without an image change. If it does, add the reset Job name, the gate's pass time and the snapshot path. If you are unsure, leave it and say so.
4. After the copy-out, add: the database counts again (`${EV}.db-after.txt`), the request counts again (`${EV}.services-after.txt`), and `gate-snapshot.sh` with label `p4s7-loadgen-<mode>-post`. None of these runs a reset.
5. New verdicts after the existing ones:
   - **Every service served requests:** each of `account`, `transaction`, `query` and `notification` has a higher count after than before. (Transfers reach Account through T1's check (D161) and Notification through N1 (D187); reads reach Query (D202).)
   - **Money is conserved:** the balance sum and the account count are unchanged.
   - **Rows match acknowledgements:** the transaction count after is at least the number of acknowledged transfers and at most that plus the transfers that may have committed: outcome `server_error` with `http_status` 500, outcome `timeout`, and outcome `conn_error` (D166). Read the outcomes from `acks.jsonl` in the copied run folder. Since the reset ran before the run, the count before is 0; check that too.
   - **Switchover runs only, failures are explained:**
     - every non-ack transfer is a 503, a 500, a `timeout` or a `conn_error`; any other status fails;
     - every non-ack balance read is a 503, a `timeout` or a `conn_error`; any other status fails;
     - every `timeout` and `conn_error`, of either op, was sent inside the outage window. The window is one for both ops: from 10 s before the first transfer 503 to 10 s after the last transfer 503, by `sent_mono_ns`. 10 s is the client's per-phase timeout (D182). The window is anchored on the transfer 503s, not on the non-acks themselves, because a window drawn around the non-acks would contain every one of them by definition;
     - the run has at least one transfer 503. A switchover run with none fails, because the outage was not seen.

     Any `rejected` outcome, in either mode, fails the verdict and is reported for discussion.
   - **Switchover runs only, recovered:** every request scheduled in the last 60 s of the run, by `scheduled_mono_ns` against the run's schedule start, is `ack`. Compute it on the host from `acks.jsonl` and the manifest, as a committed part of the script, so a reader can rerun it (plan 7.8).
   - Record the notification count; do not judge it (N1 may drop, D187).
6. For a switchover run, print one line just before the report: `note: the report's "exit check 1 (rate and lag)" verdict applies to steady runs; ignore it for this run`. Do not change `report.py`.
7. A `die` before the copy-out still skips it, as today. Do not change that in this step; record it.
8. `shellcheck` clean.

## 5. Exit checks

Save every output under `docs/evidence/p4-s7/`. Screenshots from the user go there too, named by check.

### Phase A, on the current cluster

1. **Before.** Start a port-forward to Grafana and give the user the URL of `FYP failover overview`. The user sends a screenshot of panel 4 with its legend: every bar grey, and the legend's one item named as a threshold step rather than `Leader` or `Replica`. That legend label is the signature of the cause in D206.
2. **The upgrade.** First confirm that `helm get values -n monitoring observability` matches `infra/charts/observability/values-local.yaml`. After the user approves, run `helm upgrade observability infra/charts/observability -n monitoring -f infra/charts/observability/values-local.yaml`, to revision 4. The chart's checksum annotation replaces the Grafana pod, which mounts the new ConfigMap at start. Wait for the rollout, check that the dashboard file inside the new pod matches HEAD (allowing for the `|-` newline), then wait one provisioning interval (30 s). Record the time from the upgrade command to the rollout finishing, and confirm that only Grafana restarted.
3. **Colours.** The user confirms, with a screenshot:
   - panels 3 and 12 draw `Up` in green and their legends list `Up`;
   - panel 4 draws the leader green and the replicas blue, with `Leader` and `Replica` in the legend;
   - panel 6 draws its mapping colours.
4. **A manual switchover.** With `loadgen status` `idle` and no `db-reset` Job active, run `switchover.sh`. The gate script does not exist yet, so do not time the catch-up here; exit check 6 does that. The user sends a screenshot of panel 4 over a window that covers the switchover: the green bar moves to the new leader. This is step 7's entry gate (C23-2). If any colour is wrong, stop and report; do not upgrade again without a new instruction.

### Phase B, on the current cluster

5. Static: `shellcheck` on every changed script; the fake-`kubectl` tests of 4.3; `bash -n`.
6. Standalone:
   - `pre-run-gate.sh` passes; `gate-snapshot.sh test` writes a file with every section filled.
   - **Catch-up time (item 67).** With `loadgen status` `idle` and no `db-reset` Job active, run `switchover.sh`, then `pre-run-gate.sh` straight after it returns. Record the time from `switchover.sh` returning to `GATE: PASS`, which member lagged or sat on the old timeline, and for how long. This is item 67's answer, from the real script with no load.
   - **Clocks.** Check whether the host's monotonic clock and `loadgen-0`'s are the same clock: read `time.monotonic_ns()` on the host and in the pod (`kubectl exec`) back to back, three times, and report the differences. Exit check 12 depends on the answer.
7. **Smoke run:** `loadgen-run.sh steady 60`. It is not an acceptance run. Check that the reset ran first and succeeded, the gate passed, both snapshots exist, and every new verdict ran and passed. Copy the run folder out as usual.

### Phase C, on a cluster rebuilt from nothing

8. **Rebuild.** After the user has backed up `docs/evidence/` to Windows and approved, delete the cluster and run `bootstrap-local.sh`. It exits 0, every release `deployed` at revision 1, 13 of 13 targets `up`. Record the time.
9. **Colours after bootstrap.** The user confirms with a screenshot that panels 3, 4, 6 and 12 draw their mapping colours on the fresh install.
10. **Steady run, D133 test 1:** `loadgen-run.sh steady 600`.
    - The reset ran first and succeeded; the gate passed.
    - 50 TPS at 70/30, every request acknowledged, send lag in line with steps 5 and 6.
    - `routing-check.sh steady` gives `RESULT: PASS`: no HAProxy state change and `wretr` unchanged on every server (D137, D146).
    - Every service served requests; money is conserved; rows match acknowledgements.
    - The services' pods did not restart.
11. **Switchover run, D133 test 2:** `loadgen-run.sh switchover 300`.
    - The reset before it is the reset between the two runs. It succeeded, and the gate passed.
    - `switchover.sh` completed. Transfers show a gap, then acknowledgements resume on the new primary.
    - The "failures are explained" verdict passes: every failure is an allowed status, every timeout and connection error falls inside the outage window, and the rows bound accounts for the transfers that may have committed.
    - The "recovered" verdict passes: every request scheduled in the last 60 s is acknowledged.
    - Every service served requests; money is conserved; rows match acknowledgements.
    - The services' pods did not restart.
12. **Read-path contrast:** from the switchover run's report, give for `balance_read` and for `transfer` side by side: the count of non-acks, their error codes, first and last non-ack `t_s`, and the longest gap between acks. Reads now go to Q2 on a replica (D202), so they should fail far less than transfers. This is recorded, not judged. Also give the switchover's issue time on the report's `t_s` scale, since the 120 s is timed on the host. If exit check 6 showed the two monotonic clocks are the same, convert directly. If not, say so, and give the offset `loadgen-run.sh` prints instead.
13. **Settled after the switchover:** `pre-run-gate.sh` passes after the run, with every member on the new timeline and lag 0. Record how long the gate itself took, and the time since `switchover.sh` returned labelled as an upper bound only: the gate cannot run under load, so that figure mostly measures the rest of the run. Item 67's catch-up time comes from exit check 6, the manual switchover with no load.
14. **Grafana:** during the switchover run, the user screenshots the dashboard over the run window: panel 4 shows the leader change in green; the `Services during a run` row shows the dip in successes and the recovery after it, and the failure panels' steps. One screenshot of the steady run's window as well.
15. **Wallet UI (D198):** the user confirms, with screenshots, that the wallet UI holds its read freeze during each run and shows balances before and after.
16. **Idempotence:** a second `bootstrap-local.sh` changes nothing (same pod UIDs, restarts and Helm revisions).

## 6. Phases and stops

### Phase A: the colour gate

1. Commit this brief and the context pass, and start the P4-S7 notes. Record in them that `main` and every `p4-s6*` tag are on origin, which `p4-s6-c.md` Section 6 does not show.
2. 4.1, one commit. Static checks.
3. Exit checks 1 to 4, waiting for the user at each screenshot and before the upgrade.

**Stop 1:** report `docs/checkpoints/p4-s7-a.md`, with the diff of the four panels, the time from the upgrade command to the end of the rollout, which pods restarted, and the user's screenshots by path. Tag `p4-s7-a-colours`.

### Phase B: the scripts

1. 4.2, 4.3 and 4.4, one commit per item, each with its static checks.
2. Exit checks 5 to 7.

**Stop 2:** report `docs/checkpoints/p4-s7-b.md`, with:
- the gate's conditions as built and its test results;
- `loadgen-run.sh`'s new step order with line ranges;
- the table and column names used for the money check;
- whether `meta.json` took the extra keys;
- the smoke run's verdicts.

Tag `p4-s7-b-scripts`. The user then pushes, backs up `docs/evidence/` to Windows and approves the cluster delete.

### Phase C: rebuild and acceptance

1. Exit checks 8 to 16, in order. Stop at the first failure, report it with its evidence, and wait.

**Stop 3:** report `docs/checkpoints/p4-s7-c.md` with every check, its evidence path and its verdict. Tag `p4-s7-acceptance` once the user confirms. Remind the user to rerun the dev-loop credentials snippet, because the cluster was rebuilt.

## 7. Common mistakes

1. **Deleting the `color` block instead of setting it.** The state timeline's default colour mode is `continuous-GrYlRd`. Its legend then disappears and unmapped values take a gradient colour.
2. **Removing `mergeValues` to dodge the threshold path.** Grafana reads a missing key as `true`.
3. **Saving the dashboard from Grafana's editor.** It is provisioned with `allowUiUpdates: false`. Every change goes through the file and an `observability` upgrade.
4. **Proving a dashboard with `jq`.** A valid file is not a working panel (risk 14). Only the user's screenshot closes a dashboard check.
5. **Looking at Grafana before the new pod has provisioned the dashboard.** The upgrade replaces the pod; Grafana provisions at start and rereads every 30 s. Check the file in the pod first.
6. **Comparing the ConfigMap's hash with the file's.** The `|-` in the template drops the final newline.
7. **Reading a missing lag field as 0.** It is missing on the leader by design. On a replica it means the gate has no answer yet.
8. **Running the gate under load.** Lag is never 0 with 50 TPS of writes. The gate runs only before a run starts.
9. **Resetting after the run instead of before it.** A run after a crash would then start dirty (D208).
10. **Running `switchover.sh` while a reset or a run is in progress** (D118).
11. **Reading the report's "exit check 1" verdict on the switchover run as a failure.** It applies to steady runs.
12. **Changing `infra/loadgen/`.** Any change there rebuilds the image (D181).
13. **Editing `data-layer` or `db-routing`, or upgrading either release.**
14. **Committing with `git add -A`.**

## 8. Brief corrections

### 15 Nov 2026, after your conflict list

1. Exit check 2: the upgrade replaces the Grafana pod (checksum annotation), so time the upgrade command to the end of the rollout instead of a ConfigMap delay. The upgrade command is given in full, after a check that `helm get values` for the release matches `values-local.yaml`. Mistake 5 and Stop 1 changed to match.
2. 4.3 item 2: HAProxy servers are named after the pods; match `svname` to the `/cluster` member name. `name_ips` does not apply.
3. 4.4 items 2.3 and 4: the snapshot labels carry no stamp; `gate-snapshot.sh` adds it.
4. Exit check 4 no longer times the catch-up, because `pre-run-gate.sh` is built in Phase B. Exit check 6 gains a second manual switchover with no load, timed by the real gate script; that is item 67's answer. Exit check 13's time since `switchover.sh` returned is an upper bound only.
5. 4.4 item 5, rows bound: the upper bound adds every transfer that may have committed: `http_status` 500, outcome `timeout`, outcome `conn_error`.
6. 4.4 item 5, failures explained: allowed statuses per op are listed. Every `timeout` and `conn_error` of either op must be sent inside one outage window, from 10 s before the first transfer 503 to 10 s after the last, by `sent_mono_ns`. It is one window for both ops and is anchored on the transfer 503s, because a window drawn around each op's own non-acks would contain them all by definition. A switchover run with no transfer 503 fails. Any `rejected` outcome, in either mode, fails and is reported.
7. 4.4 item 5 and exit check 11, recovered: a committed verdict in `loadgen-run.sh` for switchover runs, computed on the host from the copied `acks.jsonl` and `manifest.json`. A row is in the last 60 s when `scheduled_mono_ns - schedule_start_mono_ns >= (seconds - 60) * 1e9`, with `seconds` from the manifest's workload. It passes when every such row, of both ops, is `ack`.
8. Exit check 6 also compares the host's and `loadgen-0`'s monotonic clocks, and exit check 12 uses the answer to put the switchover's issue time on the report's `t_s` scale.
9. Confirmed by your check, no change: all four panels have `mergeValues: true` and one value mapping (panel 6 maps 1 to `etcd leader` purple, 0 to `Follower` blue); `meta.json` takes the reset, gate and snapshot results; the money check uses `sum(balance)` from `accounts`, to be confirmed from the image in Phase B.

### 15 Nov 2026, after Stop 1

10. 4.4 item 5, requests never sent (outcome `timeout` with `sent_mono_ns` null, for example a pool timeout): place them in the outage window by `scheduled_mono_ns`, as `report.py`'s `transitions()` orders them. Leave them out of the rows upper bound, because a request that never left the Load Generator cannot have committed. Report their count separately in the verdict output; any at all is worth a line in the stop report (item 65).
11. Exit check 3 needs panel 12's legend as well as its bars. Phase A was run on a cluster rebuilt at `c62e3b1` because the 14 Nov cluster was gone; Phase B runs on that cluster at `observability` revision 2, and Phase C's rebuild is unchanged.
