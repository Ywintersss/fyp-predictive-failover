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

A scenario file is flat `key: value` lines (a subset of YAML; comments and
blank lines allowed), so no YAML library is needed. Stop B knows the fault
type netchaos-delay only; Stop C adds the freeze types.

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
TOP = {"name", "length_s", "load_profile", "rate_per_s", "mix", "seed", "fault_count"}
FAULT = {"type", "target", "latency_ms", "offset_s", "duration_s"}
FAULT_TYPES = {"netchaos-delay"}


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
    n = whole(d, "fault_count", 0, 1, path)
    allowed = set(TOP)
    for i in range(1, n + 1):
        allowed |= {f"fault_{i}_{k}" for k in FAULT}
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
    out = {"SC_NAME": d["name"], "SC_LENGTH_S": whole(d, "length_s", 60, 1800, path),
           "SC_RATE": 50, "SC_MIX": d["mix"], "SC_SEED": whole(d, "seed", 0, 2**31, path),
           "SC_FAULT_COUNT": n, "SC_SHA256": sha}
    if n == 1:
        if d["fault_1_type"] not in FAULT_TYPES:
            die(f"{path}: fault_1_type must be one of {sorted(FAULT_TYPES)}")
        if d["fault_1_target"] != "target":
            die(f"{path}: fault_1_target must be 'target' (the leader recorded before the run, plan 3.1 item 3)")
        out["SC_F1_TYPE"] = d["fault_1_type"]
        # netchaos.sh's own limits (netchaos.sh:75-76)
        out["SC_F1_LATENCY_MS"] = whole(d, "fault_1_latency_ms", 1, 50, path)
        out["SC_F1_DURATION_S"] = whole(d, "fault_1_duration_s", 30, 300, path)
        out["SC_F1_OFFSET_S"] = whole(d, "fault_1_offset_s", 30, out["SC_LENGTH_S"] - 30, path)
        if out["SC_F1_OFFSET_S"] + out["SC_F1_DURATION_S"] > out["SC_LENGTH_S"]:
            die(f"{path}: the fault must end inside the run (offset + duration <= length_s)")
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


def main(argv):
    if len(argv) != 2:
        die("usage: scenario.py shell|expected-params|status-params <file>")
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
