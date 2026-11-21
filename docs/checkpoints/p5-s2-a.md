# P5-S2 Phase A: code, no AWS (Stop 1)

Date: 21 Nov 2026 (UTC). Brief: `docs/briefs/CC_Brief_P5_S2_Stack.md`, with
Section 8 corrections 1 to 11. No AWS call was made in Phase A: no
`lab_guard`, no `eks-run.sh` with an allowed script, no Terraform. Claude used
the kind cluster `fyp` for exit check 4 (approved in advance, correction 6),
for one read-only `exec` into Patroni (correction 5), and for read-only
`get`, `switchover.sh --dry-run` and one `prom-export.sh` smoke run. Claude
created and then deleted one throwaway kind cluster, `p5s2-sandbox` (exit
check 2). Nothing was pushed.

Evidence (git-ignored) is in `docs/evidence/p5-s2/a-*.txt`, the run files
are under `docs/evidence/` with prefix `p5s2kind`, and the run folders are
under `docs/evidence/runs/`. Details are in `docs/implementation-notes.md`,
under `## 2026-11-21 · P5-S2 · Phase A`.

## 1. Exit checks

| # | Check | Verdict | Evidence |
|---|---|---|---|
| 1 | shellcheck and `bash -n` on 18 new or changed scripts; tests of 4.1, 4.2 and 4.8 item 6; kubeconform `-strict` on the namespace manifests and the EKS renders | PASS. shellcheck clean; 4.1: 7/7; lab_guard: 11/11; 4.2: 27/27 after a harness fix (section 6, item 4); 4.8 item 6: 4 step 7 runs; kubeconform 5/5 and 32/32 | `a-c1-static.txt`, `a-4.1-eks-apply-tests.txt`, `a-4.2-secret-scripts-tests.txt`, `a-4.8-step7-verdict-tests.txt`, `a-4.2-kubeconform-namespaces.txt`, `a-c1-kubeconform-eks-renders.txt` |
| 2 | Sandbox: `kubectl describe node(s)`, `kubectl version -o json`, `kubectl cp --retries`, and the commands `node-clock-check.sh` uses | PASS. 0 `/openapi/` requests in all 12 cases | `a-c2-sandbox.txt` |
| 3 | `check-eks-values.sh` exits 0 and shows every check of 4.4 | PASS. 5/5 charts, 13 containers. A negative control caught all three injected errors | `a-c3-check-eks-values.txt`, `a-c3-check-eks-values-negative.txt` |
| 4.1 | Secret scripts with `FYP_TARGET` unset change nothing on `fyp` | PASS. resourceVersions of 4 Secrets and 4 namespaces identical before and after | `a-c4-1-secret-scripts-kind.txt` |
| 4.2 | `steady 60` | PASS. suspend `true` recorded, reset and gate PASS, transfer rows 0->2131 = acked, `environment` `kind`, every verdict PASS | `20261121-162302-p5s2kind-loadgen-steady.*`, run `r-20261121T162315Z-81a3` |
| 4.3 | `switchover 300` (rehearsal) | PASS. Three lag fields, `exec_pod`/`exec_node`, cluster wall-clock lines; every verdict PASS | `20261121-162628-p5s2kind-loadgen-switchover.*`, run `r-20261121T162641Z-daec` |
| 4.4 | D224 conversion against ground truth | PASS by the brief's test: cluster minus host 148 ms (threshold 0.5 s). The ground truth shows a larger issue: section 4 | `...-switchover.issue-time.txt`, `a-c4-4-d224-ground-truth.txt` |
| 4.5 | `node-clock-check.sh` on kind | PASS. 4 "chronyc: not available" lines, exit 0, 0 probe pods left | `clock-kind-rehearsal-20261121T163441Z.txt` |
| 4.6 | `prom-export.sh` over the rehearsal window | PASS. 14 queries, all with at least one series; panel 5 has 37 negative points | `a-c4-6-prom-export.txt`, `p5-s2/kind-rehearsal/series/` |
| 5 | Scope: `git diff --stat ad7db94` | PASS. Only Section 4 files, their tests, the brief, the context pass (correction 2) and the notes. No forbidden path | section 7 |

## 2. What Stop 1 asks for

### 2.1 `eks_apply` trap (4.1)

