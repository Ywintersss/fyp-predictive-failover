#!/usr/bin/env bash
# The fake API: logs its environment, then waits. On SIGTERM it waits
# FAKE_API_TERM_S (a run's trap) and logs the time it stopped.
set -u
L="${FAKE_DIR}/events.log"
echo "api start target=${DEMO_TARGET} cluster=${FYP_CLUSTER} bind=${DEMO_BIND}:${DEMO_PORT} token=${TUNNEL_TOKEN:+set} pgid_is_pid=$([[ "$(ps -o pgid= $$ | tr -d ' ')" == "$$" ]] && echo yes || echo no)" >> "${L}"
echo $$ > "${FAKE_DIR}/api.pid"
on_term() { echo "api term $(date +%s.%N)" >> "${L}"; sleep "${FAKE_API_TERM_S:-0}"; echo "api stopped $(date +%s.%N)" >> "${L}"; exit 0; }
trap on_term TERM
[[ -n "${FAKE_API_EXIT_AFTER_S:-}" ]] && { sleep "${FAKE_API_EXIT_AFTER_S}"; echo "api exit by itself" >> "${L}"; exit 3; }
while :; do sleep 0.1; done
