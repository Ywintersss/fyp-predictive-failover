"""The Chapter 5 tables (brief P7 5.4; correction 23.5).

report(runs, evidence) returns one JSON-able dict; markdown(rep) renders it.

Per live threshold: the confusion matrix (all and per fault class); the FP
rate with its denominator; TP and FN counts; lead time per TP (D336, to the
second, with the clock bound) beside crossing minus freeze_before; each FP's
crossing minus the end of its fault; MTTR and the disruption window (mean,
min, max, n) per arm and fault class; data loss; the live runs and their
replay checks. Then: the curve over the full grid with n at every point;
failed transfers by status code with item 140's present-but-never-acknowledged
rows; the post-detection acts (D335); steady levels per session beside
sessions 4 and 5, with each run's target pod and zone (OQ83); the analysis
overrides; every excluded or discarded run with its reason.

Rulings applied (correction 24):
- D338: the highest non-stale score before injection across the counted
  references; every θ at or below it is shaded "would act before the fault"
  in the tables and the curve. The definition is unchanged; no operating-point
  claim is made there.
- D339: the confusion matrix keeps the replay's counts (D303); each failed
  replay check is listed beside it with the live cell, the replayed cells and
  the reason. Ties stay "no majority" (D337) and are not disagreements.
- D340: proactive MTTR only at a live threshold where a live run acted before
  the freeze, with n; elsewhere "not measured, n = 0". Nothing is imputed.
  The reference arm is the failed references' own MTTR.
- D341: a slow-recovers fault ends at injection + the scheduled duration,
  listed once under analysis overrides with its precision.

Rulings applied (correction 31):
- 31.1: plan 3.3 as written, no upper bound on a survived reference's
  crossing; a crossing after inj + 83.041 s keeps its flag, and every
  flagged crossing is listed (one line per reference and crossing, with the
  θ range it holds over).
- 31.2: a treat run's detection is D301 on the first promotion its act did
  not cause (outcome.treat_detection), or "no reactive detection"; a table
  per treat run shows the promotions, the one the act caused and why.
- 31.3: a gate-refused crossing is "crossed, refused" for the replay check,
  with no MTTR or disruption (D340 counts acts only), listed under overrides
  with the refusing gate.
- 31.4: the post-detection acts table carries each act's own cost (failed
  transfers sent from the act to the recovery after the promotion it caused,
  by status code; that promotion's disruption window) beside the run's
  reactive MTTR and disruption.

Correction 37 (interim 4):
- 37.1 (D344 amended) and 37.2 (D345) are applied in outcome.py and
  classify.py.
- 37.3: n per scenario and arm (counts); the matrix lines that are not runs
  (correction 38.1's abort records) are listed and counted nowhere.
- 37.4.1: every replay check at every live θ, with each reference's crossing
  (or none) per scenario (replay_checks).
- 37.4.2: D340's points, one per live act before the freeze: θ, MTTR,
  disruption window and failed transfers by status code, n per θ and
  scenario (d340_points).
- 37.4.3: crossing minus freeze for every TP of a failing scenario, and per
  θ how many come after the freeze (tp_vs_freeze).
"""

from __future__ import annotations

import re
import statistics
from pathlib import Path
from typing import Any

from . import classify, replay
from .dataset import FAILS, RunInfo, clock_offsets, not_runs
from .metrics import crossing_minus_freeze, fault_end, lead_time

LIVE_THETAS = (0.25, 0.50, 0.75)

# Earlier sessions' steady levels, quoted with their sources (no matrix for
# session 4; session 5's evaluation scenarios are not in its matrix).
EARLIER_STEADY = {
    "p6-s4": {
        "repl_lag_ms": None,
        "write_mean_ms": None,
        "client_mean_ms": 18.143,
        "source": "p7-s5.md 10.1 (run L; write_p95 era: no write_mean recorded)",
    },
    "p7-s5": {
        "repl_lag_ms": "1.8 to 1.9",
        "write_mean_ms": "26.6 to 27.1",
        "client_mean_ms": "28.518 (Cal-S1), 27.957 (Cal-S2)",
        "source": "brief correction 20; p7-s5.md 10.1",
    },
}


def _stats(xs: list[float]) -> dict[str, Any]:
    xs = [x for x in xs if x is not None]
    if not xs:
        return {"n": 0, "mean": None, "min": None, "max": None}
    return {"n": len(xs), "mean": statistics.fmean(xs), "min": min(xs), "max": max(xs)}


def _metric(r: RunInfo, key: str) -> float | None:
    return (r.analysis.get("metrics") or {}).get(key)


