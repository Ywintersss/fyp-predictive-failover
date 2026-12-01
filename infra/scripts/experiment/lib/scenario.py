"""Scenario files and parameter sets for scenario-run.sh (P7 brief 3.1, 3.2).

    python3 -I scenario.py shell <scenario.yaml>
        validates the file and prints shell assignments (SC_NAME, SC_LENGTH_S,
        SC_RATE, SC_MIX, SC_SEED, SC_FAULT_COUNT, SC_F1_TYPE, SC_F1_LATENCY_MS,
        SC_F1_OFFSET_S, SC_F1_DURATION_S, SC_SHA256), each shlex-quoted.
    python3 -I scenario.py expected-params <values.yaml>
        the params block of a control-plane values file: prints
        params_id=<id> and params_sha256=<hash>.
    python3 -I scenario.py status-params <status.json>
        the parameter set in a `cp-ctl.sh status` answer ({"body": {"params":
        ...}}): prints the same two lines.

    python3 -I scenario.py history-verdict <history.json> <cluster.json> <read_rc>
        the history_captured verdict (P7 brief correction 15.1): pass when the
        history read exited 0, history.json parses as a JSON array, and either
        it has at least one row or it is empty and the timeline /cluster
        reports at capture is 1 (a cluster that has never promoted). Prints
        pass=true|false, history_rows=<n|?>, timeline=<n|?> and detail=<text>.
    python3 -I scenario.py state-set <state> db|config <what> <mono_ns> <wall> <boot_id>
        records the last database change (a switchover, a NetworkChaos apply
        or delete, a freeze, thaw or kill) or the last control plane config
        change in the harness's state file (key=value; a new boot id clears it).
    python3 -I scenario.py quiet <quiet_s> <state> <boot_id> <now_mono_ns> <history_age_s|"">
        the quiet window (P7 brief correction 3, D312 item 6): wait_s =
        quiet_s minus the younger of the last database change's age and the
        last patronictl history row's age, at least 0; quiet_s in full when
        neither is known. A config change does not restart the window: its
        age is printed (config_age_s, config_what) and never used.

A scenario file is flat `key: value` lines (a subset of YAML; comments and
blank lines allowed), so no YAML library is needed. Every file names
mis_size_guard: on|off (brief correction 5; SC_MIS_SIZE_GUARD): whether D300's
guard turns a run with no promotion and failed transfers above the floor into
mis-sized (on) or counts it survived with those failures reported (off). Fault types and their
keys (each fault also has type and target: target):
    netchaos-delay      latency_ms, offset_s, duration_s (netchaos.sh's limits)
    crash               offset_s, which must be 120: loadgen-run.sh crash mode
                        fixes FAULT_AFTER_S (loadgen-run.sh:126) and kills
                        ttl + 10 s after the confirmed freeze (D237)
    blip                offset_s, freeze_s (1 to 49)
    freeze-after-netem  after_netem_s (fault 2 only, after a netchaos-delay
                        fault 1: slow-then-crash, D308); kills ttl + 10 s after
                        the confirmed freeze, as crash does
Shell names: SC_F<n>_TYPE, SC_F<n>_LATENCY_MS, SC_F<n>_OFFSET_S,
SC_F<n>_DURATION_S, SC_F<n>_FREEZE_S, SC_F<n>_AFTER_NETEM_S (each only for
its type).

The parameter-set hash is the sha256 of the set as canonical JSON (keys
sorted, no spaces, numbers as Python reprs), so the values file and the
running control plane hash alike when they hold the same numbers.
"""

import hashlib
import json
import re
import shlex
import sys

KEY = re.compile(r"^([a-z0-9_]+):\s*(.*?)\s*$")
TOP = {"name", "length_s", "load_profile", "rate_per_s", "mix", "seed", "mis_size_guard", "fault_count"}
FAULT_KEYS = {
    "netchaos-delay": {"latency_ms", "offset_s", "duration_s"},
    "crash": {"offset_s"},
    "blip": {"offset_s", "freeze_s"},
    "freeze-after-netem": {"after_netem_s"},
}
CRASH_OFFSET_S = 120  # loadgen-run.sh FAULT_AFTER_S


def die(msg):
    sys.stderr.write(f"ERROR: {msg}\n")
    sys.exit(1)


def read_flat(path):
    out = {}
    with open(path, encoding="utf-8") as fh:
        for n, line in enumerate(fh, 1):
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            m = KEY.match(s)
            if not m:
                die(f"{path}:{n}: not a flat 'key: value' line: {s!r}")
            if m.group(1) in out:
                die(f"{path}:{n}: {m.group(1)} given twice")
            out[m.group(1)] = m.group(2)
    return out


def whole(d, k, lo, hi, path):
    v = d.get(k, "")
    if not re.fullmatch(r"[0-9]+", v) or not lo <= int(v) <= hi:
        die(f"{path}: {k} must be a whole number from {lo} to {hi}, got {v!r}")
    return int(v)


