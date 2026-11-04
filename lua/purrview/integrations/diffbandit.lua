-- diffbandit.nvim awareness.
--
-- config.integrations.diffbandit.enabled (default true): diff panes get a
-- purrview minimap fed by the session's hunks (sources/diffbandit.lua);
-- false leaves diffbandit tabs alone. Other diffbandit tabs (panels) are
-- always skipped. Hosts that manage their own layout can instead call
-- require("purrview").attach{ ... } with placement.managed().
local M = {}

local function state()
  local ok, st = pcall(require, "diffbandit.state")
  if ok and type(st) == "table" then
    return st
  end
  return nil
end

local function options(cfg)
  return ((cfg or require("purrview.config").get()).integrations or {}).diffbandit or {}
end

--- Whether diffbandit is loaded.
function M.loaded()
  return package.loaded["diffbandit.state"] ~= nil
end

--- The diffbandit session or panel owning `win`'s tab, if any:
--- returns kind ("session" | "panel"), object.
function M.owner(win)
  if not M.loaded() then
    return nil
  end
  local st = state()
  if not st then
    return nil
  end
  local ok, tab = pcall(vim.api.nvim_win_get_tabpage, win)
  if not ok then
    return nil
  end
  if type(st.sessions) == "table" and st.sessions[tab] then
    return "session", st.sessions[tab]
  end
  if type(st.panels) == "table" and st.panels[tab] then
    return "panel", st.panels[tab]
  end
  return nil
end

--- Side of a session pane window, or nil.
function M.side(session, win)
  if session.left_win == win then
    return "left"
  elseif session.right_win == win then
    return "right"
  end
  return nil
end

--- How the editor manager should treat `win`:
---   "normal"  not diffbandit's
---   "skip"    in a diffbandit tab, leave it alone
---   "session", session, side   a diff pane to map from session hunks
function M.classify(win, cfg)
  local kind, obj = M.owner(win)
  if not kind then
    return "normal"
  end
  if options(cfg).enabled == false or kind ~= "session" then
    return "skip"
  end
  local side = M.side(obj, win)
  if not side then
    return "skip"
  end
  return "session", obj, side
end

return M
