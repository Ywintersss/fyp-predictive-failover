import asyncio
import time

import httpx2
import pytest

from loadgen import client as http
from loadgen import settings as s
from tests.stub import Stub


def mock_client(handler) -> httpx2.AsyncClient:
    return httpx2.AsyncClient(transport=httpx2.MockTransport(handler), trust_env=False)


def code_body(code: str) -> dict:
    return {"error": {"code": code, "message": "m", "retryable": False}}


@pytest.mark.parametrize(
    ("status", "body", "outcome", "code"),
    [
        (201, {"id": "x"}, "ack", None),
        (200, {"id": "x"}, "ack", None),
        (404, code_body("ACCOUNT_NOT_FOUND"), "rejected", "ACCOUNT_NOT_FOUND"),
        (409, code_body("IDEMPOTENCY_CONFLICT"), "rejected", "IDEMPOTENCY_CONFLICT"),
        (422, code_body("VALIDATION_ERROR"), "rejected", "VALIDATION_ERROR"),
        (500, code_body("INTERNAL_ERROR"), "server_error", "INTERNAL_ERROR"),
        (503, code_body("DB_UNAVAILABLE"), "server_error", "DB_UNAVAILABLE"),
        (502, "not json", "server_error", None),
    ],
)
def test_outcome_for_responses(status: int, body, outcome: str, code: str | None) -> None:
    async def go() -> http.Result:
        def handler(request: httpx2.Request) -> httpx2.Response:
            if isinstance(body, str):
                return httpx2.Response(status, text=body)
            return httpx2.Response(status, json=body)

        async with mock_client(handler) as c:
            return await http.send(c, "POST", "http://x/api/transfers", {}, {"a": 1})

    r = asyncio.run(go())
    assert (r.outcome, r.http_status, r.error_code) == (outcome, status, code)


@pytest.mark.parametrize(
    ("exc", "outcome"),
    [
        (httpx2.ReadTimeout, "timeout"),
        (httpx2.PoolTimeout, "timeout"),
        (httpx2.ConnectTimeout, "timeout"),
        (httpx2.ConnectError, "conn_error"),
        (httpx2.RemoteProtocolError, "conn_error"),
    ],
)
def test_outcome_for_exceptions(exc: type[Exception], outcome: str) -> None:
    async def go() -> http.Result:
        def handler(request: httpx2.Request) -> httpx2.Response:
            raise exc("boom", request=request)

        async with mock_client(handler) as c:
            return await http.send(c, "GET", "http://x/api/accounts/1", {}, None)

    r = asyncio.run(go())
    assert (r.outcome, r.http_status, r.error_code) == (outcome, None, exc.__name__)


def test_real_connect_error_has_no_send_time() -> None:
    async def go() -> http.Result:
        async with http.make_client() as c:
            # Port 9 on loopback: nothing listens, the connect is refused.
            return await http.send(c, "GET", "http://127.0.0.1:9/x", {}, None)

    r = asyncio.run(go())
    assert r.outcome == "conn_error" and r.error_code == "ConnectError" and r.sent_mono_ns is None


def test_real_read_timeout_is_timeout() -> None:
    async def go() -> http.Result:
        async with Stub(delay_s=1.0) as stub:
            async with httpx2.AsyncClient(timeout=httpx2.Timeout(0.2), trust_env=False) as c:
                return await http.send(c, "GET", stub.url("/x"), {}, None)

    r = asyncio.run(go())
    assert r.outcome == "timeout" and r.error_code == "ReadTimeout" and r.sent_mono_ns is not None


def test_pool_timeout_is_timeout_with_no_send_time() -> None:
    async def go() -> list[http.Result]:
        async with Stub(delay_s=0.6) as stub:
            transport = httpx2.AsyncHTTPTransport(retries=0, limits=httpx2.Limits(max_connections=1))
            async with httpx2.AsyncClient(timeout=httpx2.Timeout(1.0, pool=0.2), transport=transport, trust_env=False) as c:
                return await asyncio.gather(*(http.send(c, "GET", stub.url("/x"), {}, None) for _ in range(2)))

    results = asyncio.run(go())
    outcomes = sorted((r.outcome, r.error_code, r.sent_mono_ns is None) for r in results)
    assert outcomes == [("ack", None, False), ("timeout", "PoolTimeout", True)]


def test_trace_stamp_counts_pool_wait_as_lag() -> None:
    """Three requests at once through a 2-connection pool to a server that takes
    DELAY to reply: the third waits for a connection, so its send stamp must
    come about one reply time after it was started."""
    delay = 0.5

    async def go() -> tuple[int, list[http.Result]]:
        async with Stub(delay_s=delay) as stub:
            transport = httpx2.AsyncHTTPTransport(retries=0, limits=httpx2.Limits(max_connections=2))
            async with httpx2.AsyncClient(timeout=httpx2.Timeout(5.0), transport=transport, trust_env=False) as c:
                started = time.monotonic_ns()
                results = await asyncio.gather(*(http.send(c, "GET", stub.url(f"/x/{i}"), {}, None) for i in range(3)))
                return started, list(results)

    started, results = asyncio.run(go())
    waits = sorted((r.sent_mono_ns - started) / 1e9 for r in results)  # type: ignore[operator]
    assert all(r.outcome == "ack" for r in results)
    assert waits[0] < 0.2 and waits[1] < 0.2
    assert delay * 0.8 <= waits[2] <= delay * 2.5
    for r in results:
        # The reply delay is service time: it lies between the send stamp and done.
        assert (r.done_mono_ns - r.sent_mono_ns) / 1e9 >= delay * 0.8  # type: ignore[operator]


def test_client_settings_are_read_back_from_the_live_client() -> None:
    async def go():
        async with http.make_client() as c:
            return http.read_back(c)

    cs = asyncio.run(go())
    assert cs.timeout.model_dump() == {
        "connect": 10.0, "read": 10.0, "write": 10.0, "pool": 10.0, "semantics": "per phase, not a total deadline",
    }
    assert (cs.max_connections, cs.max_keepalive_connections, cs.retries, cs.trust_env) == (500, 100, 0, False)
    assert cs.keepalive_expiry_s is not None and cs.keepalive_expiry_s < cs.server_keepalive_s / 2
    assert cs.server_keepalive_s == s.SERVER_KEEPALIVE_S


def test_unexpected_exception_keeps_its_class_name() -> None:
    async def go() -> http.Result:
        def handler(request: httpx2.Request) -> httpx2.Response:
            raise RuntimeError("bug")

        async with mock_client(handler) as c:
            return await http.send(c, "GET", "http://x/api/accounts/1", {}, None)

    r = asyncio.run(go())
    assert (r.outcome, r.error_code) == ("conn_error", "RuntimeError")
    assert http.is_unexpected_exception(r.outcome, r.error_code)
    for code in ("ConnectError", "RemoteProtocolError", "ReadError"):
        assert not http.is_unexpected_exception("conn_error", code)
    assert not http.is_unexpected_exception("timeout", "CancelledAtRunEnd")
    assert not http.is_unexpected_exception("ack", None)
