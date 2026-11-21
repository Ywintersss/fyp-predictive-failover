# P5-S2 Phase B: the EKS session (Stop 2)

Date: 21 Nov 2026, session 16:45Z to 18:40Z (00:45 to 02:40 +08). Brief:
`docs/briefs/CC_Brief_P5_S2_Stack.md`, with Section 8 corrections 1 to 15.
Lab account `548075865520`, profile `fyp-lab`, region us-east-1.

The user ran `eks-up.sh`, `bootstrap-eks.sh` (twice) and `eks-down.sh`.
Claude ran, as approved by name:
- `eks-run.sh node-clock-check.sh` (before and after the runs);
- `eks-run.sh loadgen-run.sh steady 600` (driver stopped, then `--finish`);
- `eks-run.sh loadgen-run.sh switchover 300`;
- `eks-run.sh prom-export.sh` (two windows).

Claude's other calls were read-only `kubectl`, `helm` and `aws`, plus
`eks-leftovers.sh`. No apply or destroy by Claude, and nothing pushed.

Evidence (git-ignored):
- `docs/evidence/p5-s2/b-*.txt`, `clock-*.txt`, `bootstrap-*.txt`,
  `nodes-*.txt`, `steady/` and `switchover/`;
- the run files under `docs/evidence/` with prefix `p5s2`;
- the run folders under `docs/evidence/runs/`.

Details are in `docs/implementation-notes.md`, under
`## 2026-11-21 · P5-S2 · Phase B`.

## 1. Exit checks

| # | Check | Verdict | Evidence |
|---|---|---|---|
| 6 | Up | PASS. Cold start 902.0 s wall clock, 893.1 s monotonic, NAT CreateTime to Ready 888.3 s. 5 Ready m6g.large arm64 nodes, db in 1a/1b/1c, taints as D216, `local-path` the only default class. AMI release `1.36.5-20261119` (`ami-07a6267da22636833`). Step 1's confirming cycle (D210) | `b-c6-up.txt`, `p5-s1/cold-start.txt` |
| 7 | Bootstrap | PASS. Exit 0, 383.6 s wall clock, 377.0 s monotonic, 5 releases `deployed` at revision 1. Slowest step: 10, `wallet` with its db-init hook, 67.2 s | `bootstrap-20261121T170645Z.txt` |
| 8 | Placement | PASS (section 3) | `b-c8-c9-placement-health.txt`, `nodes-20261121T170645Z.txt` |
| 9 | Health on arm64 | PASS. All pods Ready, 0 restarts; 12/12 image digests equal `values-eks.yaml`; 13/13 targets up; Patroni 1 leader, 2 streaming, timeline 1 | `b-c8-c9-placement-health.txt` |
| 10 | Idempotence | PASS. Second run installed nothing, no pod created after it started, names and restarts identical, revisions all 1. 208.2 s wall clock, 203.7 s monotonic | `bootstrap-20261121T171747Z.txt`, `b-c10-idempotence.txt` |
| 11 | Clocks before the runs | PASS. 5/5 nodes, leap `Normal`, Amazon Time Sync, offsets -0.95 to +1.17 us | `clock-pre-runs-20261121T172957Z.txt` |
| 12 | Steady run, D133 test 1 | PASS, run `r-20261121T173343Z-d50b`, finished with `--finish` (section 4). Step 7's exit check 5 (host clockwatch) NOT JUDGED, as agreed | `20261121-173120-p5s2-loadgen-steady.*` |
| 13 | Switchover run, D133 test 2 | PASS, run `r-20261121T181040Z-0e96` (section 5) | `20261121-180807-p5s2-loadgen-switchover.*` |
| 14 | Grafana | PASS with a caveat: one screenshot over the last hour, covering both runs (`c14-grafana-overview-last-hour.png`). Switchover-window screenshots of panel 4 and the `Services during a run` row are retaken in step 3's first EKS session (section 6) | `c14-grafana-overview-last-hour.png` |
| 15 | Clocks after the runs | PASS. 5/5 nodes, leap `Normal`. D224 error bound below 1 us | `clock-post-runs-20261121T182051Z.txt` |
| 16 | Evidence | PASS. Both windows, 14/14 queries with series, 0 retries. Panel 5 negative points: steady 120, switchover 27. Both run folders in `docs/evidence/runs/` | `b-c16-prom-export-*.txt`, `steady/series/`, `switchover/series/` |
| 17 | Down | PASS. 13 destroyed; apply 488.0 s wall clock (474.8 s monotonic); cluster gone 18:38:49Z (+490.9 s); `LEFTOVERS: NONE` (user's run at 18:39:07Z, Claude's at 18:40:16Z) | `p5-s1/destroy.txt`, user's output |

