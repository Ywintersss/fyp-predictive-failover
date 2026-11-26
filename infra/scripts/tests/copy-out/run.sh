#!/usr/bin/env bash
# Tests of loadgen-run.sh's copy-out, fetch_run (brief P5-S3 Section 10
# correction 34.1 and 34.6). No cluster: fetch_run is cut out of
# loadgen-run.sh (from `fetch_run() {` to the closing `}`; since P6 one call
# to lib/copy_out.py, which is copied and scaled) and run against a
# fake kubectl (fake-kubectl) that runs the real chunk pipeline on local files
# and injects slow, cut and hanging chunks.
#
# Time is scaled so the suite runs in seconds: the cut-out copy has its
# constants line `CHUNK_MAX, CHUNK_MIN, SLOW_S, TRIES, TIMEOUT_S = 32768, 4096,
# 10.0, 5, 15` (checked to be there, as written) rewritten with SLOW_S 1.0 and
# TIMEOUT_S 2; a slow chunk sleeps 1.3 s and a hanging one 3 s. Sizes, tries
# and the halving rule are the script's own.
#
# Cases (a 100,000-byte incompressible acks.jsonl, so its gzip stream is about
# 100 KB, plus two small files):
#   plain        4 workers, nothing injected: every chunk 32 KiB (or the
#                file's rest), 0 retries, final size 32768, sha256 matches
#   slow         one slow chunk at byte 0 (it succeeds): the size stays 32 KiB
#                (correction 39.1: only a failed try halves)
#   slow-all     every chunk slow: every chunk 32 KiB, final 32768
#   cut          the chunk at 32768 is cut once: retried at 16 KiB from the
#                same byte, then 49152 onward at 16 KiB (a retry at a smaller
#                size across the old range boundary); 1 retry; sha256 matches
#   floor        every chunk above 4 KiB is cut: 32768, 16384, 8192 fail at
#                byte 0, then 4096 and never below; final size 4096
#   timeout      the chunk at byte 0 hangs past the 2 s timeout once: retried
#                at 16 KiB
#   exhausted    the chunk at byte 0 is cut every time: 5 tries (32768, 16384,
#                8192, 4096, 4096), then exit non-zero and no copy left
#   workers      COPY_WORKERS 9 and abc are refused; 6 works
#   spdy         COPY_EXEC_SPDY=1: every kubectl call gets
#                KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false and the output names
#                spdy; unset: websockets, the variable not set; 2 is refused
#   concurrent   4 workers, two cuts and one slow chunk at once: sha256 matches
#
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/copy-out/run.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${HERE}/../../loadgen-run.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir -p "${TMP}/bin" "${TMP}/root/r-test"
cp "${HERE}/fake-kubectl" "${TMP}/bin/kubectl"
chmod +x "${TMP}/bin/kubectl"

CONSTS='CHUNK_MAX, CHUNK_MIN, SLOW_S, TRIES, TIMEOUT_S = 32768, 4096, 10.0, 5, 15'
# Since P6 (brief 4.6 item 1, correction 5) the method lives in
# lib/copy_out.py and loadgen-run.sh's fetch_run is one call to it: the test
# copies the library, scales the same constants line, and uses fetch_run as
# loadgen-run.sh has it, pointed at the copy.
LIB="${HERE}/../../lib/copy_out.py"
cp "${LIB}" "${TMP}/copy_out.py"
if ! grep -qxF "${CONSTS}" "${TMP}/copy_out.py"; then
  echo "FAIL: copy_out.py's constants line is not '${CONSTS}'"; exit 1
fi
sed -i "s/^${CONSTS}\$/CHUNK_MAX, CHUNK_MIN, SLOW_S, TRIES, TIMEOUT_S = 32768, 4096, 1.0, 5, 2/" "${TMP}/copy_out.py"
sed -n '/^fetch_run() {/,/^}/p' "${SCRIPT}" > "${TMP}/fetch_run.sh"
# shellcheck disable=SC2016  # the literal line in loadgen-run.sh
WANT_CALL='  python3 -I "${SCRIPTS}/lib/copy_out.py" "${NS}" "${POD}" loadgen "/runs/$1" "$2"'
if ! grep -qxF "${WANT_CALL}" "${TMP}/fetch_run.sh"; then
  echo "FAIL: loadgen-run.sh's fetch_run is not the one call to lib/copy_out.py"; exit 1
fi
# shellcheck disable=SC2016  # literal text replaced in the cut-out copy
sed -i 's|"${SCRIPTS}/lib/copy_out.py"|"${TMP}/copy_out.py"|' "${TMP}/fetch_run.sh"
echo "copy_out.py copied from lib ($(wc -l < "${TMP}/copy_out.py") lines); constants as written, scaled: SLOW_S 1.0, TIMEOUT_S 2; fetch_run as in loadgen-run.sh"

