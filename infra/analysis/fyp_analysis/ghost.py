"""A recorded run for the demo console (demo console plan Section 12, model
Section 4.4; package C1).

    fyp-analysis ghost <run_dir> --ghost-id <scenario>-<arm> --out <file> [--pack FILE]

writes one GhostRun as JSON. Field names are the contract's (wallet_contract
v0.4.0, models/ghost.py); this package does not depend on the contract.

seconds     151 buckets, t_inj_s = k for k = -60..+90: the transfers whose done
            time (else scheduled time) lies in [inj + k, inj + k + 1). Any
            outcome other than ack is failed, as in the Load Generator's live
            feed (plan 7.2).
milestones  from injection, every one computed from the evidence:
            fault_injected    0 (injection.py: the netem-seen stamp, D313);
            act               the first control-plane line with decision "act",
                              when near-placed (classify.py's act);
            primary_frozen    issuer.txt freeze_wall_ns_before, whatever
                              role_at_freeze says (as demo-run.sh emits it);
            promotion         outcome.py's promotion row;
            first_failed_write  the done time of the first transfer sent at
                              or after injection that was not acknowledged
                              (metrics.py's MTTR start), so its gap to
                              first_ack_after_promotion is the run's MTTR;
            first_ack_after_promotion  metrics.py's end point.
run_figures this run's analysis.json, stat single_run, n 1.
pack_figures the plan's Appendix A for the scenario and arm, as the results
            pack states them (no figure is computed here). Each one's text is
            looked up in the named section of docs/writeup/results-pack.md.

The values computed here are checked against the run's analysis.json
(injection, promotion, MTTR, disruption, failed transfers in the window, the
act and the two metrics end points where analysis.json has them); any
difference refuses, and nothing is written.
"""

from __future__ import annotations

import hashlib
import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .injection import Injection, inject
from .load import NS, Run, load_run
from .metrics import first_failed_transfer, metrics
from .outcome import WINDOW_S, outcome

FROM_S = -60
TO_S = 90  # inclusive: 151 buckets
TOL = 1e-6
ARMS = {"ref": "reactive", "treat": "proactive"}
SCENARIOS = ("slow-then-crash", "slow-recovers")
PARAMS_ID = "eks-cal-1"
THETA = 0.25
DEFAULT_PACK = Path(__file__).resolve().parents[3] / "docs" / "writeup" / "results-pack.md"


class GhostError(Exception):
    """A refusal: the run, the pack or analysis.json does not agree."""


# ---------------------------------------------------------------- the pack


@dataclass(frozen=True)
class PackFigure:
    label: str
    value: float
    unit: str
    n: int
    stat: str
    section: int
    text: str  # found verbatim in the section
    shown: str  # how the value is written inside `text`
    # Further texts the label relies on, each found verbatim in its section
    # (the scenarios behind a mixed rate's n). Named in the source.
    also: tuple[tuple[int, str], ...] = ()


