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
-- --test-scenario runs uncapped (thousands of ticks per wall second).
local review = require("review")
review.lifetime, review.heartbeat_limit = 90000, 45000
local poll = chat.poll
local step = 0
function chat.poll(player, nonce)
  if not player.gui.screen.copilot_toggle then return poll(player, nonce) end
  local history = storage.copilot_chat.history
  if step < 3 and #history == step * 2 then
    if step == 0 then assert(player.insert{name="transport-belt",count=15} == 15) end
    poll(player, nonce)
    if not player.gui.screen.copilot_panel then chat.toggle(player) end
    player.gui.screen.copilot_panel.entry.prompt.text = "Pregunta local " .. step
    chat.submit(player)
    step = step + 1
  end
  return poll(player, nonce)
end
local decisions = 0
script.on_nth_tick(17, function()
  local player = game.connected_players[1]
  local frame = player.gui.screen.copilot_panel
  if not frame or not frame.review or not frame.review.visible then return end
  decisions = decisions + 1
  assert(decisions <= 3 and not frame.entry.visible)
  if decisions <= 2 then
    assert(frame.transcript.children[1].caption[1] == "copilot-chat.build_entities")
    assert(#frame.transcript.children == 31)
    assert(frame.transcript.children[3].caption == "1 × stone-furnace  ·  27 × transport-belt")
    assert(player.get_item_count("stone-furnace") == 1)
    assert(player.get_item_count("transport-belt") == 27)
    assert(player.surface.count_entities_filtered{name="transport-belt"} == 0)
  else
    assert(player.get_item_count("transport-belt") == 0)
    assert(player.surface.count_entities_filtered{name="transport-belt"} == 27)
    assert(player.get_item_count("stone-furnace") == 0)
    assert(player.surface.find_entity("stone-furnace", {4,0}))
  end
  assert(player.surface.count_entities_filtered{name="entity-ghost"} == 0)
  local target = decisions == 1 and frame.review.reject or frame.review.approve
  script.get_event_handler(defines.events.on_gui_click){
    name=defines.events.on_gui_click, element=target, player_index=player.index,
    button=defines.mouse_button_type.left}
  assert(not frame.review.visible)
end)
script.on_nth_tick(61, function()
  if game.tick < 61 then return end
  local history = storage.copilot_chat.history
  if #history >= 2 and #history % 2 == 0 then
    assert(history[#history].text == "Respuesta " .. step)
    if #history == 6 then
      assert(decisions == 3)
      assert(game.connected_players[1].surface.count_entities_filtered{name="entity-ghost"} == 1)
      script.finish_test(true)
    end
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
        elif count in (2, 4):
            rows = [dict(name="transport-belt", x=x + 0.5, y=y + 0.5, direction=4)
                    for y in (-3, -2, 1, 2) for x in range(-4, 3)]
            rows[-1] = dict(name="stone-furnace", x=4, y=0)
            item = dict(type="function_call", id=f"fc_{count}", namespace="mcp__factorio",
                        name="request_build_entities", call_id=f"proposal{count}",
                        arguments=json.dumps(dict(entities=rows, confirm=True)))
        elif count == 6:
            args = dict(entities=[dict(name="transport-belt", x=6.5, y=1.5, direction=4)], confirm=True)
            item = dict(type="function_call", id=f"fc_{count}", namespace="mcp__factorio",
                        name="request_place_ghosts", call_id=f"proposal{count}", arguments=json.dumps(args))
        else:
            item = dict(type="message", id=f"msg_{count}", role="assistant",
                        content=[dict(type="output_text", text=f"Respuesta {(count - 1) // 2}")])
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
        assert len(server.calls) == 7
        assert "transport-belt" in json.dumps(server.calls[1][-1])
        declined = json.dumps(server.calls[2][-1])
        assert "Player declined" in declined, declined[:500]
        placed = json.dumps(server.calls[4][-1])
        assert "placed" in placed and "complete" in placed and "28" in placed, placed[:500]
        assert "placed" in json.dumps(server.calls[6][-1])
        history = json.dumps(server.calls[3])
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
    print("In-game widgets, rejected batch, 28 real placements with one approval and ghosts passed")
