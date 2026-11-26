#!/usr/bin/env bash
# Drives one Load Generator run end to end (brief B3, D133, D183).
#
#   steady [SECONDS]       no fault (default 600 s); routing-check.sh steady SECONDS
#                          runs alongside (exit checks 1, 3, 4, 5)
#   switchover [SECONDS]   default 300 s; switchover.sh starts 120 s after the start
#                          command returns (exit checks 2, 3, 5)
#   crash [SECONDS]        default 300 s (brief P5-S3 4.5, D238): loadgen scenario
#                          switchover, fault_mode freeze-kill. 120 s after the start
#                          command returns, freeze-kill.sh --run freezes the Patroni
#                          leader and kills it ttl + 10 s later (D237), detached in
#                          chaos-daemon; ttl is read from Patroni's /config at the
#                          start of the run (refused if absent: run patroni-config.sh)
#
#   1. loadgen-0 must be Ready and idle, and CronJob wallet/db-reset suspended
#      (item 84.1; anything but true is a die). Patroni's timing settings in force
#      (ttl, loop_wait, retry_timeout, maximum_lag_on_failover) are read from REST
#      /config (D68) for the run's meta. Then, before every run (D208, D205):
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
#   5. steady: routing-check.sh steady alongside. switchover: sleep 120 s, then
#      switchover.sh. crash: sleep 120 s, read the leader, freeze-kill.sh --run
#      <leader> --delay <ttl + 10> --label <run id>, then freeze-kill.sh --result
#      every 5 s until exit_code= (up to delay + 60 s); every line goes to
#      ${EV}.fault.txt and the issuer's exit_code is the side exit code.
#   6. Polls `loadgen status` (each poll under `timeout 20`) until the run has
#      ended, then copies runs/<run_id> to docs/evidence/runs/<run_id>/ in short
#      gzipped chunks (the copy-out below) and checks every file's size and
#      sha256 and the acks.jsonl line count against the pod. A failed copy
#      prints the --finish command and exits non-zero with no verdicts (the
#      files stay in the pod). Then the fault times on t_s through
#      lib/issue_time.py (D224, correction 12: through loadgen-0's offset near
#      the stamp): switchover from ${EV}.switchover.txt, crash from
#      ${EV}.fault.txt; both write ${EV}.issue-time.txt. For a crash run, short
#      reads of Patroni's side into ${EV}.patroni/ (patronictl history, /cluster,
#      the old leader's logs before the kill (--previous) and after, the other
#      members' logs, all from 60 s before the freeze), the promotion and rejoin
#      times placed on t_s, and lib/fault_timing.py's envelope, MTTR,
#      disruption window and cross-check in ${EV}.envelope.txt and .json.
#      After that (no reset): the database counts, the request counts and
#      gate-snapshot.sh ...-post again.
#   7. Compares the services' pods with step 2, runs `loadgen report` on the copy,
#      and prints one verdict line per exit check, then the step 7 verdicts:
#      every service served requests; money is conserved; transfer rows match
#      acknowledgements (item 84.2); and, for switchover and crash runs, failures
#      are explained and the run recovered (last 60 s all ack). A steady run
#      also judges STABLE: the Patroni leader and its timeline in the post
#      snapshot equal those in the pre snapshot (brief P5-S3 4.7). A crash run
#      also judges "failover happened" (the leader after the run is not the one
#      frozen, and patronictl history shows the new leader's promotion before
#      kill_wall_ns_before) and "old member back" (a streaming replica on the
#      leader's new timeline at the end), and with FYP_TARGET=eks the envelope:
#      ENVELOPE: anything but OK is a FAIL, so the run exits non-zero and is
#      not one of the candidate's three (correction 18; on kind printed only).
#      Every mode also judges "rows by id" (correction 19, lib/row_identity.py):
#      the count and md5 of the transfer rows' ids in the database against
#      those of the acknowledged transfers' request_ids; on a difference the ids
#      are fetched in keyset chunks (500 ids per exec under timeout 15, halved
#      down to 100 after a failed exec, corrections 34.2 and 39.1) into
#      ${EV}.row-ids/ and acked-but-missing (the data loss) and
#      present-but-never-acked are listed. data_loss goes into the verdict line
#      and, for a crash run, ${EV}.envelope.txt.
#
# Rate 50/s (D109). Seed 20261105 unless LOADGEN_SEED is set. Intervals use
# `sleep` and the monotonic clock (D178); the wall clock only labels evidence.
# Host timings are operational, not measurements (D59), on kind and on EKS.
#
# EV_TAG (default p4s7) is the evidence prefix; eks-run.sh sets p5s3. On EKS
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
# Copy-out (correction 14; sizes from P5-S3 Section 10 correction 34.1): each
# file of runs/<run_id> is fetched gzipped in byte ranges, each one short
# `kubectl exec` (gzip -nc FILE | tail -c +OFFSET | head -c SIZE: gzip -n gives
# the same bytes every time) under a 15 s timeout, 4 at a time on kind and 6 on
# EKS (COPY_WORKERS, 1 to 8; correction 46). SIZE starts at 32 KiB and halves, down to 4 KiB, after a failed try
# (a slow success keeps it, correction 39.1); a failed range is retried at the
# current SIZE, up to 5 tries. COPY_EXEC_SPDY=1 uses SPDY instead of websockets. Then the sha256 and size of every file and the
# acks.jsonl line count are checked against the pod. Exec streams to EKS from
# this machine are cut after about 17 s (item 97), and kubectl cp failed every
# time on a 12 MB run (21 Nov).
#
# Usage (from anywhere inside the repo):
#   infra/scripts/loadgen-run.sh steady|switchover|crash [SECONDS]
#   infra/scripts/loadgen-run.sh --finish EV_PREFIX
set -euo pipefail

CLUSTER="fyp"
NS="experiment"
POD="loadgen-0"
RATE=50
SEED="${LOADGEN_SEED:-20261105}"
SWITCHOVER_AFTER_S=120
FAULT_AFTER_S=120          # crash runs: the freeze, as SWITCHOVER_AFTER_S
FAULT_POLL_S=5             # crash runs: freeze-kill.sh --result every 5 s
DEFAULT_MAX_LAG=1048576    # Patroni's maximum_lag_on_failover when /config has none
POLL_S=2
EV_TAG="${EV_TAG:-p4s7}"   # evidence prefix; eks-run.sh sets p5s3
[[ "${EV_TAG}" =~ ^[a-z0-9]+$ ]] || { echo "ERROR: EV_TAG must be lower-case letters and digits, got '${EV_TAG}'" >&2; exit 2; }
readonly EV_TAG
ENVIRONMENT=kind; [[ "${FYP_TARGET:-}" == eks ]] && ENVIRONMENT=eks
# Copy-out workers (correction 46): 6 on EKS, where both copy-outs of 24 Nov
# used 6 and both probes recommended it; kind keeps fetch_run's default of 4.
# A COPY_WORKERS already set wins.
if [[ "${ENVIRONMENT}" == eks ]]; then export COPY_WORKERS="${COPY_WORKERS:-6}"; fi
WALLET_SERVICES="account transaction query notification"
# Past the run's end: request drain (bounded at 45 s by the program) plus margin.
END_MARGIN_S=120

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s steady|switchover|crash [SECONDS]\n       %s --finish EV_PREFIX\n' "$0" "$0" >&2; exit 2; }

