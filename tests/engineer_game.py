"""Exercise independent crafting, chest priority, remote work and combat isolation."""
import os
from pathlib import Path
import secrets
import socket
import tempfile

from http_game import free_port
from live_game import ROOT, launch


def run(scenario):
    binary = Path(os.environ["FACTORIO_BIN"]).resolve(strict=True)
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        proc = launch(binary, work, secrets.token_hex(24), free_port(socket.SOCK_DGRAM),
                      "done", (ROOT / "tests" / scenario).read_text())
        try:
            assert proc.wait(timeout=35) == 0, (work / "test.log").read_text()[-1400:]
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    print(f"{scenario} passed")


if __name__ == "__main__":
    run("equipment.lua")
    run("engineer.lua")
