# wallet-check burst [rate] [seconds]: T1 requests on a fixed schedule, then a
# reconciliation and a verdict against exit check 5's criteria 1 to 4 (D177).
# Runs inside a probe pod on the wallet-services image (infra/scripts/wallet-check.sh).
# stdin: the wallet_writer password, one line (for the before/after reads and the
# reconciliation lookups through PgBouncer's wallet_rw).
#
# One asyncio task per request, so a slow reply never delays the next send.
# httpx2 client: 5 s timeout, trust_env=False, no retries. Seed accounts come
# from a seeded shuffle of 1..1000, two per request in order, so no account is
# used twice while rate * seconds <= 500 (no row-lock waits between requests).
import asyncio
import random
import sys
import time
import uuid
from decimal import Decimal

import asyncpg
import httpx2
from wallet_contract.models.transactions import TransferCreate
from wallet_contract.seed import seed_account_id

T1_URL = "http://transaction.wallet.svc.cluster.local:8000/api/transfers"
POOL_HOST, POOL_PORT = "pgbouncer.data.svc.cluster.local", 6432
RNG_SEED = 20261104
EXPECTED_SUM = Decimal("10000000.0000")
CLEAN_TAIL_S = 20
OK_503 = {"DB_UNAVAILABLE", "UPSTREAM_UNAVAILABLE"}


async def db_connect(password: str) -> asyncpg.Connection:
    return await asyncpg.connect(
        host=POOL_HOST, port=POOL_PORT, user="wallet_writer", password=password,
        database="wallet_rw", timeout=2, statement_cache_size=0,
    )


async def totals(password: str) -> tuple[int, Decimal]:
    conn = await db_connect(password)
    try:
        async with conn.transaction():
            count = await conn.fetchval("SELECT count(*) FROM transactions")
            total = await conn.fetchval("SELECT sum(balance) FROM accounts")
    finally:
        await conn.close()
    return count, total


async def send(client, i: int, start: float, from_n: int, to_n: int, results: list) -> None:
    tid = uuid.uuid4()
    body = {"id": str(tid), "from_account_id": str(seed_account_id(from_n)),
            "to_account_id": str(seed_account_id(to_n)), "amount": "1.00"}
    TransferCreate.model_validate(body)  # the contract's T1 model, as the server checks it
    sent = time.monotonic() - start
    t0 = time.monotonic()
    status, code = None, ""
    try:
        r = await client.post(T1_URL, json=body, headers={"X-Request-Id": str(tid)})
        status = r.status_code
        if status != 201:
            try:
                code = r.json().get("error", {}).get("code", "")
            except Exception:  # noqa: BLE001  # a non-JSON body is reported as such
                code = "(non-JSON body)"
    except httpx2.TimeoutException:
        status = "TIMEOUT"
    except httpx2.TransportError as exc:
        status, code = "TRANSPORT", type(exc).__name__
    latency = (time.monotonic() - t0) * 1000
    results.append({"i": i, "id": tid, "sent": sent, "status": status, "code": code, "latency_ms": latency})
    print(f"{i:4d}  sent {sent:7.3f}s  {status!s:>9}  {code:<22} {latency:7.1f} ms", flush=True)


