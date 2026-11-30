import asyncio
import math

import httpx2

from fyp_control_plane.server import create_app
from tests.test_loop import RUN, make


def call(app, fn, client=("127.0.0.1", 50000)):
    async def go():
        async with (
            app.router.lifespan_context(app),
            httpx2.AsyncClient(transport=httpx2.ASGITransport(app=app, client=client), base_url="http://cp") as c,
        ):
            return await fn(c)
    return asyncio.run(go())


def test_config_arm_disarm(tmp_path):
    ctl, *_ = make(tmp_path)
    app = create_app(controller=ctl, run_loop=False)

    async def fn(c):
        out = {}
        out["health"] = (await c.get("/healthz")).status_code
        out["cfg"] = (await c.put("/config", json={"mode": "act", "threshold": 0.4})).status_code
        out["low"] = (await c.put("/config", json={"mode": "act", "threshold": -0.1})).status_code
        out["high"] = (await c.put("/config", json={"mode": "act", "threshold": 1.1})).status_code
        out["rec"] = (await c.put("/config", json={"mode": "recommend", "threshold": 0.5})).status_code
        out["extra"] = (await c.put("/config", json={"mode": "log", "threshold": 0.5, "x": 1})).status_code
        out["arm"] = (await c.post("/arm", json={"run_id": RUN})).json()
        out["arm2"] = (await c.post("/arm", json={"run_id": RUN})).status_code
        out["cfg_armed"] = (await c.put("/config", json={"mode": "log", "threshold": 1.0})).status_code
        out["status"] = (await c.get("/status")).json()
        out["disarm"] = (await c.post("/disarm")).status_code
        out["disarm2"] = (await c.post("/disarm")).status_code
        out["badrun"] = (await c.post("/arm", json={"run_id": "nope"})).status_code
        return out
    o = call(app, fn)
    assert o["health"] == 200 and o["cfg"] == 200
    assert (o["low"], o["high"], o["rec"], o["extra"]) == (422, 422, 422, 422)
    assert o["arm"]["armed"] == RUN and o["arm"]["mode"] == "act" and o["arm"]["threshold"] == 0.4
    assert o["arm"]["params_id"] == "test-1"
    assert o["arm2"] == 409 and o["cfg_armed"] == 409             # pinned while armed (D264)
    assert o["status"]["armed"] and o["status"]["run_id"] == RUN and o["status"]["params"]["params_id"] == "test-1"
    assert (o["disarm"], o["disarm2"], o["badrun"]) == (200, 409, 422)


def test_writes_answer_localhost_only(tmp_path):
    ctl, *_ = make(tmp_path)
    app = create_app(controller=ctl, run_loop=False)

    async def fn(c):
        return [(await c.put("/config", json={"mode": "act", "threshold": 0.1})).status_code,
                (await c.post("/arm", json={"run_id": RUN})).status_code,
                (await c.post("/disarm")).status_code,
                (await c.get("/status")).status_code,
                (await c.get("/metrics")).status_code]
    assert call(app, fn, client=("10.244.0.9", 40000)) == [403, 403, 403, 200, 200]
    assert ctl.mode == "log" and ctl.run_id is None


def test_metrics_and_the_stale_gap(tmp_path):
    ctl, prom, *_ = make(tmp_path, "log", 0.0)
    app = create_app(controller=ctl, run_loop=False)

    async def fn(c):
        await ctl.tick()
        fresh = (await c.get("/metrics")).text
        prom.set_signal("write_mean", math.nan)
        await ctl.tick()
        stale = (await c.get("/metrics")).text
        return fresh, stale
    fresh, stale = call(app, fn)
    for name in ("fyp_cp_score ", "fyp_cp_threshold 0.0", 'fyp_cp_signal{kind="raw",signal="repl_lag"}',
                 'fyp_cp_signal{kind="norm",signal="write_mean"}', 'fyp_cp_mode{mode="log"} 1.0', "fyp_cp_armed 0.0",
                 'fyp_cp_evaluations_total{decision="would_act"} 1.0', 'fyp_cp_actions_total{result="switched"} 0.0',
                 "fyp_cp_overruns_total 0.0"):
        assert name in fresh, name
    assert "\nfyp_cp_score " not in stale                           # removed, not an old number
    assert 'signal="write_mean"' not in stale
    assert 'fyp_cp_signal{kind="raw",signal="repl_lag"}' in stale
    assert 'fyp_cp_evaluations_total{decision="skip_stale"} 1.0' in stale
