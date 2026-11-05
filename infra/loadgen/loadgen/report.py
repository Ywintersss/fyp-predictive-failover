"""`loadgen report <run_dir>` (brief Section 5). It never computes MTTR.

Every line is validated with AckRecord and the manifest with Manifest first.
Times are offsets in seconds from the schedule start, on the monotonic clock;
wall timestamps are printed only to line results up with other evidence.
Percentiles are nearest-rank.
"""

import math
from collections import Counter
from datetime import datetime
from pathlib import Path
from typing import Any

from pydantic import ValidationError

from loadgen.client import is_unexpected_exception
from loadgen.records import OPS, OUTCOMES, AckRecord, Manifest

NS = 1_000_000_000
WINDOW_NS = 10 * NS

# Exit check 1 limits (brief Section 7 item 1).
SHARE_TARGET, SHARE_TOLERANCE = 0.70, 0.02
LAG_P99_LIMIT_MS, LAG_MAX_LIMIT_MS = 25.0, 250.0
IN_FLIGHT_LIMIT = 500


def exit_check_1(r: dict[str, Any]) -> dict[str, Any]:
    """Rate and lag. The rows must cover every slot of the manifest's workload."""
    lag = r["lag"]
    share = r["transfer_share"]
    acks = sum(r["outcomes"][op]["ack"] for op in OPS)
    criteria = {
        "rows == slots, seq contiguous": r["rows"] == r["manifest_slots"] and r["seq_contiguous"],
        f"transfer share {SHARE_TARGET:.2f} +/- {SHARE_TOLERANCE:.2f}":
            share is not None and abs(share - SHARE_TARGET) <= SHARE_TOLERANCE + 1e-9,
        f"lag p99 <= {LAG_P99_LIMIT_MS:g} ms": lag["p99_ms"] is not None and lag["p99_ms"] <= LAG_P99_LIMIT_MS,
        f"lag max <= {LAG_MAX_LIMIT_MS:g} ms": lag["max_ms"] is not None and lag["max_ms"] <= LAG_MAX_LIMIT_MS,
        "zero null sent_mono_ns": r["null_sent"] == 0,
        f"max in_flight < {IN_FLIGHT_LIMIT}": r["max_in_flight"] is not None and r["max_in_flight"] < IN_FLIGHT_LIMIT,
        "zero PoolTimeout": r["pool_timeouts"] == 0,
        "every outcome ack": acks == r["rows"],
        "zero unexpected exceptions": r["unexpected_exceptions"] == 0,
    }
    return {"criteria": criteria, "pass": all(criteria.values())}


def percentile(sorted_values: list[int], p: float) -> int | None:
    if not sorted_values:
        return None
    rank = max(1, math.ceil(p / 100 * len(sorted_values)))
    return sorted_values[rank - 1]


def dt_ns(value: datetime) -> int:
    """A microsecond datetime as integer nanoseconds since the epoch, without float rounding."""
    whole = int(value.replace(microsecond=0).timestamp())
    return whole * NS + value.microsecond * 1000


def load(run_dir: Path) -> tuple[Manifest, list[AckRecord], list[str]]:
    manifest = Manifest.model_validate_json((run_dir / "manifest.json").read_bytes())
    rows: list[AckRecord] = []
    errors: list[str] = []
    with (run_dir / "acks.jsonl").open("rb") as f:
        for n, line in enumerate(f, start=1):
            try:
                rows.append(AckRecord.model_validate_json(line))
            except ValidationError as exc:
                errors.append(f"line {n}: {exc.errors()[0]['msg']}")
    return manifest, rows, errors


def lag_stats(lags: list[int]) -> dict[str, Any]:
    lags = sorted(lags)
    return {
        "n": len(lags),
        "p50_ms": _ms(percentile(lags, 50)),
        "p99_ms": _ms(percentile(lags, 99)),
        "max_ms": _ms(lags[-1] if lags else None),
    }


def _ms(ns: int | None) -> float | None:
    return None if ns is None else round(ns / 1e6, 3)


def _s(ns: int | None) -> float | None:
    return None if ns is None else round(ns / 1e9, 3)


