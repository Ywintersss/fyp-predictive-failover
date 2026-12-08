"""infra/charts/demo-control, offline: `helm template` with each values file.

RBAC is compared rule by rule with the table below (plan Section 9 as built,
ruling P8); infra/scripts/rbac-check-demo.sh's ALLOW rows are checked against
the same table. Needs helm on PATH (skipped without it)."""

import re
import shutil
import subprocess
from pathlib import Path

import pytest
import yaml

from demo_control.main import POD_GRACE_S, SHUTDOWN_MARGIN_S, UVICORN_GRACEFUL_S
from demo_control.runner import SHUTDOWN_WAIT_S

REPO = Path(__file__).resolve().parents[3]
CHART = REPO / "infra/charts/demo-control"
RBAC_CHECK = REPO / "infra/scripts/rbac-check-demo.sh"
HELM = shutil.which("helm")
pytestmark = pytest.mark.skipif(HELM is None, reason="helm not on PATH")

# (scope, apiGroup, resource, verbs, resourceNames); scope is a namespace or "cluster".
RBAC = [
    ("data", "", "pods", ["get", "list"], []),
    ("data", "", "pods/proxy", ["get"], []),
    ("data", "", "pods/exec", ["get", "create"], ["patroni-0", "patroni-1", "patroni-2"]),
    ("data", "chaos-mesh.org", "networkchaos", ["get", "create", "delete"], []),
    ("experiment", "", "pods", ["get"], ["control-plane-0", "loadgen-0"]),
    ("experiment", "", "pods/exec", ["get", "create"], ["control-plane-0", "loadgen-0"]),
    ("chaos-mesh", "", "pods", ["get", "list"], []),
    ("chaos-mesh", "", "pods/exec", ["get", "create"], []),
    ("wallet", "batch", "cronjobs", ["get"], ["db-reset"]),
    ("wallet", "batch", "jobs", ["get", "list", "create", "delete"], []),
    ("wallet", "", "pods", ["get", "list"], []),
    ("wallet", "", "pods/log", ["get"], []),
    ("cluster", "chaos-mesh.org", "networkchaos", ["list"], []),
    ("cluster", "", "nodes", ["get"], []),
]
SA = {"kind": "ServiceAccount", "name": "demo-control", "namespace": "experiment"}


def render(values: str | None, ns: str = "experiment", *extra: str) -> subprocess.CompletedProcess[str]:
    argv = [HELM, "template", "demo-control", str(CHART), "-n", ns]
    if values:
        argv += ["-f", str(CHART / values)]
    return subprocess.run([*argv, *extra], capture_output=True, text=True, check=False)


def docs(values: str) -> list[dict]:
    r = render(values)
    assert r.returncode == 0, r.stderr
    return [d for d in yaml.safe_load_all(r.stdout) if d]


def by_kind(ds: list[dict], kind: str) -> list[dict]:
    return [d for d in ds if d["kind"] == kind]


def flatten(scope: str, rules: list[dict]) -> list[tuple]:
    out = []
    for r in rules:
        for g in r["apiGroups"]:
            for res in r["resources"]:
                out.append((scope, g, res, r["verbs"], r.get("resourceNames", [])))
    return out


@pytest.fixture(scope="module", params=["values-local.yaml", "values-eks.yaml"])
def rendered(request: pytest.FixtureRequest) -> tuple[str, list[dict]]:
    return request.param, docs(request.param)


def test_rbac_rule_by_rule(rendered: tuple[str, list[dict]]) -> None:
    _, ds = rendered
    got = []
    for role in by_kind(ds, "Role"):
        assert role["metadata"]["name"] == "demo-control"
        got += flatten(role["metadata"]["namespace"], role["rules"])
    (cr,) = by_kind(ds, "ClusterRole")
    got += flatten("cluster", cr["rules"])
    assert got == RBAC


