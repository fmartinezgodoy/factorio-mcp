-- Loaded only by the isolated --test-scenario runner.
local chest, requester, bot, biter, order
script.on_nth_tick(121,function()
  local p = game.connected_players[1]
  local s = p.surface
  if game.tick == 0 then return end
  if game.tick == 121 then
    local function prepare(x)
      s.request_to_generate_chunks({x,180},1)
      s.force_generate_chunk_requests()
      for _,e in pairs(s.find_entities_filtered{area={{x-8,172},{x+8,188}},force="neutral"}) do e.destroy() end
      local tiles = {}
      for i=x-8,x+8 do
        for j=172,188 do tiles[#tiles+1] = {name="grass-1",position={i,j}} end
      end
      s.set_tiles(tiles)
      p.force.chart(s,{{x-8,172},{x+8,188}})
    end
    prepare(180)
    prepare(360)
    chest = assert(s.create_entity{name="wooden-chest",position={180.5,180.5},force=p.force})
    requester = assert(s.create_entity{name="requester-chest",position={182.5,180.5},force=p.force})
    assert(requester.insert{name="iron-plate",count=50} == 50)
    assert(chest.insert{name="iron-plate",count=5} == 5)
    assert(chest.insert{name="transport-belt",count=2} == 2)
    assert(p.insert{name="iron-plate",count=1} == 1)
    assert(p.cursor_stack.set_stack{name="wood",count=1})
    return
  end
  if game.tick == 242 then
    assert(engineer.enabled(p) and not engineer.current(p))
    local status = execute("inspect_engineer",p,{})
    assert(status.enabled and not status.present)
    assert(not pcall(execute,"build_entities",p,{confirm=true,entities={{name="transport-belt",x=99000.5,y=1.5}}}))
    assert(not pcall(execute,"craft_items",p,{confirm=true,items={{recipe="transport-belt",count=6}}}))
    local request = {confirm=true,items={{recipe="transport-belt",count=4}}}
    local queue = execute("inspect_crafting",p,{recipes={"transport-belt"}})
    assert(queue.recipes[1].craftable_items == 4 and not engineer.current(p))
    local result = execute("craft_items",p,request)
    assert(result.complete and result.supplies.chests["iron-plate"] == 5 and result.supplies.backpack["iron-plate"] == 1)
    bot = assert(engineer.current(p))
    assert(bot.position.x < 10 and bot.crafting_queue_size == 2 and p.crafting_queue_size == 0)
    assert(bot.player == nil and bot ~= p.character and #game.players == 1)
    assert(not bot.destructible and not bot.is_military_target and not bot.operable and not bot.minable)
    assert(not bot.prototype.tool_attack_result or #bot.prototype.tool_attack_result == 0)
    assert(bot.get_inventory(defines.inventory.character_guns).is_empty())
    assert(bot.get_inventory(defines.inventory.character_ammo).is_empty())
    assert(requester.get_item_count("iron-plate") == 50)
    return
  end
  if game.tick > 242 and game.tick < 1210 then return end
  if game.tick == 1210 then
    assert(not p.force.is_chunk_visible(s,{11,5}) and p.force.is_chunk_charted(s,{11,5}))
    assert(bot.get_item_count("transport-belt") == 4)
    order = {confirm=true,entities={}}
    for x=357,363 do order.entities[#order.entities+1] = {name="transport-belt",x=x+0.5,y=180.5,direction=4} end
    local preview = execute("preview_blueprint",p,order)
    assert(preview.worker == "codex" and not next(preview.missing_from_inventory))
    assert(execute("place_ghosts",p,{confirm=true,entities={order.entities[1]}}).placed == 1)
    assert(p.get_item_count("transport-belt") == 12 and chest.get_item_count("transport-belt") == 2)
    local built = execute("build_entities",p,order)
    assert(built.complete and built.placed == 7 and built.supplies.chests["transport-belt"] == 2)
    assert(built.supplies.backpack["transport-belt"] == 1)
    assert(p.get_item_count("transport-belt") == 11 and bot.get_item_count("transport-belt") == 0)
    assert(bot.position.x > 350 and bot.position.y > 170 and p.position.x == 0 and p.position.y == 0)
    assert(p.cursor_stack.name == "wood" and player_actions.remaining(p) == 0)
    local belt = assert(s.find_entity("transport-belt",{357.5,180.5}))
    assert(belt.direction == 4 and not s.find_entity("entity-ghost",belt.position))
    local target = {name=belt.name,unit_number=belt.unit_number,x=357.5,y=180.5,ghost=false}
    assert(execute("remove_entities",p,{confirm=true,entities={target}}).structures == 1)
    assert(bot.get_item_count("transport-belt") == 1 and p.get_item_count("transport-belt") == 11)
    assert(not s.find_nearest_enemy{position=bot.position,force="enemy",max_distance=4})
    assert(bot.damage(500,game.forces.enemy,"physical") == 0 and bot.health == bot.max_health)
    biter = assert(s.create_entity{name="small-biter",position={356,178},force="enemy"})
    return
  end
  if game.tick >= 1573 then
    assert(bot.valid and bot.health == bot.max_health and bot == engineer.current(p))
    assert(biter.valid and biter.health == biter.max_health)
    local ai = biter.commandable
    assert(not ai.command or ai.command.target ~= bot)
    assert(not ai.distraction_command or ai.distraction_command.target ~= bot)
    assert(engineer.unload(p,bot) == 1 and bot.position.x < 10)
    assert(bot.get_item_count("transport-belt") == 0 and p.get_item_count("transport-belt") == 12)
    assert(p.position.x == 0 and p.position.y == 0 and p.cursor_stack.name == "wood")
    -- A single confirmation covers work in two different parts of this surface.
    local spread = {confirm=true,entities={
      {name="transport-belt",x=184.5,y=181.5}, {name="transport-belt",x=361.5,y=183.5}}}
    local plan = execute("preview_blueprint",p,spread)
    assert(plan.stops == 2)
    local built = execute("build_entities",p,spread)
    assert(built.complete and built.stops == 2 and built.placed == 2)
    for _,row in ipairs(spread.entities) do
      local belt = assert(s.find_entity(row.name,{row.x,row.y}))
      row.unit_number, row.ghost = belt.unit_number, false
    end
    local removed = execute("remove_entities",p,spread)
    assert(removed.complete and removed.stops == 2 and removed.structures == 2)
    assert(bot.get_item_count("transport-belt") == 2 and p.position.x == 0)
    script.finish_test(true)
  end
end)
