local engineer = require("engineer")
local supplies = require("supplies")
local work = require("work_position")
local M = {}

local function check(ok, message)
  if not ok then error(message, 0) end
end

local function check_surface(surface, conditions)
  for _, c in ipairs(conditions or {}) do
    local value = surface.get_property(c.property)
    check(value >= c.min and value <= c.max, "Incompatible surface property: " .. c.property)
  end
end

-- Only simple, single-item buildings with a researched crafting recipe.
-- In particular, don't infer unlocks from recycling recipes or inventory.
local function placement_item(player, proto)
  local item = proto.items_to_place_this and proto.items_to_place_this[1]
  check(item and item.count == 1 and not proto.has_flag("not-blueprintable")
    and not proto.has_flag("placeable-off-grid"), "Not a grid building: " .. proto.name)
  local result = prototypes.item[item.name].place_result
  check(result and result.name == proto.name, "Unsupported placement for " .. proto.name)
  local recipe = player.force.recipes[item.name]
  if recipe and recipe.enabled and not recipe.hidden then
    for _, product in ipairs(recipe.products) do
      if product.type == "item" and product.name == item.name then return item.name end
    end
  end
  error("No unlocked standard recipe for " .. item.name, 0)
end

local function check_recipe(player, proto, name)
  check(proto.type == "assembling-machine" and type(name) == "string",
    "A recipe can only be set on an assembling machine")
  local recipe = player.force.recipes[name]
  check(recipe and recipe.enabled and not recipe.hidden, "Recipe unavailable: " .. name)
  check(not proto.fixed_recipe or proto.fixed_recipe.name == name, "Machine has a fixed recipe")
  check_surface(player.surface, recipe.prototype.surface_conditions)
  for _, category in ipairs(recipe.categories) do
    if proto.crafting_categories[category] then return end
  end
  error("Recipe incompatible with " .. proto.name, 0)
end

local function claim_footprint(player, plan, e, proto)
  local w, h = proto.tile_width, proto.tile_height
  if e.direction == 4 or e.direction == 12 then w, h = h, w end
  local x, y = e.position.x - w / 2, e.position.y - h / 2
  check(w > 0 and h > 0 and w * h <= 1024 and x % 1 == 0 and y % 1 == 0,
    "Misaligned center or unsupported footprint for " .. e.name)
  plan.left, plan.top = math.min(plan.left, x), math.min(plan.top, y)
  plan.right, plan.bottom = math.max(plan.right, x + w), math.max(plan.bottom, y + h)
  check(plan.right - plan.left <= 256 and plan.bottom - plan.top <= 256,
    "Blueprint exceeds 256 by 256 tiles")
  for cx = math.floor(x / 32), math.floor((x + w - 1) / 32) do
    for cy = math.floor(y / 32), math.floor((y + h - 1) / 32) do
      check(engineer.known(player, {x=cx*32,y=cy*32}), "Footprint outside visible or explored area")
    end
  end
  for tx = x, x + w - 1 do
    plan.tiles[tx] = plan.tiles[tx] or {}
    for ty = y, y + h - 1 do
      check(not plan.tiles[tx][ty], "Entities overlap at index " .. e.entity_number)
      plan.tiles[tx][ty] = true
    end
  end
  -- Only a matching friendly ghost may share the target footprint.
  -- Manual checks also require resources under drills, unlike script builds.
  local area = {{x + 0.01, y + 0.01}, {x + w - 0.01, y + h - 0.01}}
  local under_player = false
  for _, other in pairs(player.surface.find_entities_filtered{area=area}) do
    if other.name == engineer.name then
      -- Non-colliding worker. The human character remains an obstacle.
    elseif other.type == "entity-ghost" then
      check(other.force == player.force and other.ghost_name == e.name
        and other.position.x == e.position.x and other.position.y == e.position.y
        and other.direction == e.direction and other.quality.name == "normal"
        and not plan.existing[e.entity_number] and not e.recipe and not e.type,
        "Blocked by incompatible ghost at index " .. e.entity_number .. ". Inspect before removing.")
      plan.existing[e.entity_number] = other
      plan.matched = plan.matched + 1
    elseif plan.allow_move and other == player.character and not engineer.enabled(player) then
      under_player, plan.player_blocking = true, true
    elseif other.force == player.force then
      error("Blocked position at index " .. e.entity_number .. " (" .. other.name .. ")", 0)
    end
  end
  check(player.surface.can_place_entity{
      name = e.name, position = e.position, direction = e.direction,
      force = player.force, forced = false,
      build_check_type = under_player and defines.build_check_type.manual_ghost or defines.build_check_type.manual
    }, "Blocked position at index " .. e.entity_number)