# The plan's Appendix A, mapped as answered on 7 Dec (C1 conflict list, answer 2
# and 3). The pack ties 76, 107 and 124 to no run in its own row, so they are
# "value i of 3".
PACK: dict[str, tuple[PackFigure, ...]] = {
    "slow-then-crash-reactive": (
        PackFigure(
            "MTTR, mean of 5 runs (19.228 to 20.234 s)",
            19.460,
            "s",
            5,
            "mean",
            2,
            "19.460 s (19.228 to 20.234), n 5",
            "19.460",
        ),
        PackFigure(
            "Failed transfers, lowest of 5 runs",
            766,
            "transfers",
            1,
            "single_run",
            2,
            "779, 783, 781, 773, 766",
            "766",
        ),
        PackFigure(
            "Failed transfers, highest of 5 runs",
            783,
            "transfers",
            1,
            "single_run",
            2,
            "779, 783, 781, 773, 766",
            "783",
        ),
    ),
    "slow-then-crash-proactive": (
        PackFigure(
            "MTTR, mean of 3 runs (2.102 to 3.094 s)",
            2.760,
            "s",
            3,
            "mean",
            7,
            "2.760 s (2.102 to 3.094), n 3",
            "2.760",
        ),
        PackFigure("Failed transfers, value 1 of 3", 76, "transfers", 1, "single_run", 7, "76, 107, 124 (0.25)", "76"),
        PackFigure(
            "Failed transfers, value 2 of 3", 107, "transfers", 1, "single_run", 7, "76, 107, 124 (0.25)", "107"
        ),
        PackFigure(
            "Failed transfers, value 3 of 3", 124, "transfers", 1, "single_run", 7, "76, 107, 124 (0.25)", "124"
        ),
        PackFigure(
            "Crossed 0.25: 5 of 5 slow-then-crash references",
            5,
            "references",
            5,
            "count",
            3,
            "| \u03b8 0.25 TPs | all 5 slow-then-crash references; crash 0 of 5 |",
            "5",
        ),
        PackFigure(
            "TP rate at 0.25, 5 of 10 failing references (5 slow-then-crash, 5 crash)",
            0.5,
            "ratio",
            10,
            "rate",
            3,
            "1.000 (10/10); 0.500 (5/10)",
            "0.500",
            also=((1, "| References, failed | 10: slow-then-crash 5, crash 5 |"),),
        ),
    ),
    "slow-recovers-proactive": (
        PackFigure(
            "Failed transfers, run 90b8",
            107,
            "transfers",
            1,
            "single_run",
            7,
            "act inj + 21.344 s; 107 failed transfers",
            "107",
        ),
        PackFigure(
            "Disruption, run 90b8",
            3.188,
            "s",
            1,
            "single_run",
            7,
            "disruption 3.188 s",
            "3.188",
        ),
        PackFigure(
            "Crossed 0.25: 5 of 5 slow-recovers references",
            5,
            "references",
            5,
            "count",
            3,
            "all 5 slow-recovers (inj + 13.5 to 23.2 s, during the fault)",
            "5",
            also=((3, "| \u03b8 0.25 FPs | all 5 blips"),),
        ),
        PackFigure(
            "FP rate at 0.25, 10 of 10 surviving references (5 slow-recovers, 5 blip)",
            1.0,
            "ratio",
            10,
            "rate",
            3,
            "1.000 (10/10); 0.500 (5/10)",
            "1.000",
            also=((1, "| References, survived | 10: slow-recovers 5, blip 5 |"),),
        ),
    ),
    "slow-recovers-reactive": (
        PackFigure(
            "Failed transfers in each of 5 runs",
            0,
            "transfers",
            5,
            "count",
            2,
            "0 in each of 5",
            "0",
        ),
    ),
}


def pack_sections(text: str) -> dict[int, str]:
    """The results pack's numbered sections ("## N. ..."), by number."""
    out: dict[int, str] = {}
    cur: int | None = None
    buf: list[str] = []
    for line in text.splitlines():
        m = re.match(r"^## (\d+)\. ", line)
        if m or line.startswith("## "):
            if cur is not None:
                out[cur] = "\n".join(buf)
            cur, buf = (int(m.group(1)) if m else None), []
            continue
        if cur is not None:
            buf.append(line)
    if cur is not None:
        out[cur] = "\n".join(buf)
    return out


def _number_in(shown: str, text: str) -> bool:
    return re.search(rf"(?<![\d.]){re.escape(shown)}(?![\d])", text) is not None


def pack_figures(ghost_id: str, pack_text: str) -> list[dict[str, Any]]:
    """Appendix A's figures for one ghost, each found in its pack section;
    any miss refuses."""
    if ghost_id not in PACK:
        raise GhostError(f"no pack figures for {ghost_id!r}")
    secs = pack_sections(pack_text)
    out = []
    for f in PACK[ghost_id]:
        sec = secs.get(f.section)
        if sec is None:
            raise GhostError(f"results pack has no Section {f.section}")
        if f.text not in sec:
            raise GhostError(f"{f.label!r}: {f.text!r} is not in results pack Section {f.section}")
        if not _number_in(f.shown, f.text) or not math.isclose(float(f.shown), f.value, abs_tol=1e-9):
            raise GhostError(f"{f.label!r}: value {f.value} is not written as {f.shown!r} in {f.text!r}")
        for sn, txt in f.also:
            if txt not in secs.get(sn, ""):
                raise GhostError(f"{f.label!r}: {txt!r} is not in results pack Section {sn}")
        src = f"results pack Section {f.section}"
        extra = sorted({sn for sn, _ in f.also} - {f.section})
        if extra:
            src += "; scenarios, Section " + ", ".join(map(str, extra))
        out.append(_figure(f.label, f.value, f.unit, f.n, f.stat, src))
    return out


