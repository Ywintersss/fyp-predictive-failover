# Demo console package R3: the recommend arm on kind, with the user

Stop report, 13 Dec 2026, Claude Code in WSL, infrastructure repository, worktree
`../fyp-predictive-failover-r3`, branch `demo/r3` (from main `cff129a`). Prompt R3 of
`docs/briefs/CC_Prompts_Demo_Recommend.md` v1.0 with the user's rulings on Part A's list (1 to 5).
Covers Parts A to F. Times are UTC unless marked +08.

`VERDICT: GO`

For E1 on the new pins (demo-control 0.2.0-af63c75), with the operating rules of Section 8.2. One of
the six runs that reached injection ended in `error`; the cause is known, is not in the recommend arm,
and the repeat completed (Section 5).

## 0. State

- `git worktree list` at the start: main `af63c75`, i1 `7966014` [demo/i1], r1 `90039c6`
  [demo/r1-pin]. The pin was not on main then; the user merged and pushed it. Now: main `cff129a`,
  i1 and r1 as before, r3 [demo/r3].
- main holds R1's merge `af63c75` and the pin commit `90039c6` (merge `cff129a`). origin/main the same.
- Docker rule, start (11:42:20Z): docker-desktop-user-distro running (pid 16714);
  `docker-desktop | Docker Desktop`; `kind get clusters`: `fyp`; kind-fyp server
  `https://127.0.0.1:37191`. Checked again before the upgrade (11:54:37Z).
- Docker rule, end (13:04:01Z): pid 16714; `docker-desktop | Docker Desktop`; `fyp`;
  `https://127.0.0.1:37191`. Same engine throughout.
- Docker commands: `docker info` and one `docker buildx imagetools inspect` of the public image.
  No AWS, Cloudflare or Vercel API call. The key was never read or printed.
- The application repository was read only (git log, git show). R2 is merged and pushed there
  (`c273e08`); the user checked that Vercel production is on it.
- Commit: `demo-r3/1` (this report and its notes entry). No push, no merge, no tag.

## 1. Part A, checks

| Check | Result |
|---|---|
| demo-control before | Revision 1, `0.1.0-cdd5304` (`9b358db4...994b`), contract 0.4.0, X1 idle |
| Load Generator | 0.3.0 (`86dd4f34...5ac1`), L1 idle |
| Patroni | patroni-0 leader (the designated member), patroni-1 and patroni-2 streaming, lag 0 |
| Control plane | armed false, `log` 1.0, kind-placeholder-3 |
| NetworkChaos | none |
| Public image | Tag `0.2.0-af63c75` index `071ebfcf...3898` = the pin; amd64 and arm64 |
| Rendered chart | Running manifest against main's chart: only the image digest differs |

Conflicts found and the rulings:

1. The pin was not on main. The user merged and pushed it before the worktree was made.
2. A tunnel of 10 Dec was still up, so `tunnel-up.sh` would have refused. The user ran
   `tunnel-down.sh kind` before Part B; the new pod then started without a key.
3. Run 2's probe (Decline after Approve) cannot be pressed: the card has no buttons once approved.
   Replaced: both buttons disable at once, then the "Approved" chip without buttons.
4. The pod held one run folder of 10 Dec not yet fetched. Fetched before the upgrade, not analysed.
5. D611 replaces D603 for this change.

Ruling 3 mentions an amendment pasted with the prompt. This session did not receive one; the ruling's
own text was followed.

## 2. Part B, upgrade

- `demo-fetch.sh kind --skip-existing`: `20261210T025144Z-4420` (44 files) copied to
  `docs/evidence/demo/` of this worktree.
- `helm upgrade demo-control infra/charts/demo-control -n experiment -f infra/charts/demo-control/values-local.yaml --timeout 5m`
  11:54:48.177Z, rolled out 11:55:03.369Z (15.2 s). Revision 2. **Rollback target: revision 1.**
- `helm get values` before and after: only `demoControl.image.digest`.
- Running image ID = `sha256:071ebfcf7ff141c3817d70ca10e3ce2f58d4139ac60084f792af328c19e33898` = the pin.
- self-check: ok true, demo_control 0.2.0, wallet_contract 0.6.0, files_missing [], tools_missing [].
- X1 idle; `recommendation` null. `RBAC-CHECK: PASS (76 rows)`: 33 ALLOW, 43 REFUSE.

