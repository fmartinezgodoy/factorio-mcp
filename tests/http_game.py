"""Run the Blood MCP server against a real, isolated Factorio test world."""
import http.client
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time

from live_game import ROOT, launch


def free_port(kind):
    with socket.socket(socket.AF_INET, kind) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def checks(port, token, lua, mode):
    headers = {"Accept": "application/json, text/event-stream",
               "Content-Type": "application/json", "Authorization": "Bearer " + token}

    def request(method, params, expected=200, extra=None, rpc_error=None):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=6)
        req = dict(jsonrpc="2.0", method=method, params=params)
        if not method.startswith("notifications/"):
            req["id"] = secrets.token_hex(8)
        conn.request("POST", "/mcp", json.dumps(req), {**headers, **(extra or {})})
        response = conn.getresponse()
        body = response.read()
        conn.close()
        assert response.status == expected, (method, response.status, body)
        if response.getheader("Mcp-Session-Id"):
            headers["Mcp-Session-Id"] = response.getheader("Mcp-Session-Id")
        if expected == 200:
            reply = json.loads(body)
            assert reply["id"] == req["id"]
            if rpc_error is not None:
                assert reply["error"]["code"] == rpc_error
                return
            assert "result" in reply, reply
            return reply["result"]

    def tool(name, /, reject=False, **args):
        response = request("tools/call", dict(name=name, arguments=args))
        text = response["content"][0]["text"]
        assert response.get("isError", False) == reject, (name, text)
        return text if reject else json.loads(text)

    request("ping", {}, 401, {"Authorization": "Bearer invalid"})
    request("ping", {}, 403, {"Origin": "https://example.org"})
    version = "2025-11-25"
    init = request("initialize", dict(protocolVersion=version, capabilities={},
                                      clientInfo=dict(name="smoke", version="1.0")))
    assert init["protocolVersion"] == version
    headers["MCP-Protocol-Version"] = version
    request("notifications/initialized", {}, 202)
    guide = request("resources/list", {})["resources"][0]["uri"]
    assert "inspect_inventory" in request("resources/read", dict(uri=guide))["contents"][0]["text"]
    request("resources/read", dict(uri="factorio://missing"), rpc_error=-32002)
    tools = request("tools/list", {})["tools"]
    names = {t["name"] for t in tools}
    assert ("run_lua" in names) == lua
    assert len(names) == {"advisor": 7, "architect": 9, "builder": 13}[mode] + int(lua)
    assert ("remove_entities" in names) == (mode == "builder")
    assert ("build_entities" in names) == (mode == "builder")
    assert ("teleport" in names) == (mode == "builder")
    assert ("place_ghosts" in names) == (mode != "advisor")
    if not lua:
        for forbidden in ("remove_entities", "teleport", "run_lua", "build_entity"):
            request("tools/call", dict(name=forbidden, arguments={}), rpc_error=-32602)
        return
    assert tool("inspect_inventory")["position"]["x"] == 0
    assert tool("inspect_area", radius=4)["radius"] == 4
    tool("inspect_area", radius=50, reject=True)
    assert tool("research", recipe="transport-belt")["recipe"]["enabled"]
    assert tool("production", item="iron-plate")["produced_total"] == 0
    estimate = tool("plan_production", machine="stone-furnace", recipe="iron-plate",
                    product="iron-plate", per_second=15)
    assert estimate["machines"] == 48 and estimate["inputs_per_second_at_target"]["iron-ore"] == 15
    tool("run_lua", code="return game", confirm=True, reject=True)
    assert tool("run_lua", code='return inventory["transport-belt"]', confirm=True)["value"] == 12
    assert tool("run_lua", code='local n = inventory["transport-belt"]; return floor(n / 5)', confirm=True)["value"] == 2
    batch = [dict(name="transport-belt", x=x, y=-1.5, direction=4) for x in (1.5, 2.5)]
    tool("build_entities", entities=batch, confirm=False, reject=True)
    tool("build_entities", entities=[batch[0], batch[0]], confirm=True, reject=True)
    assert tool("build_entities", entities=batch, confirm=True)["placed"] == 2
    tool("teleport", x=3, y=3, confirm=False, reject=True)
    assert tool("teleport", x=3, y=3, confirm=True)["position"]["x"] == 3
    tool("teleport", x=0, y=0, confirm=True, reject=True)
    assert tool("build_entity", name="stone-furnace", x=1, y=1, confirm=True)["consumed"] == "stone-furnace"
    assert tool("inspect_machine", x=1, y=1)["type"] == "furnace"
    plan = [dict(name="transport-belt", x=6.5, y=y, direction=4) for y in (1.5, 2.5)]
    assert tool("preview_blueprint", entities=plan)["items"]["transport-belt"] == 2
    tool("place_ghosts", entities=plan, confirm=False, reject=True)
    assert tool("place_ghosts", entities=plan, confirm=True)["placed"] == 2
    assert tool("build_entity", **plan[0], confirm=True)["consumed"] == "transport-belt"
    target = tool("inspect_machine", x=1, y=1)
    row = dict(name=target["name"], x=1, y=1, ghost=False, unit_number=target["unit_number"])
    tool("remove_entities", entities=[row], confirm=False, reject=True)
    tool("remove_entities", entities=[row, row], confirm=True, reject=True)
    assert tool("remove_entities", entities=[row], confirm=True)["removed"] == 1
    assert tool("deliver_blueprint", entities=[dict(name="transport-belt", x=4.5, y=5.5)])["in_cursor"]


def main():
    exe = Path(os.environ["FACTORIO_BIN"]).resolve(strict=True)
    token, marker = secrets.token_hex(24), secrets.token_hex(16)
    udp = free_port(socket.SOCK_DGRAM)
    with tempfile.TemporaryDirectory() as temp:
        world = Path(temp)
        game = launch(exe, world, token, udp, marker)
        try:
            for _ in range(900):
                if (world / "script-output" / "ready").exists():
                    break
                if game.poll() is not None:
                    raise RuntimeError((world / "test.log").read_text()[-1500:])
                time.sleep(0.05)
            else:
                raise TimeoutError("game startup")
            for mode, lua in (("advisor", False), ("architect", False), ("builder", True)):
                tcp = free_port(socket.SOCK_STREAM)
                env = dict(os.environ, FACTORIO_MODE=mode, FACTORIO_TOKEN=token, FACTORIO_PORT=str(udp),
                           MCP_PORT=str(tcp), FACTORIO_ALLOW_LUA=str(int(lua)))
                bridge = subprocess.Popen([ROOT / "copilot"], env=env)
                try:
                    for _ in range(100):
                        if bridge.poll() is not None:
                            raise RuntimeError("bridge exited")
                        try:
                            socket.create_connection(("127.0.0.1", tcp), timeout=1).close()
                            break
                        except ConnectionRefusedError:
                            time.sleep(0.05)
                    checks(tcp, token, lua, mode)
                finally:
                    bridge.terminate()
                    bridge.wait(timeout=5)
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
                sock.sendto(marker.encode(), ("127.0.0.1", udp))
            assert game.wait(timeout=6) == 0
        finally:
            if game.poll() is None:
                game.kill()
                game.wait()
    print("MCP -> Blood -> Factorio passed")


if __name__ == "__main__":
    main()
