-- vim.diagnostic entries as { line, severity } (1-based lines).
local M = {}

--- Diagnostics of `buf` at least as severe as `min_severity` (a
--- vim.diagnostic.severity value or name), sorted by line then severity.
function M.get(buf, min_severity)
  local sev = min_severity
  if type(sev) == "string" then
    sev = vim.diagnostic.severity[sev:upper()]
  end
  sev = tonumber(sev) or vim.diagnostic.severity.HINT
  local ok, items = pcall(vim.diagnostic.get, buf, { severity = { min = sev } })
  local out = {}
  if not ok then
    return out
  end
  for _, d in ipairs(items) do
    out[#out + 1] = { line = (d.lnum or 0) + 1, severity = d.severity or 1 }
  end
  table.sort(out, function(a, b)
    if a.line ~= b.line then
      return a.line < b.line
    end
    return a.severity < b.severity
  end)
  return out
end

return M
