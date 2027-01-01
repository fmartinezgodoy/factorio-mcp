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
