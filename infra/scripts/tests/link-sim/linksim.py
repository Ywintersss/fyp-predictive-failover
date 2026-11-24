"""A slow-link simulator for the copy-out rehearsal (brief P5-S3 Section 10
correction 35.3). Python standard library only; no sudo, no tc.

    python3 -I linksim.py --listen PORT --upstream HOST:PORT --log FILE
        (--profile 21nov|slow|worst|open | --rate R --total A) [--cut 17]

The path is: client (kubectl with server http://127.0.0.1:PORT), then this
simulator, then `kubectl proxy` (which adds the credentials), then the API
server. For every TCP connection the simulator:
  - paces the bytes each way to R KB/s (KB = 1000 B);
  - paces the total over all connections to A KB/s, each way;
  - reads the first request's head: if it asks for an HTTP upgrade (exec,
    cp, attach and port-forward do: websocket or SPDY), the connection is
    closed 17 s after it was accepted; plain requests are never cut;
  - logs one line when the connection ends: path of the first request,
    upgrade yes or no, bytes client-to-server and server-to-client, seconds,
    cut yes or no.

Pacing: a per-connection clock and a shared clock per direction. Each slice
of at most 1024 bytes moves each clock forward by its bytes over the rate
(from now, if the clock is behind), and is sent when both clocks have
passed. So there is no burst allowance: a slice can be early by at most one
slice's time. Profile `open` paces nothing and cuts nothing (cache warm-up,
copying run folders in at full speed).

SIGTERM or SIGINT stops it; it writes a last line `linksim stopped`.
"""
import argparse
import asyncio
import signal
import sys
import time

PROFILES = {  # R per connection, A total, in KB/s each way
    "21nov": (6.0, 24.0),
    "slow": (1.5, 8.0),
    "worst": (0.75, 4.0),
    "open": (0.0, 0.0),
}
SLICE = 1024
HEAD_MAX = 65536


class Pace:
    """A clock for one rate: reserve(n) returns when n bytes may go."""

    def __init__(self, kbps):
        self.bps = kbps * 1000.0
        self.t = 0.0

    def reserve(self, n, now):
        if self.bps <= 0:
            return now
        self.t = max(self.t, now) + n / self.bps
        return self.t


class Sim:
    def __init__(self, a):
        self.a = a
        self.up_host, self.up_port = a.upstream.rsplit(":", 1)
        self.total = {"c2s": Pace(a.total), "s2c": Pace(a.total)}
        self.log = open(a.log, "a", buffering=1, encoding="utf-8")
        self.n = 0
        self.t0 = time.monotonic()

    def write(self, line):
        self.log.write(f"{time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())} {line}\n")

    async def pump(self, reader, writer, conn_pace, total_pace, counter, key, first=b""):
        loop = asyncio.get_running_loop()
        data = first
        while True:
            if not data:
                data = await reader.read(SLICE)
                if not data:
                    break
            for i in range(0, len(data), SLICE):
                part = data[i:i + SLICE]
                now = loop.time()
                at = max(conn_pace.reserve(len(part), now), total_pace.reserve(len(part), now))
                if at > now:
                    await asyncio.sleep(at - now)
                writer.write(part)
                await writer.drain()
                counter[key] += len(part)
            data = b""
        try:
            if writer.can_write_eof():
                writer.write_eof()
        except (OSError, RuntimeError):
            pass

    async def handle(self, creader, cwriter):
        self.n += 1
        cid = self.n
        opened = time.monotonic()
        counter = {"c2s": 0, "s2c": 0}
        head, path, upgrade, cut = b"", "-", False, False
        uwriter = None
        try:
            while b"\r\n\r\n" not in head and len(head) < HEAD_MAX:
                more = await creader.read(4096)
                if not more:
                    break
                head += more
            first_line = head.split(b"\r\n", 1)[0].decode(errors="replace")
            parts = first_line.split(" ")
            path = parts[1] if len(parts) > 1 else "-"
            headers = head.split(b"\r\n\r\n", 1)[0].lower()
            upgrade = b"\r\nupgrade:" in headers
            ureader, uwriter = await asyncio.open_connection(self.up_host, int(self.up_port))
            r, total = self.a.rate, self.total
            if self.a.plain_unpaced and not upgrade:
                # Diagnostic only: plain requests go at full speed.
                r, total = 0.0, {"c2s": Pace(0), "s2c": Pace(0)}
            t1 = asyncio.create_task(self.pump(creader, uwriter, Pace(r), total["c2s"], counter, "c2s", head))
            t2 = asyncio.create_task(self.pump(ureader, cwriter, Pace(r), total["s2c"], counter, "s2c"))
            both = asyncio.gather(t1, t2)
            # Retrieved here, so a cut (cancelled pumps) logs no warning.
            both.add_done_callback(lambda f: f.cancelled() or f.exception())
            if upgrade and self.a.cut > 0:
                try:
                    await asyncio.wait_for(asyncio.shield(both), timeout=self.a.cut - (time.monotonic() - opened))
                except asyncio.TimeoutError:
                    cut = True
                    t1.cancel()
                    t2.cancel()
            else:
                await both
        except (ConnectionError, OSError, asyncio.CancelledError) as e:
            if not isinstance(e, asyncio.CancelledError):
                path = path if path != "-" else f"(error {e})"
        finally:
            for w in (cwriter, uwriter):
                if w is not None:
                    try:
                        w.close()
                    except Exception:
                        pass
            self.write(f"conn={cid} path={path} upgrade={'yes' if upgrade else 'no'} "
                       f"bytes_c2s={counter['c2s']} bytes_s2c={counter['s2c']} "
                       f"seconds={time.monotonic() - opened:.2f} cut={'yes' if cut else 'no'}")

    async def main(self):
        server = await asyncio.start_server(self.handle, "127.0.0.1", self.a.listen)
        self.write(f"linksim listening 127.0.0.1:{self.a.listen} upstream {self.a.upstream} "
                   f"R={self.a.rate} KB/s per connection, A={self.a.total} KB/s total, each way; "
                   f"upgrade cut {self.a.cut} s; plain requests {'UNPACED (diagnostic)' if self.a.plain_unpaced else 'paced'}")
        stop = asyncio.Event()
        loop = asyncio.get_running_loop()
        for s in (signal.SIGTERM, signal.SIGINT):
            loop.add_signal_handler(s, stop.set)
        async with server:
            await stop.wait()
        self.write("linksim stopped")


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--listen", type=int, required=True)
    ap.add_argument("--upstream", required=True)
    ap.add_argument("--log", required=True)
    ap.add_argument("--profile", choices=sorted(PROFILES))
    ap.add_argument("--rate", type=float, help="R, KB/s per connection each way (0: unpaced)")
    ap.add_argument("--total", type=float, help="A, KB/s over all connections each way (0: unpaced)")
    ap.add_argument("--cut", type=float, default=17.0, help="seconds before an upgraded connection is closed (0: never)")
    ap.add_argument("--plain-unpaced", action="store_true",
                    help="diagnostic: pace and count only upgraded connections; plain requests at full speed")
    a = ap.parse_args(argv)
    if a.profile:
        a.rate, a.total = PROFILES[a.profile]
        if a.profile == "open":
            a.cut = 0.0
    if a.rate is None or a.total is None:
        ap.error("give --profile, or --rate and --total")
    asyncio.run(Sim(a).main())


if __name__ == "__main__":
    main(sys.argv[1:])
