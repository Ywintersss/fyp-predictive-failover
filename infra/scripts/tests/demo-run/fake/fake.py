"""A scripted cluster for tests/demo-run/run.sh (package A4). No real cluster.

    python3 -I fake.py <tool> <args...>

<tool> is kubectl, or one of the six leaf scripts (cp-ctl.sh, netchaos.sh,
freeze-kill.sh, switchover.sh, pre-run-gate.sh, db-reset.sh). The state is
FAKE_STATE/state.json; the time is the virtual clock FAKE_STATE/clock (ns),
which the fake `sleep` advances and the fake `date +%s%N` prints. Every call
is logged to FAKE_STATE/calls.log as "<seconds since start> <tool> <args>".

The world: three members patroni-0..2 on nodes node-0..2; the leader starts as
FAKE_LEADER0. netchaos.sh apply puts netem on the leader; the watcher sees it
FAKE_NETEM_LAG_S (6) s later. FAKE_PROMO_S: a promotion of another member that
many seconds after the netem-seen stamp (none when unset). A watch-freeze
issuer freezes the target 45 s after netem-seen and kills it <kill-delay> s
later; the member streams again 15 s after the kill. The control plane writes
one evaluation every 5 s (all skip_stale with FAKE_STALE=1); FAKE_ACT_S puts
an act line that many seconds after netem-seen in an act-mode fetch.

Failures and holds (FAKE_FAIL, FAKE_BLOCK, comma lists): fail fk-check,
pre-run-gate, loadgen-start, apply, issuer; block pre-run-gate or
config-view (kubectl config view, before preparing) (touch
FAKE_STATE/held, then sleep for real until killed). FAKE_BLOCK_CLUSTER_S: the
first /cluster read at or after netem-seen + that many seconds blocks the same
way. FAKE_FOREIGN_NC: more NetworkChaos objects ("ns/name,...") that check
lists once an apply was called; delete removes those in data.
FAKE_SUMMARY=cancel: loadgen summary gives 0 failed transfers with a run-end
cancellation as first_failed_at and no MTTR; =negative (with a promotion): 3
failed, the first after the first ack, MTTR -3.29 (A2's report 3 item 3).
"""

import fcntl
import json
import os
import sys
import time
from datetime import datetime, timezone

S = os.environ["FAKE_STATE"]
NS = 1_000_000_000
MEMBERS = ["patroni-0", "patroni-1", "patroni-2"]
LIB = os.environ["FAKE_SCEN_LIB"]
sys.path.insert(0, LIB)
sys.dont_write_bytecode = True
import scenario  # noqa: E402  (experiment/lib/scenario.py: the same params hash as the gate)


def env(k, d=""):
    return os.environ.get(k, d)


def flags(k):
    return [x for x in env(k).split(",") if x]


def now():
    with open(f"{S}/clock") as fh:
        return int(fh.read().strip())


