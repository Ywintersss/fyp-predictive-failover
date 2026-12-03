"""The reference outcome (D300; plan 3.2; brief P7 2.2.3) and the detection
time (D301).

failed     a patronictl history row with its time inside
           [injection, injection + 83.041 s] whose new leader is a different
           member from the one that led at injection;
survived   no such promotion, and failed transfers inside the window at or
           below the floor;
mis-sized  no such promotion, and failed transfers inside the window above
           the floor (excluded, reported with its counts).

The mis-size guard is set per scenario (brief correction 5): with
mis_size_guard off (blip), no promotion in the window is survived whatever the
failed transfers, which are reported as fault_cost (count, first and last
t_s, counts by outcome, status and error code). With it on, D300 as above.
Evidence with no scenario file counts as on.

Rules kept here (brief rule 6):
- The promoted member comes from the history row, never from action.member,
  and must differ from the leader at injection. A row with an unchanged
  leader (they follow cluster restarts) is ignored and listed (6.1).
- No time placed by the anchor is judged (6.2): an anchor-placed injection,
  or an anchor-placed history row inside the run, gives no outcome.
- The lock line "promoted self to leader by acquiring session lock" also
  follows a planned switchover. It counts as detection only after injection
  and only from the promoted member, which differs from the leader at
  injection (6.5, D301). Without one, the history row is used and flagged.

A failed transfer is a transfer that ended without an acknowledgement, at
its done time (or its scheduled time when it has none), excluding requests
cancelled at the run's end (error_code CancelledAtRunEnd, loadgen run.py:224-226).
Decision taken alone (p7-a.md): the same count is the floor's (calibrate.py).

Outcome None means "not judged", with the reason (no injection, no history,
leader at injection unknown, an anchor-placed time, or a treatment run: the
harness's run-record.json says arm treat, and D300 is for references only).
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from .injection import Injection
from .load import Run

WINDOW_S = 83.041  # D254
DETECTION_AFTER_ROW_S = 5.0  # a lock line more than this after the row is not that promotion's
CAUSE_WINDOW_S = 15.0  # 31.2: an act causes the first promotion within this after it (the confirm window)
CANCELLED = "CancelledAtRunEnd"


@dataclass(frozen=True)
class Row:
    """A history row on t_s, for decide()."""

    t_s: float
    new_leader: str
    tl: int | None = None
    judged: bool = True


@dataclass(frozen=True)
class Lock:
    t_s: float
    member: str
    judged: bool = True


def failed_transfers(run: Run) -> list[dict[str, Any]]:
    """Each failed transfer: its t_s (done, else scheduled), outcome, HTTP
    status and error code, in time order."""
    out = []
    for r in run.rows():
        if r.get("op") != "transfer" or r.get("outcome") == "ack" or r.get("error_code") == CANCELLED:
            continue
        mono = r.get("done_mono_ns") if r.get("done_mono_ns") is not None else r.get("scheduled_mono_ns")
        t = run.t_of_mono(mono)
        if t is not None:
            out.append(
                {
                    "t_s": t,
                    "outcome": r.get("outcome"),
                    "http_status": r.get("http_status"),
                    "error_code": r.get("error_code"),
                }
            )
    return sorted(out, key=lambda x: x["t_s"])


def failed_transfer_times(run: Run) -> list[float]:
    return [f["t_s"] for f in failed_transfers(run)]


def fault_cost(
    failed_t_s: list[float], lo: float, hi: float, failed: list[dict[str, Any]] | None = None
) -> dict[str, Any]:
    """The failed transfers in [lo, hi]: count, first and last t_s, and the
    counts by "outcome http_status error_code" (brief correction 5.2)."""
    if failed is not None:
        inside = [f for f in failed if lo <= f["t_s"] <= hi]
        ts = [f["t_s"] for f in inside]
        by: dict[str, int] = {}
        for f in inside:
            k = f"{f['outcome']} {f['http_status']} {f['error_code']}"
            by[k] = by.get(k, 0) + 1
        by_code: dict[str, int] | None = dict(sorted(by.items(), key=lambda kv: (-kv[1], kv[0])))
    else:
        ts = sorted(t for t in failed_t_s if lo <= t <= hi)
        by_code = None
    return {
        "count": len(ts),
        "first_t_s": ts[0] if ts else None,
        "last_t_s": ts[-1] if ts else None,
        "by_status_and_code": by_code,
    }


def decide(
    inj_t_s: float,
    leader_at_injection: str,
    rows: list[Row],
    locks: list[Lock],
    failed_t_s: list[float],
    floor: int = 0,
    window_s: float = WINDOW_S,
    guard: bool = True,
    failed: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """D300 and D301 on values already placed on t_s. Pure; the synthetic tests call it.
    guard False (brief correction 5): no promotion gives survived whatever
    the failed transfers, and those transfers are reported as fault_cost."""
    lo, hi = inj_t_s, inj_t_s + window_s
    res: dict[str, Any] = {
        "window": [lo, hi],
        "window_s": window_s,
        "floor": floor,
        "leader_at_injection": leader_at_injection,
        "ignored_rows": [],
        "promotions_outside_window": [],
        "ignored_lock_lines": [],
    }
    promos = []
    for r in sorted(rows, key=lambda r: r.t_s):
        if r.new_leader == leader_at_injection:
            if lo <= r.t_s <= hi:
                res["ignored_rows"].append(
                    {"t_s": r.t_s, "new_leader": r.new_leader, "tl": r.tl, "why": "unchanged leader (rule 6.1)"}
                )
            continue
        if lo <= r.t_s <= hi:
            promos.append(r)
        elif r.t_s > hi:
            res["promotions_outside_window"].append({"t_s": r.t_s, "new_leader": r.new_leader, "tl": r.tl})
    failed_in = sum(1 for t in failed_t_s if lo <= t <= hi)
    res["failed_transfers_in_window"] = failed_in

    if promos:
        p = promos[0]
        res.update(
            outcome="failed",
            promoted_member=p.new_leader,
            promotion_t_s=p.t_s,
            promotion_tl=p.tl,
            reason=f"history row at t_s {p.t_s:.3f} (injection + {p.t_s - lo:.3f} s) promotes "
            f"{p.new_leader}, not {leader_at_injection}",
        )
        res["detection"] = d301_detection(p, locks, lo, leader_at_injection, res["ignored_lock_lines"])
        return res
    res.update(promoted_member=None, promotion_t_s=None, detection=None)
    if not guard:
        res.update(
            outcome="survived",
            fault_cost=fault_cost(failed_t_s, lo, hi, failed),
            reason=f"no promotion of another member in the window; mis-size guard off: {failed_in} failed "
            f"transfers reported as the fault's own cost, not judged against the floor ({floor})",
        )
        return res
    if failed_in <= floor:
        res.update(
            outcome="survived",
            reason=f"no promotion of another member in the window; {failed_in} failed transfers <= floor {floor}",
        )
    else:
        res.update(
            outcome="mis-sized",
            reason=f"no promotion of another member in the window; {failed_in} failed transfers > floor {floor}",
        )
    return res


def d301_detection(
    p: Row, locks: list[Lock], lo: float, leader_at_injection: str, ignored: list[dict[str, Any]] | None = None
) -> dict[str, Any]:
    """D301 for one promotion p: the first lock line from p's member at or
    after lo and not more than DETECTION_AFTER_ROW_S after p's row; else the
    row itself, flagged. Lock lines passed over go in ignored."""
    det = None
    for lk in sorted(locks, key=lambda x: x.t_s):
        why = None
        if lk.t_s < lo:
            why = "before injection"
        elif lk.member != p.new_leader:
            why = "not the promoted member" + (" (the leader at injection)" if lk.member == leader_at_injection else "")
        elif lk.t_s > p.t_s + DETECTION_AFTER_ROW_S:
            why = f"more than {DETECTION_AFTER_ROW_S} s after the history row"
        elif not lk.judged:
            why = "placed by the anchor (rule 6.2)"
        if why:
            if ignored is not None:
                ignored.append({"t_s": lk.t_s, "member": lk.member, "why": why})
        elif det is None:
            det = lk
    if det is not None:
        return {"t_s": det.t_s, "source": "lock line (D301)", "member": det.member, "flags": []}
    return {
        "t_s": p.t_s,
        "source": "history row (no lock line; D301 fallback)",
        "member": p.new_leader,
        "flags": ["no lock line from the promoted member after injection"],
    }


def treat_detection(
    inj_t_s: float,
    leader_at_injection: str,
    rows: list[Row],
    locks: list[Lock],
    act_t_s: float | None,
    freeze_t_s: float | None,
    window_s: float = WINDOW_S,
    thaw_t_s: float | None = None,
) -> dict[str, Any]:
    """A treat run's detection (P7 correction 31.2, ruling on p7-d.md item 5;
    D344, amended by correction 37.1).

    The promotions are D301's: history rows in [injection, injection +
    window] naming a member other than the leader at injection. The act
    causes the first of them within CAUSE_WINDOW_S after it, unless the act
    came in the frozen gap: after the freeze and before the earlier of the
    thaw (blip; thaw_t_s, the issuer's thaw_before stamp) and the reactive
    promotion (the first promotion at or after the freeze). A frozen leader
    can't run a scheduled switchover, so in that gap the act causes nothing.
    An act after the thaw is judged as any other. The run's detection is
    D301 applied to the first promotion the act did not cause; with none,
    "no reactive detection" (detection None). Pure; the tests call it."""
    lo, hi = inj_t_s, inj_t_s + window_s
    promos = sorted((r for r in rows if r.new_leader != leader_at_injection and lo <= r.t_s <= hi), key=lambda r: r.t_s)
    res: dict[str, Any] = {
        "promotions": [{"t_s": r.t_s, "new_leader": r.new_leader, "tl": r.tl} for r in promos],
        "act_t_s": act_t_s,
        "caused_promotion": None,
    }
    caused = None
    if act_t_s is None:
        res["cause"] = "no act"
    elif (
        freeze_t_s is not None
        and act_t_s >= freeze_t_s
        and (thaw_t_s is None or act_t_s < thaw_t_s)
        and not any(freeze_t_s <= r.t_s < act_t_s for r in promos)
    ):
        res["cause"] = (
            "act after the freeze and before the earlier of the thaw and the reactive promotion: a frozen leader "
            "can't run a scheduled switchover, so the act causes nothing (31.2, 37.1)"
        )
    else:
        caused = next((r for r in promos if act_t_s < r.t_s <= act_t_s + CAUSE_WINDOW_S), None)
        thawed = (
            "act after the thaw (37.1): "
            if freeze_t_s is not None and thaw_t_s is not None and act_t_s >= thaw_t_s > freeze_t_s
            else ""
        )
        res["cause"] = thawed + (
            f"the act caused the first promotion within {CAUSE_WINDOW_S:.0f} s after it "
            f"(t_s {caused.t_s:.3f}, act + {caused.t_s - act_t_s:.3f} s) (31.2)"
            if caused
            else f"no promotion within {CAUSE_WINDOW_S:.0f} s after the act (31.2)"
        )
    if caused is not None:
        res["caused_promotion"] = {"t_s": caused.t_s, "new_leader": caused.new_leader, "tl": caused.tl}
    reactive = [r for r in promos if r is not caused]
    if not reactive:
        res.update(detection=None, reactive_promotion=None, detection_note="no reactive detection")
        return res
    p = reactive[0]
    # A lock line before the previous promotion belongs to that one, not to p.
    prev = [r.t_s for r in promos if r.t_s < p.t_s]
    floor = max(prev) if prev else lo
    res["reactive_promotion"] = {"t_s": p.t_s, "new_leader": p.new_leader, "tl": p.tl}
    res["detection"] = d301_detection(p, locks, floor, leader_at_injection)
    res["detection_note"] = "D301 on the first promotion the act did not cause (31.2)"
    return res


def leader_at_injection(run: Run, inj: Injection) -> str | None:
    """The target recorded before the run (harness, Stop B), else the leader
    the fault driver named: the freeze issuer's fault_leader for a freeze,
    netchaos's leader= for a slow fault."""
    rec = (run.record or {}).get("target")
    if isinstance(rec, dict) and rec.get("pod"):
        return rec["pod"]
    if isinstance(rec, str):
        return rec
    if inj.source.startswith("freeze_before"):
        # crash mode's fault_leader; the blip issuer's target_pod (checked as
        # the leader when it started).
        return run.fault_leader or run.fault_kv.get("target_pod") or None
    return run.netchaos.leader if run.netchaos else run.fault_leader


def guard_of(run: Run, override: str | None = None) -> tuple[bool, str]:
    """Brief correction 5: the mis-size guard and where it came from. An
    explicit override wins; else the run's own scenario.yaml; else on (no
    scenario file, or one that predates the key)."""
    if override is not None:
        if override not in ("on", "off"):
            raise ValueError(f"mis-size guard must be on or off, got {override!r}")
        return override == "on", f"override ({override})"
    g = (run.scenario or {}).get("mis_size_guard")
    if g in ("on", "off"):
        return g == "on", f"the run's scenario.yaml ({g})"
    if run.scenario:
        return True, "on: the run's scenario.yaml predates the key"
    return True, "on: no scenario file"


def outcome(
    run: Run, inj: Injection | None, floor: int = 0, window_s: float = WINDOW_S, mis_size_guard: str | None = None
) -> dict[str, Any]:
    none = {"outcome": None, "promoted_member": None, "leader_at_injection": None, "detection": None}
    if inj is None:
        return {**none, "reason": "no injection (no fault in this run)"}
    if not inj.judged:
        return {**none, "reason": "the injection was placed by the anchor: not judged (rule 6.2)"}
    leader = leader_at_injection(run, inj)
    if leader is None:
        return {**none, "reason": "the leader at injection is not recorded"}
    if run.history is None:
        return {
            **none,
            "leader_at_injection": leader,
            "reason": "no patronictl history in this run's evidence (steady and --cp-arm runs before the harness "
            "captured none; context pass B.6)",
        }
    span = run.send_span_wall_ns()
    rows, unplaced = [], []
    for h in run.history:
        if h.stamp is None:
            unplaced.append(h.timestamp)
            continue
        inside = span is not None and span[0] <= h.stamp.wall_ns <= span[1]
        if not h.stamp.judged:
            if inside:
                return {
                    **none,
                    "leader_at_injection": leader,
                    "reason": f"history row {h.timestamp} lies inside the run but was placed by the anchor (rule 6.2)",
                }
            continue  # a row from before or after the run: outside any window in it
        rows.append(Row(h.stamp.t_s, h.new_leader, h.tl))
    if unplaced:
        return {**none, "leader_at_injection": leader, "reason": f"history rows not placed on t_s: {unplaced}"}
    locks = [Lock(lk.stamp.t_s, lk.member, lk.stamp.judged) for lk in run.lock_lines if lk.stamp is not None]
    guard, guard_src = guard_of(run, mis_size_guard)
    failed = failed_transfers(run)
    res = decide(inj.t_s, leader, rows, locks, [f["t_s"] for f in failed], floor, window_s, guard=guard, failed=failed)
    res["mis_size_guard"] = {"on": guard, "source": guard_src}
    res["lock_lines_seen"] = len(run.lock_lines)
    arm = (run.record or {}).get("arm")
    if arm == "treat":
        # D300 is the reference outcome (plan 3.2): a treatment run's promotion
        # is usually its own planned switchover, whose new leader logs the same
        # lock line (rule 6.5). The promotion stays (metrics.py ends MTTR and
        # the disruption window at it); outcome and detection do not.
        # D335 (P7 correction 23.3a): a live act counts only before the run's
        # own detection (D301), so that detection is kept under its own name.
        # P7 correction 31.2 rules what that detection is: D301 on the
        # first promotion the act did not cause.
        acts = [x for x in run.lines if x.get("decision") == "act"]
        act = acts[0] if acts else None
        fz = run.freeze.get("freeze_before")
        th = run.freeze.get("thaw_before")  # blip; 37.1 ends the frozen gap at the thaw
        if act is not None and act.get("t_s_method") != "near":
            td: dict[str, Any] = {
                "detection": None,
                "act_t_s": act.get("t_s"),
                "caused_promotion": None,
                "cause": "act line placed by the anchor: not judged (rule 6.2)",
                "detection_note": "not judged",
            }
        else:
            td = treat_detection(
                inj.t_s,
                leader,
                rows,
                locks,
                act.get("t_s") if act else None,
                fz.t_s if fz else None,
                window_s,
                th.t_s if th else None,
            )
        res.update(
            outcome=None,
            detection=None,
            treat_detection=td,
            d300_if_read_as_reference=res["outcome"],
            detection_if_read_as_reference=res.get("detection"),
            reason="treatment run: D300's outcome is for reference runs only (plan 3.2); "
            "promotion and failed transfers are reported, not judged",
        )
    res["arm"] = arm
    return res
