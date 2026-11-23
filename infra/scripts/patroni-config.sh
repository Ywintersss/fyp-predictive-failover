#!/usr/bin/env bash
# Applies one named set of Patroni timing settings and proves it took effect
# (brief P5-S3 4.2, P6, D68).
#
#   name   ttl  loop_wait  retry_timeout
#   C0     30   10         10      (explicit, equal to Patroni's defaults)
#   C1     20    5          5
#   C2     20    2          3
#   C3     20    1          3
#
#   1. Refuses unless ttl >= 20, loop_wait >= 1, retry_timeout >= 3 and
#      loop_wait + 2*retry_timeout <= ttl (Patroni silently adjusts a set that
#      breaks the last rule, context pass G.2).
#   2. Refuses while a run is in progress: one `loadgen status` exec into
#      experiment/loadgen-0 under `timeout 20`, state must be idle. Not on EKS
#      (FYP_TARGET not eks), a NotFound for loadgen-0 prints "no load
#      generator: treated as idle" (brief Section 10 correction 3). On EKS any
#      error refuses, NotFound included; any other error refuses everywhere.
#   3. One exec into the current leader's container (leader from Patroni
#      /cluster through the API server's pod proxy):
#      patronictl edit-config --force -q -s ttl=.. -s loop_wait=.. -s retry_timeout=..
#      maximum_lag_on_failover is never set (P6).
#   4. Polls every 2 s for up to 40 s until all three agree with the set:
#      - REST /config of every member, through the pod proxy;
#      - the etcd key /service/fyp-pg/config (etcdctl in an etcd pod; the
#        image has no shell, so each etcdctl call is its own short exec);
#      - the leader lease: the lease ID of /service/fyp-pg/leader (get -w
#        json), then `etcdctl lease timetolive <hex>`: its granted TTL must
#        equal ttl.
#   5. Records the set requested, `patronictl show-config`, the three readings,
#      the leader and maximum_lag_on_failover as /config reports it (or
#      "default (1048576)" when absent) to
#      docs/evidence/${EV_DIR_NAME:-p5-s3}/patroni-config-<name>-<utc>.txt.
#      What is recorded is what Patroni reports, not what was requested (D68).
#
# Every kubectl call that reaches a pod is short and under `timeout 20` (the
# laptop link to EKS cuts long streams, brief P5-S3 1 item 12).
#
# Exit: 0 every reading agrees; 1 refused, a step failed, or a reading still
# disagrees after 40 s; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS run it only through eks-run.sh (FYP_TARGET=eks).
#
# Usage: infra/scripts/patroni-config.sh C0|C1|C2|C3
set -euo pipefail

CLUSTER="fyp"
NS="data"
MEMBERS="patroni-0 patroni-1 patroni-2"
ETCDS="etcd-0 etcd-1 etcd-2"
SCOPE_KEY="/service/fyp-pg"
POLL_S=2
LIMIT_S=40
T=20s
DEFAULT_MAX_LAG=1048576

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s C0|C1|C2|C3\n' "$0" >&2; exit 2; }
[[ $# -eq 1 ]] || usage
NAME="$1"
case "${NAME}" in
  C0) TTL=30; LOOP=10; RETRY=10 ;;
  C1) TTL=20; LOOP=5;  RETRY=5 ;;
  C2) TTL=20; LOOP=2;  RETRY=3 ;;
  C3) TTL=20; LOOP=1;  RETRY=3 ;;
  *) usage ;;
esac
(( TTL >= 20 && LOOP >= 1 && RETRY >= 3 && LOOP + 2 * RETRY <= TTL )) \
  || die "set ${NAME} (ttl ${TTL}, loop_wait ${LOOP}, retry_timeout ${RETRY}) breaks ttl >= 20, loop_wait >= 1, retry_timeout >= 3 or loop_wait + 2*retry_timeout <= ttl"

for tool in kubectl jq python3 git; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
EKS=false; [[ "${FYP_TARGET:-}" == eks ]] && EKS=true

REPO_ROOT="$(git rev-parse --show-toplevel)"
EV_DIR="${REPO_ROOT}/docs/evidence/${EV_DIR_NAME:-p5-s3}"
mkdir -p "${EV_DIR}"
OUT="${EV_DIR}/patroni-config-${NAME}-$(date -u +%Y%m%dT%H%M%SZ).txt"

WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
CONTEXT="$(kubectl config current-context)" || CONTEXT=""
# EKS by the API server URL, not the context name (P5-S2 correction 13).
SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')" || SERVER=""
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [[ "${EKS}" == true ]]; then
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "FYP_TARGET=eks but the API server of context '${CONTEXT}' (${SERVER:-none}) is not an EKS endpoint"
else
  [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "context '${CONTEXT}' points at an EKS endpoint (${SERVER}): run this through eks-run.sh"
fi

exec > >(tee "${OUT}") 2>&1
mono_ns() { python3 -I -c 'import time; print(time.monotonic_ns())'; }
wall()    { date -u +%FT%T.%3NZ; }   # labels only
echo "# patroni-config.sh ${NAME}, $(wall), context ${CONTEXT}, $([[ "${EKS}" == true ]] && echo eks || echo kind)"
echo "requested: name=${NAME} ttl=${TTL} loop_wait=${LOOP} retry_timeout=${RETRY} (maximum_lag_on_failover not set)"
[[ "${NAME}" != C0 ]] || echo "C0 is written explicitly, equal to Patroni's defaults (P6)"

# ---------------------------------------------------------------- 1. no run in progress
set +e
st="$(timeout 20 kubectl -n experiment exec loadgen-0 -- loadgen status 2> "${WORK}/lg.err")"
rc=$?
set -e
if [[ "${rc}" -eq 0 ]]; then
  state="$(jq -r '.state // "unknown"' <<< "${st}" 2>/dev/null || echo unparsable)"
  [[ "${state}" == idle ]] || die "loadgen-0 is not idle (state ${state}): a run is in progress; nothing changed"
  echo "loadgen-0: idle (last run $(jq -r '.last_run_id // "none"' <<< "${st}"))"
elif [[ "${EKS}" == false ]] && grep -qE 'NotFound.*"loadgen-0" not found' "${WORK}/lg.err"; then
  echo "no load generator: treated as idle ($(tr '\n' ' ' < "${WORK}/lg.err"))"
else
  die "could not read loadgen status (exit ${rc}: $(tr '\n' ' ' < "${WORK}/lg.err")); nothing changed"
fi

# ---------------------------------------------------------------- 2. leader
cluster() { # /cluster from the first member that answers
  local m
  for m in ${MEMBERS}; do
    if timeout "${T}" kubectl get --raw "/api/v1/namespaces/${NS}/pods/${m}:8008/proxy/cluster" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}
cluster > "${WORK}/cluster.json" || die "no Patroni member answered /cluster"
LEADER="$(jq -r '[.members[] | select(.role == "leader") | .name] | if length == 1 then .[0] else "" end' "${WORK}/cluster.json")"
[[ -n "${LEADER}" ]] || die "expected exactly one leader in /cluster: $(jq -c '[.members[] | {name, role, state}]' "${WORK}/cluster.json")"
echo "leader: ${LEADER}"
jq -r '.members[] | "  \(.name)  role=\(.role)  state=\(.state)  timeline=\(.timeline // "-")"' "${WORK}/cluster.json"

# ---------------------------------------------------------------- 3. apply
echo "-- apply ($(wall)): kubectl -n ${NS} exec ${LEADER} -c patroni -- patronictl edit-config --force -q -s ttl=${TTL} -s loop_wait=${LOOP} -s retry_timeout=${RETRY}"
timeout "${T}" kubectl -n "${NS}" exec "${LEADER}" -c patroni -- \
  patronictl edit-config --force -q -s "ttl=${TTL}" -s "loop_wait=${LOOP}" -s "retry_timeout=${RETRY}" \
  || die "patronictl edit-config failed (exit $?)"
T_APPLIED="$(mono_ns)"
echo "applied at $(wall)"

# ---------------------------------------------------------------- 4. readings
etcdctl_any() { # args... ; the first etcd pod that answers
  local e
  for e in ${ETCDS}; do
    if timeout "${T}" kubectl -n "${NS}" exec "${e}" -- etcdctl "$@" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}
# Writes the readings to WORK and prints one summary line; returns 0 when
# every reading equals the set.
read_all() {
  local m ok=0 lease_dec lease_hex
  : > "${WORK}/rest.txt"
  for m in ${MEMBERS}; do
    if timeout "${T}" kubectl get --raw "/api/v1/namespaces/${NS}/pods/${m}:8008/proxy/config" > "${WORK}/config-${m}.json" 2>/dev/null; then
      jq -r --arg m "${m}" '"\($m) ttl=\(.ttl // "absent") loop_wait=\(.loop_wait // "absent") retry_timeout=\(.retry_timeout // "absent") maximum_lag_on_failover=\(.maximum_lag_on_failover // "absent")"' \
        "${WORK}/config-${m}.json" >> "${WORK}/rest.txt"
    else
      echo "${m} unreachable" >> "${WORK}/rest.txt"
    fi
  done
  want="ttl=${TTL} loop_wait=${LOOP} retry_timeout=${RETRY}"
  [[ "$(grep -c " ${want} " "${WORK}/rest.txt")" -eq 3 ]] || ok=1
  if etcdctl_any get "${SCOPE_KEY}/config" --print-value-only > "${WORK}/etcd-config.json"; then
    jq -r '"etcd config ttl=\(.ttl // "absent") loop_wait=\(.loop_wait // "absent") retry_timeout=\(.retry_timeout // "absent") maximum_lag_on_failover=\(.maximum_lag_on_failover // "absent")"' \
      "${WORK}/etcd-config.json" > "${WORK}/etcd.txt" 2>/dev/null || echo "etcd config unparsable" > "${WORK}/etcd.txt"
  else
    echo "etcd config unreadable" > "${WORK}/etcd.txt"
  fi
  grep -q " ${want} " "${WORK}/etcd.txt" || ok=1
  lease_dec=""
  if etcdctl_any get "${SCOPE_KEY}/leader" -w json > "${WORK}/leader-key.json"; then
    lease_dec="$(jq -r '.kvs[0].lease // empty' "${WORK}/leader-key.json" 2>/dev/null || true)"
    printf 'leader key value %s lease %s\n' \
      "$(jq -r '.kvs[0].value // "" | @base64d' "${WORK}/leader-key.json" 2>/dev/null || echo '?')" "${lease_dec:-none}" > "${WORK}/lease.txt"
  else
    echo "leader key unreadable" > "${WORK}/lease.txt"
  fi
  if [[ "${lease_dec}" =~ ^[0-9]+$ ]]; then
    lease_hex="$(printf '%x' "${lease_dec}")"
    if etcdctl_any lease timetolive "${lease_hex}" > "${WORK}/ttl.txt"; then
      cat "${WORK}/ttl.txt" >> "${WORK}/lease.txt"
      grep -q "granted with TTL(${TTL}s)" "${WORK}/ttl.txt" || ok=1
    else
      echo "lease ${lease_hex}: timetolive failed" >> "${WORK}/lease.txt"; ok=1
    fi
  else
    ok=1
  fi
  echo "  +$(python3 -I -c 'import sys,time; print(f"{(time.monotonic_ns()-int(sys.argv[1]))/1e9:.1f}")' "${T_APPLIED}") s: REST [$(tr '\n' ';' < "${WORK}/rest.txt")] $(cat "${WORK}/etcd.txt"); $(tr '\n' ' ' < "${WORK}/lease.txt")"
  return "${ok}"
}

echo "-- polling every ${POLL_S} s for up to ${LIMIT_S} s"
deadline=$(( T_APPLIED + LIMIT_S * 1000000000 ))
AGREE=false
while :; do
  if read_all; then AGREE=true; break; fi
  (( $(mono_ns) < deadline )) || break
  sleep "${POLL_S}"
done

# ---------------------------------------------------------------- 5. record
echo
echo "== record ($(wall))"
echo "requested: ${NAME} ttl=${TTL} loop_wait=${LOOP} retry_timeout=${RETRY}"
cluster > "${WORK}/cluster-after.json" || true
echo "leader: $(jq -r '[.members[] | select(.role == "leader") | .name] | join(",")' "${WORK}/cluster-after.json" 2>/dev/null || echo unknown)"
echo "-- patronictl show-config (in ${LEADER})"
timeout "${T}" kubectl -n "${NS}" exec "${LEADER}" -c patroni -- patronictl show-config || echo "(show-config failed)"
echo "-- REST /config per member"
sed 's/^/  /' "${WORK}/rest.txt"
echo "-- etcd ${SCOPE_KEY}/config"
echo "  $(cat "${WORK}/etcd-config.json" 2>/dev/null || echo unreadable)"
echo "-- leader lease"
sed 's/^/  /' "${WORK}/lease.txt"
MAXLAG="$(jq -r '.maximum_lag_on_failover // empty' "${WORK}/config-${LEADER}.json" 2>/dev/null || true)"
echo "maximum_lag_on_failover: ${MAXLAG:-default (${DEFAULT_MAX_LAG})}"
echo "evidence: ${OUT#"${REPO_ROOT}/"}"
if [[ "${AGREE}" == true ]]; then
  echo "PATRONI-CONFIG ${NAME}: PASS (REST /config on 3 members, etcd config key and leader lease TTL agree)"
  exit 0
fi
echo "PATRONI-CONFIG ${NAME}: FAIL (a reading still disagrees after ${LIMIT_S} s)"
exit 1