## 2. Corrections made during Phase B

| # | What | Commit |
|---|---|---|
| 13 | EKS guards decide by the API server URL (`*.eks.amazonaws.com`), not an `arn:aws:eks:` context name (`eks-up.sh` names the context `fyp-eks`) | `02db8c2` |
| 14 | Chunked gzip copy-out with sha256 checks; `loadgen-run.sh --finish`; `routing-check.sh steady-finish` | `bbe4552`, fix `aa1b7ad` |
| 15 | `prom-export.sh` falls back to the API server's pod proxy after two port-forward failures (not needed in the session) | `c096fa7` |

Also: `prom-export.sh` now restarts a dropped forward and retries each query
up to 3 times, per the user's instruction for item 5 (`2bd3f81`).

## 3. Placement and resources (exit check 8)

| Pods | Node group, zone |
|---|---|
| etcd-0, etcd-1, etcd-2 | db-a 1a, db-b 1b, db-c 1c |
| patroni-1, patroni-0, patroni-2 | db-a 1a, db-b 1b, db-c 1c |
| prometheus-0, grafana, loadgen-0 | instruments 1a |
| account, transaction, query, notification, haproxy, pgbouncer, db-init (Succeeded) | workload 1a |
| CoreDNS (item 90) | db-a, db-b |
| local-path provisioner (item 90) | db-c |

Every node has the same allocatable: 1930m CPU, 7225412Ki memory, 29 pods.

| Node | CPU requests | Memory requests | Memory limits |
|---|---|---|---|
| db-a | 400m (20%) | 454Mi (6%) | 1706Mi (24%) |
| db-b | 400m (20%) | 454Mi (6%) | 1706Mi (24%) |
| db-c | 300m (15%) | 384Mi (5%) | 1536Mi (21%) |
| instruments | 500m (25%) | 640Mi (9%) | 2560Mi (36%) |
| workload | 450m (23%) | 608Mi (8%) | 1408Mi (19%) |

Every node runs Amazon Linux 2023.12.20261118, kernel
6.18.62-127.179.amzn2023.aarch64, containerd 2.3.7, kubelet
v1.36.5-eks-9adbfea. The API server is v1.36.5-eks-91f89a9.

## 4. Exit check 12: the steady run

1. **The interrupted start.** The first `eks-run.sh loadgen-run.sh steady 600`
   started at 17:31:20Z. The user stopped its driver at about 17:35Z, when
   the instructions were revised.
2. **The run went on.** Run `r-20261121T173343Z-d50b` continued in
   `loadgen-0` to its end, as designed. Its manifest shows `completed`, with
   30000 of 30000 slots fired and written.
3. **The copy-out failed.** `kubectl cp` could not copy it out (section 7),
   which led to correction 14.
4. **Finished.** `--finish` then recovered the files (sha256 match, 30000
   lines) and ran the end of the run:
   - nothing had touched the database since: no later run, and no reset Job
     since the run started;
   - the routing check's end was read with `steady-finish`, on the same
     HAProxy pod, with lastchg covering the time since the window start.

| Item | Result |
|---|---|
| suspend, reset, gate | `true`; PASS (`db-reset-20261121t173135z`); PASS after 5.2 s |
| Rate, share | 30000 rows, 50.001/s, transfer share 0.7034 |
| Every request acknowledged | transfer 21101 ack, balance_read 8899 ack, nothing else |
| Lag | p99 1.941 ms, max 10.451 ms; in flight max 6; PoolTimeout 0 |
| `routing-check.sh` | `steady-finish` RESULT: PASS (chkdown, status and wretr unchanged; 0 log lines) |
| D208 verdicts | services served, money conserved, transfer rows 21101 = acked: PASS |
| Services' pods | unchanged |
| Exit check 5 (host clockwatch) | NOT JUDGED: stopped with the driver. loadgen-0's own clock: offset change -0.0 ms, largest jump 0.016 ms |

