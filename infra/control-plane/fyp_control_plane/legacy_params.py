"""Parameter sets logged before correction 32 (write_p95, D270), kept only for
offline rescoring of old evidence (correction 33.1). Standard library only, as
score.py. The running control plane refuses these sets; load them with
Params.for_rescoring. Values as docs/checkpoints/p6-b.md section 3.
"""

from __future__ import annotations

from typing import Any

LEGACY_PARAMS: dict[str, dict[str, Any]] = {
    # Check 7 (fad9665, brief correction 17).
    "kind-placeholder-1": {
        "params_id": "kind-placeholder-1",
        "window_s": 30,
        "repl_lag": {"b": 0.005081508333333333, "c": 0.2, "w": 0.5},
        "write_p95": {"b": 0.024355830642518318, "c": 0.25, "w": 0.5},
    },
    # Check 12 (6af7f1a, correction 21 D); write_p95's c saturated (OQ69).
    "kind-placeholder-2": {
        "params_id": "kind-placeholder-2",
        "window_s": 30,
        "repl_lag": {"b": 0.005081508333333333, "c": 0.025028500000000002, "w": 0.5},
        "write_p95": {"b": 0.024355830642518318, "c": 4.863017632085429, "w": 0.5},
    },
}
