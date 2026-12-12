"""Checks demo-run.sh's stdout against plan 5.3 item 1 (and the contract's
models, plan 4.3), for tests/demo-run/run.sh.

    python3 -I check_out.py <stdout file>

Every line must be one JSON object of one of the seven types, with exactly its
keys and value types, under 1 MiB. For A5's parser (demo-a5.md 4 item 4):
every `at` UTC with milliseconds and a Z; phases only preparing to resetting
(the contract's idle and blocked are the API's); milestone kinds only the
contract's 11 (wallet_contract.models.demo.MilestoneKind, contract-v0.4.0)
less fault_injected, which the script never sends (the anchor is the
injection line), plus contract-v0.6.0's recommended. A recommendation line is
checked against a copy of v0.6.0's Recommendation and the rules of D609 (the
deadline, the order of states, nothing on another arm); report.recommendation
is there on the recommend arm only and equals the last line's object. Prints,
on success:
    EVENTS=<tokens in order: run_id, phase:<p>, milestone:<k>, injection,
            rec:<state>[:<switchover>], report, error>
    REC=<the last recommendation object>
    AT_<kind>=<at of the last milestone of that kind>   (and AT_injection)
    REPORT=<the report object>
    ERRORS=<error messages joined with " | ">
Exit 1, with the reason, on the first bad line.
"""

import json
import re
import sys
from datetime import datetime

ISO = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$")
RUN_ID = re.compile(r"^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$")
PHASES = {"preparing", "warming_up", "fault_armed", "observing", "reporting", "resetting"}
CONTRACT_KINDS = {"load_started", "fault_ready", "fault_pressed", "fault_injected", "act", "primary_frozen", "promotion",
                  "first_failed_write", "first_ack_after_promotion", "window_closed", "load_stopped", "recommended"}
KINDS = CONTRACT_KINDS - {"fault_injected"}
REPORT = {"run_id": str, "arm": str, "scenario": str, "theta": (float, type(None)), "outcome": str, "injected_at": str,
          "window_s": float, "failed_transfers": int, "first_failed_at": (str, type(None)),
          "first_ack_after_promotion_at": (str, type(None)), "mttr_estimate_s": (float, int, type(None)),
          "promoted_member": (str, type(None)), "basis": str}


# A copy of wallet_contract.models.demo.Recommendation, contract-v0.6.0.
REC = {"raised_at": str, "offered_at": (str, type(None)), "score": (float, int), "theta": float,
       "deadline": (str, type(None)), "state": str, "decided_at": (str, type(None)), "switchover": (str, type(None))}
NEXT = {None: {"pending", "too_late"}, "pending": {"approved", "declined", "expired"}, "approved": {"approved:ok", "approved:failed"}}


def ms(iso):
    return round(datetime.fromisoformat(iso).timestamp() * 1000)


def rec_problem(r, prev, inj):
    """Why a recommendation object is wrong, or None."""
    if not isinstance(r, dict) or set(r) != set(REC):
        return "keys"
    for k, ty in REC.items():
        if not isinstance(r[k], ty) or isinstance(r[k], bool):
            return f"{k} type"
    if any(r[k] is not None and not ISO.match(r[k]) for k in ("raised_at", "offered_at", "deadline", "decided_at")):
        return "a time"
    if r["state"] not in ("pending", "approved", "declined", "expired", "too_late") or r["switchover"] not in (None, "ok", "failed"):
        return "a value"
    if token(r) not in NEXT.get(None if prev is None else token(prev), set()):
        return f"after {prev and token(prev)}"
    if prev and any(prev[k] != r[k] for k in ("raised_at", "offered_at", "score", "theta", "deadline")):
        return "a fixed field changed"
    if inj is None or ms(r["raised_at"]) < ms(inj):
        return "raised before the injection"
    if (r["decided_at"] is not None) != (r["state"] in ("approved", "declined")):
        return "decided_at"
    if r["state"] == "too_late":
        return None if r["offered_at"] is None and r["deadline"] is None else "too_late with a window"
    if r["offered_at"] is None or r["deadline"] is None:
        return "no window"
    if abs(ms(r["deadline"]) - min(ms(r["offered_at"]) + 15000, ms(inj) + 35000)) > 1:
        return "deadline"
    return None


