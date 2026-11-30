"""Reads one run (brief P7 2.2.1; context pass B).

A run's evidence lives in up to three places (context pass B.1):

1. the run folder `docs/evidence/runs/<run_id>/`: acks.jsonl, manifest.json,
   control-plane.jsonl (and control-plane-t_s.jsonl), clockwatch.txt;
2. the driver's sibling files `docs/evidence/${EV}.*`, where
   ${EV} = <utc>-<EV_TAG>-loadgen-<mode>. The only link from the run to ${EV}
   is the line "4. run <run_id> started at ..." in ${EV}.txt
   (loadgen-run.sh:598), so that line is searched for;
3. fault-driver files (netchaos.sh's apply output) elsewhere, with no run id
   in their names. They are given explicitly (`fault_files`), or found in the
   run folder as `*fault*.txt` / `*-apply.txt`.

The harness (infra/scripts/experiment/scenario-run.sh, Stop B) copies its
own files into the run folder, under these names (confirmed in p7-b.md):
scenario.yaml (its name and mis_size_guard) and scenario.sha256; run-record.json (designated member,
target {pod, node, zone}, gate results, harness verdicts); gate.txt;
fault-apply.txt and fault-delete.txt (netchaos.sh's output); netem-seen.txt
(freeze-kill.sh --result of the watcher: netem_seen_wall_ns=,
netem_seen_mono_ns=, mono_source=); patroni/ (history.json, history.txt,
cluster.json, <member>.log, <member>-previous.log). The row-id result and the
control plane's status after the arm stay with loadgen-run.sh's ${EV} files
(${EV}.row-ids/, ${EV}.control-plane.json), found through ${EV}.txt; the
run-folder names row-ids/ and control-plane.json are read first if present.
issuer.txt (freeze-kill.sh stamps) is Stop C's.

Older folders lack the harness files. They load with those fields None or
empty, never invented; `missing` lists what was absent.

Every stamp is placed on t_s with issue_time.Placer.locate: "near" first,
"anchor" flagged (Stamp.judged is False). The parameter set comes from the
run's own ${EV}.control-plane.json (or the harness's control-plane.json),
never from params_id alone (brief rule 6.4). Signal keys are read by name,
so write_p95 and write_mean lines both load.
"""

from __future__ import annotations

import calendar
import hashlib
import json
import re
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any

from . import libs

NS = 1_000_000_000
LOCK_LINE = "promoted self to leader by acquiring session lock"
_LOG_TS = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d),(\d{3}) ")
_MEMBER = re.compile(r"^(patroni-\d+)")


@dataclass(frozen=True)
class Stamp:
    """One cluster or laptop wall-clock stamp placed on t_s."""

    name: str
    wall_ns: int
    t_s: float
    method: str  # "near" or "anchor"
    rows: int
    window: int | None
    source: str

    @property
    def judged(self) -> bool:
        """Brief rule 6.2: a time placed by the anchor is flagged, never judged."""
        return self.method == "near"

    def to_dict(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "wall_ns": self.wall_ns,
            "t_s": self.t_s,
            "method": self.method,
            "rows": self.rows,
            "window": self.window,
            "source": self.source,
            "judged": self.judged,
        }


@dataclass
class NetChaos:
    """One NetworkChaos apply, from netchaos.sh's output (or a check's own driver)."""

    source: str
    leader: str | None = None
    latency_ms: float | None = None
    duration_s: float | None = None
    apply_before: Stamp | None = None
    apply_after: Stamp | None = None
    event: Stamp | None = None  # Chaos Mesh Apply/Succeeded, whole seconds (item 113)
    event_iso: str | None = None


@dataclass
class HistoryRow:
    tl: int | None
    new_leader: str
    timestamp: str
    stamp: Stamp | None  # None when it could not be placed (no acks)


@dataclass
class LockLine:
    member: str
    stamp: Stamp | None
    file: str
    line: str


