"""MTTR, the disruption window and data loss (brief P7 2.2.4; plan 3.4;
IR Table 3.3). Lead time is Stop D's.

Both time metrics are computed by lib/fault_timing.py's compute(), loaded by
path and unchanged. compute() assumes a freeze: its end point is the done
time of the first transfer acknowledgement sent after freeze_confirmed, its
MTTR starts at the first transfer non-ack sent at or after freeze_before, and
its disruption window starts at the last transfer acknowledged (done) before
freeze_before.

- crash (injection is freeze_before, and the target was killed): compute()
  is called exactly as phase 5
  did (loadgen-run.sh:930), with the issuer's stamps and the promotion and
  rejoin on t_s, so D254's figures reproduce to the millisecond. See
  _crash_issue().
- Any other anchor (a slow fault, slow-then-crash, a switchover, a false
  positive) goes through the wrapper, _wrapped_issue(), which changes the two
  inputs where the definitions differ:
    end:   freeze_confirmed_t_s := the promotion row's t_s, so the end point
           is the first transfer ack sent after the promotion row: the
           promoted primary's first ack;
    start: freeze_before_t_s := the sent time of the first transfer, sent at
           or after injection, that ended without an acknowledgement. MTTR
           starts at that transfer's done time; the disruption window at the
           last ack done before it ("the last acknowledgement before the first
           failed transfer"). With Fe as the anchor this differs from
           compute()'s own start, because failures begin well after injection.
  blip (a freeze, a thaw, no kill) is not crash: with no promotion it has no
  recovery end point; with one, it goes through the wrapper.
  compute()'s status and notes speak of a freeze; for wrapped runs they are
  kept under "fault_timing" and the definitions used are named in "method".

Data loss (D241): the acknowledged transfers' request_ids, through
row_identity.digest() (loaded by path), against the database digest the run
saved after it (row-ids/result.json). Equal: 0. Different: the saved chunk
files give the ids; without them, unknown.
"""

from __future__ import annotations

import json
import math
from typing import Any

from . import libs
from .injection import Injection
from .load import Run


def _crash_issue(run: Run, out: dict[str, Any]) -> dict[str, float]:
    issue = {f"{k}_t_s": s.t_s for k, s in run.freeze.items()}
    if out.get("promotion_t_s") is not None:
        issue["promotion_t_s"] = out["promotion_t_s"]
    if run.rejoin_t_s is not None:
        issue["rejoin_t_s"] = run.rejoin_t_s
    return issue


def first_failed_transfer(run: Run, from_t_s: float) -> dict[str, Any] | None:
    """In sent order, the first transfer sent at or after from_t_s that ended
    without an acknowledgement (fault_timing.py's MTTR rule, line 123)."""
    best = None
    for r in run.rows():
        if r.get("op") != "transfer" or r.get("sent_mono_ns") is None or r.get("outcome") == "ack":
            continue
        t = run.t_of_mono(r["sent_mono_ns"])
        if t is not None and t >= from_t_s and (best is None or (r["sent_mono_ns"], r["seq"]) < best[0]):
            best = ((r["sent_mono_ns"], r["seq"]), r, t)
    return None if best is None else {"row": best[1], "sent_t_s": best[2]}


def _wrapped_issue(run: Run, inj: Injection, promotion_t_s: float) -> tuple[dict[str, float] | None, dict | None]:
    ff = first_failed_transfer(run, inj.t_s)
    if ff is None:
        return None, None
    return {
        "freeze_before_t_s": ff["sent_t_s"],
        "freeze_confirmed_t_s": promotion_t_s,
        "promotion_t_s": promotion_t_s,
    }, ff


