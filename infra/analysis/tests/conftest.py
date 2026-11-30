from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))

from datetime import UTC

from runs import EVIDENCE, FixtureRun  # noqa: E402

from fyp_analysis.load import Run, load_run  # noqa: E402


def need_evidence(r: FixtureRun) -> None:
    if not (r.dir / "acks.jsonl").is_file():
        pytest.skip(f"docs/evidence is git-ignored and {r.label}'s run folder ({r.dir}) is absent here")


_cache: dict[str, Run] = {}


def load_fixture(r: FixtureRun) -> Run:
    need_evidence(r)
    if r.run_id not in _cache:
        _cache[r.run_id] = load_run(r.dir, ev=EVIDENCE / r.ev, fault_files=r.faults)
    return _cache[r.run_id]


# ---------------------------------------------------------------- synthetic runs
NS = 1_000_000_000
WALL0 = 1_800_000_000 * NS  # 2027-01-15T08:00:00Z
MONO0 = 5_000 * NS  # schedule_start_mono_ns


def iso(wall_ns: int) -> str:
    from datetime import datetime

    s, rem = divmod(wall_ns, NS)
    return datetime.fromtimestamp(s, tz=UTC).strftime("%Y-%m-%dT%H:%M:%S") + f".{rem // 1000:06d}Z"


def wall_at(t_s: float) -> int:
    return WALL0 + int(round(t_s * NS))


def log_ts(t_s: float) -> str:
    from datetime import datetime

    w = wall_at(t_s)
    s, rem = divmod(w, NS)
    return datetime.fromtimestamp(s, tz=UTC).strftime("%Y-%m-%d %H:%M:%S") + f",{rem // 1_000_000:03d}"


class Synth:
    """A synthetic run folder: 20 transfers a second for `length` s, wall = mono
    + a constant, so a near-placed stamp lands exactly on its t_s."""

    def __init__(
        self,
        root: Path,
        run_id: str = "r-synthetic",
        length: float = 300.0,
        rate: int = 20,
        fail: tuple[tuple[float, float], ...] = (),
        gap: tuple[float, float] | None = None,
    ):
        self.dir = root / "runs" / run_id
        self.dir.mkdir(parents=True)
        self.run_id = run_id
        start_mono = MONO0 - 100_000_000
        man = {
            "run_id": run_id,
            "clocks": {
                "start": {"wall_ns": WALL0 - 100_000_000, "mono_ns": start_mono},
                "schedule_start_mono_ns": MONO0,
            },
            "provenance": {"meta": {"patroni_config": {"ttl": 20, "loop_wait": 1}}},
        }
        (self.dir / "manifest.json").write_text(json.dumps(man))
        with open(self.dir / "acks.jsonl", "w") as fh:
            n = int(length * rate)
            for i in range(n):
                t = i / rate
                if gap and gap[0] <= t <= gap[1]:
                    continue
                bad = any(a <= t < b for a, b in fail)
                sent = MONO0 + int(round(t * NS))
                done = sent + 10_000_000
                fh.write(
                    json.dumps(
                        {
                            "run_id": run_id,
                            "seq": i,
                            "op": "transfer",
                            "request_id": f"00000000-0000-4000-8000-{i:012d}",
                            "scheduled_mono_ns": sent,
                            "sent_mono_ns": sent,
                            "done_mono_ns": done,
                            "sent_at": iso(wall_at(t)),
                            "done_at": iso(wall_at(t + 0.01)),
                            "scheduled_at": iso(wall_at(t)),
                            "in_flight": 1,
                            "outcome": "server_error" if bad else "ack",
                            "http_status": 503 if bad else 201,
                            "error_code": "UPSTREAM_UNAVAILABLE" if bad else None,
                        }
                    )
                    + "\n"
                )

    def netchaos(
        self,
        leader: str = "patroni-0",
        event_t_s: float | None = 120.0,
        apply_t_s: float = 119.5,
        duration: int = 120,
        netem_t_s: float | None = None,
    ) -> None:
        lines = [
            f"# netchaos.sh apply 5 {duration}, synthetic",
            f"leader={leader}",
            f"apply_before wall_ns={wall_at(apply_t_s)} mono_ns=1",
            f"apply_after wall_ns={wall_at(apply_t_s + 0.2)} mono_ns=2",
        ]
        if event_t_s is not None:
            # whole seconds, as Chaos Mesh writes it
            lines.append(f"injected_at={iso(wall_at(event_t_s)).split('.')[0]}Z")
        if netem_t_s is not None:
            lines.append(f"netem_seen_wall_ns={wall_at(netem_t_s)}")
        (self.dir / "fault-apply.txt").write_text("\n".join(lines) + "\n")

    def freeze(self, leader: str = "patroni-0", t_s: float = 120.0) -> None:
        kv = {
            "fault_leader": leader,
            "freeze_wall_ns_before": wall_at(t_s),
            "freeze_confirmed_wall_ns": wall_at(t_s + 0.004),
            "kill_wall_ns_before": wall_at(t_s + 30),
            "kill_wall_ns_after": wall_at(t_s + 30.001),
        }
        (self.dir / "issuer.txt").write_text("".join(f"{k}={v}\n" for k, v in kv.items()))

    def patroni(self, history: list[tuple[int, str, float]], locks: list[tuple[str, float]] = ()) -> None:
        p = self.dir / "patroni"
        p.mkdir(exist_ok=True)
        rows = [
            {
                "TL": tl,
                "LSN": 1,
                "Reason": "no recovery target specified",
                "Timestamp": iso(wall_at(t)).replace("Z", "+00:00"),
                "New Leader": nl,
            }
            for tl, nl, t in history
        ]
        (p / "history.json").write_text(json.dumps(rows))
        logs: dict[str, list[str]] = {f"patroni-{i}": [] for i in range(3)}
        for m, t in locks:
            logs[m].append(f"{log_ts(t)} INFO: promoted self to leader by acquiring session lock")
        for m, ls in logs.items():
            (p / f"{m}.log").write_text("\n".join(ls) + ("\n" if ls else ""))


@pytest.fixture
def synth(tmp_path):
    def make(**kw):
        return Synth(tmp_path, **kw)

    return make
