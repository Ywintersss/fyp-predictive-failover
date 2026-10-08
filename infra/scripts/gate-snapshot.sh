#!/usr/bin/env bash
# infra/scripts/gate-snapshot.sh
# Captures the state needed as gate evidence (D70) and the D81 etcd table in
# one file under docs/evidence/. Run from the repo root.
#
#   infra/scripts/gate-snapshot.sh step2-healthy
#   infra/scripts/gate-snapshot.sh step4-before-pause
#
# It tries each pod in turn with a short timeout, so it still works when one
# node is paused (docker pause) and its pods stop answering.
set -euo pipefail

NS=data
LABEL="${1:-snapshot}"
EVIDENCE_DIR="docs/evidence"
OUT="${EVIDENCE_DIR}/$(date +%Y%m%d-%H%M%S)-${LABEL}.txt"
TIMEOUT=8s

if [[ ! -d "$EVIDENCE_DIR" ]]; then
  echo "Run this from the repo root (no ${EVIDENCE_DIR}/ here)." >&2
  exit 1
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

{
  echo "# ${LABEL}   $(date -Iseconds)"
  echo
  echo "## Nodes and zones"
  kubectl get nodes -L topology.kubernetes.io/zone
  echo
  echo "## Patroni pods"
  kubectl -n "$NS" get pods -l app.kubernetes.io/name=patroni -o wide
  echo
  echo "## patronictl list"
  # patronictl may or may not be on PATH inside the image; try both.
  exec_any patroni sh -c 'if command -v patronictl >/dev/null; then exec patronictl list; else exec /opt/patroni/bin/patronictl list; fi'
  echo
  echo "## etcd endpoint status (D81)"
  exec_any etcd etcdctl endpoint status --cluster -w table
  echo
  echo "## Patroni leader key"
  exec_any etcd etcdctl get /service/fyp-pg/leader --print-value-only
} 2>&1 | tee "$OUT"

echo
echo "Saved to ${OUT}"
