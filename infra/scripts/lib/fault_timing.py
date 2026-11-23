"""The freeze-then-kill envelope and the thesis metrics of one crash run
(brief P5-S3 4.6; D239, P3; Section 10 corrections 7 and 8).

    python3 -I fault_timing.py --acks ACKS --manifest MANIFEST --issue-time ISSUE_TXT
        [--issue-json ISSUE_JSON] [--fault FAULT_TXT] --out OUT_TXT --out-json OUT_JSON

Inputs: acks.jsonl and manifest.json of the run; ${EV}.issue-time.txt from
lib/issue_time.py (freeze_before_t_s, freeze_confirmed_t_s, kill_before_t_s,
and promotion_t_s and rejoin_t_s when known); the same values at full
precision from ${EV}.issue-time.json when given (the text has 3 decimals);
${EV}.fault.txt for the raw node-clock gaps (freeze-to-kill, confirmation).

Every time is on t_s: loadgen-0's monotonic clock from the manifest's
schedule_start_mono_ns. Rows are transfers only (op "transfer"; an
acknowledgement is outcome "ack"); one row is one request, identified by
request_id (never by a database serial id, which a new leader reuses).

1. Selection: the first transfer acknowledgement, in sent order, whose sent
   time is later than freeze_confirmed. The old leader is frozen from then
   on, so no later acknowledgement can be its (context pass V.5).
2. Envelope = that acknowledgement's done time - freeze_before.
3. Sanity: its done time must be later than promotion_t_s; else
   ENVELOPE: INVALID. Without a confirmed freeze the run is invalid too.
4. MTTR (Table 3.3, P3): from the done time of the first transfer, in sent
   order, sent at or after freeze_before that ended without an
   acknowledgement, to the envelope's end.
5. Disruption window (Table 3.3, correction 8): from the done time of the
   last transfer acknowledged before freeze_before to the envelope's end.
6. Cross-check, step 2's method (report.py transitions): in sent order
   (scheduled order for requests never sent), the first transfer
   acknowledgement after the last transfer non-ack; its difference from the
   envelope's end.
7. Estimate from Section V.1, not a measurement: ttl - loop_wait + 3.1 to
   ttl + 3.1 s, with ttl and loop_wait from the run's metadata
   (provenance.meta.patroni_config).
8. Also: freeze-to-kill, the confirmation gap, and the transfer non-acks by
   outcome, HTTP status and error code.

Recorded, not judged: the script exits 0 whenever it could read its inputs.
"""
import argparse
import collections
import json
import os
import re
import sys

NS = 1_000_000_000


def read_issue(txt, js):
    vals = {}
    if txt and os.path.exists(txt):
        for line in open(txt, encoding="utf-8"):
            m = re.match(r"^([a-z_]+_t_s) = (-?[0-9.]+) s", line)
            if m:
                vals[m.group(1)] = float(m.group(2))
    if js and os.path.exists(js):
        vals.update(json.load(open(js, encoding="utf-8")))
    return vals


def read_kv(path):
    out = {}
    if path and os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            if "=" in line and not line.startswith("#"):
                k, v = line.rstrip("\n").split("=", 1)
                out[k.strip()] = v.strip()
    return out