def _figure(label: str, value: float, unit: str, n: int, stat: str, source: str) -> dict[str, Any]:
    return {"label": label, "value": value, "unit": unit, "n": n, "stat": stat, "source": source}


# ---------------------------------------------------------------- the run


def seconds(run: Run, inj_t_s: float) -> list[dict[str, int]]:
    """Transfers ok and failed per whole second from injection, by done time
    (scheduled time when a row has none): k holds [inj + k, inj + k + 1).
    In integer ns on loadgen-0's monotonic clock, injection rounded to the ns,
    so a transfer done exactly at an edge lands in the later bucket (a float
    difference can put it one bucket early)."""
    ok = dict.fromkeys(range(FROM_S, TO_S + 1), 0)
    bad = dict.fromkeys(range(FROM_S, TO_S + 1), 0)
    if run.manifest is None:
        raise GhostError(f"{run.run_id}: no manifest.json")
    inj_mono = run.manifest["clocks"]["schedule_start_mono_ns"] + round(inj_t_s * NS)
    for r in run.rows():
        if r.get("op") != "transfer":
            continue
        mono = r.get("done_mono_ns") if r.get("done_mono_ns") is not None else r.get("scheduled_mono_ns")
        if mono is None:
            continue
        k = (int(mono) - inj_mono) // NS
        if FROM_S <= k <= TO_S:
            (ok if r.get("outcome") == "ack" else bad)[k] += 1
    return [{"t_inj_s": k, "transfers_ok": ok[k], "transfers_failed": bad[k]} for k in range(FROM_S, TO_S + 1)]


def first_act(run: Run) -> tuple[dict[str, Any] | None, str | None]:
    """The first act line (by seq), and a note when it gives no milestone."""
    act = next((x for x in run.lines if x.get("decision") == "act"), None)
    if act is None:
        return None, "no act line"
    if act.get("t_s_method") != "near" or act.get("t_s") is None:
        return None, f"first act line (seq {act.get('seq')}) placed by the anchor: not judged (rule 6.2)"
    return act, None


def _done_t(run: Run, row: dict[str, Any]) -> float | None:
    mono = row.get("done_mono_ns") if row.get("done_mono_ns") is not None else row.get("scheduled_mono_ns")
    return run.t_of_mono(mono)


def milestones(run: Run, inj: Injection, out: dict[str, Any], met: dict[str, Any]) -> dict[str, Any]:
    """Each milestone on t_s (absolute) and from injection, in time order, with
    notes for those that are absent."""
    at: dict[str, float] = {"fault_injected": inj.t_s}
    notes: dict[str, str] = {}
    act, why = first_act(run)
    if act is not None:
        at["act"] = act["t_s"]
    else:
        notes["act"] = why or ""
    fz = run.freeze.get("freeze_before")
    if fz is not None:
        at["primary_frozen"] = fz.t_s
    else:
        notes["primary_frozen"] = "no freeze_wall_ns_before (no issuer.txt)"
    if out.get("promotion_t_s") is not None:
        at["promotion"] = out["promotion_t_s"]
    else:
        notes["promotion"] = "no promotion of another member in the window"
    ff = first_failed_transfer(run, inj.t_s)
    if ff is not None:
        t = _done_t(run, ff["row"])
        ms = met.get("mttr_start") or {}
        if ms and ms.get("request_id") != ff["row"]["request_id"]:
            raise GhostError(
                f"{run.run_id}: first failed transfer {ff['row']['request_id']} is not metrics' "
                f"MTTR start {ms.get('request_id')}"
            )
        if t is not None:
            at["first_failed_write"] = t
    else:
        notes["first_failed_write"] = "no transfer sent at or after injection failed"
    end = (met.get("end") or {}).get("done_t_s")
    if end is not None:
        at["first_ack_after_promotion"] = end
    else:
        notes["first_ack_after_promotion"] = met.get("reason") or "no metrics end point"
    order = sorted(at.items(), key=lambda kv: (kv[1], kv[0]))
    return {
        "t_s": dict(order),
        "list": [{"kind": k, "t_inj_s": round(t - inj.t_s, 6)} for k, t in order],
        "notes": notes,
    }


