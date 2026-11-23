#!/usr/bin/env bash
# Tests of infra/scripts/lib/fault_timing.py (brief P5-S3 4.6 item 9 and
# Section 10 correction 8) on synthetic runs with known answers. No cluster,
# no evidence files.
#
# Main case (freeze_before 120.000 s, freeze_confirmed 120.050 s, promotion
# 141.800 s, kill 150.050 s; ttl 20, loop_wait 1):
#   - acks before the freeze; the last one done at 119.050 s;
#   - (b) a transfer sent at 119.990 s (before the freeze) acknowledged at
#     121.000 s: must not be selected;
#   - (a) a transfer sent at 120.020 s (between freeze_before and
#     freeze_confirmed) acknowledged at 120.030 s: must not be selected;
#   - non-acks from 120.100 s (503, done 122.100 s) to 141.200 s;
#   - the first ack sent after the confirmed freeze: sent 141.000 s, done
#     142.500 s: selected; a later-sent ack (141.500 s) done earlier
#     (141.900 s) is not.
#   Expected: envelope 22.500 s; MTTR 142.500 - 122.100 = 20.400 s;
#   disruption window 142.500 - 119.050 = 23.450 s; cross-check (first ack
#   after the last non-ack, sent 141.200 s) = the ack sent 141.500 s, done
#   141.900 s, -0.600 s from the envelope's end; estimate 22.1 to 23.1 s;
#   freeze-to-kill 30.050 s, confirmation gap 0.050 s; ENVELOPE: OK.
# (c) No new-leader acknowledgement: every transfer after the freeze fails:
#   ENVELOPE: NONE, no crash, envelope "-".
# Invalid: the promotion after the selected ack's done time: ENVELOPE: INVALID.
# Unconfirmed: no freeze_confirmed_t_s: ENVELOPE: INVALID.
#
# Exit: 0 all pass; 1 a case failed. Usage: infra/scripts/tests/fault-timing/run.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="${HERE}/../../lib/fault_timing.py"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

python3 -I - "${TMP}" <<'PY'
import json, sys
tmp = sys.argv[1]
S0 = 1_000_000_000_000
ns = lambda s: S0 + round(s * 1e9)
def row(seq, op, sent, done, outcome="ack", status=200, code=None):
    return {"run_id": "r-test", "seq": seq, "op": op, "request_id": f"req-{seq}",
            "scheduled_mono_ns": ns(sent if sent is not None else done), "sent_mono_ns": None if sent is None else ns(sent),
            "done_mono_ns": ns(done), "outcome": outcome, "http_status": status, "error_code": code}
manifest = {"clocks": {"schedule_start_mono_ns": S0},
            "provenance": {"meta": {"patroni_config": {"ttl": 20, "loop_wait": 1, "retry_timeout": 3}}}}
issue = {"freeze_before_t_s": 120.0, "freeze_confirmed_t_s": 120.05, "kill_before_t_s": 150.05, "promotion_t_s": 141.8}
fault = "freeze_wall_ns_before=1000000000000000000\nfreeze_confirmed_wall_ns=1000000000050000000\nkill_wall_ns_before=1000000030050000000\n"
main = [row(1, "transfer", 118.0, 118.05), row(2, "transfer", 119.0, 119.05), row(3, "balance_read", 119.5, 119.55),
        row(4, "transfer", 119.99, 121.0),                                            # (b)
        row(5, "transfer", 120.02, 120.03),                                           # (a)
        row(6, "transfer", 120.1, 122.1, "server_error", 503, "UPSTREAM_UNAVAILABLE"),
        row(7, "transfer", 125.0, 127.0, "server_error", 503, "UPSTREAM_UNAVAILABLE"),
        row(8, "transfer", 130.0, 140.0, "timeout", None, None),
        row(9, "transfer", 141.0, 142.5),                                             # selected
        row(10, "transfer", 141.2, 141.3, "server_error", 503, "UPSTREAM_UNAVAILABLE"),  # last non-ack
        row(11, "transfer", 141.5, 141.9),                                            # cross-check
        row(12, "transfer", 145.0, 145.05)]
