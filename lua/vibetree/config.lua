local M = {}

M.defaults = {
  -- Width of the worktree sidebar (columns).
  sidebar_width = 32,
  -- Auto-open vibetree on VimEnter when nvim is started with no file args
  -- inside a git repository.
  auto_open = true,
  -- Shell used for per-worktree terminals. nil = vim.o.shell.
  shell = nil,
  -- Symbols used in the sidebar.
  icons = {
    current = "",
    branch = "",
    detached = "",
    bare = "",
  },
  -- Sidebar keymaps. Set any value to false to disable.
  keys = {
    switch = { "<CR>", "o" },
    create = "c",
    delete = "d",
    refresh = "r",
    focus_term = "<Tab>",
    quit = "q",
    help = "?",
  },
  -- Terminal-buffer keymap to jump focus back to the sidebar.
  -- Works in both terminal-mode and normal-mode on the terminal buffer.
  -- Set to false to disable.
  term_focus_sidebar = "<C-h>",
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", M.defaults, opts or {})
end

return M
