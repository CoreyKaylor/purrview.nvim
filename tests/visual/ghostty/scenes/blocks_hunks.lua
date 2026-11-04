-- The blocks tier on the same scene as kitty_hunks.
return {
  setup = function(ctx)
    local common = dofile(ctx.root .. "/tests/integration/herdr/common.lua")
    vim.cmd("colorscheme habamax")
    require("purrview").setup({ renderer = "blocks" })
    common.decorate()
    vim.cmd("normal! 202Gzz")
    common.open(ctx, "blocks", function()
      ctx.done()
    end)
  end,
}
