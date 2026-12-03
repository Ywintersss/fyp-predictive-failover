# EKS session 9, unattended log (3 Dec 2026; brief P7 corrections 39 to 43)

- **E: 06:35Z** (14:35 MYT). From the user's "about 3.75 hours remaining for learner lab", read at 02:50:43Z as 3 h 45 min from then (06:35:43Z), rounded down to the minute. WSL clock 1.3 to 2.3 s behind S3's Date header (02:46:53Z to 02:50:45Z).
- **Hard stop (E − 20, 40.1): 06:15Z.**
- **Safe-state deadline (E − 5, 40.1): 06:30Z.**
- **R starting value (40.2): 17.1 min.**

Times are UTC / MYT (UTC+8). Correction 14 applies as amended by 34 and 41.

- 02:38:17Z — eks-up.sh started (pid 85882; process start time). Started before PART A DONE and before ROUTE CHECK, not observed being started.
- 02:44Z — Part A: PART A DONE a11f2c7 (A.5 9c0897a; corrections 39 to 43 text df96e85; correction 39 code a11f2c7). Docker start check 02:44:01Z to 02:44:08Z: bracket form pid 1821 docker-desktop-user-distro; docker-desktop | Docker Desktop; kind clusters fyp; kind-fyp server https://127.0.0.1:37191.
- 02:45:25Z — Part B route: two 2 MB range reads of the session 5 to 8 NOAA object (`noaa-goes16`, S3 us-east-1): read 1 206, 208,373 B before the 60 s timeout = **3 KB/s (under the 100 KB/s floor)**; read 2 206, 2,097,152 B in 5.00 s = **409 KB/s**.
- 02:46:43Z — Part B cluster list (D347 form; lab_guard: account 548075865520, profile fyp-lab, region us-east-1): `"clusters": ["fyp"]`, exit 0. Stop condition met; reported to the user, LIST CLEAR **not** printed. eks-up.sh (pid 85882) had been running 8.5 min, so `fyp` is taken to be the cluster it is building.
- 02:50Z — User: "monitor the infra and see whether eks up is done running, once done then EKS READY. There is about 3.75 hours remaining for learner lab". Read as: go on with the `fyp` that eks-up.sh is building (no explicit ruling on the cluster list or the route reads), E as above, and readiness detected by Claude Code (34.2, as `EKS READY: NOT SEEN`). The 45 min limit runs to 03:35Z.
- 02:50:55Z — Part B route, a second pair of reads (as recommended at 02:46Z; information): 206, 2,097,152 B in 7.15 s and 6.90 s = **287 and 297 KB/s** (floor 100). Both over the floor; slower than session 8 (816 to 865).
- 02:51:20Z — User: "EKS READY: NOT SEEN". Accepts CORR38 DONE 68ddec1 and STOP D INTERIM 4 bc9279c (decisions 18 to 22). Away from now on: session 9 runs unattended under its prompt; after Part D step 3, corrections 44 (Stop D final report) and 45 (results pack) follow, their text committed first. Readiness detected by Claude Code under 34.2; the 45 min limit runs from this message.
- 02:57:18Z — cold-start.txt: eks-up.sh Ready line (apply-to-Ready 972.9 s wall, 903.0 s monotonic; plan-to-Ready 1021.9 s wall, 947.0 s monotonic). eks-up.sh's last lines and exit code not seen.
- 02:58:15Z — 34.2 readiness form 2: `pgrep -af '[e]ks-up\.sh'` exit 1: eks-up.sh has exited (the bounded watch saw it go by 02:58:04Z).
- 02:58:30Z — 34.2 readiness form 3 (lab_guard; account 548075865520, profile fyp-lab, region us-east-1): cluster fyp ACTIVE; node groups db-a, db-b, db-c, instruments, workload all ACTIVE.
- 02:58:32Z — 34.2 readiness form 4 (`kubectl --kubeconfig ~/.kube/fyp-eks --context fyp-eks get nodes -o wide`): 5 nodes Ready, age 2m31s to 2m52s, v1.36.5-eks-9adbfea, kernel 6.18.62-127.179.amzn2023.aarch64. **EKS READY (self-detected, exit code not seen) at 02:58:32Z.** Part C starts.
- 02:59:04Z / 10:59 MYT — Item 10.1 AMI gate **PASS**: releaseVersion 1.36.5-20261119 on db-a, db-b, db-c, instruments and workload (lab_guard form). Kernel 6.18.62-127.179.amzn2023.aarch64 on all 5 nodes (`nodes-wide-20261203T025858Z.txt`). Zones: ip-10-40-26-250 us-east-1b (db), ip-10-40-47-22 us-east-1c (db), ip-10-40-12-1 us-east-1a (db), ip-10-40-11-213 us-east-1a (workload), ip-10-40-7-30 us-east-1a (instruments). EKS GET `/openapi/v3/api/v1`: 1,591,581 B in 3.8 s (≈405 KB/s; session 8 421, session 7 255).
- 02:59Z / 10:59 MYT — Item 10.2 `bootstrap-eks.sh` started (bare, background, as sessions 7 and 8). Budget 25 min (7.3): tell at 03:24Z, again at 03:34Z.
- 03:07:45Z / 11:07 MYT — Item 10.2 `bootstrap-eks.sh`: **exit 0 in 506.4 s wall (458.6 s monotonic)**, 02:59:12Z to 03:07:38Z, inside the 25 min budget (`bootstrap-20261203T025912Z.txt`). RELEASES: all 7 deployed. CHECK-EKS-VALUES PASS. Patroni: **patroni-1 leader**, patroni-0 and patroni-2 streaming (TL 1). freeze-kill `--check` and DRILL PASS on **patroni-0** (a replica), so patroni-0's restartCount 0 -> 1 comes from the drill. Bootstrap link probe: GET 208.1 KB/s, exec 1 stream 12.1 KB/s, 4 streams 40.6 KB/s; RECOMMEND COPY_WORKERS=4, COPY_EXEC_SPDY=0 (information; 7.7 keeps COPY_WORKERS at 6). No rerun.
- 03:07:56Z — **WSL clock drift (information):** the bootstrap's wall clock ran 47.8 s (10.4%) ahead of its monotonic clock, and the wall clock is now 4.2 to 5.0 s behind S3's Date header (1.3 to 2.3 s at 02:50Z). Clocksource tsc. This is the TimeSync stepping seen on 15, 21 and 27 Nov. Host timings (W, gate, C) are operational; run measurements are on node clocks (NODE-CLOCK). Clock checks for the hard stop allow 10 s for it.
- 03:10:24Z / 11:10 MYT — Item 10.3 **PASS**:
  - node-clock-check pre-runs NODE-CLOCK: PASS (all 5 nodes on 169.254.169.123, offsets within ±1.5 µs; `clock-pre-runs-20261203T030814Z.txt`);
  - link-probe GET 263.6 KB/s, exec 1 stream 10.3 KB/s, 4 streams 37.5 KB/s, RECOMMEND COPY_WORKERS=6, estimate 2.3 min per candidate with setup (`link-probe-20261203T030906Z.txt`). Information only; session 8 530.0 / 11.9 / 44.0;
  - patroni-config C3 PASS, every reading agrees (ttl 20, loop_wait 1, retry_timeout 3, maximum_lag_on_failover absent); leader lease patroni-1 (`patroni-config-C3-20261203T030937Z.txt`);
  - cp-ctl status: mode log, threshold 1.0, armed false, latched false, params_id eks-cal-1, params sha256 (scenario.py status-params) f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b, matching 42.1 (`cp-status-pre-runs-*.json`; eks-run.sh's header lines moved to `-stderr.txt`, as sessions 7 and 8).
- 03:10:43Z / 11:10 MYT — **Correction 28 placement (read-only):**

  | Pod | Node | Zone | restartCount |
  |---|---|---|---|
  | patroni-0 | ip-10-40-12-1 | us-east-1a | 1 (bootstrap drill, 03:05Z) |
  | patroni-1 | ip-10-40-47-22 | us-east-1c | 0 (leader after the bootstrap) |
  | patroni-2 | ip-10-40-26-250 | **us-east-1b** | 0 |
  | transaction-69cb974b4b-pcc6l | ip-10-40-11-213 | us-east-1a | 0 |

  Exactly one member (patroni-2) is in us-east-1b and the one transaction pod is in us-east-1a, so under 28.2 **the designated leader is patroni-2**. Every launch: `infra/scripts/eks-run.sh experiment/scenario-run.sh --designated patroni-2 <scenario> <arm> [θ]`. (Part A's dry runs used patroni-1 as a stand-in.) The drill killed patroni-0, a replica.
- 03:11:00Z / 11:11 MYT — Run 1 (stretch 11) launched: `infra/scripts/eks-run.sh experiment/scenario-run.sh --designated patroni-2 blip ref` (background option, bare command). Clock check 03:10:57Z: now + R (17.1 min) = 03:28:03Z, before the hard stop 06:15Z (184 min left). Leader patroni-1: a switchback is due.
- 03:24:29Z / 11:24 MYT — **Run 1 (stretch 11, blip ref, `r-20261203T031526Z-a8cc`, harness `s20261203T031101Z-7b89`): STATUS ok. Outcome survived (guard off) with its cost of 297, as expected. Validity PASS.**
  - Gate (attempt 1 of 1): 1.1a to 1.3a PASS; leader patroni-1 → switchover.sh --candidate patroni-2 in 13.3 s; 1.1b to 1.3b PASS; 1.4 PASS; quiet waited 0.0 s (last database change 71.6 s before); 1.5 PASS. Every harness verdict PASS (thaw_confirmed; history_captured, timeline 2).
  - Target patroni-2, ip-10-40-26-250, **us-east-1b**.
  - Injection = freeze_before (issuer, node clock; D254) t_s 142.001; thaw t_s 150.005 (freeze + 8.004 s). No promotion; STABLE PASS (leader patroni-2, TL 2, before and after).
  - Cost (D320): 297 failed transfers, t_s 144.007 to 150.476: **503 UPSTREAM_UNAVAILABLE 296, 503 DB_UNAVAILABLE 1**, 500 INTERNAL_ERROR 0. Item 140: rows present but never acknowledged **0** (db_transfer_rows 10234 = acked 10234). ROWS BY ID PASS, data loss 0.
  - Scores (information only): max 0.500 at t_s 155.339 (inj + 13.338, thaw + 5.334); first ≥ 0.25 and ≥ 0.50 at the same evaluation; never ≥ 0.75. Decisions: none 59, skip_stale 2. Rescore mismatches 0.
  - Loadgen: exit checks 1 and 4 FAIL (the fault's cost, as expected), 3 and 5 PASS (clockwatch 28 steps, none inside the run).
  - Steady (before injection): repl_lag 1.443 ms (**under sessions 6 to 8's low ends, 1.69 to 1.80**), write_mean 26.71 ms, client-side 27.90 ms (n 23). All under eks-cal-1's b; validity unaffected. Information under 43; not a stop.
  - Time parts: gate 264.3 s (switch 13.3) · load 303.4 s · C 172 s · post 65 s · **W 13.4 min**. Copy-out gate (7.4) passed (copied_out PASS, C under 25 min).
  - **R = 14.4 min** (longest W 13.4 + 1).
- 03:24:55Z / 11:24 MYT — Run 2 (stretch 12) launched: `infra/scripts/eks-run.sh experiment/scenario-run.sh --designated patroni-2 slow-then-crash treat 0.25` (background, bare). Clock check 03:24:49Z: now + R (14.4 min) + 10 s = 03:39:23Z, before 06:15Z (170 min left). Leader patroni-2 (blip caused no promotion): no switchback.
- 03:37:15Z / 11:37 MYT — **Run 2 (stretch 12, slow-then-crash treat 0.25, `r-20261203T032753Z-a87c`, harness `s20261203T032457Z-3f99`): STATUS ok. Acted before the freeze; prevented. Validity PASS.**
  - Gate (attempt 1 of 1): 1.1a to 1.3a PASS, 1.4 PASS (leader patroni-2, no switchback), step 3 config act 0.25, quiet waited 0.0 s, 1.5 PASS. Every harness verdict PASS; cp_back_to_log PASS (log 1.0, armed false straight after the run).
  - Target patroni-2, ip-10-40-26-250, **us-east-1b**. Injection (netem-seen) t_s 138.257; Chaos Mesh event t_s 138.061; gap 0.195 s (under 1.5).
  - **Act** (seq 30) t_s 152.546 = inj + 14.290 s = **freeze − 30.713 s**, score 0.2756 (repl_lag norm 0.322, write_mean norm 0.229); POST 202; action_result **switched** (t_s 156.570, confirm_reads 4). Later crossings skip_latched ×4 (max 0.456).
  - History: one new row, TL 2 → **patroni-1** at t_s 156.066 (03:30:30.005Z), act + 3.520 s. Under D344 the act caused it; no other promotion: **no reactive detection**.
  - Freeze t_s 183.260 (inj + 45.003) landed on patroni-2 as **replica** (role_at_freeze=replica); kill t_s 213.265. The failure was prevented.
  - The act's cost: MTTR 3.085 s, disruption window 3.202 s, **124 failed transfers: 503 UPSTREAM_UNAVAILABLE 120, 503 DB_UNAVAILABLE 4**, 500 INTERNAL_ERROR 0. Item 140: present but never acknowledged **0** (10407 = 10407). ROWS BY ID PASS, data loss 0.
  - Same arm as session 6 run 11 and session 8 run 3: all three acted before the freeze (14.290 s here; 15.889 s in s8 run 3).
  - Steady (before injection): repl_lag 1.803 ms, write_mean 26.84 ms, client-side 27.93 ms (n 22). Within or near sessions 6 to 8's ranges; under eks-cal-1's b.
  - Time parts: gate 173.5 s (no switch) · load 302.1 s · C 177 s · post 78 s · **W 12.2 min**.
  - **R = 14.4 min** (longest W 13.4 + 1).
- 03:37:40Z / 11:37 MYT — Run 3 (stretch 13) launched: `infra/scripts/eks-run.sh experiment/scenario-run.sh --designated patroni-2 slow-then-crash ref` (background, bare). Clock check 03:37:36Z: now + R (14.4 min) + 10 s = 03:52:10Z, before 06:15Z (157 min left). Leader patroni-1 (after run 2's act): a switchback is due.
- 03:51:00Z / 11:51 MYT — **Run 3 (stretch 13, slow-then-crash ref, `r-20261203T034136Z-e840`, harness `s20261203T033739Z-ed50`): STATUS ok. Outcome failed, as expected. Validity PASS.**
  - Gate (attempt 1 of 1): 1.1a to 1.3a PASS; leader patroni-1 → switchover.sh --candidate patroni-2 in 10.8 s; 1.1b to 1.3b PASS; 1.4 PASS; quiet waited 3.2 s; 1.5 PASS. Every harness verdict PASS.
  - Target patroni-2, ip-10-40-26-250, **us-east-1b**. Injection (netem-seen) t_s 137.657; Chaos Mesh event t_s 136.953; gap 0.704 s (under 1.5). Freeze t_s 182.660 (inj + 45.003), role at freeze **primary**; kill t_s 212.665. netem 5 ms stayed on patroni-2 after the kill (03:45:23Z) and after it rejoined (03:45:31Z) until the delete (item 139); `netchaos.sh check` exit 0 (gate).
  - Promotion from the history row: TL 4, **patroni-1**, 03:45:01.536Z, t_s 204.489 (inj + 66.832 s). Lock line (D301) t_s 204.471, patroni-1. One promotion.
  - **MTTR 19.263 s, disruption window 22.415 s.** Failed transfers 766: **503 UPSTREAM_UNAVAILABLE 761, 503 DB_UNAVAILABLE 4, 500 INTERNAL_ERROR 1** (sent t_s 182.561, 0.099 s before the freeze; done 185.707). Item 140: present but never acknowledged **0** (9765 = 9765). ROWS BY ID PASS, data loss 0.
  - Scores (information only): max to detection **0.491** at t_s 184.422 (inj + 46.765, freeze + 1.762). First ≥ 0.25 at inj + 16.766 (freeze − 28.237); first ≥ 0.50 at inj + 71.766 (after detection, 0.746); never ≥ 0.75. Decisions none 57, skip_stale 4. Rescore mismatches 0.
  - Loadgen exit checks 1 and 4 FAIL (the fault's cost, as expected), 3 and 5 PASS.
  - Steady (before injection): repl_lag 1.762 ms, write_mean 27.35 ms, client-side 28.49 ms (n 21). write_mean and client-side are above sessions 6 to 8's high ends (26.5 / 27.7 ms) and within session 5's (26.6 to 27.1 / 28.0 to 28.5 ms) or just above it; under eks-cal-1's b; validity PASS. Information under 43; not a stop.
  - Time parts: gate 236.0 s (switch 10.8) · load 304.8 s · C 172 s · post 81 s · **W 13.2 min**.
  - **R = 14.4 min** (longest W 13.4 + 1).
- 03:51:15Z / 11:51 MYT — Run 4 (stretch 14) launched: `infra/scripts/eks-run.sh experiment/scenario-run.sh --designated patroni-2 slow-then-crash treat 0.75` (background, bare). Clock check 03:51:05Z: now + R (14.4 min) + 10 s = 04:05:39Z, before 06:15Z (143 min left). Leader patroni-1 (after run 3's failover): a switchback is due. This is the session's last run (42.2).
- 04:04:40Z / 12:04 MYT — **Run 4 (stretch 14, slow-then-crash treat 0.75, `r-20261203T035515Z-473a`, harness `s20261203T035120Z-f030`): STATUS ok. No act; reactive failover. Validity PASS.**
  - Gate (attempt 1 of 1): 1.1a to 1.3a PASS; leader patroni-1 → switchover.sh --candidate patroni-2 in 10.5 s; 1.1b to 1.3b PASS; 1.4 PASS; config act 0.75; quiet waited 2.8 s; 1.5 PASS. Every harness verdict PASS; cp_back_to_log PASS.
  - Target patroni-2, ip-10-40-26-250, **us-east-1b**. Injection (netem-seen) t_s 138.254; Chaos Mesh event t_s 137.357; gap 0.898 s (under 1.5). Freeze t_s 183.257 (inj + 45.003); kill t_s 213.263.
  - **No act line**: the score never reached 0.75 (max to detection 0.486 at inj + 47.571 s, freeze + 2.568 s; first ≥ 0.25 at inj + 17.576; first ≥ 0.50 at inj + 72.579, after detection). Decisions none 56, skip_stale 4. So no DELETE /switchover and no confirm window. Same as session 7 run 1 (no crossing), not session 8 run 7 (act at freeze + 3.7 s).
  - Promotion from the history row: TL 6, **patroni-1**, 03:58:41.037Z, t_s 205.393 (inj + 67.139 s). Lock line (D301) t_s 205.377, patroni-1. One promotion; detection = the lock line (no act, D344).
  - **MTTR 20.319 s, disruption window 24.072 s.** Failed transfers 822: **503 UPSTREAM_UNAVAILABLE 820, 503 DB_UNAVAILABLE 2**, 500 INTERNAL_ERROR 0. Item 140: present but never acknowledged **0** (9709 = 9709). ROWS BY ID PASS, data loss 0.
  - Steady (before injection): repl_lag 1.793 ms, write_mean 26.78 ms, client-side 27.75 ms (n 22). Under eks-cal-1's b.
  - Time parts: gate 234.6 s (switch 10.5) · load 301.7 s · C 175 s · post 79 s · **W 13.2 min**.
  - **R = 14.4 min** (longest W 13.4 + 1). All four runs of 42.2 have run; no run is added (42.2). Items 10.15 and 10.16 next.
- 04:05:31Z / 12:05 MYT — Item 10.15 exports: `prom-export.sh p7-s9 2026-12-03T03:15:25Z 2026-12-03T04:00:18Z` (run 1 start to run 4 end): exit 0, 26 queries, 0 failed, 0 with no series, 1 port-forward start, 0 retries. Includes `raw-fyp_cp_*` (4 files: armed, score, signal, threshold), `signal-write_mean.json` and raw `wallet_request_seconds_sum` / `_count`. Panel 5 negative points: 430. Written to `docs/evidence/p7-s9/series/` (stdout `prom-export-stdout.txt`). 04:04:56Z to 04:05:31Z.
- 04:06:14Z / 12:06 MYT — `node-clock-check.sh post-runs`: NODE-CLOCK PASS, offsets within ±2.4 µs, all on 169.254.169.123 (`clock-post-runs-20261203T040536Z.txt`).
- 04:07:05Z / 12:07 MYT — **Item 10.16 safe state reached:**
  - `netchaos.sh check` exit 0 (networkchaos_count 0);
  - `freeze-kill.sh --check` PASS on patroni-0, patroni-1 and patroni-2, target_frozen=0 on each: no frozen cgroup;
  - control plane (`cp-status-safe-state-*.json`): log, 1.0, armed false, latched false, eks-cal-1 (sha256 f2250737…972b); actions switched 1 (run 2);
  - `/cluster` (`cluster-safe-state.json`): patroni-1 leader running TL 7; patroni-0 and patroni-2 streaming, lag 0; **no scheduled_switchover**.

  **SAFE STATE 04:07:05Z**, 143 min before the safe-state deadline (06:30Z). The hard stop (06:15Z) was not reached: the session ended after its last approved run (42.2: no run added, none repeated, no session 10). Teardown: deferred to the user (40.1, 34.3); not observed by Claude Code. No docker or kind command until the user's `LEFTOVERS: NONE` (41).
- 04:08:07Z / 12:08 MYT — Part D started (34.4/14.8): report `docs/checkpoints/p7-s9.md`, then the backup to D:\Projects\FYP\Backup\p7-s9-20261203\ (22.2). This log is copied as it stands at the backup; nothing is added to it after the copy.
