local engineer = require("engineer")
local supplies = require("supplies")
local M = {}

-- Check type as well as name, even on already populated spare suits.
local utility = {
  ["personal-roboport-equipment"]="roboport-equipment",
  ["personal-roboport-mk2-equipment"]="roboport-equipment",
  ["solar-panel-equipment"]="solar-panel-equipment",
  ["fission-reactor-equipment"]="generator-equipment",
  ["battery-equipment"]="battery-equipment",
  ["battery-mk2-equipment"]="battery-equipment",
  ["battery-mk3-equipment"]="battery-equipment",
  ["exoskeleton-equipment"]="movement-bonus-equipment",
  ["night-vision-equipment"]="night-vision-equipment",
  ["belt-immunity-equipment"]="belt-immunity-equipment"
}
local robot = "construction-robot"

local function check(value, message)
  if not value then error(message,0) end
  return value
end

local function slot(bot)
  return bot.get_inventory(defines.inventory.character_armor)[1]
end

local function module(name)
  local item = prototypes.item[name]
  local proto = item and item.place_as_equipment_result
  check(utility[name] and proto and proto.type == utility[name] and proto.name == name
    and proto.take_result and proto.take_result.name == name and not proto.burner_prototype,
    "Unsupported or combat equipment: " .. tostring(name))
  return proto
end

local function find(inv,name)
  return inv and inv.find_item_stack{name=name,quality="normal"}
end

-- Mirror supplies.collect so an unsafe spare never reaches the armor slot.
local function spare(stock,name)
  local suit = find(stock.own,name)
  if suit then return suit end
  for _,source in ipairs(stock.chests) do
    suit = find(source.inventory,name)
    if suit then return suit end
  end
  return find(stock.pack,name)
end

local function status(bot)
  local data = {present=bot~=nil,armor="none",dispatch=false,stowed=0,in_flight=0,modules={}}
  if not bot then return data end
  local armor, grid = slot(bot), bot.grid
  if armor.valid_for_read then data.armor = armor.name end
  data.stowed = bot.get_main_inventory().get_item_count{name=robot,quality="normal"}
  data.in_flight = engineer.deployed(bot)
  if not grid then return data end
  data.width, data.height = grid.width, grid.height
  data.battery_joules, data.battery_capacity = grid.available_in_batteries, grid.battery_capacity
  data.dispatch = bot.allow_dispatching_robots
  local cell = bot.logistic_cell
  local network = cell and cell.logistic_network
  data.radius = cell and cell.construction_radius or 0
  data.transmitting = cell and cell.transmitting or false
  data.robot_limit = network and network.robot_limit or 0
  -- Keep all 100 coordinates of a normal MK2 grid within the UDP budget.
  data.specs = {}
  for i,e in ipairs(grid.equipment) do
    if i > 100 then data.truncated=true break end
    data.specs[e.name] = {width=e.shape.width,height=e.shape.height,capacity=e.max_energy}
    data.modules[i] = {name=e.name,x=e.position.x,y=e.position.y,joules=math.floor(e.energy)}
  end
  return data
end

function M.inspect(player)
  local data = status(engineer.current(player))
  data.enabled = engineer.enabled(player)
  if not data.enabled then return data end
  local stock = supplies.stock(player)
  data.available = {}
  local function include(name)
    local count = supplies.available(stock,name,true)
    if count > 0 then data.available[name] = count end
  end
  include(robot)
  for name in pairs(utility) do
    if prototypes.item[name] then include(name) end
  end
  for name,item in pairs(prototypes.get_item_filtered{{filter="type",type="armor"}}) do
    if item.equipment_grid then include(name) end
  end
  return data
end

-- Ask Factorio to fit the complete layout on a disposable grid. No changes
-- to equipped gear, stored energy, character inventories or the world here.
local function layout(temp, suit, plan)
  check(temp.set_stack{name=suit.name,count=1}, "Cannot preview armor")
  local grid = check(temp.grid,"Armor needs an equipment grid")
  local removed = 0
  for _,e in ipairs(suit.grid.equipment) do
    check(e.quality.name == "normal" and not e.to_be_removed and module(e.name).type == e.type,
      "Only normal utility equipment is allowed")
    local key = e.position.x .. "," .. e.position.y
    if plan.remove[key] == e.name then
      removed = removed + 1
    else
      check(grid.put{name=e.name,position=e.position}, "Incompatible equipment")
    end
  end
  check(removed == plan.removals, "Grid changed. Inspect equipment again.")
  table.sort(plan.install,function(a,b)
    if a.area == b.area then return a.name < b.name end
    return a.area > b.area
  end)
  for _,row in ipairs(plan.install) do
    local e = check(grid.put{name=row.name}, "No grid space for " .. row.name)
    row.position = e.position
  end
  if plan.dispatch then
    for _,e in ipairs(grid.equipment) do
      if e.type == "roboport-equipment" then return end
    end
    error("Install a personal roboport first",0)
  end
end

local function validate_grid(suit,plan)
  check(suit and suit.valid_for_read and suit.quality.name == "normal" and suit.grid,
    "A spare normal armor with an equipment grid is required")
  local temp = game.create_inventory(1)
  local ok,err = pcall(layout,temp[1],suit,plan)
  temp.destroy()
  if not ok then error(err,0) end