def compute(rows, manifest, issue, fault):
    s0 = manifest["clocks"]["schedule_start_mono_ns"]
    meta = manifest.get("provenance", {}).get("meta", {}) or {}
    pc = meta.get("patroni_config") or {}
    t = lambda ns: None if ns is None else (ns - s0) / NS
    tr = [r for r in rows if r["op"] == "transfer"]
    res = {"rows_transfer": len(tr), "notes": []}

    fb, fc = issue.get("freeze_before_t_s"), issue.get("freeze_confirmed_t_s")
    promo, kb = issue.get("promotion_t_s"), issue.get("kill_before_t_s")
    res.update(freeze_before_t_s=fb, freeze_confirmed_t_s=fc, promotion_t_s=promo,
               kill_before_t_s=kb, rejoin_t_s=issue.get("rejoin_t_s"))
    if fb is None:
        res["status"] = "INVALID"
        res["notes"].append("no freeze_before_t_s: the fault time is unknown")
        return res

    sent_order = sorted((r for r in tr if r["sent_mono_ns"] is not None), key=lambda r: (r["sent_mono_ns"], r["seq"]))
    point = lambda r: None if r is None else {
        "request_id": r["request_id"], "seq": r["seq"], "outcome": r["outcome"],
        "http_status": r["http_status"], "error_code": r["error_code"],
        "sent_t_s": t(r["sent_mono_ns"]), "done_t_s": t(r["done_mono_ns"])}

    # 1-3. selection, envelope, sanity
    sel = None
    if fc is not None:
        sel = next((r for r in sent_order if r["outcome"] == "ack" and t(r["sent_mono_ns"]) > fc), None)
    res["selected"] = point(sel)
    end = t(sel["done_mono_ns"]) if sel else None
    res["envelope_s"] = None if end is None else end - fb
    if fc is None:
        res["status"] = "INVALID"
        res["notes"].append("the freeze was not confirmed (no freeze_confirmed_t_s): the run is invalid")
    elif sel is None:
        res["status"] = "NONE"
        res["notes"].append("no transfer acknowledgement was sent after the confirmed freeze: no new-leader acknowledgement in this run")
    elif promo is None:
        res["status"] = "UNCHECKED"
        res["notes"].append("no promotion_t_s: the sanity check (done after the promotion) could not run")
    elif end > promo:
        res["status"] = "OK"
    else:
        res["status"] = "INVALID"
        res["notes"].append(f"the selected acknowledgement was done at {end:.3f} s, not later than the promotion at {promo:.3f} s")
    if sel is not None:
        earliest = min((r for r in sent_order if r["outcome"] == "ack" and fc is not None and t(r["sent_mono_ns"]) > fc),
                       key=lambda r: (r["done_mono_ns"], r["seq"]))
        res["earliest_done_after_confirmed"] = point(earliest)

    # 4. MTTR
    first_bad = next((r for r in sent_order if t(r["sent_mono_ns"]) >= fb and r["outcome"] != "ack"), None)
    res["mttr_start"] = point(first_bad)
    res["mttr_s"] = None if (first_bad is None or end is None) else end - t(first_bad["done_mono_ns"])

    # 5. disruption window
    before = [r for r in tr if r["outcome"] == "ack" and t(r["done_mono_ns"]) < fb]
    last_ok = max(before, key=lambda r: (r["done_mono_ns"], r["seq"])) if before else None
    res["disruption_start"] = point(last_ok)
    res["disruption_s"] = None if (last_ok is None or end is None) else end - t(last_ok["done_mono_ns"])

    # 6. cross-check: step 2's first ack after the last non-ack
    ordered = sorted(tr, key=lambda r: (r["sent_mono_ns"] if r["sent_mono_ns"] is not None else r["scheduled_mono_ns"], r["seq"]))
    bad_idx = [i for i, r in enumerate(ordered) if r["outcome"] != "ack"]
    xc = None
    if bad_idx:
        xc = next((r for r in ordered[bad_idx[-1] + 1:] if r["outcome"] == "ack"), None)
    res["last_non_ack"] = point(ordered[bad_idx[-1]]) if bad_idx else None
    res["cross_check"] = point(xc)
    res["cross_check_minus_envelope_end_s"] = None if (xc is None or end is None) else t(xc["done_mono_ns"]) - end

    # 7. estimate
    ttl, lw = pc.get("ttl"), pc.get("loop_wait")
    if isinstance(ttl, (int, float)) and isinstance(lw, (int, float)):
        res["estimate_s"] = [ttl - lw + 3.1, ttl + 3.1]
    else:
        res["estimate_s"] = None
        res["notes"].append("no ttl and loop_wait in the run metadata: no estimate")
    res["patroni_config"] = pc

    # 8. gaps and non-acks
    def raw(a, b):
        try:
            return (int(fault[b]) - int(fault[a])) / NS
        except (KeyError, ValueError):
            return None
    res["freeze_to_kill_s"] = raw("freeze_wall_ns_before", "kill_wall_ns_before")
    if res["freeze_to_kill_s"] is None and kb is not None:
        res["freeze_to_kill_s"] = kb - fb
    res["confirmation_gap_s"] = raw("freeze_wall_ns_before", "freeze_confirmed_wall_ns")
    if res["confirmation_gap_s"] is None and fc is not None:
        res["confirmation_gap_s"] = fc - fb
    codes = collections.Counter(f"{r['outcome']} {r['http_status']} {r['error_code']}" for r in tr if r["outcome"] != "ack")
    res["transfer_non_acks"] = dict(sorted(codes.items()))
    res["transfer_non_acks_total"] = sum(codes.values())
    return res