def transitions(rows: list[AckRecord], t0: int) -> dict[str, Any]:
    """Item 6: ordered by sent_mono_ns (scheduled_mono_ns when never sent)."""
    ordered = sorted(rows, key=lambda r: (r.sent_mono_ns if r.sent_mono_ns is not None else r.scheduled_mono_ns, r.seq))

    def point(r: AckRecord | None) -> dict[str, Any] | None:
        if r is None:
            return None
        key = r.sent_mono_ns if r.sent_mono_ns is not None else r.scheduled_mono_ns
        return {
            "seq": r.seq,
            "t_s": _s(key - t0),
            "at": (r.sent_at or r.scheduled_at).isoformat().replace("+00:00", "Z"),
            "outcome": r.outcome,
            "http_status": r.http_status,
            "error_code": r.error_code,
        }

    non_ack = [r for r in ordered if r.outcome != "ack"]
    first_bad = non_ack[0] if non_ack else None
    last_bad = non_ack[-1] if non_ack else None
    first_ack_after = None
    if last_bad is not None:
        idx = ordered.index(last_bad)
        first_ack_after = next((r for r in ordered[idx + 1 :] if r.outcome == "ack"), None)
    acked = [r for r in ordered if r.outcome == "ack" and r.sent_mono_ns is not None]
    gap = None
    for a, b in zip(acked, acked[1:], strict=False):
        assert a.sent_mono_ns is not None and b.sent_mono_ns is not None
        d = b.sent_mono_ns - a.sent_mono_ns
        if gap is None or d > gap[0]:
            gap = (d, a, b)
    return {
        "rows": len(ordered),
        "non_ack": len(non_ack),
        "first_non_ack": point(first_bad),
        "last_non_ack": point(last_bad),
        "first_ack_after_last_non_ack": point(first_ack_after),
        "longest_ack_gap_s": _s(gap[0]) if gap else None,
        "longest_ack_gap_from": point(gap[1]) if gap else None,
        "longest_ack_gap_to": point(gap[2]) if gap else None,
    }