def scenario(path):
    d = read_flat(path)
    with open(path, "rb") as fh:
        sha = hashlib.sha256(fh.read()).hexdigest()
    n = whole(d, "fault_count", 0, 2, path)
    allowed = set(TOP)
    types = {}
    for i in range(1, n + 1):
        t = d.get(f"fault_{i}_type", "")
        if t not in FAULT_KEYS:
            die(f"{path}: fault_{i}_type must be one of {sorted(FAULT_KEYS)}, got {t!r}")
        types[i] = t
        allowed |= {f"fault_{i}_{k}" for k in FAULT_KEYS[t] | {"type", "target"}}
    extra = set(d) - allowed
    if extra:
        die(f"{path}: unknown keys {sorted(extra)}")
    missing = allowed - set(d)
    if missing:
        die(f"{path}: missing keys {sorted(missing)}")
    if not re.fullmatch(r"[a-z0-9-]+", d["name"]):
        die(f"{path}: name must be lower-case letters, digits and dashes")
    stem = path.rsplit("/", 1)[-1].removesuffix(".yaml")
    if d["name"] != stem:
        die(f"{path}: name {d['name']!r} differs from the file name {stem!r}")
    if d["load_profile"] != "steady":
        die(f"{path}: load_profile must be steady (loadgen-run.sh --cp-arm steady)")
    # loadgen-run.sh fixes the rate (RATE=50) and the program fixes the mix;
    # a file that says otherwise cannot be run as written.
    if d["rate_per_s"] != "50":
        die(f"{path}: rate_per_s must be 50 (loadgen-run.sh RATE)")
    if d["mix"] != "70/30":
        die(f"{path}: mix must be 70/30 (the load generator's transfer share)")
    # Brief correction 5: D300's mis-size guard, per scenario.
    if d["mis_size_guard"] not in ("on", "off"):
        die(f"{path}: mis_size_guard must be on or off, got {d['mis_size_guard']!r}")
    length = whole(d, "length_s", 60, 1800, path)
    out = {"SC_NAME": d["name"], "SC_LENGTH_S": length,
           "SC_RATE": 50, "SC_MIX": d["mix"], "SC_SEED": whole(d, "seed", 0, 2**31, path),
           "SC_MIS_SIZE_GUARD": d["mis_size_guard"], "SC_FAULT_COUNT": n, "SC_SHA256": sha}
    seq = [types[i] for i in range(1, n + 1)]
    if seq not in ([], ["netchaos-delay"], ["crash"], ["blip"], ["netchaos-delay", "freeze-after-netem"]):
        die(f"{path}: fault types {seq}: allowed are none, one netchaos-delay, one crash, one blip, "
            "or netchaos-delay then freeze-after-netem")
    for i, t in types.items():
        f = f"fault_{i}_"
        if d[f + "target"] != "target":
            die(f"{path}: {f}target must be 'target' (the leader recorded before the run, plan 3.1 item 3)")
        out[f"SC_F{i}_TYPE"] = t
        if t == "netchaos-delay":
            # netchaos.sh's own limits (netchaos.sh:75-76)
            out[f"SC_F{i}_LATENCY_MS"] = whole(d, f + "latency_ms", 1, 50, path)
            out[f"SC_F{i}_DURATION_S"] = whole(d, f + "duration_s", 30, 300, path)
            out[f"SC_F{i}_OFFSET_S"] = whole(d, f + "offset_s", 30, length - 30, path)
            if out[f"SC_F{i}_OFFSET_S"] + out[f"SC_F{i}_DURATION_S"] > length:
                die(f"{path}: the fault must end inside the run (offset + duration <= length_s)")
        elif t == "crash":
            out[f"SC_F{i}_OFFSET_S"] = whole(d, f + "offset_s", CRASH_OFFSET_S, CRASH_OFFSET_S, path)
        elif t == "blip":
            out[f"SC_F{i}_OFFSET_S"] = whole(d, f + "offset_s", 30, length - 60, path)
            out[f"SC_F{i}_FREEZE_S"] = whole(d, f + "freeze_s", 1, 49, path)
        else:  # freeze-after-netem
            out[f"SC_F{i}_AFTER_NETEM_S"] = whole(d, f + "after_netem_s", 1, length, path)
            # freeze + ttl + 10 (at most 49) + a rejoin must fit after the netem
            if out["SC_F1_OFFSET_S"] + out[f"SC_F{i}_AFTER_NETEM_S"] + 49 > length:
                die(f"{path}: the freeze and the kill must land inside the run")
    return out


