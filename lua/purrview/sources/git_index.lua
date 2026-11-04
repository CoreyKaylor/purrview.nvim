-- Builtin hunk source: the buffer diffed against its git index version.
-- The index is read asynchronously (git show :path) on attach, write,
-- BufEnter and FocusGained; edits re-diff with vim.text.diff after
-- config.git.debounce_ms.
local git = require("purrview.util.git")
local hunks_mod = require("purrview.sources.hunks")
local schedule = require("purrview.util.schedule")

local M = {}

M.name = "index"

--- loader = { hunks(), refresh(), on_text_changed(), set_buffer(buf),
--- detach() }. `get_lines()` returns the buffer's current lines;
--- `notify()` requests a repaint.
function M.new(bufnr, get_lines, notify, opts)
  opts = opts or {}
  local self = { bufnr = bufnr, gen = 0 }

  local function rediff()
    if self.index_lines then
      self.hunks = hunks_mod.line_hunks(self.index_lines, get_lines())
    else
      self.hunks = {}
    end
    notify()
  end

  function self.refresh()
    if not vim.api.nvim_buf_is_valid(self.bufnr) then
      return
    end
    local name = vim.api.nvim_buf_get_name(self.bufnr)
    if name == "" or vim.bo[self.bufnr].buftype ~= "" then
      return
    end
    local root = git.find_root(vim.fs.dirname(name))
    if not root then
      return
    end
    self.gen = self.gen + 1
    local gen = self.gen
    git.read_index_async(root, git.relpath(root, name), function(text)
      if self.gen ~= gen or self.detached then
        return
      end
      if text then
        local lines = vim.split(text, "\n", { plain = true })
        if lines[#lines] == "" then
          lines[#lines] = nil
        end
        -- A CRLF file read with 'fileformat' dos has no "\r" in its buffer
        -- lines: drop them from the index text too, or every line differs.
        if vim.api.nvim_buf_is_valid(self.bufnr) and vim.bo[self.bufnr].fileformat == "dos" then
          for i, l in ipairs(lines) do
            if l:sub(-1) == "\r" then
              lines[i] = l:sub(1, -2)
            end
          end
        end
        self.index_lines = lines
      else
        self.index_lines = nil -- untracked or not in the index
      end
      self.loaded = true
      rediff()
    end)
  end

  function self.get()
    return self.hunks or {}
  end

  function self.on_text_changed()
    schedule.reschedule_once(self, "rediff_scheduled", function()
      if not self.detached then
        rediff()
      end
    end, tonumber(opts.debounce_ms) or 300)
  end

  function self.set_buffer(buf)
    self.bufnr = buf
    -- Invalidate any in-flight read for the previous buffer, even when the
    -- new one is not in a repository (refresh() then returns early).
    self.gen = self.gen + 1
    self.index_lines, self.hunks, self.loaded = nil, nil, false
    self.refresh()
  end

  function self.detach()
    self.detached = true
    self.disposed = true
    self.gen = self.gen + 1
    schedule.cancel_schedule_once(self, "rediff_scheduled")
  end

  return self
end

return M
