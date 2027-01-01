"""Opt-in mod integration tests. Set FACTORIO_BIN to a Factorio 2.1 executable."""
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
SCENARIO = """
script.on_event(defines.events.on_player_created, function(e)
  local player = game.get_player(e.player_index)
  local surface = player.surface
  for _, entity in pairs(surface.find_entities_filtered{
      area = {{-12, -12}, {12, 12}}, force = "neutral"}) do
    entity.destroy()
  end
  local tiles = {}
  for x = -12, 12 do
    for y = -12, 12 do
      tiles[#tiles+1] = {name = "grass-1", position = {x,y}}
    end
  end
  surface.set_tiles(tiles)
  player.teleport({0,0})
  player.clear_items_inside()
  player.insert{name = "transport-belt", count = 12}
  player.insert{name = "stone-furnace", count = 1}
end)
script.on_event(defines.events.on_udp_packet_received, function(e)
  if e.payload == script.test_arg then script.finish_test(true) end
end)
script.on_event(defines.events.on_tick, function(e)
  if e.tick == 120 then helpers.write_file("ready", "ready") end
end)
"""


def launch(binary, directory, token, port, marker, extra_control="", *, independent=True):
    # macOS app bundle: Contents/MacOS, Linux install: bin/x64.
    data = next(parent / "data" for parent in binary.parents
                if (parent / "data" / "base" / "info.json").exists())
    config = directory / "config.ini"
    config.write_text(f"[path]\nread-data={data}\nwrite-data={directory}\n")
    mod = next((ROOT / "mod").glob("factorio_copilot_*"))
    mods = directory / "mods"
    shutil.copytree(mod, mods / mod.name)
    if extra_control:
        with (mods / mod.name / "control.lua").open("a") as control:
            control.write("\n" + extra_control)
    settings = mods / mod.name / "settings.lua"
    settings.write_text(settings.read_text()
                        .replace('default_value = ""', f'default_value = "{token}"')
                        .replace('default_value = false', 'default_value = true'))
    if not independent:
        settings.write_text(settings.read_text().replace(
            'name = "copilot-independent",\n  setting_type = "runtime-per-user",\n  default_value = true',
            'name = "copilot-independent",\n  setting_type = "runtime-per-user",\n  default_value = false'))
    scenario = directory / "scenarios" / "copilot-test"
    scenario.mkdir(parents=True)
    (scenario / "control.lua").write_text(SCENARIO)
    with (directory / "test.log").open("w") as log:
        return subprocess.Popen([
            binary, "--config", config, "--mod-directory", mods,
            "--enable-lua-udp", str(port), "--test-scenario", "copilot-test",
            "--test-arg", marker, "--threads", "2",
        ], cwd=directory, stdout=log, stderr=subprocess.STDOUT)


