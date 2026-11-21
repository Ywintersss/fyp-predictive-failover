#!/usr/bin/env bash
# Exports the dashboard's series from Prometheus over one window (brief P5-S2
# 4.10), as step 7's c18-dashboard-series/ was done by hand.
#
#   1. A port-forward to monitoring/prometheus-0 on a free local port, stopped
#      on every exit path.
#   2. /api/v1/query_range, step 5 s, start..end, for every panel query in
#      infra/charts/observability/files/dashboards/failover-overview.json and
#      for the raw series patroni_xlog_location, patroni_xlog_replayed_location
#      and patroni_replica.
#   3. Each answer to docs/evidence/<label>/series/<file>.json, and an
#      index.tsv: file, panel, refId, title, expression, status, series, points.
#   4. Prints the series count per query, a warning for any query that
#      returned none, and the count of negative points of panel 5 (replica
#      replay lag; item 83).
#
# Read-only. Exit: 0 every query answered (a query with no series is a
# warning, not a failure); 1 a query or the port-forward failed; 2 usage.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS run it only through eks-run.sh.
#
# Usage: infra/scripts/prom-export.sh <label> <start-utc> <end-utc>
#   label: a path under docs/evidence, e.g. p5-s2/steady
#   times: RFC 3339 UTC, e.g. 2026-11-22T10:00:00Z
set -euo pipefail

CLUSTER="fyp"
STEP=5s

die()   { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s <label> <start-utc> <end-utc>\n' "$0" >&2; exit 2; }
[[ $# -eq 3 ]] || usage
LABEL="$1"; START="$2"; END="$3"
[[ "${LABEL}" =~ ^[a-z0-9][a-z0-9-]*(/[a-z0-9][a-z0-9-]*)*$ ]] || die "label must be lower-case path segments, e.g. p5-s2/steady"
TS_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$'
[[ "${START}" =~ ${TS_RE} && "${END}" =~ ${TS_RE} ]] || die "times must be RFC 3339 UTC, e.g. 2026-11-22T10:00:00Z"
[[ "${START}" < "${END}" ]] || die "start must be before end"

for tool in kubectl python3 git; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
REPO_ROOT="$(git rev-parse --show-toplevel)"
DASH="${REPO_ROOT}/infra/charts/observability/files/dashboards/failover-overview.json"
OUT="${REPO_ROOT}/docs/evidence/${LABEL}/series"
[[ ! -e "${OUT}" ]] || die "${OUT#"${REPO_ROOT}/"} already exists"

WORK="$(umask 077 && mktemp -d)"
PF_PID=""
# shellcheck disable=SC2317  # called from the trap
cleanup() {
  if [[ -n "${PF_PID}" ]]; then kill "${PF_PID}" 2>/dev/null || true; wait "${PF_PID}" 2>/dev/null || true; fi
  rm -rf "${WORK}"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
echo "# prom-export.sh ${LABEL} ${START}..${END}, step ${STEP}, context $(kubectl config current-context)"

# A free local port: bind port 0, read it, release it.
PORT="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
kubectl -n monitoring port-forward pod/prometheus-0 "${PORT}:9090" --address 127.0.0.1 > "${WORK}/pf.log" 2>&1 &
PF_PID=$!
python3 -I - "${PORT}" "${PF_PID}" <<'PY' || { cat "${WORK}/pf.log" >&2; die "port-forward to monitoring/prometheus-0 did not become ready"; }
import os, sys, time, urllib.request
port, pid = sys.argv[1], int(sys.argv[2])
deadline = time.monotonic() + 30
while time.monotonic() < deadline:
    try:
        os.kill(pid, 0)
    except OSError:
        sys.exit(1)
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/-/ready", timeout=3) as r:
            if r.status == 200:
                sys.exit(0)
    except Exception:
        pass
    time.sleep(0.5)
sys.exit(1)
PY
echo "port-forward ready on 127.0.0.1:${PORT}"

mkdir -p "${OUT}"
python3 -I - "${PORT}" "${DASH}" "${OUT}" "${START}" "${END}" "${STEP}" "${LABEL}" <<'PY'
import json, re, sys, urllib.parse, urllib.request

port, dash, out, start, end, step, label = sys.argv[1:8]
d = json.load(open(dash, encoding="utf-8"))

def walk(panels):
    for p in panels:
        yield p
        yield from walk(p.get("panels", []))

queries = []
for p in walk(d.get("panels", [])):
    for t in p.get("targets") or []:
        if t.get("expr"):
            slug = re.sub(r"[^a-z0-9]+", "-", p.get("title", "").lower()).strip("-")
            queries.append((f"panel{p['id']:02d}-{t.get('refId', 'A')}-{slug}.json", str(p["id"]), t.get("refId", "A"), p.get("title", ""), t["expr"]))
for name in ("patroni_xlog_location", "patroni_xlog_replayed_location", "patroni_replica"):
    queries.append((f"raw-{name}.json", "-", "-", f"raw {name}", name))

failed = 0
neg_panel5 = None
rows = []
for fname, panel, ref, title, expr in queries:
    q = urllib.parse.urlencode({"query": expr, "start": start, "end": end, "step": step})
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/v1/query_range?{q}", timeout=60) as r:
            body = r.read()
        ans = json.loads(body)
    except Exception as e:  # HTTP error bodies carry Prometheus's error text
        body = getattr(e, "read", lambda: b"")() or str(e).encode()
        try:
            ans = json.loads(body)
        except Exception:
            ans = {"status": "error", "error": body.decode(errors="replace")}
    with open(f"{out}/{fname}", "wb") as fh:
        fh.write(json.dumps(ans, indent=1).encode())
    status = ans.get("status", "error")
    result = (ans.get("data") or {}).get("result") or []
    points = sum(len(s.get("values", [])) for s in result)
    if status != "success":
        failed += 1
    if panel == "5":
        neg_panel5 = sum(1 for s in result for _, v in s.get("values", []) if float(v) < 0)
    rows.append((fname, panel, ref, title, expr, status, len(result), points))
    warn = "" if result else "  WARNING: no series"
    err = "" if status == "success" else f"  ERROR: {ans.get('error', '')}"
    print(f"{fname}: {status}, {len(result)} series, {points} points{warn}{err}")

with open(f"{out}/index.tsv", "w", encoding="utf-8") as fh:
    fh.write(f"# prom-export.sh {label}: every panel query of failover-overview.json and three raw Patroni series\n")
    fh.write(f"# Prometheus /api/v1/query_range, step {step}, {start}..{end}, through a port-forward to monitoring/prometheus-0\n")
    fh.write("file\tpanel\trefId\ttitle\texpression\tstatus\tseries\tpoints\n")
    for r in rows:
        fh.write("\t".join(str(x) for x in r) + "\n")
none = [r[0] for r in rows if r[6] == 0]
print(f"queries {len(rows)}, failed {failed}, with no series {len(none)}" + (f" ({', '.join(none)})" if none else ""))
print(f"panel 5 (replica replay lag) negative points: {neg_panel5 if neg_panel5 is not None else 'panel 5 not found'}")
sys.exit(1 if failed else 0)
PY
echo "written: ${OUT#"${REPO_ROOT}/"}/ (index.tsv)"
