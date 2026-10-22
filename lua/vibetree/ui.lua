local config = require("vibetree.config")
local git = require("vibetree.git")
local header = require("vibetree.header")

local M = {}

-- Module state persists across open/close within a single nvim session,
-- which is how per-worktree terminals stay alive between vibetree sessions.
local state = {
  header_buf = nil, -- scratch buf holding the one-line worktree tab bar
  header_win = nil, -- window displaying header_buf, pinned at the top
  panes = {}, -- ordered worktree paths shown as tiles below the header
  terminals = {}, -- [worktree_path] = { buf = <bufnr>, job = <jobid> }
  current = nil, -- worktree path of the focused pane
  selected = 1, -- tab index under the header cursor
  worktrees = {},
  tiling = false, -- true while vibetree itself opens/closes windows
}

M._state = state -- exposed for debugging

local function is_valid_buf(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function is_valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

function M.is_open()
  return is_valid_win(state.header_win)
end

local function index_of(list, value)
  for i, v in ipairs(list) do
    if v == value then return i end
  end
end

-- Windows of the vibetree tabpage that hold panes: { [path] = win }.
local function pane_wins()
  local res = {}
  if not M.is_open() then return res end
  local tab = vim.api.nvim_win_get_tabpage(state.header_win)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    local p = vim.w[win].vibetree_pane
    if p then res[p] = win end
  end
  return res
end

-- Install terminal keymaps on a given buffer. Idempotent.
function M._install_term_keymaps(buf)
  if not is_valid_buf(buf) then return end
  local to_normal = function()
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes([[<C-\><C-n>]], true, false, true), "n", false)
  end
  local opts = function(desc) return { buffer = buf, nowait = true, silent = true, desc = desc } end

  -- Leave terminal-mode: multiple reliable single-key bindings.
  vim.keymap.set("t", "<C-q>", to_normal, opts("vibetree: normal mode"))
  vim.keymap.set("t", "<Esc><Esc>", to_normal, opts("vibetree: normal mode"))

  -- A plain click in a terminal drops nvim into normal mode, so the next
  -- keystroke (e.g. the first letter of an IME/Telex word) gets eaten as a
  -- normal-mode command. Go straight back to terminal mode on release.
  -- Drag-selecting ends in visual mode, which this "n" mapping leaves alone.
  vim.keymap.set("n", "<LeftRelease>", function() vim.cmd("startinsert") end,
    opts("vibetree: click returns to terminal mode"))

  -- Focus the header from terminal (both t and n modes).
  local fkey = config.options.term_focus_header
  if fkey then
    vim.keymap.set("t", fkey, function()
      vim.cmd("stopinsert")
      M.focus_header()
    end, opts("vibetree: focus header"))
    vim.keymap.set("n", fkey, function() M.focus_header() end, opts("vibetree: focus header"))
  end

  -- <C-Tab> swaps this pane to the next worktree; <C-N> opens/focuses one.
  vim.keymap.set({ "t", "n" }, "<C-Tab>", function() M.cycle_next() end, opts("vibetree: cycle next worktree"))
  vim.keymap.set({ "t", "n" }, "<C-S-Tab>", function() M.cycle_prev() end, opts("vibetree: cycle prev worktree"))
  local pk = config.options.pane_keys
  if pk.prev then
    vim.keymap.set({ "t", "n" }, pk.prev, function() M.focus_pane_step(-1) end, opts("vibetree: focus prev pane"))
  end
  if pk.next then
    vim.keymap.set({ "t", "n" }, pk.next, function() M.focus_pane_step(1) end, opts("vibetree: focus next pane"))
  end
  for i = 1, 9 do
    vim.keymap.set({ "t", "n" }, "<C-" .. i .. ">", function() M.goto_index(i) end,
      opts("vibetree: go to worktree " .. i))
  end
end

