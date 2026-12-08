#!/usr/bin/env bash
# A fake demo-run.sh for the API's tests (plan 5.3 interface). Runs the plan
# in $FAKE_PLAN, one command per line:
#   emit <text>     print <text> on stdout (a JSON line, or junk on purpose)
#   stderr <text>   print <text> on stderr
#   sleep <s>       sleep, interruptible by the TERM trap
#   wait_inject     poll <dir>/inject every 0.05 s
#   child           start a grandchild (sleep 300) and write its pid to <dir>/child.pid
#   exit <n>        exit with <n>
# SIGTERM: prints a resetting phase line and exits $FAKE_ABORT_RC (default 3).
# Writes its arguments and some environment to <dir>/args.txt.
set -u
DIR=""
args=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) DIR="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "${DIR}" && -d "${DIR}" ]] || { echo "fake: no --dir" >&2; exit 64; }
{
  printf 'args=%s\n' "${args[*]}"
  printf 'FYP_TARGET=%s\n' "${FYP_TARGET:-<unset>}"
  printf 'FYP_REPO_ROOT=%s\n' "${FYP_REPO_ROOT:-<unset>}"
  printf 'FYP_CLUSTER=%s\n' "${FYP_CLUSTER:-<unset>}"
  printf 'cwd=%s\n' "$(pwd)"
} > "${DIR}/args.txt"
# shellcheck disable=SC2317  # called only from the TERM trap
on_term() {
  printf '{"type": "phase", "phase": "resetting", "at": "%s"}\n' "$(date -u +%Y-%m-%dT%H:%M:%S.%NZ)"
  exit "${FAKE_ABORT_RC:-3}"
}
trap on_term TERM
while IFS= read -r line || [[ -n "${line}" ]]; do
  cmd="${line%% *}"; rest="${line#* }"
  case "${cmd}" in
    emit) printf '%s\n' "${rest}" ;;
    stderr) printf '%s\n' "${rest}" >&2 ;;
    sleep) sleep "${rest}" & wait $! ;;
    wait_inject) while [[ ! -f "${DIR}/inject" ]]; do sleep 0.05 & wait $!; done ;;
    child) ( exec sleep 300 ) & echo $! > "${DIR}/child.pid" ;;
    exit) exit "${rest}" ;;
    *) echo "fake: unknown plan command ${cmd}" >&2; exit 65 ;;
  esac
done < "${FAKE_PLAN}"
exit 0
