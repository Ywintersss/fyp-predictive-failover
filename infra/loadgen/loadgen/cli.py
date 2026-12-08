"""Command line (A2).

  loadgen serve
  loadgen start --seconds N --rate R --seed S --scenario NAME [--mode demo|evaluation] [--meta-stdin]
  loadgen status | stop
  loadgen self-check
  loadgen report <run_dir> [--json]
  loadgen summary --run RUN_ID --from ISO --promotion ISO|none

start, status and stop talk to the server in the same pod at 127.0.0.1:8080
(through `kubectl exec`), so a run belongs to the server, not to the terminal.
"""

import argparse
import importlib.metadata
import importlib.util
import json
import platform
import sys
from pathlib import Path
from typing import Any

from loadgen import settings as s

SEED_1_ID = "b26e716d-611b-5249-80e3-ef020da47b16"
STARLETTE = "1.7.0"


def _serve(_: argparse.Namespace) -> int:
    import uvicorn

    from loadgen.server import create_app

    uvicorn.run(
        create_app(s.Settings.from_env()),
        host=s.SERVER_HOST,
        port=s.SERVER_PORT,
        loop="asyncio",  # never uvloop
        http="h11",
        workers=1,
        access_log=False,
        lifespan="on",
    )
    return 0


def _control(method: str, path: str, body: Any = None) -> tuple[int, Any]:
    import httpx2

    with httpx2.Client(base_url=s.CONTROL_URL, timeout=10.0, trust_env=False) as c:
        r = c.request(method, path, json=body)
    try:
        data = r.json()
    except ValueError:
        data = r.text
    return r.status_code, data


def _start(a: argparse.Namespace) -> int:
    meta = None
    if a.meta_stdin:
        meta = json.loads(sys.stdin.read())
        if not isinstance(meta, dict):
            print("--meta-stdin needs a JSON object", file=sys.stderr)
            return 2
    status, data = _control(
        "POST",
        "/runs",
        {"seconds": a.seconds, "rate": a.rate, "seed": a.seed, "scenario": a.scenario, "meta": meta, "mode": a.mode},
    )
    if status != 201:
        print(f"start refused ({status}): {data}", file=sys.stderr)
        return 1
    print(data["run_id"])
    return 0


def _status(_: argparse.Namespace) -> int:
    status, data = _control("GET", "/runs/current")
    print(json.dumps(data, sort_keys=True))
    return 0 if status == 200 else 1


def _stop(_: argparse.Namespace) -> int:
    status, data = _control("POST", "/runs/current/stop")
    if status != 202:
        print(f"stop refused ({status}): {data}", file=sys.stderr)
        return 1
    print(data["run_id"])
    return 0


def self_check() -> tuple[bool, dict[str, Any]]:
    from wallet_contract.seed import seed_account_id

    from loadgen.run import contract_provenance

    contract = contract_provenance()
    report: dict[str, Any] = {
        "python": platform.python_version(),
        "machine": platform.machine(),
        "loadgen": importlib.metadata.version("fyp-loadgen"),
        "wallet_contract": contract.version,
        "wallet_contract_commit": contract.commit,
        "wallet_contract_revision": contract.requested_revision,
        "seed_account_1": str(seed_account_id(1)),
        "starlette": importlib.metadata.version("starlette"),
        "uvloop_importable": importlib.util.find_spec("uvloop") is not None,
    }
    failed = []
    if not report["python"].startswith("3.13."):
        failed.append("python")
    if report["wallet_contract"] != "0.4.0":
        failed.append("wallet_contract")
    if report["seed_account_1"] != SEED_1_ID:
        failed.append("seed_account_1")
    if report["starlette"] != STARLETTE:
        failed.append("starlette")
    if report["uvloop_importable"]:
        failed.append("uvloop")
    report["failed"] = failed
    report["ok"] = not failed
    return not failed, report


def _self_check(_: argparse.Namespace) -> int:
    ok, report = self_check()
    print(json.dumps(report, sort_keys=True))
    return 0 if ok else 1


def _report(a: argparse.Namespace) -> int:
    from loadgen.report import compute, render

    result = compute(Path(a.run_dir))
    print(json.dumps(result, sort_keys=True) if a.json else render(result))
    return 1 if result["validation_errors"] else 0


def _summary(a: argparse.Namespace) -> int:
    from loadgen.summary import SummaryError, summary_for

    try:
        result = summary_for(s.Settings.from_env().runs_dir, a.run, a.from_, a.promotion)
    except SummaryError as exc:
        print(f"summary: {exc}", file=sys.stderr)
        return 2
    print(json.dumps(result))
    return 0


def parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="loadgen")
    sub = p.add_subparsers(dest="command", required=True)
    sub.add_parser("serve").set_defaults(func=_serve)
    st = sub.add_parser("start")
    st.add_argument("--seconds", type=int, required=True)
    st.add_argument("--rate", type=int, required=True)
    st.add_argument("--seed", type=int, required=True)
    st.add_argument("--scenario", choices=["steady", "switchover"], required=True)
    st.add_argument(
        "--mode", choices=["demo", "evaluation"], default="evaluation", help="demo runs serve the live feed (D368)"
    )
    st.add_argument("--meta-stdin", action="store_true", help="read the run's meta object as JSON on stdin")
    st.set_defaults(func=_start)
    sub.add_parser("status").set_defaults(func=_status)
    sub.add_parser("stop").set_defaults(func=_stop)
    sub.add_parser("self-check").set_defaults(func=_self_check)
    rp = sub.add_parser("report")
    rp.add_argument("run_dir")
    rp.add_argument("--json", action="store_true")
    rp.set_defaults(func=_report)
    sm = sub.add_parser("summary", help="a demo run's failed transfers and MTTR estimate from its acks.jsonl")
    sm.add_argument("--run", required=True, help="run ID under the runs folder (LOADGEN_RUNS_DIR, default /runs)")
    sm.add_argument("--from", dest="from_", required=True, help="window start, ISO 8601 with Z or an offset")
    sm.add_argument("--promotion", required=True, help="promotion time, ISO 8601, or none")
    sm.set_defaults(func=_summary)
    return p


def main(argv: list[str] | None = None) -> int:
    args = parser().parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