def test_rbac_never_grants_secrets_watch_or_writes(rendered: tuple[str, list[dict]]) -> None:
    _, ds = rendered
    for d in by_kind(ds, "Role") + by_kind(ds, "ClusterRole"):
        for r in d["rules"]:
            assert "*" not in r["verbs"] + r["resources"] + r["apiGroups"]
            assert not {"secrets", "configmaps", "pods/portforward", "pods/attach"} & set(r["resources"])
            assert not {"watch", "patch", "update", "deletecollection", "impersonate", "escalate", "bind"} & set(
                r["verbs"]
            )
            if "pods" in r["resources"]:
                assert not {"create", "delete"} & set(r["verbs"])


def test_bindings_name_only_the_service_account(rendered: tuple[str, list[dict]]) -> None:
    _, ds = rendered
    rbs = by_kind(ds, "RoleBinding")
    assert sorted(rb["metadata"]["namespace"] for rb in rbs) == ["chaos-mesh", "data", "experiment", "wallet"]
    for rb in rbs:
        assert rb["roleRef"] == {"apiGroup": "rbac.authorization.k8s.io", "kind": "Role", "name": "demo-control"}
        assert rb["subjects"] == [SA]
    (crb,) = by_kind(ds, "ClusterRoleBinding")
    assert crb["roleRef"]["kind"] == "ClusterRole"
    assert crb["subjects"] == [SA]


def test_object_inventory(rendered: tuple[str, list[dict]]) -> None:
    _, ds = rendered
    kinds = sorted(d["kind"] for d in ds)
    assert kinds == sorted(
        ["ServiceAccount", "Service", "Deployment", "ClusterRole", "ClusterRoleBinding"] + ["Role", "RoleBinding"] * 4
    )
    (sa,) = by_kind(ds, "ServiceAccount")
    assert sa["metadata"]["name"] == "demo-control"
    assert sa["automountServiceAccountToken"] is False
    (svc,) = by_kind(ds, "Service")
    assert svc["metadata"]["name"] == "demo-control"
    assert svc["spec"]["type"] == "ClusterIP"
    assert svc["spec"]["ports"] == [{"name": "http", "port": 8080, "targetPort": "http"}]


def test_deployment(rendered: tuple[str, list[dict]]) -> None:
    values, ds = rendered
    (dep,) = by_kind(ds, "Deployment")
    spec = dep["spec"]
    assert spec["replicas"] == 1
    assert spec["strategy"] == {"type": "Recreate"}
    pod = spec["template"]["spec"]
    assert pod["serviceAccountName"] == "demo-control"
    assert pod["automountServiceAccountToken"] is True
    assert pod["enableServiceLinks"] is False
    assert pod["terminationGracePeriodSeconds"] == POD_GRACE_S == 280
    assert POD_GRACE_S == UVICORN_GRACEFUL_S + SHUTDOWN_WAIT_S + SHUTDOWN_MARGIN_S
    assert pod["securityContext"]["runAsNonRoot"] is True
    assert pod["securityContext"]["runAsUser"] == 10001
    (c,) = pod["containers"]
    assert re.fullmatch(r"public\.ecr\.aws/i6w7o2q3/fyp/demo-control@sha256:[0-9a-f]{64}", c["image"])
    env = {e["name"]: e["value"] for e in c["env"]}
    cluster = "kind" if values == "values-local.yaml" else "eks"
    assert env == {
        "DEMO_TARGET": "incluster",
        "FYP_TARGET": "incluster",
        "FYP_CLUSTER": cluster,
        "DEMO_KEY_FILE": "/var/run/demo-key/key",
    }
    assert c["ports"] == [{"name": "http", "containerPort": 8080}]
    assert c["readinessProbe"]["httpGet"]["path"] == "/healthz"
    assert c["livenessProbe"]["httpGet"]["path"] == "/healthz"
    sc = c["securityContext"]
    assert sc["readOnlyRootFilesystem"] is True
    assert sc["allowPrivilegeEscalation"] is False
    assert sc["capabilities"] == {"drop": ["ALL"]}
    mounts = {m["mountPath"]: m["name"] for m in c["volumeMounts"]}
    assert mounts == {
        "/opt/fyp/docs/evidence/demo": "evidence",
        "/home/demo": "home",
        "/tmp": "tmp",
        "/var/run/demo-key": "demo-key",
    }
    vols = {v["name"]: v for v in pod["volumes"]}
    for name in ("evidence", "home", "tmp"):
        assert vols[name]["emptyDir"] == {}
    secret = vols["demo-key"]["secret"]
    assert secret["secretName"] == "demo-key"
    assert secret["optional"] is True
    assert "items" not in secret


