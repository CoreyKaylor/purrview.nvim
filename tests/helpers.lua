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
