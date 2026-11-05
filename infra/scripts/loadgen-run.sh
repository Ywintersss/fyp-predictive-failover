#!/usr/bin/env bash
# Drives one Load Generator run end to end (brief B3, D133, D183).
#
#   steady [SECONDS]       no fault (default 600 s); routing-check.sh steady SECONDS
#                          runs alongside (exit checks 1, 3, 4, 5)
#   switchover [SECONDS]   default 300 s; switchover.sh starts 120 s after the start
#                          command returns (exit checks 2, 3, 5)
#
#   1. loadgen-0 must be Ready and idle.
#   2. Collects the run's meta (infrastructure commit and dirty flag, the image of
#      every pod in data, wallet and experiment, Helm app versions) and the
#      services' pod names, UIDs and restart counts.
#   3. Starts clockwatch.py on the host, beside this run's evidence.
#   4. Starts the run with `kubectl exec -i loadgen-0 -- loadgen start ... --meta-stdin`.
#      The run belongs to the server in loadgen-0: Ctrl-C here stops only this
#      script, never the run.
#   5. steady: routing-check.sh steady alongside. switchover: sleep 120 s, then switchover.sh.
#   6. Polls `loadgen status` until the run has ended, then copies runs/<run_id>
#      with kubectl cp to docs/evidence/runs/<run_id>/.
#   7. Compares the services' pods with step 2, runs `loadgen report` on the copy,
#      and prints one verdict line per exit check.
#
# Rate 50/s (D109). Seed 20261105 unless LOADGEN_SEED is set. Intervals use
# `sleep` and the monotonic clock (D178); the wall clock only labels evidence.
# Results are kind timings, not measurements (D59).
#
# Exit: 0 every verdict passed; 1 a verdict failed or a step failed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`, so it never touches another context.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/loadgen-run.sh steady|switchover [SECONDS]
set -euo pipefail

CLUSTER="fyp"
NS="experiment"
POD="loadgen-0"
RATE=50
SEED="${LOADGEN_SEED:-20261105}"
SWITCHOVER_AFTER_S=120
POLL_S=2
# Past the run's end: request drain (bounded at 45 s by the program) plus margin.
END_MARGIN_S=120

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s steady|switchover [SECONDS]\n' "$0" >&2; exit 2; }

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
EV="${EVIDENCE}/$(date -u +%Y%m%d-%H%M%S)-p4s5-loadgen-${MODE}"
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

echo "# loadgen-run.sh ${MODE} ${SECONDS_ARG} s, rate ${RATE}/s, seed ${SEED}, $(wall) (kind timings, not measurements)"
echo "Kubernetes context: $(kubectl config current-context)"
echo "evidence: ${EV#"${REPO_ROOT}"/}.*"

# ---------------------------------------------------------------- 1. ready and idle
ready="$(kubectl -n "${NS}" get pod "${POD}" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)"
[[ "${ready}" == "True" ]] || die "${NS}/${POD} is not Ready"
status0="$(lg "${POD}" -- loadgen status)" || die "loadgen status failed"
[[ "$(jq -r .state <<< "${status0}")" == "idle" ]] || die "a run is active in ${POD}: ${status0}"
echo "1. ${POD} Ready and idle (last run $(jq -r '.last_run_id // "none"' <<< "${status0}"))"

# ---------------------------------------------------------------- 2. meta and pods
service_pods() {
  kubectl -n wallet get pods -l app.kubernetes.io/component=services \
    -o go-template='{{range .items}}{{.metadata.name}} {{.metadata.uid}} {{range .status.containerStatuses}}{{.restartCount}}{{end}}{{"\n"}}{{end}}' \
    | sort
}
service_pods > "${EV}.pods-before.txt"
dirty=false
[[ -z "$(git -C "${REPO_ROOT}" status --porcelain)" ]] || dirty=true
for ns in data wallet experiment; do kubectl -n "${ns}" get pods -o json; done \
  | jq -s '[.[].items[] | .metadata as $m | .status.containerStatuses[]? |
           {namespace: $m.namespace, pod: $m.name, container: .name, image: .image, image_id: .imageID}]' \
  > "${WORK}/images.json"
