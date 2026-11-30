"""One injection time per run, with its source named (brief P7 2.2.2; plan
3.1 item 2; D313).

1. A slow scenario (slow-recovers, slow-then-crash, calibration under Fc):
   the watcher's netem-seen stamp (node clock, polled every 0.2 s),
   cross-checked against Chaos Mesh's Apply/Succeeded event. The difference
   is reported and flagged above 1.5 s.
2. crash and blip: freeze_before (D254), so phase 5's figures reproduce.
3. Older evidence with no watcher (session 4, kind checks and runs): the
   Chaos Mesh event, flagged "event only, +-1 s" (item 113: whole seconds,
   the true injection lies in [stamp, stamp + 1 s)).
4. Older evidence with no event either (phase 6 kind checks 11 and 13,
   applied by their own drivers): netchaos's apply_after (the laptop's clock),
   flagged. Decision taken alone (p7-a.md): on kind the laptop and the pods
   share one clock, on EKS the stamp is a cross-check only.

A steady run (no fault) has no injection: inject() returns None.

For the compound scenario, injection is the slow fault, not the later freeze
(plan 3.1 item 2). A stamp placed by the anchor is returned with judged False
and a flag: nothing downstream judges a time on it (brief rule 6.2).
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from .load import Run, Stamp

CROSS_CHECK_FLAG_S = 1.5
FREEZE_SCENARIOS = ("crash", "blip")
SLOW_SCENARIOS = ("slow-recovers", "slow-then-crash", "cal-fc")


@dataclass
class Injection:
    t_s: float
    wall_ns: int
    source: str
    method: str
    duration_s: float | None  # the fault object's duration (slow faults); the fault ends at t_s + duration
    flags: list[str] = field(default_factory=list)
    cross_check: dict[str, Any] | None = None

    @property
    def judged(self) -> bool:
        return self.method == "near"

    @property
    def fault_end_t_s(self) -> float | None:
        """Brief rule 6.3: a fault ends at injection + duration, not at the delete."""
        return None if self.duration_s is None else self.t_s + self.duration_s

    def to_dict(self) -> dict[str, Any]:
        return {
            "t_s": self.t_s,
            "wall_ns": self.wall_ns,
            "source": self.source,
            "method": self.method,
            "judged": self.judged,
            "duration_s": self.duration_s,
            "fault_end_t_s": self.fault_end_t_s,
            "flags": self.flags,
            "cross_check": self.cross_check,
        }


def _from(stamp: Stamp, source: str, duration: float | None, flags: list[str]) -> Injection:
    inj = Injection(stamp.t_s, stamp.wall_ns, source, stamp.method, duration, list(flags))
    if not stamp.judged:
        inj.flags.append(f"placed by the anchor ({stamp.name}): flagged, not judged (rule 6.2)")
    return inj


def scenario_kind(run: Run) -> str | None:
    """'freeze', 'slow' or None (steady), from the scenario file when there is
    one, else from the stamps the run carries."""
    name = (run.scenario or {}).get("name")
    if name in FREEZE_SCENARIOS:
        return "freeze"
    if name in SLOW_SCENARIOS:
        return "slow"
    if name == "cal-steady":
        return None
    if run.netchaos is not None or run.netem_seen is not None:
        return "slow"
    if "freeze_before" in run.freeze:
        return "freeze"
    return None


def inject(run: Run) -> Injection | None:
    kind = scenario_kind(run)
    if kind is None:
        return None
    if kind == "freeze":
        fb = run.freeze.get("freeze_before")
        if fb is None:
            raise ValueError(f"{run.run_id}: a freeze scenario without freeze_before")
        return _from(fb, "freeze_before (issuer, node clock; D254)", None, [])

    nc = run.netchaos
    duration = nc.duration_s if nc else None
    if run.netem_seen is not None:
        inj = _from(run.netem_seen, "netem-seen (watcher, node clock; D313)", duration, [])
        if nc and nc.event:
            d = run.netem_seen.t_s - nc.event.t_s
            inj.cross_check = {
                "chaos_mesh_event_t_s": nc.event.t_s,
                "netem_seen_minus_event_s": d,
                "event_method": nc.event.method,
            }
            if abs(d) > CROSS_CHECK_FLAG_S:
                inj.flags.append(
                    f"netem-seen and the Chaos Mesh event are {d:+.3f} s apart (above {CROSS_CHECK_FLAG_S} s)"
                )
        else:
            inj.flags.append("no Chaos Mesh event to cross-check against")
        env = (((run.manifest or {}).get("provenance") or {}).get("meta") or {}).get("environment")
        if env == "kind" and run.netem_seen_mono_ns is not None:
            # On kind the node and loadgen-0 share one kernel: the watcher's
            # monotonic stamp is on t_s's own clock, free of the wall clock's
            # steps (D276). A cross-check only; the wall-clock stamp stays.
            mono_t = run.t_of_mono(run.netem_seen_mono_ns)
            inj.cross_check = {
                **(inj.cross_check or {}),
                "netem_seen_mono_t_s": mono_t,
                "wall_minus_mono_s": inj.t_s - mono_t,
            }
        return inj
    if nc and nc.event:
        return _from(
            nc.event,
            "Chaos Mesh event only, +-1 s (no watcher; item 113)",
            duration,
            ["event only, +-1 s: whole-second stamp, true injection in [stamp, stamp + 1 s)"],
        )
    if nc and nc.apply_after:
        return _from(
            nc.apply_after,
            "netchaos apply_after (laptop clock; no watcher, no event)",
            duration,
            ["no watcher and no Chaos Mesh event: the laptop's apply_after is used (decision taken alone)"],
        )
    raise ValueError(f"{run.run_id}: a slow fault with no watcher stamp, no event and no apply stamp")
