"""The evaluation loop (plan Section 4.1; brief 4.2 items 4 and 5).

Every 5 s on the monotonic clock: read both signals (one evaluation time),
skip_stale if either is stale (judged per signal), score, compare with the
threshold, then by mode: none, would_act (log), or the gates and the action
(act). One record per evaluation. A tick that overruns is not queued: the
next one starts on the next 5 s boundary and the overrun is counted.

The action (D263, D271): the latch (armed) or the last-action time (idle) is
set before sending; the request goes to the first streaming replica, never the
leader; it is never retried within a run; the confirm step runs in the
background in every case and writes its own action_result line.
"""

from __future__ import annotations

import asyncio
import logging
import time
from collections import Counter
from collections.abc import Callable
from datetime import UTC, datetime
from typing import Any

from fyp_control_plane import score as sc
from fyp_control_plane.patroni import ClusterView, ConfirmResult, Patroni
from fyp_control_plane.prom import Prometheus
from fyp_control_plane.records import Recorder, blank
from fyp_control_plane.settings import COOLDOWN_S, INTERVAL_S, MODES, RUN_ID_RE, SettingsError, parse_threshold
from fyp_control_plane.signals import Reading, read_all

log = logging.getLogger("fyp_control_plane")

GATES = ("armed", "latched", "cooldown_ok", "cluster_read", "leader_present", "replica_streaming", "no_pending")


class Conflict(Exception):
    """Refused in the current state (409)."""


