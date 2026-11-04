-- Harness side of the herdr integration tests (run with nvim -l):
--   lib.lua command <scenario> <out>   print the shell command for the pane
--   lib.lua check <scenario> <out>     parse the captured screen and run the
--                                      scenario's expect(r); exit 1 on failure
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local root = vim.fn.fnamemodify(here, ":h:h:h")
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local M = {}

local function scenario(name)
  return dofile(here .. "/scenarios/" .. name .. ".lua")
end

local function shell_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

function M.command(name, out)
  local sc = scenario(name)
  local env = {
    "PURRVIEW_TEST_SETUP=" .. shell_quote(here .. "/driver.lua"),
    "PURRVIEW_IT_SCENARIO=" .. name,
    "PURRVIEW_IT_OUT=" .. shell_quote(out),
  }
  for k, v in pairs(sc.env or {}) do
    env[#env + 1] = k .. "=" .. shell_quote(v)
  end
  local file = sc.file or "tests/fixtures/sample.lua"
  local nvim = table.concat(env, " ")
    .. " "
    .. (vim.env.NVIM or "nvim")
    .. " --clean -u "
    .. shell_quote(root .. "/tests/minimal_init.lua")
    .. " "
    .. shell_quote(file)
  if sc.tmux then
    local conf = out .. "/" .. name .. ".tmux.conf"
    vim.fn.writefile(sc.tmux, conf)
    -- One tmux server per scenario: -f only applies when a server starts.
    local sock = (vim.env.PURRVIEW_IT_TMUX_SOCKET or "purrview-it") .. "-" .. name
    return string.format(
      "exec tmux -L %s -f %s new-session -s %s %s",
      sock,
      shell_quote(conf),
      name,
      shell_quote("exec env " .. nvim)
    )
  end
  return "exec env " .. nvim
end

-- --- ANSI screen parser -------------------------------------------------------

local protocol = require("purrview.kitty.protocol")
local combining = {}
for _, cp in ipairs(protocol.DIACRITICS) do
  combining[cp] = true
end

local function is_combining(cp)
  return combining[cp] or (cp >= 0x300 and cp <= 0x36F) or (cp >= 0xFE20 and cp <= 0xFE2F)
end

local function utf8_codepoints(s, i)
  local b = s:byte(i)
  if b < 0x80 then
    return b, 1
  elseif b < 0xE0 then
    return (b % 0x20) * 0x40 + s:byte(i + 1) % 0x40, 2
  elseif b < 0xF0 then
    return (b % 0x10) * 0x1000 + (s:byte(i + 1) % 0x40) * 0x40 + s:byte(i + 2) % 0x40, 3
  end
  return (b % 0x08) * 0x40000 + (s:byte(i + 1) % 0x40) * 0x1000 + (s:byte(i + 2) % 0x40) * 0x40 + s:byte(i + 3) % 0x40,
    4
end

local function apply_sgr(state, params)
  local p = {}
  for n in (params == "" and "0" or params):gmatch("[^;:]+") do
    p[#p + 1] = tonumber(n) or 0
  end
  local i = 1
  while i <= #p do
    local n = p[i]
    if n == 0 then
      state.fg, state.bg = nil, nil
    elseif n == 38 or n == 48 then
      local key = n == 38 and "fg" or "bg"
      if p[i + 1] == 2 then
        state[key] = (p[i + 2] or 0) * 65536 + (p[i + 3] or 0) * 256 + (p[i + 4] or 0)
        i = i + 4
      elseif p[i + 1] == 5 then
        state[key] = "c" .. tostring(p[i + 2])
        i = i + 2
      end
    elseif n == 39 then
      state.fg = nil
    elseif n == 49 then
      state.bg = nil
    elseif (n >= 30 and n <= 37) or (n >= 90 and n <= 97) then
      state.fg = "c" .. tostring(n >= 90 and n - 82 or n - 30)
    elseif (n >= 40 and n <= 47) or (n >= 100 and n <= 107) then
      state.bg = "c" .. tostring(n >= 100 and n - 92 or n - 40)
    end
    i = i + 1
  end
end

--- rows[r][c] = { ch = string, cp = codepoint, fg, bg } (1-based).
function M.parse(text)
  local rows = { {} }
  local state = {}
  local i, n = 1, #text
  while i <= n do
    local b = text:byte(i)
    if b == 27 then
      local params, final = text:match("^%[([%d;:?]*)([%a@])", i + 1)
      if params then
        if final == "m" then
          apply_sgr(state, params)
        end
        i = i + 2 + #params + 1
      else
        i = i + 2
      end
    elseif b == 13 then
      i = i + 1
    elseif b == 10 then
      rows[#rows + 1] = {}
      i = i + 1
    else
      local cp, len = utf8_codepoints(text, i)
      local ch = text:sub(i, i + len - 1)
      local row = rows[#rows]
      if is_combining(cp) and #row > 0 then
        local prev = row[#row]
        prev.ch = prev.ch .. ch
        prev.marks = prev.marks or {}
        prev.marks[#prev.marks + 1] = cp
      else
        row[#row + 1] = { ch = ch, cp = cp, fg = state.fg, bg = state.bg }
      end
      i = i + len
    end
  end
  return rows
end

-- --- checks -------------------------------------------------------------------

local Result = {}
Result.__index = Result

function Result:expect(cond, msg)
  if not cond then
    table.insert(self.failures, msg)
  end
  return cond
end

function Result:eq(a, b, msg)
  return self:expect(
    vim.deep_equal(a, b),
    string.format("%s: expected %s, got %s", msg, vim.inspect(b), vim.inspect(a))
  )
end

--- Cells of the minimap strip (from the driver's strip geometry).
function Result:strip_rows()
  local s = self.strip
  local out = {}
  if not s then
    return out
  end
  for r = 1, s.height do
    local row = self.rows[s.row + r] or {}
    local cells = {}
    for c = 1, s.width do
      cells[c] = row[s.col + c]
    end
    out[r] = cells
  end
  return out
end

function Result:count(pred)
  local n = 0
  for _, row in ipairs(self:strip_rows()) do
    for _, cell in pairs(row) do
      if cell and pred(cell) then
        n = n + 1
      end
    end
  end
  return n
end

function M.check(name, out)
  local sc = scenario(name)
  local raw = vim.fn.readfile(out .. "/" .. name .. ".json")[1]
  local data = raw and vim.json.decode(raw) or {}
  local ansi = table.concat(vim.fn.readfile(out .. "/" .. name .. ".ansi", "b"), "\n")
  local r = setmetatable({
    info = data.info or {},
    extra = data.extra or {},
    strip = data.strip,
    rows = M.parse(ansi),
    failures = {},
  }, Result)
  if data.error then
    table.insert(r.failures, data.error)
  else
    local ok, err = pcall(sc.expect, r)
    if not ok then
      table.insert(r.failures, "expect error: " .. tostring(err))
    end
  end
  if #r.failures > 0 then
    for _, f in ipairs(r.failures) do
      io.stdout:write("     " .. name .. ": " .. f .. "\n")
    end
    io.stdout:write("     info: " .. vim.inspect(r.info, { newline = " ", indent = "" }) .. "\n")
    os.exit(1)
  end
  os.exit(0)
end

M.PLACEHOLDER = protocol.PLACEHOLDER
M.BRAILLE = function(cp)
  return cp >= 0x2800 and cp <= 0x28FF
end

-- Scenarios' expect() reach these helpers with require("purrview_it_lib").
package.loaded.purrview_it_lib = M

if _G.arg and _G.arg[1] then
  local cmd = _G.arg[1]
  if cmd == "command" then
    io.stdout:write(M.command(_G.arg[2], _G.arg[3]))
    os.exit(0)
  elseif cmd == "check" then
    M.check(_G.arg[2], _G.arg[3])
  end
end

return M
