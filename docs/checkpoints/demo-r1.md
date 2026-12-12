# Demo console package R1: the recommend arm in demo-run.sh and demo-control

Stop report, 12 Dec 2026, Claude Code in WSL, infrastructure repository, worktree
`../fyp-predictive-failover-r1`, branch `demo/r1` (from main `1db13e2`). Prompt R1 of
`docs/briefs/CC_Prompts_Demo_Recommend.md` v1.0 with the user's rulings on Part A's list
(items 1 to 16). Covers Parts A to D. Part E (the pin) waits for `IMAGE BUILT`.

## 0. State

- `git worktree list` at the start (Part A): main `3582e74`, `../fyp-predictive-failover-i1`
  `7966014` [demo/i1]. Now: main `1db13e2`, i1 as before, `../fyp-predictive-failover-r1` [demo/r1].
- At the user's request, two commits on main before the worktree was made: `e3ca091` (plan v1.5) and
  `1db13e2` (the prompts file, in `docs/briefs/`).
- No docker, kind or kubectl command was run, so the Docker rule's checks and records do not apply
  (prompt, MORE RULES). No AWS, Cloudflare or Vercel call. Network: GitHub over SSH only, to read the
  contract's tags and for `uv lock` and `uv sync`.
- Commits: `demo-r1/1` `adf88a5` (demo-run.sh and its tests), `demo-r1/2` `9e0a333` (one test case),
  `demo-r1/3` `491f814` (demo-control 0.2.0), `demo-r1/4` (this report and its notes entry).
  No push, no merge, no tag.

## 1. What was built

### 1.1 demo-run.sh (Part B)

- `--arm recommend`: `cp-ctl.sh config log 0.25`, armed and read back as the other arms; after the run
  disarm and `log 1.0` as today. No change to the control plane or to the six leaf scripts.
- Observing: from the injection on, one background `cp-ctl.sh status` at a time, started once a second.
  The first `body.last_evaluation` of this run with `decision` `would_act` (log mode, not stale,
  score >= threshold: `loop.py:163-168`) and `wall_ns` at or after the injection raises the
  recommendation. Reading stops there.
- `offered_at` = the time the script saw it. `too_late` when `raised_at` or `offered_at` would be at or
  after injection + 35 s (ruling 8).
- `<dir>/decision` polled every 0.2 s, last look at the deadline + 0.3 s, then `expired`.
- approve: one fresh `/cluster` read; if another member leads, no switchover (ruling 9). Else
  `switchover.sh` without `--candidate`, in the background under `timeout -k 5 60`, output in
  `switchover.txt`. Its own process group, so the API's SIGTERM to the run's group does not reach it.
  `act` = the script's `host_wall_ns_issue`.
- `switchover` is `ok` when it exits 0, or when patronictl returned 0 and `/cluster` showed another
  leader before the cap (ruling 6). `demo-run.log` names the rule: `switchover ok: switchover.sh exit 0`
  or `switchover ok: patronictl returned 0 and patroni-N leads (switchover.sh exit N)`.
- Reporting: waits for a running switchover before the patronictl history read; `control-plane.jsonl`
  is fetched, the D386 lookup is skipped; `report.recommendation` is the final object or null, on this
  arm only.
- Abort and error trap: after the `resetting` line, a pending recommendation goes out once as `expired`
  and a running switchover is waited for, then the steps as before. Never a thaw.

### 1.2 demo-control 0.2.0 (Part C)

- Contract `contract-v0.6.0` (`fc76257`) in `pyproject.toml` and `uv.lock`; the lock changed in nothing
  else but the package's own version.
- Start accepts `recommend`; theta 0.25.
- `POST /api/demo/runs/current/decision`: 422, 429, 401, then ruling 10's order. 202 messages "Approval
  sent; the switchover starts in a moment." and "Decline sent.".
- The parser takes the `recommendation` line and replaces X1's; an invalid one is an ignored line.
  Cleared by the next accepted Start. A recommendation still pending when the script exits becomes
  `expired`, with a note in `demo-run.log` (ruling 11).
- `.github/workflows/demo-control-image.yml`: the self-check condition is `wallet_contract == "0.6.0"`.

## 2. Tests

| Suite | Before | After |
|---|---|---|
| `infra/scripts/tests/demo-run/run.sh`, offline | 83 PASS | 146 PASS |
| the same with `FYP_EVIDENCE` | 85 PASS | 148 PASS |
| golden files | 6 | 16 |
| `infra/demo` pytest | 166 passed | 215 passed |

- shellcheck (`-x`) and ruff clean. `uv lock --check` ok. `check-eks-values.sh` PASS in Part A.
- The 83 existing cases and the six golden files are unchanged.
- The seam test replays all 16 golden files through the API; every recommendation line validates as
  `wallet_contract.models.demo.Recommendation` of contract v0.6.0.
- The demo-run suite takes about 4.5 min (was about 1.5 min).
- The two hang cases use a scratch copy of demo-run.sh with the 60 s cap shortened to 6 s.

**Not tested here:** anything against a cluster. `switchover.sh` under the 5 ms fault has no measured
time. The test fake uses fixed times (new leader 2.5 s after the issue, complete at 4.3 s); they say
nothing about the real duration under the fault. R3 sees it on kind; E1 measures it from the pod on EKS.

## 3. Deviations

