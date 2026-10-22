local config = require("vibetree.config")

local M = {}

local ns = vim.api.nvim_create_namespace("vibetree")

local function icon_of(w)
  local icons = config.options.icons
  if w.bare then return icons.bare end
  if w.detached then return icons.detached end
  return icons.branch
end

function M.label_of(w)
  if w.branch then return w.branch end
  if w.detached then return "(detached " .. (w.head or "?") .. ")" end
  if w.bare then return "(bare)" end
  return "?"
end

-- Build the one-line tab bar.
--   open:     set of worktree paths currently shown as panes
--   focused:  path of the focused pane (nil if none)
--   selected: tab index under the header cursor, or nil to not highlight it
-- Returns { line, spans, marks }. Spans/marks use 0-based byte columns;
-- each span is { s, e, index?, path?, action = "open"|"close"|"create" }.
function M.build(worktrees, open, focused, selected)
  local line, spans, marks = "", {}, {}
  local function add(text, hl, span)
    local s = #line
    line = line .. text
    if hl then table.insert(marks, { s = s, e = #line, hl = hl }) end
    if span then
      span.s, span.e = s, #line
      table.insert(spans, span)
    end
  end

  add(" vibetree ", "VibetreeTitle")
  for i, w in ipairs(worktrees) do
    local is_open = open[w.path]
    local hl = "VibetreeTab"
    if w.path == focused then
      hl = "VibetreeTabFocused"
    elseif is_open then
      hl = "VibetreeTabOpen"
    end
    if selected == i then hl = "VibetreeTabSelected" end
    add(" ", nil)
    local dot = is_open and "● " or ""
    add(string.format(" %d %s %s%s ", i, icon_of(w), dot, M.label_of(w)), hl,
      { index = i, path = w.path, action = "open" })
    if is_open then
      add("× ", hl, { index = i, path = w.path, action = "close" })
    end
  end
  add("  ", nil)
  add(" + ", "VibetreeTab", { action = "create" })
  return { line = line, spans = spans, marks = marks }
end

-- Apply built data to the header buffer.
function M.apply(buf, data)
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { data.line })
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(data.marks) do
    vim.api.nvim_buf_set_extmark(buf, ns, 0, m.s, { end_col = m.e, hl_group = m.hl })
  end
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, {
    virt_text = { { "⏎ open  x close  c new  d delete  r refresh  q quit ", "VibetreeHelp" } },
    virt_text_pos = "right_align",
  })
  vim.b[buf].vibetree_spans = data.spans
end

-- Return the span at 0-based byte column `col`, or nil.
function M.span_at(buf, col)
  for _, s in ipairs(vim.b[buf].vibetree_spans or {}) do
    if col >= s.s and col < s.e then return s end
  end
end

-- Return the 0-based column where tab `index` starts, or nil.
function M.tab_col(buf, index)
  for _, s in ipairs(vim.b[buf].vibetree_spans or {}) do
    if s.index == index and s.action == "open" then return s.s + 1 end
  end
end

-- Define default highlight groups (linked to sensible defaults).
function M.setup_highlights()
  local sets = {
    VibetreeTitle = { link = "Title", default = true },
    VibetreeTab = { link = "TabLine", default = true },
    VibetreeTabOpen = { link = "TabLine", default = true },
    VibetreeTabFocused = { link = "TabLineSel", default = true },
    VibetreeTabSelected = { link = "PmenuSel", default = true },
    VibetreeHeader = { link = "TabLineFill", default = true },
    VibetreeHelp = { link = "NonText", default = true },
  }
  -- Pane separators: many themes draw WinSeparator barely darker than the
  -- background, so borrow the float border colour (fg only).
  local border = vim.api.nvim_get_hl(0, { name = "FloatBorder", link = false })
  sets.VibetreeSeparator = border.fg and { fg = border.fg, default = true }
    or { link = "Title", default = true }
  for name, opts in pairs(sets) do
    vim.api.nvim_set_hl(0, name, opts)
  end
end

return M
