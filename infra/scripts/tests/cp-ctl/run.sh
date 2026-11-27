#!/usr/bin/env bash
# Tests of cp-ctl.sh (brief P6 4.6 item 2). No cluster: a fake kubectl
# (fake-bin/) answers `fyp-cp ctl` from a canned status and runs the
# copy-out's in-pod scripts on a local folder standing in for /data/evals.
# The script runs from a copy in a throwaway git repository with
# lib/copy_out.py beside it.
#
#   control     status, config and disarm pass the control plane's JSON through;
#               each is one exec of `fyp-cp ctl ...` in control-plane-0, container control-plane
#   usage       arm with a bad run ID, config with one argument, an unknown
#               command: exit 2, no exec
#   fetch       the run's file: copied, size, sha256 and line count checked,
#               FETCH: OK, the default dest docs/evidence/runs/<id>/control-plane.jsonl
#   again       a second fetch: the identical dest is left alone, exit 0
#   differs     dest with other content: refused, dest unchanged
#   armed       fetch of the run still armed on every read: 3 retries 10 s
#               apart (4 status reads), then refused before any copy
#   retry       fetch while the run is armed for two reads, then idle: 2
#               retries, then copied (correction 14)
#   timeouts    status and config run under timeout 20, disarm under
#               timeout 45 (correction 14)
#   unconfirmed disarm exec timed out (124), the status read that follows
#               shows idle: "disarm unconfirmed", exit 0 (correction 14)
#   timedout    disarm exec timed out, the pod still armed: disarm failed,
#               exit 1 (correction 14)
#   missing     no such file in the pod: exit 1, nothing written
#
# Exit: 0 all pass; 1 a case failed.
# Usage: infra/scripts/tests/cp-ctl/run.sh [-v]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "${HERE}/../.." && pwd)"
VERBOSE=0; [[ "${1:-}" == -v ]] && VERBOSE=1
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
R="${TMP}/repo"
mkdir -p "${R}/infra/scripts/lib" "${TMP}/fake/evals"
cp "${SCRIPTS}/cp-ctl.sh" "${R}/infra/scripts/"
cp "${SCRIPTS}/lib/copy_out.py" "${R}/infra/scripts/lib/"
git -C "${R}" init -q
RUN=r-20261127T100000Z-ab12
python3 -I -c 'import json, sys
with open(sys.argv[1], "w") as fh:
    for i in range(1, 121):
        fh.write(json.dumps({"seq": i, "decision": "none", "wall_ns": 1795700000000000000 + i * 5000000000}) + "\n")' \
  "${TMP}/fake/evals/${RUN}.jsonl"
status() { printf '{"armed": %s, "run_id": %s, "mode": "log", "threshold": 1.0}\n' "$1" "$2" > "${TMP}/fake/status.json"; }
status false null

fail=0
run() { # args...
  : > "${TMP}/fake/calls"
  set +e
  (cd "${R}" && env -u FYP_TARGET FAKE_DIR="${TMP}/fake" KUBECONFIG="${TMP}/kubeconfig" PATH="${HERE}/fake-bin:${PATH}" \
     bash infra/scripts/cp-ctl.sh "$@") > "${TMP}/out" 2>&1
  RC=$?
  set -e
  [[ "${VERBOSE}" -eq 1 ]] && sed 's/^/  | /' "${TMP}/out"
  return 0
}
check() { if [[ "$2" == "$3" ]]; then echo "PASS ${CASE}: $1 $2"; else echo "FAIL ${CASE}: $1 $2, want $3"; sed 's/^/    | /' "${TMP}/out"; fail=1; fi; }
has() { if grep -qF -- "$1" "${TMP}/out"; then echo "PASS ${CASE}: \"$1\""; else echo "FAIL ${CASE}: \"$1\" not in the output"; sed 's/^/    | /' "${TMP}/out"; fail=1; fi; }
execs() { grep -c ' exec ' "${TMP}/fake/calls" || true; }

CASE=control
run status; check "status exit" "${RC}" 0; has '"http_status": 200'; has '"mode": "log"'
check "exec form" "$(grep -c '^-n experiment exec control-plane-0 -c control-plane -- fyp-cp ctl status$' "${TMP}/fake/calls" || true)" 1
run config act 0.4; check "config exit" "${RC}" 0
check "config exec" "$(grep -c -- '-- fyp-cp ctl config act 0.4$' "${TMP}/fake/calls" || true)" 1
run disarm; check "disarm exit" "${RC}" 0

