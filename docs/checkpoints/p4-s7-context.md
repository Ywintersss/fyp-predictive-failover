# P4-S7 context pass (D143): full acceptance

Read-only pass, 15 Nov 2026 (cluster times below are UTC, 14 Nov). Nothing in the repository or the cluster was changed. Raw outputs are in `docs/evidence/p4-s7/context/` (named per item below). Every cluster command ran with a private kubeconfig from `kind get kubeconfig --name fyp` (the D144 item 7 pattern the scripts use), and each capture prints `kubectl config current-context` first: `kind-fyp`.

Note: `docs/evidence` is git-ignored (`.gitignore` line 1), so the evidence folder for this pass does not show in `git status`. See the conflicts list.

## 1. Repository

1. `git rev-parse HEAD`, `git log -1 --format=%s`, `git branch --show-current`, `git status --short`:
   - HEAD `58e0e680c8133c06384438393654f024621a79c1`, "docs: P4-S6 Phase C report, tag status and stored mappings of panels 4 and 12".
   - Branch `main`. `git status --short` is empty.
2. `git log --oneline p4-s5-loadgen..HEAD`: 37 commits, from `dec3adf` (P4-S6 brief) to `58e0e68`. The full list is in this pass's terminal record. The latest five:
   ```
   58e0e68 docs: P4-S6 Phase C report, tag status and stored mappings of panels 4 and 12
   8dcab76 docs: P4-S6 Phase C review amendments, check 8 closed with a deferred defect
   9400f80 docs: P4-S6 Phase C checkpoint and implementation notes
   4ea261f dashboard: state timelines' base colour #808080, Grafana 13.2.4 rejects 'grey' and drew no bars; layout back to 2c0ff4f, row at y 21 (D204)
   6386e86 dashboard: scrape-health state timelines 9 units tall, ...
   ```
   `git show --stat 58e0e68`: one file, `docs/checkpoints/p4-s6-c.md`, 14 insertions and 2 deletions. It adds the tag status and the stored mappings of panels 4 and 12 to the Phase C report. No code changes.
3. The `p4-s6*` tags (`git rev-list -n1`, `git tag -l --format='%(contents:subject)'`). All three are annotated:
   | Tag | Commit | Message, first line |
   |---|---|---|
   | `p4-s6-a-loadgen` | `6009e579063d` | P4-S6 Phase A: Load Generator 0.2.0 (L1, Q2 reads), image fyp/loadgen:0.2.0-78bfa5a |
   | `p4-s6-b-charts` | `03907ca9d88e` | P4-S6 Phase B: Traefik, wallet and loadgen charts, scrape jobs, dashboard row, db-reset.sh |
   | `p4-s6-plumbing` | `8dcab765cdc3` | P4-S6 plumbing: Traefik, wallet services, Load Generator 0.2.0, scrape jobs, dashboard row, db-reset. Check 8 closed with a deferred state-timeline colour defect. |
4. Push state (`git ls-remote --heads --tags origin`, no fetch):
   - `refs/heads/main` on origin is `58e0e68`, the same as local `main`.
   - On origin, `p4-s6-plumbing` has tag object `2fe170b7` and peels to `8dcab765`. Both match local.
   - `p4-s6-a-loadgen` and `p4-s6-b-charts` match local too.
   - So everything has been pushed. `p4-s6-c.md` Section 6 still says "The user pushes `main` and the tag", so that text is now out of date.
   - `58e0e68` has no tag.
5. Docs:
   - The last heading in `docs/implementation-notes.md` (`grep -n '^#'`) is line 414, `## 2026-11-14 · P4-S6 · Phase C`.
   - `ls docs/briefs/`: `CC_Brief_P4_S1_Routing.md`, `CC_Brief_P4_S4_Wallet.md`, `CC_Brief_P4_S5_Loadgen.md`, `CC_Brief_P4_S6_Infra.md`, plus two `*:Zone.Identifier` files.
   - `ls docs/checkpoints/`: `p4-s1-{a,b,c,context}.md`, `p4-s4-{a,b,c,context}.md`, `p4-s5-{a,b,c,context}.md`, `p4-s6-{a,b,c,context}.md`. Now also this file, untracked.
6. Evidence:
   - `ls -la docs/evidence/`: about 120 top-level files, dated 2026-10-08 to 2026-11-14. Most are `*-bootstrap.txt` and per-check files. There are three driver scripts (`20261104-p4s4-c-driver-*`) and the step 5 and P4-S6 run families `*-p4s5-loadgen-{steady,switchover}.*`, each with `.txt`, `.meta.json`, `.clock.txt`, `.pods-before.txt`, `.pods-after.txt`, `.report.txt`, `.report.json`, and `.steady.txt` or `.switchover.txt`.
   - Folders: `p4-s6/`, `p4-s7/` (this pass) and `runs/`.
   - `git ls-files docs/evidence` lists one tracked file, `docs/evidence/2026-10-08-gate1-etcd.txt`.
   - `du -sh docs/evidence/runs/*`:
     | Run folder | Size |
     |---|---|
     | `r-20261105T152723Z-b9ce` | 1.2M |
     | `r-20261108T105421Z-926c` | 12M |
     | `r-20261108T110908Z-8b20` | 5.8M |
     | `r-20261114T102453Z-2499` | 2.4M |

## 2. Cluster

