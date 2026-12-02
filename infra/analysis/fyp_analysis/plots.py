"""D257's per-run plots and the trade-off curve (brief P7 5.5; correction 23.6).

Per run, four panels on one t_s axis (one y-scale each, never two):
  1. the score, recomputed under the run's own set, with the live thresholds
     (and the run's own θ for a treat run); act marks: a filled triangle for
     an act before the run's detection, a cross for one after it (D335);
  2. repl_lag's raw window value with b and c, and, when the session's
     prom-export.sh series are present, each replica's replay lag from
     raw-fyp_pg_replication_replay_lag_seconds.json, placed on t_s with
     issue_time (the same Placer as every stamp);
  3. write_mean's raw window value with b and c;
  4. transfers per second: acknowledged and failed, by done time.
Vertical marks on every panel: injection, freeze_before, thaw, the
promotion (history row) and detection (D301).

Two more figures (D340): rates.png, the replay's FP and TP rates against θ
over the full grid, n in the legend, θ at or below the highest pre-injection
score shaded (D338); tradeoff.png, the FP rate against the proactive MTTR,
only at live thresholds where a live run acted before the freeze.

Matplotlib, Agg only. Colours: the reference categorical palette in fixed
order (dataviz skill, references/palette.md); text in neutral inks.
"""

from __future__ import annotations

import json
from collections import Counter
from pathlib import Path
from typing import Any

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

from .dataset import RunInfo  # noqa: E402
from .load import signal_value  # noqa: E402
from .report import LIVE_THETAS  # noqa: E402

BLUE, ORANGE, AQUA, YELLOW, MAGENTA, GREEN, VIOLET, RED = (
    "#257de0",
    "#f47230",
    "#00b894",
    "#f2a600",
    "#ee7fac",
    "#008a17",
    "#6a4ce2",
    "#ec4647",
)
INK, INK2, GRID = "#191919", "#666666", "#e6e6e6"


def _style(ax) -> None:
    ax.grid(True, color=GRID, linewidth=0.6)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    for s in ("left", "bottom"):
        ax.spines[s].set_color(INK2)
    ax.tick_params(colors=INK2, labelsize=8)
    ax.yaxis.label.set_color(INK)


def _marks(info: RunInfo) -> list[tuple[float, str, str, str]]:
    out = []
    if info.inj_t_s is not None:
        out.append((info.inj_t_s, "injection", INK2, "-"))
    if info.freeze_before_t_s is not None and info.scenario != "crash":
        out.append((info.freeze_before_t_s, "freeze_before", VIOLET, "--"))
    if info.thaw_t_s is not None:
        out.append((info.thaw_t_s, "thaw", GREEN, "--"))
    pr = (info.analysis.get("outcome") or {}).get("promotion_t_s")
    if pr is not None:
        out.append((pr, "promotion (history row)", MAGENTA, ":"))
    if info.detection_t_s is not None:
        # A treat run's detection is correction 31.2's: D301 on the first
        # promotion its act did not cause.
        lab = "detection (D301)" if info.arm == "ref" else "reactive detection (D301, 31.2)"
        out.append((info.detection_t_s, lab, RED, "-."))
    cp = (info.treat_detection or {}).get("caused_promotion") if info.arm == "treat" else None
    if cp is not None and cp["t_s"] != pr:
        out.append((cp["t_s"], "promotion the act caused (31.2)", MAGENTA, (0, (1, 3))))
    return out


def _prom_lag(info: RunInfo, evidence: Path) -> dict[str, list[tuple[float, float]]]:
    p = evidence / info.session / "series" / "raw-fyp_pg_replication_replay_lag_seconds.json"
    span = info.run.send_span_wall_ns()
    if not p.is_file() or span is None or info.run._placer is None:
        return {}
    data = json.loads(p.read_text())
    out: dict[str, list[tuple[float, float]]] = {}
    for s in data.get("data", {}).get("result", []):
        name = s["metric"].get("application_name", "?")
        pts = []
        for ts, v in s.get("values", []):
            ns = int(float(ts) * 1e9)
            if span[0] <= ns <= span[1]:
                t, method, _, _ = info.run._placer.locate(ns)
                if method == "near":
                    pts.append((t, float(v) * 1000))
        if pts:
            out[name] = pts
    return out


