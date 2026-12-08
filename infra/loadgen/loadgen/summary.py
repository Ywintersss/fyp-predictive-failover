"""`loadgen summary`: a demo run's failure figures from its own acks.jsonl
(plan v1.3 Section 7 item 3). Run in the pod through `kubectl exec`, so the
file never leaves it.

Every definition is copied from the analysis package and the shared helpers
(not imported: the image holds neither infra/analysis nor infra/scripts).

t_s (fyp_analysis/load.py:160-163, Run.t_of_mono; scripts/lib/fault_timing.py:74-77):
    (mono_ns - manifest.clocks.schedule_start_mono_ns) / 1e9.

Wall clock to t_s (scripts/lib/issue_time.py:81-115, Placer and Placer.locate):
    "near": the median of (sent_at - sent_mono_ns) over rows with a sent_at
    whose sent_at lies within 1 s of the stamp, widened to 5 s if fewer than 10
    rows qualify; "anchor" (the manifest's start reading, wall_ns - mono_ns)
    when no row qualifies or the stamp is outside the run's first and last
    send. sent_at is parsed as issue_time.ns_of does (:75-78, microseconds).

failed_transfers (fyp_analysis/outcome.py:70-86 failed_transfers, :133 and
:155 decide's window): transfers with an outcome other than ack and an
error_code other than CancelledAtRunEnd, each on the t_s of its done time
(scheduled time if done is missing), counted when from_t_s <= t <= from_t_s
+ 83.041 (outcome.py:47 WINDOW_S), both ends inclusive.

first_failed_at (fyp_analysis/metrics.py:59-69 first_failed_transfer, and
scripts/lib/fault_timing.py:122-125, MTTR's start): in sent order
(sent_mono_ns, seq), the first transfer with a sent_mono_ns, sent at or
after from_t_s, whose outcome is not ack. Timed at its done time.

first_ack_after_promotion_at (scripts/lib/fault_timing.py:89,96-99, the
"selected" point, with freeze_confirmed_t_s := promotion_t_s as
fyp_analysis/metrics.py:76-80 (_wrapped_issue) sets it): in sent order, the
first transfer acknowledgement sent strictly after the promotion. Timed at
its done time.

mttr_estimate_s (fault_timing.py:125): the end's done t_s minus the start's
done t_s, both on the monotonic clock; null if either is null. As in
metrics.py:131-132 there is no MTTR without a failed transfer, but the
acknowledgement after the promotion is still reported.

Times are printed as each record's own done_at (the pod's wall clock at that
moment, microseconds, UTC).
"""

from __future__ import annotations

import bisect
import calendar
import json
import re
import statistics
from datetime import datetime
from pathlib import Path
from typing import Any

NS = 1_000_000_000
WINDOW_S = 83.041  # D254; fyp_analysis/outcome.py:47
CANCELLED = "CancelledAtRunEnd"  # fyp_analysis/outcome.py:50
MIN_ROWS = 10  # scripts/lib/issue_time.py:49
RUN_ID = re.compile(r"^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$")  # wallet_contract.events.RUN_ID_PATTERN


class SummaryError(Exception):
    pass


def iso_to_ns(iso: str) -> int:
    """ISO 8601 with Z or an offset, at most microseconds, to integer ns
    (fyp_analysis/load.py:182-190, integer arithmetic). A naive time is refused."""
    try:
        d = datetime.fromisoformat(iso)  # 3.11+ reads Z itself
    except ValueError as exc:
        raise SummaryError(f"not an ISO 8601 time: {iso!r}") from exc
    off = d.utcoffset()
    if off is None:
        raise SummaryError(f"{iso!r} has no time zone; give Z or an offset")
    secs = calendar.timegm(d.replace(tzinfo=None).timetuple()) - int(off.total_seconds())
    return secs * NS + d.microsecond * 1000


def _sent_ns(iso: str) -> int:
    # scripts/lib/issue_time.py:75-78 (ns_of): "2026-11-15T12:20:00.617468Z".
    d = datetime.strptime(iso, "%Y-%m-%dT%H:%M:%S.%fZ")
    return (calendar.timegm(d.timetuple()) * 1_000_000 + d.microsecond) * 1000


