"""`loadgen summary` (plan v1.3 Section 7 item 3): synthetic runs, the CLI, and
parity with analysis.json on two recorded runs (skipped unless FYP_EVIDENCE
names the evidence folder, docs/evidence; read only)."""

import json
import os
import uuid
from pathlib import Path

import pytest

from loadgen import cli
from loadgen.records import AckRecord, format_utc, wall_from_ns
from loadgen.summary import WINDOW_S, SummaryError, iso_to_ns, summarise, summary_for

NS = 1_000_000_000
MS = 1_000_000
RUN_ID = "r-20261208T000000Z-abcd"
S0 = 5_000 * NS  # schedule_start_mono_ns
M0 = S0 - 100 * MS  # start reading's mono
W0 = 1_796_000_000 * NS + 123_456_000  # start reading's wall
ANCHOR = W0 - M0


def iso(wall_ns: int) -> str:
    return format_utc(wall_from_ns(wall_ns))


def row(
    seq: int,
    op: str,
    sent_t: float | None,
    done_t: float,
    outcome: str,
    *,
    step_ns: int = 0,
    http_status: int | None = None,
    error_code: str | None = None,
) -> str:
    """A record whose wall fields follow the start anchor plus step_ns (a wall clock step)."""
    off = ANCHOR + step_ns
    sched = S0 + round((sent_t if sent_t is not None else done_t) * NS)
    sent = None if sent_t is None else S0 + round(sent_t * NS)
    done = S0 + round(done_t * NS)
    return AckRecord(
        run_id=RUN_ID,
        seq=seq,
        op=op,
        request_id=uuid.uuid4(),
        scheduled_mono_ns=sched,
        sent_mono_ns=sent,
        done_mono_ns=done,
        scheduled_at=wall_from_ns(sched + off),
        sent_at=None if sent is None else wall_from_ns(sent + off),
        done_at=wall_from_ns(done + off),
        in_flight=1,
        outcome=outcome,
        http_status=http_status if http_status is not None else (201 if outcome == "ack" else None),
        error_code=error_code,
    ).model_dump_json()


def write_run(
    d: Path, *, fail_from: float | None = 10.0, fail_to: float = 18.0, step_ns: int = 0, cancelled: bool = True
) -> Path:
    """40 s at 10 transfers/s and 5 reads/s. Transfers sent in [fail_from, fail_to)
    fail with 503 after 1 s; every other request is acknowledged after 20 ms.
    One transfer is cancelled at run end at 39.5 s."""
    run = d / RUN_ID
    run.mkdir(parents=True)
    manifest = {
        "run_id": RUN_ID,
        "mode": "demo",
        "clocks": {"start": {"wall": iso(W0), "wall_ns": W0, "mono_ns": M0}, "schedule_start_mono_ns": S0},
    }
    (run / "manifest.json").write_text(json.dumps(manifest))
    lines, seq = [], 0
    for i in range(400):
        t = i / 10
        if fail_from is not None and fail_from <= t < fail_to:
            lines.append(
                row(
                    seq,
                    "transfer",
                    t,
                    t + 1.0,
                    "server_error",
                    step_ns=step_ns,
                    http_status=503,
                    error_code="DB_UNAVAILABLE",
                )
            )
        else:
            lines.append(row(seq, "transfer", t, t + 0.02, "ack", step_ns=step_ns))
        seq += 1
        if i % 2 == 0:
            lines.append(row(seq, "balance_read", t + 0.05, t + 0.06, "server_error", step_ns=step_ns, http_status=503))
            seq += 1
    if cancelled:
        lines.append(row(seq, "transfer", 39.5, 49.5, "timeout", step_ns=step_ns, error_code="CancelledAtRunEnd"))
    (run / "acks.jsonl").write_text("\n".join(lines) + "\n")
    return run


def at(t_s: float, step_ns: int = 0) -> str:
    return iso(S0 + round(t_s * NS) + ANCHOR + step_ns)