def run_plot(info: RunInfo, out_path: Path, evidence: Path) -> Path:
    tr = info.trace
    params = info.run.params or {}
    fig, axes = plt.subplots(4, 1, figsize=(10, 9.5), sharex=True, gridspec_kw={"height_ratios": [1.3, 1, 1, 1]})
    title = f"{info.run_id}  {info.scenario} {info.arm}" + (f" θ {info.theta:.2f}" if info.arm == "treat" else "")
    title += f"  ({info.session}; target {(info.target or {}).get('pod')} {(info.target or {}).get('zone')})"
    fig.suptitle(title, color=INK, fontsize=10, x=0.01, ha="left")

    ax = axes[0]
    if tr is not None:
        pts = [(e.t_s, e.score) for e in tr.evals if e.score is not None and e.judged]
        before = [x for x in info.run.lines if x.get("t_s") is not None and x["t_s"] < tr.inj_t_s]
        from .replay import rescore

        pts = [(e.t_s, e.score) for e in rescore(before, params) if e.score is not None] + pts
        if pts:
            ax.plot(*zip(*pts, strict=True), color=BLUE, linewidth=2, label="score (recomputed)")
    for th, c in zip(LIVE_THETAS, (YELLOW, ORANGE, RED), strict=True):
        ax.axhline(th, color=c, linewidth=1, linestyle=(0, (4, 3)), label=f"θ {th:.2f}")
    if info.arm == "treat" and round(info.theta, 2) not in LIVE_THETAS:
        ax.axhline(info.theta, color=INK2, linewidth=1, label=f"run θ {info.theta:.2f}")
    det = info.detection_t_s
    for a in info.acts:
        t, s = a.get("t_s"), a.get("score")
        if t is None or s is None:
            continue
        after = det is not None and t >= det
        ax.plot(
            [t],
            [s],
            marker="x" if after else "^",
            markersize=10,
            color=RED if after else AQUA,
            markeredgewidth=2,
            linestyle="none",
            label="act after detection (D335)" if after else "act before detection",
        )
    ax.set_ylim(-0.03, 1.05)
    ax.set_ylabel("score")

    for ax, name, color in ((axes[1], "repl_lag", BLUE), (axes[2], "write_mean", ORANGE)):
        pts = [
            (x["t_s"], signal_value(x, name) * 1000)
            for x in info.run.lines
            if x.get("t_s") is not None and signal_value(x, name) is not None
        ]
        if pts:
            ax.plot(*zip(*pts, strict=True), color=color, linewidth=2, label=f"{name} (30 s window)")
        sp = params.get(name) or {}
        if "b" in sp:
            ax.axhline(
                sp["b"] * 1000, color=INK2, linewidth=1, linestyle=(0, (2, 2)), label=f"b {sp['b'] * 1000:.3f} ms"
            )
            ax.axhline(
                sp["c"] * 1000, color=INK, linewidth=1, linestyle=(0, (6, 3)), label=f"c {sp['c'] * 1000:.3f} ms"
            )
        ax.set_ylabel(f"{name} (ms)")
    lag = _prom_lag(info, evidence)
    for (name, pts), c in zip(sorted(lag.items()), (AQUA, YELLOW, MAGENTA), strict=False):
        axes[1].plot(*zip(*pts, strict=True), color=c, linewidth=1, alpha=0.9, label=f"{name} replay lag (prom-export)")

    ax = axes[3]
    t0 = info.run.manifest["clocks"]["schedule_start_mono_ns"]
    ok, bad = Counter(), Counter()
    for r in info.run.rows():
        if r.get("op") != "transfer" or r.get("done_mono_ns") is None:
            continue
        sec = int((r["done_mono_ns"] - t0) // 1_000_000_000)
        (ok if r.get("outcome") == "ack" else bad)[sec] += 1
    if ok or bad:
        xs = list(range(min(ok | bad), max(ok | bad) + 1))  # every second, zeros included
        ax.plot(xs, [ok[x] for x in xs], color=GREEN, linewidth=1.5, label="acknowledged transfers / s")
        if bad:
            ax.plot(xs, [bad[x] for x in xs], color=RED, linewidth=1.5, label="failed transfers / s")
    ax.set_ylabel("transfers / s")
    ax.set_xlabel("t_s (s from the schedule start)")

    for ax in axes:
        for t, lab, c, ls in _marks(info):
            ax.axvline(t, color=c, linewidth=1.2, linestyle=ls, label=lab if ax is axes[0] else None)
        _style(ax)
        h, lb = ax.get_legend_handles_labels()
        seen = {}
        for hh, ll in zip(h, lb, strict=True):
            seen.setdefault(ll, hh)
        ax.legend(seen.values(), seen.keys(), fontsize=7, loc="upper left", frameon=False, ncol=3)
    fig.tight_layout(rect=(0, 0, 1, 0.97))
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=110)
    plt.close(fig)
    return out_path