## 3. Part C, tunnel and key

- X1 said "No demo key is configured, so the controls are refused." from the new pod's start until
  12:03:17.9Z. The user entered the key after that: one `GET /api/demo/auth`, 204. No 401 all session.
- The page showed three arm options (the user).

## 4. Part D, the runs

X1 was read once a second through the API server's service proxy: 4118 reads, 0 errors. All folders are
under `docs/evidence/demo/` of this worktree (git-ignored).

| Run | Folder | Run ID | Case | Exit | End |
|---|---|---|---|---|---|
| 1 | 20261213T120822Z-eac8 | r-20261213T120832Z-6080 | slow-recovers reactive | 0 | completed, no_failover |
| 2 | 20261213T121618Z-0ef5 | r-20261213T121627Z-d554 | slow-then-crash recommend, approve | 0 | completed, failover |
| 3 | 20261213T122457Z-ea99 | r-20261213T122506Z-8c35 | slow-recovers recommend, decline | 0 | completed, no_failover |
| 4 try 1 | 20261213T123104Z-7fda | r-20261213T123113Z-10c8 | slow-then-crash recommend | 3 | aborted in fault_armed by the user (late for the 30 s) |
| 4 | 20261213T123509Z-8ef9 | r-20261213T123518Z-bc62 | slow-then-crash recommend, no decision | 0 | completed, failover |
| 5 try 1 | 20261213T124132Z-8f48 | r-20261213T124141Z-fb9a | slow-then-crash proactive | 3 | aborted in fault_armed by the user (late for the 30 s) |
| 5 try 2 | 20261213T124418Z-315e | r-20261213T124427Z-0aa7 | slow-then-crash proactive | 1 | **error**, failover (Section 5) |
| 5 | 20261213T125708Z-7d70 | r-20261213T125717Z-b563 | slow-then-crash proactive | 0 | completed, failover |

- No ignored stdout line in any run. Error lines: only run 5 try 2.
- All six reports validate as `DemoReport` of contract 0.6.0.
- Every keyed POST arrived once, each 202.
- After every run: no NetworkChaos, armed false, `log` 1.0, patroni-0 leader, two streaming, L1 idle.

### 4.1 The five runs

| | Run 1 | Run 2 | Run 3 | Run 4 | Run 5 |
|---|---|---|---|---|---|
| Scenario, arm | SR reactive | STC recommend | SR recommend | STC recommend | STC proactive |
| Decision | none asked | approved | declined | expired | none asked |
| Outcome | no_failover | failover | no_failover | failover | failover |
| Failed transfers | 0 | 111 | 0 | 804 | 84 |
| mttr_estimate_s | null | 3.091 | null | 19.328 | 2.141 |
| Promoted member | none | patroni-1 | none | patroni-1 | patroni-1 |

Run 5 try 2 (error): failover, 113 failed, 3.077 s. I1 on kind: proactive 3.065 s, reactive 19.427 s.
These are single demo runs on kind, not evaluation results.

### 4.2 Phases (phase_since)

| Run | preparing | warming_up | fault_armed | observing | reporting | resetting | idle | Start to idle |
|---|---|---|---|---|---|---|---|---|
| 1 | 12:08:22.350 | 12:08:32.276 | 12:09:10.941 | 12:09:19.293 | 12:10:43.339 | 12:10:50.495 | 12:11:46.480 | 204.1 s |
| 2 | 12:16:18.272 | 12:16:26.850 | 12:17:00.272 | 12:17:06.187 | 12:18:30.024 | 12:18:37.337 | 12:19:42.215 | 203.9 s |
| 3 | 12:24:57.256 | 12:25:05.788 | 12:25:39.113 | 12:25:45.845 | 12:27:09.720 | 12:27:14.461 | 12:28:10.693 | 193.4 s |
| 4 try 1 | 12:31:04.903 | 12:31:13.575 | 12:31:46.849 | - | - | 12:33:33.654 | 12:33:36.194 | 151.3 s |
| 4 | 12:35:09.844 | 12:35:18.602 | 12:35:51.899 | 12:35:53.744 | 12:37:17.591 | 12:37:23.037 | 12:38:27.909 | 198.1 s |
| 5 try 1 | 12:41:32.009 | 12:41:40.655 | 12:42:14.154 | - | - | 12:43:31.043 | 12:43:33.600 | 121.6 s |
| 5 try 2 | 12:44:18.878 | 12:44:27.460 | 12:45:00.709 | 12:45:02.554 | 12:46:26.377 | 12:46:53.408 | 12:48:00.104 | 221.2 s |
| 5 | 12:57:08.812 | 12:57:17.240 | 12:57:50.533 | 12:57:53.803 | 12:59:17.595 | 12:59:24.359 | 13:00:30.414 | 201.6 s |