def test_gap_then_acks_after_promotion(tmp_path: Path) -> None:
    run = write_run(tmp_path)
    res = summarise(run, at(5.0), at(17.5))
    assert res["run_id"] == RUN_ID and res["window_s"] == WINDOW_S == 83.041 and res["from"] == at(5.0)
    # 80 transfers sent in [10, 18); reads and the run-end cancellation are not counted.
    assert res["failed_transfers"] == 80
    assert res["first_failed_at"] == at(11.0)  # sent at 10.0, done at 11.0
    assert res["first_ack_after_promotion_at"] == at(18.02)  # first ack sent after 17.5: sent 18.0
    assert res["mttr_estimate_s"] == pytest.approx(7.02, abs=1e-9)
    assert res["placement"] == "near" and abs(res["placement_gap_ms"]) < 0.01
    assert list(res) == [
        "run_id",
        "from",
        "window_s",
        "failed_transfers",
        "first_failed_at",
        "first_ack_after_promotion_at",
        "mttr_estimate_s",
        "placement",
        "placement_gap_ms",
    ]


def test_window_edges_are_inclusive_and_use_done_time(tmp_path: Path) -> None:
    run = write_run(tmp_path)
    # Failures are done at 11.0 .. 18.9 (sent 10.0 .. 17.9). From exactly 18.9: one counted.
    assert summarise(run, at(18.9), None)["failed_transfers"] == 1
    assert summarise(run, at(18.900001), None)["failed_transfers"] == 0
    # The upper edge: a window from 18.0 - 83.041 + 1 us ends just past 18.0 (failures done every 0.1 s).
    assert summarise(run, at(18.0 - WINDOW_S + 1e-6), None)["failed_transfers"] == 71  # done 11.0 .. 18.0
    # first_failed is by sent time: from 10.05 the first is the one sent at 10.1.
    assert summarise(run, at(10.05), None)["first_failed_at"] == at(11.1)


def test_no_failure(tmp_path: Path) -> None:
    run = write_run(tmp_path, fail_from=None, cancelled=False)
    res = summarise(run, at(5.0), at(17.5))
    assert res["failed_transfers"] == 0 and res["first_failed_at"] is None
    assert res["first_ack_after_promotion_at"] == at(17.62)  # sent 17.6
    assert res["mttr_estimate_s"] is None


def test_a_run_end_cancellation_is_a_first_failure_but_not_counted(tmp_path: Path) -> None:
    """Copied as the analysis has it: metrics.first_failed_transfer (metrics.py:59-69)
    does not leave out CancelledAtRunEnd; the window count (outcome.py:70-86) does."""
    run = write_run(tmp_path, fail_from=None, cancelled=True)
    res = summarise(run, at(5.0), at(17.5))
    assert res["failed_transfers"] == 0
    assert res["first_failed_at"] == at(49.5)  # the cancelled transfer, sent 39.5
    assert res["mttr_estimate_s"] == pytest.approx(17.62 - 49.5, abs=1e-9)  # negative: end before start


def test_promotion_none(tmp_path: Path) -> None:
    write_run(tmp_path)
    res = summary_for(tmp_path, RUN_ID, at(5.0), "none")
    assert res["failed_transfers"] == 80 and res["first_failed_at"] == at(11.0)
    assert res["first_ack_after_promotion_at"] is None and res["mttr_estimate_s"] is None


def test_a_stepped_wall_clock_is_placed_near_not_by_the_anchor(tmp_path: Path) -> None:
    step = 25 * NS  # the WSL TimeSync step (+25 s)
    run = write_run(tmp_path, step_ns=step)
    res = summarise(run, at(5.0, step), at(17.5, step))
    assert res["placement"] == "near" and res["placement_gap_ms"] == pytest.approx(25_000.0, abs=0.01)
    assert res["failed_transfers"] == 80 and res["mttr_estimate_s"] == pytest.approx(7.02, abs=1e-9)
    # Outside the run's sends there is no near row: the start anchor, gap unknown.
    out = summarise(run, at(-50.0), None)
    assert out["placement"] == "anchor" and out["placement_gap_ms"] is None