none = [r for r in main if r["seq"] in (1, 2, 4, 5, 6, 7, 8, 10)]
for name, rows, iss in (("main", main, issue), ("none", none, issue),
                        ("invalid", main, dict(issue, promotion_t_s=143.0)),
                        ("unconfirmed", main, {k: v for k, v in issue.items() if k != "freeze_confirmed_t_s"})):
    with open(f"{tmp}/{name}.acks.jsonl", "w") as fh:
        fh.writelines(json.dumps(r) + "\n" for r in rows)
    json.dump(manifest, open(f"{tmp}/{name}.manifest.json", "w"))
    json.dump(iss, open(f"{tmp}/{name}.issue.json", "w"))
    open(f"{tmp}/{name}.issue.txt", "w").write("".join(f"{k} = {v:.3f} s (test)\n" for k, v in iss.items()))
    open(f"{tmp}/{name}.fault.txt", "w").write(fault)
PY

fail=0
for c in main none invalid unconfirmed; do
  python3 -I "${LIB}" --acks "${TMP}/${c}.acks.jsonl" --manifest "${TMP}/${c}.manifest.json" \
    --issue-time "${TMP}/${c}.issue.txt" --issue-json "${TMP}/${c}.issue.json" --fault "${TMP}/${c}.fault.txt" \
    --out "${TMP}/${c}.out.txt" --out-json "${TMP}/${c}.out.json" > /dev/null || { echo "FAIL ${c}: exit $?"; fail=1; continue; }
  echo "== ${c}"; sed 's/^/   /' "${TMP}/${c}.out.txt"
done
python3 -I - "${TMP}" <<'PY' || fail=1
import json, sys
tmp = sys.argv[1]
r = {c: json.load(open(f"{tmp}/{c}.out.json")) for c in ("main", "none", "invalid", "unconfirmed")}
m = r["main"]
near = lambda a, b: a is not None and abs(a - b) < 1e-6
checks = [
    ("main: selected is req-9 (not (a) req-5, not (b) req-4)", m["selected"]["request_id"] == "req-9"),
    ("main: envelope 22.500 s", near(m["envelope_s"], 22.5)),
    ("main: MTTR 20.400 s, start req-6 sent 120.100 s", near(m["mttr_s"], 20.4) and m["mttr_start"]["request_id"] == "req-6" and near(m["mttr_start"]["sent_t_s"], 120.1)),
    ("main: disruption window 23.450 s from req-2", near(m["disruption_s"], 23.45) and m["disruption_start"]["request_id"] == "req-2"),
    ("main: cross-check req-11, -0.600 s", m["cross_check"]["request_id"] == "req-11" and near(m["cross_check_minus_envelope_end_s"], -0.6)),
    ("main: estimate 22.1 to 23.1 s", near(m["estimate_s"][0], 22.1) and near(m["estimate_s"][1], 23.1)),
    ("main: freeze-to-kill 30.050 s, confirmation gap 0.050 s", near(m["freeze_to_kill_s"], 30.05) and near(m["confirmation_gap_s"], 0.05)),
    ("main: non-acks 4 (3 x 503, 1 timeout)", m["transfer_non_acks_total"] == 4 and m["transfer_non_acks"].get("server_error 503 UPSTREAM_UNAVAILABLE") == 3),
    ("main: ENVELOPE: OK", m["status"] == "OK"),
    ("(c) none: ENVELOPE: NONE, no envelope, reported", r["none"]["status"] == "NONE" and r["none"]["envelope_s"] is None and any("no new-leader" in n for n in r["none"]["notes"])),
    ("invalid: promotion after the done time: ENVELOPE: INVALID", r["invalid"]["status"] == "INVALID"),
    ("unconfirmed: ENVELOPE: INVALID", r["unconfirmed"]["status"] == "INVALID" and r["unconfirmed"]["selected"] is None),
]
bad = 0
for name, ok in checks:
    print(("PASS " if ok else "FAIL ") + name)
    bad += not ok
sys.exit(1 if bad else 0)
PY
grep -q '^ENVELOPE: OK$' "${TMP}/main.out.txt" || { echo "FAIL main: no 'ENVELOPE: OK' line"; fail=1; }
if [[ "${fail}" -eq 0 ]]; then echo "FAULT-TIMING TESTS: ALL PASS"; else echo "FAULT-TIMING TESTS: FAIL"; fi
exit "${fail}"
