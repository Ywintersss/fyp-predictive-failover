"""The calibration figures (brief P7 2.2.5; plan 5.1 and 9.3; D262, D302,
D310).

Where the values come from: every signal value is the raw window value the
control plane logged on each evaluation, read from the run's control plane
JSONL (`signals.<name>.raw`, stale judged per signal). Calibration, validity
and replay never read a signal from the prom-export.sh series. The export
is for plots and cross-checks only: at its 5 s step it cannot decide a value
at an evaluation's own time (phase 6 correction 35.1(b), accepted on 30 Nov).

From the steady runs and the Fc runs:

1. b per signal: the inclusive 95th percentile of the window value, pooled
   over every steady run given (D310), by P6 brief correction 17's method:
   statistics.quantiles(values, n=20, method="inclusive")[-1] over the
   signal's non-stale values on every line.
2. c per signal: the median of the window value from 6 evaluations after
   injection to injection + duration (not to the delete; rule 6.3), pooled
   over the Fc runs. "From 6 evaluations after injection": the evaluations
   at or after injection are counted, the first 6 are skipped, and the window
   starts at the 7th (P6 check 12's "first evaluation 30 s after the apply";
   both readings pick the same lines on every fixture, p7-a.md).
3. The band per signal: [min, max] of the window value over the steady runs,
   on non-stale lines with t_s >= 30 only (P7 brief correction 2.2). A
   reported figure: validity no longer uses it (correction 1.3).
4. The D262 range: the score's 99th percentile over the steady runs, on
   lines with t_s >= 30 only (correction 2.2),
   (statistics.quantiles(n=100, method="inclusive")[98]) and its median
   under Fc over item 2's lines, both with the new b and c through
   fyp_control_plane.score. Only lines where no signal is stale have a score.
5. The floor: the largest failed-transfer count (outcome.py's definition) in
   any span of the observation window's length (83.041 s) of any steady run.
6. The live thresholds: lo + p x (hi - lo) for p = 0.25, 0.50, 0.75, rounded
   half up to 0.01.
7. For write_p95 evidence only, the wallet histogram bucket of each figure
   (prometheus_client's default buckets, the wallet's; p6-c.md appendix).
8. One JSON file with every figure, its n and the run ids it came from.

Lines placed on t_s by the anchor are left out of item 2's time window and
of items 3 and 4's t_s >= 30 selection, and counted (rule 6.2). Item 1 (b)
keeps every non-stale line, wherever it sits (correction 2.1). Weights are 0.5 and 0.5, as in every set so far, unless
given.
"""

from __future__ import annotations

import bisect
import statistics
from decimal import ROUND_HALF_UP, Decimal
from typing import Any

from fyp_control_plane import score as cp_score

from .injection import Injection, inject
from .load import Run, signal_value
from .outcome import WINDOW_S, failed_transfer_times

SKIP_EVALUATIONS = 6
STEADY_FROM_T_S = 30.0  # correction 2.2: band and the range's low end
LIVE_FRACTIONS = (0.25, 0.50, 0.75)
# prometheus_client's default Histogram buckets (le), the wallet's.
WALLET_BUCKETS = (0.005, 0.01, 0.025, 0.05, 0.075, 0.1, 0.25, 0.5, 0.75, 1.0, 2.5, 5.0, 7.5, 10.0, float("inf"))


def p95_inclusive(values: list[float]) -> float:
    return statistics.quantiles(values, n=20, method="inclusive")[-1]


def p99_inclusive(values: list[float]) -> float:
    return statistics.quantiles(values, n=100, method="inclusive")[98]


def round_half_up(x: float, places: str = "0.01") -> float:
    return float(Decimal(repr(x)).quantize(Decimal(places), rounding=ROUND_HALF_UP))


def bucket(v: float) -> str:
    i = bisect.bisect_left(WALLET_BUCKETS, v)
    lo = 0.0 if i == 0 else WALLET_BUCKETS[i - 1]
    return f"({lo:g}, {WALLET_BUCKETS[i]:g}]"


def fault_window(lines: list[dict[str, Any]], inj: Injection, skip: int = SKIP_EVALUATIONS) -> dict[str, Any]:
    """Item 2's lines: from the (skip+1)th evaluation at or after injection to
    injection + duration, inclusive. Anchor-placed lines are left out."""
    if inj.duration_s is None:
        raise ValueError("the Fc run's fault has no duration")
    end = inj.fault_end_t_s
    anchor = [x["seq"] for x in lines if x.get("t_s_method") != "near"]
    near = [x for x in lines if x.get("t_s_method") == "near" and x.get("t_s") is not None]
    after = [x for x in near if x["t_s"] >= inj.t_s]
    chosen = [x for x in after[skip:] if x["t_s"] <= end]
    by_time = [x for x in near if inj.t_s + skip * 5.0 <= x["t_s"] <= end]  # the "30 s after" reading
    return {
        "lines": chosen,
        "seqs": [x["seq"] for x in chosen],
        "anchor_seqs_left_out": anchor,
        "same_as_30_s_reading": [x["seq"] for x in by_time] == [x["seq"] for x in chosen],
    }


def _signal_names(runs: list[Run]) -> tuple[str, ...]:
    sets = {r.signal_names for r in runs}
    if len(sets) != 1:
        raise ValueError(f"the runs log different signal sets: {sorted(sets)}")
    names = sets.pop()
    if tuple(sorted(names)) not in {tuple(sorted(s)) for s in cp_score.SIGNAL_SETS}:
        raise ValueError(f"unknown signal set {names}")
    return names


