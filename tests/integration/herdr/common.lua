-- Shared scenario helpers (run inside the Neovim under test).
local M = {}

M.HUNKS = {
  { type = "add", buf_start = 40, buf_count = 12 },
  { type = "change", buf_start = 200, buf_count = 6 },
  { type = "delete", buf_start = 330, buf_count = 0 },
}

--- Stub mini.diff hunks and set diagnostics on the current buffer.
function M.decorate()
  _G.MiniDiff = {
    get_buf_data = function()
      return { hunks = M.HUNKS }
    end,
  }
  local ns = vim.api.nvim_create_namespace("purrview-it")
  vim.diagnostic.set(ns, 0, {
    { lnum = 120, col = 0, message = "boom", severity = vim.diagnostic.severity.ERROR },
    { lnum = 400, col = 0, message = "hmm", severity = vim.diagnostic.severity.WARN },
  })
end

--- Open purrview and call ready() once the wanted tier painted.
function M.open(ctx, tier, ready)
  require("purrview").open(0)
  ctx.wait(
    function()
      local i = ctx.info()
      return i.painted_tier == tier and (tier ~= "kitty" or (i.transmits or 0) >= 1)
    end,
    4000,
    function(ok)
      if not ok then
        return ctx.fail("tier " .. tier .. " never painted")
      end
      ready()
    end
  )
end

return M