def text(res):
    f = lambda v: "-" if v is None else f"{v:.3f}"
    out = ["# crash run envelope (D239, brief P5-S3 4.6); times on t_s, seconds; transfers only"]
    out.append(f"freeze_before {f(res['freeze_before_t_s'])}, freeze_confirmed {f(res['freeze_confirmed_t_s'])}, "
               f"kill_before {f(res['kill_before_t_s'])}, promotion {f(res['promotion_t_s'])}, rejoin {f(res['rejoin_t_s'])}")
    s = res.get("selected")
    if s:
        out.append(f"selected: first transfer ack sent after freeze_confirmed: request_id {s['request_id']} seq {s['seq']}, "
                   f"sent {f(s['sent_t_s'])}, done {f(s['done_t_s'])}")
        e = res.get("earliest_done_after_confirmed")
        if e and e["request_id"] != s["request_id"]:
            out.append(f"  (info: the earliest done among acks sent after freeze_confirmed is request_id {e['request_id']}, "
                       f"sent {f(e['sent_t_s'])}, done {f(e['done_t_s'])})")
    out.append(f"envelope = {f(res.get('envelope_s'))} s (selected done - freeze_before)")
    m = res.get("mttr_start")
    out.append(f"MTTR = {f(res.get('mttr_s'))} s (from the done time of the first transfer non-ack sent at or after freeze_before"
               + (f": request_id {m['request_id']}, sent {f(m['sent_t_s'])}, done {f(m['done_t_s'])}, {m['outcome']} {m['http_status']}" if m else ": none")
               + ")")
    d = res.get("disruption_start")
    out.append(f"disruption window = {f(res.get('disruption_s'))} s (from the done time of the last transfer acknowledged before freeze_before"
               + (f": request_id {d['request_id']}, done {f(d['done_t_s'])}" if d else ": none") + ")")
    x = res.get("cross_check")
    out.append("cross-check (step 2: first transfer ack after the last transfer non-ack): "
               + (f"request_id {x['request_id']}, sent {f(x['sent_t_s'])}, done {f(x['done_t_s'])}; minus the envelope's end "
                  f"{f(res.get('cross_check_minus_envelope_end_s'))} s" if x else "none"))
    est = res.get("estimate_s")
    pc = res.get("patroni_config") or {}
    out.append("estimate from Section V.1, not a measurement: "
               + (f"{est[0]:.1f} to {est[1]:.1f} s (ttl {pc.get('ttl')}, loop_wait {pc.get('loop_wait')}: "
                  f"ttl - loop_wait + 3.1 to ttl + 3.1)" if est else "none"))
    out.append(f"freeze-to-kill {f(res.get('freeze_to_kill_s'))} s; confirmation gap {f(res.get('confirmation_gap_s'))} s "
               f"(freeze_confirmed - freeze_before)")
    out.append(f"transfer non-acks {res.get('transfer_non_acks_total', 0)}: {json.dumps(res.get('transfer_non_acks', {}))}")
    for n in res["notes"]:
        out.append(f"note: {n}")
    out.append(f"ENVELOPE: {res['status']}")
    return "\n".join(out) + "\n"


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--acks", required=True)
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--issue-time", required=True)
    ap.add_argument("--issue-json")
    ap.add_argument("--fault")
    ap.add_argument("--out", required=True)
    ap.add_argument("--out-json", required=True)
    a = ap.parse_args(argv)
    rows = [json.loads(l) for l in open(a.acks, encoding="utf-8") if l.strip()]
    manifest = json.load(open(a.manifest, encoding="utf-8"))
    res = compute(rows, manifest, read_issue(a.issue_time, a.issue_json), read_kv(a.fault))
    txt = text(res)
    with open(a.out, "w", encoding="utf-8") as fh:
        fh.write(txt)
    with open(a.out_json, "w", encoding="utf-8") as fh:
        json.dump(res, fh, indent=1, sort_keys=True)
        fh.write("\n")
    sys.stdout.write(txt)


if __name__ == "__main__":
    main(sys.argv[1:])
