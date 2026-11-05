#!/usr/bin/env python3
"""Watches the wall clock against the monotonic clock (D178).

Every 0.25 s it reads time.time_ns() and time.monotonic_ns() together. When
wall minus monotonic changes by more than 50 ms between two readings, the wall
clock has stepped: it prints the step's size and direction. At the end it
prints one summary line. The intervals are timed on the monotonic clock; the
wall clock only labels the lines.

Committed from the P4-S4 Phase C evidence script. Standard library only.

Usage (run with python3 -I, from anywhere):
  python3 -I infra/scripts/clockwatch.py SECONDS [OUTPUT]
Lines go to stdout and, if OUTPUT is given, are also appended to that file.
"""

import sys
import time
from datetime import UTC, datetime

THRESHOLD_NS = 50_000_000
INTERVAL_S = 0.25


def wall_label(wall_ns: int) -> str:
    return datetime.fromtimestamp(wall_ns / 1e9, UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ")[:-4] + "Z"


def main(argv: list[str]) -> int:
    if not 2 <= len(argv) <= 3:
        print("usage: clockwatch.py SECONDS [OUTPUT]", file=sys.stderr)
        return 2
    try:
        seconds = float(argv[1])
    except ValueError:
        seconds = -1
    if seconds <= 0:
        print("SECONDS must be a positive number", file=sys.stderr)
        return 2
    out = open(argv[2], "a", encoding="utf-8") if len(argv) == 3 else None  # noqa: SIM115

    def emit(line: str) -> None:
        print(line, flush=True)
        if out is not None:
            out.write(line + "\n")
            out.flush()

    mono0 = time.monotonic_ns()
    wall0 = time.time_ns()
    end = mono0 + int(seconds * 1e9)
    start_off = prev = wall0 - mono0
    steps = forward = backward = 0
    largest = 0
    emit(f"clockwatch start {wall_label(wall0)}, watching {seconds:g} s, threshold {THRESHOLD_NS / 1e6:g} ms, "
         f"interval {INTERVAL_S:g} s")
    while (now := time.monotonic_ns()) < end:
        time.sleep(min(INTERVAL_S, (end - now) / 1e9))
        mono = time.monotonic_ns()
        wall = time.time_ns()
        off = wall - mono
        step = off - prev
        if abs(step) > THRESHOLD_NS:
            steps += 1
            direction = "forward" if step > 0 else "backward"
            if step > 0:
                forward += 1
            else:
                backward += 1
            if abs(step) > abs(largest):
                largest = step
            emit(f"{wall_label(wall)}  t+{(mono - mono0) / 1e9:8.3f} s  wall clock stepped {direction} "
                 f"{step / 1e9:+.3f} s (wall - monotonic now {(off - start_off) / 1e9:+.3f} s from start)")
        prev = off
    emit(f"summary: steps {steps} (forward {forward}, backward {backward}), largest {largest / 1e9:+.3f} s, "
         f"total wall-minus-monotonic change {(prev - start_off) / 1e9:+.3f} s over {seconds:g} s")
    if out is not None:
        out.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
