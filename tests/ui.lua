local limits = require("review")
-- Test only on a temporary mod copy in an isolated --test-scenario.
-- Append this file to the copy's control.lua, after require("chat").
-- Simulate a save with the original top-left button and an unread reply.
script.on_nth_tick(47, function()
  if game.tick ~= 47 then return end
  local player = game.connected_players[1]
  player.gui.screen.copilot_toggle.destroy()
  player.gui.top.add{type = "sprite-button", name = "copilot_toggle", sprite = "copilot-codex"}
  storage.copilot_chat.unread = true
end)

script.on_nth_tick(121, function()
  if game.tick == 0 then return end
  local player = game.connected_players[1]
  local function click(element, name)
    name = name or defines.events.on_gui_click
    script.get_event_handler(name){name = name, element = element, player_index = player.index,
      button = defines.mouse_button_type.left}
  end
  local icon = player.gui.screen.copilot_toggle
  assert(icon and icon.number == 1 and not player.gui.top.copilot_toggle)
  local scale, screen = player.display_scale, player.display_resolution
  assert(icon.location.x == math.floor(screen.width - 70 * scale))
  assert(icon.location.y == math.floor(416 * scale))
  local input = {player_index = player.index, input_name = "copilot-toggle-chat"}
  local shortcut = script.get_event_handler(input.input_name)
  shortcut(input)
  local original = player.gui.screen.copilot_panel
  assert(original.visible and player.opened == original)
  original.location = {x = 55, y = 111}
  original.entry.prompt.text = "borrador"
  shortcut(input)
  assert(original.valid and not original.visible and player.opened == nil)
  assert(not original.entry.prompt.enabled)
  -- A close event raised while releasing player.opened must not discard the panel.
  click(original, defines.events.on_gui_closed)
  assert(original.valid and not original.visible)
  shortcut(input)
  assert(player.gui.screen.copilot_panel == original and original.visible)
  assert(original.location.x == 55 and original.location.y == 111)
  assert(original.entry.prompt.enabled and original.entry.prompt.text == "borrador")
  shortcut(input)
  assert(not original.visible)
  icon.location = {x = 0, y = 0}
  script.get_event_handler(defines.events.on_player_display_resolution_changed)(input)
  assert(icon.location.x == math.floor(screen.width - 70 * scale))
  assert(icon.location.y == math.floor(416 * scale))
  click(icon)
  local frame = player.gui.screen.copilot_panel
  assert(frame and not frame.entry.send.enabled)
  assert(not chat.poll(player, "ping").ready)
  local text = "¿Cuántos hornos? [item=iron-ore]"
  frame.entry.prompt.text = text
  click(frame.entry.prompt, defines.events.on_gui_confirmed)
  local req = chat.poll(player, "unique-id")
  assert(req.ready and req.prompt == text and req.request_id == "unique-id")
  assert(chat.matches(req.request_id) and not chat.matches("stale-id"))
  assert(chat.poll(player, "ignored").request_id == req.request_id)
  assert(not frame.entry.send.enabled)
  assert(not chat.answer(player, {request_id = "stale-id", text = "Old", failed = false}).accepted)
  shortcut(input)
  assert(not frame.visible and chat.matches(req.request_id))
  local response = {request_id = req.request_id, text = "48. [item=iron-ore]", failed = false}
  assert(chat.answer(player, response).accepted)
  assert(chat.answer(player, response).accepted)
  assert(player.gui.screen.copilot_toggle.number == 1 and not chat.matches(req.request_id))
  assert(not frame.visible)
  shortcut(input)
  assert(frame == original and frame.visible)
  assert(#frame.transcript.children == 4 and frame.entry.send.enabled)
  assert(frame.transcript.children[4].style.rich_text_setting == defines.rich_text_setting.disabled)
  assert(not player.gui.screen.copilot_toggle.number)
  -- Existing saves lose the old shortcut and preserve drafts on desktop handoff.
  frame.entry.prompt.text = "draft"
  frame.entry.add{type="button", name="dictate"}
  shortcut(input)
  shortcut(input)
  assert(not frame.entry.dictate and frame.entry.desktop)
  click(frame.entry.desktop)
  local launch = chat.watch(player, "launch")
  assert(launch.open_id == "launch" and launch.save_id == req.save_id and not launch.prompt)
  assert(not chat.opened(player, {save_id=req.save_id,open_id="wrong",success=true}).accepted)
  assert(chat.opened(player, {save_id=req.save_id,open_id="launch",success=true}).accepted)
  assert(frame.entry.prompt.text == "draft")
  local sync = {cursor="turn1", previous="", save_id=req.save_id, prompt=text, text=response.text}
  assert(chat.sync(player, sync).accepted and #frame.transcript.children == 4)
  shortcut(input)
  sync.previous, sync.cursor, sync.prompt, sync.text = "turn1", "turn2", "Desktop", "Mirror"
  assert(chat.sync(player, sync).accepted and not frame.visible and icon.number == 1)
  assert(chat.sync(player, sync).accepted)
  sync.save_id, sync.cursor = "other", "turn3"
  assert(not chat.sync(player, sync).accepted)
  shortcut(input)
  assert(#frame.transcript.children == 8 and frame.transcript.children[8].caption == "Mirror")
  assert(frame.entry.prompt.text == "draft")

  frame.entry.prompt.text = "request"
  click(frame.entry.send)
  local turn = chat.poll(player, "review-turn").request_id
  local params = {copilot_turn=turn, confirm=true, x=2, y=3}
  assert(not pcall(execute, "teleport", player, params, "direct"))
  assert(not pcall(execute, "request_teleport", player, {confirm=true}, "missing-turn"))
  shortcut(input)
  local proposal = execute("request_teleport", player, params, "proposal-1")
  assert(proposal.review_id == "proposal-1" and icon.number == 1 and not frame.visible)
  local poll = {copilot_turn=turn, review_id=proposal.review_id}
  assert(not pcall(execute, "chat_review", player, {copilot_turn=turn, review_id="other"}))
  assert(not pcall(execute, "request_teleport", player, params, "second"))
  assert(execute("chat_review", player, poll).awaiting_player)
  shortcut(input)
  assert(frame.review.visible and not frame.entry.visible)
  click(frame.review.reject)
  assert(not pcall(execute, "chat_review", player, poll))
  assert(not pcall(execute, "chat_review", player, poll))
  assert(player.position.x == 0)
  -- Exercise the expiration branch without waiting 50 seconds.
  execute("request_teleport", player, params, "expired")
  poll.review_id = "expired"
  limits.lifetime = 0
  click(frame.review.approve)
  assert(not pcall(execute, "chat_review", player, poll))
  limits.lifetime = 3000
  assert(not frame.review.visible and player.position.x == 0)
  execute("request_run_lua", player, {copilot_turn=turn, code="return 7", confirm=true}, "lua")
  poll.review_id = "lua"
  click(frame.review.approve)
  poll.code = "return 9"
  assert(execute("chat_review", player, poll).value == 7)
  assert(not pcall(execute, "chat_review", player, poll))
  local placed = blueprints.handle("build_entity", player, {name="stone-furnace", x=2, y=-2, confirm=true})
  local furnace = player.surface.find_entity(placed.built, placed.position)
  local remove = {copilot_turn=turn, confirm=true, entities={{unit_number=furnace.unit_number,
    name=furnace.name, ghost=false, x=2, y=-2}}}
  assert(not pcall(execute, "remove_entities", player, remove, "bypass"))
  execute("request_remove_entities", player, remove, "review-removal")
  assert(frame.review.visible and frame.transcript.children[4].caption[1] == "copilot-chat.mine_structure")
  poll.review_id = "review-removal"
  click(frame.review.reject)
  assert(not pcall(execute, "chat_review", player, poll) and furnace.valid)
  execute("request_remove_entities", player, remove, "approved-removal")
  poll.review_id = "approved-removal"
  click(frame.review.approve)
  assert(execute("chat_review", player, poll).removed == 1 and not furnace.valid)
  assert(not pcall(execute, "chat_review", player, poll))
  assert(player.insert{name="iron-plate", count=10} == 10)
  local craft = {copilot_turn=turn, confirm=true, items={{recipe="transport-belt", count=3}}}
  assert(not pcall(execute, "craft_items", player, craft, "direct-craft"))
  execute("request_craft_items", player, craft, "reject-craft")
  poll.review_id = "reject-craft"
  assert(frame.transcript.children[4].caption[1] == "copilot-chat.craft_row")
  click(frame.review.reject)
  assert(not pcall(execute, "chat_review", player, poll) and player.crafting_queue_size == 0)
  execute("request_craft_items", player, craft, "accept-craft")
  poll.review_id = "accept-craft"
  click(frame.review.approve)
  local accepted = execute("chat_review", player, poll)
  assert(accepted.complete and accepted.queued[1].count == 4 and player.get_item_count("iron-plate") == 4)
  assert(not pcall(execute, "chat_review", player, poll))
  local queue = crafting.inspect(player, {recipes={"transport-belt","iron-gear-wheel"}})
  assert(queue.queue_size == 2 and queue.queue[1].prerequisite and queue.recipes[1].queued_items == 4)
  assert(queue.recipes[2].queued_items == 0 and player.get_item_count("transport-belt") == 12)
  local batch = {copilot_turn=turn, auto_position=true, confirm=true, entities={{name="transport-belt",x=10.5,y=0.5}}}
  assert(not pcall(execute, "build_entities", player, batch, "direct-batch"))
  assert(not pcall(execute, "request_build_entity", player, params, "legacy"))
  execute("request_build_entities", player, batch, "one-batch")
  assert(frame.transcript.children[3].caption[1] == "copilot-chat.work_jump")
  poll.review_id = "one-batch"
  click(frame.review.reject)
  assert(not pcall(execute, "chat_review", player, poll))
  assert(player.position.x == 0 and player.position.y == 0)
  assert(not pcall(execute, "request_build_entities", player, batch, "another-batch"))
  assert(not frame.review.visible)
  assert(chat.answer(player, {request_id=turn, text="OK", failed=false}).accepted)

  for i = 1, 8 do
    frame.entry.prompt.text = "Next"
    click(frame.entry.send)
    local next_req = chat.poll(player, "turn" .. i)
    assert(next_req.save_id == req.save_id and next_req.request_id ~= req.request_id)
    local answer = {request_id = next_req.request_id, text = "OK", failed = false}
    assert(chat.answer(player, answer).accepted)
  end
  assert(#frame.transcript.children == 24)
  frame.entry.prompt.text = "No perder"
  click(frame.entry.send)
  local failed = chat.poll(player, "failed")
  assert(chat.answer(player, {request_id=failed.request_id, text="busy", failed=true}).accepted)
  assert(frame.entry.prompt.text == "No perder")
  frame.entry.prompt.text = "draft"
  frame.transcript.scroll_to_top()
  click(frame, defines.events.on_gui_closed)
  assert(not player.gui.screen.copilot_panel)
  shortcut(input)
  assert(player.gui.screen.copilot_panel.entry.prompt.text == "draft")
  chat.toggle(player)
  -- A player-built burner drill, then an electric row on a real resource patch.
  -- Only the temporary test world supplies resources, items and research.
  local surface = player.surface
  for x=-6, -1 do
    for y=-5, 5 do surface.create_entity{name="coal", position={x+0.5,y+0.5}, amount=500} end
  end
  local old = "burner-mining-drill"
  player.cursor_stack.set_stack{name=old, count=1}
  player.build_from_cursor{position={-3,1}, direction=4, build_mode=defines.build_mode.normal}
  assert(player.clear_cursor())
  local drill = surface.find_entity(old, {-3,1})
  assert(drill and drill.last_user == player)
  local order = {confirm=true, entities={{name=old, x=-3, y=1, ghost=false, unit_number=drill.unit_number}}}
  assert(removal.run(player, order).structures == 1 and player.get_item_count(old) == 1)
  local name = "electric-mining-drill"
  player.force.recipes[name].enabled = true
  assert(player.insert{name=name, count=2} == 2)
  local row = {}
  for _,y in ipairs({-3.5,-0.5,2.5}) do row[#row+1] = {name=name, x=-3.5, y=y, direction=4} end
  assert(blueprints.handle("place_ghosts", player, {confirm=true, entities=row}).placed == 3)
  local ghost = surface.find_entity("entity-ghost", {-3.5,2.5})
  assert(blueprints.handle("preview_blueprint", player, {entities=row}).existing_ghosts == 3)
  assert(not pcall(blueprints.handle, "build_entities", player, {confirm=true, entities=row}))
  assert(player.get_item_count(name) == 2 and surface.count_entities_filtered{name="entity-ghost"} == 3)
  local result = blueprints.handle("build_entities", player, {confirm=true, entities={row[1],row[2]}})
  assert(result.complete and result.placed == 2 and player.get_item_count(name) == 0)
  assert(surface.count_entities_filtered{name=name} == 2 and ghost.valid and ghost.ghost_name == name)
  assert(surface.count_entities_filtered{name="entity-ghost"} == 1)
  -- A blocked destination cannot turn into approval for a different jump.
  local far = {confirm=true, auto_position=true, entities={
    {name="transport-belt", x=10.5, y=-2.5}, {name="transport-belt", x=10.5, y=2.5}}}
  local destination = blueprints.preflight(player, far)
  assert(destination and player.position.x == 0)
  local obstruction = surface.create_entity{name="stone-furnace", position=destination, force=player.force}
  assert(obstruction and obstruction.valid)
  local ok, message = pcall(blueprints.handle, "build_entities", player, far, {destination=destination})
  assert(not ok and player.position.x == 0 and player.position.y == 0
    and tostring(message):find("Work position changed", 1, true), tostring(message))
  log("Passed in-game Codex UI checks.")
  script.finish_test(true)
end)
