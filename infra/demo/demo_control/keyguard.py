"""The demo key and its lockout (plan 5.2 rule 1).

The key is read from its file on every keyed request, so a new key works
without a restart, and compared with hmac.compare_digest. After 5 wrong keys
from anyone within 60 s, every keyed request is refused for 60 s, a correct key
included. A missing header never reaches this module (FastAPI answers 422), so
it never counts. Nothing here logs, prints or returns a key.
"""

import hmac
import time
from collections import deque
from collections.abc import Callable
from enum import Enum
from pathlib import Path

WRONG_LIMIT = 5
WINDOW_S = 60.0
LOCKOUT_S = 60.0


class Verdict(Enum):
    OK = "ok"
    BAD = "bad"
    LOCKED = "locked"
    NO_KEY = "no_key"


def read_key(path: Path) -> str | None:
    """The configured key with whitespace stripped, or None if missing, unreadable or empty."""
    try:
        key = path.read_text(encoding="utf-8").strip()
    except (OSError, UnicodeDecodeError):
        return None
    return key or None


class KeyGuard:
    def __init__(self, key_file: Path, clock: Callable[[], float] = time.monotonic) -> None:
        self.key_file = key_file
        self.clock = clock
        self._wrong: deque[float] = deque()
        self._locked_until: float | None = None

    def configured(self) -> bool:
        return read_key(self.key_file) is not None

    def locked(self) -> bool:
        now = self.clock()
        if self._locked_until is not None and now >= self._locked_until:
            self._locked_until = None
            self._wrong.clear()
        return self._locked_until is not None

    def check(self, given: str) -> Verdict:
        if self.locked():
            return Verdict.LOCKED
        key = read_key(self.key_file)
        if key is None:
            # Nothing to guess against: refused, not counted.
            return Verdict.NO_KEY
        if hmac.compare_digest(given.strip().encode("utf-8"), key.encode("utf-8")):
            return Verdict.OK
        now = self.clock()
        self._wrong.append(now)
        while self._wrong and now - self._wrong[0] >= WINDOW_S:
            self._wrong.popleft()
        if len(self._wrong) >= WRONG_LIMIT:
            self._locked_until = now + LOCKOUT_S
        return Verdict.BAD
