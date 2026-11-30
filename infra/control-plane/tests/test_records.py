import json
import os
from pathlib import Path

import pytest

from fyp_control_plane.records import FIELDS, Recorder, blank


def rec(decision="none", wall_ns=1_795_700_000_000_000_000):
    r = blank()
    r.update(decision=decision, wall_ns=wall_ns)
    return r


def test_idle_and_run_files(tmp_path):
    r = Recorder(str(tmp_path))
    r.write(rec())
    assert os.listdir(tmp_path / "evals") == ["idle-20261126.jsonl"]
    path = r.arm("r-20261127T000000Z-ab12")
    r.write(rec())
    r.write(rec("skip_stale"))
    assert r.lines == 2
    assert r.disarm() == path
    lines = [json.loads(x) for x in Path(path).read_text().splitlines()]
    assert [x["decision"] for x in lines] == ["none", "skip_stale"]
    assert all(list(x) == sorted(FIELDS) for x in lines)       # every key on every line
    r.write(rec())
    assert len((tmp_path / "evals" / "idle-20261126.jsonl").read_text().splitlines()) == 2


def test_refuses_bad_records(tmp_path):
    r = Recorder(str(tmp_path))
    bad = rec()
    del bad["gate"]
    with pytest.raises(ValueError):
        r.write(bad)
    with pytest.raises(ValueError):
        r.write(rec("maybe"))
    nan = rec()
    nan["score"] = float("nan")
    with pytest.raises(ValueError):
        r.write(nan)
