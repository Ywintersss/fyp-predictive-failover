"""0.3.0: mode on L1 and the manifest (D368), and the live feed (D372)."""

import asyncio
import json
from pathlib import Path

import httpx2
import pytest
from wallet_contract.models.live import LiveFeed
from wallet_contract.models.loadgen import RunMode

from loadgen import cli
from loadgen.live import NS, LiveState
from loadgen.records import Manifest
from loadgen.server import StartRequest, create_app
from loadgen.settings import Settings
from tests.stub import Stub

LOCAL = ("127.0.0.1", 1)
REMOTE = ("10.244.0.9", 1)
BODY = {"seconds": 30, "rate": 20, "seed": 1, "scenario": "steady"}


def cfg(tmp_path: Path, stub: Stub) -> Settings:
    return Settings(
        transfer_url=stub.url("/api/transfers"),
        read_url=stub.url("/api/accounts/{account_id}"),
        runs_dir=tmp_path,
        revision="test",
        writer_interval_s=0.2,
    )


def clients(app) -> tuple[httpx2.AsyncClient, httpx2.AsyncClient]:
    local = httpx2.AsyncClient(transport=httpx2.ASGITransport(app=app, client=LOCAL), base_url="http://lg")
    remote = httpx2.AsyncClient(transport=httpx2.ASGITransport(app=app, client=REMOTE), base_url="http://lg")
    return local, remote


def assert_not_running(r: httpx2.Response) -> None:
    assert r.status_code == 404
    body = r.json()
    assert set(body) == {"error"}
    assert set(body["error"]) == {"code", "message", "retryable", "request_id"}
    assert body["error"]["code"] == "DEMO_NOT_RUNNING" and body["error"]["retryable"] is False


# ------------------------------------------------------------------ mode


def test_start_request_without_mode_is_evaluation() -> None:
    # A 0.2.0-shaped body (cli.py 0.2.0 sends exactly these keys).
    req = StartRequest.model_validate({**BODY, "meta": None})
    assert req.mode is RunMode.EVALUATION
    assert StartRequest.model_validate({**BODY, "mode": "demo"}).mode is RunMode.DEMO


def test_l1_mode_demo_evaluation_and_idle(tmp_path: Path) -> None:
    async def go() -> dict[str, dict]:
        out: dict[str, dict] = {}
        async with Stub(delay_s=0.01) as stub:
            app = create_app(cfg(tmp_path, stub))
            local, remote = clients(app)
            async with local, remote:
                out["idle"] = (await remote.get("/api/loadgen/status")).json()
                for mode, body in (("evaluation", BODY), ("demo", {**BODY, "mode": "demo"})):
                    r = await local.post("/runs", json=body)
                    assert r.status_code == 201
                    out[mode] = (await remote.get("/api/loadgen/status")).json()
                    out[mode + "_current"] = (await local.get("/runs/current")).json()
                    out[mode + "_run_id"] = {"id": r.json()["run_id"]}
                    assert (await local.post("/runs/current/stop")).status_code == 202
                    await asyncio.wait_for(app.state.controller.task, timeout=30)
                out["idle_after"] = (await remote.get("/api/loadgen/status")).json()
        return out

    out = asyncio.run(go())
    assert out["idle"]["mode"] is None and out["idle_after"]["mode"] is None
    assert out["evaluation"]["state"] == "running" and out["evaluation"]["mode"] == "evaluation"
    assert out["demo"]["state"] == "running" and out["demo"]["mode"] == "demo"
    assert out["evaluation_current"]["mode"] == "evaluation" and out["demo_current"]["mode"] == "demo"
    for mode in ("evaluation", "demo"):
        m = Manifest.model_validate_json((tmp_path / out[mode + "_run_id"]["id"] / "manifest.json").read_bytes())
        assert m.mode == mode


def test_manifest_without_mode_reads_as_evaluation() -> None:
    from tests.test_run_records import manifest

    data = json.loads(manifest().model_dump_json())
    del data["mode"]  # a 0.2.0 manifest
    assert Manifest.model_validate(data).mode is RunMode.EVALUATION


