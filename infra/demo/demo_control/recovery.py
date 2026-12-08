"""Recovery on start (plan 5.2 rule 5).

Four read-only checks, run together:
  1. no NetworkChaos (netchaos.sh check; it lists across every namespace, data included)
  2. no frozen cgroup on any Patroni member (freeze-kill.sh --check patroni-N, N = 0..2)
  3. L1 not running (the Load Generator's GET /api/loadgen/status)
  4. the control plane not armed (cp-ctl.sh status)
A finding, or a check that fails, is a line in the blocked message. Nothing
here thaws, deletes or changes anything.
"""

import asyncio
import json
from collections.abc import Awaitable, Callable
from pathlib import Path

import httpx2
from wallet_contract.models.loadgen import LoadgenStatus, RunState

from demo_control import procs
from demo_control.settings import Settings

PATRONI_MEMBERS = ("patroni-0", "patroni-1", "patroni-2")
CHECK_TIMEOUT_S = 150.0

Runner = Callable[[list[str], dict[str, str], Path | None, float], Awaitable[procs.Result]]


class RecoveryCheck:
    def __init__(self, settings: Settings, http: httpx2.AsyncClient, run: Runner = procs.run) -> None:
        self.s = settings
        self.http = http
        self._run = run

    async def _script(self, script: str, *args: str) -> procs.Result:
        return await self._run(self.s.script_argv(script, *args), self.s.script_env(), self.s.repo_root,
                               CHECK_TIMEOUT_S)

    async def netchaos(self) -> str | None:
        r = await self._script("netchaos.sh", "check")
        if r.rc == 0:
            return None
        if r.rc is None:
            return f"NetworkChaos check failed: {r.last_line()}"
        return f"NetworkChaos found, or the check failed (netchaos.sh check exit {r.rc}): {r.last_line()}"

    async def frozen_one(self, member: str) -> str | None:
        r = await self._script("freeze-kill.sh", "--check", member)
        if r.rc == 0 and "CHECK: PASS" in r.out:
            return None
        fail = next((ln.strip() for ln in r.out.splitlines() if ln.startswith("CHECK: FAIL")), "")
        if fail:
            return f"{member}: {fail} (a frozen container is cleared only by freeze-kill.sh --kill-frozen)"
        exit_text = "timed out" if r.rc is None else f"exit {r.rc}"
        return f"{member}: freeze check failed ({exit_text}): {r.last_line()}"

    async def frozen(self) -> list[str]:
        found = await asyncio.gather(*(self.frozen_one(m) for m in PATRONI_MEMBERS))
        return [f for f in found if f]

    async def loadgen(self) -> str | None:
        try:
            resp = await self.http.get(f"{self.s.loadgen_url}/api/loadgen/status", timeout=10.0)
            resp.raise_for_status()
            l1 = LoadgenStatus.model_validate(resp.json())
        except Exception as exc:  # any failure to read L1 is a failed check
            return f"Load Generator status could not be read: {type(exc).__name__}: {str(exc)[:200]}"
        if l1.state != RunState.IDLE:
            mode = l1.mode.value if l1.mode else "evaluation"
            return f"Load Generator is {l1.state.value} (run {l1.run_id}, mode {mode})"
        return None

    async def control_plane(self) -> str | None:
        r = await self._script("cp-ctl.sh", "status")
        doc = None
        for line in reversed(r.out.splitlines()):
            line = line.strip()
            if line.startswith("{"):
                try:
                    doc = json.loads(line)
                    break
                except ValueError:
                    continue
        if r.rc != 0 or not isinstance(doc, dict) or doc.get("http_status") != 200:
            exit_text = "timed out" if r.rc is None else f"exit {r.rc}"
            return f"control plane status could not be read (cp-ctl.sh status {exit_text}): {r.last_line()}"
        body = doc.get("body") or {}
        if body.get("armed") is not False:
            return f"control plane is armed (run {body.get('run_id')}); disarm it with cp-ctl.sh disarm"
        return None

    async def findings(self) -> list[str]:
        """Every finding and every failed check; empty when all four are clear."""
        nc, fz, lg, cp = await asyncio.gather(self.netchaos(), self.frozen(), self.loadgen(), self.control_plane())
        return [f for f in (nc, *fz, lg, cp) if f]
