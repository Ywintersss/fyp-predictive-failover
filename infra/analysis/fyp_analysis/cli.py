"""fyp-analysis (brief P7 2.2.7).

    fyp-analysis run <folder> [--ev PREFIX] [--fault-file F]... [--floor N]
                     [--validity-params FILE] [--ceiling C] [--mis-size-guard on|off]
        prints injection, outcome, metrics and validity as JSON. Validity
        (brief correction 1) scales the 6 evaluations before injection with
        the run's own parameter set, or with --validity-params (a JSON
        parameter set, or a calibrate output's "params"), against the ceiling
        (default 0.1).
    fyp-analysis matrix --session S [--session S]... [--out-md F] [--out-json F]
        Stop D: replay, cells, checks and the Chapter 5 tables over the
        sessions' matrix files (docs/evidence/matrix/<S>.jsonl).
    fyp-analysis pair --session S...    the live runs' replay checks, as JSON.
    fyp-analysis plot --session S... --out DIR    per-run plots and the curve.
    fyp-analysis calibrate --steady <run>... --fc <run>... [--out FILE]
                     [--params-id ID] [--fault-file RUN=F]...
        writes the calibration file (default calibration.json) and prints it.
    fyp-analysis ghost <folder> --ghost-id <scenario>-<arm> --out FILE [--pack F]
        demo console: one recorded run (GhostRun, plan 4.4 and 12) to FILE;
        prints a summary (milestones on t_s, checks, size, sha256) as JSON.

A run is a run folder (docs/evidence/runs/<run_id>/). Its ${EV} siblings are
found through ${EV}.txt; fault-driver files with no run id in their names are
given with --fault-file (for calibrate, as <run_id or folder name>=<path>).
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any

from . import validity
from .calibrate import calibrate
from .injection import inject
from .load import load_run
from .metrics import metrics
from .outcome import outcome


def analyse(
    folder: str,
    ev: str | None = None,
    fault_files: list[str] | None = None,
    floor: int = 0,
    validity_params: dict[str, Any] | None = None,
    ceiling: float = validity.DEFAULT_CEILING,
    mis_size_guard: str | None = None,
) -> dict[str, Any]:
    run = load_run(folder, ev=ev, fault_files=fault_files or [])
    inj = inject(run)
    out = outcome(run, inj, floor=floor, mis_size_guard=mis_size_guard)
    res: dict[str, Any] = {
        "run_id": run.run_id,
        "run_dir": str(run.run_dir),
        "ev": str(run.ev) if run.ev else None,
        "params": run.params,
        "params_source": run.params_source,
        "signals": list(run.signal_names),
        "lines": len(run.lines),
        "lines_by_t_s_method": _count(run.lines),
        "scenario": run.scenario,
        "freeze": {
            k: run.fault_kv.get(k) for k in ("kind", "role_at_freeze", "target_pod", "fault_leader", "exit_code")
        }
        if run.fault_kv
        else None,
        "missing": run.missing,
        "injection": inj.to_dict() if inj else None,
        "outcome": out,
        "metrics": metrics(run, inj, out),
    }
    vp = validity_params or run.params
    if inj is None:
        res["validity"] = {"pass": None, "reason": "no injection"}
    elif not inj.judged:
        res["validity"] = {"pass": None, "reason": "injection placed by the anchor: not judged (rule 6.2)"}
    elif vp is None:
        res["validity"] = {
            "pass": None,
            "reason": "no parameter set (the run's own is missing; give --validity-params)",
        }
    else:
        res["validity"] = validity.check(run.lines, inj.t_s, vp, ceiling=ceiling)
        res["validity"]["params_source"] = "--validity-params" if validity_params else run.params_source
    return res


def _count(lines: list[dict[str, Any]]) -> dict[str, int]:
    c: dict[str, int] = {}
    for x in lines:
        k = x.get("t_s_method") or "none"
        c[k] = c.get(k, 0) + 1
    return c


def _fault_map(items: list[str]) -> dict[str, list[str]]:
    m: dict[str, list[str]] = {}
    for it in items:
        k, _, v = it.partition("=")
        if not v:
            raise SystemExit(f"--fault-file for calibrate is <run>=<path>, got {it!r}")
        m.setdefault(k, []).append(v)
    return m


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="fyp-analysis")
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run", help="injection, outcome, metrics and validity of one run, as JSON")
    r.add_argument("folder")
    r.add_argument("--ev")
    r.add_argument("--fault-file", action="append", default=[])
    r.add_argument("--floor", type=int, default=0)
    r.add_argument("--validity-params")
    r.add_argument("--ceiling", type=float, default=validity.DEFAULT_CEILING)
    r.add_argument(
        "--mis-size-guard",
        choices=("on", "off"),
        help="override the run's scenario.yaml (brief correction 5); default: the file's key, else on",
    )
    c = sub.add_parser("calibrate", help="the calibration figures from steady and Fc runs")
    c.add_argument("--steady", nargs="+", required=True)
    c.add_argument("--fc", nargs="+", required=True)
    c.add_argument("--out", default="calibration.json")
    c.add_argument("--params-id", default="calibration-draft")
    c.add_argument("--fault-file", action="append", default=[])
    g = sub.add_parser("ghost", help="one recorded run for the demo console (GhostRun), as JSON")
    g.add_argument("folder")
    g.add_argument("--ghost-id", required=True, help="<scenario>-<arm>, e.g. slow-then-crash-reactive")
    g.add_argument("--out", required=True)
    g.add_argument("--pack", default=None, help="default: the repository's docs/writeup/results-pack.md")
    for name in ("matrix", "pair", "plot"):
        p = sub.add_parser(name, help=f"Stop D: {name}")
        p.add_argument("--session", action="append", required=True)
        p.add_argument("--evidence", default=None, help="default: the repository's docs/evidence")
        if name == "matrix":
            p.add_argument("--out-md")
            p.add_argument("--out-json")
        if name == "plot":
            p.add_argument("--out", required=True)
    a = ap.parse_args(argv)

    if a.cmd in ("matrix", "pair", "plot"):
        return _stop_d(a)

    if a.cmd == "ghost":
        return _ghost(a)

    if a.cmd == "run":
        vp = None
        if a.validity_params:
            vp = json.loads(Path(a.validity_params).read_text())
            vp = vp.get("params", vp)
        res = analyse(a.folder, a.ev, a.fault_file, a.floor, vp, a.ceiling, a.mis_size_guard)
        json.dump(res, sys.stdout, indent=1, sort_keys=True, default=str)
        sys.stdout.write("\n")
        return 0

    fmap = _fault_map(a.fault_file)

    def ld(f: str):
        return load_run(f, fault_files=fmap.get(Path(f).name, []) + fmap.get(f, []))

    res = calibrate([ld(f) for f in a.steady], [ld(f) for f in a.fc], params_id=a.params_id)
    text = json.dumps(res, indent=1, sort_keys=True, default=str) + "\n"
    Path(a.out).write_text(text)
    sys.stdout.write(text)
    return 0


def _ghost(a: argparse.Namespace) -> int:
    from . import ghost

    try:
        summary = ghost.write(a.folder, a.ghost_id, a.out, a.pack or ghost.DEFAULT_PACK)
    except ghost.GhostError as e:
        sys.stderr.write(f"fyp-analysis ghost: refused: {e}\n")
        return 2
    json.dump(summary, sys.stdout, indent=1, default=str)
    sys.stdout.write("\n")
    return 0


def _stop_d(a: argparse.Namespace) -> int:
    from . import classify, plots
    from .dataset import load_sessions
    from .report import markdown, report

    ev = Path(a.evidence) if a.evidence else Path(__file__).resolve().parents[3] / "docs" / "evidence"
    runs = load_sessions(ev, a.session)
    if a.cmd == "pair":
        json.dump(classify.evaluate(runs)["checks"], sys.stdout, indent=1, default=str)
        sys.stdout.write("\n")
        return 0
    rep = report(runs, ev, a.session)
    if a.cmd == "matrix":
        md = markdown(rep)
        if a.out_md:
            Path(a.out_md).write_text(md)
        if a.out_json:
            Path(a.out_json).write_text(json.dumps(rep, indent=1, sort_keys=True, default=str) + "\n")
        if not a.out_md:
            sys.stdout.write(md)
        return 0
    out = Path(a.out)
    for r in runs:
        print(plots.run_plot(r, out / f"{r.run_id}-{r.scenario}-{r.arm}.png", ev))
    print(plots.rates_plot(rep, out / "rates.png"))
    print(plots.tradeoff_plot(rep, out / "tradeoff.png"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