def iso(ns, digits=6):
    d = datetime.fromtimestamp(ns // NS, tz=timezone.utc)
    frac = f"{ns % NS:09d}"[:digits]
    return d.strftime("%Y-%m-%dT%H:%M:%S.") + frac


class State:
    def __enter__(self):
        self.lock = open(f"{S}/state.lock", "a")
        fcntl.flock(self.lock, fcntl.LOCK_EX)
        try:
            self.d = json.load(open(f"{S}/state.json"))
        except FileNotFoundError:
            t = now()
            lead = env("FAKE_LEADER0", "patroni-0")
            self.d = {"t0": t, "leaders": [[t - 1000 * NS, lead]], "history": [[t - 1000 * NS, lead]],
                      "cp": {"mode": "log", "threshold": 1.0, "run_id": None, "arm_ns": None, "disarm_ns": None},
                      "load": None, "nc": None, "issuer": None, "blocked": []}
        return self.d

    def __exit__(self, *a):
        json.dump(self.d, open(f"{S}/state.json.tmp", "w"))
        os.replace(f"{S}/state.json.tmp", f"{S}/state.json")
        fcntl.flock(self.lock, fcntl.LOCK_UN)


def log(d, tool, args):
    with open(f"{S}/calls.log", "a") as fh:
        fh.write(f"{(now() - d['t0']) / NS:.1f} {tool} {' '.join(args)}\n")


def netem_ns(d):
    nc = d["nc"]
    return None if not nc else nc["apply_ns"] + int(float(env("FAKE_NETEM_LAG_S", "6")) * NS)


def promo(d):
    n = netem_ns(d)
    if n is None or not env("FAKE_PROMO_S"):
        return None
    return n + int(float(env("FAKE_PROMO_S")) * NS)


def freeze_times(d):
    i, n = d["issuer"], netem_ns(d)
    if not i or i["kind"] != "watch-freeze" or n is None or n > i["start_ns"] + i["timeout"] * NS:
        return None
    f = n + i["delay"] * NS
    return f, f + i["kdelay"] * NS


def leader_at(d, t):
    lead = None
    events = list(d["leaders"])
    p = promo(d)
    if p is not None:
        at_inj = leader_at_plain(d, netem_ns(d))
        events.append([p, next(m for m in MEMBERS if m != at_inj)])
    for when, who in sorted(events):
        if when <= t:
            lead = who
    return lead


def leader_at_plain(d, t):
    lead = None
    for when, who in sorted(d["leaders"]):
        if when <= t:
            lead = who
    return lead


def history_rows(d):
    rows = [[w, who] for w, who in d["history"]]
    p = promo(d)
    if p is not None and p <= now():
        rows.append([p, leader_at(d, p)])
    out = []
    for tl, (w, who) in enumerate(sorted(rows), 1):
        out.append({"TL": tl, "LSN": 1000 * tl, "Reason": "test",
                    "Timestamp": iso(w) + "+00:00", "New Leader": who})
    return out


def down(d, m, t):
    ft = freeze_times(d)
    return bool(ft and m == d["issuer"]["pod"] and ft[0] <= t < ft[1] + 15 * NS)


def cluster(d, t):
    lead = leader_at(d, t)
    ms = []
    for m in MEMBERS:
        if m == lead:
            ms.append({"name": m, "role": "leader", "state": "running", "timeline": 1})
        else:
            ms.append({"name": m, "role": "replica", "state": "stopped" if down(d, m, t) else "streaming",
                       "timeline": 1, "lag": 0})
    return {"members": ms, "scheduled_switchover": None}


def hold(d, what):
    """Block once: touch held, then sleep for real until the test kills the group."""
    if what in d["blocked"]:
        return False
    d["blocked"].append(what)
    return True


def block_now():
    open(f"{S}/held", "w").close()
    time.sleep(300)


def kubectl(d, a):
    t = now()
    s = " ".join(a)
    if a[:2] == ["config", "view"]:
        if "config-view" in flags("FAKE_BLOCK") and hold(d, "config-view"):
            return "block"
        print(env("FAKE_SERVER", "https://127.0.0.1:37191"))
        return 0
    if "get" in a and "--raw" in a:
        path = a[a.index("--raw") + 1]
        pod = path.split("/pods/")[1].split(":")[0]
        if path.endswith("/proxy/config"):
            print(json.dumps({"ttl": 20}))
            return 0
        if path.endswith("/proxy/cluster"):
            n = netem_ns(d)
            if env("FAKE_BLOCK_CLUSTER_S") and n is not None and t >= n + int(float(env("FAKE_BLOCK_CLUSTER_S")) * NS) \
                    and hold(d, "cluster"):
                return "block"
            if down(d, pod, t) and leader_at(d, t) == pod:
                return 1
            print(json.dumps(cluster(d, t)))
            return 0
    if a[:3] == ["-n", "data", "get"] and a[3] == "pod":
        m = a[4]
        if "{.spec.nodeName}" in s:
            print(f"node-{m[-1]}", end="")
        elif "Ready" in s:
            print("False" if down(d, m, t) else "True", end="")
        return 0
    if a[:2] == ["get", "node"]:
        zones = dict(z.split("=") for z in flags("FAKE_ZONES"))
        print(zones.get(f"patroni-{a[2][-1]}", ""), end="")
        return 0
    if a[:3] == ["-n", "data", "exec"] and "patronictl history -f json" in s:
        if "date +%s%N" in s:
            print(t)
        print(json.dumps(history_rows(d)))
        return 0
    if a[:4] == ["-n", "experiment", "exec", "loadgen-0"] and a[4] == "--":
        cmd = a[6]
        load = d["load"]
        if cmd == "start":
            if "loadgen-start" in flags("FAKE_FAIL"):
                print("start refused (409): busy", file=sys.stderr)
                return 1
            rid = "r-" + datetime.fromtimestamp(t // NS, tz=timezone.utc).strftime("%Y%m%dT%H%M%SZ") + "-a4c0"
            d["load"] = {"run_id": rid, "start_ns": t, "stop_ns": None, "args": a[7:]}
            print(rid)
            return 0
        # A stopped run drains for 5 s before it is idle (A2: up to 45 s).
        running = load and (load["stop_ns"] is None or t < load["stop_ns"] + 5 * NS) and t < load["start_ns"] + 420 * NS
        if cmd == "stop":
            if not running or load["stop_ns"] is not None:
                print("stop refused (409): no run", file=sys.stderr)
                return 1
            load["stop_ns"] = t
            print(load["run_id"])
            return 0
        if cmd == "status":
            print(json.dumps({"state": "running" if running else "idle", "run_id": load["run_id"] if running else None,
                              "last_run_id": None if running or not load else load["run_id"]}))
            return 0
        if cmd == "summary":
            fr = a[a.index("--from") + 1]
            pr = a[a.index("--promotion") + 1]
            f_ns = int(datetime.fromisoformat(fr).timestamp() * 1e6) * 1000
            p_ns = None if pr == "none" else int(datetime.fromisoformat(pr).timestamp() * 1e6) * 1000
            fails = p_ns is not None or env("FAKE_FAILS_WITHOUT_PROMO") == "1"
            # FAKE_SUMMARY=cancel: no failed transfer, but first_failed_at is a
            # run-end cancellation (A2 3 item 3); =negative: a failure after the
            # first ack after promotion, so a negative MTTR.
            if env("FAKE_SUMMARY") == "cancel":
                print(json.dumps({"run_id": a[a.index("--run") + 1], "failed_transfers": 0,
                                  "first_failed_at": iso(f_ns + 83_041_000_000) + "Z",
                                  "first_ack_after_promotion_at": None if p_ns is None else iso(p_ns + 1_710_000_000) + "Z",
                                  "mttr_estimate_s": None}))
                return 0
            if env("FAKE_SUMMARY") == "negative" and p_ns is not None:
                print(json.dumps({"run_id": a[a.index("--run") + 1], "failed_transfers": 3,
                                  "first_failed_at": iso(p_ns + 5_000_000_000) + "Z",
                                  "first_ack_after_promotion_at": iso(p_ns + 1_710_000_000) + "Z",
                                  "mttr_estimate_s": -3.29}))
                return 0
            print(json.dumps({
                "run_id": a[a.index("--run") + 1],
                "failed_transfers": 124 if fails else 0,
                "first_failed_at": iso(f_ns + 2_145_000_000) + "Z" if fails else None,
                "first_ack_after_promotion_at": None if p_ns is None else iso(p_ns + 1_710_000_000) + "Z",
                "mttr_estimate_s": None if p_ns is None else 3.085,
            }))
            return 0
    print(f"fake kubectl: unexpected call: {s}", file=sys.stderr)
    return 98


def cp_status(d):
    cp, t = d["cp"], now()
    n = (t - d["t0"]) // (5 * NS)
    ev = {"skip_stale": n} if env("FAKE_STALE") == "1" else {"none": n, "skip_stale": 2, "action_result": 1}
    params = scenario.values_params(env("FAKE_VALUES"))
    return {"http_status": 200, "body": {"params": params, "mode": cp["mode"], "threshold": cp["threshold"],
                                         "armed": cp["run_id"] is not None, "run_id": cp["run_id"], "evaluations": ev}}


def cp_ctl(d, a):
    cp, t = d["cp"], now()
    if a[0] == "status":
        print(json.dumps(cp_status(d)))
        return 0
    if a[0] == "config":
        if cp["run_id"]:
            print(json.dumps({"http_status": 409, "body": {"error": "armed"}}))
            return 1
        cp["mode"], cp["threshold"] = a[1], float(a[2])
        print(json.dumps({"http_status": 200, "body": {"mode": a[1], "threshold": float(a[2])}}))
        return 0
    if a[0] == "arm":
        cp["run_id"], cp["arm_ns"], cp["arm_mode"] = a[1], t, cp["mode"]
        print(json.dumps({"http_status": 200, "body": {"run_id": a[1]}}))
        return 0
    if a[0] == "disarm":
        if not cp["run_id"]:
            print(json.dumps({"http_status": 409, "body": {"error": "not armed"}}))
            return 1
        cp["last_run"], cp["run_id"], cp["disarm_ns"] = cp["run_id"], None, t
        print(json.dumps({"http_status": 200, "body": {"lines": 1}}))
        return 0
    if a[0] == "fetch":
        dest = a[2]
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        act_at = None
        if cp.get("arm_mode") == "act" and env("FAKE_ACT_S") and netem_ns(d) is not None:
            act_at = netem_ns(d) + int(float(env("FAKE_ACT_S")) * NS)
        with open(dest, "w") as fh:
            w, seq, acted = cp["arm_ns"], 0, False
            while w <= (cp["disarm_ns"] or t):
                seq += 1
                dec = "none"
                if act_at is not None and not acted and w >= act_at:
                    dec, w2, acted = "act", act_at, True
                else:
                    w2 = w
                fh.write(json.dumps({"run_id": a[1], "seq": seq, "wall_ns": w2, "decision": dec}) + "\n")
                w += 5 * NS
        print(f"fetched {dest}")
        return 0
    return 2


def netchaos(d, a):
    t = now()
    if a[0] == "check":
        items = []
        if d["nc"] and not d["nc"].get("deleted"):
            items.append(("data", d["nc"]["name"]))
        if d.get("applied"):
            for f in flags("FAKE_FOREIGN_NC"):
                if f not in d.get("foreign_deleted", []):
                    items.append(tuple(f.split("/")))
        print(f"networkchaos_count={len(items)}")
        for ns, name in items:
            print(f"  {ns}/{name} action delay latency 5ms duration 180s pods {{}}")
        return 0 if not items else 1
    if a[0] == "qdisc":
        print(f"netem={'yes' if d['nc'] and not d['nc'].get('deleted') else 'no'}")
        return 0
    if a[0] == "apply":
        if env("EV_TAG") != "demo" or not env("EV_DIR_NAME").startswith("demo/"):
            print("ERROR: EV_TAG and EV_DIR_NAME not the demo's")
            return 1
        d["applied"] = True
        lead = leader_at(d, t)
        name = "demo-delay-" + a[1] + "ms-" + datetime.fromtimestamp(t // NS, tz=timezone.utc).strftime("%Y%m%dt%H%M%Sz")
        print(f"leader={lead}")
        print(f"name={name}")
        if "apply" in flags("FAKE_FAIL"):
            print("APPLY: FAILED (the create call failed and the object does not exist; nothing applied, not retried)")
            return 1
        ev = os.path.join(env("FYP_REPO_ROOT"), "docs", "evidence", env("EV_DIR_NAME"))
        os.makedirs(ev, exist_ok=True)
        open(os.path.join(ev, name + ".yaml"), "w").write(f"duration: {a[2]}s\n")
        d["nc"] = {"name": name, "apply_ns": t, "pod": lead, "ms": a[1], "duration": a[2]}
        print(f"injected_at={iso(t)}Z")
        print(f"APPLY: DONE {name} on {lead}")
        return 0
    if a[0] == "delete":
        if d["nc"] and d["nc"]["name"] == a[1]:
            d["nc"]["deleted"] = True
        for f in flags("FAKE_FOREIGN_NC"):
            if f == "data/" + a[1]:
                d.setdefault("foreign_deleted", []).append(f)
        print("DELETE: CLEAN")
        return 0
    return 2


def freeze_kill(d, a):
    t = now()
    if a[0] == "--check":
        if "fk-check" in flags("FAKE_FAIL") and a[1] == "patroni-1":
            print("CHECK: FAIL target cgroup.events shows frozen 1")
            return 1
        print("CHECK: PASS")
        return 0
    if a[0] in ("--watch", "--watch-freeze"):
        pod = a[1]
        opts = dict(zip(a[2::2], a[3::2]))
        if "issuer" in flags("FAKE_FAIL") or leader_at(d, t) != pod:
            print(f"ERROR: {pod} is not the current leader", file=sys.stderr)
            return 1
        d["issuer"] = {"kind": a[0][2:], "pod": pod, "label": opts["--label"], "start_ns": t,
                       "timeout": int(opts["--timeout"]), "delay": int(opts.get("--delay", 0)),
                       "kdelay": int(opts.get("--kill-delay", 0))}
        print("WATCH-FREEZE: OK" if a[0] == "--watch-freeze" else "WATCH: OK")
        return 0
    if a[0] == "--result":
        i = d["issuer"]
        if not i or i["label"] != a[1]:
            print("no such label")
            return 1
        print(f"label={i['label']}")
        print(f"kind={i['kind']}")
        print(f"watch_started_wall_ns={i['start_ns']}")
        n = netem_ns(d)
        end = i["start_ns"] + i["timeout"] * NS
        if n is not None and n <= end and t >= n:
            print(f"netem_seen_wall_ns={n}")
            if i["kind"] == "watch":
                print("exit_code=0")
                return 0
            f, k = freeze_times(d)
            if t >= f:
                print(f"role_at_freeze={'leader' if leader_at(d, f) == i['pod'] else 'replica'}")
                print(f"freeze_wall_ns_before={f}")
                print(f"freeze_confirmed_wall_ns={f + 2_000_000}")
            if t >= k:
                print(f"kill_wall_ns_before={k}")
                print("kill_rc=0")
                print(f"pid_gone_wall_ns={k + 50_000_000}")
                print("exit_code=0")
        elif t >= end:
            print("netem_seen=no")
            if i["kind"] == "watch-freeze":
                print("freeze_skipped=no netem seen; nothing frozen")
            print("exit_code=8")
        return 0
    print(f"freeze-kill fake: mode {a[0]} not expected", file=sys.stderr)
    return 97


def switchover(d, a):
    t = now()
    cand = a[a.index("--candidate") + 1]
    d["leaders"].append([t, cand])
    d["history"].append([t, cand])
    print(f"switchover to {cand}: done")
    return 0


def main():
    tool, args = sys.argv[1], sys.argv[2:]
    with State() as d:
        log(d, tool, args)
        if tool == "kubectl":
            rc = kubectl(d, args)
        elif tool == "cp-ctl.sh":
            rc = cp_ctl(d, args)
        elif tool == "netchaos.sh":
            rc = netchaos(d, args)
        elif tool == "freeze-kill.sh":
            rc = freeze_kill(d, args)
        elif tool == "switchover.sh":
            rc = switchover(d, args)
        elif tool == "pre-run-gate.sh":
            if "pre-run-gate" in flags("FAKE_BLOCK") and hold(d, "pre-run-gate"):
                rc = "block"
            elif "pre-run-gate" in flags("FAKE_FAIL"):
                print("GATE: FAIL replicas not streaming")
                rc = 1
            else:
                print("GATE: PASS after 2.0 s")
                rc = 0
        elif tool == "db-reset.sh":
            print("db-reset: PASS")
            rc = 0
        else:
            rc = 96
    if rc == "block":
        block_now()
        rc = 1
    sys.exit(rc)


main()
