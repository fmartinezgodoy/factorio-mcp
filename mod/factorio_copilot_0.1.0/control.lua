local chat = require("chat")
local engineer = require("engineer")
local equipment = require("equipment")
local removal = require("removal")
local crafting = require("crafting")
local inspection = require("inspection")
local player_actions = require("player_actions")
local blueprints = require("blueprints")
local expressions = require("expressions")

local max_packet = 8192
local blueprint_actions = {
  deploy_robots = true,
  preview_blueprint = true, deliver_blueprint = true, place_ghosts = true, build_entity = true, build_entities = true
}
local mutations = {equip_engineer = true, deploy_robots = true, craft_items = true, remove_entities = true, teleport = true, deliver_blueprint = true, place_ghosts = true, build_entity = true, build_entities = true}

local function perform(action, player, args, review)
  if not player.character or player.controller_type ~= defines.controllers.character then
    error("Return to your character to use the copilot.", 0)
  end
  if action == "inspect_equipment" then return equipment.inspect(player) end
  if action == "equip_engineer" then return equipment.run(player,args) end
  if inspection[action] then return inspection[action](player, args) end
  if action == "inspect_crafting" then return crafting.inspect(player, args) end
  if action == "craft_items" then return crafting.run(player, args) end
  if action == "remove_entities" then return removal.run(player, args, review) end
  if action == "teleport" then return player_actions.teleport(player, args) end
  if action == "run_lua" then return expressions.run(player, args) end
  if blueprint_actions[action] then return blueprints.handle(action, player, args, review) end
  error("Unsupported action.", 0)
end

local function execute(action, player, args, nonce)
  if args.copilot_turn ~= nil and not chat.matches(args.copilot_turn) then
    error("Inactive Codex turn. Return to the associated game.", 0)
  end
  if action == "chat_poll" then return chat.poll(player, nonce) end
  if action == "chat_watch" then return chat.watch(player, nonce) end
  if action == "chat_opened" then return chat.opened(player, args) end
  if action == "chat_sync" then return chat.sync(player, args) end
  if action == "chat_answer" then return chat.answer(player, args) end
  if action:sub(1, 8) == "request_" then
    local destination
    if action == "request_deploy_robots" then destination = blueprints.robot_preflight(player,args) end
    if action == "request_remove_entities" then destination = removal.preflight(player, args) end
    if action == "request_build_entities" then destination = blueprints.preflight(player, args) end
    return chat.propose(player, action:sub(9), args, nonce, destination)
  end
  if action == "chat_review" then return chat.review(player, args, perform) end
  if args.copilot_turn and (mutations[action] or action == "run_lua") then
    error("Chat actions require in-game approval.", 0)
  end
  return perform(action, player, args)
end

local function encode(id, ok, value)
  local message = {id = id, ok = ok}
  if ok then message.result = value else message.error = tostring(value):sub(1, 300) end
  local valid, encoded = pcall(helpers.table_to_json, message)
  if valid and #encoded <= max_packet then return encoded end
  return helpers.table_to_json({
    id = id, ok = false, error = "Cannot encode response in 8192 bytes. Narrow the query."
  })
end

local function reply(player, request)
  local id, action = request.id, request.action
  -- A timed-out mutation may already have committed. Remember the last 32
  -- replies across saves, without retaining credentials or original payloads.
  local history = storage.replies
  if history and history.by_id[id] then return history.by_id[id] end
  local encoded = encode(id, pcall(execute, action, player, request.args, id))
  if mutations[action] then
    history = history or {by_id = {}, order = {}}
    if #history.order >= 32 then history.by_id[table.remove(history.order, 1)] = nil end
    history.by_id[id] = encoded
    history.order[#history.order + 1] = id
    storage.replies = history
  end
  return encoded
end

local function receive(event)
  if game.is_multiplayer() or #event.payload > max_packet or event.source_port < 1 then return end
  local player = game.connected_players[1]
  if not player or (event.player_index ~= player.index and event.player_index ~= 0) then return end
  local token = player.mod_settings["copilot-token"].value
  if #token < 24 or #token > 128 then return end
  local request = helpers.json_to_table(event.payload)
  if type(request) ~= "table" or request.token ~= token
      or type(request.id) ~= "string" or #request.id > 64 or not request.id:match("^[%w_%-]+$")
      or type(request.action) ~= "string" or type(request.args) ~= "table" then return end
  helpers.send_udp(event.source_port, reply(player, request), player.index)
end

script.on_event(defines.events.on_udp_packet_received, function(event)
  -- Malformed traffic or a socket error must never interrupt the game.
  local ok = pcall(receive, event)
  if not ok then log("Factorio MCP dropped a packet. Check game and bridge settings.") end
end)

-- A player can reopen a paired save without --enable-lua-udp. If receiving
-- fails, avoid both a fatal mod error and a repeated exception every six ticks.
local socket_unavailable = false
script.on_nth_tick(6, function()
  if socket_unavailable or game.is_multiplayer() then return end
  local player = game.connected_players[1]
  if not player then return end
  local token = player.mod_settings["copilot-token"].value
  if #token < 24 or #token > 128 then return end
  if not pcall(helpers.recv_udp, player.index) then
    socket_unavailable = true
    log("Factorio MCP socket unavailable. Restart with --enable-lua-udp PORT.")
  end
end)

if defines.events.on_runtime_mod_setting_changed then
  script.on_event(defines.events.on_runtime_mod_setting_changed,function(event)
    if event.setting ~= "copilot-independent" or not event.player_index then return end
    local player = game.get_player(event.player_index)
    if not player or engineer.enabled(player) then return end
    local prefix = player.index .. ":"
    for key,bot in pairs(storage.engineers or {}) do
      if key:sub(1,#prefix)==prefix and bot.valid and not bot.player then
        bot.allow_dispatching_robots = false
      end
    end
  end)
end

-- Player-only recovery of dismantled pieces, surplus crafts and unused supplies.
if commands then
  commands.add_command("codex-return", {"copilot-chat.return_help"}, function(event)
    if game.is_multiplayer() or not event.player_index then return end
    local player = game.get_player(event.player_index)
    if not player or not player.character then return end
    local bot = engineer.current(player)
    if not bot then player.print({"copilot-chat.no_engineer"}) return end
    local ok, moved = pcall(engineer.unload,player,bot)
    if ok then player.print({"copilot-chat.returned", moved, bot.get_main_inventory().get_item_count()})
    else player.print(tostring(moved)) end
  end)
end
