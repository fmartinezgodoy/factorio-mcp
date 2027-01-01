local M = {}
local cooldown = 30 * 60 * 60 -- 30 minutes of simulation at 60 ticks/sec

function M.position(x, y)
  if type(x) ~= "number" or type(y) ~= "number"
      or not (math.abs(x) < 1000000 and math.abs(y) < 1000000) then
    error("Expected finite map coordinates inside the world.", 0)
  end
  return {x = x, y = y}
end

function M.visible(player, pos)
  return player.force.is_chunk_visible(player.surface, {math.floor(pos.x / 32), math.floor(pos.y / 32)})
end

function M.remaining(player)
  local until_tick = storage.next_teleport and storage.next_teleport[player.index] or 0
  return math.max(0, until_tick - game.tick)
end

function M.teleport(player, args)
  if args.confirm ~= true then error("Explicit teleport confirmation required.", 0) end
  if player.driving then error("Leave the vehicle before teleporting.", 0) end
  local remaining = M.remaining(player)
  if remaining > 0 then
    error("Emergency teleport recharges in " .. math.ceil(remaining / 60) .. " game seconds.", 0)
  end
  local pos = M.position(args.x, args.y)
  local character = player.character
  if not M.visible(player, pos) or not player.surface.can_place_entity{
      name = character.name, position = pos, force = player.force,
      build_check_type = defines.build_check_type.manual
    } then
    error("Select visible, unobstructed land on your current surface.", 0)
  end
  if not player.teleport(pos, player.surface, false, false, defines.build_check_type.manual) then
    error("Teleport failed. Cooldown unchanged.", 0)
  end
  storage.next_teleport = storage.next_teleport or {}
  storage.next_teleport[player.index] = game.tick + cooldown
  return {position = player.position, next_tick = game.tick + cooldown}
end

return M