class Controller:
    def __init__(
        self,
        params: sc.Params,
        prom: Prometheus,
        patroni: Patroni,
        recorder: Recorder,
        *,
        mode: str = "log",
        threshold: float = 1.0,
        wall_ns: Callable[[], int] = time.time_ns,
        mono_ns: Callable[[], int] = time.monotonic_ns,
        mono: Callable[[], float] = time.monotonic,
        utc_now: Callable[[], datetime] = lambda: datetime.now(UTC),
        sleep: Callable[[float], Any] = asyncio.sleep,
    ) -> None:
        if mode not in MODES:
            raise SettingsError(f"mode must be one of {MODES}")
        self.params = params
        self.prom = prom
        self.patroni = patroni
        self.recorder = recorder
        self.mode = mode
        self.threshold = parse_threshold(threshold)
        self.wall_ns, self.mono_ns, self.mono, self.utc_now, self.sleep = wall_ns, mono_ns, mono, utc_now, sleep
        self.run_id: str | None = None
        self.latched = False
        self.last_action_mono: float | None = None
        self.seq = 0
        self.overruns = 0
        self.evaluations: Counter[str] = Counter()
        self.actions: Counter[str] = Counter()
        self.last_eval: dict[str, Any] | None = None
        self.last_action: dict[str, Any] | None = None
        self.confirm_task: asyncio.Task[None] | None = None

    # ------------------------------------------------------------ configuration
    def set_config(self, mode: object, threshold: object) -> None:
        if self.run_id is not None:
            raise Conflict(f"armed for {self.run_id}: mode and threshold are pinned (D264)")
        if mode not in MODES:
            raise SettingsError(f"mode must be one of {list(MODES)} (recommend is not built), got {mode!r}")
        self.threshold = parse_threshold(threshold)
        self.mode = str(mode)

    def arm(self, run_id: object) -> str:
        if self.run_id is not None:
            raise Conflict(f"already armed for {self.run_id}")
        if not isinstance(run_id, str) or not RUN_ID_RE.match(run_id):
            raise SettingsError(f"run_id must match {RUN_ID_RE.pattern}, got {run_id!r}")
        path = self.recorder.arm(run_id)
        self.run_id = run_id
        self.latched = False
        self.seq = 0
        return path

    async def disarm(self) -> dict[str, Any]:
        if self.run_id is None:
            raise Conflict("not armed")
        if self.confirm_task is not None and not self.confirm_task.done():
            await self.confirm_task  # its action_result line belongs to this run
        lines = self.recorder.lines
        path = self.recorder.disarm()
        run_id, self.run_id = self.run_id, None
        self.seq = 0
        return {"run_id": run_id, "path": path, "lines": lines}

    def status(self) -> dict[str, Any]:
        return {
            "params": self.params.to_dict(),
            "mode": self.mode,
            "threshold": self.threshold,
            "armed": self.run_id is not None,
            "run_id": self.run_id,
            "latched": self.latched,
            "overruns": self.overruns,
            "evaluations": dict(self.evaluations),
            "actions": dict(self.actions),
            "last_evaluation": self.last_eval,
            "last_action": self.last_action,
        }

    # ------------------------------------------------------------ records
    def _base(self, decision: str) -> dict[str, Any]:
        self.seq += 1
        r = blank()
        r.update(run_id=self.run_id, seq=self.seq, wall_ns=self.wall_ns(), mono_ns=self.mono_ns(), mode=self.mode,
                 threshold=self.threshold, params_id=self.params.params_id, window_s=self.params.window_s,
                 decision=decision)
        return r

    def _emit(self, rec: dict[str, Any]) -> dict[str, Any]:
        self.recorder.write(rec)
        self.evaluations[rec["decision"]] += 1
        if rec["decision"] != "action_result":
            self.last_eval = rec
        return rec

    # ------------------------------------------------------------ one tick
    async def tick(self) -> dict[str, Any]:
        at = self.wall_ns() / 1e9
        readings: dict[str, Reading] = await read_all(self.prom, at)
        gates: dict[str, bool | None] = dict.fromkeys(GATES)
        gates["armed"] = self.run_id is not None
        gates["latched"] = self.latched if self.run_id is not None else None
        gates["cooldown_ok"] = self._cooldown_ok() if self.run_id is None else None
        stale = any(r.stale for r in readings.values())
        norms: dict[str, float | None] = dict.fromkeys(sc.SIGNALS)
        value: float | None = None
        hit: bool | None = None
        if not stale:
            raw = {n: readings[n].raw for n in sc.SIGNALS}
            norms = dict(sc.norms(raw, self.params))  # type: ignore[arg-type]
            value = sc.score(raw, self.params)  # type: ignore[arg-type]
            hit = sc.crossed(value, self.threshold)
        signals = {n: readings[n].as_record(norms[n]) for n in sc.SIGNALS}

        if stale:
            decision, gate = "skip_stale", None
        elif not hit:
            decision, gate = "none", None
        elif self.mode == "log":
            decision, gate = "would_act", None
        else:
            return await self._act(signals, value, gates)
        rec = self._base(decision)
        rec.update(signals=signals, score=value, crossed=hit, gate=gate, gates=gates)
        return self._emit(rec)

    def _cooldown_ok(self) -> bool:
        return self.last_action_mono is None or self.mono() - self.last_action_mono >= COOLDOWN_S

    async def _act(self, signals: dict[str, Any], value: float | None, gates: dict[str, bool | None]) -> dict[str, Any]:
        def stop(decision: str, gate: str | None, view: ClusterView | None = None) -> dict[str, Any]:
            rec = self._base(decision)
            rec.update(signals=signals, score=value, crossed=True, gate=gate, gates=gates)
            if view is not None:
                rec.update(leader=view.leader, cluster=view.summary())
            return self._emit(rec)

        if self.run_id is not None and self.latched:
            return stop("skip_latched", None)
        if self.run_id is None and not gates["cooldown_ok"]:
            return stop("skip_gate", "cooldown_ok")
        view = await self.patroni.read_cluster()
        gates["cluster_read"] = view is not None
        if view is None:
            return stop("skip_gate", "cluster_read")
        gates["leader_present"] = view.leader is not None
        if view.leader is None:
            return stop("skip_gate", "leader_present", view)
        replicas = view.streaming_replicas
        gates["replica_streaming"] = bool(replicas)
        if not replicas:
            return stop("skip_gate", "replica_streaming", view)
        gates["no_pending"] = view.scheduled is None
        if view.scheduled is not None:
            return stop("skip_gate", "no_pending", view)

        # D271: the latch (or the idle last-action time) before sending.
        if self.run_id is not None:
            self.latched = True
        else:
            self.last_action_mono = self.mono()
        sent_mono = self.mono()
        send = await self.patroni.send_switchover(replicas[0], view.leader, self.utc_now())
        action = send.as_record()
        action["outcome"] = "accepted" if send.accepted else "send_failed"
        if not send.accepted:
            self.actions["send_failed"] += 1
        rec = self._base("act")
        rec.update(signals=signals, score=value, crossed=True, gates=gates, leader=view.leader,
                   cluster=view.summary(), action=action)
        self._emit(rec)
        self.last_action = {"seq": rec["seq"], "run_id": self.run_id, "action": action, "result": None}
        self.confirm_task = asyncio.create_task(self._confirm(rec["seq"], view.leader, sent_mono))
        return rec

    async def _confirm(self, ref_seq: int, old_leader: str, sent_mono: float) -> None:
        try:
            res: ConfirmResult = await self.patroni.confirm(old_leader, sent_mono)
        except Exception as exc:  # the result line is written whatever happens
            log.exception("confirm failed")
            res = ConfirmResult("no_change", None, None, self.wall_ns(), {"error": f"{type(exc).__name__}: {exc}"}, 0)
        self.actions[res.result] += 1
        rec = self._base("action_result")
        rec.update(ref_seq=ref_seq, result=res.result, new_leader=res.new_leader, timeline=res.timeline,
                   cluster_body=res.cluster_body, leader=old_leader,
                   action={"confirm_reads": res.reads, "confirm_wall_ns": res.wall_ns, "cancel": res.cancel})
        self._emit(rec)
        if self.last_action is not None and self.last_action.get("seq") == ref_seq:
            self.last_action["result"] = res.result

    # ------------------------------------------------------------ the loop
    async def run(self, stop: asyncio.Event | None = None) -> None:
        start = self.mono()
        k = 0
        while stop is None or not stop.is_set():
            wait = start + k * INTERVAL_S - self.mono()
            if wait > 0:
                await self.sleep(wait)
            try:
                await self.tick()
            except Exception:
                log.exception("tick failed")
            k += 1
            now = self.mono()
            if now > start + k * INTERVAL_S:
                self.overruns += 1
                k = int((now - start) // INTERVAL_S) + 1
