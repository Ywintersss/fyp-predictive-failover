"""Cluster wall-clock stamps placed on a run's t_s (D224; brief P5-S2 Section 8
correction 12; brief P5-S3 4.5 item 4 and Section 10 correction 1).

t_s is loadgen-0's monotonic clock from the manifest's schedule_start_mono_ns.
A stamp from a cluster wall clock (a Patroni container, a node through
chaos-daemon) is placed through loadgen-0's own wall-minus-monotonic offset
near the stamp: the median of (sent_at - sent_mono_ns) over acks.jsonl rows
with a non-null sent_at sent within 1 s of the stamp on the wall clock,
widened to 5 s if fewer than 10 rows qualify. The conversion through the
manifest's start anchors is printed beside it as the cross-check, with the
difference (a wall clock that stepped or drifted since the start shows
there). Recorded, not judged.

This is the block that was inline in loadgen-run.sh ("6. issue time on t_s")
up to P5-S2, moved here unchanged in method so both run modes share it:

    python3 -I issue_time.py switchover SRC MANIFEST ACKS [--json OUT]
        SRC is ${EV}.switchover.txt: cluster_wall_ns_before (issue_t_s),
        cluster_wall_ns_after (return_t_s), and host_wall_ns_issue (the host
        cross-check). The text output is the P5-S2 output, byte for byte
        (tests/issue-time/run.sh checks it on the step 2 runs).
    python3 -I issue_time.py crash SRC MANIFEST ACKS [--json OUT]
        SRC is ${EV}.fault.txt: freeze_wall_ns_before, freeze_confirmed_wall_ns,
        kill_wall_ns_before and kill_wall_ns_after (freeze-kill.sh).
    python3 -I issue_time.py keys SRC MANIFEST ACKS KEY... [--json OUT]
        any KEY=<wall ns> lines of SRC; each is printed as KEY with "_wall_ns"
        dropped and "_t_s" added (promotion_wall_ns -> promotion_t_s).

    python3 -I issue_time.py jsonl RUN_DIR IN.jsonl OUT.jsonl
        brief P6 4.6 item 3: every line of IN.jsonl (the control plane's
        evaluation log) with a wall_ns gets t_s and t_s_method on the run in
        RUN_DIR (its manifest.json and acks.jsonl): "near" through the offset
        near the stamp, as above; "anchor" through the start anchors where no
        acks row lies within 5 s, or where the stamp is outside the run's
        first and last send. Never silently mixed: the method is on every
        line, and a summary line counts each.

--json OUT merges {name: t_s value at full precision} into the JSON object in
OUT (created if absent), for lib/fault_timing.py. The text goes to stdout.
"""
import bisect
import json
import os
import statistics
import sys
from datetime import datetime, timezone

NS = 1_000_000_000
MIN_ROWS = 10

SWITCHOVER = {
    "title": "# switchover issue time on t_s (D224, brief Section 8 correction 12), loadgen-run.sh",
    "who": ("runner", ("exec_pod", "exec_node")),
    "keys": [("cluster_wall_ns_before", "issue_t_s", "cluster clock, before patronictl"),
             ("cluster_wall_ns_after", "return_t_s", "cluster clock, after patronictl")],
    "missing_first": "cluster wall clock: not in the switchover output; no cluster issue time",
    "host": ("host_wall_ns_issue", "host_issue_t_s", "host clock, cross-check only", "cluster minus host"),
}
CRASH = {
    "title": "# freeze-then-kill fault times on t_s (D224, D237, brief P5-S3 4.5 item 4), loadgen-run.sh",
    "who": ("issuer", ("daemon_pod", "target_pod", "target_node")),
    "keys": [("freeze_wall_ns_before", "freeze_before_t_s", "node clock, before the cgroup.freeze write"),
             ("freeze_confirmed_wall_ns", "freeze_confirmed_t_s", "node clock, cgroup.events frozen 1 seen"),
             ("kill_wall_ns_before", "kill_before_t_s", "node clock, before kill -KILL"),
             ("kill_wall_ns_after", "kill_after_t_s", "node clock, after kill -KILL")],
    "missing_first": "freeze_wall_ns_before: not in the fault output; no fault time",
    "host": None,
}


def name_of(key):
    return key.replace("_wall_ns", "") + "_t_s"