-- Show the terminal for `path` in `win`, spawning it on first use.
-- Buffer persists (hidden) when no window shows it.
local function show_terminal(path, win)
  local entry = state.terminals[path]
  if entry and is_valid_buf(entry.buf) then
    vim.api.nvim_win_set_buf(win, entry.buf)
    return
  end
  -- Unlisted so bufferline.nvim and `:ls` don't show it.
  local buf = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_win_set_buf(win, buf)
  local shell = config.options.shell or vim.o.shell
  local job
  vim.api.nvim_win_call(win, function()
    job = vim.fn.termopen(shell, { cwd = path })
  end)
  -- termopen may re-set some buffer options; re-assert unlisted.
  vim.api.nvim_set_option_value("buflisted", false, { buf = buf })
  vim.api.nvim_buf_set_name(buf, "vibetree://term/" .. path)
  -- Mark buffer as vibetree terminal for the TermOpen autocmd to match.
  vim.b[buf].vibetree_term = true
  state.terminals[path] = { buf = buf, job = job }
  M._install_term_keymaps(buf)

  -- When the terminal job ends, forget it so the next show respawns.
  vim.api.nvim_create_autocmd("TermClose", {
    buffer = buf,
    once = true,
    callback = function()
      if state.terminals[path] and state.terminals[path].buf == buf then
        state.terminals[path] = nil
      end
    end,
  })
end

local function worktree_for(path)
  for _, w in ipairs(state.worktrees) do
    if w.path == path then return w end
  end
end

-- Heavy separator lines for vibetree windows (window-local, so the rest of
-- the editor keeps its own fillchars).
local SEPARATOR_FILLCHARS = "vert:┃,horiz:━,horizup:┻,horizdown:┳,vertleft:┫,vertright:┣,verthoriz:╋,eob: "

-- Window options for a pane. With several panes, a winbar names each one.
local function style_pane_win(win, path, labelled)
  vim.api.nvim_set_option_value("fillchars", SEPARATOR_FILLCHARS, { win = win })
  vim.api.nvim_set_option_value("winhighlight", "WinSeparator:VibetreeSeparator", { win = win })
  vim.api.nvim_set_option_value("number", false, { win = win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = win })
  vim.api.nvim_set_option_value("foldcolumn", "0", { win = win })
  vim.api.nvim_set_option_value("winfixheight", false, { win = win })
  local bar = ""
  local w = path and worktree_for(path)
  if labelled and w then
    bar = " " .. (index_of(state.worktrees, w) or "") .. "  " .. header.label_of(w):gsub("%%", "%%%%")
  end
  pcall(vim.api.nvim_set_option_value, "winbar", bar, { win = win })
end

local function empty_buf()
  if not is_valid_buf(state.empty_buf) then
    state.empty_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_option_value("bufhidden", "hide", { buf = state.empty_buf })
    vim.api.nvim_buf_set_lines(state.empty_buf, 0, -1, false, {
      "",
      "  No worktree open.",
      "",
      "  Pick a tab above (h / l, then <CR>), click it, or press <C-1>..<C-9>.",
    })
    vim.api.nvim_set_option_value("modifiable", false, { buf = state.empty_buf })
  end
  return state.empty_buf
end

-- Re-render the header with current state.
local function rerender()
  if not is_valid_buf(state.header_buf) then return end
  local open = {}
  for _, p in ipairs(state.panes) do open[p] = true end
  local focused = M.is_open() and vim.api.nvim_get_current_win() == state.header_win
  header.apply(state.header_buf,
    header.build(state.worktrees, open, state.current, focused and state.selected or nil))
  if M.is_open() then
    local col = header.tab_col(state.header_buf, state.selected)
    if col then pcall(vim.api.nvim_win_set_cursor, state.header_win, { 1, col }) end
  end
end

