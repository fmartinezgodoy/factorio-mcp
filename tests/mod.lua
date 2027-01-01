-- Run from repository root with Lua 5.2+ using lua tests/mod.lua.
-- Pure mocks; never loads a game or sends network traffic.
package.path = "mod/factorio_copilot_0.1.0/?.lua;" .. package.path
local token = string.rep("a", 32)
local paired = {value = token}
local allow_lua = {value = false}
local player = {
  character = {name = "character"}, index = 2, controller_type = 1,
  position = {x = 0, y = 0},
  mod_settings = {["copilot-token"] = paired, ["copilot-allow-lua"] = allow_lua},
  get_main_inventory = function()
    return {get_contents = function()
      return {
        {name = "iron-plate", quality = "normal", count = 10},
        {name = "iron-plate", quality = "rare", count = 1},
        {name = "while-loop", quality = "normal", count = 1}
      }
    end}
  end,
  surface = {name = "nauvis", can_place_entity = function(opts) return opts.position.y > 0 end},
  force = {
    technologies = {}, is_chunk_visible = function(_, pos) return pos[1] == 0 end
  }
}
local moves = 0
player.teleport = function(pos, surface)
  assert(surface == player.surface)
  if pos.y == 99 then return false end
  player.position = pos
  moves = moves + 1
  return true
end
local is_mp = false
game = {connected_players = {player}, tick = 10, is_multiplayer = function() return is_mp end}
defines = {
  entity_status = {}, controllers = {character = 1},
  build_check_type = {manual = 2}, events = {on_udp_packet_received = 3}
}
storage = {}
local receive, poll
script = {
  on_event = function(_, handler) receive = handler end,
  on_nth_tick = function(_, handler) poll = handler end
}
local request, response, polls = nil, nil, 0
helpers = {
  recv_udp = function(index) assert(index == player.index) polls = polls + 1 end,
  send_udp = function(port, packet, index)
    assert(port == 12345 and index == player.index)
    response = packet
  end,
  table_to_json = function(t) return t end,
  json_to_table = function() return request end
}
log = function(message) error(message) end
require("control")
local function call(action, args, id, supplied, payload)
  request = {id = id or "query", token = supplied or token, action = action, args = args}
  response = nil
  receive{player_index = player.index, payload = payload or "{}", source_port = 12345}
  return response
end

poll()
assert(polls == 1)
paired.value = ""
poll()
assert(polls == 1 and not call("inspect_inventory", {}))
paired.value = token
is_mp = true
assert(not call("inspect_inventory", {}))
is_mp = false
assert(not call("inspect_inventory", {}, nil, "bad"))
assert(not call("inspect_inventory", {}, nil, nil, string.rep("x", 8193)))
assert(not call("unknown", {}).ok)
assert(call("inspect_inventory", {}).result.items[1].count == 10)
assert(not call("inspect_area", {x = -0.5, y = 0}).ok)
assert(not call("inspect_machine", {x = -0.5, y = 0}).ok)

local function tp(id, x, y, confirm)
  return call("teleport", {x = x, y = y, confirm = confirm}, id)
end
assert(not tp("unconfirmed", 1, 1).ok)
assert(not tp("hidden", -1, 1, true).ok)
assert(not tp("blocked", 1, -1, true).ok)
assert(not tp("failed", 1, 99, true).ok)
player.driving = true
assert(not tp("drive", 1, 1, true).ok)
player.driving = false
assert(tp("first", 1, 2, true).result.next_tick == 108010)
assert(tp("first", 1, 2, true).ok and moves == 1)
game.tick = 108009
assert(not tp("too_early", 2, 2, true).ok)
game.tick = 108010
assert(tp("second", 2, 2, true).ok and moves == 2)

local function run(code, confirm)
  return call("run_lua", {code = code, confirm = confirm})
end
assert(not run("return true", true).ok)
allow_lua.value = true
assert(not run("return true").ok)
assert(run('return (inventory["iron-plate"] or 0) * 2', true).result.value == 22)
assert(run('return inventory["while-loop"]', true).result.value == 1)
assert(run("return player.x == 2 and research.progress == 0", true).result.value)
assert(run('local n = inventory["iron-plate"]; return ceil(n / 2)', true).result.value == 6)
for _, code in ipairs({
  "local x = player; return x", "local n = 2; while true do end; return n",
  "local floor = 1; return floor", "local a = game; return a", "return floor",
  "return _ENV", "return game.player", "return player.teleport(1,2)", "return storage",
  "return (function() while true do end end)()", "return 1..2", "return 0/0",
  "return 123; game.print('hi')", "return ('z'):rep(99999999)", "return load('print(1)')",
  "return 1/0", "return " .. string.rep("-", 600)
}) do
  assert(not run(code, true).ok, code)
end
local attempts = 0
helpers.recv_udp = function() attempts = attempts + 1 error("UDP disabled") end
log = function(message) assert(message:find("socket unavailable", 1, true)) end
poll()
poll()
assert(attempts == 1)
print("Passed Factorio bridge policy tests.")
