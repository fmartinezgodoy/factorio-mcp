-- Save only the opaque conversation key, recent messages and UI state.
-- An unsent request is deliberately volatile: loading a save cannot submit a prompt.
local review = require("review")
local M = {}
local open_requested, scroll_due
local pending, last_poll, previous_status, draft
local function state()
  storage.copilot_chat = storage.copilot_chat or {history = {}}
  return storage.copilot_chat
end

local function push(role, text)
  local history = state().history
  history[#history + 1] = {role = role, text = text}
  if #history > 12 then table.remove(history, 1) end
end

local function status(player)
  local token = player.mod_settings["copilot-token"].value
  if #token < 24 or #token > 128 then return "unpaired" end
  if open_requested then return "opening" end
  if pending and pending.review and pending.review.decision == nil then return "reviewing" end
  if pending then return pending.id and "thinking" or "queued" end
  if not last_poll or game.tick - last_poll > 360 then return "offline" end
  return "ready"
end

local function controls(frame)
  review.controls(frame)
  -- Remove the obsolete widget retained in existing saves.
  if frame.entry.dictate then frame.entry.dictate.destroy() end
  if not frame.entry.desktop then
    frame.entry.add{type="button", name="desktop", caption={"copilot-chat.desktop"},
      tooltip={"copilot-chat.desktop_help"}}
  end
end

local function refresh(player)
  local frame = player.gui.screen.copilot_panel
  if not frame or not frame.visible then return end
  controls(frame)
  local current = status(player)
  local ready = current == "ready"
  if current == "reviewing" then
    local remaining = review.lifetime - (game.tick - pending.review.started)
    frame.status.caption = {"copilot-chat.reviewing", math.max(0, math.ceil(remaining / 60))}
  else
    frame.status.caption = {"copilot-chat." .. current}
  end
  frame.status.style.font_color = ready and {0.58, 0.93, 0.7} or {1, 0.82, 0.54}
  frame.entry.send.enabled = ready
  frame.entry.desktop.enabled = ready
  frame.entry.prompt.enabled = not pending
  previous_status = current
end

local function paragraph(list, caption)
  local line = list.add{type = "label", caption = caption}
  line.style.maximal_width = 338
  line.style.single_line = false
  line.style.rich_text_setting = defines.rich_text_setting.disabled
end

-- Layout can be stale until the next GUI pass, especially after unhiding.
local function latest(frame)
  if frame.review and frame.review.visible then scroll_due = nil; return end
  frame.transcript.scroll_to_bottom()
  scroll_due = game.tick + 2
end

local function render(player)
  local frame = player.gui.screen.copilot_panel
  if not frame then return end
  local list, history = frame.transcript, state().history
  list.clear()
  controls(frame)
  if review.display(frame, pending and pending.review, paragraph) then
    refresh(player)
    return
  end
  if #history == 0 then paragraph(list, {"copilot-chat.welcome"}) end
  for _, message in ipairs(history) do
    local label = list.add{type = "label", style = "bold_label",
      caption = {"copilot-chat." .. message.role}}
    label.style.font_color = message.role == "you" and {1, 0.80, 0.47}
      or message.role == "error" and {1, 0.52, 0.44} or {0.54, 0.84, 1}
    paragraph(list, message.text)
  end
  latest(frame)
  refresh(player)
end

local function close(player)
  local frame = player.gui.screen.copilot_panel
  if not frame or not frame.visible then return end
  state().location = frame.location
  draft = frame.entry.prompt.text
  frame.destroy()
end

-- The minimap has no relative GUI anchor. Its bottom edge is about 400 UI
-- units down. Keep the 40-unit button centered 50 units from the right edge.
local function position_button(player, icon)
  local scale, screen = player.display_scale, player.display_resolution
  icon.location = {
    x = math.max(0, math.floor(screen.width - 70 * scale)),
    y = math.max(0, math.floor(math.min(416 * scale, screen.height - 48 * scale)))
  }
end

local function button(player)
  local icon = player.gui.screen.copilot_toggle
  if icon then return icon end
  -- Existing saves can contain the old top-left button.
  local legacy = player.gui.top.copilot_toggle
  if legacy then legacy.destroy() end
  icon = player.gui.screen.add{
    type = "sprite-button", name = "copilot_toggle", style = "mod_gui_button",
    sprite = "copilot-codex", tooltip = {"copilot-chat.tooltip"}
  }
  icon.style.size = 40
  position_button(player, icon)
  if state().unread then icon.number = 1 end
  return icon
end

local function reposition(event)
  local player = game.get_player(event.player_index)
  if not player or game.is_multiplayer() then return end
  local icon = player.gui.screen.copilot_toggle
  if icon then position_button(player, icon) end
end

script.on_event(defines.events.on_player_display_scale_changed, reposition)
script.on_event(defines.events.on_player_display_resolution_changed, reposition)
script.on_event(defines.events.on_player_display_density_scale_changed, reposition)

local function create_panel(player)
  local frame = player.gui.screen.add{type = "frame", name = "copilot_panel", direction = "vertical"}
  frame.style.width = 398
  local scale = player.display_scale
  local screen = player.display_resolution
  local location = state().location or {x = 10 * scale, y = 60 * scale}
  frame.location = {
    x = math.max(0, math.floor(math.min(location.x, screen.width - 398 * scale))),
    y = math.max(0, math.floor(math.min(location.y, screen.height - 448 * scale)))
  }
  local title = frame.add{type = "flow", direction = "horizontal"}
  title.add{type = "label", caption = "Codex", style = "frame_title"}.drag_target = frame
  local handle = title.add{type = "empty-widget", style = "draggable_space_header"}
  handle.style.horizontally_stretchable = true
  handle.style.height = 24
  handle.drag_target = frame
  title.add{type = "sprite-button", name = "copilot_close", style = "frame_action_button",
    sprite = "utility/close", hovered_sprite = "utility/close_black", clicked_sprite = "utility/close_black",
    tooltip = {"copilot-chat.close"}}
  local list = frame.add{type = "scroll-pane", name = "transcript",
    horizontal_scroll_policy = "never", vertical_scroll_policy = "auto"}
  list.style.height = math.max(110, math.min(292, math.floor(player.display_resolution.height / scale) - 235))
  list.style.horizontally_stretchable = true
  local hint = frame.add{type = "label", name = "status"}
  hint.style.single_line = false
  hint.style.maximal_width = 360
  local entry = frame.add{type = "flow", name = "entry", direction = "horizontal"}
  local input = entry.add{type = "textfield", name = "prompt", tooltip = {"copilot-chat.tooltip"}}
  input.style.horizontally_stretchable = true
  input.lose_focus_on_confirm = true
  input.text = draft or ""
  entry.add{type = "button", name = "send", caption = {"copilot-chat.send"}, style = "confirm_button"}
  return frame
end

function M.toggle(player, from_key)
  if game.is_multiplayer() then return end
  local frame = player.gui.screen.copilot_panel
  if frame and frame.visible then
    -- Release keyboard and game controls without destroying the draft or scroll position.
    state().location = frame.location
    frame.entry.prompt.enabled = false
    frame.visible = false
    if player.opened == frame then player.opened = nil end
    return
  end

  local redraw = not frame or state().unread or not frame.review or frame.review.visible or (pending and pending.review)
  frame = frame or create_panel(player)
  frame.visible = true
  frame.bring_to_front()
  if redraw then render(player) else refresh(player) end
  button(player).number = nil
  state().unread = false
  player.opened = frame
  latest(frame)
  -- A focused text field can consume keyboard shortcuts. Keep keyboard toggles reversible.
  if not from_key and frame.entry.prompt.enabled then frame.entry.prompt.focus() end
end

function M.submit(player)
  local frame = player.gui.screen.copilot_panel
  if not frame or not frame.visible or game.is_multiplayer() or status(player) ~= "ready" then return end
  local field = frame.entry.prompt
  if #field.text > 1600 then frame.status.caption = {"copilot-chat.long"} return end
  local text = field.text:match("^%s*(.-)%s*$")
  if text == "" then return end
  field.text = ""
  draft = nil
  push("you", text)
  pending = {text = text, tick = game.tick}
  state().waiting = true
  render(player)
end

function M.matches(id)
  return pending ~= nil and type(id) == "string" and pending.id == id
end

function M.watch(player, nonce)
  if pending or game.is_multiplayer() then return {busy=true} end
  if open_requested then
    state().save_id = state().save_id or nonce
    open_requested.id = open_requested.id or nonce
  end
  return {save_id=state().save_id, open_id=open_requested and open_requested.id, cursor=state().cursor}
end

function M.opened(player, args)
  if not open_requested or not open_requested.id or open_requested.id ~= args.open_id
      or state().save_id ~= args.save_id then return {accepted=false} end
  open_requested = nil
  refresh(player)
  local frame = player.gui.screen.copilot_panel
  if frame and frame.visible then
    frame.status.caption = {args.success and "copilot-chat.opened" or "copilot-chat.open_failed"}
  end
  return {accepted=true}
end

function M.poll(player, nonce)
  last_poll = game.tick
  if not pending then return {ready = false} end
  if not pending.id then
    pending.id = nonce
    state().save_id = state().save_id or nonce
    refresh(player)
  end
  return {ready = true, save_id = state().save_id, request_id = pending.id, prompt = pending.text}
end

local function update_review(player, notify)
  local frame = player.gui.screen.copilot_panel
  if frame and frame.visible then
    render(player)
  elseif notify then
    state().unread = true
    button(player).number = 1
  end
end

function M.propose(player, action, args, nonce, destination)
  if not M.matches(args.copilot_turn) or pending.review or not player.character then
    error("Inactive turn or approval already pending", 0)
  end
  local build = action == "build_entities" or action == "deploy_robots"
  if build and pending.build_requested then
    error("Only one build proposal per turn. Inspect the results and wait for the player.", 0)
  end
  pending.review = review.create(player, action, args, nonce, destination)
  if build then pending.build_requested = true end
  update_review(player, true)
  return {review_id=nonce}
end

function M.review(player, args, perform)
  local proposal = pending and pending.review
  if not M.matches(args.copilot_turn) or not proposal or proposal.id ~= args.review_id then
    error("No matching proposal. Do not retry.", 0)
  end
  if not review.current(proposal, player) then
    pending.review = nil
    update_review(player)
    error("Expired approval. Do not retry.", 0)
  end
  proposal.heartbeat = game.tick
  if proposal.decision == nil then return {awaiting_player=true} end
  -- Consume before executing, even if Factorio refuses the operation.
  pending.review = nil
  if not proposal.decision then error("Player declined. Do not retry.", 0) end
  return perform(proposal.action, player, proposal.args, proposal)
end

local function finish(player, role, text)
  pending = nil
  state().waiting = false
  push(role, text)
  local frame = player.gui.screen.copilot_panel
  if frame and frame.visible then
    render(player)
  else
    state().unread = true
    button(player).number = 1
  end
end

function M.answer(player, args)
  if type(args.request_id) ~= "string" then return {accepted = false} end
  if state().last_answer == args.request_id then return {accepted = true} end
  if not M.matches(args.request_id) or type(args.text) ~= "string" or #args.text > 6000
      or type(args.failed) ~= "boolean" then return {accepted = false} end
  state().last_answer = args.request_id
  local original = pending.text
  finish(player, args.failed and "error" or "codex", args.text)
  if args.failed then
    local frame = player.gui.screen.copilot_panel
    if frame and frame.entry.prompt.text == "" then frame.entry.prompt.text = original
    elseif not frame then draft = original end
  else
    local history = state().history
    history[#history].local_echo = true
  end
  return {accepted = true}
end

local function same_text(a, b)
  if a == b then return true end
  local shorter, longer = a, b
  if #a > #b then shorter, longer = b, a end
  return shorter:sub(-3) == "…" and longer:sub(1, #shorter - 3) == shorter:sub(1, -4)
end

-- Only completed turns from the locally associated conversation. No tool
-- outputs, session IDs or other threads are accepted as chat commands.
function M.sync(player, args)
  local data = state()
  if pending or not data.save_id or args.save_id ~= data.save_id or type(args.cursor) ~= "string"
      or #args.cursor > 80 or type(args.prompt) ~= "string" or type(args.text) ~= "string"
      or #args.prompt > 2000 or #args.text > 6000 then return {accepted=false} end
  if data.cursor == args.cursor then return {accepted=true} end
  if (data.cursor or "") ~= args.previous then return {accepted=false} end
  data.cursor = args.cursor
  if args.skip then return {accepted=true} end
  for i, item in ipairs(data.history) do
    local question = data.history[i-1]
    if item.local_echo and question and question.role == "you"
        and same_text(question.text, args.prompt) and same_text(item.text, args.text) then
      item.local_echo = nil
      return {accepted=true}
    end
  end
  push("you", args.prompt)
  push("codex", args.text)
  update_review(player, true)
  return {accepted=true}
end

local function interact(event)
  local element = event.element
  if not element or not element.valid or element.get_mod() ~= script.mod_name then return end
  local player = game.get_player(event.player_index)
  if not player or game.is_multiplayer() then return end
  if event.name == defines.events.on_gui_closed then
    if element.name == "copilot_panel" then close(player) end
  elseif event.name == defines.events.on_gui_confirmed then
    if element.name == "prompt" then M.submit(player) end
  elseif element.name == "copilot_toggle" then M.toggle(player)
  elseif element.name == "copilot_close" then close(player)
  elseif element.name == "approve" or element.name == "reject" then
    local proposal = pending and pending.review
    local frame = player.gui.screen.copilot_panel
    if event.button == defines.mouse_button_type.left and proposal and proposal.decision == nil
        and proposal.id == element.tags.review_id
        and frame and frame.visible and frame.review.visible and review.current(proposal, player) then
      proposal.decision = element.name == "approve"
      render(player)
    end
  elseif element.name == "desktop" and status(player) == "ready" then
    local frame = player.gui.screen.copilot_panel
    if frame and frame.visible then
      open_requested = {tick=game.tick}
      refresh(player)
    end
  elseif element.name == "send" then M.submit(player) end
end

script.on_event("copilot-toggle-chat", function(event)
  local player = game.get_player(event.player_index)
  if player then M.toggle(player, true) end
end)

script.on_event(defines.events.on_gui_click, interact)
script.on_event(defines.events.on_gui_confirmed, interact)
script.on_event(defines.events.on_gui_closed, interact)
script.on_nth_tick(2, function()
  if not scroll_due or game.tick < scroll_due then return end
  scroll_due = nil
  local player = game.connected_players[1]
  local frame = player and player.gui.screen.copilot_panel
  if frame and frame.visible and not frame.review.visible then frame.transcript.scroll_to_bottom() end
end)

script.on_nth_tick(30, function()
  if game.is_multiplayer() then
    pending, open_requested = nil, nil
    for _, player in pairs(game.connected_players) do
      if player.gui.top.copilot_toggle then player.gui.top.copilot_toggle.destroy() end
      if player.gui.screen.copilot_toggle then player.gui.screen.copilot_toggle.destroy() end
      if player.gui.screen.copilot_panel then player.gui.screen.copilot_panel.destroy() end
    end
    return
  end
  local player = game.connected_players[1]
  if not player then return end
  if not player.gui.screen.copilot_toggle then button(player) end
  if open_requested and game.tick - open_requested.tick > 1200 then open_requested = nil end
  if pending and pending.review and not review.current(pending.review, player) then
    pending.review = nil
    update_review(player)
  end
  if state().waiting and (not pending or game.tick - pending.tick > (pending.id and 36000 or 600)) then
    finish(player, "error", {"copilot-chat.interrupted"})
  elseif player.gui.screen.copilot_panel and player.gui.screen.copilot_panel.visible
      and (previous_status == "reviewing" or previous_status ~= status(player)) then
    refresh(player)
  end
end)

return M
