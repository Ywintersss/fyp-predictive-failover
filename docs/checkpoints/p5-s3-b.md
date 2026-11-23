# P5-S3 Stop 2: Phase B, kind rehearsal on `fyp`

Date: 23 Nov 2026, 11:08 to 11:30Z. Approved in advance and run unattended
(corrections 15 and 21). Every check passed. Times are kind timings, not
measurements (D59). On kind the WSL wall clock stepped during every run
(clockwatch 8 to 17 steps per run): the start-anchor cross-checks are flagged
"ABOVE 5 ms", and the D224 near-offset values are the ones used.

## Before Phase B: corrections 16 to 21

| Item | Commit | Result |
|---|---|---|
| brief Section 10 corrections 16 to 21 | `5ca916e` | recorded |
| 17: Chaos Mesh rollout waits 600 s | `1ed6fe7` | done |
| 18: envelope judged on EKS | `d76c724` | with `FYP_TARGET=eks`, `crash check, envelope` FAILs on anything but `ENVELOPE: OK`. That covers INVALID and NONE as stated; NOT COMPUTED and UNCHECKED fail too, the safer reading. Such a run exits non-zero and is marked "does not count as one of the candidate's three". On kind it is printed only |
| 19: rows by id | `d76c724` | item 6 confirmed first: every recorded run, on kind and EKS, starts from `transactions=0` after its reset; uuid text is lower-case 8-4-4-4-12 on both sides. `lib/row_identity.py`; verdict `step 7 check, rows by id` with `data_loss=` in every mode, and `data_loss = n` appended to a crash run's envelope. Tests `tests/row-identity/run.sh` ALL PASS (`c19-row-identity-tests.txt`). Read-only on `fyp` against run daec: digests equal on the first exec, 10413 ids; with another run's acks, the fetch ran in 6 chunks and failed as it should (`c19-row-identity-fyp-daec.txt`) |

## Exit checks