FINISH=""
if [[ "${1:-}" == --finish ]]; then
  [[ $# -eq 2 ]] || usage
  FINISH="$(cd "$(dirname "$2")" 2>/dev/null && pwd)/$(basename "$2")"
  [[ -f "${FINISH}.txt" ]] || { echo "ERROR: --finish: no ${2}.txt" >&2; exit 2; }
  MODE="$(sed -n 's/^# loadgen-run.sh \(steady\|switchover\|crash\) \([0-9]*\) s,.*/\1/p' "${FINISH}.txt" | head -n 1)"
  SECONDS_ARG="$(sed -n 's/^# loadgen-run.sh \(steady\|switchover\|crash\) \([0-9]*\) s,.*/\2/p' "${FINISH}.txt" | head -n 1)"
  [[ -n "${MODE}" && -n "${SECONDS_ARG}" ]] || { echo "ERROR: --finish: no '# loadgen-run.sh <mode> <seconds> s' line in ${2}.txt" >&2; exit 2; }
  set -- "${MODE}" "${SECONDS_ARG}"
fi
MODE="${1:-}"
case "${MODE}" in
  steady)     SECONDS_ARG="${2:-600}" ;;
  switchover) SECONDS_ARG="${2:-300}" ;;
  crash)      SECONDS_ARG="${2:-300}" ;;
  *) usage ;;
esac
[[ $# -le 2 ]] || usage
[[ "${SECONDS_ARG}" =~ ^[1-9][0-9]*$ ]] || die "SECONDS must be a positive whole number, got '${SECONDS_ARG}'"
if [[ "${MODE}" == switchover && "${SECONDS_ARG}" -le "${SWITCHOVER_AFTER_S}" ]]; then
  die "a switchover run must last longer than ${SWITCHOVER_AFTER_S} s"
fi
if [[ "${MODE}" == crash && "${SECONDS_ARG}" -le "${FAULT_AFTER_S}" ]]; then
  die "a crash run must last longer than ${FAULT_AFTER_S} s"
fi
# The loadgen program knows only steady and switchover (cli.py:145): a crash
# run is scenario switchover; the real mode is in the meta (D238).
SCENARIO="${MODE}"; [[ "${MODE}" == crash ]] && SCENARIO=switchover
FAULT_MODE=none
case "${MODE}" in switchover) FAULT_MODE=patroni-switchover ;; crash) FAULT_MODE=freeze-kill ;; esac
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

# Patroni /cluster from the first member that answers, into $1.
patroni_cluster() { # outfile
  local m
  for m in patroni-0 patroni-1 patroni-2; do
    timeout 20 kubectl get --raw "/api/v1/namespaces/data/pods/${m}:8008/proxy/cluster" > "$1" 2>/dev/null && return 0
  done
  return 1
}

# freeze-kill.sh --result every FAULT_POLL_S s until the issuer's exit_code=
# appears, up to its delay + 60 s; appends the output to ${EV}.fault.txt and
# sets SIDE_RC to the issuer's exit_code (1 if none came).
fault_result() {
  local deadline
  deadline=$(( $(mono_ns) + (FK_DELAY + 60) * 1000000000 ))
  while :; do
    sleep "${FAULT_POLL_S}"
    "${SCRIPTS}/freeze-kill.sh" --result "${RUN_ID}" "${FAULT_LEADER}" > "${WORK}/fk-result.txt" 2>&1 || true
    grep -q '^exit_code=' "${WORK}/fk-result.txt" && break
    if (( $(mono_ns) >= deadline )); then
      echo "   no exit_code= from the issuer ${FK_DELAY} + 60 s after the start: the run fails (end it with freeze-kill.sh --kill-frozen if a container is left frozen)"
      break
    fi
  done
  { echo "# freeze-kill.sh --result ${RUN_ID} ${FAULT_LEADER}, $(wall)"; cat "${WORK}/fk-result.txt"; } >> "${EV}.fault.txt"
  SIDE_RC="$(sed -n 's/^exit_code=\([0-9]*\)$/\1/p' "${WORK}/fk-result.txt" | tail -n 1)"
  [[ -n "${SIDE_RC}" ]] || SIDE_RC=1
}

# >>> correction 53.3
# Brief P5-S3 Section 10 correction 53.3. A failed `freeze-kill.sh --run`
# exec does not prove that nothing was frozen: the detached issuer may have
# started before the exec was cut. So the issuer's own record is read first,
# up to ISSUER_TRIES times, ISSUER_RETRY_S apart, and the run is judged from
# it. Sets ISSUER_STATE:
#   started  the record exists (issuer_pid= or issuer_started_wall_ns=): the
#            fault was issued; the caller goes on polling with fault_result
#   missing  freeze-kill.sh printed result=missing: no issuer ran on the
#            node, nothing was frozen
#   unknown  no read worked: whether the leader is frozen is not known
# Every read is appended to ${EV}.fault.txt.
ISSUER_TRIES=3
ISSUER_RETRY_S=10
issuer_record() {
  local try
  ISSUER_STATE=unknown
  for ((try = 1; try <= ISSUER_TRIES; try++)); do
    "${SCRIPTS}/freeze-kill.sh" --result "${RUN_ID}" "${FAULT_LEADER}" > "${WORK}/fk-record.txt" 2>&1 || true
    { echo "# freeze-kill.sh --result ${RUN_ID} ${FAULT_LEADER} (record read ${try}/${ISSUER_TRIES}), $(wall)"; cat "${WORK}/fk-record.txt"; } >> "${EV}.fault.txt"
    if grep -qE '^(issuer_pid|issuer_started_wall_ns)=' "${WORK}/fk-record.txt"; then
      ISSUER_STATE=started; return 0
    fi
    if grep -q '^result=missing' "${WORK}/fk-record.txt"; then
      ISSUER_STATE=missing; return 0
    fi
    echo "   issuer record read ${try}/${ISSUER_TRIES} failed: $(tail -n 2 "${WORK}/fk-record.txt" | tr '\n' ' ')"
    if [[ "${try}" -lt "${ISSUER_TRIES}" ]]; then sleep "${ISSUER_RETRY_S}"; fi
  done
}

# Step 6a's database read, retried once after 10 s (correction 53.3).
db_counts_retry() { # outfile
  db_counts "$1" && return 0
  echo "   6a. database read failed; retrying once in 10 s"
  sleep 10
  db_counts "$1"
}
# <<< correction 53.3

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
# Patroni's timing settings in force, as Patroni reports them (D68): REST
# /config through the pod proxy. Absent keys are Patroni's defaults
# (context pass G.2); a crash run needs ttl written (patroni-config.sh).
PCONF_MEMBER=""
for m in patroni-0 patroni-1 patroni-2; do
  if timeout 20 kubectl get --raw "/api/v1/namespaces/data/pods/${m}:8008/proxy/config" > "${WORK}/pconfig.json" 2>/dev/null \
     && jq -e 'type == "object"' "${WORK}/pconfig.json" > /dev/null 2>&1; then
    PCONF_MEMBER="${m}"; break
  fi
