# P5-S3 Stop 1: Phase A, code and sandbox

Date: 23 Nov 2026. Brief `docs/briefs/CC_Brief_P5_S3_Tuning.md` with Section 10
corrections 1 to 15. Phase A ran without the user present (correction 15).
No AWS call, no push, no tag. `CLAUDE.md` untracked and untouched.

Evidence: `docs/evidence/p5-s3/` (git-ignored). Sandbox times are kind
timings, not measurements (D59).

## 1. Commits

| Commit | Section |
|---|---|
| `cca5ebe` | brief and notes start |
| `2e6726b` | 4.1 `eks-up.sh` OQ61, test `tests/eks-up/` |
| `f89f0e7` | 4.2 `patroni-config.sh` |
| `48930a8` | 4.3 Chaos Mesh values, namespace, `chaos-mesh-install.sh`, `.gitignore` |
| `4ec1ae5` | 4.4 `freeze-kill.sh`, test `tests/freeze-kill/` |
| `2c99081` | 4.5 with 4.6: crash mode, `lib/issue_time.py`, `lib/fault_timing.py`, tests `issue-time`, `fault-timing`, `step7-verdicts` |
| `9a99f2f` | fix: `freeze-kill.sh --result` needs only the node |
| `9bd2cf8` | 4.7 `STABLE`, `candidate-summary.sh` |
| `2ef07a4` | 4.8 `FYP_EV_STEP`, `eks-run.sh`, `bootstrap-eks.sh`, `node-clock-check.sh` |
| this commit | notes and this report |

## 2. Exit check 1, static (`a-c1-static.txt`, `a-c1-step7-verdicts.txt`)

- shellcheck 0.9.0 `-x`: clean, 16 scripts. `bash -n`: clean. `py_compile` of
  both modules: clean.