def compute(run_dir: Path) -> dict[str, Any]:
    manifest, rows, errors = load(run_dir)
    t0 = manifest.clocks.schedule_start_mono_ns
    seqs = sorted(r.seq for r in rows)
    contiguous = seqs == list(range(len(seqs)))
    sent = [r for r in rows if r.sent_mono_ns is not None]
    span = (max(r.sent_mono_ns for r in sent) - min(r.sent_mono_ns for r in sent)) if len(sent) > 1 else 0  # type: ignore[type-var,operator]
    transfers = sum(1 for r in rows if r.op == "transfer")

    lags = [r.sent_mono_ns - r.scheduled_mono_ns for r in sent]  # type: ignore[operator]
    windows: dict[int, list[int]] = {}
    for r in sent:
        windows.setdefault((r.scheduled_mono_ns - t0) // WINDOW_NS, []).append(r.sent_mono_ns - r.scheduled_mono_ns)  # type: ignore[operator]

    peak = max(rows, key=lambda r: (r.in_flight, -r.seq), default=None)
    by_op = {op: Counter(r.outcome for r in rows if r.op == op) for op in OPS}
    codes = {op: Counter(r.error_code for r in rows if r.op == op and r.error_code) for op in OPS}

    # Item 7: wall minus monotonic, from the manifest and along the records.
    start = manifest.clocks.start
    end = manifest.clocks.end
    jump = None
    by_sent = sorted(sent, key=lambda r: r.sent_mono_ns)  # type: ignore[arg-type,return-value]
    prev = None
    for r in by_sent:
        assert r.sent_at is not None and r.sent_mono_ns is not None
        off = dt_ns(r.sent_at) - r.sent_mono_ns
        if prev is not None:
            d = off - prev[0]
            if jump is None or abs(d) > abs(jump[0]):
                jump = (d, prev[1], r)
        prev = (off, r)

    unexpected = [r for r in rows if is_unexpected_exception(r.outcome, r.error_code)]
    result = {
        "run_id": manifest.run_id,
        "scenario": manifest.scenario,
        "end_reason": manifest.end_reason,
        "end_message": manifest.end_message,
        "validation_errors": errors,
        "rows": len(rows),
        "seq_min": seqs[0] if seqs else None,
        "seq_max": seqs[-1] if seqs else None,
        "seq_contiguous": contiguous,
        "manifest_rows_written": manifest.rows_written,
        "manifest_slots": manifest.workload.slots,
        "manifest_slots_fired": manifest.slots_fired,
        "rows_match_manifest": manifest.rows_written == len(rows) and manifest.slots_fired == len(rows),
        # N sends span N - 1 intervals (the brief's sent / span was off by one).
        "send_rate_per_s": round((len(sent) - 1) / (span / NS), 3) if span else None,
        "target_rate_per_s": manifest.workload.rate,
        "transfer_share": round(transfers / len(rows), 4) if rows else None,
        "lag": lag_stats(lags),
        "lag_windows": {str(k * 10): lag_stats(v) for k, v in sorted(windows.items())},
        "null_sent": len(rows) - len(sent),
        "max_in_flight": peak.in_flight if peak else None,
        "max_in_flight_at_s": _s(peak.scheduled_mono_ns - t0) if peak else None,
        "max_in_flight_seq": peak.seq if peak else None,
        "manifest_max_in_flight": manifest.max_in_flight,
        "manifest_max_writer_queue_depth": manifest.max_writer_queue_depth,
        "pool_timeouts": sum(1 for r in rows if r.error_code == "PoolTimeout"),
        "outcomes": {op: {o: by_op[op].get(o, 0) for o in OUTCOMES} for op in OPS},
        "error_codes": {op: dict(codes[op].most_common()) for op in OPS},
        "transitions": {op: transitions([r for r in rows if r.op == op], t0) for op in OPS},
        "clock_offset_start_ns": start.wall_ns - start.mono_ns,
        "clock_offset_end_ns": (end.wall_ns - end.mono_ns) if end else None,
        "clock_offset_change_ms": _ms((end.wall_ns - end.mono_ns) - (start.wall_ns - start.mono_ns)) if end else None,
        "largest_offset_jump_ms": _ms(jump[0]) if jump else None,
        "largest_offset_jump_between_seq": [jump[1].seq, jump[2].seq] if jump else None,
        "largest_offset_jump_at_s": _s(jump[2].sent_mono_ns - t0) if jump and jump[2].sent_mono_ns else None,
        "unexpected_exceptions": len(unexpected),
        "unexpected_exception_codes": dict(Counter(r.error_code for r in unexpected).most_common()),
    }
    result["exit_check_1"] = exit_check_1(result)
    return result


def render(r: dict[str, Any]) -> str:
    out: list[str] = []
    w = out.append
    w(f"run {r['run_id']}  scenario {r['scenario']}  end_reason {r['end_reason']}"
      + (f" ({r['end_message']})" if r["end_message"] else ""))
    w(f"validation errors: {len(r['validation_errors'])}")
    for e in r["validation_errors"][:5]:
        w(f"  {e}")
    w("1. rows")
    w(f"   rows {r['rows']}, seq {r['seq_min']}..{r['seq_max']}, contiguous {r['seq_contiguous']}")
    w(f"   manifest: slots {r['manifest_slots']}, fired {r['manifest_slots_fired']}, rows_written "
      f"{r['manifest_rows_written']}; rows match manifest {r['rows_match_manifest']}")
    w("2. rate")
    w(f"   achieved send rate {r['send_rate_per_s']}/s (target {r['target_rate_per_s']}/s), "
      f"transfer share {r['transfer_share']}")
    lag = r["lag"]
    w("3. lag (sent_mono_ns - scheduled_mono_ns)")
    w(f"   overall n {lag['n']}: p50 {lag['p50_ms']} ms, p99 {lag['p99_ms']} ms, max {lag['max_ms']} ms; "
      f"null sent_mono_ns {r['null_sent']}")
    for start, v in r["lag_windows"].items():
        w(f"   window {int(start):5d} s: n {v['n']:4d}  p50 {v['p50_ms']} ms  p99 {v['p99_ms']} ms  max {v['max_ms']} ms")
    w("4. in flight")
    w(f"   max in_flight {r['max_in_flight']} at {r['max_in_flight_at_s']} s (seq {r['max_in_flight_seq']}); "
      f"manifest {r['manifest_max_in_flight']}; max writer queue {r['manifest_max_writer_queue_depth']}; "
      f"PoolTimeout {r['pool_timeouts']}")
    w("5. outcomes")
    for op in OPS:
        w(f"   {op}: {r['outcomes'][op]}  codes {r['error_codes'][op]}")
    w(f"   unexpected exceptions: {r['unexpected_exceptions']}"
      + (f" {r['unexpected_exception_codes']}" if r["unexpected_exceptions"] else ""))
    w("6. transitions (ordered by send time; never-sent requests by scheduled time)")
    for op in OPS:
        t = r["transitions"][op]
        w(f"   {op}: rows {t['rows']}, non-ack {t['non_ack']}")
        for key in ("first_non_ack", "last_non_ack", "first_ack_after_last_non_ack"):
            w(f"     {key}: {t[key]}")
        w(f"     longest gap between acks: {t['longest_ack_gap_s']} s, "
          f"from {t['longest_ack_gap_from']} to {t['longest_ack_gap_to']}")
    w("7. clocks (wall minus monotonic)")
    w(f"   start {r['clock_offset_start_ns']} ns, end {r['clock_offset_end_ns']} ns, "
      f"change {r['clock_offset_change_ms']} ms")
    w(f"   largest jump between consecutive sends: {r['largest_offset_jump_ms']} ms "
      f"(seq {r['largest_offset_jump_between_seq']}, at {r['largest_offset_jump_at_s']} s)")
    check = r["exit_check_1"]
    w(f"exit check 1 (rate and lag): {'PASS' if check['pass'] else 'FAIL'}")
    for name, ok in check["criteria"].items():
        w(f"   {'ok  ' if ok else 'FAIL'} {name}")
    return "\n".join(out)
