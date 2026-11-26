"""Patroni's REST interface (D259, D263, D271): /cluster reads, the scheduled
switchover and its cancel. The control plane never promotes a node itself
(D58); its only writes are POST /switchover with scheduled_at and DELETE
/switchover for its own pending request.

Why scheduled_at (context pass D.5): without it the call blocks until the
switchover is done and the key it writes can act after a hung leader thaws,
after the caller gave up. With it Patroni answers 202 at once, the pending
request shows in /cluster, DELETE /switchover cancels it, and a leader hung
past at + 1.5 * loop_wait drops it as stale.
"""

from __future__ import annotations

import asyncio
import json
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from typing import Any

import httpx2

from fyp_control_plane.settings import (
    CLUSTER_BUDGET_S,
    CLUSTER_MEMBER_S,
    CONFIRM_POLL_S,
    CONFIRM_WINDOW_S,
    SCHEDULE_AHEAD_S,
    SEND_TIMEOUT_S,
)


@dataclass(frozen=True)
class ClusterView:
    body: dict[str, Any]
    member: str  # the member that answered

    @property
    def members(self) -> list[dict[str, Any]]:
        return [m for m in self.body.get("members") or [] if isinstance(m, dict)]

    @property
    def leader(self) -> str | None:
        names = [m.get("name") for m in self.members if m.get("role") == "leader"]
        return names[0] if len(names) == 1 else None

    @property
    def timeline(self) -> int | None:
        for m in self.members:
            if m.get("role") == "leader":
                tl = m.get("timeline")
                return tl if isinstance(tl, int) else None
        return None

    @property
    def streaming_replicas(self) -> list[str]:
        """Replicas with state streaming, in /cluster's member order."""
        return [m["name"] for m in self.members if m.get("role") != "leader" and m.get("state") == "streaming" and m.get("name")]

    @property
    def scheduled(self) -> dict[str, Any] | None:
        s = self.body.get("scheduled_switchover")
        return s if isinstance(s, dict) else None

    def summary(self) -> dict[str, Any]:
        """For the act line (brief 4.2 item 6): leader, timeline, each replica's name, state, lag, replay_lag."""
        return {
            "member": self.member,
            "leader": self.leader,
            "timeline": self.timeline,
            "replicas": [
                {"name": m.get("name"), "state": m.get("state"), "lag": m.get("lag"), "replay_lag": m.get("replay_lag")}
                for m in self.members if m.get("role") != "leader"
            ],
            "scheduled_switchover": self.scheduled,
        }


@dataclass
class SendResult:
    member: str
    body: dict[str, str]
    http_status: int | None
    body_text: str | None
    timed_out: bool
    error: str | None
    wall_ns_before: int
    wall_ns_after: int
    mono_ns_before: int
    mono_ns_after: int

    @property
    def accepted(self) -> bool:
        return self.http_status == 202

    def as_record(self) -> dict[str, Any]:
        return {
            "member": self.member,
            "body": self.body,
            "http_status": self.http_status,
            "body_text": self.body_text,
            "timed_out": self.timed_out,
            "error": self.error,
            "wall_ns_before": self.wall_ns_before,
            "wall_ns_after": self.wall_ns_after,
            "mono_ns_before": self.mono_ns_before,
            "mono_ns_after": self.mono_ns_after,
        }


@dataclass
class ConfirmResult:
    result: str  # switched, no_change, cancelled
    new_leader: str | None
    timeline: int | None
    wall_ns: int
    cluster_body: dict[str, Any] | None
    reads: int
    cancel: dict[str, Any] | None = field(default=None)


def scheduled_at(now: datetime, ahead_s: float = SCHEDULE_AHEAD_S) -> str:
    """UTC now + 2 s, ISO 8601 with +00:00 (D271), millisecond precision."""
    if now.tzinfo is None:
        raise ValueError("now must be timezone-aware")
    return (now.astimezone(UTC) + timedelta(seconds=ahead_s)).isoformat(timespec="milliseconds")


