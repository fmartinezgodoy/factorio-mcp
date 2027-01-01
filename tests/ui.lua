-- Test only on a temporary mod copy in an isolated --test-scenario.
-- Append this file to the copy's control.lua, after require("chat").
script.on_nth_tick(121, function()
  if game.tick == 0 then return end
  local player = game.connected_players[1]
  local function click(element, name)
    name = name or defines.events.on_gui_click
    script.get_event_handler(name){name = name, element = element, player_index = player.index}
  end
  assert(player.gui.top.copilot_toggle)
  click(player.gui.top.copilot_toggle)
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
  chat.toggle(player)
  assert(not player.gui.screen.copilot_panel)
  local response = {request_id = req.request_id, text = "48. [item=iron-ore]", failed = false}
  assert(chat.answer(player, response).accepted)
  assert(chat.answer(player, response).accepted)
  assert(player.gui.top.copilot_toggle.number == 1 and not chat.matches(req.request_id))
  chat.toggle(player)
  frame = player.gui.screen.copilot_panel
  assert(#frame.transcript.children == 4 and frame.entry.send.enabled)
  assert(frame.transcript.children[4].style.rich_text_setting == defines.rich_text_setting.disabled)
  assert(not player.gui.top.copilot_toggle.number)
  for i = 1, 8 do
    frame.entry.prompt.text = "Next"
    click(frame.entry.send)
    local next_req = chat.poll(player, "turn" .. i)
    assert(next_req.save_id == req.save_id and next_req.request_id ~= req.request_id)
    local answer = {request_id = next_req.request_id, text = "OK", failed = false}
    assert(chat.answer(player, answer).accepted)
  end
  assert(#frame.transcript.children == 24)
  frame.entry.prompt.text = "draft"
  click(frame, defines.events.on_gui_closed)
  assert(not player.gui.screen.copilot_panel)
  click(player.gui.top.copilot_toggle)
  assert(player.gui.screen.copilot_panel.entry.prompt.text == "draft")
  chat.toggle(player)
  log("Passed in-game Codex UI checks.")
  script.finish_test(true)
end)
