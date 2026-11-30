"""The health score (D261). Standard library only: infra/analysis imports
this module without the server extra, so any logged evaluation can be
recomputed exactly from its raw signals and the parameter set it names.

For each signal i with window value x_i:
    s_i   = clamp((x_i - b_i) / (c_i - b_i), 0, 1)
    score = sum(w_i * s_i), with sum(w_i) == 1
The score crosses at score >= threshold.

The running control plane scores SIGNALS (repl_lag, write_mean; D305,
corrections 32 and 33). LEGACY_SIGNALS (repl_lag, write_p95) is kept only so
evidence logged before correction 32 rescores exactly offline
(kind-placeholder-1 and -2, legacy_params.py); the running image refuses it.
"""

from __future__ import annotations

import math
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Any

SIGNALS: tuple[str, ...] = ("repl_lag", "write_mean")
LEGACY_SIGNALS: tuple[str, ...] = ("repl_lag", "write_p95")
SIGNAL_SETS: tuple[tuple[str, ...], ...] = (SIGNALS, LEGACY_SIGNALS)
WINDOW_S = 30
WEIGHT_SUM_TOLERANCE = 1e-9


class ParamsError(ValueError):
    """A parameter set that breaks one of D261's rules."""


@dataclass(frozen=True)
class SignalParams:
    b: float  # steady level
    c: float  # degraded level, c > b
    w: float  # weight, 0..1


@dataclass(frozen=True)
class Params:
    params_id: str
    window_s: int
    signals: Mapping[str, SignalParams]

    @property
    def names(self) -> tuple[str, ...]:
        return tuple(self.signals)

    @classmethod
    def from_dict(cls, d: Mapping[str, Any], allowed: tuple[tuple[str, ...], ...] = (SIGNALS,)) -> Params:
        """Refuses unless every c > b, weights are in 0..1 and sum to 1 within
        1e-9, window_s is 30, and the signals are exactly one of `allowed`.
        The default allows only the live set (correction 33.1); offline
        rescoring passes allowed=SIGNAL_SETS (see for_rescoring)."""
        if not isinstance(d, Mapping):
            raise ParamsError("params must be a mapping")
        pid = d.get("params_id")
        if not isinstance(pid, str) or not pid:
            raise ParamsError("params_id must be a non-empty string")
        window = d.get("window_s")
        if window != WINDOW_S or isinstance(window, bool):
            raise ParamsError(f"window_s must be {WINDOW_S}, got {window!r}")
        names = [k for k in d if k not in ("params_id", "window_s")]
        chosen = next((s for s in allowed if sorted(names) == sorted(s)), None)
        if chosen is None:
            want = " or ".join(str(list(s)) for s in allowed)
            hint = ""
            if sorted(names) == sorted(LEGACY_SIGNALS) and LEGACY_SIGNALS not in allowed:
                hint = " (a write_p95 set is for offline rescoring of evidence from before correction 32 only)"
            raise ParamsError(f"{pid}: signals must be exactly {want}, got {sorted(names)}{hint}")
        sigs: dict[str, SignalParams] = {}
        for name in chosen:
            raw = d[name]
            if not isinstance(raw, Mapping) or sorted(raw) != ["b", "c", "w"]:
                raise ParamsError(f"{name} must have exactly b, c and w")
            vals = {}
            for k in ("b", "c", "w"):
                v = raw[k]
                if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v):
                    raise ParamsError(f"{name}.{k} must be a finite number, got {v!r}")
                vals[k] = float(v)
            if not vals["c"] > vals["b"]:
                raise ParamsError(f"{name}: c ({vals['c']}) must be greater than b ({vals['b']})")
            if not 0.0 <= vals["w"] <= 1.0:
                raise ParamsError(f"{name}.w must be between 0 and 1, got {vals['w']}")
            sigs[name] = SignalParams(**vals)
        total = sum(s.w for s in sigs.values())
        if abs(total - 1.0) > WEIGHT_SUM_TOLERANCE:
            raise ParamsError(f"weights must sum to 1, got {total!r}")
        return cls(params_id=pid, window_s=int(window), signals=sigs)

    @classmethod
    def for_rescoring(cls, d: Mapping[str, Any]) -> Params:
        """Offline only: accepts the live set or the legacy write_p95 set."""
        return cls.from_dict(d, allowed=SIGNAL_SETS)

    def to_dict(self) -> dict[str, Any]:
        out: dict[str, Any] = {"params_id": self.params_id, "window_s": self.window_s}
        for name in self.names:
            s = self.signals[name]
            out[name] = {"b": s.b, "c": s.c, "w": s.w}
        return out


def scale(x: float, b: float, c: float) -> float:
    """clamp((x - b) / (c - b), 0, 1). Needs c > b and a finite x."""
    if not c > b:
        raise ParamsError(f"c ({c}) must be greater than b ({b})")
    if not math.isfinite(x):
        raise ValueError(f"x must be finite, got {x!r}")
    return min(1.0, max(0.0, (x - b) / (c - b)))


def norms(values: Mapping[str, float], params: Params) -> dict[str, float]:
    """Each signal's scaled value."""
    return {n: scale(values[n], params.signals[n].b, params.signals[n].c) for n in params.names}


def score(values: Mapping[str, float], params: Params) -> float:
    """The weighted sum of the scaled values, between 0 and 1."""
    s = norms(values, params)
    return math.fsum(params.signals[n].w * s[n] for n in params.names)


def crossed(score_value: float, threshold: float) -> bool:
    """D261: crossed at score >= threshold."""
    return score_value >= threshold
