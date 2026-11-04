-- Hunks from gitsigns.nvim, when it is attached to the buffer.
local M = {}

M.name = "gitsigns"
M.event = "GitSignsUpdate"

local function mod()
  return package.loaded.gitsigns
end

function M.available(buf)
  return mod() ~= nil and vim.b[buf].gitsigns_status_dict ~= nil
end

local KIND = { add = "add", change = "change", delete = "delete", changedelete = "change", topdelete = "delete" }

--- Normalise gitsigns hunks ({ type, added = { start, count } }).
function M.normalize(raw)
  local out = {}
  for _, h in ipairs(raw or {}) do
    local kind = KIND[h.type] or "change"
    local added = h.added or {}
    if kind == "delete" then
      out[#out + 1] = { start = math.max(1, added.start or 1), count = 0, kind = kind }
    else
      out[#out + 1] = { start = added.start or 1, count = math.max(1, added.count or 1), kind = kind }
    end
  end
  return out
end

function M.hunks(buf)
  local g = mod()
  if not (g and g.get_hunks) then
    return nil
  end
  local ok, raw = pcall(g.get_hunks, buf)
  if not ok or type(raw) ~= "table" then
    return nil
  end
  return M.normalize(raw)
end

--- Buffer an update event refers to (nil: any buffer).
function M.event_buf(ev)
  local data = ev.data or {}
  return data.buffer or data.bufnr
end

return M
