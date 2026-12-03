"""Stop D's full checks over docs/evidence (P7 correction 23.7).

Runs the whole path (dataset.load_sessions -> report.report) on session 6's
matrix and checks what p7-s6.md implies; then, over sessions 6 and 7,
correction 31's rulings against p7-s6.md and p7-s7.md; then interim 4
(correction 37) over sessions 6 to 8 against p7-s8.md; and the final report
(correction 44) over sessions 6 to 9 against p7-s9.md. A disagreement is printed as DIFFERS
with both sides; nothing is bent to match. Exit 0 when every check passes or
is a documented difference (see p7-d.md); 1 otherwise.

    cd infra/analysis && uv run python scripts/stop_d_checks.py [--evidence DIR]
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from fyp_analysis import replay
from fyp_analysis.dataset import load_sessions
from fyp_analysis.report import report

R = {
    1: "r-20261201T094513Z-ee8a",
    2: "r-20261201T095708Z-9dc0",
    3: "r-20261201T100952Z-2b72",
    4: "r-20261201T102229Z-b4f1",
    5: "r-20261201T103408Z-8f44",
    6: "r-20261201T104723Z-cd51",
    7: "r-20261201T105909Z-e7b7",
    8: "r-20261201T111149Z-91f1",
    9: "r-20261201T112315Z-375c",
    10: "r-20261201T113604Z-977d",
    11: "r-20261201T114751Z-421c",
}
S7_RUN7 = "r-20261201T163649Z-7bab"  # p7-s7.md run 7 (slow-then-crash treat 0.50)
S7_RUN6 = "r-20261201T161838Z-90b8"  # p7-s7.md run 6 (slow-recovers treat 0.25), a live false positive
S9 = {  # p7-s9.md's runs (stretch 11 to 14)
    1: "r-20261203T031526Z-a8cc",
    2: "r-20261203T032753Z-a87c",
    3: "r-20261203T034136Z-e840",
    4: "r-20261203T035515Z-473a",
}
S8 = {  # p7-s8.md's runs (committed 1 to 7, stretch 8 to 10)
    3: "r-20261202T105522Z-b757",
    7: "r-20261202T114444Z-4332",
    9: "r-20261202T121014Z-9132",
}
# Correction 23.7's runs 3 and 9 "FN at every θ": the code gives TP at θ 0.00
# (D261: score >= θ, and every scored line has score >= 0). Documented in
# p7-d.md; the check below asserts what the definition gives.
DOCUMENTED = {"runs 3 and 9 FN at every θ"}


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--evidence", default=str(Path(__file__).resolve().parents[3] / "docs" / "evidence"))
    a = ap.parse_args(argv)
    ev = Path(a.evidence)
    runs = load_sessions(ev, ["p7-s6"])
    rep = report(runs, ev, ["p7-s6"])
    by = {r.run_id: r for r in runs}
    res: list[tuple[str, bool, str]] = []

    def chk(name: str, ok: bool, detail: str) -> None:
        res.append((name, ok, detail))

    bad = [(r.run_id, len(r.trace.rescore_mismatches)) for r in runs if r.trace and r.trace.rescore_mismatches]
    lines = sum(r.trace.n_rescored for r in runs if r.trace)
    chk("recomputed scores equal the logged (exact)", not bad, f"{lines} lines in {len(runs)} runs; mismatches {bad}")

    def ck(rid, th):
        return next(c for c in rep["checks"] if c["run_id"] == rid and c["theta"] == th)

    c11 = ck(R[11], 0.25)
    lv11 = rep["per_theta"]["0.25"]["live"][0]
    chk(
        "run 11 at 0.25: crossed at inj + 17.570 s, inside [10.9, 24.5], check passes",
        c11["result"] == "pass"
        and abs(lv11["act"]["dt_inj_s"] - 17.570) < 5e-4
        and round(c11["window_s"][0], 1) == 10.9
        and round(c11["window_s"][1], 1) == 24.5,
        f"{c11['result']}: {c11['why']}",
    )
    c5 = ck(R[5], 0.5)
    cells = {x["run_id"]: x for x in c5["references"]}
    chk(
        "run 5 at 0.50: act after detection, not crossed; run 2 FN, run 7 TP (+44.515 s); no majority",
        c5["live_crossed"] is False
        and cells[R[2]]["cell"] == "FN"
        and cells[R[7]]["cell"] == "TP"
        and abs(cells[R[7]]["crossing"]["dt_s"] - 44.515) < 5e-4
        and c5["result"] == "no majority"
        and any(p["run_id"] == R[5] for p in rep["post_detection"]),
        f"{c5['result']}; post-detection rows {[p['run_id'][-4:] for p in rep['post_detection']]}",
    )
    c6 = ck(R[6], 0.5)
    cells = {x["run_id"]: x for x in c6["references"]}
    chk(
        "run 6 at 0.50: run 1 FP (+65.894 s), run 10 TN, live not crossed; no majority",
        cells[R[1]]["cell"] == "FP"
        and abs(cells[R[1]]["crossing"]["dt_s"] - 65.894) < 5e-4
        and cells[R[10]]["cell"] == "TN"
        and c6["live_crossed"] is False
        and c6["result"] == "no majority",
        c6["result"],
    )
    tp7 = next(x for x in rep["per_theta"]["0.75"]["tps"] if x["run_id"] == R[7])
    chk(
        "run 7 at 0.75: TP, crossing − freeze +4.51 s, lead time about 18 s",
        abs(tp7["crossing_minus_freeze_s"] - 4.511) < 5e-3 and tp7["lead_time"]["lead_time_s"] == 18,
        f"crossing − freeze {tp7['crossing_minus_freeze_s']:.3f} s, lead time {tp7['lead_time']['lead_time_s']} s "
        f"({tp7['lead_time']['unrounded_s']:.3f})",
    )
    from fyp_analysis import classify

    cl = classify.ref_cells([by[R[3]], by[R[9]]])
    fn_all = all(cl[rid][th]["cell"] == "FN" for rid in (R[3], R[9]) for th in replay.GRID)
    fn_from_001 = all(cl[rid][th]["cell"] == "FN" for rid in (R[3], R[9]) for th in replay.GRID if th >= 0.01)
    tp0 = [(rid[-4:], cl[rid][0.0]["crossing"]["score"]) for rid in (R[3], R[9]) if cl[rid][0.0]["cell"] == "TP"]
    chk(
        "runs 3 and 9 FN at every θ",
        fn_all,
        "FN at every θ" if fn_all else f"DIFFERS: FN at 0.01 to 1.00 = {fn_from_001}; TP at 0.00 {tp0} (score >= 0.00)",
    )
    fps = {x["run_id"]: x for x in rep["per_theta"]["0.50"]["fps"]}
    chk(
        "runs 4 and 8 at 0.50: FP, crossing − thaw about +3.3 s",
        all(rid in fps and abs(fps[rid]["crossing_minus_fault_end_s"] - 3.3) < 0.1 for rid in (R[4], R[8])),
        ", ".join(f"{rid[-4:]} {fps[rid]['crossing_minus_fault_end_s']:+.3f} s" for rid in (R[4], R[8]) if rid in fps),
    )

    # Correction 31 over sessions 6 and 7, against p7-s6.md and p7-s7.md.
    if (ev / "matrix" / "p7-s7.jsonl").is_file():
        runs67 = load_sessions(ev, ["p7-s6", "p7-s7"])
        rep67 = report(runs67, ev, ["p7-s6", "p7-s7"])
        td = {t["run_id"]: t for t in rep67["treat_detection"]}
        t5, t11, t7 = td[R[5]], td[R[11]], td[S7_RUN7]
        chk(
            "31.2 s6 run 5: detection the reactive lock line t_s 191.959 (patroni-2); act caused TL 7 -> patroni-0",
            abs(t5["detection"]["t_s"] - 191.959) < 1e-3
            and t5["detection"]["member"] == "patroni-2"
            and (t5["caused_promotion"] or {}).get("tl") == 7
            and t5["caused_promotion"]["new_leader"] == "patroni-0"
            and t5["crossed"] is False,
            f"detection {t5['detection']}; caused {t5['caused_promotion']}; {t5['why']}",
        )
        chk(
            "31.2 s6 run 11: act caused the promotion 3.546 s later; no reactive detection; crossed",
            t11["detection"] is None
            and abs(t11["caused_promotion"]["t_s"] - t11["act_t_s"] - 3.546) < 5e-4
            and t11["crossed"] is True,
            f"{t11['detection_note']}; {t11['cause']}; {t11['why']}",
        )
        chk(
            "31.2 s7 run 7: detection lock line t_s 198.952 (patroni-0); act caused TL 11 -> patroni-1, act + 3.401 s",
            abs(t7["detection"]["t_s"] - 198.952) < 5e-4
            and t7["detection"]["member"] == "patroni-0"
            and t7["caused_promotion"]["tl"] == 11
            and abs(t7["caused_promotion"]["t_s"] - t7["act_t_s"] - 3.401) < 5e-4
            and t7["crossed"] is False,
            f"detection {t7['detection']['t_s']:.3f}; caused {t7['caused_promotion']}; {t7['why']}",
        )
        pd = {p["run_id"]: p for p in rep67["post_detection"]}
        chk(
            "31.4 act cost given for s6 run 5 and s7 run 7, recovery after the caused promotion, no overlap",
            set(pd) == {R[5], S7_RUN7}
            and all(
                p["act_cost"].get("status") == "OK" and p["reactive_end_t_s"] < p["act_cost"]["act_t_s"]
                for p in pd.values()
            ),
            "; ".join(
                f"{rid[-4:]} {p['act_cost'].get('failed_sent_act_to_recovery')} failed, "
                f"disruption {p['act_cost'].get('disruption_s'):.3f} s"
                for rid, p in pd.items()
            ),
        )
        refused = [lv for lv in rep67["per_theta"]["0.25"]["live"] if lv.get("kind") == "crossed, refused"]
        gates = sum(len(lv["gate_refused"]) for pt in rep67["per_theta"].values() for lv in pt["live"])
        chk("31.3 gate-refused crossings in sessions 6 and 7", True, f"{gates} skip_gate lines; {len(refused)} refused")
        chk(
            "31.1 flagged crossings listed",
            True,
            f"{len(rep67['flagged_crossings'])}: "
            + ", ".join(f"{x['run_id'][-4:]} +{x['dt_s']:.3f} s" for x in rep67["flagged_crossings"]),
        )

    # Interim 4 (correction 37) over sessions 6 to 8, against p7-s8.md.
    if (ev / "matrix" / "p7-s8.jsonl").is_file():
        ss = ["p7-s6", "p7-s7", "p7-s8"]
        runs8 = load_sessions(ev, ss)
        rep8 = report(runs8, ev, ss)
        n = {k: c["n"] for k, c in rep8["counts"].items()}
        chk(
            "37.3: 28 runs (11 + 7 + 10), none excluded, no not-a-run line",
            len(runs8) == 28 and not rep8["excluded"] and not rep8["not_runs"],
            f"{len(runs8)} runs; {n}; not runs {len(rep8['not_runs'])}",
        )
        lv = {x["run_id"]: x for pt in rep8["per_theta"].values() for x in pt["live"]}
        td = {t["run_id"]: t for t in rep8["treat_detection"]}
        r7, t7 = lv[S8[7]], td[S8[7]]
        chk(
            "37.4.4 s8 run 7: caused nothing (frozen gap), detection lock line t_s 193.327 patroni-2, "
            "crossed at inj + 48.694 s, cancelled",
            t7["caused_promotion"] is None
            and "frozen leader" in t7["cause"]
            and abs(t7["detection"]["t_s"] - 193.327) < 5e-4
            and t7["detection"]["member"] == "patroni-2"
            and r7["crossed"] is True
            and abs(r7["act"]["dt_inj_s"] - 48.694) < 5e-4
            and abs(r7["act"]["dt_freeze_s"] - 3.691) < 5e-4
            and r7["act"]["action_result"] == "cancelled",
            f"{t7['cause']}; detection {t7['detection']['t_s']:.3f} {t7['detection']['member']}; {r7['why']}",
        )
        ck = {(c["run_id"], c["theta"]): c for c in rep8["checks"]}
        g75 = next(g for g in rep8["replay_checks"] if g["theta"] == 0.75 and g["scenario"] == "slow-then-crash")
        chk(
            "37.4.1 at 0.75 slow-then-crash: 1 of 4 references crossed, s8 run 7's check fails (D339)",
            g75["crossed"] == 1
            and g75["n"] == 4
            and ck[(S8[7], 0.75)]["result"] == "fail"
            and any(f["run_id"] == S8[7] for f in rep8["per_theta"]["0.75"]["failed_checks"]),
            f"{g75['crossed']} of {g75['n']}; {ck[(S8[7], 0.75)]['why']}",
        )
        g50 = next(g for g in rep8["replay_checks"] if g["theta"] == 0.5 and g["scenario"] == "slow-then-crash")
        chk(
            "37.4.1 at 0.50 slow-then-crash: references split 2 and 2, all three live checks no majority (D337)",
            g50["crossed"] == 2 and g50["n"] == 4 and [c["result"] for c in g50["checks"]] == ["no majority"] * 3,
            f"{g50['crossed']} of {g50['n']}; {[(c['run_id'][-4:], c['result']) for c in g50['checks']]}",
        )
        pts = {(p["theta"], p["run_id"]): p for p in rep8["d340_points"]}
        p3, p9 = pts.get(("0.25", S8[3])), pts.get(("0.50", S8[9]))
        chk(
            "37.4.2 D340 points: s8 run 3 (0.25) MTTR 3.094 s, 107 failed; s8 run 9 (0.50) MTTR 3.065 s, 120 failed",
            p3 is not None
            and p9 is not None
            and abs(p3["mttr_s"] - 3.094) < 5e-4
            and p3["failed_total"] == 107
            and abs(p9["mttr_s"] - 3.065) < 5e-4
            and p9["failed_total"] == 120,
            "; ".join(f"{k[0]} {k[1][-4:]} MTTR {p['mttr_s']:.3f} s, {p['failed_total']}" for k, p in pts.items()),
        )
        tv = {t["theta"]: t for t in rep8["tp_vs_freeze"]}
        chk(
            "37.4.3 TPs after the freeze: 0 of 4 at 0.25, 1 of 2 at 0.50, 1 of 1 at 0.75",
            [(tv[t]["after_freeze"], tv[t]["n"]) for t in ("0.25", "0.50", "0.75")] == [(0, 4), (1, 2), (1, 1)],
            "; ".join(f"{t} {x['after_freeze']} of {x['n']}" for t, x in tv.items()),
        )
        chk(
            "37.4.5 post-detection acts unchanged by session 8 (s6 run 5, s7 run 7); no flagged crossing",
            {p["run_id"] for p in rep8["post_detection"]} == {R[5], S7_RUN7} and not rep8["flagged_crossings"],
            f"post-detection {[p['run_id'][-4:] for p in rep8['post_detection']]}; "
            f"flagged {len(rep8['flagged_crossings'])}",
        )

    # Final (correction 44) over sessions 6 to 9, against p7-s9.md.
    if (ev / "matrix" / "p7-s9.jsonl").is_file():
        ss = ["p7-s6", "p7-s7", "p7-s8", "p7-s9"]
        runs9 = load_sessions(ev, ss)
        rep9 = report(runs9, ev, ss)
        n = {k: c["n"] for k, c in rep9["counts"].items()}
        chk(
            "44.5: 32 runs (11 + 7 + 10 + 4), none excluded, no not-a-run line; 5 references per scenario",
            len(runs9) == 32
            and not rep9["excluded"]
            and not rep9["not_runs"]
            and all(n.get(f"{sc} ref") == 5 for sc in ("blip", "crash", "slow-recovers", "slow-then-crash")),
            f"{len(runs9)} runs; {n}",
        )
        out9 = {r["run_id"]: r for r in rep9["runs"]}
        chk(
            "p7-s9.md: s9 blip ref survived, s9 slow-then-crash ref failed "
            "(lock line t_s 204.471 patroni-1), all valid",
            out9[S9[1]]["outcome"] == "survived"
            and out9[S9[3]]["outcome"] == "failed"
            and abs(out9[S9[3]]["detection"]["t_s"] - 204.471) < 5e-4
            and out9[S9[3]]["detection"]["member"] == "patroni-1"
            and all(out9[S9[k]]["valid"] for k in S9),
            f"{out9[S9[1]]['outcome']}, {out9[S9[3]]['outcome']} {out9[S9[3]]['detection']}",
        )
        g50 = next(g for g in rep9["replay_checks"] if g["theta"] == 0.5 and g["scenario"] == "slow-then-crash")
        g75 = next(g for g in rep9["replay_checks"] if g["theta"] == 0.75 and g["scenario"] == "slow-then-crash")
        chk(
            "p7-s9.md 10.2: the fifth slow-then-crash reference crosses 0.25 only; "
            "references 2 of 5 at 0.50, 1 of 5 at 0.75",
            g50["crossed"] == 2 and g50["n"] == 5 and g75["crossed"] == 1 and g75["n"] == 5,
            f"0.50 {g50['crossed']} of {g50['n']}; 0.75 {g75['crossed']} of {g75['n']}",
        )
        pts = {(p["theta"], p["run_id"]): p for p in rep9["d340_points"]}
        p2 = pts.get(("0.25", S9[2]))
        chk(
            "p7-s9.md 10.3: s9 run 2 is a D340 point at 0.25 (MTTR 3.085 s, 124 failed); 0.25 has n = 3",
            p2 is not None and abs(p2["mttr_s"] - 3.085) < 5e-4 and p2["failed_total"] == 124 and p2["n"] == 3,
            "; ".join(f"{k[0]} {k[1][-4:]} n {p['n']}" for k, p in pts.items()),
        )
        lv = {x["run_id"]: x for pt in rep9["per_theta"].values() for x in pt["live"]}
        chk(
            "p7-s9.md 10.4: s9 run 4 (treat 0.75) did not cross; s9 run 2 crossed at inj + 14.290 s",
            lv[S9[4]]["crossed"] is False
            and lv[S9[2]]["crossed"] is True
            and abs(lv[S9[2]]["act"]["dt_inj_s"] - 14.290) < 5e-4,
            f"run 4 {lv[S9[4]].get('why')}; run 2 {lv[S9[2]]['act']['dt_inj_s']:.3f}",
        )
        fpa = rep9["fp_act_costs"]
        chk(
            "44.2: s7 run 6 is out of D340 and in the FP costs (107 failed, disruption 3.188 s)",
            all(p["scenario"] in ("slow-then-crash", "crash") for p in rep9["d340_points"])
            and [p["run_id"] for p in fpa] == [S7_RUN6]
            and fpa[0]["failed_total"] == 107
            and abs(fpa[0]["disruption_s"] - 3.188) < 5e-4,
            "; ".join(f"{p['run_id'][-4:]} {p['failed_total']} {p['disruption_s']:.3f}" for p in fpa),
        )
        tv = {t["theta"]: t for t in rep9["tp_vs_freeze"]}
        chk(
            "44.3: TPs before the freeze 5 of 5 at 0.25, 1 of 2 at 0.50, 0 of 1 at 0.75; no crash TP at a live θ",
            [(tv[t]["before_freeze"], tv[t]["n"]) for t in ("0.25", "0.50", "0.75")] == [(5, 5), (1, 2), (0, 1)]
            and all(tv[t]["by_scenario"]["crash"]["n"] == 0 for t in tv),
            "; ".join(f"{t} {x['before_freeze']} of {x['n']} {x['by_scenario']}" for t, x in tv.items()),
        )
        blip = [x for x in rep9["survival_costs"] if x["scenario"] == "blip"]
        chk(
            "p7-s9.md 10.5: five blip references, each crossing 0.25 and 0.50 (FP); s9's cost 297",
            len(blip) == 5
            and next(x for x in blip if x["run_id"] == S9[1])["failed_total"] == 297
            and all(
                any(f["run_id"] == x["run_id"] for f in rep9["per_theta"][t]["fps"])
                for x in blip
                for t in ("0.25", "0.50")
            ),
            f"{[(x['run_id'][-4:], x['failed_total']) for x in blip]}",
        )

    fail = 0
    for name, ok, detail in res:
        tag = "PASS" if ok else ("DIFFERS (documented)" if name in DOCUMENTED else "FAIL")
        if not ok and name not in DOCUMENTED:
            fail = 1
        print(f"{tag:22} {name}\n{'':22} {detail}")
    print("STOP D CHECKS:", "ALL PASS OR DOCUMENTED" if not fail else "FAIL")
    return fail


if __name__ == "__main__":
    sys.exit(main())
