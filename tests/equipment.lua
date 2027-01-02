-- Temporary world only. The player keeps a separate worn suit and cursor.
local reviews = require("review")
local bot, chest, initial, recalled, deployed
local reactor, port = "fission-reactor-equipment", "personal-roboport-equipment"
local robots, armor = "construction-robot", "power-armor"
local job = {confirm=true,entities={
  {name="transport-belt",x=10.5,y=3.5},{name="transport-belt",x=-10.5,y=3.5}}}

script.on_nth_tick(5,function()
  if game.tick<120 then return end
  local p = game.connected_players[1]
  local inv = p.get_main_inventory()
  local function gear(args)
    args.confirm = true
    return execute("equip_engineer",p,args)
  end
  local function refuse(args,reason)
    local ok,err = pcall(gear,args)
    assert(not ok and tostring(err):find(reason,1,true),tostring(err))
  end
  if not bot then
    assert(p.get_inventory(defines.inventory.character_armor).insert{name="modular-armor",count=1}==1)
    assert(p.cursor_stack.set_stack{name="wood",count=1})
    chest = assert(p.surface.create_entity{name="wooden-chest",position={7.5,-5.5},force=p.force})
    for _,name in ipairs{armor,reactor,port,"power-armor-mk2","battery-equipment"} do
      assert(chest.insert{name=name,count=1}==1)
    end
    chest.get_inventory(defines.inventory.chest).find_item_stack("power-armor-mk2").grid.put{name="personal-laser-defense-equipment"}
    assert(chest.insert{name=robots,count=1}==1)
    assert(inv.insert{name=robots,count=2}==2)
    local state = execute("inspect_equipment",p,{})
    assert(not state.present and state.available[armor]==1 and state.available[robots]==3)
    assert(not state.available["modular-armor"])
    refuse({armor="power-armor-mk2"},"combat")
    refuse({armor=armor,install={{name="personal-laser-defense-equipment",count=1}}},"combat")
    refuse({armor=armor,robots=4},"Missing")
    assert(not engineer.current(p) and chest.get_item_count(armor)==1)
    assert(chest.insert{name=reactor,count=3}==3)
    refuse({armor=armor,install={{name=reactor,count=4}}},"No grid space")
    assert(not engineer.current(p))
    assert(not pcall(execute,"equip_engineer",p,{armor=armor,confirm=false}))
    local args = {armor=armor,robots=2,install={{name=port,count=1},{name=reactor,count=1},
      {name="battery-equipment",count=1}},confirm=true}
    local proposal = reviews.create(p,"equip_engineer",args,"test")
    assert(#proposal.rows==6 and not engineer.current(p))
    local result = gear(args)
    assert(result.armor==armor and #result.modules==3 and result.stowed==2 and not result.dispatch)
    assert(result.supplies.chests[robots]==1 and result.supplies.backpack[robots]==1)
    assert(inv.get_item_count(robots)==1 and chest.get_item_count(armor)==0)
    bot = engineer.current(p)
    assert(bot and bot.grid and bot.get_inventory(defines.inventory.character_guns).is_empty())
    local battery
    for _,e in ipairs(result.modules) do if e.name=="battery-equipment" then battery=e end end
    refuse({remove={{name=port,x=battery.x,y=battery.y}}},"Grid changed")
    assert(#gear{remove={battery}}.modules==2 and bot.get_item_count("battery-equipment")==1)
    assert(not pcall(execute,"deploy_robots",p,{entities=job.entities,confirm=false}))
    assert(not pcall(execute,"deploy_robots",p,{entities={{name="transport-belt",x=99999.5,y=1.5}},confirm=true}))
    assert(execute("place_ghosts",p,{confirm=true,entities={job.entities[1]}}).placed==1)
    initial = game.tick
    return
  end
  assert(game.tick-initial<6000,"Robots never finished")
  if game.tick-initial<1000 then return end
  if not deployed then
    local args = execute("inspect_equipment",p,{})
    assert(not args.dispatch and args.in_flight==0)
    local pos = blueprints.robot_preflight(p,job)
    local review = reviews.create(p,"deploy_robots",job,"job",pos)
    local result = perform("deploy_robots",p,job,review)
    assert(result.dispatch and result.ghosts_placed==1 and result.existing_ghosts==1)
    assert(not result.construction_verified and inv.get_item_count("transport-belt")==10)
    deployed=true
    return
  end
  if engineer.deployed(bot)>0 then
    if not recalled then
      assert(not pcall(engineer.move,p,bot,p.position))
      refuse({armor="none"},"Robots in flight")
      assert(not gear{dispatch=false}.dispatch)
      assert(not pcall(engineer.unload,p,bot))
      recalled=true
    end
    return
  end
  if not recalled then return end
  if not bot.allow_dispatching_robots then
    local state = gear{dispatch=true}
    assert(state.dispatch and state.stowed==2 and state.robot_limit>=10)
    return
  end
  if p.surface.count_entities_filtered{name="transport-belt"}~=2 then return end
  local state = gear{dispatch=false}
  assert(state.stowed==2 and bot.get_item_count("transport-belt")==0)
  assert(gear{armor="none"}.armor=="none")
  assert(#bot.get_main_inventory().find_item_stack(armor).grid.equipment==2)
  assert(#gear{armor=armor}.modules==2)
  assert(chest.insert{name="modular-armor",count=1}==1)
  assert(gear{armor="modular-armor"}.armor=="modular-armor")
  assert(#gear{armor=armor}.modules==2)
  assert(gear{dispatch=true}.dispatch)
  engineer.move(p,bot,{x=2,y=1})
  assert(not bot.allow_dispatching_robots)
  assert(p.position.x==0 and p.position.y==0 and p.cursor_stack.name=="wood")
  assert(p.get_inventory(defines.inventory.character_armor)[1].name=="modular-armor")
  assert(bot==engineer.current(p) and not bot.destructible and not bot.is_military_target)
  script.finish_test(true)
end)
