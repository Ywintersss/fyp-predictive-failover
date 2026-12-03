# EKS session ledger, sessions 4 to 9 (P7 correction 45)

One row per EKS session. All times are UTC. Each fact is copied from the session's own record, and the sources are listed under the tables. "Not recorded" means the session's record does not hold the fact. "Not observed" means Claude Code did not see it happen.

Two kinds of Ready time appear below:
- **Cluster up:** the `eks-up.sh` Ready line in `docs/evidence/p5-s1/cold-start.txt` (apply-to-Ready wall time in brackets).
- **EKS READY:** when the session went on, either from the user's EKS READY message or self-detected.

## Times

| Session | Date | E (lab end) | Cluster up | EKS READY | Safe state | Teardown | LEFTOVERS: NONE |
|---|---|---|---|---|---|---|---|
| 4 (P6 Phase C) | 28 Nov 2026 | 17:09:20Z (from "about 3.5 hours remaining" at 13:39:20Z) | 13:36:23Z (990.1 s) | not recorded separately | read 15:42:34Z | start about 15:45Z; cluster not found 15:54:56Z (apply 558.9 s) | given, time not recorded (13 destroyed) |
| 5 (calibration) | 1 Dec 2026 | 05:47Z (from "about 3.75 hours remaining" at 02:02Z) | 02:11:54Z (875.8 s) | 02:13:46Z, self-detected | 04:31:51Z | not observed; supplied by the user: destroy began about 08:18:09Z, cluster not found 08:25:04Z (apply 413.0 s) | 08:25:22Z |
| 6 | 1 Dec 2026 | 12:54Z (09:18Z + 3.6 h) | 09:15:34Z (924.6 s) | 09:18Z | 11:58:49Z | about 12:04:21Z to 12:13:23Z (apply 540.3 s) | 12:13:40Z |
| 7 | 1 Dec 2026 | 17:51Z (about 14:36Z + 3 h 15 min) | 14:23:45Z (929.8 s) | about 14:36Z | 16:54Z | about 17:12:27Z to 17:22:31Z (apply 601.9 s) | 17:22:47Z |
| 8 | 2 Dec 2026 | 14:13Z ("e is 4 hours" at 10:13:02Z) | 03:26:30Z (837.9 s) and 10:00:20Z (864.1 s), neither observed live; a cluster-gone line at 09:31:57Z (apply 442.9 s) lies between them; cause not established (note below) | 10:13:54Z, detected | 12:51:34Z | first try ended 14:13:17Z, when the lab session ended mid-destroy; second try: cluster not found 17:35:51Z (apply 12.7 s, the one EIP left) | 17:36:17Z |
| 9 | 3 Dec 2026 | 06:35Z (from "about 3.75 hours remaining" at 02:50:43Z, rounded down) | 02:57:18Z (972.9 s) | 02:58:32Z, self-detected | 04:07:05Z | not observed; supplied by the user: about 11:32:26Z to 11:39:44Z (apply 436.9 s, 13 destroyed) | 11:40:02Z; Docker end check 11:55:58Z and 11:57:09Z, same as the start (`docker-desktop \| Docker Desktop`, `fyp`, `https://127.0.0.1:37191`) |

## Route, placement, runs and backups