def _same(a: float | None, b: float | None) -> bool:
    if a is None or b is None:
        return a is None and b is None
    return abs(a - b) <= TOL


def check_analysis(
    run_id: str, saved: dict[str, Any], inj: Injection, out: dict[str, Any], met: dict[str, Any], ms: dict[str, Any]
) -> list[str]:
    """Refuses on any difference from the run's analysis.json; returns what
    was checked and what analysis.json had no value for."""
    so, sm = saved.get("outcome") or {}, saved.get("metrics") or {}
    pairs = [
        ("injection t_s", (saved.get("injection") or {}).get("t_s"), inj.t_s),
        ("promotion t_s", so.get("promotion_t_s"), out.get("promotion_t_s")),
        ("MTTR s", sm.get("mttr_s"), met.get("mttr_s")),
        ("disruption s", sm.get("disruption_s"), met.get("disruption_s")),
        (
            "first failed write (metrics mttr_start done)",
            (sm.get("mttr_start") or {}).get("done_t_s"),
            (met.get("mttr_start") or {}).get("done_t_s"),
        ),
        (
            "first ack after promotion (metrics end done)",
            (sm.get("end") or {}).get("done_t_s"),
            (met.get("end") or {}).get("done_t_s"),
        ),
    ]
    log = []
    for name, a, b in pairs:
        if not _same(a, b):
            raise GhostError(f"{run_id}: {name} differs: analysis.json {a!r}, computed {b!r}")
        log.append(f"{name}: equal ({a!r})")
    fa, fb = so.get("failed_transfers_in_window"), out.get("failed_transfers_in_window")
    if fa != fb:
        raise GhostError(f"{run_id}: failed transfers in the window differ: analysis.json {fa!r}, computed {fb!r}")
    log.append(f"failed transfers in the window: equal ({fa!r})")
    for kind, key in (("first_failed_write", "mttr_start"), ("first_ack_after_promotion", "end")):
        a = (sm.get(key) or {}).get("done_t_s")
        if a is not None and not _same(a, ms["t_s"].get(kind)):
            raise GhostError(f"{run_id}: milestone {kind} {ms['t_s'].get(kind)!r} is not analysis.json {key} {a!r}")
    saved_act = (so.get("treat_detection") or {}).get("act_t_s")
    act = ms["t_s"].get("act")
    if saved_act is None:
        log.append(f"act: analysis.json has no act_t_s to check against (computed {act!r})")
    elif not _same(saved_act, act):
        raise GhostError(f"{run_id}: act differs: analysis.json {saved_act!r}, computed {act!r}")
    else:
        log.append(f"act: equal ({saved_act!r})")
    return log


def run_figures(run_id: str, saved: dict[str, Any]) -> list[dict[str, Any]]:
    short, src = run_id[-4:], f"analysis.json of {run_id}"
    sm, so = saved.get("metrics") or {}, saved.get("outcome") or {}
    figs = []
    if sm.get("mttr_s") is not None:
        figs.append(_figure(f"MTTR, run {short}", sm["mttr_s"], "s", 1, "single_run", src))
    if sm.get("disruption_s") is not None:
        figs.append(_figure(f"Disruption, run {short}", sm["disruption_s"], "s", 1, "single_run", src))
    if so.get("failed_transfers_in_window") is not None:
        figs.append(
            _figure(
                f"Failed transfers in the {WINDOW_S} s window, run {short}",
                so["failed_transfers_in_window"],
                "transfers",
                1,
                "single_run",
                src,
            )
        )
    loss = (sm.get("data_loss") or {}).get("data_loss")
    if loss is not None:
        figs.append(_figure(f"Data loss, run {short}", loss, "transfers", 1, "single_run", src))
    return figs


