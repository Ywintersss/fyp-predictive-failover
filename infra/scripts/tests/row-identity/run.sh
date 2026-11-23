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
if [[ "${fail}" -eq 0 ]]; then echo "ROW-IDENTITY TESTS: ALL PASS"; else echo "ROW-IDENTITY TESTS: FAIL"; fi
exit "${fail}"