| Session | Route speed (2 MB S3 range, us-east-1, WSL) | Placement (primary before every run; transaction service) | Runs | W (one run, launch to record) | Evidence backup | Manifest sha256 |
|---|---|---|---|---|---|---|
| 4 | 3.3 KB/s on the home line (Windows 2.9); 4.6 KB/s on the first hotspot; 732 KB/s on a second carrier | patroni-1, us-east-1c (leader; no designation then); transaction us-east-1a | 4: L, F5, F10, T (plus one aborted F10 launch, no run started) | not recorded as W; run L 14:49:42Z to 14:59:46Z | none recorded | none |
| 5 | 887 and 917 KB/s | patroni-0, us-east-1b (leader; no designation then); transaction us-east-1a | 9: Cal-S1, Cal-S2, Cal-F1, Cal-F2 (discarded, D327/D328), Rehearsals 1 to 3, Cal-F3, blip | 11.6 to 12.9 min (300 s run); 17.8 min (600 s run) | none recorded | none |
| 6 | 896 and 923 KB/s | patroni-1, us-east-1b, designated by correction 21 (patroni-0 was in us-east-1c); transaction us-east-1a | 11 (run 12 did not fit) | 11.4 to 12.4 min | `D:\Projects\FYP\Backup\p7-s6-20261201\` (asked for by correction 22.2; the copy exists with `p7-s6-20261201.sha256` beside it, 777 entries; no committed report records its count or re-hash; 77,540,150 bytes, 0 mismatches, as reported in the session 6 chat and recorded in register v1.13, Section 11.1, Pending row; no committed report holds them) | of `p7-s6-20261201.sha256`: `134b463d097d463121f0424f87a633b54b53341b9be596945558eddc15601b3b` (read from the D: file on 3 Dec) |
| 7 | 797 and 902 KB/s | patroni-2, us-east-1b, under correction 28 (D334); transaction us-east-1a | 7 (runs 8 to 14 did not fit) | 14.3 to 17.5 min | `D:\Projects\FYP\Backup\p7-s7-20261201\`, 532 files, 50,488,360 B, 0 mismatches | `d53b18a0…96663e` (full: `d53b18a0e6c4d763ce55ffe4600898462e4811be430e3c78ea33a6d03796663e`) |
| 8 | 865 and 816 KB/s | patroni-1, us-east-1b, under correction 28; transaction us-east-1a | 10 (stretch run 11 aborted by the pre-run gate; not a run) | 11.5 to 12.9 min (runs 1 to 9); 16.1 min (run 10) | `D:\Projects\FYP\Backup\p7-s8-20261202\`, 753 files, 70,741,496 B | `e62c5f34…fb40ca9` (full: `e62c5f34380991ea80bce2caaabac4ecd3e3b17997831a46aed872058fb40ca9`) |
| 9 | 3 KB/s (timeout) and 409 KB/s; second pair 287 and 297 KB/s | patroni-2, us-east-1b, under correction 28; transaction us-east-1a | 4 (stretch runs 11 to 14) | 12.2 to 13.4 min | `D:\Projects\FYP\Backup\p7-s9-20261203\`, 339 files, 28,307,040 B | `7a44a736077900f3fda47978673aa8a52ff50d31bb61adc6622b9041ea95e656` |

## Sources

- **Session 4:**
  - `docs/checkpoints/p6-c.md`: Section 1 (times), the session summary (route, LEFTOVERS) and its route table;
  - `docs/checkpoints/p7-s5.md` Section 10.2 (placement);
  - `docs/evidence/p5-s1/cold-start.txt` and `destroy.txt` (lines dated 2026-11-28).
- **Session 5:**
  - `docs/checkpoints/p7-s5.md`: the session summary, Section 1, the route table and Section 10.2;
  - `docs/evidence/p7-s5/unattended-log.md` (EKS READY 02:13:46Z);
  - `docs/checkpoints/p7-freeze.md` Section 6, item 4 (teardown, as the user supplied it);
  - `cold-start.txt` and `destroy.txt` (lines dated 2026-12-01T02:11:54Z and 08:25:04Z).
- **Session 6:**
  - `docs/checkpoints/p7-s6.md`: Section 1, deviations 1 and 3, the summary (W) and the route table;
  - `p7-s7.md:326`, which says session 6's backup has the same layout;
  - the D: manifest file.
- **Session 7:** `docs/checkpoints/p7-s7.md`: Section 1, deviation 2, line 41 (W), line 79 (route) and line 326 (backup).
- **Session 8:**
  - `docs/checkpoints/p7-s8.md`: Section 1, deviations 2 and 5, line 37 (placement), line 51 (W), line 86 (route), lines 372 to 374 (backup), Section 9 and addendum A.5 (teardown);
  - `destroy.txt` (lines dated 2026-12-02T09:31:57Z and 17:35:51Z).
- **Session 9:** `docs/checkpoints/p7-s9.md`: Section 1, deviations 2 and 3, line 32 (placement), line 37 (W), lines 70 and 71 (route) and lines 236 to 238 (backup), the Section 1 teardown rows (as the user supplied them); `destroy.txt` (line dated 2026-12-03T11:39:44Z).

## Note: the 2 Dec 09:31:57Z destroy line (correction 46.8b)

`docs/evidence/p5-s1/destroy.txt`, lines 15 to 17, read-only:

```
2026-12-01T17:22:31Z destroy_apply_wall_s=601.9 cluster_gone_wall_s=603.7 destroy_apply_mono_s=582.9 cluster_gone_mono_s=584.6 cluster_gone_utc=2026-12-01T17:22:31Z
2026-12-02T09:31:57Z destroy_apply_wall_s=442.9 cluster_gone_wall_s=444.9 destroy_apply_mono_s=442.1 cluster_gone_mono_s=444.1 cluster_gone_utc=2026-12-02T09:31:57Z
2026-12-02T17:35:51Z destroy_apply_wall_s=12.7 cluster_gone_wall_s=14.5 destroy_apply_mono_s=11.6 cluster_gone_mono_s=13.5 cluster_gone_utc=2026-12-02T17:35:51Z
```

`docs/evidence/p5-s1/cold-start.txt`, lines 18 to 21, the Ready lines on either side:

```
2026-12-01T14:23:45Z apply_to_ready_wall_s=929.8 plan_to_ready_wall_s=1524.5 apply_to_ready_mono_s=906.7 plan_to_ready_mono_s=1489.3 nat_created_to_ready_s=919.1 terraform=1.15.7 aws_provider=6.73.0
2026-12-02T03:26:30Z apply_to_ready_wall_s=837.9 plan_to_ready_wall_s=882.5 apply_to_ready_mono_s=769.7 plan_to_ready_mono_s=808.9 nat_created_to_ready_s=828.0 terraform=1.15.7 aws_provider=6.73.0
2026-12-02T10:00:20Z apply_to_ready_wall_s=864.1 plan_to_ready_wall_s=877.7 apply_to_ready_mono_s=861.0 plan_to_ready_mono_s=874.6 nat_created_to_ready_s=851.3 terraform=1.15.7 aws_provider=6.73.0
2026-12-03T02:57:18Z apply_to_ready_wall_s=972.9 plan_to_ready_wall_s=1021.9 apply_to_ready_mono_s=903.0 plan_to_ready_mono_s=947.0 nat_created_to_ready_s=958.5 terraform=1.15.7 aws_provider=6.73.0
```

So the line falls between session 8's two Ready lines: the first cluster was Ready at 03:26:30Z, a cluster destroy began about 09:24:32Z (09:31:57Z − 444.9 s) and was not found from 09:31:57Z, and a second cluster was Ready at 10:00:20Z.

**What can write such a line (read-only, 3 Dec):**
- **The only writer** in the repository is `infra/scripts/eks-down.sh:315-316` (`printf … >> "${EVID}/destroy.txt"`). `EVID` is `${REPO_ROOT}/docs/evidence/p5-s1` (`eks-down.sh:58`). `REPO_ROOT` is set relative to the script's own `lib/aws-lab.sh` (`lib/aws-lab.sh:42`).
- **What the line needs:** a `terraform apply` of the cluster root's destroy plan (`destroy_root`, `eks-down.sh:298`), after `confirm "Destroy cluster?"`. `confirm` (`lib/aws-lab.sh:169-177`) reads the answer from `/dev/tty` and answers "no" when there is no terminal. Then the cluster must stop being found (`eks-down.sh:299-306`).
- **No other path can write it:**
  - `eks-up.sh` never calls `eks-down.sh`. Its only `trap` (`eks-up.sh:43`) removes its work directory and plan files.
  - No other script calls `eks-down.sh`.
  - The test `infra/scripts/tests/eks-down/run.sh:61-74` copies `eks-down.sh` and `lib/aws-lab.sh` into a temporary repository, so its `REPO_ROOT`, and its `destroy.txt`, are there, not here.
- **So the scripts settle the path:** the line was written by `eks-down.sh` run from this checkout, with `yes` typed at a terminal, and the cluster then gone. They do not settle who ran it, or why.
- **Claude Code's transcripts:** on 2 Dec, no Claude Code tool call ran `eks-down.sh`. Six calls name it, all in text: brief and log appends, and report edits. In any case its Bash tool has no terminal, so `confirm` would answer "no".
- **The user does not remember running `eks-down.sh` then.**
- **Cause: not established.**
