-- :checkhealth purrview
local M = {}

function M.check()
  local health = vim.health
  health.start("purrview")
  if vim.fn.has("nvim-0.12") == 1 then
    health.ok("Neovim " .. tostring(vim.version()))
  else
    health.error("Neovim 0.12+ is required")
  end
  if vim.api.nvim_ui_send then
    health.ok("nvim_ui_send available (Kitty graphics transport)")
  else
    health.warn("nvim_ui_send unavailable: the kitty tier is disabled")
  end
  if vim.o.termguicolors then
    health.ok("termguicolors on")
  else
    health.warn("termguicolors off: the blocks tier is used (set termguicolors for braille / kitty)")
  end

  local config = require("purrview.config").get()
  local detect = require("purrview.kitty.detect")
  local requested = detect.requested_renderer(config)
  health.info("requested renderer: " .. requested)
  local status, reason = detect.status()
  if status == "kitty" then
    health.ok("Kitty graphics: supported (transmission: " .. tostring(detect.transmission(config)) .. ")")
  elseif status == "unknown" or status == "probing" then
    health.info("Kitty graphics: not probed yet (open a minimap first)")
  else
    health.warn("Kitty graphics: unavailable" .. (reason and (" — " .. reason) or ""))
  end
  if detect.passthrough() == "tmux" then
    health.info("inside tmux: graphics use DCS passthrough (needs allow-passthrough on)")
  end
  local ok, cell = pcall(detect.cell_size, config)
  if ok and cell then
    health.info(string.format("cell size: %dx%d px", cell.w, cell.h))
  end

  local sources = require("purrview.sources")
  local buf = vim.api.nvim_get_current_buf()
  local ext = sources.external_for(buf, (config.git or {}).source)
  health.info(
    "hunk source for this buffer: " .. (ext and ext.name or ((config.git or {}).source == false and "off" or "index"))
  )

  local list = require("purrview").info() or {}
  health.info("mode: " .. (require("purrview").is_compact() and "compact scrollbar" or "wide minimap"))
  if #list == 0 then
    health.info("no minimaps open")
  end
  for _, i in ipairs(list) do
    health.info(
      string.format(
        "minimap %d: %s (%s), %s, %d paints, %d transmits",
        i.id,
        i.tier,
        tostring(i.reason),
        i.compact and "compact" or "wide",
        i.paints,
        i.transmits
      )
    )
  end
  local db = require("purrview.integrations.diffbandit")
  if db.loaded() then
    local on = db.replaces_overview(config)
    health.info(
      "diffbandit.nvim loaded: " .. (on and "purrview replaces overview scrollbars" or "diff tabs are skipped")
    )
  end
end

return M
