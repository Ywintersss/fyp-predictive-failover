"""Chunked copy-out of files from a pod over `kubectl exec` (D247; brief P5-S3
Section 10 corrections 14, 34.1, 39.1 and 39.3), moved here unchanged in
method from loadgen-run.sh's fetch_run (brief P6 4.6 item 1) so that
cp-ctl.sh can fetch the control plane's evaluation log the same way.

    python3 -I copy_out.py NAMESPACE POD CONTAINER BASE_PATH DEST [FILE...]

Copies every regular file under BASE_PATH in the pod (or only the FILEs
named) into the directory DEST, through DEST.fetching, then checks every
file's size and sha256 against the pod. If DEST already exists (a --finish
after an earlier copy), it is kept only if every file matches the pod.
The pod needs sh, gzip, tail, head, wc and sha256sum.

Chunk sizing: every exec should end well inside the 17 s cut. A chunk is a
byte range of a file's gzip stream. Ranges wait in one queue (all files); a
worker takes the front range and fetches its first SIZE bytes, putting the
rest back at the front. SIZE starts at 32 KiB and never grows. A failed try
(cut, timeout, short read, kubectl error) sets SIZE to half the size it asked
for (never below 4 KiB); a slow success (over 10 s) keeps SIZE and is only
counted. A failed range goes back to the front and is retried at the SIZE of
that moment. 15 s per exec, 5 tries per range start, COPY_WORKERS workers
(1 to 8, default 4). COPY_EXEC_SPDY=1 runs every exec over SPDY
(KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false) instead of kubectl's default
websockets.

Exit: 0 copied and checked (or the earlier copy matches); non-zero otherwise,
with DEST absent or as it was.
"""
import collections, gzip, hashlib, os, subprocess, sys, threading, time

if len(sys.argv) < 6:
    sys.exit("usage: copy_out.py NAMESPACE POD CONTAINER BASE_PATH DEST [FILE...]")
ns, pod, container, base, dest = sys.argv[1:6]
only = sys.argv[6:]  # default: every file under BASE_PATH
CHUNK_MAX, CHUNK_MIN, SLOW_S, TRIES, TIMEOUT_S = 32768, 4096, 10.0, 5, 15
try:
    WORKERS = int(os.environ.get("COPY_WORKERS", "4"))
except ValueError:
    WORKERS = 0
if not 1 <= WORKERS <= 8:
    sys.exit(f"COPY_WORKERS must be 1 to 8, got {os.environ.get('COPY_WORKERS')!r}")
SPDY = os.environ.get("COPY_EXEC_SPDY", "0") or "0"
if SPDY not in ("0", "1"):
    sys.exit(f"COPY_EXEC_SPDY must be 0 or 1, got {SPDY!r}")
ENV = dict(os.environ)
if SPDY == "1":
    ENV["KUBECTL_REMOTE_COMMAND_WEBSOCKETS"] = "false"
PROTO = "spdy" if SPDY == "1" else "websockets"
retries = 0
print(f"   copy-out over kubectl exec, protocol {PROTO}, {WORKERS} workers", flush=True)

def kexec(script, *args, binary=False):
    cmd = ["kubectl", "-n", ns, "exec", "-c", container, pod, "--", "sh", "-c", script, "sh", *args]
    try:
        r = subprocess.run(cmd, capture_output=True, timeout=TIMEOUT_S, env=ENV)
    except subprocess.TimeoutExpired:
        raise RuntimeError(f"timeout {TIMEOUT_S} s")
    if r.returncode != 0:
        raise RuntimeError(f"exit {r.returncode}: {r.stderr.decode(errors='replace').strip()[-200:]}")
    return r.stdout if binary else r.stdout.decode()

def tried(what, fn):
    global retries
    for n in range(1, TRIES + 1):
        try:
            return fn()
        except Exception as e:
            if n == TRIES:
                raise RuntimeError(f"{what}: {TRIES} attempts failed, last: {e}")
            retries += 1
            print(f"   retry {n}/{TRIES - 1} {what}: {str(e)[:160]}", flush=True)
            time.sleep(1)

t0 = time.monotonic()
reuse = os.path.isdir(dest)
listing = tried("list", lambda: kexec('cd "$1" && for f in *; do [ -f "$f" ] && printf "%s %s %s %s\n" "$f" "$(wc -c < "$f")" "$(sha256sum < "$f" | cut -d" " -f1)" "$(gzip -nc "$f" | wc -c)"; done', base))
files = [l.split() for l in listing.splitlines() if l.strip()]
if only:
    missing = sorted(set(only) - {f[0] for f in files})
    if missing:
        sys.exit(f"not in {base}: {' '.join(missing)}")
    files = [f for f in files if f[0] in only]
if not files:
    sys.exit(f"no files in {base}")
