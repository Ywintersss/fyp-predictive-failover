import asyncio
import json
import math

import pytest

from fyp_control_plane.loop import Conflict, Controller
from fyp_control_plane.patroni import ClusterView, ConfirmResult, SendResult
from fyp_control_plane.records import FIELDS, Recorder
from fyp_control_plane.settings import SettingsError
from tests.helpers import PARAMS, Clock, FakeProm

RUN = "r-20261127T100000Z-ab12"


def cluster(leader="patroni-2", replicas=(("patroni-0", "streaming"), ("patroni-1", "streaming")), scheduled=None):
    members = [{"name": n, "role": "replica", "state": s, "lag": 0, "replay_lag": 0} for n, s in replicas]
    if leader:
        members.append({"name": leader, "role": "leader", "state": "running", "timeline": 10})
    body = {"members": members}
    if scheduled:
        body["scheduled_switchover"] = scheduled
    return ClusterView(body=body, member="patroni-0")


class FakePatroni:
    def __init__(self, clock):
        self.clock = clock
        self.view = cluster()
        self.status = 202
        self.sent = []
        self.result = "switched"
        self.latch_seen_at_send = None
        self.ctl = None

    async def read_cluster(self, budget_s=2.0):
        return self.view

    async def send_switchover(self, member, leader, now):
        self.latch_seen_at_send = self.ctl.latched
        self.sent.append((member, leader))
        return SendResult(member, {"leader": leader, "scheduled_at": "x"}, self.status,
                          "Switchover scheduled" if self.status == 202 else "no", False, None, 1, 2, 3, 4)

    async def confirm(self, old_leader, sent_mono):
        return ConfirmResult(self.result, "patroni-0" if self.result == "switched" else None, 11, 5, {"members": []}, 3)


def make(tmp_path, mode="log", threshold=1.0):
    clock = Clock()
    prom = FakeProm()
    pat = FakePatroni(clock)
    ctl = Controller(PARAMS, prom, pat, Recorder(str(tmp_path)), mode=mode, threshold=threshold,
                     wall_ns=clock.wall_ns, mono_ns=clock.mono_ns, mono=clock.mono, sleep=clock.sleep)
    pat.ctl = ctl
    return ctl, prom, pat, clock


async def tick_and_settle(ctl):
    rec = await ctl.tick()
    if ctl.confirm_task is not None:
        await ctl.confirm_task
    return rec


def run(c):
    return asyncio.run(c)


def lines(tmp_path, run_id=RUN):
    return [json.loads(x) for x in open(tmp_path / "evals" / f"{run_id}.jsonl")]


def test_log_mode_decisions(tmp_path):
    ctl, prom, pat, _ = make(tmp_path, "log", 1.0)
    assert run(ctl.tick())["decision"] == "none"
    prom.set_signal("repl_lag", 1.0)
    prom.set_signal("write_mean", 1.0)
    r = run(ctl.tick())
    assert r["decision"] == "would_act" and r["score"] == 1.0 and r["crossed"] is True
    prom.set_signal("write_mean", math.nan)
    r = run(ctl.tick())
    assert r["decision"] == "skip_stale" and r["score"] is None and r["crossed"] is None
    assert r["signals"]["write_mean"]["stale"] and r["signals"]["write_mean"]["norm"] is None
    assert not r["signals"]["repl_lag"]["stale"] and r["signals"]["repl_lag"]["raw"] == 1.0
    assert pat.sent == []


def test_stale_blocks_act_even_when_the_other_signal_is_high(tmp_path):
    """Section 11 item 5: during a freeze write_mean rises while repl_lag goes stale."""
    ctl, prom, pat, _ = make(tmp_path, "act", 0.1)
    prom.set_signal("write_mean", 2.5)
    prom.set_signal("repl_lag", None)
    assert run(ctl.tick())["decision"] == "skip_stale"
    assert pat.sent == []


