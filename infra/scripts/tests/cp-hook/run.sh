#!/usr/bin/env bash
# Tests of loadgen-run.sh's control plane hook (brief P6 4.6 item 4, P3,
# correction 7), cut out of the script as committed (between
# `# >>> control plane hook` and `# <<< control plane hook`). No cluster: a
# fake cp-ctl.sh answers from $CP_STATE and logs its calls; a fake
# lib/issue_time.py logs its arguments.
#
#   pre-idle     cp_pre on an idle control plane: control_plane {armed false,
#                mode, threshold, params_id} added to the meta, nothing else changed
#   pre-armed    cp_pre while armed: fails, the meta unchanged
#   pre-down     cp_pre when status fails: fails
#   arm          cp_arm: one arm call with the run ID, ${EV}.control-plane.json
#                holds the armed status
#   arm-refused  cp_arm when the arm call fails: fails, no status read
#   arm-wrong    cp_arm when the status after it shows another run: fails
#   fetch        cp_fetch: fetch <run> <dir>/control-plane.jsonl, then
#                issue_time.py jsonl <dir> <dir>/control-plane.jsonl <dir>/control-plane-t_s.jsonl
#   fetch-fails  a failed fetch: no issue_time call, non-zero
#   call sites   every hook call is under CP_ARM == 1, a failed arm stops loadgen
#                and dies, CP_ARM accepts only 0 and 1
#   --cp-arm     the `# >>> cp-arm argument` block (correction 25.3): no flag
#                and no CP_ARM gives 0 with the arguments unchanged; --cp-arm
#                first gives 1 and is shifted off; CP_ARM=1 still gives 1;
#                both together give 1; --cp-arm anywhere but first is left in
#                place (then refused by the script); CP_ARM=2 exits 2. And the
#                script itself: --cp-arm with a bad mode is usage (exit 2),
#                --cp-arm steady 0 dies on SECONDS, both before any cluster call
#
# Exit: 0 all pass; 1 a case failed; 2 the block could not be cut out.
# Usage: infra/scripts/tests/cp-hook/run.sh
# shellcheck disable=SC2016,SC2034,SC2317  # literal patterns; variables and fakes used by the sourced block
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${HERE}/../../loadgen-run.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
sed -n '/^# >>> control plane hook$/,/^# <<< control plane hook$/p' "${SRC}" > "${TMP}/hook.sh"
for f in cp_pre cp_arm cp_disarm cp_fetch; do
  grep -q "^${f}()" "${TMP}/hook.sh" || { echo "could not cut ${f} out of loadgen-run.sh" >&2; exit 2; }
done

mkdir -p "${TMP}/scripts/lib"
cat > "${TMP}/scripts/cp-ctl.sh" <<'F'
#!/usr/bin/env bash
echo "$*" >> "${CP_LOG}"
case "$1" in
  status)
    [[ -f "${CP_STATE}/status-fails" ]] && { echo "error: unable to upgrade connection" >&2; exit 1; }
    printf '{"http_status": 200, "body": %s}\n' "$(cat "${CP_STATE}/status.json")" ;;
  arm)
    [[ -f "${CP_STATE}/arm-fails" ]] && { echo '{"http_status": 409, "body": {"error": "already armed"}}'; exit 1; }
    [[ -f "${CP_STATE}/arm-wrong" ]] && exit 0
    printf '{"armed": true, "run_id": "%s", "mode": "act", "threshold": 0.4, "params": {"params_id": "kind-placeholder-1"}}\n' "$2" > "${CP_STATE}/status.json"
    echo '{"http_status": 200, "body": {"armed": "ok"}}' ;;
  fetch)
    [[ -f "${CP_STATE}/fetch-fails" ]] && { echo "ERROR: copy-out failed" >&2; exit 1; }
    echo "FETCH: OK" ;;
  *) echo '{"http_status": 200, "body": {}}' ;;
esac
F
cat > "${TMP}/scripts/lib/issue_time.py" <<'F'
import os, sys
open(os.environ["IT_LOG"], "a").write(" ".join(sys.argv[1:]) + "\n")
print("lines 120: near 120, anchor 0, none 0")
F
chmod +x "${TMP}/scripts/cp-ctl.sh"

