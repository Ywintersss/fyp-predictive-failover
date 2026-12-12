"""One demo run at a time, driven through demo-run.sh (plan 5.2 rules 2, 3 and 5; 5.3).

The controller owns the phase. While no run is held it is `idle`, or `blocked`
when the recovery check found something (or has not finished its first
round). During a run it is whatever demo-run.sh last reported.

demo-run.sh speaks one JSON object per line on stdout (plan 5.3 item 1):
  run_id, phase, milestone (a repeated kind replaces the earlier one),
  injection (the netem-seen stamp: records fault_injected and anchors every
  t_inj_s, milestones already held included), recommendation (the recommend
  arm's current one, whole, at every state change), report, error.
A line that is not one of these is logged, written to the run's log file, and
skipped. Stderr goes to <run_dir>/demo-run.log.

Exit codes: 0 completed, 1 error, 2 gate_failed, 3 aborted, anything else
(or a death by signal) error. After any exit other than 0 or 2 the recovery
check runs once before the phase leaves the run (ruling of 8 Dec, item 5).

The API never sends SIGKILL. Abort is SIGTERM to the run's process group; on
shutdown a running group gets SIGTERM and up to 210 s to finish: demo-run.sh's
trap lets a freeze and kill run out and then resets, up to about 3 min
(demo-a4.md Section 11; ruling P6 of 8 Dec).
"""

import asyncio
import contextlib
import json
import logging
import os
import re
import secrets
import signal
from collections.abc import Callable
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import IO, Any, get_args

import httpx2
from wallet_contract.errors import ErrorCode
from wallet_contract.models.demo import DemoPhase, DemoReport, DemoStatus, Milestone, MilestoneKind, Recommendation

from demo_control.live import LiveCache
from demo_control.recovery import RecoveryCheck
from demo_control.settings import FAULT_TIMEOUT_S, Settings

log = logging.getLogger("demo_control.runner")

ARMS = ("reactive", "proactive", "recommend")
SCENARIOS = ("slow-then-crash", "slow-recovers")
# Plan 5.2 rule 2: the server decides the threshold from the arm.
THETA = {"proactive": 0.25, "recommend": 0.25, "reactive": None}
DECISION_MESSAGE = {
    "approve": "Approval sent; the switchover starts in a moment.",
    "decline": "Decline sent.",
}
RUN_PHASES: tuple[str, ...] = ("preparing", "warming_up", "fault_armed", "observing", "reporting", "resetting")
LIVE_PHASES = ("warming_up", "fault_armed", "observing", "reporting")
MILESTONE_KINDS: tuple[str, ...] = get_args(MilestoneKind)
RUN_ID_RE = re.compile(r"^r-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{4}$")
EXIT_REASON = {0: "completed", 1: "error", 2: "gate_failed", 3: "aborted"}
SHUTDOWN_WAIT_S = 210.0
STARTUP_MESSAGE = "Startup check in progress"
NO_KEY_MESSAGE = "No demo key is configured, so the controls are refused."