### 4.3 Milestones (at, and t_inj_s)

| Milestone | Run 1 | Run 2 | Run 3 | Run 4 | Run 5 try 2 | Run 5 |
|---|---|---|---|---|---|---|
| load_started | 12:08:32.650 (-47.594) | 12:16:27.263 (-39.668) | 12:25:06.222 (-40.406) | 12:35:18.982 (-35.511) | 12:44:27.812 (-35.476) | 12:57:17.622 (-36.899) |
| fault_ready | 12:09:10.946 (-9.298) | 12:17:00.277 (-6.654) | 12:25:39.118 (-7.510) | 12:35:51.903 (-2.590) | 12:45:00.713 (-2.575) | 12:57:50.538 (-3.983) |
| fault_pressed | 12:09:19.288 (-0.956) | 12:17:06.182 (-0.749) | 12:25:45.840 (-0.788) | 12:35:53.739 (-0.754) | 12:45:02.550 (-0.738) | 12:57:53.798 (-0.723) |
| fault_injected | 12:09:20.244 (0) | 12:17:06.931 (0) | 12:25:46.628 (0) | 12:35:54.493 (0) | 12:45:03.288 (0) | 12:57:54.521 (0) |
| recommended | none | 12:17:26.534 (19.603) | 12:26:06.674 (20.046) | 12:36:11.957 (17.464) | none | none |
| act | none | 12:17:38.267 (31.336) | none | none | 12:45:22.229 (18.941) | 12:58:12.569 (18.048) |
| first_failed_write | none | 12:17:39.282 (32.351) | none | 12:36:43.064 (48.571) | 12:45:24.448 (21.160) | 12:58:14.732 (20.211) |
| promotion | none | 12:17:40.730 (33.799) | none | 12:37:01.222 (66.729) | 12:45:25.795 (22.507) | 12:58:16.076 (21.555) |
| first_ack_after_promotion | none | 12:17:42.373 (35.442) | none | 12:37:02.407 (67.914) | 12:45:27.525 (24.237) | 12:58:16.873 (22.352) |
| primary_frozen | none | 12:17:51.935 (45.004) | none | 12:36:39.497 (45.004) | 12:45:48.291 (45.003) | 12:58:39.525 (45.004) |
| window_closed | 12:10:43.285 (83.041) | 12:18:29.972 (83.041) | 12:27:09.669 (83.041) | 12:37:17.534 (83.041) | 12:46:26.329 (83.041) | 12:59:17.562 (83.041) |
| load_stopped | 12:10:43.772 (83.528) | 12:18:30.413 (83.482) | 12:27:10.102 (83.474) | 12:37:18.055 (83.562) | 12:46:26.802 (83.514) | 12:59:18.051 (83.530) |

Aborted tries: load_started, fault_ready and load_stopped only, no injection, report null.
role_at_freeze: run 4 primary; runs 2, 5 try 2 and 5 replica (the switchover came first).

### 4.4 Recommendation timings (seconds)

| | Run 2 | Run 3 | Run 4 |
|---|---|---|---|
| score at raise (theta 0.25) | 0.3484 | 0.4204 | 0.3746 |
| raised_at | 12:17:26.534 | 12:26:06.674 | 12:36:11.957 |
| raised_at - injection | 19.603 | 20.046 | 17.464 |
| offered_at - raised_at (detection lag) | 0.666 | 0.249 | 0.783 |
| deadline - offered_at | 14.731 (cut by injection + 35) | 14.705 (cut) | 15.000 |
| decided_at - offered_at | 10.870 (3.9 s left) | 4.030 | none |
| act - decided_at | 0.197 | none | none |
| promotion - act | 2.463 | none | none |
| X1 first seen pending | 12:17:28.032 | 12:26:07.225 | 12:36:13.570 |
| X1 first seen decided | approved 12:17:38.031 | declined 12:26:11.225 | expired 12:36:28.571 |
| X1 first seen switchover ok | 12:17:44.031 | none | none |

