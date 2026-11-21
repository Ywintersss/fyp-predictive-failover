#!/usr/bin/env bash
# Drives one Load Generator run end to end (brief B3, D133, D183).
#
#   steady [SECONDS]       no fault (default 600 s); routing-check.sh steady SECONDS
#                          runs alongside (exit checks 1, 3, 4, 5)
#   switchover [SECONDS]   default 300 s; switchover.sh starts 120 s after the start
#                          command returns (exit checks 2, 3, 5)
#
#   1. loadgen-0 must be Ready and idle, and CronJob wallet/db-reset suspended
#      (item 84.1; anything but true is a die). Then, before every run (D208, D205):
#      a. db-reset.sh: the database back to its fresh seed;
#      b. pre-run-gate.sh: Patroni and HAProxy settled (item 67);
#      c. gate-snapshot.sh <EV_TAG>-loadgen-<mode>-pre;
#      d. the database baseline on the primary (accounts, balance sum,
#         transactions, notifications);
#      e. each wallet service's request count from its /metrics/.
#      Any failure here is a die, and no run starts.
#   2. Collects the run's meta (infrastructure commit and dirty flag, the image of
#      every pod in data, wallet and experiment, Helm app versions, the reset
#      Job, gate pass time and snapshot path from step 1, the db-reset suspend
#      value, and the environment: kind or eks, the Kubernetes server version,
#      and instance type, zone, kubelet, OS image and node image of the nodes
#      running loadgen-0, the Patroni leader and the four services) and the
#      services' pod names, UIDs and restart counts.
#   3. Starts clockwatch.py on the host, beside this run's evidence.
#   4. Starts the run with `kubectl exec -i loadgen-0 -- loadgen start ... --meta-stdin`.
#      The run belongs to the server in loadgen-0: Ctrl-C here stops only this
#      script, never the run.
#   5. steady: routing-check.sh steady alongside. switchover: sleep 120 s, then switchover.sh.
#   6. Polls `loadgen status` (each poll under `timeout 20`) until the run has
#      ended, then copies runs/<run_id> with `kubectl cp --retries=3` to
#      docs/evidence/runs/<run_id>/ and compares the acks.jsonl line count in the
#      pod with the copy. A failed copy prints the manual command and exits
#      non-zero with no verdicts (the files stay in the pod). After the copy (no
#      reset): the database counts, the request counts and gate-snapshot.sh
#      ...-post again. For a switchover run, the issue time on t_s (D224,
#      correction 12: through loadgen-0's offset near the stamp):
#      ${EV}.issue-time.txt.
#   7. Compares the services' pods with step 2, runs `loadgen report` on the copy,
#      and prints one verdict line per exit check, then the step 7 verdicts:
#      every service served requests; money is conserved; transfer rows match
#      acknowledgements (item 84.2); and, for a switchover run, failures are explained and
#      the run recovered (last 60 s all ack).
#
# Rate 50/s (D109). Seed 20261105 unless LOADGEN_SEED is set. Intervals use
# `sleep` and the monotonic clock (D178); the wall clock only labels evidence.
# Host timings are operational, not measurements (D59), on kind and on EKS.
#
# EV_TAG (default p4s7) is the evidence prefix; eks-run.sh sets p5s2. On EKS
# run this only through infra/scripts/eks-run.sh (FYP_TARGET=eks).
#
# Exit: 0 every verdict passed; 1 a verdict failed or a step failed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`, so it never touches another context.
#
# --finish EV_PREFIX (brief P5-S2 Section 8 correction 14): finishes a run whose
# driver stopped after step 4 (the run itself goes on in loadgen-0). EV_PREFIX
# is that driver's evidence prefix, e.g. docs/evidence/20261121-173120-p5s2-
# loadgen-steady. It reads the mode, run ID and step 1 results from
# ${EV}.txt and the meta files, refuses unless loadgen-0 is idle with that run
# as its last run and no db-reset Job was created after the run started, then
# runs step 6 onwards: the copy-out, the after-reads, the post snapshot, the
# routing check's end (steady: routing-check.sh steady-finish), the report and
# the verdicts. Host clockwatch cannot be resumed: exit check 5 is printed as
# NOT JUDGED and does not count.
#
# Copy-out (correction 14): each file of runs/<run_id> is fetched gzipped in
# 32 KiB chunks, each chunk one short `kubectl exec` (gzip -nc FILE | tail -c
# +OFFSET | head -c 32768: gzip -n gives the same bytes every time), 4 at a
# time, each chunk retried up to 5 times; then the sha256 and size of every
# file and the acks.jsonl line count are checked against the pod. Exec
# streams to EKS from this machine were cut after about 17 s on 21 Nov, and
# kubectl cp failed every time on a 12 MB run.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/loadgen-run.sh steady|switchover [SECONDS]
#   infra/scripts/loadgen-run.sh --finish EV_PREFIX
set -euo pipefail

CLUSTER="fyp"
NS="experiment"
POD="loadgen-0"
RATE=50
SEED="${LOADGEN_SEED:-20261105}"
SWITCHOVER_AFTER_S=120
POLL_S=2
EV_TAG="${EV_TAG:-p4s7}"   # evidence prefix; eks-run.sh sets p5s2
[[ "${EV_TAG}" =~ ^[a-z0-9]+$ ]] || { echo "ERROR: EV_TAG must be lower-case letters and digits, got '${EV_TAG}'" >&2; exit 2; }
readonly EV_TAG
ENVIRONMENT=kind; [[ "${FYP_TARGET:-}" == eks ]] && ENVIRONMENT=eks
WALLET_SERVICES="account transaction query notification"
# Past the run's end: request drain (bounded at 45 s by the program) plus margin.
END_MARGIN_S=120

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s steady|switchover [SECONDS]\n       %s --finish EV_PREFIX\n' "$0" "$0" >&2; exit 2; }

FINISH=""
if [[ "${1:-}" == --finish ]]; then
  [[ $# -eq 2 ]] || usage
  FINISH="$(cd "$(dirname "$2")" 2>/dev/null && pwd)/$(basename "$2")"
  [[ -f "${FINISH}.txt" ]] || { echo "ERROR: --finish: no ${2}.txt" >&2; exit 2; }
  MODE="$(sed -n 's/^# loadgen-run.sh \(steady\|switchover\) \([0-9]*\) s,.*/\1/p' "${FINISH}.txt" | head -n 1)"
  SECONDS_ARG="$(sed -n 's/^# loadgen-run.sh \(steady\|switchover\) \([0-9]*\) s,.*/\2/p' "${FINISH}.txt" | head -n 1)"
  [[ -n "${MODE}" && -n "${SECONDS_ARG}" ]] || { echo "ERROR: --finish: no '# loadgen-run.sh <mode> <seconds> s' line in ${2}.txt" >&2; exit 2; }
  set -- "${MODE}" "${SECONDS_ARG}"
fi
MODE="${1:-}"
case "${MODE}" in
  steady)     SECONDS_ARG="${2:-600}" ;;
  switchover) SECONDS_ARG="${2:-300}" ;;
  *) usage ;;
