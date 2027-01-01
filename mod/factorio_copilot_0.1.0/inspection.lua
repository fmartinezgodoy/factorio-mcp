local player_actions = require("player_actions")
local engineer = require("engineer")
local M = {inspect_engineer=engineer.inspect}
local statuses = {}
for name, value in pairs(defines.entity_status) do statuses[value] = name end

local function summary(entity)
  local pos = entity.position
  local data = {
    name = entity.name, x = pos.x, y = pos.y, direction = entity.direction,
    status = statuses[entity.status]
  }
  if entity.unit_number then data.unit_number = entity.unit_number end
  if entity.type == "resource" then data.amount = entity.amount end
  if entity.type == "entity-ghost" then data.ghost = entity.ghost_name end
  return data
end

function M.inspect_area(player, args)
  local center = player.position
  if args.x ~= nil or args.y ~= nil then center = player_actions.position(args.x, args.y) end
  if not engineer.known(player, center) then error("Center outside visibility.", 0) end
  local radius = args.radius or 12
  if type(radius) ~= "number" or radius % 1 ~= 0 or radius < 1 or radius > 32 then
    error("Radius must be an integer from 1 to 32.", 0)
  end
  if args.name ~= nil and (type(args.name) ~= "string" or not prototypes.entity[args.name]) then
    error("Unknown entity name.", 0)
  end
  local entities = player.surface.find_entities_filtered{
    position = center, radius = radius, name = args.name, force = {player.force, "neutral"}
  }
  local result = {
    surface = player.surface.name, center = center, radius = radius, tick = game.tick,
    entities = {}, counts = {}, total = 0, truncated = false
  }
  local budget = 7400
  for _, entity in ipairs(entities) do
    if engineer.known(player, entity.position) then
      local name = entity.name
      result.total = result.total + 1
      if result.counts[name] then
        result.counts[name] = result.counts[name] + 1
      elseif budget > #name + 20 then
        result.counts[name] = 1
        budget = budget - #name - 20
      else
        result.truncated = true
      end
      if budget > 0 and #result.entities < 56 then
        local record = summary(entity)
        local size = #helpers.table_to_json(record) + 1
        if size <= budget then
          result.entities[#result.entities + 1] = record
          budget = budget - size
        end
      end
    end
  end
  result.truncated = result.truncated or result.total > #result.entities
  return result
end

function M.inspect_machine(player, args)
  local pos = player_actions.position(args.x, args.y)
  if not engineer.known(player, pos) then error("Position outside visibility.", 0) end
  local entities = player.surface.find_entities_filtered{position = pos, force = player.force}
  for _, entity in ipairs(entities) do
    if entity.type ~= "character" and engineer.known(player, entity.position) then
      local data = summary(entity)
      data.type, data.energy_joules = entity.type, entity.energy
      data.inventories = {}
      for index = 1, entity.get_max_inventory_index() do
        local inventory = entity.get_inventory(index)
        if inventory then
          local key = entity.get_inventory_name(index) or tostring(index)
          data.inventories[key] = inventory.get_contents()
        end
      end
      data.fluids = entity.get_fluid_contents()
      if entity.type == "assembling-machine" or entity.type == "furnace" or entity.type == "rocket-silo" then
        local recipe = entity.get_recipe()
        data.recipe = recipe and recipe.name
        data.crafting_progress = entity.crafting_progress
      end
      return data
    end
  end
  error("No visible friendly machine at these coordinates.", 0)
end

function M.inspect_inventory(player)
  local items = player.get_main_inventory().get_contents()
  local data = {
    position = player.position, surface = player.surface.name, tick = game.tick, build_distance = player.build_distance,
    teleport_cooldown_ticks = player_actions.remaining(player), items = {}, total_stacks_by_quality = #items
  }
  local size = 0
  for i, item in ipairs(items) do
    size = size + #helpers.table_to_json(item) + 1
    if size > 7400 then break end
    data.items[i] = item
  end
  data.truncated = #data.items < #items
  return data
end

function M.production(player, args)
  local item = args.item
  if type(item) ~= "string" or not prototypes.item[item] then error("Unknown item.", 0) end
  local stats = player.force.get_item_production_statistics(player.surface)
  local function rate(category)
    return stats.get_flow_count{
      name = item, category = category, precision_index = defines.flow_precision_index.one_minute
    }
  end
  return {
    item = item, quality = "normal", surface = player.surface.name, tick = game.tick,
    produced_per_minute = rate("input"), consumed_per_minute = rate("output"),
    produced_total = stats.get_input_count(item), consumed_total = stats.get_output_count(item)
  }
end

local function available(technology)
  if not technology.enabled or technology.researched or technology.prototype.hidden then return false end
  for _, prerequisite in pairs(technology.prerequisites) do
    if not prerequisite.researched then return false end
  end
  return true
end

function M.research(player, args)
  local force = player.force
  local current = force.current_research
  local data = {current = current and current.name, progress = current and force.research_progress or 0}
  if args.recipe ~= nil then
    local recipe = type(args.recipe) == "string" and force.recipes[args.recipe]
    if not recipe or recipe.hidden then error("Unknown recipe.", 0) end
    data.recipe = {
      name = recipe.name, enabled = recipe.enabled, seconds = recipe.energy,
      categories = recipe.categories, ingredients = recipe.ingredients, products = recipe.products
    }
  end
  if args.technology ~= nil then
    local tech = type(args.technology) == "string" and force.technologies[args.technology]
    if not tech or tech.prototype.hidden then error("Unknown technology.", 0) end
    local missing = {}
    for name, prerequisite in pairs(tech.prerequisites) do
      if not prerequisite.researched then missing[#missing + 1] = name end
    end
    data.technology = {
      name = tech.name, researched = tech.researched, enabled = tech.enabled,
      prerequisites_missing = missing, units = tech.research_unit_count,
      science_packs = tech.research_unit_ingredients
    }
  end
  if not data.technology and not data.recipe then
    data.available, data.truncated = {}, false
    for name, tech in pairs(force.technologies) do
      if available(tech) then
        if #data.available >= 64 then data.truncated = true break end
        data.available[#data.available + 1] = name
      end
    end
  end
  return data
end


function M.recipe_stats(player, args)
  local recipe = player.force.recipes[args.recipe]
  local machine = prototypes.entity[args.machine]
  if not recipe or recipe.hidden or not recipe.enabled then error("Recipe unavailable.", 0) end
  if not machine or (machine.type ~= "assembling-machine" and machine.type ~= "furnace") then
    error("Expected an assembler or furnace.", 0)
  end
  local unlock = player.force.recipes[args.machine]
  if not unlock or not unlock.enabled or unlock.hidden then error("Machine unavailable.", 0) end
  local compatible = false
  for _, category in ipairs(recipe.categories) do
    if machine.crafting_categories[category] then compatible = true end
  end
  if not compatible or (machine.fixed_recipe and machine.fixed_recipe.name ~= recipe.name) then
    error("Recipe incompatible with this machine.", 0)
  end
  local output = 0
  for _, product in ipairs(recipe.products) do
    if product.name == args.product then
      local amount = product.amount or (product.amount_min + product.amount_max) / 2
      output = output + amount * (product.probability or 1)
    end
  end
  if output <= 0 then error("Product not found in recipe.", 0) end
  local ingredients = {}
  for _, item in ipairs(recipe.ingredients) do
    ingredients[#ingredients + 1] = {name = item.name, amount = item.amount}
  end
  return {speed = machine.get_crafting_speed("normal"), seconds = recipe.energy,
          output = output, ingredients = ingredients}
end

return M
