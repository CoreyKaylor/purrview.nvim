-- Run mini.test specs: `nvim --clean --headless -u tests/minimal_init.lua
-- -l scripts/test.lua [unit|functional|<file>]`.
local MiniTest = require("mini.test")
MiniTest.setup()

local arg1 = _G.arg and _G.arg[1] or nil
local find
if arg1 and arg1:match("%.lua$") then
  find = function()
    return { arg1 }
  end
else
  local dirs = arg1 and { "tests/" .. arg1 } or { "tests/unit", "tests/functional" }
  find = function()
    local files = {}
    for _, dir in ipairs(dirs) do
      for name, kind in vim.fs.dir(dir, { depth = 3 }) do
        if kind == "file" and name:match("test_.*%.lua$") then
          files[#files + 1] = dir .. "/" .. name
        end
      end
    end
    table.sort(files)
    return files
  end
end

MiniTest.run({
  collect = { find_files = find },
  execute = {
    reporter = MiniTest.gen_reporter.stdout({ group_depth = 2, quit_on_finish = true }),
  },
})
