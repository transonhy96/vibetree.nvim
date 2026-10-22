local M = {}

M.defaults = {
  -- Auto-open vibetree on VimEnter when nvim is started with no file args
  -- inside a git repository.
  auto_open = true,
  -- Shell used for per-worktree terminals. nil = vim.o.shell.
  shell = nil,
  -- Symbols used in the header tabs.
  icons = {
    current = "",
    branch = "",
    detached = "",
    bare = "",
  },
  -- Header keymaps. Set any value to false to disable.
  keys = {
    open = { "<CR>", "o" }, -- open the selected worktree as a pane, or focus it
    close_pane = "x", -- close the selected worktree's pane (terminal keeps running)
    create = "c",
    delete = "d",
    refresh = "r",
    focus_term = "<Tab>",
    quit = "q",
    help = "?",
  },
  -- Terminal-buffer keymap to jump focus to the header tabs.
  -- Works in both terminal-mode and normal-mode on the terminal buffer.
  -- Set to false to disable.
  term_focus_header = "<C-h>",
  -- Focus the previous/next open pane in tab order (wraps). Mapped in the
  -- terminals (terminal + normal mode) and the header. false disables.
  pane_keys = {
    prev = "<A-h>",
    next = "<A-l>",
  },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  opts = opts or {}
  -- Pre-header option names.
  if opts.term_focus_sidebar ~= nil and opts.term_focus_header == nil then
    opts.term_focus_header = opts.term_focus_sidebar
  end
  if opts.keys and opts.keys.switch ~= nil and opts.keys.open == nil then
    opts.keys.open = opts.keys.switch
  end
  M.options = vim.tbl_deep_extend("force", M.defaults, opts)
end

return M
