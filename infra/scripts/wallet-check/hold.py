# wallet-check hold [seconds]: one held asyncpg connection to PgBouncer's wallet_ro
# as wallet_reader, queried every 0.25 s (D177, exit check 4).
# Runs inside a probe pod on the wallet-services image (infra/scripts/wallet-check.sh).
# stdin: the wallet_reader password, one line.
#
# Through PgBouncer in transaction mode the client connection is not tied to one
# server connection: when HAProxy cuts PgBouncer's server connection, this client
# sees a query error and keeps its connection. A query error is printed and the
# same connection is used again; only if the connection itself is closed is
# RECONNECT printed and a new one opened. It never stops at the first error.
import asyncio
import sys
import time

import asyncpg

POOL_HOST, POOL_PORT = "pgbouncer.data.svc.cluster.local", 6432
INTERVAL = 0.25
QUERY = "SELECT clock_timestamp()::text AS ts, host(inet_server_addr()) AS addr, pg_is_in_recovery() AS in_recovery"


async def connect(password: str) -> asyncpg.Connection:
    return await asyncpg.connect(
        host=POOL_HOST, port=POOL_PORT, user="wallet_reader", password=password,
        database="wallet_ro", timeout=2, statement_cache_size=0,
    )


def describe(exc: BaseException) -> str:
    return f"{type(exc).__name__} sqlstate={getattr(exc, 'sqlstate', None)}"


async def main() -> int:
    seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 90.0
    password = sys.stdin.readline().rstrip("\n")
    if not password:
        print("no password on stdin", file=sys.stderr)
        return 2
    counts = {"true": 0, "false": 0, "errors": 0, "reconnects": 0}
    first_false = last_false = None
    # Every server address that answered before the first `false`, in order seen.
    # Exit check 4 needs exactly one: the replica that will be promoted.
    before_false: list[str] = []
    print(f"hold: {POOL_HOST}:{POOL_PORT}/wallet_ro as wallet_reader, every {INTERVAL} s for {seconds:g} s")
    print("columns: elapsed (monotonic), clock_timestamp() on the server, server address, pg_is_in_recovery()")
    conn = await connect(password)
    start = time.monotonic()
    first = True
    tick = 0
    while True:
        due = start + tick * INTERVAL
        if due - start > seconds:
            break
        await asyncio.sleep(max(0.0, due - time.monotonic()))
        tick += 1
        elapsed = time.monotonic() - start
        if conn is None or conn.is_closed():
            print(f"{elapsed:8.3f}s  RECONNECT", flush=True)
            counts["reconnects"] += 1
            try:
                conn = await connect(password)
            except Exception as exc:  # noqa: BLE001  # the failure is the observation
                conn = None
                counts["errors"] += 1
                print(f"{elapsed:8.3f}s  ERROR (connect) {describe(exc)}", flush=True)
                continue
        try:
            row = await conn.fetchrow(QUERY, timeout=2)
        except Exception as exc:  # noqa: BLE001  # the failure is the observation
            counts["errors"] += 1
            print(f"{elapsed:8.3f}s  ERROR {describe(exc)}", flush=True)
            continue
        if first:
            print(f"first server address: {row['addr']}", flush=True)
            first = False
        flag = "true" if row["in_recovery"] else "false"
        if first_false is None and flag == "true" and row["addr"] not in before_false:
            before_false.append(row["addr"])
        counts[flag] += 1
        if flag == "false":
            first_false = elapsed if first_false is None else first_false
            last_false = elapsed
        print(f"{elapsed:8.3f}s  {row['ts']}  {row['addr']}  {flag}", flush=True)
    if conn is not None and not conn.is_closed():
        await conn.close()
    span = f"{last_false - first_false:.3f} s" if first_false is not None else "n/a (no false answers)"
    print(f"counts: true={counts['true']} false={counts['false']} errors={counts['errors']} reconnects={counts['reconnects']}")
    print(f"first-to-last false: {span}  (kind timing, not a measurement)")
    label = "before the first false" if first_false is not None else "(no false answers, so all answers)"
    print(f"distinct server addresses {label}: {len(before_false)}: {' '.join(before_false) or 'none'}")
    return 0


sys.exit(asyncio.run(main()))