| # | Check | Verdict | Evidence |
|---|---|---|---|
| start | Docker rule; `kubectl --context kind-fyp get pods -A` | engine `docker-desktop \| Docker Desktop`, proxy PID 1851, `fyp` only, kind-fyp `https://127.0.0.1:37191`; data, wallet, monitoring, experiment and ingress all Running | `b-docker-rule.txt`, `b-stack-before.txt` |
| 4 | `chaos-mesh-install.sh` on `fyp`; `freeze-kill.sh --check` and `--drill patroni-0` | PASS: sha256 matched, `RENDER: OK`, installed and rolled out in about 1 min, `WEBHOOK: OK`, `DIGESTS: MATCH`; controller on fyp-worker, a daemon on each worker. `CHECK: PASS`; drill: freeze confirmed, killed 5 s later, streaming again after 17.5 s, `DRILL: PASS`; patroni-0 restartCount 3 to 4 (expected) | `b-c4-chaos-mesh.txt`, `chaos-mesh-kind-*.txt`, `b-c4-check-drill.txt` |
| 5 | `EV_TAG=p5s3kind loadgen-run.sh steady 60`, bootstrapped settings | PASS: Patroni settings absent from `/config` (defaults); run `r-20261123T111054Z-a870`; exit checks 1, 3, 4, 5 PASS; step 7 PASS; `STABLE: PASS (leader patroni-1, timeline 5)`; `ROWS BY ID: PASS` (2131 ids), data loss 0 | `20261123-111040-p5s3kind-loadgen-steady.*` |
| 6 | `EV_TAG=p5s3kind loadgen-run.sh switchover 300` | PASS: run `r-20261123T111427Z-88aa`; `issue_t_s` 120.546 s; 70 transfer 503s from 121.641 to 123.441 s, first ack after 123.461 s, longest ack gap 1.84 s; exit checks 2, 3, 5 and step 7 PASS (the report's own exit check 1 is steady-only); `ROWS BY ID: PASS` (10461). `issue-time.txt` has step 2's form: the same 10 lines and keys as 0e96's, differing only in the node name and kind's "ABOVE 5 ms" flags | `20261123-111413-p5s3kind-loadgen-switchover.*` |
| 7 | `patroni-config.sh C3` (11:21:53Z), then `EV_TAG=p5s3kind loadgen-run.sh crash 300` | PASS, every crash verdict. Run `r-20261123T112218Z-0b32`: freeze of leader patroni-0 at +120.017 s, confirmed 4 ms after the write; promotion of patroni-2 at 11:24:43.659 (history), 7.389 s before the kill; old member back as a streaming replica on TL7 (TL6 at the freeze), rejoin line 11:25:01.296. Exit check 2, failover happened, old member back, failures explained (window 111.122..154.681 s, 867 transfer 503s and 25 read 503s, nothing outside), transfer rows match, money, services, recovered: PASS. `ROWS BY ID: PASS` (9664 ids), data loss 0. `${EV}.envelope.txt` complete, `ENVELOPE: OK` | `20261123-112205-p5s3kind-loadgen-crash.*` (fault, issue-time, patroni/, envelope, row-ids) |
| 8 | `candidate-summary.sh C3 2026-11-23T11:21:53Z` | PASS: one change (TL6 to TL7, patroni-2) explained 22.991 s after the freeze; `SPURIOUS: 0` | `candidate-C3-20261123T112944Z.txt` |
| 9 | `patroni-config.sh C0` on `fyp` | PASS: REST `/config` on 3 members, etcd key 30/10/10, lease `TTL(30s)`; leader patroni-2, both replicas streaming on TL7. `fyp` runs Patroni's default timing for the meeting 2 reruns | `patroni-config-C0-20261123T112953Z.txt` |
| end | Docker rule | unchanged; `~/.kube/config` md5 unchanged | `b-docker-rule.txt` |

## Kind envelope figures (kind timings, not measurements; C3, one run)

| Figure | Value |
|---|---|
| envelope (freeze to the first ack sent after the confirmed freeze, done) | 23.720 s |
| MTTR (first non-ack's done to the envelope's end) | 21.715 s |
| disruption window (last ack before the freeze, done, to the envelope's end) | 23.723 s |
| cross-check, step 2's method, minus the envelope's end | 0.000 s (the same request) |
| estimate from V.1 | 22.1 to 23.1 s |
| promotion after the freeze (`t_s`) | 22.52 s |
| freeze to kill; confirmation gap | 30.381 s; 0.004 s |
| rejoin after the freeze (`t_s`) | 40.26 s |
| transfer non-acks | 867, all 503 `UPSTREAM_UNAVAILABLE` |
| data loss by id | 0 |

The envelope is 0.6 s above the estimate. Promotion came 22.5 s after the
freeze, against 21.4 to 22.3 s in V.1, so the path to the first new-leader
ack added about 1.2 s. On kind that includes a wall step of about 0.4 s (the
start anchor moved 466 to 935 ms during the run). Freeze-to-kill was 30.381 s
on the node's wall clock for a 30 s monotonic sleep; the same effect.

## State of `fyp` after Phase B

- Chaos Mesh 2.8.8 stays installed (P4): release revision 1, controller and
  three daemons Running.
- Patroni at C0, explicit 30/10/10 (P6), leader patroni-2, TL7.
- restartCount: patroni-0 is 5 (3 before; +1 drill, +1 crash kill); patroni-1
  and patroni-2 are 3.
- The database holds crash run 0b32's rows. The next run resets it.
- The evidence prefixes are `p5s3kind`.

## For Stop 2

- Tag `p5-s3-a-code` on this commit (annotated). The user pushes.
- Phase C (the EKS session) waits for the user.
- Carried items:
  - The lab timer rule is 165 min for two candidates (correction 20).
  - Bootstrap budget 10 min, now with Chaos Mesh and the drill.
