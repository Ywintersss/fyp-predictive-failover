"""The evaluation runs, loaded once (Stop D; decision taken alone: one loader
for classify, report and plots, so each reads the same numbers).

A session is a matrix file docs/evidence/matrix/<session>.jsonl (one line per
harness run, scenario-run.sh step 7). For each line, the run folder
docs/evidence/runs/<run_id>/ is loaded with load_run() and analysed with
cli.analyse(), so injection, outcome, metrics and validity are the same as
`fyp-analysis run` gives. Calibration scenarios (cal-steady, cal-fc) are not
evaluation runs (D302) and are skipped here.

Per run it also keeps: the rescored trace (replay.py), the freeze and thaw
stamps, the first act line and every action_result, the row-id result (item
140), the failed transfers by status and code, the target pod and zone, and
the steady medians before injection (raw signals and the client-side mean,
phase 6 correction 32.1's method).
"""

from __future__ import annotations

import json
import re
import statistics
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from . import replay
from .cli import analyse
from .load import Run, load_run, signal_value
from .outcome import failed_transfers

EVAL_SCENARIOS = ("slow-recovers", "slow-then-crash", "crash", "blip")
FAILS = ("slow-then-crash", "crash")  # the scenarios expected failed (plan 6.1)
STEADY_FROM_T_S = 30.0


@dataclass
class RunInfo:
    session: str
    run_id: str
    scenario: str
    arm: str
    theta: float
    status: str  # the harness's: ok or discarded
    reasons: list[str]
    analysis: dict[str, Any]
    run: Run
    trace: replay.Trace | None
    target: dict[str, Any] | None
    freeze_before_t_s: float | None
    thaw_t_s: float | None
    kill_t_s: float | None
    acts: list[dict[str, Any]]
    action_results: list[dict[str, Any]]
    history_in_run: list[dict[str, Any]]
    row_ids: dict[str, Any] | None
    failed_by_code: dict[str, int]
    steady: dict[str, Any]
    excluded: str | None = None  # why this run feeds no cell
    flags: list[str] = field(default_factory=list)

    @property
    def inj_t_s(self) -> float | None:
        inj = self.analysis.get("injection")
        return inj["t_s"] if inj else None

    @property
    def outcome(self) -> str | None:
        return (self.analysis.get("outcome") or {}).get("outcome")

    @property
    def detection(self) -> dict[str, Any] | None:
        """A reference's D301 detection. A treat run's is correction 31.2's:
        D301 on the first promotion its act did not cause, None for "no
        reactive detection"."""
        o = self.analysis.get("outcome") or {}
        if "treat_detection" in o:
            return o["treat_detection"].get("detection")
        return o.get("detection") or o.get("detection_if_read_as_reference")

    @property
    def treat_detection(self) -> dict[str, Any] | None:
        return (self.analysis.get("outcome") or {}).get("treat_detection")

    @property
    def detection_t_s(self) -> float | None:
        d = self.detection
        return d["t_s"] if d else None

    @property
    def valid(self) -> bool | None:
        return (self.analysis.get("validity") or {}).get("pass")

    @property
    def fault_class(self) -> str:
        return self.scenario


def _matrix(evidence: Path, session: str) -> list[dict[str, Any]]:
    p = evidence / "matrix" / f"{session}.jsonl"
    with open(p, encoding="utf-8") as fh:
        return [json.loads(x) for x in fh if x.strip()]


def _steady(run: Run, inj_t_s: float | None, names: tuple[str, ...]) -> dict[str, Any]:
    """Raw medians over the non-stale evaluations before injection (correction
    20), and the client-side mean transfer latency (phase 6 correction 32.1's
    method, p7-s5.md 10.1) over the evaluations with 30 <= t_s < injection."""
    if inj_t_s is None:
        return {}
    before = [x for x in run.lines if x.get("t_s") is not None and x["t_s"] < inj_t_s]
    res: dict[str, Any] = {}
    for n in names:
        vals = [v for v in (signal_value(x, n) for x in before) if v is not None]
        res[n] = {"median_s": statistics.median(vals) if vals else None, "n": len(vals)}
    t0 = run.manifest["clocks"]["schedule_start_mono_ns"] if run.manifest else None
    if t0 is None or run.acks_path is None:
        return res
    acks = sorted(
        ((r["done_mono_ns"] - t0) / 1e9, (r["done_mono_ns"] - r["sent_mono_ns"]) / 1e6)
        for r in run.rows()
        if r.get("op") == "transfer" and r.get("outcome") == "ack" and r.get("done_mono_ns") and r.get("sent_mono_ns")
    )
    means = []
    for x in before:
        if x["t_s"] < STEADY_FROM_T_S:
            continue
        w = [d for t, d in acks if x["t_s"] - 30 < t <= x["t_s"]]
        if w:
            means.append(statistics.fmean(w))
    res["client_mean_ms"] = {
        "median": statistics.median(means) if means else None,
        "n": len(means),
        "min": min(means) if means else None,
        "max": max(means) if means else None,
    }
    return res


def _row_ids(run: Run) -> dict[str, Any] | None:
    if run.row_ids_dir is None:
        return None
    with open(run.row_ids_dir / "result.json", encoding="utf-8") as fh:
        return json.load(fh)


