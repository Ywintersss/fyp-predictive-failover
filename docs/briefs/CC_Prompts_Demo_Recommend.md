# Demo console: the recommend arm (SR1), prompts R0 to R3

Version 1.0, 12 Dec 2026, "recommend mode" chat (FYP-Implementation project). Extends plan v1.5 (`claude/FYP_Part2_Demo_Console_Phase_Plan.md`) and register Vol 5 v1.3. The decisions below get register entries in v1.4; until then this file is their record. Where this file and plan v1.5 differ on the recommend arm, this file wins.

## 0. Decisions (pending register v1.4)

| ID | Decision | Why |
|---|---|---|
| D608 | Build SR1's recommend option as a third demo arm, `recommend`. The control plane is armed in `log` mode at threshold 0.25. demo-run.sh watches for the control plane's own crossing, offers it for approval through demo-control, and on approval runs the existing `switchover.sh`. The control plane image, `eks-cal-1` and every evaluation result stay untouched | `log` mode and `switchover.sh` already exist and already run from the pod. No new RBAC. SR1 moves from "recommend not built" to "built and shown working in the console, not evaluated" |
| D609 | Trigger and window. The recommendation is raised by the first non-stale evaluation at or after injection whose score reaches 0.25 (the moment `act` mode would have switched over). The window opens when demo-run.sh sees it and closes at min(offered + 15 s, injection + 35 s). A crossing at or after injection + 35 s is recorded as `too_late` and not offered. One recommendation per run. No decision by the deadline means nothing is done (`expired`), and Patroni handles any failure itself | At 0.25 the slow-then-crash references crossed at injection + 15.9 to 19.5 s and the freeze comes at + 45 s. Patroni ignores a switchover asked of a frozen leader (item 147), so the cap leaves about 10 s for the switchover to finish. "Do nothing" on timeout is the safe default and matches the practitioner who wanted approval every time |
| D610 | A recommend run shows the reactive recorded run of the same scenario beside it, with the reactive pack figures. No new ghost files | Declining is the reactive path, so the comparison reads directly: approve and beat the ghost, or decline and match it |
| D611 | Four packages: R0 contract v0.6.0 (additive), R1 infrastructure (demo-run.sh and demo-control in one session, image 0.2.0, pin as a separate commit), R2 frontend, R3 kind check with the user. Wallet services stay on 0.5.0. Go/no-go when R3 reports, at the latest 13 Dec 22:00 +08: on no-go the user reverts R1's pin commit and E1 runs on the 0.1.0 pins without recommend | Smallest set that changes every layer the arm passes through; the revertible pin protects E1 and the video |
| D612 | E1 and the video run in one EKS session, 13 or 14 Dec. E1 prompt v1.1 and the video run sheet follow R3 | Saves a lab session; E1 and the video are the last build items |

## 1. Spec addendum (the user commits it; Claude Code never edits spec files)

Append to `frontend/SCREENS.md` at the end of section 4.10, and commit on the application `main` as `docs: SCREENS 4.10 recommend arm (D608 to D610)`, before R2 starts. Paste it as written.

```
#### 4.10.x Recommend arm (D608 to D610)

1. Arm control: a third option, "Recommend (threshold 0.25)". Helper: "The control plane
   recommends a switchover when the health score reaches 0.25. Anyone with the key can approve
   or decline it within 15 seconds. If nobody decides, nothing happens and Patroni deals with
   any failure itself." While a recommend run is held, the disabled control shows "Recommend".

2. Recommendation card, between the phase card and the live chart. Shown when the arm of the
   held run is recommend.
   - Observing, no recommendation yet: "Waiting for the control plane's recommendation."
   - pending: title "Switchover recommended". Body "The health score reached {score}
     (threshold {theta}) {t} s after the fault." Countdown "{n} s left to decide".
     Buttons "Approve switchover" (danger) and "Decline" (secondary). No confirm dialog.
     Without an accepted key both are disabled with "Enter the demo key to decide."
   - approved: chip "Approved". "Approved {d} s after the recommendation." Then, by
     `switchover`: null "Switchover in progress.", ok "Switchover done.", failed "The switchover
     request failed. Patroni handles any failure itself."
   - declined: chip "Declined". "Declined {d} s after the recommendation. No switchover was
     made; Patroni handles any failure itself."
   - expired: chip "No decision". "Nobody decided within the window, so nothing was done.
     Patroni handles any failure itself."
   - too_late: chip "Too late". "The score reached {theta} {t} s after the fault, too close to
     the freeze to ask for approval. No recommendation was offered."
   - window closed and no recommendation: "The score stayed below {theta}, so no switchover
     was recommended."
   {t} is raised_at minus the injection; {d} is decided_at minus offered_at; {n} is the
   deadline minus now, corrected by the offset between X1's checked_at and the browser clock,
   whole seconds, never below 0.

3. Decision errors (X8): 409 DEMO_WRONG_PHASE, warning "The decision window has closed." plus
   the server's message. 401, 422 and 429 as on the other keyed routes.

4. Recorded run beside a recommend run: the reactive run of the same scenario, captioned
   "Recorded run: reactive arm (no approval)", with the reactive pack figures.

5. Report card, a row "Recommendation": "Approved after {d} s; switchover done",
   "Approved after {d} s; switchover failed", "Declined after {d} s", "No decision within the
   window", "Offered too late ({t} s after the fault)", or "None (the score stayed below
   0.25)". A second row "Raised" with "{t} s after the fault" when there is a recommendation.

6. Chart marker "Recommended" at raised_at.
```

