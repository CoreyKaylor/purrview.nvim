-- Tier choice and dispatch: kitty -> braille -> blocks.
--
-- The requested renderer comes from config.renderer (or the
-- vim.g.purrview_renderer / $PURRVIEW_RENDERER overrides). "auto" and
-- "kitty" use the image whenever the host's image_mode is "kitty" (the
-- probe answered, nothing was rejected); otherwise they fall to the best
-- cell tier: braille with truecolor, blocks without.
local detect = require("purrview.kitty.detect")

local M = {}

M.TIERS = { "kitty", "braille", "blocks" }

--- Best cell tier for this UI.
function M.cell_tier()
  if vim.o.termguicolors then
    return "braille"
  end
  return "blocks"
end

--- Tier for a host right now, and why.
function M.tier(host)
  local requested = detect.requested_renderer(host.config)
  if requested == "braille" or requested == "blocks" then
    return requested, "requested"
  end
  if host.image_mode == "kitty" then
    return "kitty", requested == "kitty" and "requested" or "probe"
  end
  local _, why = detect.status()
  return M.cell_tier(), why or "no kitty graphics"
end

--- The tier below `tier` (when painting fails).
function M.below(tier)
  if tier == "kitty" then
    return M.cell_tier()
  end
  return "blocks"
end

return M
