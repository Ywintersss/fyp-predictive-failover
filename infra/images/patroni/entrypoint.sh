#!/bin/sh
# Patroni entrypoint.
#  - No arguments: start Patroni with the mounted config.
#  - With arguments: run them instead (for checks such as `postgres --version`).
#
# `exec` matters: Patroni must be PID 1 so it receives SIGTERM from the kubelet
# and stops PostgreSQL cleanly. A shell left at PID 1 swallows the signal, the
# pod is killed after the grace period, and failover timings are distorted.
set -eu

if [ "$#" -gt 0 ]; then
  exec "$@"
fi

if [ ! -f "$PATRONI_CONFIG" ]; then
  echo "patroni-entrypoint: config not found at $PATRONI_CONFIG" >&2
  exit 1
fi

exec patroni "$PATRONI_CONFIG"