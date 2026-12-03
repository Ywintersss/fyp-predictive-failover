"""Figure 3.2's cells, the live runs and the replay check (brief P7 5.2;
plan 3.3; D303, D311, D335, D337).

Cells, per (reference, θ), from replay.first_crossing:

    failed   + crossing -> TP      failed   + none -> FN
    survived + crossing -> FP      survived + none -> TN

A reference that feeds no cell (dataset.RunInfo.excluded: discarded,
mis-sized, no outcome, invalid) is listed, never counted.

Live runs (arm treat, act at θ). D335: the run's first act counts for its
cell and its replay check only if it comes before the run's own detection
(D301; outcome.py keeps it as detection_if_read_as_reference). An act after
detection makes the run "not crossed", and the act goes in the
post-detection table. An act between the freeze and detection counts as
crossed, with its action_result beside it. A treat run's detection is
correction 31.2's: D301 on the first promotion its act did not cause
(outcome.treat_detection); with none, "no reactive detection", and an act
counts.

A gate-refused crossing (skip_gate, correction 31.3, D345): the run is
"crossed, refused" for the replay check, timed at its first near-placed
skip_gate line before detection, even when the run acts later (correction
37.2). The later act is reported beside it (later_act: its time and
action_result; post_detection when it came at or after detection, D335).
The crossing has no MTTR or disruption (it is not an act) and is listed
under overrides with the refusing gate. A skip_gate after the run's first
act is not the first crossing: the act keeps its time.

Replay check (plan 3.3), against the same scenario's counted references at
the live run's θ: the majority cell (crossed or not). D337: an even split is
"no majority": neither pass nor fail, and the live result stands. Otherwise
pass if the live cell equals the majority and, when both crossed, the live
act's time from its own injection lies in [earliest, latest] of the crossing
references widened by one evaluation (5 s) each side. A failed check is a
disagreement: the live result wins for that scenario and θ (listed).
Validation proportion = passes / checks with a majority, ties beside it.
"""

from __future__ import annotations

from collections import Counter
from typing import Any

from . import metrics, replay
from .dataset import RunInfo

WIDEN_S = 5.0  # one evaluation


def cell(outcome: str, crossing: dict[str, Any] | None) -> str:
    if outcome == "failed":
        return "TP" if crossing else "FN"
    if outcome == "survived":
        return "FP" if crossing else "TN"
    raise ValueError(f"no cell for outcome {outcome!r}")


def references(runs: list[RunInfo]) -> list[RunInfo]:
    return [r for r in runs if r.arm == "ref"]


def counted(runs: list[RunInfo]) -> list[RunInfo]:
    return [r for r in runs if r.excluded is None and r.trace is not None]


def ref_cells(refs: list[RunInfo], grid: tuple[float, ...] = replay.GRID) -> dict[str, dict[float, dict[str, Any]]]:
    """run_id -> θ -> {cell, crossing}."""
    out: dict[str, dict[float, dict[str, Any]]] = {}
    for r in counted(refs):
        rp = replay.replay(r.trace, grid)
        out[r.run_id] = {th: {"cell": cell(r.outcome, c), "crossing": c} for th, c in rp.items()}
    return out


def confusion(
    refs: list[RunInfo], cells: dict[str, dict[float, dict[str, Any]]], theta: float, by_class: bool = False
) -> dict[str, Counter]:
    """{'all': Counter(TP=..), and per scenario when by_class}."""
    res: dict[str, Counter] = {"all": Counter()}
    for r in counted(refs):
        c = cells[r.run_id][theta]["cell"]
        res["all"][c] += 1
        if by_class:
            res.setdefault(r.scenario, Counter())[c] += 1
    return res


def rate(n: int, d: int) -> float | None:
    return None if d == 0 else n / d


