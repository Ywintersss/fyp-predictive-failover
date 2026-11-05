"""Seeded workload draws (D116, D117).

One `random.Random(seed)` draws, in this fixed order for every slot:
  1. rng.random() < transfer_share decides the operation;
  2. a transfer draws rng.sample(range(1, 1001), 2) for sender and receiver,
     then rng.randint(100, 10000) sen;
     a read draws rng.randint(1, 1000).
The same seed gives the same operations, accounts and amounts. Transfer IDs
are never drawn here: they come from uuid.uuid4() (D117).
"""

import random
from dataclasses import dataclass
from typing import Literal

from wallet_contract.seed import SEED_ACCOUNT_COUNT

Op = Literal["transfer", "balance_read"]

MIN_SEN = 100  # RM 1.00
MAX_SEN = 10_000  # RM 100.00


@dataclass(frozen=True, slots=True)
class Draw:
    op: Op
    # Seed account numbers, 1 to 1000. A read uses only from_n.
    from_n: int
    to_n: int | None = None
    amount: str | None = None


def format_sen(sen: int) -> str:
    """Whole sen as a contract money string: 100 -> "1.00", 10000 -> "100.00"."""
    return f"{sen // 100}.{sen % 100:02d}"


class Workload:
    def __init__(self, seed: int, transfer_share: float) -> None:
        self._rng = random.Random(seed)
        self._share = transfer_share
        self._accounts = range(1, SEED_ACCOUNT_COUNT + 1)

    def draw(self) -> Draw:
        rng = self._rng
        if rng.random() < self._share:
            from_n, to_n = rng.sample(self._accounts, 2)
            sen = rng.randint(MIN_SEN, MAX_SEN)
            return Draw("transfer", from_n, to_n, format_sen(sen))
        return Draw("balance_read", rng.randint(1, SEED_ACCOUNT_COUNT))