def build(run_dir: str | Path, ghost_id: str, pack_path: str | Path = DEFAULT_PACK) -> tuple[dict, dict]:
    """(GhostRun as a dict, a summary for the operator). Raises GhostError."""
    run_dir = Path(run_dir)
    ap = run_dir / "analysis.json"
    if not ap.is_file():
        raise GhostError(f"{run_dir}: no analysis.json")
    raw = ap.read_bytes()
    saved = json.loads(raw)
    run = load_run(run_dir)
    scenario = (run.scenario or {}).get("name")
    if scenario not in SCENARIOS:
        raise GhostError(f"{run.run_id}: scenario {scenario!r} is not a demo scenario {SCENARIOS}")
    arm = ARMS.get((run.record or {}).get("arm"))
    if arm is None:
        raise GhostError(f"{run.run_id}: run-record.json arm {(run.record or {}).get('arm')!r} is not ref or treat")
    if ghost_id != f"{scenario}-{arm}":
        raise GhostError(f"--ghost-id {ghost_id!r} is not this run's <scenario>-<arm>, {scenario}-{arm}")
    params_id = (run.params or {}).get("params_id")
    if params_id != PARAMS_ID:
        raise GhostError(f"{run.run_id}: params_id {params_id!r}, not {PARAMS_ID}")
    theta = None
    if arm == "proactive":
        theta = float((run.record or {}).get("theta"))
        if theta != THETA:
            raise GhostError(f"{run.run_id}: proactive at theta {theta}, not {THETA}")
    inj = inject(run)
    if inj is None or not inj.judged:
        raise GhostError(f"{run.run_id}: no judged injection")
    out = outcome(run, inj)
    met = metrics(run, inj, out)
    ms = milestones(run, inj, out, met)
    checks = check_analysis(run.run_id, saved, inj, out, met, ms)
    figs = pack_figures(ghost_id, Path(pack_path).read_text(encoding="utf-8"))
    secs = seconds(run, inj.t_s)
    ghost = {
        "ghost_id": ghost_id,
        "source_run_id": run.run_id,
        "scenario": scenario,
        "arm": arm,
        "theta": theta,
        "params_id": PARAMS_ID,
        "aligned_at": "injection",
        "seconds": secs,
        "milestones": ms["list"],
        "run_figures": run_figures(run.run_id, saved),
        "pack_figures": figs,
        "source_sha256": hashlib.sha256(raw).hexdigest(),
    }
    t = ms["t_s"]
    gap = (
        t["first_ack_after_promotion"] - t["first_failed_write"]
        if "first_ack_after_promotion" in t and "first_failed_write" in t
        else None
    )
    first_bad = next((s["t_inj_s"] for s in secs if s["transfers_failed"]), None)
    summary = {
        "ghost_id": ghost_id,
        "run_id": run.run_id,
        "injection": {"t_s": inj.t_s, "source": inj.source, "method": inj.method},
        "milestones_t_s": t,
        "milestone_notes": ms["notes"],
        "role_at_freeze": run.fault_kv.get("role_at_freeze"),
        "run_record_theta": (run.record or {}).get("theta"),
        "mttr_s": met.get("mttr_s"),
        "first_ack_minus_first_failed_s": gap,
        "first_failed_bucket": first_bad,
        "totals": {
            "transfers_ok": sum(s["transfers_ok"] for s in secs),
            "transfers_failed": sum(s["transfers_failed"] for s in secs),
        },
        "checks": checks,
    }
    return ghost, summary


def dumps(ghost: dict[str, Any]) -> str:
    return json.dumps(ghost, indent=1, ensure_ascii=True) + "\n"


def write(run_dir: str | Path, ghost_id: str, out: str | Path, pack_path: str | Path = DEFAULT_PACK) -> dict:
    """Builds, refuses to write inside the runs folder, writes; returns the summary."""
    run_dir, out = Path(run_dir).resolve(), Path(out).resolve()
    if out.is_relative_to(run_dir.parent):
        raise GhostError(f"--out {out} is inside {run_dir.parent}: never write into the run evidence")
    ghost, summary = build(run_dir, ghost_id, pack_path)
    text = dumps(ghost)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(text, encoding="ascii")
    data = text.encode("ascii")
    summary.update(out=str(out), bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    return summary
