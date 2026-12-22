from pathlib import Path

# Run inside an isolated macOS test account with temporary host trust.
import asyncio, asyncssh, tempfile, pathlib, subprocess, socket, os, sys


class Server(asyncssh.SSHServer):
    def connection_made(self, conn):
        self.conn = conn

    def begin_auth(self, user):
        self.conn.send_auth_banner("Permission denied for unauthorised users.\n")
        return True

    def public_key_auth_supported(self):
        return True

    def validate_public_key(self, user, key):
        return user != "denied" and key == client.convert_to_public()

    async def server_requested(self, host, port):
        await asyncio.sleep(1.0)
        return host == "127.0.0.1" and port > 1024

    def connection_requested(self, host, port, *args):
        return host == "127.0.0.1" and port == target


async def web(reader, writer):
    await reader.readuntil(b"\r\n\r\n")
    writer.write(b"HTTP/1.0 200 OK\r\nContent-Length: 3\r\n\r\nOK\n")
    await writer.drain()
    writer.close()


writers = set()
mode = "on"


async def pipe(r, w):
    while True:
        data = await r.read(65536)
        if not data:
            break
        # "hold" delays the data, like a brief outage that TCP survives.
        while mode == "hold":
            await asyncio.sleep(0.025)
        if mode not in ("blackhole", "dark"):
            w.write(data)
            await w.drain()
    w.close()


async def proxy(r, w):
    if mode == "cut":
        w.close()
        return
    a, b = await asyncio.open_connection("127.0.0.1", port)
    writers.update([b, w])
    try:
        await asyncio.gather(pipe(r, b), pipe(a, w), return_exceptions=True)
    finally:
        writers.difference_update([b, w])
        w.close()
        b.close()


async def watch():
    # "dark" also refuses new connections, like a network that is really gone.
    global mode, relay
    while True:
        if Path("mode").exists():
            mode = Path("mode").read_text()
        if mode == "cut":
            for w in list(writers):
                w.close()
        if (mode in ("dark", "hold")) == (relay is not None):
            if relay:
                relay.close()
                relay = None
            else:
                relay = await asyncio.start_server(proxy, "127.0.0.1", via)
        await asyncio.sleep(0.025)


async def test():
    global target, client, port, relay, via
    host = "127.0.0.1"
    client = asyncssh.generate_private_key("ssh-ed25519")
    client.write_private_key("client")
    os.chmod("client", 0o600)
    key = asyncssh.generate_private_key("ssh-ed25519")
    http = await asyncio.start_server(web, host, 0)
    target = http.sockets[0].getsockname()[1]
    server = await asyncssh.create_server(Server, host, 0, server_host_keys=[key])
    port = server.get_port()
    relay = await asyncio.start_server(proxy, host, 0)
    via = relay.sockets[0].getsockname()[1]
    Path("known").write_bytes(
        b"".join(
            f"[{host}]:{x} ".encode() + key.export_public_key() for x in [port, via]
        )
    )
    sock = [socket.socket() for i in range(28)]
    for s in sock:
        s.bind((host, 0))
    ps = [str(s.getsockname()[1]) for s in sock]
    for s in sock:
        s.close()
    Path("test_config").write_text(
        f"Host fixedalias\n  HostName 127.0.0.1\n  LocalForward 127.0.0.1:{ps[0]} 127.0.0.1:{target}\n"
        f"Host remotealias\n  HostName 127.0.0.1\n  RemoteForward 127.0.0.1:{ps[2]} 127.0.0.1:{target}\n"
    )
    watcher = asyncio.create_task(watch())
    proc = await asyncio.create_subprocess_exec(
        "./probe", sys.argv[1], str(via), str(port), str(target), *ps
    )
    assert await proc.wait() == 0


with tempfile.TemporaryDirectory() as d:
    subprocess.run(["clang", "Tools/Guard.c", "-o", d + "/Guard"], check=True)
    subprocess.run(
        [
            "swiftc",
            "-DTEST_LOCAL",
            "Sources/Engine.swift",
            "Sources/Transport.swift",
            "Sources/Shared.swift",
            "Sources/Library.swift",
            "Tests/Recovery.swift",
            "-o",
            d + "/probe",
        ],
        check=True,
    )
    os.chdir(d)
    asyncio.run(test())
