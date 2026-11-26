"""Metrics for the dashboard (D265; brief 4.2 item 7). A collector reads the
controller's state at scrape time, so a stale value is simply not yielded:
Prometheus shows a gap rather than an old number (brief Section 11 item 7)."""

from __future__ import annotations

from collections.abc import Iterator
from typing import TYPE_CHECKING

from prometheus_client.core import CounterMetricFamily, GaugeMetricFamily
from prometheus_client.registry import Collector

from fyp_control_plane.records import DECISIONS
from fyp_control_plane.settings import MODES

if TYPE_CHECKING:
    from fyp_control_plane.loop import Controller

ACTION_RESULTS = ("send_failed", "switched", "no_change", "cancelled")


class ControlPlaneCollector(Collector):
    def __init__(self, ctl: Controller) -> None:
        self.ctl = ctl

    def collect(self) -> Iterator[GaugeMetricFamily | CounterMetricFamily]:
        c = self.ctl
        last = c.last_eval
        g = GaugeMetricFamily("fyp_cp_score", "Health score of the last evaluation (absent when a signal was stale).")
        if last is not None and last.get("score") is not None:
            g.add_metric([], float(last["score"]))
        yield g
        yield GaugeMetricFamily("fyp_cp_threshold", "Threshold in force.", value=c.threshold)
        sig = GaugeMetricFamily("fyp_cp_signal", "Signal values of the last evaluation; stale ones absent.", labels=["signal", "kind"])
        if last is not None:
            for name, s in (last.get("signals") or {}).items():
                if s.get("stale"):
                    continue
                if s.get("raw") is not None:
                    sig.add_metric([name, "raw"], float(s["raw"]))
                if s.get("norm") is not None:
                    sig.add_metric([name, "norm"], float(s["norm"]))
        yield sig
        mode = GaugeMetricFamily("fyp_cp_mode", "1 for the mode in force.", labels=["mode"])
        for m in MODES:
            mode.add_metric([m], 1.0 if c.mode == m else 0.0)
        yield mode
        yield GaugeMetricFamily("fyp_cp_armed", "1 while a run is armed.", value=1.0 if c.run_id is not None else 0.0)
        ev = CounterMetricFamily("fyp_cp_evaluations", "Evaluation lines by decision.", labels=["decision"])
        for d in DECISIONS:
            ev.add_metric([d], float(c.evaluations.get(d, 0)))
        yield ev
        ac = CounterMetricFamily("fyp_cp_actions", "Switchover requests by result.", labels=["result"])
        for r in ACTION_RESULTS:
            ac.add_metric([r], float(c.actions.get(r, 0)))
        yield ac
        yield CounterMetricFamily("fyp_cp_overruns", "Ticks that ran past the next 5 s boundary.", value=float(c.overruns))
