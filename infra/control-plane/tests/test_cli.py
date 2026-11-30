import json
import os
import subprocess
import sys

from fyp_control_plane.cli import parser, self_check
from fyp_control_plane.settings import Settings, SettingsError


def test_self_check():
    ok, report = self_check()
    assert ok, report
    assert report["uvloop_importable"] is False and report["starlette"] == "1.7.0"


def test_parser():
    a = parser().parse_args(["ctl", "config", "act", "0.4"])
    assert (a.what, a.args) == ("config", ["act", "0.4"])


def test_ctl_without_a_server_fails_cleanly():
    env = dict(os.environ)
    r = subprocess.run([sys.executable, "-m", "fyp_control_plane.cli", "ctl", "config", "act", "x"],
                       check=False, capture_output=True, text=True, env=env)
    assert r.returncode == 2 and "threshold must be a number" in r.stderr


def test_settings_from_env(tmp_path):
    p = tmp_path / "params.json"
    p.write_text(json.dumps({"params_id": "kind-placeholder-0", "window_s": 30,
                             "repl_lag": {"b": 0.01, "c": 0.2, "w": 0.5}, "write_mean": {"b": 0.05, "c": 0.25, "w": 0.5}}))
    s = Settings.from_env({"CP_PARAMS_FILE": str(p), "CP_STARTUP_THRESHOLD": "1.0"})
    assert s.params.params_id == "kind-placeholder-0" and s.startup_mode == "log"
    assert s.member_url("patroni-1") == "http://patroni-1.patroni.data.svc.cluster.local:8008"
    for bad in ({"CP_STARTUP_MODE": "recommend"}, {"CP_STARTUP_THRESHOLD": "2"}, {"CP_PATRONI_MEMBERS": " "}):
        try:
            Settings.from_env({"CP_PARAMS_FILE": str(p), **bad})
        except SettingsError:
            continue
        raise AssertionError(bad)
