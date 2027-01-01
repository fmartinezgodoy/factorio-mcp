"""Exercise the actual Codex CLI and Factorio with a local Responses fixture. No user account."""
import http.server
import json
import os
from pathlib import Path
import secrets
import shlex
import shutil
import signal
import socket
import subprocess
import tempfile
import threading

from http_game import free_port
from live_game import ROOT, launch

# Drive the actual mod from its own test-only Lua context, never from production UDP.
TURNS = """
local poll = chat.poll
local step = 0
function chat.poll(player, nonce)
  if not player.gui.screen.copilot_toggle then return poll(player, nonce) end
  local history = storage.copilot_chat.history
  if step < 2 and #history == step * 2 then
    poll(player, nonce)
    if not player.gui.screen.copilot_panel then chat.toggle(player) end
    player.gui.screen.copilot_panel.entry.prompt.text = "Pregunta local " .. step
    chat.submit(player)
    step = step + 1
  end
  return poll(player, nonce)
end
script.on_nth_tick(61, function()
  if game.tick < 61 then return end
  local history = storage.copilot_chat.history
  if #history >= 2 and #history % 2 == 0 then
    assert(history[#history].text == "Respuesta " .. step)
    if #history == 4 then script.finish_test(true) end
  end
end)
"""


class Fixture(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.calls.append(body["input"])
        count = len(self.server.calls)
        if count == 1:
            item = dict(type="function_call", id="fc_local", namespace="mcp__factorio",
                        name="inspect_inventory", call_id="check", arguments="{}")
        else:
            item = dict(type="message", id=f"msg_{count}", role="assistant",
                        content=[dict(type="output_text", text=f"Respuesta {count-1}")])
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for event in [
            dict(type="response.created", response=dict(id=f"resp_{count}")),
            dict(type="response.output_item.done", item=item),
            dict(type="response.completed", response=dict(id=f"resp_{count}", status="completed")),
        ]:
            self.wfile.write(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n".encode())


def test(root, server):
    binary = Path(os.environ["FACTORIO_BIN"]).resolve(strict=True)
    udp = free_port(socket.SOCK_DGRAM)
    token = secrets.token_hex(24)
    for name in ["ui", "world", "home", "factorio-mcp"]:
        (root / name).mkdir()
    ui = launch(binary, root / "ui", token, udp, "done", (ROOT / "tests/ui.lua").read_text())
    try:
        assert ui.wait(timeout=40) == 0, (root / "ui/test.log").read_text()[-1200:]
    finally:
        if ui.poll() is None:
            ui.kill()
            ui.wait()

    (root / "factorio-mcp/token").write_text(token)
    url = f"http://127.0.0.1:{server.server_port}/v1"
    provider = 'model_providers.fixture={name="fixture",base_url="' + url + '",wire_api="responses"}'
    cli = [shutil.which("codex"), "-c", 'model_provider="fixture"', "-c", provider,
           "-c", 'model="gpt-5"']
    wrapper = root / "codex"
    wrapper.write_text('#!/bin/sh\nexec ' + shlex.join(cli) + ' "$@"\n')
    wrapper.chmod(0o700)
    env = dict(PATH=str(root) + os.pathsep + os.environ["PATH"], HOME=str(root / "home"),
               CODEX_HOME=str(root / "home"), XDG_CONFIG_HOME=str(root),
               MCP_PORT=str(free_port(socket.SOCK_STREAM)), FACTORIO_PORT=str(udp))
    game = launch(binary, root / "world", token, udp, "done", TURNS)
    bridge = subprocess.Popen([ROOT / "play", "--chat"], env=env, start_new_session=True)
    try:
        assert game.wait(timeout=45) == 0, (root / "world/test.log").read_text()[-1200:]
        assert len(server.calls) == 3
        assert "transport-belt" in json.dumps(server.calls[1][-1])
        history = json.dumps(server.calls[2])
        assert "Pregunta local 0" in history and "Pregunta local 1" in history
        assert len(list((root / "factorio-mcp/threads").glob("*.json"))) == 1
    finally:
        if game.poll() is None:
            game.kill()
            game.wait()
        if bridge.poll() is None:
            os.killpg(bridge.pid, signal.SIGINT)
            bridge.wait(timeout=6)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as d, http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as srv:
        srv.calls = []
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        test(Path(d), srv)
        srv.shutdown()
    print("In-game widgets, MCP call and two Codex turns passed")
