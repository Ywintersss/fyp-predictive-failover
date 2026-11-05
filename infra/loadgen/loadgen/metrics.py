"""Prometheus metrics. No ID labels: run IDs and request IDs never become label values."""

from prometheus_client import CollectorRegistry, Counter, Gauge, Histogram

REGISTRY = CollectorRegistry(auto_describe=True)

REQUESTS = Counter(
    "loadgen_requests_total", "Requests finished, by operation and outcome.", ["op", "outcome"], registry=REGISTRY
)
SCHEDULE_LAG = Histogram(
    "loadgen_schedule_lag_seconds",
    "Send time minus scheduled time (requests whose headers were sent).",
    buckets=(0.0005, 0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0),
    registry=REGISTRY,
)
IN_FLIGHT = Gauge("loadgen_in_flight", "Requests started and not yet finished.", registry=REGISTRY)
WRITER_QUEUE_DEPTH = Gauge("loadgen_writer_queue_depth", "Records waiting for the writer.", registry=REGISTRY)
RUNS = Counter("loadgen_runs_total", "Runs ended, by end reason.", ["end_reason"], registry=REGISTRY)

for _op in ("transfer", "balance_read"):
    for _outcome in ("ack", "rejected", "server_error", "timeout", "conn_error"):
        REQUESTS.labels(op=_op, outcome=_outcome)
for _reason in ("completed", "stopped", "error"):
    RUNS.labels(end_reason=_reason)