def rates_plot(rep: dict[str, Any], out_path: Path) -> Path:
    """The replay's FP and TP rates over the full grid (D340: a figure of its
    own), with θ at or below the highest pre-injection score shaded (D338)."""
    cv = rep["curve"]
    th = [c["theta"] for c in cv]
    fig, ax = plt.subplots(figsize=(7.5, 4.2))
    pre = rep.get("pre_fault_max")
    if pre and pre.get("theta_shaded_to") is not None:
        ax.axvspan(-0.005, pre["score"], color=GRID, zorder=0, label="would act before the fault (D338)")
    n_fp = cv[0]["FP"] + cv[0]["TN"]
    n_tp = cv[0]["TP"] + cv[0]["FN"]
    ax.step(
        th, [c["fp_rate"] for c in cv], where="post", color=ORANGE, linewidth=2, label=f"FP rate (n {n_fp} survived)"
    )
    ax.step(th, [c["tp_rate"] for c in cv], where="post", color=BLUE, linewidth=2, label=f"TP rate (n {n_tp} failed)")
    for t in LIVE_THETAS:
        ax.axvline(t, color=INK2, linewidth=0.8, linestyle=(0, (2, 2)))
    ax.set_xlabel("θ")
    ax.set_ylabel("rate")
    ax.set_ylim(-0.03, 1.05)
    ax.set_title("Replay over the full grid (D303)", fontsize=9, color=INK, loc="left")
    _style(ax)
    ax.legend(fontsize=8, frameon=False)
    fig.tight_layout()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=110)
    plt.close(fig)
    return out_path


def tradeoff_plot(rep: dict[str, Any], out_path: Path) -> Path:
    """FP rate against MTTR, only at live thresholds where a live run acted
    before the freeze (D340); nothing imputed. The reference arm's MTTR for
    the same fault class is drawn as a line for comparison."""
    fig, ax = plt.subplots(figsize=(7.5, 4.2))
    ref_line = None
    pts = []
    for key, pt in rep["per_theta"].items():
        for sc, arm in pt["arms"].items():
            pro = arm["proactive"]["mttr"]
            if pro["n"]:
                pts.append((pt["fp_rate"], pro["mean"], key, sc, pro["n"]))
                r = arm["reference"]["mttr"]
                if r["n"]:
                    ref_line = (sc, r["mean"], r["n"])
    if ref_line:
        ax.axhline(
            ref_line[1],
            color=INK2,
            linewidth=1,
            linestyle=(0, (4, 3)),
            label=f"reference MTTR, {ref_line[0]} (n {ref_line[2]})",
        )
    for x, y, key, sc, n in pts:
        ax.plot([x], [y], marker="o", markersize=8, color=BLUE, linestyle="none")
        ax.annotate(
            f"θ {key}, {sc} (n {n})",
            (x, y),
            textcoords="offset points",
            xytext=(-6, 8),
            fontsize=8,
            color=INK,
            ha="right",
        )
    if not pts:
        ax.text(0.5, 0.5, "no live run acted before the freeze", transform=ax.transAxes, ha="center", color=INK2)
    ax.set_xlabel("FP rate (replay)")
    ax.set_ylabel("MTTR (s)")
    ax.set_xlim(-0.05, 1.05)
    ax.set_ylim(bottom=0)
    ax.set_title(
        "Proactive MTTR at live thresholds where an act came before the freeze (D340)",
        fontsize=9,
        color=INK,
        loc="left",
    )
    _style(ax)
    ax.legend(fontsize=8, frameon=False, loc="center left")
    fig.tight_layout()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=110)
    plt.close(fig)
    return out_path
