"""The live cache (plan 5.2 rule 4, D372).

While a demo run is between warming_up and reporting, the API reads the Load
Generator's GET /api/loadgen/live once a second, with after_s set to the latest
second it holds, and merges the answer: seconds by t_s (a repeated t_s
replaces the earlier bucket), the newest samples and the totals replaced.
Browsers read this cache, so the Load Generator sees one request a second
however many people watch. A failed read keeps the cache; the next second
tries again.
"""

import logging
from datetime import datetime

import httpx2
from wallet_contract.models.live import LiveFeed, LiveSample, LiveSecond

log = logging.getLogger("demo_control.live")


class LiveCache:
    def __init__(self) -> None:
        self.clear()

    def clear(self) -> None:
        self.run_id: str | None = None
        self.seconds: dict[int, LiveSecond] = {}
        self.samples: list[LiveSample] = []
        self.totals: LiveSecond | None = None
        self.checked_at: datetime | None = None
        self.failures = 0

    @property
    def has_feed(self) -> bool:
        return self.totals is not None and self.run_id is not None and self.checked_at is not None

    @property
    def after_s(self) -> int | None:
        return max(self.seconds) if self.seconds else None

    def merge(self, feed: LiveFeed) -> None:
        if self.run_id is not None and feed.run_id != self.run_id:
            # A new run of the Load Generator: start over rather than mix two runs.
            self.clear()
        self.run_id = feed.run_id
        for sec in feed.seconds:
            self.seconds[sec.t_s] = sec
        self.samples = list(feed.samples)
        self.totals = feed.totals
        self.checked_at = feed.checked_at

    def view(self, after_s: int | None) -> LiveFeed | None:
        if not self.has_feed:
            return None
        secs = [self.seconds[t] for t in sorted(self.seconds) if after_s is None or t > after_s]
        return LiveFeed(
            run_id=self.run_id,  # type: ignore[arg-type]
            mode="demo",
            seconds=secs,
            samples=self.samples,
            totals=self.totals,  # type: ignore[arg-type]
            checked_at=self.checked_at,  # type: ignore[arg-type]
        )

    async def poll_once(self, http: httpx2.AsyncClient, base_url: str, expect_run_id: str | None) -> bool:
        """One read of the Load Generator's feed. True when it was merged."""
        params = {} if self.after_s is None else {"after_s": self.after_s}
        try:
            resp = await http.get(f"{base_url}/api/loadgen/live", params=params, timeout=2.0)
            if resp.status_code != 200:
                raise ValueError(f"HTTP {resp.status_code}")
            feed = LiveFeed.model_validate(resp.json())
        except Exception as exc:
            self.failures += 1
            if self.failures in (1, 10) or self.failures % 60 == 0:
                log.warning("live feed read failed (%d so far): %s: %s", self.failures, type(exc).__name__,
                            str(exc)[:200])
            return False
        if expect_run_id is not None and feed.run_id != expect_run_id:
            self.failures += 1
            log.warning("live feed is for run %s, not %s; ignored", feed.run_id, expect_run_id)
            return False
        self.merge(feed)
        return True
