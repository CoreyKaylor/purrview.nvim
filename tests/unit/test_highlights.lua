local H = dofile("tests/helpers.lua")
local hl = require("purrview.highlights")
local eq = H.eq

local T = MiniTest.new_set()

T["contrast and ensure_contrast"] = function()
  eq(math.floor(hl.contrast(0xFFFFFF, 0x000000)), 21)
  local dim = 0x303830 -- a dim green on near-black
  local boosted = hl.ensure_contrast(dim, 0x1E1E1E, 3)
  eq(hl.contrast(boosted, 0x1E1E1E) >= 3, true)
  eq(hl.ensure_contrast(0xFFFFFF, 0x000000, 3), 0xFFFFFF)
end

T["apply derives marks that meet min_contrast"] = function()
  vim.api.nvim_set_hl(0, "Normal", { fg = 0xD0D0D0, bg = 0x1E1E1E })
  vim.api.nvim_set_hl(0, "Added", { fg = 0x203020 })
  local p = hl.apply({ emphasis = { min_contrast = 4 }, highlights = {} })
  eq(hl.contrast(p.add, p.strip) >= 4, true)
  eq(vim.api.nvim_get_hl(0, { name = "PurrviewAdd" }).fg, p.add)
end

T["config.highlights overrides feed the palette"] = function()
  local p = hl.apply({ emphasis = {}, highlights = { PurrviewChange = { fg = 0x123456 } } })
  eq(p.change, 0x123456)
end

T["transparent colorschemes leave PurrviewNormal bg unset"] = function()
  vim.api.nvim_set_hl(0, "Normal", { fg = 0xD0D0D0 })
  local p = hl.apply({ emphasis = {}, highlights = {} })
  eq(p.strip_bg, nil)
  eq(type(p.strip), "number")
  eq(vim.api.nvim_get_hl(0, { name = "PurrviewNormal", link = false }).bg, nil)

  local opaque = hl.apply({ transparent = false, emphasis = {}, highlights = {} })
  eq(type(opaque.strip_bg), "number")
  eq(vim.api.nvim_get_hl(0, { name = "PurrviewNormal", link = false }).bg, opaque.strip_bg)
end

return T