@dataclass
class Run:
    run_dir: Path
    run_id: str
    ev: Path | None  # the ${EV} prefix, as a path without extension
    manifest: dict[str, Any] | None
    acks_path: Path | None
    params: dict[str, Any] | None
    params_source: str | None
    lines: list[dict[str, Any]]
    netchaos: NetChaos | None
    netem_seen: Stamp | None
    netem_seen_mono_ns: int | None
    freeze: dict[str, Stamp]
    fault_kv: dict[str, str]
    fault_leader: str | None
    history: list[HistoryRow] | None
    lock_lines: list[LockLine]
    rejoin_t_s: float | None
    scenario: dict[str, Any] | None
    record: dict[str, Any] | None
    row_ids_dir: Path | None
    missing: list[str] = field(default_factory=list)
    _placer: Any = None
    _rows: list[dict[str, Any]] | None = None

    @property
    def signal_names(self) -> tuple[str, ...]:
        if self.params:
            return tuple(k for k in self.params if k not in ("params_id", "window_s"))
        if self.lines:
            return tuple(self.lines[0].get("signals", {}))
        return ()

    def rows(self) -> list[dict[str, Any]]:
        """acks.jsonl, every line (loaded once)."""
        if self._rows is None:
            if self.acks_path is None:
                raise FileNotFoundError(f"{self.run_dir}: no acks.jsonl")
            with open(self.acks_path, encoding="utf-8") as fh:
                self._rows = [json.loads(x) for x in fh if x.strip()]
        return self._rows

    def t_of_mono(self, mono_ns: int | None) -> float | None:
        if mono_ns is None or self.manifest is None:
            return None
        return (mono_ns - self.manifest["clocks"]["schedule_start_mono_ns"]) / NS

    def send_span_wall_ns(self) -> tuple[int, int] | None:
        """First and last send on loadgen-0's wall clock (Placer's own rows)."""
        if self._placer is None or not self._placer.rows:
            return None
        ts = [t for t, _ in self._placer.rows]
        return min(ts), max(ts)


def signal_value(line: dict[str, Any], name: str) -> float | None:
    """A line's raw window value for one signal, or None when it is stale,
    missing or null (stale is judged per signal, P6 brief correction 17)."""
    s = (line.get("signals") or {}).get(name)
    if not s or s.get("stale") or s.get("raw") is None:
        return None
    return float(s["raw"])


def iso_to_ns(iso: str) -> int:
    """ISO 8601 with an offset or Z, at most microseconds, to integer ns
    (integer arithmetic: a float timestamp would lose the microseconds)."""
    d = datetime.fromisoformat(iso.replace("Z", "+00:00"))
    off = d.utcoffset()
    secs = calendar.timegm(d.replace(tzinfo=None).timetuple())
    if off is not None:
        secs -= int(off.total_seconds())
    return secs * NS + d.microsecond * 1000


def log_ts_to_ns(ts: str, ms: str) -> int:
    """A Patroni log line's "YYYY-MM-DD HH:MM:SS,mmm" (UTC, container clock)."""
    d = datetime.strptime(ts, "%Y-%m-%d %H:%M:%S")
    return calendar.timegm(d.timetuple()) * NS + int(ms) * 1_000_000


def find_ev(run_dir: Path, run_id: str) -> Path | None:
    """The ${EV} prefix whose ${EV}.txt says "4. run <run_id> started"."""
    root = run_dir.parent.parent if run_dir.parent.name == "runs" else None
    if root is None or not root.is_dir():
        return None
    needle = f"4. run {run_id} started"
    for p in sorted(root.glob("*-loadgen-*.txt")):
        if p.name.count(".") != 1:  # ${EV}.fault.txt, ${EV}.gate.txt, ... are not the driver log
            continue
        try:
            with open(p, encoding="utf-8", errors="replace") as fh:
                if any(needle in x for x in fh):
                    return p.with_suffix("")
        except OSError:
            continue
    return None


def _read_json(p: Path) -> Any:
    with open(p, encoding="utf-8") as fh:
        return json.load(fh)


