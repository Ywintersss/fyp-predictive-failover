# P4-S7 Phase A checkpoint: the colour gate

Written 2026-11-15. Branch `main`. Nothing pushed. The cluster is the one rebuilt on 15 Nov from a worktree at `c62e3b1` (Section 2). Evidence is in `docs/evidence/p4-s7/` (git-ignored).

## 1. Summary

- D206 is in `158b61d`. The four state timelines (panels 3, 4, 6, 12) now use colour mode `fixed` with `#808080`, and the `thresholds` block is gone. Their mappings and `mergeValues: true` are unchanged.
- **Before** (exit check 1): every bar on panel 4 is grey, and the legend's one item is `-(infinity)+` (Grafana draws the infinity sign), the threshold step. Panel 3 shows the same.
- **After** the upgrade (exit checks 2 and 3): panels 3, 4, 6 and 12 draw their mapping colours and legends. Panel 12's legend came in a later screenshot (Section 6).
- **Switchover** (exit check 4): panel 4's green bar moves from `patroni-0` to `patroni-1`. Step 7's entry gate (C23-2) is met.
- `observability` went to revision 2 (not 4) because the cluster was rebuilt. Only the Grafana pod was replaced. The time from the upgrade command to the end of the rollout was 12.1 s (monotonic; a kind timing, not a measurement, D59).

### Commits

| Commit | Item | Subject |
|---|---|---|
| `c62e3b1` | A.1 | docs: P4-S7 brief and context pass; Phase A notes started (D206, D207, D208, D209) |
| `158b61d` | A.2, 4.1 | dashboard: state timelines' colour mode fixed #808080 and no thresholds block, so value mappings apply with mergeValues (D206) |

## 2. Deviation: the cluster was rebuilt before exit check 1

- **What I found:** when I started exit check 1, namespace `monitoring` did not exist. The `fyp` cluster then running was the 5 Nov one: node containers created 2026-11-05 20:25 +08, network 172.18.0.0/16, no Helm releases. The 14 Nov cluster from the context pass was gone. Evidence: `a0-cluster-changed.txt`.
- **What happened to it:** the user said they had deleted the 14 Nov cluster. By the time I next looked, the 5 Nov cluster was gone too (`kind get clusters`: none).
- **The user's choices:**
  - "rerun bootstrap and continue";
  - then, asked which commit, "c62e3b1, keep checks 1-2". That is the commit before the fix, so the grey dashboard would be installed again.
- **How I ran it:** `bootstrap-local.sh` from a detached `git worktree` at `c62e3b1` in the scratchpad. It exited 0 in 228 s on the monotonic clock, with every release `deployed` at revision 1 and every pod at 0 restarts. The dashboard file in the Grafana pod matched `c62e3b1` (sha256 `7182a3da...`, final newline dropped). The worktree was removed afterwards, and `main` stayed at `158b61d` throughout. Evidence: `a0-bootstrap-c62e3b1.txt`, `a0-bootstrap-snapshot.txt`, `a0-state-after-bootstrap.txt`.
- **Consequences:**
  - Exit check 2 upgrades to revision 2, not 4.
  - The leader at the start was `patroni-0`, not `patroni-1`.
  - Phase B runs on this cluster.

## 3. The four panels (4.1)

Before the edit (`jq` on the file at HEAD `c62e3b1`), each panel had `options.mergeValues: true`, one value mapping, `color.mode` `thresholds`, one step `#808080`, and no `custom` block:

| Panel | Title | Query | Mapping 1 | Mapping 0 |
|---|---|---|---|---|
| 3 | Scrape health | `up{job=~"prometheus|patroni|etcd"}` | `Up` green | `Down` red |
| 4 | Patroni role over time | `patroni_primary` | `Leader` green | `Replica` blue |
| 6 | etcd leader | `etcd_server_is_leader` | `etcd leader` purple | `Follower` blue |
| 12 | Scrape health, services | `up{job=~"wallet|loadgen|haproxy"}` | `Up` green | `Down` red |

