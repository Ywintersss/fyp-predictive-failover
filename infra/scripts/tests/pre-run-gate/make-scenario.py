"""Writes one poll's data for a pre-run-gate.sh test scenario.

  python3 -I make-scenario.py DIR N cluster [leader=patroni-1] [tl=2]
      [patroni-K.state=...] [patroni-K.tl=...] [patroni-K.<lag field>=<int>|absent]
  python3 -I make-scenario.py DIR N stats [primary=a,b] [replicas=a,b]

N is the poll number from which the file applies (the fake kubectl reuses the
highest N at or below the current poll). The /cluster leader has no lag fields,
as Patroni 4.1.5 serves it. The stats CSV keeps only the columns the gate reads.
"""
import json
import sys

d, n, kind = sys.argv[1], sys.argv[2], sys.argv[3]
opts = dict(a.split("=", 1) for a in sys.argv[4:])
if kind == "cluster":
    leader = opts.get("leader", "patroni-1")
    tl = int(opts.get("tl", 2))
    members = []
    for name in ("patroni-0", "patroni-1", "patroni-2"):
        if name == leader:
            members.append({"name": name, "role": "leader", "state": "running", "timeline": tl})
            continue
        m = {"name": name, "role": "replica", "state": opts.get(f"{name}.state", "streaming"),
             "timeline": int(opts.get(f"{name}.tl", tl)), "lag": 0, "receive_lag": 0, "replay_lag": 0}
        for k in ("lag", "receive_lag", "replay_lag"):
            v = opts.get(f"{name}.{k}")
            if v == "absent":
                del m[k]
            elif v is not None:
                m[k] = int(v)
        members.append(m)
    with open(f"{d}/cluster.{n}.json", "w", encoding="utf-8") as f:
        json.dump({"members": members, "scope": "fyp-pg"}, f)
        f.write("\n")
elif kind == "stats":
    primary = opts.get("primary", "patroni-1").split(",")
    replicas = opts.get("replicas", "patroni-0,patroni-2").split(",")
    lines = ["# pxname,svname,wretr,status,chkfail,chkdown,lastchg,"]
    for px, upset in (("patroni_primary", primary), ("patroni_replicas", replicas)):
        lines.append(f"{px},FRONTEND,,OPEN,,,,")
        for s in ("patroni-0", "patroni-1", "patroni-2"):
            lines.append(f"{px},{s},0,{'UP' if s in upset else 'DOWN'},0,0,100,")
        lines.append(f"{px},BACKEND,0,UP,,0,100,")
    with open(f"{d}/stats.{n}.csv", "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
else:
    sys.exit(f"unknown kind {kind!r}")