-- Rebuild the pane grid below the header from state.panes.
-- Grid: cols = ceil(sqrt(n)), rows = ceil(n / cols); the last row takes the
-- remainder, so 2 = side by side, 3 = two over one wide, 4 = 2x2, 5-6 = 3+2/3+3.
-- Terminal buffers are bufhidden=hide, so closing their windows is harmless.
local function tile()
  if not M.is_open() then return end
  state.tiling = true
  local tab = vim.api.nvim_win_get_tabpage(state.header_win)

  -- Keep one non-floating window as the anchor; close the rest.
  local anchor
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if win ~= state.header_win and vim.api.nvim_win_get_config(win).relative == "" then
      if anchor then
        pcall(vim.api.nvim_win_close, win, true)
      else
        anchor = win
      end
    end
  end
  if not anchor then
    anchor = vim.api.nvim_open_win(empty_buf(), false, { split = "below", win = state.header_win })
  end

  local n = #state.panes
  local wins = { anchor }
  if n > 0 then
    local cols = math.ceil(math.sqrt(n))
    local rows = math.ceil(n / cols)
    -- Split rows first so each row spans the full width, then columns.
    local row_first = { anchor }
    for r = 2, rows do
      row_first[r] = vim.api.nvim_open_win(empty_buf(), false, { split = "below", win = row_first[r - 1] })
    end
    wins = {}
    for r = 1, rows do
      local count = r < rows and cols or n - cols * (rows - 1)
      local w = row_first[r]
      table.insert(wins, w)
      for _ = 2, count do
        w = vim.api.nvim_open_win(empty_buf(), false, { split = "right", win = w })
        table.insert(wins, w)
      end
    end
  end

  for i, win in ipairs(wins) do
    local path = state.panes[i]
    vim.w[win].vibetree_pane = path
    if path then
      show_terminal(path, win)
    else
      vim.api.nvim_win_set_buf(win, empty_buf())
    end
    style_pane_win(win, path, n > 1)
  end

  vim.api.nvim_win_set_height(state.header_win, 1)
  vim.api.nvim_win_call(anchor, function() vim.cmd("wincmd =") end)
  state.tiling = false
end

-- Public: move focus to the pane showing `path` (terminal-mode).
function M.focus_pane(path)
  local win = pane_wins()[path]
  if not win then return end
  vim.api.nvim_set_current_win(win)
  state.current = path
  rerender()
  pcall(vim.cmd, "startinsert")
end

-- Public: show `path` as a pane (adding a tile if needed) and focus it.
function M.open_pane(path)
  if not path or not M.is_open() then return end
  if not index_of(state.panes, path) then
    table.insert(state.panes, path)
    tile()
  end
  M.focus_pane(path)
end