fail=0
check() { if [[ "$2" == "$3" ]]; then echo "PASS ${CASE}: $1 $2"; else echo "FAIL ${CASE}: $1 $2, want $3"; fail=1; fi; }
RUN=r-20261127T100000Z-ab12
IDLE='{"armed": false, "run_id": null, "mode": "act", "threshold": 0.4, "params": {"params_id": "kind-placeholder-1"}}'

hook() { # case-name function args...
  CASE="$1"; shift
  local w="${TMP}/${CASE}"
  mkdir -p "${w}/state" "${w}/work"
  [[ -f "${w}/state/status.json" ]] || echo "${IDLE}" > "${w}/state/status.json"
  [[ -f "${w}/ev.meta.json" ]] || echo '{"driver": "infra/scripts/loadgen-run.sh", "mode": "steady"}' > "${w}/ev.meta.json"
  : > "${w}/cp.log"; : > "${w}/it.log"
  set +e
  ( export CP_LOG="${w}/cp.log" CP_STATE="${w}/state" IT_LOG="${w}/it.log"
    SCRIPTS="${TMP}/scripts" WORK="${w}/work" EV="${w}/ev"
    # shellcheck source=/dev/null
    source "${TMP}/hook.sh"
    "$@" ) > "${w}/out" 2>&1
  RC=$?
  set -e
  W="${w}"
}
prep() { mkdir -p "${TMP}/$1/state"; }

hook pre-idle cp_pre
check "exit" "${RC}" 0
check "control_plane" "$(jq -c .control_plane "${W}/ev.meta.json")" '{"armed":false,"mode":"act","threshold":0.4,"params_id":"kind-placeholder-1"}'
check "rest unchanged" "$(jq -c 'del(.control_plane)' "${W}/ev.meta.json")" '{"driver":"infra/scripts/loadgen-run.sh","mode":"steady"}'

prep pre-armed; echo '{"armed": true, "run_id": "r-20261127T090000Z-0000", "mode": "log", "threshold": 1, "params": {"params_id": "x"}}' > "${TMP}/pre-armed/state/status.json"
hook pre-armed cp_pre
check "exit" "${RC}" 1
check "meta unchanged" "$(jq -c 'has("control_plane")' "${W}/ev.meta.json")" false
check "reason" "$(grep -c 'not idle' "${W}/out")" 1

prep pre-down; touch "${TMP}/pre-down/state/status-fails"
hook pre-down cp_pre
check "exit" "${RC}" 1

hook arm cp_arm "${RUN}"
check "exit" "${RC}" 0
check "arm call" "$(grep -c "^arm ${RUN}$" "${W}/cp.log")" 1
check "armed status saved" "$(jq -c '{armed, run_id}' "${W}/ev.control-plane.json")" "{\"armed\":true,\"run_id\":\"${RUN}\"}"

prep arm-refused; touch "${TMP}/arm-refused/state/arm-fails"
hook arm-refused cp_arm "${RUN}"
check "exit" "${RC}" 1
check "no status read" "$(grep -c '^status' "${W}/cp.log" || true)" 0

prep arm-wrong; touch "${TMP}/arm-wrong/state/arm-wrong"
hook arm-wrong cp_arm "${RUN}"
check "exit" "${RC}" 1
check "reason" "$(grep -c "does not show ${RUN} armed" "${W}/out")" 1

hook fetch cp_fetch "${RUN}" /runs-dir
check "exit" "${RC}" 0
check "fetch call" "$(cat "${W}/cp.log")" "fetch ${RUN} /runs-dir/control-plane.jsonl"
check "issue_time call" "$(cat "${W}/it.log")" "jsonl /runs-dir /runs-dir/control-plane.jsonl /runs-dir/control-plane-t_s.jsonl"

prep fetch-fails; touch "${TMP}/fetch-fails/state/fetch-fails"
hook fetch-fails cp_fetch "${RUN}" /runs-dir
check "exit" "${RC}" 1
check "no issue_time call" "$(grep -c . "${W}/it.log" || true)" 0