def test_cli_start_sends_mode(monkeypatch) -> None:
    sent: list[dict] = []

    def control(method: str, path: str, body=None):
        sent.append(body)
        return 201, {"run_id": "r-20261208T000000Z-abcd"}

    monkeypatch.setattr(cli, "_control", control)
    base = ["start", "--seconds", "5", "--rate", "50", "--seed", "1", "--scenario", "steady"]
    assert cli.main(base) == 0
    assert cli.main([*base, "--mode", "demo"]) == 0
    assert [b["mode"] for b in sent] == ["evaluation", "demo"]
    assert set(sent[0]) == {"seconds", "rate", "seed", "scenario", "meta", "mode"}


def test_healthz_reports_the_package_version(tmp_path: Path) -> None:
    import importlib.metadata

    async def go() -> dict:
        app = create_app(Settings(runs_dir=tmp_path))
        _, remote = clients(app)
        async with remote:
            return (await remote.get("/healthz")).json()

    assert asyncio.run(go()) == {"status": "ok", "version": importlib.metadata.version("fyp-loadgen")}
    assert importlib.metadata.version("fyp-loadgen") == "0.3.0"


# ------------------------------------------------------------- live feed: unit


def synthetic() -> LiveState:
    st = LiveState()
    st.s0 = 1_000 * NS
    s0 = st.s0
    # second 0: 2 transfers ok, 1 read ok; second 1: none; second 2: 1 transfer
    # failed (sent None), 1 read failed; second 3 (open at "now"): 1 transfer ok.
    st.record("transfer", "ack", s0 + 100_000_000, s0 + 150_000_000)
    st.record("transfer", "ack", s0 + 200_000_000, s0 + 950_000_000)
    st.record("balance_read", "ack", s0 + 300_000_000, s0 + 310_000_000)
    st.record("transfer", "conn_error", None, s0 + 2 * NS + 5)
    st.record("balance_read", "server_error", s0 + 2 * NS, s0 + 2 * NS + 500_000_000)
    st.record("transfer", "ack", s0 + 3 * NS, s0 + 3 * NS + 1)
    return st


def test_live_buckets_totals_and_open_second() -> None:
    st = synthetic()
    now = st.s0 + 3 * NS + 400_000_000  # second 3 is open
    f = st.feed("r-20261208T000000Z-abcd", None, now)
    assert [(s.t_s, s.transfers_ok, s.transfers_failed, s.reads_ok, s.reads_failed) for s in f.seconds] == [
        (0, 2, 0, 1, 0),
        (1, 0, 0, 0, 0),  # a closed second with nothing finished is a zero
        (2, 0, 1, 0, 1),
    ]
    t = f.totals
    assert (t.t_s, t.transfers_ok, t.transfers_failed, t.reads_ok, t.reads_failed) == (2, 2, 1, 1, 1)
    assert f.mode == "demo" and f.run_id == "r-20261208T000000Z-abcd"
    # Once second 3 closes it appears.
    f4 = st.feed("r", None, st.s0 + 4 * NS)
    assert f4.seconds[-1].t_s == 3 and f4.totals.transfers_ok == 3


def test_live_after_s() -> None:
    st = synthetic()
    now = st.s0 + 3 * NS + 400_000_000
    assert [s.t_s for s in st.feed("r", 0, now).seconds] == [1, 2]
    assert [s.t_s for s in st.feed("r", 1, now).seconds] == [2]
    assert st.feed("r", 2, now).seconds == []
    assert [s.t_s for s in st.feed("r", -5, now).seconds] == [0, 1, 2]
    # totals cover the whole run whatever after_s is
    assert st.feed("r", 2, now).totals.transfers_ok == 2


def test_live_samples_newest_first_and_latency() -> None:
    st = synthetic()
    f = st.feed("r", None, st.s0 + 10 * NS)
    assert len(f.samples) == 6
    first = f.samples[0]
    assert first.op == "transfer" and first.outcome == "ack" and first.t_s == pytest.approx(3 + 1e-9, abs=1e-12)
    assert first.latency_ms == 1e-6
    no_send = f.samples[2]
    assert no_send.outcome == "conn_error" and no_send.latency_ms is None
    assert f.samples[-1].latency_ms == 50.0 and abs(f.samples[-1].t_s - 0.15) < 1e-12


def test_live_keeps_only_twenty_samples() -> None:
    st = LiveState()
    st.s0 = 0
    for i in range(50):
        st.record("transfer", "ack", i * 1_000_000, i * 1_000_000 + 1)
    f = st.feed("r", None, 10 * NS)
    assert len(f.samples) == 20 and f.samples[0].t_s == pytest.approx(0.049000001, abs=1e-12)
    assert f.totals.transfers_ok == 50


