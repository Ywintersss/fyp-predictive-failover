#!/usr/bin/env bash
# Tests of infra/scripts/lib/row_identity.py (brief P5-S3 Section 10
# correction 19 item 7). No cluster: a fake kubectl (fake-kubectl) answers the
# digest and the keyset queries from a file of ids, as psql would.
#
# Cases (acks: 7 transfers acked, 1 sent and timed out, 1 never sent, plus
# balance reads):
#   equal:        the database holds exactly the 7 acked ids: PASS, data loss
#                 0, one exec (the digest), no fetch;
#   missing:      one acked id absent: FAIL, data loss 1, listed;
#   committed:    the 7 plus the timed-out one: PASS (a transfer the run sent
#                 and saw end without an ack), data loss 0;
#   never-sent:   the 7 plus the never-sent one: FAIL;
#   foreign:      the 7 plus an id not in the run: FAIL;
#   chunks:       chunk size 3 over 8 rows (3, 3, 2) and over 6 rows (3, 3, 0):
#                 every id fetched once, the keyset crosses each boundary.
# Keyset sizes (correction 34.2), loadgen-run.sh's rows_by_id over 1200 ids:
#   sizes:        500 ids per exec: LIMITs 500 500 500;
#   slow:         every query above 100 slow but successful: 500 to the end
#                 (correction 39.1: only a failed query halves);
#   floor:        every query above 100 fails: 500 250 125 fail, then 100 to
#                 the end (12 full chunks and an empty one);
#   spdy:         COPY_EXEC_SPDY=1 sets KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false
#                 on every keyset query;
#   fail, hang:   the first query fails (or passes the timeout) once: retried
#                 from the same key at 250, then 250 to the end.
#
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/row-identity/run.sh
# echo always returns 0, so `A && echo || { ...; }` is if-then-else here.
# shellcheck disable=SC2015
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="${HERE}/../../lib/row_identity.py"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir -p "${TMP}/bin"
cp "${HERE}/fake-kubectl" "${TMP}/bin/kubectl"
echo '*:*:*:postgres:secret' > "${TMP}/pass"
export RI_LOG="${TMP}/sql.log"

python3 -I - "${TMP}" <<'PY'
import json, sys, uuid
tmp = sys.argv[1]
ids = [str(uuid.UUID(int=(k * 0x9e3779b97f4a7c15) % (1 << 128))) for k in range(1, 12)]
rows, seq = [], 0
def row(op, rid, outcome, sent=True):
    global seq
    seq += 1
    rows.append({"seq": seq, "op": op, "request_id": rid, "outcome": outcome,
                 "sent_mono_ns": seq * 1000 if sent else None, "scheduled_mono_ns": seq * 1000})
for i in ids[:7]:
    row("transfer", i, "ack")
row("transfer", ids[7], "timeout")              # sent, no ack: may have committed
row("transfer", ids[8], "timeout", sent=False)  # never sent
row("balance_read", ids[9], "ack")
open(f"{tmp}/acks.jsonl", "w").writelines(json.dumps(r) + "\n" for r in rows)
w = lambda name, xs: open(f"{tmp}/db-{name}.txt", "w").writelines(x + "\n" for x in xs)
w("equal", ids[:7]); w("missing", ids[:6]); w("committed", ids[:8])
w("neversent", ids[:7] + [ids[8]]); w("foreign", ids[:7] + [ids[10]])
w("six", ids[:6])
json.dump({"acked": ids[:7], "missing": ids[6], "timedout": ids[7]}, open(f"{tmp}/ids.json", "w"))
PY

