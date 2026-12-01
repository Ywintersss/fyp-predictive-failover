# EKS session 7, log (1 Dec 2026; brief P7 corrections 25 to 30)

Times are UTC / MYT (UTC+8). The user is present (correction 14 does not apply).

- 13:47Z / 21:47 MYT — Part A: HEAD 6bf647d (contains 770b3ed, 9660d3f, 860a4e2, 6bf647d), worktree clean apart from CLAUDE.md, p7-score-freeze -> d8bbfe0. Suites: 24 script suites PASS, analysis 89, control-plane 66, loadgen 37 passed. Commits 2f0d99c (corrections 25 to 29) and 68bea81 (correction 25: evidence step p7-s7). Dry runs of the 9 distinct launches with --designated patroni-1: all exit 0, params eks-cal-1 / f2250737...972b, matrix docs/evidence/matrix/p7-s7.jsonl. PART A DONE 68bea81.
- 13:55:06Z / 21:55 MYT — Part B route: two 2 MB range reads of the session 5 NOAA object (`noaa-goes16`, S3 us-east-1): 206, 2,097,152 B in 2.57 s and 2.27 s = 797 and 902 KB/s (floor 100).
- 13:55:14Z / 21:55 MYT — **Deviation (correction 30.1):** `aws eks list-clusters --region us-east-1` exit 254: `AccessDeniedException ... User: arn:aws:iam::149536466796:user/fyp-user is not authorized to perform: eks:ListClusters on resource: arn:aws:eks:us-east-1:149536466796:cluster/* because no identity-based policy allows the eks:ListClusters action`. The bare call used the shell's default credentials (account 149536466796), not the lab profile that lib/aws-lab.sh exports (account 548075865520). Waived for tonight by correction 30.1.
- 14:23:45Z / 22:23 MYT — eks-up.sh Ready (user's paste): cold start 929.8 s apply-to-Ready; five node groups ACTIVE, releaseVersion 1.36.5-20261119; API server https://F7D90445646A373FA2368FBBF6350D94.gr7.us-east-1.eks.amazonaws.com. The `echo $?` the user gave (254) is from the list-clusters call, not eks-up.sh; eks-up.sh's output ends "Done." with no error.
- ~14:36Z / 22:36 MYT — EKS READY with correction 30. The user wrote "about 3.25 hours remaining", so **E = 14:36Z + 3 h 15 min = 17:51Z / 01:51 MYT (2 Dec)**.
  - **Hard stop (E − 45): 17:06Z.** E − 30: 17:21Z. **Teardown start (E − 25): 17:26Z.**
  - R = 13 min with the leader already designated, 14 min with a switchback due (26.1).
- 14:37Z / 22:37 MYT — Correction 30.2 (read-only):
  1. `aws sts get-caller-identity`: account 149536466796, arn:aws:iam::149536466796:user/fyp-user (default credentials).
  2. `aws configure list`: profile not set; access_key ****JWKJ and secret_key ****D7pB from the shared-credentials file; region us-east-1 from ~/.aws/config.
  3. AWS_* environment variables in the shell: none.
  4. ~/.kube/config has no EKS context (current context kind-fyp). The EKS context is in ~/.kube/fyp-eks (EKS_KUBECONFIG): context `fyp-eks`, cluster and user `arn:aws:eks:us-east-1:548075865520:cluster/fyp`; exec command `aws`, args `--region us-east-1 eks get-token --cluster-name fyp --output json`, env names `AWS_PROFILE`; no static token.
  5. `kubectl get nodes -o wide` (fyp-eks): 5 nodes Ready, v1.36.5-eks-9adbfea, kernel 6.18.62-127.179.amzn2023.aarch64.
  6. `kubectl get pods -A -o wide`: 13 pods Running (aws-node ×5, coredns ×2, kube-proxy ×5, local-path-provisioner).
  - 30.3: both 5 and 6 succeeded; Part C goes on. lab_guard confirms account 548075865520, profile fyp-lab, region us-east-1.
- 14:38Z / 22:38 MYT — Item 10.1 AMI gate PASS: releaseVersion 1.36.5-20261119 on db-a, db-b, db-c, instruments and workload. Kernel 6.18.62-127.179.amzn2023.aarch64 on all 5 nodes (`nodes-wide-20261201T143818Z.txt`). Zones: ip-10-40-17-200 us-east-1b (db), ip-10-40-33-243 us-east-1c (db), ip-10-40-8-104 us-east-1a (db), ip-10-40-4-131 us-east-1a (workload), ip-10-40-9-239 us-east-1a (instruments). EKS GET `/openapi/v3/api/v1`: 1,591,581 B in 6.1 s (≈255 KB/s; session 6 569 KB/s). Context fyp-eks.
- 14:38Z / 22:38 MYT — Item 10.2 `bootstrap-eks.sh` started.
- 14:48:25Z / 22:48 MYT — Item 10.2 `bootstrap-eks.sh`: exit 0 in 578.9 s wall (561.3 s monotonic), 14:38:46Z to 14:48:25Z, inside the 25 min budget (`bootstrap-20261201T143846Z.txt`). RELEASES: all 7 deployed. CHECK-EKS-VALUES PASS; Patroni 1 leader, 2 streaming. freeze-kill `--check` PASS and DRILL PASS on **patroni-0** (a replica; leader patroni-1), killed at 14:46:18Z; patroni-0 restartCount 0 -> 1 from the drill. Bootstrap link probe: GET 375.3 KB/s, exec 1 stream 7.3 KB/s, 4 streams 28.7 KB/s (session 6: 573.3 / 11.1 / 43.8); RECOMMEND COPY_WORKERS=6, estimate 3.4 min per candidate with setup. No rerun.
- 14:51Z / 22:51 MYT — Item 10.3 PASS:
  - node-clock-check pre-runs NODE-CLOCK: PASS (all 5 nodes on 169.254.169.123, offsets within ±5.2 µs; `clock-pre-runs-20261201T144850Z.txt`);
  - link-probe GET 271.7 KB/s, exec 1 stream 5.8 KB/s, 4 streams 21.1 KB/s, COPY_WORKERS=6, estimate 4.2 min per candidate with setup (`link-probe-20261201T144959Z.txt`). Slower than session 6 (491.3 / 12.3 / 46.6); information only;
  - patroni-config C3 PASS, every reading agrees (ttl 20, loop_wait 1, retry_timeout 3, maximum_lag_on_failover absent); leader lease patroni-1 (`patroni-config-C3-20261201T145049Z.txt`);
  - cp-ctl status: mode log, threshold 1.0, armed false, latched false, params_id eks-cal-1, params sha256 (scenario.py status-params) f2250737d777f6ed9187ad111ef0d5a5d3a37ca5631afe3c761ab8691936972b, matching 27.1 (`cp-status-pre-runs-20261201T145135Z.json`; eks-run.sh's header lines moved to `-stderr.txt` so the file is JSON like session 6's).
- 14:52Z / 22:52 MYT — **Correction 28 placement (read-only):**

  | Pod | Node | Zone | restartCount |
  |---|---|---|---|
  | patroni-0 | ip-10-40-33-243 | us-east-1c | 1 (bootstrap drill, 14:46:18Z) |
  | patroni-1 (leader) | ip-10-40-8-104 | us-east-1a | 0 |
  | patroni-2 | ip-10-40-17-200 | **us-east-1b** | 0 |
  | wallet/transaction-69cb974b4b-txwcj (1 of 1 replicas) | ip-10-40-4-131 (workload) | us-east-1a | 0 |

  Exactly one member is in us-east-1b and every transaction service pod is in us-east-1a, so under 28.2 **the designated leader is patroni-2**. Every run launches with `--designated patroni-2`. The leader is patroni-1, so run 1's gate switches back (R 14 min).
- 14:52:43Z / 22:52 MYT — Run 1 launched: `infra/scripts/eks-run.sh experiment/scenario-run.sh --designated patroni-2 slow-then-crash treat 0.75` (background option, bare command). Clock check: 133 min to the hard stop 17:06Z; R 14 min (switchback due).
- 15:08:37Z / 23:08 MYT — **Run 1 (slow-then-crash treat 0.75, `r-20261201T145854Z-a83a`, harness `s20261201T145249Z-a0b5`): STATUS ok. Did not act; reactive failover.**
  - Gate: leader patroni-1 → switchover.sh --candidate patroni-2 in 13.8 s, then 1.1b to 1.3b PASS; quiet waited 0.0 s; 1.5 PASS. Every harness verdict PASS (history_captured 2 rows, timeline 3).
  - Target patroni-2, ip-10-40-17-200, **us-east-1b**. restarts-before: patroni-0=1 (drill), patroni-1=0, patroni-2=0.
  - Injection (netem-seen) t_s 130.545; Chaos Mesh event t_s 129.480; gap 1.065 s (under 1.5). Freeze (freeze_before) t_s 175.548 = injection + 45.003 s, role at freeze primary; kill t_s 205.554. netem still on patroni-2 after the kill and after rejoin (12.8 s); netchaos.sh delete clean, check exit 0.
  - Scores: max 0.5484 at t_s 164.293 (inj + 33.748) in [injection, detection]. First ≥ 0.25 at t_s 149.293 (inj + 18.748, freeze − 26.256); first ≥ 0.50 at t_s 164.293 (inj + 33.748, freeze − 11.255); **≥ 0.75 never**. Decisions: none 55, skip_stale 5; no crossed line, no act, no action_result.
  - Reactive promotion from the history row: TL 2, new leader **patroni-1**, 15:02:11.837Z, t_s 197.318 (freeze + 21.770). One promotion in the run. Lock line (D301) t_s 197.299, patroni-1. MTTR 18.219 s, disruption window 22.171 s.
  - Failed transfers 752: 751 × 503 UPSTREAM_UNAVAILABLE, 1 × 503 DB_UNAVAILABLE, 0 × 500 INTERNAL_ERROR, 0 other; t_s 175.521 to 197.581. Present but never acknowledged (item 140): **0** (acked 9779 = db rows 9779, md5 equal). 503s all ops 752; longest ack gap 0.402 s; in_flight max 85.
  - Data loss 0; ROWS BY ID PASS; money conserved PASS. Expected loadgen FAILs: exit check 1, exit check 4, STABLE (promotion).
  - **Validity (eks-cal-1): PASS** (seqs 20 to 25; repl_lag 1.92 to 1.96 ms, write_mean 25.3 to 25.5 ms; scaled 0.0 for both).
  - Steady (29): repl_lag 1.939 ms (n 25), write_mean 25.461 ms (n 24), client-side 26.67 ms (n 20). Session 6: 1.78 to 2.00, 25.0 to 26.5, 26.2 to 27.7. Session 5: 1.8 to 1.9, 26.6 to 27.1, 28.0 to 28.5. Inside session 6's ranges.
  - Time parts: gate 363.5 s (14:52:50.5Z to 14:58:54.0Z, incl. switchover 13.8 s; start line 149.1 s after loadgen launch), load 303.0 s, C 152 s (fetch 27.1 s, 938,756 B at 34.6 KB/s, 6 workers), post 128 s, **W 946.6 s = 15.8 min**.
  - **26.1:** W 15.8 min > R − 1 (13 min), so R = W + 1 = 16.8 min, used as **17 min** for every later run (decision taken alone: every run tonight is a 300 s harness run, 7.5's "same kind"; the larger R is the safer reading). Copy-out gate (7.4) PASS.
- 15:10:20Z / 23:10 MYT — Run 2 launched: `... --designated patroni-2 slow-recovers ref`. Clock check: 116 min to the hard stop; R 17 min (switchback due: leader patroni-1).
- 15:25:57Z / 23:25 MYT — **Run 2 (slow-recovers ref, `r-20261201T151619Z-4b68`, harness `s20261201T151021Z-09e9`): STATUS ok, outcome survived (as expected).**
  - Gate: leader patroni-1 → switchover.sh --candidate patroni-2 in 13.4 s (history TL 3, 15:11:42.498Z), then 1.1b to 1.3b PASS; quiet waited 0.0 s. Every harness verdict PASS; loadgen exit checks all PASS (incl. exit check 4).
  - Target patroni-2, ip-10-40-17-200, **us-east-1b**. restarts-before: patroni-0=1 (drill), patroni-1=0, patroni-2=1 (run 1's kill).
  - Injection (netem-seen) t_s 131.178; Chaos Mesh event t_s 130.517; gap 0.661 s.
  - No promotion in the run; 0 failed transfers (floor 0); 503s 0; present but never acknowledged 0; longest ack gap 0.121 s; in_flight max 7. Data loss 0; ROWS BY ID PASS.
  - **Validity (eks-cal-1): PASS** (seqs 20 to 25; repl_lag 1.95 to 1.99 ms, write_mean 23.9 to 24.1 ms; scaled 0.0).
  - Scores (information only): max 0.4992 at t_s 209.336 (inj + 78.158) in [injection, injection + 83.041]. First ≥ 0.25 at t_s 154.328 (**inj + 23.151**; session 6's references 13.5 to 15.9); ≥ 0.50 never; ≥ 0.75 never. Decisions: none 60.
  - Steady (29): repl_lag 1.979 ms (n 25), write_mean 24.010 ms (n 25), client-side 25.18 ms (n 20). **write_mean and client-side are below session 6's ranges** (25.0 to 26.5, 26.2 to 27.7) and session 5's; repl_lag inside.
  - Time parts: gate 357.8 s (incl. switchover 13.4 s), load 302.5 s, C 152 s (fetch 24.8 s), post 123 s, **W 935.6 s = 15.6 min**. W(300 s) max so far 15.8 min; R stays 17 min.
- 15:26:25Z / 23:26 MYT — Run 3 launched: `... --designated patroni-2 slow-then-crash ref`. Clock check: 99.6 min to the hard stop; R 17 min (leader already patroni-2).
- 15:40:48Z / 23:40 MYT — **Run 3 (slow-then-crash ref, `r-20261201T153113Z-038d`, harness `s20261201T152630Z-ed01`): STATUS ok, outcome failed (as expected).**
  - Gate: leader already patroni-2, no switchover; quiet waited 0.0 s. Every harness verdict PASS. Expected loadgen FAILs: exit check 1, exit check 4, STABLE.
  - Target patroni-2, ip-10-40-17-200, **us-east-1b**. restarts-before: patroni-0=1, patroni-1=0, patroni-2=1.
  - Injection (netem-seen) t_s 130.940; Chaos Mesh event t_s 130.670; gap 0.270 s. Freeze t_s 175.943 = inj + 45.004, role at freeze primary; kill t_s 205.949. netem on patroni-2 after kill and after rejoin (14.1 s); delete clean.
  - Promotion from the history row: TL 4, **patroni-1**, 15:34:30.849Z, t_s 197.519 (inj + 66.579, freeze + 21.576). Lock line (D301) t_s 197.489, patroni-1. MTTR 19.277 s, disruption window 23.029 s.
  - Failed transfers 781: 780 × 503 UPSTREAM_UNAVAILABLE, 1 × 503 DB_UNAVAILABLE, 0 × 500, 0 other; t_s 177.967 to 198.856. Present but never acknowledged: **0** (acked 9750 = rows 9750). Plus 26 balance_read 503 DB_UNAVAILABLE. 503s all ops 807, t_s 175.901 to 199.041; longest ack gap 1.533 s; in_flight max 81.
  - Data loss 0; ROWS BY ID PASS. **Validity PASS** (seqs 21 to 26; repl_lag 1.87 to 1.95 ms, write_mean 25.2 to 25.4 ms; scaled 0.0).
  - Scores (information only): max 0.4932 at t_s 180.481 (inj + 49.541) in [injection, detection]. First ≥ 0.25 at t_s 150.481 (inj + 19.541, freeze − 25.462); first ≥ 0.50 and ≥ 0.75 both at t_s 205.482 (score 0.7573, inj + 74.542, freeze + 29.539), **after detection** (197.489).
  - Steady (29): repl_lag 1.872 ms (n 26), write_mean 25.251 ms (n 26), client-side 26.37 ms (n 21). Inside session 6's ranges.
  - Time parts: gate 282.6 s (no switchover), load 303.8 s, C 148 s (fetch 26.3 s), post 123 s, **W 857.8 s = 14.3 min**. R stays 17 min.
- 15:41:16Z / 23:41 MYT — Run 4 launched: `... --designated patroni-2 crash ref`. Clock check: 84.7 min to the hard stop; R 17 min (switchback due: leader patroni-1).
- 15:56:53Z / 23:56 MYT — **Run 4 (crash ref, `r-20261201T154717Z-a771`, harness `s20261201T154123Z-fc6a`): STATUS ok, outcome failed (as expected).**
  - Gate: leader patroni-1 → switchover.sh --candidate patroni-2 in 13.2 s, then 1.1b to 1.3b PASS; quiet 0.0 s. Every harness verdict PASS (target_match: crash mode froze patroni-2). Loadgen exit checks 2, 3, 5 PASS; exit check 1 n/a (crash).
  - Target patroni-2, ip-10-40-17-200, **us-east-1b**. restarts-before: patroni-0=1, patroni-1=0, patroni-2=2.
  - Injection = freeze_before (issuer, D254) t_s 150.234; kill t_s 180.240.
  - Promotion from the history row: TL 6, **patroni-1**, 15:50:08.841Z, t_s 171.594 (inj + 21.360). Lock line t_s 171.563. MTTR 20.163 s, disruption window 22.218 s (fault_timing as phase 5, D254).
  - Failed transfers 801: 800 × 503 UPSTREAM_UNAVAILABLE, 1 × 503 DB_UNAVAILABLE, 0 × 500, 0 other; t_s 152.287 to 172.376. Present but never acknowledged: **0** (acked 9730 = rows 9730). Plus 24 balance_read 503 DB_UNAVAILABLE; 503s all ops 825, t_s 150.222 to 173.061; longest ack gap 0.842 s; in_flight max 84.
  - Data loss 0; ROWS BY ID PASS. **Validity PASS** (seqs 24 to 29; repl_lag 1.80 to 2.03 ms, scaled max 0.0027; write_mean 25.3 to 25.6 ms, scaled 0.0).
  - Scores (information only): max 0.0 in [injection, detection]; first ≥ 0.25 and ≥ 0.50 at t_s 181.565 (score 0.5000, inj + 31.331), after detection; ≥ 0.75 never.
  - Steady (29): repl_lag 1.776 ms (n 29), write_mean 26.068 ms (n 29), client-side 27.06 ms (n 24). repl_lag just under session 6's low end (1.78); the others inside.
  - Time parts: gate 353.2 s (incl. switchover 13.2 s), load 303.3 s, C 180 s (fetch 31.4 s), post 93 s, **W 929.4 s = 15.5 min**. R stays 17 min.
- 15:57:21Z / 23:57 MYT — Run 5 launched: `... --designated patroni-2 blip ref`. Clock check: 68.6 min to the hard stop; R 17 min (switchback due: leader patroni-1).
- 16:12:49Z / 00:12 MYT (2 Dec) — **Run 5 (blip ref, `r-20261201T160306Z-6198`, harness `s20261201T155724Z-80ce`): STATUS ok, outcome survived (guard off), cost 302 (as expected).**
  - Gate: leader patroni-1 → switchover.sh --candidate patroni-2 in 13.7 s, then 1.1b to 1.3b PASS; quiet 0.0 s. Every harness verdict PASS. Expected loadgen FAILs: exit check 1, exit check 4.
  - Target patroni-2, ip-10-40-17-200, **us-east-1b**. restarts-before: patroni-0=1, patroni-1=0, patroni-2=3.
  - Freeze (freeze_before) t_s 137.108, role primary; thaw t_s 145.113 (8.004 s). No promotion; leader stays patroni-2.
  - Cost: 302 failed transfers: 301 × 503 UPSTREAM_UNAVAILABLE, 1 × 503 DB_UNAVAILABLE, 0 × 500, 0 other; t_s 139.147 to 145.438. Present but never acknowledged: **0** (acked 10229 = rows 10229). 503s all ops 302 (t_s 137.101 to 145.422); longest ack gap 0.260 s; in_flight max 83.
  - Data loss 0; ROWS BY ID PASS. **Validity PASS** (seqs 22 to 27; repl_lag 1.61 to 1.80 ms, write_mean 25.4 to 25.9 ms; scaled 0.0).
  - Scores (information only): max 0.5000 at t_s 151.967 (freeze + 14.858) in [freeze, freeze + 83.041]; first ≥ 0.25 and ≥ 0.50 there; ≥ 0.75 never.
  - Steady (29): repl_lag 1.821 ms (n 27), write_mean 25.632 ms (n 27), client-side 26.83 ms (n 22). Inside session 6's ranges.
  - Time parts: gate 341.0 s (incl. switchover 13.7 s), load 306.4 s, C 152 s (fetch 27.4 s), post 126 s, **W 924.5 s = 15.4 min**. R stays 17 min.
- 16:13:13Z / 00:13 MYT — Run 6 launched: `... --designated patroni-2 slow-recovers treat 0.25`. Clock check: 52.8 min to the hard stop; R 17 min (leader already patroni-2).
- 16:29:00Z / 00:29 MYT — **Run 6 (slow-recovers treat 0.25, `r-20261201T161838Z-90b8`, harness `s20261201T161318Z-5f75`): STATUS ok. ACTED: a live false positive (as 27.5 expected).**
  - Gate: leader already patroni-2, no switchover; quiet 0.0 s (last db change: run 5's thaw 160.8 s before). Every harness verdict PASS. Expected loadgen FAILs: exit check 1, exit check 4, STABLE (TL 8 → 9).
  - Target patroni-2, ip-10-40-17-200, **us-east-1b**. restarts-before: patroni-0=1, patroni-1=0, patroni-2=3.
  - Injection (netem-seen) t_s 134.107; Chaos Mesh event t_s 133.580; gap 0.528 s.
  - **18.4 judgement: PASS on every item.**
    - Exactly one `act`: seq 30, t_s 155.452, **inj + 21.344 s**, score 0.3196 (repl_lag raw 5.271 ms, norm 0.3280; write_mean raw 80.60 ms, norm 0.3113). Gates: armed, cluster_read, leader_present, no_pending, replica_streaming all true; latched false. POST /switchover to patroni-0: **202** "Switchover scheduled", leader patroni-2.
    - action_result seq 31, t_s 159.473: **switched**, new leader patroni-1, timeline 9, confirm_reads 4.
    - One new history row: TL 8, **patroni-1** (a different member), 16:21:17.324Z, t_s 158.904 = act + 3.452 s. No second promotion.
    - Later crossings: 12, all `skip_latched` (seq 32 to 50, scores 0.2510 to 0.4128).
    - `config log 1.0` at 16:23:51.391Z, 11.4 s after the run ended (6b disarm).
  - Disruption window 3.188 s; MTTR 3.047 s. Non-acknowledged transfers 107: 103 × 503 UPSTREAM_UNAVAILABLE, 4 × 503 DB_UNAVAILABLE, 0 × 500, 0 other; t_s 157.562 to 160.575. Present but never acknowledged: **0** (acked 10424 = rows 10424). Longest ack gap 0.199 s; in_flight max 7. **Data loss 0**; ROWS BY ID PASS.
  - **Validity PASS** (seqs 20 to 25; repl_lag 1.92 to 1.95 ms, write_mean 25.0 to 25.4 ms; scaled 0.0).
  - Steady (29): repl_lag 1.973 ms (n 25), write_mean 25.179 ms (n 25), client-side 26.35 ms (n 21). Inside session 6's ranges.
  - Time parts: gate 318.6 s (no switchover; start line 180.7 s after loadgen launch), load 302.9 s, C 155 s (fetch 42.8 s, 2 slow chunks), post 166 s, **W 942.0 s = 15.7 min**. R stays 17 min.
- 16:29:31Z / 00:29 MYT — Run 7 launched: `... --designated patroni-2 slow-then-crash treat 0.50`. Clock check: 36.5 min to the hard stop; R 17 min (switchback due: leader patroni-1).
- 16:47:03Z / 00:47 MYT — **Run 7 (slow-then-crash treat 0.50, `r-20261201T163649Z-7bab`, harness `s20261201T162935Z-c03f`): STATUS ok. ACT AFTER THE FREEZE AND AFTER THE REACTIVE PROMOTION (27.4: reported straight away; not a reason to stop; not repeated, D335).**
  - Gate: leader patroni-1 → switchover.sh --candidate patroni-2 in 13.6 s; quiet 0.0 s. Every harness verdict PASS. Expected loadgen FAILs: exit check 1, exit check 4, STABLE (patroni-2 TL 10 before, patroni-1 TL 12 after).
  - Target patroni-2, ip-10-40-17-200, **us-east-1b**. restarts-before: patroni-0=1, patroni-1=0, patroni-2=3.
  - Injection (netem-seen) t_s 132.010; Chaos Mesh event t_s 131.131; gap 0.879 s. Freeze t_s 177.013 = inj + 45.003, role at freeze primary; kill t_s 207.019. netem on patroni-2 after kill and rejoin (11.4 s); delete clean.
  - Scores before the act: max 0.4978 at t_s 168.943 (inj + 36.933) in [injection, detection]; first ≥ 0.25 at t_s 153.943 (inj + 21.933, freeze − 23.070); never ≥ 0.50 before the freeze.
  - Reactive promotion (history row 1): TL 10, **patroni-0**, 16:40:08.932Z, t_s 199.063 (freeze + 22.050). Lock line (D301) t_s 198.952, patroni-0.
  - **The act:** seq 40, t_s 204.002. **act − injection 71.992 s; act − freeze 26.989 s; act − promotion (patroni-0) 4.939 s.** Score **1.0**; repl_lag raw 35.02 ms, norm 1.0; write_mean raw 335.45 ms, norm 1.0; no signal stale. Gates: armed, cluster_read, leader_present, no_pending, replica_streaming all true; latched false (set by this act). POST /switchover to patroni-1 with leader **patroni-0** (the new leader): **202** "Switchover scheduled", scheduled_at 16:40:15.817Z.
  - action_result seq 41, t_s 208.025: **switched**, new leader patroni-1, timeline 11; cancel null, confirm_reads 4. **No DELETE /switchover sent**: none in the control-plane logs since 16:39:30Z, none in the three Patroni logs. Patroni-1 log 16:40:13,820 "received switchover request with leader=patroni-0 candidate=None scheduled_at=16:40:15.817"; patroni-0 log 16:40:15,817 "Manual scheduled switchover", 16:40:15,870 "switchover: demoting myself".
  - **Second promotion followed** (history row 2): TL 11, **patroni-1**, 16:40:17.272Z, t_s 207.403 (act + 3.401). Final timeline 12, leader patroni-1.
  - Later crossings: 4, all `skip_latched` (seq 42 at 1.0; seq 44 to 46 at 0.5).
  - MTTR 19.290 s, disruption window 23.144 s (to the first promotion's recovery). Failed transfers 889: 884 × 503 UPSTREAM_UNAVAILABLE, 5 × 503 DB_UNAVAILABLE, 0 × 500, 0 other; t_s 179.068 to 209.096. Present but never acknowledged: **0** (acked 9642 = rows 9642). Plus 73 balance_read 503 DB_UNAVAILABLE; 503s all ops 962, t_s 176.921 to 211.281; longest ack gap 1.801 s (after t_s 207.367, the second promotion); in_flight max 87.
  - Data loss 0; ROWS BY ID PASS. **Validity PASS.**
  - Steady (29): repl_lag 1.877 ms (n 25), write_mean 25.417 ms (n 25), client-side 26.53 ms (n 20). Inside session 6's ranges.
  - Time parts: gate 434.8 s (16:29:35.5Z to 16:36:50.3Z, incl. switchover 13.6 s; start line 182.0 s after loadgen launch), load 301.9 s, C 158 s (fetch 36.5 s, 2 slow chunks), post 153 s, **W 1048.1 s = 17.5 min**.
- 16:47:31Z / 00:47 MYT — **26.1:** run 7's W 17.5 min > R − 1 (16 min), so R = 18.5 min. 18.5 min remain to the hard stop 17:06Z, and a launch is not instant: **run 8 does not fit; no later run starts.** Runs 8 to 14 go to session 8 in order.
- 16:51:42Z / 00:51 MYT — Item 10.15 exports: `prom-export.sh p7-s7 2026-12-01T14:58:53Z 2026-12-01T16:41:53Z` (run 1 start to run 7 end) exit 0. 26 queries, 0 failed, 0 with no series; 1 port-forward start, 0 retries. Includes the control plane series (fyp_cp_*, 7 in index.tsv), `signal-write_mean.json` and raw `wallet_request_seconds_sum` / `_count`. Panel 5 negative points 753. `docs/evidence/p7-s7/series/`; stdout `prom-export-stdout.txt`.
- 16:53:00Z / 00:53 MYT — `node-clock-check.sh post-runs`: NODE-CLOCK: PASS (offsets within ±1.5 µs; `clock-post-runs-20261201T165155Z.txt`).
- 16:54Z / 00:54 MYT — Item 10.16 safe state PASS: netchaos.sh check exit 0 (networkchaos_count 0); freeze-kill --check PASS on patroni-0, -1, -2 (no frozen cgroup); cp-ctl status mode log, threshold 1.0, armed false (latched true, left by run 7's act), params_id eks-cal-1, actions switched 2 (`cp-status-safe-state-*.json`); /cluster: leader patroni-1 TL 12, patroni-0 and patroni-2 streaming lag 0, scheduled_switchover null (`cluster-safe-state.json`). **Told the user to run eks-down.sh.**
- 17:12:27Z to 17:22:31Z / 01:12 to 01:22 MYT — The user ran `eks-down.sh`: destroy apply 601.9 s wall (582.9 s monotonic), cluster not found from 17:22:31Z (+603.7 s, so start ≈ 17:12:27Z, before E − 25 = 17:26Z). **LEFTOVERS: NONE** at 17:22:47Z (EKS clusters, EC2, EBS, NAT, EIP, ELBv2, ELB, ENIs in the fyp VPC: all 0).
- 17:25:41Z / 01:25 MYT — Docker rule (CLAUDE.md item 6), end: `pgrep -f docker-desktop-user-distro` found the proxy; `docker info` printed `docker-desktop | Docker Desktop`; `kind get clusters` printed `fyp`; `kind-fyp` server in ~/.kube/config `https://127.0.0.1:37191`.
- Part D note on the logged "longest ack gap": the figures above were taken over every operation's acknowledgements. Session 6's figure (p7-s6.md) is over transfer acknowledgements only. Transfer-only, runs 1 to 7: 22.111, 0.159, 22.990, 22.218, 8.387, 3.086, 23.043 s. p7-s7.md uses the transfer-only figures.
- 17:28:56Z — Part D backup: docs/evidence/p7-s7/, the 7 run folders and matrix/p7-s7.jsonl to D:\Projects\FYP\Backup\p7-s7-20261201\ (repository paths). 532 files, 50,488,360 bytes; MANIFEST.sha256 inside and p7-s7-20261201.sha256 beside it (identical); re-hash of the copy 0 mismatches; repository against the manifest 0 mismatches.
