-- Plan only the physical ingredients to collect. Factorio queues all actual crafts.
local supplies = require("supplies")
local engineer = require("engineer")
local M = {}

function M.recipe(player, name)
  local r = player.force.recipes[name]
  if not r or not r.enabled or r.hidden or r.prototype.hidden_from_player_crafting
    or player.force.get_hand_crafting_disabled_for_recipe(name) then return end
  local prototype = engineer.enabled(player) and prototypes.entity[engineer.name] or player.character.prototype
  local categories = prototype.crafting_categories
  local products = r.products
  local p = products[1]
  if #products ~= 1 or p.type ~= "item" or not p.amount or p.amount <= 0
      or (p.independent_probability or 1) ~= 1 then return end
  for _, category in ipairs(r.categories) do
    if categories[category] then return r,p end
  end
end

local function resolve(player, stock, rows, include_pack)
  local remaining, inputs, pending = {}, {}, {}
  local function expand(recipe, crafts, depth)
    if depth > 16 or pending[recipe.name] then return false end
    pending[recipe.name] = true
    for _, ingredient in ipairs(recipe.ingredients) do
      if ingredient.type ~= "item" then return false end
      local name = ingredient.name
      local needed = ingredient.amount * crafts
      local have = remaining[name] or supplies.available(stock, name, include_pack)
      local use = math.min(needed, have)
      remaining[name] = have - use
      if use > 0 then inputs[name] = (inputs[name] or 0) + use end
      if needed > use then
        local sub, product = M.recipe(player,name)
        if not sub or product.name ~= name or not recipe.prototype.allow_intermediates
            or not sub.prototype.allow_as_intermediate then return false end
        local n = math.ceil((needed-use)/product.amount)
        if not expand(sub,n,depth+1) then return false end
        -- Surplus output is not available until the queue actually runs.
      end
    end
    pending[recipe.name] = nil
    return true
  end
  for _, row in ipairs(rows) do
    if not expand(player.force.recipes[row.recipe],row.crafts,0) then return nil end
  end
  return inputs
end

function M.inputs(player, stock, rows)
  return resolve(player,stock,rows,false) or resolve(player,stock,rows,true)
end

function M.maximum(player, stock, name, amount)
  local lo, hi = 0, math.ceil(1000/amount)
  while lo < hi do
    local n = math.ceil((lo+hi)/2)
    if resolve(player,stock,{{recipe=name,crafts=n}},true) then lo = n else hi = n-1 end
  end
  return lo*amount
end

return M
