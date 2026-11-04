-- Debounce helpers keyed on a host table field (from diffbandit.nvim util/ui.lua).
local M = {}

--- Debounce a host action behind a boolean flag field: first call schedules,
--- later calls coalesce until the deferred fn clears the flag.
--- delay_ms is clamped to >= 0 (negative config values degrade to immediate).
---
--- Cancellation: call cancel_schedule_once (or bump flag_field_gen) before an
--- immediate path so a still-armed defer_fn is a no-op. Clearing the flag alone
--- is not enough if a later schedule_once re-arms before the old timer fires —
--- each arm captures a generation token.
function M.schedule_once(host, flag_field, fn, delay_ms)
  if not host or host[flag_field] then
    return
  end
  host[flag_field] = true
  local gen_field = flag_field .. "_gen"
  host[gen_field] = (host[gen_field] or 0) + 1
  local gen = host[gen_field]
  local delay = math.max(0, tonumber(delay_ms) or 16)
  vim.defer_fn(function()
    if host[gen_field] ~= gen then
      return
    end
    host[flag_field] = false
    if host.disposed then
      return
    end
    fn()
  end, delay)
end

--- Cancel a pending schedule_once / reschedule_once for flag_field.
--- Supersedes any armed defer_fn for that field.
function M.cancel_schedule_once(host, flag_field)
  if not host then
    return
  end
  host[flag_field] = false
  local gen_field = flag_field .. "_gen"
  host[gen_field] = (host[gen_field] or 0) + 1
end

--- Like schedule_once but always restarts the timer (idle debounce). Each call
--- invalidates any prior arm so the fn only runs after delay_ms of quiet.
function M.reschedule_once(host, flag_field, fn, delay_ms)
  if not host then
    return
  end
  -- Cancel bumps gen (invalidates prior timer) and clears the arm flag so
  -- schedule_once re-arms — one timer body, shared cancellation semantics.
  M.cancel_schedule_once(host, flag_field)
  M.schedule_once(host, flag_field, fn, delay_ms)
end

return M