if reuse:  # --finish after an earlier copy: keep it only if it matches the pod
    for name, size, sha, _ in files:
        path = os.path.join(dest, name)
        h = hashlib.sha256(open(path, "rb").read()).hexdigest() if os.path.isfile(path) else "missing"
        if h != sha or os.path.getsize(path) != int(size):
            sys.exit(f"{dest} exists and {name} does not match the pod ({h[:16]} vs {sha[:16]})")
        print(f"   {name}: already copied, {size} bytes, sha256 {sha[:16]} matches the pod", flush=True)
    sys.exit(0)
tmp = dest + ".fetching"
os.makedirs(tmp)
info = {name: (int(size), sha, int(gzsize)) for name, size, sha, gzsize in files}
total_gz = sum(g for _, _, g in info.values())
queue = collections.deque((name, 0, g) for name, (_, _, g) in info.items() if g > 0)
parts = {name: {} for name in info}   # name -> {start: bytes}
tries = collections.Counter()         # (name, start) -> failed tries
lock = threading.Condition()
st = {"size": CHUNK_MAX, "busy": 0, "error": None, "done_bytes": 0, "chunks": 0, "slow": 0, "next_report": time.monotonic() + 60}

def shrink(asked, why):
    # Half the size this chunk asked for, never below the floor and never
    # above the current size (another worker may have halved already).
    new = max(CHUNK_MIN, min(st["size"], asked // 2))
    if new < st["size"]:
        print(f"   chunk size {st['size']} -> {new} bytes ({why})", flush=True)
        st["size"] = new

def worker():
    global retries
    while True:
        with lock:
            while not queue and st["busy"] and st["error"] is None:
                lock.wait()
            if st["error"] is not None or not queue:
                return
            name, start, end = queue.popleft()
            asked = st["size"]
            stop = min(end, start + asked)
            if stop < end:
                queue.appendleft((name, stop, end))
            st["busy"] += 1
        want = stop - start
        t = time.monotonic()
        try:
            b = kexec('gzip -nc "$1" | tail -c +"$2" | head -c "$3"', f"{base}/{name}", str(start + 1), str(want), binary=True)
            if len(b) != want:
                raise RuntimeError(f"short chunk: {len(b)} of {want} bytes")
            err = None
        except Exception as e:
            err = e
        dt = time.monotonic() - t
        with lock:
            st["busy"] -= 1
            if err is None:
                parts[name][start] = b
                st["done_bytes"] += want
                st["chunks"] += 1
                if dt > SLOW_S:   # counted only: a slow success keeps SIZE (39.1)
                    st["slow"] += 1
                if time.monotonic() >= st["next_report"]:
                    st["next_report"] += 60
                    print(f"   progress: {st['done_bytes']} of {total_gz} bytes gzipped after {time.monotonic() - t0:.0f} s, chunk size {st['size']}", flush=True)
            else:
                tries[(name, start)] += 1
                n = tries[(name, start)]
                if n >= TRIES:
                    st["error"] = f"{name} bytes {start}-{stop}: {TRIES} attempts failed, last: {err}"
                else:
                    retries += 1
                    print(f"   retry {n}/{TRIES - 1} {name} bytes {start}-{stop} after {dt:.1f} s: {str(err)[:160]}", flush=True)
                    shrink(asked, f"{name} bytes {start}-{stop} failed")
                    queue.appendleft((name, start, stop))
            lock.notify_all()
        if err is not None:
            time.sleep(1)

threads = [threading.Thread(target=worker, daemon=True) for _ in range(WORKERS)]
for th in threads:
    th.start()
for th in threads:
    th.join()
if st["error"] is not None:
    sys.exit(st["error"])
for name, (size, sha, gzsize) in info.items():
    got_parts, pos = parts[name], 0
    for start in sorted(got_parts):
        if start != pos:
            sys.exit(f"{name}: gap in the fetched ranges at byte {pos}")
        pos += len(got_parts[start])
    if pos != gzsize:
        sys.exit(f"{name}: fetched {pos} of {gzsize} gzipped bytes")
    raw = gzip.decompress(b"".join(got_parts[s] for s in sorted(got_parts)))
    got = hashlib.sha256(raw).hexdigest()
    if len(raw) != size or got != sha:
        sys.exit(f"{name}: {len(raw)} bytes sha256 {got[:16]}, pod has {size} bytes sha256 {sha[:16]}")
    with open(os.path.join(tmp, name), "wb") as fh:
        fh.write(raw)
    print(f"   {name}: {size} bytes ({gzsize} gzipped, {len(got_parts)} chunks), sha256 {sha[:16]} matches the pod", flush=True)
os.rename(tmp, dest)
el = time.monotonic() - t0
print(f"   fetched {len(files)} files, {total_gz} bytes gzipped, in {el:.1f} s = {total_gz / max(el, 0.001):.0f} bytes/s; "
      f"{st['chunks']} chunks, {WORKERS} workers, protocol {PROTO}, final chunk size {st['size']} bytes, {st['slow']} slow chunks, {retries} retries", flush=True)