def calibrate(
    steady: list[Run],
    fc: list[Run],
    params_id: str = "calibration-draft",
    weights: dict[str, float] | None = None,
    window_s: float = WINDOW_S,
) -> dict[str, Any]:
    if not steady or not fc:
        raise ValueError("calibrate needs at least one steady run and one Fc run")
    names = _signal_names(steady + fc)
    weights = weights or {n: 1.0 / len(names) for n in names}
    out: dict[str, Any] = {
        "method": "brief P7 2.2.5; values are the control plane JSONL's raw window values, never prom-export",
        "steady_runs": [r.run_id for r in steady],
        "fc_runs": [],
        "signals": {},
        "params": None,
    }

    fc_windows = []
    for r in fc:
        inj = inject(r)
        if inj is None:
            raise ValueError(f"{r.run_id}: an Fc run with no fault")
        w = fault_window(r.lines, inj)
        fc_windows.append((r, inj, w))
        out["fc_runs"].append(
            {
                "run_id": r.run_id,
                "injection": inj.to_dict(),
                "window_seqs": [w["seqs"][0], w["seqs"][-1]] if w["seqs"] else None,
                "n_lines": len(w["seqs"]),
                "anchor_seqs_left_out": w["anchor_seqs_left_out"],
                "same_as_30_s_reading": w["same_as_30_s_reading"],
            }
        )

    # Correction 2.2: the band and the range's low end read steady lines with t_s >= 30 only.
    steady_late = {
        r.run_id: [x for x in r.lines if x.get("t_s_method") == "near" and x["t_s"] >= STEADY_FROM_T_S] for r in steady
    }
    out["steady_rules"] = {
        "b": "every non-stale line of each steady run (P6 correction 17; P7 correction 2.1)",
        "band": f"non-stale near-placed lines with t_s >= {STEADY_FROM_T_S:g} (P7 correction 2.2)",
        "range_lo": f"lines with t_s >= {STEADY_FROM_T_S:g} and no stale signal (P7 correction 2.2)",
        "anchor_lines_left_out": {
            r.run_id: [x["seq"] for x in r.lines if x.get("t_s_method") != "near"] for r in steady
        },
    }
    sig_params: dict[str, dict[str, float]] = {}
    for n in names:
        steady_vals = [v for r in steady for x in r.lines if (v := signal_value(x, n)) is not None]
        band_vals = [v for r in steady for x in steady_late[r.run_id] if (v := signal_value(x, n)) is not None]
        fc_vals = [v for _, _, w in fc_windows for x in w["lines"] if (v := signal_value(x, n)) is not None]
        b, c = p95_inclusive(steady_vals), statistics.median(fc_vals)
        fig: dict[str, Any] = {
            "b": {
                "value": b,
                "n": len(steady_vals),
                "rule": out["steady_rules"]["b"],
                "runs": [r.run_id for r in steady],
            },
            "c": {"value": c, "n": len(fc_vals), "runs": [r.run_id for r in fc]},
            "band": {
                "min": min(band_vals),
                "max": max(band_vals),
                "n": len(band_vals),
                "rule": out["steady_rules"]["band"],
                "runs": [r.run_id for r in steady],
            },
            "c_greater_than_b": c > b,
        }
        if n == "write_p95":
            fig["buckets"] = {
                "b": bucket(b),
                "c": bucket(c),
                "band_min": bucket(min(band_vals)),
                "band_max": bucket(max(band_vals)),
                "note": "write_p95 is reported by bucket only (plan 3.4, items 110 and 112)",
            }
        out["signals"][n] = fig
        sig_params[n] = {"b": b, "c": c, "w": weights[n]}

    params_d = {"params_id": params_id, "window_s": cp_score.WINDOW_S, **sig_params}
    out["params"] = params_d
    try:
        params = cp_score.Params.for_rescoring(params_d)
    except cp_score.ParamsError as e:
        out["range"] = None
        out["error"] = f"the new set is not a valid parameter set: {e}"
        return out

    def scores(lines: list[dict[str, Any]]) -> list[float]:
        s = []
        for x in lines:
            vals = {n: signal_value(x, n) for n in names}
            if all(v is not None for v in vals.values()):
                s.append(cp_score.score(vals, params))
        return s

    steady_scores = [v for r in steady for v in scores(steady_late[r.run_id])]
    fc_scores = [v for _, _, w in fc_windows for v in scores(w["lines"])]
    lo, hi = p99_inclusive(steady_scores), statistics.median(fc_scores)
    out["range"] = {
        "lo": {
            "value": lo,
            "what": "steady score 99th percentile (inclusive)",
            "rule": out["steady_rules"]["range_lo"],
            "n": len(steady_scores),
            "runs": [r.run_id for r in steady],
        },
        "hi": {
            "value": hi,
            "what": "median score under Fc, item 2's lines",
            "n": len(fc_scores),
            "runs": [r.run_id for r in fc],
        },
        "steady_score_max": max(steady_scores),
    }
    out["thresholds"] = {
        f"{int(p * 100)}%": {"raw": lo + p * (hi - lo), "value": round_half_up(lo + p * (hi - lo))}
        for p in LIVE_FRACTIONS
    }

    per_run = {}
    for r in steady:
        if r.acks_path is None:
            per_run[r.run_id] = None
            continue
        ts = failed_transfer_times(r)
        best = 0
        for i, t in enumerate(ts):
            best = max(best, bisect.bisect_right(ts, t + window_s) - i)
        per_run[r.run_id] = {"max_in_span": best, "failed_transfers": len(ts)}
    known = [v["max_in_span"] for v in per_run.values() if v is not None]
    out["floor"] = {
        "value": max(known) if known else None,
        "span_s": window_s,
        "per_run": per_run,
        "runs": [r.run_id for r in steady],
    }
    return out
