-- The builtin index source in a real repo: edits show as hunks after the
-- debounce, and staging the file clears them.
return {
  file = nil, -- set in setup (a temp repo)
  setup = function(ctx)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local function git(...)
      return vim.system({ "git", "-C", dir, ... }, { text = true }):wait().code
    end
    git("init", "-q")
    git("config", "user.email", "it@example.com")
    git("config", "user.name", "purrview it")
    git("config", "commit.gpgsign", "false")
    local src = vim.fn.readfile(ctx.root .. "/tests/fixtures/sample.lua")
    vim.fn.writefile(src, dir .. "/sample.lua")
    git("add", "sample.lua")
    git("commit", "-q", "-m", "init")
    vim.cmd("edit " .. dir .. "/sample.lua")
    require("purrview").setup({ renderer = "braille", git = { debounce_ms = 20 }, debounce_ms = 1 })
    local mm = require("purrview").open(0)
    local stages = {}
    local function marks()
      return #mm:state().marks
    end
    ctx.wait(
      function()
        return mm.source._index() and mm.source._index().loaded
      end,
      4000,
      function(loaded)
        stages.loaded = loaded
        stages.clean = marks()
        vim.api.nvim_buf_set_lines(0, 99, 100, false, { "-- changed by the test" })
        vim.api.nvim_buf_set_lines(0, 300, 300, false, { "-- added 1", "-- added 2", "-- added 3" })
        vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
        ctx.wait(
          function()
            return marks() > 0
          end,
          3000,
          function()
            stages.edited = marks()
            stages.source = mm.source.hunk_source
            vim.cmd("write")
            git("add", "sample.lua")
            vim.api.nvim_exec_autocmds("FocusGained", {})
            ctx.wait(
              function()
                return marks() == 0
              end,
              4000,
              function()
                stages.staged = marks()
                ctx.done(stages)
              end
            )
          end
        )
      end
    )
  end,
  expect = function(r)
    r:eq(r.extra.loaded, true, "index loaded")
    r:eq(r.extra.clean, 0, "no hunks before editing")
    r:eq(r.extra.edited, 4, "marks after editing (1 change + 3 adds)")
    r:eq(r.extra.source, "index", "hunk source")
    r:eq(r.extra.staged, 0, "no hunks after staging")
  end,
}
