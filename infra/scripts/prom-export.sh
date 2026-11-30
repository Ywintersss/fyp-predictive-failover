#!/usr/bin/env bash
# Exports the dashboard's series from Prometheus over one window (brief P5-S2
# 4.10), as step 7's c18-dashboard-series/ was done by hand.
#
#   1. A port-forward to monitoring/prometheus-0 on a free local port, stopped
#      on every exit path; if it drops, it is restarted and the query retried,
#      at most 3 times per query, each retry printed.
#   2. /api/v1/query_range, step 5 s, start..end, for every panel query in
#      infra/charts/observability/files/dashboards/failover-overview.json and
#      for the raw series patroni_xlog_location, patroni_xlog_replayed_location,
#      patroni_replica, fyp_cp_score, fyp_cp_threshold, fyp_cp_signal,
#      fyp_cp_armed and fyp_pg_replication_replay_lag_seconds; and, for
#      /api/transfers on the transaction service, the control plane's
#      write_mean (sum(rate(_sum[30s])) / sum(rate(_count[30s])), D305) and
#      the raw wallet_request_seconds_sum and _count (correction 34).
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
# shellcheck disable=SC2317  # called from the trap
cleanup() { rm -rf "${WORK}"; }
trap cleanup EXIT
trap 'exit 130' INT TERM
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
echo "# prom-export.sh ${LABEL} ${START}..${END}, step ${STEP}, context $(kubectl config current-context)"

# The port-forward is owned by the python below: it starts it on a free local
# port, waits for /-/ready, and stops it on every exit path (try/finally, and
# SIGTERM/SIGINT become exceptions). If a query fails because the forward
# dropped (connection refused, reset or timed out, or the kubectl process
# exited), it restarts the forward and retries that query, at most 3 times,
# and prints every retry (P5-S2 Phase B, user instruction for item 5).
mkdir -p "${OUT}"
python3 -I - "${DASH}" "${OUT}" "${START}" "${END}" "${STEP}" "${LABEL}" "${WORK}/pf.log" <<'PY'
import json, os, re, signal, socket, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

dash, out, start, end, step, label, pf_log = sys.argv[1:8]
MAX_RETRIES = 3
d = json.load(open(dash, encoding="utf-8"))

def on_signal(signum, frame):
    raise KeyboardInterrupt
signal.signal(signal.SIGTERM, on_signal)

class Forward:
    def __init__(self):
        self.proc, self.port, self.starts = None, None, 0

    def start(self):
        self.stop()
        s = socket.socket(); s.bind(("127.0.0.1", 0)); self.port = s.getsockname()[1]; s.close()
        self.starts += 1
        log = open(pf_log, "a")
        self.proc = subprocess.Popen(["kubectl", "-n", "monitoring", "port-forward", "pod/prometheus-0",
                                      f"{self.port}:9090", "--address", "127.0.0.1"],
                                     stdout=log, stderr=log, stdin=subprocess.DEVNULL)
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            if self.proc.poll() is not None:
                break
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/-/ready", timeout=3) as r:
                    if r.status == 200:
                        print(f"port-forward {self.starts} ready on 127.0.0.1:{self.port}", flush=True)
                        return True
            except Exception:
                pass
            time.sleep(0.5)
        print(f"port-forward {self.starts} did not become ready", flush=True)
        return False

    def alive(self):
        return self.proc is not None and self.proc.poll() is None

    def stop(self):
        if self.proc is not None and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill(); self.proc.wait()
        self.proc = None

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
for name in ("patroni_xlog_location", "patroni_xlog_replayed_location", "patroni_replica",
             # The control plane and the leader's own lag (brief P6 4.4 item 5).
             "fyp_cp_score", "fyp_cp_threshold", "fyp_cp_signal", "fyp_cp_armed",
             "fyp_pg_replication_replay_lag_seconds"):
    queries.append((f"raw-{name}.json", "-", "-", f"raw {name}", name))
# The control plane's write_mean (D305, P6 corrections 32 and 34), as
# fyp_control_plane/signals.py has it, and the raw _sum and _count it divides.
WRITE_SEL = 'job="wallet",service="transaction",route="/api/transfers"'
queries.append(("signal-write_mean.json", "-", "-", "write_mean",
                f"sum(rate(wallet_request_seconds_sum{{{WRITE_SEL}}}[30s]))"
                f" / sum(rate(wallet_request_seconds_count{{{WRITE_SEL}}}[30s]))"))
for name in ("wallet_request_seconds_sum", "wallet_request_seconds_count"):
    queries.append((f"raw-{name}-transfers.json", "-", "-", f"raw {name} /api/transfers", f"{name}{{{WRITE_SEL}}}"))