def live(r: RunInfo) -> dict[str, Any]:
    """One live run, under D335."""
    inj = r.inj_t_s
    det = r.detection_t_s
    first = r.acts[0] if r.acts else None
    gate_refused = [
        {
            "seq": x["seq"],
            "t_s": x.get("t_s"),
            "method": x.get("t_s_method"),
            "gate": x.get("gate"),
            "score": x.get("score"),
        }
        for x in r.run.lines
        if x.get("decision") == "skip_gate"
    ]
    td = r.treat_detection or {}
    res: dict[str, Any] = {
        "run_id": r.run_id,
        "scenario": r.scenario,
        "theta": r.theta,
        "inj_t_s": inj,
        "detection": r.detection,
        "detection_note": td.get("detection_note"),
        "act_cause": td.get("cause"),
        "caused_promotion": td.get("caused_promotion"),
        "gate_refused": gate_refused,
        "acts": len(r.acts),
        "kind": None,
    }
    # 31.3: the first near-placed skip_gate before detection.
    refused = next(
        (g for g in gate_refused if g["method"] == "near" and g["t_s"] is not None and (det is None or g["t_s"] < det)),
        None,
    )
    res["first_refused"] = (
        None if refused is None else {**refused, "dt_inj_s": refused["t_s"] - inj if inj is not None else None}
    )
    if first is None:
        if refused is not None:
            res.update(
                crossed=True,
                kind="crossed, refused",
                act=None,
                why=f"no act; gate-refused crossing at inj + {res['first_refused']['dt_inj_s']:.3f} s "
                f"(gate {refused['gate']}): crossed, refused (31.3)",
            )
            return res
        res.update(crossed=False, act=None, why="no act line")
        return res
    act_t = first.get("t_s")
    ar = next((x for x in r.action_results if x.get("ref_seq") == first.get("seq")), None)
    act = {
        "seq": first["seq"],
        "t_s": act_t,
        "method": first.get("t_s_method"),
        "dt_inj_s": act_t - inj if act_t is not None and inj is not None else None,
        "dt_freeze_s": act_t - r.freeze_before_t_s if act_t is not None and r.freeze_before_t_s is not None else None,
        "dt_detection_s": act_t - det if act_t is not None and det is not None else None,
        "score": first.get("score"),
        "norms": {k: (v or {}).get("norm") for k, v in (first.get("signals") or {}).items()},
        "raw": {k: (v or {}).get("raw") for k, v in (first.get("signals") or {}).items()},
        "gates": first.get("gates"),
        "latched_before": (first.get("gates") or {}).get("latched"),
        "http_status": (first.get("action") or {}).get("http_status"),
        "sent_to": (first.get("action") or {}).get("member"),
        "body": (first.get("action") or {}).get("body"),
        "action_result": ar.get("result") if ar else None,
        "action_result_t_s": ar.get("t_s") if ar else None,
        "new_leader": ar.get("new_leader") if ar else None,
        "timeline": ar.get("timeline") if ar else None,
    }
    res["act"] = act
    if first.get("t_s_method") != "near":
        res.update(crossed=None, why="act line placed by the anchor: not judged (rule 6.2)")
        return res
    if refused is not None and refused["t_s"] < act_t:
        # 37.2 (D345): the crossing is the first skip_gate line; the later act goes beside it.
        post = det is not None and act_t >= det
        res["later_act"] = {
            "seq": act["seq"],
            "t_s": act_t,
            "dt_inj_s": act["dt_inj_s"],
            "dt_freeze_s": act["dt_freeze_s"],
            "action_result": act["action_result"],
            "http_status": act["http_status"],
            "post_detection": post,
        }
        res.update(
            crossed=True,
            kind="crossed, refused",
            post_detection=post,
            why=f"gate-refused crossing at inj + {res['first_refused']['dt_inj_s']:.3f} s (gate {refused['gate']}): "
            f"crossed, refused, timed at the first skip_gate line (31.3, 37.2); later act at inj + "
            f"{act['dt_inj_s']:.3f} s, {act['action_result']}"
            + (f", {act_t - det:+.3f} s after detection (D335)" if post else ""),
        )
        return res
    if det is not None and act_t >= det:
        res.update(crossed=False, post_detection=True, why=f"act {act_t - det:+.3f} s after detection (D335)")
        return res
    res.update(crossed=True, post_detection=False, kind="act")
    if det is None:
        res["why"] = "act; no reactive detection (31.2)"
    elif r.freeze_before_t_s is not None and act_t >= r.freeze_before_t_s:
        res["why"] = "act between the freeze and detection: counts as crossed (D335)"
    else:
        res["why"] = "act before detection"
    return res


