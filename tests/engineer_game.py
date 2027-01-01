"""Exercise independent crafting, chest priority, remote work and combat isolation."""
import os
from pathlib import Path
import secrets
import socket
import tempfile

from http_game import free_port
from live_game import ROOT, launch


def main():
    binary = Path(os.environ["FACTORIO_BIN"]).resolve(strict=True)
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        proc = launch(binary, work, secrets.token_hex(24), free_port(socket.SOCK_DGRAM),
                      "done", (ROOT / "tests/engineer.lua").read_text())
        try:
            assert proc.wait(timeout=35) == 0, (work / "test.log").read_text()[-1400:]
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    print("Codex engineer, remote work, supply priority, recall and combat isolation passed")


if __name__ == "__main__":
    main()