def data_loss(run: Run) -> dict[str, Any]:
    if run.acks_path is None:
        return {"data_loss": None, "how": "no acks.jsonl"}
    acked = {r["request_id"].lower() for r in run.rows() if r.get("op") == "transfer" and r.get("outcome") == "ack"}
    n, md5 = libs.row_identity().digest(acked)
    res: dict[str, Any] = {"acked_transfers": n, "acked_md5": md5}
    if run.row_ids_dir is None:
        return {**res, "data_loss": None, "how": "no saved database digest (row-ids/result.json)"}
    saved_p = run.row_ids_dir / "result.json"
    with open(saved_p, encoding="utf-8") as fh:
        saved = json.load(fh)
    res.update(db_transfer_rows=saved.get("db_transfer_rows"), db_md5=saved.get("db_md5"), saved=str(saved_p))
    if (saved.get("db_transfer_rows"), saved.get("db_md5")) == (n, md5):
        return {**res, "data_loss": 0, "missing": [], "how": "digest equal: count and md5 of ids match the database's"}
    chunks = sorted(run.row_ids_dir.glob("chunk-*.txt"))
    if not chunks:
        return {**res, "data_loss": None, "how": "digests differ and no chunk files were saved"}
    db_ids = set()
    for c in chunks:
        db_ids.update(x.strip().lower() for x in c.read_text().split() if x.strip())
    missing = sorted(acked - db_ids)
    return {**res, "data_loss": len(missing), "missing": missing, "how": f"ids from {len(chunks)} saved chunk files"}


def metrics(run: Run, inj: Injection | None, out: dict[str, Any]) -> dict[str, Any]:
    """MTTR and the disruption window from injection; data loss by id."""
    res: dict[str, Any] = {"mttr_s": None, "disruption_s": None, "data_loss": data_loss(run)}
    if inj is None:
        return {**res, "method": None, "reason": "no injection"}
    if not inj.judged:
        return {**res, "method": None, "reason": "injection placed by the anchor: not judged (rule 6.2)"}
    promo = out.get("promotion_t_s")
    if inj.source.startswith("freeze_before") and "kill_before" in run.freeze:
        issue = _crash_issue(run, out)
        method = "crash: fault_timing.compute exactly as phase 5 (D254)"
        ff = None
    else:
        if promo is None:
            return {
                **res,
                "method": None,
                "reason": "no promotion of another member after injection: no recovery end point",
            }
        issue, ff = _wrapped_issue(run, inj, promo)
        method = (
            "wrapped: end = first transfer ack sent after the promotion row; MTTR start = first transfer "
            "non-ack sent at or after injection; disruption start = last ack done before that transfer was sent"
        )
        if issue is None:
            return {**res, "method": method, "reason": "no transfer failed after injection"}
    with open(run.run_dir / "manifest.json", encoding="utf-8") as fh:
        manifest = json.load(fh)
    ft = libs.fault_timing().compute(run.rows(), manifest, issue, run.fault_kv)
    res.update(
        method=method,
        issue=issue,
        mttr_s=ft.get("mttr_s"),
        disruption_s=ft.get("disruption_s"),
        end=ft.get("selected"),
        mttr_start=ft.get("mttr_start"),
        disruption_start=ft.get("disruption_start"),
        fault_timing={
            "status": ft.get("status"),
            "notes": ft.get("notes"),
            "envelope_s": ft.get("envelope_s"),
            "transfer_non_acks_total": ft.get("transfer_non_acks_total"),
            "transfer_non_acks": ft.get("transfer_non_acks"),
        },
    )
    if ff is not None:
        res["first_failed_transfer"] = {
            "request_id": ff["row"]["request_id"],
            "sent_t_s": ff["sent_t_s"],
            "outcome": ff["row"]["outcome"],
            "http_status": ff["row"]["http_status"],
        }
    return res


# ---------------------------------------------------------------- Stop D
# Lead time (brief P7 5.3; plan 3.4; D336 unchanged) and correction 23.4's two
# descriptive columns, which change no cell.


def lead_time(detection_t_s: float, crossing_t_s: float, clock_bound_s: float | None = None) -> dict[str, Any]:
    """Detection (D301) minus the predicted crossing, for a TP only. Reported
    to the second (the 5 s evaluation interval is the floor on its
    resolution, IR 2.3.5), with the unrounded value and the db nodes' clock
    offset bound beside it."""
    v = detection_t_s - crossing_t_s
    return {"lead_time_s": int(math.floor(v + 0.5)), "unrounded_s": v, "clock_bound_s": clock_bound_s}