end

local function validate(player, rows, allow_move)
  check(type(rows) == "table" and #rows >= 1 and #rows <= 128, "Expected 1 to 128 entities")
  local plan = {
    entities = {}, items = {}, tiles = {}, existing = {}, matched = 0, allow_move = allow_move,
    left = math.huge, top = math.huge, right = -math.huge, bottom = -math.huge
  }
  for i = 1, #rows do
    local row = rows[i]
    check(type(row) == "table" and type(row.name) == "string" and
      type(row.x) == "number" and type(row.y) == "number" and
      math.abs(row.x) < 1000000 and math.abs(row.y) < 1000000, "Invalid entity at index " .. i)
    local proto = prototypes.entity[row.name]
    check(proto, "Unknown entity at index " .. i)
    local d = row.direction
    if d == nil then d = 0 end
    check(d == 0 or d == 4 or d == 8 or d == 12, "Expected a cardinal direction (0, 4, 8, 12)")
    local item = placement_item(player, proto)
    check_surface(player.surface, proto.surface_conditions)
    if row.recipe ~= nil then check_recipe(player, proto, row.recipe) end
    local e = {entity_number = i, name = row.name, direction = d,
      position = {x = row.x, y = row.y}, recipe = row.recipe}
    if proto.type == "underground-belt" then
      e.type = row.belt_type
      if e.type == nil then e.type = "input" end
      check(e.type == "input" or e.type == "output", "Invalid underground belt type")
    else
      check(row.belt_type == nil, "Only underground belts accept belt_type")
    end
    claim_footprint(player, plan, e, proto)
    plan.entities[i] = e
    plan.items[item] = (plan.items[item] or 0) + 1
  end
  return plan
end

local function build(player, args)
  check(args.recipe == nil and args.belt_type == nil, "Use a blueprint to specify recipe or belt_type")
  local plan = validate(player, {args})
  local e, item = plan.entities[1], next(plan.items)
  local dx, dy = player.position.x - args.x, player.position.y - args.y
  check(dx * dx + dy * dy <= player.build_distance ^ 2, "Outside character build distance")
  check(player.is_cursor_empty(), "Clear your cursor before building")
  local source = player.get_main_inventory().find_item_stack{name = item, quality = "normal"}
  check(source, "Missing normal-quality item: " .. item)
  local cursor = player.cursor_stack
  check(cursor.transfer_stack(source, 1), "Could not take the item from inventory")
  local ok, placed = pcall(function()
    local params = {position = e.position, direction = e.direction, build_mode = defines.build_mode.normal}
    check(player.can_build_from_cursor(params), "Cannot build from cursor")
    player.build_from_cursor(params)
    return player.surface.find_entity(e.name, e.position)
  end)
  -- Hand the item back on a refused build. Never replace it by spawning a copy.
  if not player.is_cursor_empty() then
    check(player.clear_cursor(), "Check your cursor before issuing another build")
  end
  check(ok and placed and placed.valid and placed.force == player.force, "Build failed, check position and inventory")
  return {built = placed.name, position = placed.position, direction = placed.direction, consumed = item}
end

-- LuaEntity has no build_from_cursor. Reserve a real stack and commit it
-- only once the validated building exists. Keep metadata on a refused build.
local function build_as_engineer(player, bot, row, route, index, step)
  local next_step = work.visit(player, bot, route, index, step)
  local plan = validate(player,{row})
  local e, item = plan.entities[1], next(plan.items)
  check((bot.position.x-row.x)^2 + (bot.position.y-row.y)^2 <= bot.build_distance^2
    and bot.can_place_entity{name=e.name,position=e.position,direction=e.direction}, "Codex cannot place this building")
  local inv = bot.get_main_inventory()
  local source = inv.find_item_stack{name=item,quality="normal"}
  local cursor = bot.cursor_stack
  check(source and not cursor.valid_for_read and cursor.transfer_stack(source,1), "Codex cannot reserve " .. item)
  local health = cursor.health
  local ok, placed = pcall(function()
    if plan.existing[1] then
      local _, revived = plan.existing[1].revive{raise_revive=true,overflow=inv}
      return revived
    end
    return bot.surface.create_entity{name=e.name, position=e.position, direction=e.direction, force=bot.force,
      quality="normal", raise_built=true, create_build_effect_smoke=true}
  end)
  if not ok or not placed or not placed.valid then
    inv.transfer_from_stack(cursor)
    error("Codex placement failed. Inspect the site and inventory.",0)
  end
  cursor.clear()
  if health < 1 and placed.health then placed.health = math.min(placed.health, placed.max_health*health) end
  return {consumed=item, next_step=next_step}
end

local function reach(player, rows)
  local outside, first = 0, nil
  for i, row in ipairs(rows) do
    local dx, dy = player.position.x - row.x, player.position.y - row.y
    if dx * dx + dy * dy > player.build_distance ^ 2 then
      outside, first = outside + 1, first or i
    end
  end
  return outside, first
end

-- Check the entire order before showing it and again just before spending items.
function M.preflight(player, args, after_move)
  check(player.controller_type == defines.controllers.character and player.character and
    not player.cheat_mode, "Requires normal character control")
  check(args.confirm == true, "Explicit confirmation required")
  local independent = engineer.enabled(player)
  check(independent or player.is_cursor_empty(), "Clear your cursor before building")
  local allow_move = args.auto_position == true and not after_move
  local plan = validate(player, args.entities, allow_move)
  for _, row in ipairs(args.entities) do
    check(row.recipe == nil and row.belt_type == nil, "Use a blueprint for recipe or belt_type")
  end
  if independent then
    engineer.require_docked(engineer.current(player))
    local stock = supplies.stock(player)
    local name, qty = next(supplies.missing(stock,plan.items))
    if name then error("Missing normal-quality " .. name .. ": " .. qty, 0) end
    local pos = work.route(player,args.entities,prototypes.entity[engineer.name].build_distance,plan.tiles)
    check(pos, "Codex cannot reach part of this site. Inspect the layout.")
    return pos, stock, plan.items
  end
  local outside, first = reach(player, args.entities)
  if first and not allow_move then
    error(outside .. " outside build distance, first at index " .. first ..
      ". Use auto_position for a work teleport.", 0)
  end
  local inventory = player.get_main_inventory()
  for name, count in pairs(plan.items) do
    local have = inventory.get_item_count{name=name, quality="normal"}
    check(have >= count, "Missing normal-quality " .. name .. ": " .. (count - have))
  end
  if first or plan.player_blocking then
    local pos = work.find(player, args.entities, player.build_distance, plan.tiles)
    check(pos, "No visible free work position within build distance of the entire batch. Check the site or plan smaller areas.")
    return pos
  end
end

local function build_entities(player, args, review)
  local pos, stock, items = M.preflight(player,args)
  local result = {work_position=pos, placed=0, count=#args.entities, complete=false, consumed={}}
  local bot, step = nil, 1
  if stock then
    work.check(pos,review)
    bot = engineer.get(player)
    result.supplies = supplies.collect(player,bot,stock,items)
    result.work_position = {x=pos.x,y=pos.y}
    result.stops = pos.stops and #pos.stops or 1
  else
    work.move(player, pos, review)
    if pos then M.preflight(player, args, true) end
  end
  for i, row in ipairs(args.entities) do
    local ok, value
    if bot then ok, value = pcall(build_as_engineer,player,bot,row,pos,i,step)
    else ok, value = pcall(build,player,row) end
    if not ok then
      result.failed_index, result.error = i, tostring(value)
      return result
    end
    step = value.next_step or step
    result.placed = i
    result.consumed[value.consumed] = (result.consumed[value.consumed] or 0) + 1
  end
  result.complete = true
  return result
end

local function blueprint(action, player, plan, stack)
  check(stack.set_stack{name = "blueprint", count = 1}, "Cannot prepare blueprint")
  local origin = {x = math.floor((plan.left + plan.right) / 2),
                  y = math.floor((plan.top + plan.bottom) / 2)}
  for _, e in ipairs(plan.entities) do
    e.position.x = e.position.x - origin.x
    e.position.y = e.position.y - origin.y
  end
  stack.set_blueprint_entities(plan.entities, false)
  -- The engine can snap blueprint coordinates. Never paste a shifted layout.
  local stored = stack.get_blueprint_entities() or {}
  check(#stored == #plan.entities, "Engine rejected part of the blueprint")
  for _, actual in ipairs(stored) do
    local expected = plan.entities[actual.entity_number]
    check(expected and expected.name == actual.name and expected.recipe == actual.recipe
      and expected.position.x == actual.position.x and expected.position.y == actual.position.y,
      "Engine changed blueprint positions or recipes")
  end

  local result = {count = #stored, origin = origin, items = plan.items, missing_from_inventory = {}}
  local inventory = player.get_main_inventory()
  for name, count in pairs(plan.items) do
    local missing = count - inventory.get_item_count{name = name, quality = "normal"}
    if missing > 0 then result.missing_from_inventory[name] = missing end
  end
  if action == "preview_blueprint" then
    local encoded = stack.export_stack()
    if #encoded <= 4096 then result.blueprint = encoded end
  elseif action == "deliver_blueprint" then
    check(player.is_cursor_empty(), "Clear your cursor to receive the blueprint")
    player.add_to_clipboard(stack)
    player.activate_paste()
    result.in_cursor = player.is_cursor_blueprint()
  else
    local ghosts = stack.build_blueprint{
      surface = player.surface, force = player.force, by_player = player,
      position = origin, build_mode = defines.build_mode.normal, skip_fog_of_war = not engineer.enabled(player)
    }
    result.placed = #ghosts
    result.complete = #ghosts == #stored
  end
  return result
end

-- Use one stop for a personal network. Factorio owns charging, job selection,
-- travel and actual construction, including any other nearby allied orders.
function M.robot_preflight(player,args)
  check(engineer.enabled(player) and player.controller_type == defines.controllers.character
    and player.character and not player.cheat_mode and args.confirm==true,
    "Requires a confirmed independent engineer order")
  local bot = engineer.current(player)
  engineer.require_docked(bot)
  check(bot and bot.grid,"Equip Codex with armor and a personal roboport first")
  check(bot.get_main_inventory().get_item_count{name="construction-robot",quality="normal"}>0,
    "Collect construction robots with equip_engineer first")
  local radius, power = 0, bot.grid.available_in_batteries>0
  for _,e in ipairs(bot.grid.equipment) do
    if e.type=="roboport-equipment" then
      radius = math.max(radius,e.prototype.logistic_parameters.construction_radius)
      power = power or e.energy>0
    elseif e.type=="generator-equipment" or e.type=="solar-panel-equipment" then
      power = true
    end
  end
  check(radius>0 and power,"Install a personal roboport and a power source first")
  local cell = bot.logistic_cell
  if cell and cell.construction_radius>0 then radius = cell.construction_radius end
  local plan = validate(player,args.entities)
  local pos = work.find(player,args.entities,radius,plan.tiles)
  check(pos,"No single explored stop covers this layout within the personal roboport radius")
  local stock = supplies.stock(player)
  local name,qty = next(supplies.missing(stock,plan.items))
  if name then error("Missing normal-quality " .. name .. ": " .. qty,0) end
  return pos,stock,plan.items
end

local function deploy(player,args,review)
  local pos,stock,items = M.robot_preflight(player,args)
  work.check(pos,review)
  local bot = engineer.get(player)
  bot.allow_dispatching_robots = false
  local report = supplies.collect(player,bot,stock,items)
  engineer.move(player,bot,pos)
  local result = M.handle("place_ghosts",player,args)
  bot.allow_dispatching_robots = result.complete
  return {work_position=pos,supplies=report,ghosts_placed=result.placed,
    existing_ghosts=result.existing_ghosts,dispatch=result.complete,construction_verified=false}
end

function M.handle(action, player, args, review)
  if action == "deploy_robots" then return deploy(player,args,review) end
  check(player.controller_type == defines.controllers.character and player.character and
    not player.cheat_mode, "Requires normal character control")
  if action == "place_ghosts" or action == "build_entity" then
    check(args.confirm == true, "Explicit confirmation required")
  end
  if action == "build_entity" then
    if not engineer.enabled(player) then return build(player,args) end
    local result = build_entities(player,{entities={args},confirm=args.confirm},review)
    check(result.complete,result.error)
    return {built=args.name,position={x=args.x,y=args.y},direction=args.direction or 0,
      consumed=next(result.consumed),supplies=result.supplies,work_position=result.work_position}
  end
  if action == "build_entities" then return build_entities(player, args, review) end
  check(action == "preview_blueprint" or action == "deliver_blueprint" or action == "place_ghosts",
    "Unknown blueprint action")
  local plan = validate(player, args.entities, action == "preview_blueprint")
  if action == "place_ghosts" and plan.matched > 0 then
    -- Never paste over existing ghosts: that could change their configuration.
    local missing = {}
    for i, row in ipairs(args.entities) do
      if not plan.existing[i] then missing[#missing+1] = row end
    end
    if #missing == 0 then
      return {count=#args.entities, existing_ghosts=plan.matched, placed=0, complete=true, items=plan.items}
    end
    -- The game centers a paste on its actual contents. Recompute the bounds
    -- after filtering to avoid shifting an asymmetric extension.
    local subset = validate(player, missing)
    subset.items, subset.matched = plan.items, plan.matched
    plan = subset
  end
  local temp = game.create_inventory(1)
  local ok, result = pcall(blueprint, action, player, plan, temp[1])
  temp.destroy()
  if not ok then error(result, 0) end
  result.existing_ghosts = plan.matched
  result.count = #args.entities
  if action == "preview_blueprint" and engineer.enabled(player) then
    local stock = supplies.stock(player)
    result.missing_from_inventory = supplies.missing(stock,plan.items)
    result.worker = "codex"
    result.build_distance = prototypes.entity[engineer.name].build_distance
    local route = work.route(player,args.entities,result.build_distance,plan.tiles)
    result.work_position = route and {x=route.x,y=route.y}
    result.stops = route and (route.stops and #route.stops or 1) or 0
    result.can_auto_position = route ~= nil
    result.out_of_reach = result.can_auto_position and 0 or #args.entities
  elseif action == "preview_blueprint" then
    result.out_of_reach, result.first_out_of_reach = reach(player, args.entities)
    result.build_distance = player.build_distance
    result.player_blocking = plan.player_blocking or false
    if plan.player_blocking or result.out_of_reach > 0 then
      result.work_position = work.find(player, args.entities, player.build_distance, plan.tiles)
      result.can_auto_position = result.work_position ~= nil
    end
  end
  return result
end

return M
