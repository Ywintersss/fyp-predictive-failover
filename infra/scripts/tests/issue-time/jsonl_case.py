"""Case 3 of tests/issue-time/run.sh: issue_time.py jsonl on a synthetic run
folder with known answers (brief P6 4.6 item 3). No cluster.

The run: loadgen's wall minus monotonic offset is OFF0 at the start; 50
sends a second from t_s 0 to 60 s; at t_s 30 s loadgen's wall clock steps
+250 ms (as WSL's do), so the near-stamp offset differs from the start anchor
after it. Control plane lines (the control plane shares the clock):
  t_s 10.0   near, equal to the anchor value
  t_s 40.0   near: 40.000 on t_s; the anchor says 40.250
  t_s 59.995 near (inside the last send)
  t_s 75.0   anchor (after the last send), flagged
  t_s -20.0  anchor (before the first send)
  no wall_ns t_s null, method none
Usage: python3 -I jsonl_case.py LIB_DIR WORK_DIR
"""
import json
import os
import subprocess
import sys
from datetime import datetime, timezone

lib, work = sys.argv[1], sys.argv[2]
NS = 1_000_000_000
OFF0 = 1_795_700_000 * NS          # wall minus monotonic at the start
M0 = 5_000 * NS                    # monotonic at schedule start
STEP_AT, STEP = 30 * NS, 250_000_000


def wall_of(rel_ns):               # the wall clock reading at t_s = rel_ns
    return OFF0 + M0 + rel_ns + (STEP if rel_ns >= STEP_AT else 0)


def iso(ns):
    d = datetime.fromtimestamp(ns // 1000 / 1e6, tz=timezone.utc)
    return d.strftime("%Y-%m-%dT%H:%M:%S.%fZ")


run = os.path.join(work, "run")
os.makedirs(run, exist_ok=True)
json.dump({"clocks": {"start": {"wall_ns": OFF0 + M0, "mono_ns": M0}, "schedule_start_mono_ns": M0}},
          open(os.path.join(run, "manifest.json"), "w"))
with open(os.path.join(run, "acks.jsonl"), "w") as fh:
    for i in range(0, 3001):
        rel = i * 20_000_000       # 50 a second for 60 s
        fh.write(json.dumps({"seq": i, "sent_mono_ns": M0 + rel, "sent_at": iso(wall_of(rel))}) + "\n")
cases = [(10.0, "near", 10.0), (40.0, "near", 40.0), (59.995, "near", 59.995),
         (75.0, "anchor", 75.25), (-20.0, "anchor", -20.0)]
src = os.path.join(work, "cp.jsonl")
with open(src, "w") as fh:
    for i, (t, _, _) in enumerate(cases):
        fh.write(json.dumps({"seq": i + 1, "decision": "none", "wall_ns": wall_of(int(t * NS))}) + "\n")
    fh.write(json.dumps({"seq": 99, "decision": "none", "wall_ns": None}) + "\n")
out = os.path.join(work, "cp-t_s.jsonl")
r = subprocess.run([sys.executable, "-I", os.path.join(lib, "issue_time.py"), "jsonl", run, src, out],
                   capture_output=True, text=True)
print(r.stdout.strip())
ok = r.returncode == 0
got = [json.loads(x) for x in open(out)] if ok else []
for (t, method, want), g in zip(cases, got):
    good = g["t_s_method"] == method and abs(g["t_s"] - want) < 0.0015
    ok &= good
    print(f"  wall at t_s {t:8.3f}: got {g['t_s']:9.4f} {g['t_s_method']:6s} (rows {g['t_s_rows']}), "
          f"want {want:8.3f} {method}: {'PASS' if good else 'FAIL'}")
if len(got) == len(cases) + 1:
    last = got[-1]
    good = last["t_s"] is None and last["t_s_method"] == "none" and last["seq"] == 99
    ok &= good
    print(f"  no wall_ns: t_s {last['t_s']}, method {last['t_s_method']}: {'PASS' if good else 'FAIL'}")
else:
    ok = False
    print(f"  lines out {len(got)}, want {len(cases) + 1}: FAIL")
ok &= "anchor 2 (FLAGGED" in r.stdout
ok &= all(set(g) >= {"seq", "decision", "wall_ns", "t_s", "t_s_method", "t_s_rows", "t_s_window"} for g in got)
print(f"jsonl mode: {'PASS' if ok else 'FAIL'}")
sys.exit(0 if ok else 1)
