# P4-S5 Phase B checkpoint: loadgen chart, bootstrap step, run driver, install and smoke run

Written 2026-11-05. Branch `main`. The user pushed up to `b91e339` (tag `p4-s5-a-image`). The Phase B commits below, this report, the notes entry and the annotated tag `p4-s5-b-chart` are local only.

## 1. Summary

- **B1:** the `loadgen` chart (`infra/charts/loadgen`):
  - D180's one-replica StatefulSet, with a `runs` volume from `volumeClaimTemplates` and `persistentVolumeClaimRetentionPolicy` Retain/Retain;
  - a headless Service `loadgen` on `http` 8080;
  - the namespace and digest guards;
  - the wallet chart's security settings;
  - D184's resources, and `terminationGracePeriodSeconds: 30` set explicitly (Phase A review).
- **B2:** `bootstrap-local.sh` step 11/12 installs `loadgen` through `needs_install`.
- **B3:** `infra/scripts/loadgen-run.sh steady|switchover [SECONDS]` drives one run end to end and prints a verdict per exit check.
- **B4:** I installed the release with the bootstrap's exact command and ran a 60 s steady smoke run. Every verdict passed (kind timings, not measurements). A second bootstrap run then changed nothing.

No switchover was issued and no `helm upgrade` was run. `infra/charts/data-layer/` and `infra/charts/db-routing/` were not touched.

### Commits

| Commit | Item | Subject |
|---|---|---|
| `fc5ea0c` | B1 | loadgen chart: StatefulSet with a retained run volume, headless Service, guards (D180, D184) |
| `0a422f0` | B2 | bootstrap-local.sh: step 11/12 loadgen release with needs_install (D176, D180) |
| `a93ab0f` | B3 | loadgen-run.sh: drive one steady or switchover run end to end, copy it out, print a verdict per exit check (D133, D183) |

## 2. Environment

| Item | Value |
|---|---|
| Cluster | kind `fyp`, rebuilt 2026-11-05 about 20:26 +08. Before this phase: `data-layer`, `db-routing`, `observability` and `wallet` at revision 1. Patroni leader `patroni-2` |
| Load Generator image | `public.ecr.aws/i6w7o2q3/fyp/loadgen@sha256:bc66f88708f7ce4bb7016e6d6286d921ba5257dc12b3c1d3a6063aa5b047e24f` (`0.1.0-6dc5730`), the running pod's `imageID` |
| Load Generator Python | 3.13.18 (`self-check` in `loadgen-0`) |
| Wallet services image | `fyp/wallet-services@sha256:82f32006…8d93` (unchanged) |
| Host tools | helm v4.2.2, kubectl 1.36.2 (server 1.36.4), kubeconform v0.7.0, shellcheck 0.9.0, uv 0.12.19, host python3 3.12.3 (clockwatch, switchover helpers) |
| Every pod image | listed in the run's `meta.images` (12 containers in `data`, `wallet` and `experiment`), in `docs/evidence/20261105-152720-p4s5-loadgen-steady.meta.json` and in the manifest |

## 3. What was done

### B1 chart

- **Files:** `Chart.yaml` (`appVersion "loadgen-0.1.0-6dc5730"`), `values.yaml`, `values-local.yaml`, and `templates/{_helpers.tpl, loadgen-statefulset.yaml, loadgen-service.yaml}`.
- **values.yaml:**
  - `loadgen.image.{repository, digest: ""}`, `loadgen.uid/gid` 10001;
  - `loadgen.resources` with requests 200m / 256Mi and a 512Mi memory limit, no CPU limit (D184);
  - `storage.size: 1Gi`, `storage.storageClassName: ""`;
  - `placement` empty.
- **values-local.yaml:**
  - the pinned digest from Phase A, unchanged;
  - `storage.storageClassName: standard`;
  - the D173 control-plane placement block;
  - the header now carries the install command, as in db-routing. The skeleton wording was removed.
