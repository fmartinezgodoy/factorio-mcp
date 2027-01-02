-- Dismantle through normal character mining, never by deleting an entity.
local work = require("work_position")
local engineer = require("engineer")
local M = {}

local function check(ok, message)
  if not ok then error(message, 0) end
end

local function target(player, row, index, allow_move, bot)
  local id = row.unit_number
  check(type(id) == "number" and id > 0 and id % 1 == 0 and type(row.ghost) == "boolean"
    and type(row.name) == "string" and type(row.x) == "number" and type(row.y) == "number"
    and math.abs(row.x) < 1000000 and math.abs(row.y) < 1000000, "Invalid removal at index " .. index)
  local pos = {x=row.x, y=row.y}
  check(engineer.known(player,pos),
    "Target outside visibility at index " .. index)
  -- get_entity_by_unit_number only works for prototypes with a special flag.
  for _, e in pairs(player.surface.find_entities_filtered{position=pos, force=player.force}) do
    if e.unit_number == id and e.position.x == pos.x and e.position.y == pos.y
        and (e.type == "entity-ghost") == row.ghost and (row.ghost and e.ghost_name or e.name) == row.name then
      local proto = row.ghost and e.ghost_prototype or e.prototype
      local item = proto.items_to_place_this and proto.items_to_place_this[1]
      check(item and not proto.has_flag("placeable-off-grid") and not proto.has_flag("not-blueprintable")
        and e.minable and e.type ~= "character" and proto.type ~= "locomotive"
        and not proto.type:find("wagon", 1, true) and proto.type ~= "car" and proto.type ~= "spider-vehicle", "Not a removable building at index " .. index)
      local actor = bot or player
      check(allow_move or actor.can_reach_entity(e), "Outside character reach at index " .. index)
      if not row.ghost and (bot or not engineer.enabled(player)) then
        check(actor.get_main_inventory().can_insert{name=item.name, count=item.count, quality=e.quality},
          "Make inventory space before dismantling at index " .. index)
      end
      return e
    end
  end
  error("Missing or changed target at index " .. index .. ". Inspect the area again.", 0)
end

function M.preflight(player, args, after_move)
  check(player.controller_type == defines.controllers.character and player.character
    and not player.cheat_mode and (engineer.enabled(player) or not player.driving), "Requires normal character control on foot")
  check(args.confirm == true, "Explicit removal confirmation required")
  local rows = args.entities
  check(type(rows) == "table" and #rows > 0 and #rows <= 64, "Expected 1-64 targets")
  local seen, outside = {}, false
  local independent = engineer.enabled(player)
  if independent then engineer.require_docked(engineer.current(player)) end
  local allow_move = independent or (args.auto_position == true and not after_move)
  for i, row in ipairs(rows) do
    local e = target(player, row, i, allow_move, independent and engineer.current(player) or nil)
    if allow_move and not independent and not player.can_reach_entity(e) then outside = true end
    check(not seen[e.unit_number], "Duplicate removal at index " .. i)
    seen[e.unit_number] = true
  end
  if independent or outside then
    local pos = independent and work.route(player,rows,prototypes.entity[engineer.name].reach_distance)
    if not independent then pos = work.find(player,rows,player.reach_distance) end
    check(pos, "No visible free work position within reach of the entire removal batch.")
    return pos
  end
end

function M.run(player, args, review)
  local pos = M.preflight(player, args)
  local bot
  if engineer.enabled(player) then
    work.check(pos,review)
    bot = engineer.get(player)
    -- The full route and all identities were checked above. Validate native reach at each stop.
  else
    work.move(player, pos, review)
    if pos then M.preflight(player, args, true) end
  end
  local result = {work_position=pos, count=#args.entities, removed=0, structures=0, ghosts=0, complete=false}
  local step = 1
  if bot then
    result.work_position = {x=pos.x,y=pos.y}
    result.stops = pos.stops and #pos.stops or 1
  end
  for i, row in ipairs(args.entities) do
    local ok, err = pcall(function()
      if bot then step = work.visit(player,bot,pos,i,step) end
      local entity = target(player, row, i, false, bot)
      local actor = bot or player
      check(actor.mine_entity(entity, false) and not entity.valid,
        "Factorio refused removal. Check inventory and inspect before retrying.")
    end)
    if not ok then
      result.failed_index, result.error = i, tostring(err)
      return result
    end
    result.removed = i
    local kind = row.ghost and "ghosts" or "structures"
    result[kind] = result[kind] + 1
  end
  result.complete = true
  return result
end

return M
