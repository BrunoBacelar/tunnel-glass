# Run inside an isolated macOS test account with temporary host trust.
import asyncio, asyncssh, tempfile, pathlib, subprocess, socket, os
class Server(asyncssh.SSHServer):
    def begin_auth(self, user): return True
    def public_key_auth_supported(self): return True
    def validate_public_key(self, user, key): return key == client.convert_to_public()
    def server_requested(self, host, port): return host == "127.0.0.1" and port > 1024
    def connection_requested(self, host, port, *args): return host == '127.0.0.1' and port == target
async def web(reader, writer):
    await reader.readuntil(b'\r\n\r\n')
    writer.write(b'HTTP/1.0 200 OK\r\nContent-Length: 3\r\n\r\nOK\n')
    await writer.drain()
    writer.close()
async def main():
    global client, target
    host = '127.0.0.1'
    client = asyncssh.generate_private_key('ssh-ed25519')
    client.write_private_key('client')
    os.chmod('client',0o600)
    key = asyncssh.generate_private_key('ssh-ed25519')
    http = await asyncio.start_server(web,host,0)
    target = http.sockets[0].getsockname()[1]
    server = await asyncssh.create_server(Server,host,0,server_host_keys=[key])
    port = server.get_port()
    pathlib.Path('known').write_bytes(f'[{host}]:{port} '.encode()+key.export_public_key())
    sockets = [socket.socket() for _ in range(4)]
    for s in sockets: s.bind((host,0))
    ports = [str(s.getsockname()[1]) for s in sockets]
    for s in sockets: s.close()
    process = await asyncio.create_subprocess_exec('./test',str(port),str(target),*ports)
    assert await process.wait() == 0
with tempfile.TemporaryDirectory() as d:
    subprocess.run(['swiftc','-DTEST_LOCAL','Sources/Engine.swift','Sources/Transport.swift','Tests/Integration.swift','-o',d+'/test'],check=True)
    os.chdir(d)
    asyncio.run(main())
