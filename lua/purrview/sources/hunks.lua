-- Hunk helpers shared by every hunk source. A hunk is
-- { start, count, kind } in buffer lines; a deletion is a zero-count hunk
-- at the line after which lines were removed (at least 1).
local M = {}

local function text_diff()
  return (vim.text and vim.text.diff) or vim.diff
end

--- Hunks of `new` against `old` (line lists).
function M.line_hunks(old, new)
  local a = #old > 0 and (table.concat(old, "\n") .. "\n") or ""
  local b = #new > 0 and (table.concat(new, "\n") .. "\n") or ""
  local ok, indices = pcall(text_diff(), a, b, { result_type = "indices" })
  local out = {}
  if not ok or type(indices) ~= "table" then
    return out
  end
  for _, h in ipairs(indices) do
    local ca, sb, cb = h[2], h[3], h[4]
    if cb == 0 then
      out[#out + 1] = { start = math.max(1, sb), count = 0, kind = "delete" }
    elseif ca == 0 then
      out[#out + 1] = { start = sb, count = cb, kind = "add" }
    else
      out[#out + 1] = { start = sb, count = cb, kind = "change" }
    end
  end
  return out
end

--- Last buffer line a hunk covers.
function M.last_line(h)
  return h.start + math.max(1, h.count) - 1
end

--- Index (1-based) of the hunk under `cursor`, or 0.
function M.current_index(hunks, cursor)
  if not cursor then
    return 0
  end
  for i, h in ipairs(hunks or {}) do
    if cursor >= h.start and cursor <= M.last_line(h) then
      return i
    end
  end
  return 0
end

--- Per-line marks { line, kind, current } from hunks.
function M.hunk_marks(hunks, current)
  local marks = {}
  for i, h in ipairs(hunks or {}) do
    local is_current = i == current
    for line = h.start, M.last_line(h) do
      marks[#marks + 1] = { line = line, kind = h.kind, current = is_current }
    end
  end
  return marks
end

--- Stable signature of a hunk list (sources returning fresh tables).
function M.signature(hunks)
  local parts = {}
  for _, h in ipairs(hunks or {}) do
    parts[#parts + 1] = h.start .. ":" .. h.count .. h.kind:sub(1, 1)
  end
  return table.concat(parts, ",")
end

return M