-- Public: close the pane showing `path` and re-tile. The terminal keeps running.
function M.close_pane(path)
  local i = index_of(state.panes, path)
  if not i then return end
  table.remove(state.panes, i)
  local prev_win = vim.api.nvim_get_current_win()
  tile()
  if state.current == path then
    state.current = state.panes[math.min(i, #state.panes)]
  end
  rerender()
  if #state.panes == 0 then
    M.focus_header()
  elseif not is_valid_win(prev_win) and state.current then
    M.focus_pane(state.current)
  end
end

-- Public: focus the open pane `step` tabs away from the focused one, in
-- header tab order (wraps). From the header, starts at the selected tab.
function M.focus_pane_step(step)
  local open = {}
  for i, w in ipairs(state.worktrees) do
    if index_of(state.panes, w.path) then table.insert(open, { i = i, path = w.path }) end
  end
  if #open == 0 then return end
  local from = vim.w.vibetree_pane
  local pos
  for k, o in ipairs(open) do
    if o.path == from then pos = k end
  end
  local target
  if pos then
    target = open[(pos - 1 + step) % #open + 1]
  else
    -- From the header: nearest open tab at or past the selection, wrapping.
    target = step > 0 and open[1] or open[#open]
    for k = 1, #open do
      local o = step > 0 and open[k] or open[#open + 1 - k]
      if (step > 0 and o.i >= state.selected) or (step < 0 and o.i <= state.selected) then
        target = o
        break
      end
    end
  end
  M.focus_pane(target.path)
end

-- Public: focus the header, selecting the focused pane's tab.
function M.focus_header()
  if not M.is_open() then return end
  local w = state.current and worktree_for(state.current)
  if w then state.selected = index_of(state.worktrees, w) end
  vim.api.nvim_set_current_win(state.header_win)
  rerender()
end

-- Swap the focused pane to the worktree `step` away in the list, skipping
-- worktrees already shown in another pane. From the header, moves the selection.
local function cycle(step)
  local n = #state.worktrees
  if n == 0 then return end
  local win = vim.api.nvim_get_current_win()
  local cur = vim.w[win].vibetree_pane
  if not cur or not index_of(state.panes, cur) then
    state.selected = (state.selected - 1 + step) % n + 1
    rerender()
    return
  end
  local start = 1
  for i, w in ipairs(state.worktrees) do
    if w.path == cur then start = i end
  end
  for k = 1, n - 1 do
    local path = state.worktrees[(start - 1 + k * step) % n + 1].path
    if not index_of(state.panes, path) then
      state.panes[index_of(state.panes, cur)] = path
      vim.w[win].vibetree_pane = path
      show_terminal(path, win)
      style_pane_win(win, path, #state.panes > 1)
      state.current = path
      rerender()
      pcall(vim.cmd, "startinsert")
      return
    end
  end
end

function M.cycle_next() cycle(1) end
function M.cycle_prev() cycle(-1) end

-- Jump to the N-th worktree (1-indexed): open it as a pane or focus it.
function M.goto_index(n)
  local w = state.worktrees[n]
  if w then M.open_pane(w.path) end
end

-- Public: refresh worktree list from git. Panes of vanished worktrees close.
function M.refresh()
  state.worktrees = git.list()
  local exists = {}
  for _, w in ipairs(state.worktrees) do exists[w.path] = true end
  local kept = {}
  for _, p in ipairs(state.panes) do
    if exists[p] then table.insert(kept, p) end
  end
  if #kept ~= #state.panes then
    state.panes = kept
    tile()
  end
  if not exists[state.current] then state.current = state.panes[1] end
  state.selected = math.max(1, math.min(state.selected, #state.worktrees))
  rerender()
end

-- Buffer-local keymap helper.
local function bmap(buf, lhs, fn, desc)
  vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
end

local function install_keymaps(buf)
  local keys = config.options.keys
  local function selected()
    return state.worktrees[state.selected]
  end
  local function move(step)
    local n = #state.worktrees
    if n == 0 then return end
    state.selected = (state.selected - 1 + step) % n + 1
    rerender()
  end

  local open_keys = type(keys.open) == "table" and keys.open or { keys.open }
  for _, k in ipairs(open_keys) do
    if k then
      bmap(buf, k, function()
        local w = selected()
        if w then M.open_pane(w.path) end
      end, "vibetree: open / focus worktree pane")
    end
  end
  if keys.close_pane then
    bmap(buf, keys.close_pane, function()
      local w = selected()
      if w then M.close_pane(w.path) end
    end, "vibetree: close worktree pane")
  end
  if keys.create then
    bmap(buf, keys.create, function() M.create_worktree() end, "vibetree: create")
  end
  if keys.delete then
    bmap(buf, keys.delete, function()
      local w = selected()
      if w then M.delete_worktree(w) end
    end, "vibetree: delete")
  end
  if keys.refresh then
    bmap(buf, keys.refresh, function() M.refresh() end, "vibetree: refresh")
  end
  if keys.focus_term then
    bmap(buf, keys.focus_term, function()
      if state.current then M.focus_pane(state.current) end
    end, "vibetree: focus pane")
  end
  if keys.quit then
    bmap(buf, keys.quit, function() M.close() end, "vibetree: quit")
  end

  for _, k in ipairs({ "l", "<Right>", "w" }) do
    bmap(buf, k, function() move(1) end, "vibetree: next tab")
  end
  for _, k in ipairs({ "h", "<Left>", "b" }) do
    bmap(buf, k, function() move(-1) end, "vibetree: previous tab")
  end

  -- Mouse: the default <LeftMouse> focuses the header, then <LeftRelease>
  -- acts on whatever was clicked. Middle-click closes a tab's pane.
  local function clicked()
    local pos = vim.fn.getmousepos()
    if pos.winid ~= state.header_win or pos.column == 0 then return end
    return header.span_at(buf, pos.column - 1)
  end
  bmap(buf, "<LeftRelease>", function()
    local s = clicked()
    if not s then return end
    if s.action == "create" then
      M.create_worktree()
      return
    end
    state.selected = s.index
    if s.action == "close" then
      M.close_pane(s.path)
    else
      M.open_pane(s.path)
    end
  end, "vibetree: click tab")
  bmap(buf, "<MiddleMouse>", function()
    local s = clicked()
    if s and s.path then M.close_pane(s.path) end
  end, "vibetree: close pane (mouse)")

  -- Cycle + direct worktree switching (also available in the terminal).
  bmap(buf, "<C-Tab>", function() M.cycle_next() end, "vibetree: next tab")
  bmap(buf, "<C-S-Tab>", function() M.cycle_prev() end, "vibetree: previous tab")
  local pk = config.options.pane_keys
  if pk.prev then bmap(buf, pk.prev, function() M.focus_pane_step(-1) end, "vibetree: focus prev pane") end
  if pk.next then bmap(buf, pk.next, function() M.focus_pane_step(1) end, "vibetree: focus next pane") end
  for i = 1, 9 do
    bmap(buf, "<C-" .. i .. ">", function() M.goto_index(i) end, "vibetree: go to worktree " .. i)
  end
end

-- Create the header buffer if it doesn't exist.
local function ensure_header_buf()
  if is_valid_buf(state.header_buf) then return state.header_buf end
  -- A header buffer left over from a module reload would block the name.
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(b) == "vibetree://header" then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "vibetree://header")
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "vibetree", { buf = buf })
  install_keymaps(buf)
  state.header_buf = buf
  return buf
end

-- Apply header-specific window options.
local function style_header_win(win)
  local o = function(name, value) vim.api.nvim_set_option_value(name, value, { win = win }) end
  o("number", false)
  o("relativenumber", false)
  o("signcolumn", "no")
  o("foldcolumn", "0")
  o("winfixheight", true)
  o("cursorline", false)
  o("list", false)
  o("wrap", false)
  o("sidescrolloff", 20)
  o("winhighlight", "Normal:VibetreeHeader,NormalNC:VibetreeHeader,WinSeparator:VibetreeSeparator")
  o("fillchars", SEPARATOR_FILLCHARS)
  -- Suppress winbar (LazyVim uses it for breadcrumbs).
  pcall(vim.api.nvim_set_option_value, "winbar", "", { win = win })
end

-- Track focus and windows the user closes (`:q` on a pane re-tiles).
local function setup_autocmds()
  local group = vim.api.nvim_create_augroup("VibetreeLayout", { clear = true })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      if state.tiling or not M.is_open() then return end
      local p = vim.w.vibetree_pane
      if p then
        state.current = p
        -- Entering a pane by any route (<C-w>l, mouse) lands in terminal mode.
        if vim.bo.buftype == "terminal" then vim.cmd("startinsert") end
      end
      rerender()
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(args)
      if state.tiling then return end
      local win = tonumber(args.match)
      if win == state.header_win then
        state.header_win = nil
        return
      end
      local p = is_valid_win(win) and vim.w[win].vibetree_pane
      if p and index_of(state.panes, p) then
        vim.schedule(function() M.close_pane(p) end)
      end
    end,
  })
  -- A colorscheme switch clears our default highlight links; re-apply them.
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function() header.setup_highlights() end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      if not M.is_open() then return end
      vim.api.nvim_win_set_height(state.header_win, 1)
      vim.cmd("wincmd =")
    end,
  })
end

-- Public: open the vibetree layout.
function M.open()
  if not git.is_git_repo() then
    vim.notify("vibetree: not inside a git repository", vim.log.levels.WARN)
    return
  end
  if M.is_open() then
    M.focus_header()
    return
  end

  header.setup_highlights()
  setup_autocmds()
  state.worktrees = git.list()
  local exists = {}
  for _, w in ipairs(state.worktrees) do exists[w.path] = true end
  local kept = {}
  for _, p in ipairs(state.panes) do
    if exists[p] then table.insert(kept, p) end
  end
  state.panes = kept
  -- Start with the worktree nvim was opened in, unless that's the main
  -- worktree (always listed first by git): then start with no panes.
  if #state.panes == 0 then
    local start = git.find_containing(state.worktrees, vim.fn.getcwd())
    if start and start ~= state.worktrees[1] then state.panes = { start.path } end
  end
  if not index_of(state.panes, state.current) then state.current = state.panes[1] end

  -- Take over the whole screen: close other windows.
  state.tiling = true
  pcall(vim.cmd, "silent! only")
  state.tiling = false

  -- Global statusline (single bar at the very bottom, not per-window).
  state._prev_laststatus = state._prev_laststatus or vim.o.laststatus
  vim.o.laststatus = 3

  state.header_win = vim.api.nvim_open_win(ensure_header_buf(), false,
    { split = "above", win = -1, height = 1 })
  style_header_win(state.header_win)
  tile()

  -- Focus immediately and again on next tick to beat any TermOpen startinsert.
  local function focus()
    pcall(vim.cmd, "stopinsert")
    M.focus_header()
  end
  focus()
  vim.schedule(focus)
end

-- Public: close vibetree. Terminal buffers are kept alive for next open.
function M.close()
  if not M.is_open() then return end
  state.tiling = true
  local tab = vim.api.nvim_win_get_tabpage(state.header_win)
  local keep
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if win ~= state.header_win and vim.api.nvim_win_get_config(win).relative == "" then
      if keep then
        pcall(vim.api.nvim_win_close, win, true)
      else
        keep = win
      end
    end
  end
  -- Leave a blank window behind instead of a full-screen terminal.
  if keep then
    vim.api.nvim_win_set_buf(keep, vim.api.nvim_create_buf(false, true))
    vim.w[keep].vibetree_pane = nil
    pcall(vim.api.nvim_set_option_value, "winbar", "", { win = keep })
    vim.api.nvim_set_option_value("winhighlight", "", { win = keep })
    vim.api.nvim_set_option_value("fillchars", "", { win = keep })
    vim.api.nvim_set_current_win(keep)
  end
  pcall(vim.api.nvim_win_close, state.header_win, true)
  state.header_win = nil
  state.tiling = false
  -- Restore previous laststatus.
  if state._prev_laststatus then
    vim.o.laststatus = state._prev_laststatus
    state._prev_laststatus = nil
  end
end

-- Public: toggle.
function M.toggle()
  if M.is_open() then M.close() else M.open() end
end

-- Figure out where to put a new worktree.
-- Scheme: <parent-of-main>/<main-dir-name>-<branch>
-- e.g. main worktree at /work/xyz, new branch feat/abc -> /work/xyz-feat/abc
local function default_worktree_path(branch)
  local worktrees = git.list()
  local main
  for _, w in ipairs(worktrees) do
    if not w.bare then main = w; break end
  end
  if not main then
    return vim.fs.normalize(vim.fn.getcwd() .. "-" .. branch)
  end
  local main_path = vim.fn.fnamemodify(main.path, ":p"):gsub("/$", "")
  return vim.fs.normalize(main_path .. "-" .. branch)
end

-- Public: create worktree flow.
-- Single prompt (branch name), fetches origin, bases the new branch on the
-- remote's default branch (origin/main or origin/master), puts the worktree
-- next to the main worktree, and switches to it.
function M.create_worktree()
  vim.ui.input({ prompt = "New branch (from latest origin/main): " }, function(branch)
    if not branch or branch == "" then return end

    vim.notify("vibetree: fetching origin…", vim.log.levels.INFO)
    local fetched, fetch_msg = git.fetch("origin")
    if not fetched then
      vim.notify("vibetree: fetch failed, aborting create\n" .. fetch_msg, vim.log.levels.ERROR)
      return
    end

    local base = git.default_base_ref()
    if not base then
      vim.notify("vibetree: could not resolve origin default branch", vim.log.levels.ERROR)
      return
    end

    local path = default_worktree_path(branch)
    local ok, msg = git.create(path, branch, base)
    if not ok then
      vim.notify("vibetree: create failed\n" .. msg, vim.log.levels.ERROR)
      return
    end
    vim.notify("vibetree: created '" .. branch .. "' from " .. base, vim.log.levels.INFO)
    M.refresh()
    M.open_pane((vim.fn.fnamemodify(path, ":p"):gsub("/$", "")))
  end)
end

-- Show a small floating confirm popup with explicit y/n/f keys.
-- callback is called with "yes" | "no" | "force".
local function confirm_popup(prompt, callback)
  local lines = {
    "",
    "  " .. prompt,
    "",
    "  [y] Yes     [n] No     [f] Force",
    "",
  }
  local width = 0
  for _, l in ipairs(lines) do
    if vim.fn.strdisplaywidth(l) > width then
      width = vim.fn.strdisplaywidth(l)
    end
  end
  width = width + 2

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - #lines) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = #lines,
    style = "minimal",
    border = "rounded",
    title = " Confirm ",
    title_pos = "center",
    noautocmd = true,
  })
  vim.api.nvim_set_option_value("cursorline", false, { win = win })

  local answered = false
  local function finish(result)
    if answered then return end
    answered = true
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
    callback(result)
  end

  local km = function(lhs, result)
    vim.keymap.set("n", lhs, function() finish(result) end,
      { buffer = buf, nowait = true, silent = true })
  end
  km("y", "yes")
  km("Y", "yes")
  km("<CR>", "yes")
  km("n", "no")
  km("N", "no")
  km("q", "no")
  km("<Esc>", "no")
  km("f", "force")
  km("F", "force")

  -- Close popup if focus moves away.
  vim.api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, {
    buffer = buf,
    once = true,
    callback = function() finish("no") end,
  })