Evidence: `cluster-base.txt`, `cluster-pods-jobs.txt`, `patroni.txt`, `patroni-cluster.json`, `loadgen-images.txt`, `prometheus-targets.json`, `prometheus-targets-summary.txt`.

1. `kubectl get nodes -o wide`: `fyp-control-plane` (control-plane), `fyp-worker`, `fyp-worker2` and `fyp-worker3`. All are Ready, v1.36.4, age 7h12m, containerd 2.3.4.

   `helm list -A`:
   | Release | Namespace | Chart | App version | Rev | Status |
   |---|---|---|---|---|---|
   | data-layer | data | data-layer-0.1.0 | 17-4.1.5 | 1 | deployed |
   | db-routing | data | db-routing-0.1.0 | haproxy-3.4.7_pgbouncer-1.26.1 | 1 | deployed |
   | loadgen | experiment | loadgen-0.2.0 | loadgen-0.2.0-78bfa5a | 1 | deployed |
   | observability | monitoring | observability-0.1.0 | prom-3.13.2_graf-13.2.4 | 3 | deployed (updated 2026-11-14 19:46 +08) |
   | traefik | ingress | traefik-42.3.2 | v3.7.17 | 1 | deployed |
   | wallet | wallet | wallet-0.2.0 | wallet-services-0.2.0-256e24e | 1 | deployed |
2. `kubectl -n <ns> get pods -o wide`. Every pod has 0 restarts.
   - data:
     - `etcd-0`, `etcd-1`, `etcd-2` on worker, worker3, worker2.
     - `patroni-0`, `patroni-1`, `patroni-2` on worker2, worker, worker3.
     - All six are 7h11m old.
     - `haproxy-54957d658b-txb4h` and `pgbouncer-d56c45995-7tdhs` are on the control-plane, 7h9m.
   - wallet: `account`, `notification`, `query` and `transaction` run one pod each, all 7h8m old, all on the control-plane. Completed pods: `db-init-gqcvc` and five `db-reset-*`.
   - experiment: `loadgen-0`, control-plane, 7h8m.
   - monitoring: `grafana-5ffd96ccbc-kkrd4` (5h3m) and `prometheus-0` (7h10m), both on the control-plane.
   - ingress: `traefik-7c7d94c8f5-4glsd`, control-plane, 7h9m.
3. The `db-reset` CronJob, from `kubectl -n wallet get cronjob db-reset -o jsonpath=...`: `suspend=true`, `schedule=0 0 1 1 *`, `successfulJobsHistoryLimit=5`, `failedJobsHistoryLimit=5`, `concurrencyPolicy=Forbid`, `lastScheduleTime` empty.

   Jobs (`kubectl -n wallet get jobs -o wide`, plus `-o json` for the conditions). All use the same wallet-services digest `sha256:80f575a8...`.
   | Job | Created (UTC) | Age | Conditions |
   |---|---|---|---|
   | db-init | 2026-11-14T09:41:19Z | 7h8m | SuccessCriteriaMet=True, Complete=True |
   | db-reset-20261114t102030z | 10:20:30Z | 6h29m | SuccessCriteriaMet=True, Complete=True |
   | db-reset-20261114t102037z | 10:20:37Z | 6h29m | same |
   | db-reset-20261114t102045z | 10:20:46Z | 6h29m | same |
   | db-reset-20261114t102053z | 10:20:53Z | 6h29m | same |
   | db-reset-20261114t102905z | 10:29:06Z | 6h21m | same |

   That is five `db-reset-*` Jobs, equal to `KEEP=5` in `db-reset.sh`. The next reset will prune the oldest.
4. Patroni:
   - `kubectl -n data exec patroni-0 -c patroni -- patronictl list`: cluster `fyp-pg` (7707959410928807972).
     - `patroni-1` is Leader, running, TL 1.
     - `patroni-0` and `patroni-2` are Replica, streaming, TL 1, Receive and Replay LSN `0/4FA0670`, lag 0 and 0.
   - `/cluster` JSON: fetched with `curl` inside the pod (`kubectl -n data exec patroni-0 -c patroni -- curl -sS http://localhost:8008/cluster`). The image has `curl` (`/usr/bin/curl`) and `python3` (`/opt/patroni/bin/python3`), but no `wget`. Saved as `patroni-cluster.json`.
   - Version: `patroni --version` gives `patroni 4.1.5`, `patronictl version` gives `patronictl version 4.1.5`, and `/patroni` reports `"version": "4.1.5"`.
   - Per member, with the field names exactly as `/cluster` gives them:
     | name | role | state | timeline | lag | receive_lag | replay_lag | lsn / receive_lsn / replay_lsn |
     |---|---|---|---|---|---|---|---|
     | patroni-0 | replica | streaming | 1 | 0 | 0 | 0 | 0/4FA0670 (all three) |
     | patroni-1 | leader | running | 1 | (field absent) | (absent) | (absent) | (absent) |
     | patroni-2 | replica | streaming | 1 | 0 | 0 | 0 | 0/4FA0670 (all three) |

     The other fields are `api_url`, `host` and `port`, and `scope` is `fyp-pg`. The leader carries no `lag` field at all. Also, `/patroni` on `patroni-0` reports `"state": "running"`, while `/cluster` gives that member `"state": "streaming"`.