def parse_netchaos(path: Path) -> dict[str, Any]:
    """The first NetworkChaos apply in a driver file: netchaos.sh's output
    (netchaos.sh:145, 265-286) or a phase 6 check's own driver (check 11, 13:
    the manifest inline, no event). Returns raw values; the caller places them."""
    text = path.read_text(encoding="utf-8", errors="replace")
    # Only the apply part: a delete section follows in some drivers.
    cut = re.search(r"^# netchaos\.sh delete", text, re.M)
    if cut:
        text = text[: cut.start()]
    out: dict[str, Any] = {"source": str(path)}
    m = re.search(r"^# netchaos\.sh apply (\d+) (\d+)", text, re.M)
    if m:
        out["latency_ms"], out["duration_s"] = float(m.group(1)), float(m.group(2))
    else:
        lat = re.search(r'^\s*latency:\s*"?(\d+(?:\.\d+)?)ms"?', text, re.M)
        dur = re.search(r'^\s*duration:\s*"?(\d+(?:\.\d+)?)s"?', text, re.M)
        if lat:
            out["latency_ms"] = float(lat.group(1))
        if dur:
            out["duration_s"] = float(dur.group(1))
    m = re.search(r"^(?:leader|leader_at_fault)=(\S+)", text, re.M)
    if m:
        out["leader"] = m.group(1)
    for key in ("apply_before", "apply_after"):
        m = re.search(rf"^{key} wall_ns=(\d+)", text, re.M)
        if m:
            out[key] = int(m.group(1))
    m = re.search(r"^injected_at=(\S+Z)", text, re.M)
    if m:
        out["injected_at"] = m.group(1)
    m = re.search(r"^netem_seen_wall_ns=(\d+)", text, re.M)
    if m:
        out["netem_seen_wall_ns"] = int(m.group(1))
    m = re.search(r"^netem_seen_mono_ns=(\d+)", text, re.M)
    if m:
        out["netem_seen_mono_ns"] = int(m.group(1))
    return out


def _history_rows(raw: Any) -> list[tuple[int | None, str, str]]:
    rows = []
    for r in raw or []:
        if isinstance(r, dict):
            tl, ts, nl = r.get("TL"), r.get("Timestamp"), r.get("New Leader")
        else:  # [TL, LSN, Reason, Timestamp, New Leader]
            tl, ts, nl = r[0], r[3], r[4] if len(r) > 4 else None
        if ts and nl:
            rows.append((int(tl) if isinstance(tl, int) else None, str(nl), str(ts)))
    return rows


