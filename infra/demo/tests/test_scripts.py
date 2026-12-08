"""infra/scripts/rbac-check-demo.sh, demo-control-local.sh and demo-fetch.sh
against fakes only (item 14): kubectl, kind, aws, helm, uv, cloudflared and the
API are tests/script-fakes/. Each case runs a scratch copy of the scripts (so
REPO_ROOT, docs/evidence and infra/demo are scratch folders), with HOME a
scratch folder and PATH the fakes plus /usr/bin:/bin (the real kubectl, helm,
kind and aws are in /usr/local/bin, so they are out of reach)."""

import os
import shutil
import signal
import subprocess
import time
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[3]
FAKES = Path(__file__).resolve().parent / "script-fakes"
SA = "system:serviceaccount:experiment:demo-control"
TOKEN = "eyJhIjoiRkFLRUxBUFRPUFRPS0VOMDAwMDAwMDAwMDAwMDAwMDAwMDAwMCIsInQiOiJ0ZXN0In0="
KEY = "abcd-ef23-ghjk"
RUN1, RUN2 = "20261208T020000Z-1a2b", "20261208T030000Z-3c4d"


class Case:
    def __init__(self, tmp: Path) -> None:
        self.root = tmp / "repo"
        scripts = self.root / "infra/scripts"
        (scripts / "lib").mkdir(parents=True)
        for s in ("rbac-check-demo.sh", "demo-control-local.sh", "demo-fetch.sh"):
            shutil.copy2(REPO / "infra/scripts" / s, scripts / s)
        shutil.copy2(REPO / "infra/scripts/lib/aws-lab.sh", scripts / "lib/aws-lab.sh")
        (self.root / "infra/terraform/env").mkdir(parents=True)
        shutil.copy2(REPO / "infra/terraform/env/lab.tfvars.json", self.root / "infra/terraform/env/")
        (self.root / "infra/demo").mkdir(parents=True)
        self.fake = tmp / "fake"
        (self.fake / "poddir").mkdir(parents=True)
        (self.fake / "calls.log").touch()
        (self.fake / "events.log").touch()
        self.home = tmp / "home"
        (self.home / ".kube").mkdir(parents=True)
        (self.home / ".kube/fyp-eks").write_text("apiVersion: v1\nkind: Config\n# fake eks kubeconfig\n")
        for name, content in ((".fyp-demo-key", KEY), (".fyp-laptop-tunnel-token", TOKEN)):
            (self.home / name).write_text(content + "\n")
            (self.home / name).chmod(0o600)
        account = subprocess.run(
            ["jq", "-r", ".lab_account_id", str(REPO / "infra/terraform/env/lab.tfvars.json")],
            capture_output=True, text=True, check=True,
        ).stdout.strip()
        self.env = {
            "PATH": f"{FAKES}:/usr/bin:/bin",
            "HOME": str(self.home),
            "FAKE_DIR": str(self.fake),
            "FAKE_ACCOUNT": account,
            "FAKE_EXPECT_TOKEN": TOKEN,
            "LANG": "C.UTF-8",
        }

    def script(self, name: str) -> str:
        return str(self.root / "infra/scripts" / name)

    def run(self, name: str, *args: str, timeout: float = 60, **env: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [self.script(name), *args], env={**self.env, **env}, capture_output=True, text=True,
            timeout=timeout, check=False,
        )

    def calls(self) -> str:
        return (self.fake / "calls.log").read_text()

    def events(self) -> str:
        return (self.fake / "events.log").read_text()

    def write(self, name: str, text: str) -> None:
        (self.fake / name).write_text(text)


@pytest.fixture
def case(tmp_path: Path) -> Case:
    return Case(tmp_path)


def secret_clean(c: Case, *outs: str) -> bool:
    blob = "".join(outs) + c.calls() + c.events()
    return TOKEN not in blob and KEY not in blob


# ------------------------------------------------------------------ rbac-check-demo.sh


def rows(block: str) -> list[str]:
    text = (REPO / "infra/scripts/rbac-check-demo.sh").read_text()
    body = text.split(f'{block}="', 1)[1].split('"', 1)[0]
    return [" ".join(ln.split()) for ln in body.splitlines() if ln.strip()]


def test_rbac_check_must_refuse_list_covers_the_brief() -> None:
    refuse = rows("REFUSE")
    for ns in ("data", "wallet", "experiment", "chaos-mesh", "ingress", "monitoring", "kube-system", "default"):
        assert f"get secrets {ns}" in refuse
    assert "list secrets *" in refuse
    assert {"delete pods data", "delete pods experiment", "delete pods wallet", "delete pods chaos-mesh"} <= set(refuse)
    assert {"create pods/etcd-0 data exec", "create pods/demo-control-any experiment exec"} <= set(refuse)
    assert not set(refuse) & set(rows("ALLOW"))


