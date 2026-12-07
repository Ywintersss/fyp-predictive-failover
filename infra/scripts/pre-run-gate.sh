#!/usr/bin/env bash
# Waits until the database and the routing layer have settled, and refuses to
# let a run start otherwise (D208, item 67). Read-only: it never restarts,
# reinitialises or switches anything.
#
# Every 1 s on the monotonic clock (D178) it reads Patroni's /cluster through
# the API server's pod proxy (first member that answers, as switchover.sh does)
# and HAProxy's stats CSV (as routing-check.sh does). One poll passes when:
#   1. /cluster has exactly three members;
#   2. exactly one member has role "leader", and its state is "running";
#   3. the other two have role "replica", state "streaming", and the leader's
#      timeline;
#   4. on both replicas, lag, receive_lag and replay_lag are present and 0.
#      A missing field on a replica fails the poll; it is never read as 0. The
#      leader has no lag fields, by design;
#   5. in HAProxy, backend patroni_primary has exactly one server UP and it is
#      the leader, and backend patroni_replicas has exactly two servers UP and
#      they are the two replicas. Servers are named after the pods
#      (haproxy.cfg), so svname is matched to the /cluster member name.
# The gate passes after two consecutive passing polls.
#
# It prints one line per change of state, with a +s offset from its start,
# then "GATE: PASS after N.N s", or "GATE: FAIL" with the last state and the
# condition that failed. Timings on kind are not measurements (D59).
#
# Exit: 0 pass; 1 timeout, or a read failure that lasts to the timeout; 2 usage.
#
# Kubeconfig (D144 item 7): uses KUBECONFIG if set, otherwise a private
# kubeconfig for kind cluster `fyp`, so it never touches another context.
# FYP_TARGET=incluster: inside a pod, through its ServiceAccount (lib/target.sh;
# demo console plan Section 8); prints "Kubernetes context: in-cluster".
#
# Usage (from anywhere):
#   infra/scripts/pre-run-gate.sh [--timeout SECONDS]    (default 120)
set -euo pipefail

CLUSTER="fyp"
NS="data"
MEMBERS="patroni-0 patroni-1 patroni-2"
POLL_S=1
READ_TIMEOUT=5s
TIMEOUT_S=120
NEED_PASSES=2

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s [--timeout SECONDS]\n' "$0" >&2; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --timeout) [[ $# -ge 2 ]] || usage; TIMEOUT_S="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "${TIMEOUT_S}" =~ ^[1-9][0-9]*$ ]] || usage

for tool in kubectl python3 awk timeout; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done

INCLUSTER=false
if [[ "${FYP_TARGET:-}" == incluster ]]; then
  # shellcheck source=SCRIPTDIR/lib/target.sh
  source "$(dirname "${BASH_SOURCE[0]}")/lib/target.sh"
  fyp_incluster_check || exit 1
  INCLUSTER=true
fi
WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ "${INCLUSTER}" == false && -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
if [[ "${INCLUSTER}" == true ]]; then
  echo "Kubernetes context: ${FYP_CONTEXT_LABEL}"
else
  echo "Kubernetes context: $(kubectl config current-context)"
fi

mono_ns() { python3 -I -c 'import time; print(time.monotonic_ns())'; }
secs()    { python3 -I -c 'import sys; print(f"{(int(sys.argv[2]) - int(sys.argv[1])) / 1e9:.1f}")' "$1" "$2"; }