The change is identical in all four panels. One hunk of `git show 158b61d`:

```diff
           "color": {
-            "mode": "thresholds"
-          },
-          "thresholds": {
-            "mode": "absolute",
-            "steps": [
-              {
-                "color": "#808080",
-                "value": null
-              }
-            ]
+            "mode": "fixed",
+            "fixedColor": "#808080"
           }
```

Static checks (`a2-dashboard-static.txt`, full diff in `a2-dashboard.diff`):
- `jq empty` parses the file.
- A per-panel comparison of HEAD against the edit, as flattened key paths, shows that panels 3, 4, 6 and 12 differ only in `fieldConfig.defaults.color.*` and `fieldConfig.defaults.thresholds.*`. Panels 1, 2, 5 and 7 to 11 are identical, and so is the top level.
- `helm lint` passes. `helm template | kubeconform -strict` gives 7 of 7 valid. The rendered ConfigMap equals the file minus its final newline.
- No CR and no non-ASCII bytes.
- Panel 4's description was left as it is (4.1.4).

## 4. Exit checks

| # | Check | Verdict | Evidence |
|---|---|---|---|
| 1 | Before: panel 4 all grey, legend a threshold step | **PASS.** All three members grey `#808080`; legend `-(infinity)+` (Grafana draws the infinity sign). Panel 3 the same | `a1-before-panel4.png` |
| 2 | Upgrade to the fix | **PASS** (to revision 2, see Section 2) | `a2-values-check.txt`, `a2-upgrade.txt` |
| 3 | Colours | **PASS** (panel 12's legend from a later screenshot) | `a3-colours-top.png`, `a3-colours-row.png`, `a3-colours-panel12-legend.png` |
| 4 | Manual switchover, the green bar moves | **PASS** | `a4-preconditions.txt`, `a4-switchover.txt`, `a4-switchover-panel4.png` |

### Exit check 2 in detail

- **Values:** `helm get values -n monitoring observability -o json` equals `infra/charts/observability/values-local.yaml`, compared after parsing both. `match: True`.
- **Command:** `helm upgrade observability infra/charts/observability -n monitoring -f infra/charts/observability/values-local.yaml`, at HEAD `158b61d` (clean), issued 07:10:08.173Z. The user approved it ("upgrade it").
- **Timing (monotonic):** `helm` returned after 485 ms. `kubectl -n monitoring rollout status deployment/grafana` finished **12.1 s** after the upgrade command.
- **Which pods restarted:** I compared namespace/name, UID and restart count for all 32 pods before and after. The only change is `monitoring/grafana-5ffd96ccbc-2tdnw` replaced by `monitoring/grafana-c66656468-bczlg`. No other pod changed. `helm list -A`: `observability` at revision 2, every other release still at 1.
- **The file:** sha256 of `/etc/grafana/dashboards/failover-overview.json` in the new pod is `e8745e34...`, the same as `git show HEAD:... | head -c -1`.
- **Provisioning:** the Grafana log has "finished to provision dashboards" at 07:10:20.614Z. I read the dashboard API at 07:10:51Z, 31 s later, after one interval. Panels 3, 4, 6 and 12 were served with `{"fixedColor":"#808080","mode":"fixed"}`, no thresholds, `mergeValues: true`, and their mappings.
- **Grafana log:** no error-level lines after the restart (`kubectl logs | grep level=error`).

### Exit check 3 in detail (user's screenshots, about 15:12 +08)

- **Panel 3:** every bar green; legend `Up`.
- **Panel 4:** `patroni-0` green, `patroni-1` and `patroni-2` blue; legend `Leader`, `Replica`.
- **Panel 6:** `etcd-1` purple, `etcd-0` and `etcd-2` blue; legend `Follower`, `etcd leader`. This matches the bootstrap snapshot, where `etcd-1` is the etcd leader.
- **Panel 12:** red (`Down`) during the bootstrap, about 15:06 to 15:08 +08, while the services and the Load Generator were starting, then green (`Up`). Its legend was below the bottom edge of `a3-colours-row.png`. The user's later screenshot `a3-colours-panel12-legend.png` (to about 15:19 +08) shows the legend `Down` (red) and `Up` (green), and every service bar green from about 15:07:30 +08.
- The bars from before the upgrade are drawn in the new colours too. Grafana colours when it draws; the stored samples are only numbers.

### Exit check 4 in detail

- **Preconditions** (07:12:38Z):
  - `loadgen status` was `idle` with no run ever started.
  - Namespace `wallet` had only the Job `db-init` (Complete), and no `db-reset` Job.
  - `switchover.sh --dry-run` gave leader `patroni-0`, candidate `patroni-1`, runner `patroni-2`.
- **Switchover:** `switchover.sh` exited 0.
  | Event | Time | After issue (monotonic) |
  |---|---|---|
  | Issued | 07:12:46.128Z | - |
  | `patronictl` returned | 07:12:48.733Z | +2.605 s |
  | Candidate leader, old leader `stopped` | - | +2.626 s |
  | Complete: `patroni-1` leader, `patroni-0` `streaming` | 07:12:50.804Z | +4.536 s |

  Kind timings, not measurements.
- **State at completion** (`/cluster after`): every member on timeline 2. `patroni-0` (the old leader) had lag 1784 and `patroni-2` had lag 0. `switchover.sh` declared completion with the old leader still lagging, which is the case item 67 is about.
- **Untimed reads afterwards** (the brief's exit check 4 does not time the catch-up):
  - 07:12:59Z: `patroni-0` still had `lag`, `receive_lag` and `replay_lag` all 1784.
  - 07:13:05Z: all three were 0, at LSN `0/4500C18`, the same as `patroni-2`. No writes were running.
  - This is not item 67's answer; exit check 6 measures it with the real gate.
- **Screenshot:** panel 4 shows `patroni-0` green until about 15:12:50 +08, then blue, and `patroni-1` blue, then green. `patroni-2` stays blue. "PostgreSQL timeline" steps from 1 to 2 at the same time.

## 5. Notes for Phase B

1. **No catch-up without writes:** the old leader reached lag 0 within about 15 s of completion with no writes running. So the gate's "lag 0" does not depend on load moving the LSN forward. This is untimed, and exit check 6 measures it.
2. **Gate input:** the leader's `/cluster` entry again had no lag fields, and the replicas had all three. This matches 4.3.2.
3. **Still open from the conflict list:** a `timeout` with `sent_mono_ns` null (never sent, for example a `PoolTimeout`) cannot be placed in the outage window by `sent_mono_ns`. My proposal is to place it by `scheduled_mono_ns`, as `report.py`'s `transitions()` does. I need the user's answer before 4.4.
4. **Not in scope, recorded only:** panel 5 (Replica replay lag) shows a single negative dip to about -256 KiB on one replica at about 15:06:30 +08, during the bootstrap. I have not looked into it.

## 6. Closed item, brief corrections and next

- **Panel 12's legend (closed):** the user sent `a3-colours-panel12-legend.png`. The legend lists `Down` and `Up`, so exit check 3 passes in full (brief correction 11).
- **Never-sent requests (brief correction 10):** a `timeout` with `sent_mono_ns` null is placed in the outage window by `scheduled_mono_ns`. It is left out of the rows upper bound, and counted separately in the verdict output. Any at all gets a line in the stop report (item 65).
- **Panel 5's dip:** recorded only. If it shows inside a run window in the Phase C screenshots, I flag it.
- **Tag:** `p4-s7-a-colours`, annotated and local, on the commit that closes this item.
- **Next:** Phase B (4.2, 4.3, 4.4, then exit checks 5 to 7), on this cluster at `observability` revision 2.