esac
[[ $# -le 2 ]] || usage
[[ "${SECONDS_ARG}" =~ ^[1-9][0-9]*$ ]] || die "SECONDS must be a positive whole number, got '${SECONDS_ARG}'"
if [[ "${MODE}" == switchover && "${SECONDS_ARG}" -le "${SWITCHOVER_AFTER_S}" ]]; then
  die "a switchover run must last longer than ${SWITCHOVER_AFTER_S} s"
fi
[[ "${SEED}" =~ ^[0-9]+$ ]] || die "LOADGEN_SEED must be a whole number"

for tool in kubectl jq git python3 uv; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done

REPO_ROOT="$(git rev-parse --show-toplevel)"
SCRIPTS="${REPO_ROOT}/infra/scripts"
EVIDENCE="${REPO_ROOT}/docs/evidence"
EV="${EVIDENCE}/$(date -u +%Y%m%d-%H%M%S)-${EV_TAG}-loadgen-${MODE}"
[[ -z "${FINISH}" ]] || EV="${FINISH}"
mkdir -p "${EVIDENCE}/runs"

WORK="$(umask 077 && mktemp -d)"
BG_PIDS=()
# shellcheck disable=SC2317  # called only from the traps below
cleanup() {
  local p
  for p in "${BG_PIDS[@]}"; do kill "${p}" 2>/dev/null || true; done
  rm -rf "${WORK}"
}
trap cleanup EXIT
# shellcheck disable=SC2317
interrupted() {
  echo "Interrupted. The run, if started, continues in ${NS}/${POD}; stop it with:" >&2
  echo "  kubectl -n ${NS} exec ${POD} -- loadgen stop" >&2
  exit 130
}
trap interrupted INT TERM HUP
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi

# Everything printed from here on also goes to the main evidence file.
exec > >(tee -a "${EV}.txt") 2>&1

mono_ns() { python3 -I -c 'import time; print(time.monotonic_ns())'; }
wall()    { date -u +%FT%T.%3NZ; }   # labels only
lg()      { kubectl -n "${NS}" exec "$@"; }

# The database counts, read on the primary: psql in a Running Patroni pod
# (container patroni) through HAProxy :5000 as the superuser, database wallet,
# as in step 6 exit check 6. Tables and columns from the image's migrations:
# accounts.balance (001_core.sql), transactions (001), notifications (002).
# The password reaches the pod on stdin only (routing-check.sh's method).
# Writes key=value lines to $1; returns non-zero if the read fails or the
# answer did not come from a primary.
db_counts() { # outfile
  local pod
  pod="$(kubectl -n data get pods -l app.kubernetes.io/name=patroni --field-selector=status.phase=Running \
    -o go-template='{{range .items}}{{.metadata.name}}{{"\n"}}{{end}}' | awk 'NR == 1')"
  [[ -n "${pod}" ]] || { echo "no Running Patroni pod" >&2; return 1; }
  # shellcheck disable=SC2016  # expanded inside the pod
  kubectl -n data get secret patroni-credentials -o go-template='{{index .data "superuser-password"}}' | base64 -d \
    | awk '{print "*:*:*:postgres:" $0}' \
    | kubectl -n data exec -i "${pod}" -c patroni -- sh -c 'umask 077
PGPASSFILE="$(mktemp)"; export PGPASSFILE
trap '\''rm -f "$PGPASSFILE"'\'' EXIT
cat > "$PGPASSFILE"
PGCONNECT_TIMEOUT=2 psql -X -A -t -q -F " " -v ON_ERROR_STOP=1 -U postgres -d wallet -h haproxy.data.svc.cluster.local -p 5000 -c "
SELECT inet_server_addr(), pg_is_in_recovery(),
  (SELECT count(*) FROM accounts), (SELECT sum(balance) FROM accounts),
  (SELECT count(*) FROM transactions), (SELECT count(*) FROM transactions WHERE kind = '\''transfer'\''),
  (SELECT count(*) FROM notifications)"' > "${WORK}/db.raw" || return 1
  read -r server recovery accounts balance_sum transactions transfers notifications < "${WORK}/db.raw"
  printf 'via_pod=%s\nserver=%s\nin_recovery=%s\naccounts=%s\nbalance_sum=%s\ntransactions=%s\ntransfer_rows=%s\nnotifications=%s\n' \
    "${pod}" "${server}" "${recovery}" "${accounts}" "${balance_sum}" "${transactions}" "${transfers}" "${notifications}" > "$1"
  [[ "${recovery}" == "f" ]] || { echo "the answer came from a server in recovery (${server})" >&2; return 1; }
}

# Each wallet service's request count: sum(wallet_requests_total) from its
# /metrics/ through the API server's service proxy, excluding route
# "unmatched" (scrapes) and "/healthz" (probes). The proxy goes through the
# Service, which sends each request to one pod, so the count covers the whole
# service only while it has one ready replica: the Deployment's readyReplicas
# is recorded too, and the verdict fails above 1. Writes "service count ready"
# lines.
service_counts() { # outfile
  local s ready
  : > "$1"
  for s in ${WALLET_SERVICES}; do
    ready="$(kubectl -n wallet get deployment "${s}" -o jsonpath='{.status.readyReplicas}')" || return 1
    kubectl get --raw "/api/v1/namespaces/wallet/services/${s}:http/proxy/metrics/" > "${WORK}/metrics.txt" || return 1
    awk -v s="${s}" -v ready="${ready:-0}" '
      /^wallet_requests_total[{ ]/ && $0 !~ /route="unmatched"/ && $0 !~ /route="\/healthz"/ { n += $NF }
      END { printf "%s %d %d\n", s, n, ready }' "${WORK}/metrics.txt" >> "$1"
  done
}

# The services' pods: "name uid restarts" lines (also used by --finish).
service_pods() {
  kubectl -n wallet get pods -l app.kubernetes.io/component=services \
    -o go-template='{{range .items}}{{.metadata.name}} {{.metadata.uid}} {{range .status.containerStatuses}}{{.restartCount}}{{end}}{{"\n"}}{{end}}' \
    | sort
}

# gate-snapshot.sh from the repo root (it writes docs/evidence/ relative to the
# working directory); prints only the path it saved to.
snapshot() { # label
  local out
  out="$(cd "${REPO_ROOT}" && "${SCRIPTS}/gate-snapshot.sh" "$1" 2>&1)" || return 1
  sed -n 's/^Saved to //p' <<< "${out}" | tail -n 1
}

if [[ -z "${FINISH}" ]]; then
echo "# loadgen-run.sh ${MODE} ${SECONDS_ARG} s, rate ${RATE}/s, seed ${SEED}, ${ENVIRONMENT}, $(wall) (host timings are operational, not measurements)"
echo "Kubernetes context: $(kubectl config current-context)"
echo "evidence: ${EV#"${REPO_ROOT}"/}.*"

# ---------------------------------------------------------------- 1. ready and idle
ready="$(kubectl -n "${NS}" get pod "${POD}" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)"
[[ "${ready}" == "True" ]] || die "${NS}/${POD} is not Ready"
status0="$(lg "${POD}" -- loadgen status)" || die "loadgen status failed"
[[ "$(jq -r .state <<< "${status0}")" == "idle" ]] || die "a run is active in ${POD}: ${status0}"
echo "1. ${POD} Ready and idle (last run $(jq -r '.last_run_id // "none"' <<< "${status0}"))"
# A reset never overlaps a run (D118): the CronJob must stay suspended (item 84.1).
SUSPEND="$(kubectl -n wallet get cronjob db-reset -o jsonpath='{.spec.suspend}')" || die "could not read CronJob wallet/db-reset; no run started"
[[ "${SUSPEND}" == true ]] || die "CronJob wallet/db-reset has .spec.suspend '${SUSPEND:-<unset>}', not true; no run started"
echo "1. CronJob wallet/db-reset suspend: ${SUSPEND}"

# ---------------------------------------------------------------- 1a-e. before every run (D208)
"${SCRIPTS}/db-reset.sh" > "${EV}.reset.txt" 2>&1 || die "db-reset.sh failed (exit $?); no run started. See ${EV#"${REPO_ROOT}"/}.reset.txt"
RESET_JOB="$(grep -oE 'db-reset-[0-9]{8}t[0-9]{6}z' "${EV}.reset.txt" | head -n 1 || true)"
echo "1a. db-reset.sh: $(grep -E '^db-reset: ' "${EV}.reset.txt" || echo 'no verdict line'), Job ${RESET_JOB:-unknown}"
"${SCRIPTS}/pre-run-gate.sh" > "${EV}.gate.txt" 2>&1 || die "pre-run-gate.sh failed (exit $?); no run started. See ${EV#"${REPO_ROOT}"/}.gate.txt"
GATE_PASS_S="$(sed -n 's/^GATE: PASS after \([0-9.]*\) s.*/\1/p' "${EV}.gate.txt")"
echo "1b. pre-run-gate.sh: PASS after ${GATE_PASS_S} s"
SNAP_PRE="$(snapshot "${EV_TAG}-loadgen-${MODE}-pre")" || die "gate-snapshot.sh (pre) failed; no run started"
echo "1c. snapshot (pre): ${SNAP_PRE}"
db_counts "${EV}.db-before.txt" || die "database baseline failed; no run started"
echo "1d. database before: $(tr '\n' ' ' < "${EV}.db-before.txt")"
service_counts "${EV}.services-before.txt" || die "service request counts failed; no run started"
echo "1e. requests before: $(tr '\n' ' ' < "${EV}.services-before.txt")"

# ---------------------------------------------------------------- 2. meta and pods
service_pods > "${EV}.pods-before.txt"
dirty=false
[[ -z "$(git -C "${REPO_ROOT}" status --porcelain)" ]] || dirty=true
for ns in data wallet experiment; do kubectl -n "${ns}" get pods -o json; done > "${WORK}/pods.json"
jq -s '[.[].items[] | .metadata as $m | .status.containerStatuses[]? |
        {namespace: $m.namespace, pod: $m.name, container: .name, image: .image, image_id: .imageID}]' \
  "${WORK}/pods.json" > "${WORK}/images.json"
# Environment (4.8 item 3): server version and the nodes that matter to the
# run. The Patroni leader comes from /cluster (any member answers).
kubectl version -o json > "${WORK}/version.json"
kubectl get nodes -o json > "${WORK}/nodes.json"
: > "${WORK}/cluster.json"
for m in patroni-0 patroni-1 patroni-2; do
  kubectl get --raw "/api/v1/namespaces/data/pods/${m}:8008/proxy/cluster" > "${WORK}/cluster.json" 2>/dev/null && break
done
python3 -I - "${ENVIRONMENT}" "${WORK}/version.json" "${WORK}/nodes.json" "${WORK}/pods.json" "${WORK}/cluster.json" \
  "${POD}" "${WALLET_SERVICES}" > "${WORK}/env.json" <<'PY' || die "environment metadata could not be collected; no run started"
import json, sys

env, version, nodes_p, pods_p, cluster_p, lg_pod, services = sys.argv[1:8]
dec = json.JSONDecoder()
def concat(path):  # several JSON documents back to back
    text, out, i = open(path, encoding="utf-8").read(), [], 0
    while True:
        while i < len(text) and text[i].isspace():
            i += 1
        if i >= len(text):
            return out
        obj, i = dec.raw_decode(text, i)
        out.append(obj)
pods = {(p["metadata"]["namespace"], p["metadata"]["name"]): p for d in concat(pods_p) for p in d["items"]}
nodes = {n["metadata"]["name"]: n for n in json.load(open(nodes_p, encoding="utf-8"))["items"]}
try:
    leader = next(m["name"] for m in json.load(open(cluster_p, encoding="utf-8"))["members"] if m.get("role") == "leader")
except Exception:
    leader = None

def node_facts(name):
    n = nodes.get(name)
    if n is None:
        return {"node": name}
    lab, info = n["metadata"]["labels"], n["status"]["nodeInfo"]
    img = {k: v for k, v in lab.items() if k.startswith("eks.amazonaws.com/") and "image" in k}
    return {
        "node": name,
        "role": lab.get("fyp.io/role", "-"),
        "instance_type": lab.get("node.kubernetes.io/instance-type", "kind node (no instance-type label)" if env == "kind" else None),
        "zone": lab.get("topology.kubernetes.io/zone"),
        "kubelet": info.get("kubeletVersion"),
        "os_image": info.get("osImage"),
        "node_image": (next(iter(img.values())) if len(img) == 1 else (img or None)) if img
                      else f"no eks.amazonaws.com image label; osImage {info.get('osImage')}",
        "eks_labels": {k: v for k, v in sorted(lab.items()) if k.startswith("eks.amazonaws.com/")},
    }

def pod_node(ns, name):
    p = pods.get((ns, name))
    return p["spec"].get("nodeName") if p else None

placed = {"loadgen": ("experiment", lg_pod)}
if leader:
    placed["patroni_leader"] = ("data", leader)
for s in services.split():
    for (ns, name), p in pods.items():
        if ns == "wallet" and p["metadata"].get("labels", {}).get("app.kubernetes.io/name") == s \
                and p["status"].get("phase") == "Running":
            placed[s] = (ns, name)
            break
out = {"environment": env,
       "kubernetes_server_version": json.load(open(version, encoding="utf-8")).get("serverVersion", {}).get("gitVersion"),
       "nodes": {k: {"pod": f"{ns}/{name}", **node_facts(pod_node(ns, name))} for k, (ns, name) in placed.items()}}
print(json.dumps(out))
PY
helm list -A -o json | jq '[.[] | {name, namespace, revision, status, chart, app_version}]' > "${WORK}/helm.json"
jq -n \
  --arg commit "$(git -C "${REPO_ROOT}" rev-parse HEAD)" --argjson dirty "${dirty}" \
  --arg context "$(kubectl config current-context)" --arg mode "${MODE}" \
  --slurpfile images "${WORK}/images.json" --slurpfile helm "${WORK}/helm.json" \
  --rawfile pods "${EV}.pods-before.txt" \
  --arg reset_job "${RESET_JOB}" --arg gate_pass_s "${GATE_PASS_S}" --arg snap_pre "${SNAP_PRE}" \
  --arg suspend "${SUSPEND}" --slurpfile envinfo "${WORK}/env.json" \
  '{driver: "infra/scripts/loadgen-run.sh", mode: $mode, infra_commit: $commit, infra_dirty: $dirty,
    kube_context: $context, images: $images[0], helm_releases: $helm[0],
    services_pods_before: ($pods | split("\n") | map(select(length > 0))),
    reset_job: $reset_job, gate_pass_s: ($gate_pass_s | tonumber? // null), snapshot_pre: $snap_pre,
    db_reset_suspend: ($suspend == "true")} + $envinfo[0]' > "${EV}.meta.json"
echo "2. meta: commit $(jq -r .infra_commit "${EV}.meta.json" | cut -c1-12), dirty ${dirty}, $(jq '.images | length' "${EV}.meta.json") containers, $(jq '.helm_releases | length' "${EV}.meta.json") releases, environment $(jq -r .environment "${EV}.meta.json"), server $(jq -r .kubernetes_server_version "${EV}.meta.json"), db_reset_suspend $(jq -r .db_reset_suspend "${EV}.meta.json")"
jq -r '.nodes | to_entries[] | "   \(.key): \(.value.pod) on \(.value.node) (\(.value.role // "-"), \(.value.zone // "-"), \(.value.instance_type // "-"), kubelet \(.value.kubelet // "-"), node image \(.value.node_image // "-"))"' "${EV}.meta.json"
echo "-- services' pods before (name uid restarts)"; cat "${EV}.pods-before.txt"

# ---------------------------------------------------------------- 3. clockwatch
python3 -I "${SCRIPTS}/clockwatch.py" "$(( SECONDS_ARG + END_MARGIN_S ))" "${EV}.clock.txt" > /dev/null 2>&1 &
CLOCK_PID=$!
BG_PIDS+=("${CLOCK_PID}")
echo "3. clockwatch.py on the host, pid ${CLOCK_PID}, ${EV#"${REPO_ROOT}"/}.clock.txt"

# ---------------------------------------------------------------- 4. start
RUN_ID="$(lg -i "${POD}" -- loadgen start --seconds "${SECONDS_ARG}" --rate "${RATE}" --seed "${SEED}" \
  --scenario "${MODE}" --meta-stdin < "${EV}.meta.json")" || die "loadgen start failed"
T_START="$(mono_ns)"
[[ "${RUN_ID}" =~ ^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$ ]] || die "unexpected run ID: ${RUN_ID}"
echo "4. run ${RUN_ID} started at $(wall)"

# ---------------------------------------------------------------- 5. alongside
SIDE_RC=0
if [[ "${MODE}" == steady ]]; then
  "${SCRIPTS}/routing-check.sh" steady "${SECONDS_ARG}" > "${EV}.steady.txt" 2>&1 &
  SIDE_PID=$!
  BG_PIDS+=("${SIDE_PID}")
  echo "5. routing-check.sh steady ${SECONDS_ARG} alongside, pid ${SIDE_PID}"
else
  echo "5. switchover.sh in ${SWITCHOVER_AFTER_S} s"
  sleep "${SWITCHOVER_AFTER_S}"
  echo "   switchover.sh at $(wall), +$(python3 -I -c 'import sys,time; print(f"{(time.monotonic_ns()-int(sys.argv[1]))/1e9:.3f}")' "${T_START}") s after the start returned"
  set +e
  "${SCRIPTS}/switchover.sh" > "${EV}.switchover.txt" 2>&1
  SIDE_RC=$?
  set -e
  sed 's/^/   /' "${EV}.switchover.txt"
  echo "   switchover.sh exit ${SIDE_RC}"
fi
else
# ---------------------------------------------------------------- --finish (correction 14)
echo
echo "== loadgen-run.sh --finish ${EV#"${REPO_ROOT}"/}, $(wall), ${ENVIRONMENT} (host timings are operational, not measurements)"
echo "Kubernetes context: $(kubectl config current-context)"
RUN_ID="$(sed -n 's/^4\. run \(r-[0-9]\{8\}T[0-9]\{6\}Z-[0-9a-f]\{4\}\) started at.*/\1/p' "${EV}.txt" | head -n 1)"
[[ -n "${RUN_ID}" ]] || die "--finish: no '4. run <id> started' line in ${EV#"${REPO_ROOT}"/}.txt: the run never started"
for f in meta.json db-before.txt services-before.txt pods-before.txt; do
  [[ -s "${EV}.${f}" ]] || die "--finish: ${EV#"${REPO_ROOT}"/}.${f} is missing"
done
RESET_JOB="$(jq -r '.reset_job // ""' "${EV}.meta.json")"
GATE_PASS_S="$(jq -r '.gate_pass_s // ""' "${EV}.meta.json")"
SNAP_PRE="$(jq -r '.snapshot_pre // ""' "${EV}.meta.json")"
RUN_START_UTC="$(sed -n 's/^4\. run r-[^ ]* started at \(.*\)$/\1/p' "${EV}.txt" | head -n 1)"
echo "run ${RUN_ID} (${MODE} ${SECONDS_ARG} s) started at ${RUN_START_UTC}; reset Job ${RESET_JOB}, gate PASS after ${GATE_PASS_S} s"
# The after-reads are valid only if nothing has touched the database since:
# no later run (loadgen-0's last run is this one) and no reset Job since.
st="$(timeout 20 kubectl -n "${NS}" exec "${POD}" -- loadgen status)" || die "--finish: loadgen status failed"
[[ "$(jq -r .state <<< "${st}")" == idle ]] || die "--finish: a run is active in ${POD}: ${st}"
[[ "$(jq -r '.last_run_id // ""' <<< "${st}")" == "${RUN_ID}" ]] \
  || die "--finish: ${POD}'s last run is $(jq -r '.last_run_id // "none"' <<< "${st}"), not ${RUN_ID}: a later run touched the database"
later_resets="$(kubectl -n wallet get jobs -l app.kubernetes.io/name=db-reset -o json \
  | jq -r --arg t "${RUN_START_UTC%.*}Z" '[.items[] | select(.metadata.creationTimestamp > $t) | .metadata.name] | join(" ")')"
[[ -z "${later_resets}" ]] || die "--finish: db-reset Job(s) created after the run started: ${later_resets}"
echo "checks: ${POD} idle, last run ${RUN_ID}; no db-reset Job since ${RUN_START_UTC}"
SIDE_RC=0
if [[ "${MODE}" == switchover ]]; then
  SIDE_RC="$(sed -n 's/^   switchover.sh exit \([0-9]*\)$/\1/p' "${EV}.txt" | head -n 1)"
  [[ -n "${SIDE_RC}" && -s "${EV}.switchover.txt" ]] || die "--finish: the switchover's output or exit code is missing; the run cannot be finished"
fi
T_START="$(mono_ns)"
fi

# ---------------------------------------------------------------- 6. wait and copy
deadline=$(( T_START + (SECONDS_ARG + END_MARGIN_S) * 1000000000 ))
[[ -z "${FINISH}" ]] || deadline=$(( T_START + 60 * 1000000000 ))
while :; do
  # timeout 20: a hanging poll counts as a failed one and cannot run past the
  # deadline (U.b; Section 8 correction 10).
  st="$(timeout 20 kubectl -n "${NS}" exec "${POD}" -- loadgen status 2>/dev/null || echo '{}')"
  if [[ "$(jq -r '.state // ""' <<< "${st}")" == "idle" && "$(jq -r '.last_run_id // ""' <<< "${st}")" == "${RUN_ID}" ]]; then
    END_REASON="$(jq -r '.last_end_reason // "unknown"' <<< "${st}")"
    break
  fi
  (( $(mono_ns) < deadline )) || die "run ${RUN_ID} has not ended ${END_MARGIN_S} s after its planned end"
  sleep "${POLL_S}"
done
echo "6. run ended at $(wall): ${END_REASON}"
DEST="${EVIDENCE}/runs/${RUN_ID}"
# --finish may find the folder from an earlier --finish; fetch_run reuses it
# only if every file matches the pod's size and sha256.
[[ -n "${FINISH}" || ! -e "${DEST}" ]] || die "${DEST} already exists"
# Copy-out in short chunks (correction 14, header). The copy counts only if
# every file's size and sha256 and the acks.jsonl line count match the pod.
# Otherwise: no verdicts, the files stay in the pod, and the command that
# finishes the run later is printed.
copy_failed() { # reason
  local keep=""
  if [[ -e "${DEST}" ]]; then keep="${DEST}.partial-$(date -u +%Y%m%dT%H%M%SZ)"; mv "${DEST}" "${keep}"; fi
  echo "ERROR: copy-out failed: $1" >&2
  echo "The run's files are still in ${NS}/${POD} at /runs/${RUN_ID}. Finish the run later with:" >&2
  echo "  $([[ "${ENVIRONMENT}" == eks ]] && echo "infra/scripts/eks-run.sh ")loadgen-run.sh --finish ${EV#"${REPO_ROOT}"/}" >&2
  [[ -z "${keep}" ]] || echo "The partial copy was moved to ${keep#"${REPO_ROOT}"/}." >&2
  echo "No verdicts were computed." >&2
  exit 1
}
fetch_run() { # run_id dest
  python3 -I - "${NS}" "${POD}" "$1" "$2" <<'PY'
import concurrent.futures, gzip, hashlib, os, subprocess, sys, time

ns, pod, run_id, dest = sys.argv[1:5]
CHUNK, WORKERS, TRIES, TIMEOUT_S = 32768, 4, 5, 25
base = f"/runs/{run_id}"
retries = 0

def kexec(script, *args, binary=False):
    cmd = ["kubectl", "-n", ns, "exec", "-c", "loadgen", pod, "--", "sh", "-c", script, "sh", *args]
    r = subprocess.run(cmd, capture_output=True, timeout=TIMEOUT_S)
    if r.returncode != 0:
        raise RuntimeError(f"exit {r.returncode}: {r.stderr.decode(errors='replace').strip()[-200:]}")
    return r.stdout if binary else r.stdout.decode()

def tried(what, fn):
    global retries
    for n in range(1, TRIES + 1):
        try:
            return fn()
        except Exception as e:
            if n == TRIES:
                raise RuntimeError(f"{what}: {TRIES} attempts failed, last: {e}")
            retries += 1
            print(f"   retry {n}/{TRIES - 1} {what}: {str(e)[:160]}", flush=True)
            time.sleep(1)

t0 = time.monotonic()
reuse = os.path.isdir(dest)
listing = tried("list", lambda: kexec('cd "$1" && for f in *; do [ -f "$f" ] && printf "%s %s %s %s\n" "$f" "$(wc -c < "$f")" "$(sha256sum < "$f" | cut -d" " -f1)" "$(gzip -nc "$f" | wc -c)"; done', base))
files = [l.split() for l in listing.splitlines() if l.strip()]
if not files:
    sys.exit(f"no files in {base}")
if reuse:  # --finish after an earlier copy: keep it only if it matches the pod
    for name, size, sha, _ in files:
        path = os.path.join(dest, name)
        h = hashlib.sha256(open(path, "rb").read()).hexdigest() if os.path.isfile(path) else "missing"
        if h != sha or os.path.getsize(path) != int(size):
            sys.exit(f"{dest} exists and {name} does not match the pod ({h[:16]} vs {sha[:16]})")
        print(f"   {name}: already copied, {size} bytes, sha256 {sha[:16]} matches the pod", flush=True)
    sys.exit(0)
tmp = dest + ".fetching"
os.makedirs(tmp)
total_gz = 0
for name, size, sha, gzsize in files:
    size, gzsize = int(size), int(gzsize)
    n = (gzsize + CHUNK - 1) // CHUNK
    def chunk(i, name=name, gzsize=gzsize):
        want = min(CHUNK, gzsize - i * CHUNK)
        def get():
            b = kexec('gzip -nc "$1" | tail -c +"$2" | head -c "$3"', f"{base}/{name}", str(i * CHUNK + 1), str(CHUNK), binary=True)
            if len(b) != want:
                raise RuntimeError(f"short chunk: {len(b)} of {want} bytes")
            return b
        return tried(f"{name} chunk {i + 1}/{n}", get)
    with concurrent.futures.ThreadPoolExecutor(WORKERS) as ex:
        parts = list(ex.map(chunk, range(n)))
    raw = gzip.decompress(b"".join(parts))
    got = hashlib.sha256(raw).hexdigest()
    if len(raw) != size or got != sha:
        sys.exit(f"{name}: {len(raw)} bytes sha256 {got[:16]}, pod has {size} bytes sha256 {sha[:16]}")
    with open(os.path.join(tmp, name), "wb") as fh:
        fh.write(raw)
    total_gz += gzsize
    print(f"   {name}: {size} bytes ({gzsize} gzipped, {n} chunks), sha256 {sha[:16]} matches the pod", flush=True)
os.rename(tmp, dest)
print(f"   fetched {len(files)} files, {total_gz} bytes gzipped, in {time.monotonic() - t0:.1f} s, {retries} chunk retries", flush=True)
PY
}
set +e
fetch_run "${RUN_ID}" "${DEST}"
CP_RC=$?
set -e
rm -rf "${DEST}.fetching"
[[ "${CP_RC}" -eq 0 ]] || copy_failed "chunked fetch exit ${CP_RC}"
POD_LINES="$(timeout 20 kubectl -n "${NS}" exec -c loadgen "${POD}" -- wc -l "/runs/${RUN_ID}/acks.jsonl" 2>/dev/null | awk '{print $1}')" || POD_LINES=""
LOCAL_LINES="$(wc -l < "${DEST}/acks.jsonl" 2>/dev/null)" || LOCAL_LINES=""
[[ -n "${POD_LINES}" && "${POD_LINES}" == "${LOCAL_LINES}" ]] \
  || copy_failed "acks.jsonl has ${POD_LINES:-?} lines in the pod and ${LOCAL_LINES:-?} in the copy"
echo "   copied to ${DEST#"${REPO_ROOT}"/}: $(find "${DEST}" -type f -printf '%f ' | sort); acks.jsonl ${LOCAL_LINES} lines, as in the pod"

if [[ "${MODE}" == steady && -z "${FINISH}" ]]; then
  set +e
  wait "${SIDE_PID}"
  SIDE_RC=$?
  set -e
  echo "   routing-check.sh steady exit ${SIDE_RC}; $(grep -E '^RESULT' "${EV}.steady.txt" || echo 'no RESULT line')"
elif [[ "${MODE}" == steady ]]; then
  # The routing check stopped with the driver: its end is read now
  # (routing-check.sh steady-finish, correction 14).
  set +e
  "${SCRIPTS}/routing-check.sh" steady-finish "${EV}.steady.txt" > "${EV}.steady-finish.txt" 2>&1
  SIDE_RC=$?
  set -e
  echo "   routing-check.sh steady-finish exit ${SIDE_RC}; $(grep -E '^RESULT' "${EV}.steady-finish.txt" || echo 'no RESULT line')"
fi
if [[ -z "${FINISH}" ]]; then wait "${CLOCK_PID}" 2>/dev/null || true; fi
cp "${EV}.clock.txt" "${DEST}/clockwatch.txt" 2>/dev/null || true

# ---------------------------------------------------------------- 6. issue time on t_s (D224)
# The switchover's issue time from the runner container's wall clock, placed on
# t_s (loadgen-0's monotonic clock from schedule_start_mono_ns) through
# loadgen-0's own wall-minus-monotonic offset near the stamp (brief Section 8
# correction 12): the median of (sent_at - sent_mono_ns) over acks.jsonl rows
# with a non-null sent_at sent within 1 s of the stamp on the wall clock,
# widened to 5 s if fewer than 10 rows qualify. The conversion through the
# manifest's start anchors is printed beside it as the cross-check, with the
# difference (a wall clock that stepped or drifted since the start shows
# there). The same for the after stamp, and for the host's stamp (cross-check
# only). Recorded, not judged. tests/issue-time/run.sh reruns this block.
if [[ "${MODE}" == switchover ]]; then
  python3 -I - "${EV}.switchover.txt" "${DEST}/manifest.json" "${DEST}/acks.jsonl" > "${EV}.issue-time.txt" <<'PY' || echo "issue time could not be computed" >> "${EV}.issue-time.txt"
import json, statistics, sys
from datetime import datetime, timezone

sw, manifest, acks = sys.argv[1:4]
NS = 1_000_000_000
MIN_ROWS = 10
vals = {}
for line in open(sw, encoding="utf-8"):
    line = line.strip()
    for k in ("cluster_wall_ns_before", "cluster_wall_ns_after", "host_wall_ns_issue", "exec_pod", "exec_node"):
        if line.startswith(k + "="):
            vals[k] = line.split("=", 1)[1]
man = json.load(open(manifest, encoding="utf-8"))
start = man["clocks"]["start"]
w0, m0, s0 = start["wall_ns"], start["mono_ns"], man["clocks"]["schedule_start_mono_ns"]
anchor = w0 - m0                                   # wall minus monotonic at the start

def ns_of(iso):  # "2026-11-15T12:20:00.617468Z", microseconds
    d = datetime.strptime(iso, "%Y-%m-%dT%H:%M:%S.%fZ").replace(tzinfo=timezone.utc)
    return (int(d.replace(microsecond=0).timestamp()) * 1_000_000 + d.microsecond) * 1000

# (sent wall ns, wall - monotonic) for every row with a non-null sent_at.
rows = []
for l in open(acks, encoding="utf-8"):
    if l.strip():
        r = json.loads(l)
        if r.get("sent_at") and r.get("sent_mono_ns") is not None:
            sw_ns = ns_of(r["sent_at"])
            rows.append((sw_ns, sw_ns - r["sent_mono_ns"]))

def place(name, wall_ns, label):
    """Prints wall_ns on t_s through the offset near it, and the start-anchor cross-check."""
    window = 1
    near = [off for t, off in rows if abs(t - wall_ns) <= window * NS]
    note = ""
    if len(near) < MIN_ROWS:
        window = 5
        near = [off for t, off in rows if abs(t - wall_ns) <= window * NS]
        note = f" (fewer than {MIN_ROWS} rows within 1 s: window widened to 5 s)"
    by_anchor = (wall_ns - anchor - s0) / NS
    if not near:
        print(f"{name}: no row with sent_at within {window} s of the stamp; no figure ({label})")
        print(f"{name}_start_anchor = {by_anchor:.3f} s (cross-check only)")
        return None
    off = statistics.median(near)
    value = (wall_ns - off - s0) / NS
    print(f"{name} = {value:.3f} s ({label}; offset: median of {len(near)} rows within {window} s{note}, "
          f"spread {(max(near) - min(near)) / 1e6:.3f} ms)")
    print(f"{name}_start_anchor = {by_anchor:.3f} s (cross-check: start anchors); "
          f"start anchor minus near offset {(by_anchor - value) * 1000:+.1f} ms"
          + ("  ABOVE 5 ms: loadgen-0's wall clock stepped or drifted against its monotonic clock since the start (recorded, not judged)"
             if abs(by_anchor - value) > 0.005 else "  (within 5 ms)"))
    return value

print("# switchover issue time on t_s (D224, brief Section 8 correction 12), loadgen-run.sh")
print(f"start anchors: wall_ns {w0}, mono_ns {m0}; schedule_start_mono_ns {s0}; wall-mono {anchor}; rows with sent_at {len(rows)}")
print(f"runner: exec_pod {vals.get('exec_pod', '-')}, exec_node {vals.get('exec_node', '-')}")
if "cluster_wall_ns_before" not in vals:
    print("cluster wall clock: not in the switchover output; no cluster issue time")
    sys.exit(0)
cb = int(vals["cluster_wall_ns_before"])
issue = place("issue_t_s", cb, "cluster clock, before patronictl")
if "cluster_wall_ns_after" in vals:
    place("return_t_s", int(vals["cluster_wall_ns_after"]), "cluster clock, after patronictl")
else:
    print("return_t_s: cluster_wall_ns_after not printed")
if "host_wall_ns_issue" in vals:
    hi = int(vals["host_wall_ns_issue"])
    host = place("host_issue_t_s", hi, "host clock, cross-check only")
    if issue is not None and host is not None:
        print(f"cluster minus host {(issue - host) * 1000:.1f} ms")
PY
  sed 's/^/   /' "${EV}.issue-time.txt"
fi

# ---------------------------------------------------------------- 6a. after the run (no reset)
# A failure here is recorded and fails the verdicts that need it; the run's
# evidence is already copied.
DB_AFTER_OK=true
if db_counts "${EV}.db-after.txt"; then
  echo "6a. database after: $(tr '\n' ' ' < "${EV}.db-after.txt")"
else
  DB_AFTER_OK=false; echo "6a. database after: FAILED to read"
fi
SVC_AFTER_OK=true
if service_counts "${EV}.services-after.txt"; then
  echo "6b. requests after: $(tr '\n' ' ' < "${EV}.services-after.txt")"
else
  SVC_AFTER_OK=false; echo "6b. requests after: FAILED to read"
fi
SNAP_POST="$(snapshot "${EV_TAG}-loadgen-${MODE}-post")" || SNAP_POST="FAILED"
echo "6c. snapshot (post): ${SNAP_POST}"

# ---------------------------------------------------------------- 7. compare and report
service_pods > "${EV}.pods-after.txt"
echo "-- services' pods after (name uid restarts)"; cat "${EV}.pods-after.txt"
PODS_OK=false
cmp -s "${EV}.pods-before.txt" "${EV}.pods-after.txt" && PODS_OK=true

set +e
uv run --quiet --frozen --project "${REPO_ROOT}/infra/loadgen" loadgen report "${DEST}" > "${EV}.report.txt" 2>&1
REPORT_RC=$?
uv run --quiet --frozen --project "${REPO_ROOT}/infra/loadgen" loadgen report --json "${DEST}" > "${EV}.report.json" 2>/dev/null
set -e
echo "7. loadgen report exit ${REPORT_RC}"
if [[ "${MODE}" == switchover ]]; then
  echo 'note: the report'"'"'s "exit check 1 (rate and lag)" verdict applies to steady runs; ignore it for this run'
fi
cat "${EV}.report.txt"

R="${EV}.report.json"
jq -e . "${R}" > /dev/null 2>&1 || die "loadgen report gave no JSON"
CLOCK_STEPS="$(grep -cE 'wall clock stepped' "${EV}.clock.txt" || true)"
# A wall step inside the run shows as a jump in sent_at - sent_mono_ns between records.
STEP_IN_RUN="$(jq -r 'if (.largest_offset_jump_ms // 0 | fabs) > 50 then "yes" else "no" end' "${R}")"

verdicts=0
verdict() { # name ok(true|false) detail
  local mark=PASS
  [[ "$2" == true ]] || { mark=FAIL; verdicts=1; }
  printf 'exit check %s: %s  %s\n' "$1" "${mark}" "$3"
}
echo
echo "== verdicts (${MODE}, run ${RUN_ID})"
copy_ok="$(jq -r '(.validation_errors | length) == 0 and .rows_match_manifest and .seq_contiguous' "${R}")"
[[ "${END_REASON}" == completed ]] || copy_ok=false
if [[ "${MODE}" == steady ]]; then
  verdict 1 "$(jq -r .exit_check_1.pass "${R}")" \
    "rows $(jq -r .rows "${R}"), share $(jq -r .transfer_share "${R}"), lag p99 $(jq -r .lag.p99_ms "${R}") ms max $(jq -r .lag.max_ms "${R}") ms, null sent $(jq -r .null_sent "${R}"), in_flight max $(jq -r .max_in_flight "${R}"), PoolTimeout $(jq -r .pool_timeouts "${R}"), unexpected $(jq -r .unexpected_exceptions "${R}")"
fi
if [[ "${MODE}" == switchover ]]; then
  # Acked transfers, then non-acks, then acks again until the end of the run,
  # in send order (scheduled order for requests never sent), as the report orders them.
  read -r before nonack after <<< "$(python3 -I - "${DEST}/acks.jsonl" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
t = sorted((r for r in rows if r["op"] == "transfer"),
           key=lambda r: (r["sent_mono_ns"] if r["sent_mono_ns"] is not None else r["scheduled_mono_ns"], r["seq"]))
bad = [i for i, r in enumerate(t) if r["outcome"] != "ack"]
if not bad:
    print(len(t), 0, 0)
else:
    print(sum(1 for r in t[:bad[0]] if r["outcome"] == "ack"), len(bad), len(t) - bad[-1] - 1)
PY
)"
  ok=false
  [[ "${SIDE_RC}" -eq 0 && "${before}" -gt 0 && "${nonack}" -gt 0 && "${after}" -gt 0 && "${PODS_OK}" == true ]] && ok=true
  verdict 2 "${ok}" \
    "switchover.sh exit ${SIDE_RC}; transfers acked before ${before}, non-ack ${nonack} (codes $(jq -c .error_codes.transfer "${R}")), acked after ${after}; first non-ack $(jq -r '.transitions.transfer.first_non_ack.t_s // "-"' "${R}") s, last non-ack $(jq -r '.transitions.transfer.last_non_ack.t_s // "-"' "${R}") s, first ack after $(jq -r '.transitions.transfer.first_ack_after_last_non_ack.t_s // "-"' "${R}") s, longest ack gap $(jq -r '.transitions.transfer.longest_ack_gap_s // "-"' "${R}") s; reads non-ack $(jq -r .transitions.balance_read.non_ack "${R}"); service pods unchanged ${PODS_OK}"
fi
verdict 3 "${copy_ok}" "end_reason ${END_REASON}, rows $(jq -r .rows "${R}") vs manifest $(jq -r .manifest_rows_written "${R}"), validation errors $(jq '.validation_errors | length' "${R}")"
if [[ "${MODE}" == steady ]]; then
  ok=false; [[ "${SIDE_RC}" -eq 0 ]] && ok=true
  SIDE_FILE="${EV}.steady.txt"; [[ -z "${FINISH}" ]] || SIDE_FILE="${EV}.steady-finish.txt"
  verdict 4 "${ok}" "routing-check.sh steady$([[ -z "${FINISH}" ]] || echo '-finish') ${SECONDS_ARG}: exit ${SIDE_RC} ($(grep -cE ' FAIL' "${SIDE_FILE}" || true) server FAIL lines)"
fi
ok=false; [[ -s "${EV}.clock.txt" ]] && grep -q '^summary:' "${EV}.clock.txt" && ok=true
if [[ -n "${FINISH}" && "${ok}" == false ]]; then
  echo "exit check 5: NOT JUDGED  host clockwatch ended with the interrupted driver ($(grep -cE 'wall clock stepped' "${EV}.clock.txt" || true) steps logged before that); loadgen-0's own clock: largest jump $(jq -r .largest_offset_jump_ms "${EV}.report.json") ms, offset change $(jq -r .clock_offset_change_ms "${EV}.report.json") ms"
else
verdict 5 "${ok}" "clockwatch steps ${CLOCK_STEPS}; step inside the run: ${STEP_IN_RUN} (largest jump $(jq -r .largest_offset_jump_ms "${R}") ms, offset change $(jq -r .clock_offset_change_ms "${R}") ms)"
fi
echo "services' pods unchanged: ${PODS_OK}"
[[ "${PODS_OK}" == true ]] || verdicts=1

# ---------------------------------------------------------------- 7a. step 7 verdicts (D208)
# Computed on the host from the copied acks.jsonl and manifest.json and the
# before/after files, so a reader can rerun them. Each line: name, true|false,
# detail (tab-separated).
[[ "${DB_AFTER_OK}" == true ]] || : > "${EV}.db-after.txt"
[[ "${SVC_AFTER_OK}" == true ]] || : > "${EV}.services-after.txt"
python3 -I - "${MODE}" "${DEST}/acks.jsonl" "${DEST}/manifest.json" \
  "${EV}.db-before.txt" "${EV}.db-after.txt" "${EV}.services-before.txt" "${EV}.services-after.txt" \
  "${WALLET_SERVICES}" > "${WORK}/step7.tsv" <<'PY' || die "step 7 verdicts could not be computed"
import json, sys
from decimal import Decimal

mode, acks, manifest_path, dbb, dba, svb, sva, services = sys.argv[1:9]
NS = 1_000_000_000
WINDOW_MARGIN_NS = 10 * NS          # the client's per-phase timeout (D182)
LAST_S = 60

def kv(path):
    out = {}
    for line in open(path, encoding="utf-8"):
        if "=" in line:
            k, v = line.rstrip("\n").split("=", 1)
            out[k] = v
    return out

def counts(path):  # "service count ready" -> {service: (count, ready)}
    out = {}
    for line in open(path, encoding="utf-8"):
        parts = line.split()
        if len(parts) == 3:
            out[parts[0]] = (int(parts[1]), int(parts[2]))
    return out

def emit(name, ok, detail):
    print(f"{name}\t{'true' if ok else 'false'}\t{detail}")

rows = [json.loads(l) for l in open(acks, encoding="utf-8") if l.strip()]
man = json.load(open(manifest_path, encoding="utf-8"))
t0 = man["clocks"]["schedule_start_mono_ns"]
seconds = man["workload"]["seconds"]
ts = lambda ns: f"{(ns - t0) / NS:.3f}"
key = lambda r: r["sent_mono_ns"] if r["sent_mono_ns"] is not None else r["scheduled_mono_ns"]
never_sent = lambda r: r["outcome"] == "timeout" and r["sent_mono_ns"] is None
transfers = [r for r in rows if r["op"] == "transfer"]
rejected = [r for r in rows if r["outcome"] == "rejected"]
rej_txt = ", ".join(f"seq {r['seq']} {r['op']} http {r['http_status']} {r['error_code']}" for r in rejected[:10])

# Every service served requests. The counts come through the Service, so they
# cover a service only while it has exactly one ready replica.
b, a = counts(svb), counts(sva)
names = services.split()
per = [f"{s} {b[s][0] if s in b else '?'}->{a[s][0] if s in a else '?'}" for s in names]
multi = sorted({s for d in (b, a) for s in names if s in d and d[s][1] > 1})
ok = bool(a) and not multi and all(s in b and s in a and a[s][0] > b[s][0] for s in names)
emit("services served requests", ok, "; ".join(per) + ("" if a else " (after: not read)")
     + (f"; more than one ready replica: {', '.join(f'{s} (before {b[s][1] if s in b else chr(63)}, after {a[s][1] if s in a else chr(63)})' for s in multi)}, counts cover one pod only" if multi else "; one ready replica each"))

# Money is conserved.
db0, db1 = kv(dbb), kv(dba)
ok = bool(db1) and db0.get("accounts") == db1.get("accounts") \
    and Decimal(db0.get("balance_sum", "NaN")) == Decimal(db1.get("balance_sum", "NaN"))
emit("money conserved", ok, f"accounts {db0.get('accounts')}->{db1.get('accounts', '?')}, "
     f"balance sum {db0.get('balance_sum')}->{db1.get('balance_sum', '?')}")

# Rows match acknowledgements (D166). Never-sent requests cannot have committed.
acked = sum(1 for r in transfers if r["outcome"] == "ack")
maybe = [r for r in transfers if (r["outcome"] == "server_error" and r["http_status"] == 500)
         or (r["outcome"] == "timeout" and r["sent_mono_ns"] is not None) or r["outcome"] == "conn_error"]
ns_t = sum(1 for r in transfers if never_sent(r))
ns_all = sum(1 for r in rows if never_sent(r))
# Item 84.2: the bound applies to transfer rows (kind = 'transfer'), not to
# every transactions row; the total is printed, not judged.
t_before = int(db0.get("transfer_rows", "-1"))
t_after = int(db1["transfer_rows"]) if db1 and "transfer_rows" in db1 else None
ok = t_before == 0 and t_after is not None and acked <= t_after <= acked + len(maybe) and not rejected
emit("transfer rows match acknowledgements", ok,
     f"transfer rows before {t_before} (must be 0), after {t_after}; "
     f"transactions (all kinds, not judged) {db0.get('transactions', '?')}->{db1.get('transactions', '?')}; acked transfers {acked}, "
     f"may have committed {len(maybe)} (500 {sum(1 for r in maybe if r['outcome'] == 'server_error')}, "
     f"sent timeout {sum(1 for r in maybe if r['outcome'] == 'timeout')}, "
     f"conn_error {sum(1 for r in maybe if r['outcome'] == 'conn_error')}), bound [{acked}, {acked + len(maybe)}]; "
     f"never sent: {ns_t} transfers, {ns_all} all ops (outside the bound); "
     f"rejected {len(rejected)}" + (f" [{rej_txt}]" if rejected else "")
     + f"; notifications {db0.get('notifications')}->{db1.get('notifications', '?')} (recorded, not judged, D187)")

if mode == "switchover":
    # Failures are explained.
    bad = []
    for r in rows:
        if r["outcome"] == "ack":
            continue
        o, h = r["outcome"], r["http_status"]
        allowed = o in ("timeout", "conn_error") or (o == "server_error" and (h in (500, 503) if r["op"] == "transfer" else h == 503))
        if not allowed:
            bad.append(r)
    t503 = sorted((r for r in transfers if r["http_status"] == 503), key=lambda r: r["sent_mono_ns"])
    tc = [r for r in rows if r["outcome"] in ("timeout", "conn_error")]
    if t503:
        w0, w1 = t503[0]["sent_mono_ns"] - WINDOW_MARGIN_NS, t503[-1]["sent_mono_ns"] + WINDOW_MARGIN_NS
        outside = [r for r in tc if not (w0 <= key(r) <= w1)]
        win = f"window {ts(w0)}..{ts(w1)} s (transfer 503s {len(t503)}, first {ts(t503[0]['sent_mono_ns'])} s, last {ts(t503[-1]['sent_mono_ns'])} s)"
    else:
        outside, win = tc, "no transfer 503: the outage was not seen"
    ok = bool(t503) and not bad and not outside and not rejected
    codes = {}
    for r in rows:
        if r["outcome"] != "ack":
            k = f"{r['op']} {r['outcome']} {r['http_status']}"
            codes[k] = codes.get(k, 0) + 1
    emit("failures explained", ok,
         f"{win}; non-acks {dict(sorted(codes.items()))}; not an allowed status {len(bad)}"
         + (" [" + ", ".join(f"seq {r['seq']} {r['op']} {r['outcome']} {r['http_status']}" for r in bad[:10]) + "]" if bad else "")
         + f"; timeout/conn_error {len(tc)}, outside the window {len(outside)}"
         + (" [" + ", ".join(f"seq {r['seq']} {r['op']} {r['outcome']} at {ts(key(r))} s" for r in outside[:10]) + "]" if outside else "")
         + f"; never sent {ns_all} (placed by scheduled_mono_ns); rejected {len(rejected)}")

    # Recovered: every request scheduled in the last 60 s is ack.
    cut = (seconds - LAST_S) * NS
    last = [r for r in rows if r["scheduled_mono_ns"] - t0 >= cut]
    nonack = [r for r in last if r["outcome"] != "ack"]
    emit("recovered", bool(last) and not nonack,
         f"rows scheduled at or after {seconds - LAST_S} s of {seconds} s: {len(last)}, non-ack {len(nonack)}"
         + (" [" + ", ".join(f"seq {r['seq']} {r['op']} {r['outcome']} at {ts(r['scheduled_mono_ns'])} s" for r in nonack[:10]) + "]" if nonack else ""))
PY
while IFS=$'\t' read -r name ok detail; do
  mark=PASS
  [[ "${ok}" == true ]] || { mark=FAIL; verdicts=1; }
  printf 'step 7 check, %s: %s  %s\n' "${name}" "${mark}" "${detail}"
done < "${WORK}/step7.tsv"
echo "reset Job ${RESET_JOB:-unknown}; gate PASS after ${GATE_PASS_S} s; snapshots ${SNAP_PRE} and ${SNAP_POST}"
echo "evidence: ${EV#"${REPO_ROOT}"/}.* and ${DEST#"${REPO_ROOT}"/}/"
exit "${verdicts}"
