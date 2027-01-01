-- No free-form destination. A work jump only exists as part of a validated batch.
local engineer = require("engineer")
local M = {}

local function usable(player, pos, rows, radius, tiles)
  for _, row in ipairs(rows) do
    if (row.x-pos.x)^2 + (row.y-pos.y)^2 > radius^2 then return false end
  end
  if tiles then
    local box = player.character.prototype.collision_box
    for x=math.floor(pos.x+box.left_top.x), math.floor(pos.x+box.right_bottom.x) do
      for y=math.floor(pos.y+box.left_top.y), math.floor(pos.y+box.right_bottom.y) do
        if tiles[x] and tiles[x][y] then return false end
      end
    end
  end
  return engineer.known(player, pos) and player.surface.can_place_entity{
    name=player.character.name, position=pos, force=player.force, build_check_type=defines.build_check_type.manual
  }
end

function M.find(player, rows, radius, tiles)
  if not player.character or (player.driving and not engineer.enabled(player)) or player.cheat_mode then return nil end
  local left, right, top, bottom = math.huge, -math.huge, math.huge, -math.huge
  for _, row in ipairs(rows) do
    left, right = math.min(left,row.x), math.max(right,row.x)
    top, bottom = math.min(top,row.y), math.max(bottom,row.y)
  end
  -- Search the intersection of the reach bounds, starting at the center.
  -- Quarter tiles include exact midpoints of both odd and even-sized buildings.
  local cx, cy = (left+right)/2, (top+bottom)/2
  local dx = math.floor((radius - (right-left)/2)*4)
  local dy = math.floor((radius - (bottom-top)/2)*4)
  if dx < 0 or dy < 0 then return nil end
  for ring=0, math.min(64, math.max(dx,dy)) do
    for ix=-math.min(dx,ring),math.min(dx,ring) do
      local edge = math.min(dy,ring)
      local step = math.abs(ix) == ring and 1 or math.max(1, 2*edge)
      for iy=-edge,edge,step do
        if math.abs(ix) == ring or math.abs(iy) == ring then
          local pos = {x=cx+ix/4, y=cy+iy/4}
          if usable(player, pos, rows, radius, tiles) then return pos end
        end
      end
    end
  end
end

-- Prefer one stop. For a long line, move only when the next piece is
-- beyond reach. All stops are computed before any inventory is touched.
function M.route(player,rows,radius,tiles)
  local single = M.find(player,rows,radius,tiles)
  if single then return single end
  local stops, pos = {}
  for i,row in ipairs(rows) do
    if not pos or (row.x-pos.x)^2 + (row.y-pos.y)^2 > radius^2 then
      pos = M.find(player,{row},radius,tiles)
      if not pos then return nil end
      stops[#stops+1] = {index=i,position=pos}
    end
  end
  return {x=stops[1].position.x,y=stops[1].position.y,stops=stops}
end

function M.visit(player,bot,route,index,step)
  local stop = route.stops and route.stops[step]
  if stop and stop.index == index then
    engineer.move(player,bot,stop.position)
    return step+1
  elseif not route.stops and index == 1 then
    engineer.move(player,bot,route)
  end
  return step
end

function M.check(pos, review)
  if not pos then return end
  if not review then return end
  local shown = review.destination
  local message = "Work position changed. Inspect the site again."
  if not shown or shown.x ~= pos.x or shown.y ~= pos.y or #(shown.stops or {}) ~= #(pos.stops or {}) then
    error(message,0)
  end
  for i,stop in ipairs(pos.stops or {}) do
    local old = shown.stops[i]
    if stop.index ~= old.index or stop.position.x ~= old.position.x or stop.position.y ~= old.position.y then
      error(message,0)
    end
  end
end

function M.move(player, pos, review)
  M.check(pos,review)
  if not pos then return end
  if not player.teleport(pos, player.surface, false, false, defines.build_check_type.manual) then
    error("Cannot move to the work position", 0)
  end
end

return M