- "X1 first seen" times are stamps of the WSL poller, taken before each read; the others are in-cluster
  stamps.
- control-plane-0 and demo-control both ran on fyp-control-plane, so raised_at and offered_at come
  from two pods on one node clock.
- Run 4: `expired` logged 12:36:28.252, 0.51 s after the deadline (by design: a last look at + 0.3 s).
- Run 2's switchover.sh under the 5 ms fault: patronictl returned after 2.769 s, complete after
  5.263 s. demo-run.log: `switchover ok: switchover.sh exit 0` (the first rule, not the fallback).
  Complete at injection + 36.7 s, 8.3 s before the freeze.

### 4.5 What the user saw

- Run 1: no recommendation card.
- Run 2: both buttons disabled after Approve, then chip "Approved", "Approved 10.9 s after the
  recommendation.", "Switchover done.", no buttons (screenshot). Milestone "Control plane recommended a
  switchover" +19.6 s; chart marker "Recommended"; caption "Recorded run: reactive arm (no approval)",
  recorded run 038d.
- Run 3: chip "Declined", "Declined 4.0 s after the recommendation. No switchover was made; Patroni
  handles any failure itself."; marker and caption as above, recorded run ee8a (screenshot).
- Run 4: chip "No decision", "Nobody decided within the window, so nothing was done. Patroni handles
  any failure itself."; marker at +17.5 s (screenshot). The user was on another tab during the
  countdown.
- Run 5: chart, "Last run: Completed" and report card (screenshots); no recommendation card between the
  milestones and the chart. Report: 84 failed, 2.141 s, patroni-1.
- Report rows "Recommendation" and "Raised": seen by the user; no screenshot.

Not checked live: the 409 on a second decision (ruling 3; covered by R1's and R2's tests); the
countdown's starting number (asked for, not noted); `too_late`; a failed switchover.

## 5. The error in run 5 try 2

- Exit 1: "netchaos.sh delete demo-delay-5ms-20261213t124502z was not clean (see fault-delete.txt)",
  because the read ended in `DELETE: QDISC UNREAD` (`pid1_count=0`, three tries).
- The fault was removed: delete_rc 0, the object gone, Chaos Mesh "Successfully recover chaos for
  data/patroni-0", `netchaos-check-after.txt` count 0. A read after the run: netem=no.
- Cause: patroni-0's container was down when the script read its qdisc.

| Kill | Container had run for | Restart after the kill | Delete |
|---|---|---|---|
| Run 2, 12:18:22.0 | since before the session (over 50 min) | at once | CLEAN |
| Run 4, 12:37:09.6 | 18 min 48 s | at once (12:37:09) | CLEAN |
| Run 5 try 2, 12:46:18.4 | 9 min 9 s | about 13 s (12:46:31), event BackOff | QDISC UNREAD |
| Run 5, 12:59:09.6 | 12 min 38 s | before the read at 12:59:20 | CLEAN |

- This is the kubelet's restart back-off: a container that ran less than 10 min before it died again
  waits (10 s first). The kill comes at injection + 75 s and the script reads the qdisc at about
  injection + 86 s, inside that wait.
- `netchaos.sh` and `freeze-kill.sh` are unchanged since image 0.1.0 (`git diff cdd5304 af63c75`), and
  the run was proactive: not a fault of the recommend arm or of 0.2.0.
- I1 did not meet it: its two completed slow-then-crash runs were about 12 min apart.
- The report of the run was complete and valid; only the end reason was `error`. The recovery check
  after it found nothing and X1 went to idle.
- The run was repeated after a stop and an explanation; the user pressed Start at 12:57:08.

## 6. Part E, safe state (13:04:02Z)