def report(runs: list[RunInfo], evidence: Path, sessions: list[str]) -> dict[str, Any]:
    ev = classify.evaluate(runs)
    cells, lives = ev["cells"], ev["live"]
    refs = classify.references(runs)
    cref = classify.counted(refs)
    clocks = {s: clock_offsets(evidence, s) for s in sessions}
    by_id = {r.run_id: r for r in runs}

    pre = pre_fault_max(cref)

    per_theta = {}
    for th in LIVE_THETAS:
        conf = classify.confusion(refs, cells, th, by_class=True)
        allc = conf["all"]
        tps, fps = [], []
        for r in cref:
            c = cells[r.run_id][th]
            cr = c["crossing"]
            if c["cell"] == "TP":
                lt = lead_time(r.detection_t_s, cr["t_s"], clocks[r.session]["max_abs_offset_s"])
                tps.append(
                    {
                        "run_id": r.run_id,
                        "scenario": r.scenario,
                        "crossing_dt_s": cr["dt_s"],
                        "score": cr["score"],
                        "lead_time": lt,
                        "detection_source": r.detection["source"],
                        "crossing_minus_freeze_s": crossing_minus_freeze(cr["t_s"], r.freeze_before_t_s)
                        if r.scenario in FAILS
                        else None,
                        "flags": cr["flags"],
                    }
                )
            elif c["cell"] == "FP":
                end, fl = fault_end(r.scenario, r.analysis["injection"], r.thaw_t_s)
                fps.append(
                    {
                        "run_id": r.run_id,
                        "scenario": r.scenario,
                        "crossing_dt_s": cr["dt_s"],
                        "score": cr["score"],
                        "fault_end_t_s": end,
                        "crossing_minus_fault_end_s": None if end is None else cr["t_s"] - end,
                        "fault_end_flags": fl,
                        "flags": cr["flags"],
                    }
                )
        live_at = [lv for lv in lives.values() if round(lv["theta"], 2) == th]
        promo_minus_act = []
        for lv in live_at:
            if lv.get("crossed") and lv.get("kind") == "act":
                pr = (by_id[lv["run_id"]].analysis.get("outcome") or {}).get("promotion_t_s")
                if pr is not None:
                    promo_minus_act.append({"run_id": lv["run_id"], "promotion_minus_act_s": pr - lv["act"]["t_s"]})
        # MTTR and disruption per arm and fault class (D340: nothing imputed).
        arms: dict[str, Any] = {}
        for sc in sorted({r.scenario for r in cref} | {lv["scenario"] for lv in live_at}):
            failed = [r for r in cref if r.scenario == sc and r.outcome == "failed"]
            # A live run that acted (counted under D335) before its own freeze
            # (a scenario with no freeze: any counted act).
            # 44.2: only in a failing scenario (FAILS); an act in a survived
            # scenario prevented nothing and goes to fp_act_costs instead.
            pro = [
                by_id[lv["run_id"]]
                for lv in live_at
                if lv["scenario"] == sc
                and sc in FAILS
                and lv.get("crossed")
                and lv.get("kind") == "act"  # 31.3: a refused crossing has no MTTR
                and (lv["act"].get("dt_freeze_s") is None or lv["act"]["dt_freeze_s"] < 0)
            ]
            arms[sc] = {
                "reference": {
                    "mttr": _stats([_metric(r, "mttr_s") for r in failed]),
                    "disruption": _stats([_metric(r, "disruption_s") for r in failed]),
                },
                "proactive": {
                    "mttr": _stats([_metric(x, "mttr_s") for x in pro]),
                    "disruption": _stats([_metric(x, "disruption_s") for x in pro]),
                    "runs": [x.run_id for x in pro],
                },
            }
        per_theta[f"{th:.2f}"] = {
            "confusion": {k: dict(v) for k, v in conf.items()},
            "fp_rate": classify.rate(allc["FP"], allc["FP"] + allc["TN"]),
            "fp_denominator": allc["FP"] + allc["TN"],
            "tp": allc["TP"],
            "fn": allc["FN"],
            "tp_rate": classify.rate(allc["TP"], allc["TP"] + allc["FN"]),
            "tps": tps,
            "fps": fps,
            "live": live_at,
            "live_promotion_minus_act": promo_minus_act,
            "checks": [c for c in ev["checks"] if c["theta"] == th],
            "failed_checks": [
                {
                    "run_id": c["run_id"],
                    "scenario": c["scenario"],
                    "live_cell": "crossed" if c["live_crossed"] else "not crossed",
                    "replayed": [(x["run_id"], x["cell"]) for x in c["references"]],
                    "reason": c["why"],
                }
                for c in ev["checks"]
                if c["theta"] == th and c["result"] == "fail"
            ],
            "arms": arms,
            "would_act_before_fault": pre is not None and th <= pre["score"],
        }

    curve = []
    for th in replay.GRID:
        c = classify.confusion(refs, cells, th)["all"]
        lts = []
        for r in cref:
            x = cells[r.run_id][th]
            if x["cell"] == "TP":
                lts.append(r.detection_t_s - x["crossing"]["t_s"])
        curve.append(
            {
                "theta": th,
                "FP": c["FP"],
                "TN": c["TN"],
                "TP": c["TP"],
                "FN": c["FN"],
                "fp_rate": classify.rate(c["FP"], c["FP"] + c["TN"]),
                "tp_rate": classify.rate(c["TP"], c["TP"] + c["FN"]),
                "lead_time_mean_s": statistics.fmean(lts) if lts else None,
                "lead_time_n": len(lts),
                "would_act_before_fault": pre is not None and th <= pre["score"],
            }
        )

    transfers = []
    for r in runs:
        rid = r.row_ids or {}
        transfers.append(
            {
                "run_id": r.run_id,
                "scenario": r.scenario,
                "arm": r.arm,
                "theta": r.theta,
                "failed_by_code": r.failed_by_code,
                "failed_total": sum(r.failed_by_code.values()),
                "sent_not_acked": rid.get("sent_not_acked"),
                "present_not_acked": rid.get("present_not_acked"),
                "data_loss": rid.get("data_loss"),
            }
        )

    steady = []
    for r in runs:
        st = r.steady
        steady.append(
            {
                "session": r.session,
                "run_id": r.run_id,
                "scenario": r.scenario,
                "arm": r.arm,
                "theta": r.theta,
                "repl_lag_ms": (st.get("repl_lag") or {}).get("median_s") and st["repl_lag"]["median_s"] * 1000,
                "write_mean_ms": (st.get("write_mean") or {}).get("median_s") and st["write_mean"]["median_s"] * 1000,
                "client_mean_ms": (st.get("client_mean_ms") or {}).get("median"),
                "client_n": (st.get("client_mean_ms") or {}).get("n"),
                "target": r.target,
            }
        )

    counts: dict[str, dict[str, Any]] = {}
    for r in runs:
        k = f"{r.scenario} {r.arm}" + (f" {r.theta:.2f}" if r.arm == "treat" else "")
        c = counts.setdefault(k, {"scenario": r.scenario, "arm": r.arm, "theta": r.theta, "n": 0, "counted": 0})
        c["n"] += 1
        c["counted"] += r.excluded is None
    counts = dict(sorted(counts.items(), key=lambda kv: (kv[1]["scenario"], kv[1]["arm"], kv[1]["theta"])))

    return {
        "sessions": sessions,
        "counts": counts,
        "not_runs": [
            {
                k: m.get(k)
                for k in ("session", "scenario", "arm", "theta", "status", "reasons", "gate_attempts", "harness_id")
            }
            for m in not_runs(evidence, sessions)
        ],
        "replay_checks": replay_checks(cref, cells, ev["checks"], by_id),
        "d340_points": d340_points(per_theta, lives, by_id),
        "tp_vs_freeze": tp_vs_freeze(per_theta),
        "tp_vs_freeze_grid": tp_vs_freeze_grid(cref, cells),
        "fp_act_costs": fp_act_costs(lives, by_id),
        "survival_costs": survival_costs(cref),
        "fe_scores": fe_scores(cref),
        "runs": [
            {
                "session": r.session,
                "run_id": r.run_id,
                "scenario": r.scenario,
                "arm": r.arm,
                "theta": r.theta,
                "status": r.status,
                "outcome": r.outcome,
                "valid": r.valid,
                "excluded": r.excluded,
                "injection": r.analysis.get("injection"),
                "detection": r.detection,
                "target": r.target,
                "flags": r.flags,
                "rescore_mismatches": len(r.trace.rescore_mismatches) if r.trace else None,
                "rescored_lines": r.trace.n_rescored if r.trace else None,
                "max_score_to_detection": replay.max_score(r.trace, r.detection_t_s) if r.trace else None,
            }
            for r in runs
        ],
        "clocks": clocks,
        "pre_fault_max": pre,
        "per_theta": per_theta,
        "curve": curve,
        "post_detection": ev["post_detection"],
        "treat_detection": treat_detection_rows(runs, lives),
        "flagged_crossings": flagged_crossings(cref, cells),
        "validation": ev["validation"],
        "checks": ev["checks"],
        "live_wins": ev["live_wins"],
        "transfers": transfers,
        "steady": steady,
        "earlier_steady": EARLIER_STEADY,
        "overrides": overrides(runs, ev, per_theta, pre),
        "excluded": [
            {"run_id": r.run_id, "scenario": r.scenario, "arm": r.arm, "why": r.excluded} for r in runs if r.excluded
        ],
    }


def replay_checks(
    cref: list[RunInfo], cells: dict[str, dict[float, dict[str, Any]]], checks: list[dict[str, Any]], by_id: dict
) -> list[dict[str, Any]]:
    """37.4.1: per live θ and scenario, each counted reference's crossing (or
    none) and every live check against them."""
    out = []
    for th in LIVE_THETAS:
        for sc in sorted({r.scenario for r in cref} | {c["scenario"] for c in checks if c["theta"] == th}):
            refs = [r for r in cref if r.scenario == sc]
            rows = []
            for r in refs:
                c = cells[r.run_id][th]
                cr = c["crossing"]
                rows.append(
                    {
                        "session": r.session,
                        "run_id": r.run_id,
                        "outcome": r.outcome,
                        "cell": c["cell"],
                        "crossing_dt_s": cr["dt_s"] if cr else None,
                        "score": cr["score"] if cr else None,
                    }
                )
            lv = [c for c in checks if c["theta"] == th and c["scenario"] == sc]
            out.append(
                {
                    "theta": th,
                    "scenario": sc,
                    "references": rows,
                    "crossed": sum(1 for x in rows if x["crossing_dt_s"] is not None),
                    "n": len(rows),
                    "checks": [
                        {
                            "session": by_id[c["run_id"]].session,
                            "run_id": c["run_id"],
                            "live_crossed": c["live_crossed"],
                            "live_kind": c["live_kind"],
                            "live_dt_s": c["live_dt_s"],
                            "result": c["result"],
                            "why": c.get("why"),
                        }
                        for c in lv
                    ],
                }
            )
    return out


