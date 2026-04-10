local M = {}

-- Run a git command (list of args) and return { ok, stdout_lines, stderr }.
local function git(args, cwd)
  local cmd = { "git" }
  vim.list_extend(cmd, args)
  local result = vim.fn.systemlist(cmd)
  local ok = vim.v.shell_error == 0
  return ok, result
end

function M.is_git_repo(cwd)
  local _, out = git({ "rev-parse", "--is-inside-work-tree" }, cwd)
  return out[1] == "true"
end

function M.toplevel(cwd)
  local ok, out = git({ "rev-parse", "--show-toplevel" }, cwd)
  if not ok then return nil end
  return out[1]
end

-- Parse `git worktree list --porcelain` into a list of entries:
-- { path, branch?, head?, detached?, bare? }
function M.list()
  local ok, lines = git({ "worktree", "list", "--porcelain" })
  if not ok then return {} end
  local result, current = {}, nil
  local function push()
    if current and current.path then table.insert(result, current) end
  end
  for _, line in ipairs(lines) do
    if line:match("^worktree ") then
      push()
      current = { path = line:sub(10) }
    elseif current then
      if line:match("^branch ") then
        current.branch = line:sub(8):gsub("^refs/heads/", "")
      elseif line:match("^HEAD ") then
        current.head = line:sub(6, 13)
      elseif line == "detached" then
        current.detached = true
      elseif line == "bare" then
        current.bare = true
      end
    end
  end
  push()
  return result
end

-- Create a new worktree: branch off of base_ref.
-- Returns ok, message.
function M.create(path, branch, base_ref)
  base_ref = (base_ref and base_ref ~= "") and base_ref or "HEAD"
  local out = vim.fn.system({ "git", "worktree", "add", "-b", branch, path, base_ref })
  if vim.v.shell_error ~= 0 then
    return false, out
  end
  return true, out
end

function M.remove(path, force)
  local args = { "worktree", "remove", path }
  if force then table.insert(args, "--force") end
  local out = vim.fn.system(vim.list_extend({ "git" }, args))
  if vim.v.shell_error ~= 0 then
    return false, out
  end
  return true, out
end

-- Delete a local branch. Uses -D (force) so it works regardless of merge state.
function M.delete_branch(branch)
  local out = vim.fn.system({ "git", "branch", "-D", branch })
  return vim.v.shell_error == 0, out
end

-- Fetch a remote. Returns ok, message.
function M.fetch(remote)
  remote = remote or "origin"
  local out = vim.fn.system({ "git", "fetch", "--quiet", remote })
  return vim.v.shell_error == 0, out
end

-- Resolve the remote's default branch (e.g. "origin/main"). Returns nil on failure.
function M.default_base_ref()
  local ok, out = git({ "symbolic-ref", "--quiet", "refs/remotes/origin/HEAD" })
  if ok and out[1] and out[1] ~= "" then
    return out[1]:gsub("^refs/remotes/", "")
  end
  for _, ref in ipairs({ "origin/main", "origin/master" }) do
    local ok2 = git({ "rev-parse", "--verify", "--quiet", ref })
    if ok2 then return ref end
  end
  return nil
end

-- Returns the worktree entry whose path contains `cwd`, or nil.
function M.find_containing(worktrees, cwd)
  cwd = vim.fn.fnamemodify(cwd, ":p"):gsub("/$", "")
  local best, best_len = nil, -1
  for _, w in ipairs(worktrees) do
    local wpath = vim.fn.fnamemodify(w.path, ":p"):gsub("/$", "")
    if cwd == wpath or vim.startswith(cwd, wpath .. "/") then
      if #wpath > best_len then
        best, best_len = w, #wpath
      end
    end
  end
  return best
end

return M