class Patroni:
    def __init__(
        self,
        members: Sequence[str],
        url_of: Callable[[str], str],
        client: httpx2.AsyncClient,
        *,
        mono: Callable[[], float] = time.monotonic,
        wall_ns: Callable[[], int] = time.time_ns,
        mono_ns: Callable[[], int] = time.monotonic_ns,
        sleep: Callable[[float], Any] = asyncio.sleep,
    ) -> None:
        self.members = list(members)
        self.url_of = url_of
        self.client = client
        self.mono = mono
        self.wall_ns = wall_ns
        self.mono_ns = mono_ns
        self.sleep = sleep

    async def read_cluster(self, budget_s: float = CLUSTER_BUDGET_S) -> ClusterView | None:
        """GET /cluster from the members in order, each for min(1 s, time
        left), within a total budget of 2 s (brief correction 9). None when
        the budget is spent without an answer."""
        deadline = self.mono() + budget_s
        for m in self.members:
            left = deadline - self.mono()
            if left <= 0:
                break
            try:
                r = await self.client.get(f"{self.url_of(m)}/cluster", timeout=min(CLUSTER_MEMBER_S, left))
                if r.status_code == 200:
                    body = r.json()
                    if isinstance(body, dict):
                        return ClusterView(body=body, member=m)
            except (httpx2.HTTPError, ValueError):
                continue
        return None

    async def send_switchover(self, member: str, leader: str, now: datetime) -> SendResult:
        body = {"leader": leader, "scheduled_at": scheduled_at(now)}
        w0, m0 = self.wall_ns(), self.mono_ns()
        status = text = err = None
        timed_out = False
        try:
            r = await self.client.post(f"{self.url_of(member)}/switchover", content=json.dumps(body),
                                       headers={"Content-Type": "application/json"}, timeout=SEND_TIMEOUT_S)
            status, text = r.status_code, r.text
        except httpx2.TimeoutException as exc:
            timed_out, err = True, f"{type(exc).__name__}: {exc}"
        except httpx2.HTTPError as exc:
            err = f"{type(exc).__name__}: {exc}"
        return SendResult(member=member, body=body, http_status=status, body_text=text, timed_out=timed_out,
                          error=err, wall_ns_before=w0, wall_ns_after=self.wall_ns(), mono_ns_before=m0,
                          mono_ns_after=self.mono_ns())

    async def cancel(self) -> dict[str, Any]:
        """DELETE /switchover to the first member that answers."""
        last = "no member"
        for m in self.members:
            try:
                r = await self.client.delete(f"{self.url_of(m)}/switchover", timeout=CLUSTER_MEMBER_S * 2)
                return {"member": m, "http_status": r.status_code, "body_text": r.text}
            except httpx2.HTTPError as exc:
                last = f"{m}: {type(exc).__name__}: {exc}"
        return {"member": None, "http_status": None, "body_text": None, "error": last}

    async def confirm(self, old_leader: str, sent_mono: float) -> ConfirmResult:
        """/cluster every 1 s for up to 15 s after sending (D271). switched
        when the leader changes; at 15 s, a scheduled_switchover still present
        is cancelled; otherwise no_change. Runs whatever the send gave, so a
        timed-out send's outcome is still read (brief 4.2 item 5.5)."""
        reads = 0
        last: ClusterView | None = None
        while True:
            await self.sleep(CONFIRM_POLL_S)
            view = await self.read_cluster()
            reads += 1
            if view is not None:
                last = view
                if view.leader is not None and view.leader != old_leader:
                    return ConfirmResult("switched", view.leader, view.timeline, self.wall_ns(), view.body, reads)
            if self.mono() - sent_mono >= CONFIRM_WINDOW_S:
                break
        if last is not None and last.scheduled is not None:
            cancel = await self.cancel()
            return ConfirmResult("cancelled", None, last.timeline, self.wall_ns(), last.body, reads, cancel)
        return ConfirmResult("no_change", last.leader if last else None, last.timeline if last else None,
                             self.wall_ns(), last.body if last else None, reads)
