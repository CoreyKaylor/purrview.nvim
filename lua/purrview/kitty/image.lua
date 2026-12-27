-- Terminal image lifecycle for Kitty-graphics minimaps.
--
-- Slimmed from diffbandit.nvim's kitty/canvas.lua: purrview needs image ids,
-- transmission (temp file or direct, zlib-compressed), deletion and colour
-- conversion, but none of the connector float machinery. The placeholder
-- cells live in the minimap's own strip buffer (render/kitty.lua).
local color = require("purrview.kitty.color")
local detect = require("purrview.kitty.detect")
local ids = require("purrview.kitty.ids")
local protocol = require("purrview.kitty.protocol")
local zlib = require("purrview.kitty.zlib")

local M = {}

-- Image ids are 24-bit (the placeholder fg colour carries them): a 12-bit
-- prefix claimed per process (kitty/ids.lua), so Neovim instances sharing one
-- terminal never collide, and a 12-bit slot counted per process.
local SLOTS = 0xFFF
local next_slot = 0
local live_states = setmetatable({}, { __mode = "k" })
local live_ids = {}

--- Image id for per-process slot n (1..4095) and prefix (1..4095).
function M.image_id(slot, prefix)
  return (prefix or ids.prefix()) * 0x1000 + slot
end

--- Fresh image state: { id, hl, last_key, files, transmits }.
function M.new_state()
  local id
  local tries = 0
  repeat
    next_slot = (next_slot % SLOTS) + 1
    id = M.image_id(next_slot)
    tries = tries + 1
  -- Skip the probe ids and slots still held by a live image (after the
  -- counter wraps).
  until (id ~= detect.QUERY_ID and id ~= detect.QUERY_ID + 1 and not live_ids[id]) or tries > SLOTS
  live_ids[id] = true
  local st = {
    id = id,
    hl = "PurrviewKittyImage" .. id,
    last_key = nil,
    files = {},
    transmits = 0,
  }
  detect.register_id(id)
  live_states[st] = true
  return st
end

local function hl_rgb(name, field)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  local v = ok and hl and hl[field] or nil
  if type(v) ~= "number" then
    return nil
  end
  return { math.floor(v / 65536) % 256, math.floor(v / 256) % 256, v % 256 }
end

--- Encoder rgb -> rgb for the image colour space of `config`.
function M.encoder(config)
  local space = color.image_colorspace(config)
  if space == "display-p3" then
    return color.srgb_to_display_p3, space
  end
  return function(rgb)
    return rgb
  end, space
end

--- A highlight colour ({r,g,b} or nil) in the image colour space.
function M.image_rgb(config, name, field)
  local rgb = hl_rgb(name, field)
  if not rgb then
    return nil
  end
  return (M.encoder(config))(rgb)
end

--- Transmit RGBA `bytes` (width x height px) as a virtual placement of
--- layout.cols x layout.rows cells for state `st`.
function M.transmit(host, st, bytes, width, height, layout)
  local medium = detect.transmission(host.config)
  local chunks
  if medium == "file" then
    local path = detect.temp_path(tostring(st.id))
    local fh = io.open(path, "wb")
    if fh then
      fh:write(bytes)
      fh:close()
      st.files[#st.files + 1] = path
      if #st.files > 8 then
        -- Terminals delete t=t files after reading them; one this many
        -- frames old has long been consumed, so remove any leftover.
        pcall(os.remove, table.remove(st.files, 1))
      end
      chunks = protocol.transmit({
        id = st.id,
        width = width,
        height = height,
        cols = layout.cols,
        rows = layout.rows,
        medium = "t",
        path = path,
        quiet = 1,
      })
    end
  end
  if not chunks then
    -- Direct transmission crosses the pty as base64: compress (o=z) when
    -- libz is available — minimap images have large transparent areas.
    local kitty_cfg = (host.config or {}).kitty or {}
    local payload, compressed = bytes, false
    if kitty_cfg.compress ~= false then
      local z = zlib.compress(bytes, 1)
      if z and #z < #bytes then
        payload, compressed = z, true
      end
    end
    chunks = protocol.transmit({
      id = st.id,
      width = width,
      height = height,
      cols = layout.cols,
      rows = layout.rows,
      medium = "d",
      data = payload,
      compressed = compressed,
      quiet = 1,
    })
  end
  -- Re-sending an image id with a new cell grid (c/r) does not resize its
  -- existing virtual placement in every terminal: Ghostty keeps the old grid
  -- and stretches the new image over it (resizes, winbars, compact toggles).
  -- Delete the old image and placement first whenever the grid changes.
  local grid = layout.cols .. "x" .. layout.rows
  if st.placed_grid and st.placed_grid ~= grid then
    table.insert(chunks, 1, protocol.delete(st.id))
  end
  st.placed_grid = grid
  st.transmits = st.transmits + 1
  local ok = detect.send(chunks)
  detect.note_transmit()
  return ok
end

--- Delete the terminal image and any temp files still on disk.
function M.destroy_state(st)
  if not st or st.destroyed then
    return
  end
  st.destroyed = true
  st.placed_grid = nil
  detect.send(protocol.delete(st.id))
  detect.unregister_id(st.id)
  live_ids[st.id] = nil
  for _, path in ipairs(st.files or {}) do
    pcall(os.remove, path)
  end
  st.files = {}
  live_states[st] = nil
end

--- States still holding a terminal image (refresh, tests).
function M.live_states()
  local out = {}
  for st in pairs(live_states) do
    out[#out + 1] = st
  end
  return out
end

return M
