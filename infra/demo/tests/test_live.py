"""The live cache (plan 5.2 rule 4)."""

import asyncio

import httpx2
from conftest import RUN_ID, Harness, assert_envelope, emit, iso, now_plus, write_plan


def sec(t: int, ok: int = 35, failed: int = 0) -> dict:
    return {"t_s": t, "transfers_ok": ok, "transfers_failed": failed, "reads_ok": 15, "reads_failed": 0}


def feed(seconds: list[dict], run_id: str = RUN_ID, n: int = 0) -> dict:
    return {
        "run_id": run_id,
        "mode": "demo",
        "seconds": seconds,
        "samples": [{"t_s": 1.5 + n, "op": "transfer", "outcome": "ack", "latency_ms": 4.2}],
        "totals": sec(seconds[-1]["t_s"] if seconds else 0, ok=100 + n),
        "checked_at": "2026-12-08T02:00:00Z",
    }


class FakeLoadgen:
    def __init__(self) -> None:
        self.answers: list = []
        self.requests: list[httpx2.Request] = []

    def __call__(self, req: httpx2.Request) -> httpx2.Response:
        self.requests.append(req)
        assert req.url.path == "/api/loadgen/live"
        if not self.answers:
            return httpx2.Response(503)
        a = self.answers.pop(0)
        if isinstance(a, int):
            return httpx2.Response(a)
        if isinstance(a, Exception):
            raise a
        return httpx2.Response(200, json=a)


def test_cache_merge_after_s_and_window(tmp_path, run_async, monkeypatch):
    plan = write_plan(tmp_path / "plan.txt", [
        emit({"type": "run_id", "run_id": RUN_ID}),
        emit({"type": "phase", "phase": "preparing", "at": iso(now_plus(0))}),
        "wait_inject",  # held in preparing until the test creates the file
        emit({"type": "phase", "phase": "warming_up", "at": iso(now_plus(0))}),
        "sleep 60",
    ])
    monkeypatch.setenv("FAKE_PLAN", str(plan))
    lg = FakeLoadgen()

    async def go():
        h = Harness(tmp_path, loadgen=lg)
        await h.ready()
        try:
            await h.start()
            await asyncio.sleep(0.2)
            assert lg.requests == []  # preparing: no reads
            assert_envelope(await h.client.get("/api/demo/live"), 404, "DEMO_NOT_RUNNING")

            lg.answers = [500, 500, 500, httpx2.ConnectError("refused"), feed([sec(0), sec(1), sec(2)]),
                          feed([sec(2, ok=30), sec(3)], n=1), 503,
                          feed([sec(4)], run_id="r-20261208T020000Z-ffff"), feed([sec(4, failed=5)], n=2)]
            (h.ctl.run_dir / "inject").touch()
            await h.wait_for(lambda: h.ctl.phase == "warming_up", what="warming_up")
            # Before the first good read: 404.
            assert_envelope(await h.client.get("/api/demo/live"), 404, "DEMO_NOT_RUNNING")
            await h.wait_for(lambda: not lg.answers, what="all reads")
            await asyncio.sleep(0.1)

            first_ok = [r for r in lg.requests if "after_s" not in r.url.params]
            assert len(first_ok) == 5  # 500 x3, ConnectError, then the first good read: no after_s yet
            after = [r.url.params["after_s"] for r in lg.requests if "after_s" in r.url.params]
            assert after[:3] == ["2", "3", "3"]  # a failed read and a foreign run keep after_s

            f = (await h.client.get("/api/demo/live")).json()
            assert [s["t_s"] for s in f["seconds"]] == [0, 1, 2, 3, 4]
            assert f["seconds"][2]["transfers_ok"] == 30  # a repeated second replaces the earlier
            assert f["seconds"][4]["transfers_failed"] == 5
            assert f["totals"]["transfers_ok"] == 102 and f["samples"][0]["t_s"] == 3.5
            assert f["run_id"] == RUN_ID and f["mode"] == "demo"
            f = (await h.client.get("/api/demo/live?after_s=2")).json()
            assert [s["t_s"] for s in f["seconds"]] == [3, 4]
            f = (await h.client.get("/api/demo/live?after_s=9")).json()
            assert f["seconds"] == [] and f["totals"]["transfers_ok"] == 102

            # Failed reads keep the cache.
            lg.answers = [500, 500, 500]
            await h.wait_for(lambda: not lg.answers, what="failed reads")
            f = (await h.client.get("/api/demo/live")).json()
            assert [s["t_s"] for s in f["seconds"]] == [0, 1, 2, 3, 4]

            await h.post("/api/demo/runs/current/abort")
            await h.wait_idle()
            # Outside the window again (resetting, then idle): 404.
            assert_envelope(await h.client.get("/api/demo/live"), 404, "DEMO_NOT_RUNNING")
        finally:
            await h.close()

    run_async(go())


def test_view_and_clear_unit():
    from wallet_contract.models.live import LiveFeed

    from demo_control.live import LiveCache

    c = LiveCache()
    assert c.view(None) is None and c.after_s is None
    c.merge(LiveFeed.model_validate(feed([sec(5), sec(6)])))
    assert c.after_s == 6 and [s.t_s for s in c.view(5).seconds] == [6]
    # A different Load Generator run replaces the cache instead of mixing.
    c.merge(LiveFeed.model_validate(feed([sec(0)], run_id="r-20261208T030000Z-0000")))
    assert [s.t_s for s in c.view(None).seconds] == [0]
