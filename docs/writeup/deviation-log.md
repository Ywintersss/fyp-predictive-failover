# Deviation log, P7 (correction 45)

Facts only. Each row copies its deviation from the record named under "Where recorded"; the record holds the full text.

- Paths are under `docs/checkpoints/` unless they say otherwise.
- "Brief" means `docs/briefs/CC_Brief_P7_Experiment.md`, Section 10. Corrections are numbered as there.
- A decision ID is given only where the record names one. "–" means it names none.

## 1. Session and freeze reports

| # | Date | What happened | Where recorded | Decision ID |
|---|---|---|---|---|
| 1 | 1 Dec 2026 (session 5) | Session 5 ran unattended under correction 14; every "tell me" went to the log. | `p7-s5.md` header; `p7-freeze.md` Section 6, item 3 | correction 14 |
| 2 | 1 Dec 2026 (session 5) | The four calibration runs Cal-S1, Cal-S2, Cal-F1 and Cal-F2 were STATUS `discarded` (`history_captured: 0 rows`: the cluster had never promoted). They count under D327's ruling: the user chose to count them on 1 Dec 2026. | `p7-s5.md` session summary; `p7-freeze.md` Section 6, item 1 | D327, D328 (correction 15.1) |
| 3 | 1 Dec 2026 (session 5) | Cal-F1 was launched with a `> /dev/null 2>&1 &` suffix, not as the bare command. eks-run.sh's banner was lost; the harness record is complete. | `p7-s5.md` session summary; `p7-freeze.md` Section 6, item 2 | – |
| 4 | 1 Dec 2026 (session 5) | The EKS READY block left E blank. E was set to 05:47Z from "about 3.75 hours remaining" at 02:02Z. | `p7-s5.md` Section 1; `docs/evidence/p7-s5/unattended-log.md` | – |
| 5 | 1 Dec 2026 (session 5) | No docker or kind command was run, so the Docker rule's engine name and `kind get clusters` were not recorded. Only the `kind-fyp` server address was (unchanged). | `p7-s5.md` header | – |
| 6 | 1 Dec 2026 (session 5) | Claude Code did not observe the teardown. The user supplied its times (cluster not found 08:25:04Z, LEFTOVERS: NONE at 08:25:22Z). | `p7-s5.md` Section 1; `p7-freeze.md` Section 6, item 4 | – |
| 7 | 1 Dec 2026 (session 6) | patroni-0 landed in us-east-1c, which stopped the session under placement (19.2) for 14 min. Correction 21 designated patroni-1 (us-east-1b), and every launch carried `--designated patroni-1`. | `p7-s6.md` deviation 1, Section 1 | D330 (correction 21) |
| 8 | 1 Dec 2026 (session 6) | Launches were made as the bare command with the tool's background option, because the Bash tool ends a foreground call at 10 min. | `p7-s6.md` deviation 2 | D333 (made the rule by correction 26.2) |
| 9 | 1 Dec 2026 (session 6) | E = 12:54Z came from the user's "3.6 hours left" with EKS READY at 09:18Z. | `p7-s6.md` deviation 3 | – |
| 10 | 1 Dec 2026 (session 6) | Part A step 5: the user made the evidence backup by hand. Claude Code made no copy or manifest and did not check it. | `p7-s6.md` deviation 4 | – |
| 11 | 1 Dec 2026 (session 6) | Run 12 (`slow-then-crash treat 0.75`) did not fit before the hard stop and went to session 7. | `p7-s6.md` Section 1 and summary | D332 |
| 12 | 1 Dec 2026 (session 7) | Part B's bare `aws eks list-clusters` was refused: exit 254, AccessDeniedException, from another account's default credentials. Correction 30.1 waived the check. | `p7-s7.md` deviation 1 | correction 30.1 |
| 13 | 1 Dec 2026 (session 7) | patroni-2 (us-east-1b) was designated leader. | `p7-s7.md` deviation 2 | D330 as amended by D334 (correction 28.2) |
| 14 | 1 Dec 2026 (session 7) | E = 17:51Z came from "about 3.25 hours remaining"; the message's E field was the placeholder `<your E>`. | `p7-s7.md` deviation 3 | – |
| 15 | 1 Dec 2026 (session 7) | The `echo $?` sent with EKS READY (254) was the list-clusters call's, not `eks-up.sh`'s, whose output ended `Done.`. | `p7-s7.md` deviation 4 | – |
| 16 | 1 Dec 2026 (session 7) | Run 1's W (15.8 min) exceeded R − 1, so R became 17 min for every later run (a decision taken alone), then 18.5 min after run 7. | `p7-s7.md` deviation 5 | correction 26.1 |
| 17 | 1 Dec 2026 (session 7) | Launch mechanics as in session 6. | `p7-s7.md` deviation 6 | D333 |
| 18 | 1 Dec 2026 (session 7) | Two `cp-ctl.sh status` files had eks-run.sh's header lines on top. The headers were moved to `-stderr.txt`. | `p7-s7.md` deviation 7 | – |
| 19 | 1 Dec 2026 (session 7) | Runs 8 to 14 did not fit and went to session 8. | `p7-s7.md` Section 1 | – |
| 20 | 2 Dec 2026 (session 8) | Part B's cluster list was not run: `eks-up.sh` was already running (pid 60514) when ROUTE CHECK came. | `p7-s8.md` deviation 1 | correction 31.6 |
| 21 | 2 Dec 2026 (session 8) | About 7 h passed between ROUTE CHECK and the next message. `cold-start.txt` holds two Ready lines that day (03:26:30Z, 10:00:20Z). Neither was observed live. | `p7-s8.md` deviation 2, addendum A.4 | – |
| 22 | 2 Dec 2026 (session 8) | E = 14:13Z, read from "e is 4 hours" at 10:13:02Z. | `p7-s8.md` deviation 3 | correction 33.4 |
| 23 | 2 Dec 2026 (session 8) | EKS READY was detected (34.2). `eks-up.sh`'s last lines and exit code were not seen. | `p7-s8.md` deviation 4 | correction 34.2 |
| 24 | 2 Dec 2026 (session 8) | Stretch run 11 was aborted by the pre-run gate after a link reset killed `freeze-kill.sh --check`'s exec stream. A harness defect then exited 127 and left no record. The session stopped under 14.4, and stretch runs 11 to 14 did not run. | `p7-s8.md` deviation 5, Section 7 | 14.4; fixed by correction 38 |
| 25 | 2 Dec 2026 (session 8) | `cp-ctl.sh status` files with header lines, moved to `-stderr.txt` as in session 7. | `p7-s8.md` deviation 6 | – |
| 26 | 2 Dec 2026 (session 8) | The Docker end check used `pgrep -f`, which D273 had retired. | `p7-s8.md` addendum A.1 | D273 |
| 27 | 2 Dec 2026 (session 8) | The first `eks-down.sh` ran into E. The lab session ended at 14:13Z mid-destroy, and the state was not saved. Teardown was recovered in the next lab session (cluster not found 17:35:51Z; LEFTOVERS: NONE 17:36:17Z). The user's recovery steps are in A.5. | `p7-s8.md` Section 9, addendum A.5 | correction 38.3 (addendum) |
| 28 | 3 Dec 2026 (session 9) | `eks-up.sh` started (02:38:17Z) before `LIST CLEAR`. Part B's cluster list showed `["fyp"]`; Claude Code stopped and told the user. The reply was read as going on. The user confirmed on 3 Dec: they started `eks-up.sh` at about 02:38Z, before PART A DONE, because they were heading out; the cluster was new (`p7-s9.md` addendum A.3). | `p7-s9.md` deviation 1, addendum A.3 | D347 (the list's form) |
| 29 | 3 Dec 2026 (session 9) | One Part B route read was under the 100 KB/s floor (3 KB/s, timeout). A second pair gave 287 and 297 KB/s. No ruling came; the reply was read as going on. | `p7-s9.md` deviation 2 | – |
| 30 | 3 Dec 2026 (session 9) | E = 06:35Z, from "about 3.75 hours remaining" at 02:50:43Z, rounded down. | `p7-s9.md` deviation 3 | – |
| 31 | 3 Dec 2026 (session 9) | EKS READY was self-detected after `EKS READY: NOT SEEN`. `eks-up.sh`'s last lines and exit code were not seen. | `p7-s9.md` deviation 4 | correction 34.2 |
| 32 | 3 Dec 2026 (session 9) | The readiness forms (`pgrep -af '[e]ks-up\.sh'`; lab_guard `aws eks` describe forms; `kubectl --kubeconfig ~/.kube/fyp-eks --context fyp-eks get nodes -o wide`) have no allow rule in any settings file, and ran without a refusal. Read-only on 3 Dec (46.4): **no `permissions` allow rule and no `defaultMode` in any settings file Claude Code loads.** `~/.claude/settings.json` holds only `theme` and `autoMode`; `~/.claude/settings.local.json`, `.claude/settings.json` and `.claude/settings.local.json` do not exist. The session ran in **auto mode** (the permission mode the harness reported for this conversation; no file sets it). Auto mode's allow list, `~/.claude/settings.json:31-35`, is `$defaults` (:32), `Bash(kind get clusters:*)` (:33), `Bash(kubectl get:*)` (:34), `Bash(helm list:*)` (:35). None names the forms as written (the kubectl form puts `--kubeconfig` before `get`). So they ran under auto mode's own judgement, not a named rule. | `p7-s9.md` deviation 5; this row | – |
| 33 | 3 Dec 2026 (session 9) | `cp-ctl.sh status` files with header lines, moved to `-stderr.txt` as in sessions 7 and 8. | `p7-s9.md` deviation 6 | – |
| 34 | 3 Dec 2026 (session 9) | WSL clock drift: the bootstrap's wall clock ran 10.4% ahead of monotonic, and was 1.3 to 5.0 s off S3's Date header. It affects host timings only. | `p7-s9.md` deviation 7, item 10 | – |
| 35 | 3 Dec 2026 (session 9) | Claude Code did not observe the teardown; the user supplied it: cluster not found 11:39:44Z (apply 436.9 s, 13 destroyed), LEFTOVERS: NONE at 11:40:02Z. The Docker end check waited for that line (correction 41), then ran at 11:55:58Z and again at 11:57:09Z (46.1); both matched the start. | `p7-s9.md` Section 1, addendum A.1 | correction 41, 46.1 |
| 64 | 2 Dec 2026 (session 8) | `destroy.txt` holds a cluster-destroy line at 09:31:57Z (apply 442.9 s), between session 8's two `eks-up.sh` Ready lines (03:26:30Z, 10:00:20Z). Only `eks-down.sh:316` writes that file, and only after a typed `yes` at a terminal. No Claude Code tool call on 2 Dec ran `eks-down.sh`. The user does not remember running it then. Cause: **not established**. (Numbered 64 to keep rows 36 to 63 as cited.) | `docs/writeup/session-ledger.md`, note on session 8; `docs/evidence/p5-s1/destroy.txt` line 16 | correction 46.8b |

