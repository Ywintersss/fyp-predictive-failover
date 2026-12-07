# Demo console package A3: in-cluster mode for the shared scripts

Stop report, 7 Dec 2026, Claude Code in WSL, infrastructure repository.
Scope: plan Section 8, as ruled in the user's message of 7 Dec (plan v1.2 in
the Claude.ai project; `docs/plans/` on main is still v1.0, `aca70e9`).

## 0. Records

- Start: `git worktree list` gave `/home/shawn/projects/fyp-predictive-failover  db2e027 [main]`.
  On the user's instruction ("commit them, no need for a worktree") the plan
  (`aca70e9 docs: demo console phase plan v1.0`) and the context pass
  (`1f47971 demo/0: context pass`) were committed to main, and A3 was done on
  main in the main folder: no worktree, no `demo/a3` branch.
- Commits: `16472b9 demo-a3/1` (library and six scripts), `3a2a9b8 demo-a3/2`
  (tests), and this report alone. No push, no tag, no merge.
- No cluster, no docker, no kind, no AWS command in the work itself.
- Docker rule record. Start (same session, 06:02Z, before A3 began):
  `docker-desktop | Docker Desktop`; `kind get clusters`: `fyp`; kind-fyp
  server `https://127.0.0.1:37191`. End (08:28Z): the same three values.
- Untracked and not touched: `CLAUDE.md`.

## 1. What was built

### 1.1 `infra/scripts/lib/target.sh` (new)

- Sourced by the six scripts **only when `FYP_TARGET=incluster`**. kind and
  eks never read it (deviation 2).
- `fyp_incluster_check` returns 0 only when:
  1. `KUBERNETES_SERVICE_HOST` is set and not empty;
  2. `KUBECONFIG` is unset or empty;
  3. `$HOME/.kube/config` does not exist (deviation 3).
  Otherwise one line `ERROR: FYP_TARGET=incluster but ...; nothing done` on
  stderr and return 1; every script then exits 1.
- On success it sets `FYP_CONTEXT_LABEL=in-cluster` and exports `FYP_VALUES=eks`.
- No lab_guard, no aws, no kind, no `*.eks.amazonaws.com` check.
- Run directly instead of sourced: exits 2.

### 1.2 The six scripts

| Script | incluster behaviour | kind and eks |
|---|---|---|
| `cp-ctl.sh` | Target check first, before the tool check (deviation 4). No kind kubeconfig, no `kubectl config` read, no server check; `CONTEXT=in-cluster`. `fetch <run_id>` without a dest: exit 1 "fetch needs an explicit dest", nothing called | unchanged |
| `cp-ctl.sh` (all targets) | `REPO_ROOT="${FYP_REPO_ROOT:-$(git rev-parse --show-toplevel)}"`; with `FYP_REPO_ROOT` set, git is not in the tool list and not called | identical when `FYP_REPO_ROOT` is unset |
| `netchaos.sh` | No kind kubeconfig, no `kubectl config` read, no server check; create with `--validate=false` (EKS's flag); log headers end `context in-cluster, incluster`. `apply` and `delete` refuse (exit 1, nothing called) unless both `EV_TAG` and `EV_DIR_NAME` are given; `check`, `qdisc`, `kernel-check` need neither | unchanged; headers print `kind` or `eks` as before (now through `TARGET_NAME`) |
| `netchaos.sh` (all targets) | `REPO_ROOT` from `FYP_REPO_ROOT` when set; evidence goes to `${REPO_ROOT}/docs/evidence/${EV_DIR_NAME}/` | identical when unset |
| `freeze-kill.sh` | No kind kubeconfig, no `kubectl config` read, no server check; header ends `context in-cluster, incluster` | unchanged |
| `switchover.sh`, `pre-run-gate.sh`, `db-reset.sh` | No kind kubeconfig; prints `Kubernetes context: in-cluster` instead of reading the context | unchanged |

Header comments of all six name the new target. `scenario-run.sh`,
`loadgen-run.sh`, `eks-run.sh` and `lib/aws-lab.sh`: not changed.

## 2. Tests

### 2.1 New: `infra/scripts/tests/incluster/run.sh` (34 cases, all PASS)

`fake-bin/kubectl` logs every call on one line with the `KUBECONFIG` and
`FYP_VALUES` it saw, fails any `kubectl config ...` (exit 97), and passes the
call on to another suite's fake where one exists (cp-ctl, netchaos,
freeze-kill, pre-run-gate); it answers switchover `--dry-run` and db-reset
itself. `aws`, `kind` and `git` are fakes that log and fail.