def test_act_armed_latch_set_before_send_and_one_action_per_run(tmp_path):
    ctl, _prom, pat, _ = make(tmp_path, "act", 0.0)
    ctl.arm(RUN)
    r = run(tick_and_settle(ctl))
    assert r["decision"] == "act" and pat.sent == [("patroni-0", "patroni-2")]
    assert pat.latch_seen_at_send is True                         # set before sending (D271)
    assert r["action"]["http_status"] == 202 and r["action"]["outcome"] == "accepted"
    assert r["cluster"]["leader"] == "patroni-2" and r["cluster"]["timeline"] == 10
    r2 = run(ctl.tick())
    assert r2["decision"] == "skip_latched"
    out = run(ctl.disarm())
    got = lines(tmp_path)
    assert [x["decision"] for x in got] == ["act", "action_result", "skip_latched"]
    assert got[1]["ref_seq"] == got[0]["seq"] and got[1]["result"] == "switched" and got[1]["new_leader"] == "patroni-0"
    assert out["lines"] == 3
    ctl.arm("r-20261127T100500Z-cd34")                            # a new run resets the latch
    assert run(ctl.tick())["decision"] == "act"


def test_failed_send_is_never_retried(tmp_path):
    ctl, _prom, pat, _ = make(tmp_path, "act", 0.0)
    pat.status = 412
    pat.result = "no_change"
    ctl.arm(RUN)
    r = run(tick_and_settle(ctl))
    assert r["action"]["outcome"] == "send_failed"
    assert run(ctl.tick())["decision"] == "skip_latched"
    assert len(pat.sent) == 1
    assert ctl.actions["send_failed"] == 1 and ctl.actions["no_change"] == 1


def idle_lines(tmp_path):
    return [json.loads(x) for f in sorted((tmp_path / "evals").glob("idle-*.jsonl")) for x in open(f)]


def test_idle_act_mode_never_acts(tmp_path):
    """D275: idle + act + both signals fresh + crossed: skip_gate not_armed, nothing sent."""
    ctl, _prom, pat, clock = make(tmp_path, "act", 0.0)
    for _ in range(3):
        r = run(ctl.tick())
        assert r["decision"] == "skip_gate" and r["gate"] == "not_armed" and r["crossed"] is True
        assert not r["signals"]["repl_lag"]["stale"] and not r["signals"]["write_mean"]["stale"]
        assert r["gates"]["armed"] is False and r["gates"]["latched"] is None
        assert all(r["gates"][g] is None for g in ("cluster_read", "leader_present", "replica_streaming", "no_pending"))
        assert r["action"] is None and r["leader"] is None and r["cluster"] is None
        clock.advance(200.0)                                      # no idle cooldown to wait out
    assert pat.sent == [] and ctl.confirm_task is None and ctl.latched is False
    assert [x["gate"] for x in idle_lines(tmp_path)] == ["not_armed"] * 3


def test_tick_after_disarm_in_act_mode_is_not_armed(tmp_path):
    """Check 9's case: act/0.0 is pinned through the run, the hook disarms, the pod stays act/0.0."""
    ctl, _prom, pat, _ = make(tmp_path, "act", 0.0)
    ctl.arm(RUN)
    assert run(tick_and_settle(ctl))["decision"] == "act"
    run(ctl.disarm())
    assert (ctl.mode, ctl.threshold, ctl.run_id) == ("act", 0.0, None)
    r = run(ctl.tick())
    assert r["decision"] == "skip_gate" and r["gate"] == "not_armed"
    assert pat.sent == [("patroni-0", "patroni-2")]               # still only the armed run's one
    assert [x["decision"] for x in lines(tmp_path)] == ["act", "action_result"]


def test_log_mode_idle_would_act_unchanged(tmp_path):
    ctl, _prom, pat, _ = make(tmp_path, "log", 0.0)
    r = run(ctl.tick())
    assert r["decision"] == "would_act" and r["gate"] is None and pat.sent == []


