"""The laptop port-forward (fake kubectl and kind) and the settings per target."""

import asyncio
from pathlib import Path

import pytest
from conftest import HERE, make_settings

from demo_control.portforward import PortForward
from demo_control.settings import Settings, SettingsError

FAKE_BIN = HERE / "fake-bin"


async def no_sleep(_s: float) -> None:
    await asyncio.sleep(0)


def run_pf(pf: PortForward, until) -> None:
    async def go():
        task = asyncio.create_task(pf.run_forever())
        for _ in range(500):
            if until():
                break
            await asyncio.sleep(0.01)
        task.cancel()
        try:
            await task
        except asyncio.CancelledError:
            pass

    asyncio.run(go())


@pytest.fixture
def fake_path(monkeypatch, tmp_path):
    monkeypatch.setenv("PATH", f"{FAKE_BIN}:{__import__('os').environ['PATH']}")
    calls = tmp_path / "calls.txt"
    monkeypatch.setenv("FAKE_CALLS", str(calls))
    monkeypatch.delenv("KUBECONFIG", raising=False)
    monkeypatch.delenv("FAKE_SERVER", raising=False)
    return calls


def test_kind_restarts_after_exit(tmp_path, fake_path):
    s = make_settings(tmp_path, target="kind")
    pf = PortForward(s, sleep=no_sleep)
    run_pf(pf, lambda: pf.starts >= 3)
    calls = fake_path.read_text()
    assert pf.starts >= 3
    assert calls.count("kind get kubeconfig --name fyp") == 1  # one private file, reused
    pf_lines = [ln for ln in calls.splitlines() if "port-forward" in ln]
    assert pf_lines[0].startswith("kubectl -n experiment port-forward --address 127.0.0.1 svc/loadgen 18080:8080")
    assert "demo-control-kind-" in pf_lines[0]
    assert not Path(pf_lines[0].split("KUBECONFIG=")[1]).exists()  # the private file is removed on stop


def test_kind_refuses_an_eks_server(tmp_path, fake_path, monkeypatch):
    monkeypatch.setenv("FAKE_SERVER", "https://ABC.gr7.us-east-1.eks.amazonaws.com")
    pf = PortForward(make_settings(tmp_path, target="kind"), sleep=no_sleep)
    run_pf(pf, lambda: pf.refusals >= 2)
    assert pf.starts == 0 and "port-forward" not in fake_path.read_text()


def test_eks_needs_its_kubeconfig_and_an_eks_server(tmp_path, fake_path, monkeypatch):
    s = make_settings(tmp_path, target="eks")
    pf = PortForward(s, sleep=no_sleep)
    run_pf(pf, lambda: pf.refusals >= 2)
    assert pf.starts == 0  # no ~/.kube/fyp-eks
    s.eks_kubeconfig.parent.mkdir(parents=True)
    s.eks_kubeconfig.write_text("apiVersion: v1\n")
    pf = PortForward(s, sleep=no_sleep)
    run_pf(pf, lambda: pf.refusals >= 2)
    assert pf.starts == 0  # the fake's server is kind's
    monkeypatch.setenv("FAKE_SERVER", "https://ABC.gr7.us-east-1.eks.amazonaws.com")
    pf = PortForward(s, sleep=no_sleep)
    run_pf(pf, lambda: pf.starts >= 2)
    assert f"port-forward --address 127.0.0.1 svc/loadgen 18080:8080 KUBECONFIG={s.eks_kubeconfig}" \
        in fake_path.read_text()
    assert "kind get" not in fake_path.read_text()


def test_settings_defaults(tmp_path):
    s = Settings.from_env({"HOME": str(tmp_path)})
    assert s.target == "incluster" and s.bind == "0.0.0.0" and s.port == 8080
    assert s.key_file == Path("/var/run/demo-key/key")
    assert s.loadgen_url == "http://loadgen.experiment.svc.cluster.local:8080"
    assert s.repo_root == Path("/opt/fyp") and s.evidence_root == Path("/opt/fyp/docs/evidence")
    assert s.run_script == Path("/opt/fyp/infra/scripts/experiment/demo-run.sh")
    env = s.script_env({"PATH": "/bin"})
    assert env["FYP_TARGET"] == "incluster" and env["FYP_REPO_ROOT"] == "/opt/fyp" and "FYP_CLUSTER" not in env

    k = Settings.from_env({"HOME": str(tmp_path), "DEMO_TARGET": "kind", "FYP_CLUSTER": "kind"})
    assert k.bind == "127.0.0.1" and k.port == 8090 and k.key_file == tmp_path / ".fyp-demo-key"
    assert k.loadgen_url == "http://127.0.0.1:18080"
    assert (k.repo_root / "infra" / "demo" / "pyproject.toml").is_file()  # the checkout this runs from
    assert k.script_env({})["FYP_TARGET"] == "kind" and k.script_env({})["FYP_CLUSTER"] == "kind"

    e = Settings.from_env({"HOME": str(tmp_path), "DEMO_TARGET": "eks", "FYP_TARGET": "kind"})
    assert "FYP_TARGET" not in e.script_env({"FYP_TARGET": "kind"})  # eks-run.sh sets it
    assert e.eks_kubeconfig == tmp_path / ".kube" / "fyp-eks"
    argv = e.run_argv("reactive", "slow-recovers", Path("/x/docs/evidence/demo/d"))
    assert argv[0].endswith("infra/scripts/eks-run.sh") and argv[1] == "experiment/demo-run.sh"
    assert argv[2:] == ["--arm", "reactive", "--scenario", "slow-recovers", "--dir", "/x/docs/evidence/demo/d",
                        "--fault-timeout-s", "180"]
    assert e.script_argv("cp-ctl.sh", "status")[1:] == ["cp-ctl.sh", "status"]


@pytest.mark.parametrize("env", [{"DEMO_TARGET": "aws"}, {"FYP_CLUSTER": "prod"}, {"DEMO_PORT": "x"}])
def test_settings_refusals(tmp_path, env):
    with pytest.raises(SettingsError):
        Settings.from_env({"HOME": str(tmp_path), **env})
