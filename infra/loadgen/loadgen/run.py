"""One run's lifecycle (D110, D111, D180).

Each run gets a fresh workload generator, client and writer. Order:
  1. make runs/<run_id>/, read both clocks, write the start manifest;
  2. fire the schedule; each slot draws its operation, builds its request and
     creates one task, so the loop never waits for a reply;
  3. when the schedule ends (completed or stopped), wait for every request to
     finish, bounded by the client's timeouts, close the client, drain the
     writer, and write the final manifest.
"""

import asyncio
import importlib.metadata
import json
import platform
import time
import uuid
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Literal

import httpx2
from wallet_contract.events import REQUEST_ID_HEADER, RUN_ID_HEADER, new_run_id
from wallet_contract.models.loadgen import RunMode
from wallet_contract.models.transactions import TransferCreate
from wallet_contract.seed import seed_account_id

from loadgen import client as http
from loadgen import metrics
from loadgen import settings as s
from loadgen.live import LiveState
from loadgen.records import (
    OPS,
    OUTCOMES,
    AckRecord,
    ClockReading,
    Clocks,
    ContractProvenance,
    EndReason,
    Manifest,
    Provenance,
    Target,
    Workload,
    wall_from_ns,
    write_manifest,
)
from loadgen.schedule import run_schedule
from loadgen.workload import Draw
from loadgen.workload import Workload as Draws
from loadgen.writer import Writer

READ_NOTE = (
    "Balance reads call Q2 on the Query Service, which reads a replica through wallet_ro"
    " and refuses a primary with 503 (D185)."
)
# Per-phase timeouts (connect, write, read, pool) can add up; a request still
# open after this long at the end of a run is cancelled and recorded.
DRAIN_LIMIT_S = 4 * s.CLIENT_TIMEOUT_S + 5


@dataclass(frozen=True)
class RunParams:
    seconds: int
    rate: int
    seed: int
    scenario: Literal["steady", "switchover"]
    meta: dict[str, Any] | None = None
    mode: RunMode = RunMode.EVALUATION

    @property
    def slots(self) -> int:
        return self.rate * self.seconds


def contract_provenance() -> ContractProvenance:
    dist = importlib.metadata.distribution("wallet-contract")
    commit = revision = url = None
    raw = dist.read_text("direct_url.json")
    if raw:
        direct = json.loads(raw)
        url = direct.get("url")
        vcs = direct.get("vcs_info") or {}
        commit = vcs.get("commit_id")
        revision = vcs.get("requested_revision")
    return ContractProvenance(version=dist.version, commit=commit, requested_revision=revision, url=url)


def clock_reading() -> ClockReading:
    mono = time.monotonic_ns()
    wall = time.time_ns()
    return ClockReading(wall=wall_from_ns(wall), wall_ns=wall, mono_ns=mono)


