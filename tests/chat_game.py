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
import time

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
    if step == 0 then
      assert(player.insert{name="transport-belt",count=11} == 11)
      assert(player.insert{name="iron-plate",count=6} == 6)
      assert(player.teleport({-10,0}))
    end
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
  assert(decisions <= 6 and not frame.entry.visible)
  if decisions == 1 then
    assert(frame.transcript.children[1].caption[1] == "copilot-chat.craft_items")
    assert(player.get_item_count("transport-belt") == 23 and player.crafting_queue_size == 0)
  elseif decisions <= 3 then
    assert(frame.transcript.children[1].caption[1] == "copilot-chat.build_entities")
    assert(player.position.x == -10 and player.get_item_count("iron-plate") == 0)
    assert(#frame.transcript.children == 33)
    assert(frame.transcript.children[3].caption[1] == "copilot-chat.codex_jump")
    assert(frame.transcript.children[5].caption == "1 × stone-furnace  ·  27 × transport-belt")
    assert(player.get_item_count("stone-furnace") == 1)
    assert(player.get_item_count("transport-belt") == 23)
    assert(engineer.current(player).get_item_count("transport-belt") == 4)
    assert(player.crafting_queue_size == 0)
    assert(player.surface.count_entities_filtered{name="transport-belt"} == 0)
  elseif decisions == 4 then
    assert(player.position.x == -10 and player_actions.remaining(player) == 0)
    assert(player.get_item_count("transport-belt") == 0)
    assert(player.surface.count_entities_filtered{name="transport-belt"} == 27)
    assert(player.get_item_count("stone-furnace") == 0)
    assert(player.surface.find_entity("stone-furnace", {4,0}))
    local pack = player.get_main_inventory()
    for _,name in ipairs{"power-armor","personal-roboport-equipment","fission-reactor-equipment",
        "construction-robot","transport-belt"} do
      assert(pack.insert{name=name,count=1}==1)
    end
  elseif decisions == 5 then
    assert(frame.transcript.children[1].caption[1]=="copilot-chat.equip_engineer")
    assert(player.get_main_inventory().get_item_count("power-armor")==1)
  else
    assert(frame.transcript.children[1].caption[1]=="copilot-chat.deploy_robots")
    assert(frame.transcript.children[4].caption[1]=="copilot-chat.dispatch_on")
    assert(engineer.current(player).grid and not engineer.current(player).allow_dispatching_robots)
  end
  assert(player.surface.count_entities_filtered{name="entity-ghost"} == (decisions>4 and 1 or 0))
  local target = decisions == 2 and frame.review.reject or frame.review.approve
  script.get_event_handler(defines.events.on_gui_click){
    name=defines.events.on_gui_click, element=target, player_index=player.index,
    button=defines.mouse_button_type.left}
  assert(not frame.review.visible)
end)
script.on_nth_tick(61, function()
  if game.tick < 61 then return end
  local history = storage.copilot_chat.history
  if #history == 10 then
    assert(history[9].text == "De vuelta" and history[10].text == "Respuesta 4", tostring(history[10].text))
    script.finish_test(true)
  elseif #history == 8 then
    assert(history[7].text == "Desde Codex" and history[8].text == "Respuesta 3")
    local player = game.connected_players[1]
    assert(player.gui.screen.copilot_toggle.number == 1)
    -- Let the desktop writer quit before handing back to the game.
    storage.arrival = storage.arrival or game.tick
    if game.tick - storage.arrival > 17000 then
      poll(player, "idle")
      chat.toggle(player)
      player.gui.screen.copilot_panel.entry.prompt.text = "De vuelta"
      chat.submit(player)
      -- At uncapped test speed the 600-tick queue expires before the next UDP poll.
      assert(poll(player, string.rep("a", 32)).ready)
    end
  elseif #history >= 2 and #history % 2 == 0 then
    assert(history[#history].text == "Respuesta " .. step, tostring(history[#history].text))
    if #history == 6 and not history[6].local_echo and not storage.notified then
      assert(decisions == 6)
      local surface = game.connected_players[1].surface
      assert(surface.count_entities_filtered{name="entity-ghost"} == 0)
      assert(surface.count_entities_filtered{name="transport-belt"} == 28)
      storage.notified = true
      chat.toggle(game.connected_players[1])
      helpers.write_file("desktop-ready", "ready")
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
        elif count == 2:
            args = dict(items=[dict(recipe="transport-belt", count=4)], confirm=True)
            item = dict(type="function_call", id="fc_craft", namespace="mcp__factorio",
                        name="request_craft_items", call_id="craft", arguments=json.dumps(args))
        elif count == 3:
            item = dict(type="function_call", id="fc_queue", namespace="mcp__factorio",
                        name="inspect_crafting", call_id="queue", arguments='{"wait_seconds": 3}')
        elif count in (4, 6):
            rows = [dict(name="transport-belt", x=x + 0.5, y=y + 0.5, direction=4)
                    for y in (-3, -2, 1, 2) for x in range(-4, 3)]
            rows[-1] = dict(name="stone-furnace", x=4, y=0)
            item = dict(type="function_call", id=f"fc_{count}", namespace="mcp__factorio",
                        name="request_build_entities", call_id=f"proposal{count}",
                        arguments=json.dumps(dict(entities=rows, confirm=True, auto_position=True)))
        elif count == 8:
            args = dict(entities=[dict(name="transport-belt", x=6.5, y=1.5, direction=4)], confirm=True)
            item = dict(type="function_call", id=f"fc_{count}", namespace="mcp__factorio",
                        name="request_place_ghosts", call_id=f"proposal{count}", arguments=json.dumps(args))
        elif count == 9:
            args = dict(armor="power-armor", robots=1, dispatch=False, confirm=True,
                        install=[dict(name=name, count=1) for name in
                                 ("personal-roboport-equipment", "fission-reactor-equipment")])
            item = dict(type="function_call", id="fc_equip", namespace="mcp__factorio",
                        name="request_equip_engineer", call_id="equip", arguments=json.dumps(args))
        elif count == 10:
            args = dict(entities=[dict(name="transport-belt", x=6.5, y=1.5, direction=4)], confirm=True)
            item = dict(type="function_call", id="fc_deploy", namespace="mcp__factorio",
                        name="request_deploy_robots", call_id="deploy", arguments=json.dumps(args))
        else:
            item = dict(type="message", id=f"msg_{count}", role="assistant",
                        content=[dict(type="output_text", text=f"Respuesta {(count - 3) // 2 if count < 9 else (count - 5) // 2}")])
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for event in [
            dict(type="response.created", response=dict(id=f"resp_{count}")),
            dict(type="response.output_item.done", item=item),
            dict(type="response.completed", response=dict(id=f"resp_{count}", status="completed")),
        ]:
            self.wfile.write(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n".encode())


def desktop_turn(env, thread):
    # A separate normal app-server writer. No provider, auth or UI from the host.
    client = subprocess.Popen(["codex", "app-server", "--stdio"], env=env, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    def send(method, params, number):
        payload = dict(method=method, params=params)
        if number:
            payload["id"] = number
        client.stdin.write(json.dumps(payload) + "\n")
        client.stdin.flush()
        if not number:
            return
        while True:
            event = json.loads(client.stdout.readline())
            if event.get("id") == number:
                assert "result" in event, event
                return event["result"]
    try:
        send("initialize", dict(clientInfo=dict(name="desktop_test", version="1.0")), 1)
        send("initialized", {}, None)
        info = send("thread/read", dict(threadId=thread), 2)["thread"]
        assert info["source"] != "exec" and info["name"].startswith("Factorio")
        send("thread/resume", dict(threadId=thread, excludeTurns=True), 3)
        send("turn/start", dict(threadId=thread, input=[dict(type="text", text="Desde Codex")]), 4)
        while True:
            event = json.loads(client.stdout.readline())
            if event.get("method") == "turn/completed":
                assert event["params"]["turn"]["status"] == "completed"
                break
    finally:
        client.stdin.close()
        client.wait(timeout=6)


def test(root, server):
    binary = Path(os.environ["FACTORIO_BIN"]).resolve(strict=True)
    udp = free_port(socket.SOCK_DGRAM)
    token = secrets.token_hex(24)
    for name in ["ui", "world", "home", "factorio-mcp"]:
        (root / name).mkdir()
    ui = launch(binary, root / "ui", token, udp, "done", (ROOT / "tests/ui.lua").read_text(), independent=False)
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
        for _ in range(600):
            if (root / "world/script-output/desktop-ready").exists():
                break
            assert game.poll() is None, (root / "world/test.log").read_text()[-1200:]
            time.sleep(.075)
        else:
            raise TimeoutError((root / "world/test.log").read_text()[-800:])
        association = json.loads(next((root / "factorio-mcp/threads").glob("*.json")).read_text())
        assert association["shared"]
        desktop_turn(env, association["thread"])
        assert game.wait(timeout=34) == 0, (root / "world/test.log").read_text()[-1200:]
        assert len(server.calls) == 13
        assert "De vuelta" in json.dumps(server.calls[-1])
        assert "Pregunta local 2" in json.dumps(server.calls[-1]) and "Desde Codex" in json.dumps(server.calls[-1])
        assert "transport-belt" in json.dumps(server.calls[1][-1])
        assert "queued" in json.dumps(server.calls[2][-1])
        assert "queue_size" in json.dumps(server.calls[3][-1])
        declined = json.dumps(server.calls[4][-1])
        assert "Player declined" in declined, declined[:500]
        placed = json.dumps(server.calls[6][-1])
        assert "work_position" in placed
        assert "placed" in placed and "complete" in placed and "28" in placed, placed[:500]
        assert "placed" in json.dumps(server.calls[8][-1])
        assert "power-armor" in json.dumps(server.calls[9][-1])
        assert "ghosts_placed" in json.dumps(server.calls[10][-1])
        history = json.dumps(server.calls[5])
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
    print("In-game widgets, hand crafting, rejected batch, independent engineer teleport, 28 direct placements, equipment, robot construction and shared desktop turn passed")
