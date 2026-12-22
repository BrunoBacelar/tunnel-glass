"""Run after build.sh. Exercise parent loss using only the bundled helpers."""

import os
from pathlib import Path
import socket
import subprocess
import sys
import time
import tempfile

helpers = Path("build/Tunnel Glass.app/Contents/MacOS").resolve()


def orphan(args, folder):
    # This disposable process stands in for the GUI or SSH parent.
    return subprocess.Popen(
        [
            sys.executable,
            "-c",
            "import subprocess,time,sys; p=subprocess.Popen(sys.argv[1:]); time.sleep(10)",
            *args,
        ],
        env=dict(os.environ, TG_FOLDER=str(folder), TG_HOST="Teste local"),
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


with tempfile.TemporaryDirectory() as d, socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    sock.listen()
    sock.settimeout(6)
    parent = orphan(
        [
            helpers / "Guard",
            "-F",
            "/dev/null",
            "-N",
            "-oBatchMode=yes",
            "-p",
            str(sock.getsockname()[1]),
            "127.0.0.1",
        ],
        d,
    )
    with sock.accept()[0] as client:
        client.settimeout(4)
        assert client.recv(4096).startswith(b"SSH-")
        parent.kill()
        parent.wait()
        assert client.recv(4096) == b""
        print("Guard parent loss PASS")
if "--ask" in sys.argv:
    with tempfile.TemporaryDirectory() as d:
        parent = orphan(
            [helpers / "Ask", "Teste automático de encerramento. Não introduza dados."],
            d,
        )
        marker = Path(d) / "asking"
        for _ in range(60):
            if marker.exists():
                break
            time.sleep(0.1)
        pid = int(marker.read_text())
        time.sleep(0.7)
        parent.terminate()
        parent.wait()
        for _ in range(20):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                break
            time.sleep(0.1)
        else:
            raise AssertionError("Ask orphaned")
        print("Modal prompt parent loss PASS")
