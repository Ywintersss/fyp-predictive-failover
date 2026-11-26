"""Settings from the environment and the parameter file (brief P6 4.2, 4.3).

The chart sets every variable; the defaults are the kind values so the
program can be run by hand. Nothing environment-specific is in code (P4).
"""

from __future__ import annotations

import json
import os
import re
from collections.abc import Mapping
from dataclasses import dataclass

from fyp_control_plane.score import Params

MODES = ("log", "act")  # recommend: not built (D264 stretch, brief 4.2 item 7)
RUN_ID_RE = re.compile(r"^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$")  # loadgen's format, loadgen-run.sh

INTERVAL_S = 5.0          # D96
STALE_AGE_S = 10.0        # two scrape intervals (D260)
PROM_TIMEOUT_S = 2.0      # brief 4.2 item 2
CLUSTER_BUDGET_S = 2.0    # brief correction 9
CLUSTER_MEMBER_S = 1.0
SEND_TIMEOUT_S = 5.0      # D271
SCHEDULE_AHEAD_S = 2.0    # D271
CONFIRM_POLL_S = 1.0
CONFIRM_WINDOW_S = 15.0   # D271
COOLDOWN_S = 120.0        # D263
SERVER_PORT = 8080
CONTROL_URL = f"http://127.0.0.1:{SERVER_PORT}"
LOCAL_CLIENTS = ("127.0.0.1", "::1")


class SettingsError(ValueError):
    pass


@dataclass(frozen=True)
class Settings:
    prometheus_url: str
    patroni_members: tuple[str, ...]
    patroni_service: str
    patroni_port: int
    data_dir: str
    params: Params
    startup_mode: str
    startup_threshold: float

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> Settings:
        e = os.environ if env is None else env
        members = tuple(m.strip() for m in e.get("CP_PATRONI_MEMBERS", "patroni-0,patroni-1,patroni-2").split(",") if m.strip())
        if not members:
            raise SettingsError("CP_PATRONI_MEMBERS is empty")
        path = e.get("CP_PARAMS_FILE", "/etc/control-plane/params.json")
        try:
            with open(path, encoding="utf-8") as fh:
                params = Params.from_dict(json.load(fh))
        except OSError as exc:
            raise SettingsError(f"cannot read the parameter file {path}: {exc}") from exc
        mode = e.get("CP_STARTUP_MODE", "log")
        threshold = parse_threshold(e.get("CP_STARTUP_THRESHOLD", "1.0"))
        if mode not in MODES:
            raise SettingsError(f"CP_STARTUP_MODE must be one of {MODES}, got {mode!r}")
        return cls(
            prometheus_url=e.get("CP_PROMETHEUS_URL", "http://prometheus.monitoring.svc.cluster.local:9090").rstrip("/"),
            patroni_members=members,
            patroni_service=e.get("CP_PATRONI_SERVICE", "patroni.data.svc.cluster.local"),
            patroni_port=int(e.get("CP_PATRONI_PORT", "8008")),
            data_dir=e.get("CP_DATA_DIR", "/data"),
            params=params,
            startup_mode=mode,
            startup_threshold=threshold,
        )

    def member_url(self, member: str) -> str:
        return f"http://{member}.{self.patroni_service}:{self.patroni_port}"


def parse_threshold(v: object) -> float:
    """A threshold between 0 and 1 inclusive (D261); anything else is refused."""
    if isinstance(v, bool):
        raise SettingsError("threshold must be a number between 0 and 1")
    try:
        t = float(v)  # type: ignore[arg-type]
    except (TypeError, ValueError) as exc:
        raise SettingsError(f"threshold must be a number between 0 and 1, got {v!r}") from exc
    if not 0.0 <= t <= 1.0:
        raise SettingsError(f"threshold must be between 0 and 1, got {t}")
    return t
