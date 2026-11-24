#!/usr/bin/env bash
# Measures the laptop-to-cluster link the way the session's reads use it
# (brief P5-S3 Section 10 corrections 33 and 34.4). Advisory only: it always
# exits 0, whatever it finds.
#
#   1. GET: one timed `kubectl get --raw /openapi/v3/api/v1` (about 1.6 MB,
#      sent uncompressed), request timeout 120 s, as bootstrap-eks.sh's step 1
#      probe (correction 30). A plain GET is not cut at 17 s.
#   2. Tools: one short exec into experiment/loadgen-0 (container loadgen)
#      that checks sh, gzip, head, tail and a readable /dev/urandom. If any is
#      missing, the exec figures are skipped.
#   3. EXEC: one exec stream, then 4 at once. Each reads 32 KiB of
#      incompressible data through the copy-out's read path (`kubectl exec
#      ... -- sh -c '... | gzip -nc | tail -c +1 | head -c 32768'`), under a
#      20 s limit. An exec stream is cut after about 17 s on the EKS link
#      (item 97), so a stream that ends early still counts: its rate is the
#      bytes it got over its own time.
#      A stream's rate is its bytes after the first read over the time from
#      its first byte to its last (the stream rate, comparable with a link's
#      per-stream limit). The time to the first byte (kubectl start, the pod
#      GET, the upgrade) is printed beside it. If a stream lasted under 1 s
#      from first to last byte, its rate is bytes over the whole exec instead.
#      The 4-stream figure is the sum of the four streams' rates.
#      Both sets run twice: over websockets (kubectl's default) and over SPDY
#      (KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false), each stream with its end
#      reason (correction 39.3).
#   4. Estimate with setup (correction 39.2): T = the 1-stream time to first
#      byte, r = its stream rate; chunk S = the largest of 32, 16, 8, 4 KiB with
#      T + S/r <= 12 s; total = min(W * S / (T + S/r), the 4-stream rate).
#   5. RECOMMEND: COPY_EXEC_SPDY=1 when SPDY's 4-stream rate is at least 1.2
#      times websockets'; COPY_WORKERS=6 when the chosen protocol's 4-stream
#      rate is at least 3.5 times its 1-stream rate, else 4 (correction 39.4).
#
# Prints
#   LINK PROBE: GET <x> KB/s; EXEC 1 stream <y> KB/s, 4 streams <z> KB/s together
#   LINK PROBE SPDY: EXEC 1 stream <y> KB/s, 4 streams <z> KB/s together
#   COPY-OUT ESTIMATE: <m> min per candidate
#   COPY-OUT ESTIMATE (with setup): <m> min per candidate, chunk <S>, workers <W>
#   RECOMMEND: COPY_WORKERS=<4|6>
#   RECOMMEND: COPY_EXEC_SPDY=<0|1>
# where the first estimate's m = 4.6 MB (gzipped copy-outs of one candidate: a 600 s steady run
# and three 300 s crash runs) / z. KB = 1000 B. A GET that hits its 120 s
# timeout prints "below 13 KB/s (timed out)" (1.6 MB / 120 s). The whole
# output also goes to docs/evidence/${EV_DIR_NAME:-p5-s3}/link-probe-<utc>.txt.
#
# Kubeconfig: uses KUBECONFIG if set, otherwise a private kubeconfig for kind
# cluster `fyp`. On EKS run it only through eks-run.sh (FYP_TARGET=eks); with
# FYP_TARGET=eks the API server must be an EKS endpoint, and without it must
# not be one (as node-clock-check.sh). Those two refusals are the only
# non-zero exits.
#
# Usage: infra/scripts/link-probe.sh
set -uo pipefail

