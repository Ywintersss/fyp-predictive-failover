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

MTTR for the treatment arm at θ (decision taken alone, p7-d.md): per failed
reference opportunity, a TP takes the mean MTTR of the live runs of that
scenario at θ that crossed before their detection (none: unknown, counted
apart), and an FN takes the reference's own MTTR ("fell back to reactive
detection", plan 3.3). The reference arm is the failed references' own MTTR.
"""

from __future__ import annotations

import re
import statistics
from pathlib import Path
from typing import Any

from . import classify, replay
from .dataset import FAILS, RunInfo, clock_offsets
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
            if lv.get("crossed") and lv.get("act"):
                pr = (by_id[lv["run_id"]].analysis.get("outcome") or {}).get("promotion_t_s")
                if pr is not None:
                    promo_minus_act.append({"run_id": lv["run_id"], "promotion_minus_act_s": pr - lv["act"]["t_s"]})
        # MTTR and disruption per arm and fault class.
        arms: dict[str, Any] = {}
        for sc in sorted({r.scenario for r in cref}):
            sref = [r for r in cref if r.scenario == sc]
            failed = [r for r in sref if r.outcome == "failed"]
            lv_sc = [by_id[lv["run_id"]] for lv in live_at if lv["scenario"] == sc and lv.get("crossed")]
            live_mttr = [_metric(x, "mttr_s") for x in lv_sc if _metric(x, "mttr_s") is not None]
            live_dis = [_metric(x, "disruption_s") for x in lv_sc if _metric(x, "disruption_s") is not None]
            treat_mttr, unknown = [], 0
            for r in failed:
                if cells[r.run_id][th]["cell"] == "TP":
                    if live_mttr:
                        treat_mttr.append(statistics.fmean(live_mttr))
                    else:
                        unknown += 1
                else:
                    treat_mttr.append(_metric(r, "mttr_s"))
            arms[sc] = {
                "reference": {
                    "mttr": _stats([_metric(r, "mttr_s") for r in failed]),
                    "disruption": _stats([_metric(r, "disruption_s") for r in failed]),
                },
                "treatment": {
                    "mttr": _stats(treat_mttr),
                    "tp_without_live_mttr": unknown,
                    "live_mttr": _stats(live_mttr),
                    "live_disruption": _stats(live_dis),
                    "live_runs": [x.run_id for x in lv_sc],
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
            "arms": arms,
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

    return {
        "sessions": sessions,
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
        "per_theta": per_theta,
        "curve": curve,
        "post_detection": ev["post_detection"],
        "validation": ev["validation"],
        "checks": ev["checks"],
        "live_wins": ev["live_wins"],
        "transfers": transfers,
        "steady": steady,
        "earlier_steady": EARLIER_STEADY,
        "overrides": overrides(runs, ev, per_theta),
        "excluded": [
            {"run_id": r.run_id, "scenario": r.scenario, "arm": r.arm, "why": r.excluded} for r in runs if r.excluded
        ],
    }


def overrides(runs: list[RunInfo], ev: dict[str, Any], per_theta: dict[str, Any]) -> list[dict[str, Any]]:
    """Every place a non-default rule applied (correction 23.5)."""
    out: list[dict[str, Any]] = []

    def add(run_id: str, what: str, rule: str) -> None:
        out.append({"run_id": run_id, "what": what, "rule": rule})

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
    for th, pt in per_theta.items():
        for fp in pt["fps"]:
            for f in fp["fault_end_flags"]:
                add(fp["run_id"], f"at {th}: {f}", "correction 23.4")
        for x in pt["tps"] + pt["fps"]:
            for f in x["flags"]:
                add(x["run_id"], f"at {th}: crossing {f}", "replay, no upper bound (decision taken alone)")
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
            f"{(d.get('source') or '–').split(' (')[0] if d else '–'} | {_f(r['excluded'])} |"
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

    for th, pt in rep["per_theta"].items():
        a(f"### θ = {th}\n")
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
            "\n| Fault class | Reference MTTR (s) | Reference disruption (s) | Treatment MTTR (s) | TP with no live MTTR | Live MTTR | Live disruption |"
        )
        a("|---|---|---|---|---|---|---|")
        for sc, v in pt["arms"].items():
            a(
                f"| {sc} | {_st(v['reference']['mttr'])} | {_st(v['reference']['disruption'])} | {_st(v['treatment']['mttr'])} | "
                f"{v['treatment']['tp_without_live_mttr']} | {_st(v['treatment']['live_mttr'])} | {_st(v['treatment']['live_disruption'])} |"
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
    a("| θ | FP | TN | FP rate (n) | TP | FN | TP rate (n) | Mean lead time, s (n) |")
    a("|---|---|---|---|---|---|---|---|")
    prev = None
    for c in rep["curve"]:
        key = (c["FP"], c["TN"], c["TP"], c["FN"], c["lead_time_n"], c["lead_time_mean_s"])
        mark = "" if key != prev else " ″"
        a(
            f"| {c['theta']:.2f} | {c['FP']} | {c['TN']} | {_f(c['fp_rate'])} ({c['FP'] + c['TN']}) | {c['TP']} | {c['FN']} | "
            f"{_f(c['tp_rate'])} ({c['TP'] + c['FN']}) | {_f(c['lead_time_mean_s'])} ({c['lead_time_n']}){mark} |"
        )
        prev = key
    a("")

    v = rep["validation"]
    a(
        f"### Replay validation\n\nPasses {v['passes']} of {v['with_majority']} checks with a majority "
        f"(proportion {_f(v['proportion'])}); ties (no majority, D337): {v['ties']}; not judged: {v['not_judged']}. "
        f"Live-wins disagreements: {len(rep['live_wins'])}.\n"
    )

    a("### Post-detection acts (D335)\n")
    if not rep["post_detection"]:
        a("None.\n")
    for p in rep["post_detection"]:
        a(
            f"- `{p['run_id']}` ({p['scenario']}, θ {p['theta']:.2f}): act − injection {p['act_minus_injection_s']:.3f} s, "
            f"− freeze {_f(p['act_minus_freeze_s'])} s, − detection {p['act_minus_detection_s']:+.3f} s; score {p['score']:.4f}, "
            f"norms {', '.join(f'{k} {_f(x, 4)}' for k, x in p['norms'].items())} "
            f"(raw {', '.join(f'{k} {x * 1000:.3f} ms' for k, x in p['raw'].items() if x is not None)}); "
            f"gates {', '.join(f'{k} {x}' for k, x in (p['gates'] or {}).items())}; latched before the act {p['latched']}; "
            f"http {p['http_status']} to {p['sent_to']}; action_result **{p['action_result']}** (new leader {p['new_leader']}); "
            f"second history rows: {', '.join(f'TL {h["tl"]} → {h["new_leader"]} at t_s {h["t_s"]:.3f}' for h in p['second_history_rows']) or 'none'}; "
            f"non-acknowledged transfers {p['non_acknowledged_transfers']} ({', '.join(f'{k} × {n}' for k, n in p['failed_by_code'].items())}); "
            f"disruption window {_f(p['disruption_s'])} s (t_s {_f(p['disruption_start_t_s'])} to {_f(p['disruption_end_t_s'])})."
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
