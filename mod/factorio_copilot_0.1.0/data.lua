data:extend{{
  type = "sprite",
  name = "copilot-codex",
  filename = "__factorio_copilot__/codex.png",
  size = 40,
  scale = 0.5,
  flags = {"gui-icon"},
}}

data:extend{{
  type = "custom-input",
  name = "copilot-toggle-chat",
  key_sequence = "COMMAND + I",
  consuming = "game-only",
  action = "lua",
}}

-- A real hand-crafting character without a player controller, melee or body blocking.
local engineer = table.deepcopy(data.raw.character.character)
engineer.name = "copilot-engineer"
engineer.flags = {"placeable-off-grid", "not-repairable", "not-flammable", "get-by-unit-number", "not-blueprintable"}
engineer.is_military_target = false
engineer.tool_attack_result = nil
engineer.tool_attack_distance = 0
engineer.guns_inventory_size = 1 -- engine minimum, never equipped
engineer.has_belt_immunity = true
engineer.collision_mask = {layers={water_tile=true}}
engineer.selectable_in_game = false
engineer.item_pickup_distance = 0
engineer.loot_pickup_distance = 0
engineer.map_color = {r=0.25,g=0.55,b=1}
engineer.friendly_map_color = engineer.map_color
data:extend{engineer}