def post_detection_row(r: RunInfo, lv: dict[str, Any]) -> dict[str, Any]:
    """The post-detection acts table (correction 23.3a)."""
    act = lv["act"]
    promo_t = (r.analysis.get("outcome") or {}).get("promotion_t_s")
    second = [h for h in r.history_in_run if promo_t is not None and h["t_s"] > promo_t]
    m = r.analysis.get("metrics") or {}
    # Correction 24.5: what the history rows show beside action_result (23.1:
    # "switched" only means the leader changed within 15 s, and "cancelled"
    # can carry a 404), and the DELETE's HTTP status where it is logged.
    act_t = act["t_s"]
    ar = next((x for x in r.action_results if x.get("ref_seq") == act.get("seq")), None)
    cancel = ((ar or {}).get("action") or {}).get("cancel")
    after = [h for h in r.history_in_run if act_t is not None and h["t_s"] > act_t]
    before = [h for h in r.history_in_run if act_t is not None and h["t_s"] <= act_t and h["t_s"] >= (r.inj_t_s or 0)]
    res = act["action_result"]
    if res == "switched":
        match = [h for h in after if h["new_leader"] == act["new_leader"]]
        shows = (
            f"history row after the act names {act['new_leader']} (TL {match[0]['tl']} at t_s {match[0]['t_s']:.3f}): "
            "the act's own switchover"
            if match
            else f"no history row after the act names {act['new_leader']}: the leader change may be reactive"
        )
    elif res == "cancelled":
        shows = f"cancelled; DELETE /switchover answered {(cancel or {}).get('http_status')}" + (
            " (no key left: 404)" if (cancel or {}).get("http_status") == 404 else ""
        )
    else:
        shows = f"{res}; history rows after the act: {len(after)}"
    return {
        "run_id": r.run_id,
        "scenario": r.scenario,
        "theta": r.theta,
        "act_minus_injection_s": act["dt_inj_s"],
        "act_minus_freeze_s": act["dt_freeze_s"],
        "act_minus_detection_s": act["dt_detection_s"],
        "score": act["score"],
        "norms": act["norms"],
        "raw": act["raw"],
        "gates": act["gates"],
        "latched": act["latched_before"],
        "http_status": act["http_status"],
        "sent_to": act["sent_to"],
        "action_result": act["action_result"],
        "new_leader": act["new_leader"],
        "second_history_rows": second,
        "history_before_act": before,
        "history_after_act": after,
        "history_shows": shows,
        "delete_http_status": (cancel or {}).get("http_status") if cancel else None,
        "act_cost": act_cost(r, act_t, (r.treat_detection or {}).get("caused_promotion")),
        "reactive_mttr_s": m.get("mttr_s"),
        "reactive_end_t_s": (m.get("end") or {}).get("done_t_s"),
        "non_acknowledged_transfers": (r.row_ids or {}).get("sent_not_acked"),
        "failed_by_code": r.failed_by_code,
        "disruption_s": m.get("disruption_s"),
        "disruption_start_t_s": (m.get("disruption_start") or {}).get("done_t_s"),
        "disruption_end_t_s": (m.get("end") or {}).get("done_t_s"),
    }


def act_cost(r: RunInfo, act_t: float | None, caused: dict[str, Any] | None) -> dict[str, Any]:
    """Correction 31.4: a post-detection act's own cost, from the act to the
    recovery after the promotion it caused (31.2)."""
    if act_t is None:
        return {"why": "act not placed"}
    if caused is None:
        return {"why": "the act caused no promotion (31.2): no recovery to end its cost"}
    return metrics.act_cost(r.run, act_t, caused["t_s"])