CLUSTER="fyp"
NS="experiment"
POD="loadgen-0"
GET_PATH=/openapi/v3/api/v1
GET_TIMEOUT_S=120
PROBE_BYTES=32768
EXEC_LIMIT_S=20
CANDIDATE_GZ_BYTES=4600000
WARN_KBPS=100

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
[[ $# -eq 0 ]] || { echo "usage: $0" >&2; exit 2; }
for tool in kubectl python3 git; do
  command -v "${tool}" >/dev/null || die "${tool} not found on PATH"
done
EKS=false; [[ "${FYP_TARGET:-}" == eks ]] && EKS=true

REPO_ROOT="$(git rev-parse --show-toplevel)"
EV_DIR="${REPO_ROOT}/docs/evidence/${EV_DIR_NAME:-p5-s3}"
mkdir -p "${EV_DIR}"
OUT="${EV_DIR}/link-probe-$(date -u +%Y%m%dT%H%M%SZ).txt"

WORK="$(umask 077 && mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
if [[ -z "${KUBECONFIG:-}" ]]; then
  command -v kind >/dev/null || die "kind not found on PATH (or set KUBECONFIG)"
  kind get kubeconfig --name "${CLUSTER}" > "${WORK}/kubeconfig" || die "no kubeconfig for kind cluster ${CLUSTER}"
  export KUBECONFIG="${WORK}/kubeconfig"
fi
SERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)" || SERVER=""
EKS_SERVER_RE='^https://[A-Za-z0-9.-]+\.eks\.amazonaws\.com(:443)?/?$'
if [[ "${EKS}" == true ]]; then
  [[ "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "FYP_TARGET=eks but the API server (${SERVER:-none}) is not an EKS endpoint"
else
  [[ ! "${SERVER}" =~ ${EKS_SERVER_RE} ]] || die "the API server ${SERVER} is an EKS endpoint: run this through eks-run.sh"
fi

exec > >(tee "${OUT}") 2>&1
echo "link-probe.sh $(date -u +%FT%TZ) server ${SERVER}"

python3 -I - "${NS}" "${POD}" "${GET_PATH}" "${GET_TIMEOUT_S}" "${PROBE_BYTES}" "${EXEC_LIMIT_S}" \
  "${CANDIDATE_GZ_BYTES}" "${WARN_KBPS}" <<'PY'
import os, subprocess, sys, threading, time

ns, pod, get_path = sys.argv[1:4]
get_timeout, nbytes, limit, cand, warn = (int(x) for x in sys.argv[4:9])

def kb(rate):
    return f"{rate / 1000:.1f}"

# 1. GET
t = time.monotonic()
try:
    r = subprocess.run(["kubectl", "get", "--raw", get_path, f"--request-timeout={get_timeout}s"],
                       capture_output=True, timeout=get_timeout + 15)
    rc, body, err = r.returncode, r.stdout, r.stderr.decode(errors="replace").strip()
except subprocess.TimeoutExpired:
    rc, body, err = -1, b"", "killed after the request timeout"
dt = time.monotonic() - t
timed_out = rc != 0 and (dt >= get_timeout - 5 or "Timeout" in err or "deadline exceeded" in err or "timed out" in err)
if rc == 0:
    get_fig = kb(len(body) / max(dt, 0.01)) + " KB/s"
    print(f"GET {get_path}: {len(body)} bytes in {dt:.2f} s monotonic = {get_fig}")
    get_slow = len(body) / max(dt, 0.01) < warn * 1000
elif timed_out:
    get_fig = f"below {1600000 // get_timeout // 1000} KB/s (timed out)"
    print(f"GET {get_path}: timed out after {dt:.2f} s ({err.splitlines()[0] if err else 'no message'})")
    get_slow = True
else:
    get_fig = "failed"
    print(f"GET {get_path}: failed after {dt:.2f} s, exit {rc} ({err.splitlines()[0] if err else 'no message'})")
    get_slow = True

# 2. tools
tools_ok, tools_msg = False, ""
try:
    r = subprocess.run(["kubectl", "-n", ns, "exec", "-c", "loadgen", pod, "--", "sh", "-c",
                        'for t in gzip head tail; do command -v "$t" >/dev/null || echo "missing $t"; done; '
                        '[ -r /dev/urandom ] || echo "missing /dev/urandom"; echo tools-done'],
                       capture_output=True, timeout=limit)
    out = r.stdout.decode(errors="replace")
    missing = [l for l in out.splitlines() if l.startswith("missing")]
    tools_ok = r.returncode == 0 and "tools-done" in out and not missing
    tools_msg = "OK (sh, gzip, head, tail, /dev/urandom)" if tools_ok else \
        (", ".join(missing) or f"exit {r.returncode}: {r.stderr.decode(errors='replace').strip()[-160:]}")
except subprocess.TimeoutExpired:
    tools_msg = f"the tools exec did not finish in {limit} s"
print(f"TOOLS in {ns}/{pod}: {tools_msg}")

# 3. EXEC streams, over websockets (kubectl's default) and over SPDY
SCRIPT = 'head -c "$(($1 + 4096))" /dev/urandom | gzip -nc | tail -c +1 | head -c "$1"'
PROTOS = (("websockets", {}), ("spdy", {"KUBECTL_REMOTE_COMMAND_WEBSOCKETS": "false"}))

def stream(res, extra_env):
    env = dict(os.environ, **extra_env)
    t0 = time.monotonic()
    first = last = None
    total = first_len = 0
    p = subprocess.Popen(["kubectl", "-n", ns, "exec", "-c", "loadgen", pod, "--", "sh", "-c", SCRIPT, "sh", str(nbytes)],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
    killed = []
    killer = threading.Timer(limit, lambda: (killed.append(1), p.kill()))
    killer.start()
    while True:
        b = os.read(p.stdout.fileno(), 65536)
        if not b:
            break
        now = time.monotonic()
        if first is None:
            first, first_len = now, len(b)
        last = now
        total += len(b)
    rc = p.wait()
    killer.cancel()
    end = time.monotonic()
    err = p.stderr.read().decode(errors="replace").strip()
    if first is not None and last - first >= 1.0:
        rate, how = (total - first_len) / (last - first), "first to last byte"
    else:
        rate, how = total / max(end - t0, 0.01), "whole exec"
    if total == nbytes and rc == 0:
        reason = "complete"
    elif killed:
        reason = f"killed at the {limit} s limit"
    else:
        reason = f"closed early after {end - t0:.2f} s, exit {rc}" + (f" ({err.splitlines()[-1][:120]})" if err else "")
    res.update(bytes=total, rc=rc, secs=end - t0, ttfb=(first - t0) if first else None, rate=rate, how=how,
               complete=reason == "complete", reason=reason)

def show(label, res):
    ttfb = f"{res['ttfb']:.2f} s" if res["ttfb"] is not None else "none"
    print(f"   {label}: {res['bytes']} of {nbytes} bytes in {res['secs']:.2f} s, first byte after {ttfb}, "
          f"{kb(res['rate'])} KB/s ({res['how']}), end: {res['reason']}")

SIZES = (32768, 16384, 8192, 4096)
FIT_S = 12.0

def estimate(T, r, z4, W):
    """Correction 39.2: chunk S = the largest size with T + S/r <= 12 s; the
    total rate = min(W * S / (T + S/r), the measured 4-stream rate)."""
    if not r or T is None:
        return None
    fits = [S for S in SIZES if T + S / r <= FIT_S]
    S = fits[0] if fits else SIZES[-1]
    per = T + S / r
    total = min(W * S / per, z4) if z4 else W * S / per
    return dict(S=S, W=W, fits=bool(fits), per=per, total=total, minutes=cand / total / 60)

fig = {}
if tools_ok:
    for proto, extra in PROTOS:
        one = {}
        stream(one, extra)
        print(f"EXEC {proto}, 1 stream:")
        show("stream 1", one)
        four = [{} for _ in range(4)]
        th = [threading.Thread(target=stream, args=(r, extra)) for r in four]
        for x in th:
            x.start()
        for x in th:
            x.join()
        print(f"EXEC {proto}, 4 streams at once:")
        for i, r in enumerate(four, 1):
            show(f"stream {i}", r)
        starts = [r["ttfb"] for r in four if r["ttfb"] is not None]
        if starts:
            print(f"   first bytes spread over {max(starts) - min(starts):.2f} s; the together figure is the sum of the four rates")
        fig[proto] = dict(y=one["rate"] if one["bytes"] else 0.0, T=one["ttfb"],
                          z=sum(r["rate"] for r in four if r["bytes"]))

def f2(proto, key):
    return kb(fig[proto][key]) if proto in fig else "n/a"

print(f"LINK PROBE: GET {get_fig}; EXEC 1 stream {f2('websockets', 'y')} KB/s, 4 streams {f2('websockets', 'z')} KB/s together")
print(f"LINK PROBE SPDY: EXEC 1 stream {f2('spdy', 'y')} KB/s, 4 streams {f2('spdy', 'z')} KB/s together")
zws = fig.get("websockets", {}).get("z")
if zws:
    print(f"COPY-OUT ESTIMATE: {cand / zws / 60:.1f} min per candidate ({cand} bytes gzipped at {kb(zws)} KB/s, websockets, no setup)")
else:
    print("COPY-OUT ESTIMATE: n/a (no exec figure)")
if fig:
    zsp = fig.get("spdy", {}).get("z") or 0.0
    proto = "spdy" if zws is not None and zsp >= 1.2 * zws and zsp > 0 else "websockets"
    f = fig[proto]
    W = 6 if f["y"] and f["z"] >= 3.5 * f["y"] else 4
    for p_, g in fig.items():
        for w in (4, 6):
            e = estimate(g["T"], g["y"], g["z"], w)
            if e:
                print(f"   with setup, {p_}, {w} workers: T {g['T']:.2f} s, r {kb(g['y'])} KB/s, chunk {e['S']} "
                      f"({e['per']:.1f} s per chunk{'' if e['fits'] else ', NO SIZE FITS 12 s'}), "
                      f"{kb(e['total'])} KB/s, {e['minutes']:.1f} min per candidate")
    e = estimate(f["T"], f["y"], f["z"], W)
    if e:
        print(f"COPY-OUT ESTIMATE (with setup): {e['minutes']:.1f} min per candidate, chunk {e['S']}, workers {W}")
        print(f"   (protocol {proto}; {e['per']:.1f} s per chunk; {kb(e['total'])} KB/s together"
              f"{'' if e['fits'] else '; no chunk size fits 12 s, chunks at 4096 will be near the 15 s timeout'})")
        if e["minutes"] > 25.6:
            print("LINK WARNING: the estimate with setup is above 25.6 min per candidate (correction 41.4: start no candidate).")
    else:
        print("COPY-OUT ESTIMATE (with setup): n/a (no 1-stream first byte)")
    print(f"RECOMMEND: COPY_WORKERS={W}")
    print(f"RECOMMEND: COPY_EXEC_SPDY={'1' if proto == 'spdy' else '0'}"
          f"{'' if proto == 'spdy' else ' (websockets: SPDY not 20% faster on 4 streams)'}")
    if f["z"] < 3000:
        print("LINK WARNING: the 4-stream exec rate is below 3 KB/s (correction 36.2: start no candidate).")
if get_slow:
    print(f"LINK WARNING: the GET is below {warn} KB/s or did not finish. Copy-outs (chunked kubectl exec), "
          "log reads and prom-export.sh will be slow; leave extra time before eks-down.sh.")
print("Advisory only: link-probe.sh always exits 0.")
PY
echo "Evidence: ${OUT#"${REPO_ROOT}/"}"
exit 0