| Group | Cases | What is shown |
|---|---|---|
| A refusals | 18 | each of the six scripts with `KUBERNETES_SERVICE_HOST` empty, with `KUBECONFIG` set, with `$HOME/.kube/config` present: exit 1, the ERROR line, no kubectl, aws, kind or git call |
| B one working call each | 6 | `cp-ctl.sh status` (with `FYP_REPO_ROOT`, git failing and not called), `netchaos.sh check`, `freeze-kill.sh --check patroni-1` (daemon exec made), `switchover.sh --dry-run`, `pre-run-gate.sh` (GATE: PASS), `db-reset.sh` (db-reset: PASS). Every kubectl call saw `KUBECONFIG` unset and `FYP_VALUES=eks`, no context was read, no aws, kind or git call |
| C destinations | 9 | `cp-ctl.sh fetch` without dest refused, nothing called; with a dest the file arrives there; `netchaos.sh apply` and `delete` refused with neither, only `EV_TAG`, only `EV_DIR_NAME`; `apply` with both creates with `--validate=false`, writes under `FYP_REPO_ROOT/docs/evidence/<EV_DIR_NAME>/`, header `incluster` |
| D library | 1 | `bash lib/target.sh` exits 2 |

### 2.2 Existing suites, before and after

`bash infra/scripts/tests/<suite>/run.sh`. "PASS lines" counts every output
line containing PASS (summary line included), because some suites print PASS
mid-line.

| Suite | Before: rc, PASS lines | After: rc, PASS lines |
|---|---|---|
| aws-lab | 0, 11 | 0, 11 |
| candidate-summary | 0, 16 | 0, 16 |
| copy-out | 0, 17 | 0, 17 |
| cp-ctl | 0, 53 | 0, 53 |
| cp-hook | 0, 38 | 0, 38 |
| cp-status | 0, 6 | 0, 6 |
| eks-down | 0, 152 | 0, 152 |
| eks-run | 0, 10 | 0, 10 |
| eks-up | 0, 4 | 0, 4 |
| fault-timing | 0, 13 | 0, 13 |
| freeze-kill | 0, 50 | 0, 50 |
| issue-time | 0, 11 | 0, 11 |
| issuer-record | 0, 27 | 0, 27 |
| link-probe | 0, 7 | 0, 7 |
| netchaos | 0, 51 | 0, 51 |
| pre-run-gate | 0, 10 | 0, 10 |
| prom-export | 0, 3 | 0, 3 |
| release-table | 0, 29 | 0, 29 |
| report-print | 0, 10 | 0, 10 |
| row-identity | 0, 24 | 0, 24 |
| scenario-run | 0, 86 | 0, 86 |
| secret-scripts | 0, 43 | 0, 43 |
| step7-verdicts | 0, 41 | 0, 41 |
| wallet-hook | 0, 17 | 0, 17 |
| incluster (new) | - | 0, 35 |

Byte-for-byte check: the full outputs of cp-ctl, netchaos, freeze-kill,
pre-run-gate, scenario-run, cp-hook, candidate-summary, issuer-record and
link-probe were diffed before against after, with temp paths, timestamps,
durations and clock stamps masked. cp-ctl, netchaos, pre-run-gate,
scenario-run, cp-hook, candidate-summary, issuer-record: 0 differing lines.
freeze-kill: 4 lines, which are PIDs and microsecond timings, plus its test C
printing `freeze-kill.sh` line numbers 366, 612, 586-625, now 381, 627,
601-640 (15 lines added above them). link-probe (not touched by A3): 2 lines
of measured KB/s.

shellcheck 0.9.0 (`shellcheck -x`): clean on the six scripts,
`lib/target.sh`, `tests/incluster/run.sh` and `tests/incluster/fake-bin/kubectl`.

## 3. Deviations

1. **No worktree, no branch.** On the user's instruction the work was done
   and committed on main in the main folder. Another Claude Code session (pid
   784) has this folder as its working directory; it changed none of A3's
   files (`git status` before each commit showed only A3's files and the
   untracked `CLAUDE.md`).
2. **The library is sourced only when `FYP_TARGET=incluster`.** The ruling
   said "sourced by all six scripts". An unconditional `source` breaks two
   existing suites, which copy the script alone into a temporary repository
   (`tests/cp-ctl/run.sh:39`, `tests/netchaos/run.sh:44`), against "every
   existing test passes unchanged". Sourcing it only for incluster keeps both
   rules and keeps kind and eks from ever reading it.
3. **Extra refusal: `$HOME/.kube/config` present.** kubectl with no KUBECONFIG
   reads `~/.kube/config` before its in-cluster configuration, so without this
   check an incluster call could reach whatever cluster that file names.
4. **cp-ctl.sh's target check runs before its tool check and git.** First
   version ran `git rev-parse` before refusing; the A-group tests caught it.
   kind and eks are unaffected (the block is a no-op for them).
5. **`FYP_REPO_ROOT` is honoured on every target, not only incluster**, in
   cp-ctl.sh and netchaos.sh, the only two of the six that use `REPO_ROOT`.
   Unset, kind and eks are unchanged.