def ns_of(iso):  # "2026-11-15T12:20:00.617468Z", microseconds
    d = datetime.strptime(iso, "%Y-%m-%dT%H:%M:%S.%fZ").replace(tzinfo=timezone.utc)
    return (int(d.replace(microsecond=0).timestamp()) * 1_000_000 + d.microsecond) * 1000


class Placer:
    def __init__(self, manifest, acks):
        man = json.load(open(manifest, encoding="utf-8"))
        start = man["clocks"]["start"]
        self.w0, self.m0, self.s0 = start["wall_ns"], start["mono_ns"], man["clocks"]["schedule_start_mono_ns"]
        self.anchor = self.w0 - self.m0                    # wall minus monotonic at the start
        # (sent wall ns, wall - monotonic) for every row with a non-null sent_at.
        self.rows = []
        for l in open(acks, encoding="utf-8"):
            if l.strip():
                r = json.loads(l)
                if r.get("sent_at") and r.get("sent_mono_ns") is not None:
                    sw_ns = ns_of(r["sent_at"])
                    self.rows.append((sw_ns, sw_ns - r["sent_mono_ns"]))
        self.values = {}

    def locate(self, wall_ns):
        """(t_s, method, rows, window) for one stamp, printing nothing (the
        jsonl mode). Same offset rule as place(); "anchor" when no row lies
        within 5 s or the stamp is outside the run's first and last send."""
        by_anchor = (wall_ns - self.anchor - self.s0) / NS
        if not self.rows:
            return by_anchor, "anchor", 0, None
        if not hasattr(self, "_sorted"):
            self._sorted = sorted(self.rows)
            self._times = [t for t, _ in self._sorted]
        if wall_ns < self._times[0] or wall_ns > self._times[-1]:
            return by_anchor, "anchor", 0, None
        for window in (1, 5):
            lo = bisect.bisect_left(self._times, wall_ns - window * NS)
            hi = bisect.bisect_right(self._times, wall_ns + window * NS)
            near = [off for _, off in self._sorted[lo:hi]]
            if len(near) >= MIN_ROWS or (window == 5 and near):
                off = statistics.median(near)
                return (wall_ns - off - self.s0) / NS, "near", len(near), window
        return by_anchor, "anchor", 0, None

    def header(self):
        return (f"start anchors: wall_ns {self.w0}, mono_ns {self.m0}; schedule_start_mono_ns {self.s0}; "
                f"wall-mono {self.anchor}; rows with sent_at {len(self.rows)}")

    def place(self, name, wall_ns, label):
        """Prints wall_ns on t_s through the offset near it, and the start-anchor cross-check."""
        rows, s0 = self.rows, self.s0
        window = 1
        near = [off for t, off in rows if abs(t - wall_ns) <= window * NS]
        note = ""
        if len(near) < MIN_ROWS:
            window = 5
            near = [off for t, off in rows if abs(t - wall_ns) <= window * NS]
            note = f" (fewer than {MIN_ROWS} rows within 1 s: window widened to 5 s)"
        by_anchor = (wall_ns - self.anchor - s0) / NS
        if not near:
            print(f"{name}: no row with sent_at within {window} s of the stamp; no figure ({label})")
            print(f"{name}_start_anchor = {by_anchor:.3f} s (cross-check only)")
            return None
        off = statistics.median(near)
        value = (wall_ns - off - s0) / NS
        print(f"{name} = {value:.3f} s ({label}; offset: median of {len(near)} rows within {window} s{note}, "
              f"spread {(max(near) - min(near)) / 1e6:.3f} ms)")
        print(f"{name}_start_anchor = {by_anchor:.3f} s (cross-check: start anchors); "
              f"start anchor minus near offset {(by_anchor - value) * 1000:+.1f} ms"
              + ("  ABOVE 5 ms: loadgen-0's wall clock stepped or drifted against its monotonic clock since the start (recorded, not judged)"
                 if abs(by_anchor - value) > 0.005 else "  (within 5 ms)"))
        self.values[name] = value
        return value


def read_kv(path, keys):
    vals = {}
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        for k in keys:
            if line.startswith(k + "="):
                vals[k] = line.split("=", 1)[1]
    return vals