def d340_points(per_theta: dict[str, Any], lives: dict[str, Any], by_id: dict) -> list[dict[str, Any]]:
    """37.4.2: one point per live act before the freeze (D340's proactive
    runs: counted under D335, kind act, before its own freeze or in a scenario
    with none), with n per θ and scenario."""
    out = []
    for th, pt in per_theta.items():
        for sc, v in pt["arms"].items():
            ids = v["proactive"]["runs"]
            for rid in ids:
                r, lv = by_id[rid], lives[rid]
                m = r.analysis.get("metrics") or {}
                out.append(
                    {
                        "theta": th,
                        "scenario": sc,
                        "n": len(ids),
                        "session": r.session,
                        "run_id": rid,
                        "act_dt_inj_s": lv["act"]["dt_inj_s"],
                        "act_dt_freeze_s": lv["act"]["dt_freeze_s"],
                        "action_result": lv["act"]["action_result"],
                        "mttr_s": m.get("mttr_s"),
                        "disruption_s": m.get("disruption_s"),
                        "failed_by_code": r.failed_by_code,
                        "failed_total": sum(r.failed_by_code.values()),
                        "present_not_acked": (r.row_ids or {}).get("present_not_acked"),
                        "reference_mttr": v["reference"]["mttr"],
                    }
                )
    return out


def tp_vs_freeze(per_theta: dict[str, Any]) -> list[dict[str, Any]]:
    """37.4.3: crossing minus freeze_before for every TP (failing scenarios),
    and per θ how many come after the freeze."""
    out = []
    for th, pt in per_theta.items():
        xs = [x for x in pt["tps"] if x["crossing_minus_freeze_s"] is not None]
        out.append(
            {
                "theta": th,
                "tps": [
                    {
                        "run_id": x["run_id"],
                        "scenario": x["scenario"],
                        "crossing_minus_freeze_s": x["crossing_minus_freeze_s"],
                    }
                    for x in xs
                ],
                "n": len(xs),
                "after_freeze": sum(1 for x in xs if x["crossing_minus_freeze_s"] > 0),
                "before_freeze": sum(1 for x in xs if x["crossing_minus_freeze_s"] < 0),
                "by_scenario": {sc: _before_after([x for x in xs if x["scenario"] == sc]) for sc in FAILS},
            }
        )
    return out


def _before_after(xs: list[dict[str, Any]]) -> dict[str, int]:
    """44.3: TPs by crossing − freeze_before: before (< 0), at (= 0), after (> 0)."""
    d = [x["crossing_minus_freeze_s"] for x in xs]
    return {
        "n": len(d),
        "before": sum(1 for v in d if v < 0),
        "at": sum(1 for v in d if v == 0),
        "after": sum(1 for v in d if v > 0),
    }


def tp_vs_freeze_grid(
    cref: list[RunInfo], cells: dict[str, dict[float, dict[str, Any]]], grid: tuple[float, ...] = replay.GRID
) -> dict[str, Any]:
    """44.3 over the whole grid, for both failing scenarios: per θ and
    scenario, the TPs before and after the freeze (crossing − freeze_before,
    D336's crossing as replayed). Also, per failed reference, the highest
    judged score before its freeze and before its detection: at a θ up to the
    first the TP comes before the freeze; above it and up to the second,
    after; above both, an FN. A crash reference's freeze is its injection
    (D254), so every crash TP is at or after it."""
    failed = [r for r in cref if r.scenario in FAILS and r.outcome == "failed"]
    rows = []
    for th in grid:
        row: dict[str, Any] = {"theta": th}
        for sc in FAILS:
            xs = []
            for r in failed:
                if r.scenario != sc:
                    continue
                c = cells[r.run_id][th]
                if c["cell"] == "TP":
                    xs.append(
                        {"crossing_minus_freeze_s": crossing_minus_freeze(c["crossing"]["t_s"], r.freeze_before_t_s)}
                    )
            row[sc] = _before_after([x for x in xs if x["crossing_minus_freeze_s"] is not None])
        rows.append(row)
    refs = []
    for r in failed:
        tr = r.trace
        fz = r.freeze_before_t_s
        refs.append(
            {
                "session": r.session,
                "run_id": r.run_id,
                "scenario": r.scenario,
                "freeze_minus_inj_s": None if fz is None or r.inj_t_s is None else fz - r.inj_t_s,
                "max_before_freeze": replay.max_score(tr, fz) if tr and fz is not None else None,
                "max_before_detection": replay.max_score(tr, r.detection_t_s) if tr else None,
            }
        )
    return {"grid": rows, "references": refs}


def fp_act_costs(lives: dict[str, Any], by_id: dict) -> list[dict[str, Any]]:
    """44.2: a live act counted under D335 in a scenario not expected to fail
    (a false positive) is not a D340 point. Its cost: the run's failed
    transfers by status code and the disruption window of the promotion it
    caused (the run's only promotion)."""
    out = []
    for rid, lv in lives.items():
        if lv["scenario"] in FAILS or not lv.get("crossed") or lv.get("kind") != "act":
            continue
        r = by_id[rid]
        m = r.analysis.get("metrics") or {}
        out.append(
            {
                "session": r.session,
                "run_id": rid,
                "scenario": r.scenario,
                "theta": lv["theta"],
                "act_dt_inj_s": lv["act"]["dt_inj_s"],
                "action_result": lv["act"]["action_result"],
                "caused_promotion": lv.get("caused_promotion"),
                "failed_by_code": r.failed_by_code,
                "failed_total": sum(r.failed_by_code.values()),
                "present_not_acked": (r.row_ids or {}).get("present_not_acked"),
                "disruption_s": m.get("disruption_s"),
                "mttr_s": m.get("mttr_s"),
            }
        )
    return sorted(out, key=lambda x: (x["theta"], x["run_id"]))


def survival_costs(cref: list[RunInfo]) -> list[dict[str, Any]]:
    """44.2: each survived reference's own cost (D320), beside the FP acts'."""
    out = []
    for r in cref:
        if r.outcome != "survived":
            continue
        fc = (r.analysis.get("outcome") or {}).get("fault_cost") or {}
        out.append(
            {
                "session": r.session,
                "run_id": r.run_id,
                "scenario": r.scenario,
                "failed_by_code": r.failed_by_code,
                "failed_total": sum(r.failed_by_code.values()),
                "fault_cost_count": fc.get("count"),
                "fault_cost_t_s": [fc.get("first_t_s"), fc.get("last_t_s")] if fc else None,
                "present_not_acked": (r.row_ids or {}).get("present_not_acked"),
            }
        )
    return out