- X1 idle; L1 idle; no NetworkChaos.
- `cp-ctl.sh status`: 200, armed false, `log` 1.0, kind-placeholder-3.
- Patroni: patroni-0 leader (designated), patroni-1 and patroni-2 streaming, lag 0, timeline 57.
- The user ran `tunnel-down.sh kind`: no tunnel release, no tunnel pod, Secret demo-key NotFound.
- Every run folder in the pod is copied. kind left running with demo-control 0.2.0 (revision 2).
  Kind lock released.

## 7. Deviations

1. Run 2's Decline probe replaced (ruling 3).
2. Two aborted tries before injection (the user was late for the 30 s); both cleaned up in under 3 s.
3. Run 5 ran to the end twice; the first ended in error (Section 5).
4. Runs 3 and 4: the browser tab was hidden for part of the run (Section 8.3).
5. Run 1's report was first validated with a 0.4.0 environment by mistake, then with 0.6.0.
6. The worktree was created after the pin merge, not at the start.

## 8. Facts for E1 and the video

### 8.1 Timings to expect (kind; EKS from the pod is not measured)

- Start to fault_armed 42 to 49 s. Press to injection under 1 s.
- Recommend: the card changes to "Switchover recommended" at injection + 17.5 to 20 s, plus up to
  about 1.5 s for the offer and the page's poll. The window is 14.7 to 15 s.
- Approve: `act` 0.2 s after the decision, new leader 2.5 s after that, "Switchover done." about 6 s
  after the press.
- The window closes at injection + 35 s at the latest. A last-moment approval plus run 2's 5.3 s ends
  at about injection + 40 s, so about 5 s before the freeze on kind. EKS switchovers from the laptop
  took 5.41 to 10.86 s (R1 5.2): approve early on EKS, not near the deadline.
- No decision or Decline on slow-then-crash: freeze at + 45 s, first failure at about + 48.6 s,
  recovery at about + 68 s.
- Start to idle 193 to 204 s on kind (221 s for the run with the error).

### 8.2 Operating rules

1. **Leave more than 10 minutes between two slow-then-crash runs, in any arm.** Safe form: press Inject
   fault no sooner than 10 min after the previous slow-then-crash run's "Window closed". An abort after
   injection counts too, because the kill still comes. slow-recovers does not kill, so it can fill the
   gap. Otherwise a good run can end as "Error". The same kubelet rule is expected on EKS.
2. Keep the `/demo` tab in front from Start until idle.
3. Do not reload `/demo` or leave it until the chart is captured.
4. The 30 s target for Inject fault is not a limit: the button stays open for 180 s. A late press is
   better than an abort.
5. Take the tunnel down before replacing the demo-control pod, then up again after. The new pod then
   starts without a key and the "No demo key" message works as the signal. With the Secret left in
   place, a new key could be refused while the old one is still mounted.
6. D604 stays in force.

### 8.3 What the page does

- Polls pause while the tab is hidden (by design, `useDemoQuery.ts`). Run 3: hidden from 12:26:28 to
  12:27:20, across the end of the run; the live line stops at + 40 s for good, because X2 answers 404
  once the run leaves reporting. Run 4: hidden from 12:36:03 to 12:36:40; the page caught up in one read.
- The live seconds are held in page memory only. Run 4's screenshot has no live line although every
  second had reached the browser. Likely cause: a reload or a page change after the run (polls paused
  at 12:37:37 and 12:38:39); not confirmed by the user. Markers, card and report come from X1 and stay.
- Run 5, with the tab in front: no live poll gap over 3 s, full chart.
- "Control plane acted" also labels `act` on the recommend arm, where the user approved and
  demo-run.sh issued the switchover. The video narration should say "the approved switchover".
- With a late approval the chart labels "Recommended" and "Promoted" overlap.
- The idle message still names a killed member and a switchback after every run (D605 hides it).

## 9. Requests to other packages

None blocks E1.

1. A4 (`demo-run.sh` or `netchaos.sh`), later image: when the target container is down at the delete,
   wait for it or treat a new container as clean, instead of `QDISC UNREAD` as an error.
2. R2, optional: on the recommend arm, word `act` as the approved switchover; avoid the overlap of
   "Recommended" and "Promoted".
3. R2, optional: the live chart cannot be restored after a reload or a hidden tab at the end of a run;
   the page could say so.
4. The user, plan: add Section 8.2 rules 1 to 3 and 5 to Section 15.