## 2. Stop D (`p7-d.md`)

`p7-d.md` has no section headed "Deviations". Its points that departed from or read past the brief's text are its decisions taken alone (Section 6, items 1 to 30). Its rulings and overrides are listed below them.

| # | Date | What happened | Where recorded | Decision ID |
|---|---|---|---|---|
| 36 | 1 Dec 2026 | Decisions taken alone 1 to 10 (interim 1): one loader; calibration scenarios and unusable references feed no cell; lead time rounded half up; clock bound from node-clock-check; earlier sessions' steady levels quoted; D328's empty-history pass detected from the run record; crash's crossing − freeze equals its time from injection; the trade-off plot's axes; replay lag on run plots; D338 leaves out anchor-placed lines. | `p7-d.md` Section 6, items 1 to 10 | D302, D316, D328, D338, D340 |
| 37 | 2 Dec 2026 | Decision 11 (D340 counts any act before the freeze, or any act when there is no freeze) was superseded by correction 44.2. | `p7-d.md` Section 6, item 11 | D340 (correction 44.2) |
| 38 | 2 Dec 2026 | Decisions 12, 13 and 16: a later promotion's lock line comes after the previous promotion's row; an anchor-placed act is not judged; 31.4's recovery is the wrapped end point. | `p7-d.md` Section 6, items 12, 13, 16 | correction 31 |
| 39 | 2 Dec 2026 | Decision 14 (the frozen gap does not end at the thaw) was superseded by correction 37.1. | `p7-d.md` Section 6, item 14 | D344 (correction 37.1) |
| 40 | 2 Dec 2026 | Decision 15 (a refusal followed by an act is timed at the act) was superseded by correction 37.2. | `p7-d.md` Section 6, item 15 | D345 (correction 37.2) |
| 41 | 2 Dec 2026 | Decision 17: interim 3 ran on sessions 6 and 7 together. | `p7-d.md` Section 6, item 17 | – |
| 42 | 3 Dec 2026 | Decisions 18 to 22 (interim 4): the thaw stamp; a refused crossing's later act gives no D340 point; D340's rows; Section 9 regenerated over 28 runs; a TP is "after the freeze" when crossing − freeze_before > 0. | `p7-d.md` Section 6, items 18 to 22 | D340, D341, D345 (correction 37) |
| 43 | 3 Dec 2026 | Decisions 23 to 30 (final):<br>• 44.2's "failed scenario" is read as FAILS.<br>• FP cost is the whole run's transfers and the disruption window.<br>• Every survived reference's cost is listed.<br>• 44.3's "every θ" is covered by the live-θ listing, grid ranges and per-reference maxima.<br>• "At the freeze" is counted separately.<br>• 44.4's Fe window ends at the freeze or the fault end.<br>• The final run covers sessions 6 to 9.<br>• Session 8's run 11 has no matrix line. | `p7-d.md` Section 6, items 23 to 30 | D340, D341 (correction 44) |
| 44 | 3 Dec 2026 | Two replay checks fail and the live result wins: s8 run 9 (`9132`) at 0.50, s8 run 7 (`4332`) at 0.75. The matrix keeps the replay's counts. | `p7-d.md` Section 9, replay checks (lines 701, 706) and validation (line 799) | D303, D339 |
| 45 | 1 Dec 2026 | θ 0.00 and 0.01 are shaded as "would act before the fault" (highest pre-injection score 0.010892). | `p7-d.md:422`, analysis overrides | D338 |