fail=0
run() { # name db chunk want-exit want-data-loss want-execs(or -)
  local name="$1" out="${TMP}/out-$1"
  : > "${RI_LOG}"
  RI_DB="${TMP}/db-$2.txt" PATH="${TMP}/bin:${PATH}" python3 -I "${LIB}" --acks "${TMP}/acks.jsonl" --pod patroni-0 \
    --pass-file "${TMP}/pass" --out-dir "${out}" --chunk "$3" > "${TMP}/$1.txt" 2>&1
  local rc=$? dl execs
  dl="$(sed -n 's/^data_loss=//p' "${TMP}/$1.txt")"
  execs="$(wc -l < "${RI_LOG}")"
  if [[ "${rc}" -eq "$4" && "${dl}" == "$5" && ( "$6" == - || "${execs}" -eq "$6" ) ]]; then
    echo "PASS ${name}: exit ${rc}, data_loss=${dl}, ${execs} execs; $(tail -n 1 "${TMP}/$1.txt")"
  else
    echo "FAIL ${name}: exit ${rc} (want $4), data_loss=${dl} (want $5), execs ${execs} (want $6)"; sed 's/^/    /' "${TMP}/$1.txt"; fail=1
  fi
}
run equal      equal     2000 0 0 1
run missing    missing   2000 1 1 2
want="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["missing"])' "${TMP}/ids.json")"
grep -qx "${want}" "${TMP}/out-missing/acked-missing.txt" && echo "PASS missing: the id is listed in acked-missing.txt" || { echo "FAIL missing: not listed"; fail=1; }
run committed  committed 2000 0 0 2
grep -q "present but never acked 1" "${TMP}/committed.txt" && echo "PASS committed: present but never acked 1, explained" || { echo "FAIL committed: count"; fail=1; }
run never-sent neversent 2000 1 0 2
grep -q 'NOT A TRANSFER THE RUN SENT' "${TMP}/out-never-sent/present-not-acked.txt" && echo "PASS never-sent: flagged in present-not-acked.txt" || { echo "FAIL never-sent: not flagged"; fail=1; }
run foreign    foreign   2000 1 0 2
run chunks-8   committed 3    0 0 4
n="$(find "${TMP}/out-chunks-8" -name "chunk-*.txt" | wc -l)"; sizes="$(for f in "${TMP}/out-chunks-8"/chunk-*.txt; do wc -l < "$f"; done | tr '\n' ' ')"
all="$(cat "${TMP}/out-chunks-8"/chunk-*.txt | sort | uniq | wc -l)"
[[ "${n}" -eq 3 && "${sizes}" == "3 3 2 " && "${all}" -eq 8 ]] && grep -q "id > '" "${RI_LOG}" \
  && echo "PASS chunks-8: 3 chunks (${sizes% }), 8 distinct ids, keyset WHERE id > last" || { echo "FAIL chunks-8: ${n} chunks (${sizes}), ${all} ids"; fail=1; }
run chunks-6   six       3    1 1 4
sizes="$(for f in "${TMP}/out-chunks-6"/chunk-*.txt; do wc -l < "$f"; done | tr '\n' ' ')"
[[ "${sizes}" == "3 3 0 " ]] && echo "PASS chunks-6: an exact multiple ends with an empty chunk (${sizes% })" || { echo "FAIL chunks-6: ${sizes}"; fail=1; }
# ---- keyset sizes (correction 34.2): loadgen-run.sh's rows_by_id, cut out
# between its "keyset fetch" markers, over a database of 1200 transfer ids.
# Time is scaled: the constants line (checked as written) gets SLOW_S 1.0 and
# TIMEOUT_S 2; a slow query sleeps 1.3 s, a hanging one 3 s.
KCONSTS='FIRST, FLOOR, SLOW_S, TRIES, TIMEOUT_S = 500, 100, 10.0, 5, 15'
sed -n '/^# >>> keyset fetch/,/^# <<< keyset fetch/p' "${HERE}/../../loadgen-run.sh" > "${TMP}/rows_by_id.sh"
if grep -qxF "${KCONSTS}" "${TMP}/rows_by_id.sh" && grep -q '^rows_by_id() {' "${TMP}/rows_by_id.sh"; then
  sed -i "s/^${KCONSTS}\$/FIRST, FLOOR, SLOW_S, TRIES, TIMEOUT_S = 500, 100, 1.0, 5, 2/" "${TMP}/rows_by_id.sh"
  echo "PASS keyset: rows_by_id cut out of loadgen-run.sh; constants as written (500, 100, 10.0, 5, 15)"
else
  echo "FAIL keyset: rows_by_id or its constants line not found in loadgen-run.sh"; fail=1