def place_keys(src, manifest, acks, keys, spec=None):
    """Places the stamps `keys` of file `src` on t_s; returns {name: value}.

    spec (SWITCHOVER, CRASH or None) gives the title, the identity line, each
    key's name and label and the host cross-check; None means generic names.
    """
    keys = list(keys)
    named = {k: (n, lab) for k, n, lab in (spec["keys"] if spec else [])}
    who = spec["who"] if spec else None
    host = spec["host"] if spec else None
    want = keys + (list(who[1]) if who else []) + ([host[0]] if host else [])
    vals = read_kv(src, want)
    p = Placer(manifest, acks)
    print(spec["title"] if spec else f"# stamps of {os.path.basename(src)} on t_s (D224), loadgen-run.sh")
    print(p.header())
    if who:
        print(f"{who[0]}: " + ", ".join(f"{k} {vals.get(k, '-')}" for k in who[1]))
    first = None
    for i, k in enumerate(keys):
        name, label = named.get(k, (name_of(k), "cluster clock"))
        if k not in vals:
            if i == 0 and spec:
                print(spec["missing_first"])
                return p.values
            print(f"{name}: {k} not printed")
            continue
        try:
            wall_ns = int(vals[k])
        except ValueError:
            print(f"{name}: {k}={vals[k]} is not a whole number of ns")
            continue
        v = p.place(name, wall_ns, label)
        if i == 0:
            first = v
    if host and host[0] in vals:
        h = p.place(host[1], int(vals[host[0]]), host[2])
        if first is not None and h is not None:
            print(f"{host[3]} {(first - h) * 1000:.1f} ms")
    return p.values


def place_jsonl(run_dir, src, out):
    """The jsonl mode: copies every line of src to out with t_s, t_s_method,
    t_s_rows and t_s_window added; prints a summary. Lines without an integer
    wall_ns are copied with t_s null and t_s_method "none"."""
    p = Placer(os.path.join(run_dir, "manifest.json"), os.path.join(run_dir, "acks.jsonl"))
    counts = {"near": 0, "anchor": 0, "none": 0}
    with open(src, encoding="utf-8") as fin, open(out, "w", encoding="utf-8") as fout:
        for line in fin:
            if not line.strip():
                continue
            rec = json.loads(line)
            w = rec.get("wall_ns")
            if isinstance(w, int) and not isinstance(w, bool):
                t, method, rows, window = p.locate(w)
                rec.update(t_s=round(t, 6), t_s_method=method, t_s_rows=rows, t_s_window=window)
            else:
                rec.update(t_s=None, t_s_method="none", t_s_rows=0, t_s_window=None)
                method = "none"
            counts[method] += 1
            fout.write(json.dumps(rec, sort_keys=True) + "\n")
    print(f"# {os.path.basename(src)} on t_s (D224, brief P6 4.6 item 3): {p.header()}")
    print(f"lines {sum(counts.values())}: near {counts['near']}, anchor {counts['anchor']}"
          + (" (FLAGGED: through the start anchors, not the near offset)" if counts["anchor"] else "")
          + f", none {counts['none']}; written to {out}")
    return counts


def main(argv):
    args = list(argv)
    out_json = None
    if "--json" in args:
        i = args.index("--json")
        out_json = args[i + 1]
        del args[i:i + 2]
    if args[:1] == ["jsonl"]:
        if len(args) != 4 or out_json:
            sys.exit("usage: issue_time.py jsonl RUN_DIR IN.jsonl OUT.jsonl")
        place_jsonl(*args[1:4])
        return
    if len(args) < 4 or args[0] not in ("switchover", "crash", "keys") or (args[0] == "keys" and len(args) < 5):
        sys.exit("usage: issue_time.py switchover|crash SRC MANIFEST ACKS [--json OUT]\n"
                 "       issue_time.py keys SRC MANIFEST ACKS KEY... [--json OUT]\n"
                 "       issue_time.py jsonl RUN_DIR IN.jsonl OUT.jsonl")
    mode, src, manifest, acks = args[:4]
    if mode == "switchover":
        values = place_keys(src, manifest, acks, [k for k, _, _ in SWITCHOVER["keys"]], SWITCHOVER)
    elif mode == "crash":
        values = place_keys(src, manifest, acks, [k for k, _, _ in CRASH["keys"]], CRASH)
    else:
        values = place_keys(src, manifest, acks, args[4:])
    if out_json:
        data = {}
        if os.path.exists(out_json):
            data = json.load(open(out_json, encoding="utf-8"))
        data.update(values)
        with open(out_json, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=1, sort_keys=True)
            fh.write("\n")


if __name__ == "__main__":
    main(sys.argv[1:])
