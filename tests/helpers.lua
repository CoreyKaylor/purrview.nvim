-- Shared test helpers (mini.test).
local MiniTest = require("mini.test")

local H = {}

H.eq = MiniTest.expect.equality
H.neq = MiniTest.expect.no_equality
H.err = MiniTest.expect.error

function H.truthy(v, msg)
  if not v then
    error(msg or ("expected truthy, got " .. vim.inspect(v)), 2)
  end
end

H.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

--- A child Neovim running only purrview. opts.lines/opts.columns size its
--- screen (default 40x120).
function H.new_child(opts)
  opts = opts or {}
  local child = MiniTest.new_child_neovim()
  function child.setup()
    child.restart({ "-u", H.root .. "/tests/minimal_init.lua" })
    child.o.lines = opts.lines or 40
    child.o.columns = opts.columns or 120
    child.lua([[
      _G.T = {}
      _G.T.sent = {}
      local detect = require("purrview.kitty.detect")
      detect._reset()
      detect._set_sink(function(d) table.insert(_G.T.sent, d) end)
    ]])
  end
  return child
end

--- Hooks that start/stop `child` around each case.
function H.hooks(child)
  return {
    pre_case = child.setup,
    post_once = child.stop,
  }
end

--- Wait (up to `ms`, default 2000) in `child` until the Lua expression
--- `expr` is truthy. Assertions follow, so a timeout just lets them fail.
function H.wait_for(child, expr, ms)
  child.lua(string.format("vim.wait(%d, function() return %s end, 10)", ms or 2000, expr))
end

--- Screenshot of only the current window's minimap strip, for
--- MiniTest.expect.reference_screenshot. mini.test numbers attributes in
--- order of first appearance on the whole screen, so anything Neovim draws
--- elsewhere (status line, cursor, Visual) could change the comparison:
--- crop to the strip and renumber its attributes locally.
function H.strip_screenshot(child)
  local shot = child.get_screenshot()
  local g = child.lua_get([[(function()
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    local pos = vim.api.nvim_win_get_position(mm.win)
    return { row = pos[1], col = pos[2], width = vim.api.nvim_win_get_width(mm.win),
      height = vim.api.nvim_win_get_height(mm.win) }
  end)()]])
  local text, attr, codes, next_code = {}, {}, {}, 48
  for r = g.row + 1, g.row + g.height do
    local tl, al = {}, {}
    for c = g.col + 1, g.col + g.width do
      tl[#tl + 1] = shot.text[r][c]
      local a = shot.attr[r][c]
      if not codes[a] then
        codes[a] = string.char(next_code)
        next_code = next_code + 1
      end
      al[#al + 1] = codes[a]
    end
    text[#text + 1], attr[#attr + 1] = tl, al
  end
  -- The screenshot metatable formats any { text, attr } grid.
  return setmetatable({ text = text, attr = attr }, getmetatable(shot))
end

--- Buffer content: `n` lines of Lua-ish code.
function H.code_lines(n)
  local lines = {}
  for i = 1, n do
    if i % 7 == 0 then
      lines[i] = ""
    else
      lines[i] = string.rep("  ", i % 4) .. ("local value_%d = compute(%d) -- note"):format(i, i)
    end
  end
  return lines
end

--- A temporary git repo with `file` committed and staged; returns its path.
function H.git_repo(file, lines)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local function git(...)
    local res = vim.system({ "git", "-C", dir, ... }, { text = true }):wait()
    assert(res.code == 0, (res.stderr or "") .. table.concat({ ... }, " "))
  end
  git("init", "-q")
  git("config", "user.email", "test@example.com")
  git("config", "user.name", "purrview test")
  git("config", "commit.gpgsign", "false")
  vim.fn.writefile(lines, dir .. "/" .. file)
  git("add", file)
  git("commit", "-q", "-m", "init")
  return dir
end

return H