5. `kubectl -n experiment exec loadgen-0 -- loadgen status`:
   ```
   {"checked_at": "2026-11-14T16:50:38.889165Z", "ends_at": null, "finished": null, "in_flight": null, "last_end_reason": "completed", "last_run_id": "r-20261114T102453Z-2499", "run_id": null, "started": null, "state": "idle"}
   ```
6. Image digests (`kubectl get deploy` / `sts` `-o jsonpath`, and pod `imageID`) against `values-local.yaml`:
   - The wallet Deployments `account`, `notification`, `query` and `transaction` run `public.ecr.aws/i6w7o2q3/fyp/wallet-services@sha256:80f575a8ac253d14fe970ac21e8e274c9ec0a44add6357b991dd234234a6dee2`. `infra/charts/wallet/values-local.yaml:11` has the same digest. **Match.**
   - The StatefulSet `loadgen` runs `public.ecr.aws/i6w7o2q3/fyp/loadgen@sha256:3f0bf206f9e13a381be8c9c25a4e9c79ad93fde793630c3ceeaf3ab6f68ed3ce`. `infra/charts/loadgen/values-local.yaml:11` has the same digest. **Match.**
   - The pods' `imageID` equals the spec digest in every case.
7. Prometheus `/api/v1/targets`, read through `kubectl -n monitoring port-forward pod/prometheus-0 19090:9090`, which was stopped afterwards:
   | job | total | up |
   |---|---|---|
   | etcd | 3 | 3 |
   | haproxy | 1 | 1 |
   | loadgen | 1 | 1 |
   | patroni | 3 | 3 |
   | prometheus | 1 | 1 |
   | wallet | 4 | 4 |

   No target is down. `droppedTargets` is 0.

## 3. Grafana and the state timelines (item 81)

Evidence: `grafana-pod.txt`, `grafana-provisioning.txt`, `dashboard-file.txt`, `dashboard-cm-vs-head.txt`, `dashboard-file-panels-3-4-6-12.json`, `grafana-health.json`, `grafana-plugin-state-timeline.json`, `grafana-served-dashboard.json`, `grafana-served-panels-3-4-6-12.json`, `dashboard-served-vs-file.txt`, `grafana-log-full.txt`, `grafana-log-filtered.txt`.

1. Image and versions:
   - Image `docker.io/grafana/grafana@sha256:dbbc38ea21103cefb50396340cd88afec779c7e070b0a7bf5a75b4ce46651d3f`. That is the Deployment spec and the pod `imageID`, and it matches `infra/charts/observability/values-local.yaml:18`.
   - The pod started at 2026-11-14T11:46:24Z.
   - `/api/health` (through `kubectl -n monitoring port-forward deploy/grafana 13000:3000`, stopped afterwards): version `13.2.4`, commit `0e79aef9d91abf3bdadae9af15763029072fb45b`, database `ok`.
   - `/api/plugins/state-timeline/settings` (HTTP 200): `"module": "core:plugin/state-timeline"`, `"signature": "internal"`, `"enabled": false`, and **`info.version` is `""`**. The plugin reports no version of its own, because it is built into Grafana 13.2.4.
2. How the dashboard reaches the pod (`kubectl -n monitoring get pod ... -o json`, `kubectl -n monitoring get cm grafana-provisioning`):
   - The ConfigMap `grafana-dashboards` (one key, `failover-overview.json`) is mounted read-only at `/etc/grafana/dashboards`.
   - The ConfigMap `grafana-provisioning`, key `dashboards.yaml`, is mounted via subPath at `/etc/grafana/provisioning/dashboards/dashboards.yaml`.
   - The ConfigMap is built by `infra/charts/observability/templates/grafana-configmap.yaml:47-49`, using `.Files.Glob "files/dashboards/*.json"` with `|-`.
   - The provider settings: name `fyp`, folder `FYP`, type `file`, `allowUiUpdates: false`, `disableDeletion: true`, `updateIntervalSeconds: 30`, path `/etc/grafana/dashboards`.
   - Anonymous access is on with role Viewer (`GF_AUTH_ANONYMOUS_ENABLED=true`, `GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer`). The API reads in this pass ran anonymously; no admin credentials were used.
3. sha256 hashes:
   - `git show HEAD:infra/charts/observability/files/dashboards/failover-overview.json | sha256sum` gives `71485d016a6d4b8319affcba1fc4e27cf24dea987c052fd36dc274f7f8d647de`. The working tree file has the same hash.
   - The ConfigMap's `.data["failover-overview.json"]`, and `sha256sum` of the mounted file in the pod, both give `7182a3da76d56a1e6be2c1155c35ba66996d5b98fa001f60ab2527bc50ce4647`.
   - **The hashes do not match, but the content does.**
     - `diff` shows the only difference is the final newline: the ConfigMap copy has none, because of the `|-` chomp in the template.
     - `git show HEAD:... | head -c -1 | sha256sum` gives `7182a3da...`, the ConfigMap hash.
     - `diff <(jq -S .) <(jq -S .)` is empty.
   - So the cluster serves the HEAD (`4ea261f`) dashboard.