class DemoError(Exception):
    def __init__(self, code: ErrorCode, status: int, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.status = status
        self.message = message


def utcnow() -> datetime:
    return datetime.now(UTC)


def parse_at(value: Any) -> datetime | None:
    if not isinstance(value, str):
        return None
    try:
        at = datetime.fromisoformat(value)
    except ValueError:
        return None
    return at if at.tzinfo is not None else None


class Controller:
    def __init__(
        self,
        settings: Settings,
        http: httpx2.AsyncClient,
        recovery: RecoveryCheck,
        key_configured: Callable[[], bool],
        now: Callable[[], datetime] = utcnow,
        recheck_s: float = 30.0,
        live_period_s: float = 1.0,
    ) -> None:
        self.s = settings
        self.http = http
        self.recovery = recovery
        self.key_configured = key_configured
        self.now = now
        self.recheck_s = recheck_s
        self.live_period_s = live_period_s
        self.live = LiveCache()

        self.phase: DemoPhase = "blocked"
        self.phase_since = now()
        self.blocked = True
        self.block_message = STARTUP_MESSAGE
        self.busy = False  # the in-process lock (plan 5.2 rule 3)
        self.proc: asyncio.subprocess.Process | None = None
        self.supervisor: asyncio.Task[None] | None = None
        self._recheck_task: asyncio.Task[None] | None = None
        self._reset_run()
        self.report: DemoReport | None = None

    # ------------------------------------------------------------ state
    def _reset_run(self) -> None:
        self.run_id: str | None = None
        self.run_dir: Path | None = None
        self.arm: str | None = None
        self.scenario: str | None = None
        self.theta: float | None = None
        self.milestones: dict[str, datetime] = {}
        self.injection: datetime | None = None
        self.fault_pressed = False
        self.fault_deadline: datetime | None = None
        self.recommendation: Recommendation | None = None
        self.end_reason: str | None = None
        self.message: str | None = None
        self.exit_code: int | None = None
        self.ignored_lines = 0

    def _set_phase(self, phase: DemoPhase, at: datetime | None = None) -> None:
        if phase != self.phase:
            self.phase = phase
            self.phase_since = at or self.now()

    def _rest_phase(self) -> None:
        """The phase while no run is held."""
        self._set_phase("blocked" if self.blocked else "idle")

    def t_inj_s(self, at: datetime) -> float | None:
        return None if self.injection is None else round((at - self.injection).total_seconds(), 3)

    def fault_enabled(self) -> bool:
        if not (self.busy and self.phase == "fault_armed" and not self.fault_pressed):
            return False
        return self.fault_deadline is None or self.now() < self.fault_deadline

    def status(self) -> DemoStatus:
        msg = self.block_message if self.phase == "blocked" else self.message
        if not self.key_configured():
            msg = f"{msg} {NO_KEY_MESSAGE}" if msg else NO_KEY_MESSAGE
        ms = sorted(self.milestones.items(), key=lambda kv: (kv[1], MILESTONE_KINDS.index(kv[0])))
        return DemoStatus(
            run_id=self.run_id,
            phase=self.phase,
            phase_since=self.phase_since,
            arm=self.arm,  # type: ignore[arg-type]
            scenario=self.scenario,  # type: ignore[arg-type]
            theta=self.theta,
            fault_enabled=self.fault_enabled(),
            fault_deadline=self.fault_deadline,
            milestones=[Milestone(kind=k, at=at, t_inj_s=self.t_inj_s(at)) for k, at in ms],  # type: ignore[arg-type]
            end_reason=self.end_reason,  # type: ignore[arg-type]
            message=msg,
            report=self.report,
            checked_at=self.now(),
            recommendation=self.recommendation,
        )

    def live_view(self, after_s: int | None):
        if not self.busy or self.phase not in LIVE_PHASES:
            return None
        return self.live.view(after_s)

    # ------------------------------------------------------------ recovery
    async def check_once(self) -> list[str]:
        try:
            findings = await self.recovery.findings()
        except Exception as exc:
            log.exception("recovery check raised")
            findings = [f"recovery check error: {type(exc).__name__}: {str(exc)[:200]}"]
        self.blocked = bool(findings)
        self.block_message = ("Blocked: " + "; ".join(findings)) if findings else ""
        if findings:
            log.warning("blocked: %s", "; ".join(findings))
        return findings

    async def recheck_loop(self) -> None:
        """The startup check, then a new check every recheck_s while blocked and idle."""
        first = True
        while True:
            if not self.busy and (first or self.blocked):
                await self.check_once()
                if not self.busy:
                    self._rest_phase()
                first = False
            await asyncio.sleep(self.recheck_s)

    def start_background(self) -> None:
        self._recheck_task = asyncio.create_task(self.recheck_loop(), name="recovery-check")

    # ------------------------------------------------------------ routes
    async def start(self, arm: str, scenario: str) -> DemoStatus:
        if self.busy:
            raise DemoError(ErrorCode.DEMO_BUSY, 409, f"A demo run is in progress (phase {self.phase}).")
        if self.blocked:
            raise DemoError(ErrorCode.DEMO_BLOCKED, 503, self.block_message or STARTUP_MESSAGE)
        if arm not in ARMS or scenario not in SCENARIOS:  # rule 2: only fixed values reach a shell
            raise DemoError(ErrorCode.VALIDATION_ERROR, 422, "arm or scenario is not on the fixed list")
        self.busy = True
        self._reset_run()
        self.report = None
        self.live.clear()
        self.arm, self.scenario, self.theta = arm, scenario, THETA[arm]
        try:
            stamp = self.now().strftime("%Y%m%dT%H%M%SZ")
            run_dir = self.s.evidence_root / "demo" / f"{stamp}-{secrets.token_hex(2)}"
            run_dir.mkdir(parents=True, exist_ok=False)
            self.run_dir = run_dir
            logfh = open(run_dir / "demo-run.log", "ab")  # closed by the supervisor
            try:
                self.proc = await asyncio.create_subprocess_exec(
                    *self.s.run_argv(arm, scenario, run_dir),
                    stdin=asyncio.subprocess.DEVNULL,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=logfh,
                    env=self.s.script_env(),
                    cwd=str(self.s.repo_root),
                    start_new_session=True,
                    limit=1 << 20,
                )
            except OSError:
                logfh.close()
                raise
        except OSError as exc:
            self.busy = False
            self.end_reason = "error"
            self.message = f"demo-run.sh could not be started: {exc.strerror or exc}"
            log.error("%s", self.message)
            self._rest_phase()
            raise DemoError(ErrorCode.INTERNAL_ERROR, 500, self.message) from None
        log.info("demo-run.sh started: pid %d, arm %s, scenario %s, dir %s", self.proc.pid, arm, scenario, run_dir)
        self._set_phase("preparing")
        self.supervisor = asyncio.create_task(self._supervise(self.proc, logfh), name="demo-run")
        return self.status()

    async def fault(self) -> DemoStatus:
        if not self.busy or self.phase != "fault_armed" or self.fault_pressed or self.run_dir is None:
            raise DemoError(ErrorCode.DEMO_WRONG_PHASE, 409,
                            f"Inject fault works once, in fault_armed (phase {self.phase}"
                            f"{', already pressed' if self.fault_pressed else ''}).")
        if self.fault_deadline is not None and self.now() >= self.fault_deadline:
            raise DemoError(ErrorCode.DEMO_WRONG_PHASE, 409, "The fault deadline has passed; the run is aborting.")
        try:
            fd = os.open(self.run_dir / "inject", os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
            os.close(fd)
        except FileExistsError:
            self.fault_pressed = True
            raise DemoError(ErrorCode.DEMO_WRONG_PHASE, 409, "Inject fault was already pressed.") from None
        self.fault_pressed = True
        log.info("inject file created for run %s", self.run_id)
        return self.status()

    async def decide(self, decision: str) -> DemoStatus:
        """The recommend arm's one decision, through <run_dir>/decision (D609; R1 ruling 10)."""
        def refused(message: str) -> DemoError:
            return DemoError(ErrorCode.DEMO_WRONG_PHASE, 409, message)

        rec, proc = self.recommendation, self.proc
        running = self.busy and proc is not None and proc.returncode is None
        if not running or rec is None or self.run_dir is None:
            raise refused("No recommendation is waiting for a decision.")
        path = self.run_dir / "decision"
        # Before the state: demo-run.sh takes the file within 0.2 s, so a second
        # press usually finds the state already decided.
        if path.exists():
            raise refused("A decision was already sent.")
        if rec.state != "pending" or rec.deadline is None or self.now() >= rec.deadline:
            raise refused("The decision window is closed.")
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
        except FileExistsError:
            raise refused("A decision was already sent.") from None
        with os.fdopen(fd, "w") as fh:
            fh.write(f"{decision}\n")
        log.info("decision file created for run %s: %s", self.run_id, decision)
        self.message = DECISION_MESSAGE[decision]
        return self.status()

    async def abort(self) -> DemoStatus:
        proc = self.proc
        running = self.busy and proc is not None and proc.returncode is None
        if not running or self.phase in ("idle", "blocked", "resetting"):
            raise DemoError(ErrorCode.DEMO_NOT_RUNNING, 409, f"Nothing to abort (phase {self.phase}).")
        with contextlib.suppress(ProcessLookupError):
            os.killpg(proc.pid, signal.SIGTERM)
        log.info("abort: SIGTERM sent to process group %d", proc.pid)
        self.message = "Abort requested; the run is stopping and resetting."
        return self.status()

    # ------------------------------------------------------------ the child
    def _note(self, logfh: IO[bytes], text: str) -> None:
        with contextlib.suppress(OSError):
            logfh.write(f"demo-control: {text}\n".encode())
            logfh.flush()

    def handle_line(self, raw: str, logfh: IO[bytes] | None = None) -> bool:
        """Apply one stdout line. False (and a note in the log) when it is not one of the seven types."""
        line = raw.strip()
        if not line:
            return True
        ok = self._apply(line)
        if not ok:
            self.ignored_lines += 1
            log.warning("ignored a demo-run.sh stdout line: %s", line[:300])
            if logfh is not None:
                self._note(logfh, f"ignored stdout line: {line[:2000]}")
        return ok

    def _apply(self, line: str) -> bool:
        try:
            obj = json.loads(line)
        except ValueError:
            return False
        if not isinstance(obj, dict):
            return False
        kind = obj.get("type")
        if kind == "run_id":
            rid = obj.get("run_id")
            if not isinstance(rid, str) or not RUN_ID_RE.match(rid):
                return False
            self.run_id = rid
            return True
        if kind == "phase":
            phase, at = obj.get("phase"), parse_at(obj.get("at"))
            if phase not in RUN_PHASES or at is None:
                return False
            self._set_phase(phase, at)
            msg = obj.get("message")
            if isinstance(msg, str) and msg:
                self.message = msg
            return True
        if kind == "milestone":
            mk, at = obj.get("kind"), parse_at(obj.get("at"))
            if mk not in MILESTONE_KINDS or at is None:
                return False
            self.milestones[mk] = at
            if mk == "fault_ready":
                self.fault_deadline = at + timedelta(seconds=FAULT_TIMEOUT_S)
            return True
        if kind == "injection":
            at = parse_at(obj.get("at"))
            if at is None:
                return False
            self.injection = at
            self.milestones["fault_injected"] = at
            return True
        if kind == "recommendation":
            try:
                self.recommendation = Recommendation.model_validate(obj.get("recommendation"))
            except ValueError:
                return False
            return True
        if kind == "report":
            try:
                self.report = DemoReport.model_validate(obj.get("report"))
            except ValueError:
                return False
            return True
        if kind == "error":
            msg = obj.get("message")
            if not isinstance(msg, str):
                return False
            self.message = msg
            return True
        return False

    async def _live_loop(self) -> None:
        while True:
            if self.phase in LIVE_PHASES:
                await self.live.poll_once(self.http, self.s.loadgen_url, self.run_id)
            await asyncio.sleep(self.live_period_s)

    async def _supervise(self, proc: asyncio.subprocess.Process, logfh: IO[bytes]) -> None:
        live = asyncio.create_task(self._live_loop(), name="live-cache")
        try:
            assert proc.stdout is not None
            while True:
                try:
                    raw = await proc.stdout.readline()
                except ValueError:  # a line over the limit
                    self.handle_line("<line over 1 MiB>", logfh)
                    continue
                if not raw:
                    break
                self.handle_line(raw.decode("utf-8", "replace"), logfh)
            rc = await proc.wait()
        finally:
            live.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await live
        self.exit_code = rc
        if self.recommendation is not None and self.recommendation.state == "pending":
            # Only a script that died leaves one open: nobody can decide it any more.
            self.recommendation = self.recommendation.model_copy(update={"state": "expired"})
            self._note(logfh, "the script ended with a pending recommendation: marked expired")
        self.end_reason = EXIT_REASON.get(rc, "error")
        if self.end_reason == "error" and not self.message:
            self.message = f"demo-run.sh ended with exit {rc}" if rc >= 0 else f"demo-run.sh died on signal {-rc}"
        elif rc not in EXIT_REASON:
            self.message = f"{self.message} (demo-run.sh exit {rc})"
        self._note(logfh, f"demo-run.sh exit {rc}: {self.end_reason}")
        logfh.close()
        log.info("demo-run.sh exit %d: %s", rc, self.end_reason)
        if rc not in (0, 2):
            await self.check_once()
        self.proc = None
        self.busy = False
        self._rest_phase()

    async def shutdown(self) -> None:
        if self._recheck_task is not None:
            self._recheck_task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._recheck_task
        proc = self.proc
        if proc is not None and proc.returncode is None:
            log.warning("shutting down with a run in progress: SIGTERM to process group %d, waiting up to %.0f s",
                        proc.pid, SHUTDOWN_WAIT_S)
            with contextlib.suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGTERM)
            try:
                await asyncio.wait_for(asyncio.shield(proc.wait()), SHUTDOWN_WAIT_S)
            except TimeoutError:
                log.error("demo-run.sh still running after %.0f s; left to its own safety limits", SHUTDOWN_WAIT_S)
        if self.supervisor is not None and not self.supervisor.done():
            self.supervisor.cancel()
            with contextlib.suppress(asyncio.CancelledError, Exception):
                await self.supervisor
