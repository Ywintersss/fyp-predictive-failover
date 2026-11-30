"""D312's in-run validity check, as P7 brief correction 1 sets it (amends
2.2.6; plan 7.2).

On the 6 evaluations before injection, each signal's scaled value under the
run's own parameter set,

    s = clamp((raw - b) / (c - b), 0, 1)   (fyp_control_plane.score.scale)

must be at or below a ceiling for every signal on all 6 evaluations. The
ceiling is an argument, default 0.1, fixed at the freeze. There is no lower
bound. The raw value is the one logged in the control plane JSONL, never a
prom-export series.

Anchor-placed lines are left out of the 6 and counted (Stop A decision 13):
the 6 are the last 6 near-placed lines before injection. A stale signal on
any of them, or fewer than 6 such lines, makes the run invalid, with the
reason given. The band and margin are no longer part of validity
(correction 1.3); calibrate.py still reports the band.
"""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

from fyp_control_plane import score as cp_score

from .load import signal_value

N_BEFORE = 6
DEFAULT_CEILING = 0.1


def check(
    lines: list[dict[str, Any]],
    inj_t_s: float,
    params: Mapping[str, Any] | cp_score.Params,
    ceiling: float = DEFAULT_CEILING,
    n: int = N_BEFORE,
) -> dict[str, Any]:
    p = params if isinstance(params, cp_score.Params) else cp_score.Params.for_rescoring(params)
    before = [x for x in lines if x.get("t_s") is not None and x["t_s"] < inj_t_s]
    near = [x for x in before if x.get("t_s_method") == "near"]
    last = near[-n:]
    anchor_left_out = [
        x["seq"] for x in before if x.get("t_s_method") != "near" and x["t_s"] >= (last[0]["t_s"] if last else 0)
    ]
    res: dict[str, Any] = {
        "seqs": [x["seq"] for x in last],
        "ceiling": ceiling,
        "params_id": p.params_id,
        "anchor_seqs_left_out": anchor_left_out,
        "signals": {},
    }
    for name in p.names:
        sp = p.signals[name]
        raws = [signal_value(x, name) for x in last]
        scaled = [None if v is None else cp_score.scale(v, sp.b, sp.c) for v in raws]
        why = None
        if len(last) < n:
            why = f"only {len(last)} near-placed evaluations before injection"
        elif any(v is None for v in raws):
            stale = [x["seq"] for x, v in zip(last, raws, strict=True) if v is None]
            why = f"stale or missing at seq {stale}"
        else:
            over = [(x["seq"], s) for x, s in zip(last, scaled, strict=True) if s > ceiling]
            if over:
                why = f"{len(over)} of {n} scaled values above the ceiling {ceiling}: {over}"
        res["signals"][name] = {"pass": why is None, "raw": raws, "scaled": scaled, "b": sp.b, "c": sp.c, "reason": why}
    res["pass"] = all(s["pass"] for s in res["signals"].values())
    return res
