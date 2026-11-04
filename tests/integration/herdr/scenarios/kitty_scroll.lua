-- Scrolling and cursor moves only swap row highlights: no re-transmission,
-- and the viewport band follows (a different bg under the placeholders).
return {
  setup = function(ctx)
    local common = dofile(ctx.root .. "/tests/integration/herdr/common.lua")
    require("purrview").setup({ renderer = "kitty", debounce_ms = 1 })
    common.decorate()
    common.open(ctx, "kitty", function()
      vim.api.nvim_feedkeys(vim.keycode("300Gzz"), "x", false)
      ctx.after(200, function()
        vim.api.nvim_feedkeys(vim.keycode("<C-e><C-e><C-e>"), "x", false)
        ctx.after(200, function()
          local id = ctx.info().image_id
          ctx.done({ viewport_bg = ctx.color("PurrviewKittyImage" .. id .. "Viewport", "bg") })
        end)
      end)
    end)
  end,
  expect = function(r)
    r:eq(r.info.transmits, 1, "transmits after scrolling")
    r:expect((r.info.paints or 0) >= 3, "repainted on scroll")
    local band = r:count(function(c)
      return c.bg == r.extra.viewport_bg
    end)
    r:expect(band > 0, "viewport band rows under the placeholders")
  end,
}
