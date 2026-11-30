"""D312's in-run validity check (brief P7 2.2.6; plan 7.2).

On the 6 evaluations before injection, each signal's window value (the raw
value logged in the control plane JSONL, never a prom-export series) must lie
inside the band widened by a margin on each side:
[min - m x width, max + m x width], width = max - min. The default margin is
20% of the band's width; the real one is fixed at the freeze.

A stale value, an anchor-placed line among the 6 (rule 6.2), or fewer than 6
evaluations before injection fails the check for that signal, with the reason.
"""

from __future__ import annotations

from typing import Any

from .load import signal_value

N_BEFORE = 6
DEFAULT_MARGIN = 0.20


def check(
    lines: list[dict[str, Any]],
    inj_t_s: float,
    band: dict[str, tuple[float, float] | list[float]],
    margin: float = DEFAULT_MARGIN,
    n: int = N_BEFORE,
) -> dict[str, Any]:
    before = [x for x in lines if x.get("t_s") is not None and x["t_s"] < inj_t_s]
    last = before[-n:]
    res: dict[str, Any] = {"seqs": [x["seq"] for x in last], "margin": margin, "signals": {}}
    anchor = [x["seq"] for x in last if x.get("t_s_method") != "near"]
    for name, (lo, hi) in band.items():
        width = hi - lo
        a, b = lo - margin * width, hi + margin * width
        vals = [signal_value(x, name) for x in last]
        why = None
        if len(last) < n:
            why = f"only {len(last)} evaluations before injection"
        elif anchor:
            why = f"lines placed by the anchor: seq {anchor} (rule 6.2)"
        elif any(v is None for v in vals):
            why = "a stale or missing value"
        else:
            out = [v for v in vals if not a <= v <= b]
            if out:
                why = f"{len(out)} of {n} values outside [{a:.6g}, {b:.6g}]"
        res["signals"][name] = {"pass": why is None, "values": vals, "band": [lo, hi], "widened": [a, b], "reason": why}
    res["pass"] = all(s["pass"] for s in res["signals"].values())
    return res