def _lock_lines(pdir: Path) -> list[tuple[str, int, str, str]]:
    found: dict[tuple[str, int], tuple[str, int, str, str]] = {}
    for p in sorted(pdir.glob("*.log")):
        m = _MEMBER.match(p.name)
        if not m:
            continue
        with open(p, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if LOCK_LINE in line:
                    t = _LOG_TS.match(line)
                    if t:
                        ns = log_ts_to_ns(t.group(1), t.group(2))
                        found.setdefault((m.group(1), ns), (m.group(1), ns, p.name, line.rstrip("\n")))
    return sorted(found.values(), key=lambda x: x[1])


FREEZE_KEYS = (
    ("freeze_wall_ns_before", "freeze_before"),
    ("freeze_confirmed_wall_ns", "freeze_confirmed"),
    ("kill_wall_ns_before", "kill_before"),
    ("kill_wall_ns_after", "kill_after"),
    ("thaw_wall_ns_before", "thaw_before"),  # blip (Stop C)
    ("thaw_confirmed_wall_ns", "thaw_confirmed"),
)


def load_run(
    run_dir: str | Path, ev: str | Path | None = None, fault_files: list[str | Path] | tuple[str | Path, ...] = ()
) -> Run:
    """Reads one run folder and whatever siblings it can find."""
    run_dir = Path(run_dir)
    missing: list[str] = []
    man_p, acks_p = run_dir / "manifest.json", run_dir / "acks.jsonl"
    manifest = _read_json(man_p) if man_p.is_file() else None
    if manifest is None:
        missing.append("manifest.json")
    if not acks_p.is_file():
        missing.append("acks.jsonl")
        acks_p = None
    run_id = (manifest or {}).get("run_id") or run_dir.name

    ev_path = Path(ev) if ev else find_ev(run_dir, run_id)
    if ev_path is None:
        missing.append("${EV} (no driver log names this run)")

    placer = None
    if manifest is not None and acks_p is not None:
        placer = libs.issue_time().Placer(str(man_p), str(acks_p))

    def place(name: str, wall_ns: int | None, source: str) -> Stamp | None:
        if wall_ns is None or placer is None:
            return None
        t, method, rows, window = placer.locate(int(wall_ns))
        return Stamp(name, int(wall_ns), t, method, rows, window, source)

    # Parameter set: the run's own record of what the control plane was given.
    params, params_source = None, None
    for cand in [run_dir / "control-plane.json"] + (
        [ev_path.with_name(ev_path.name + ".control-plane.json")] if ev_path else []
    ):
        if cand.is_file():
            st = _read_json(cand)
            if isinstance(st, dict) and isinstance(st.get("params"), dict):
                params, params_source = st["params"], str(cand)
                break
    if params is None:
        missing.append("control-plane.json (the run's own parameter set)")

    # Control plane lines, placed on t_s from wall_ns (issue_time's jsonl mode).
    lines: list[dict[str, Any]] = []
    raw_p, placed_p = run_dir / "control-plane.jsonl", run_dir / "control-plane-t_s.jsonl"
    if raw_p.is_file() and placer is not None:
        with open(raw_p, encoding="utf-8") as fh:
            for x in fh:
                if x.strip():
                    rec = json.loads(x)
                    w = rec.get("wall_ns")
                    if isinstance(w, int) and not isinstance(w, bool):
                        t, method, rows, window = placer.locate(w)
                        rec.update(t_s=t, t_s_method=method, t_s_rows=rows, t_s_window=window)
                    else:
                        rec.update(t_s=None, t_s_method="none", t_s_rows=0, t_s_window=None)
                    lines.append(rec)
    elif placed_p.is_file():
        with open(placed_p, encoding="utf-8") as fh:
            lines = [json.loads(x) for x in fh if x.strip()]
    elif raw_p.is_file():
        with open(raw_p, encoding="utf-8") as fh:
            lines = [json.loads(x) for x in fh if x.strip()]
    else:
        missing.append("control-plane.jsonl")
    lines.sort(key=lambda r: r.get("seq") or 0)

    # Fault-driver files: netchaos apply, netem-seen stamp.
    cands = [Path(f) for f in fault_files]
    cands += sorted(p for p in run_dir.glob("*fault*.txt")) + sorted(run_dir.glob("*-apply.txt"))
    nc_raw: dict[str, Any] | None = None
    netem_ns: int | None = None
    netem_mono: int | None = None
    netem_src = None
    for p in dict.fromkeys(cands):
        if not p.is_file():
            missing.append(f"fault file {p}")
            continue
        d = parse_netchaos(p)
        if d.get("netem_seen_wall_ns") is not None and netem_ns is None:
            netem_ns, netem_src = d["netem_seen_wall_ns"], str(p)
            netem_mono = d.get("netem_seen_mono_ns")
        if any(k in d for k in ("apply_before", "apply_after", "injected_at")):
            if nc_raw is None:
                nc_raw = d
            elif (d.get("injected_at"), d.get("apply_before")) != (
                nc_raw.get("injected_at"),
                nc_raw.get("apply_before"),
            ):
                raise ValueError(f"{run_id}: more than one NetworkChaos apply ({nc_raw['source']}, {p})")
    ns_file = run_dir / "netem-seen.txt"
    if ns_file.is_file() and netem_ns is None:
        kv = libs.fault_timing().read_kv(str(ns_file))
        if kv.get("netem_seen_wall_ns", "").isdigit():
            netem_ns, netem_src = int(kv["netem_seen_wall_ns"]), str(ns_file)
            if kv.get("netem_seen_mono_ns", "").isdigit() and kv.get("mono_source") == "timer_list":
                netem_mono = int(kv["netem_seen_mono_ns"])
    netchaos = None
    if nc_raw is not None:
        src = nc_raw["source"]
        ev_ns = iso_to_ns(nc_raw["injected_at"]) if nc_raw.get("injected_at") else None
        netchaos = NetChaos(
            source=src,
            leader=nc_raw.get("leader"),
            latency_ms=nc_raw.get("latency_ms"),
            duration_s=nc_raw.get("duration_s"),
            apply_before=place("apply_before", nc_raw.get("apply_before"), src + " (laptop clock)"),
            apply_after=place("apply_after", nc_raw.get("apply_after"), src + " (laptop clock)"),
            event=place("chaos_mesh_event", ev_ns, src + " (Chaos Mesh Apply/Succeeded, whole seconds)"),
            event_iso=nc_raw.get("injected_at"),
        )
    netem_seen = place("netem_seen", netem_ns, (netem_src or "") + " (watcher, node clock)")

    # Freeze issuer stamps (crash mode's ${EV}.fault.txt, or the harness's issuer.txt).
    fault_kv: dict[str, str] = {}
    fault_src = ""
    for cand in [run_dir / "issuer.txt"] + ([ev_path.with_name(ev_path.name + ".fault.txt")] if ev_path else []):
        if cand.is_file():
            fault_kv = libs.fault_timing().read_kv(str(cand))
            fault_src = str(cand)
            break
    freeze: dict[str, Stamp] = {}
    for key, name in FREEZE_KEYS:
        v = fault_kv.get(key, "")
        if v.isdigit():
            st = place(name, int(v), fault_src + " (node clock)")
            if st:
                freeze[name] = st
    fault_leader = fault_kv.get("fault_leader") or None

    # Patroni: history and logs (crash mode's ${EV}.patroni/, or the harness's patroni/).
    pdir = None
    for cand in [run_dir / "patroni"] + ([ev_path.with_name(ev_path.name + ".patroni")] if ev_path else []):
        if cand.is_dir():
            pdir = cand
            break
    history: list[HistoryRow] | None = None
    lock_lines: list[LockLine] = []
    rejoin_t_s = None
    if pdir is None:
        missing.append("patronictl history and Patroni logs")
    else:
        hp = pdir / "history.json"
        if hp.is_file() and hp.stat().st_size:
            try:
                raw_hist = _read_json(hp)
            except json.JSONDecodeError:
                raw_hist = None
                missing.append(f"{hp} (not JSON)")
            if raw_hist is not None:
                history = [
                    HistoryRow(tl, nl, ts, place("history_row", iso_to_ns(ts), f"{hp} (promoting member's clock)"))
                    for tl, nl, ts in _history_rows(raw_hist)
                ]
        else:
            missing.append("patronictl history")
        for member, ns, fname, line in _lock_lines(pdir):
            lock_lines.append(LockLine(member, place("lock_line", ns, f"{pdir / fname} (member's clock)"), fname, line))
        tp = pdir / "times.txt"
        if tp.is_file():
            v = libs.fault_timing().read_kv(str(tp)).get("rejoin_wall_ns", "")
            if v.isdigit():
                st = place("rejoin", int(v), str(tp))
                rejoin_t_s = st.t_s if st else None

    # Harness files (Stop B).
    scenario = None
    sp = run_dir / "scenario.yaml"
    if sp.is_file():
        data = sp.read_bytes()
        m = re.search(rb"^name:\s*(\S+)", data, re.M)
        scenario = {
            "path": str(sp),
            "sha256": hashlib.sha256(data).hexdigest(),
            "name": m.group(1).decode() if m else sp.stem,
        }
        # Brief correction 5: the mis-size guard, as the run's own file names it
        # (None when the file predates the key; outcome.py then counts it on).
        g = re.search(rb"^mis_size_guard:\s*(on|off)\s*$", data, re.M)
        scenario["mis_size_guard"] = g.group(1).decode() if g else None
        shp = run_dir / "scenario.sha256"
        if shp.is_file():
            scenario["sha256_recorded"] = shp.read_text().split()[0]
    record = _read_json(run_dir / "run-record.json") if (run_dir / "run-record.json").is_file() else None

    row_ids_dir = None
    for cand in [run_dir / "row-ids"] + ([ev_path.with_name(ev_path.name + ".row-ids")] if ev_path else []):
        if (cand / "result.json").is_file():
            row_ids_dir = cand
            break
    if row_ids_dir is None:
        missing.append("row-ids/result.json")

    return Run(
        run_dir=run_dir,
        run_id=run_id,
        ev=ev_path,
        manifest=manifest,
        acks_path=acks_p,
        params=params,
        params_source=params_source,
        lines=lines,
        netchaos=netchaos,
        netem_seen=netem_seen,
        netem_seen_mono_ns=netem_mono,
        freeze=freeze,
        fault_kv=fault_kv,
        fault_leader=fault_leader,
        history=history,
        lock_lines=lock_lines,
        rejoin_t_s=rejoin_t_s,
        scenario=scenario,
        record=record,
        row_ids_dir=row_ids_dir,
        missing=missing,
        _placer=placer,
    )
