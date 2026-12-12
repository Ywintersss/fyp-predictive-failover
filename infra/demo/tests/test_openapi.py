"""A5's routes use the contract's models and match the contract's stub routes (contract-v0.6.0)."""

import pytest
from conftest import Harness
from fastapi.routing import APIRoute
from wallet_contract.app import app as contract_app
from wallet_contract.models.demo import DemoStatus
from wallet_contract.models.live import LiveFeed

DEMO_PATHS = [
    "/api/demo/status",
    "/api/demo/live",
    "/api/demo/auth",
    "/api/demo/runs",
    "/api/demo/runs/current/fault",
    "/api/demo/runs/current/decision",
    "/api/demo/runs/current/abort",
]


@pytest.fixture
def ours(tmp_path):
    return Harness(tmp_path).app


def test_paths_match_the_contract(ours):
    mine, theirs = ours.openapi(), contract_app.openapi()
    assert sorted(p for p in mine["paths"]) == sorted(DEMO_PATHS)  # /healthz is not in the schema
    for path in DEMO_PATHS:
        assert mine["paths"][path] == theirs["paths"][path], path


def test_components_match_the_contract(ours):
    mine, theirs = ours.openapi()["components"]["schemas"], contract_app.openapi()["components"]["schemas"]
    assert set(mine) <= set(theirs)
    for name in mine:
        assert mine[name] == theirs[name], name


def test_response_models_are_the_contracts_classes(ours):
    routes = {(r.path, next(iter(r.methods))): r for r in ours.routes if isinstance(r, APIRoute)}
    for path in ("/api/demo/status", "/api/demo/runs", "/api/demo/runs/current/fault",
                 "/api/demo/runs/current/decision", "/api/demo/runs/current/abort"):
        method = "GET" if path.endswith("status") else "POST"
        assert routes[(path, method)].response_model is DemoStatus
    assert routes[("/api/demo/live", "GET")].response_model is LiveFeed
    for path in ("/api/demo/runs", "/api/demo/runs/current/fault", "/api/demo/runs/current/decision",
                 "/api/demo/runs/current/abort"):
        assert routes[(path, "POST")].status_code == 202
