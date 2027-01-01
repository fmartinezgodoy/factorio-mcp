-- Factorio owns ingredient reservation, intermediate recipes and elapsed time.
local engineer = require("engineer")
local supplies = require("supplies")
local handcraft = require("handcraft")
local M = {}

local function describe(player, name, queue, stock)
  if type(name) ~= "string" or #name == 0 or #name > 200 then error("Invalid recipe name", 0) end
  local info = {recipe=name, craftable_items=0, queued_items=0}
  local r, p = handcraft.recipe(player,name)
  if not r then
    info.reason = "Requires an unlocked standard hand crafting recipe"
    return info
  end
  info.item, info.per_craft = p.name, p.amount
  if stock then
    info.craftable_items = handcraft.maximum(player,stock,name,p.amount)
  else
    info.craftable_items = player.get_craftable_count(name) * p.amount
  end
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
  local independent = engineer.enabled(player)
  local actor = player
  if independent then actor = engineer.current(player) end
  local queue = actor and actor.crafting_queue or {}
  local stock = independent and #names > 0 and supplies.stock(player) or nil
  local result = {queue_size=#queue, progress=actor and actor.crafting_queue_progress or 0,
    worker=independent and "codex" or "player", queue={}, recipes={}}
  for _, name in ipairs(names) do
    result.recipes[#result.recipes+1] = describe(player, name, queue, stock)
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
  local stock = engineer.enabled(player) and supplies.stock(player) or nil
  for i, row in ipairs(args.items) do
    if type(row) ~= "table" or type(row.count) ~= "number" or row.count % 1 ~= 0
        or row.count < 1 or row.count > 1000 or seen[row.recipe] then
      error("Use distinct recipes and 1-1000 output items each", 0)
    end
    local info = describe(player, row.recipe, {}, stock)
    if info.reason then error(info.reason .. ": " .. row.recipe, 0) end
    if info.craftable_items < row.count then
      error("Can hand craft only " .. info.craftable_items .. " × " .. info.item .. " now", 0)
    end
    seen[row.recipe] = true
    info.crafts = math.ceil(row.count / info.per_craft)
    plan[i] = info
  end
  if stock then
    local inputs = handcraft.inputs(player,stock,plan)
    if not inputs then error("Insufficient shared ingredients for the entire Codex order",0) end
    return plan, stock, inputs
  end
  return plan
end

function M.run(player, args)
  local plan, stock, inputs = M.preflight(player, args)
  local result = {queued={}, complete=false}
  local actor = player
  if stock then
    actor = engineer.get(player)
    result.supplies = supplies.collect(player,actor,stock,inputs)
  end
  for i, row in ipairs(plan) do
    -- Earlier recipes may have reserved shared ingredients.
    if actor.get_craftable_count(row.recipe) < row.crafts then
      result.failed_index, result.error = i, "Insufficient remaining ingredients. Inspect the queue."
      return result
    end
    local ok, started = pcall(actor.begin_crafting, {recipe=row.recipe, count=row.crafts})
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
