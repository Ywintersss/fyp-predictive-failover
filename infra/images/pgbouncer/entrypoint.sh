#!/bin/sh
# PgBouncer entrypoint.
#  - No arguments: start PgBouncer with the mounted config.
#  - With arguments: run them instead (for checks such as `pgbouncer --version`).
#
# `exec` matters: PgBouncer must be PID 1 so it receives SIGTERM from the
# kubelet directly. A shell left at PID 1 swallows the signal and the pod is
# killed only after the grace period.
set -eu

if [ "$#" -gt 0 ]; then
  exec "$@"
fi

if [ ! -f "$PGBOUNCER_CONFIG" ]; then
  echo "pgbouncer-entrypoint: config not found at $PGBOUNCER_CONFIG" >&2
  exit 1
fi

exec pgbouncer "$PGBOUNCER_CONFIG"