def fe_scores(cref: list[RunInfo]) -> list[dict[str, Any]]:
    """44.4: each slow reference's judged scores under Fe alone, from
    injection to the freeze (slow-then-crash) or to the fault end
    (slow-recovers, D341): n, median and max. Stale lines are left out."""
    out = []
    for r in cref:
        if r.scenario not in ("slow-then-crash", "slow-recovers") or r.trace is None:
            continue
        if r.scenario == "slow-then-crash":
            end, src = r.freeze_before_t_s, "freeze_before"
        else:
            end, _ = fault_end(r.scenario, r.analysis["injection"], r.thaw_t_s)
            src = "fault end (D341)"
        xs = [e for e in r.trace.evals if e.judged and e.score is not None and (end is None or e.t_s < end)]
        sc = [e.score for e in xs]
        out.append(
            {
                "session": r.session,
                "run_id": r.run_id,
                "scenario": r.scenario,
                "outcome": r.outcome,
                "end": src,
                "window_s": None if end is None else end - r.inj_t_s,
                "n": len(sc),
                "median": statistics.median(sc) if sc else None,
                "max": max(sc) if sc else None,
            }
        )
    return out


def treat_detection_rows(runs: list[RunInfo], lives: dict[str, Any]) -> list[dict[str, Any]]:
    """Correction 31.2, per treat run: the promotions, the one its act caused,
    and the detection that follows."""
    out = []
    for r in runs:
        if r.arm != "treat" or r.run_id not in lives:
            continue
        td = r.treat_detection or {}
        lv = lives[r.run_id]
        act = lv.get("act") or {}
        out.append(
            {
                "session": r.session,
                "run_id": r.run_id,
                "scenario": r.scenario,
                "theta": r.theta,
                "inj_t_s": r.inj_t_s,
                "freeze_before_t_s": r.freeze_before_t_s,
                "act_t_s": act.get("t_s"),
                "promotions": td.get("promotions") or [],
                "caused_promotion": td.get("caused_promotion"),
                "cause": td.get("cause"),
                "detection": td.get("detection"),
                "detection_note": td.get("detection_note"),
                "old_detection_if_read_as_reference": (r.analysis.get("outcome") or {}).get(
                    "detection_if_read_as_reference"
                ),
                "crossed": lv.get("crossed"),
                "kind": lv.get("kind"),
                "why": lv.get("why"),
            }
        )
    return out


def flagged_crossings(cref: list[RunInfo], cells: dict[str, dict[float, dict[str, Any]]]) -> list[dict[str, Any]]:
    """Correction 31.1: every replayed crossing flagged after inj + 83.041 s,
    one line per reference and crossing, with the θ range it holds over."""
    out: dict[tuple[str, int], dict[str, Any]] = {}
    for r in cref:
        for th, c in cells[r.run_id].items():
            cr = c["crossing"]
            if not cr or not cr["flags"]:
                continue
            k = (r.run_id, cr["seq"])
            row = out.setdefault(
                k,
                {
                    "run_id": r.run_id,
                    "scenario": r.scenario,
                    "outcome": r.outcome,
                    "cell": c["cell"],
                    "seq": cr["seq"],
                    "t_s": cr["t_s"],
                    "dt_s": cr["dt_s"],
                    "score": cr["score"],
                    "thetas": [],
                    "flags": cr["flags"],
                },
            )
            row["thetas"].append(th)
    for row in out.values():
        row["theta_from"], row["theta_to"] = min(row["thetas"]), max(row["thetas"])
    return sorted(out.values(), key=lambda x: (x["run_id"], x["dt_s"]))


def pre_fault_max(refs: list[RunInfo]) -> dict[str, Any] | None:
    """D338: the highest non-stale score before injection across the counted
    references, rescored under each run's own set. Anchor-placed lines are
    left out (their t_s cannot place them before or after injection, rule 6.2)."""
    best = None
    for r in refs:
        inj = r.inj_t_s
        before = [x for x in r.run.lines if x.get("t_s") is not None and x["t_s"] < inj]
        for e in replay.rescore(before, r.run.params):
            if e.score is None or not e.judged:
                continue
            if best is None or e.score > best["score"]:
                best = {"score": e.score, "run_id": r.run_id, "seq": e.seq, "t_s": e.t_s, "dt_s": e.t_s - inj}
    if best is not None:
        best["n_runs"] = len(refs)
        best["theta_shaded_to"] = max((th for th in replay.GRID if th <= best["score"]), default=None)
    return best


def overrides(
    runs: list[RunInfo], ev: dict[str, Any], per_theta: dict[str, Any], pre: dict[str, Any] | None = None
) -> list[dict[str, Any]]:
    """Every place a non-default rule applied (correction 23.5)."""
    out: list[dict[str, Any]] = []

    def add(run_id: str, what: str, rule: str) -> None:
        out.append({"run_id": run_id, "what": what, "rule": rule})

    if pre is not None:
        add(
            "all references",
            f"highest non-stale score before injection {pre['score']:.6f} (`{pre['run_id']}` seq {pre['seq']}, "
            f"inj {pre['dt_s']:+.3f} s; {pre['n_runs']} references): θ ≤ {pre['score']:.6f} "
            f"(grid {'0.00 to ' + format(pre['theta_shaded_to'], '.2f') if pre['theta_shaded_to'] is not None else 'none'}) "
            "shaded 'would act before the fault'; no operating-point claim there",
            "D338",
        )
    sr = [r for r in classify.counted(classify.references(runs)) if r.scenario == "slow-recovers"]
    if sr:
        gaps = [
            ((r.analysis.get("injection") or {}).get("cross_check") or {}).get("netem_seen_minus_event_s") for r in sr
        ]
        gaps_s = ", ".join(f"`{r.run_id[-4:]}` {g:+.3f} s" for r, g in zip(sr, gaps, strict=True) if g is not None)
        add(
            "slow-recovers references",
            "fault end = injection + the scheduled duration (no netem-gone stamp exists); precision is the "
            f"injection's own, its gap to the Chaos Mesh event (up to about 1 s): {gaps_s}",
            "D341",
        )

    for r in runs:
        rec = r.run.record or {}
        if rec.get("designated") and rec["designated"] != "patroni-0":
            add(
                r.run_id,
                f"designated leader {rec['designated']} ({(r.target or {}).get('zone')})",
                "correction 21 (D330)",
            )
        d = r.detection
        if d and d.get("source", "").startswith("history row"):
            add(r.run_id, "detection from the history row: no lock line", "D301 fallback")
        inj = r.analysis.get("injection") or {}
        for f in inj.get("flags") or []:
            rule = "item 113 (event only)" if "event only" in f else "D313 cross-check" if "apart" in f else "injection"
            add(r.run_id, f, rule)
        for v in rec.get("harness_verdicts") or []:
            if v.get("name") == "history_captured" and re.match(r"0 rows\b", v.get("detail") or ""):
                add(r.run_id, f"history_captured passed on an empty history: {v['detail']}", "D328 (correction 15.1)")
        if r.excluded:
            add(r.run_id, f"excluded: {r.excluded}", "D300 / D316 / harness")
        if r.trace and r.trace.anchor_skipped:
            add(r.run_id, f"anchor-placed lines after injection skipped: seqs {r.trace.anchor_skipped}", "rule 6.2")
        for f in r.flags:
            add(r.run_id, f, "rescoring")
    for c in ev["checks"]:
        if c["result"] == "no majority":
            add(
                c["run_id"],
                f"replay check at {c['theta']:.2f}: no majority ({c['crossed']} crossed, "
                f"{c['not_crossed']} not); the live result stands",
                "D337",
            )
        elif c["result"] == "fail":
            add(c["run_id"], f"replay check at {c['theta']:.2f} failed: {c['why']}; the live result wins", "plan 3.3")
    for p in ev["post_detection"]:
        add(
            p["run_id"],
            f"act {p['act_minus_detection_s']:+.3f} s after detection at {p['theta']:.2f}: not crossed",
            "D335",
        )
    for rid, lv in ev["live"].items():
        if lv.get("detection_note") == "no reactive detection":
            add(rid, f"treat {lv['theta']:.2f}: no reactive detection; {lv.get('act_cause')}", "correction 31.2")
        elif lv.get("detection_note") and lv.get("caused_promotion"):
            add(
                rid,
                f"treat {lv['theta']:.2f}: detection on the first promotion the act did not cause; {lv.get('act_cause')}",
                "correction 31.2",
            )
        elif lv.get("act") and lv.get("act_cause") and "frozen leader" in lv["act_cause"]:
            add(rid, f"treat {lv['theta']:.2f}: {lv['act_cause']}", "correction 31.2")
        fr = lv.get("first_refused")
        if fr and lv.get("kind") == "crossed, refused":
            add(
                rid,
                f"gate-refused crossing at {lv['theta']:.2f}, inj + {fr['dt_inj_s']:.3f} s (seq {fr['seq']}, "
                f"refusing gate {fr['gate']}): crossed, refused; no MTTR or disruption",
                "correction 31.3",
            )
            la = lv.get("later_act")
            if la:
                add(
                    rid,
                    f"later act at {lv['theta']:.2f}: inj + {la['dt_inj_s']:.3f} s (seq {la['seq']}), "
                    f"{la['action_result']}{' (after detection, D335)' if la['post_detection'] else ''}; "
                    "the crossing keeps the skip_gate line's time",
                    "correction 37.2 (D345)",
                )
        elif fr:
            add(
                rid,
                f"gate-refused crossing at {lv['theta']:.2f}, inj + {fr['dt_inj_s']:.3f} s (seq {fr['seq']}, "
                f"refusing gate {fr['gate']}) after the counted act; the act is the first crossing and keeps its time",
                "correction 31.3",
            )
    for th, pt in per_theta.items():
        for fp in pt["fps"]:
            for f in fp["fault_end_flags"]:
                add(fp["run_id"], f"at {th}: {f}", "D341")
        for x in pt["tps"] + pt["fps"]:
            for f in x["flags"]:
                add(x["run_id"], f"at {th}: crossing {f}", "plan 3.3 as written, no upper bound (correction 31.1)")
    # one line per (run, rule, what)
    seen, uniq = set(), []
    for o in out:
        k = (o["run_id"], o["what"], o["rule"])
        if k not in seen:
            seen.add(k)
            uniq.append(o)
    return uniq