end

-- Floating popup specialized for worktree deletion: shows a toggleable
-- checkbox for "also delete local branch" (default on). Calls callback with
-- { action = "yes"|"no"|"force", delete_branch = bool }.
local function delete_worktree_popup(label, has_branch, callback)
  local delete_branch = has_branch -- default on if there's a branch to delete

  local function build_lines()
    local lines = {
      "",
      "  Delete worktree '" .. label .. "'?",
      "",
    }
    if has_branch then
      local check = delete_branch and "[x]" or "[ ]"
      table.insert(lines, "  " .. check .. " Also delete local branch  (b to toggle)")
      table.insert(lines, "")
    end
    table.insert(lines, "  [y] Yes    [n] No    [f] Force")
    table.insert(lines, "")
    return lines
  end

  local lines = build_lines()
  local width = 0
  for _, l in ipairs(lines) do
    local w = vim.fn.strdisplaywidth(l)
    if w > width then width = w end
  end
  width = width + 2

  local buf = vim.api.nvim_create_buf(false, true)
  local function repaint()
    vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, build_lines())
    vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
  end
  repaint()
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - #lines) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = #lines,
    style = "minimal",
    border = "rounded",
    title = " Confirm ",
    title_pos = "center",
    noautocmd = true,
  })
  vim.api.nvim_set_option_value("cursorline", false, { win = win })

  local answered = false
  local function finish(action)
    if answered then return end
    answered = true
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
    callback({ action = action, delete_branch = delete_branch })
  end

  local function km(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true })
  end
  km("y", function() finish("yes") end)
  km("Y", function() finish("yes") end)
  km("<CR>", function() finish("yes") end)
  km("n", function() finish("no") end)
  km("N", function() finish("no") end)
  km("q", function() finish("no") end)
  km("<Esc>", function() finish("no") end)
  km("f", function() finish("force") end)
  km("F", function() finish("force") end)
  if has_branch then
    km("b", function()
      delete_branch = not delete_branch
      repaint()
    end)
    km("B", function()
      delete_branch = not delete_branch
      repaint()
    end)
  end

  vim.api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, {
    buffer = buf,
    once = true,
    callback = function() finish("no") end,
  })