## 2. Order of work

1. Now, in parallel: R0 (application, Windows) and R1 Part A (infrastructure, WSL).
2. R0 stops. The user merges `demo/r0` into `main`, pushes `main`, then the tag `contract-v0.6.0` (R0's report gives the commands), commits the spec addendum (Section 1), and tells R1 `TAG PUSHED`. Then R2 starts.
3. R1 stops. The user merges `demo/r1`, pushes, waits for the demo-control image build, then sends R1 `IMAGE BUILT <tag> <index digest>`. R1 commits the pin on `demo/r1-pin`; the user merges and pushes.
4. R2 stops. The user merges `demo/r2`, pushes, and checks that Vercel deployed the production domain.
5. R3 on kind with the user. Verdict GO or NO-GO by 13 Dec 22:00 at the latest.
6. Claude writes E1 v1.1 and the video run sheet from R1's and R3's reports.

Expected times: R0 about 1 h; R1 about 4 h plus the CI build; R2 about 3 to 4 h; R3 about 1 to 1.5 h.

---

## Prompt R0: contract v0.6.0 (application repository, Windows)

```
You are package R0 of the demo console work: contract v0.6.0 for the recommend arm.

COMMON RULES (demo console work)
1. Read docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md first: Sections 1, 2, 13 and 14, then the
   sections named for your package. Where the plan and the repository differ, stop and report.
2. Worktree: run `git worktree list` and record it. Create your worktree from main as the prompt
   says and work only inside it. Change only the files your package owns (plan Section 13.3).
   A change another package's file needs goes in your stop report under "Requests to other packages".
3. Commits `demo-<package>/N: <what>`, named paths only, never `git add -A` or `git add .`.
   No push. No merge. Tags only where the prompt says.
4. Never run terraform, eks-up.sh or eks-down.sh, never make an AWS, Cloudflare or Vercel call,
   never print a token or a key.
5. The kind lock (plan 13.4): only package A1 may touch the kind cluster fyp. Everyone else runs
   unit tests, static checks and offline tests only.
6. Plain ASCII in reports: straight quotes, no em or en dashes. Never write report prose.
7. You may use subagents for parts that touch different files. Two subagents never edit the same file.
8. Before changing anything, list every point where this prompt conflicts with the plan, the
   repository or itself, and wait for an answer. If there are none, say so and start.
9. End with a stop report at docs/checkpoints/demo-<package>.md: what was built, the tests and their
   results, deviations, "Facts for the next package", "Requests to other packages". Commit it alone,
   then stop and wait.

DOCKER RULE (check before any docker or kind command; step 1 as amended by D273)
1. Run `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` first. Do not
   touch the socket until it shows Docker Desktop is running. If it finds
   nothing, stop and ask the user to start Docker Desktop. Wait for the reply,
   then check again.
2. `docker info --format '{{.Name}} | {{.OperatingSystem}}'` must print
   "docker-desktop | Docker Desktop". Anything else: stop and report.
3. Repeat 1 and 2 before creating the sandbox and before deleting it. If the
   engine changed between checks, stop.
4. Never start, stop or restart Docker Desktop or any docker service. Never
   use sudo.
5. Record at the start and at the end: the engine name, `kind get clusters`,
   and the server address of kind-fyp in ~/.kube/config.
In the application repository (Windows), run no docker command at all. If something seems to need
one, stop and ask the user to turn on Docker Desktop; never use another Docker engine.

MORE RULES
- No script reads a terminal. A choice a script cannot make alone is a flag.
- No rebase, and never bring main into your branch yourself. If you need newer main, stop and ask.

THIS PACKAGE
The recommend arm (D608 to D611 in claude/CC_Prompts_Demo_Recommend.md, which the user can paste
if you need it) needs four additive contract changes. Plan Section 4 describes contract v0.4.0;
v0.5.0 (the user's name-search work, D607) is on main. This is v0.6.0 on top of it.

Repository: D:\Projects\FYP\fyp-predictive-failover-wallet-app. Worktree:
`git worktree add ../wallet-app-r0 -b demo/r0 main`, then work in D:\Projects\FYP\wallet-app-r0.
Node 24 through `eval "$(fnm env --shell bash)" && fnm use 24` before any npm command.
You own contract/** only, plus docs/dev-notes/demo-r0.md (CC-200 to CC-204) and one row in
docs/dev-notes/IMPLEMENTATION_NOTES.md if its index needs it. Do not touch frontend/ at all, not
even the generated schema.d.ts (package R2 regenerates it), and not the services pins.

Before your conflict list, report: the contract version on main and whether tag contract-v0.5.0
exists; the contract API's own version in app.py; the number guard's current count; which CI
workflows a change under contract/ triggers (by path filters) and whether any would build or
deploy something.

1. contract/wallet_contract/models/demo.py:
     DemoArm = Literal["reactive", "proactive", "recommend"]
     MilestoneKind: add "recommended" as the last member.
     RecommendationState = Literal["pending", "approved", "declined", "expired", "too_late"]

     class Recommendation(BaseModel):
         raised_at: AwareDatetime            # wall time of the evaluation that reached theta
         offered_at: AwareDatetime | None    # window opened; null for too_late
         score: float
         theta: float
         deadline: AwareDatetime | None      # min(offered_at + 15 s, injection + 35 s); null for too_late
         state: RecommendationState
         decided_at: AwareDatetime | None    # decision seen; null unless approved or declined
         switchover: Literal["ok", "failed"] | None   # approved only; null while it runs

     class DemoDecisionRequest(BaseModel):
         model_config = ConfigDict(extra="forbid")
         decision: Literal["approve", "decline"]

     DemoStatus gains   recommendation: Recommendation | None = None
     DemoReport gains   recommendation: Recommendation | None = None
     DemoReport.theta comment: 0.25 for proactive and recommend, null for reactive.
   No other model changes. No model_config change elsewhere.
2. app.py: a stub route (501) POST /api/demo/runs/current/decision with the required X-Demo-Key
   header and body DemoDecisionRequest, documented answers 202 DemoStatus, 409 DEMO_WRONG_PHASE,
   401, 429, 422, in the same style as the fault route. Bump the API's own version by one minor.
   No new error code.
3. The number guard: the two new float fields (score, theta); report the count before and after.
4. Tests: Recommendation valid for each state (too_late with offered_at and deadline null);
   naive datetimes refused; DemoDecisionRequest refuses an extra field and any other decision
   value; DemoStartRequest accepts "recommend"; a v0.4.0 DemoStatus and DemoReport payload
   without `recommendation` still validates; GhostRun still validates the four existing arms'
   files' shape; the new route in test_app.py's list. Every existing contract test passes; give
   counts before and after.
5. Version 0.6.0; export openapi.json; contract/README.md's install example to contract-v0.6.0.
6. Annotated tag contract-v0.6.0 on the commit that holds every change under contract/. No push.
7. Stop report: the exact commands for the user, in order (merge demo/r0 into main, push main,
   push the tag), and what CI will run on that push. "Facts for the next package": the generated
   openapi path, the new schema names R2 will see after `npm run gen:api`, and any frontend file
   that will stop typechecking because DemoArm widened (search frontend/src for Record<DemoArm,
   switch statements on arm, and arm literal unions; list file:line, change nothing).
```

---

## Prompt R1: demo-run.sh and demo-control for the recommend arm (infrastructure repository, WSL)

```
You are package R1 of the demo console work: the recommend arm in demo-run.sh and in the
Experiment Control API, then the image pin.

COMMON RULES (demo console work)
1. Read docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md first: Sections 1, 2, 13 and 14, then the
   sections named for your package. Where the plan and the repository differ, stop and report.
2. Worktree: run `git worktree list` and record it. Create your worktree from main as the prompt
   says and work only inside it. Change only the files your package owns (plan Section 13.3).
   A change another package's file needs goes in your stop report under "Requests to other packages".
3. Commits `demo-<package>/N: <what>`, named paths only, never `git add -A` or `git add .`.
   No push. No merge. Tags only where the prompt says.
4. Never run terraform, eks-up.sh or eks-down.sh, never make an AWS, Cloudflare or Vercel call,
   never print a token or a key.
5. The kind lock (plan 13.4): only package A1 may touch the kind cluster fyp. Everyone else runs
   unit tests, static checks and offline tests only.
6. Plain ASCII in reports: straight quotes, no em or en dashes. Never write report prose.
7. You may use subagents for parts that touch different files. Two subagents never edit the same file.
8. Before changing anything, list every point where this prompt conflicts with the plan, the
   repository or itself, and wait for an answer. If there are none, say so and start.
9. End with a stop report at docs/checkpoints/demo-<package>.md: what was built, the tests and their
   results, deviations, "Facts for the next package", "Requests to other packages". Commit it alone,
   then stop and wait.

DOCKER RULE (check before any docker or kind command; step 1 as amended by D273)
1. Run `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` first. Do not
   touch the socket until it shows Docker Desktop is running. If it finds
   nothing, stop and ask the user to start Docker Desktop. Wait for the reply,
   then check again.
2. `docker info --format '{{.Name}} | {{.OperatingSystem}}'` must print
   "docker-desktop | Docker Desktop". Anything else: stop and report.
3. Repeat 1 and 2 before creating the sandbox and before deleting it. If the
   engine changed between checks, stop.
4. Never start, stop or restart Docker Desktop or any docker service. Never
   use sudo.
5. Record at the start and at the end: the engine name, `kind get clusters`,
   and the server address of kind-fyp in ~/.kube/config.
In the application repository (Windows), run no docker command at all. If something seems to need
one, stop and ask the user to turn on Docker Desktop; never use another Docker engine.

MORE RULES
- No script reads a terminal. A choice a script cannot make alone is a flag.
- No rebase, and never bring main into your branch yourself. If you need newer main, stop and ask.
- This package runs no docker, kind or kubectl command at all; the Docker rule's checks are not
  needed, say so. The image is built by CI after the user pushes.

THE DESIGN (D608 to D611; the user can paste claude/CC_Prompts_Demo_Recommend.md Sections 0 and 1)
- A third arm `recommend`. preparing configures the control plane `log` at 0.25 (eks-cal-1 or the
  kind set as today), arms it as for the other arms, reads it back. Disarm and `log 1.0` after the
  run exactly as today. The frozen control plane image is not changed and nothing new is asked of it.
- In observing, alongside the existing once-a-second /cluster poll, read the control plane's latest
  evaluation. The recommendation is raised by the first non-stale evaluation whose own wall time is
  at or after the injection and which reaches 0.25 (the control plane's own would-act decision if
  status exposes it; else score >= theta, and say so). raised_at = that evaluation's wall time.
  - If raised_at >= injection + 35 s: one `too_late` recommendation, nothing offered.
  - Else offered_at = now, deadline = min(offered_at + 15 s, injection + 35 s), state pending.
  - Watch only until the first crossing or window_closed. One recommendation per run.
- Decision: the API creates <run_dir>/decision once (O_CREAT|O_EXCL), content `approve` or
  `decline` plus a newline. The script polls it every 0.2 s from offered_at, and reads it once more
  at deadline + 0.3 s. No file by then: `expired`, nothing done.
- approve: decided_at = when the script saw the file; emit milestone `act` at the moment the
  switchover request starts; run switchover.sh in the background so the /cluster poll and promotion
  detection go on; when it ends, switchover = ok (exit 0) or failed (anything else, or 60 s without
  an exit), plus an `error` line on failure. A failed switchover never makes the script exit 1.
  Candidate: none if switchover.sh can run without one (Patroni picks, as D263); if it requires one,
  pass the first replica in name order whose state is streaming, and record it in demo-run.log.
- decline: decided_at; nothing else.
- Output (plan 5.3 item 1): milestone `recommended` at raised_at when the recommendation is raised
  (also for too_late), and a new line type
    {"type": "recommendation", "recommendation": {<Recommendation>}}
  sent at every state change (offered, decided or expired, switchover finished). It must validate
  as wallet_contract Recommendation (contract v0.6.0).
- reporting: wait for a running switchover (60 s cap) before `window_closed` work that reads
  history; for the recommend arm skip the D386 act lookup (log mode writes no act lines) and keep the
  script's own act; report theta 0.25 and `recommendation` (the final object, or null if none was
  raised). Outcome by D300 unchanged: an approved switchover inside the window is a new leader in
  patronictl history, so failover or false_failover.
- Abort trap: if a switchover runs, wait for it (60 s cap) before the existing steps; if a
  recommendation is pending, send it once as expired. Everything else in the trap unchanged.
  Never thaw.
- Reset: unchanged; the switchback to the designated leader already covers a moved leader.

PART A. Offline, now. Report, then wait.
  1. `git worktree list`; main's state; plan v1.5 on main.
  2. With file:line: how `cp-ctl.sh status` shows the latest evaluation (score, would-act or
     decision field, its wall time, staleness, threshold, mode); whether the control plane in log
     mode at 0.25 marks an evaluation as would-act when the score reaches 0.25 (read
     infra/control-plane, no cluster); that `cp-ctl.sh config log 0.25` is accepted.
  3. switchover.sh: its arguments, whether --candidate is required, what it checks first (does it
     refuse while the control plane is armed?), whether it waits for the new leader, its exit codes,
     and the time its existing tests or the A4/I1 reports give for it in-cluster.
  4. demo-run.sh: the arm handling, the observing loop, the D386 act lookup, the report builder,
     the trap (file:line each). How many kubectl execs one observing second makes today and how many
     it will make with the evaluation read.
  5. infra/demo: where the arm reaches the runner and the threshold for status; the stdout parser;
     the inject route and its file handling; the contract pin (pyproject.toml, uv.lock); the
     package version; test counts.
  6. The image: what triggers .github/workflows/demo-control-image.yml (does a change only under
     infra/scripts/experiment/ rebuild?), the tag it produces, and how pin-image.sh pins it.
  7. Your conflict list. Then print `PART A DONE` and wait.

PART B. demo-run.sh (starts on the user's go after Part A; no contract needed).
  Worktree: `git worktree add ../fyp-predictive-failover-r1 -b demo/r1 main`.
  You own: infra/scripts/experiment/demo-run.sh, infra/scripts/tests/demo-run/**, infra/demo/**,
  .github/workflows/demo-control-image.yml (only if Part A shows it needs a path), and on branch
  demo/r1-pin the demo-control pins in infra/charts/demo-control/values-local.yaml and
  values-eks.yaml.
  - `--arm recommend` accepted; anything else refused as today.
  - Everything in THE DESIGN.
  - Tests with the existing fake kubectl: a recommend run on each scenario with approve, decline and
    expiry; too_late; no crossing before window_closed; a switchover that fails and one that hangs
    (60 s cap, with a shortened cap in the test); an abort while pending and while a switchover
    runs; a decision file arriving after the deadline (ignored); every stdout line valid JSON of a
    5.3 type, every recommendation line valid against a copy of the v0.6.0 model; golden files for
    the new runs. The 83 existing cases (85 with FYP_EVIDENCE) and the six golden files unchanged.
    shellcheck clean. Every suite's count before and after.

PART C. demo-control (after `TAG PUSHED` from the user).
  - Contract pin contract-v0.6.0 (pyproject.toml and uv.lock); package version 0.2.0.
  - Start accepts arm recommend; status theta 0.25 for recommend.
  - POST /api/demo/runs/current/decision, keyed, body DemoDecisionRequest. Order as the other keyed
    routes (422, 429, 401), then: 409 DEMO_WRONG_PHASE "No recommendation is waiting for a
    decision." unless the held status has recommendation.state == pending; 409 DEMO_WRONG_PHASE
    "The decision window is closed." when now >= deadline; 409 DEMO_WRONG_PHASE "A decision was
    already sent." when the file exists. Else create the file and answer 202 DemoStatus with
    message "Approval sent; the switchover starts in a moment." or "Decline sent.".
  - The parser takes the `recommendation` line (validated; an invalid one is an ignored line, as
    today) and replaces status.recommendation; `recommended` is a normal milestone. recommendation
    is cleared when the next Start is accepted and kept after the run like the report.
  - Laptop modes unchanged apart from passing the arm through.
  - Tests: every branch of the new route; the parser; a Start with recommend; a seam test of the
    parser against Part B's new golden files (as D392). Existing tests pass; counts before and
    after. ruff clean. `demo-control self-check` lists demo-run.sh as today.

PART D. Stop report docs/checkpoints/demo-r1.md and its implementation-notes entry
  (`## YYYY-MM-DD · DEMO-R1 · build`), committed together, then stop. Give the user the merge and
  push commands. "Facts for the next package" (R2 and R3): the exact recommendation lines from one
  golden run of each outcome; the expected time from raised_at to offered_at (one poll plus exec);
  the switchover's expected duration; anything R3 should watch.

PART E. On `IMAGE BUILT <tag> <index digest>` from the user: branch demo/r1-pin from the then
  current main, pin both values files with pin-image.sh, run infra/scripts/check-eks-values.sh,
  commit alone as demo-r1/N, report the commands, stop. This commit must be revertible on its own.
```

---

## Prompt R2: the console's recommend arm (application repository, Windows)

```
You are package R2 of the demo console work: the recommend arm in the console.

COMMON RULES (demo console work)
1. Read docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md first: Sections 1, 2, 13 and 14, then the
   sections named for your package. Where the plan and the repository differ, stop and report.
2. Worktree: run `git worktree list` and record it. Create your worktree from main as the prompt
   says and work only inside it. Change only the files your package owns (plan Section 13.3).
   A change another package's file needs goes in your stop report under "Requests to other packages".
3. Commits `demo-<package>/N: <what>`, named paths only, never `git add -A` or `git add .`.
   No push. No merge. Tags only where the prompt says.
4. Never run terraform, eks-up.sh or eks-down.sh, never make an AWS, Cloudflare or Vercel call,
   never print a token or a key.
5. The kind lock (plan 13.4): only package A1 may touch the kind cluster fyp. Everyone else runs
   unit tests, static checks and offline tests only.
6. Plain ASCII in reports: straight quotes, no em or en dashes. Never write report prose.
7. You may use subagents for parts that touch different files. Two subagents never edit the same file.
8. Before changing anything, list every point where this prompt conflicts with the plan, the
   repository or itself, and wait for an answer. If there are none, say so and start.
9. End with a stop report at docs/checkpoints/demo-<package>.md: what was built, the tests and their
   results, deviations, "Facts for the next package", "Requests to other packages". Commit it alone,
   then stop and wait.

DOCKER RULE (check before any docker or kind command; step 1 as amended by D273)
1. Run `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` first. Do not
   touch the socket until it shows Docker Desktop is running. If it finds
   nothing, stop and ask the user to start Docker Desktop. Wait for the reply,
   then check again.
2. `docker info --format '{{.Name}} | {{.OperatingSystem}}'` must print
   "docker-desktop | Docker Desktop". Anything else: stop and report.
3. Repeat 1 and 2 before creating the sandbox and before deleting it. If the
   engine changed between checks, stop.
4. Never start, stop or restart Docker Desktop or any docker service. Never
   use sudo.
5. Record at the start and at the end: the engine name, `kind get clusters`,
   and the server address of kind-fyp in ~/.kube/config.
In the application repository (Windows), run no docker command at all. If something seems to need
one, stop and ask the user to turn on Docker Desktop; never use another Docker engine.

MORE RULES
- No script reads a terminal. A choice a script cannot make alone is a flag.
- No rebase, and never bring main into your branch yourself. If you need newer main, stop and ask.

THIS PACKAGE
Source of truth for the UI: the SCREENS.md section "4.10.x Recommend arm (D608 to D610)" that the
user commits on main before you start. If it is not on main, stop and ask. The decisions are D608
to D610 (claude/CC_Prompts_Demo_Recommend.md Section 0; the user can paste it).

Preconditions, checked first: tag contract-v0.6.0 is on main (R0 merged); demo/b2-f1 is merged
into main (if not, stop and ask: you touch the same files); the SCREENS addendum is on main.
R0's stop report (docs/checkpoints/demo-r0.md) lists the files that stop typechecking when DemoArm
widens; start from it.

Repository: D:\Projects\FYP\fyp-predictive-failover-wallet-app. Worktree:
`git worktree add ../wallet-app-r2 -b demo/r2 main`, then D:\Projects\FYP\wallet-app-r2.
Node 24 through `eval "$(fnm env --shell bash)" && fnm use 24` before any npm command.
Application rules: spec files read-only; no new dependency; inline SVG; no raw hex, no `dark:`,
no `Number(`.

You own, for this package: frontend/src/demo/** (not accounts.ts), frontend/src/components/demo/**
(chip kinds, MILESTONE_SHORT_LABEL, markers), frontend/src/mocks/demoHandlers.ts,
frontend/src/api/schema.d.ts (regenerated only, by `npm run gen:api`), and
frontend/src/test/guards.test.ts only if one of its checks must learn the new route (say which and
why in the conflict list before touching it). Dev notes docs/dev-notes/demo-r2.md, CC-210 to CC-229.

Build:
1. `npm run gen:api`; fix every type error the wider DemoArm and the new fields cause, in owned
   files only.
2. X8 in client.ts: POST /api/demo/runs/current/decision with the key header and
   {decision: "approve" | "decline"}, the same freeze handling as X4 to X6 (D396). 202: show the
   returned DemoStatus at once. Errors as the addendum's item 3.
3. ControlsCard: the third arm option and its helper; Start sends arm "recommend".
4. A RecommendationCard in frontend/src/demo/, placed as the addendum says, with every state and
   string from item 2. Countdown from deadline with the checked_at offset, ticking once a second
   while pending, never below 0; buttons disabled at 0 and after a 202 until the next poll.
5. Recorded run and pack figures for recommend: the reactive ones of the same scenario (useGhostRun,
   report.ts FIGURE_ROW), with the caption from item 4.
6. ReportCard: the two rows of item 5.
7. MILESTONE_SHORT_LABEL "Recommended"; its marker drawn like the others.
8. Mock mode: a recommend run in demoHandlers with compressed phases; the mock decision route
   honours approve, decline, expiry and a 409 after the deadline. Key `demo` as today.
9. Tests: each card state and string; the countdown with a fake clock and a clock offset; X8's
   202 and each error; the arm control's three options and the disabled "Recommend" while a run
   is held; reactive ghost and figures for recommend; the report rows; the mock flow end to end.
   The existing suite, the typecheck and `npm run build` pass; counts before and after.

Stop report: the merge and push commands; that the push deploys Vercel's production domain from
main (as B1 set it up), and what the user checks there (the arm control shows three options,
`/demo` loads, mock mode untouched in production). "Facts for the next package" (R3): what the page
shows at each recommendation state, so the user knows what to press and when.
```

---

## Prompt R3: the recommend arm on kind, with the user (infrastructure repository, WSL)

```
You are package R3 of the demo console work: the recommend arm on kind, with the user present.
You hold the kind lock for this session.

COMMON RULES (demo console work)
1. Read docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md first: Sections 1, 2, 13 and 14, then the
   sections named for your package. Where the plan and the repository differ, stop and report.
2. Worktree: run `git worktree list` and record it. Create your worktree from main as the prompt
   says and work only inside it. Change only the files your package owns (plan Section 13.3).
   A change another package's file needs goes in your stop report under "Requests to other packages".
3. Commits `demo-<package>/N: <what>`, named paths only, never `git add -A` or `git add .`.
   No push. No merge. Tags only where the prompt says.
4. Never run terraform, eks-up.sh or eks-down.sh, never make an AWS, Cloudflare or Vercel call,
   never print a token or a key.
5. The kind lock (plan 13.4): only package A1 may touch the kind cluster fyp. Everyone else runs
   unit tests, static checks and offline tests only.
6. Plain ASCII in reports: straight quotes, no em or en dashes. Never write report prose.
7. You may use subagents for parts that touch different files. Two subagents never edit the same file.
8. Before changing anything, list every point where this prompt conflicts with the plan, the
   repository or itself, and wait for an answer. If there are none, say so and start.
9. End with a stop report at docs/checkpoints/demo-<package>.md: what was built, the tests and their
   results, deviations, "Facts for the next package", "Requests to other packages". Commit it alone,
   then stop and wait.

DOCKER RULE (check before any docker or kind command; step 1 as amended by D273)
1. Run `ps -eo pid,args | grep '[d]ocker-desktop-user-distro'` first. Do not
   touch the socket until it shows Docker Desktop is running. If it finds
   nothing, stop and ask the user to start Docker Desktop. Wait for the reply,
   then check again.
2. `docker info --format '{{.Name}} | {{.OperatingSystem}}'` must print
   "docker-desktop | Docker Desktop". Anything else: stop and report.
3. Repeat 1 and 2 before creating the sandbox and before deleting it. If the
   engine changed between checks, stop.
4. Never start, stop or restart Docker Desktop or any docker service. Never
   use sudo.
5. Record at the start and at the end: the engine name, `kind get clusters`,
   and the server address of kind-fyp in ~/.kube/config.
In the application repository (Windows), run no docker command at all. If something seems to need
one, stop and ask the user to turn on Docker Desktop; never use another Docker engine.

MORE RULES
- No script reads a terminal. A choice a script cannot make alone is a flag.
- No rebase, and never bring main into your branch yourself. If you need newer main, stop and ask.

RULES FOR THIS SESSION (where they differ from the rules above, these win)
A. You hold the kind lock (common rule 5 does not stop you). Every kubectl and helm command names
   the kind-fyp context. You never touch EKS; it is down.
B. The user runs demo-key.sh, tunnel-up.sh kind --other-unreachable-ok and tunnel-down.sh kind,
   and presses every console button on https://fyp-predictive-failover-wallet-app.vercel.app/demo.
   Say exactly what to press and when, then wait.
C. Never thaw a container, never create or delete a NetworkChaos, never run db-reset.sh,
   switchover.sh, freeze-kill.sh or cp-ctl.sh arm/disarm/config yourself (status and fetch are
   fine). No `loadgen start` (D604). If the API is not idle within 3 minutes of a run's exit, stop.
D. Operating rules D604: demo-fetch.sh kind --skip-existing before anything that replaces the
   demo-control pod; 60 s after an abort in preparing; the key only after X1 stops saying
   "No demo key is configured".
E. Evidence stays git-ignored; never commit it.

Worktree: `git worktree add ../fyp-predictive-failover-r3 -b demo/r3 main`. You own
docs/checkpoints/demo-r3.md and one entry in docs/implementation-notes.md. Scratch in /tmp/r3/.
Read: docs/checkpoints/demo-r1.md (all), demo-i1.md Sections 5 to 9, plan Sections 5, 6 and 15,
claude/CC_Prompts_Demo_Recommend.md Sections 0 and 1 (the user pastes it if it is not in the repo).

PART A. Checks, no change.
  1. Docker rule checks; git (main holds R1 and its pin commit; record both commits).
  2. kind state: helm revision and image of demo-control (expect 0.1.0-cdd5304 before the upgrade);
     loadgen 0.3.0; Patroni three members, one leader, two streaming; X1 idle; cp-ctl.sh status
     mode log, threshold 1.0, the kind parameter set; no NetworkChaos.
  3. Your conflict list, then wait for `GO`.

PART B. Upgrade demo-control on kind.
  1. demo-fetch.sh kind --skip-existing. Record the helm revision for a rollback.
  2. helm upgrade of the demo-control release with values-local.yaml from main (only the pin
     differs; show `helm get values` before and after), rollout status.
  3. Image digest equals the pin; `demo-control self-check` ok with contract 0.6.0; X1 idle;
     rbac-check-demo.sh kind PASS, 76 rows (33 allowed, 43 refused).

PART C. Tunnel and key: ask the user to run demo-key.sh new if they want a new key, then
  tunnel-up.sh kind --other-unreachable-ok. Watch X1 through the API server's service proxy once a
  second until the no-key message is gone; then the user enters the key and confirms
  "Key accepted". Check the page shows three arm options.

PART D. Five runs, in this order. The user picks the scenario and arm, presses Start, and presses
  Inject fault within 30 s of it opening. You watch X1 once a second until idle again.
  1. slow-recovers reactive (regression; expect no_failover). During observing the user presses
     nothing else; you send no decision. Probe: ask the user to note that no recommendation card
     appears.
  2. slow-then-crash recommend. When the card appears, the user waits until about 5 s are left,
     then presses Approve. Expect failover with a recovery near the proactive figure.
     Probe after the approval: the user presses Decline once (expect the 409 "A decision was
     already sent." or the closed-window message).
  3. slow-recovers recommend. The user presses Decline within 5 s. Expect no_failover, 0 failed.
  4. slow-then-crash recommend. The user lets the countdown run out. Expect expired, then a
     reactive failover near 19 s.
  5. slow-then-crash proactive (regression; expect failover as I1's 3.065 s).
  Per run record: every phase with phase_since; every milestone with at and t_inj_s; every
  recommendation state seen in X1 with its time; raised_at - injection; offered_at - raised_at
  (detection lag); deadline - offered_at; decided_at - offered_at; act - decided_at; promotion -
  act; switchover.sh's duration from demo-run.log; the report validates and its outcome, failed
  transfers and mttr_estimate_s; demo-run.log exit 0, no ignored stdout line, error lines listed;
  what the user saw (card, countdown, chips, report rows, chart marker, recorded run caption);
  demo-fetch.sh the folder. Note whether control-plane-0 and demo-control run on the same node
  (raised_at and offered_at come from two pods). Stop before the next run on gate_failed, error,
  a report that does not validate, an ignored stdout line, or a blocked state that does not clear.

PART E. Safe state: X1 idle; no NetworkChaos; cp-ctl.sh status log 1.0 with the kind set; Patroni
  healthy with the designated leader; L1 idle. Ask the user to run tunnel-down.sh kind.

PART F. Stop report docs/checkpoints/demo-r3.md with its implementation-notes entry
  (`## YYYY-MM-DD · DEMO-R3 · kind check`), committed together as demo-r3/1, then stop. Sections:
  state; Parts A to E; one table of the five runs; the recommendation timings; deviations; a
  verdict line `VERDICT: GO` or `VERDICT: NO-GO <reasons>` for E1 on the new pins; "Facts for E1
  and the video" (what the page shows when, the decision timings to expect, what to avoid);
  "Requests to other packages".

PART G. Only on `ROLLBACK` from the user: demo-fetch.sh kind --skip-existing, helm rollback of
  demo-control to the revision from Part B step 1, rollout status, self-check shows 0.1.0 and
  contract 0.4.0, X1 idle. Record it in a short addendum to the stop report, committed alone.
```
