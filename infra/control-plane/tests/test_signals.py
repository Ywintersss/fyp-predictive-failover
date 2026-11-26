import asyncio
import math

from fyp_control_plane.prom import PromError
from fyp_control_plane.signals import QUERIES, judge, read_all, read_signal
from tests.helpers import FakeProm


def run(c):
    return asyncio.run(c)


def test_queries_are_the_briefs():
    assert QUERIES["repl_lag"]["value"] == "max(avg_over_time(fyp_pg_replication_replay_lag_seconds[30s]))"
    assert QUERIES["write_p95"]["value"] == (
        'histogram_quantile(0.95, sum by (le) (rate(wallet_request_seconds_bucket'
        '{job="wallet",service="transaction",route="/api/transfers"}[30s])))')
    for q in QUERIES.values():
        assert "loadgen" not in " ".join(q.values())           # never the instrument
        assert "patroni_xlog" not in " ".join(q.values())      # never panel 5


def test_judge_rules():
    assert not judge(0.1, 6, 2.0, None).stale
    assert judge(None, 6, 2.0, None).why == ["no_value"]
    assert judge(math.nan, 6, 2.0, None).why == ["no_value"]
    assert judge(0.1, 6, 10.5, None).why == ["old_sample"]
    assert not judge(0.1, 6, 10.0, None).stale                  # 10 s is still fresh
    assert judge(0.1, 6, None, None).why == ["no_age"]
    assert "query_error" in judge(0.1, None, 2.0, "samples: timeout").why


def test_each_stale_cause_per_signal():
    p = FakeProm()
    fresh = run(read_all(p, 1.0))
    assert not fresh["repl_lag"].stale and not fresh["write_p95"].stale
    for name in QUERIES:
        for case in ("empty", "nan", "old", "error"):
            p = FakeProm()
            if case == "empty":
                p.set_signal(name, None)
            elif case == "nan":
                p.set_signal(name, math.nan)
            elif case == "old":
                p.set_signal(name, 0.1, age=11.0)
            else:
                p.set_signal(name, 0.1, samples=PromError("timeout after 2.0 s"))
            got = run(read_all(p, 1.0))
            other = "write_p95" if name == "repl_lag" else "repl_lag"
            assert got[name].stale, (name, case)
            assert not got[other].stale, (name, case)          # judged per signal
            if case == "error":
                assert "samples: timeout after 2.0 s" in got[name].query_error


def test_one_evaluation_time():
    p = FakeProm()
    run(read_signal(p, "write_p95", 1234.5))
    assert {at for _, at in p.calls} == {1234.5}
    assert len(p.calls) == 3