## 5. Exit check 13: the switchover run

Run `r-20261121T181040Z-0e96`, exit 0. The run lasted 18:10:40.31Z to
18:15:40.42Z.
- suspend `true`; reset PASS (`db-reset-20261121t180825z`); gate PASS after
  8.4 s.
- The switchover moved the leader from `patroni-1` to `patroni-0`.
  patronictl ran on `patroni-2`, on db-c (`ip-10-40-46-48`, us-east-1c).
- Timeline 1 -> 2. Right after the switchover, `patroni-2` showed lag 472
  (all three fields).

**Issue time on `t_s` (D224, correction 12), from `${EV}.issue-time.txt`:**

| Line | Value |
|---|---|
| `issue_t_s` (cluster clock, before patronictl) | 129.266 s |
| `return_t_s` (after patronictl) | 132.005 s |
| Start anchor minus near offset | -0.0 ms for both (on EKS the two conversions agree) |
| Host issue time (cross-check only) | 126.075 s; cluster minus host 3190.5 ms (host stamp before `kubectl exec` starts, plus the WSL clock, which stepped 25 times during the run) |
| Error bound: runner's node + instruments node | before 0.982 us, after 0.361 us |

**Why the issue landed at 129.266 s, not about 120 s.** The switchover was
issued at `t_s` 129.266 s, 9.27 s after the scheduled 120 s. From the host
log:
- `switchover.sh` began 120.016 s (host monotonic) after `loadgen start`
  returned;
- its pre-reads (the context, `/cluster` through the pod proxy, the runner's
  node) took 3.52 s before the issue: started 18:12:42.963, issued
  18:12:46.484 (host wall clock);
- the remaining 5.73 s is split between `loadgen start`'s return trip (it
  returns after `t_s` 0) and the patronictl `kubectl exec` setup.

This link stretches each exec. The patronictl exec took 5.68 s on the host,
against 2.74 s between the container's own two stamps, so about 2.9 s of
exec overhead per call. This changes no verdict. Step 3's crash timing relies
on the measured issue time, not the scheduled one.

**Outage figures** (the first EKS numbers: one sample, with untuned Patroni
settings, not the baseline):

| | transfer | balance_read |
|---|---|---|
| Non-acks | 107, all HTTP 503 `UPSTREAM_UNAVAILABLE` | 0 |
| First non-ack | 130.101 s (0.835 s after `issue_t_s`) | - |
| Last non-ack | 133.102 s | - |
| First ack after | 133.121 s | - |
| Longest gap between acks | 3.04 s (130.081 to 133.121 s) | 0.58 s |

