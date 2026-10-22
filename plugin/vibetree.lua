if vim.g.loaded_vibetree then return end
vim.g.loaded_vibetree = 1

-- :Vibetree [open|close|toggle|refresh]
vim.api.nvim_create_user_command("Vibetree", function(opts)
  local sub = opts.args ~= "" and opts.args or "toggle"
  local vt = require("vibetree")
  if vt[sub] then
    vt[sub]()
  else
    vim.notify("vibetree: unknown subcommand: " .. sub, vim.log.levels.ERROR)
  end
end, {
  nargs = "?",
  complete = function() return { "open", "close", "toggle", "refresh" } end,
})

-- :VibetreeDiag — prints state and terminal keymaps for debugging.
vim.api.nvim_create_user_command("VibetreeDiag", function()
  local ui = require("vibetree.ui")
  local st = ui._state
  print("=== vibetree state ===")
  print("header_win:", st.header_win, "header_buf:", st.header_buf)
  print("panes:      ", table.concat(st.panes, ", "))
  print("current:    ", st.current)
  print("worktrees:  ", #st.worktrees)
  print("terminals:")
  for path, e in pairs(st.terminals) do
    local valid = e.buf and vim.api.nvim_buf_is_valid(e.buf)
    print(string.format("  %s -> buf=%s valid=%s", path, tostring(e.buf), tostring(valid)))
    if valid then
      print("    tmap <buffer>:")
      for _, m in ipairs(vim.api.nvim_buf_get_keymap(e.buf, "t")) do
        print(string.format("      %s -> %s", m.lhs, m.rhs or "<lua>"))
      end
    end
  end
end, {})

-- Safety-net autocmd: whenever any vibetree terminal buffer opens, ensure
-- keymaps are installed (in case the inline install in ensure_terminal
-- somehow missed it).
vim.api.nvim_create_autocmd("TermOpen", {
  group = vim.api.nvim_create_augroup("VibetreeTermKeymaps", { clear = true }),
  callback = function(args)
    local name = vim.api.nvim_buf_get_name(args.buf)
    if name:match("^vibetree://term/") or vim.b[args.buf].vibetree_term then
      require("vibetree.ui")._install_term_keymaps(args.buf)
    end
  end,
})

-- Auto-open on VimEnter when:
--   * nvim was started with no file args
--   * cwd is inside a git repository
--   * config.auto_open is true (default)
vim.api.nvim_create_autocmd("VimEnter", {
  group = vim.api.nvim_create_augroup("VibetreeAutoOpen", { clear = true }),
  nested = true,
  callback = function()
    local config = require("vibetree.config")
    if not config.options.auto_open then return end
    if vim.fn.argc() > 0 then return end
    -- Don't fight stdin or special startup modes.
    if vim.fn.line2byte("$") ~= -1 then return end
    local git = require("vibetree.git")
    if not git.is_git_repo() then return end
    -- Defer one tick so LazyVim / snacks dashboard has finished opening;
    -- vibetree.open() calls `only` which will close the dashboard buffer.
    vim.schedule(function()
      require("vibetree").open()
    end)
  end,
})