PROXY_PATH = "/api/v1/namespaces/monitoring/pods/prometheus-0:9090/proxy/api/v1/query_range"

def via_proxy(q):
    """The query as a plain GET through the API server's pod proxy (correction 15)."""
    for n in range(1, MAX_RETRIES + 2):
        r = subprocess.run(["kubectl", "get", "--raw", f"{PROXY_PATH}?{q}", "--request-timeout=60s"],
                           capture_output=True, timeout=90)
        if r.returncode == 0:
            try:
                return json.loads(r.stdout), n - 1
            except json.JSONDecodeError as e:
                err = f"unreadable answer: {e}"
        else:
            err = r.stderr.decode(errors="replace").strip()[-300:]
        if n <= MAX_RETRIES:
            print(f"RETRY {n}/{MAX_RETRIES} (pod proxy): {err}", flush=True)
    return {"status": "error", "error": f"pod proxy: no answer after {MAX_RETRIES} retries: {err}"}, MAX_RETRIES

fwd = Forward()
failed = 0
retries_total = 0
neg_panel5 = None
rows = []
# Correction 15: if the port-forward fails twice before the first query is
# answered (two failed starts, or the first query failing twice), every query
# goes as a plain GET through the API server's pod proxy instead. PROM_EXPORT_VIA=proxy in
# the environment starts there.
via = "pod-proxy" if os.environ.get("PROM_EXPORT_VIA") == "proxy" else "port-forward"
try:
    if via == "port-forward" and not fwd.start() and not fwd.start():
        print("port-forward failed twice before the first query: switching to the pod proxy (correction 15)", flush=True)
        via = "pod-proxy"
    for qi, (fname, panel, ref, title, expr) in enumerate(queries):
        q = urllib.parse.urlencode({"query": expr, "start": start, "end": end, "step": step})
        attempt = 0
        while via == "pod-proxy":
            ans, n = via_proxy(q)
            retries_total += n
            break
        while via == "port-forward":
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{fwd.port}/api/v1/query_range?{q}", timeout=60) as r:
                    ans = json.loads(r.read())
                break
            except urllib.error.HTTPError as e:  # Prometheus answered: an error, not a dropped forward
                body = e.read()
                try:
                    ans = json.loads(body)
                except Exception:
                    ans = {"status": "error", "error": body.decode(errors="replace")}
                break
            except (urllib.error.URLError, ConnectionError, socket.timeout, TimeoutError, json.JSONDecodeError) as e:
                if attempt >= MAX_RETRIES:
                    ans = {"status": "error", "error": f"no answer after {MAX_RETRIES} retries: {e}"}
                    break
                attempt += 1
                retries_total += 1
                if qi == 0 and attempt >= 2:
                    print(f"RETRY {attempt}/{MAX_RETRIES} for {fname}: {e!r}; the first query failed twice through the "
                          "port-forward: switching to the pod proxy (correction 15)", flush=True)
                    fwd.stop()
                    via = "pod-proxy"
                    ans, n = via_proxy(q)
                    retries_total += n
                    break
                print(f"RETRY {attempt}/{MAX_RETRIES} for {fname}: {e!r}; port-forward "
                      f"{'alive' if fwd.alive() else 'exited'}; restarting it", flush=True)
                fwd.start()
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
        print(f"{fname}: {status}, {len(result)} series, {points} points{warn}{err}", flush=True)
finally:
    fwd.stop()

with open(f"{out}/index.tsv", "w", encoding="utf-8") as fh:
    fh.write(f"# prom-export.sh {label}: every panel query of failover-overview.json, the raw series and write_mean\n")
    fh.write(f"# Prometheus /api/v1/query_range, step {step}, {start}..{end}, through a port-forward to monitoring/prometheus-0"
             f" (started {fwd.starts} time(s), {retries_total} query retries; final path: {via})\n")
    fh.write("file\tpanel\trefId\ttitle\texpression\tstatus\tseries\tpoints\n")
    for r in rows:
        fh.write("\t".join(str(x) for x in r) + "\n")
none = [r[0] for r in rows if r[6] == 0]
print(f"queries {len(rows)}, failed {failed}, with no series {len(none)}" + (f" ({', '.join(none)})" if none else ""))
print(f"port-forward starts {fwd.starts}, query retries {retries_total}, final path {via}")
print(f"panel 5 (replica replay lag) negative points: {neg_panel5 if neg_panel5 is not None else 'panel 5 not found'}")
sys.exit(1 if failed else 0)
PY
echo "written: ${OUT#"${REPO_ROOT}/"}/ (index.tsv)"
