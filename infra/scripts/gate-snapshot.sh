#!/usr/bin/env bash
# infra/scripts/gate-snapshot.sh
# Captures the state needed as gate evidence (D70) and the D81 etcd table in
# one file under docs/evidence/. Run from the repo root.
#
#   infra/scripts/gate-snapshot.sh step2-healthy
#   infra/scripts/gate-snapshot.sh p4s7-loadgen-steady-pre
#
# The file is docs/evidence/<UTC yyyymmdd-HHMMSS>-<label>.txt. Labels carry no
# stamp; this script adds it. The first line printed is the Kubernetes context,
# the last is "Saved to <path>", so callers can capture the path.
#
# Sections: nodes; namespace data (Patroni pods, patronictl list, etcd endpoint
# status, the leader key, Patroni /cluster, HAProxy's Patroni servers);
# namespace wallet (Deployments, service pods, db-reset Jobs and CronJob);
# namespace experiment (loadgen status); helm releases (EKS: the release
# Secrets' labels; kind: helm list -A). A section that fails prints its error
# and the script goes on.
#
# It tries each pod in turn with a short timeout, so it still works when one
# node is paused (docker pause) and its pods stop answering.
#
# Kubeconfig (D144 item 7): uses KUBECONFIG if set (bootstrap-local.sh and
# loadgen-run.sh export theirs), otherwise a private kubeconfig for kind
# cluster `fyp`, so it never touches another context.
set -euo pipefail

CLUSTER="fyp"
NS=data
LABEL="${1:-snapshot}"
EVIDENCE_DIR="docs/evidence"
OUT="${EVIDENCE_DIR}/$(date -u +%Y%m%d-%H%M%S)-${LABEL}.txt"
TIMEOUT=8s
MEMBERS="patroni-0 patroni-1 patroni-2"
BACKENDS="patroni_primary patroni_replicas"

if [[ ! -d "$EVIDENCE_DIR" ]]; then
  echo "Run this from the repo root (no ${EVIDENCE_DIR}/ here)." >&2
  exit 1
fi

WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || { echo "kind not found on PATH (or set KUBECONFIG)" >&2; exit 1; }
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi

# Run a command in the first pod of a set that answers within TIMEOUT.
exec_any() {
  local prefix="$1"; shift
  local i
  for i in 0 1 2; do
    if timeout "$TIMEOUT" kubectl -n "$NS" exec "${prefix}-${i}" -- "$@" 2>/dev/null; then
      return 0
    fi
  done
  echo "(no ${prefix} pod answered within ${TIMEOUT})"
}

# One titled section. A failing command prints its own error and the exit
# status here; the snapshot goes on. errexit is off inside "$@" (it runs in a
# || list), so the section functions below return their failures themselves.
section() { # title command...
  echo
  echo "## $1"
  shift
  local rc=0
  "$@" 2>&1 || rc=$?
  (( rc == 0 )) || echo "(section failed, exit ${rc})"
  return 0
}

patroni_cluster() { # /cluster from the first member that answers, as switchover.sh reads it
  local pod
  for pod in ${MEMBERS}; do
    if timeout "$TIMEOUT" kubectl get --raw "/api/v1/namespaces/${NS}/pods/${pod}:8008/proxy/cluster" > "${WORK}/cluster.json" 2>/dev/null; then
      echo "(read from ${pod})"
      jq . "${WORK}/cluster.json"
      return 0
    fi
  done
  echo "(no Patroni member answered /cluster within ${TIMEOUT})"
  return 1
}

haproxy_servers() { # HAProxy's Patroni server rows, from the stats CSV as routing-check.sh reads it
  local hp
  hp="$(kubectl -n "${NS}" get pods -l app.kubernetes.io/name=haproxy --field-selector=status.phase=Running \
    -o go-template='{{range .items}}{{.metadata.name}}{{"\n"}}{{end}}' | awk 'NR == 1')"
  [[ -n "${hp}" ]] || { echo "(no Running HAProxy pod)"; return 1; }
  echo "(HAProxy pod ${hp})"
  timeout "$TIMEOUT" kubectl get --raw "/api/v1/namespaces/${NS}/pods/${hp}:8404/proxy/stats;csv;norefresh" > "${WORK}/stats.csv" || return
  awk -F, -v want="${BACKENDS}" '
    NR == 1 { sub(/^# /, ""); for (i = 1; i <= NF; i++) col[$i] = i; print "BACKEND SERVER STATUS CHKDOWN LASTCHG_S WRETR"; next }
    index(" " want " ", " " $col["pxname"] " ") && $col["svname"] != "FRONTEND" && $col["svname"] != "BACKEND" {
      st = $col["status"]; gsub(/ /, "_", st)
      print $col["pxname"], $col["svname"], st, $col["chkdown"]+0, $col["lastchg"]+0, $col["wretr"]+0
    }' "${WORK}/stats.csv" | column -t
}

wallet_deployments() {
  kubectl -n wallet get deployments \
    -o custom-columns='NAME:.metadata.name,READY:.status.readyReplicas,DESIRED:.spec.replicas,IMAGE:.spec.template.spec.containers[*].image' || return
  echo
  kubectl -n wallet get pods -l app.kubernetes.io/component=services \
    -o custom-columns='POD:.metadata.name,RESTARTS:.status.containerStatuses[*].restartCount,IMAGE_ID:.status.containerStatuses[*].imageID'
}

wallet_resets() {
  kubectl -n wallet get cronjob db-reset -o jsonpath='CronJob db-reset: suspend={.spec.suspend}{"\n"}' || return
  kubectl -n wallet get jobs -l app.kubernetes.io/name=db-reset -o json \
    | jq -r '"Jobs: \(.items | length)", (.items | sort_by(.metadata.creationTimestamp)[]
        | "\(.metadata.name)  created=\(.metadata.creationTimestamp)  conditions=\([.status.conditions[]? | "\(.type)=\(.status)"] | join(",") | if . == "" then "none" else . end)")'
}

{
  echo "Kubernetes context: $(kubectl config current-context)"
  echo "# ${LABEL}   $(date -u +%FT%TZ)"
  section "Nodes and zones" kubectl get nodes -L topology.kubernetes.io/zone
  section "Patroni pods" kubectl -n "$NS" get pods -l app.kubernetes.io/name=patroni -o wide
  # patronictl may or may not be on PATH inside the image; try both.
  section "patronictl list" exec_any patroni sh -c 'if command -v patronictl >/dev/null; then exec patronictl list; else exec /opt/patroni/bin/patronictl list; fi'
  section "etcd endpoint status (D81)" exec_any etcd etcdctl endpoint status --cluster -w table
  section "Patroni leader key" exec_any etcd etcdctl get /service/fyp-pg/leader --print-value-only
  section "Patroni /cluster (API proxy)" patroni_cluster
  section "HAProxy Patroni servers" haproxy_servers
  section "wallet: Deployments and service pods" wallet_deployments
  section "wallet: db-reset CronJob and Jobs" wallet_resets
  section "experiment: loadgen status" kubectl -n experiment exec loadgen-0 -- loadgen status
  # On EKS the release records come from the Secrets' labels (server-side
  # table, no Secret data): `helm list -A` downloads every release Secret and
  # the link reset those reads on 24 Nov 2026. On kind: helm list -A.
  if [[ "${FYP_TARGET:-}" == eks ]]; then
    section "helm releases (Secret labels)" kubectl get secrets -A -l owner=helm -L name,version,status
  else
    section "helm list -A" helm list -A
  fi
} 2>&1 | tee "$OUT"

echo
echo "Saved to ${OUT}"
