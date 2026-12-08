"""The live feed of a demo run (plan v1.3 Section 7 item 2, D372).

A demo run keeps two small structures beside its cumulative counts:
  - per-second buckets: whole second of the request's done time since load
    start -> [transfers ok, transfers failed, reads ok, reads failed];
  - the 20 latest finished requests, a deque(maxlen=20).
Load start is the manifest's clocks.schedule_start_mono_ns (slot 0 due), the
origin of t_s in the analysis package (fyp_analysis/load.py, Run.t_of_mono),
and done_mono_ns is time.monotonic_ns(), the same clock. "ok" is outcome ack;
"failed" is any other outcome, CancelledAtRunEnd included (the summary's
window count, which follows the analysis, leaves that one out).

Cost on the request path: record() is one dict lookup and list increment and
one deque append. Everything runs on the one asyncio event loop, so there is
no lock: feed() is synchronous, never awaits, and so reads a consistent state
while no request callback can run. An evaluation run has no LiveState at all
(Run.live is None).
"""

from collections import deque
from datetime import UTC, datetime
from typing import NamedTuple

from wallet_contract.models.live import LiveFeed, LiveSample, LiveSecond

NS = 1_000_000_000
RECENT = 20
# Index in a bucket: transfers ok, transfers failed, reads ok, reads failed.
_SLOT = {
    ("transfer", True): 0,
    ("transfer", False): 1,
    ("balance_read", True): 2,
    ("balance_read", False): 3,
}


class _Recent(NamedTuple):
    op: str
    outcome: str
    sent_mono_ns: int | None
    done_mono_ns: int


class LiveState:
    def __init__(self) -> None:
        self.s0: int | None = None  # schedule_start_mono_ns, set before the first slot fires
        self.buckets: dict[int, list[int]] = {}
        self.recent: deque[_Recent] = deque(maxlen=RECENT)

    def record(self, op: str, outcome: str, sent_mono_ns: int | None, done_mono_ns: int) -> None:
        """On the request path: one bucket increment and one append."""
        assert self.s0 is not None
        sec = (done_mono_ns - self.s0) // NS
        b = self.buckets.get(sec)
        if b is None:
            b = self.buckets[sec] = [0, 0, 0, 0]
        b[_SLOT[op, outcome == "ack"]] += 1
        self.recent.append(_Recent(op, outcome, sent_mono_ns, done_mono_ns))

    def feed(self, run_id: str, after_s: int | None, now_mono_ns: int) -> LiveFeed:
        """Closed seconds only: t_s strictly before the current whole second.
        A closed second in which nothing finished is reported with zeros."""
        seconds: list[LiveSecond] = []
        totals = [0, 0, 0, 0]
        latest = -1
        samples: list[LiveSample] = []
        if self.s0 is not None:
            current = (now_mono_ns - self.s0) // NS
            latest = current - 1 if current > 0 else -1
            first = 0 if after_s is None else max(0, after_s + 1)
            for sec in range(latest + 1):
                b = self.buckets.get(sec)
                if b is None:
                    b = [0, 0, 0, 0]
                else:
                    for i in range(4):
                        totals[i] += b[i]
                if sec >= first:
                    seconds.append(_second(sec, b))
            for r in reversed(self.recent):  # newest first
                samples.append(
                    LiveSample(
                        t_s=(r.done_mono_ns - self.s0) / NS,
                        op=r.op,  # type: ignore[arg-type]
                        outcome=r.outcome,  # type: ignore[arg-type]
                        latency_ms=None if r.sent_mono_ns is None else (r.done_mono_ns - r.sent_mono_ns) / 1e6,
                    )
                )
        return LiveFeed(
            run_id=run_id,
            mode="demo",
            seconds=seconds,
            samples=samples,
            totals=_second(latest, totals),
            checked_at=datetime.now(UTC),
        )


def _second(t_s: int, b: list[int]) -> LiveSecond:
    return LiveSecond(t_s=t_s, transfers_ok=b[0], transfers_failed=b[1], reads_ok=b[2], reads_failed=b[3])