def canon_hash(params):
    return hashlib.sha256(json.dumps(params, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def num(v):
    v = v.strip()
    return int(v) if re.fullmatch(r"-?[0-9]+", v) else float(v)


def values_params(path):
    """The `params:` block of a control-plane values file, as the chart
    renders it (templates/_helpers.tpl: toPrettyJson .Values.params)."""
    lines = open(path, encoding="utf-8").read().splitlines()
    try:
        i = lines.index("params:")
    except ValueError:
        die(f"{path}: no top-level 'params:' line")
    out = {}
    for line in lines[i + 1:]:
        if not line.startswith("  ") or line.strip().startswith("#"):
            if line.strip() and not line.startswith(" ") and not line.startswith("#"):
                break
            continue
        m = re.match(r"^  ([a-z_]+):\s*(.*?)\s*$", line)
        if not m:
            continue
        k, v = m.groups()
        fm = re.fullmatch(r"\{(.*)\}", v)
        if fm:
            out[k] = {a.strip(): num(b) for a, b in (p.split(":", 1) for p in fm.group(1).split(","))}
        elif k == "params_id":
            out[k] = v.strip("\"'")
        else:
            out[k] = num(v)
    if "params_id" not in out:
        die(f"{path}: params block without params_id")
    return out


def read_state(path, boot):
    kv = {}
    try:
        for line in open(path, encoding="utf-8"):
            if "=" in line:
                k, v = line.rstrip("\n").split("=", 1)
                kv[k] = v
    except FileNotFoundError:
        pass
    return kv if kv.get("boot_id") == boot else {}


def state_set(path, kind, what, mono, wall, boot):
    if kind not in ("db", "config"):
        die("state-set: kind must be db or config")
    kv = read_state(path, boot)
    kv.update({f"{kind}_change_mono_ns": mono, f"{kind}_change_what": what, f"{kind}_change_wall": wall,
               "boot_id": boot})
    with open(path, "w", encoding="utf-8") as fh:
        fh.writelines(f"{k}={v}\n" for k, v in sorted(kv.items()))


def quiet(quiet_s, path, boot, now_mono, hist_age):
    kv = read_state(path, boot)
    age = lambda k: (int(now_mono) - int(kv[k])) / 1e9 if kv.get(k, "").isdigit() else None
    db_age, cfg_age = age("db_change_mono_ns"), age("config_change_mono_ns")
    h = float(hist_age) if hist_age not in ("", None) else None
    ages = [a for a in (db_age, h) if a is not None]
    wait = max(0.0, float(quiet_s) - min(ages)) if ages else float(quiet_s)
    f = lambda a: "unknown" if a is None else f"{a:.1f}"
    print(f"wait_s={wait:.1f}")
    print(f"db_age_s={f(db_age)}")
    print(f"db_what={kv.get('db_change_what', '')}")
    print(f"history_age_s={f(h)}")
    print(f"config_age_s={f(cfg_age)}")
    print(f"config_what={kv.get('config_change_what', '')}")


def cluster_timeline(path):
    """The timeline /cluster reports: the leader's, else the highest any
    member reports; None when unreadable."""
    try:
        members = json.load(open(path, encoding="utf-8")).get("members")
    except (OSError, ValueError, AttributeError):
        return None
    if not isinstance(members, list):
        return None
    tls = [m.get("timeline") for m in members if isinstance(m, dict) and isinstance(m.get("timeline"), int)]
    lead = [m.get("timeline") for m in members
            if isinstance(m, dict) and m.get("role") == "leader" and isinstance(m.get("timeline"), int)]
    return lead[0] if lead else (max(tls) if tls else None)


def history_verdict(hist_path, cluster_path, read_rc):
    """Brief correction 15.1."""
    tl = cluster_timeline(cluster_path)
    rows = None
    try:
        h = json.load(open(hist_path, encoding="utf-8"))
        rows = len(h) if isinstance(h, list) else None
    except (OSError, ValueError):
        h = None
    if str(read_rc) != "0":
        ok, why = False, f"history read failed (exit {read_rc})"
    elif rows is None:
        ok, why = False, "history output is not a JSON array"
    elif rows > 0:
        ok, why = True, f"{rows} rows"
    elif tl == 1:
        ok, why = True, "0 rows at timeline 1 (the cluster has never promoted)"
    else:
        ok, why = False, f"0 rows at timeline {tl if tl is not None else 'unknown'}"
    print(f"pass={'true' if ok else 'false'}")
    print(f"history_rows={rows if rows is not None else '?'}")
    print(f"timeline={tl if tl is not None else '?'}")
    print(f"detail={why}; history_rows {rows if rows is not None else '?'}, timeline {tl if tl is not None else '?'}")


def main(argv):
    if argv[:1] == ["state-set"] and len(argv) == 7:
        state_set(*argv[1:])
        return
    if argv[:1] == ["history-verdict"] and len(argv) == 4:
        history_verdict(*argv[1:])
        return
    if argv[:1] == ["quiet"] and len(argv) == 6:
        quiet(*argv[1:])
        return
    if len(argv) != 2:
        die("usage: scenario.py shell|expected-params|status-params <file> | history-verdict ... | state-set ... | quiet ...")
    cmd, path = argv
    if cmd == "shell":
        for k, v in scenario(path).items():
            print(f"{k}={shlex.quote(str(v))}")
    elif cmd in ("expected-params", "status-params"):
        if cmd == "expected-params":
            p = values_params(path)
        else:
            p = (json.load(open(path, encoding="utf-8")).get("body") or {}).get("params")
            if not isinstance(p, dict):
                die(f"{path}: no body.params")
        print(f"params_id={p['params_id']}")
        print(f"params_sha256={canon_hash(p)}")
    else:
        die(f"unknown command {cmd}")


if __name__ == "__main__":
    main(sys.argv[1:])
