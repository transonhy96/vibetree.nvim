local config = require("vibetree.config")
local git = require("vibetree.git")
local sidebar = require("vibetree.sidebar")

local M = {}

-- Module state persists across open/close within a single nvim session,
-- which is how per-worktree terminals stay alive between vibetree sessions.
local state = {
  sidebar_buf = nil, -- scratch buf holding the worktree list
  sidebar_win = nil, -- window displaying sidebar_buf
  term_win = nil, -- window showing the active worktree terminal
  terminals = {}, -- [worktree_path] = { buf = <bufnr>, job = <jobid> }
  current = nil, -- currently displayed worktree path
  worktrees = {},
  show_paths = false, -- path lines hidden by default; toggle with `i`
}

M._state = state -- exposed for debugging

local function is_valid_buf(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function is_valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

function M.is_open()
  return is_valid_win(state.sidebar_win)
end

-- Install terminal keymaps on a given buffer. Idempotent.
function M._install_term_keymaps(buf)
  if not is_valid_buf(buf) then return end
  local focus_sidebar = function()
    if is_valid_win(state.sidebar_win) then
      vim.api.nvim_set_current_win(state.sidebar_win)
    end
  end
  local to_normal = function()
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes([[<C-\><C-n>]], true, false, true), "n", false)
  end
  local opts = function(desc) return { buffer = buf, nowait = true, silent = true, desc = desc } end

  -- Leave terminal-mode: multiple reliable single-key bindings.
  vim.keymap.set("t", "<C-q>", to_normal, opts("vibetree: normal mode"))
  vim.keymap.set("t", "<Esc><Esc>", to_normal, opts("vibetree: normal mode"))

  -- Focus sidebar from terminal (both t and n modes).
  local fkey = config.options.term_focus_sidebar
  if fkey then
    vim.keymap.set("t", fkey, function()
      vim.cmd("stopinsert")
      focus_sidebar()
    end, opts("vibetree: focus sidebar"))
    vim.keymap.set("n", fkey, focus_sidebar, opts("vibetree: focus sidebar"))
  end

  -- Worktree cycling and direct-goto from inside the terminal.
  -- M.switch() preserves focus, so these keep you in the terminal with insert
  -- mode resumed after the switch.
  vim.keymap.set({ "t", "n" }, "<C-Tab>", function() M.cycle_next() end, opts("vibetree: cycle next worktree"))
  vim.keymap.set({ "t", "n" }, "<C-S-Tab>", function() M.cycle_prev() end, opts("vibetree: cycle prev worktree"))
  for i = 1, 9 do
    vim.keymap.set({ "t", "n" }, "<C-" .. i .. ">", function() M.goto_index(i) end,
      opts("vibetree: go to worktree " .. i))
  end
end

-- Create (or return existing) terminal buffer for a worktree path.
-- Terminal is spawned in state.term_win. Buffer persists across switches.
local function ensure_terminal(path)
  local entry = state.terminals[path]
  if entry and is_valid_buf(entry.buf) then
    return entry.buf
  end
  -- Create an unlisted buffer and make it current in the term window,
  -- then termopen() converts it into a terminal buffer. Unlisted so
  -- bufferline.nvim and `:ls` don't show it.
  local buf = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("buflisted", false, { buf = buf })
  vim.api.nvim_win_set_buf(state.term_win, buf)
  vim.api.nvim_set_current_win(state.term_win)
  local shell = config.options.shell or vim.o.shell
  local job = vim.fn.termopen(shell, { cwd = path })
  -- termopen may re-set some buffer options; re-assert unlisted.
  vim.api.nvim_set_option_value("buflisted", false, { buf = buf })
  vim.api.nvim_buf_set_name(buf, "vibetree://term/" .. path)
  -- Mark buffer as vibetree terminal for the TermOpen autocmd to match.
  vim.b[buf].vibetree_term = true
  state.terminals[path] = { buf = buf, job = job }

  -- Install keymaps immediately (primary path).
  M._install_term_keymaps(buf)

  -- When the terminal job ends, mark buf invalid so next switch respawns.
  vim.api.nvim_create_autocmd("TermClose", {
    buffer = buf,
    once = true,
    callback = function()
      state.terminals[path] = nil
    end,
  })
  return buf
end

-- Show (or spawn) the terminal for `path` in term_win.
local function show_terminal(path)
  if not is_valid_win(state.term_win) then return end
  local entry = state.terminals[path]
  if entry and is_valid_buf(entry.buf) then
    vim.api.nvim_win_set_buf(state.term_win, entry.buf)
  else
    ensure_terminal(path)
  end
end

-- Re-render the sidebar with current state.
local function rerender()
  if not is_valid_buf(state.sidebar_buf) then return end
  local data = sidebar.build(state.worktrees, state.current, state.show_paths)
  sidebar.apply(state.sidebar_buf, data)