4. From the file at HEAD (`jq '{schemaVersion, version, uid}'`): `schemaVersion` 39, `version` 1, `uid` `fyp-failover-overview`.
   - Panels 3 ("Scrape health"), 4 ("Patroni role over time"), 6 ("etcd leader") and 12 ("Scrape health, services") are all `state-timeline`. They are saved to `dashboard-file-panels-3-4-6-12.json`.
   - Panel 4 in full (`jq '.[] | select(.id==4)'`):
   ```json
   {
     "id": 4,
     "type": "state-timeline",
     "title": "Patroni role over time",
     "description": "patroni_primary per member. After a switchover the green bar moves to another member. Sampled every 5 s, so this shows that the leader changed, not how long it took (MTTR is measured at the application).",
     "datasource": { "type": "prometheus", "uid": "prometheus" },
     "gridPos": { "h": 8, "w": 24, "x": 0, "y": 5 },
     "targets": [
       {
         "datasource": { "type": "prometheus", "uid": "prometheus" },
         "expr": "patroni_primary",
         "legendFormat": "{{pod}}",
         "refId": "A"
       }
     ],
     "fieldConfig": {
       "defaults": {
         "mappings": [
           {
             "type": "value",
             "options": {
               "1": { "text": "Leader", "color": "green", "index": 0 },
               "0": { "text": "Replica", "color": "blue", "index": 1 }
             }
           }
         ],
         "color": { "mode": "thresholds" },
         "thresholds": {
           "mode": "absolute",
           "steps": [ { "color": "#808080", "value": null } ]
         }
       },
       "overrides": []
     },
     "options": {
       "showValue": "never",
       "mergeValues": true,
       "rowHeight": 0.8,
       "legend": { "showLegend": true, "displayMode": "list", "placement": "bottom" },
       "tooltip": { "mode": "single", "sort": "none" }
     }
   }
   ```
   (Whitespace compacted here; the full JSON is in the evidence file.)
5. Served by Grafana: `GET /api/dashboards/uid/fyp-failover-overview` returned HTTP 200, saved as `grafana-served-dashboard.json`.
   - `meta`: `provisioned: true`, `provisionedExternalId: "failover-overview.json"`, `canSave: false`, `canEdit: false`, `folderTitle: "FYP"`, `created` and `updated` both `2026-11-14T11:46:36Z`, version 1.
   - **The served `schemaVersion` is 39**, the same as the file.
   - `diff <(jq -S ...file panel) <(jq -S ...served panel)` for panels 3, 4, 6 and 12: **identical**. Checked key by key, `fieldConfig.defaults.mappings`, `fieldConfig.defaults.color`, `fieldConfig`, `options` and `pluginVersion` are all equal.
   - No panel has `pluginVersion`, in the file or in the served JSON.
   - Over the whole dashboard, `diff <(jq -S . file) <(jq -S .dashboard served)` differs only by the added `"id": 375067805065216`.
   - So the server stores and serves the mappings unchanged and does not migrate the schema. Whatever leaves the bars grey happens after the API, in the browser. That last point is inferred, not observed: there was no browser in this pass.
6. Grafana log: `kubectl -n monitoring logs deploy/grafana`, 3028 lines since 2026-11-14T11:46:24Z, saved in full.
   - Database schema migrations: 1446 `logger=migrator` lines, all "Executing migration" or "Migration successfully executed". The exceptions are "Starting DB migrations", a `dashboard_uid` annotations migration (`totalUpdated=0`), and several warn lines "Skipping migration: Already executed, but not recorded in migration log". None concern dashboard JSON.
   - Unified-storage and resource migrators (`resource-migrator`, `secret-migrator`, `unifiedstorage-migrator`, `storage.unified.*`): all info-level. They include "Migration progress" and "Count validation" for `folders-dashboards`, and "Unified storage migrations completed successfully".
   - Dashboard provisioning: `logger=provisioning.dashboard` "starting to provision dashboards" at 11:46:36.781Z, then "finished to provision dashboards" at 11:46:36.908Z. No line names `failover-overview` or the uid, except a 401 on `/api/user/stars` with that dashboard as referer, at 11:49:10Z (an anonymous viewer).
   - **No line mentions `mapping`, `color` or `colour`** (`grep -i -E 'mapping|colou?r'` outside the migrator list).
   - **Error-level lines: one.** `logger=plugin.backgroundinstaller level=error msg="Failed to install plugin" pluginId=grafana-lokiexplore-app ... error="failed to download plugin archive: failed to compute SHA256 checksum: unexpected EOF"`. It is unrelated to state timelines.
   - Non-migrator warn lines: six. Two "Skipping migration", two gzip `.js.map` write failures, and two "skipped registering status sub-resource" for alerting.
7. Browser tool: `ToolSearch` for "browser playwright navigate screenshot" found no browser tool, so **none is available** in this session. There is no Playwright MCP, no `mcp__Claude_Browser__*` and no `mcp__claude-in-chrome__*`; the search returned only WebFetch and OAuth stubs. Skills named `built-in-browser` and `chrome-browser` are listed, but their tools are not present. Nothing was used.

## 4. Scripts

None of the five sources another file (`grep -E '^\s*(source|\.) '` gives no hits). Line numbers below are from `cat -n`.

### `infra/scripts/loadgen-run.sh` (260 lines)

