# wallet-check transfer: one T1 from seed account 1 to seed account 2, RM 1.00,
# then the stored row read back through PgBouncer's wallet_rw as wallet_writer.
# Runs inside a probe pod on the wallet-services image (infra/scripts/wallet-check.sh).
# stdin: the wallet_writer password, one line. Exit 0 only when T1 returned 201
# and the row was read back on a server where pg_is_in_recovery() is false.
import asyncio
import json
import sys
import uuid

import asyncpg
import httpx2
from wallet_contract.models.transactions import TransferCreate
from wallet_contract.seed import seed_account_id

T1_URL = "http://transaction.wallet.svc.cluster.local:8000/api/transfers"
POOL_HOST, POOL_PORT = "pgbouncer.data.svc.cluster.local", 6432


async def main() -> int:
    password = sys.stdin.readline().rstrip("\n")
    if not password:
        print("no password on stdin", file=sys.stderr)
        return 2
    transfer_id = uuid.uuid4()
    body = {
        "id": str(transfer_id),
        "from_account_id": str(seed_account_id(1)),
        "to_account_id": str(seed_account_id(2)),
        "amount": "1.00",
    }
    # Checked against the contract's own T1 model (as the server will), then sent as is.
    TransferCreate.model_validate(body)
    print(f"T1 POST {T1_URL}")
    print(f"request: {json.dumps(body, sort_keys=True)}  X-Request-Id: {transfer_id}")
    transport = httpx2.AsyncHTTPTransport(retries=0)
    async with httpx2.AsyncClient(timeout=5.0, trust_env=False, transport=transport) as client:
        response = await client.post(T1_URL, json=body, headers={"X-Request-Id": str(transfer_id)})
    print(f"status: {response.status_code}")
    print(f"body: {response.text}")

    conn = await asyncpg.connect(
        host=POOL_HOST, port=POOL_PORT, user="wallet_writer", password=password,
        database="wallet_rw", timeout=2, statement_cache_size=0,
    )
    try:
        # One transaction, so both statements run on the same server connection.
        async with conn.transaction():
            server = await conn.fetchrow("SELECT host(inet_server_addr()) AS addr, pg_is_in_recovery() AS in_recovery")
            row = await conn.fetchrow(
                "SELECT id, kind, from_account_id, to_account_id, amount, from_balance_after, created_at"
                " FROM transactions WHERE id = $1",
                transfer_id,
            )
    finally:
        await conn.close()
    print(f"read back through {POOL_HOST}:{POOL_PORT}/wallet_rw as wallet_writer:"
          f" server {server['addr']} pg_is_in_recovery={server['in_recovery']}")
    print(f"stored row: {dict(row) if row else None}")
    ok = response.status_code == 201 and row is not None and server["in_recovery"] is False
    print(f"RESULT: {'PASS' if ok else 'FAIL'}")
    return 0 if ok else 1


sys.exit(asyncio.run(main()))
