#!/usr/bin/env bash
# Counts spurious promotions over the whole time a Patroni timing candidate
# was applied (brief P5-S3 4.7 item 2, P2).
#
#   1. One short exec: `patronictl history -f json` in the first Patroni
#      member that answers (each row: the timeline that ended, its LSN, the
#      reason, the time of the change, the new leader).
#   2. Every crash run's ${EV}.fault.txt under docs/evidence/ for this
#      EV_TAG (<stamp>-<EV_TAG>-loadgen-crash.fault.txt) whose freeze stamp
#      (freeze_wall_ns_before, the node's wall clock) is at or after
#      <from-utc>; each run's ttl from its ${EV}.meta.json
#      (patroni_config.ttl), or delay_s - 10 from the fault file.
#      A fault file without a freeze stamp (the run lost the issuer's output,
#      as 1b11 on 25 Nov) falls back to the issuer's own record: one short
#      `freeze-kill.sh --result <run_id> <fault_leader>` (P5-S3 correction
#      53.4), with the run ID from ${EV}.txt. The record is printed. Each
#      explained change names its source: "fault file" or "issuer record".
#   3. For each history row timed at or after <from-utc>: its time, the new
#      leader, and whether a freeze explains it: the change comes within
#      ttl + 15 s after a freeze stamp. Any other change is a spurious
#      promotion. A crash run's change is explained by its freeze even when
#      the old leader reclaimed the key (loadgen-run.sh's "failover happened"
#      verdict judges that).
#   4. Prints SPURIOUS: 0, or SPURIOUS: <n> and the list, and the Patroni
#      settings in force (REST /config) for the record.
#
# The output goes to docs/evidence/${EV_DIR_NAME:-p5-s3}/candidate-<name>-<utc>.txt.
# Recorded figures are what Patroni reports (D68). History times and freeze
# stamps are both cluster wall clocks (chrony-synced on EKS, D224).
#
# Exit: 0 SPURIOUS: 0; 1 a spurious promotion, or a read failed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS run it only through eks-run.sh (FYP_TARGET=eks).
#
# Usage: infra/scripts/candidate-summary.sh C0|C1|C2|C3 <from-utc>
#   <from-utc>: when the candidate was applied, e.g. 2026-11-24T10:15:00Z
set -euo pipefail