fi
python3 -I -c 'import sys, uuid
open(sys.argv[1], "w").writelines(str(uuid.UUID(int=(k * 0x9e3779b97f4a7c15 + 7) % (1 << 128))) + "\n" for k in range(1, 1201))' "${TMP}/db-big.txt"
krun() { # name env... : runs rows_by_id; prints the LIMITs asked, in order
  local name="$1"; shift
  : > "${RI_LOG}"; mkdir -p "${TMP}/state-${name}"
  # shellcheck disable=SC2163,SC2034  # "$@" holds NAME=VALUE pairs; SCRIPTS is read by rows_by_id
  ( export PATH="${TMP}/bin:${PATH}" RI_DB="${TMP}/db-big.txt" RI_STATE="${TMP}/state-${name}" RI_SLOW_S=1.3 RI_HANG_S=3 "$@"
    SCRIPTS="${HERE}/../.."
    # shellcheck source=/dev/null
    source "${TMP}/rows_by_id.sh"
    rows_by_id --acks "${TMP}/acks.jsonl" --pod patroni-0 --pass-file "${TMP}/pass" --out-dir "${TMP}/k-${name}" ) > "${TMP}/k-${name}.txt" 2>&1
  KLIMITS="$(grep -v 'md5(' "${RI_LOG}" | sed -n 's/.*LIMIT \([0-9]*\)$/\1/p' | tr '\n' ' ')"
  KIDS="$(cat "${TMP}/k-${name}"/chunk-*.txt 2>/dev/null | sort -u | wc -l)"
}
kcheck() { # name want-limits
  if [[ "${KLIMITS}" == "$2" && "${KIDS}" -eq 1200 ]] && grep -q '^fetched 1200 ids' "${TMP}/k-$1.txt"; then
    echo "PASS keyset-$1: LIMITs ${KLIMITS% }; 1200 distinct ids fetched"
  else
    echo "FAIL keyset-$1: LIMITs ${KLIMITS} (want $2), ${KIDS} ids"; sed 's/^/    | /' "${TMP}/k-$1.txt"; fail=1
  fi
}
krun sizes RI_NONE=1
kcheck sizes "500 500 500 "
krun slow RI_SLOW_ABOVE=100
kcheck slow "500 500 500 "
grep -q 'took .* at 500 ids (size kept)' "${TMP}/k-slow.txt" && echo "PASS keyset-slow: slow successes keep 500" || { echo "FAIL keyset-slow: no size-kept line"; fail=1; }
krun floor RI_FAIL_ABOVE=100
kcheck floor "500 250 125 100 100 100 100 100 100 100 100 100 100 100 100 100 "
krun spdy COPY_EXEC_SPDY=1 RI_ENVLOG="${TMP}/k-spdy.env"
kcheck spdy "500 500 500 "
[[ "$(sort -u "${TMP}/k-spdy.env")" == false ]] && grep -q 'protocol spdy' "${TMP}/k-spdy.txt" \
  && echo "PASS keyset-spdy: every query had KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false" || { echo "FAIL keyset-spdy"; fail=1; }
krun fail RI_FAIL_ONCE=fail
kcheck fail "500 250 250 250 250 250 "
first2="$(grep -v 'md5(' "${RI_LOG}" | head -n 2 | grep -c "id > '")"
if [[ "${first2}" -eq 0 ]] && grep -q 'ids per exec 500 -> 250 (chunk 1 failed' "${TMP}/k-fail.txt"; then
  echo "PASS keyset-fail: the failed first chunk was retried from the same key at 250"
else echo "FAIL keyset-fail: retry not from the same key at 250"; fail=1; fi
krun hang RI_FAIL_ONCE=hang
kcheck hang "500 250 250 250 250 250 "
grep -q 'timeout 2 s' "${TMP}/k-hang.txt" && echo "PASS keyset-hang: a query past the 2 s timeout counts as a failed try" || { echo "FAIL keyset-hang: no timeout"; fail=1; }

if [[ "${fail}" -eq 0 ]]; then echo "ROW-IDENTITY TESTS: ALL PASS"; else echo "ROW-IDENTITY TESTS: FAIL"; fi
exit "${fail}"