def _by_code(run: Run) -> dict[str, int]:
    by: dict[str, int] = {}
    for f in failed_transfers(run):
        k = f"{f['http_status']} {f['error_code']}"
        by[k] = by.get(k, 0) + 1
    return dict(sorted(by.items(), key=lambda kv: (-kv[1], kv[0])))


def load_info(evidence: Path, session: str, m: dict[str, Any]) -> RunInfo:
    rid = m["run_id"]
    run_dir = evidence / "runs" / rid
    run = load_run(run_dir)
    a = analyse(str(run_dir))
    inj = a.get("injection")
    det = (a.get("outcome") or {}).get("detection")
    if det is None:
        det = (a.get("outcome") or {}).get("detection_if_read_as_reference")
    out = (a.get("outcome") or {}).get("outcome")
    tr = None
    if inj and inj.get("judged") and run.params:
        # Replay stops at detection only in a failed reference (plan 3.3 item 3).
        tr = replay.trace(rid, run.lines, run.params, inj["t_s"], det["t_s"] if (det and out == "failed") else None)
    fz = run.freeze.get("freeze_before")
    th = run.freeze.get("thaw_before")
    kb = run.freeze.get("kill_before")
    acts = [x for x in run.lines if x.get("decision") == "act"]
    ars = [x for x in run.lines if x.get("decision") == "action_result"]
    hist = []
    span = run.send_span_wall_ns()
    for h in run.history or []:
        if h.stamp is not None and span and span[0] <= h.stamp.wall_ns <= span[1]:
            hist.append({"tl": h.tl, "new_leader": h.new_leader, "t_s": h.stamp.t_s, "timestamp": h.timestamp})
    info = RunInfo(
        session=session,
        run_id=rid,
        scenario=m["scenario"],
        arm=m["arm"],
        theta=float(m["theta"]),
        status=m.get("status", "?"),
        reasons=m.get("reasons") or [],
        analysis=a,
        run=run,
        trace=tr,
        target=(run.record or {}).get("target"),
        freeze_before_t_s=fz.t_s if fz else None,
        thaw_t_s=th.t_s if th else None,
        kill_t_s=kb.t_s if kb else None,
        acts=acts,
        action_results=ars,
        history_in_run=hist,
        row_ids=_row_ids(run),
        failed_by_code=_by_code(run),
        steady=_steady(run, inj["t_s"] if inj else None, run.signal_names),
    )
    if info.status != "ok":
        info.excluded = f"harness status {info.status}: {info.reasons}"
    elif inj is None or not inj.get("judged"):
        info.excluded = "no judged injection"
    elif info.arm == "ref" and out is None:
        info.excluded = f"no reference outcome: {(a.get('outcome') or {}).get('reason')}"
    elif info.arm == "ref" and out == "mis-sized":
        info.excluded = "mis-sized (D300): excluded, reported with its counts"
    elif info.valid is False:
        info.excluded = "validity (D316) failed"
    if tr is not None and tr.rescore_mismatches:
        info.flags.append(f"{len(tr.rescore_mismatches)} lines where the recomputed score differs from the logged")
    return info


def is_not_a_run(m: dict[str, Any]) -> bool:
    """A matrix line that is not a run (brief correction 38.1): scenario-run.sh's
    abort record, written before a run started. It has no run_id, and a gate
    that failed twice gives the status "gate-abort: <item>". Stop D counts it
    nowhere; not_runs() lists it."""
    return not m.get("run_id") or str(m.get("status", "")).startswith("gate-abort")


def not_runs(evidence: Path, sessions: list[str]) -> list[dict[str, Any]]:
    """The abort records in the sessions' matrix files, as (session, line)."""
    return [{"session": s, **m} for s in sessions for m in _matrix(evidence, s) if is_not_a_run(m)]


def load_sessions(evidence: Path, sessions: list[str]) -> list[RunInfo]:
    out = []
    for s in sessions:
        for m in _matrix(evidence, s):
            if m.get("scenario") in EVAL_SCENARIOS and not is_not_a_run(m):
                out.append(load_info(evidence, s, m))
    return out


_CLOCK_ROW = re.compile(r"^(\S+)\s+(\S+)\s+(\S+)\s+\S+\s+([+-]?\d+\.\d+)\s+(\S+)\s+\S+$")


def clock_offsets(evidence: Path, session: str) -> dict[str, Any]:
    """The db nodes' system-time offsets from node-clock-check.sh's summaries
    (pre-runs and post-runs) in docs/evidence/<session>/: the largest absolute
    value, the error bound reported beside each lead time (plan 3.4)."""
    files = sorted((evidence / session).glob("clock-*-runs-*.txt"))
    vals, srcs = [], []
    for f in files:
        in_summary = False
        for line in f.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("== summary"):
                in_summary = True
                continue
            if in_summary:
                mm = _CLOCK_ROW.match(line.strip())
                if mm and mm.group(2) == "db":
                    vals.append(abs(float(mm.group(4))))
                elif line.startswith("probe pods") or line.startswith("evidence:"):
                    in_summary = False
        srcs.append(f.name)
    return {"max_abs_offset_s": max(vals) if vals else None, "n": len(vals), "files": srcs}
