"""The evaluation log (D265; brief 4.2 item 6). One JSON line per evaluation,
appended to <data>/evals/<run_id>.jsonl while armed, else to
<data>/evals/idle-<UTC date>.jsonl. Each line is flushed; the run's file is
fsynced and closed on disarm. The log stays off the wallet database on
purpose: writing there would load the primary under test.

Every line has every key of FIELDS, null where it does not apply, so a
reader never has to guess whether a key was left out.
"""

from __future__ import annotations

import json
import os
from datetime import UTC, datetime
from typing import IO, Any

SCHEMA = 1
DECISIONS = ("none", "would_act", "act", "recommend", "skip_stale", "skip_gate", "skip_latched", "action_result")
FIELDS = (
    "schema", "run_id", "seq", "wall_ns", "mono_ns", "mode", "threshold", "params_id", "window_s",
    "signals", "score", "crossed", "decision", "gate", "gates", "leader", "cluster", "action",
    "ref_seq", "result", "new_leader", "timeline", "cluster_body",
)


def blank() -> dict[str, Any]:
    d: dict[str, Any] = dict.fromkeys(FIELDS)
    d["schema"] = SCHEMA
    return d


class Recorder:
    def __init__(self, data_dir: str) -> None:
        self.dir = os.path.join(data_dir, "evals")
        os.makedirs(self.dir, exist_ok=True)
        self.run_id: str | None = None
        self._fh: IO[str] | None = None
        self._path: str | None = None
        self.lines = 0

    def path_for(self, wall_ns: int) -> str:
        if self.run_id is not None:
            return os.path.join(self.dir, f"{self.run_id}.jsonl")
        day = datetime.fromtimestamp(wall_ns / 1e9, tz=UTC).strftime("%Y%m%d")
        return os.path.join(self.dir, f"idle-{day}.jsonl")

    def _open(self, path: str) -> IO[str]:
        if self._path != path:
            self._close(sync=False)
            self._fh = open(path, "a", encoding="utf-8")  # noqa: SIM115 - kept open between lines
            self._path = path
        assert self._fh is not None
        return self._fh

    def _close(self, *, sync: bool) -> None:
        if self._fh is not None:
            self._fh.flush()
            if sync:
                os.fsync(self._fh.fileno())
            self._fh.close()
        self._fh = None
        self._path = None

    def arm(self, run_id: str) -> str:
        self._close(sync=True)
        self.run_id = run_id
        self.lines = 0
        path = os.path.join(self.dir, f"{run_id}.jsonl")
        self._open(path)
        return path

    def disarm(self) -> str | None:
        path = self._path if self.run_id is not None else None
        self._close(sync=True)
        self.run_id = None
        return path

    def write(self, rec: dict[str, Any]) -> None:
        missing = [k for k in FIELDS if k not in rec]
        extra = [k for k in rec if k not in FIELDS]
        if missing or extra:
            raise ValueError(f"record keys: missing {missing}, extra {extra}")
        if rec["decision"] not in DECISIONS:
            raise ValueError(f"unknown decision {rec['decision']!r}")
        fh = self._open(self.path_for(rec["wall_ns"]))
        fh.write(json.dumps(rec, sort_keys=True, allow_nan=False) + "\n")
        fh.flush()
        if self.run_id is not None:
            self.lines += 1

    def close(self) -> None:
        self._close(sync=True)