def test_bad_inputs(tmp_path: Path) -> None:
    write_run(tmp_path)
    with pytest.raises(SummaryError):
        summary_for(tmp_path, "../etc", at(5.0), "none")
    with pytest.raises(SummaryError):
        summary_for(tmp_path, RUN_ID, "2026-12-08T00:00:00", "none")  # no zone
    with pytest.raises(SummaryError):
        summary_for(tmp_path, "r-20261208T000000Z-ffff", at(5.0), "none")  # absent
    assert iso_to_ns("2026-12-08T08:00:00.000001+08:00") == iso_to_ns("2026-12-08T00:00:00.000001Z")


def test_cli_prints_one_json_object(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    write_run(tmp_path)
    monkeypatch.setenv("LOADGEN_RUNS_DIR", str(tmp_path))
    assert cli.main(["summary", "--run", RUN_ID, "--from", at(5.0), "--promotion", at(17.5)]) == 0
    out = capsys.readouterr().out
    assert out.count("\n") == 1
    assert json.loads(out)["failed_transfers"] == 80
    assert cli.main(["summary", "--run", "nope", "--from", at(5.0), "--promotion", "none"]) == 2


# --------------------------------------------------------- parity, recorded runs

PARITY = [
    # run, failed transfers in the window, MTTR (analysis.json outcome and metrics)
    ("r-20261201T153113Z-038d", 781, 19.276938258),
    ("r-20261203T032753Z-a87c", 124, 3.084783233),
]


@pytest.mark.parametrize(("run_id", "failed", "mttr"), PARITY)
def test_parity_with_analysis_json(run_id: str, failed: int, mttr: float) -> None:
    ev = os.environ.get("FYP_EVIDENCE")
    if not ev:
        pytest.skip("FYP_EVIDENCE is unset (docs/evidence is git-ignored)")
    run_dir = Path(ev) / "runs" / run_id
    if not run_dir.is_dir():
        pytest.skip(f"{run_dir} is absent")
    analysis = json.loads((run_dir / "analysis.json").read_text())
    inj_wall_ns = analysis["injection"]["wall_ns"]
    promo_t = analysis["outcome"]["promotion_t_s"]
    # The promotion's wall stamp: the history row the analysis placed at promotion_t_s.
    from loadgen.summary import Placer, read_run

    manifest, rows = read_run(run_dir)
    placer = Placer(manifest, rows)
    history = json.loads((run_dir / "patroni" / "history.json").read_text())
    stamps = [h["Timestamp"] for h in history if abs(placer.locate(iso_to_ns(h["Timestamp"]))[0] - promo_t) < 1e-6]
    assert len(stamps) == 1
    # --from: the injection's wall ns to an ISO time; microseconds, so up to 1 us is lost.
    from_iso = iso(inj_wall_ns)
    assert abs(placer.locate(iso_to_ns(from_iso))[0] - analysis["injection"]["t_s"]) < 1.001e-6

    res = summarise(run_dir, from_iso, stamps[0])
    assert res["failed_transfers"] == failed == analysis["outcome"]["failed_transfers_in_window"]
    assert res["mttr_estimate_s"] == pytest.approx(mttr, abs=1e-6)
    assert res["mttr_estimate_s"] == pytest.approx(analysis["metrics"]["mttr_s"], abs=1e-9)
    assert res["placement"] == "near"
    start, end = analysis["metrics"]["mttr_start"], analysis["metrics"]["end"]
    by_id = {r["request_id"]: r for r in rows}
    assert res["first_failed_at"] == by_id[start["request_id"]]["done_at"]
    assert res["first_ack_after_promotion_at"] == by_id[end["request_id"]]["done_at"]
    print(json.dumps(res))