def test_live_before_any_second_closes() -> None:
    st = LiveState()
    f = st.feed("r", None, 123)  # s0 not set yet
    assert f.seconds == [] and f.samples == [] and f.totals.t_s == -1
    st.s0 = 5 * NS
    st.record("transfer", "ack", 5 * NS, 5 * NS + 10)
    f = st.feed("r", None, 5 * NS + 900_000_000)
    assert f.seconds == [] and f.totals.t_s == -1 and f.totals.transfers_ok == 0 and len(f.samples) == 1


# ---------------------------------------------------------- live feed: route


def test_live_route_404_when_idle_and_during_evaluation(tmp_path: Path) -> None:
    async def go() -> None:
        async with Stub(delay_s=0.01) as stub:
            app = create_app(cfg(tmp_path, stub))
            local, remote = clients(app)
            async with local, remote:
                assert_not_running(await remote.get("/api/loadgen/live"))
                assert (await local.post("/runs", json=BODY)).status_code == 201
                await asyncio.sleep(0.3)
                assert_not_running(await remote.get("/api/loadgen/live"))
                assert_not_running(await remote.get("/api/loadgen/live?after_s=3"))
                assert (await local.post("/runs/current/stop")).status_code == 202
                await asyncio.wait_for(app.state.controller.task, timeout=30)
                assert_not_running(await local.get("/api/loadgen/live"))

    asyncio.run(go())


def test_live_route_serves_a_demo_run_to_a_cluster_client(tmp_path: Path) -> None:
    async def go() -> tuple[dict, dict, str]:
        async with Stub(delay_s=0.01) as stub:
            app = create_app(cfg(tmp_path, stub))
            local, remote = clients(app)
            async with local, remote:
                r = await local.post("/runs", json={**BODY, "rate": 50, "mode": "demo"})
                run_id = r.json()["run_id"]
                await asyncio.sleep(2.4)
                full = await remote.get("/api/loadgen/live")
                assert full.status_code == 200
                part = await remote.get("/api/loadgen/live", params={"after_s": 0})
                assert part.status_code == 200
                assert (await local.post("/runs/current/stop")).status_code == 202
                await asyncio.wait_for(app.state.controller.task, timeout=30)
                after = await remote.get("/api/loadgen/live")
                assert_not_running(after)
                return full.json(), part.json(), run_id

    full, part, run_id = asyncio.run(go())
    feed = LiveFeed.model_validate(full)
    assert feed.run_id == run_id and feed.mode == "demo"
    secs = [s.t_s for s in feed.seconds]
    assert secs == list(range(len(secs))) and len(secs) >= 2  # whole closed seconds, oldest first
    assert feed.totals.t_s == secs[-1]
    assert feed.totals.transfers_ok + feed.totals.reads_ok == sum(s.transfers_ok + s.reads_ok for s in feed.seconds)
    # 50 req/s with the stub's 10 ms replies: about 50 finished per closed second, all ok.
    assert all(40 <= s.transfers_ok + s.reads_ok <= 60 for s in feed.seconds)
    assert feed.totals.transfers_failed == feed.totals.reads_failed == 0
    assert len(feed.samples) == 20
    ts = [s.t_s for s in feed.samples]
    assert ts == sorted(ts, reverse=True)
    assert all(s.latency_ms is not None and s.latency_ms > 0 for s in feed.samples)
    assert [s["t_s"] for s in part["seconds"]] == secs[1:]
    assert set(full) == {"run_id", "mode", "seconds", "samples", "totals", "checked_at"}


def test_run_routes_still_refuse_non_local_clients(tmp_path: Path) -> None:
    async def go() -> tuple[int, ...]:
        app = create_app(Settings(runs_dir=tmp_path))
        _, remote = clients(app)
        async with remote:
            return (
                (await remote.get("/runs/current")).status_code,
                (await remote.post("/runs", json={**BODY, "mode": "demo"})).status_code,
                (await remote.post("/runs/current/stop")).status_code,
                (await remote.get("/api/loadgen/live")).status_code,  # answered, not refused
                (await remote.get("/api/loadgen/status")).status_code,
            )

    assert asyncio.run(go()) == (403, 403, 403, 404, 200)