def check(lv: dict[str, Any], scenario_refs: list[RunInfo], cells: dict[str, dict[float, dict[str, Any]]]) -> dict:
    """The replay check of one live run against its scenario's references."""
    th = round(lv["theta"], 2)
    rows = []
    for r in counted(scenario_refs):
        c = cells[r.run_id][th]
        rows.append({"run_id": r.run_id, "cell": c["cell"], "crossing": c["crossing"]})
    crossed = [x for x in rows if x["crossing"]]
    n_c, n_n = len(crossed), len(rows) - len(crossed)
    res: dict[str, Any] = {
        "run_id": lv["run_id"],
        "scenario": lv["scenario"],
        "theta": th,
        "references": rows,
        "crossed": n_c,
        "not_crossed": n_n,
        "live_crossed": lv["crossed"],
        "live_kind": lv.get("kind"),
        "live_dt_s": (
            (lv.get("first_refused") or {}).get("dt_inj_s")
            if lv.get("kind") == "crossed, refused"
            else (lv.get("act") or {}).get("dt_inj_s")
        )
        if lv["crossed"]
        else None,
    }
    if not rows:
        res.update(result="no references", majority=None)
        return res
    if lv["crossed"] is None:
        res.update(result="not judged", majority=None)
        return res
    if n_c == n_n:
        res.update(
            result="no majority", majority=None, why="the references split evenly (D337): the live result stands"
        )
        return res
    maj = n_c > n_n
    res["majority"] = "crossed" if maj else "not crossed"
    if lv["crossed"] != maj:
        res.update(
            result="fail", why=f"live {'crossed' if lv['crossed'] else 'not crossed'}, majority {res['majority']}"
        )
        return res
    if maj:
        lo = min(x["crossing"]["dt_s"] for x in crossed) - WIDEN_S
        hi = max(x["crossing"]["dt_s"] for x in crossed) + WIDEN_S
        res["window_s"] = [lo, hi]
        dt = res["live_dt_s"]
        what = "gate-refused crossing" if lv.get("kind") == "crossed, refused" else "act"
        if not (lo <= dt <= hi):
            res.update(result="fail", why=f"live {what} at inj + {dt:.3f} s, outside [{lo:.3f}, {hi:.3f}]")
            return res
        res.update(result="pass", why=f"live {what} at inj + {dt:.3f} s, inside [{lo:.3f}, {hi:.3f}]")
        return res
    res.update(result="pass", why="live not crossed, majority not crossed")
    return res


def evaluate(runs: list[RunInfo], grid: tuple[float, ...] = replay.GRID) -> dict[str, Any]:
    refs = references(runs)
    cells = ref_cells(refs, grid)
    lives = [r for r in runs if r.arm == "treat" and r.excluded is None]
    lv = {r.run_id: live(r) for r in lives}
    checks = []
    post = []
    for r in lives:
        sc_refs = [x for x in refs if x.scenario == r.scenario]
        checks.append(check(lv[r.run_id], sc_refs, cells))
        if lv[r.run_id].get("post_detection"):
            post.append(post_detection_row(r, lv[r.run_id]))
    majority_checks = [c for c in checks if c["result"] in ("pass", "fail")]
    passes = sum(1 for c in majority_checks if c["result"] == "pass")
    return {
        "cells": cells,
        "live": lv,
        "checks": checks,
        "post_detection": post,
        "validation": {
            "passes": passes,
            "with_majority": len(majority_checks),
            "proportion": rate(passes, len(majority_checks)),
            "ties": sum(1 for c in checks if c["result"] == "no majority"),
            "not_judged": sum(1 for c in checks if c["result"] in ("not judged", "no references")),
        },
        "live_wins": [c for c in checks if c["result"] == "fail"],
    }