The function body is now a subshell, `eks_apply() ( ... )`. It sets its own
`EXIT` trap, which removes the temporary file, and `INT`/`TERM` traps that
exit with 130 and 143 so the `EXIT` trap also runs on a signal. A trap set in
a subshell cannot touch the caller's traps, so `eks-up.sh` and `eks-down.sh`
keep theirs. The function sets no variable that callers read.

The test (`tests/aws-lab/eks-apply.sh`) uses a fake `kubectl`, a fake
`sleep` and a private `TMPDIR` for each case. Seven cases pass: success,
retry then success, three failures, stdin, missing input, caller `die`, and
SIGINT to the process group during the `sleep 10`. Each leaves 0 files, and
the caller's `EXIT` trap still runs. As a control, the same test against the
`ad7db94` library fails `missing-file` and `interrupt`, leaving 1 file each.

### 2.2 Secret scripts' argument logs (4.2)

With `FYP_TARGET` unset, the test runs three stores (empty, complete,
differ) for each script against its `ad7db94` copy:
- `create-secrets.sh` and `create-wallet-secrets.sh` produce logs that are
  byte-identical to `ad7db94`;
- `create-grafana-secret.sh` produces the same log plus one leading
  `config current-context` (correction 3).

The live check on `fyp` (4.1 above) changed nothing.

With `FYP_TARGET=eks`, here is the log of `create-wallet-secrets.sh` with
store=differ (paths shortened):

```
config current-context
apply --server-side --field-manager=fyp-eks --force-conflicts --validate=false -f <tmp>/tmp.1
-n data get secret patroni-credentials
...                                  (reads and --dry-run=client renders, unchanged)
replace --validate=false -f <tmp>/want-wallet-db-credentials.yaml
```

In every EKS-mode log, each `apply` is `--server-side ... --validate=false`,
and each `create -f`/`replace -f` carries `--validate=false`. The 9 refusal
cases pass: unset with an EKS context, `FYP_TARGET=kind` with an EKS
context, and `eks` with `kind-fyp`. Each makes no call after
`config current-context`.

### 2.3 Keys in each `values-eks.yaml` (4.3 item 4)

| Chart | Carried, same value | Set for EKS | Not carried (kind-specific) |
|---|---|---|---|
| data-layer | `etcd.image.digest`, `patroni.image.tag`, `patroni.image.digest` | none (no placement, D216) | `etcd.storage.storageClassName: standard` |
| db-routing | `haproxy.image.digest`, `pgbouncer.image.digest` | `placement`: `fyp.io/role: workload` + toleration | control-plane `placement` |
| observability | `prometheus.image.digest`, `grafana.image.digest`, `grafana.anonymousViewer: true` (P2) | `placement`: `instruments` | `prometheus.storage.storageClassName: standard`, control-plane `placement` |
| wallet | `services.image.digest`, `dbReset.replicas: 2` | `placement`: `workload` | control-plane `placement` |
| loadgen | `loadgen.image.digest` | `placement`: `instruments` | `storage.storageClassName: standard`, control-plane `placement` |

`values-local.yaml` sets no image repository, so repositories come from each
`values.yaml`. No `resources` are set (P1). No `storageClassName` is set;
every template omits it when it is `""`.

### 2.4 `check-eks-values.sh` output (exit check 3)

For each of the five charts:
- `IMAGES: SAME`: data-layer 2 containers, db-routing 2, observability 2,
  wallet 6 (4 Deployments, the `db-reset` CronJob and the `db-init` hook),
  loadgen 1;
- `PLACEMENT: PASS` on every pod template (etcd and Patroni: none; the
  others: the exact selector and toleration);
- `CONTROL-PLANE: PASS` (0 occurrences);
- `STORAGE-CLASS: PASS` (0).

The script ends with `CHECK-EKS-VALUES: PASS`, exit 0.

### 2.5 Patroni image's clock command (4.7 item 4)

`date +%s%N` works in the Patroni container: GNU coreutils `date` 9.7 on
Debian 13, `/bin/sh` is dash. No python fallback is used.

### 2.6 `kubectl cp` retry method (4.8 item 5)