end

-- Public: delete worktree (with floating popup confirmation).
function M.delete_worktree(w)
  if not w then return end
  local label = w.branch or w.path
  local has_branch = w.branch ~= nil and not w.detached
  delete_worktree_popup(label, has_branch, function(result)
    if result.action == "no" then return end
    local force = result.action == "force"
    local ok, msg = git.remove(w.path, force)
    if not ok then
      vim.notify("vibetree: delete failed\n" .. msg, vim.log.levels.ERROR)
      return
    end
    local entry = state.terminals[w.path]
    state.terminals[w.path] = nil
    -- Also delete the local branch if requested.
    if result.delete_branch and has_branch then
      local b_ok, b_msg = git.delete_branch(w.branch)
      if not b_ok then
        vim.notify("vibetree: worktree removed but branch delete failed\n" .. b_msg,
          vim.log.levels.WARN)
      end
    end
    -- Re-tile BEFORE wiping the old terminal: deleting a buffer closes every
    -- window displaying it, which would tear a hole in the grid.
    local prev_win = vim.api.nvim_get_current_win()
    M.refresh()
    if entry and is_valid_buf(entry.buf) then
      pcall(vim.api.nvim_buf_delete, entry.buf, { force = true })
    end
    if is_valid_win(prev_win) then
      vim.api.nvim_set_current_win(prev_win)
    end
  end)
end

return M
