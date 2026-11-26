"""Prometheus instant queries over HTTP (D259): one GET per query, 2 s
timeout, no retry within a tick (brief 4.2 item 2)."""

from __future__ import annotations

import math
from dataclasses import dataclass

import httpx2

from fyp_control_plane.settings import PROM_TIMEOUT_S


class PromError(Exception):
    """The query failed: transport error, timeout, HTTP status or an error body."""


@dataclass(frozen=True)
class Sample:
    labels: dict[str, str]
    value: float  # may be NaN


def parse_value(v: str) -> float:
    # Prometheus sends NaN, +Inf and -Inf as strings; float() reads all three.
    return float(v)


class Prometheus:
    def __init__(self, base_url: str, client: httpx2.AsyncClient) -> None:
        self.base_url = base_url.rstrip("/")
        self.client = client

    async def query(self, expr: str, at: float) -> list[Sample]:
        """Instant query `expr` at evaluation time `at` (Unix seconds)."""
        try:
            r = await self.client.get(
                f"{self.base_url}/api/v1/query",
                params={"query": expr, "time": f"{at:.3f}"},
                timeout=PROM_TIMEOUT_S,
            )
        except httpx2.TimeoutException as exc:
            raise PromError(f"timeout after {PROM_TIMEOUT_S} s") from exc
        except httpx2.HTTPError as exc:
            raise PromError(f"{type(exc).__name__}: {exc}") from exc
        try:
            body = r.json()
        except ValueError as exc:
            raise PromError(f"HTTP {r.status_code}, body is not JSON") from exc
        if r.status_code != 200 or body.get("status") != "success":
            raise PromError(f"HTTP {r.status_code}: {body.get('errorType', '')} {body.get('error', '')}".strip())
        data = body.get("data") or {}
        kind = data.get("resultType")
        result = data.get("result")
        if kind == "vector":
            return [Sample(labels=dict(s.get("metric") or {}), value=parse_value(s["value"][1])) for s in result or []]
        if kind == "scalar":
            return [Sample(labels={}, value=parse_value(result[1]))]
        raise PromError(f"unexpected result type {kind!r}")


def single(samples: list[Sample]) -> float | None:
    """The one value of an aggregated query, or None when it is empty or NaN."""
    if len(samples) != 1:
        return None
    v = samples[0].value
    return None if math.isnan(v) else v
