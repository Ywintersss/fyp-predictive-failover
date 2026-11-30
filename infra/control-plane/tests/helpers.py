"""Fakes shared by the tests: Prometheus answers by expression, a clock that
moves only when told (or when the fake sleep is awaited)."""

from __future__ import annotations

import math
from typing import Any

from fyp_control_plane.prom import PromError, Sample
from fyp_control_plane.score import Params
from fyp_control_plane.signals import QUERIES

PARAMS = Params.from_dict({
    "params_id": "test-1", "window_s": 30,
    "repl_lag": {"b": 0.01, "c": 0.2, "w": 0.5},
    "write_mean": {"b": 0.05, "c": 0.25, "w": 0.5},
})


class FakeProm:
    """values[(signal, kind)] = float | None (empty result) | Exception."""

    def __init__(self) -> None:
        self.values: dict[tuple[str, str], Any] = {}
        self.set_signal("repl_lag", 0.005)
        self.set_signal("write_mean", 0.03)
        self.calls: list[tuple[str, float]] = []

    def set_signal(self, name: str, value: Any, samples: Any = 6.0, age: Any = 2.0) -> None:
        self.values[(name, "value")] = value
        self.values[(name, "samples")] = samples
        self.values[(name, "age")] = age

    async def query(self, expr: str, at: float) -> list[Sample]:
        self.calls.append((expr, at))
        for name, qs in QUERIES.items():
            for kind, q in qs.items():
                if q == expr:
                    v = self.values[(name, kind)]
                    if isinstance(v, Exception):
                        raise v
                    return [] if v is None else [Sample({}, float(v))]
        raise PromError(f"unknown expression {expr}")


class Clock:
    def __init__(self) -> None:
        self.t = 1000.0
        self.wall = 1_795_700_000_000_000_000

    def mono(self) -> float:
        return self.t

    def mono_ns(self) -> int:
        return int(self.t * 1e9)

    def wall_ns(self) -> int:
        return self.wall + int((self.t - 1000.0) * 1e9)

    def advance(self, s: float) -> None:
        self.t += s

    async def sleep(self, s: float) -> None:
        self.t += max(0.0, s)


NAN = math.nan