1. Rulings 2 to 16 of the user on Part A's list, as applied above.
2. Added: an `error` line when the decision file holds neither word (nothing is done), and one when no
   evaluation could be read in the whole window (it would otherwise look like "stayed below 0.25").
3. Added: a run folder that already holds `decision` is refused, as with `inject` (ruling 16).
4. If the script itself is killed while an approved switchover runs, X1 keeps `approved` with
   `switchover` null. Ruling 11 covers `pending` only. A normal abort or error does not end this way.
5. `timeout -k 5`: a switchover.sh that ignores SIGTERM at 60 s is killed at 65 s.

## 4. For the user: merge and push

```
cd /home/shawn/projects/fyp-predictive-failover
git merge --no-ff demo/r1 -m "Merge branch 'demo/r1': the recommend arm in demo-run.sh and demo-control 0.2.0"
git push origin main
```

- The push also carries the 8 commits main is ahead of origin/main (wallet-services 0.2.2 pins, I1's
  report, the ch5 extract, plan v1.5, the prompts file).
- CI: only `demo-control-image` runs. Tag `0.2.0-<first 7 of the pushed commit>`. The job summary gives
  the index digest ("pin this").
- Then: `IMAGE BUILT <tag> <index digest>`.

## 5. Facts for the next package (R2 and R3)

### 5.1 The recommendation lines, one golden run per outcome (injection 03:20:39.000Z)

Approved, switchover done (`recommend-approve.jsonl`):
```
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"pending","decided_at":null,"switchover":null}}
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"approved","decided_at":"2026-12-03T03:20:59.000Z","switchover":null}}
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"approved","decided_at":"2026-12-03T03:20:59.000Z","switchover":"ok"}}
```
Approved, switchover failed (`recommend-switchover-failed.jsonl`; an `error` line comes before the last):
```
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"pending","decided_at":null,"switchover":null}}
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"approved","decided_at":"2026-12-03T03:20:56.000Z","switchover":null}}
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"approved","decided_at":"2026-12-03T03:20:56.000Z","switchover":"failed"}}
```
Declined (`recommend-decline.jsonl`):
```
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"pending","decided_at":null,"switchover":null}}
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"declined","decided_at":"2026-12-03T03:20:57.000Z","switchover":null}}
```
Nobody decided (`recommend-expired.jsonl`):
```
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"pending","decided_at":null,"switchover":null}}
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:20:53.588Z","offered_at":"2026-12-03T03:20:54.000Z","score":0.2929,"theta":0.25,"deadline":"2026-12-03T03:21:09.000Z","state":"expired","decided_at":null,"switchover":null}}
```
Too late (`recommend-too-late.jsonl`):
```
{"type":"recommendation","recommendation":{"raised_at":"2026-12-03T03:21:15.000Z","offered_at":null,"score":0.2929,"theta":0.25,"deadline":null,"state":"too_late","decided_at":null,"switchover":null}}
```
Score stayed below 0.25 (`recommend-none.jsonl`): no line, no `recommended` milestone,
`report.recommendation` null.

### 5.2 Times to expect

- `raised_at` to `offered_at`: up to 1 s of poll, plus about 0.35 s for the status exec (I1's logs, kind),
  plus up to 0.2 s: about 0.4 to 1.6 s on kind. EKS from the pod: not measured.
- The control plane evaluates every 5 s, so a crossing is raised up to 5 s after the score could have
  reached 0.25.
- The decision file to `decided_at`: at most about 0.2 s, plus a `/cluster` read in progress.
- The switchover without the fault, from its issue. kind in-cluster (I1, 6 switchovers): patronictl
  returns after 2.50 to 2.82 s, complete after 4.30 to 5.44 s. EKS from the laptop (24 gate
  switchovers): 4.68 to 10.83 s and 5.41 to 10.86 s.

### 5.3 What R3 should watch

1. A second press answers 409 "A decision was already sent." at any time while the run is held, also
   after the script took the decision and after the deadline. After the run: "No recommendation is
   waiting for a decision."
2. After a 202, X1 still says `pending` until the script takes the file (about 0.2 s).
3. An approval near the deadline can still be waiting for the old leader to stream when the freeze comes
   at injection + 45 s. `switchover.sh` then asks the frozen member first, without a time limit, and
   ends at the 60 s cap; X1 shows `approved` with `switchover` null until then, and the second rule
   decides. Look for `switchover ok:` in `demo-run.log` and note which rule applied.
4. `switchover.sh`'s duration is in `switchover.txt` ("patronictl returned", "complete").
5. `act` arrives live on this arm, not in reporting as on the proactive arm.
6. The window uses wall time. A clock step of the WSL VM during it (seen on 15, 21 and 27 Nov and 5 Dec)
   would shorten or lengthen it.
7. `rbac-check-demo.sh` should still give 76 rows: no new permission.
8. New files in the run folder: `cp-status-observing.json` (the last evaluation read), `decision`,
   `switchover.txt`.

## 6. Requests to other packages

- R2: none beyond the contract. An `error` line becomes X1's `message`, so on a failed switchover the
  message names the reason while the card shows the addendum's text.
- The user, plan: Section 5.2 (the new route), 5.3 item 1 (the `recommendation` line and `recommended`),
  6 (the third arm) and 13.2 (R0 to R3) do not have the recommend arm yet.