end

-- Public: switch the displayed terminal to a given worktree.
-- Focus is preserved: whichever window was active before the switch
-- (sidebar or terminal) stays active after.
function M.switch(path)
  if not path then return end
  local prev_win = vim.api.nvim_get_current_win()
  state.current = path
  show_terminal(path)
  rerender()
  if is_valid_win(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
    if prev_win == state.term_win then
      pcall(vim.cmd, "startinsert")
    end
  end
end

-- Cycle to the next worktree in the list (wraps).
function M.cycle_next()
  if #state.worktrees == 0 then return end
  local idx = 1
  for i, w in ipairs(state.worktrees) do
    if w.path == state.current then
      idx = (i % #state.worktrees) + 1
      break
    end
  end
  M.switch(state.worktrees[idx].path)
end

-- Cycle to the previous worktree in the list (wraps).
function M.cycle_prev()
  if #state.worktrees == 0 then return end
  local idx = #state.worktrees
  for i, w in ipairs(state.worktrees) do
    if w.path == state.current then
      idx = (i - 2) % #state.worktrees + 1
      break
    end
  end
  M.switch(state.worktrees[idx].path)
end

-- Jump to the N-th worktree (1-indexed).
function M.goto_index(n)
  local w = state.worktrees[n]
  if w then M.switch(w.path) end
end

-- Public: refresh worktree list from git.
function M.refresh()
  state.worktrees = git.list()
  -- If current no longer exists, fall back to first.
  local exists = false
  for _, w in ipairs(state.worktrees) do
    if w.path == state.current then exists = true; break end
  end
  if not exists then
    state.current = state.worktrees[1] and state.worktrees[1].path or nil
  end
  rerender()
end

-- Buffer-local keymap helper.
local function bmap(buf, lhs, fn, desc)
  vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
end

local function install_keymaps(buf)
  local keys = config.options.keys
  local function under_cursor()
    return sidebar.entry_under_cursor(buf)
  end

  local switch_keys = type(keys.switch) == "table" and keys.switch or { keys.switch }
  for _, k in ipairs(switch_keys) do
    if k then
      bmap(buf, k, function()
        local w = under_cursor()
        if not w then return end
        M.switch(w.path)
        -- Explicit switch from sidebar auto-focuses the terminal.
        if is_valid_win(state.term_win) then
          vim.api.nvim_set_current_win(state.term_win)
          pcall(vim.cmd, "startinsert")
        end
      end, "vibetree: switch")
    end
  end

  if keys.create then
    bmap(buf, keys.create, function() M.create_worktree() end, "vibetree: create")
  end
  if keys.delete then
    bmap(buf, keys.delete, function()
      local w = under_cursor()
      if w then M.delete_worktree(w) end
    end, "vibetree: delete")
  end
  if keys.refresh then
    bmap(buf, keys.refresh, function() M.refresh() end, "vibetree: refresh")
  end
  -- Toggle path detail visibility.
  bmap(buf, "i", function()
    state.show_paths = not state.show_paths
    rerender()
  end, "vibetree: toggle paths")
  if keys.focus_term then
    bmap(buf, keys.focus_term, function()
      if is_valid_win(state.term_win) then
        vim.api.nvim_set_current_win(state.term_win)
        vim.cmd("startinsert")
      end
    end, "vibetree: focus terminal")
  end
  if keys.quit then
    bmap(buf, keys.quit, function() M.close() end, "vibetree: quit")
  end

  -- j / k cycle between worktree entries (skipping path lines).
  bmap(buf, "j", function()
    sidebar.goto_next_entry(buf, state.sidebar_win)
  end, "vibetree: next worktree")
  bmap(buf, "k", function()
    sidebar.goto_prev_entry(buf, state.sidebar_win)
  end, "vibetree: previous worktree")
  -- Down/Up arrows do the same.
  bmap(buf, "<Down>", function()
    sidebar.goto_next_entry(buf, state.sidebar_win)
  end, "vibetree: next worktree")
  bmap(buf, "<Up>", function()
    sidebar.goto_prev_entry(buf, state.sidebar_win)
  end, "vibetree: previous worktree")

  -- Cycle + direct worktree switching (also available in the terminal).
  bmap(buf, "<C-Tab>", function() M.cycle_next() end, "vibetree: cycle next worktree")
  bmap(buf, "<C-S-Tab>", function() M.cycle_prev() end, "vibetree: cycle prev worktree")
  for i = 1, 9 do
    bmap(buf, "<C-" .. i .. ">", function() M.goto_index(i) end, "vibetree: go to worktree " .. i)
  end
end

-- Create the sidebar buffer if it doesn't exist.
local function ensure_sidebar_buf()
  if is_valid_buf(state.sidebar_buf) then return state.sidebar_buf end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "vibetree://sidebar")
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "vibetree", { buf = buf })
  install_keymaps(buf)
  state.sidebar_buf = buf
  return buf