kubectl v1.36.2 has `--retries` ("Set number of retries to complete a copy
operation from a container"), so the copy uses `--retries=3`. In the
sandbox, one copy made 2 requests, a pod GET and an exec of
`tar cf - '/runs/r1' | tail -c+0`. The `tail -c+<offset>` is how kubectl
resumes a broken copy. It copied all 5000 lines.

After the copy, the script compares the `wc -l` of `acks.jsonl` in the pod
(exec under `timeout 20`) with the local copy. If they differ, or `cp` fails:
- the partial copy is moved to `<dest>.partial-<utc>`;
- the manual command is printed;
- no verdicts are computed, and the script exits 1.

### 2.7 Kind regression and the D224 difference (exit check 4)

All six items pass (section 1). Rehearsal `r-20261121T162641Z-daec`:
- switchover `patroni-0` -> `patroni-1`, runner `patroni-2` on `fyp-worker2`;
- patronictl returned +2.644 s and the switchover completed +5.913 s after
  the issue (host monotonic);
- 118 transfer non-acks, all 503 (`UPSTREAM_UNAVAILABLE` 117,
  `DB_UNAVAILABLE` 1), first at 121.181 s and last at 124.221 s; longest gap
  between acks 3.081 s; 0 read non-acks.

**D224 difference** (`${EV}.issue-time.txt`): `issue_t_s` (cluster) is
120.993 s and the host-based figure is 120.845 s, a difference of 148 ms.
That is under the 0.5 s threshold, but more than the "tens of ms" the brief
expected. The host stamp is taken before `kubectl exec` starts, so the 148 ms
is the exec setup (a new `kubectl` process, API round trip, exec into the
container) plus the container's `date`.

### 2.8 Sandbox checks (exit check 2, correction 5)

`p5s2-sandbox` used `fyp`'s cached node image; it took 29.1 s and was then
deleted. `~/.kube/config` was untouched. Each case ran with a fresh cache and
`-v=7`.

| Case | Requests | `/openapi/` |
|---|---|---|
| `describe node <n>` | 9 GET | 0 |
| `describe nodes` | 9 GET | 0 |
| `version -o json` | 1 GET `/version` | 0 |
| `cp -c src --retries=3 pod:/runs/r1 dest` | 2 (pod GET, exec) | 0 |
| `exec -c src src -- wc -l ...` | 4 | 0 |
| `run ... --override-type=strategic --overrides=...` (no `-i`/`--rm`) | 3 (POST pods) | 0 |
| `get pod -o jsonpath`, `logs`, `delete pod -l --wait=true`, `get pods -l -o name`, `get nodes -o json`, `get pods -A -o wide --sort-by` | 3 to 5 each | 0 |

## 3. Commits

| Commit | Section |
|---|---|
| `ce706e5` | brief, Section 8 corrections 1 to 11, notes start |
| `9a1cae3` | 4.1 `eks_apply` trap, comment, tests |
| `eacb829` | 4.2 secret scripts, tests |
| `b2f085c` | 4.3 five `values-eks.yaml` |
| `a7a63ca` | 4.4 `check-eks-values.sh` |
| `c40cc39` | 4.5 `bootstrap-eks.sh`, `lib/helm-release.sh` |
| `648b98d` | 4.6 `eks-run.sh` |
| `13d4ac2` | 4.7 and 4.8 together (section 6, item 1) |
| `c851fd6` | 4.9 `node-clock-check.sh` |
| `3ec2c19` | 4.10 `prom-export.sh` |
| `becbfdf` | 4.2 test harness fix |
| this commit | Stop 1 report |

## 4. Decision for the user: how D224 places the issue time on `t_s`

On kind the host and the pods share the kernel's clocks, so the host's
`clockwatch.txt` (wall against monotonic every 0.25 s) gives the true
wall-to-`t_s` mapping. During the rehearsal, Hyper-V TimeSync stepped the
WSL wall clock forward about every 30 s: 15 steps, +2.637 s over 420 s.
This is the 15 Nov pattern. By the issue, wall minus monotonic had moved
+0.496 s since the start anchor.

| Conversion | `issue_t_s` | Error against the clockwatch truth (120.497 s) |
|---|---|---|
| Brief 4.7 item 5: through `manifest.clocks.start` | 120.993 s | +496 ms |
| Alternative, printed under rule 8: through loadgen-0's own offset near the issue (median of the 100 rows sent within 1 s) | 120.497 s | +0.0 ms |

- The brief's test compares cluster against host. Both stamps go through the
  same start anchors, so the test cannot see this error. The cross-check line
  does see it (496 ms, flagged above 5 ms).
- On step 7 data the same effect is 130 ms (`a-4.7-issue-time-step7-check.txt`).
- On EKS, chrony slews the node clock by parts per million, so the two
  conversions should agree to well under 5 ms, and the cross-check will show
  whether they do.
- **Options:**
  - keep the brief's figure as `issue_t_s` and the alternative as a
    recorded line (as committed now);
  - or make the near-issue offset the figure and the start-anchor
    conversion the cross-check.

  The data favours the second, because it does not depend on the clock
  staying still for 120 s. Choosing it is a one-line change.

## 5. Other things for the user

1. **The WSL clock is drifting again** (memory note `wsl-clock-drift`):
   - the 60 s steady run saw 6 steps (+258.7 ms);
   - the rehearsal saw 15 steps (+2.637 s over 420 s), and loadgen's report
     shows wall minus monotonic changing by 1686 ms;
   - no verdict failed.

   Host monotonic durations on kind read short by the same mechanism. For
   Phase B, only the host cross-check lines (operational) touch the WSL
   clock. The options from 15 Nov still apply: switch the clocksource (needs
   sudo), restart WSL, or accept and record.
2. **`fyp` state on 21 Nov.** At 16:12 MYT, a read-only look found no
   releases and no project namespaces. After the user said it was back,
   `helm list -A` showed the six releases of 20 Nov. Claude installed and
   changed nothing.
3. **Panel 5 negative points** (item 83): 37 in the rehearsal window, and 1
   in an idle 10-minute window. Phase B gives the EKS figure.
4. **Not run in Phase A:** `bootstrap-eks.sh` and `eks-run.sh` with an
   allowed script, because both need the lab. On kind they would refuse
   (`lab_guard`, EKS context). Their parts were tested separately:
   - `check-eks-values.sh`;
   - `lib/helm-release.sh` (same results as the original for absent,
     deployed, failed, pending-install and unreachable);
   - the secret scripts;
   - the sandboxed kubectl verbs.

   `node-clock-check.sh`'s chronyc path is untested until Phase B: kind
   nodes have no chronyc. If the Unix socket is unusable through the
   read-only mount, `hostNetwork` gives it UDP 127.0.0.1:323.

## 6. Deviations

1. **4.7 and 4.8 are one commit (`13d4ac2`).** Both change `loadgen-run.sh`
   and their hunks interleave. The brief asks for one commit per section.
2. **The 4.2 tests live in `infra/scripts/tests/secret-scripts/`.** The brief
   names no place for them.
3. **Additions beyond the brief's letter:**
   - in `switchover.sh`: `host_wall_ns_issue=` (the host stamp in ns, for
     the cross-check);
   - in `issue-time.txt`: the "alternative" line (section 4) and
     `cluster minus host` in ms;
   - `switchover.sh`'s closing label now says "host timings are operational,
     not measurements";
   - the Patroni wait in `bootstrap-eks.sh` counts members with `jq` instead
     of `grep -o` (same rule).
4. **Harness fix.** At `3ec2c19`, the 4.2 test failed 1 of 27 cases. Two fake
   processes in one pipeline logged in either order: a harness race, not a
   script difference. Fixed in `becbfdf`; 5 consecutive runs then passed.

## 7. Scope (exit check 5)

`git diff --stat ad7db94` (before this report) lists 26 files:
- the brief, `docs/checkpoints/p5-s2-context.md` and
  `docs/implementation-notes.md`;
- the five `infra/charts/*/values-eks.yaml`;
- `infra/scripts/`: `bootstrap-eks.sh`, `check-eks-values.sh`,
  `create-grafana-secret.sh`, `create-secrets.sh`, `create-wallet-secrets.sh`,
  `eks-run.sh`, `lib/aws-lab.sh`, `lib/helm-release.sh`, `loadgen-run.sh`,
  `node-clock-check.sh`, `prom-export.sh` and `switchover.sh`;
- the tests and fakes under `infra/scripts/tests/aws-lab/` and
  `infra/scripts/tests/secret-scripts/`.

No template, `values.yaml`, `values-local.yaml`, `files/`,
`bootstrap-local.sh`, `infra/loadgen/`, Terraform, `infra/ingress/`,
`pin-image.sh` or kind config file appears.

## 8. State now

- `main` is 14 commits ahead of `origin/main` as last fetched (`ad7db94`), this report included; the tag
  `p5-s2-a-code`. The user pushes.
- `fyp` is up with the stack. The last switchover left `patroni-1` as leader
  on timeline 3, and the database is as the rehearsal left it; the next run's
  `db-reset.sh` resets it.
- No sandbox cluster is left, and no EKS cluster exists. The network root is
  up from step 1.