CASE="call sites"
calls="$(grep -nE '^\s*(if )?(cp_pre|cp_arm|cp_disarm|cp_fetch|if out="\$\(cp_disarm\)")' "${SRC}" | grep -v '()' || true)"
check "hook calls" "$(grep -c . <<< "${calls}")" 4
guarded=0
while IFS=: read -r n _; do
  prev="$(awk -v n="${n}" 'NR < n && /^if \[\[ "\$\{CP_ARM\}" == 1 \]\]; then$/ {l = NR} NR < n && /^fi$/ {f = NR} END {print (l > f) ? "yes" : "no"}' "${SRC}")"
  [[ "${prev}" == yes ]] && guarded=$((guarded + 1))
done <<< "${calls}"
check "calls inside an 'if CP_ARM == 1' block" "${guarded}" 4
check "a failed arm stops loadgen" "$(grep -c 'exec "${POD}" -- loadgen stop >/dev/null 2>&1 || true' "${SRC}")" 1
check "CP_ARM only 0 or 1" "$(grep -c '^\[\[ "${CP_ARM}" =~ \^\[01\]\$ \]\]' "${SRC}")" 1

CASE="--cp-arm"
sed -n '/^# >>> cp-arm argument/,/^# <<< cp-arm argument/p' "${SRC}" > "${TMP}/cparm.sh"
check "block cut out" "$(grep -c '^if \[\[ "\${1:-}" == --cp-arm \]\]; then CP_ARM=1; shift; fi$' "${TMP}/cparm.sh")" 1
parse() { # [env...] -- args...: prints "CP_ARM=<v> args=<rest>" or the exit code
  local envs=()
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done; shift
  env -u CP_ARM "${envs[@]}" bash -c 'set -euo pipefail; blk="$1"; shift; source "${blk}"; echo "CP_ARM=${CP_ARM} args=$*"' _ "${TMP}/cparm.sh" "$@" 2>/dev/null \
    || echo "exit $?"
}
check "no flag, no CP_ARM"     "$(parse -- steady 300)"                    "CP_ARM=0 args=steady 300"
check "--cp-arm first"         "$(parse -- --cp-arm steady 300)"           "CP_ARM=1 args=steady 300"
check "CP_ARM=1"               "$(parse CP_ARM=1 -- steady 300)"           "CP_ARM=1 args=steady 300"
check "CP_ARM=0 and --cp-arm"  "$(parse CP_ARM=0 -- --cp-arm crash)"       "CP_ARM=1 args=crash"
check "CP_ARM=1 and --cp-arm"  "$(parse CP_ARM=1 -- --cp-arm --finish x)"  "CP_ARM=1 args=--finish x"
check "--cp-arm not first"     "$(parse -- steady --cp-arm)"               "CP_ARM=0 args=steady --cp-arm"
check "no arguments"           "$(parse --)"                               "CP_ARM=0 args="
check "CP_ARM=2"               "$(parse CP_ARM=2 -- --cp-arm steady)"      "exit 2"
mkdir -p "${TMP}/nokube"
for t in kubectl kind; do
  printf '#!/usr/bin/env bash\necho "%s $*" >> "%s/nokube.log"; exit 1\n' "${t}" "${TMP}" > "${TMP}/nokube/${t}"
  chmod +x "${TMP}/nokube/${t}"
done
set +e
env -u CP_ARM PATH="${TMP}/nokube:${PATH}" "${SRC}" --cp-arm nope > "${TMP}/u.out" 2>&1; rc=$?
set -e
check "--cp-arm nope: usage exit"  "${rc}" 2
check "--cp-arm nope: usage text"  "$(grep -c '^usage:' "${TMP}/u.out")" 1
set +e
env -u CP_ARM PATH="${TMP}/nokube:${PATH}" "${SRC}" --cp-arm steady 0 > "${TMP}/s.out" 2>&1; rc=$?
set -e
check "--cp-arm steady 0: exit"    "${rc}" 1
check "--cp-arm steady 0: message" "$(grep -c 'SECONDS must be a positive whole number' "${TMP}/s.out")" 1
check "no kubectl or kind call"    "$( [[ -f "${TMP}/nokube.log" ]] && grep -c . "${TMP}/nokube.log" || echo 0)" 0

if [[ "${fail}" -eq 0 ]]; then echo "CP HOOK: ALL PASS"; else echo "CP HOOK: FAIL"; fi
exit "${fail}"
