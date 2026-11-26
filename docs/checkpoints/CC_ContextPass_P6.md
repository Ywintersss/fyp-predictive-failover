# Context pass · Phase 6 (the predictive control plane)

Repository: the infrastructure repository (`fyp-predictive-failover`), in WSL.
Written: 26 Nov 2026, Chat 34.
Output: `docs/checkpoints/p6-context.md`.

## 0. What this is

Phase 5 is closed (D254, D256). Phase 6 builds the predictive control plane: a small service on the `instruments` node that reads two signals from Prometheus every 5 s, turns them into a health score between 0 and 1, and, in `act` mode, asks Patroni for a switchover when the score crosses a threshold. In `log` mode it records what it would have done. Every evaluation is one JSON line. The design is in `claude/FYP_Part2_Control_Plane_Phase_Plan.md`, Section 4 (the user will paste it if you do not have it). Decisions D259 to D268 are in register Volume 4.

Before I write the phase 6 brief I need facts about the repository and the running `fyp` cluster, and three questions answered by experiment in a sandbox. I will correct the brief against your report (D143).

Your phase 5 context passes (`docs/checkpoints/p5-s2-context.md`, `p5-s3-context.md`) and stop reports (`p5-s3-a.md` to `p5-s3-d.md`) answer many related questions. Where an answer still holds, write "unchanged since <file> Section X" and give only what changed.

This pass is READ-ONLY, with two exceptions: the sandbox in Sections D and H, and reads on `fyp` (Section C).

- Do not call any credentialed AWS API. No `terraform`, nothing through `eks-run.sh`, nothing that calls `lab_guard`. Anonymous reads from public registries and GitHub are allowed.
- On `fyp` you may read: `kubectl get/describe/logs`, `patronictl list`, `show-config` and `history`, read-only Prometheus queries, and `curl` GETs to Patroni's REST interface. Do not change `fyp`: no `patronictl edit-config`, no switchover, no Chaos Mesh object, no install, no restart. The user moves `fyp` to C3 separately (D267).
- Do not print credential values. Secret names and keys are fine; values are not.
- Do not change any tracked file. The only file you write in the repository is the report. Commit it alone as `p6/0: context pass`. Do not push. Do not tag.
- If a check needs a tool that is missing on the host, say so and move on. Do not install anything on the host.
- Plain ASCII in the report: straight quotes, no em or en dashes.

DOCKER RULE (check before any docker or kind command)
1. Run `pgrep -f docker-desktop-user-distro` first. Do not touch the socket
   until it shows Docker Desktop is running. If it finds nothing, stop and ask
   the user to start Docker Desktop. Wait for the reply, then check again.
2. `docker info --format '{{.Name}} | {{.OperatingSystem}}'` must print
   "docker-desktop | Docker Desktop". Anything else: stop and report.
3. Repeat 1 and 2 before creating the sandbox and before deleting it. If the
   engine changed between checks, stop.
4. Never start, stop or restart Docker Desktop or any docker service. Never
   use sudo.
5. Record at the start and at the end: the engine name, `kind get clusters`,
   and the server address of kind-fyp in ~/.kube/config.

## 1. Questions

Answer each with its evidence: command, trimmed output, and file:line where relevant.

### A. Repository state and the phase 5 gate

1. Current branch, HEAD, `git status --short`, the last 10 tags.
2. Correction 53 (D256): is it committed? Quote the commit, the tests it added and their result if you can rerun them offline (`eks-down.sh` PV reads, `bootstrap-eks.sh` step 17, the issuer result in `loadgen-run.sh`, the fallback in `candidate-summary.sh`). Did the run print `TIDY DONE`? This gates EKS session 4 on 2 Dec.
3. Do the tags `p5-s3-a-code` and `p5-s3-baseline` exist, on which commits, and are they and `main` on `origin` (`git ls-remote`, no fetch that changes anything)?
4. Tool versions only if any changed since `p5-s3-context.md` Section A.

### B. The pattern to copy: the Load Generator (D181, D184)