- **Arguments:** `steady [SECONDS]` (default 600) and `switchover [SECONDS]` (default 300, must be > 120) (lines 49-59). `LOADGEN_SEED` defaults to 20261105 (line 40). The rate is fixed at 50/s (line 39).
- **Exit codes:** 0 when every verdict passes; 1 when a verdict or a step fails (`die`); 2 on a usage error; 130 on INT, TERM or HUP (lines 27, 46-47, 82-87).
- **Steps:**
  1. Setup, lines 36-103:
     - constants;
     - checks for `kubectl jq git python3 uv` (62-64);
     - the evidence prefix `EV=docs/evidence/<UTC yyyymmdd-HHMMSS>-p4s5-loadgen-<mode>` (69);
     - `WORK` and the traps (72-87);
     - the private kubeconfig (88-92);
     - `tee` to `${EV}.txt` (95);
     - the banner with the context (101-103).
  2. `loadgen-0` must be Ready and `loadgen status` must say `idle` (105-110).
  3. The services' pods (name, uid, restarts) go to `${EV}.pods-before.txt`. Meta goes to `${EV}.meta.json`: commit, dirty flag, context, images of every container in data, wallet and experiment, and the Helm releases (112-135).
  4. `clockwatch.py` runs in the background on the host for SECONDS + 120 s, writing `${EV}.clock.txt` (137-141).
  5. `kubectl exec -i loadgen-0 -- loadgen start --seconds --rate --seed --scenario --meta-stdin < meta.json`. It captures `RUN_ID`, then sets `T_START` (host monotonic) after the command returns (143-148).
  6. Alongside the run (150-167):
     - steady: `routing-check.sh steady SECONDS` in the background, writing `${EV}.steady.txt`;
     - switchover: `sleep 120`, then `switchover.sh`, writing `${EV}.switchover.txt`, with its exit code captured.
  7. Polls `loadgen status` every 2 s until it shows idle with `last_run_id == RUN_ID`, or dies at `T_START + SECONDS + 120 s` (169-180).
  8. Copy-out (181-184), then waits for the steady side check and clockwatch and copies the clock file into the run folder (186-194).
  9. `${EV}.pods-after.txt` and a comparison with before (196-200).
  10. `uv run ... loadgen report` writes `${EV}.report.txt`, and `--json` writes `${EV}.report.json` (202-208).
  11. Verdicts for exit checks 1 (steady), 2 (switchover), 3, 4 (steady) and 5, plus "services' pods unchanged" (210-260).
- **Writes:**
  - `docs/evidence/<stamp>-p4s5-loadgen-<mode>.{txt,meta.json,pods-before.txt,pods-after.txt,clock.txt,steady.txt|switchover.txt,report.txt,report.json}`;
  - `docs/evidence/runs/<RUN_ID>/`, holding the pod's files plus `clockwatch.txt`.
- **Calls:** `clockwatch.py`, `routing-check.sh`, `switchover.sh`, and `loadgen report` through `uv run` on the host. It does not call `db-reset.sh` or `gate-snapshot.sh`.

### `infra/scripts/gate-snapshot.sh` (57 lines)

- **Arguments:** one optional label (default `snapshot`) (line 14). It must run from the repo root (19-22).
- **Exit codes:** 1 when `docs/evidence/` is not in the current directory. Otherwise the exit status of the `{...} | tee` pipeline under `set -euo pipefail`. `exec_any` always returns 0 (25-34).
- **Steps:**
  1. Constants (13-17). `OUT` uses **local time**: `date +%Y%m%d-%H%M%S`.
  2. Repo-root check (19-22).
  3. `exec_any` tries `<prefix>-0`, `-1` and `-2` with an 8 s timeout (25-34).
  4. Capture (36-54): `kubectl get nodes -L topology.kubernetes.io/zone`; Patroni pods `-o wide`; `patronictl list` through `exec_any patroni`; `etcdctl endpoint status --cluster -w table` (D81); the leader key `/service/fyp-pg/leader`.
  5. Prints the path (56-57).
- **Writes:** `docs/evidence/<local stamp>-<label>.txt`, plain text with `##` headings.
- **Kubeconfig:** it has no `KUBECONFIG` or `kind get kubeconfig` code (`git grep` found no hits) and prints no context. It uses whatever context the caller has.
- **Calls:** nothing.
- **Called by:** `infra/scripts/bootstrap-local.sh:219` (`gate-snapshot.sh bootstrap`, step 13). That caller exports a private kubeconfig first (lines 100-105).

### `infra/scripts/db-reset.sh` (127 lines)

- **Arguments:** none. Any argument is a `die`, exit 1 (line 42).
- **Exit codes:** 0 only when the Job is Complete and its log has `reset.completed` (122-125); 1 otherwise, or on `die` (39, 126-127); 2 on a refusal (40).
- **Steps:**
  1. Constants, then the tool check for `kubectl jq python3` (30-45).
  2. Private kubeconfig and context print (47-55).
  3. Refusals (67-78):
     - `loadgen status` in `experiment/loadgen-0`. If the call fails, that is a refusal (69-71).
     - `.state` must be `idle`, or it refuses (72-74).
     - The CronJob must exist, or it dies with exit 1 (76).
     - Any `app.kubernetes.io/name=db-reset` Job with no Complete or Failed condition is a refusal (60-65, 77-78).
  4. `kubectl -n wallet create job db-reset-<UTC yyyymmddtHHMMSSz> --from=cronjob/db-reset`, then prints the owner references (80-85).
  5. Waits up to 150 s on the monotonic clock, polling every 1 s (87-100).
  6. Prints the `reset.completed` or `reset.failed` event from the Job log (102-110).
  7. Keeps the five newest `db-reset-*` Jobs and deletes the rest (112-120).
  8. Verdict (122-127).
