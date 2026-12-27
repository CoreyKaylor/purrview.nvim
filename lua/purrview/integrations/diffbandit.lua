-- diffbandit.nvim awareness and overview-scrollbar replacement.
--
-- config.integrations.diffbandit.enabled (default true): 2-way diff panes
-- automatically get a purrview minimap fed by the session's hunks
-- (sources/diffbandit.lua), replacing diffbandit's built-in overview sidecar.
-- false leaves diffbandit tabs alone and lets diffbandit keep its own
-- overview. Other diffbandit tabs (panels, 3-way merge, folder diff) are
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

--- Whether the diffbandit integration is enabled in config.
function M.enabled(cfg)
  return options(cfg).enabled ~= false
end

--- Minimum pane width (cells) for diffbandit diff panes.
function M.min_window_width(cfg)
  return tonumber(options(cfg).min_window_width) or 20
end

--- Predicate queried by diffbandit.nvim's util/overview.lua: true when
--- purrview is active and should replace diffbandit's built-in overview
--- sidecar windows.
function M.replaces_overview(cfg)
  cfg = cfg or require("purrview.config").get()
  if (cfg.editor or {}).enabled == false then
    return false
  end
  return M.enabled(cfg)
end

--- True when `obj` is a live 2-way diffbandit diff session (not merge/folder).
function M.is_diff_session(obj)
  if type(obj) ~= "table" or obj.disposed then
    return false
  end
  if obj.kind ~= nil and obj.kind ~= "diff" then
    return false
  end
  return obj.left_win ~= nil or obj.right_win ~= nil
end

--- Live 2-way diff session owning `tab` (default current tabpage), or nil.
function M.session_for_tab(tab)
  if not M.loaded() then
    return nil
  end
  local st = state()
  if not (st and type(st.sessions) == "table") then
    return nil
  end
  tab = tab or vim.api.nvim_get_current_tabpage()
  local obj = st.sessions[tab]
  return M.is_diff_session(obj) and obj or nil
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

--- Valid diff pane windows for `session`.
function M.panes(session)
  local out = {}
  if not M.is_diff_session(session) then
    return out
  end
  for _, win in ipairs({ session.left_win, session.right_win }) do
    if win and vim.api.nvim_win_is_valid(win) then
      out[#out + 1] = win
    end
  end
  return out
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
  if not M.enabled(cfg) or kind ~= "session" or not M.is_diff_session(obj) then
    return "skip"
  end
  local side = M.side(obj, win)
  if not side then
    return "skip"
  end
  return "session", obj, side
end

--- Open purrview minimaps for both panes of a 2-way diff session.
function M.attach_session(session)
  if not M.replaces_overview() or not M.is_diff_session(session) then
    return
  end
  local editor = require("purrview.editor")
  for _, win in ipairs(M.panes(session)) do
    editor.open(win)
  end
end

--- Refresh purrview minimaps for both panes of a 2-way diff session. Called by
--- diffbandit's Session:render_overviews() and on DiffBanditFileChanged.
function M.refresh_session(session, opts)
  if not M.replaces_overview() or not M.is_diff_session(session) then
    return
  end
  opts = opts or {}
  local editor = require("purrview.editor")
  for _, win in ipairs(M.panes(session)) do
    local mm = editor.get(win)
    if mm then
      if opts.reset_code then
        if mm.source then
          mm.source.lines_buf, mm.source.lines_tick = nil, nil
        end
        mm:reset_code()
      end
      if opts.immediate then
        mm:render()
      else
        mm:request_render()
      end
    elseif opts.open then
      editor.open(win)
    end
  end
end

--- Close any purrview minimaps attached to a diff session or tabpage.
function M.close_session(tab_or_session)
  local editor = require("purrview.editor")
  if type(tab_or_session) == "table" then
    for _, win in ipairs({ tab_or_session.left_win, tab_or_session.right_win }) do
      if win then
        editor.close(win)
      end
    end
    return
  end
  local tab = tab_or_session
  for _, mm in ipairs(editor.list()) do
    if mm.kind == "session" then
      local win = mm:target_win()
      if not win then
        mm:close()
      elseif tab == nil or (pcall(vim.api.nvim_win_get_tabpage, win) and vim.api.nvim_win_get_tabpage(win) == tab) then
        editor.close(win)
      end
    end
  end
end

--- Attach purrview to every live 2-way diff session already open.
function M.attach_all()
  if not (M.replaces_overview() and M.loaded()) then
    return
  end
  local st = state()
  if not (st and type(st.sessions) == "table") then
    return
  end
  for _, session in pairs(st.sessions) do
    if M.is_diff_session(session) then
      M.attach_session(session)
    end
  end
end

return M