class Run:
    def __init__(
        self,
        params: RunParams,
        cfg: s.Settings,
        make_client: Callable[[], httpx2.AsyncClient] = http.make_client,
    ) -> None:
        self.params = params
        self.cfg = cfg
        self._make_client = make_client
        self.run_id = new_run_id()
        self.dir = cfg.runs_dir / self.run_id
        self.stop_event = asyncio.Event()
        self.started = 0
        self.finished = 0
        self.in_flight = 0
        self.max_in_flight = 0
        self.counts = {op: dict.fromkeys(OUTCOMES, 0) for op in OPS}
        self.end_reason: EndReason | None = None
        self.ends_at_wall_ns: int | None = None
        # Only a demo run keeps the live feed (D372); an evaluation run's path is 0.2.0's.
        self.live: LiveState | None = LiveState() if params.mode == RunMode.DEMO else None
        self._tasks: set[asyncio.Task[None]] = set()

    @property
    def manifest_path(self) -> Path:
        return self.dir / "manifest.json"

    def stop(self) -> None:
        self.stop_event.set()

    async def execute(self) -> EndReason:
        """Run to the end. Always writes a final manifest unless the process dies."""
        self.dir.mkdir(parents=True, exist_ok=False)
        client = self._make_client()
        writer = Writer(self.dir / "acks.jsonl", self.cfg.writer_interval_s)
        writer_task = asyncio.create_task(writer.run(), name=f"writer-{self.run_id}")
        manifest: Manifest | None = None
        message: str | None = None
        reason: EndReason = "error"
        fired = 0
        try:
            start = clock_reading()
            schedule_start = start.mono_ns + s.START_LEAD_NS
            if self.live is not None:
                self.live.s0 = schedule_start
            manifest = self._start_manifest(client, start, schedule_start)
            self.ends_at_wall_ns = start.wall_ns + s.START_LEAD_NS + self.params.seconds * 1_000_000_000
            await asyncio.to_thread(write_manifest, self.manifest_path, manifest)
            draws = Draws(self.params.seed, s.TRANSFER_SHARE)
            wall_offset = start.wall_ns - start.mono_ns

            def fire(seq: int, due_ns: int) -> None:
                self._fire(client, writer, draws.draw(), seq, due_ns, wall_offset)

            fired = await run_schedule(schedule_start, self.params.rate, self.params.slots, fire, self.stop_event)
            reason = "completed" if fired == self.params.slots else "stopped"
        except Exception as exc:  # noqa: BLE001  # recorded in the manifest
            reason, message = "error", f"{type(exc).__name__}: {exc}"
        finally:
            await self._drain()
            await client.aclose()
            writer.close()
            await writer_task
            if manifest is not None:
                end = clock_reading()
                manifest.clocks.end = end
                manifest.ended_at = end.wall
                manifest.end_reason = reason
                manifest.end_message = message
                manifest.counts = self.counts
                manifest.slots_fired = fired
                manifest.max_in_flight = self.max_in_flight
                manifest.max_writer_queue_depth = writer.max_queue_depth
                manifest.rows_written = writer.rows_written
                await asyncio.to_thread(write_manifest, self.manifest_path, manifest)
            self.end_reason = reason
            metrics.RUNS.labels(end_reason=reason).inc()
        return reason

    def _fire(
        self,
        client: httpx2.AsyncClient,
        writer: Writer,
        draw: Draw,
        seq: int,
        due_ns: int,
        wall_offset: int,
    ) -> None:
        if draw.op == "transfer":
            assert draw.to_n is not None and draw.amount is not None
            request_id = uuid.uuid4()  # never from the seeded generator (D117)
            body = {
                "id": str(request_id),
                "from_account_id": str(seed_account_id(draw.from_n)),
                "to_account_id": str(seed_account_id(draw.to_n)),
                "amount": draw.amount,
            }
            TransferCreate.model_validate(body)  # the contract's T1 model; the body is sent as built
            method, url, payload = "POST", self.cfg.transfer_url, body
        else:
            request_id = uuid.uuid4()
            method, payload = "GET", None
            url = self.cfg.read_url.format(account_id=seed_account_id(draw.from_n))
        headers = {RUN_ID_HEADER: self.run_id, REQUEST_ID_HEADER: str(request_id)}
        self.started += 1
        self.in_flight += 1
        in_flight = self.in_flight
        self.max_in_flight = max(self.max_in_flight, in_flight)
        metrics.IN_FLIGHT.set(self.in_flight)
        task = asyncio.create_task(
            self._request(client, writer, draw, seq, due_ns, wall_offset, request_id, method, url, headers, payload, in_flight)
        )
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)

    async def _request(
        self,
        client: httpx2.AsyncClient,
        writer: Writer,
        draw: Draw,
        seq: int,
        due_ns: int,
        wall_offset: int,
        request_id: uuid.UUID,
        method: str,
        url: str,
        headers: dict[str, str],
        payload: Any,
        in_flight: int,
    ) -> None:
        try:
            result = await http.send(client, method, url, headers, payload)
        except asyncio.CancelledError:
            # Only at the end of a run, after DRAIN_LIMIT_S: keep seq contiguous.
            # The service may still commit it, so the outcome is unknown: the
            # D109 "timeout" case (a possible late commit), not a connection error.
            now_mono, now_wall = time.monotonic_ns(), time.time_ns()
            result = http.Result(None, None, now_mono, now_wall, "timeout", None, http.CANCELLED_AT_RUN_END)
            self._record(writer, draw, seq, due_ns, wall_offset, request_id, in_flight, result)
            raise
        self._record(writer, draw, seq, due_ns, wall_offset, request_id, in_flight, result)

    def _record(
        self,
        writer: Writer,
        draw: Draw,
        seq: int,
        due_ns: int,
        wall_offset: int,
        request_id: uuid.UUID,
        in_flight: int,
        r: http.Result,
    ) -> None:
        self.in_flight -= 1
        self.finished += 1
        metrics.IN_FLIGHT.set(self.in_flight)
        self.counts[draw.op][r.outcome] += 1
        if self.live is not None:
            self.live.record(draw.op, r.outcome, r.sent_mono_ns, r.done_mono_ns)
        metrics.REQUESTS.labels(op=draw.op, outcome=r.outcome).inc()
        if r.sent_mono_ns is not None:
            metrics.SCHEDULE_LAG.observe((r.sent_mono_ns - due_ns) / 1e9)
        writer.put(
            AckRecord(
                run_id=self.run_id,
                seq=seq,
                op=draw.op,
                request_id=request_id,
                scheduled_mono_ns=due_ns,
                sent_mono_ns=r.sent_mono_ns,
                done_mono_ns=r.done_mono_ns,
                # Derived from the start reading, so a wall-clock step cannot reorder it.
                scheduled_at=wall_from_ns(due_ns + wall_offset),
                sent_at=wall_from_ns(r.sent_wall_ns) if r.sent_wall_ns is not None else None,
                done_at=wall_from_ns(r.done_wall_ns),
                in_flight=in_flight,
                outcome=r.outcome,
                http_status=r.http_status,
                error_code=r.error_code,
            )
        )

    async def _drain(self) -> None:
        if not self._tasks:
            return
        pending = set(self._tasks)
        _, still = await asyncio.wait(pending, timeout=DRAIN_LIMIT_S)
        for task in still:
            task.cancel()
        if still:
            await asyncio.wait(still)

    def _start_manifest(self, client: httpx2.AsyncClient, start: ClockReading, schedule_start: int) -> Manifest:
        p = self.params
        return Manifest(
            run_id=self.run_id,
            scenario=p.scenario,
            mode=p.mode,
            workload=Workload(
                rate=p.rate,
                seconds=p.seconds,
                slots=p.slots,
                transfer_share=s.TRANSFER_SHARE,
                seed=p.seed,
                targets=[
                    Target(op="transfer", method="POST", url=self.cfg.transfer_url),
                    Target(op="balance_read", method="GET", url=self.cfg.read_url),
                ],
                note=READ_NOTE,
            ),
            client=http.read_back(client),
            provenance=Provenance(
                loadgen_version=importlib.metadata.version("fyp-loadgen"),
                loadgen_revision=self.cfg.revision,
                wallet_contract=contract_provenance(),
                python=platform.python_version(),
                meta=p.meta,
            ),
            clocks=Clocks(start=start, schedule_start_mono_ns=schedule_start),
        )