done
[[ -n "${PCONF_MEMBER}" ]] || die "no Patroni member answered /config; no run started"
jq --arg m "${PCONF_MEMBER}" --arg at "$(wall)" --argjson dlag "${DEFAULT_MAX_LAG}" \
  '{ttl: (.ttl // null), loop_wait: (.loop_wait // null), retry_timeout: (.retry_timeout // null),
    maximum_lag_on_failover: (.maximum_lag_on_failover // null),
    maximum_lag_on_failover_note: (if .maximum_lag_on_failover then "set" else "absent: Patroni default \($dlag)" end),
    source: "REST /config of \($m) at \($at)"}' "${WORK}/pconfig.json" > "${WORK}/patroni-config.json"
TTL="$(jq -r '.ttl // ""' "${WORK}/patroni-config.json")"
echo "1. Patroni settings ($(jq -r .source "${WORK}/patroni-config.json")): ttl ${TTL:-absent}, loop_wait $(jq -r '.loop_wait // "absent"' "${WORK}/patroni-config.json"), retry_timeout $(jq -r '.retry_timeout // "absent"' "${WORK}/patroni-config.json"), maximum_lag_on_failover $(jq -r '.maximum_lag_on_failover // .maximum_lag_on_failover_note' "${WORK}/patroni-config.json")"
if [[ "${MODE}" == crash ]]; then
  [[ "${TTL}" =~ ^[0-9]+$ ]] || die "Patroni /config has no ttl: run patroni-config.sh first; no run started"
  FK_DELAY=$(( TTL + 10 ))
  echo "1. crash: freeze at +${FAULT_AFTER_S} s, kill ${FK_DELAY} s after the confirmed freeze (ttl ${TTL} + 10, D237)"
fi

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
# Releases. On EKS (24 Nov 2026, session 2): `helm list -A` downloads every
# release Secret (chaos-mesh's is about 600 KB), and the link reset those
# reads, killing two runs here before their load started. So on EKS the
# release records come from the Secrets' labels through the server-side table
# (no Secret data crosses the link), and chart and app_version from each
# chart's Chart.yaml in this repository at HEAD, labelled as such (chaos-mesh:
# the pinned VERSION in chaos-mesh-install.sh). On kind: helm list, as before.
if [[ "${ENVIRONMENT}" == eks ]]; then
  kubectl get secrets -A -l owner=helm -L name,version,status --no-headers > "${WORK}/helm-table.txt"
  python3 -I - "${WORK}/helm-table.txt" "${REPO_ROOT}" "$(git -C "${REPO_ROOT}" rev-parse HEAD)" > "${WORK}/helm.json" <<'PY'
import json, os, re, sys
table, root, commit = sys.argv[1:4]
def chart_meta(name):
    p = os.path.join(root, "infra", "charts", name, "Chart.yaml")
    if os.path.isfile(p):
        y = {k: v.strip().strip('"') for k, v in re.findall(r"^(name|version|appVersion):\s*(.+)$", open(p).read(), re.M)}
        return f"{y.get('name', name)}-{y.get('version', '?')}", y.get("appVersion")
    if name == "chaos-mesh":
        m = re.search(r'^VERSION="([^"]+)"', open(os.path.join(root, "infra", "scripts", "chaos-mesh-install.sh")).read(), re.M)
        return f"chaos-mesh-{m.group(1) if m else '?'}", m.group(1) if m else None
    return None, None
out = []
for line in open(table):
    f = line.split()
    if len(f) < 8:
        continue
    ns, rel, rev, status = f[0], f[5], f[6], f[7]
    chart, app = chart_meta(rel)
    out.append({"name": rel, "namespace": ns, "revision": int(rev) if rev.isdigit() else rev, "status": status,
                "chart": chart, "app_version": app,
                "source": f"status and revision from the release Secret labels; chart and app_version from the repo at {commit}"})
if not out:
    sys.exit("no helm release Secrets in the table")
print(json.dumps(sorted(out, key=lambda r: (r["namespace"], r["name"], str(r["revision"])))))
PY
else
  helm list -A -o json | jq '[.[] | {name, namespace, revision, status, chart, app_version}]' > "${WORK}/helm.json"
