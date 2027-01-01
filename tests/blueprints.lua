-- Integration test for a disposable, newly created vanilla freeplay character.
-- Copy this file into the mod's tests/ directory. At the top of a test control.lua
-- bind local test = require("tests.blueprints"), then call test(player) after
-- the introductory cutscene has ended and the spawn area is visible.
-- This spends one wooden chest and leaves two ghosts. Never run in a real save.
local blueprints = require("__factorio_copilot__.blueprints")
return function(player)
  local function run(action, args) return blueprints.handle(action, player, args) end
  local function rejects(action, args, fragment)
    local ok, err = pcall(run, action, args)
    assert(not ok and tostring(err):find(fragment, 1, true), tostring(err))
  end
  local function chest(x, y) return {name = "wooden-chest", x = x, y = y} end
  local function free(x, y)
    return player.surface.can_place_entity{
      name = "wooden-chest", position = {x, y}, force = player.force,
      build_check_type = defines.build_check_type.manual
    }
  end

  local x, y
  for dx = -4, 2 do
    for dy = -3, 3 do
      local tx, ty = math.floor(player.position.x) + dx + 0.5, math.floor(player.position.y) + dy + 0.5
      if free(tx, ty) and free(tx + 1, ty) and free(tx + 2, ty) then x, y = tx, ty end
    end
  end
  assert(x, "Need three clear tiles within reach")
  local a, b, c = chest(x, y), chest(x + 1, y), chest(x + 2, y)
  local pair = {entities = {a, b}}
  rejects("place_ghosts", pair, "confirmation")
  rejects("build_entity", c, "confirmation")
  pair.confirm, c.confirm = false, ""
  rejects("place_ghosts", pair, "confirmation")
  rejects("build_entity", c, "confirmation")
  pair.confirm, c.confirm = true, true
  rejects("preview_blueprint", {entities = {}}, "1 to 128")
  rejects("preview_blueprint", {entities = {chest(500000.5, 500000.5)}}, "visible")
  rejects("preview_blueprint", {entities = {a, a}}, "overlap")
  rejects("preview_blueprint", {entities = {chest(x + 0.5, y)}}, "Misaligned")
  rejects("build_entity", {name = "roboport", x = x, y = y, confirm = true}, "unlocked")
  local preview = run("preview_blueprint", pair)
  assert(preview.count == 2 and preview.items["wooden-chest"] == 2 and preview.blueprint)
  assert(player.is_cursor_empty() and free(x, y))
  assert(run("deliver_blueprint", pair).in_cursor)
  rejects("build_entity", c, "cursor")
  assert(player.clear_cursor())

  local inventory = player.get_main_inventory()
  if inventory.get_item_count("wooden-chest") == 0 then
    rejects("build_entity", c, "Missing")
  end
  assert(inventory.insert{name = "wooden-chest", count = 2} == 2)
  local before = inventory.get_item_count("wooden-chest")
  assert(run("build_entity", c).built == "wooden-chest")
  assert(inventory.get_item_count("wooden-chest") == before - 1 and player.is_cursor_empty())
  rejects("build_entity", c, "Blocked")
  assert(run("place_ghosts", pair).placed == 2)
  for _, e in ipairs(pair.entities) do
    local ghost = player.surface.find_entity("entity-ghost", {e.x, e.y})
    assert(ghost and ghost.ghost_name == e.name and ghost.position.x == e.x and ghost.position.y == e.y)
  end
  local repeated = run("place_ghosts", pair)
  assert(repeated.complete and repeated.placed == 0 and repeated.existing_ghosts == 2)
  assert(inventory.get_item_count("wooden-chest") == before - 1)
  log("Blueprint integration checks passed")
end
