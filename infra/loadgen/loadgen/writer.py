"""The acks.jsonl writer (D111, brief Section 6, mistake 7).

The scheduler and the request tasks only put records on an asyncio.Queue.
This task wakes about once a second, drains the queue, and writes the batch
in a thread with flush and fsync, so a slow disk never delays a send.
"""

import asyncio
import os
from pathlib import Path
from typing import BinaryIO

from loadgen import metrics
from loadgen.records import AckRecord


class Writer:
    def __init__(self, path: Path, interval_s: float) -> None:
        self._path = path
        self._interval_s = interval_s
        self._queue: asyncio.Queue[AckRecord] = asyncio.Queue()
        self._file: BinaryIO | None = None
        self._closing = asyncio.Event()
        self.rows_written = 0
        self.max_queue_depth = 0

    def put(self, record: AckRecord) -> None:
        self._queue.put_nowait(record)
        depth = self._queue.qsize()
        self.max_queue_depth = max(self.max_queue_depth, depth)
        metrics.WRITER_QUEUE_DEPTH.set(depth)

    async def run(self) -> None:
        """Write until close() is called, then write whatever is left."""
        self._file = await asyncio.to_thread(open, self._path, "ab")
        try:
            while not self._closing.is_set():
                try:
                    await asyncio.wait_for(self._closing.wait(), timeout=self._interval_s)
                except TimeoutError:
                    pass
                await self._flush()
            await self._flush()
        finally:
            await asyncio.to_thread(self._file.close)
            metrics.WRITER_QUEUE_DEPTH.set(0)

    def close(self) -> None:
        self._closing.set()

    async def _flush(self) -> None:
        batch: list[AckRecord] = []
        while True:
            try:
                batch.append(self._queue.get_nowait())
            except asyncio.QueueEmpty:
                break
        metrics.WRITER_QUEUE_DEPTH.set(self._queue.qsize())
        if batch:
            await asyncio.to_thread(self._write, batch)
            self.rows_written += len(batch)

    def _write(self, batch: list[AckRecord]) -> None:
        assert self._file is not None
        data = b"".join(r.model_dump_json().encode() + b"\n" for r in batch)
        self._file.write(data)
        self._file.flush()
        os.fsync(self._file.fileno())