- **Writes:** cluster objects only, a Job and Job deletions. No files.
- **Calls:** nothing. **Called by:** nothing in the repo; only comments refer to it.

### `infra/scripts/switchover.sh` (155 lines)

- **Arguments:** `[--dry-run] [--candidate patroni-N]` (40-51).
- **Exit codes:** 0 when the switchover completes, or on a dry run; 1 when refused, when `patronictl` fails, or when 60 s pass; 2 on a usage error (21-22, 37-38).
- **Steps:**
  1. Tools and private kubeconfig, then the context print (53-64).
  2. `cluster()` reads `/api/v1/namespaces/data/pods/<pod>:8008/proxy/cluster` from the first member that answers (70-79).
  3. Prints the `before` members (81-83).
  4. Refuses unless there are exactly three members and one leader (85-87), and unless a streaming non-leader exists (89-90).
  5. The candidate is `--candidate` (which must be streaming) or the first streaming non-leader in `/cluster` order (91-96).
  6. **Runner:** the member that is neither the leader nor the candidate (97-99).
  7. Prints the command; a dry run exits here (101-108).
  8. `kubectl -n data exec <runner> -c patroni -- patronictl switchover --leader L --candidate C --force`, timed on the monotonic clock (110-119).
  9. Completion loop, polling `/cluster` every 0.5 s (121-147).
  10. Prints the `after` members and the summary (149-155).
- **Completion rule as coded:** line 137, `[[ "${state}" == "leader streaming" ]]`. `state` is the candidate's `.role` joined with the old leader's `.state` (127-129). The deadline is `t0 + 60 s` (122, 141-145). Timeline and lag are not part of the rule.
- **Records:** stdout only.
  - The context.
  - `/cluster` before and after, with name, role, state, timeline and lag.
  - Leader, candidate and runner, and the command.
  - Issue time, return time, exit code, and each change in the candidate role / old-leader state with a `+s` offset.
  - The completion time.

  When it runs under `loadgen-run.sh`, this all goes to `${EV}.switchover.txt`.
- **Calls:** nothing. **Called by:** `loadgen-run.sh:162`.

### `infra/scripts/routing-check.sh` (294 lines)

- **Modes:** `write`, `read`, `watch [SECONDS]` (default 300), `pgbouncer`, `stats`, `steady [SECONDS]` (default 600) (54-64).
- **Exit codes:** 0 on success, 1 otherwise. Usage errors also exit 1, because `usage` calls `die` (51-52). `steady` exits 1 on FAIL (292).
- **Steps:**
  1. Tools and private kubeconfig, with the context printed on stderr (66-78).
  2. Helpers (80-175): `pod_map`, `runner_pod`, the pgpass functions from Secrets, `in_pod`, `name_ips`, `haproxy_pod` and `stats_table`. `stats_table` reads `/api/v1/namespaces/data/pods/<haproxy>:8404/proxy/stats;csv;norefresh`. `wretr_table` takes `wretr` from the same CSV.
  3. Modes (177-294): `write` 179-183, `read` 185-193, `watch` 195-209, `pgbouncer` 211-225, `stats` 227-233, `steady` 235-293.
- **`steady` (235-293):**
  1. Takes the HAProxy pod name and uid, then `stats_table` and `wretr_table` at the start (236-243).
  2. Sleeps SECONDS (244).
  3. Fails if the HAProxy pod uid has changed (245-247).
  4. Takes `stats_table` and `wretr_table` at the end (248-251).
  5. Gives a per-server verdict in awk (257-278).
  6. Prints the HAProxy log since the start (282-286). Any line matching `changed its IP|resolution|DNS|maintenance` fails the check (288-290).
  7. Prints `RESULT: PASS` or `RESULT: FAIL` (292).