1. The layout of `infra/loadgen/`: `pyproject.toml` (name, version, dependencies, Python version), modules, tests, the Dockerfile's stages and base images with their digests.
2. The image workflow `loadgen-image`: trigger, change filter, the build (platforms, tags, push), the role and the ECR Public repository it uses, and every place the repository name appears (workflow, `infra/iam/` records). What exactly would a sixth repository `fyp/control-plane` need: an ECR Public repository, a policy change, a workflow? List each step and mark which ones the user must do by hand (D89, D124).
3. Can the control plane image skip the contract package and the deploy key (it does not call the wallet services)? If the loadgen workflow assumes them, say where.
4. The `loadgen` chart: its objects, namespace, placement keys, resources, and how its image digest gets into `values-local.yaml` and `values-eks.yaml` (`pin-image.sh` and `check-eks-values.sh`, file:line). What would a new chart need to pass `check-eks-values.sh`?
5. How `bootstrap-local.sh` and `bootstrap-eks.sh` install the charts (step numbers, file:line), and where a control plane install would go in each. Note D222, D246 and D248 (label reads must see the new release).
6. Could `infra/analysis/` import a module from `infra/control-plane/` through a uv path dependency without pulling FastAPI into the analysis environment? Suggest the cleanest split.

### C. Signals (D259, D260)

Use `fyp` for live reads and the repository for configuration.

1. Every scrape job in `prometheus.yml` (file:line): job name, target, port, path, and the scrape interval and timeout in force (D96 says 5 s and 3 s). Which exporters exist for Postgres, PgBouncer and HAProxy?
2. **Replication lag from the leader's own `pg_stat_replication`.** Does any exporter or Patroni's own `/metrics` publish per-replica lag as the leader sees it (replay lag in seconds or in bytes, `pg_wal_lsn_diff`, `replay_lag`)? Give the metric names and labels, a sample from `fyp` with its value, and an expression that yields the largest replay lag across the replicas from one member's scrape. If nothing publishes it, list what would: a `postgres_exporter` query, a change to the `observability` chart, or a Patroni setting. Remember D83: `data-layer` is never changed.
3. **p95 write latency.** List every metric already scraped that measures the time of a write request in the path from the services to Postgres: services' HTTP histograms (`wallet_*`), PgBouncer stats (average transaction or query time), HAProxy backend timing, `postgres_exporter` statistics. For each: metric name, type (histogram, summary, counter pair), labels, and a PromQL expression for p95 (or the nearest available statistic) over 30 s. Give samples from `fyp` at rest. Exclude the Load Generator's own metrics; they are the measuring instrument.
4. If no write-latency source exists without changing the services repository, say so plainly, and give the smallest services change and the nearest database-side substitute (OQ68).
5. For each candidate expression: how stale can its value be (scrape interval, `rate` windows), and what it returns while the leader is frozen (no sample? last value? NaN?).

### D. Patroni's switchover interface (D263)

Read Patroni 4.1.5's source and docs, then test in a throwaway kind cluster (Section H.1) with `data-layer` installed alone, as in `p5-s3-context.md` Section F.1.