def token(r):
    return r["state"] + (":" + r["switchover"] if r["switchover"] else "")


def bad(n, why, line):
    print(f"line {n}: {why}: {line[:200]}")
    sys.exit(1)


def main(path):
    events, at, report, errors, rec = [], {}, None, [], None
    for n, line in enumerate(open(path, encoding="utf-8").read().splitlines(), 1):
        if len(line.encode()) >= 1 << 20:
            bad(n, "1 MiB or more", line)
        try:
            o = json.loads(line)
        except ValueError:
            bad(n, "not JSON", line)
        if not isinstance(o, dict):
            bad(n, "not an object", line)
        t = o.get("type")
        keys = set(o)
        if t == "run_id":
            if keys != {"type", "run_id"} or not RUN_ID.match(str(o["run_id"])):
                bad(n, "run_id line", line)
            events.append("run_id")
        elif t == "phase":
            if keys != {"type", "phase", "at", "message"} or o["phase"] not in PHASES or not ISO.match(o["at"]) \
                    or not isinstance(o["message"], str):
                bad(n, "phase line", line)
            events.append("phase:" + o["phase"])
        elif t == "milestone":
            if keys != {"type", "kind", "at"} or o["kind"] not in KINDS or not ISO.match(o["at"]):
                bad(n, "milestone line", line)
            events.append("milestone:" + o["kind"])
            at[o["kind"]] = o["at"]
        elif t == "injection":
            if keys != {"type", "at"} or not ISO.match(o["at"]):
                bad(n, "injection line", line)
            events.append("injection")
            at["injection"] = o["at"]
        elif t == "report":
            r = o.get("report")
            if keys != {"type", "report"} or not isinstance(r, dict) \
                    or set(r) != set(REPORT) | ({"recommendation"} if r.get("arm") == "recommend" else set()):
                bad(n, "report keys", line)
            if r.get("recommendation") != rec:
                bad(n, "report.recommendation is not the last recommendation line's", line)
            for k, ty in REPORT.items():
                if not isinstance(r[k], ty) or (ty is int and isinstance(r[k], bool)):
                    bad(n, f"report.{k} type", line)
            ok = (RUN_ID.match(r["run_id"]) and r["arm"] in ("reactive", "proactive", "recommend")
                  and r["scenario"] in ("slow-then-crash", "slow-recovers")
                  and r["outcome"] in ("failover", "false_failover", "no_failover") and ISO.match(r["injected_at"])
                  and r["basis"] == "live_estimate"
                  and all(r[k] is None or ISO.match(r[k]) for k in ("first_failed_at", "first_ack_after_promotion_at")))
            if not ok:
                bad(n, "report values", line)
            events.append("report")
            report = r
        elif t == "recommendation":
            r = o.get("recommendation")
            why = "keys" if keys != {"type", "recommendation"} else rec_problem(r, rec, at.get("injection"))
            if why or at.get("recommended") != r["raised_at"]:
                bad(n, f"recommendation line: {why or 'no recommended milestone at raised_at'}", line)
            events.append("rec:" + token(r))
            rec = r
        elif t == "error":
            if keys != {"type", "message"} or not isinstance(o["message"], str):
                bad(n, "error line", line)
            events.append("error")
            errors.append(o["message"])
        else:
            bad(n, "unknown type", line)
    print("EVENTS=" + " ".join(events))
    for k, v in at.items():
        print(f"AT_{k}={v}")
    print("REPORT=" + (json.dumps(report, sort_keys=True) if report else ""))
    print("REC=" + (json.dumps(rec, sort_keys=True) if rec else ""))
    print("ERRORS=" + " | ".join(errors))


main(sys.argv[1])