@pytest.mark.parametrize("target", ["kind", "eks"])
def test_rbac_check_passes_when_the_cluster_matches(case: Case, target: str) -> None:
    case.write("can-i.yes", "\n".join(rows("ALLOW")) + "\n")
    r = case.run("rbac-check-demo.sh", target)
    n = len(rows("ALLOW")) + len(rows("REFUSE"))
    assert r.returncode == 0, r.stdout + r.stderr
    assert r.stdout.strip().endswith(f"RBAC-CHECK: PASS ({n} rows)")
    assert r.stdout.count("ALLOW: PASS") == len(rows("ALLOW"))
    assert r.stdout.count("REFUSE: PASS") == len(rows("REFUSE"))
    kubectl = [ln for ln in case.calls().splitlines() if ln.startswith("kubectl ") and " config " not in ln]
    assert len(kubectl) == n
    assert all(" auth can-i " in ln and f"--as={SA}" in ln and ln.startswith(f"kubectl {target} ") for ln in kubectl)
    if target == "eks":
        assert "aws sts get-caller-identity" in case.calls()
    else:
        assert "aws " not in case.calls()


def test_rbac_check_fails_on_a_missing_grant(case: Case) -> None:
    allow = rows("ALLOW")
    case.write("can-i.yes", "\n".join(a for a in allow if a != "create pods/patroni-1 data exec") + "\n")
    r = case.run("rbac-check-demo.sh", "kind")
    assert r.returncode == 1
    assert "ALLOW: FAIL create pods/patroni-1 (exec) in data (answer no)" in r.stdout
    assert "RBAC-CHECK: FAIL (1 of" in r.stdout


def test_rbac_check_fails_on_an_extra_grant(case: Case) -> None:
    case.write("can-i.yes", "\n".join([*rows("ALLOW"), "get secrets wallet", "delete pods data"]) + "\n")
    r = case.run("rbac-check-demo.sh", "kind")
    assert r.returncode == 1
    assert "REFUSE: FAIL get secrets in wallet (answer yes)" in r.stdout
    assert "REFUSE: FAIL delete pods in data (answer yes)" in r.stdout
    assert "RBAC-CHECK: FAIL (2 of" in r.stdout


def test_rbac_check_counts_an_error_as_a_failure(case: Case) -> None:
    case.write("can-i.yes", "\n".join(rows("ALLOW")) + "\n")
    case.write("can-i.err", "get networkchaos.chaos-mesh.org data\n")
    r = case.run("rbac-check-demo.sh", "kind")
    assert r.returncode == 1
    assert "ERROR get networkchaos.chaos-mesh.org in data: kubectl exit 1" in r.stdout


@pytest.mark.parametrize("args", [[], ["gke"], ["kind", "eks"]])
def test_rbac_check_usage(case: Case, args: list[str]) -> None:
    r = case.run("rbac-check-demo.sh", *args)
    assert r.returncode == 2
    assert "usage:" in r.stderr
    assert case.calls() == ""


# ------------------------------------------------------------------ demo-control-local.sh


def started(c: Case) -> bool:
    return "api start" in c.events() or "cloudflared argv" in c.events()


@pytest.mark.parametrize(
    ("deploy", "message"),
    [
        ("1 1", "has 1 replica(s); two APIs must never drive one cluster. Scale it to 0 first: "
                "kubectl -n experiment scale deployment/demo-control --replicas=0"),
        ("0 1", "is scaled to 0 but still has 1 pod(s)"),
    ],
)
def test_local_refuses_while_the_in_cluster_api_runs(case: Case, deploy: str, message: str) -> None:
    case.write("deploy", deploy)
    r = case.run("demo-control-local.sh", "kind")
    assert r.returncode == 1
    assert message in r.stderr
    assert r.stderr.count("ERROR: ") == 1
    assert not started(case)
    assert "uv " not in case.calls()
    assert secret_clean(case, r.stdout, r.stderr)


def test_local_refuses_when_the_deployment_cannot_be_read(case: Case) -> None:
    case.write("deploy.fail", "")
    r = case.run("demo-control-local.sh", "kind")
    assert r.returncode == 1
    assert "could not read deploy/demo-control on kind" in r.stderr
    assert not started(case)


