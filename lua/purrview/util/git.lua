-- Minimal git helpers for the builtin index hunk source.
local M = {}

local root_cache = {}

--- Repository root containing directory `dir`, or nil (cached).
function M.find_root(dir)
  local cached = root_cache[dir]
  if cached ~= nil then
    return cached or nil
  end
  local found = vim.fs.find(".git", { path = dir, upward = true, limit = 1 })[1]
  local root = found and vim.fs.dirname(found) or nil
  root_cache[dir] = root or false
  return root
end

--- Forget cached roots (tests, repositories created later).
function M.reset_roots()
  root_cache = {}
end

--- `path` relative to `root` (both absolute), with forward slashes.
function M.relpath(root, path)
  root = vim.fs.normalize(root)
  path = vim.fs.normalize(path)
  if path:sub(1, #root + 1) == root .. "/" then
    return path:sub(#root + 2)
  end
  return path
end

--- Read the staged (index) version of `rel` asynchronously:
--- cb(text) on the main loop, cb(nil) when untracked or not staged.
function M.read_index_async(root, rel, cb)
  local ok = pcall(
    vim.system,
    { "git", "-C", root, "show", "--no-ext-diff", ":" .. rel },
    { text = true },
    function(res)
      vim.schedule(function()
        if res.code == 0 then
          cb(res.stdout or "")
        else
          cb(nil)
        end
      end)
    end
  )
  if not ok then
    vim.schedule(function()
      cb(nil)
    end)
  end
end

return M
