local M = {name="copilot-engineer"}

function M.enabled(player)
  local option = player.mod_settings["copilot-independent"]
  return option and option.value or false
end

-- One persistent inventory per owner, force and surface. No interplanetary transfers.
local function key(player)
  return player.index .. ":" .. player.force.index .. ":" .. player.surface.index
end

function M.current(player)
  local bot = storage.engineers and storage.engineers[key(player)]
  if bot and bot.valid and bot.surface == player.surface and bot.force == player.force and not bot.player then
    return bot
  end
end

function M.known(player, pos)
  local chunk = {math.floor(pos.x / 32), math.floor(pos.y / 32)}
  return player.force.is_chunk_visible(player.surface, chunk)
    or (M.enabled(player) and player.force.is_chunk_charted(player.surface, chunk))
end

-- Called only from an authorized job or the player's explicit recall command.
function M.get(player)
  if not M.enabled(player) or not player.character or player.cheat_mode
      or player.controller_type ~= defines.controllers.character then
    error("Codex requires a normal character and independent mode", 0)
  end
  local bot = M.current(player)
  if bot then return bot end
  local pos = player.surface.find_non_colliding_position(M.name, {player.position.x+1,player.position.y}, 8, 0.5)
  if not pos or not M.known(player, pos) then error("No free position for Codex", 0) end
  bot = player.surface.create_entity{name=M.name, force=player.force, position=pos}
  if not bot then error("Could not create the Codex engineer", 0) end
  bot.allow_dispatching_robots = false
  bot.destructible = false
  bot.operable = false
  bot.minable_flag = false
  bot.color = {r=0.2,g=0.45,b=1}
  storage.engineers = storage.engineers or {}
  storage.engineers[key(player)] = bot
  rendering.draw_text{text="Codex", surface=bot.surface, target={entity=bot, offset={0,-2}},
    color={r=0.53,g=0.8,b=1}, alignment="center", scale=1.1, forces={player.force}}
  return bot
end

function M.deployed(bot)
  local cell = bot and bot.logistic_cell
  local net = cell and cell.logistic_network
  return net and #net.construction_robots or 0
end

function M.require_docked(bot)
  if M.deployed(bot)>0 then
    error("Robots in flight. Recall with dispatch=false and wait for in_flight=0.",0)
  end
end

function M.move(player, bot, pos)
  M.require_docked(bot)
  -- Dispatch permission belongs to the previous site.
  bot.allow_dispatching_robots = false
  if not pos or not M.known(player,pos) or bot.surface ~= player.surface
      or not bot.teleport(pos, player.surface, false, false, defines.build_check_type.manual) then
    error("Codex could not reach an explored position on this surface", 0)
  end
end

function M.visit(player, bot, entity)
  if bot.can_reach_entity(entity) then return end
  local pos = player.surface.find_non_colliding_position(M.name, {entity.position.x+1,entity.position.y}, 5, 0.5)
  if not pos or not M.known(player,pos) then pos = entity.position end
  M.move(player, bot, pos)
  if not bot.can_reach_entity(entity) then error("Codex cannot reach this supply source", 0) end
end

function M.unload(player,bot)
  bot.allow_dispatching_robots = false
  M.require_docked(bot)
  M.visit(player,bot,player.character)
  return player.get_main_inventory().transfer_from_inventory(bot.get_main_inventory())
end

function M.inspect(player)
  local bot = M.current(player)
  local data = {enabled=M.enabled(player), present=bot ~= nil, surface=player.surface.name, items={}}
  if bot then
    data.position, data.unit_number, data.queue_size = bot.position, bot.unit_number, bot.crafting_queue_size
    local size = 0
    for i, item in ipairs(bot.get_main_inventory().get_contents()) do
      size = size + #helpers.table_to_json(item) + 1
      if size > 7300 then data.truncated = true break end
      data.items[i] = item
    end
  end
  return data
end

return M
