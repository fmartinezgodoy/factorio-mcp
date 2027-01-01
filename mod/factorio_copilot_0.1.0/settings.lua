data:extend({
  {
    type = "string-setting",
    name = "copilot-token",
    setting_type = "runtime-per-user",
    default_value = "",
    allow_blank = true,
    order = "a"
  },
  {
    type = "bool-setting",
    name = "copilot-allow-lua",
    setting_type = "runtime-per-user",
    default_value = false,
    order = "b"
  }
})
