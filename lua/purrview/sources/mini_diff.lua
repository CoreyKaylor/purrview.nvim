-- Hunks from mini.diff, when it is enabled for the buffer.
local M = {}

M.name = "mini_diff"
M.event = "MiniDiffUpdated"

local function mod()
  -- mini.diff publishes itself as the global MiniDiff after setup().
  -- selene: allow(global_usage)
  return rawget(_G, "MiniDiff") or package.loaded["mini.diff"]
end

local function data(buf)
  local m = mod()
  if not (m and m.get_buf_data) then
    return nil
  end
  local ok, d = pcall(m.get_buf_data, buf)
  return ok and type(d) == "table" and d or nil
end

function M.available(buf)
  return data(buf) ~= nil
end

--- Normalise mini.diff hunks ({ type, buf_start, buf_count }).
function M.normalize(raw)
  local out = {}
  for _, h in ipairs(raw or {}) do
    local kind = h.type == "add" and "add" or h.type == "delete" and "delete" or "change"
    if kind == "delete" then
      out[#out + 1] = { start = math.max(1, h.buf_start or 1), count = 0, kind = kind }
    else
      out[#out + 1] = { start = h.buf_start or 1, count = math.max(1, h.buf_count or 1), kind = kind }
    end
  end
  table.sort(out, function(a, b)
    return a.start < b.start
  end)
  return out
end

function M.hunks(buf)
  local d = data(buf)
  if not d then
    return nil
  end
  return M.normalize(d.hunks)
end

function M.event_buf(ev)
  local d = ev.data or {}
  return d.buf_id or d.buf or ev.buf
end

return M