# ---------------------------------------------------------------- markdown
def _f(x: Any, nd: int = 3) -> str:
    if x is None:
        return "–"
    if isinstance(x, float):
        return f"{x:.{nd}f}"
    return str(x)


def _st(s: dict[str, Any]) -> str:
    if not s or not s.get("n"):
        return "n 0"
    return f"{s['mean']:.3f} ({s['min']:.3f} to {s['max']:.3f}), n {s['n']}"


def _pm(st: dict[str, Any], runs: list[str]) -> str:
    """D340: a proactive figure, or "not measured, n = 0"."""
    if not st.get("n"):
        return "not measured, n = 0"
    return f"{_st(st)} ({', '.join(f'`{r[-4:]}`' for r in runs)})"


def markdown(rep: dict[str, Any]) -> str:
    L: list[str] = []
    a = L.append
    a("### Runs\n")
    a(
        "| Session | run_id | Scenario | Arm | θ | Status | Outcome | Validity | Target (zone) | Injection source | Detection | Excluded |"
    )
    a("|---|---|---|---|---|---|---|---|---|---|---|---|")
    for r in rep["runs"]:
        inj = r["injection"] or {}
        d = r["detection"] or {}
        tg = r["target"] or {}
        a(
            f"| {r['session']} | `{r['run_id']}` | {r['scenario']} | {r['arm']} | {r['theta']:.2f} | {r['status']} | "
            f"{_f(r['outcome'])} | {'PASS' if r['valid'] else 'FAIL' if r['valid'] is False else '–'} | "
            f"{tg.get('pod')} ({tg.get('zone')}) | {(inj.get('source') or '–').split(' (')[0]} | "
            f"{(d.get('source') or '–').split(' (')[0] if d else ('no reactive detection' if r['arm'] == 'treat' else '–')} | {_f(r['excluded'])} |"
        )
    a("")
    a(
        "Rescoring under each run's own set: "
        + ", ".join(
            f"`{r['run_id'][-4:]}` {r['rescore_mismatches']} of {r['rescored_lines']}"
            for r in rep["runs"]
            if r["rescored_lines"] is not None
        )
        + " (lines whose recomputed score differs from the logged one, of every line with a t_s; "
        "Stop A's tolerance is exact equality).\n"
    )

    a("### n per scenario and arm (37.3)\n")
    a("| Scenario | Arm | θ | Runs | Counted (not excluded) |")
    a("|---|---|---|---|---|")
    for c in rep.get("counts", {}).values():
        a(f"| {c['scenario']} | {c['arm']} | {c['theta']:.2f} | {c['n']} | {c['counted']} |")
    a(f"\nTotal: {sum(c['n'] for c in rep.get('counts', {}).values())} runs.\n")
    nr = rep.get("not_runs") or []
    a(
        "Matrix lines that are not runs (correction 38.1: abort records, run_id null), counted nowhere: "
        + (
            "; ".join(f"{x['session']} {x['scenario']} {x['arm']} ({x['status']})" for x in nr)
            if nr
            else "none in these matrix files"
        )
        + ".\n"
    )

    pre = rep.get("pre_fault_max")
    if pre:
        a(
            f"**D338.** Highest non-stale score before injection across the {pre['n_runs']} counted references: "
            f"**{pre['score']:.6f}** (`{pre['run_id']}` seq {pre['seq']}, inj {pre['dt_s']:+.3f} s). Every θ at or "
            f"below it is shaded ░ *would act before the fault*"
            + (f" (grid 0.00 to {pre['theta_shaded_to']:.2f})" if pre["theta_shaded_to"] is not None else "")
            + ". No operating-point claim is made there.\n"
        )

    for th, pt in rep["per_theta"].items():
        a(f"### θ = {th}\n")
        if pt.get("would_act_before_fault"):
            a("░ **Would act before the fault (D338)**: no operating-point claim at this θ.\n")
        conf = pt["confusion"]
        a("| Fault class | TP | FN | FP | TN |")
        a("|---|---|---|---|---|")
        for k in sorted(conf, key=lambda k: (k == "all", k)):
            c = conf[k]
            a(f"| {k} | {c.get('TP', 0)} | {c.get('FN', 0)} | {c.get('FP', 0)} | {c.get('TN', 0)} |")
        a("")
        a(
            f"- FP rate: **{_f(pt['fp_rate'])}** = {conf['all'].get('FP', 0)} / {pt['fp_denominator']}"
            f" (survived references); TP {pt['tp']}, FN {pt['fn']}, TP rate {_f(pt['tp_rate'])} of {pt['tp'] + pt['fn']}."
        )
        a("- Counts are the replay's (D303). Failed replay checks at this θ (D339; ties are not disagreements, D337):")
        if not pt["failed_checks"]:
            a("  none.")
        for fc in pt["failed_checks"]:
            a(
                f"  - `{fc['run_id']}` ({fc['scenario']}): live {fc['live_cell']}; replayed "
                + ", ".join(f"`{rid[-4:]}` {cell}" for rid, cell in fc["replayed"])
                + f"; {fc['reason']}. The live result wins for this scenario and θ."
            )
        if pt["tps"]:
            a(
                "\n| TP (reference) | Scenario | Crossing (inj +) | Score | Lead time (s) | unrounded | clock bound | Crossing − freeze_before | Detection |"
            )
            a("|---|---|---|---|---|---|---|---|---|")
            for x in pt["tps"]:
                lt = x["lead_time"]
                a(
                    f"| `{x['run_id']}` | {x['scenario']} | {x['crossing_dt_s']:.3f} s | {x['score']:.4f} | **{lt['lead_time_s']}** | "
                    f"{lt['unrounded_s']:.3f} | {_f(lt['clock_bound_s'], 7)} s | {_f(x['crossing_minus_freeze_s'])} s | "
                    f"{x['detection_source'].split(' (')[0]} |"
                )
            if pt["live_promotion_minus_act"]:
                a(
                    "\nLive runs at this θ, promotion − act: "
                    + ", ".join(
                        f"`{p['run_id']}` {p['promotion_minus_act_s']:.3f} s" for p in pt["live_promotion_minus_act"]
                    )
                )
        if pt["fps"]:
            a(
                "\n| FP (reference) | Scenario | Crossing (inj +) | Score | Fault end t_s | Crossing − fault end | Flags |"
            )
            a("|---|---|---|---|---|---|---|")
            for x in pt["fps"]:
                a(
                    f"| `{x['run_id']}` | {x['scenario']} | {x['crossing_dt_s']:.3f} s | {x['score']:.4f} | {_f(x['fault_end_t_s'])} | "
                    f"{_f(x['crossing_minus_fault_end_s'])} s | {'; '.join(x['fault_end_flags'] + x['flags']) or '–'} |"
                )
        a(
            "\n| Fault class | Reference MTTR (s) | Reference disruption (s) | Proactive MTTR (s): live runs that acted before the freeze (D340) | Proactive disruption (s) |"
        )
        a("|---|---|---|---|---|")
        for sc, v in pt["arms"].items():
            pro = v["proactive"]
            a(
                f"| {sc} | {_st(v['reference']['mttr'])} | {_st(v['reference']['disruption'])} | "
                f"{_pm(pro['mttr'], pro['runs'])} | {_pm(pro['disruption'], pro['runs'])} |"
            )
        if pt["live"]:
            a(
                "\n| Live run | Scenario | Acts | First act (inj +) | − freeze | − detection | Score | action_result | Crossed (D335) | Check | Why |"
            )
            a("|---|---|---|---|---|---|---|---|---|---|---|")
            chk = {c["run_id"]: c for c in pt["checks"]}
            for lv in pt["live"]:
                act = lv.get("act") or {}
                c = chk.get(lv["run_id"], {})
                a(
                    f"| `{lv['run_id']}` | {lv['scenario']} | {lv['acts']} | {_f(act.get('dt_inj_s'))} | {_f(act.get('dt_freeze_s'))} | "
                    f"{_f(act.get('dt_detection_s'))} | {_f(act.get('score'), 4)} | {_f(act.get('action_result'))} | "
                    f"{lv.get('crossed')} | **{c.get('result')}** | {c.get('why', '')} |"
                )
            for c in pt["checks"]:
                refs = ", ".join(
                    f"`{x['run_id'][-4:]}` {x['cell']}"
                    + (f" (+{x['crossing']['dt_s']:.3f} s)" if x["crossing"] else "")
                    for x in c["references"]
                )
                a(
                    f"\n- `{c['run_id']}` against {c['scenario']} references at {th}: {refs}"
                    + (f"; window [{c['window_s'][0]:.3f}, {c['window_s'][1]:.3f}] s" if c.get("window_s") else "")
                )
        a("")

    a("### Curve over the full grid\n")
    a("n is the number of counted references behind each rate: FP + TN for the FP rate, TP + FN for the TP rate.\n")
    a("░ marks a θ at or below the highest score before injection: would act before the fault (D338).\n")
    a("| θ | FP | TN | FP rate (n) | TP | FN | TP rate (n) | Mean lead time, s (n) |")
    a("|---|---|---|---|---|---|---|---|")
    prev = None
    for c in rep["curve"]:
        key = (c["FP"], c["TN"], c["TP"], c["FN"], c["lead_time_n"], c["lead_time_mean_s"])
        mark = "" if key != prev else " ″"
        sh = "░ " if c.get("would_act_before_fault") else ""
        a(
            f"| {sh}{c['theta']:.2f} | {c['FP']} | {c['TN']} | {_f(c['fp_rate'])} ({c['FP'] + c['TN']}) | {c['TP']} | {c['FN']} | "
            f"{_f(c['tp_rate'])} ({c['TP'] + c['FN']}) | {_f(c['lead_time_mean_s'])} ({c['lead_time_n']}){mark} |"
        )
        prev = key
    a("")

    a("### Replay checks at every live θ, with each reference's crossing (37.4.1)\n")
    for g in rep.get("replay_checks", []):
        if not g["checks"]:
            continue
        refs = ", ".join(
            f"{x['session'][-2:]} `{x['run_id'][-4:]}` ({x['outcome']}) "
            + (f"+{x['crossing_dt_s']:.3f} s" if x["crossing_dt_s"] is not None else "none")
            for x in g["references"]
        )
        a(f"- **θ {g['theta']:.2f}, {g['scenario']}**: {g['crossed']} of {g['n']} references crossed: {refs}.")
        for c in g["checks"]:
            live = (
                f"crossed ({c['live_kind']}) at inj + {c['live_dt_s']:.3f} s"
                if c["live_crossed"] and c["live_dt_s"] is not None
                else "not crossed"
                if c["live_crossed"] is False
                else _f(c["live_crossed"])
            )
            a(f"  - {c['session'][-2:]} `{c['run_id']}`: live {live}: **{c['result']}**; {c['why'] or ''}")
    a("")

    a("### D340's points: every live act before the freeze (37.4.2)\n")
    pts = rep.get("d340_points") or []
    if not pts:
        a("None.\n")
    else:
        a(
            "| θ | Scenario | n | Session | run_id | Act (inj +) | Act − freeze | action_result | MTTR | Disruption window | "
            "Failed transfers by status code (total) | Present, never acked | Reference MTTR (failed refs) |"
        )
        a("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
        for p in pts:
            codes = ", ".join(f"{k} × {n}" for k, n in p["failed_by_code"].items()) or "none"
            a(
                f"| {p['theta']} | {p['scenario']} | {p['n']} | {p['session']} | `{p['run_id']}` | {_f(p['act_dt_inj_s'])} s | "
                f"{_f(p['act_dt_freeze_s'])} | {p['action_result']} | **{_f(p['mttr_s'])} s** | {_f(p['disruption_s'])} s | "
                f"{codes} ({p['failed_total']}) | {_f(p['present_not_acked'])} | {_st(p['reference_mttr'])} |"
            )
        a("")

    _fp_costs_md(a, rep)

    a("### TP crossings against the freeze (D336, 37.4.3, 44.3)\n")
    a("Live thresholds, every TP of both failing scenarios. A crash reference's freeze is its injection (D254).\n")
    a(
        "| θ | TPs (failing scenarios) | After the freeze | Before the freeze | slow-then-crash: n, before, after | "
        "crash: n, before, after | Crossing − freeze_before, per TP |"
    )
    a("|---|---|---|---|---|---|---|")
    for t in rep.get("tp_vs_freeze", []):
        bs = t.get("by_scenario") or {}
        cols = " | ".join(
            f"{bs[sc]['n']}, {bs[sc]['before']}, {bs[sc]['after']}" if sc in bs else "–"
            for sc in ("slow-then-crash", "crash")
        )
        a(
            f"| {t['theta']} | {t['n']} | {t['after_freeze']} | {t['before_freeze']} | {cols} | "
            + (
                "; ".join(
                    f"`{x['run_id'][-4:]}` ({x['scenario']}) {x['crossing_minus_freeze_s']:+.3f} s" for x in t["tps"]
                )
                or "–"
            )
            + " |"
        )
    a("")
    _tp_grid_md(a, rep)
    _fe_md(a, rep)

    v = rep["validation"]
    a(
        f"### Replay validation\n\nPasses {v['passes']} of {v['with_majority']} checks with a majority "
        f"(proportion {_f(v['proportion'])}); ties (no majority, D337): {v['ties']}; not judged: {v['not_judged']}. "
        f"Live-wins disagreements: {len(rep['live_wins'])}.\n"
    )

    a("### Post-detection acts (D335)\n")
    if not rep["post_detection"]:
        a("None.\n")
    else:
        a(
            "| run_id | θ | Act − injection | − freeze | − detection | Score | Norms | Gates; latched | Sent (http) | "
            "action_result (new leader) | What the history rows show (24.5) | DELETE status | Non-acked transfers (run) | Disruption window (run) |"
        )
        a("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for p in rep["post_detection"]:
        hist_before = ", ".join(f"TL {h['tl']} → {h['new_leader']} at {h['t_s']:.3f}" for h in p["history_before_act"])
        dele = _f(p["delete_http_status"]) if p["delete_http_status"] is not None else "– (no DELETE sent)"
        a(
            f"| `{p['run_id']}` ({p['scenario']}) | {p['theta']:.2f} | {p['act_minus_injection_s']:.3f} s | "
            f"{_f(p['act_minus_freeze_s'])} s | {p['act_minus_detection_s']:+.3f} s | {p['score']:.4f} | "
            f"{', '.join(f'{k} {_f(x, 4)}' for k, x in p['norms'].items())} "
            f"(raw {', '.join(f'{k} {x * 1000:.3f} ms' for k, x in p['raw'].items() if x is not None)}) | "
            f"{', '.join(k for k, x in (p['gates'] or {}).items() if x is True)} true; latched {p['latched']} | "
            f"{p['sent_to']} ({p['http_status']}) | **{p['action_result']}** ({p['new_leader']}) | "
            f"before the act: {hist_before or 'none'}; {p['history_shows']} | {dele} | "
            f"{p['non_acknowledged_transfers']} ({', '.join(f'{k} × {n}' for k, n in p['failed_by_code'].items())}) | "
            f"{_f(p['disruption_s'])} s (t_s {_f(p['disruption_start_t_s'])} to {_f(p['disruption_end_t_s'])}) |"
        )
    if rep["post_detection"]:
        a("\n**Each act's own cost (correction 31.4)**, beside the run's reactive MTTR and disruption:\n")
        a(
            "| run_id | θ | Act t_s | Promotion it caused (31.2) | Recovery after it (t_s) | Failed transfers sent act → recovery, by code | "
            "That promotion's disruption window | Reactive MTTR | Reactive disruption (recovery t_s) |"
        )
        a("|---|---|---|---|---|---|---|---|---|")
        for p in rep["post_detection"]:
            c = p.get("act_cost") or {}
            cp = c.get("promotion_t_s")
            ds = (c.get("disruption_start") or {}).get("done_t_s")
            codes = ", ".join(f"{k} × {n}" for k, n in (c.get("failed_by_code") or {}).items()) or "none"
            a(
                f"| `{p['run_id']}` | {p['theta']:.2f} | {_f(c.get('act_t_s'))} | "
                + (f"t_s {cp:.3f} (act + {cp - c['act_t_s']:.3f} s)" if cp is not None else _f(c.get("why")))
                + f" | {_f(c.get('recovery_t_s'))} | **{_f(c.get('failed_sent_act_to_recovery'))}** ({codes}) | "
                f"**{_f(c.get('disruption_s'))} s** (t_s {_f(ds)} to {_f(c.get('recovery_t_s'))}) | "
                f"{_f(p.get('reactive_mttr_s'))} s | {_f(p['disruption_s'])} s ({_f(p.get('reactive_end_t_s'))}) |"
            )
    a("")

    a("### Treat runs' detection (correction 31.2)\n")
    a(
        "An act causes the first promotion within 15 s after it, unless it came after the freeze and before the "
        "earlier of the thaw and the reactive promotion (D344 as amended by 37.1). Detection is D301 on the first "
        "promotion the act did not cause.\n"
    )
    a(
        "| Session | run_id | Scenario | θ | Act (inj +) | Freeze (inj +) | Promotions (t_s, new leader) | Caused by the act | Detection | Live cell |"
    )
    a("|---|---|---|---|---|---|---|---|---|---|")
    for t in rep["treat_detection"]:
        inj = t["inj_t_s"] or 0.0
        pr = "; ".join(f"{x['t_s']:.3f} TL {x['tl']} → {x['new_leader']}" for x in t["promotions"]) or "none"
        cp = t["caused_promotion"]
        d = t["detection"]
        a(
            f"| {t['session']} | `{t['run_id']}` | {t['scenario']} | {t['theta']:.2f} | "
            f"{_f(None if t['act_t_s'] is None else t['act_t_s'] - inj)} | "
            f"{_f(None if t['freeze_before_t_s'] is None else t['freeze_before_t_s'] - inj)} | {pr} | "
            + (f"{cp['t_s']:.3f} → {cp['new_leader']}" if cp else "none")
            + f" ({t['cause']}) | "
            + (f"{d['t_s']:.3f} ({d['source'].split(' (')[0]}, {d['member']})" if d else f"**{t['detection_note']}**")
            + f" | {t['kind'] or ('not crossed' if t['crossed'] is False else _f(t['crossed']))}: {t['why']} |"
        )
    a("")

    a("### Crossings after the 83.041 s window (correction 31.1)\n")
    a("Plan 3.3 as written: no upper bound on a survived reference's crossing. Every flagged crossing:\n")
    if not rep["flagged_crossings"]:
        a("None.\n")
    else:
        a("| run_id | Scenario | Cell | seq | Crossing (inj +) | Score | θ range |")
        a("|---|---|---|---|---|---|---|")
        for x in rep["flagged_crossings"]:
            a(
                f"| `{x['run_id']}` | {x['scenario']} | {x['cell']} | {x['seq']} | {x['dt_s']:.3f} s | {x['score']:.4f} | "
                f"{x['theta_from']:.2f} to {x['theta_to']:.2f} ({len(x['thetas'])}) |"
            )
        a("")

    a("### Failed transfers by status code (item 140)\n")
    a(
        "| run_id | Scenario | Arm | θ | Failed transfers by status and code | Total | Sent, never acknowledged | Present, never acknowledged | Data loss |"
    )
    a("|---|---|---|---|---|---|---|---|---|")
    for t in rep["transfers"]:
        codes = ", ".join(f"{k} × {n}" for k, n in t["failed_by_code"].items()) or "none"
        a(
            f"| `{t['run_id']}` | {t['scenario']} | {t['arm']} | {t['theta']:.2f} | {codes} | {t['failed_total']} | "
            f"{_f(t['sent_not_acked'])} | **{_f(t['present_not_acked'])}** | {_f(t['data_loss'])} |"
        )
    a("")

    a("### Steady levels and targets (correction 20, OQ83)\n")
    a(
        "Medians over the evaluations before injection (raw signals: every non-stale one; client-side: 30 ≤ t_s < injection).\n"
    )
    a(
        "| Session | run_id | Scenario, arm | Target pod | Zone | repl_lag (ms) | write_mean (ms) | Client-side mean (ms), n |"
    )
    a("|---|---|---|---|---|---|---|---|")
    for s in rep["steady"]:
        tg = s["target"] or {}
        a(
            f"| {s['session']} | `{s['run_id']}` | {s['scenario']} {s['arm']} {s['theta']:.2f} | {tg.get('pod')} | {tg.get('zone')} | "
            f"{_f(s['repl_lag_ms'])} | {_f(s['write_mean_ms'])} | {_f(s['client_mean_ms'])}, {s['client_n']} |"
        )
    for k, e in rep["earlier_steady"].items():
        a(
            f"| {k} | – | – | – | – | {_f(e['repl_lag_ms'])} | {_f(e['write_mean_ms'])} | {_f(e['client_mean_ms'])} ({e['source']}) |"
        )
    a("")
    a(
        "Clock bounds (largest |offset| of the db nodes, node-clock-check.sh pre-runs and post-runs): "
        + "; ".join(f"{s} {_f(c['max_abs_offset_s'], 7)} s (n {c['n']})" for s, c in rep["clocks"].items())
        + ".\n"
    )

    a("### Analysis overrides\n")
    a("| run_id | What | Rule |")
    a("|---|---|---|")
    for o in rep["overrides"]:
        a(f"| `{o['run_id']}` | {o['what']} | {o['rule']} |")
    a("")
    a("### Excluded or discarded runs\n")
    if not rep["excluded"]:
        a("None.\n")
    for x in rep["excluded"]:
        a(f"- `{x['run_id']}` ({x['scenario']} {x['arm']}): {x['why']}")
    return "\n".join(L) + "\n"


def _fp_costs_md(a, rep: dict[str, Any]) -> None:
    """44.2's tables: FP acts' costs, then the survived references' own costs."""
    a("### False positives' acts and the survived references' costs (44.2)\n")
    a(
        "A live act in a scenario not expected to fail prevented no failure, so it is not a D340 point. "
        "Its cost is the run's failed transfers and the disruption window of the promotion it caused.\n"
    )
    fpa = rep.get("fp_act_costs") or []
    if not fpa:
        a("No live act in a survived scenario.\n")
    else:
        a(
            "| θ | Scenario | Session | run_id | Act (inj +) | action_result | Promotion caused | "
            "Failed transfers by status code (total) | Present, never acked | Disruption window | MTTR |"
        )
        a("|---|---|---|---|---|---|---|---|---|---|---|")
        for p in fpa:
            cp = p["caused_promotion"]
            cps = f"TL {cp['tl']} → {cp['new_leader']}" if cp else "none"
            codes = ", ".join(f"{k} × {n}" for k, n in p["failed_by_code"].items()) or "none"
            a(
                f"| {p['theta']:.2f} | {p['scenario']} | {p['session']} | `{p['run_id']}` | {_f(p['act_dt_inj_s'])} s | "
                f"{p['action_result']} | {cps} | {codes} ({p['failed_total']}) | {_f(p['present_not_acked'])} | "
                f"**{_f(p['disruption_s'])} s** | {_f(p['mttr_s'])} s |"
            )
        a("")
    sc_ = rep.get("survival_costs") or []
    if sc_:
        a("Survived references' own cost (D320), for comparison:\n")
        a(
            "| Scenario | Session | run_id | Failed transfers by status code (total) | Fault cost t_s range | Present, never acked |"
        )
        a("|---|---|---|---|---|---|")
        for x in sc_:
            codes = ", ".join(f"{k} × {n}" for k, n in x["failed_by_code"].items()) or "none"
            rng = x["fault_cost_t_s"]
            rs = f"{_f(rng[0])} to {_f(rng[1])}" if rng and rng[0] is not None else "–"
            a(
                f"| {x['scenario']} | {x['session']} | `{x['run_id']}` | {codes} ({x['failed_total']}) | {rs} | "
                f"{_f(x['present_not_acked'])} |"
            )
        a("")


def _tp_grid_md(a, rep: dict[str, Any]) -> None:
    """44.3 over the whole grid, ranges with equal counts merged."""
    g = rep.get("tp_vs_freeze_grid") or {}
    if not g.get("grid"):
        return
    a(
        "Over the whole grid (44.3): TPs per scenario before and after the freeze; θ ranges with the same counts merged.\n"
    )
    a("| θ | slow-then-crash TPs | before | after | crash TPs | before | after |")
    a("|---|---|---|---|---|---|---|")
    groups: list[list[Any]] = []
    for row in g["grid"]:
        key = tuple((row[sc]["n"], row[sc]["before"], row[sc]["after"]) for sc in ("slow-then-crash", "crash"))
        if groups and groups[-1][2] == key:
            groups[-1][1] = row["theta"]
        else:
            groups.append([row["theta"], row["theta"], key])
    for s0, s1, k in groups:
        th = f"{s0:.2f}" if s0 == s1 else f"{s0:.2f} to {s1:.2f}"
        a(f"| {th} | {k[0][0]} | {k[0][1]} | {k[0][2]} | {k[1][0]} | {k[1][1]} | {k[1][2]} |")
    a("")
    a(
        "Per failed reference: at a θ up to the highest score before the freeze the TP comes before it; above that "
        "and up to the highest score before detection, after it; above both, an FN.\n"
    )
    a(
        "| Scenario | Session | run_id | Freeze − injection | Highest score before the freeze (inj +) | Highest score before detection (inj +) |"
    )
    a("|---|---|---|---|---|---|")
    for x in g["references"]:
        mf, md = x["max_before_freeze"], x["max_before_detection"]
        a(
            f"| {x['scenario']} | {x['session']} | `{x['run_id']}` | {_f(x['freeze_minus_inj_s'])} s | "
            + (f"{mf['score']:.4f} (+{mf['dt_s']:.3f} s)" if mf else "none")
            + " | "
            + (f"{md['score']:.4f} (+{md['dt_s']:.3f} s)" if md else "none")
            + " |"
        )
    a("")


def _fe_md(a, rep: dict[str, Any]) -> None:
    """44.4's data: each slow reference's scores under Fe alone."""
    fe = rep.get("fe_scores") or []
    if not fe:
        return
    a("### Scores under Fe alone (44.4)\n")
    a(
        "Judged, non-stale evaluations from injection to the freeze (slow-then-crash) or the fault end (slow-recovers, D341).\n"
    )
    a("| Scenario | Session | run_id | Outcome | Window end | Window (s) | n | Median | Max |")
    a("|---|---|---|---|---|---|---|---|---|")
    for x in fe:
        a(
            f"| {x['scenario']} | {x['session']} | `{x['run_id']}` | {x['outcome']} | {x['end']} | {_f(x['window_s'])} | "
            f"{x['n']} | {_f(x['median'], 4)} | {_f(x['max'], 4)} |"
        )
    a("")
