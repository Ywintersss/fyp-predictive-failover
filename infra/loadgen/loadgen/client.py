"""The HTTP client (D182) and the outcome of one request (brief 3.3).

`sent_mono_ns` is stamped by httpcore2's trace extension when the request
headers start to go out (`http11.send_request_headers.started`), so time spent
waiting for a pooled connection, or connecting, counts as schedule lag and not
as service time (brief Section 6, mistake 1). A request that never got that far
(connect failure, pool timeout) has no send time.
"""

import time
from dataclasses import dataclass
from typing import Any

import httpx2

from loadgen import settings as s
from loadgen.records import ClientSettings, Outcome, TimeoutSettings

SEND_EVENT = "http11.send_request_headers.started"
# error_code of a request still open when the end-of-run drain limit passed.
CANCELLED_AT_RUN_END = "CancelledAtRunEnd"


def is_unexpected_exception(outcome: str, error_code: str | None) -> bool:
    """A conn_error whose error_code is not an httpx2 request error: a bug in
    the generator or a library, not a network failure. Counted on its own."""
    if outcome != "conn_error" or error_code is None:
        return False
    cls = getattr(httpx2, error_code, None)
    return not (isinstance(cls, type) and issubclass(cls, httpx2.RequestError))


def make_client() -> httpx2.AsyncClient:
    """One client per run. The pool limits belong to the transport, which the client uses as given."""
    transport = httpx2.AsyncHTTPTransport(
        retries=s.RETRIES,
        limits=httpx2.Limits(
            max_connections=s.MAX_CONNECTIONS,
            max_keepalive_connections=s.MAX_KEEPALIVE_CONNECTIONS,
            keepalive_expiry=s.KEEPALIVE_EXPIRY_S,
        ),
    )
    return httpx2.AsyncClient(timeout=httpx2.Timeout(s.CLIENT_TIMEOUT_S), trust_env=s.TRUST_ENV, transport=transport)


def read_back(client: httpx2.AsyncClient) -> ClientSettings:
    """The settings the live client actually uses, for the manifest."""
    pool = getattr(getattr(client, "_transport", None), "_pool", None)
    t = client.timeout
    return ClientSettings(
        timeout=TimeoutSettings(connect=t.connect, read=t.read, write=t.write, pool=t.pool),
        max_connections=getattr(pool, "_max_connections", None),
        max_keepalive_connections=getattr(pool, "_max_keepalive_connections", None),
        keepalive_expiry_s=getattr(pool, "_keepalive_expiry", None),
        server_keepalive_s=s.SERVER_KEEPALIVE_S,
        trust_env=client.trust_env,
        retries=getattr(pool, "_retries", -1),
        http_library=f"httpx2 {httpx2.__version__}",
    )


def outcome_for_status(status: int) -> Outcome:
    """2xx ack, 4xx rejected, 5xx server_error. Anything else (1xx, 3xx) is not an
    acknowledgement and not a server failure, so it is counted as rejected."""
    if 200 <= status < 300:
        return "ack"
    if 500 <= status < 600:
        return "server_error"
    return "rejected"


def outcome_for_exception(exc: BaseException) -> Outcome:
    """httpx2 TimeoutException (PoolTimeout included) is timeout; any other failure is conn_error.
    A failure that is not an httpx2 request error keeps its class name as error_code,
    so the report can count it as an unexpected exception (is_unexpected_exception)."""
    if isinstance(exc, httpx2.TimeoutException):
        return "timeout"
    return "conn_error"


def error_code_from_body(response: httpx2.Response) -> str | None:
    """The `code` of the service's error envelope ({"error": {"code": ...}}), if there is one."""
    try:
        body = response.json()
    except ValueError:
        return None
    error = body.get("error") if isinstance(body, dict) else None
    code = error.get("code") if isinstance(error, dict) else None
    return code if isinstance(code, str) else None


@dataclass(slots=True)
class Result:
    sent_mono_ns: int | None
    sent_wall_ns: int | None
    done_mono_ns: int
    done_wall_ns: int
    outcome: Outcome
    http_status: int | None
    error_code: str | None


async def send(
    client: httpx2.AsyncClient,
    method: str,
    url: str,
    headers: dict[str, str],
    json: Any = None,
) -> Result:
    """Send one request and classify it. Never raises for a request failure."""
    sent: list[int] = []

    async def trace(event: str, info: dict[str, Any]) -> None:
        if event == SEND_EVENT and not sent:
            # Monotonic and wall read together.
            sent.append(time.monotonic_ns())
            sent.append(time.time_ns())

    status: int | None = None
    code: str | None = None
    try:
        response = await client.request(method, url, headers=headers, json=json, extensions={"trace": trace})
    except Exception as exc:  # noqa: BLE001  # every failure becomes a record, never a lost row
        outcome = outcome_for_exception(exc)
        code = type(exc).__name__
    else:
        status = response.status_code
        outcome = outcome_for_status(status)
        if outcome != "ack":
            code = error_code_from_body(response)
    done_mono = time.monotonic_ns()
    done_wall = time.time_ns()
    return Result(
        sent_mono_ns=sent[0] if sent else None,
        sent_wall_ns=sent[1] if sent else None,
        done_mono_ns=done_mono,
        done_wall_ns=done_wall,
        outcome=outcome,
        http_status=status,
        error_code=code,
    )