- ASCII and LF: the only non-ASCII characters in new or changed files are the
  middle dot of the notes headings (and the brief's two lines that quote that rule).
- Tests, all PASS:
  - `tests/eks-up/run.sh` (4.1 item 3): both fields set; `releaseVersion`
    missing prints `releaseVersion=-`; a trailing field absent prints
    `amiType=-`; no empty value.
  - `tests/freeze-kill/run.sh` (4.4 item 6): 14 laptop-side cases with a fake
    kubectl (exec target `-n chaos-mesh exec <daemon> -c chaos-daemon -- sh -c`,
    daemon found by label and `spec.nodeName`; refusals for a non-leader
    `--run`, delay 50, delay 2.5, a non-Patroni target, a bad label, `--drill`
    on the leader, an EKS server without `FYP_TARGET=eks`, `FYP_TARGET=eks` on a
    kind server: none execs); 9 in-container cases under dash against a fake
    `/proc` and cgroup tree with a real `sleep` as PID 1 (check PASS and two
    FAILs; detached issuer confirmed, kill 1003 ms after the confirmed stamp,
    every key present, `exit_code=` last; unconfirmed: `freeze_confirmed=no`,
    exit_code 4, still killed, `cgroup.freeze` still 1; `--kill-frozen`
    refusals and kill); grep: the only `cgroup.freeze` write is
    `freeze-kill.sh:301 echo 1 > "$DIR/cgroup.freeze"`.
  - `tests/issue-time/run.sh` (4.5 item 4, correction 1): daec `issue_t_s`
    120.497 s, +0.000 ms; 0e96: the module's output is byte-identical to the
    saved `issue-time.txt` (10 lines; 129.266, 132.005, 126.075 s, cluster minus
    host 3190.5 ms).
  - `tests/step7-verdicts/run.sh` (4.5 item 7, correction 2): the four step 2
    runs (81a3, daec, d50b, 0e96) reproduce every recorded step 7 line exactly
    (name, PASS/FAIL, detail); the four P4-S7 runs by name and verdict, with one
    known difference printed (4d95 "services served requests": FAIL now, PASS
    then; its service files predate the ready column, P5-S2 4.8 item 6). STABLE
    on the same runs: PASS for all four steady runs, FAIL for all four
    switchovers (the leader changed). With no evidence: `SKIP: evidence not
    present`, exit 0.
  - `tests/fault-timing/run.sh` (4.6 item 9, correction 8): (a) an ack sent
    between `freeze_before` and `freeze_confirmed` is not selected; (b) a request
    sent before the freeze and acked after it is not selected; envelope 22.500 s,
    MTTR 20.400 s, disruption window 23.450 s, cross-check -0.600 s, estimate
    22.1 to 23.1 s, gaps 30.050 and 0.050 s; (c) no new-leader ack:
    `ENVELOPE: NONE`, no crash; promotion after the done time and an
    unconfirmed freeze: `ENVELOPE: INVALID`.
- Existing suites rerun after 4.8: `tests/aws-lab` (11 scenarios, 7 eks_apply
  cases), `tests/secret-scripts`, `tests/pre-run-gate` (10): all pass.

## 3. Exit check 2, sandbox

Docker rule (`a-c2-docker-rule.txt`), start, before create, before delete and
end: Docker Desktop proxy PID 1851 (started 08:32:27 +08), `docker-desktop |
Docker Desktop`, `kind get clusters` `fyp` (plus `p5s3-sandbox` before the
delete), kind-fyp server `https://127.0.0.1:37191`, `~/.kube/config` md5
`a04a1bea...` unchanged throughout. Sandbox as V.0: one control plane and three
workers on `kindest/node:v1.36.4@sha256:099e0493...`, zones `sb-1a/1b/1c`,
`fyp.io/role=db`, its own kubeconfig in the session scratchpad. `data-layer`
(`create-secrets.sh` then `helm install` as F.1), namespace `experiment` with
`kubectl create ns` (correction 3), Chaos Mesh. Deleted at the end; no `p5s3`
container left; `fyp` not touched.

| # | Check | Result | Evidence |
|---|---|---|---|
| 2.1 | `chaos-mesh-install.sh`, `values-local.yaml` | sha256 matched, `RENDER: OK`, `WEBHOOK: OK`, `DIGESTS: MATCH`; a further run installs nothing (`Release chaos-mesh already deployed; skipping`), revision 1, still `WEBHOOK: OK`. **Run 1 stopped at the 300 s rollout timeout** (section 6 item 1); runs 2 and 3 pass | `a-c2-1-chaos-mesh-run1..3.txt`, `chaos-mesh-kind-*.txt` |
| 2.1 neg | the same with the controller scaled to 0 | 3 attempts refused: `failed calling webhook "mpodchaos.kb.io"`; exit 1. So `WEBHOOK: OK` proves the path | `a-c2-1-chaos-mesh-negative.txt` |
| 2.2 | `--render-only eks` | controller 1 replica, nodeSelector `{fyp.io/role: instruments}`, the one instruments toleration, no affinity; daemon nodeSelector `{fyp.io/role: db}`, no toleration; `RENDER: OK` | `a-c2-2-render-eks.txt` |
| 2.3 | `patroni-config.sh C3`, then `C0` | both PASS on the first poll (+0.9 s): REST `/config` on 3 members, etcd config key, lease `granted with TTL(20s)` then `TTL(30s)` (new lease IDs); `maximum_lag_on_failover: default (1048576)`; run check printed `no load generator: treated as idle` | `patroni-config-C3-*.txt`, `patroni-config-C0-*.txt` |
| 2.4 | `--check` on replica `patroni-0` | `CHECK: PASS`: cgroup2fs, one PID 1 (comm patroni, parent containerd-shim), daemon in the host cgroup namespace, `frozen 0`, no `frozen 1` on the node, `date_ns` 19 digits, setsid, nohup, fractional sleep, writable /tmp; kind layout `kubelet.slice/...`, systemd driver | `a-c2-4-check.txt` |
| 2.5 | `--run patroni-2 --delay 30` at C3 | detached issuer completed, `exit_code=0`; confirmation gap 3.5 ms; `patroni-0` promoted 01:05:37.578778Z (history), kill 01:05:45.277Z, so the promotion came 7.7 s before the kill; restartCount 0 to 1 (exit 137); `pg_rewind` (diverged at 0/5051C10 on TL1), `a secondary, and following a leader` 01:05:50.047; `--check` afterwards: `node_frozen_cgroups=none` | `a-c2-5-run.txt` |
| 2.5+ | `candidate-summary.sh C3` on the sandbox, with that run as a fault file (tag `p5s3sandbox`) | `SPURIOUS: 0` (the change explained 23.845 s after the freeze); with no fault file in scope the same change is `UNEXPLAINED`, `SPURIOUS: 1`, exit 1 | `a-c2-5-candidate-summary.txt` |
| 2.6 | `--drill patroni-1` (correction 6, replaces the manual freeze) | froze (gap 3.5 ms), killed 5.0 s later, container back and streaming after 17.3 s, restartCount 0 to 1 (expected), check after: `CHECK: PASS`; `DRILL: PASS`, 18.7 s end to end. `--kill-frozen` on that unfrozen replica: `REFUSED (the container is not frozen; nothing done)` | `a-c2-6-drill.txt` |

Kind wall clock: in 2.5 the kill came 31.54 s after the confirmed stamp on the
node's wall clock, for a 30 s sleep (monotonic). Promotion was 1.8 s later
than V.1 would predict. Both fit a WSL wall step of about +1.5 s during the
case (memory note "WSL clock drift"). Kind timing, not judged.

## 4. Exit check 3, scope (`a-c3-scope.txt`)

`git diff --stat af10f4b` before this commit: 27 files. All are named in
Section 4 or in a correction (`lib/issue_time.py`, `tests/issue-time/`,
`tests/step7-verdicts/`, `lib/aws-lab.sh`, `node-clock-check.sh`), plus the
brief, the notes, `.gitignore` and `docs/checkpoints/p5-s3-context.md`
(correction 5). Two test folders are not named as paths:
`tests/eks-up/` (4.1 item 3, "test the awk line offline against a saved JSON")
and `tests/freeze-kill/` (4.4 item 6, "a fake kubectl"). This report adds
`docs/checkpoints/p5-s3-a.md`.

## 5. The detached process, and how it was shown to survive the exec

- `freeze-kill.sh --run` makes one `kubectl exec` into the daemon:
  `sh -c "$IN" fyp-fk "$IN" start <cid> <delay> <label> <pod> <node> <daemon> run`.
  The script is its own first argument, so nothing is copied into the pod.
- `start` runs the `--check` assertions and refuses on any failure, or if
  `/tmp/fyp-fk-<label>.out` exists. It then runs
  `setsid nohup sh -c "$self" fyp-fk-issuer "$self" detached ... </dev/null >/tmp/fyp-fk-<label>.out 2>&1 &`,
  prints `START: OK` and exits.
- The child's stdin, stdout and stderr are all redirected, so the exec's
  streams close at once. `setsid` gives the child its own session, so nothing
  of the exec's session reaches it.
- chaos-daemon runs with `hostPID`, so the child is a host process, reparented
  when the exec's shell exits.
- Shown in 2.5:
  - the start exec returned at 01:05:13.741Z (host), 3.5 ms after the freeze
    stamp on the node;
  - afterwards no `kubectl` process remained on the laptop (the one `pgrep`
    match was my own shell, whose text contains the pattern);
  - the cluster was watched only with plain `/cluster` GETs;
  - the issuer went on for 31.5 s without its parent: kill, `pid_gone`, then
    `exit_code=0`;
  - a separate exec read this at 01:06:18 (`--result`).
- The drill ran the same path again: `--result` polled every 2 s from new
  execs.

## 6. Questions and proposals (correction 15: recorded, the safer reading taken)

1. **Chaos Mesh rollout timeout.** Section 4.3 item 5 says 300 s. In the
   sandbox:
   - one worker's daemon image pull took 5 min 10 s (35 s on the others);
   - the controller, on the same node, waited behind it;
   - run 1 failed at 300 s.

   On EKS a failed rollout stops `bootstrap-eks.sh` (a rerun would install
   nothing and wait again). **Proposal:** 600 s for both rollout waits. Kept
   at 300 s as written.
2. **Section 10 repeats corrections 12 to 14**, and has an extra "12." variant.
   I saved them as given and read them as one instruction. One reading to
   confirm:
   - `lib/aws-lab.sh` sets `EV_DIR_NAME=p5-s3` and `EV_TAG=p5s3`, not
     exported;
   - `eks-run.sh` and `bootstrap-eks.sh` export them;
   - so the `${EV_DIR_NAME:-p5-s2}` default in `bootstrap-eks.sh` applies only
     if someone edits that out. Correction 4 says bootstrap sets `p5-s3`, so
     this matches.
   - `node-clock-check.sh` run on its own still writes to `p5-s2/`.
3. **Commit grouping.**
   - The `loadgen-run.sh` comments at `:49` and `:88` (`eks-run.sh sets p5s3`)
     went into the 4.5 commit, not the 4.8 commit that changes `eks-run.sh`.
   - The `--result` fix is its own commit.
   - 4.7 was committed separately by committing an intermediate
     `loadgen-run.sh` without the `STABLE` block, then restoring it.
4. **A freeze that never confirms** kills at `max(delay, 2 s)` after the first
   stamp, because the 2 s confirmation poll runs first. The real delays are 30
   and 40 s, so this does not matter.
5. **`/cluster` shows a frozen leader as `leader, running`** until its key
   expires: the member's DCS entry outlives it.
   - `--drill` therefore waits for restartCount + 1, the pod Ready and state
     `streaming`.
   - The crash verdict "old member back" requires the member's timeline to
     equal the leader's and to be above the timeline at the freeze. A stale
     entry cannot meet that.
6. **"Failover happened"** compares two different clocks: the promotion time
   (`patronictl history`, the new leader's node clock) and the kill stamp (the
   old leader's node clock). On EKS both are chrony-synced (error bound under
   1 us in step 2). The expected margin is about 8 s at C3 and 8 s at C0.
7. **The envelope is printed, not judged.** `ENVELOPE: INVALID` or `NONE` does
   not change the exit code. 4.6 item 4 says print; exit check 7 says printed
   and not judged on kind. For EKS it may be worth judging it. **Proposal:**
   leave as is unless you want it judged.
8. **Session time.** `bootstrap-eks.sh` gains the Chaos Mesh install (sandbox:
   about 4.5 s for helm plus the pulls) and the drill. The drill is 18.7 s on
   kind; on EKS about 10 to 15 execs of about 2.9 s each, so roughly 1 min.
   Both fit the brief's "7 min bootstrap with Chaos Mesh" only if the image
   pulls are quick. Step 2's bootstrap was 6.4 min without them.

## 7. Correction 7: "transfer rows match acknowledgements" and per-row identity

- **The weakness.** The verdict compares counts: `acked <= transfer rows <=
  acked + maybe`. One lost acknowledged write and one committed write that was
  never acknowledged (a timeout or a 500 that did commit) cancel out, and the
  count still passes. Phase 7's partition fault loses acknowledged writes by
  design (V.2: 85 and 100 per case). So the data-loss metric needs a per-row
  identity.
- **What the schema has** (read-only `psql \d` on `fyp`, database `wallet`,
  `a-corr7-wallet-schema.txt`):
  - tables `accounts`, `notifications`, `schema_migrations`, `transactions`;
  - no column named for a request id, an idempotency key or a client (an
    `information_schema` search for `%request%`, `%idempot%`, `%key%` and
    `%client%` found none);
  - `transactions` columns: `id uuid not null` (no default), `kind`,
    `from_account_id`, `to_account_id`, `amount`, `currency`, `reference text`
    (up to 140 chars), `from_balance_after`, `to_balance_after`, `created_at`.
- **But `transactions.id` is the client's request id.** The load generator
  sends its `request_id` as the transfer body's `"id"`
  (`infra/loadgen/loadgen/run.py:179-182`, D117).
- **Checked read-only on `fyp`.** Its database still holds run daec (21 Nov):
  - 10,413 transfer rows;
  - 10,413 acked request_ids in daec's `acks.jsonl`;
  - acked and present 10,413, acked but missing 0, present but never acked 0.

  So a per-row check needs no schema change.
- **Proposal, for phase 7 or earlier, nothing changed now:** compare the set
  of acknowledged `request_id`s with `SELECT id FROM transactions WHERE kind =
  'transfer'`.
  - On EKS, a 10-minute run has about 21,000 ids (about 780 KB). That is too
    much for one exec over the link.
  - So compare a count and an md5 of the sorted ids, computed in the database,
    with the same from `acks.jsonl`.
  - Fetch the ids in chunks only when the two differ.

## 8. Chaos Mesh chart defaults kept, and why

| Default | Considered | Kept because |
|---|---|---|
| `controllerManager.leaderElection.enabled: true` | off, with one replica | harmless with one replica (it only holds the Lease); off is a less-used path in the chart |
| `webhook.FailurePolicy: Fail`, `timeoutSeconds: 5` | `Ignore` | `Fail` is what makes the webhook check meaningful (shown by the negative case); `Ignore` would let a PodChaos skip validation |
| `clusterScoped: true`, `enableFilterNamespace: false` | limiting experiments to annotated namespaces | step 3's fault does not use the controller at all; the filter would need an annotation on namespace `data` (a manifest change outside Section 4); phase 7's NetworkChaos needs `data` |
| `enableProfiling: true` (pprof 10081) | off | headless ClusterIP Service only, not reachable from outside the cluster |
| `chaosDaemon` privileged, `hostPID: true`, `/sys` at `/host-sys` | none | `freeze-kill.sh` depends on all three |
| `controllerManager.resources` requests 25m / 256Mi, no limits | none | fits `instruments` (I.3: 525m, 896Mi with one replica) |
| `chaosDaemon.resources: {}` | requests on `db` nodes | it is idle except during an exec; the `db` memory budget is unchanged |
| `chaosDaemon.mtls.enabled`, `chaosdSecurityMode: true`, `timezone: UTC` | none | defaults are the safer settings |
| dashboard ServiceAccount, ClusterRoles and bindings rendered with `dashboard.create: false` | removing them | no values key does; they grant nothing to a running pod |
| controller env `POD_FAILURE_PAUSE_IMAGE=gcr.io/google-containers/pause:latest` | pinning | not an image field; used only by `pod-failure`, which nothing here runs |

## 9. The five confirmations of Section 8

Given before Phase A (conflict list). Rechecked in Phase A where marked.

1. **The scenario is only a label.** `scenario` is stored in the manifest
   (`run.py:283`) and printed in the report header (`report.py:172, 216`).
   Nothing in `loadgen` branches on it. Script side: the "exit check 1
   applies to steady runs" note now covers `crash` too (correction 9).
2. **No code assumes a 3 s outage.**
   - `report.py:21` `WINDOW_NS` (10 s) only groups steady lag.
   - The 503 window is found from the data, with the 10 s client-timeout
     margin (`WINDOW_MARGIN_NS`, D182).
   - `longest_ack_gap` is computed, never limited.
   - Other constants: `LAST_S = 60`, `END_MARGIN_S = 120`.
   - Crash runs use the same window, and the brief asks for the window found
     to be reported.
3. **`chaos-daemon`.**
   - Pod label `app.kubernetes.io/component=chaos-daemon`, container
     `chaos-daemon`, image `ghcr.io/chaos-mesh/chaos-daemon:v2.8.8@sha256:adbc...4443`.
   - Rechecked in the render check and on real pods; `DIGESTS: MATCH`.
   - Tools, shown by `--check` in the sandbox: `/usr/bin/setsid`,
     `/usr/bin/nohup`, `/usr/bin/sleep` (fractional), `date +%s%N` 19 digits,
     writable `/tmp`, `stat`, `grep -r --include`, `sed`.
   - The controller's container is `chaos-mesh`.
4. **Values keys and the empty PodChaos.**
   - `controllerManager.image.tag` and `chaosDaemon.image.tag`, with registry
     `images.registry: ghcr.io`.
   - The PodChaos: `action: pod-kill`, `mode: one`,
     `selector.namespaces: [experiment]`,
     `selector.labelSelectors: {fyp.io/none: none}`.
   - Accepted in the sandbox and deleted; the script refuses if any pod
     carries that label.
5. **Field values and the history format.**
   - `op` is `transfer` or `balance_read`; `outcome` is `ack`, `rejected`,
     `server_error`, `timeout` or `conn_error`; rows carry `request_id`,
     `sent_mono_ns` and `done_mono_ns`.
   - Rechecked: `patronictl history -f json` on Patroni 4.1.5 gives
     `[{"TL": 1, "LSN": 84220944, "Reason": "no recovery target specified", "Timestamp": "2026-11-23T01:05:37.578778+00:00", "New Leader": "patroni-0"}]`:
     ISO 8601, microseconds, `+00:00`.
   - Patroni log lines start `2026-11-23 01:05:50,047 INFO:` (UTC,
     milliseconds).
   - `loadgen-run.sh`'s promotion and rejoin parser, run on that history and
     log, gave promotion `patroni-0` at `...37.578778`, new timeline 2,
     reclaimed no, and rejoin `...50.047`.

## 10. Next

Phase B (exit checks 4 to 9 on `fyp`) waits for your approval of each run.
It starts with the Docker rule and a read-only
`kubectl --context kind-fyp get pods -A` (correction 10). Then, for each run:
`chaos-mesh-install.sh`, `freeze-kill.sh --check` and `--drill` on `fyp`;
`EV_TAG=p5s3kind loadgen-run.sh steady 60`; `switchover 300`;
`patroni-config.sh C3` and `crash 300`; `candidate-summary.sh C3 <from>`;
`patroni-config.sh C0`.
