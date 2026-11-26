"""A stub of Patroni's REST interface for three members, each on its own
localhost port, sharing one cluster state. Enough of /cluster,
POST /switchover and DELETE /switchover for the client's tests."""

from __future__ import annotations

import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


class Cluster:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.leader = "patroni-2"
        self.timeline = 10
        self.states = {"patroni-0": "streaming", "patroni-1": "streaming"}
        self.scheduled: dict[str, Any] | None = None
        # How POST /switchover behaves: "switch" (202, then the leader changes
        # after `switch_after` /cluster reads), "pending" (202, stays scheduled),
        # "vanish" (202, the key is dropped, nothing changes), "slow-switch"
        # (answers 202 after `delay` s, the leader changes at once), "412", "503".
        self.mode = "switch"
        self.switch_after = 2
        self.delay = 0.0
        self.reads_since_post = 0
        self.posts: list[tuple[str, dict[str, Any]]] = []
        self.deletes: list[str] = []
        self.down: set[str] = set()      # members whose /cluster hangs
        self.hang_s = 3.0

    def body(self) -> dict[str, Any]:
        members = []
        for name in ("patroni-0", "patroni-1", "patroni-2"):
            if name == self.leader:
                members.append({"name": name, "role": "leader", "state": "running", "timeline": self.timeline})
            else:
                members.append({"name": name, "role": "replica", "state": self.states.get(name, "streaming"),
                                "timeline": self.timeline, "lag": 0, "replay_lag": 0})
        b: dict[str, Any] = {"members": members, "scope": "fyp-pg"}
        if self.scheduled:
            b["scheduled_switchover"] = self.scheduled
        return b

    def do_switch(self) -> None:
        new = next(m for m in ("patroni-0", "patroni-1") if self.states.get(m) == "streaming" and m != self.leader)
        self.states.pop(new, None)
        self.states[self.leader] = "streaming"
        self.leader, self.timeline, self.scheduled = new, self.timeline + 1, None


def handler_for(cluster: Cluster, member: str) -> type[BaseHTTPRequestHandler]:
    class H(BaseHTTPRequestHandler):
        def log_message(self, *_: Any) -> None:
            pass

        def reply(self, code: int, body: Any) -> None:
            raw = (json.dumps(body) if not isinstance(body, str) else body).encode()
            self.send_response(code)
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            try:
                self.wfile.write(raw)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def do_GET(self) -> None:
            if member in cluster.down:
                time.sleep(cluster.hang_s)
                return
            with cluster.lock:
                cluster.reads_since_post += 1
                if (cluster.mode == "switch" and cluster.scheduled and cluster.reads_since_post >= cluster.switch_after):
                    cluster.do_switch()
                body = cluster.body()
            self.reply(200, body)

        def do_POST(self) -> None:
            data = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            with cluster.lock:
                cluster.posts.append((member, data))
                cluster.reads_since_post = 0
                mode = cluster.mode
            if mode == "412":
                return self.reply(412, "leader name does not match")
            if mode == "503":
                return self.reply(503, "failed to write failover key into DCS")
            if mode == "slow-switch":
                with cluster.lock:
                    cluster.do_switch()
                time.sleep(cluster.delay)
                return self.reply(202, "Switchover scheduled")
            with cluster.lock:
                if mode in ("switch", "pending"):
                    cluster.scheduled = {"at": data["scheduled_at"], "from": data["leader"]}
            self.reply(202, "Switchover scheduled")

        def do_DELETE(self) -> None:
            with cluster.lock:
                cluster.deletes.append(member)
                had = cluster.scheduled is not None
                cluster.scheduled = None
            self.reply(200 if had else 404, "scheduled switchover deleted" if had else "no switchover is scheduled")

    return H


class Stub:
    def __init__(self) -> None:
        self.cluster = Cluster()
        self.servers = {}
        self.ports = {}
        for m in ("patroni-0", "patroni-1", "patroni-2"):
            srv = ThreadingHTTPServer(("127.0.0.1", 0), handler_for(self.cluster, m))
            srv.daemon_threads = True
            threading.Thread(target=srv.serve_forever, daemon=True).start()
            self.servers[m] = srv
            self.ports[m] = srv.server_address[1]

    def url_of(self, member: str) -> str:
        return f"http://127.0.0.1:{self.ports[member]}"

    def close(self) -> None:
        for s in self.servers.values():
            s.shutdown()
            s.server_close()