**Verdicts:**
- exit check 2 PASS;
- exit check 3 PASS;
- exit check 5 PASS (loadgen-0's clock: offset change -0.0 ms);
- failures explained: PASS (window 120.101..143.102 s, 0 outside);
- recovered: PASS (3000 rows in the last 60 s, 0 non-ack);
- services served, money conserved, transfer rows 10424 = acked: PASS.

The report's "exit check 1" FAIL line applies to steady runs only. The
copy-out took 38.7 s (929,349 B gzipped), with 0 retries.

## 6. Exit check 14: Grafana

Verdict: PASS with a caveat. There is one screenshot, over the last hour,
covering both runs (`c14-grafana-overview-last-hour.png`). Switchover-window
screenshots of panel 4 and the `Services during a run` row are retaken in
step 3's first EKS session.

`c14-grafana-overview-last-hour.png` is the user's screenshot, saved by
Claude from the chat. It covers "Last 1 hour" (about 01:22 to 02:22 +08), so
both runs, not only the switchover window. It shows:
- **Role panel (panel 4):** `patroni-1` leader, then `patroni-0` from about
  02:12:50 +08. The timeline panel steps from 1 to 2.
- **Services during a run:**
  - successful requests flat at about 70/20/20 req/s through both runs, with
    a short dip at the switchover;
  - failed requests since start: transaction 503 = 107 and account
    503 = 214 (the exported series agrees);
  - database errors: a spike at the switchover;
  - scrape health all up.
- **Replica replay lag (panel 5):** negative excursions during the steady
  run (about 01:43 +08).

No other screenshot is in `docs/evidence/p5-s2/`.

## 7. The link problem (correction 14)

From this machine on 21 Nov:
- **Exec and cp streams to the EKS API endpoint** ran at about 5 KB/s and
  were cut after about 17 s. `kubectl cp --retries=3` failed 4 of 4 times on
  a 12 MB run folder.
- **Plain GETs worked:** 1.6 MB in 8.2 s.
- **WSL's internet path was fast:** 25 MB in 1.0 s.
- **Port-forwards held** for the two exports and for Grafana.

The cause is unknown. The chunked fetch moved 12 MB in 74 to 79 s, and the
switchover run in 38.7 s, with 0 retries.

## 8. Lab budget

USD 2.10 of 50, read on the lab page at 02:43 on 22 Nov (+08). The meter
lags, so this session may not be fully counted yet.

## 9. For step 3: things that surprised me

1. **Exec and cp streams to EKS are slow and cut at about 17 s from this
   machine**, while plain GETs and the internet are fine. The chunked copy
   covers loadgen. Any future long `exec`, `logs -f` or `cp` (Chaos Mesh
   evidence, for example) needs the same treatment.
2. **Account 503s are twice the transaction 503s** (214 against 107). This
   fits two account calls per failed transfer. No verdict judges it; worth
   checking before reactive tuning reads per-service error counts.
3. **The first non-ack came 0.835 s after `issue_t_s`, and the transfer
   outage lasted 3.0 s.** On kind (21 Nov, 0.684 s from the near-offset
   issue to the first non-ack) and in step 7 the shape was similar. The
   outage width is close to kind's 3.08 s.
4. **Panel 5 still goes negative on EKS:** 120 points in the steady window,
   27 in the switchover window (item 83). It is not a kind artefact.
5. **The AMI.** The run metadata takes `node_image` from the node label
   `eks.amazonaws.com/nodegroup-image`. Both `d50b`'s and `0e96`'s
   meta.json hold `"eks.amazonaws.com/nodegroup-image":
   "ami-07a6267da22636833"` on every recorded node, with
   `eks.amazonaws.com/nodegroup`, `capacityType`, `sourceLaunchTemplateId`
   `lt-06df552afe61234a7` and `sourceLaunchTemplateVersion` `1`.
   - The bootstrap's node record file has the image label for all five
     nodes. Its terminal summary printed only `eks.amazonaws.com/nodegroup`,
     because `bootstrap-eks.sh:229` greps `nodegroup=`.
   - No label holds the node group's release version (`1.36.5-20261119`,
     from `describe-nodegroup`), and `cold-start.txt` has no AMI field,
     contrary to the brief's 4.8 item 3.
   - For step 3: `eks-up.sh` records each node group's `releaseVersion`
     from `describe-nodegroup` (read-only) with the cold start.
6. **The bootstrap's node-record step took 54.7 s** (`describe nodes` over
   this link). The second bootstrap took 208 s with nothing to install,
   mostly rollout and snapshot round trips.
7. **On kind the WSL clock stepped every 30 s again** (Phase A, 21 Nov). On
   EKS the D224 conversion never touches the WSL clock; the host cross-check
   was 3.19 s off.
8. **`--finish` prints "run ended at <time>"** as the time the status was
   read, not the run's end. Cosmetic.
9. **The driver must not be stopped by restarting a background task.** The
   run continues and costs a full run's time before the next one can start
   (`loadgen stop` needs the user's approval).

## 10. Commits in Phase B

| Commit | What |
|---|---|
| `02db8c2` | correction 13, EKS guards by server URL |
| `2bd3f81` | `prom-export.sh` restarts a dropped forward and retries |
| `bbe4552` | correction 14, chunked copy-out, `--finish`, `steady-finish` |
| `c096fa7` | correction 15, pod-proxy fallback |
| `aa1b7ad` | `--finish` fix (`service_pods`, reuse a verified folder) |
| `4f054c2` | notes, exit checks 13, 15, 16 |
| this commit | Stop 2 report |

## 11. State now

- Cluster root destroyed, `LEFTOVERS: NONE`. The network root and the state
  bucket are kept from step 1.
- `fyp` (kind) is up, as the user left it.
- `main` is ahead of origin; nothing pushed.
- The tag `p5-s2-stack` waits for the user's confirmation (brief Section 6).
