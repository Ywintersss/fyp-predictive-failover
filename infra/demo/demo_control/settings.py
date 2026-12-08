"""Settings from the environment (plan 5.1).

DEMO_TARGET picks where the API runs:
  incluster  the pod demo-control in namespace experiment (the image's default)
  eks        WSL, demo-run.sh through eks-run.sh, the laptop's EKS kubeconfig
  kind       WSL, kind cluster fyp

Every other setting has a default per target and can be overridden:
  DEMO_KEY_FILE        incluster /var/run/demo-key/key; laptop ~/.fyp-demo-key
  DEMO_LOADGEN_URL     incluster http://loadgen.experiment.svc.cluster.local:8080;
                       laptop http://127.0.0.1:<DEMO_PF_PORT> (the API's own port-forward)
  DEMO_PF_PORT         laptop only: local port of the port-forward to svc/loadgen (18080)
  FYP_REPO_ROOT        repository root; incluster /opt/fyp; laptop: the checkout this file is in
  DEMO_EVIDENCE_ROOT   <repo root>/docs/evidence (run folders go in <root>/demo/)
  DEMO_RUN_SCRIPT      <repo root>/infra/scripts/experiment/demo-run.sh
  DEMO_BIND, DEMO_PORT incluster 0.0.0.0:8080; laptop 127.0.0.1:8090
  FYP_CLUSTER          kind or eks, passed on to demo-run.sh (A4); the chart sets it
  EKS_KUBECONFIG       eks only: the kubeconfig eks-up.sh writes (~/.kube/fyp-eks)
"""

import os
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

Target = Literal["incluster", "eks", "kind"]
TARGETS: tuple[Target, ...] = ("incluster", "eks", "kind")

# Fixed by plan 5.3: the script aborts if Inject fault is not pressed by then.
FAULT_TIMEOUT_S = 180


class SettingsError(ValueError):
    pass


@dataclass(frozen=True)
class Settings:
    target: Target
    key_file: Path
    loadgen_url: str
    pf_port: int
    repo_root: Path
    evidence_root: Path
    run_script: Path
    bind: str
    port: int
    cluster: str | None
    eks_kubeconfig: Path

    @property
    def laptop(self) -> bool:
        return self.target != "incluster"

    @property
    def scripts_dir(self) -> Path:
        return self.repo_root / "infra" / "scripts"

    @classmethod
    def from_env(cls, env: dict[str, str] | None = None) -> "Settings":
        e = dict(os.environ if env is None else env)
        target = e.get("DEMO_TARGET", "incluster") or "incluster"
        if target not in TARGETS:
            raise SettingsError(f"DEMO_TARGET must be one of {', '.join(TARGETS)}, got {target!r}")
        laptop = target != "incluster"
        home = Path(e.get("HOME", str(Path.home())))
        default_root = Path(__file__).resolve().parents[3] if laptop else Path("/opt/fyp")
        repo_root = Path(e.get("FYP_REPO_ROOT") or default_root)
        try:
            pf_port = int(e.get("DEMO_PF_PORT", "18080"))
            port = int(e.get("DEMO_PORT") or (8090 if laptop else 8080))
        except ValueError as exc:
            raise SettingsError(f"DEMO_PF_PORT and DEMO_PORT must be whole numbers: {exc}") from None
        cluster = e.get("FYP_CLUSTER") or None
        if cluster is not None and cluster not in ("kind", "eks"):
            raise SettingsError(f"FYP_CLUSTER must be kind or eks, got {cluster!r}")
        return cls(
            target=target,  # type: ignore[arg-type]
            key_file=Path(
                e.get("DEMO_KEY_FILE") or (home / ".fyp-demo-key" if laptop else "/var/run/demo-key/key")
            ),
            loadgen_url=(
                e.get("DEMO_LOADGEN_URL")
                or (f"http://127.0.0.1:{pf_port}" if laptop else "http://loadgen.experiment.svc.cluster.local:8080")
            ).rstrip("/"),
            pf_port=pf_port,
            repo_root=repo_root,
            evidence_root=Path(e.get("DEMO_EVIDENCE_ROOT") or repo_root / "docs" / "evidence"),
            run_script=Path(
                e.get("DEMO_RUN_SCRIPT") or repo_root / "infra" / "scripts" / "experiment" / "demo-run.sh"
            ),
            bind=e.get("DEMO_BIND") or ("127.0.0.1" if laptop else "0.0.0.0"),
            port=port,
            cluster=cluster,
            eks_kubeconfig=Path(e.get("EKS_KUBECONFIG") or home / ".kube" / "fyp-eks"),
        )

    def script_env(self, base: dict[str, str] | None = None) -> dict[str, str]:
        """Environment for demo-run.sh and the A3 scripts the API calls itself."""
        env = dict(os.environ if base is None else base)
        env["FYP_REPO_ROOT"] = str(self.repo_root)
        if self.cluster:
            env["FYP_CLUSTER"] = self.cluster
        if self.target == "incluster":
            env["FYP_TARGET"] = "incluster"
        elif self.target == "kind":
            env["FYP_TARGET"] = "kind"
        else:
            # eks-run.sh exports FYP_TARGET=eks itself after its own checks.
            env.pop("FYP_TARGET", None)
        return env

    def script_argv(self, script: str, *args: str) -> list[str]:
        """argv for a script under infra/scripts: through eks-run.sh on eks (plan 5.1)."""
        if self.target == "eks":
            return [str(self.scripts_dir / "eks-run.sh"), script, *args]
        return [str(self.scripts_dir / script), *args]

    def run_argv(self, arm: str, scenario: str, run_dir: Path) -> list[str]:
        """demo-run.sh's command line (plan 5.3). arm and scenario are checked by the caller."""
        args = ["--arm", arm, "--scenario", scenario, "--dir", str(run_dir), "--fault-timeout-s", str(FAULT_TIMEOUT_S)]
        if self.target == "eks":
            # eks-run.sh runs infra/scripts/<entry>; DEMO_RUN_SCRIPT is not used on eks.
            return [str(self.scripts_dir / "eks-run.sh"), "experiment/demo-run.sh", *args]
        return [str(self.run_script), *args]
