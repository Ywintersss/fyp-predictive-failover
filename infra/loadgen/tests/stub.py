"""A tiny HTTP/1.1 server on 127.0.0.1 for the tests: keep-alive, a fixed reply
delay and a reply chosen per request by a function of (method, path)."""

import asyncio
import json
from collections.abc import Callable
from dataclasses import dataclass, field

Reply = tuple[int, dict]


def default_reply(method: str, path: str) -> Reply:
    if method == "POST":
        return 201, {"ok": True}
    return 200, {"ok": True}


@dataclass
class Stub:
    delay_s: float = 0.0
    reply: Callable[[str, str], Reply] = default_reply
    requests: list[tuple[str, str, dict[str, str]]] = field(default_factory=list)
    connections: int = 0
    server: asyncio.Server | None = None

    @property
    def port(self) -> int:
        assert self.server is not None
        return self.server.sockets[0].getsockname()[1]

    def url(self, path: str) -> str:
        return f"http://127.0.0.1:{self.port}{path}"

    async def __aenter__(self) -> "Stub":
        self.server = await asyncio.start_server(self._handle, "127.0.0.1", 0)
        return self

    async def __aexit__(self, *exc: object) -> None:
        assert self.server is not None
        self.server.close()
        self.server.close_clients()
        await self.server.wait_closed()

    async def _handle(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        self.connections += 1
        try:
            while True:
                try:
                    head = await reader.readuntil(b"\r\n\r\n")
                except (asyncio.IncompleteReadError, ConnectionError):
                    return
                lines = head.decode().split("\r\n")
                method, path, _ = lines[0].split(" ", 2)
                headers = {}
                for line in lines[1:]:
                    if ":" in line:
                        k, v = line.split(":", 1)
                        headers[k.strip().lower()] = v.strip()
                length = int(headers.get("content-length", "0"))
                if length:
                    await reader.readexactly(length)
                self.requests.append((method, path, headers))
                if self.delay_s:
                    await asyncio.sleep(self.delay_s)
                status, body = self.reply(method, path)
                data = json.dumps(body).encode()
                writer.write(
                    f"HTTP/1.1 {status} X\r\ncontent-type: application/json\r\n"
                    f"content-length: {len(data)}\r\n\r\n".encode() + data
                )
                await writer.drain()
        finally:
            writer.close()