def run_checks(sock, address, token):
    def call(action, *, reject=False, request_id=None, **args):
        rid = request_id or secrets.token_hex(16)
        data = dict(id=rid, token=token, action=action, args=args)
        sock.sendto(json.dumps(data).encode(), address)
        packet, (host, _) = sock.recvfrom(8193)
        assert host == "127.0.0.1" and len(packet) <= 8192
        reply = json.loads(packet)
        assert reply["id"] == rid and reply["ok"] != reject, (action, reply)
        return reply["error" if reject else "result"]

    # An invalid credential must produce neither an answer nor a mutation.
    bogus = dict(id="invalid", token="wrong", action="teleport",
                 args=dict(x=3, y=3, confirm=True))
    sock.sendto(json.dumps(bogus).encode(), address)
    call("inspect_inventory", copilot_turn="stale", reject=True)
    inventory = call("inspect_inventory")
    assert inventory["teleport_cooldown_ticks"] == 0
    assert inventory["position"] == {"x": 0, "y": 0}
    assert call("inspect_area", radius=4)["counts"]["character"] == 1
    call("inspect_area", x=90000, y=90000, reject=True)
    research = call("research", technology="automation", recipe="transport-belt")
    assert not research["technology"]["researched"] and research["recipe"]["enabled"]
    assert call("research")["available"]
    assert call("production", item="iron-plate")["produced_total"] == 0

    expr = 'return inventory["transport-belt"] + 1'
    assert call("run_lua", code=expr, confirm=True)["value"] == 13
    call("run_lua", code=expr, reject=True)
    for code in ("return game.player", "return _ENV", "while true do end",
                 "return 1; player.x = 200", "return 0/0"):
        call("run_lua", code=code, confirm=True, reject=True)

    call("teleport", x=3, y=3, reject=True)
    call("teleport", x=90000, y=90000, confirm=True, reject=True)
    before = call("inspect_inventory")
    jump = dict(x=3, y=3, confirm=True, request_id="emergency")
    moved = call("teleport", **jump)
    assert moved == call("teleport", **jump)  # duplicated UDP datagram
    after = call("inspect_inventory")
    assert after["position"] == {"x": 3, "y": 3}
    assert before["tick"] <= moved["next_tick"] - 108000 <= after["tick"]
    assert after["teleport_cooldown_ticks"] == moved["next_tick"] - after["tick"]
    assert "recharge" in call("teleport", x=0, y=0, confirm=True, reject=True)

    call("build_entity", name="stone-furnace", x=1, y=1, reject=True)
    far = call("build_entity", name="stone-furnace", x=-10, y=-10, confirm=True, reject=True)
    assert "distance" in far, far
    assert call("inspect_inventory")["items"] == inventory["items"]
    built = call("build_entity", name="stone-furnace", x=1, y=1, confirm=True)
    assert built["consumed"] == "stone-furnace"
    assert call("inspect_machine", x=1, y=1)["name"] == "stone-furnace"
    assert all(i["name"] != "stone-furnace" for i in call("inspect_inventory")["items"])

    belts = [dict(name="transport-belt", x=6.5, y=y, direction=4) for y in (1.5, 2.5)]
    call("preview_blueprint", entities=[belts[0], belts[0]], reject=True)
    locked = dict(name="assembling-machine-1", x=9.5, y=9.5, recipe="iron-gear-wheel")
    call("preview_blueprint", entities=[locked], reject=True)
    preview = call("preview_blueprint", entities=belts)
    assert preview["items"] == {"transport-belt": 2} and preview["blueprint"].startswith("0")
    call("place_ghosts", entities=belts, reject=True)
    ghosts = call("place_ghosts", confirm=True, entities=belts)
    assert ghosts["complete"] and ghosts["placed"] == 2
    nearby = call("inspect_area", radius=8, name="entity-ghost")
    assert {(e["x"], e["y"]) for e in nearby["entities"]} == {(6.5, 1.5), (6.5, 2.5)}
    again = call("place_ghosts", confirm=True, entities=belts)
    assert again["complete"] and again["placed"] == 0 and again["existing_ghosts"] == 2
    extension = call("place_ghosts", confirm=True, entities=belts + [dict(belts[0], y=3.5)])
    assert extension["complete"] and extension["placed"] == 1 and extension["existing_ghosts"] == 2, extension
    assert call("preview_blueprint", entities=belts)["existing_ghosts"] == 2
    batch = [dict(name="transport-belt", x=x, y=4.5, direction=4) for x in (3.5, 4.5)]
    far_piece = dict(name="transport-belt", x=-9.5, y=4.5)
    far_plan = batch + [far_piece]
    far_preview = call("preview_blueprint", entities=far_plan)
    assert far_preview["out_of_reach"] == 1 and far_preview["first_out_of_reach"] == 3
    assert "distance" in call("build_entities", entities=far_plan, confirm=True, reject=True)
    assert "Missing" in call("build_entities", entities=batch + [dict(name="stone-furnace", x=5, y=2)],
                             confirm=True, reject=True)
    assert "Blocked" in call("build_entities", entities=batch + [dict(belts[0], direction=8)], confirm=True, reject=True)
    assert call("inspect_area", radius=5, name="transport-belt")["total"] == 0
    assert call("inspect_inventory")["items"] == [i for i in inventory["items"] if i["name"]=="transport-belt"]
    order = dict(entities=batch, confirm=True, request_id="physical-batch")
    result = call("build_entities", **order)
    assert result["complete"] and result["placed"] == 2 and result["consumed"] == {"transport-belt": 2}
    assert call("build_entities", **order) == result
    assert call("inspect_area", radius=5, name="transport-belt")["total"] == 2
    # Native placement consumes the item and preserves the other ghosts.
    converted = call("build_entities", confirm=True, entities=[belts[0]])
    assert converted["placed"] == 1 and converted["complete"]
    assert call("inspect_inventory")["items"][0]["count"] == 9
    area = call("inspect_area", radius=8, name="entity-ghost")
    assert area["total"] == 2
    assert {e["y"] for e in area["entities"]} == {2.5, 3.5}
    ghost = next(e for e in area["entities"] if e["y"] == 2.5)
    cancel = dict(ghost=True, name=ghost["ghost"], x=ghost["x"], y=ghost["y"], unit_number=ghost["unit_number"])
    real = call("inspect_machine", x=1, y=1)
    mine = dict(ghost=False, name=real["name"], x=real["x"], y=real["y"], unit_number=real["unit_number"])
    for invalid in (dict(cancel, ghost=False), dict(cancel, unit_number=123456),
                    dict(cancel, name="stone-furnace"), dict(cancel, x=6.0), mine):
        call("remove_entities", confirm=True, entities=[mine, invalid], reject=True)
    assert call("inspect_machine", x=1, y=1)["unit_number"] == mine["unit_number"]
    call("remove_entities", confirm=False, entities=[mine], reject=True)
    job = dict(confirm=True, entities=[mine, cancel], request_id="remove-mixed")
    removed = call("remove_entities", **job)
    assert removed["complete"] and removed["structures"] == 1 and removed["ghosts"] == 1, removed
    assert call("remove_entities", **job) == removed
    assert call("inspect_area", radius=8, name="entity-ghost")["total"] == 1
    items = {i["name"]:i["count"] for i in call("inspect_inventory")["items"]}
    assert items == {"transport-belt":9, "stone-furnace":1}, items
    call("build_entity", name="stone-furnace", x=1, y=1, confirm=True)
    call("remove_entities", entities=[mine], confirm=True, reject=True)
    assert call("inspect_machine", x=1, y=1)["unit_number"] != mine["unit_number"]
    # No jump if unnecessary, unauthorized, unaffordable or physically impossible.
    both = [dict(name="transport-belt", x=x, y=-8.5) for x in (-10.5,10.5)]
    assert not call("preview_blueprint", entities=both)["can_auto_position"]
    call("build_entities", entities=both, confirm=True, auto_position=True, reject=True)
    call("build_entities", entities=[both[0]], confirm=True, auto_position=False, reject=True)
    call("build_entities", entities=[dict(name="stone-furnace", x=-10, y=-9)],
         confirm=True, auto_position=True, reject=True)
    assert call("inspect_inventory")["position"] == after["position"]
    nearby = call("build_entities", entities=[dict(name="transport-belt", x=4.5, y=1.5)],
                  confirm=True, auto_position=True)
    assert nearby["complete"] and "work_position" not in nearby
    underfoot = [dict(name="transport-belt", x=3.5, y=3.5)]
    assert call("preview_blueprint", entities=underfoot)["player_blocking"]
    moved_aside = call("build_entities", entities=underfoot, confirm=True, auto_position=True)
    assert moved_aside["complete"] and moved_aside["work_position"] != after["position"]
    task = dict(entities=[both[0]], confirm=True, auto_position=True, request_id="work-jump")
    built = call("build_entities", **task)
    assert built["complete"] and built == call("build_entities", **task)
    state = call("inspect_inventory")
    assert state["position"] == built["work_position"]
    assert state["teleport_cooldown_ticks"] + state["tick"] == moved["next_tick"]
    remote = call("inspect_machine", x=1, y=1)
    teardown = dict(entities=[dict(mine, unit_number=remote["unit_number"])], confirm=True)
    call("remove_entities", **teardown, reject=True)
    mined = call("remove_entities", **teardown, auto_position=True)
    assert mined["structures"] == 1 and mined["work_position"] != built["work_position"]
    delivery = call("deliver_blueprint", entities=[dict(name="transport-belt", x=4.5, y=5.5)])
    assert delivery["in_cursor"]


def main():
    if "FACTORIO_BIN" not in os.environ:
        raise SystemExit("Set FACTORIO_BIN to the path of a Factorio 2.1 executable")
    binary = Path(os.environ["FACTORIO_BIN"]).resolve(strict=True)
    token = secrets.token_hex(24)
    marker = secrets.token_hex(16)
    with tempfile.TemporaryDirectory(prefix="copilot-") as temp, socket.socket(
            socket.AF_INET, socket.SOCK_DGRAM) as sock:
        directory = Path(temp)
        sock.bind(("127.0.0.1", 0))
        sock.settimeout(3)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.bind(("127.0.0.1", 0))
            address = probe.getsockname()
        process = launch(binary, directory, token, address[1], marker, independent=False)
        try:
            deadline = time.monotonic() + 45
            while not (directory / "script-output" / "ready").exists():
                if process.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError("Factorio did not start the test scenario")
                time.sleep(0.05)
            run_checks(sock, address, token)
            sock.sendto(marker.encode(), address)
            assert process.wait(timeout=5) == 0
        except Exception:
            print((directory / "test.log").read_text()[-3000:])
            raise
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
    print("Factorio UDP tests passed")


if __name__ == "__main__":
    main()
