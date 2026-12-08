#!/usr/bin/env bash
# Fake freeze-kill.sh --check <pod>: FAKE_FROZEN names the member that shows
# frozen; FAKE_FREEZE_FAIL makes every check fail without a CHECK line.
echo "call freeze-kill.sh $* FYP_TARGET=${FYP_TARGET:-<unset>}" >> "${FAKE_CALLS:-/dev/null}"
[[ "$1" == --check ]] || { echo "fake: only --check" >&2; exit 2; }
[[ -z "${FAKE_FREEZE_FAIL:-}" ]] || { echo "ERROR: no running chaos-daemon on the node" >&2; exit 1; }
if [[ "$2" == "${FAKE_FROZEN:-none}" ]]; then
  echo "target_frozen=1"
  echo "CHECK: FAIL target cgroup.events shows frozen 1"
  exit 1
fi
echo "target_frozen=0"; echo "CHECK: PASS"
