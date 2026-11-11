"""Settings of the Load Generator (D182, D184).

Only what may differ between environments is read from the environment:
the two target URLs, the run folder and the image revision. The client
settings are register values and are fixed here.
"""

import os
from dataclasses import dataclass
from pathlib import Path
from typing import Final

# Register values (D182). Not read from the environment.
CLIENT_TIMEOUT_S: Final = 10.0
MAX_CONNECTIONS: Final = 500
MAX_KEEPALIVE_CONNECTIONS: Final = 100
# The services run uvicorn with its default keep-alive (they do not set
# timeout_keep_alive), which is 5 s in uvicorn 0.54.0. The client must drop
# an idle connection well before the server does (brief Section 6, mistake 4).
SERVER_KEEPALIVE_S: Final = 5.0
KEEPALIVE_EXPIRY_S: Final = 2.0
RETRIES: Final = 0
TRUST_ENV: Final = False

TRANSFER_SHARE: Final = 0.7
SERVER_HOST: Final = "0.0.0.0"  # noqa: S104  # the pod's only interface; the chart decides exposure
SERVER_PORT: Final = 8080
CONTROL_URL: Final = f"http://127.0.0.1:{SERVER_PORT}"

DEFAULT_TRANSFER_URL: Final = "http://transaction.wallet.svc.cluster.local:8000/api/transfers"
# {account_id} is replaced by the account's UUID (Q2 on the Query Service, D202).
# LOADGEN_READ_URL overrides it.
DEFAULT_READ_URL: Final = "http://query.wallet.svc.cluster.local:8000/api/query/accounts/{account_id}"
DEFAULT_RUNS_DIR: Final = "/runs"

# Writer: drain the queue about once a second (D111).
WRITER_INTERVAL_S: Final = 1.0
# Lead between the start manifest and the first slot, so writing the
# manifest never makes the first requests late.
START_LEAD_NS: Final = 100_000_000


@dataclass(frozen=True)
class Settings:
    transfer_url: str = DEFAULT_TRANSFER_URL
    read_url: str = DEFAULT_READ_URL
    runs_dir: Path = Path(DEFAULT_RUNS_DIR)
    revision: str = "unknown"
    writer_interval_s: float = WRITER_INTERVAL_S

    @classmethod
    def from_env(cls) -> "Settings":
        read_url = os.environ.get("LOADGEN_READ_URL", DEFAULT_READ_URL)
        if "{account_id}" not in read_url:
            raise ValueError("LOADGEN_READ_URL must contain {account_id}")
        return cls(
            transfer_url=os.environ.get("LOADGEN_TRANSFER_URL", DEFAULT_TRANSFER_URL),
            read_url=read_url,
            runs_dir=Path(os.environ.get("LOADGEN_RUNS_DIR", DEFAULT_RUNS_DIR)),
            revision=os.environ.get("LOADGEN_REVISION") or "unknown",
        )