end

function M.preflight(player,args)
  check(engineer.enabled(player) and player.character and not player.cheat_mode
    and player.controller_type == defines.controllers.character and args.confirm == true,
    "Requires a confirmed independent engineer order")
  check(args.dispatch == nil or type(args.dispatch) == "boolean", "Invalid dispatch switch")
  local bot = engineer.current(player)
  local worn = bot and slot(bot)
  local current = worn and worn.valid_for_read and worn.name or "none"
  local target = args.armor or current
  local plan = {armor=target,change=target~=current,items={},install={},remove={},removals=0,
    dispatch=args.dispatch==true,rows={}}
  local function row(key,...)
    plan.rows[#plan.rows+1] = {"copilot-chat."..key,...}
  end
  if args.armor then
    if target ~= "none" then
      local proto = prototypes.item[target]
      check(proto and proto.type == "armor" and proto.equipment_grid, "Unknown armor or missing grid")
      if plan.change then plan.items[target] = 1 end
      row("wear",target)
    else row("stow") end
  end
  for _,item in ipairs(args.install or {}) do
    local proto = module(item.name)
    check(type(item.count)=="number" and item.count%1==0 and item.count>0
      and #plan.install+item.count<=100, "Install 1-100 items")
    plan.items[item.name] = (plan.items[item.name] or 0)+item.count
    for i=1,item.count do
      plan.install[#plan.install+1] = {name=item.name, area=proto.shape.width*proto.shape.height}
    end
    row("install",item.count,item.name)
  end
  for _,item in ipairs(args.remove or {}) do
    local key = item.x .. "," .. item.y
    check(not plan.change and not plan.remove[key] and utility[item.name] and plan.removals<100,
      "Remove modules by distinct coordinates before changing armor")
    plan.remove[key] = item.name
    plan.removals = plan.removals+1
    row("uninstall",item.name,item.x,item.y)
  end
  if args.robots ~= nil then
    check(type(args.robots)=="number" and args.robots%1==0 and args.robots>=1 and args.robots<=100,
      "Request 1-100 construction robots")
    plan.items[robot] = args.robots
    row("stock_robots",args.robots)
  end
  plan.recall = #plan.rows==0 and args.dispatch==false
  check(#plan.rows>0 or args.dispatch~=nil,"Empty equipment order")
  row(plan.dispatch and "dispatch_on" or "dispatch_off")
  if plan.recall then return plan end
  engineer.require_docked(bot)
  plan.stock = supplies.stock(player)
  local missing = next(supplies.missing(plan.stock,plan.items))
  if missing then error("Missing normal-quality item: "..missing,0) end
  if target == "none" then
    check(#plan.install==0 and plan.removals==0 and not plan.dispatch, "Equip armor first")
  else
    local suit = worn
    if plan.change then suit = spare(plan.stock,target) end
    validate_grid(suit,plan)
  end
  return plan
end

local function install(bot,inv,row)
  local source, cursor = find(inv,row.name), bot.cursor_stack
  check(source and not cursor.valid_for_read and cursor.transfer_stack(source,1), "Cannot reserve "..row.name)
  local ok,e = pcall(bot.grid.put,{name=row.name,position=row.position,quality="normal"})
  if not ok or not e then
    inv.transfer_from_stack(cursor)
    error("Install failed. Inspect equipment before retrying.",0)
  end
  cursor.clear()
end

function M.run(player,args)
  local plan = M.preflight(player,args)
  if plan.recall then
    local bot = engineer.current(player)
    if bot then bot.allow_dispatching_robots = false end
    return status(bot)
  end
  local bot = engineer.get(player)
  local inv, armor = bot.get_main_inventory(), slot(bot)
  local report = supplies.collect(player,bot,plan.stock,plan.items)
  local old_bonus = armor.valid_for_read and armor.prototype.get_inventory_size_bonus() or 0
  -- Reserve space for a shrinking backpack, the old suit, and each removed module.
  local reserve = plan.removals
  if plan.change and armor.valid_for_read then
    local new_bonus = plan.armor~="none" and prototypes.item[plan.armor].get_inventory_size_bonus() or 0
    reserve = reserve + math.max(0,old_bonus-new_bonus) + (plan.armor=="none" and 1 or 0)
  end
  check(inv.count_empty_stacks()>=reserve,"Free space with /codex-return before changing equipment")
  bot.allow_dispatching_robots = false
  if plan.change then
    if plan.armor == "none" then
      check(inv.transfer_from_stack(armor)==1,"Cannot stow armor")
    else
      local suit = find(inv,plan.armor)
      validate_grid(suit,plan)
      check(armor.swap_stack(suit),"Cannot equip armor")
    end
  end
  for _,row in ipairs(args.remove or {}) do
    local pos = {x=row.x,y=row.y}
    local item = check(bot.grid.take{position=pos},"Cannot remove equipment")
    if inv.insert(item) ~= 1 then
      bot.grid.put{name=item.name,position=pos,quality=item.quality}
      error("Cannot stow equipment",0)
    end
  end
  for _,row in ipairs(plan.install) do install(bot,inv,row) end
  bot.allow_dispatching_robots = plan.dispatch
  local result = status(bot)
  result.supplies = report
  return result
end

return M
