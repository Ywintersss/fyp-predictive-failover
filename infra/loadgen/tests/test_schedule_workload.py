import asyncio
import re
import time
from decimal import Decimal

from wallet_contract.money import MONEY_IN_PATTERN

from loadgen.schedule import NS_PER_S, run_schedule, slot_due_ns, slot_offset_ns
from loadgen.workload import Workload, format_sen

SLOTS = 30_000


def test_schedule_integer_arithmetic_over_30000_slots() -> None:
    start = 123_456_789_012
    for rate in (50, 3, 7, 1000):
        prev = None
        for seq in range(SLOTS):
            due = slot_due_ns(start, seq, rate)
            assert isinstance(due, int)
            assert due == start + seq * NS_PER_S // rate
            if prev is not None:
                # Spacing is floor or ceil of the period, never drifting.
                assert NS_PER_S // rate <= due - prev <= NS_PER_S // rate + 1
            prev = due
        # Whole seconds land exactly, so there is no accumulated drift.
        for k in range(0, SLOTS // rate + 1):
            if k * rate < SLOTS:
                assert slot_offset_ns(k * rate, rate) == k * NS_PER_S
    assert slot_offset_ns(SLOTS - 1, 50) == 29_999 * 20_000_000


def test_schedule_fires_every_slot_once_in_order_and_never_early() -> None:
    fired: list[tuple[int, int, int]] = []

    async def go() -> int:
        start = time.monotonic_ns() + 10_000_000
        return await run_schedule(start, 200, 100, lambda seq, due: fired.append((seq, due, time.monotonic_ns())), asyncio.Event())

    assert asyncio.run(go()) == 100
    assert [f[0] for f in fired] == list(range(100))
    assert all(now >= due for _, due, now in fired)


def test_late_schedule_sends_at_once_without_skipping() -> None:
    fired: list[int] = []

    async def go() -> int:
        start = time.monotonic_ns() - 5 * NS_PER_S  # 5 s late: every slot is overdue
        return await run_schedule(start, 50, 100, lambda seq, due: fired.append(seq), asyncio.Event())

    t0 = time.monotonic()
    assert asyncio.run(go()) == 100
    assert fired == list(range(100))
    assert time.monotonic() - t0 < 1.0


def test_stop_ends_schedule_early() -> None:
    async def go() -> int:
        stop = asyncio.Event()
        asyncio.get_running_loop().call_later(0.2, stop.set)
        return await run_schedule(time.monotonic_ns(), 50, 500, lambda seq, due: None, stop)

    fired = asyncio.run(go())
    assert 5 <= fired <= 20


def draws(seed: int, n: int = 5000) -> list[tuple]:
    w = Workload(seed, 0.7)
    return [(d.op, d.from_n, d.to_n, d.amount) for d in (w.draw() for _ in range(n))]


def test_same_seed_same_sequence_different_seed_different() -> None:
    assert draws(20261105) == draws(20261105)
    assert draws(20261105) != draws(20261106)


def test_amounts_accounts_and_share() -> None:
    pattern = re.compile(MONEY_IN_PATTERN)
    w = Workload(7, 0.7)
    seq = [w.draw() for _ in range(SLOTS)]
    transfers = [d for d in seq if d.op == "transfer"]
    reads = [d for d in seq if d.op == "balance_read"]
    assert abs(len(transfers) / SLOTS - 0.7) < 0.01
    for d in transfers:
        assert d.amount is not None and pattern.fullmatch(d.amount)
        assert Decimal("1.00") <= Decimal(d.amount) <= Decimal("100.00")
        assert d.from_n != d.to_n
        assert 1 <= d.from_n <= 1000 and d.to_n is not None and 1 <= d.to_n <= 1000
    for d in reads:
        assert 1 <= d.from_n <= 1000 and d.to_n is None and d.amount is None
    assert format_sen(100) == "1.00" and format_sen(10000) == "100.00" and format_sen(105) == "1.05"