async def main() -> int:
    rate = float(sys.argv[1]) if len(sys.argv) > 1 else 5.0
    seconds = float(sys.argv[2]) if len(sys.argv) > 2 else 90.0
    password = sys.stdin.readline().rstrip("\n")
    if not password:
        print("no password on stdin", file=sys.stderr)
        return 2
    n = int(rate * seconds)
    order = list(range(1, 1001))
    random.Random(RNG_SEED).shuffle(order)
    pairs = [(order[(2 * i) % 1000], order[(2 * i + 1) % 1000]) for i in range(n)]
    print(f"burst: {n} T1 requests at {rate:g}/s for {seconds:g} s to {T1_URL}, RM 1.00 each, rng seed {RNG_SEED}")
    print(f"seed accounts: {'all distinct' if 2 * n <= 1000 else 'reused (more than 500 requests)'}")

    count0, sum0 = await totals(password)
    print(f"before: transactions={count0} sum(balance)={sum0}")

    results: list = []
    transport = httpx2.AsyncHTTPTransport(retries=0)
    async with httpx2.AsyncClient(timeout=5.0, trust_env=False, transport=transport) as client:
        print("   i  send time        status  code                   latency")
        start = time.monotonic()
        tasks = []
        for i in range(n):
            await asyncio.sleep(max(0.0, start + i / rate - time.monotonic()))
            tasks.append(asyncio.create_task(send(client, i, start, *pairs[i], results)))
        await asyncio.gather(*tasks)

    print("waiting 5 s before reconciling")
    await asyncio.sleep(5)
    unresolved_kinds = (500, "TIMEOUT", "TRANSPORT")
    to_check = [r for r in results if r["status"] in unresolved_kinds]
    conn = await db_connect(password)
    try:
        for r in to_check:
            found = await conn.fetchval("SELECT count(*) FROM transactions WHERE id = $1", r["id"])
            r["row"] = "present" if found else "absent"
            print(f"reconcile {r['i']:4d} {r['status']!s:>9} {r['code']:<16} id {r['id']}: row {r['row']}")
    finally:
        await conn.close()
    count1, sum1 = await totals(password)
    print(f"after:  transactions={count1} sum(balance)={sum1}")

    ok201 = [r for r in results if r["status"] == 201]
    bad = [r for r in results if r["status"] != 201]
    present = [r for r in to_check if r.get("row") == "present"]
    c1_fail = [r for r in bad if not (
        (r["status"] == 503 and r["code"] in OK_503)
        or (r["status"] == 500 and r["code"] == "INTERNAL_ERROR" and r.get("row") in ("present", "absent"))
        or (r["status"] == "TIMEOUT" and r.get("row") in ("present", "absent")))]
    tail = [r for r in results if r["sent"] >= seconds - CLEAN_TAIL_S]
    c2_fail = [r for r in tail if r["status"] != 201]
    verdicts = {
        "1 every non-201 is 503 DB_UNAVAILABLE/UPSTREAM_UNAVAILABLE, or a reconciled 500 INTERNAL_ERROR or timeout":
            not c1_fail,
        f"2 every request sent in the last {CLEAN_TAIL_S} s returned 201": not c2_fail,
        f"3 sum(balance) {EXPECTED_SUM} before and after": sum0 == EXPECTED_SUM and sum1 == EXPECTED_SUM,
        "4 transactions count delta == 201s + reconciled rows present": count1 - count0 == len(ok201) + len(present),
    }
    by = {}
    for r in results:
        key = f"{r['status']} {r['code']}".strip()
        by[key] = by.get(key, 0) + 1
    print(f"responses: {dict(sorted(by.items(), key=lambda kv: str(kv[0])))}")
    print(f"count delta {count1 - count0} = 201s {len(ok201)} + reconciled present {len(present)}?")
    if bad:
        print(f"non-201 window (send times, kind timing, not a measurement): "
              f"{min(r['sent'] for r in bad):.3f}s to {max(r['sent'] for r in bad):.3f}s, {len(bad)} request(s)")
    for name, ok in verdicts.items():
        print(f"criterion {name}: {'ok' if ok else 'FAIL'}")
    for r in c1_fail:
        print(f"  criterion 1 failure: request {r['i']} {r['status']} {r['code']} row={r.get('row')}")
    for r in c2_fail:
        print(f"  criterion 2 failure: request {r['i']} sent {r['sent']:.3f}s {r['status']} {r['code']}")
    print("criterion 5 (pod UIDs and restart counts) is checked by wallet-check.sh on the host;"
          " criterion 6 is a following routing-check.sh pgbouncer")
    passed = all(verdicts.values())
    print(f"RESULT: {'PASS' if passed else 'FAIL'}")
    return 0 if passed else 1


sys.exit(asyncio.run(main()))
