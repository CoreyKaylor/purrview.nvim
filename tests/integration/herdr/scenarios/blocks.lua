-- No truecolor: auto skips the probe (termguicolors is off) and picks the
-- blocks tier, drawn with 256-colour cells.
return {
  setup = function(ctx)
    local common = dofile(ctx.root .. "/tests/integration/herdr/common.lua")
    vim.o.termguicolors = false
    require("purrview").setup()
    common.decorate()
    common.open(ctx, "blocks", function()
      ctx.done()
    end)
  end,
  expect = function(r)
    r:eq(r.info.tier, "blocks", "tier")
    r:eq(r.info.detect, { "cells", "termguicolors is off" }, "detect status")
    r:eq(r.strip and r.strip.width, 2, "strip width")
    r:expect(r:count(function(c)
      return c.ch == "▌"
    end) >= 2, "hunk rail cells")
    r:expect(r:count(function(c)
      return c.ch == "▐"
    end) >= 1, "diagnostic cells")
  end,
}