CASE=usage
for a in "arm run-1" "config act" "frobnicate" "fetch r-1"; do
  # shellcheck disable=SC2086  # word splitting wanted
  run ${a}; check "'${a}' exit" "${RC}" 2; check "'${a}' execs" "$(execs)" 0
done

CASE=fetch
run fetch "${RUN}"
check "exit" "${RC}" 0
has "FETCH: OK ${RUN}.jsonl"
has "120 lines"
D="${R}/docs/evidence/runs/${RUN}/control-plane.jsonl"
check "copy identical" "$(cmp -s "${D}" "${TMP}/fake/evals/${RUN}.jsonl" && echo yes || echo no)" yes

CASE=again
run fetch "${RUN}"; check "exit" "${RC}" 0; has "already there, identical"

CASE=differs
O="${TMP}/other.jsonl"; echo '{"seq": 1}' > "${O}"
run fetch "${RUN}" "${O}"; check "exit" "${RC}" 1; has "exists with other content; nothing written"
check "dest unchanged" "$(cat "${O}")" '{"seq": 1}'

CASE=armed
status true "\"${RUN}\""
run fetch "${RUN}" "${TMP}/armed.jsonl"; check "exit" "${RC}" 1; has "is still armed after 3 retries 10 s apart"
check "status reads" "$(grep -c -- '-- fyp-cp ctl status$' "${TMP}/fake/calls" || true)" 4
check "sleeps of 10 s" "$(grep -c '^sleep 10$' "${TMP}/fake/calls" || true)" 3
check "no copy exec" "$(grep -c -- '-- sh -c' "${TMP}/fake/calls" || true)" 0
check "nothing written" "$([[ -e "${TMP}/armed.jsonl" ]] && echo yes || echo no)" no
status false null

CASE=retry
printf '{"armed": true, "run_id": "%s"}\n' "${RUN}" "${RUN}" > "${TMP}/fake/status.queue"
run fetch "${RUN}" "${TMP}/retry.jsonl"; check "exit" "${RC}" 0; has "retry 2 of 3"; has "FETCH: OK ${RUN}.jsonl"
check "sleeps of 10 s" "$(grep -c '^sleep 10$' "${TMP}/fake/calls" || true)" 2
check "copy identical" "$(cmp -s "${TMP}/retry.jsonl" "${TMP}/fake/evals/${RUN}.jsonl" && echo yes || echo no)" yes
rm -f "${TMP}/fake/status.queue"

CASE=timeouts
run status; check "status timeout" "$(grep -c '^timeout 20$' "${TMP}/fake/calls" || true)" 1
run config log 1.0; check "config timeout" "$(grep -c '^timeout 20$' "${TMP}/fake/calls" || true)" 1
run disarm; check "disarm exit" "${RC}" 0
check "disarm timeout 45" "$(grep -c '^timeout 45$' "${TMP}/fake/calls" || true)" 1
check "disarm no timeout 20" "$(grep -c '^timeout 20$' "${TMP}/fake/calls" || true)" 0

CASE=unconfirmed
echo 124 > "${TMP}/fake/disarm.rc"
run disarm; check "exit" "${RC}" 0; has "DISARM: unconfirmed"; has '"armed": false'
check "one status read after" "$(grep -c -- '-- fyp-cp ctl status$' "${TMP}/fake/calls" || true)" 1
check "not failed" "$(grep -c 'disarm failed' "${TMP}/out" || true)" 0

CASE=timedout
status true "\"${RUN}\""
run disarm; check "exit" "${RC}" 1; has "ERROR: disarm failed"
check "one status read after" "$(grep -c -- '-- fyp-cp ctl status$' "${TMP}/fake/calls" || true)" 1
check "not unconfirmed" "$(grep -c 'DISARM: unconfirmed' "${TMP}/out" || true)" 0
status false null
rm -f "${TMP}/fake/disarm.rc"

CASE=missing
run fetch r-20261127T110000Z-cd34 "${TMP}/missing.jsonl"; check "exit" "${RC}" 1; has "copy-out failed"
check "nothing written" "$([[ -e "${TMP}/missing.jsonl" ]] && echo yes || echo no)" no

if [[ "${fail}" -eq 0 ]]; then echo "CP-CTL: ALL PASS"; else echo "CP-CTL: FAIL"; fi
exit "${fail}"
