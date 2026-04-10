local config = require("vibetree.config")
local git = require("vibetree.git")

local M = {}

local ns = vim.api.nvim_create_namespace("vibetree")

-- Build the text + line→worktree map for the sidebar buffer.
-- Returns { lines = {...}, entries = { [line] = worktree_entry } }
local function render(worktrees, current_path, show_paths)
  local icons = config.options.icons
  local lines, entries, marks = {}, {}, {}

  table.insert(lines, "  vibetree")
  table.insert(lines, "")

  if #worktrees == 0 then
    table.insert(lines, "  (no worktrees)")
  end

  for _, w in ipairs(worktrees) do
    local is_current = (w.path == current_path)
    local icon
    if w.bare then
      icon = icons.bare
    elseif w.detached then
      icon = icons.detached
    else
      icon = icons.branch
    end
    local label
    if w.branch then
      label = w.branch
    elseif w.detached then
      label = "(detached " .. (w.head or "?") .. ")"
    elseif w.bare then
      label = "(bare)"
    else
      label = "?"
    end
    local prefix = is_current and (icons.current .. " ") or "  "
    local line = string.format(" %s%s %s", prefix, icon, label)
    table.insert(lines, line)
    entries[#lines] = w
    if is_current then
      table.insert(marks, { line = #lines - 1, hl = "VibetreeCurrent" })
    end

    if show_paths then
      -- Path line (relative home, dimmed).
      local path = vim.fn.fnamemodify(w.path, ":~")
      table.insert(lines, "     " .. path)
      table.insert(marks, { line = #lines - 1, hl = "VibetreeDim" })
    end
  end

  table.insert(lines, "")
  table.insert(lines, "  [c]reate  [d]elete  [r]efresh  [i]nfo")
  table.insert(lines, "  [<CR>] switch  [<Tab>] term  [q]uit")
  for i = #lines - 1, #lines do
    table.insert(marks, { line = i - 1, hl = "VibetreeHelp" })
  end
  table.insert(marks, { line = 0, hl = "VibetreeTitle" })

  return { lines = lines, entries = entries, marks = marks }
end

-- Apply rendered data to the buffer.
function M.apply(buf, data)
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, data.lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(data.marks) do
    vim.api.nvim_buf_set_extmark(buf, ns, m.line, 0, {
      end_row = m.line + 1,
      hl_group = m.hl,
      hl_eol = true,
    })
  end
  -- Stash entries on the buffer for lookups.
  vim.b[buf].vibetree_entries = data.entries
end

function M.build(worktrees, current_path, show_paths)
  return render(worktrees, current_path, show_paths)
end

-- Return the worktree entry on the cursor line, or nil.
function M.entry_under_cursor(buf)
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local entries = vim.b[buf].vibetree_entries or {}
  -- Entries are indexed by line number. If cursor is on a path line, look up the line above.
  return entries[line] or entries[line - 1]
end

-- Sorted list of lines that contain a worktree entry.
local function sorted_entry_lines(buf)
  local entries = vim.b[buf].vibetree_entries or {}
  local lines = {}
  for line, _ in pairs(entries) do
    table.insert(lines, line)
  end
  table.sort(lines)
  return lines
end

-- Move cursor to the first selectable worktree line.
function M.goto_first_entry(buf, win)
  local lines = sorted_entry_lines(buf)
  if #lines > 0 then
    vim.api.nvim_win_set_cursor(win, { lines[1], 0 })
  end
end

-- Move cursor to the next entry (wraps).
function M.goto_next_entry(buf, win)
  local lines = sorted_entry_lines(buf)
  if #lines == 0 then return end
  local cur = vim.api.nvim_win_get_cursor(win)[1]
  for _, l in ipairs(lines) do
    if l > cur then
      vim.api.nvim_win_set_cursor(win, { l, 0 })
      return
    end
  end
  -- wrap to first
  vim.api.nvim_win_set_cursor(win, { lines[1], 0 })
end

-- Move cursor to the previous entry (wraps).
function M.goto_prev_entry(buf, win)
  local lines = sorted_entry_lines(buf)
  if #lines == 0 then return end
  local cur = vim.api.nvim_win_get_cursor(win)[1]
  for i = #lines, 1, -1 do
    if lines[i] < cur then
      vim.api.nvim_win_set_cursor(win, { lines[i], 0 })
      return
    end
  end
  -- wrap to last
  vim.api.nvim_win_set_cursor(win, { lines[#lines], 0 })
end

-- Define default highlight groups (linked to sensible defaults).
function M.setup_highlights()
  local sets = {
    VibetreeTitle = { link = "Title", default = true },
    VibetreeCurrent = { link = "Statement", default = true },
    VibetreeDim = { link = "Comment", default = true },
    VibetreeHelp = { link = "NonText", default = true },
  }
  for name, opts in pairs(sets) do
    vim.api.nvim_set_hl(0, name, opts)
  end
end

return M