# /cluster from the first member that answers, into $1.
read_cluster() {
  local pod
  for pod in ${MEMBERS}; do
    if timeout "${READ_TIMEOUT}" kubectl get --raw "/api/v1/namespaces/${NS}/pods/${pod}:8008/proxy/cluster" > "$1" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

# HAProxy's stats CSV from the first Running HAProxy pod, into $1.
read_stats() {
  local hp
  hp="$(timeout "${READ_TIMEOUT}" kubectl -n "${NS}" get pods -l app.kubernetes.io/name=haproxy \
    --field-selector=status.phase=Running \
    -o go-template='{{range .items}}{{.metadata.name}}{{"\n"}}{{end}}' 2>/dev/null | awk 'NR == 1')" || return 1
  [[ -n "${hp}" ]] || return 1
  timeout "${READ_TIMEOUT}" kubectl get --raw "/api/v1/namespaces/${NS}/pods/${hp}:8404/proxy/stats;csv;norefresh" > "$1" 2>/dev/null
}

# Judges one poll. Prints two lines: the state, then "ok" or the first
# condition that failed.
cat > "${WORK}/judge.py" <<'PY'
import csv, json, os, sys

def lagv(m, k):
    v = m.get(k, None)
    return "absent" if v is None else str(v)

def main(cluster_path, stats_path):
    if os.path.getsize(cluster_path) == 0:
        print("(no state)"); print("read failure: no Patroni member answered /cluster"); return
    try:
        members = json.load(open(cluster_path, encoding="utf-8"))["members"]
    except Exception as exc:
        print("(no state)"); print(f"read failure: /cluster not readable ({type(exc).__name__})"); return
    up = {"patroni_primary": [], "patroni_replicas": []}
    try:
        with open(stats_path, encoding="utf-8") as f:
            text = f.read()
        if not text:
            raise ValueError("no HAProxy pod answered")
        lines = text.splitlines()
        if not lines or not lines[0].startswith("# "):
            raise ValueError("no CSV header")
        lines[0] = lines[0][2:]
        rows = list(csv.DictReader(lines))
        seen = set()
        for r in rows:
            px, sv = r.get("pxname"), r.get("svname")
            if px in up and sv not in ("FRONTEND", "BACKEND"):
                seen.add(px)
                if r.get("status") == "UP":
                    up[px].append(sv)
        if seen != set(up):
            raise ValueError("Patroni backends missing")
        stats_ok = True
    except Exception as exc:
        stats_ok = False
        stats_err = f"{type(exc).__name__}: {exc}"

    members = sorted(members, key=lambda m: m.get("name", ""))
    parts = [f"{m.get('name')} {m.get('role')}/{m.get('state')} tl={m.get('timeline')} "
             f"lag={lagv(m, 'lag')}/{lagv(m, 'receive_lag')}/{lagv(m, 'replay_lag')}" for m in members]
    if stats_ok:
        parts.append(f"HAProxy primary UP=[{','.join(sorted(up['patroni_primary']))}] "
                     f"replicas UP=[{','.join(sorted(up['patroni_replicas']))}]")
    else:
        parts.append("HAProxy (no stats)")
    print("; ".join(parts))

    def fail(msg):
        print(msg)

    if len(members) != 3:
        return fail(f"expected exactly three members, found {len(members)}")
    leaders = [m for m in members if m.get("role") == "leader"]
    if len(leaders) != 1:
        return fail(f"expected exactly one leader, found {len(leaders)}")
    leader = leaders[0]
    if leader.get("state") != "running":
        return fail(f"leader {leader.get('name')} state is {leader.get('state')!r}, not 'running'")
    replicas = [m for m in members if m is not leader]
    for m in replicas:
        if m.get("role") != "replica":
            return fail(f"{m.get('name')} role is {m.get('role')!r}, not 'replica'")
        if m.get("state") != "streaming":
            return fail(f"{m.get('name')} state is {m.get('state')!r}, not 'streaming'")
        if m.get("timeline") != leader.get("timeline"):
            return fail(f"{m.get('name')} timeline {m.get('timeline')} is not the leader's {leader.get('timeline')}")
    for m in replicas:
        for k in ("lag", "receive_lag", "replay_lag"):
            if k not in m:
                return fail(f"{m.get('name')} has no {k} field (never read as 0)")
            v = m[k]
            if isinstance(v, bool) or not isinstance(v, int) or v != 0:
                return fail(f"{m.get('name')} {k} is {v!r}, not 0")
    if not stats_ok:
        return fail(f"read failure: HAProxy stats not readable ({stats_err})")
    want_primary = [leader["name"]]
    want_replicas = sorted(m["name"] for m in replicas)
    if sorted(up["patroni_primary"]) != want_primary:
        return fail(f"HAProxy patroni_primary UP is {sorted(up['patroni_primary'])}, expected {want_primary}")
    if sorted(up["patroni_replicas"]) != want_replicas:
        return fail(f"HAProxy patroni_replicas UP is {sorted(up['patroni_replicas'])}, expected {want_replicas}")
    print("ok")

main(sys.argv[1], sys.argv[2])
PY

t0="$(mono_ns)"
deadline=$(( t0 + TIMEOUT_S * 1000000000 ))
echo "pre-run gate: polling every ${POLL_S} s, timeout ${TIMEOUT_S} s, ${NEED_PASSES} consecutive passing polls needed"
passes=0
n=0
last_state=""
last_why=""
while :; do
  n=$(( n + 1 ))
  now="$(mono_ns)"
  rm -f "${WORK}/cluster.json" "${WORK}/stats.csv"
  read_cluster "${WORK}/cluster.json" || : > "${WORK}/cluster.json"
  read_stats "${WORK}/stats.csv" || : > "${WORK}/stats.csv"
  { read -r state; read -r why; } < <(python3 -I "${WORK}/judge.py" "${WORK}/cluster.json" "${WORK}/stats.csv")
  if [[ "${state}" != "${last_state}" || "${why}" != "${last_why}" ]]; then
    echo "+$(secs "${t0}" "${now}") s  ${state}"
    echo "          -> ${why/#ok/poll passes}"
    last_state="${state}"
    last_why="${why}"
  fi
  if [[ "${why}" == "ok" ]]; then
    passes=$(( passes + 1 ))
    if (( passes >= NEED_PASSES )); then
      echo "GATE: PASS after $(secs "${t0}" "${now}") s (poll ${n}; monotonic; a kind timing, not a measurement)"
      exit 0
    fi
  else
    passes=0
  fi
  # Next poll on a fixed 1 s grid from the start, never before the deadline check.
  next=$(( t0 + n * POLL_S * 1000000000 ))
  if (( next >= deadline )); then
    echo "GATE: FAIL after $(secs "${t0}" "$(mono_ns)") s (timeout ${TIMEOUT_S} s)"
    echo "  last state: ${last_state}"
    echo "  failing condition: ${last_why}"
    exit 1
  fi
  wait_s="$(python3 -I -c 'import sys, time; print(max(0.0, (int(sys.argv[1]) - time.monotonic_ns()) / 1e9))' "${next}")"
  sleep "${wait_s}"
done
