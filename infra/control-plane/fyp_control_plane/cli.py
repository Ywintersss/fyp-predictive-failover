"""fyp-cp: the control plane's command line (brief 4.2 item 8).

  fyp-cp serve
  fyp-cp ctl status
  fyp-cp ctl config <log|act> <threshold>
  fyp-cp ctl arm <run_id>
  fyp-cp ctl disarm
  fyp-cp self-check

ctl talks to the server in the same pod at 127.0.0.1:8080 (cp-ctl.sh runs it
with kubectl exec) and prints the JSON it gets. Its exit is 0 on a 2xx, 1
otherwise. ctl and self-check use the standard library only.
"""

from __future__ import annotations

import argparse
import importlib.metadata
import importlib.util
import json
import logging
import platform
import sys
import urllib.error
import urllib.request
from typing import Any

from fyp_control_plane import settings as s

PINS = {"starlette": "1.7.0", "uvicorn": "0.54.0", "httpx2": "2.13.1", "prometheus-client": "0.26.0"}


def _serve(_: argparse.Namespace) -> int:
    import uvicorn

    from fyp_control_plane.server import create_app

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    uvicorn.run(
        create_app(s.Settings.from_env()),
        host="0.0.0.0",  # noqa: S104 - the scrape job and the probes reach it through the Service
        port=s.SERVER_PORT,
        loop="asyncio",  # never uvloop
        http="h11",
        workers=1,
        access_log=False,
        lifespan="on",
    )
    return 0


def control(method: str, path: str, body: Any = None, timeout: float = 30.0) -> tuple[int, Any]:
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(f"{s.CONTROL_URL}{path}", data=data, method=method,
                                 headers={"Content-Type": "application/json"})
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # never a proxy
    try:
        with opener.open(req, timeout=timeout) as r:
            raw, status = r.read(), r.status
    except urllib.error.HTTPError as exc:
        raw, status = exc.read(), exc.code
    try:
        return status, json.loads(raw)
    except ValueError:
        return status, raw.decode(errors="replace")


def _ctl(a: argparse.Namespace) -> int:
    if a.what == "status":
        status, data = control("GET", "/status")
    elif a.what == "config":
        if len(a.args) != 2:
            print("usage: fyp-cp ctl config <log|act> <threshold>", file=sys.stderr)
            return 2
        try:
            threshold = float(a.args[1])
        except ValueError:
            print(f"threshold must be a number, got {a.args[1]!r}", file=sys.stderr)
            return 2
        status, data = control("PUT", "/config", {"mode": a.args[0], "threshold": threshold})
    elif a.what == "arm":
        if len(a.args) != 1:
            print("usage: fyp-cp ctl arm <run_id>", file=sys.stderr)
            return 2
        status, data = control("POST", "/arm", {"run_id": a.args[0]})
    else:
        status, data = control("POST", "/disarm")
    print(json.dumps({"http_status": status, "body": data}, sort_keys=True))
    return 0 if 200 <= status < 300 else 1


def self_check() -> tuple[bool, dict[str, Any]]:
    report: dict[str, Any] = {
        "python": platform.python_version(),
        "machine": platform.machine(),
        "fyp_control_plane": importlib.metadata.version("fyp-control-plane"),
        "uvloop_importable": importlib.util.find_spec("uvloop") is not None,
    }
    for name in PINS:
        try:
            report[name] = importlib.metadata.version(name)
        except importlib.metadata.PackageNotFoundError:
            report[name] = None
    try:
        import fyp_control_plane.score  # noqa: F401
        import fyp_control_plane.server  # noqa: F401

        report["imports"] = True
    except Exception as exc:  # noqa: BLE001 - reported, not raised
        report["imports"] = f"{type(exc).__name__}: {exc}"
    failed = [k for k, v in PINS.items() if report[k] != v]
    if not report["python"].startswith("3.13."):
        failed.append("python")
    if report["uvloop_importable"]:
        failed.append("uvloop")
    if report["imports"] is not True:
        failed.append("imports")
    report["failed"] = failed
    report["ok"] = not failed
    return not failed, report


def _self_check(_: argparse.Namespace) -> int:
    ok, report = self_check()
    print(json.dumps(report, sort_keys=True))
    return 0 if ok else 1


def parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="fyp-cp", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("serve").set_defaults(func=_serve)
    c = sub.add_parser("ctl")
    c.add_argument("what", choices=["status", "config", "arm", "disarm"])
    c.add_argument("args", nargs="*")
    c.set_defaults(func=_ctl)
    sub.add_parser("self-check").set_defaults(func=_self_check)
    return p


def main(argv: list[str] | None = None) -> int:
    args = parser().parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    sys.exit(main())
