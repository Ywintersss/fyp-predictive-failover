"""The acknowledgement record (D109, brief 3.3) and the run manifest (D110, brief 3.4)."""

import os
import tempfile
from datetime import UTC, datetime
from pathlib import Path
from typing import Annotated, Any, Literal
from uuid import UUID

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, PlainSerializer
from wallet_contract.models.loadgen import RunMode

from loadgen.workload import Op

SCHEMA_VERSION = 1

Outcome = Literal["ack", "rejected", "server_error", "timeout", "conn_error"]
OUTCOMES: tuple[Outcome, ...] = ("ack", "rejected", "server_error", "timeout", "conn_error")
OPS: tuple[Op, ...] = ("transfer", "balance_read")
EndReason = Literal["completed", "stopped", "error"]


def format_utc(value: datetime) -> str:
    """UTC with a Z suffix and microseconds: 2026-11-05T12:00:00.000000Z."""
    return value.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


UtcTimestamp = Annotated[AwareDatetime, PlainSerializer(format_utc, return_type=str)]


def wall_from_ns(wall_ns: int) -> datetime:
    """An aware UTC datetime from time.time_ns(), to the microsecond."""
    seconds, ns = divmod(wall_ns, 1_000_000_000)
    return datetime.fromtimestamp(seconds, UTC).replace(microsecond=ns // 1000)


class AckRecord(BaseModel):
    """One line of acks.jsonl. Field order is the file's column order."""

    model_config = ConfigDict(extra="forbid", frozen=True)

    run_id: str
    seq: int = Field(ge=0)
    op: Op
    request_id: UUID
    scheduled_mono_ns: int
    sent_mono_ns: int | None
    done_mono_ns: int
    scheduled_at: UtcTimestamp
    sent_at: UtcTimestamp | None
    done_at: UtcTimestamp | None
    in_flight: int = Field(ge=1)
    outcome: Outcome
    http_status: int | None
    error_code: str | None


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Target(Strict):
    op: Op
    method: Literal["POST", "GET"]
    url: str


class Workload(Strict):
    rate: int
    seconds: int
    slots: int
    transfer_share: float
    seed: int
    targets: list[Target]
    note: str


TIMEOUT_SEMANTICS = "per phase, not a total deadline"


class TimeoutSettings(Strict):
    """httpx2 applies each value to its own phase; a request can take longer in total."""

    connect: float | None
    read: float | None
    write: float | None
    pool: float | None
    semantics: Literal["per phase, not a total deadline"] = TIMEOUT_SEMANTICS


class ClientSettings(Strict):
    """Read back from the live client and its transport, not from the settings module."""

    timeout: TimeoutSettings
    max_connections: int | None
    max_keepalive_connections: int | None
    keepalive_expiry_s: float | None
    server_keepalive_s: float
    trust_env: bool
    retries: int
    http_library: str


class ContractProvenance(Strict):
    version: str
    commit: str | None
    requested_revision: str | None
    url: str | None


class Provenance(Strict):
    loadgen_version: str
    loadgen_revision: str
    wallet_contract: ContractProvenance
    python: str
    meta: dict[str, Any] | None


class ClockReading(Strict):
    wall: UtcTimestamp
    wall_ns: int
    mono_ns: int


class Clocks(Strict):
    start: ClockReading
    # Slot 0 is due at schedule_start_mono_ns; scheduled_at is derived from it.
    schedule_start_mono_ns: int
    end: ClockReading | None = None


class Manifest(Strict):
    run_id: str
    schema_version: int = SCHEMA_VERSION
    # Placeholders until the experiment runs (D110).
    pair: str | None = None
    arm: str = "none"
    scenario: str
    # 0.3.0 (D368). The default reads a 0.2.0 manifest, which has no mode and
    # was always an evaluation run; schema_version stays 1.
    mode: RunMode = RunMode.EVALUATION
    fault_class: str | None = None
    threshold: str | None = None
    repeat: int | None = None
    workload: Workload
    client: ClientSettings
    provenance: Provenance
    clocks: Clocks
    # End only. A manifest without end_reason means the run died.
    ended_at: UtcTimestamp | None = None
    end_reason: EndReason | None = None
    end_message: str | None = None
    counts: dict[str, dict[str, int]] | None = None
    slots_fired: int | None = None
    max_in_flight: int | None = None
    max_writer_queue_depth: int | None = None
    rows_written: int | None = None


def write_manifest(path: Path, manifest: Manifest) -> None:
    """Write atomically: a temporary file in the same folder, fsync, then os.replace."""
    data = manifest.model_dump_json(indent=2).encode() + b"\n"
    fd, tmp = tempfile.mkstemp(prefix=".manifest-", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise
    dir_fd = os.open(path.parent, os.O_RDONLY)
    try:
        os.fsync(dir_fd)
    finally:
        os.close(dir_fd)