python3 -I -c 'import os, sys; open(sys.argv[1], "wb").write(os.urandom(100000))' "${TMP}/root/r-test/acks.jsonl"
printf '{"run_id": "r-test"}\n' > "${TMP}/root/r-test/manifest.json"
printf 'clock\n%.0s' {1..50} > "${TMP}/root/r-test/clockwatch.txt"
GZ="$(gzip -nc "${TMP}/root/r-test/acks.jsonl" | wc -c)"
echo "acks.jsonl: 100000 bytes, ${GZ} gzipped"

export CO_ROOT="${TMP}/root" CO_SLOW_S=1.3 CO_HANG_S=3
fail=0
# case NAME WORKERS RULES...: runs fetch_run; sets RC, OUT, LOGF, DEST
case_run() {
  local name="$1" workers="$2"; shift 2
  DEST="${TMP}/dest-${name}"; OUT="${TMP}/${name}.out"; LOGF="${TMP}/${name}.log"
  mkdir -p "${TMP}/state-${name}"; : > "${LOGF}"
  printf '%s\n' "$@" > "${TMP}/${name}.rules"
  ( export PATH="${TMP}/bin:${PATH}" CO_LOG="${LOGF}" CO_STATE="${TMP}/state-${name}" CO_RULES="${TMP}/${name}.rules" COPY_WORKERS="${workers}"
    # shellcheck disable=SC2034  # read by the cut-out fetch_run
    NS=experiment POD=loadgen-0
    # shellcheck source=/dev/null
    source "${TMP}/fetch_run.sh"
    fetch_run r-test "${DEST}" ) > "${OUT}" 2>&1
  RC=$?
}
same_files() { # dest
  local f
  for f in acks.jsonl manifest.json clockwatch.txt; do
    cmp -s "${TMP}/root/r-test/${f}" "$1/${f}" || return 1
  done
}
ok() { echo "PASS $1: $2"; }
bad() { echo "FAIL $1: $2"; sed 's/^/    | /' "${OUT}"; fail=1; }
acks_sizes() { awk '$1 == "acks.jsonl" && $4 != "cut" && $4 != "hang" {print $3}' "${LOGF}"; }
final_size() { sed -n 's/.*final chunk size \([0-9]*\) bytes.*/\1/p' "${OUT}"; }
retries() { sed -n 's/.* \([0-9]*\) retries$/\1/p' "${OUT}"; }

case_run plain 4
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && [[ "$(final_size)" == 32768 && "$(retries)" == 0 ]] \
   && [[ "$(acks_sizes | sort -u | tr '\n' ' ')" == "$(printf '%s\n' 32768 $(( GZ % 32768 )) | sort -u | tr '\n' ' ')" ]]; then
  ok plain "$(tail -n 1 "${OUT}" | sed 's/^ *//')"
else bad plain "rc ${RC}, final $(final_size), retries $(retries), sizes $(acks_sizes | sort -u | tr '\n' ' ')"; fi

case_run slow 1 "slow acks.jsonl 0 1"
later="$(awk '$1 == "acks.jsonl" && $2 > 0 {print $3}' "${LOGF}" | sort -n | tail -n 1)"
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && grep -qx 'acks.jsonl 0 32768 slow' "${LOGF}" \
   && [[ "${later}" -eq 32768 && "$(final_size)" == 32768 ]] && ! grep -q 'chunk size .* ->' "${OUT}" && grep -q ' 1 slow chunks,' "${OUT}"; then
  ok slow "the 32768-byte chunk at 0 took over 1 s and succeeded: counted as slow, size kept at 32768"
else bad slow "rc ${RC}, largest later chunk ${later}, final $(final_size)"; fi

case_run slow-all 4 "slowabove 0"
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && [[ "$(final_size)" == 32768 && "$(retries)" == 0 ]] && ! grep -q 'chunk size .* ->' "${OUT}"; then
  ok slow-all "every chunk slow, none failed: size stays 32768, 0 retries"
else bad slow-all "rc ${RC}, final $(final_size)"; fi

case_run cut 1 "cut acks.jsonl 32768 1"
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && grep -qx 'acks.jsonl 0 32768 ok' "${LOGF}" \
   && grep -qx 'acks.jsonl 32768 32768 cut' "${LOGF}" && grep -qx 'acks.jsonl 32768 16384 ok' "${LOGF}" \
   && grep -qx 'acks.jsonl 49152 16384 ok' "${LOGF}" && [[ "$(retries)" == 1 && "$(final_size)" == 16384 ]] \
   && [[ "$(grep -n 'acks.jsonl 32768 16384 ok' "${LOGF}" | cut -d: -f1)" -lt "$(grep -n 'acks.jsonl 49152 16384 ok' "${LOGF}" | cut -d: -f1)" ]]; then
  ok cut "32768+32768 cut, retried as 32768+16384, then 49152+16384 (across the old boundary at 65536); 1 retry; sha256 matches"
else bad cut "rc ${RC}, retries $(retries), final $(final_size); log: $(tr '\n' ';' < "${LOGF}")"; fi