CLUSTER="fyp"
NS="data"
MEMBERS="patroni-0 patroni-1 patroni-2"
EXPLAIN_MARGIN_S=15
EV_TAG="${EV_TAG:-p4s7}"   # the runs' evidence prefix, as loadgen-run.sh; eks-run.sh sets it

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s C0|C1|C2|C3 <from-utc>\n' "$0" >&2; exit 2; }
[[ $# -eq 2 ]] || usage
NAME="$1"; FROM="$2"
[[ "${NAME}" =~ ^C[0-3]$ ]] || usage
[[ "${EV_TAG}" =~ ^[a-z0-9]+$ ]] || die "EV_TAG must be lower-case letters and digits, got '${EV_TAG}'"
FROM_NS="$(date -u -d "${FROM}" +%s%N 2>/dev/null)" || die "<from-utc> '${FROM}' is not a date"
[[ "${FROM}" =~ Z$|[+-]00:?00$ ]] || die "<from-utc> must be UTC (end in Z), got '${FROM}'"

for tool in kubectl jq python3 git; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
EKS=false; [[ "${FYP_TARGET:-}" == eks ]] && EKS=true

REPO_ROOT="$(git rev-parse --show-toplevel)"
EVIDENCE="${REPO_ROOT}/docs/evidence"
SCRIPTS="${REPO_ROOT}/infra/scripts"
EV_DIR="${EVIDENCE}/${EV_DIR_NAME:-p5-s3}"
mkdir -p "${EV_DIR}"
OUT="${EV_DIR}/candidate-${NAME}-$(date -u +%Y%m%dT%H%M%SZ).txt"

WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
CONTEXT="$(kubectl config current-context)" || CONTEXT=""
SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [[ "${EKS}" == true ]]; then
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "FYP_TARGET=eks but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint"
else
  [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "context '${CONTEXT}' points at an EKS endpoint (${SERVER}): run this through eks-run.sh"
fi

exec > >(tee "${OUT}") 2>&1
echo "# candidate-summary.sh ${NAME} from ${FROM}, $(date -u +%FT%T.%3NZ), context ${CONTEXT}, $([[ "${EKS}" == true ]] && echo eks || echo kind), EV_TAG ${EV_TAG}"

# ---------------------------------------------------------------- 1. history
HIST_FROM=""
for m in ${MEMBERS}; do
  if timeout 20 kubectl -n "${NS}" exec "${m}" -c patroni -- patronictl history -f json > "${WORK}/history.json" 2> "${WORK}/history.err"; then
    HIST_FROM="${m}"; break
  fi
done
[[ -n "${HIST_FROM}" ]] || die "no Patroni member answered patronictl history: $(tr '\n' ' ' < "${WORK}/history.err")"
echo "patronictl history read from ${HIST_FROM}: $(jq 'length' "${WORK}/history.json") rows"

# ---------------------------------------------------------------- 2. faults
: > "${WORK}/faults.tsv"
shopt -s nullglob
for f in "${EVIDENCE}"/*-"${EV_TAG}"-loadgen-crash.fault.txt; do
  ev="${f%.fault.txt}"
  freeze="$(sed -n 's/^freeze_wall_ns_before=\([0-9]*\)$/\1/p' "${f}" | tail -n 1)"
  src="fault file"
  if [[ -z "${freeze}" ]]; then
    # Correction 53.4: the issuer's own record on the target's node.
    run_id="$(sed -n 's/^4\. run \(r-[0-9]\{8\}T[0-9]\{6\}Z-[0-9a-f]\{4\}\) started at.*/\1/p' "${ev}.txt" 2>/dev/null | head -n 1 || true)"
    leader="$(sed -n 's/^fault_leader=//p' "${f}" | head -n 1)"
    if [[ -z "${run_id}" || -z "${leader}" ]]; then
      echo "fault file without a freeze stamp, and no run ID or fault_leader to read the issuer's record with, ignored: ${f#"${REPO_ROOT}/"}"
      continue
    fi
    if timeout 60 "${SCRIPTS}/freeze-kill.sh" --result "${run_id}" "${leader}" > "${WORK}/record.txt" 2>&1; then
      freeze="$(sed -n 's/^freeze_wall_ns_before=\([0-9]*\)$/\1/p' "${WORK}/record.txt" | tail -n 1)"
    fi
    if [[ -z "${freeze}" ]]; then
      echo "fault file without a freeze stamp, and the issuer's record has none either (freeze-kill.sh --result ${run_id} ${leader}: $(tail -n 2 "${WORK}/record.txt" | tr '\n' ' ')), ignored: ${f#"${REPO_ROOT}/"}"
      continue
    fi
    src="issuer record"
    echo "fault file without a freeze stamp: ${f#"${REPO_ROOT}/"}; the issuer's record (freeze-kill.sh --result ${run_id} ${leader}):"
    sed 's/^/  | /' "${WORK}/record.txt"
  fi
  (( freeze >= FROM_NS )) || continue
  ttl="$(jq -r '.patroni_config.ttl // ""' "${ev}.meta.json" 2>/dev/null || true)"
  if [[ ! "${ttl}" =~ ^[0-9]+$ ]]; then
    d="$(sed -n 's/^delay_s=\([0-9]*\)$/\1/p' "${f}" | tail -n 1)"
    [[ -n "${d}" ]] && ttl=$(( d - 10 ))
  fi
  [[ "${ttl}" =~ ^[0-9]+$ ]] || { echo "no ttl for ${f#"${REPO_ROOT}/"}, ignored"; continue; }
  printf '%s\t%s\t%s\t%s\t%s\n' "${freeze}" "${ttl}" "$(sed -n 's/^fault_leader=//p' "${f}" | head -n 1)" "${f#"${REPO_ROOT}/"}" "${src}" >> "${WORK}/faults.tsv"
done
echo "crash runs with a freeze at or after ${FROM}: $(grep -c . "${WORK}/faults.tsv" || true)"

# ---------------------------------------------------------------- 3. match
set +e
python3 -I - "${WORK}/history.json" "${WORK}/faults.tsv" "${FROM_NS}" "${EXPLAIN_MARGIN_S}" <<'PY'
import json, sys
from datetime import datetime, timezone, timedelta

hist_p, faults_p, from_ns, margin = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
iso = lambda n: datetime.fromtimestamp(n / 1e9, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
faults = []
for line in open(faults_p, encoding="utf-8"):
    if line.strip():
        fz, ttl, leader, path, src = line.rstrip("\n").split("\t")
        faults.append((int(fz), int(ttl), leader, path, src))
for fz, ttl, leader, path, src in sorted(faults):
    print(f"freeze {iso(fz)}  leader {leader or '?'}  ttl {ttl}  window to +{ttl + margin} s  {path}  (stamp from the {src})")
rows = []
for h in json.load(open(hist_p, encoding="utf-8")):
    if isinstance(h, dict):
        tl, ts, leader, reason = h.get("TL"), h.get("Timestamp"), h.get("New Leader"), h.get("Reason")
    else:
        tl, reason, ts, leader = h[0], (h[2] if len(h) > 2 else None), (h[3] if len(h) > 3 else None), (h[4] if len(h) > 4 else None)
    if not ts:
        continue
    t = (datetime.fromisoformat(ts) - EPOCH) // timedelta(microseconds=1) * 1000
    if t >= from_ns:
        rows.append((t, ts, tl, leader, reason))
print(f"timeline changes since {iso(from_ns)}: {len(rows)}")
spurious = []
for t, ts, tl, leader, reason in sorted(rows):
    by = [f for f in faults if f[0] <= t <= f[0] + (f[1] + margin) * 1_000_000_000]
    if by:
        f = by[-1]
        print(f"  {ts}  timeline {tl} -> {int(tl) + 1 if str(tl).isdigit() else '?'}  new leader {leader}  "
              f"explained: {(t - f[0]) / 1e9:.3f} s after the freeze of {f[2] or '?'} ({f[3]}; source: {f[4]})")
    else:
        print(f"  {ts}  timeline {tl} -> {int(tl) + 1 if str(tl).isdigit() else '?'}  new leader {leader}  "
              f"UNEXPLAINED (reason: {reason})")
        spurious.append(ts)
print(f"SPURIOUS: {len(spurious)}" + (f" ({', '.join(spurious)})" if spurious else ""))
sys.exit(1 if spurious else 0)
PY
rc=$?
set -e

# ---------------------------------------------------------------- 4. settings in force
for m in ${MEMBERS}; do
  if timeout 20 kubectl get --raw "/api/v1/namespaces/${NS}/pods/${m}:8008/proxy/config" > "${WORK}/config.json" 2>/dev/null; then
    echo "Patroni settings in force (REST /config of ${m}): $(jq -c '{ttl, loop_wait, retry_timeout, maximum_lag_on_failover}' "${WORK}/config.json")"
    break
  fi
done
echo "evidence: ${OUT#"${REPO_ROOT}/"}"
exit "${rc}"