@pytest.mark.parametrize(
    ("name", "action", "message"),
    [
        (".fyp-demo-key", "rm", "demo key file"),
        (".fyp-laptop-tunnel-token", "rm", "laptop tunnel token file"),
        (".fyp-demo-key", "empty", "is empty"),
        (".fyp-laptop-tunnel-token", "chmod", "has mode 644"),
        (".fyp-demo-key", "shape", "not in the demo-key.sh format"),
        (".fyp-laptop-tunnel-token", "shape", "does not look like a tunnel token"),
    ],
)
def test_local_refuses_without_the_secret_files(case: Case, name: str, action: str, message: str) -> None:
    p = case.home / name
    if action == "rm":
        p.unlink()
    elif action == "empty":
        p.write_text("")
    elif action == "chmod":
        p.chmod(0o644)
    else:
        p.write_text("not the right shape\n")
    r = case.run("demo-control-local.sh", "kind")
    assert r.returncode == 1
    assert message in r.stderr
    assert case.calls() == ""
    assert not started(case)
    assert secret_clean(case, r.stdout, r.stderr)


def test_local_refuses_without_cloudflared(case: Case, tmp_path: Path) -> None:
    nocf = tmp_path / "nocf"
    nocf.mkdir()
    for f in FAKES.iterdir():
        if f.name != "cloudflared":
            (nocf / f.name).symlink_to(f)
    r = case.run("demo-control-local.sh", "kind", PATH=f"{nocf}:/usr/bin:/bin")
    assert r.returncode == 1
    assert "cloudflared not found on PATH" in r.stderr
    assert case.calls() == ""


def wait_for(cond, limit: float = 20.0) -> None:  # noqa: ANN001
    t = time.monotonic()
    while time.monotonic() - t < limit:
        if cond():
            return
        time.sleep(0.05)
    raise AssertionError("timed out")


def launch(c: Case, target: str, **env: str) -> subprocess.Popen[str]:
    return subprocess.Popen(
        [c.script("demo-control-local.sh"), target], env={**c.env, **env},
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )


def event_time(c: Case, prefix: str) -> float:
    (line,) = [ln for ln in c.events().splitlines() if ln.startswith(prefix)]
    return float(line.rsplit(" ", 1)[1])


@pytest.mark.parametrize("target", ["kind", "eks"])
def test_local_runs_both_and_stops_the_api_first(case: Case, target: str) -> None:
    case.write("deploy", "0 0")
    p = launch(case, target, FAKE_API_TERM_S="1.5")
    try:
        wait_for(lambda: (case.fake / "api.pid").exists() and (case.fake / "cf.pid").exists())
        time.sleep(0.3)
        p.send_signal(signal.SIGTERM)
        out, _ = p.communicate(timeout=30)
    finally:
        if p.poll() is None:
            p.kill()
    assert p.returncode == 0, out
    ev = case.events()
    assert f"api start target={target} cluster={target} bind=127.0.0.1:8090 token= pgid_is_pid=yes" in ev
    assert "cloudflared argv: tunnel --no-autoupdate run" in ev
    assert "cloudflared token=match" in ev
    # Stop order (ruling P6): the API has stopped before cloudflared is sent SIGTERM.
    assert event_time(case, "api stopped") <= event_time(case, "cloudflared term")
    assert "API stopped" in out and "cloudflared stopped" in out
    assert "uv sync --frozen -q (in demo)" in case.calls()
    assert secret_clean(case, out)
    logs = list((case.root / "docs/evidence/demo-local").glob("*-cloudflared.log"))
    assert len(logs) == 1
    if target == "eks":
        assert "aws sts get-caller-identity" in case.calls()
    else:
        assert "aws " not in case.calls()


def test_local_never_sigkills_an_api_that_outlives_the_wait(case: Case) -> None:
    case.write("deploy", "0 0")
    p = launch(case, "kind", FAKE_API_TERM_S="6", DEMO_LOCAL_API_WAIT_S="1")
    try:
        wait_for(lambda: (case.fake / "api.pid").exists() and (case.fake / "cf.pid").exists())
        time.sleep(0.3)
        p.send_signal(signal.SIGTERM)
        # The API holds the output pipe open, so wait for the launcher, not for EOF.
        assert p.wait(timeout=30) == 0
        api = int((case.fake / "api.pid").read_text())
        os.kill(api, 0)  # still alive after the launcher ended: it was never killed
        assert "api stopped" not in case.events()
        out, _ = p.communicate(timeout=30)
        assert "is still running after 1 s; left alone (never SIGKILL)" in out
        assert "cloudflared stopped" in out
    finally:
        if p.poll() is None:
            p.kill()
        wait_for(lambda: "api stopped" in case.events(), 15)


def test_local_stops_the_api_when_cloudflared_ends(case: Case) -> None:
    case.write("deploy", "0 0")
    p = launch(case, "kind", FAKE_CF_EXIT_AFTER_S="0.5")
    try:
        out, _ = p.communicate(timeout=30)
    finally:
        if p.poll() is None:
            p.kill()
    assert p.returncode == 1
    assert "ERROR: the cloudflared ended by itself" in out
    assert "api stopped" in case.events()