fi
jq -n \
  --arg commit "$(git -C "${REPO_ROOT}" rev-parse HEAD)" --argjson dirty "${dirty}" \
  --arg context "$(kubectl config current-context)" --arg mode "${MODE}" \
  --slurpfile images "${WORK}/images.json" --slurpfile helm "${WORK}/helm.json" \
  --rawfile pods "${EV}.pods-before.txt" \
  --arg reset_job "${RESET_JOB}" --arg gate_pass_s "${GATE_PASS_S}" --arg snap_pre "${SNAP_PRE}" \
  --arg suspend "${SUSPEND}" --slurpfile envinfo "${WORK}/env.json" \
  --arg scenario "${SCENARIO}" --arg fault_mode "${FAULT_MODE}" --slurpfile pconf "${WORK}/patroni-config.json" \
  '{driver: "infra/scripts/loadgen-run.sh", mode: $mode, script_mode: $mode, loadgen_scenario: $scenario,
    fault_mode: $fault_mode, patroni_config: $pconf[0], infra_commit: $commit, infra_dirty: $dirty,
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
  --scenario "${SCENARIO}" --meta-stdin < "${EV}.meta.json")" || die "loadgen start failed"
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
elif [[ "${MODE}" == crash ]]; then
  echo "5. freeze-kill.sh in ${FAULT_AFTER_S} s: freeze the leader, kill ${FK_DELAY} s after the confirmed freeze"
  sleep "${FAULT_AFTER_S}"
  echo "   fault at $(wall), +$(python3 -I -c 'import sys,time; print(f"{(time.monotonic_ns()-int(sys.argv[1]))/1e9:.3f}")' "${T_START}") s after the start returned"
  FAULT_LEADER=""; FAULT_TL=""
  if patroni_cluster "${WORK}/cluster-fault.json"; then
    FAULT_LEADER="$(jq -r '[.members[] | select(.role == "leader") | .name] | if length == 1 then .[0] else "" end' "${WORK}/cluster-fault.json")"
    FAULT_TL="$(jq -r '[.members[] | select(.role == "leader") | .timeline][0] // ""' "${WORK}/cluster-fault.json")"
  fi
  {
    echo "# loadgen-run.sh crash: freeze-kill.sh --run ${FAULT_LEADER:-?} --delay ${FK_DELAY} --label ${RUN_ID}, $(wall)"
    echo "fault_leader=${FAULT_LEADER}"
    echo "fault_timeline=${FAULT_TL}"
  } > "${EV}.fault.txt"
  if [[ -z "${FAULT_LEADER}" ]]; then
    echo "   no single Patroni leader in /cluster: no fault issued" | tee -a "${EV}.fault.txt"
    SIDE_RC=1
  else
    set +e
    "${SCRIPTS}/freeze-kill.sh" --run "${FAULT_LEADER}" --delay "${FK_DELAY}" --label "${RUN_ID}" >> "${EV}.fault.txt" 2>&1
    START_RC=$?
    set -e
    sed 's/^/   /' "${EV}.fault.txt"
    if [[ "${START_RC}" -eq 0 ]]; then
      echo "   issuer started; freeze-kill.sh --result every ${FAULT_POLL_S} s"
      fault_result
      sed -n '/^# freeze-kill.sh --result/,$p' "${EV}.fault.txt" | sed 's/^/   /'
    else
      # Correction 53.3: judge from the issuer's record, not from the exec.
      echo "   freeze-kill.sh --run exit ${START_RC}: reading the issuer's record before judging"
      issuer_record
      case "${ISSUER_STATE}" in
        started)
          echo "   the issuer's record exists: the fault was issued; freeze-kill.sh --result every ${FAULT_POLL_S} s"
          fault_result
          sed -n '/^# freeze-kill.sh --result [^(]*, /,$p' "${EV}.fault.txt" | sed 's/^/   /' ;;
        missing)
          echo "   no issuer record on the node (result=missing): nothing frozen, no fault issued"
          SIDE_RC=1 ;;
        *)
          echo "   the issuer's record could not be read in ${ISSUER_TRIES} tries: unknown whether ${FAULT_LEADER} is frozen; no fault time"
          echo "   check with freeze-kill.sh --result ${RUN_ID} ${FAULT_LEADER}; if it is frozen, end it with freeze-kill.sh --kill-frozen ${FAULT_LEADER}"
          SIDE_RC=1 ;;
      esac
    fi
  fi
  echo "   freeze-kill.sh exit ${SIDE_RC}"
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
elif [[ "${MODE}" == crash ]]; then
  [[ -s "${EV}.fault.txt" ]] || die "--finish: ${EV#"${REPO_ROOT}"/}.fault.txt is missing: no fault was issued; the run cannot be finished"
  FAULT_LEADER="$(sed -n 's/^fault_leader=//p' "${EV}.fault.txt" | head -n 1)"
  TTL="$(jq -r '.patroni_config.ttl // ""' "${EV}.meta.json")"
  [[ -n "${FAULT_LEADER}" && "${TTL}" =~ ^[0-9]+$ ]] || die "--finish: no fault_leader in the fault file or no ttl in the meta"
  FK_DELAY=$(( TTL + 10 ))
  if grep -q '^exit_code=' "${EV}.fault.txt"; then
    SIDE_RC="$(sed -n 's/^exit_code=\([0-9]*\)$/\1/p' "${EV}.fault.txt" | tail -n 1)"
  else
    echo "the issuer's result was not read before the driver stopped: freeze-kill.sh --result ${RUN_ID} ${FAULT_LEADER}"
    FAULT_POLL_S=0
    fault_result
  fi
  echo "freeze-kill exit ${SIDE_RC}"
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
# Chunk sizing (brief P5-S3 Section 10 corrections 34.1 and 39.1): every exec
# should end well inside the 17 s cut. A chunk is a byte range of a file's
# gzip stream. Ranges wait in one queue (all files); a worker takes the front
# range and fetches its first SIZE bytes, putting the rest back at the front.
# SIZE starts at 32 KiB and never grows. A failed try (cut, timeout, short
# read, kubectl error) sets SIZE to half the size it asked for (never below
# 4 KiB); a slow success (over 10 s) keeps SIZE and is only counted. A failed
# range goes back to the front and is retried at the SIZE of that moment, so
# a retry may cover less than the first try did. 15 s per exec, 5 tries per
# range start, COPY_WORKERS workers (1 to 8, default 4; 6 on EKS, set above). COPY_EXEC_SPDY=1 runs
# every exec over SPDY (KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false) instead of
# kubectl's default websockets (correction 39.3).
fetch_run() { # run_id dest
  python3 -I - "${NS}" "${POD}" "$1" "$2" <<'PY'
import collections, gzip, hashlib, os, subprocess, sys, threading, time

ns, pod, run_id, dest = sys.argv[1:5]
CHUNK_MAX, CHUNK_MIN, SLOW_S, TRIES, TIMEOUT_S = 32768, 4096, 10.0, 5, 15
try:
    WORKERS = int(os.environ.get("COPY_WORKERS", "4"))
except ValueError:
    WORKERS = 0
if not 1 <= WORKERS <= 8:
    sys.exit(f"COPY_WORKERS must be 1 to 8, got {os.environ.get('COPY_WORKERS')!r}")
SPDY = os.environ.get("COPY_EXEC_SPDY", "0") or "0"
if SPDY not in ("0", "1"):
    sys.exit(f"COPY_EXEC_SPDY must be 0 or 1, got {SPDY!r}")
ENV = dict(os.environ)
if SPDY == "1":
    ENV["KUBECTL_REMOTE_COMMAND_WEBSOCKETS"] = "false"
PROTO = "spdy" if SPDY == "1" else "websockets"
base = f"/runs/{run_id}"
retries = 0
print(f"   copy-out over kubectl exec, protocol {PROTO}, {WORKERS} workers", flush=True)

def kexec(script, *args, binary=False):
    cmd = ["kubectl", "-n", ns, "exec", "-c", "loadgen", pod, "--", "sh", "-c", script, "sh", *args]
    try:
        r = subprocess.run(cmd, capture_output=True, timeout=TIMEOUT_S, env=ENV)
    except subprocess.TimeoutExpired:
        raise RuntimeError(f"timeout {TIMEOUT_S} s")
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
info = {name: (int(size), sha, int(gzsize)) for name, size, sha, gzsize in files}
total_gz = sum(g for _, _, g in info.values())
queue = collections.deque((name, 0, g) for name, (_, _, g) in info.items() if g > 0)
parts = {name: {} for name in info}   # name -> {start: bytes}
tries = collections.Counter()         # (name, start) -> failed tries
lock = threading.Condition()
st = {"size": CHUNK_MAX, "busy": 0, "error": None, "done_bytes": 0, "chunks": 0, "slow": 0, "next_report": time.monotonic() + 60}

def shrink(asked, why):
    # Half the size this chunk asked for, never below the floor and never
    # above the current size (another worker may have halved already).
    new = max(CHUNK_MIN, min(st["size"], asked // 2))
    if new < st["size"]:
        print(f"   chunk size {st['size']} -> {new} bytes ({why})", flush=True)
        st["size"] = new

def worker():
    global retries
    while True:
        with lock:
            while not queue and st["busy"] and st["error"] is None:
                lock.wait()
            if st["error"] is not None or not queue:
                return
            name, start, end = queue.popleft()
            asked = st["size"]
            stop = min(end, start + asked)
            if stop < end:
                queue.appendleft((name, stop, end))
            st["busy"] += 1
        want = stop - start
        t = time.monotonic()
        try:
            b = kexec('gzip -nc "$1" | tail -c +"$2" | head -c "$3"', f"{base}/{name}", str(start + 1), str(want), binary=True)
            if len(b) != want:
                raise RuntimeError(f"short chunk: {len(b)} of {want} bytes")
            err = None
        except Exception as e:
            err = e
        dt = time.monotonic() - t
        with lock:
            st["busy"] -= 1
            if err is None:
                parts[name][start] = b
                st["done_bytes"] += want
                st["chunks"] += 1
                if dt > SLOW_S:   # counted only: a slow success keeps SIZE (39.1)
                    st["slow"] += 1
                if time.monotonic() >= st["next_report"]:
                    st["next_report"] += 60
                    print(f"   progress: {st['done_bytes']} of {total_gz} bytes gzipped after {time.monotonic() - t0:.0f} s, chunk size {st['size']}", flush=True)
            else:
                tries[(name, start)] += 1
                n = tries[(name, start)]
                if n >= TRIES:
                    st["error"] = f"{name} bytes {start}-{stop}: {TRIES} attempts failed, last: {err}"
                else:
                    retries += 1
                    print(f"   retry {n}/{TRIES - 1} {name} bytes {start}-{stop} after {dt:.1f} s: {str(err)[:160]}", flush=True)
                    shrink(asked, f"{name} bytes {start}-{stop} failed")
                    queue.appendleft((name, start, stop))
            lock.notify_all()
        if err is not None:
            time.sleep(1)

threads = [threading.Thread(target=worker, daemon=True) for _ in range(WORKERS)]
for th in threads:
    th.start()
for th in threads:
    th.join()
if st["error"] is not None:
    sys.exit(st["error"])
for name, (size, sha, gzsize) in info.items():
    got_parts, pos = parts[name], 0
    for start in sorted(got_parts):
        if start != pos:
            sys.exit(f"{name}: gap in the fetched ranges at byte {pos}")
        pos += len(got_parts[start])
    if pos != gzsize:
        sys.exit(f"{name}: fetched {pos} of {gzsize} gzipped bytes")
    raw = gzip.decompress(b"".join(got_parts[s] for s in sorted(got_parts)))
    got = hashlib.sha256(raw).hexdigest()
    if len(raw) != size or got != sha:
        sys.exit(f"{name}: {len(raw)} bytes sha256 {got[:16]}, pod has {size} bytes sha256 {sha[:16]}")
    with open(os.path.join(tmp, name), "wb") as fh:
        fh.write(raw)
    print(f"   {name}: {size} bytes ({gzsize} gzipped, {len(got_parts)} chunks), sha256 {sha[:16]} matches the pod", flush=True)
os.rename(tmp, dest)
el = time.monotonic() - t0
print(f"   fetched {len(files)} files, {total_gz} bytes gzipped, in {el:.1f} s = {total_gz / max(el, 0.001):.0f} bytes/s; "
      f"{st['chunks']} chunks, {WORKERS} workers, protocol {PROTO}, final chunk size {st['size']} bytes, {st['slow']} slow chunks, {retries} retries", flush=True)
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

# ---------------------------------------------------------------- 6. fault times on t_s (D224)
# Each cluster wall-clock stamp placed on t_s (loadgen-0's monotonic clock
# from schedule_start_mono_ns) through loadgen-0's own wall-minus-monotonic
# offset near the stamp, with the start-anchor cross-check: lib/issue_time.py
# (brief P5-S2 Section 8 correction 12; P5-S3 Section 10 correction 1;
# tests/issue-time/run.sh checks it on the step 2 runs). Recorded, not judged.
ISSUE_LIB="${SCRIPTS}/lib/issue_time.py"
if [[ "${MODE}" == switchover ]]; then
  python3 -I "${ISSUE_LIB}" switchover "${EV}.switchover.txt" "${DEST}/manifest.json" "${DEST}/acks.jsonl" \
    > "${EV}.issue-time.txt" || echo "issue time could not be computed" >> "${EV}.issue-time.txt"
  sed 's/^/   /' "${EV}.issue-time.txt"
elif [[ "${MODE}" == crash ]]; then
  rm -f "${EV}.issue-time.json"
  python3 -I "${ISSUE_LIB}" crash "${EV}.fault.txt" "${DEST}/manifest.json" "${DEST}/acks.jsonl" --json "${EV}.issue-time.json" \
    > "${EV}.issue-time.txt" || echo "fault times could not be computed" >> "${EV}.issue-time.txt"

  # ---------------------------------------------------------------- 6. Patroni's side (crash, 4.5 item 5)
  # Short reads only, after the copy-out: /cluster; patronictl history (json
  # and table); the frozen leader's logs before the kill (--previous) and
  # after; the other members' logs; all from 60 s before the freeze.
  PD="${EV}.patroni"
  mkdir -p "${PD}"
  FREEZE_NS="$(sed -n 's/^freeze_wall_ns_before=\([0-9]*\)$/\1/p' "${EV}.fault.txt" | tail -n 1)"
  SINCE=""
  [[ -z "${FREEZE_NS}" ]] || SINCE="$(date -u -d "@$(( FREEZE_NS / 1000000000 - 60 ))" +%FT%TZ)"
  patroni_cluster "${PD}/cluster.json" || echo '{}' > "${PD}/cluster.json"
  NEW_LEADER="$(jq -r '[.members[]? | select(.role == "leader") | .name][0] // ""' "${PD}/cluster.json")"
  for m in ${NEW_LEADER} patroni-0 patroni-1 patroni-2; do
    if timeout 20 kubectl -n data exec "${m}" -c patroni -- patronictl history -f json > "${PD}/history.json" 2> "${PD}/history.err"; then
      timeout 20 kubectl -n data exec "${m}" -c patroni -- patronictl history > "${PD}/history.txt" 2>&1 || true
      echo "read from ${m}" >> "${PD}/history.err"
      break
    fi
  done
  # kubectl logs without -f is a plain GET, not cut at 17 s like an exec
  # (correction 33.1): timeout 90, and each file's size printed (34.3).
  for m in patroni-0 patroni-1 patroni-2; do
    since_arg=(); [[ -z "${SINCE}" ]] || since_arg=(--since-time="${SINCE}")
    if [[ "${m}" == "${FAULT_LEADER}" ]]; then
      timeout 90 kubectl -n data logs "${m}" -c patroni --previous "${since_arg[@]}" > "${PD}/${m}-previous.log" 2>&1 || echo "(logs --previous failed: exit $?)" >> "${PD}/${m}-previous.log"
      timeout 90 kubectl -n data logs "${m}" -c patroni "${since_arg[@]}" > "${PD}/${m}-current.log" 2>&1 || echo "(logs failed: exit $?)" >> "${PD}/${m}-current.log"
    else
      timeout 90 kubectl -n data logs "${m}" -c patroni "${since_arg[@]}" > "${PD}/${m}.log" 2>&1 || echo "(logs failed: exit $?)" >> "${PD}/${m}.log"
    fi
  done
  for f in "${PD}"/patroni-*.log; do
    printf '   Patroni log %s: %s bytes%s\n' "${f##*/}" "$(wc -c < "${f}" | tr -d ' ')" "$(grep -q '^(logs.*failed: exit' "${f}" && echo ', READ FAILED (see the file)')"
  done
  kubectl -n data get pods -l app.kubernetes.io/name=patroni -o wide > "${PD}/pods.txt" 2>&1 || true
  # The promotion: the first patronictl history row after the freeze whose
  # New Leader is not the frozen member (its Timestamp: ISO 8601, microseconds,
  # with offset). The rejoin: the old member's first "a secondary, and
  # following a leader" line after the kill (Patroni log time, milliseconds,
  # UTC). Both as wall ns for lib/issue_time.py.
  python3 -I - "${PD}/history.json" "${FAULT_LEADER}" "${FREEZE_NS:-0}" "${PD}/${FAULT_LEADER}-current.log" > "${PD}/times.txt" <<'PY' || echo "times=failed" >> "${PD}/times.txt"
import json, re, sys
from datetime import datetime, timezone, timedelta

hist_p, old, freeze_ns, log_p = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
def ns(dt):
    return (dt - EPOCH) // timedelta(microseconds=1) * 1000
try:
    hist = json.load(open(hist_p, encoding="utf-8"))
except Exception as e:
    print(f"history=unreadable ({type(e).__name__})")
    hist = []
rows = []
for h in hist:
    if isinstance(h, dict):
        ts, leader, tl = h.get("Timestamp"), h.get("New Leader"), h.get("TL")
    else:  # [TL, LSN, Reason, Timestamp, New Leader]
        tl, ts, leader = h[0], (h[3] if len(h) > 3 else None), (h[4] if len(h) > 4 else None)
    if not ts:
        continue
    try:
        t = ns(datetime.fromisoformat(ts))
    except ValueError:
        continue
    rows.append((t, ts, leader, tl))
after = sorted(r for r in rows if r[0] > freeze_ns)
print(f"history_rows_after_freeze={len(after)}")
for t, ts, leader, tl in after:
    print(f"history_row=timestamp {ts} new_leader {leader} old_tl {tl}")
promo = next((r for r in after if r[2] != old), None)
if promo:
    print(f"promotion_wall_ns={promo[0]}")
    print(f"promotion_timestamp={promo[1]}")
    print(f"promotion_new_leader={promo[2]}")
    print(f"promotion_new_timeline={int(promo[3]) + 1 if str(promo[3]).isdigit() else '-'}")
else:
    print("promotion=none (no history row after the freeze names another member)")
print(f"reclaimed_by_old_leader={'yes' if any(r[2] == old for r in after) else 'no'}")
try:
    for line in open(log_p, encoding="utf-8", errors="replace"):
        m = re.match(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d),(\d{3}) ", line)
        if m and f"I am ({old}), a secondary, and following a leader" in line:
            dt = datetime.strptime(m.group(1), "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc) + timedelta(milliseconds=int(m.group(2)))
            if ns(dt) > freeze_ns:
                print(f"rejoin_wall_ns={ns(dt)}")
                print(f"rejoin_line={line.strip()[:200]}")
                break
    else:
        print("rejoin=not found in the old member's log")
except OSError:
    print("rejoin=no log")
PY
  python3 -I "${ISSUE_LIB}" keys "${PD}/times.txt" "${DEST}/manifest.json" "${DEST}/acks.jsonl" \
    promotion_wall_ns rejoin_wall_ns --json "${EV}.issue-time.json" >> "${EV}.issue-time.txt" \
    || echo "promotion and rejoin times could not be placed" >> "${EV}.issue-time.txt"
  sed 's/^/   /' "${EV}.issue-time.txt"
  echo "   Patroni's side in ${PD#"${REPO_ROOT}"/}/: $(find "${PD}" -maxdepth 1 -type f -printf '%f ' | sort)"
  sed -n 's/^\(promotion_[a-z_]*\|reclaimed_by_old_leader\|rejoin\)=/   \1=/p' "${PD}/times.txt"

  # ---------------------------------------------------------------- 6. envelope (crash, 4.6)
  python3 -I "${SCRIPTS}/lib/fault_timing.py" --acks "${DEST}/acks.jsonl" --manifest "${DEST}/manifest.json" \
    --issue-time "${EV}.issue-time.txt" --issue-json "${EV}.issue-time.json" --fault "${EV}.fault.txt" \
    --out "${EV}.envelope.txt" --out-json "${EV}.envelope.json" > /dev/null \
    || echo "ENVELOPE: NOT COMPUTED (fault_timing.py exit $?)" >> "${EV}.envelope.txt"
  sed 's/^/   /' "${EV}.envelope.txt"
fi

# ---------------------------------------------------------------- 6a. after the run (no reset)
# A failure here is recorded and fails the verdicts that need it; the run's
# evidence is already copied.
DB_AFTER_OK=true
if db_counts_retry "${EV}.db-after.txt"; then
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

# >>> report print
# Prints loadgen's report. For a crash run, exit check 1 (rate and lag) is a
# steady-run check (correction 47.1): its line reads "n/a, steady runs only"
# instead of PASS or FAIL, and its criteria lines are left out of the print.
# No verdict changes: the report file on disk and report.json are loadgen's
# own, unchanged, and the verdicts below never judge check 1 for crash runs.
print_report() { # mode report.txt
  if [[ "$1" == crash ]]; then
    awk '/^exit check 1 \(rate and lag\): /{print "exit check 1 (rate and lag): n/a, steady runs only"; skip=1; next}
         skip && /^   /{next}
         {skip=0; print}' "$2"
  else
    cat "$2"
  fi
}
# <<< report print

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
print_report "${MODE}" "${EV}.report.txt"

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
if [[ "${MODE}" == switchover || "${MODE}" == crash ]]; then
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
  SIDE_NAME="switchover.sh"
  if [[ "${MODE}" == crash ]]; then
    SIDE_NAME="freeze-kill.sh"
    if grep -q '^freeze_confirmed_wall_ns=[0-9]\{19\}$' "${EV}.fault.txt"; then
      SIDE_NAME="freeze-kill.sh (freeze confirmed)"
    else
      ok=false; SIDE_NAME="freeze-kill.sh (freeze NOT confirmed: the run is invalid)"
    fi
  fi
  verdict 2 "${ok}" \
    "${SIDE_NAME} exit ${SIDE_RC}; transfers acked before ${before}, non-ack ${nonack} (codes $(jq -c .error_codes.transfer "${R}")), acked after ${after}; first non-ack $(jq -r '.transitions.transfer.first_non_ack.t_s // "-"' "${R}") s, last non-ack $(jq -r '.transitions.transfer.last_non_ack.t_s // "-"' "${R}") s, first ack after $(jq -r '.transitions.transfer.first_ack_after_last_non_ack.t_s // "-"' "${R}") s, longest ack gap $(jq -r '.transitions.transfer.longest_ack_gap_s // "-"' "${R}") s; reads non-ack $(jq -r .transitions.balance_read.non_ack "${R}"); service pods unchanged ${PODS_OK}"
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

# ---------------------------------------------------------------- 7. steady: STABLE (brief P5-S3 4.7)
# The Patroni leader and its timeline in the post-run snapshot equal those in
# the pre-run snapshot (gate-snapshot.sh's "Patroni /cluster" section).
if [[ "${MODE}" == steady ]]; then
  STABLE_LINE="$(python3 -I - "${REPO_ROOT}/${SNAP_PRE}" "${REPO_ROOT}/${SNAP_POST}" <<'PY'
import json, sys

def leader(path):
    try:
        text = open(path, encoding="utf-8").read()
    except OSError:
        return None, "snapshot unreadable"
    i = text.find("## Patroni /cluster (API proxy)")
    if i < 0:
        return None, "no /cluster section"
    body = text[i:].split("\n## ", 1)[0]
    j = body.find("{")
    if j < 0:
        return None, "no /cluster JSON"
    try:
        cl = json.JSONDecoder().raw_decode(body[j:])[0]
    except ValueError:
        return None, "unparsable /cluster JSON"
    ls = [m for m in cl.get("members", []) if m.get("role") == "leader"]
    if len(ls) != 1:
        return None, f"{len(ls)} leaders"
    return (ls[0]["name"], ls[0].get("timeline")), ""

a, ea = leader(sys.argv[1])
b, eb = leader(sys.argv[2])
if a is None or b is None:
    print(f"STABLE: FAIL (cannot compare: pre {ea or a}, post {eb or b})")
elif a == b:
    print(f"STABLE: PASS (leader {a[0]}, timeline {a[1]}, before and after)")
else:
    print(f"STABLE: FAIL (leader {a[0]} timeline {a[1]} before, leader {b[0]} timeline {b[1]} after)")
PY
)"
  echo "${STABLE_LINE}"
  [[ "${STABLE_LINE}" == "STABLE: PASS"* ]] || verdicts=1
fi

# ---------------------------------------------------------------- 7. crash: failover and rejoin (brief P5-S3 4.5 item 6)
if [[ "${MODE}" == crash ]]; then
  PD="${EV}.patroni"
  read -r FO_OK FO_DETAIL BACK_OK BACK_DETAIL < <(python3 -I - "${EV}.fault.txt" "${PD}/times.txt" "${PD}/cluster.json" <<'PY'
import json, sys

def kv(path):
    out = {}
    try:
        for line in open(path, encoding="utf-8"):
            if "=" in line and not line.startswith("#"):
                k, v = line.rstrip("\n").split("=", 1)
                out[k] = v
    except OSError:
        pass
    return out

fault, times = kv(sys.argv[1]), kv(sys.argv[2])
try:
    cl = json.load(open(sys.argv[3], encoding="utf-8"))
except Exception:
    cl = {}
old = fault.get("fault_leader", "")
members = {m["name"]: m for m in cl.get("members", [])}
leaders = [m for m in members.values() if m.get("role") == "leader"]
leader = leaders[0] if len(leaders) == 1 else None
kill = fault.get("kill_wall_ns_before", "")
promo = times.get("promotion_wall_ns", "")
# Failover happened: a different leader after the run, and the promotion
# (patronictl history) before the kill, so the old member found another
# member in the key and could not reclaim it (F2).
fo = bool(leader) and leader["name"] != old and promo.isdigit() and kill.isdigit() and int(promo) < int(kill) \
     and times.get("promotion_new_leader") not in ("", None, old)
fo_d = (f"frozen leader {old or '?'}, leader after the run {leader['name'] if leader else 'none'}; "
        f"promotion of {times.get('promotion_new_leader', '?')} at {times.get('promotion_timestamp', '?')}"
        + (f", {(int(kill) - int(promo)) / 1e9:.3f} s before kill_wall_ns_before" if promo.isdigit() and kill.isdigit() else ", no promotion or kill stamp")
        + f"; reclaimed by the old leader: {times.get('reclaimed_by_old_leader', '?')}")
# Old member back: a streaming replica on the leader's (new) timeline.
o = members.get(old, {})
ftl = fault.get("fault_timeline", "")
back = bool(leader) and o.get("role") != "leader" and o.get("state") == "streaming" \
       and o.get("timeline") is not None and o.get("timeline") == leader.get("timeline") \
       and (not ftl.isdigit() or int(leader.get("timeline") or 0) > int(ftl))
back_d = (f"{old or '?'}: role {o.get('role', '-')}, state {o.get('state', '-')}, timeline {o.get('timeline', '-')}; "
          f"leader timeline {leader.get('timeline') if leader else '-'} (at the freeze {ftl or '-'})"
          + (f"; rejoin line at {times['rejoin_line'][:23]}" if times.get("rejoin_line") else ""))
print("true" if fo else "false", fo_d.replace(" ", "\x1f"), "true" if back else "false", back_d.replace(" ", "\x1f"))
PY
)
  for c in "failover happened|${FO_OK}|${FO_DETAIL//$'\x1f'/ }" "old member back|${BACK_OK}|${BACK_DETAIL//$'\x1f'/ }"; do
    IFS='|' read -r name ok detail <<< "${c}"
    mark=PASS; [[ "${ok}" == true ]] || { mark=FAIL; verdicts=1; }
    printf 'crash check, %s: %s  %s\n' "${name}" "${mark}" "${detail}"
  done
  ENV_STATUS="$(sed -n 's/^ENVELOPE: \([A-Z ]*\).*/\1/p' "${EV}.envelope.txt" | tail -n 1)"
  ENV_TXT="$(grep -E '^(envelope|ENVELOPE)' "${EV}.envelope.txt" | tr '\n' ' ')"
  if [[ "${ENVIRONMENT}" == eks ]]; then
    # Correction 18: on EKS the envelope is judged; anything but OK fails the
    # run, which then does not count as one of the candidate's three.
    mark=PASS; [[ "${ENV_STATUS}" == OK ]] || { mark=FAIL; verdicts=1; }
    printf 'crash check, envelope: %s  %s%s\n' "${mark}" "${ENV_TXT}" \
      "$([[ "${mark}" == FAIL ]] && echo "(this run does not count as one of the candidate's three)")"
  else
    echo "envelope: ${ENV_TXT}(recorded, not judged on kind; kind timings are not measurements, D59)"
  fi
fi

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

if mode in ("switchover", "crash"):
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

# ---------------------------------------------------------------- 7a. rows by id (correction 19)
# The per-row loss check: lib/row_identity.py, one digest exec (timeout 20),
# and on a difference a chunked keyset fetch of the ids into ${EV}.row-ids/
# (rows_by_id below: 500 ids per exec, halving to 100, correction 34.2).
# The password reaches the pod on stdin only, as in db_counts.
#
# >>> keyset fetch (tests/row-identity/run.sh cuts this function out)
# rows_by_id ARGS...: lib/row_identity.py as it stands (digest, lists,
# verdict), with its keyset fetch replaced (corrections 34.2 and 39.1): 500 ids
# per exec (about 18 KB), each exec once under timeout 15; a failed exec
# halves the ids per exec for the rest, down to 100 (a slow success keeps the
# size), and a failed chunk is retried from the same key at the new size, up
# to 5 tries. COPY_EXEC_SPDY=1: over SPDY, as the copy-out (39.3).
# lib/row_identity.py itself is unchanged (correction 37.2's file list).
rows_by_id() {
  python3 -I - "${SCRIPTS}/lib" --chunk 500 "$@" <<'PY'
import os, subprocess, sys, time
sys.dont_write_bytecode = True   # no __pycache__ in infra/scripts/lib
sys.path.insert(0, sys.argv[1])
import row_identity as ri

FIRST, FLOOR, SLOW_S, TRIES, TIMEOUT_S = 500, 100, 10.0, 5, 15
SPDY = os.environ.get("COPY_EXEC_SPDY", "0") or "0"
if SPDY not in ("0", "1"):
    sys.exit(f"COPY_EXEC_SPDY must be 0 or 1, got {SPDY!r}")
ENV = dict(os.environ)
if SPDY == "1":
    ENV["KUBECTL_REMOTE_COMMAND_WEBSOCKETS"] = "false"

def query_once(db, sql):
    cmd = ["kubectl", "-n", db.ns, "exec", "-i", db.pod, "-c", "patroni", "--", "sh", "-c", ri.POD_SH, "sh", sql]
    db.execs += 1
    try:
        r = subprocess.run(cmd, input=db.secret, capture_output=True, timeout=TIMEOUT_S, env=ENV)
    except subprocess.TimeoutExpired:
        raise RuntimeError(f"timeout {TIMEOUT_S} s")
    if r.returncode != 0:
        raise RuntimeError(f"exit {r.returncode}: {r.stderr.decode(errors='replace').strip()[-200:]}")
    return r.stdout.decode()

def fetch_ids(db, out_dir, chunk):
    size = min(chunk, FIRST)
    ids, last, n, tries, asked_log = [], None, 0, 0, []
    while True:
        asked = size
        cond = f" AND id > '{last}'::uuid" if last else ""
        sql = f"SELECT lower(id::text) FROM transactions WHERE kind = 'transfer'{cond} ORDER BY id LIMIT {asked}"
        t = time.monotonic()
        try:
            out, err = query_once(db, sql), None
        except Exception as e:
            out, err = "", e
        dt = time.monotonic() - t
        if err is not None:
            new = max(FLOOR, asked // 2)
            if new < size:
                print(f"   ids per exec {size} -> {new} (chunk {n + 1} failed: {str(err)[:120]})", flush=True)
                size = new
        elif dt > SLOW_S:   # a slow success keeps the size (39.1)
            print(f"   chunk {n + 1} took {dt:.1f} s at {asked} ids (size kept)", flush=True)
        if err is not None:
            tries += 1
            if tries >= TRIES:
                raise RuntimeError(f"chunk {n + 1}: {TRIES} attempts failed, last: {err}")
            print(f"   retry {tries}/{TRIES - 1} chunk {n + 1}", flush=True)
            time.sleep(1)
            continue
        tries = 0
        rows = [l.strip() for l in out.splitlines() if l.strip()]
        bad = [r for r in rows if not ri.UUID.match(r)]
        if bad:
            raise RuntimeError(f"chunk {n + 1}: not a lower-case uuid: {bad[0]!r}")
        if rows and last and rows[0] <= last:
            raise RuntimeError(f"chunk {n + 1}: keyset did not advance ({rows[0]} after {last})")
        n += 1
        asked_log.append(asked)
        with open(os.path.join(out_dir, f"chunk-{n:04d}.txt"), "w", encoding="utf-8") as fh:
            fh.writelines(r + "\n" for r in rows)
        ids.extend(rows)
        if len(rows) < asked:
            print(f"   keyset: {n} chunks, protocol {'spdy' if SPDY == '1' else 'websockets'}, ids asked per exec: {' '.join(map(str, asked_log))}", flush=True)
            return ids, n
        last = rows[-1]

ri.fetch_ids = fetch_ids
sys.exit(ri.main(sys.argv[2:]))
PY
}
# <<< keyset fetch
DATA_LOSS=unknown
ROWS_LINE="ROWS BY ID: NOT CHECKED (the database after the run was not read)"
if [[ "${DB_AFTER_OK}" == true ]]; then
  rpod="$(kubectl -n data get pods -l app.kubernetes.io/name=patroni --field-selector=status.phase=Running \
    -o go-template='{{range .items}}{{.metadata.name}}{{"\n"}}{{end}}' | awk 'NR == 1')" || rpod=""
  kubectl -n data get secret patroni-credentials -o go-template='{{index .data "superuser-password"}}' | base64 -d \
    | awk '{print "*:*:*:postgres:" $0}' > "${WORK}/pgpass-line" || : > "${WORK}/pgpass-line"
  if [[ -n "${rpod}" && -s "${WORK}/pgpass-line" ]]; then
    set +e
    rows_by_id --acks "${DEST}/acks.jsonl" --pod "${rpod}" \
      --pass-file "${WORK}/pgpass-line" --out-dir "${EV}.row-ids" > "${EV}.row-ids.txt" 2>&1
    set -e
    rm -f "${WORK}/pgpass-line"
    ROWS_LINE="$(grep -E '^ROWS BY ID: ' "${EV}.row-ids.txt" | tail -n 1)"
    [[ -n "${ROWS_LINE}" ]] || ROWS_LINE="ROWS BY ID: NOT CHECKED (row_identity.py gave no verdict line)"
    DATA_LOSS="$(sed -n 's/^data_loss=//p' "${EV}.row-ids.txt" | tail -n 1)"
  else
    ROWS_LINE="ROWS BY ID: NOT CHECKED (no Running Patroni pod or no password)"
  fi
fi
mark=PASS; [[ "${ROWS_LINE}" == "ROWS BY ID: PASS"* ]] || { mark=FAIL; verdicts=1; }
printf 'step 7 check, rows by id: %s  %s; data_loss=%s (evidence %s)\n' "${mark}" "${ROWS_LINE}" "${DATA_LOSS:-unknown}" "${EV#"${REPO_ROOT}"/}.row-ids.txt"
if [[ "${MODE}" == crash && -f "${EV}.envelope.txt" ]]; then
  echo "data_loss = ${DATA_LOSS:-unknown} (acknowledged transfers missing from the database, by id; ${ROWS_LINE})" >> "${EV}.envelope.txt"
  python3 -I -c 'import json, sys
p, v = sys.argv[1], sys.argv[2]
d = json.load(open(p))
d["data_loss"] = int(v) if v.isdigit() else None
json.dump(d, open(p, "w"), indent=1, sort_keys=True)' "${EV}.envelope.json" "${DATA_LOSS:-unknown}" 2>/dev/null || true
fi
echo "reset Job ${RESET_JOB:-unknown}; gate PASS after ${GATE_PASS_S} s; snapshots ${SNAP_PRE} and ${SNAP_POST}"
echo "evidence: ${EV#"${REPO_ROOT}"/}.* and ${DEST#"${REPO_ROOT}"/}/"
exit "${verdicts}"
