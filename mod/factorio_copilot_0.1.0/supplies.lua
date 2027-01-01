local engineer = require("engineer")
local M = {}

local function count(inv, name)
  return inv and inv.get_item_count{name=name,quality="normal"} or 0
end

-- Snapshot on demand, never walk the factory on a tick handler.
function M.stock(player)
  local bot = engineer.current(player)
  local stock = {own=bot and bot.get_main_inventory(), pack=player.get_main_inventory(), chests={}, stored={}}
  local containers = player.surface.find_entities_filtered{
    force=player.force, type={"container","logistic-container"}}
  for _, chest in ipairs(containers) do
    local mode = chest.prototype.logistic_mode
    if chest.operable and not chest.to_be_deconstructed() and engineer.known(player,chest.position)
        and mode ~= "requester" and mode ~= "buffer" then
      local inv = chest.get_inventory(defines.inventory.chest)
      if inv and not inv.is_empty() then
        stock.chests[#stock.chests+1] = {entity=chest, inventory=inv}
        for _, item in ipairs(inv.get_contents()) do
          if item.quality == "normal" then
            stock.stored[item.name] = (stock.stored[item.name] or 0) + item.count
          end
        end
      end
    end
  end
  return stock
end

function M.available(stock, name, include_pack)
  return count(stock.own, name) + (stock.stored[name] or 0) + (include_pack and count(stock.pack,name) or 0)
end

function M.missing(stock, items)
  local missing = {}
  for name, qty in pairs(items) do
    local gap = qty - M.available(stock, name, true)
    if gap > 0 then missing[name] = gap end
  end
  return missing
end

-- Transfer real stacks, including health and metadata, and measure partial transfers.
local function take(source, dest, name, needed)
  local id = {name=name, quality="normal"}
  while needed > 0 do
    local stack = source.find_item_stack(id)
    if not stack then break end
    local before = needed
    for i=1,#dest do
      local slot = dest[i]
      if not slot.valid_for_read or (slot.name == name and slot.quality.name == "normal") then
        local n = math.min(stack.count,needed)
        local prior = count(dest,name)
        slot.transfer_stack(stack,n)
        local moved = count(dest,name) - prior
        needed = needed - moved
        -- A sorted source inventory may have shifted another stack into this slot.
        if moved > 0 then break end
      end
    end
    if needed == before then break end
  end
  return needed
end

function M.collect(player, bot, stock, items)
  local dest, report = bot.get_main_inventory(), {chests={}, backpack={}}
  local need, slots, empty = {}, 0, dest.count_empty_stacks()
  for name, qty in pairs(items) do
    local gap = qty - count(dest, name)
    if gap > 0 then
      if gap > (stock.stored[name] or 0) + count(stock.pack,name) then
        error("Insufficient supplies: " .. name, 0)
      end
      need[name] = gap
      local capacity = dest.get_insertable_count{name=name,quality="normal"}
      local size = prototypes.item[name].stack_size
      local room_in_stacks = math.max(0,capacity - empty*size)
      slots = slots + math.ceil(math.max(0,gap - room_in_stacks) / size)
    end
  end
  if slots > empty then error("Codex inventory full. Use /codex-return", 0) end
  local function visit(entity, inv, totals)
    for name, qty in pairs(need) do
      if count(inv,name) > 0 then
        engineer.visit(player,bot,entity)
        local left = take(inv,dest,name,qty)
        totals[name] = (totals[name] or 0) + qty - left
        need[name] = left > 0 and left or nil
      end
    end
  end
  for _, source in ipairs(stock.chests) do
    if not next(need) then break end
    visit(source.entity,source.inventory,report.chests)
  end
  if next(need) then visit(player.character,stock.pack,report.backpack) end
  if next(need) then error("Transfer incomplete. Check Codex inventory before retrying.", 0) end
  return report
end

return M