case_run floor 1 "cutabove 4096"
seq_sizes="$(awk '$1 == "acks.jsonl" && $2 == 0 {print $3}' "${LOGF}" | tr '\n' ' ')"
rest_sizes="$(acks_sizes | tail -n +2 | sed '$d' | sort -u | tr '\n' ' ')"
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && [[ "${seq_sizes}" == "32768 16384 8192 4096 " ]] \
   && [[ "${rest_sizes}" == "4096 " ]] && [[ "$(final_size)" == 4096 ]]; then
  ok floor "at byte 0: ${seq_sizes}(three cuts, then a success), then 4096 to the end (the last may be shorter); final 4096"
else bad floor "rc ${RC}, first sizes ${seq_sizes}, final $(final_size)"; fi
# Never below the floor except a file's last, shorter piece.
if awk '$1 == "acks.jsonl" && $3 < 4096 && $2 + $3 != '"${GZ}"' {f = 1} END {exit !f}' "${LOGF}"; then
  echo "FAIL floor: a chunk below 4096 bytes that is not the file's end"; fail=1
else ok floor "no chunk below 4096 bytes except the file's end"; fi

case_run timeout 1 "hang acks.jsonl 0 1"
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && grep -qx 'acks.jsonl 0 32768 hang' "${LOGF}" \
   && grep -qx 'acks.jsonl 0 16384 ok' "${LOGF}" && grep -q 'retry 1/4 acks.jsonl bytes 0-32768 after .*timeout 2 s' "${OUT}"; then
  ok timeout "a hang past the 2 s timeout is a failed try; retried at 16384 from byte 0"
else bad timeout "rc ${RC}"; fi

case_run exhausted 1 "cut acks.jsonl 0 9"
tries_seen="$(awk '$1 == "acks.jsonl" && $2 == 0 {print $3}' "${LOGF}" | tr '\n' ' ')"
if [[ "${RC}" -ne 0 && ! -e "${DEST}" && "${tries_seen}" == "32768 16384 8192 4096 4096 " ]] && grep -q '5 attempts failed' "${OUT}"; then
  ok exhausted "5 tries at byte 0 (${tries_seen% }), then exit ${RC}, no copy"
else bad exhausted "rc ${RC}, tries ${tries_seen}"; fi

for w in 9 abc 0; do
  case_run "workers-${w}" "${w}"
  if [[ "${RC}" -ne 0 ]] && grep -q 'COPY_WORKERS must be 1 to 8' "${OUT}" && [[ ! -s "${LOGF}" ]]; then
    ok "workers-${w}" "refused before any exec"
  else bad "workers-${w}" "rc ${RC}"; fi
done
case_run workers-6 6
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && grep -q ', 6 workers,' "${OUT}"; then ok workers-6 "6 workers, sha256 matches"; else bad workers-6 "rc ${RC}"; fi

case_run spdy 4
COPY_EXEC_SPDY_SAVED="${COPY_EXEC_SPDY:-}"
if [[ "${RC}" -eq 0 ]] && grep -q 'protocol websockets' "${OUT}" && [[ "$(sort -u "${LOGF}.env")" == unset ]]; then
  ok spdy-default "websockets: KUBECTL_REMOTE_COMMAND_WEBSOCKETS not set on any call"
else bad spdy-default "rc ${RC}, env $(sort -u "${LOGF}.env" | tr '\n' ' ')"; fi
export COPY_EXEC_SPDY=1
case_run spdy-on 4
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && [[ "$(grep -c 'protocol spdy' "${OUT}")" -eq 2 ]] && [[ "$(sort -u "${LOGF}.env")" == false ]]; then
  ok spdy-on "COPY_EXEC_SPDY=1: every call ($(wc -l < "${LOGF}.env")) had KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false; output names spdy"
else bad spdy-on "rc ${RC}, env $(sort -u "${LOGF}.env" | tr '\n' ' ')"; fi
export COPY_EXEC_SPDY=2
case_run spdy-bad 4
if [[ "${RC}" -ne 0 ]] && grep -q 'COPY_EXEC_SPDY must be 0 or 1' "${OUT}" && [[ ! -s "${LOGF}" ]]; then ok spdy-bad "COPY_EXEC_SPDY=2 refused before any exec"; else bad spdy-bad "rc ${RC}"; fi
if [[ -n "${COPY_EXEC_SPDY_SAVED}" ]]; then export COPY_EXEC_SPDY="${COPY_EXEC_SPDY_SAVED}"; else unset COPY_EXEC_SPDY; fi

case_run concurrent 4 "cut acks.jsonl 0 1" "slow acks.jsonl 32768 1" "cut acks.jsonl 65536 1"
if [[ "${RC}" -eq 0 ]] && same_files "${DEST}" && [[ "$(retries)" == 2 ]]; then
  ok concurrent "$(tail -n 1 "${OUT}" | sed 's/^ *//')"
else bad concurrent "rc ${RC}, retries $(retries)"; fi

if [[ "${fail}" -eq 0 ]]; then echo "COPY-OUT TESTS: ALL PASS"; else echo "COPY-OUT TESTS: FAIL"; fi
exit "${fail}"