- **How `steady` judges state changes:** it does not count individual transitions. For each Patroni server row (backends `patroni_primary` and `patroni_replicas`) it FAILs on any of these:
  - `lastchg` at the end is less than SECONDS, meaning a state change inside the window;
  - `chkdown` changed between start and end (HAProxy's UP-to-DOWN counter);
  - `status` changed;
  - either end shows `MAINT`.
- **How `steady` handles `wretr`:** it is a counter since HAProxy started, compared between the start and end reads on the same pod. Any difference FAILs. A `chkfail` change below `fall` is only noted (lines 263-275 hold the awk body).
- **Writes:** stdout only. Under `loadgen-run.sh steady` that goes to `${EV}.steady.txt`.
- **Calls:** nothing. **Called by:** `loadgen-run.sh:153` (steady), and mentioned in `wallet-check.sh:141` (pgbouncer).

### `infra/scripts/clockwatch.py`, called by `loadgen-run.sh:138`

- `python3 -I clockwatch.py SECONDS [OUTPUT]`.
- Every 0.25 s it reads wall and monotonic time. It reports a step when wall minus monotonic changes by more than 50 ms, and ends with a `summary:` line (header, lines 1-15).

### Answers

1. `loadgen-run.sh`:
   - **The switchover at 120 s:** `sleep 120` (line 159) on the host, counted from when `kubectl exec ... loadgen start` returns. `T_START` is the host's `time.monotonic_ns()` taken right after that return (146). Line 160 prints the actual offset on the host monotonic clock. It is not tied to the pod's `schedule_start_mono_ns`, which is the t0 of `loadgen report`.
   - **`routing-check.sh steady`:** called at line 153, in the background, in steady mode only, right after the start returns. Its window is `SECONDS_ARG`, the run length, measured from routing-check's own first stats read. That is a little after the run's schedule start. Switchover mode does not call it.
   - **Copy-out:** `kubectl -n experiment cp -c loadgen loadgen-0:/runs/<RUN_ID> docs/evidence/runs/<RUN_ID>` (line 183). The pod path is `/runs/<RUN_ID>`. It refuses if the destination already exists (182). The run ID has the form `r-YYYYMMDDTHHMMSSZ-xxxx` (147). It then adds `clockwatch.txt` (194).
   - **A failure midway:**
     - `die` exits 1. The EXIT trap kills the background PIDs (clockwatch, routing-check) and removes `WORK` (75-80).
     - A `die` before line 183 means **no copy-out**: start failed, a bad run ID, or the run not ending within SECONDS + 120 s.
     - A `switchover.sh` failure does not die (`set +e`, 161-164). The script goes on, the copy-out runs, and verdict 2 fails.
     - A report failure happens after the copy, so it dies at 211 with the copy in place.
     - On Ctrl-C the run continues in the pod, nothing is copied, and it exits 130 (82-87).
   - **`gate-snapshot.sh`:** not called.
2. `gate-snapshot.sh` captures in namespace `data`: the Patroni pods (`-o wide`), `patronictl list`, `etcdctl endpoint status --cluster -w table`, and the Patroni leader key in etcd. It also takes nodes with their zone. The output is a plain text file with `##` headings, saved as `docs/evidence/<local yyyymmdd-HHMMSS>-<label>.txt`. Called only by `bootstrap-local.sh:219`.
3. `switchover.sh`:
   - Completion rule: `infra/scripts/switchover.sh:137`. The candidate's role is `leader` and the old leader's state is `streaming`, both from `/cluster`, within 60 s of issue.
   - It records what is listed above, on stdout.
   - The member it runs from is the third member, neither the leader nor the candidate (97-99).
4. `routing-check.sh`: see the modes and the `steady` description above.
5. `db-reset.sh`:
   - Idle check, lines 69-74: `loadgen status` must succeed and `.state` must be `idle`, or it refuses with exit 2.
   - Exit codes: 0 when the Job is Complete and has `reset.completed`; 1 otherwise, on a `die`, or when the CronJob is missing; 2 on a refusal (not idle, status unreadable, or an unfinished Job).
6. `shellcheck` 0.9.0, run on all five scripts: no findings, exit 0 for each (`shellcheck.txt`).

## 5. Load Generator records and report

1. The newest run folder is `docs/evidence/runs/r-20261114T102453Z-2499` (`acks.jsonl` 2417930 bytes, `manifest.json`, `clockwatch.txt`; 1760 `balance_read` and 4240 `transfer` rows). Lines from `grep -m1`, as stored:
   - balance_read:
     ```
     {"run_id":"r-20261114T102453Z-2499","seq":1,"op":"balance_read","request_id":"0f508cdb-7151-4024-b20d-84aa3ee691e6","scheduled_mono_ns":16153001622184,"sent_mono_ns":16153005218452,"done_mono_ns":16153022348203,"scheduled_at":"2026-11-14T10:24:53.778880Z","sent_at":"2026-11-14T10:24:53.782476Z","done_at":"2026-11-14T10:24:53.799606Z","in_flight":2,"outcome":"ack","http_status":200,"error_code":null}
     ```
   - transfer:
     ```
     {"run_id":"r-20261114T102453Z-2499","seq":0,"op":"transfer","request_id":"0a54593f-fa14-4e3a-a706-102b398cd741","scheduled_mono_ns":16152981622184,"sent_mono_ns":16152997907606,"done_mono_ns":16153039134108,"scheduled_at":"2026-11-14T10:24:53.758880Z","sent_at":"2026-11-14T10:24:53.775165Z","done_at":"2026-11-14T10:24:53.816392Z","in_flight":1,"outcome":"ack","http_status":201,"error_code":null}
     ```
2. `loadgen report` (`infra/loadgen/loadgen/report.py`):
   - **The rate-and-lag block** is printed in `render()` at lines 225-233: "2. rate" at 225-227 and "3. lag" with the 10 s windows at 228-233. The verdict "exit check 1 (rate and lag)" with its criteria is printed at lines 256-259, for every run, the switchover scenario included. Those criteria are defined at lines 29-46 and include "every outcome ack".
   - **Per operation** it prints:
     - "5. outcomes": the outcome counts and error codes for each op (238-240), plus the unexpected exceptions (241-242);
     - "6. transitions": rows and non-ack count, `first_non_ack`, `last_non_ack`, `first_ack_after_last_non_ack`, and the longest gap between acks with its from and to rows (243-250).
     - Sections 1 (rows), 4 (in flight) and 7 (clocks) are per run, not per op.
   - **The outage window per op:** `transitions()` (lines 93-133) computes, for each op, the first non-ack, the last non-ack, the first ack after the last non-ack (each with `t_s` from schedule start), and `longest_ack_gap_s`. Rows are ordered by `sent_mono_ns`, or by `scheduled_mono_ns` for requests never sent. It does **not** compute a single window duration field such as last non-ack minus first non-ack, and it never computes MTTR (docstring, line 1).
3. `cd infra/loadgen && uv run pytest -q` gave `37 passed in 12.10s` (`pytest.txt`). Afterwards `git status --short` was empty. The ignored set in `infra/loadgen` (`git status --short --ignored`) was the same before and after: `.pytest_cache/`, `.ruff_cache/`, `.venv/` and `__pycache__/`. So pytest created no file that git does not ignore.

## 6. Tools

From `<tool> --version` or the equivalent (`tools.txt`):

| Tool | Version |
|---|---|
| helm | v4.2.2+gb05881c |
| kubectl | client v1.36.2 |
| kind | v0.33.0 go1.26.7 linux/amd64 |
| kubeconform | v0.7.0 |
| shellcheck | 0.9.0 |
| jq | jq-1.7 |
| uv | 0.12.19 |
| docker | 29.1.3 |
| python3 | 3.12.3 |
| promtool | missing |
| yq | missing |
| gh | missing |
| actionlint | missing |

## Conflicts with plan v1.7 Section 5 step 7, or with this prompt

1. **Plan v1.7: not found.** I looked in `git ls-files` for "plan" or "decision", in `docs/` with `grep -rl 'v1.7'`, and with `find ~ -maxdepth 4 -iname '*plan*v1*7*'`. Items 67 and 81 are not found either (`grep -rn 'item (67|81)'` over `*.md`). Step 7 is therefore taken from this prompt and from `CC_Brief_P4_S6_Infra.md:47,53` (D205; "switchover runs and the D133 tests (step 7); the pre-run gate and wiring the reset into `loadgen-run.sh` (step 7)").
2. **Item 81 (colour gate) cannot be observed from the server side, and this session has no browser.**
   - The stored and served JSON of panels 3, 4, 6 and 12 match the file exactly. That includes the mappings, the colour mode and the options, at schemaVersion 39 with no `pluginVersion`.
   - Grafana logs nothing about mappings or colour.
   - The state-timeline plugin reports `info.version` `""`, so there is no plugin version to record.
   - Any gate that has to see the bars' colours needs a browser, or a user's eyes.
3. **Item 67 (pre-run gate) against the `/cluster` JSON:**
   - The leader has no `lag`, `receive_lag` or `replay_lag` field, and its `state` is `running`, not `streaming`. Replicas carry `lag`, `receive_lag` and `replay_lag`.
   - A gate written as "every member lag 0" must treat the leader's absent `lag` explicitly.
   - `patronictl list` shows two "Lag" columns (receive and replay).
   - Today all three members are on timeline 1 with replica lag 0 (`curl .../cluster`).
4. **`loadgen-run.sh` has no pre-run gate, does not call `db-reset.sh`, and does not call `gate-snapshot.sh`.** Its evidence prefix is still `p4s5` (line 69); `p4-s6-c.md` item 4 left it as it is. The step 7 scope calls for the gate and for `db-reset.sh` between runs.
5. **`gate-snapshot.sh` does not use the private kubeconfig (D144 item 7) and does not print the context.** It also names its files with local time, where the other scripts use UTC. Today it runs safely only under `bootstrap-local.sh`, which exports a private kubeconfig. If step 7 calls it from `loadgen-run.sh`, it would inherit that script's private `KUBECONFIG`. Run on its own, it uses the user's current context.
6. **`docs/evidence` is git-ignored (`.gitignore` line 1).** Only `docs/evidence/2026-10-08-gate1-etcd.txt` is tracked. So the run folders, `docs/evidence/p4-s6/` (cited by `p4-s6-c.md` item 7) and this pass's raw outputs are not in git. If step 7 expects the D133 run evidence to be committed, this conflicts.
7. **The 120 s switchover is timed on the host.** It counts from when `loadgen start` returns, not from the run's `schedule_start_mono_ns`, the t0 that `loadgen report` uses. "At 120 s" in the report's `t_s` will be a little more than 120.
8. **`switchover.sh` completes on "candidate leader, old leader streaming" only (line 137).** Timeline and lag are not checked. A rejoined member with non-zero lag, like `patroni-2` with lag 1992 in the step 5 C3 switchover (from memory note `step7-deferred-loadgen-items`, not re-checked in the repo), would still pass.
9. **`loadgen report` prints the "exit check 1 (rate and lag)" verdict on switchover runs too** (lines 256-259). There, "every outcome ack" is expected to FAIL. The user deferred labelling it to the step 7 brief.
10. **The report has no single outage-window duration per op** (first non-ack to last non-ack). It has the endpoints and the longest ack gap.
11. **`p4-s6-c.md` Section 6 is out of date** where it says the tag is local and "The user pushes `main` and the tag". `git ls-remote` shows `main` at `58e0e68`, and all three `p4-s6*` tags, on origin.
12. **Five `db-reset-*` Jobs exist,** equal to `KEEP=5`. The first `db-reset.sh` in step 7 will delete `db-reset-20261114t102030z`. That is expected behaviour, noted because this pass changed nothing.
13. **Tools missing:** `promtool`, `yq`, `gh`, `actionlint`.
14. **"All four services":** the four wallet Deployments are up, and the Prometheus `wallet` job has 4 of 4 targets up. Which services a Load Generator run actually exercises was not checked in this pass. The client code was not read for it: not found.

Stopped here. Waiting for the step 7 brief.