def test_local_stops_cloudflared_when_the_api_ends(case: Case) -> None:
    case.write("deploy", "")
    p = launch(case, "kind", FAKE_API_EXIT_AFTER_S="0.5")
    try:
        out, _ = p.communicate(timeout=30)
    finally:
        if p.poll() is None:
            p.kill()
    assert p.returncode == 1
    assert "deploy/demo-control: not installed" in out
    assert "ERROR: the API ended by itself" in out
    assert "cloudflared term" in case.events()


@pytest.mark.parametrize("args", [[], ["local"], ["kind", "eks"]])
def test_local_usage(case: Case, args: list[str]) -> None:
    r = case.run("demo-control-local.sh", *args)
    assert r.returncode == 2
    assert case.calls() == ""


# ------------------------------------------------------------------ demo-fetch.sh


def pod_run(c: Case, name: str, files: int = 2) -> None:
    d = c.fake / "poddir" / name
    d.mkdir()
    for i in range(files):
        (d / f"f{i}.json").write_text(f"{name} {i}\n")


def test_fetch_copies_every_run_folder(case: Case) -> None:
    case.write("pods", "demo-control-7d9-abcde\n")
    pod_run(case, RUN1)
    pod_run(case, RUN2, 3)
    (case.fake / "poddir" / "lost+found").mkdir()
    r = case.run("demo-fetch.sh", "kind")
    assert r.returncode == 0, r.stdout + r.stderr
    dest = case.root / "docs/evidence/demo"
    assert sorted(p.name for p in dest.iterdir()) == [RUN1, RUN2]
    assert (dest / RUN2 / "f2.json").read_text() == f"{RUN2} 2\n"
    assert "left alone (not a run folder name): lost+found" in r.stdout
    assert "DEMO-FETCH: 2 run folder(s) copied" in r.stdout
    assert " exec demo-control-7d9-abcde -c demo-control -- tar " in case.calls()


def test_fetch_refuses_to_overwrite_and_copies_nothing(case: Case) -> None:
    case.write("pods", "demo-control-7d9-abcde\n")
    pod_run(case, RUN1)
    pod_run(case, RUN2)
    dest = case.root / "docs/evidence/demo" / RUN1
    dest.mkdir(parents=True)
    (dest / "mine.txt").write_text("keep\n")
    r = case.run("demo-fetch.sh", "kind")
    assert r.returncode == 1
    assert f"already present under docs/evidence/demo: {RUN1}; never overwritten" in r.stderr
    assert sorted(p.name for p in dest.parent.iterdir()) == [RUN1]
    assert sorted(p.name for p in dest.iterdir()) == ["mine.txt"]
    assert " -- tar " not in case.calls()


def test_fetch_skip_existing_copies_the_rest(case: Case) -> None:
    case.write("pods", "demo-control-7d9-abcde\n")
    pod_run(case, RUN1)
    pod_run(case, RUN2)
    dest = case.root / "docs/evidence/demo" / RUN1
    dest.mkdir(parents=True)
    r = case.run("demo-fetch.sh", "kind", "--skip-existing")
    assert r.returncode == 0, r.stderr
    assert list(dest.iterdir()) == []
    assert (dest.parent / RUN2 / "f0.json").exists()
    assert f"skipped (already present, --skip-existing): {RUN1}" in r.stdout


def test_fetch_one_named_folder(case: Case) -> None:
    case.write("pods", "demo-control-7d9-abcde\n")
    pod_run(case, RUN1)
    pod_run(case, RUN2)
    r = case.run("demo-fetch.sh", "eks", RUN2)
    assert r.returncode == 0, r.stderr
    assert [p.name for p in (case.root / "docs/evidence/demo").iterdir()] == [RUN2]
    assert "aws sts get-caller-identity" in case.calls()
    r = case.run("demo-fetch.sh", "kind", "20261208T040000Z-ffff")
    assert r.returncode == 1
    assert "is not in the pod" in r.stderr


@pytest.mark.parametrize(("pods", "n"), [("", 0), ("a\nb\n", 2)])
def test_fetch_wants_exactly_one_pod(case: Case, pods: str, n: int) -> None:
    case.write("pods", pods)
    r = case.run("demo-fetch.sh", "kind")
    assert r.returncode == 1
    assert f"found {n}; nothing copied" in r.stderr


def test_fetch_nothing_to_copy(case: Case) -> None:
    case.write("pods", "demo-control-7d9-abcde\n")
    r = case.run("demo-fetch.sh", "kind")
    assert r.returncode == 0
    assert "DEMO-FETCH: nothing to copy" in r.stdout


@pytest.mark.parametrize("args", [[], ["kind", "../x"], ["kind", "--force"], ["kind", "eks"]])
def test_fetch_usage(case: Case, args: list[str]) -> None:
    r = case.run("demo-fetch.sh", *args)
    assert r.returncode == 2
    assert case.calls() == ""