## 3. Brief corrections after the freeze that changed a rule

The freeze is brief Section 10, "1 Dec 2026, the freeze" (`p7-freeze.md`, tag `p7-score-freeze`). Corrections that only set an evidence step (16, 25, 32, 39) or approve a run list (18, 27, 35, 42) are not listed: they change no rule.

| # | Date | Correction | What it changed | Decision ID |
|---|---|---|---|---|
| 46 | 1 Dec 2026 | 15 (at the freeze) | `history_captured` passes on an empty array at timeline 1. Every launch is the bare command in the foreground. No timers; clock checks before every launch. | D328 |
| 47 | 1 Dec 2026 | 17 | Session rules for session 6: W 13 min for a 300 s run, no fallback, `eks-cal-1` for every run, evaluation runs not repeated. | – |
| 48 | 1 Dec 2026 | 19 | The designated leader is the member in us-east-1b. Otherwise stop before run 1. | D330 |
| 49 | 1 Dec 2026 | 20 | Steady-level watch after every run. Stop if runs 1 and 2 both fail validity. | – |
| 50 | 1 Dec 2026 | 21 | Session 6 only: patroni-1 designated, replacing item 8.2. | D330 |
| 51 | 1 Dec 2026 | 23 | Stop D started, with rulings on live acts, lead time and ties. | D335, D336, D337 |
| 52 | 1 Dec 2026 | 24 | Rulings on the grid's low end, live wins, proactive MTTR and fault end. | D338, D339, D340, D341 |
| 53 | 1 Dec 2026 | 26 | R is 13 or 14 min, rising to W + 1 after a longer run. Launches with the background option. | D333 |
| 54 | 1 Dec 2026 | 28 | The us-east-1b member is designated without a stop when placement allows. | D334 |
| 55 | 1 Dec 2026 | 30 | Session 7 only: Part B's cluster list waived; read-only identity checks before Part C. | – |
| 56 | 2 Dec 2026 | 31 | Stop D rulings:<br>• no bound on a survived reference's crossing;<br>• a treat run's detection and the frozen gap;<br>• a gate-refused crossing;<br>• each act's own cost. | D301, D335 |
| 57 | 2 Dec 2026 | 33 | Hard stop E − 20 min; safe state by E − 5; teardown deferred to the user; R from the longest W + 1. | D348 |
| 58 | 2 Dec 2026 | 34 | Unattended rules for session 8: readiness forms, no bare `aws`, teardown deferred. | – |
| 59 | 3 Dec 2026 | 37 | D344's frozen gap also ends at the thaw. A refused crossing is timed at its first `skip_gate` line. Interim 4 over sessions 6 to 8. | D343, D344, D345, D346 |
| 60 | 3 Dec 2026 | 38 | A gate abort writes a record that Stop D excludes; one gate retry. | – |
| 61 | 3 Dec 2026 | 40 | Session 9 rules: `SAFE STATE` line, R from 17.1 min, gate under correction 38. | D352 |
| 62 | 3 Dec 2026 | 41 | Unattended for session 9. The Docker end check waits for the user's LEFTOVERS: NONE. | – |
| 63 | 3 Dec 2026 | 44 | D340's points come only from scenarios expected to fail. TPs against the freeze for both failing scenarios; predictions against outcomes; Stop D outputs backed up before any overwrite. | D340 |