def test_placement(rendered: tuple[str, list[dict]]) -> None:
    values, ds = rendered
    (dep,) = by_kind(ds, "Deployment")
    pod = dep["spec"]["template"]["spec"]
    if values == "values-local.yaml":
        assert pod["nodeSelector"] == {"node-role.kubernetes.io/control-plane": ""}
        assert pod["tolerations"] == [
            {"key": "node-role.kubernetes.io/control-plane", "operator": "Exists", "effect": "NoSchedule"}
        ]
    else:
        assert pod["nodeSelector"] == {"fyp.io/role": "instruments"}
        assert pod["tolerations"] == [
            {"key": "fyp.io/role", "operator": "Equal", "value": "instruments", "effect": "NoSchedule"}
        ]


def test_values_files_hold_the_same_pinned_digest() -> None:
    """Pinned from CI (pin-image.sh writes values-local.yaml; values-eks.yaml is a copy)."""
    found = {}
    for values in ("values-local.yaml", "values-eks.yaml"):
        (d,) = re.findall(r"^    digest: (sha256:[0-9a-f]{64})$", (CHART / values).read_text(), re.M)
        assert d != "sha256:" + "0" * 64, f"{values} still holds the placeholder"
        found[values] = d
    assert found["values-local.yaml"] == found["values-eks.yaml"]


@pytest.mark.parametrize(
    ("values", "ns", "extra", "message"),
    [
        ("values-local.yaml", "default", [], "namespace 'experiment'"),
        (None, "experiment", ["--set", "cluster=kind"], "demoControl.image.digest must be sha256:"),
        ("values-local.yaml", "experiment", ["--set", "demoControl.image.digest=sha256:abc"], "64 hex"),
        ("values-local.yaml", "experiment", ["--set", "cluster=gke"], "cluster must be kind or eks"),
        (None, "experiment", ["--set", "demoControl.image.digest=sha256:" + "a" * 64], "cluster must be kind or eks"),
    ],
)
def test_guards(values: str | None, ns: str, extra: list[str], message: str) -> None:
    r = render(values, ns, *extra)
    assert r.returncode != 0
    assert message in r.stderr


def test_rbac_check_script_allow_rows_cover_the_table() -> None:
    """Every (scope, resource, verb, name) the table grants has a row in rbac-check-demo.sh's ALLOW list."""
    text = RBAC_CHECK.read_text()
    allow = text.split('ALLOW="', 1)[1].split('"', 1)[0]
    rows = set()
    for line in allow.splitlines():
        verb, res, ns, *sub = line.split()
        name = ""
        if "/" in res:
            res, name = res.split("/", 1)
        resource, _, group = res.partition(".")
        group = {"batch": "batch", "chaos-mesh.org": "chaos-mesh.org"}.get(group, group)
        if sub:
            resource = f"{resource}/{sub[0]}"
        scope = {"-": "cluster", "*": "cluster"}.get(ns, ns)
        rows.add((scope, group, resource, verb, name))
    for scope, group, resource, verbs, names in RBAC:
        for verb in verbs:
            if names:
                for n in names:
                    assert (scope, group, resource, verb, n) in rows, (scope, resource, verb, n)
            else:
                assert any(
                    r[:4] == (scope, group, resource, verb) for r in rows
                ), (scope, resource, verb)
