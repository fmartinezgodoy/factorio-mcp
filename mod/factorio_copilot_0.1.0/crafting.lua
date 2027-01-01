-- Factorio owns ingredient reservation, intermediate recipes and elapsed time.
local M = {}

local function describe(player, name, queue)
  if type(name) ~= "string" or #name == 0 or #name > 200 then error("Invalid recipe name", 0) end
  local r = player.force.recipes[name]
  local info = {recipe=name, craftable_items=0, queued_items=0}
  if not r or not r.enabled or r.hidden or r.prototype.hidden_from_player_crafting then
    info.reason = "Recipe unavailable"
    return info
  end
  local categories = player.character.prototype.crafting_categories
  local manual = false
  for _, category in ipairs(r.categories) do
    if categories[category] then manual = true break end
  end
  local products = r.products
  local p = products[1]
  if not manual or #products ~= 1 or p.type ~= "item" or not p.amount or p.amount <= 0
      or (p.independent_probability or 1) ~= 1 then
    info.reason = "Requires a standard hand crafting recipe"
    return info
  end
  info.item, info.per_craft = p.name, p.amount
  info.craftable_items = player.get_craftable_count(name) * p.amount
  for _, row in ipairs(queue) do
    if row.recipe == name and not row.prerequisite then
      info.queued_items = info.queued_items + row.count * p.amount
    end
  end
  return info
end

function M.inspect(player, args)
  local names = args.recipes or {}
  if type(names) ~= "table" or #names > 16 then error("Expected up to 16 recipes", 0) end
  local queue = player.crafting_queue or {}
  local result = {queue_size=#queue, progress=player.crafting_queue_progress, queue={}, recipes={}}
  for _, name in ipairs(names) do
    result.recipes[#result.recipes+1] = describe(player, name, queue)
  end
  -- Keep the UDP reply bounded even with a long existing queue.
  local budget = 7500 - #helpers.table_to_json(result)
  for i, row in ipairs(queue) do
    budget = budget - #helpers.table_to_json(row) - 1
    if budget < 0 then result.truncated = true break end
    result.queue[i] = row
  end
  return result
end

function M.preflight(player, args)
  if args.confirm ~= true or not player.character or player.cheat_mode
      or player.controller_type ~= defines.controllers.character then
    error("Confirmed hand crafting requires normal character control", 0)
  end
  if type(args.items) ~= "table" or #args.items < 1 or #args.items > 16 then
    error("Expected 1-16 hand crafting recipes", 0)
  end
  local seen, plan = {}, {}
  for i, row in ipairs(args.items) do
    if type(row) ~= "table" or type(row.count) ~= "number" or row.count % 1 ~= 0
        or row.count < 1 or row.count > 1000 or seen[row.recipe] then
      error("Use distinct recipes and 1-1000 output items each", 0)
    end
    local info = describe(player, row.recipe, {})
    if info.reason then error(info.reason .. ": " .. row.recipe, 0) end
    if info.craftable_items < row.count then
      error("Can hand craft only " .. info.craftable_items .. " × " .. info.item .. " now", 0)
    end
    seen[row.recipe] = true
    info.crafts = math.ceil(row.count / info.per_craft)
    plan[i] = info
  end
  return plan
end

function M.run(player, args)
  local plan = M.preflight(player, args)
  local result = {queued={}, complete=false}
  for i, row in ipairs(plan) do
    -- Earlier recipes may have reserved shared ingredients.
    if player.get_craftable_count(row.recipe) < row.crafts then
      result.failed_index, result.error = i, "Insufficient remaining ingredients. Inspect the queue."
      return result
    end
    local ok, started = pcall(player.begin_crafting, {recipe=row.recipe, count=row.crafts})
    if ok and started > 0 then
      result.queued[i] = {recipe=row.recipe, item=row.item, count=started * row.per_craft}
    end
    if not ok or started ~= row.crafts then
      result.failed_index, result.error = i, "Factorio did not queue the entire order. Inspect the queue."
      return result
    end
  end
  result.complete = true
  return result
end

return M