class Placer:
    """scripts/lib/issue_time.py:81-115, the jsonl mode's locate()."""

    def __init__(self, manifest: dict[str, Any], rows: list[dict[str, Any]]) -> None:
        start = manifest["clocks"]["start"]
        self.s0 = manifest["clocks"]["schedule_start_mono_ns"]
        self.anchor = start["wall_ns"] - start["mono_ns"]
        offs = []
        for r in rows:
            if r.get("sent_at") and r.get("sent_mono_ns") is not None:
                sw = _sent_ns(r["sent_at"])
                offs.append((sw, sw - r["sent_mono_ns"]))
        self._sorted = sorted(offs)
        self._times = [t for t, _ in self._sorted]

    def locate(self, wall_ns: int) -> tuple[float, str, float | None]:
        """(t_s, method, start anchor minus near in ms; None when placed by the anchor)."""
        by_anchor = (wall_ns - self.anchor - self.s0) / NS
        if not self._times or wall_ns < self._times[0] or wall_ns > self._times[-1]:
            return by_anchor, "anchor", None
        for window in (1, 5):
            lo = bisect.bisect_left(self._times, wall_ns - window * NS)
            hi = bisect.bisect_right(self._times, wall_ns + window * NS)
            near = [off for _, off in self._sorted[lo:hi]]
            if len(near) >= MIN_ROWS or (window == 5 and near):
                t = (wall_ns - statistics.median(near) - self.s0) / NS
                return t, "near", (by_anchor - t) * 1000
        return by_anchor, "anchor", None


def read_run(run_dir: Path) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    man_p, acks_p = run_dir / "manifest.json", run_dir / "acks.jsonl"
    for p in (man_p, acks_p):
        if not p.is_file():
            raise SummaryError(f"{p}: not found")
    manifest = json.loads(man_p.read_text(encoding="utf-8"))
    rows = []
    with open(acks_p, encoding="utf-8") as fh:
        for line in fh:
            if line.strip():
                rows.append(json.loads(line))
    return manifest, rows


def summarise(run_dir: Path, from_iso: str, promotion_iso: str | None) -> dict[str, Any]:
    manifest, rows = read_run(run_dir)
    s0 = manifest["clocks"]["schedule_start_mono_ns"]

    def t(ns: int | None) -> float | None:
        return None if ns is None else (ns - s0) / NS

    placer = Placer(manifest, rows)
    from_ns = iso_to_ns(from_iso)
    from_t, method, gap = placer.locate(from_ns)
    placements = [(method, gap)]
    promo_t = None
    if promotion_iso is not None:
        promo_t, pm, pg = placer.locate(iso_to_ns(promotion_iso))
        placements.append((pm, pg))

    transfers = [r for r in rows if r.get("op") == "transfer"]

    # Window count: outcome.py:70-86, :133, :155.
    lo, hi = from_t, from_t + WINDOW_S
    failed = 0
    for r in transfers:
        if r.get("outcome") == "ack" or r.get("error_code") == CANCELLED:
            continue
        mono = r.get("done_mono_ns") if r.get("done_mono_ns") is not None else r.get("scheduled_mono_ns")
        ft = t(mono)
        if ft is not None and lo <= ft <= hi:
            failed += 1

    sent_order = sorted(
        (r for r in transfers if r.get("sent_mono_ns") is not None), key=lambda r: (r["sent_mono_ns"], r["seq"])
    )
    # MTTR's start: metrics.py:59-69 (= fault_timing.py:122-123 with freeze_before := its sent t_s).
    first_bad = next((r for r in sent_order if r.get("outcome") != "ack" and t(r["sent_mono_ns"]) >= from_t), None)
    # MTTR's end: fault_timing.py:96-99 with freeze_confirmed := the promotion (metrics.py:76-80).
    end = None
    if promo_t is not None:
        end = next((r for r in sent_order if r.get("outcome") == "ack" and t(r["sent_mono_ns"]) > promo_t), None)

    mttr = None
    if first_bad is not None and end is not None:
        mttr = t(end["done_mono_ns"]) - t(first_bad["done_mono_ns"])  # type: ignore[operator]

    anchored = any(m == "anchor" for m, _ in placements)
    gaps = [g for _, g in placements if g is not None]
    # "anchor" if any stamp fell back to the start anchor (its gap is then
    # unknown: null); otherwise the larger of the stamps' anchor-minus-near gaps.
    gap = None if anchored else max(gaps, key=abs)
    return {
        "run_id": manifest.get("run_id"),
        "from": from_iso,
        "window_s": WINDOW_S,
        "failed_transfers": failed,
        "first_failed_at": _done_at(first_bad),
        "first_ack_after_promotion_at": _done_at(end),
        "mttr_estimate_s": mttr,
        "placement": "anchor" if anchored else "near",
        "placement_gap_ms": None if gap is None else round(gap, 3),
    }


def _done_at(r: dict[str, Any] | None) -> str | None:
    return None if r is None else r.get("done_at")


def summary_for(runs_dir: Path, run_id: str, from_iso: str, promotion: str) -> dict[str, Any]:
    """The CLI's entry: checks the run ID (no path outside runs_dir) and 'none'."""
    if not RUN_ID.match(run_id):
        raise SummaryError(f"not a run ID: {run_id!r}")
    promotion_iso = None if promotion == "none" else promotion
    return summarise(runs_dir / run_id, from_iso, promotion_iso)