1. How the REST interface is reached from another namespace: Service names, port, whether authentication is configured for unsafe endpoints (`restapi.authentication` in `files/patroni.yaml`, file:line), and where its credentials live if so. Names only, no values.
2. `POST /switchover` with `{"leader": "<name>"}` and no `candidate`: is it accepted by Patroni 4.1.5? Which replica does Patroni pick, by which rule (quote the code, file:line)? Test it and give the response code and body.
3. Must the request go to the leader's REST interface, or does any member accept it? Test both.
4. With `scheduled_at` absent, how long from the request to the new leader acknowledging? (Kind timing, D59: we want the behaviour, not the number.)
5. What does the request do when the leader is frozen (cgroup freeze, as in D232's `freeze-kill.sh --drill` method, sandbox only): hang, error, or time out? With a 5 s client timeout, what does the caller see, and does Patroni later act on the request after the thaw or kill? This decides whether a request in flight during a hang can cause a second action.
6. `GET /cluster` and `GET /leader` (or `/primary`): which gives the leader's name and the replicas' state most cheaply, and how old can it be at `loop_wait` 1 (item 82)?
7. Anything in Patroni's response that should go into the evaluation record (D265).

### E. Observability chart changes

1. How a static scrape job is added (D95, D130 style), and how `prometheus.yml` changes reach the pod (checksum restart, D98).
2. The dashboard JSON: which panel is panel 3 (the predictive health score) today, if any; how a time series with a constant threshold line is drawn in Grafana 13.2.4 (a second query, or a threshold setting); and which provisioning file holds it.
3. `prom-export.sh`: how a new set of series (the control plane's metrics) would be added to its export list.

### F. Time base and evidence (D224, D247)

1. `lib/issue_time.py`: its inputs and outputs. Can a JSONL file whose lines carry `wall_ns` from a container on the `instruments` node be converted onto a run's `t_s` without change? On kind the clock is shared; on EKS the control plane and `loadgen-0` both run on `instruments`.
2. The chunked copy-out (D247): can it copy one file from another pod, container and path without change? Name the function and its parameters, or say what would need to be made generic.
3. Which run metadata (`run_id`, `EV_TAG`) a run already has that the control plane could use as its `run_id` when armed, and at which point in `loadgen-run.sh` an arm and disarm call would fit (file:line). Facts only; phase 7 builds the harness.

### G. Slow faults on kind and on EKS

Facts first, then the sandbox test in H.3.

1. Which Chaos Mesh 2.8.8 fault types could degrade the leader gradually: NetworkChaos `delay` (and bandwidth), IOChaos `latency`, StressChaos (CPU, memory). For each: what it needs from the kernel or the node (for example `sch_netem` and `tc` for a delay; FUSE or `ptrace` for IOChaos), and whether `chaos-daemon`'s image carries the tools.
2. Is `sch_netem` available in the kernel `fyp` runs on (Docker Desktop's WSL2 kernel)? Read-only check from a kind node: `uname -r`, `/proc/modules`, `/lib/modules` if present, `zgrep NETEM /proc/config.gz` if present.
3. For AL2023's EKS image (kernel 6.18 per D233): from public sources only, is `sch_netem` built in, a module in the default image, or in a package the image does not install? Mark the answer verified or unverified, with the source.
4. Can a delay or IO latency be applied to the leader only, and changed or ramped during a fault (several experiments in sequence, or `duration`)?

### H. Sandbox

1. **The sandbox.** Before you create anything, record `kind get clusters`, `free -m` and `docker stats --no-stream` for the `fyp` nodes. If less than 4 GiB of memory is free, stop and report. Do not stop or pause `fyp`. Create one kind cluster named `p6-sandbox`, its kubeconfig in a temporary directory outside the repository. Never write to `~/.kube/config`. Install `data-layer` alone and Chaos Mesh from the cached tarball with `values-local.yaml` (D240). Apply C3 with `patroni-config.sh` only if it can target the sandbox without a change; otherwise use the `patronictl edit-config` command from `p5-s3-context.md` Section G.2.
2. **Section D's tests** run here.
3. **One slow-fault test.** With the most likely fault from G (a NetworkChaos delay on the leader to its replicas, if `sch_netem` is there; otherwise IOChaos latency or StressChaos), apply it to the leader for 120 s while a small write load runs (a `pgbench` from a pod, or `psql` in a loop; no wallet services in the sandbox). Report how the candidate signals' raw sources move (the leader's `pg_stat_replication` lag columns, and commit or statement latency from `pg_stat_statements` or `pgbench`'s own output). This tells us whether the score can move at all under that fault on kind. Then remove the fault and confirm it is gone (`tc qdisc show` in the leader's network namespace, or the experiment's status).
4. **Clean up.** Delete `p6-sandbox` and every temporary directory. Record `kind get clusters` after: it must match the list from before.

### I. `fyp` as it stands

1. Nodes, their `fyp.io/role` labels and taints: which node is `instruments` on kind?
2. Patroni: leader, timeline, `show-config` (expect C0 unless the user has applied C3; say which).
3. Chaos Mesh: release, pods, any leftover experiment objects.
4. Namespaces and NetworkPolicies (expect none, as on 21 Oct).
5. Free CPU and memory on the `instruments` node for one more pod (proposed 100m and 128Mi).

### J. Anything else

Anything else that would surprise someone writing the phase 6 brief for this repository, including any conflict with the phase plan's Section 4.

## 2. Report format

`docs/checkpoints/p6-context.md`: one section per question (A to J). Then two short lists:

1. "Facts the brief must not get wrong".
2. "Decisions the brief has to make", each with the options you see and the evidence for each. Include at least:
   - the source and PromQL expression for each signal, and whether either needs a change outside the infrastructure repository (OQ68);
   - the switchover request: which member, which body, credentials, timeout, and the hung-leader behaviour (D.5);
   - the controller kind and volume for the evaluation log (StatefulSet with a volume claim, as Prometheus does in D98, or something else);
   - how the copy-out and `issue_time.py` are reused;
   - the slow fault for acceptance check 4 on kind, and the fallback if `sch_netem` is missing;
   - an estimate, in hours, of each part of the build: service, chart, image workflow, scripts, observability changes, tests.

Plain ASCII. Commit the report alone as `p6/0: context pass`. Do not push, do not tag. Then stop and wait.
