-- Compile only bounded expressions and local bindings over plain snapshots.
-- No loops, user functions, dynamic names, string methods or writes to game state.
local inspection = require("inspection")
local M = {}
local words = {
  ["and"] = true, ["or"] = true, ["not"] = true, ["nil"] = true,
  ["true"] = true, ["false"] = true
}

local numeric = {floor = math.floor, ceil = math.ceil, abs = math.abs, sqrt = math.sqrt}

local function tokenize(source)
  if type(source) ~= "string" or #source > 512 then error("Expected at most 512 bytes of Lua.", 0) end
  local rest, tokens, locals = source, {}, {}
  local in_expr, returning = false, false
  while not returning do
    local variable, expr = rest:match("^%s*local%s+([a-z][%w_]*)%s*=%s*([^;]+);")
    if variable then
      if words[variable] or numeric[variable] or locals[variable] or
          variable == "player" or variable == "inventory" or variable == "research" then
        error("Reserved or repeated local name.", 0)
      end
      tokens[#tokens + 1] = "local " .. variable .. " ="
      rest = rest:match("^[^;]+;%s*(.*)$")
      in_expr = expr
    else
      in_expr = rest:match("^%s*return%s+(.+)$")
      if not in_expr then error("End with return and a read-only expression.", 0) end
      tokens[#tokens + 1] = "return"
      returning = true
    end
    local rest = in_expr
    while #rest > 0 do
      local token = rest:match("^%s+") or rest:match("^%d+%.?%d*")
        or rest:match("^player%.[%w_]+") or rest:match("^research%.[%w_]+")
        or rest:match('^inventory%["[%w_%-%.]+"%]') or rest:match("^inventory%['[%w_%-%.]+'%]")
        or rest:match('^"[%w_%-%. ]*"') or rest:match("^'[%w_%-%. ]*'")
        or rest:match("^[<>~=]=") or rest:match("^[#%+%-%*/%%%^<>()]")
      if not token then
        token = rest:match("^[%a_][%w_]*")
        if not words[token] and not locals[token] and not numeric[token] then error("Unsupported Lua token or identifier.", 0) end
      end
      if not token:match("^%s") then
        tokens[#tokens + 1] = token
        if #tokens > 100 then error("Lua expression too complex.", 0) end
      end
      rest = rest:sub(#token + 1)
    end
    if variable then
      tokens[#tokens + 1] = ";"
      locals[variable] = true
    end
  end
  return table.concat(tokens, " ")
end

function M.run(player, args)
  if not player.mod_settings["copilot-allow-lua"].value or args.confirm ~= true then
    error("Enable read-only Lua in mod settings and explicitly confirm the request.", 0)
  end
  local code = tokenize(args.code)
  local items = {}
  for _, item in ipairs(player.get_main_inventory().get_contents()) do
    items[item.name] = (items[item.name] or 0) + item.count
  end
  local env = {
    inventory = items, research = inspection.research(player, {}),
    player = {x = player.position.x, y = player.position.y, surface = player.surface.name, tick = game.tick}
  }
  for name, fn in pairs(numeric) do env[name] = fn end
  local chunk = load(code, "copilot-expression", "t", env)
  if not chunk then error("Invalid Lua expression.", 0) end
  local ok, value = pcall(chunk)
  if not ok or type(value) == "function" then error("Could not evaluate expression on this snapshot.", 0) end
  if type(value) == "number" and not (math.abs(value) < math.huge) then
    error("Lua result must be finite.", 0)
  end
  return {value = value, kind = type(value)}
end

return M
