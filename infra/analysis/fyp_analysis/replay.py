"""Replay of reference traces (brief P7 5.1; plan 3.3; D303, D311).

For a reference trace and a threshold θ, the predicted crossing is the first
evaluation at or after injection where all of these hold:

1. score >= θ, the score recomputed from the logged raw signals through
   fyp_control_plane.score with the run's own frozen parameter set (rule 6.4;
   the logged score is only cross-checked);
2. neither signal is stale (a skip_stale line carries no score, and an armed
   act run would not act on it);
3. in a failed reference, the evaluation is before the detection time of D301.

The act gates are not checked (D311): log mode logs them as null.

Rule 6.2: no time is judged on an anchor-placed line. An anchor-placed line
at or after injection is skipped and listed (never a crossing); a run whose
injection was placed by the anchor is not replayed at all (inject() already
flags it, and outcome() gives no outcome).

The plan writes no upper bound for a survived reference: the first crossing
at or after injection, to the end of the trace. A crossing more than 83.041 s
after injection (outside D254's window) is kept and flagged (decision taken
alone, p7-d.md).

The grid runs 0.00 to 1.00 in steps of 0.01, as integer hundredths, so 0.29
is never 0.29000000000000004.
"""

from __future__ import annotations

import math
from collections.abc import Mapping
from dataclasses import dataclass, field
from typing import Any

from fyp_control_plane import score as cp_score

from .load import signal_value
from .outcome import WINDOW_S

GRID: tuple[float, ...] = tuple(round(k / 100, 2) for k in range(101))


@dataclass(frozen=True)
class Eval:
    """One evaluation line, rescored."""

    seq: int
    t_s: float
    method: str
    stale: bool
    score: float | None  # recomputed; None when a signal is stale
    norms: dict[str, float] | None
    raw: dict[str, float | None]
    logged_score: float | None
    decision: str | None

    @property
    def judged(self) -> bool:
        return self.method == "near"


@dataclass
class Trace:
    """A reference's evaluations from injection on, ready to replay."""

    run_id: str
    inj_t_s: float
    detection_t_s: float | None  # set for a failed reference only
    evals: list[Eval]
    params_id: str
    rescore_mismatches: list[dict[str, Any]] = field(default_factory=list)
    anchor_skipped: list[int] = field(default_factory=list)
    n_rescored: int = 0


def rescore(lines: list[dict[str, Any]], params: Mapping[str, Any] | cp_score.Params) -> list[Eval]:
    """Every line with a t_s, rescored under params."""
    p = params if isinstance(params, cp_score.Params) else cp_score.Params.for_rescoring(params)
    out = []
    for x in lines:
        if x.get("t_s") is None or x.get("decision") == "action_result":
            continue
        raw = {n: signal_value(x, n) for n in p.names}
        stale = any(v is None for v in raw.values())
        sc = nm = None
        if not stale:
            vals = {n: float(v) for n, v in raw.items() if v is not None}
            nm = cp_score.norms(vals, p)
            sc = cp_score.score(vals, p)
        out.append(
            Eval(
                seq=x.get("seq"),
                t_s=float(x["t_s"]),
                method=x.get("t_s_method") or "none",
                stale=stale,
                score=sc,
                norms=nm,
                raw=raw,
                logged_score=x.get("score"),
                decision=x.get("decision"),
            )
        )
    return out


def mismatches(evals: list[Eval]) -> list[dict[str, Any]]:
    """Lines where the recomputed score differs from the logged one (Stop A's
    tolerance is exact equality: test_rescoring.py), or where one is stale
    and the other is not."""
    bad = []
    for e in evals:
        if (e.score is None) != (e.logged_score is None) or (
            e.score is not None and e.logged_score is not None and e.score != e.logged_score
        ):
            bad.append({"seq": e.seq, "recomputed": e.score, "logged": e.logged_score})
    return bad


def trace(
    run_id: str,
    lines: list[dict[str, Any]],
    params: Mapping[str, Any],
    inj_t_s: float,
    detection_t_s: float | None = None,
) -> Trace:
    evs = rescore(lines, params)
    p = cp_score.Params.for_rescoring(params)
    after = [e for e in evs if e.t_s >= inj_t_s]
    tr = Trace(run_id, inj_t_s, detection_t_s, after, p.params_id)
    tr.rescore_mismatches = mismatches(evs)
    tr.n_rescored = len(evs)
    tr.anchor_skipped = [e.seq for e in after if not e.judged]
    return tr


def first_crossing(tr: Trace, theta: float) -> dict[str, Any] | None:
    """The predicted crossing at theta, or None."""
    for e in tr.evals:
        if not e.judged or e.stale or e.score is None:
            continue
        if tr.detection_t_s is not None and e.t_s >= tr.detection_t_s:
            return None
        if e.score >= theta:
            dt = e.t_s - tr.inj_t_s
            flags = [] if dt <= WINDOW_S else [f"after the {WINDOW_S} s window (inj + {dt:.3f} s)"]
            return {"seq": e.seq, "t_s": e.t_s, "dt_s": dt, "score": e.score, "norms": e.norms, "flags": flags}
    return None


def replay(tr: Trace, grid: tuple[float, ...] = GRID) -> dict[float, dict[str, Any] | None]:
    return {th: first_crossing(tr, th) for th in grid}


def max_score(tr: Trace, until_t_s: float | None = None) -> dict[str, Any] | None:
    """The highest scored, judged evaluation in [injection, until)."""
    best = None
    for e in tr.evals:
        if not e.judged or e.score is None:
            continue
        if until_t_s is not None and e.t_s >= until_t_s:
            break
        if best is None or e.score > best.score:
            best = e
    if best is None:
        return None
    return {"seq": best.seq, "t_s": best.t_s, "dt_s": best.t_s - tr.inj_t_s, "score": best.score}


def theta_key(theta: float) -> str:
    """0.5 -> '0.50' (the grid's own spelling)."""
    if not math.isfinite(theta):
        raise ValueError(theta)
    return f"{theta:.2f}"
