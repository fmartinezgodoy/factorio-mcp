-- Intentionally volatile. Neither an approval nor the command survives loading a save.
local M = {lifetime = 3000, heartbeat_limit = 300}
local crafting = require("crafting")
local engineer = require("engineer")
local equipment = require("equipment")
local allowed = {equip_engineer=true, deploy_robots=true, craft_items=true, remove_entities=true, deliver_blueprint=true, place_ghosts=true, build_entities=true, teleport=true, run_lua=true}

local function describe(row)
  local text = row.name .. "  (" .. row.x .. ", " .. row.y .. ")  " ..
    ({[0]="↑", [4]="→", [8]="↓", [12]="←"})[row.direction or 0]
  if row.recipe then text = text .. " · " .. row.recipe end
  if row.belt_type then text = text .. " · " .. row.belt_type end
  return text
end

function M.create(player, action, args, nonce, destination)
  if not allowed[action] or (action ~= "deliver_blueprint" and args.confirm ~= true) then
    error("Invalid proposal", 0)
  end
  local rows = {}
  if action == "equip_engineer" then
    rows = equipment.preflight(player,args).rows
  elseif action == "run_lua" then
    if not player.mod_settings["copilot-allow-lua"].value or type(args.code) ~= "string"
        or #args.code > 512 then error("Read-only Lua is disabled or invalid", 0) end
    rows[1] = args.code
  elseif action == "craft_items" then
    for i, row in ipairs(crafting.preflight(player, args)) do
      rows[i] = {"copilot-chat.craft_row", row.crafts * row.per_craft, row.item, row.crafts, row.recipe}
    end
  elseif action == "remove_entities" then
    for i, row in ipairs(args.entities) do
      rows[i] = {"copilot-chat." .. (row.ghost and "cancel_ghost" or "mine_structure"),
        row.name, row.x, row.y, row.unit_number}
    end
  elseif action == "teleport" then
    rows[1] = "(" .. args.x .. ", " .. args.y .. ")"
  else
    if not args.entities or #args.entities < 1 or #args.entities > 128 then error("Invalid plan", 0) end
    for i, entity in ipairs(args.entities) do rows[i] = describe(entity) end
  end
  return {independent=engineer.enabled(player), id=nonce, destination=destination, action=action, args=args, rows=rows, surface=player.surface,
    character=player.character, force=player.force, started=game.tick, heartbeat=game.tick}
end

function M.current(review, player)
  return engineer.enabled(player) == review.independent and player.character and player.character == review.character and player.surface == review.surface
    and player.force == review.force and game.tick - review.started < M.lifetime
    and game.tick - review.heartbeat < M.heartbeat_limit
end

function M.controls(frame)
  if frame.review then return end
  local bar = frame.add{type="flow", name="review", direction="horizontal"}
  bar.add{type="button", name="reject", caption={"copilot-chat.reject"}, style="red_back_button"}
  bar.add{type="button", name="approve", caption={"copilot-chat.approve"}, style="confirm_button"}
  bar.visible = false
end

function M.display(frame, review, paragraph)
  local list = frame.transcript
  frame.review.visible = review ~= nil and review.decision == nil
  frame.entry.visible = not frame.review.visible
  if not frame.review.visible then return false end
  frame.review.approve.tags = {review_id=review.id}
  frame.review.reject.tags = {review_id=review.id}
  local title = list.add{type="label", style="bold_label",
    caption={"copilot-chat." .. review.action, #review.rows}}
  title.style.font_color = {1, 0.80, 0.47}
  title.style.maximal_width = 338
  title.style.single_line = false
  paragraph(list, review.surface.name)
  if review.destination and review.destination.stops then
    paragraph(list, {"copilot-chat.codex_route",#review.destination.stops})
  elseif review.destination then
    paragraph(list, {review.independent and "copilot-chat.codex_jump" or "copilot-chat.work_jump", review.destination.x, review.destination.y})
  end
  if review.action == "equip_engineer" or review.action == "deploy_robots" then
    if review.action == "deploy_robots" then paragraph(list, {"copilot-chat.dispatch_on"}) end
    paragraph(list, {"copilot-chat.codex_supply"})
  elseif review.action == "craft_items" then
    paragraph(list, {review.independent and "copilot-chat.codex_craft" or "copilot-chat.craft_info"})
  elseif review.action == "remove_entities" then
    local ghosts = 0
    for _, row in ipairs(review.args.entities) do if row.ghost then ghosts = ghosts + 1 end end
    paragraph(list, {"copilot-chat.removal_summary", #review.rows - ghosts, ghosts})
  elseif review.action == "build_entities" then
    if review.independent then paragraph(list, {"copilot-chat.codex_supply"}) end
    local counts, totals = {}, {}
    for _, row in ipairs(review.args.entities) do
      counts[row.name] = (counts[row.name] or 0) + 1
    end
    for name, count in pairs(counts) do totals[#totals+1] = count .. " × " .. name end
    table.sort(totals)
    paragraph(list, table.concat(totals, "  ·  "))
  end
  for _, text in ipairs(review.rows) do paragraph(list, text) end
  list.scroll_to_top()
  return true
end

return M
