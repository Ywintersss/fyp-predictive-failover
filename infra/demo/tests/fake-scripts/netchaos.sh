#!/usr/bin/env bash
# Fake netchaos.sh check: FAKE_NETCHAOS = clear | found | fail
echo "call netchaos.sh $* FYP_TARGET=${FYP_TARGET:-<unset>}" >> "${FAKE_CALLS:-/dev/null}"
case "${FAKE_NETCHAOS:-clear}" in
  clear) echo "NetworkChaos objects: 0"; exit 0 ;;
  found) echo "data/demo-delay-5ms-20261208t010000z"; echo "NetworkChaos objects: 1"; exit 1 ;;
  *) echo "ERROR: could not list NetworkChaos objects" >&2; exit 1 ;;
esac
