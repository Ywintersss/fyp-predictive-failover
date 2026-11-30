"""The Stop A fixture runs (brief P7 2.3.6; plan Section 5). docs/evidence is
git-ignored: the tests that read it skip with a reason when it is absent."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
EVIDENCE = Path(os.environ.get("FYP_EVIDENCE", REPO / "docs" / "evidence"))  # override: tests only
FIXTURES = Path(__file__).resolve().parent / "fixtures"


@dataclass(frozen=True)
class FixtureRun:
    label: str
    run_id: str
    ev: str  # ${EV} prefix under docs/evidence
    fault_files: tuple[str, ...] = field(default=())  # relative to docs/evidence

    @property
    def dir(self) -> Path:
        return EVIDENCE / "runs" / self.run_id

    @property
    def faults(self) -> list[Path]:
        return [EVIDENCE / f for f in self.fault_files]


L = FixtureRun("EKS s4 L", "r-20261128T144942Z-2b42", "20261128-144801-p6s4-loadgen-steady")
F5 = FixtureRun(
    "EKS s4 F5",
    "r-20261128T150521Z-4eb0",
    "20261128-150326-p6s4-loadgen-steady",
    ("p6-s4/p6s4-delay-5ms-20261128t150729z-apply.txt",),
)
F10 = FixtureRun(
    "EKS s4 F10",
    "r-20261128T152030Z-da14",
    "20261128-151839-p6s4-loadgen-steady",
    ("p6-s4/p6s4-delay-10ms-20261128t152241z-apply.txt",),
)
T = FixtureRun("EKS s4 T", "r-20261128T153146Z-efac", "20261128-152955-p6s4-loadgen-steady")
CHECK6 = FixtureRun("kind check 6", "r-20261127T051410Z-3797", "20261127-051356-p6kind-loadgen-steady")
CHECK9 = FixtureRun("kind check 9", "r-20261127T061631Z-8ef0", "20261127-061615-p6kind-loadgen-steady")
CHECK11 = FixtureRun(
    "kind check 11",
    "r-20261127T064310Z-ea83",
    "20261127-064253-p6kind-loadgen-steady",
    ("p6/b-check11-20ms-fault.txt",),
)
CHECK13 = FixtureRun(
    "kind check 13",
    "r-20261127T070610Z-4df2",
    "20261127-070554-p6kind-loadgen-steady",
    ("p6/b-check13-20ms-fault.txt",),
)
RUN_A = FixtureRun("kind run a", "r-20261130T065329Z-583c", "20261130-065310-p6d-loadgen-steady")
RUN_B = FixtureRun("kind run b", "r-20261130T070232Z-8115", "20261130-070213-p6d-loadgen-steady")
E9F0 = FixtureRun("P5 crash e9f0", "r-20261124T145710Z-e9f0", "20261124-145320-p5s3-loadgen-crash")
B602 = FixtureRun("P5 crash b602", "r-20261125T065457Z-b602", "20261125-065120-p5s3-loadgen-crash")
R7B46 = FixtureRun("P5 crash 7b46", "r-20261125T070854Z-7b46", "20261125-070513-p5s3-loadgen-crash")

ARMED = (L, F5, F10, T, CHECK6, CHECK9, CHECK11, CHECK13, RUN_A, RUN_B)
CRASH = (E9F0, B602, R7B46)
