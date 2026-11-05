"""Open-loop schedule (brief Section 6, mistakes 2 and 3).

Slot `seq` is due at start_mono_ns + seq * 1_000_000_000 // rate, computed
from the start every time in integer nanoseconds, so it never drifts. The
loop sleeps until a slot is due, hands it to `fire` (which must only create
a task and return), and moves on. A late loop fires at once: no slot is ever
skipped, batched or made to wait for a reply.
"""

import asyncio
import time
from collections.abc import Callable

NS_PER_S = 1_000_000_000


def slot_offset_ns(seq: int, rate: int) -> int:
    return seq * NS_PER_S // rate


def slot_due_ns(start_mono_ns: int, seq: int, rate: int) -> int:
    return start_mono_ns + slot_offset_ns(seq, rate)


async def run_schedule(
    start_mono_ns: int,
    rate: int,
    slots: int,
    fire: Callable[[int, int], None],
    stop: asyncio.Event,
) -> int:
    """Fire slots 0 .. slots-1 on time. Returns how many slots were fired.

    `fire(seq, due_ns)` is called synchronously. The loop ends early when
    `stop` is set; a stopped run fires no further slots.
    """
    fired = 0
    for seq in range(slots):
        due = slot_due_ns(start_mono_ns, seq, rate)
        slept = False
        while (wait_ns := due - time.monotonic_ns()) > 0:
            if stop.is_set():
                return fired
            await asyncio.sleep(wait_ns / NS_PER_S)
            slept = True
        if stop.is_set():
            return fired
        fire(seq, due)
        fired += 1
        if not slept:
            # Late: let the tasks already created run before the next slot,
            # without waiting for any of them to finish.
            await asyncio.sleep(0)
    return fired
