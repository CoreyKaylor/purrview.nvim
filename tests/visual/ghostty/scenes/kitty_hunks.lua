-- Kitty tier with hunks, a current hunk and diagnostics: the rails and
-- tints must stand out from the code shape.
return {
  setup = function(ctx)
    local common = dofile(ctx.root .. "/tests/integration/herdr/common.lua")
    vim.cmd("colorscheme habamax")
    require("purrview").setup({ renderer = "kitty" })
    common.decorate()
    vim.cmd("normal! 202Gzz")
    common.open(ctx, "kitty", function()
      ctx.done()
    end)
  end,
}
