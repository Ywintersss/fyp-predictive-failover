"""Stop D's full checks over docs/evidence (P7 correction 23.7).

Runs the whole path (dataset.load_sessions -> report.report) on session 6's
matrix and checks what p7-s6.md implies. A disagreement is printed as DIFFERS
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