@pytest.mark.parametrize("view,gate", [
    (None, "cluster_read"),
    (cluster(leader=None), "leader_present"),
    (cluster(replicas=(("patroni-0", "starting"), ("patroni-1", "stopped"))), "replica_streaming"),
    (cluster(scheduled={"at": "2026-11-27T10:00:02+00:00", "from": "patroni-2"}), "no_pending"),
])
def test_gates_in_order(tmp_path, view, gate):
    ctl, _prom, pat, _ = make(tmp_path, "act", 0.0)
    pat.view = view
    ctl.arm(RUN)
    r = run(ctl.tick())
    assert r["decision"] == "skip_gate" and r["gate"] == gate and pat.sent == []
    assert r["gates"]["armed"] is True and r["gates"]["latched"] is False   # D275: armed first, then the latch
    order = ["cluster_read", "leader_present", "replica_streaming", "no_pending"]
    for g in order[:order.index(gate)]:
        assert r["gates"][g] is True
    assert r["gates"][gate] is False
    for g in order[order.index(gate) + 1:]:
        assert r["gates"][g] is None
    assert ctl.latched is False                                   # a gate stop does not latch


def test_target_is_the_first_streaming_replica(tmp_path):
    ctl, _prom, pat, _ = make(tmp_path, "act", 0.0)
    ctl.arm(RUN)
    pat.view = cluster(replicas=(("patroni-0", "starting"), ("patroni-1", "streaming")))
    run(tick_and_settle(ctl))
    assert pat.sent == [("patroni-1", "patroni-2")]


def test_config_rules(tmp_path):
    ctl, *_ = make(tmp_path)
    ctl.set_config("act", 0.4)
    assert (ctl.mode, ctl.threshold) == ("act", 0.4)
    for bad in [("act", -0.1), ("act", 1.1), ("recommend", 0.5), ("act", "x"), ("act", True)]:
        with pytest.raises(SettingsError):
            ctl.set_config(*bad)
    ctl.arm(RUN)
    with pytest.raises(Conflict):
        ctl.set_config("log", 1.0)
    with pytest.raises(Conflict):
        ctl.arm("r-20261127T100500Z-cd34")
    run(ctl.disarm())
    with pytest.raises(Conflict):
        run(ctl.disarm())
    with pytest.raises(SettingsError):
        ctl.arm("run-1")


def test_every_field_on_every_decision(tmp_path):
    ctl, prom, _pat, _ = make(tmp_path, "act", 0.0)
    run(ctl.tick())                  # skip_gate not_armed (idle file)
    ctl.arm(RUN)
    run(tick_and_settle(ctl))        # act + action_result
    run(ctl.tick())                  # skip_latched
    prom.set_signal("repl_lag", None)
    run(ctl.tick())                  # skip_stale
    run(ctl.disarm())
    ctl.set_config("log", 1.0)
    ctl.arm("r-20261127T100500Z-cd34")
    prom.set_signal("repl_lag", 0.005)
    run(ctl.tick())                  # none
    ctl.threshold = 0.0
    run(ctl.tick())                  # would_act
    run(ctl.disarm())
    seen = set()
    for x in [*lines(tmp_path, RUN), *lines(tmp_path, "r-20261127T100500Z-cd34"), *idle_lines(tmp_path)]:
        assert sorted(x) == sorted(FIELDS)
        assert x["mode"] in ("log", "act") and x["threshold"] is not None and x["params_id"] == "test-1"
        seen.add(x["decision"])
        if x["decision"] != "action_result":
            for s in x["signals"].values():
                assert sorted(s) == ["age_s", "norm", "query_error", "raw", "samples", "stale"]
    assert seen == {"act", "action_result", "skip_latched", "skip_stale", "none", "would_act", "skip_gate"}


def test_overrun_is_counted_and_not_queued(tmp_path):
    ctl, _prom, _pat, clock = make(tmp_path)
    ticks = []

    async def slow_tick():
        ticks.append(clock.mono())
        if len(ticks) == 2:
            clock.advance(12.0)          # runs past two boundaries
        if len(ticks) == 4:
            stop.set()
        return {}
    ctl.tick = slow_tick
    stop = asyncio.Event()
    run(ctl.run(stop))
    assert ctl.overruns == 1
    assert [round(t - ticks[0], 6) for t in ticks] == [0.0, 5.0, 20.0, 25.0]