helm list -A -o json | jq '[.[] | {name, namespace, revision, status, chart, app_version}]' > "${WORK}/helm.json"
jq -n \
  --arg commit "$(git -C "${REPO_ROOT}" rev-parse HEAD)" --argjson dirty "${dirty}" \
  --arg context "$(kubectl config current-context)" --arg mode "${MODE}" \
  --slurpfile images "${WORK}/images.json" --slurpfile helm "${WORK}/helm.json" \
  --rawfile pods "${EV}.pods-before.txt" \
  '{driver: "infra/scripts/loadgen-run.sh", mode: $mode, infra_commit: $commit, infra_dirty: $dirty,
    kube_context: $context, images: $images[0], helm_releases: $helm[0],
    services_pods_before: ($pods | split("\n") | map(select(length > 0)))}' > "${EV}.meta.json"
echo "2. meta: commit $(jq -r .infra_commit "${EV}.meta.json" | cut -c1-12), dirty ${dirty}, $(jq '.images | length' "${EV}.meta.json") containers, $(jq '.helm_releases | length' "${EV}.meta.json") releases"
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

# ---------------------------------------------------------------- 6. wait and copy
deadline=$(( T_START + (SECONDS_ARG + END_MARGIN_S) * 1000000000 ))
while :; do
  st="$(lg "${POD}" -- loadgen status 2>/dev/null || echo '{}')"
  if [[ "$(jq -r '.state // ""' <<< "${st}")" == "idle" && "$(jq -r '.last_run_id // ""' <<< "${st}")" == "${RUN_ID}" ]]; then
    END_REASON="$(jq -r '.last_end_reason // "unknown"' <<< "${st}")"
    break
  fi
  (( $(mono_ns) < deadline )) || die "run ${RUN_ID} has not ended ${END_MARGIN_S} s after its planned end"
  sleep "${POLL_S}"
done
echo "6. run ended at $(wall): ${END_REASON}"
DEST="${EVIDENCE}/runs/${RUN_ID}"
[[ ! -e "${DEST}" ]] || die "${DEST} already exists"
kubectl -n "${NS}" cp -c loadgen "${POD}:/runs/${RUN_ID}" "${DEST}" > /dev/null
echo "   copied to ${DEST#"${REPO_ROOT}"/}: $(find "${DEST}" -type f -printf '%f ' | sort)"

if [[ "${MODE}" == steady ]]; then
  set +e
  wait "${SIDE_PID}"
  SIDE_RC=$?
  set -e
  echo "   routing-check.sh steady exit ${SIDE_RC}; $(grep -E '^RESULT' "${EV}.steady.txt" || echo 'no RESULT line')"
fi
wait "${CLOCK_PID}" 2>/dev/null || true
cp "${EV}.clock.txt" "${DEST}/clockwatch.txt" 2>/dev/null || true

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
  verdict 4 "${ok}" "routing-check.sh steady ${SECONDS_ARG}: exit ${SIDE_RC} ($(grep -cE ' FAIL' "${EV}.steady.txt" || true) server FAIL lines)"
fi
ok=false; [[ -s "${EV}.clock.txt" ]] && grep -q '^summary:' "${EV}.clock.txt" && ok=true
verdict 5 "${ok}" "clockwatch steps ${CLOCK_STEPS}; step inside the run: ${STEP_IN_RUN} (largest jump $(jq -r .largest_offset_jump_ms "${R}") ms, offset change $(jq -r .clock_offset_change_ms "${R}") ms)"
echo "services' pods unchanged: ${PODS_OK}"
[[ "${PODS_OK}" == true ]] || verdicts=1
echo "evidence: ${EV#"${REPO_ROOT}"/}.* and ${DEST#"${REPO_ROOT}"/}/"
exit "${verdicts}"