- **Register values** are written in `_helpers.tpl`, not in values: port 8080, run folder `/runs`, grace period 30.
- **Pod spec:**
  - `automountServiceAccountToken: false`, `enableServiceLinks: false`;
  - `runAsNonRoot`, uid/gid 10001, `fsGroup: 10001`, `seccompProfile: RuntimeDefault`;
  - container `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `drop: ["ALL"]`;
  - readiness and liveness on `/healthz`, using the wallet chart's timings;
  - env `LOADGEN_RUNS_DIR=/runs` only. The target URLs are the program's defaults (D128).
- **Static checks** (`…-p4s5-b-static-checks.txt`):
  - `helm lint`: 0 failed (one info line: no icon);
  - `kubeconform -strict`: 2 resources valid;
  - the guards refuse namespace `default`, an empty digest and `sha256:abc`, each with exit 1 and a clear message.

### B2 bootstrap

- A new step `11/12 Helm release 'loadgen'` comes after `wallet`. It runs `needs_install loadgen experiment`, then `helm install loadgen "${LOADGEN_CHART}" -n experiment -f "${LOADGEN_CHART}/values-local.yaml" --timeout 5m`, then `kubectl -n experiment rollout status statefulset/loadgen --timeout=300s`.
- Every step is renumbered `N/12`, and so is the header list. shellcheck is clean.

### B3 run driver

`loadgen-run.sh` follows the brief's seven steps:
- Rate 50/s. Seed 20261105, overridable with `LOADGEN_SEED`.
- **Evidence** is `docs/evidence/<UTC>-p4s5-loadgen-<mode>.{txt, meta.json, clock.txt, steady.txt | switchover.txt, pods-before.txt, pods-after.txt, report.txt, report.json}`. The run folder is copied to `docs/evidence/runs/<run_id>/`, with `clockwatch.txt` added beside the two run files.
- **Verdicts:**
  - steady prints 1, 3, 4 and 5; switchover prints 2, 3 and 5;
  - "services' pods unchanged" also gates the exit code.
- **Exit check 2's pattern** (acked transfers, then non-acks, then acks to the end) is counted by the driver from the copied `acks.jsonl`, in send order (scheduled order for requests never sent), as the report orders them. I tested the counter on fabricated rows: 5 acked before, 4 non-ack, 4 acked after, and reads were ignored.
- **Ctrl-C** ends only the script and prints how to stop the run, which belongs to `loadgen-0`.
- shellcheck is clean. Usage errors exit 2, and a switchover run of 120 s or less is refused.

### B4 install (`…-p4s5-b-install.txt`)

- **Release state before:** `release: not found` (absent).
- **Install:** `helm install loadgen infra/charts/loadgen -n experiment -f infra/charts/loadgen/values-local.yaml --timeout 5m` gave `STATUS: deployed`, `REVISION: 1`. The rollout completed in about 13 s.
- **Pod:** `loadgen-0` Running on `fyp-control-plane`, 0 restarts, `imageID` equal to the pinned digest.
- **Volume:**
  - PVC `runs-loadgen-0` is Bound, 1Gi, RWO, `standard`.
  - Its PV has reclaim policy `Delete`, at `/var/local-path-provisioner/pvc-e445defd-…_experiment_runs-loadgen-0` on `fyp-control-plane`.
  - The StatefulSet shows `{"whenDeleted":"Retain","whenScaled":"Retain"}`, grace 30.
- **Writable as uid 10001:**
  - `id` gives uid=10001 gid=10001.
  - `/runs` is `drwxrwxrwx root root`: local-path creates the directory 0777, so `fsGroup` does not change its owner.
  - Write, read and remove of a test file in `/runs`: ok.
  - `touch /opt/x`: `Read-only file system`.
- `self-check` in the pod: ok, with Python 3.13.18, contract 0.3.0 at `ddea2526…`, the right seed ID, Starlette 1.7.0 and no uvloop.
- `loadgen status`: idle.
- **Through the API server's pod proxy** (not 127.0.0.1): `/healthz` gives `{"status":"ok"}`, `/metrics` serves 46 `loadgen_` lines, and `/runs/current` gives `Forbidden` (403 from the app).

### B4 smoke run: `loadgen-run.sh steady 60` (`…-152720-p4s5-loadgen-steady.*`, run `r-20261105T152723Z-b9ce`)

- meta: commit `a93ab0f`, dirty false, 12 containers, 5 releases. The services' pods are the same before and after (`account-54745b6dbb-jbn8q` and `transaction-677b7f98bd-gdskp`, 0 restarts).
- **Run:** `end_reason: completed`. 3000 rows, `seq` 0..2999 contiguous, rows equal to the manifest's slots, fired and rows_written.
- **Rate:** 50.006/s, transfer share 0.7103.
- **Lag:** p50 1.071 ms, p99 3.013 ms, max 8.596 ms. The first 10 s window is the worst (p99 4.213 ms, max 8.596 ms, while connections open). Later windows have p99 2.5 to 2.7 ms. Null `sent_mono_ns`: 0.
- **In flight:** max 21, at 0.4 s. Max writer queue 51. PoolTimeout 0.
- **Outcomes:** transfers 2131 ack, reads 869 ack, nothing else. Unexpected exceptions: 0.
- **Longest gap between acks:** transfers 0.14 s, reads 0.52 s. That is the random gap between draws at 15 reads a second, not a stall.
- `routing-check.sh steady 60`: PASS, `wretr=0` on all six servers, no log lines.
- **Manifest:**
  - client timeout `{"connect": 10.0, "read": 10.0, "write": 10.0, "pool": 10.0, "semantics": "per phase, not a total deadline"}`;
  - `keepalive_expiry_s` 2.0, `server_keepalive_s` 5.0;
  - `loadgen_revision` `6dc5730…`, Python 3.13.18, contract commit `ddea2526…`;
  - `meta.infra_commit` `a93ab0f…`.
- **Clock:**
  - The host clockwatch logged forward steps of +0.135, +0.119, +0.118, +0.138, +0.113 and +0.124 s, about every 30.1 s (`.clock.txt`).
  - Two fell inside the run (15:27:40 and 15:28:10 UTC).
  - The manifest's wall-minus-monotonic offset changed by +253.6 ms over the run. That is the sum of those two steps, so the pod's clock steps with the host's.
  - The report's largest jump between consecutive sends is +134.8 ms at 16.4 s, which is the first step.
  - Reported only; no conclusion drawn.

```
exit check 1: PASS  rows 3000, share 0.7103, lag p99 3.013 ms max 8.596 ms, null sent 0, in_flight max 21, PoolTimeout 0, unexpected 0
exit check 3: PASS  end_reason completed, rows 3000 vs manifest 3000, validation errors 0
exit check 4: PASS  routing-check.sh steady 60: exit 0 (0 server FAIL lines)
exit check 5: PASS  clockwatch steps 6; step inside the run: yes (largest jump 134.771 ms, offset change 253.629 ms)
services' pods unchanged: true
```

### Bootstrap run again (`…-p4s5-b-bootstrap-again.txt`)

- Exit 0. All five releases were skipped ("already deployed"), including `Release loadgen already deployed` at step 11/12.
- Helm revisions, every pod UID and restart count in `data`, `wallet`, `experiment` and `monitoring`, and the PVC's UID and volume are identical before and after.

## 4. Results against this brief's Phase B checks

| Check | Result | Evidence |
|---|---|---|
| B1 guards (namespace, empty and bad digest) | pass | `…-p4s5-b-static-checks.txt` |
| B1 lint and kubeconform | pass | the same |
| B1 StatefulSet as D180 (one replica, Retain/Retain, `/runs`, probes, D184 resources, grace 30) | pass | `…-p4s5-b-install.txt` |
| B1 local-path volume writable as uid 10001 | pass | the same |
| B2 bootstrap step, `needs_install`, renumbered | pass | `0a422f0`; skip shown in `…-p4s5-b-bootstrap-again.txt` |
| B3 driver, shellcheck and usage | pass | Section 3 |
| B4 install with the bootstrap's exact command | pass | `…-p4s5-b-install.txt` |
| B4 60 s smoke run, steady | pass (verdicts 1, 3, 4, 5, pods unchanged) | `…-152720-p4s5-loadgen-steady.*`, `runs/r-20261105T152723Z-b9ce/` |
| Hard rule 1, data-layer and db-routing untouched | pass | `git diff --stat 36e2c46 HEAD` on both: empty |

## 5. Choices the brief did not fix

1. **`storage` is a top-level values key**, as the brief writes it (`storage.size`), not nested under `loadgen`.
2. **Port, run folder and grace period** are register values, written in `_helpers.tpl` (D107 note), not in values. The only env var is `LOADGEN_RUNS_DIR`. The target URLs stay the program's defaults.
3. **The chart's labels** use `app.kubernetes.io/name: loadgen` and `component: loadgen`. The volume's labels are the selector labels, as for Prometheus.
4. **Driver constants:**
   - rate 50 fixed;
   - seed 20261105, with `LOADGEN_SEED` to override;
   - clockwatch runs for SECONDS + 120 s;
   - status is polled every 2 s, with a limit of SECONDS + 120 s after the start command returns.
5. **Exit check 2's pattern** is counted in the driver from `acks.jsonl`, not added to `loadgen report`. Any change under `infra/loadgen/` rebuilds the image, and the pinned image would then lag the source.
6. **Exit check 5's verdict** passes when clockwatch wrote its summary line. "Step inside the run" is taken from the report's largest jump between consecutive sends (above 50 ms means yes), and the offset change is printed beside it.
7. **Verdict lines are printed only for the checks a mode covers.** "Services' pods unchanged" is printed for both modes and gates the exit code.

## 6. Deviations from this brief

1. **A second `bootstrap-local.sh` run in Phase B.** It is not in B4. I ran it to show that the new step 11 skips a deployed release. It is install-only and changed nothing. Phase C's exit check 6 repeats it on a rebuilt cluster.

## 7. Findings that may affect the register or later steps

1. **local-path PVs have reclaim policy `Delete`.** The StatefulSet's Retain policy keeps the PVC on `helm uninstall` and on scale-down, but deleting the PVC by hand deletes the run folders. Copy-out with `loadgen-run.sh` is the only durable record.
2. **`fsGroup` is not applied to local-path volumes.** They are host directories created 0777 (`root root`), so writability comes from the mode, not from the group. On EKS (an EBS CSI volume), `fsGroup: 10001` will apply instead.
3. **`gate-snapshot.sh` records only the Patroni side**, so the bootstrap snapshot does not show the `loadgen` release. Changing it was not in scope.
4. **The clock behaves differently from this afternoon:** forward steps of +0.11 to +0.14 s about every 30.1 s, against +0.05 to +0.07 s earlier today and the -0.5 / +3.25 s cycle on 4 Nov. Reported only.
5. **The first 10 s of a run carry the highest lag** (connection setup: in flight reached 21 at 0.4 s). That is within the limits here. The 10-minute run in Phase C will show whether it matters.

## 8. What the user must do next

1. Push `main` and the tag: `git push origin main p4-s5-b-chart`. No image workflow runs, because nothing under `infra/loadgen/**` changed.
2. Phase C, C1: either rebuild the cluster from scratch with `bootstrap-local.sh` yourself, or tell me to run `kind delete cluster --name fyp` and the bootstrap (hard rule 7 needs your go-ahead).
3. C3 issues the step's first `patronictl switchover` (through `switchover.sh`), so I will ask again before the 5-minute switchover run.