end

-- Apply sidebar-specific window options.
local function style_sidebar_win(win)
  vim.api.nvim_set_option_value("number", false, { win = win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = win })
  vim.api.nvim_set_option_value("foldcolumn", "0", { win = win })
  vim.api.nvim_set_option_value("winfixwidth", true, { win = win })
  vim.api.nvim_set_option_value("cursorline", true, { win = win })
  vim.api.nvim_set_option_value("list", false, { win = win })
  vim.api.nvim_set_option_value("wrap", false, { win = win })
  -- Suppress winbar on vibetree sidebar (LazyVim uses it for breadcrumbs).
  pcall(vim.api.nvim_set_option_value, "winbar", "", { win = win })
end

-- Apply terminal-window styling (hide winbar, no line numbers).
local function style_term_win(win)
  vim.api.nvim_set_option_value("number", false, { win = win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = win })
  vim.api.nvim_set_option_value("foldcolumn", "0", { win = win })
  pcall(vim.api.nvim_set_option_value, "winbar", "", { win = win })
end

-- Public: open the vibetree layout.
function M.open()
  if not git.is_git_repo() then
    vim.notify("vibetree: not inside a git repository", vim.log.levels.WARN)
    return
  end
  if M.is_open() then
    vim.api.nvim_set_current_win(state.sidebar_win)
    return
  end

  sidebar.setup_highlights()
  state.worktrees = git.list()
  state.current = state.current
    or (git.find_containing(state.worktrees, vim.fn.getcwd()) or state.worktrees[1] or {}).path

  -- Take over the whole screen: close other windows.
  pcall(vim.cmd, "silent! only")

  -- Global statusline (single bar at the very bottom, not per-window).
  state._prev_laststatus = vim.o.laststatus
  vim.o.laststatus = 3

  -- Current window becomes the terminal pane; split a sidebar to the left.
  state.term_win = vim.api.nvim_get_current_win()
  style_term_win(state.term_win)
  vim.cmd("topleft " .. config.options.sidebar_width .. "vsplit")
  state.sidebar_win = vim.api.nvim_get_current_win()

  local buf = ensure_sidebar_buf()
  vim.api.nvim_win_set_buf(state.sidebar_win, buf)
  style_sidebar_win(state.sidebar_win)

  rerender()
  if state.current then
    show_terminal(state.current)
  end

  local function focus_sidebar()
    if is_valid_win(state.sidebar_win) then
      pcall(vim.cmd, "stopinsert")
      vim.api.nvim_set_current_win(state.sidebar_win)
      sidebar.goto_first_entry(state.sidebar_buf, state.sidebar_win)
    end
  end

  -- Focus immediately and again on next tick to beat any TermOpen startinsert.
  focus_sidebar()
  vim.schedule(focus_sidebar)
end

-- Public: close vibetree. Terminal buffers are kept alive for next open.
function M.close()
  if is_valid_win(state.sidebar_win) then
    pcall(vim.api.nvim_win_close, state.sidebar_win, true)
  end
  if is_valid_win(state.term_win) then
    -- Swap the terminal buffer out for a blank scratch so closing vibetree
    -- doesn't leave a full-screen terminal behind.
    local blank = vim.api.nvim_create_buf(false, true)
    pcall(vim.api.nvim_win_set_buf, state.term_win, blank)
  end
  state.sidebar_win = nil
  state.term_win = nil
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
    M.switch(vim.fn.fnamemodify(path, ":p"):gsub("/$", ""))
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
    if state.current == w.path then
      state.current = nil
    end
    -- Also delete the local branch if requested.
    if result.delete_branch and has_branch then
      local b_ok, b_msg = git.delete_branch(w.branch)
      if not b_ok then
        vim.notify("vibetree: worktree removed but branch delete failed\n" .. b_msg,
          vim.log.levels.WARN)
      end
    end
    M.refresh()
    -- Swap another buffer into term_win BEFORE wiping the old terminal:
    -- deleting a buffer closes every window displaying it, which would take
    -- the whole terminal pane down when deleting the current worktree.
    local prev_win = vim.api.nvim_get_current_win()
    if is_valid_win(state.term_win) then
      if state.current then
        show_terminal(state.current)
      else
        vim.api.nvim_win_set_buf(state.term_win, vim.api.nvim_create_buf(false, true))
      end
    end
    if entry and is_valid_buf(entry.buf) then
      pcall(vim.api.nvim_buf_delete, entry.buf, { force = true })
    end
    if is_valid_win(prev_win) then
      vim.api.nvim_set_current_win(prev_win)
    end
  end)
end

return M
