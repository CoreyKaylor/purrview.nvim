-- Runs inside the Neovim under test (PURRVIEW_TEST_SETUP): loads the
-- scenario named by $PURRVIEW_IT_SCENARIO and calls its setup(ctx) after
-- VimEnter. ctx.done(extra) writes $PURRVIEW_IT_OUT/<name>.json (purrview
-- info + extra) and the <name>.ready marker the harness waits for.
local name = assert(vim.env.PURRVIEW_IT_SCENARIO, "PURRVIEW_IT_SCENARIO")
local out = assert(vim.env.PURRVIEW_IT_OUT, "PURRVIEW_IT_OUT")
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
-- The visual (Ghostty) harness reuses this driver with its own scenes.
local dir = vim.env.PURRVIEW_IT_DIR or (here .. "/scenarios")
local scenario = dofile(dir .. "/" .. name .. ".lua")

local ctx = { name = name, out = out, root = vim.fn.fnamemodify(here, ":h:h:h") }

local function write(data)
  vim.fn.writefile({ vim.json.encode(data) }, out .. "/" .. name .. ".json")
  vim.fn.writefile({}, out .. "/" .. name .. ".ready")
end

function ctx.info()
  return require("purrview").info(0) or {}
end

--- Highlight colour (integer) of a group, for screen assertions.
function ctx.color(group, field)
  return vim.api.nvim_get_hl(0, { name = group, link = false })[field or "fg"]
end

function ctx.done(extra)
  vim.cmd("redraw!")
  -- Give the TUI a moment to flush the final frame before signalling.
  vim.defer_fn(function()
    local data = { info = ctx.info(), extra = extra or {} }
    local mm = require("purrview.editor").get(vim.api.nvim_get_current_win())
    if mm and mm.win then
      local pos = vim.api.nvim_win_get_position(mm.win)
      data.strip = {
        row = pos[1],
        col = pos[2],
        width = vim.api.nvim_win_get_width(mm.win),
        height = vim.api.nvim_win_get_height(mm.win),
      }
      -- Physical cell pixels: the visual harness crops the strip with them.
      data.cell = require("purrview.kitty.detect").cell_size(mm.config)
    end
    write(data)
    ctx.arm_quit()
  end, 150)
end

-- Visual runs quit once the harness has taken its screenshot (or given up).
function ctx.arm_quit()
  if vim.env.PURRVIEW_IT_QUIT_ON_MARKER ~= "1" or ctx.quit_armed then
    return
  end
  ctx.quit_armed = true
  local quit = out .. "/" .. name .. ".quit"
  local timer = vim.uv.new_timer()
  timer:start(
    100,
    100,
    vim.schedule_wrap(function()
      if vim.uv.fs_stat(quit) then
        timer:stop()
        vim.cmd("qa!")
      end
    end)
  )
end

function ctx.fail(msg)
  write({ error = msg, info = ctx.info() })
  ctx.arm_quit()
end

--- Poll pred() every 20ms for up to `ms`, then run fn(ok).
function ctx.wait(pred, ms, fn)
  local deadline = vim.uv.now() + (ms or 3000)
  local function tick()
    local ok, v = pcall(pred)
    if ok and v then
      return fn(true)
    end
    if vim.uv.now() > deadline then
      return fn(false)
    end
    vim.defer_fn(tick, 20)
  end
  tick()
end

function ctx.after(ms, fn)
  vim.defer_fn(fn, ms)
end

vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    -- A scene that never calls done()/fail() must still quit on the marker.
    ctx.arm_quit()
    vim.schedule(function()
      local ok, err = pcall(scenario.setup, ctx)
      if not ok then
        ctx.fail("setup error: " .. tostring(err))
      end
    end)
  end,
})
