# Demo console package A1: Traefik on EKS and the Cloudflare tunnel

Branch `demo/a1` in `../fyp-predictive-failover-a1`, from `main` at `39a4e8a`.
Plan: `docs/plans/FYP_Part2_Demo_Console_Phase_Plan.md` v1.0 (Section 10 and the A1 file list
unchanged in v1.2, per the user's plan note). Sections 10.1, 10.2 and 15.

## 0. Records

- Start (08:48Z, 7 Dec): engine `docker-desktop | Docker Desktop`; `kind get clusters` = `fyp`;
  `~/.kube/config` kind-fyp server `https://127.0.0.1:37191`. Worktrees: main only, at `39a4e8a`.
- Kind check (18:21Z to 18:24Z, 7 Dec): engine `docker-desktop | Docker Desktop`
  (`docker-desktop-user-distro` pid 1417) before tunnel-up and again before tunnel-down.
- End (18:24Z): engine `docker-desktop | Docker Desktop`; `kind get clusters` = `fyp`;
  kind-fyp server `https://127.0.0.1:37191`. Unchanged from the start.
- Docker was used only for `docker info` and `docker buildx imagetools inspect` (read-only).
  Nothing started, stopped or restarted, no sudo. No sandbox cluster was created.
- No terraform, eks-up.sh or eks-down.sh. No AWS, Cloudflare API or Vercel call. The only
  traffic to Cloudflare was HTTPS to the two public hostnames during the kind check.
- No token or key was read or printed by me. `~/.fyp-tunnel-token` and `~/.fyp-demo-key` were only
  `stat`ed.
- Conflict list sent before any change; answers 1 to 9 received and applied as given.
- `demo/a1/1..4` merged to main at the user's request as `f500886` (`--no-ff`, main had moved
  to `2bd4983` with C1 and `abaf0c5`; no overlap with A1's files). Merged main re-verified:
  tunnel suite PASS, check-eks-values PASS, wallet-hook, cp-status, release-table rc 0.
  This report was written after the merge, on `demo/a1`. Nothing pushed, no tags.

## 1. What was built

| Commit | What |
|---|---|
| `176af19` demo-a1/1 | `infra/charts/tunnel/` (Chart, values, values-local, values-eks, helpers, deployment) |
| `b817963` demo-a1/2 | `infra/ingress/traefik-values-eks.yaml` (new); `bootstrap-eks.sh` (Traefik step 9, A5 placeholder step 14, 20 steps); `bootstrap-local.sh` (placeholder step 14, 15 steps); `check-eks-values.sh` (Traefik part, tunnel in RELEASES) |
| `30e5114` demo-a1/3 | `tunnel-up.sh`, `tunnel-down.sh`, `demo-key.sh` |
| `d423406` demo-a1/4 | `infra/scripts/tests/tunnel/` (run.sh, fake kubectl, helm, kind, aws; 83 cases) |
| this one, demo-a1/5 | this report |

### 1.1 Traefik on EKS

- `infra/ingress/traefik-values-eks.yaml`, layered over `traefik-values.yaml` only: image
  registry, repository and digest the same as kind; `versionOverride: v3.7.17`;
  `service.spec.type: ClusterIP`; nodeSelector `fyp.io/role: workload` and its NoSchedule
  toleration. No hostPort (the kind layer's hostPort 8088 is not loaded on EKS).
- `bootstrap-eks.sh` step 9 of 20, after the experiment namespace: `eks_apply` of
  `namespace-ingress.yaml`; `helm install traefik` from the same OCI digest line as kind
  (`readonly TRAEFIK_CHART=...` is identical in both scripts), `--skip-crds`, both values files,
  `--timeout 5m --disable-openapi-validation` (D222); install only when `needs_install` (D176);
  then `rollout status deployment/traefik --timeout=300s`. The line "No Traefik and no ingress
  namespace on EKS" is gone.

### 1.2 Tunnel chart `infra/charts/tunnel/`

Deployment `tunnel` in namespace `ingress` (the helper refuses any other), 1 replica,
`docker.io/cloudflare/cloudflared@<index digest>` (the helper refuses an empty or malformed
digest). Args `tunnel --no-autoupdate --metrics 0.0.0.0:2000 run`; `TUNNEL_TOKEN` from
Secret `tunnel-token`, key `token`. Readiness: `GET /ready` on port 2000; no liveness probe.
UID/GID 65532, runAsNonRoot, seccomp RuntimeDefault, read-only root, all capabilities
dropped, no service account token, no service links. Requests 20m / 64Mi, limit 256Mi.
`values-local.yaml`: any node. `values-eks.yaml`: workload nodeSelector and toleration.

### 1.3 Scripts

- `tunnel-up.sh kind|eks [--other-unreachable-ok]`: checks both files in `~` (regular, owned,
  non-empty, no group/other bits, expected shape; never printed); reaches the target (kind
  kubeconfig, or lab_guard + `~/.kube/fyp-eks` + EKS context check); checks the other cluster
  for a tunnel Deployment within 10 s (tunnel there: refuse; unreachable: refuse unless the flag,
  then WARNING); needs both namespaces and release `tunnel` absent; applies Secrets
  `ingress/tunnel-token` (key `token`) and `experiment/demo-key` (key `key`) from files
  (`--dry-run=client` into a 700 folder, then apply); `helm install`; rollout; waits up to 60 s
  for "Registered tunnel connection". No `/dev/tty` prompts.
- `tunnel-down.sh kind|eks`: helm uninstall `--wait`, waits until no tunnel pod is left
  (120 s), deletes both Secrets `--ignore-not-found`. A second run changes nothing.
- `demo-key.sh new`: 3 x 4 characters from a 31-letter alphabet without look-alikes, Python
  `secrets`; written to `~/.fyp-demo-key` mode 600 through a temp file and rename; shown once.
- Placeholders for A5 in both bootstrap scripts, between `>>> PLACEHOLDER for package A5` and
  `<<< PLACEHOLDER for package A5`: they only echo "demo-control: skipped".

## 2. Tests

### 2.1 New: `infra/scripts/tests/tunnel/run.sh` (83 cases, all PASS)

Fakes log to `calls.log` and read state files; no cluster, network or real HOME is touched.

| Group | Covers |
|---|---|
| A | other-cluster check both ways (kind target, eks target): tunnel there (refuse), none (proceed), unreachable without flag (refuse), with flag (proceed, WARNING); missing `~/.kube/fyp-eks` counts as unreachable; a hang is given up at 10 s |
| B | happy paths on kind and EKS (EKS passes `--disable-openapi-validation` and values-eks) |
| C | refusals: token file missing, empty, mode 644, wrong shape; key file missing, wrong shape, mode 640; either namespace missing; release deployed or failed; no kind cluster; rollout failure; no registration line |
| D | secrecy: the token and key appear in no output and no logged command line |
| E | tunnel-down: deployed, absent, on EKS, no kind cluster |
| F | demo-key (fake HOME): shape, mode 600, printed once, no temp file left, second run, tunnel-up accepts it, usage |
| G | usage, exit 2 |
| H | check-eks-values on the real files, then mutations on a scratch copy (IMAGE, VERSION-OVERRIDE, HOST-PORT, SERVICE, PLACEMENT x2, CONTROL-PLANE, CHART-PIN each FAIL); tunnel chart render (TUNNEL_TOKEN only from the Secret) |

shellcheck 0.9.0: clean on all new and changed scripts, tests and fakes.

### 2.2 Existing suites, before and after (PASS lines, worktree)

| Suite | Before | After |
|---|---|---|
| aws-lab | 11 | 11 |
| candidate-summary | 16 | 16 |
| copy-out | 17 | 17 |
| cp-ctl | 53 | 53 |
| cp-hook | 38 | 38 |
| cp-status | 6 | 6 |
| eks-down | 152 | 152 |
| eks-run | 10 | 10 |
| eks-up | 4 | 4 |
| fault-timing | 13 | 13 |
| freeze-kill | 50 | 50 |
| incluster | 35 | 35 |
| issuer-record | 27 | 27 |
| link-probe | 7 | 7 |
| netchaos | 51 | 51 |
| pre-run-gate | 10 | 10 |
| prom-export | 3 | 3 |
| release-table | 29 | 29 |
| report-print | 10 | 10 |
| row-identity | 24 | 24 |
| scenario-run | 86 | 86 |
| secret-scripts | 43 | 43 |
| wallet-hook | 17 | 17 |
| tunnel (new) | - | 83 |

- All rc 0. FAIL strings inside freeze-kill, report-print, row-identity and scenario-run are
  expected mid-line text, the same before and after.
- issue-time (rc 2) and step7-verdicts (0 PASS) need git-ignored evidence present only in the
  main folder; run there they gave rc 0 with 11 and 41 PASS. Neither reads A1's files.
- Suites that read a bootstrap script: wallet-hook, cp-status, release-table. Their full outputs
  are identical before and after, with temp paths masked.
- `check-eks-values.sh`: PASS (seven values files, tunnel in RELEASES, Traefik part).

### 2.3 Kind check through the hostname (item 4)

The user ran `chmod 600 ~/.fyp-tunnel-token`, `demo-key.sh new` and
`tunnel-up.sh kind --other-unreachable-ok` in their own terminal. Then, from here:

- Before tunnel-up: `fyp-api.shawncloud.dev` and `fyp-control.shawncloud.dev` resolve to
  Cloudflare (104.21.19.135); one request gave HTTP 530 "error code: 1033" (no tunnel connected).
- After tunnel-up: release `tunnel` deployed 18:22:47Z; pod 1/1 on fyp-worker2; image
  `cloudflared@sha256:cfe98613...0254`; 4 "Registered tunnel connection" lines.
- 10 x `curl -s https://fyp-api.shawncloud.dev/api/loadgen/status`, 18:23:46Z: all HTTP 200,
  `application/json`, body has exactly L1's four fields `state`, `run_id`, `ends_at`,
  `checked_at` (`state: idle`). No HTML challenge page.

| # | total (ms) | # | total (ms) |
|---|---|---|---|
| 1 | 130.0 | 6 | 103.0 |
| 2 | 96.3 | 7 | 91.0 |
| 3 | 94.5 | 8 | 98.3 |
| 4 | 96.4 | 9 | 248.2 |
| 5 | 106.7 | 10 | 102.3 |

  Min 91.0, median 100.3, mean 116.7, max 248.2 ms (curl `time_total`, each a fresh connection
  from WSL).
- `fyp-control.shawncloud.dev/`: HTTP 502 text/plain, as expected while demo-control is not
  installed (cloudflared cannot reach the Service).
- `tunnel-down.sh kind`: rc 0, "TUNNEL: DOWN on kind."; release not found afterwards, both
  Secrets gone, `fyp-api` back to HTTP 530. The kind lock (13.4) is released.

## 3. Deviations

1. `CHART-PIN` in check-eks-values compares the `readonly TRAEFIK_CHART=` line of the two
   bootstrap scripts, because the values files hold no chart version.
2. `TUNNEL_REGISTER_WAIT_S` (default 60) can be set from the environment; the tests use it to
   avoid a 60 s wait.
3. `tunnel-up.sh` refuses when release `tunnel` is already deployed (no in-place replacement);
   run tunnel-down first. A new demo key therefore needs down then up.
4. Both secret files must be mode 600 or tighter and have the expected shape. The user's token
   file was 644 and needed `chmod 600` before the kind check.
5. The other-cluster check wraps `kubectl --request-timeout=10s` in `timeout 10`, because a
   request timeout alone does not cover exec-plugin or dial hangs.
6. A1 was merged to main before the kind check and this report, at the user's request.
7. The step-2 grep of `bootstrap-eks.sh` prints only the `CHART:` lines of the Traefik part; the
   full output is in check-eks-values' own run.

## 4. Facts for the next package

- cloudflared: tag `2026.12.0` (published 2026-12-03), index
  `sha256:cfe98613e211b393c5dd7dfd7adc4d302a16d87d7601b5f193edf343cc1e0254`;
  linux/amd64 `sha256:a6be94f4f1c8099e26560097c16155037e23764ac60c1bfb1274a1bf3a01a096`;
  linux/arm64 `sha256:9279d09c5f587cdbab2ae8caceb5ea6a9b887e003973d8af2056177e51ff5640`.
  Image user 65532:65532, entrypoint `cloudflared`, `NO_AUTOUPDATE=true`.
- Hostnames (remotely managed tunnel `fyp-cluster`): `fyp-api.shawncloud.dev` to
  `http://traefik.ingress.svc.cluster.local:80`; `fyp-control.shawncloud.dev` to
  `http://demo-control.experiment.svc.cluster.local:8080`. Without a connected tunnel Cloudflare
  answers 530 / 1033; with the tunnel but no origin, 502.
- Bot Fight Mode did not challenge curl on `fyp-api` (plain `curl -s`, no browser headers).
- Secret `experiment/demo-key`, key `key`, value `xxxx-xxxx-xxxx`; created only by
  `tunnel-up.sh` and deleted by `tunnel-down.sh`. A5's demo-control should read it from there
  and must start without it (it exists only while a tunnel is up).
- Secret `ingress/tunnel-token`, key `token`; the chart's env `TUNNEL_TOKEN`.
- A5 placeholders: `bootstrap-eks.sh` step 14 of 20, `bootstrap-local.sh` step 14 of 15,
  between the `>>> / <<< PLACEHOLDER for package A5` markers. They stay no-ops until A5 asks.
- Traefik on EKS: Service `traefik` ClusterIP, port 80 (web); pods on workload nodes only.
- Local files: `~/.fyp-tunnel-token` (user-supplied, mode 600), `~/.fyp-demo-key`
  (`demo-key.sh new`, mode 600).

## 5. Requests to other packages

- A5: add the demo-control chart to `RELEASES` in `check-eks-values.sh` (A1 owns the file;
  role `workload`, namespace `experiment`), and replace the two placeholders with the real step.
- A5: demo-control must listen on 8080 behind Service `demo-control` in `experiment`, the
  tunnel's route for `fyp-control`.
- User: keep Bot Fight Mode off (or skipped) for both hostnames; browsers from the frontend may
  be treated differently from curl.

## 6. Traefik render check (one time, helm v4.2.2)

Chart `oci://ghcr.io/traefik/helm/traefik@sha256:89dc66bab32a06520158f46019cce646dbc15fb9e8f4f53986c61fad2dcbbc9d`
(label `traefik-42.3.2`), kind values against kind values + EKS layer.

| Check | Result |
|---|---|
| Objects | ClusterRole/traefik-ingress, ClusterRoleBinding/traefik-ingress, Deployment/traefik, IngressClass/traefik, Service/traefik, ServiceAccount/traefik (both) |
| Images | SAME: `public.ecr.aws/docker/library/traefik@sha256:f4bb143d1135a579b630ed491e17ec50f6f7c9c6a30585ff3d385471d2a86f5a` |
| EKS placement | nodeSelector `fyp.io/role: workload` and its toleration only; no affinity |
| control-plane string in EKS render | 0 |
| hostPort | EKS 0, kind 1 (8088) |
| Service | ClusterIP, web port 80 |
| Diff between renders | hostPort 8088, nodeSelector and toleration only |
| Lines | 292 and 292 |
| sha256 kind render | `52fa142aa23f1373996a08ef09bd5f745d5ed3d9b89510829568ede68dac1ef7` |
| sha256 EKS render | `366871074ec4c55c8689da9455daf001525f6eb8c24761ad9f9b25e08d966cda` |