def crossing_minus_freeze(crossing_t_s: float, freeze_before_t_s: float | None) -> float | None:
    """For a TP in slow-then-crash or crash: negative means before the freeze."""
    return None if freeze_before_t_s is None else crossing_t_s - freeze_before_t_s


def fault_end(scenario: str, inj: dict[str, Any], thaw_t_s: float | None):
    """The end of a survived reference's fault (correction 23.4 as ruled by
    D341): blip, the thaw (thaw_before); slow-recovers, injection + the
    scheduled duration (rule 6.3). No harness file stamps netem going, so the
    precision is the injection's own (its gap to the Chaos Mesh event, up to
    about 1 s); report.py lists that once under analysis overrides, not per
    row. Returns (end, flags); flags only when no end can be given."""
    if scenario == "blip":
        if thaw_t_s is None:
            return None, ["no thaw stamp"]
        return thaw_t_s, []
    end = inj.get("fault_end_t_s")
    if end is None:
        return None, ["no scheduled fault duration"]
    return end, []


def act_cost(run: Run, act_t_s: float, promotion_t_s: float) -> dict[str, Any]:
    """P7 correction 31.4: a post-detection act's own cost.

    The recovery is the wrapped end point for the promotion the act caused
    (31.2): the done time of the first transfer ack sent after that
    promotion's history row. The failed transfers are those sent from the
    act to that recovery, by "http_status error_code" (cancelled at run end
    excluded, as everywhere). The promotion's disruption window is the
    wrapper's with the act as the anchor: from the last ack done before the
    first failed transfer sent at or after the act, to the recovery, through
    fault_timing.compute() unchanged. When the reactive outage had not
    recovered by the act, the two windows overlap; the caller shows the
    reactive end beside this one."""
    ff = first_failed_transfer(run, act_t_s)
    with open(run.run_dir / "manifest.json", encoding="utf-8") as fh:
        manifest = json.load(fh)
    res: dict[str, Any] = {"act_t_s": act_t_s, "promotion_t_s": promotion_t_s}
    sel_issue = {"freeze_before_t_s": act_t_s, "freeze_confirmed_t_s": promotion_t_s, "promotion_t_s": promotion_t_s}
    ft_end = libs.fault_timing().compute(run.rows(), manifest, sel_issue, run.fault_kv)
    end = (ft_end.get("selected") or {}).get("done_t_s")
    res["recovery"] = ft_end.get("selected")
    res["recovery_t_s"] = end
    by: dict[str, int] = {}
    n = 0
    if end is not None:
        for r in run.rows():
            if r.get("op") != "transfer" or r.get("outcome") == "ack" or r.get("error_code") == "CancelledAtRunEnd":
                continue
            t = run.t_of_mono(r.get("sent_mono_ns"))
            if t is not None and act_t_s <= t <= end:
                k = f"{r.get('http_status')} {r.get('error_code')}"
                by[k] = by.get(k, 0) + 1
                n += 1
    res["failed_sent_act_to_recovery"] = n
    res["failed_by_code"] = dict(sorted(by.items(), key=lambda kv: (-kv[1], kv[0])))
    if ff is None or end is None:
        res.update(disruption_s=None, disruption_start=None)
        return res
    issue = {"freeze_before_t_s": ff["sent_t_s"], "freeze_confirmed_t_s": promotion_t_s, "promotion_t_s": promotion_t_s}
    ft = libs.fault_timing().compute(run.rows(), manifest, issue, run.fault_kv)
    res.update(
        first_failed_sent_t_s=ff["sent_t_s"],
        disruption_s=ft.get("disruption_s"),
        disruption_start=ft.get("disruption_start"),
        mttr_s=ft.get("mttr_s"),
        status=ft.get("status"),
    )
    return res
