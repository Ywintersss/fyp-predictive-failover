import asyncio
from datetime import UTC, datetime

import httpx2
import pytest

from fyp_control_plane import patroni as pt
from tests.helpers import Clock
from tests.stub_patroni import Stub

NOW = datetime(2026, 11, 27, 10, 0, 0, 123456, tzinfo=UTC)


@pytest.fixture
def stub():
    s = Stub()
    yield s
    s.close()


def client_for(stub, clock):
    async def go(fn):
        async with httpx2.AsyncClient(trust_env=False) as c:
            p = pt.Patroni(["patroni-0", "patroni-1", "patroni-2"], stub.url_of, c,
                           mono=clock.mono, wall_ns=clock.wall_ns, mono_ns=clock.mono_ns, sleep=clock.sleep)
            return await fn(p)
    return go


def test_scheduled_at_format():
    assert pt.scheduled_at(NOW) == "2026-11-27T10:00:02.123+00:00"
    with pytest.raises(ValueError):
        pt.scheduled_at(datetime(2026, 11, 27, 10, 0, 0))


def test_cluster_view(stub):
    clock = Clock()
    v = asyncio.run(client_for(stub, clock)(lambda p: p.read_cluster()))
    assert v.member == "patroni-0" and v.leader == "patroni-2" and v.timeline == 10
    assert v.streaming_replicas == ["patroni-0", "patroni-1"]
    assert v.scheduled is None
    assert v.summary()["replicas"][0] == {"name": "patroni-0", "state": "streaming", "lag": 0, "replay_lag": 0}


def test_cluster_budget_moves_to_the_next_member(stub):
    stub.cluster.down = {"patroni-0"}
    stub.cluster.hang_s = 1.5
    v = asyncio.run(client_for(stub, Clock())(lambda p: p.read_cluster()))
    assert v is not None and v.member == "patroni-1"


def test_cluster_budget_spent(stub, monkeypatch):
    stub.cluster.down = {"patroni-0", "patroni-1", "patroni-2"}
    stub.cluster.hang_s = 0.6
    monkeypatch.setattr(pt, "CLUSTER_MEMBER_S", 0.2)
    import time
    t0 = time.monotonic()

    async def go():
        async with httpx2.AsyncClient(trust_env=False) as c:
            p = pt.Patroni(["patroni-0", "patroni-1", "patroni-2"], stub.url_of, c)
            return await p.read_cluster(budget_s=0.5)
    assert asyncio.run(go()) is None
    assert time.monotonic() - t0 < 0.9      # min(member timeout, time left): never past the budget


async def act(p, stub_cluster):
    view = await p.read_cluster()
    target = view.streaming_replicas[0]
    sent = p.mono()
    send = await p.send_switchover(target, view.leader, NOW)
    res = await p.confirm(view.leader, sent)
    return send, res


def test_202_then_switched(stub):
    clock = Clock()
    send, res = asyncio.run(client_for(stub, clock)(lambda p: act(p, stub.cluster)))
    assert send.http_status == 202 and send.body_text == "Switchover scheduled" and not send.timed_out
    member, body = stub.cluster.posts[0]
    assert member == "patroni-0"                                    # a streaming replica, never the leader
    assert body == {"leader": "patroni-2", "scheduled_at": "2026-11-27T10:00:02.123+00:00"}
    assert res.result == "switched" and res.new_leader == "patroni-0" and res.timeline == 11
    assert stub.cluster.deletes == []


def test_202_then_no_change(stub):
    stub.cluster.mode = "vanish"
    clock = Clock()
    send, res = asyncio.run(client_for(stub, clock)(lambda p: act(p, stub.cluster)))
    assert send.http_status == 202
    assert res.result == "no_change" and res.new_leader == "patroni-2"
    assert res.reads == 15                                          # every 1 s for 15 s
    assert stub.cluster.deletes == []


def test_202_still_pending_then_cancelled(stub):
    stub.cluster.mode = "pending"
    clock = Clock()
    send, res = asyncio.run(client_for(stub, clock)(lambda p: act(p, stub.cluster)))
    assert send.http_status == 202
    assert res.result == "cancelled"
    assert res.cancel["http_status"] == 200 and res.cancel["body_text"] == "scheduled switchover deleted"
    assert stub.cluster.deletes == ["patroni-0"] and stub.cluster.scheduled is None


def test_timeout_then_switched(stub, monkeypatch):
    """Context pass D.5 case A's lesson: a timeout is not 'nothing happened'."""
    stub.cluster.mode = "slow-switch"
    stub.cluster.delay = 1.0
    monkeypatch.setattr(pt, "SEND_TIMEOUT_S", 0.3)
    send, res = asyncio.run(client_for(stub, Clock())(lambda p: act(p, stub.cluster)))
    assert send.timed_out and send.http_status is None and not send.accepted
    assert res.result == "switched" and res.new_leader == "patroni-0"


@pytest.mark.parametrize("mode,text", [("412", "leader name does not match"), ("503", "failed to write failover key into DCS")])
def test_refusals_are_send_failed(stub, mode, text):
    stub.cluster.mode = mode
    send, res = asyncio.run(client_for(stub, Clock())(lambda p: act(p, stub.cluster)))
    assert send.http_status == int(mode) and send.body_text == text and not send.accepted and not send.timed_out
    assert res.result == "no_change"


def test_connection_error_is_send_failed(stub):
    async def go(p):
        return await p.send_switchover("patroni-9", "patroni-2", NOW)
    stub.ports["patroni-9"] = 1  # nothing listens there
    send = asyncio.run(client_for(stub, Clock())(go))
    assert send.http_status is None and not send.timed_out and send.error
