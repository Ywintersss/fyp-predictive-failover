import asyncio
import dataclasses
import json
import os
import uuid
from pathlib import Path

import httpx2
import pytest
from pydantic import ValidationError

from loadgen import records
from loadgen.records import AckRecord, Manifest
from loadgen.report import compute, render
from loadgen.run import Run, RunParams
from loadgen.server import create_app
from loadgen.settings import Settings
from tests.stub import Stub


def cfg(tmp_path: Path, stub: Stub) -> Settings:
    return Settings(
        transfer_url=stub.url("/api/transfers"),
        read_url=stub.url("/api/accounts/{account_id}"),
        runs_dir=tmp_path,
        revision="test",
        writer_interval_s=0.2,
    )


def read_rows(run_dir: Path) -> list[AckRecord]:
    return [AckRecord.model_validate_json(line) for line in (run_dir / "acks.jsonl").read_bytes().splitlines()]


def test_full_run_writes_every_row_and_a_final_manifest(tmp_path: Path) -> None:
    async def go() -> Run:
        async with Stub(delay_s=0.01) as stub:
            run = Run(RunParams(seconds=2, rate=50, seed=1, scenario="steady", meta={"k": "v"}), cfg(tmp_path, stub))
            assert await run.execute() == "completed"
            # Headers: X-Run-Id on every request; X-Request-Id is the transfer's id.
            assert all(h["x-run-id"] == run.run_id for _, _, h in stub.requests)
            return run

    run = asyncio.run(go())
    rows = read_rows(run.dir)
    m = Manifest.model_validate_json((run.dir / "manifest.json").read_bytes())
    assert sorted(r.seq for r in rows) == list(range(100))
    assert m.end_reason == "completed" and m.rows_written == 100 and m.slots_fired == 100
    assert m.provenance.meta == {"k": "v"} and m.provenance.loadgen_revision == "test"
    assert m.client.max_connections == 500 and m.client.retries == 0
    on_disk = json.loads((run.dir / "manifest.json").read_bytes())["client"]["timeout"]
    assert on_disk == {"connect": 10.0, "read": 10.0, "write": 10.0, "pool": 10.0,
                       "semantics": "per phase, not a total deadline"}
    assert all(r.outcome == "ack" and r.sent_mono_ns is not None for r in rows)
    assert all(r.scheduled_mono_ns == m.clocks.schedule_start_mono_ns + r.seq * 1_000_000_000 // 50 for r in rows)
    report = compute(run.dir)
    assert report["seq_contiguous"] and report["rows_match_manifest"] and not report["validation_errors"]
    assert abs(report["send_rate_per_s"] - 50.0) < 1.0


def test_stopped_run_loses_no_rows(tmp_path: Path) -> None:
    async def go() -> Run:
        async with Stub(delay_s=0.3) as stub:
            run = Run(RunParams(seconds=30, rate=50, seed=2, scenario="steady"), cfg(tmp_path, stub))
            task = asyncio.create_task(run.execute())
            await asyncio.sleep(1.0)
            run.stop()  # mid-run, with about 15 requests still waiting for replies
            assert await task == "stopped"
            return run

    run = asyncio.run(go())
    rows = read_rows(run.dir)
    m = Manifest.model_validate_json((run.dir / "manifest.json").read_bytes())
    assert m.end_reason == "stopped"
    assert m.slots_fired is not None and 30 <= m.slots_fired <= 70
    assert sorted(r.seq for r in rows) == list(range(m.slots_fired))
    assert m.rows_written == len(rows) == m.slots_fired
    assert sum(sum(c.values()) for c in (m.counts or {}).values()) == len(rows)
    assert m.max_in_flight is not None and m.max_in_flight >= 10


def test_transfer_ids_are_fresh_uuid4_and_bodies_follow_the_contract(tmp_path: Path) -> None:
    bodies: list[dict] = []

    def handler(request: httpx2.Request) -> httpx2.Response:
        if request.method == "POST":
            body = json.loads(request.content)
            assert set(body) == {"id", "from_account_id", "to_account_id", "amount"}
            assert request.headers["x-request-id"] == body["id"]
            bodies.append(body)
            return httpx2.Response(201, json={})
        return httpx2.Response(200, json={})

    def make() -> httpx2.AsyncClient:
        return httpx2.AsyncClient(transport=httpx2.MockTransport(handler), trust_env=False)

    async def go(seed: int) -> None:
        settings = Settings(runs_dir=tmp_path, writer_interval_s=0.2)
        await Run(RunParams(seconds=1, rate=40, seed=seed, scenario="steady"), settings, make).execute()

    asyncio.run(go(5))
    asyncio.run(go(5))
    ids = [b["id"] for b in bodies]
    assert len(ids) == len(set(ids))  # same seed twice, never the same transfer id
    assert all(uuid.UUID(i).version == 4 for i in ids)
    assert bodies[0]["from_account_id"] != bodies[0]["to_account_id"]


def test_ack_record_rejects_unknown_field() -> None:
    good = {
        "run_id": "r-20261105T120000Z-abcd", "seq": 0, "op": "transfer", "request_id": str(uuid.uuid4()),
        "scheduled_mono_ns": 1, "sent_mono_ns": 2, "done_mono_ns": 3,
        "scheduled_at": "2026-11-05T12:00:00.000000Z", "sent_at": "2026-11-05T12:00:00.000001Z",
        "done_at": "2026-11-05T12:00:00.000002Z", "in_flight": 1, "outcome": "ack", "http_status": 201,
        "error_code": None,
    }
    record = AckRecord.model_validate(good)
    line = json.loads(record.model_dump_json())
    assert list(line) == list(good)  # field order is the brief's order
    assert line["scheduled_at"] == "2026-11-05T12:00:00.000000Z"
    with pytest.raises(ValidationError):
        AckRecord.model_validate({**good, "latency_ms": 3})


def manifest(run_id: str = "r-20261105T120000Z-abcd") -> Manifest:
    reading = {"wall": "2026-11-05T12:00:00.000000Z", "wall_ns": 1, "mono_ns": 2}
    return Manifest.model_validate({
        "run_id": run_id, "scenario": "steady",
        "workload": {"rate": 50, "seconds": 1, "slots": 50, "transfer_share": 0.7, "seed": 1,
                     "targets": [], "note": "n"},
        "client": {"timeout": {"connect": 10.0, "read": 10.0, "write": 10.0, "pool": 10.0,
                               "semantics": "per phase, not a total deadline"}, "max_connections": 500, "max_keepalive_connections": 100,
                   "keepalive_expiry_s": 2.0, "server_keepalive_s": 5.0, "trust_env": False, "retries": 0,
                   "http_library": "x"},
        "provenance": {"loadgen_version": "0.1.0", "loadgen_revision": "t", "python": "3.13",
                       "wallet_contract": {"version": "0.4.0", "commit": None, "requested_revision": None,
                                           "url": None}, "meta": None},
        "clocks": {"start": reading, "schedule_start_mono_ns": 2},
    })


def test_manifest_replace_is_atomic(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    path = tmp_path / "manifest.json"
    records.write_manifest(path, manifest("r-20261105T120000Z-0001"))
    before = path.read_bytes()

    def broken_replace(src, dst) -> None:
        raise OSError("disk gone")

    monkeypatch.setattr(os, "replace", broken_replace)
    with pytest.raises(OSError):
        records.write_manifest(path, manifest("r-20261105T120000Z-0002"))
    assert path.read_bytes() == before  # the old manifest is whole
    assert [p.name for p in tmp_path.iterdir()] == ["manifest.json"]  # no temporary file left
    monkeypatch.undo()
    records.write_manifest(path, manifest("r-20261105T120000Z-0003"))
    assert Manifest.model_validate_json(path.read_bytes()).run_id == "r-20261105T120000Z-0003"


def test_run_routes_answer_only_localhost(tmp_path: Path) -> None:
    app = create_app(Settings(runs_dir=tmp_path))

    async def go(host: str) -> tuple[int, int, int, int]:
        transport = httpx2.ASGITransport(app=app, client=(host, 1234))
        async with httpx2.AsyncClient(transport=transport, base_url="http://lg") as c:
            health = (await c.get("/healthz")).status_code
            current = (await c.get("/runs/current")).status_code
            start = (await c.post("/runs", json={"seconds": 1, "rate": 1, "seed": 1, "scenario": "steady"})).status_code
            stop = (await c.post("/runs/current/stop")).status_code
            return health, current, start, stop

    assert asyncio.run(go("10.244.0.9")) == (200, 403, 403, 403)
    health, current, _, _ = asyncio.run(go("127.0.0.1"))
    assert (health, current) == (200, 200)


def test_requests_cancelled_at_run_end_are_timeouts(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    """A request still open when the drain limit passes may yet be committed by the
    service, so it is the D109 timeout case, not a connection error."""
    monkeypatch.setattr("loadgen.run.DRAIN_LIMIT_S", 0.3)

    async def go() -> Run:
        async with Stub(delay_s=5.0) as stub:  # replies never arrive within the drain limit
            run = Run(RunParams(seconds=1, rate=10, seed=3, scenario="steady"), cfg(tmp_path, stub))
            assert await run.execute() == "completed"
            return run

    run = asyncio.run(go())
    rows = read_rows(run.dir)
    assert sorted(r.seq for r in rows) == list(range(10))
    assert {(r.outcome, r.error_code, r.http_status) for r in rows} == {("timeout", "CancelledAtRunEnd", None)}
    m = Manifest.model_validate_json((run.dir / "manifest.json").read_bytes())
    assert m.rows_written == 10 and sum(m.counts[op]["timeout"] for op in m.counts) == 10  # type: ignore[index]
    report = compute(run.dir)
    assert report["unexpected_exceptions"] == 0


def test_unexpected_exceptions_are_counted_and_fail_exit_check_1(tmp_path: Path) -> None:
    calls = {"n": 0}

    def handler(request: httpx2.Request) -> httpx2.Response:
        calls["n"] += 1
        if calls["n"] % 10 == 0:
            raise RuntimeError("a bug, not a network failure")
        return httpx2.Response(201 if request.method == "POST" else 200, json={})

    def make() -> httpx2.AsyncClient:
        return httpx2.AsyncClient(transport=httpx2.MockTransport(handler), trust_env=False)

    async def go() -> Run:
        settings = Settings(runs_dir=tmp_path, writer_interval_s=0.2)
        run = Run(RunParams(seconds=1, rate=50, seed=4, scenario="steady"), settings, make)
        assert await run.execute() == "completed"
        return run

    run = asyncio.run(go())
    rows = read_rows(run.dir)
    bugs = [r for r in rows if r.error_code == "RuntimeError"]
    assert len(bugs) == 5 and all(r.outcome == "conn_error" for r in bugs)
    report = compute(run.dir)
    assert report["unexpected_exceptions"] == 5
    assert report["unexpected_exception_codes"] == {"RuntimeError": 5}
    assert report["exit_check_1"]["criteria"]["zero unexpected exceptions"] is False
    assert report["exit_check_1"]["pass"] is False
    assert "unexpected exceptions: 5" in render(report)


def test_send_rate_counts_intervals_not_sends(tmp_path: Path) -> None:
    """50 sends exactly 20 ms apart span 49 intervals: the rate is 50.0/s, not 50/0.98."""
    m = manifest()
    m.rows_written = m.slots_fired = 50
    records.write_manifest(tmp_path / "manifest.json", m)
    t0 = m.clocks.schedule_start_mono_ns
    lines = []
    for seq in range(50):
        due = t0 + seq * 20_000_000
        at = records.wall_from_ns(1_793_000_000_000_000_000 + seq * 20_000_000)
        lines.append(AckRecord(
            run_id=m.run_id, seq=seq, op="transfer", request_id=uuid.uuid4(), scheduled_mono_ns=due,
            sent_mono_ns=due, done_mono_ns=due + 1_000_000, scheduled_at=at, sent_at=at, done_at=at,
            in_flight=1, outcome="ack", http_status=201, error_code=None,
        ).model_dump_json())
    (tmp_path / "acks.jsonl").write_text("\n".join(lines) + "\n")
    report = compute(tmp_path)
    assert report["send_rate_per_s"] == 50.0
    assert report["rows_match_manifest"] and report["seq_contiguous"]


def test_l1_answers_any_client_with_the_contract_fields(tmp_path: Path) -> None:
    # D201: L1 has no Local dependency and leaves RunStatus's extras out.
    # 0.3.0: contract 0.4.0 adds mode (D368), evaluation here because the body has none.
    async def go() -> tuple[dict, dict, str, tuple[int, int, int]]:
        async with Stub(delay_s=0.01) as stub:
            app = create_app(cfg(tmp_path, stub))
            local = httpx2.AsyncClient(transport=httpx2.ASGITransport(app=app, client=("127.0.0.1", 1)), base_url="http://lg")
            remote = httpx2.AsyncClient(transport=httpx2.ASGITransport(app=app, client=("10.244.0.9", 1)), base_url="http://lg")
            async with local, remote:
                r = await remote.get("/api/loadgen/status")
                assert r.status_code == 200
                idle = r.json()
                started = await local.post("/runs", json={"seconds": 30, "rate": 5, "seed": 1, "scenario": "steady"})
                assert started.status_code == 201
                run_id = started.json()["run_id"]
                running = (await remote.get("/api/loadgen/status")).json()
                denied = (
                    (await remote.get("/runs/current")).status_code,
                    (await remote.post("/runs", json={"seconds": 1, "rate": 1, "seed": 1, "scenario": "steady"})).status_code,
                    (await remote.post("/runs/current/stop")).status_code,
                )
                assert (await local.post("/runs/current/stop")).status_code == 202
                task = app.state.controller.task
                assert task is not None
                await asyncio.wait_for(task, timeout=30)
                return idle, running, run_id, denied

    idle, running, run_id, denied = asyncio.run(go())
    fields = {"state", "run_id", "ends_at", "checked_at", "mode"}
    assert set(idle) == fields and idle["state"] == "idle" and idle["run_id"] is None and idle["mode"] is None
    assert set(running) == fields and running["state"] == "running" and running["run_id"] == run_id
    assert running["mode"] == "evaluation"
    assert denied == (403, 403, 403)


def test_default_read_url_is_q2() -> None:
    # D202: balance reads go to Q2 on the Query Service by default.
    from loadgen import settings as s

    assert s.DEFAULT_READ_URL == "http://query.wallet.svc.cluster.local:8000/api/query/accounts/{account_id}"
    assert "{account_id}" in s.DEFAULT_READ_URL
    assert Settings().read_url == s.DEFAULT_READ_URL


def test_manifest_read_target_and_note_name_q2(tmp_path: Path) -> None:
    # D202: the manifest records the Q2 read target and says what it reads.
    async def go() -> tuple[Run, list[str]]:
        async with Stub() as stub:
            c = dataclasses.replace(cfg(tmp_path, stub), read_url=stub.url("/api/query/accounts/{account_id}"))
            run = Run(RunParams(seconds=1, rate=20, seed=1, scenario="steady", meta=None), c)
            assert await run.execute() == "completed"
            return run, [p for m, p, _ in stub.requests if m == "GET"]

    run, read_paths = asyncio.run(go())
    m = Manifest.model_validate_json((run.dir / "manifest.json").read_bytes())
    target = {t.op: t for t in m.workload.targets}["balance_read"]
    assert target.method == "GET" and target.url.endswith("/api/query/accounts/{account_id}")
    assert "Q2 on the Query Service" in m.workload.note and "D185" in m.workload.note
    assert read_paths and all(p.startswith("/api/query/accounts/") for p in read_paths)