6. **Refusal exit code is 1 in all six**, including db-reset.sh, whose own
   refusals exit 2.

## 4. Facts for the next package

1. Environment for the six scripts in a pod: `FYP_TARGET=incluster`,
   `FYP_REPO_ROOT=/opt/fyp`; `KUBECONFIG` unset; no `$HOME/.kube/config` in
   the image; `KUBERNETES_SERVICE_HOST` is set by the kubelet.
2. `netchaos.sh apply` and `delete` need `EV_TAG` (regex `^[a-z0-9]+$`, no
   dashes, e.g. `demo`) and `EV_DIR_NAME` (a path under `docs/evidence/`,
   slashes allowed, e.g. `demo/<run_id>`). Files land in
   `${FYP_REPO_ROOT}/docs/evidence/${EV_DIR_NAME}/` as
   `<EV_TAG>-delay-<ms>ms-<stamp>.yaml`, `...-apply.txt`, `...-delete.txt`.
3. `cp-ctl.sh fetch <run_id> <dest>` needs the dest in a pod; it creates the
   dest's folder. `status`, `config`, `arm`, `disarm` are unchanged.
4. `FYP_VALUES=eks` is exported only inside the six scripts (they source the
   library). A caller that needs it (A4's `demo-run.sh`) must set it itself or
   source `lib/target.sh` and call `fyp_incluster_check`.
5. Output markers: `Kubernetes context: in-cluster` (switchover, pre-run-gate,
   db-reset); netchaos and freeze-kill headers end `context in-cluster, incluster`.
6. **Not in-cluster capable:** `scenario-run.sh`, `loadgen-run.sh`,
   `gate-snapshot.sh`, `routing-check.sh`, `wallet-check.sh` and every other
   script. They treat any `FYP_TARGET` other than `eks` as kind and would try
   `kind get kubeconfig`. `demo-run.sh` must not call them.
7. None of the six scripts reads a values file. `values-eks.yaml` and the
   scenario files are A4's to read.
8. freeze-kill's issuer state stays in `/tmp/fyp-fk-<label>.out` inside the
   chaos-daemon pod on the target's node (unchanged); `--result` reads it back.

### 4.1 For A5: what the six scripts read and need at run time in incluster mode

Files, repository-relative (copy under `/opt/fyp` in the same layout):

| File | Used by |
|---|---|
| `infra/scripts/cp-ctl.sh` | itself |
| `infra/scripts/netchaos.sh` | itself |
| `infra/scripts/freeze-kill.sh` | itself (its in-container script is inline) |
| `infra/scripts/switchover.sh` | itself |
| `infra/scripts/pre-run-gate.sh` | itself |
| `infra/scripts/db-reset.sh` | itself |
| `infra/scripts/lib/target.sh` | all six, sourced from the script's own folder |
| `infra/scripts/lib/copy_out.py` | `cp-ctl.sh fetch` (`${FYP_REPO_ROOT}/infra/scripts/lib/copy_out.py`) |

Nothing else under the repository is read by these six. `demo-run.sh` (A4)
will add its own (scenario files, `values-eks.yaml`); A4's report should list
them.

Writable: `${FYP_REPO_ROOT}/docs/evidence/` (netchaos apply/delete; the plan's
`emptyDir` at `/opt/fyp/docs/evidence/demo` fits with `EV_DIR_NAME=demo/...`),
`TMPDIR` or `/tmp` (every script makes a `mktemp -d` work folder), and the
`cp-ctl.sh fetch` dest.

Executables on PATH: `bash`, `kubectl`, `jq`, `python3` (stdlib only),
coreutils (`timeout`, `mktemp`, `date` with `%N`, `sleep`, `tee`, `head`,
`tail`, `tr`, `wc`, `cut`, `cat`, `mkdir`, `rm`, `cp`), `sed`, `grep`, `awk`
(only `NR == 1`; mawk is enough). Not needed: `git` (with `FYP_REPO_ROOT`),
`kind`, `aws`, `uv`.

## 5. Requests to other packages

1. **A4:** add `experiment/demo-run.sh` to `eks-run.sh`'s `ALLOWED` line
   **and** to its header list in the same commit as the file;
   `tests/eks-run/run.sh` checks both (every entry an executable file; the
   header lists every entry).
2. **A4:** in pod mode, pass `EV_TAG` and `EV_DIR_NAME` to `netchaos.sh` and a
   dest to `cp-ctl.sh fetch`; never call the scripts in Section 4 item 6.
3. **A5:** the image sets `FYP_TARGET=incluster` and `FYP_REPO_ROOT=/opt/fyp`,
   never `KUBECONFIG`, ships no `~/.kube/config`, and copies the files in 4.1.
4. **Plan owner:** commit plan v1.2 (Section 8 as ruled, `eks-run.sh` moved to
   A4) to `docs/plans/` on main; main holds v1.0.
