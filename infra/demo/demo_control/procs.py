"""Short read-only commands (the recovery checks, kind's kubeconfig).

Each runs in its own process group. On timeout the group gets SIGTERM, never
SIGKILL: these are read-only checks, and the API never sends SIGKILL itself.
"""

import asyncio
import contextlib
import os
import signal
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Result:
    rc: int | None  # None: timed out or could not start
    out: str
    err: str

    def last_line(self) -> str:
        for text in (self.out, self.err):
            lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
            if lines:
                return lines[-1][:300]
        return ""


async def run(argv: list[str], env: dict[str, str], cwd: Path | None = None, timeout: float = 120.0) -> Result:
    try:
        proc = await asyncio.create_subprocess_exec(
            *argv,
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=env,
            cwd=str(cwd) if cwd else None,
            start_new_session=True,
        )
    except OSError as exc:
        return Result(None, "", f"could not start {Path(argv[0]).name}: {exc.strerror or exc}")
    try:
        out, err = await asyncio.wait_for(proc.communicate(), timeout)
    except TimeoutError:
        with contextlib.suppress(ProcessLookupError):
            os.killpg(proc.pid, signal.SIGTERM)
        with contextlib.suppress(Exception):
            await asyncio.wait_for(proc.communicate(), 10)
        return Result(None, "", f"{Path(argv[0]).name} timed out after {timeout:.0f} s")
    return Result(proc.returncode, out.decode("utf-8", "replace"), err.decode("utf-8", "replace"))
