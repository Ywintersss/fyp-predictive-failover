"""The two signals (D260, D269, D270 as amended by D305; brief 4.2 item 3,
corrections 32 and 33).

Each tick reads, for each signal, three instant queries at one evaluation
time: the window value, the sample count and the age of the newest sample.
A signal is stale when any query fails or times out, the window value is
empty or NaN, or the age is over 10 s (two scrape intervals). Stale is judged
per signal; never panel 5's expression, never the Load Generator's metrics.
"""

from __future__ import annotations

import asyncio
import math
from dataclasses import dataclass, field

from fyp_control_plane.prom import PromError, Prometheus, single
from fyp_control_plane.settings import STALE_AGE_S

REPL = "fyp_pg_replication_replay_lag_seconds"
WRITE_SEL = 'job="wallet",service="transaction",route="/api/transfers"'

QUERIES: dict[str, dict[str, str]] = {
    "repl_lag": {
        "value": f"max(avg_over_time({REPL}[30s]))",
        "samples": f"max(count_over_time({REPL}[30s]))",
        "age": f"time() - max(timestamp({REPL}))",
    },
    # D305 (correction 32): the exact 30 s mean of /api/transfers. The
    # expression's result is already the window value; it is not averaged
    # again. A zero count gives 0/0 = NaN, which judge() counts as stale.
    "write_mean": {
        "value": (
            f"sum(rate(wallet_request_seconds_sum{{{WRITE_SEL}}}[30s]))"
            f" / sum(rate(wallet_request_seconds_count{{{WRITE_SEL}}}[30s]))"
        ),
        "samples": f"max(count_over_time(wallet_request_seconds_count{{{WRITE_SEL}}}[30s]))",
        "age": f"time() - max(timestamp(wallet_request_seconds_count{{{WRITE_SEL}}}))",
    },
}


@dataclass
class Reading:
    raw: float | None
    samples: int | None
    age_s: float | None
    stale: bool
    query_error: str | None = None
    why: list[str] = field(default_factory=list)

    def as_record(self, norm: float | None) -> dict[str, object]:
        return {
            "raw": self.raw,
            "samples": self.samples,
            "age_s": self.age_s,
            "norm": None if self.stale else norm,
            "stale": self.stale,
            "query_error": self.query_error,
        }


def judge(value: float | None, samples: float | None, age: float | None, error: str | None) -> Reading:
    """The stale rules, apart from the queries themselves (tested on their own)."""
    why: list[str] = []
    if error is not None:
        why.append("query_error")
    if value is None or (isinstance(value, float) and math.isnan(value)):
        why.append("no_value")
    if age is None:
        why.append("no_age")
    elif age > STALE_AGE_S:
        why.append("old_sample")
    n = None if samples is None else int(samples)
    return Reading(
        raw=None if value is None or math.isnan(value) else value,
        samples=n,
        age_s=None if age is None else round(age, 3),
        stale=bool(why),
        query_error=error,
        why=why,
    )


async def read_signal(prom: Prometheus, name: str, at: float) -> Reading:
    q = QUERIES[name]
    results = await asyncio.gather(*(prom.query(q[k], at) for k in ("value", "samples", "age")), return_exceptions=True)
    errors = []
    vals: list[float | None] = []
    for k, res in zip(("value", "samples", "age"), results, strict=True):
        if isinstance(res, PromError):
            errors.append(f"{k}: {res}")
            vals.append(None)
        elif isinstance(res, BaseException):
            errors.append(f"{k}: {type(res).__name__}: {res}")
            vals.append(None)
        else:
            vals.append(single(res))
    return judge(vals[0], vals[1], vals[2], "; ".join(errors) if errors else None)


async def read_all(prom: Prometheus, at: float) -> dict[str, Reading]:
    names = list(QUERIES)
    got = await asyncio.gather(*(read_signal(prom, n, at) for n in names))
    return dict(zip(names, got, strict=True))
