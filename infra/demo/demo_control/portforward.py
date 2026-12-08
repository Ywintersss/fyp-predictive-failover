"""The port-forward to svc/loadgen in the laptop modes (plan 5.1).

In eks and kind modes the API reads the Load Generator through
`kubectl -n experiment port-forward svc/loadgen 127.0.0.1:<port>:8080`, kept
alive: when it exits it is started again after 2 s.

Kubeconfig: eks uses EKS_KUBECONFIG (default ~/.kube/fyp-eks, the file
eks-up.sh writes and eks-run.sh uses) and refuses unless its server is an EKS
endpoint; kind uses KUBECONFIG if set, otherwise `kind get kubeconfig --name
fyp` in a private file, and refuses an EKS endpoint. A refusal is logged and
retried with the same back-off; the live cache and the recovery check's L1
read then fail, which blocks runs.
"""

import asyncio
import contextlib
import logging
import os
import re
import signal
import tempfile
from collections.abc import Awaitable, Callable
from pathlib import Path

from demo_control import procs
from demo_control.settings import Settings

log = logging.getLogger("demo_control.portforward")
EKS_SERVER_RE = re.compile(r"^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$")
BACKOFF_S = 2.0


class PortForward:
    def __init__(
        self,
        settings: Settings,
        run: Callable[..., Awaitable[procs.Result]] = procs.run,
        sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
    ) -> None:
        self.s = settings
        self._run = run
        self._sleep = sleep
        self._kind_cfg: Path | None = None
        self.starts = 0
        self.refusals = 0
        self.proc: asyncio.subprocess.Process | None = None

    async def _server(self, env: dict[str, str]) -> str:
        r = await self._run(["kubectl", "config", "view", "--minify", "-o",
                             "jsonpath={.clusters[0].cluster.server}"], env, None, 15.0)
        return r.out.strip() if r.rc == 0 else ""

    async def kube_env(self) -> tuple[dict[str, str] | None, str]:
        env = dict(os.environ)
        if self.s.target == "eks":
            if not self.s.eks_kubeconfig.is_file():
                return None, f"EKS kubeconfig {self.s.eks_kubeconfig} not found; run eks-up.sh first"
            env["KUBECONFIG"] = str(self.s.eks_kubeconfig)
            server = await self._server(env)
            if not EKS_SERVER_RE.match(server):
                return None, f"the EKS kubeconfig's server ({server or 'none'}) is not an EKS endpoint"
            return env, server
        if not env.get("KUBECONFIG"):
            if self._kind_cfg is None or not self._kind_cfg.is_file():
                r = await self._run(["kind", "get", "kubeconfig", "--name", "fyp"], env, None, 30.0)
                if r.rc != 0 or not r.out.strip():
                    return None, f"kind get kubeconfig --name fyp failed: {r.last_line()}"
                fd, name = tempfile.mkstemp(prefix="demo-control-kind-", suffix=".kubeconfig")
                with os.fdopen(fd, "w") as fh:
                    fh.write(r.out)
                self._kind_cfg = Path(name)
            env["KUBECONFIG"] = str(self._kind_cfg)
        server = await self._server(env)
        if not server or EKS_SERVER_RE.match(server):
            return None, f"the kind kubeconfig's server ({server or 'none'}) is not a kind cluster"
        return env, server

    def argv(self) -> list[str]:
        return ["kubectl", "-n", "experiment", "port-forward", "--address", "127.0.0.1",
                "svc/loadgen", f"{self.s.pf_port}:8080"]

    async def run_forever(self) -> None:
        try:
            while True:
                env, why = await self.kube_env()
                if env is None:
                    self.refusals += 1
                    if self.refusals in (1, 10) or self.refusals % 100 == 0:
                        log.warning("port-forward not started: %s", why)
                    await self._sleep(BACKOFF_S)
                    continue
                self.starts += 1
                try:
                    self.proc = await asyncio.create_subprocess_exec(
                        *self.argv(), env=env, stdin=asyncio.subprocess.DEVNULL,
                        stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL,
                        start_new_session=True,
                    )
                    rc = await self.proc.wait()
                    log.warning("port-forward to svc/loadgen exited (%s); restarting in %.0f s", rc, BACKOFF_S)
                except OSError as exc:
                    log.warning("port-forward could not start: %s", exc)
                self.proc = None
                await self._sleep(BACKOFF_S)
        finally:
            await self.stop()

    async def stop(self) -> None:
        proc, self.proc = self.proc, None
        if proc is not None and proc.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGTERM)
            with contextlib.suppress(Exception):
                await asyncio.wait_for(proc.wait(), 10)
        if self._kind_cfg is not None:
            with contextlib.suppress(OSError):
                self._kind_cfg.unlink()
            self._kind_cfg = None
