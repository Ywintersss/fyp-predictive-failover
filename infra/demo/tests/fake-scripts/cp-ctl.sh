#!/usr/bin/env bash
# Fake cp-ctl.sh status: FAKE_CP = idle | armed | fail
echo "call cp-ctl.sh $* FYP_TARGET=${FYP_TARGET:-<unset>}" >> "${FAKE_CALLS:-/dev/null}"
case "${FAKE_CP:-idle}" in
  idle) echo '{"http_status": 200, "body": {"armed": false, "run_id": null, "mode": "log", "threshold": 1.0}}' ;;
  armed) echo '{"http_status": 200, "body": {"armed": true, "run_id": "r-20261208T010000Z-abcd", "mode": "act", "threshold": 0.25}}' ;;
  *) echo "ERROR: kubectl exec failed" >&2; exit 1 ;;
esac
