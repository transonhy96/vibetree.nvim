# vibetree.nvim

A Neovim dashboard replacement that lists git worktrees in a sidebar with
a per-worktree persistent terminal in the adjacent pane. Switching between
worktrees swaps the terminal buffer so running shells, REPLs, watchers and
background jobs survive across switches.

```
┌──────────────────┬────────────────────────────────────────┐
│   vibetree       │                                        │
│                  │                                        │
│  * main          │   $ npm run dev                        │
│    feat/auth     │     ready on http://localhost:3000     │
│    hotfix/typo   │                                        │
│                  │                                        │
│  [c]reate        │                                        │
│  [d]elete        │                                        │
│  [<CR>] switch   │                                        │
└──────────────────┴────────────────────────────────────────┘
```

## Prerequisites

- **Neovim ≥ 0.11** — uses `vim.fs.normalize`, `vim.api.nvim_set_option_value`
  with buf/win scope, modern keymap API. Tested on 0.12.
- **git ≥ 2.5** — for the `git worktree` subcommand
- **[LazyVim](https://www.lazyvim.org/)** — this plugin integrates with
  LazyVim's snacks.nvim dashboard by replacing it on startup. It also works
  with stock Neovim / lazy.nvim, but the auto-replace on `VimEnter` targets
  LazyVim's default setup.
- A **Nerd Font** is recommended for the sidebar icons (``, ``, ``).
  Without one, the icons render as tofu. You can override them in config.

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim) (the LazyVim default):

```lua
-- ~/.config/nvim/lua/plugins/vibetree.lua
return {
  {
    "transonhy96/vibetree.nvim",
    lazy = false,
    priority = 1000, -- load before the default dashboard
    opts = {
      sidebar_width = 32,
      auto_open = true,
    },
    config = function(_, opts)
      require("vibetree").setup(opts)
    end,
    keys = {
      { "<leader>ve", function() require("vibetree").toggle() end, desc = "Vibetree toggle" },
    },
  },
}
```

Restart Neovim and run `:Lazy sync`.

## Usage

### Starting vibetree

- **Automatic** — when you run `nvim` (with no file arguments) inside a git
  repository, vibetree opens automatically on `VimEnter` and replaces the
  default dashboard.
- **Manual** — `:Vibetree` or `<leader>ve` toggles the layout from anywhere.

Outside a git repository, vibetree does nothing and the normal dashboard is
shown.

### Commands

| Command | Description |
| --- | --- |
| `:Vibetree` | Toggle the vibetree layout |
| `:Vibetree open` | Open explicitly |
| `:Vibetree close` | Close (terminal buffers stay alive) |
| `:Vibetree refresh` | Re-read worktrees from git |
| `:VibetreeDiag` | Print internal state for debugging |

## Keymaps

### Global

| Key | Action |
| --- | --- |
| `<leader>ve` | Toggle vibetree |

### Sidebar (the worktree list)

| Key | Action |
| --- | --- |
| `j` / `<Down>` | Next worktree (wraps) |
| `k` / `<Up>` | Previous worktree (wraps) |
| `<CR>` / `o` | Switch to worktree under cursor (auto-focuses terminal) |
| `c` | Create a new worktree (single prompt, fetches origin first) |
| `d` | Delete worktree under cursor (popup with optional branch delete) |
| `r` | Refresh worktree list |
| `i` | Toggle path detail display |
| `<Tab>` | Focus terminal pane |
| `<C-Tab>` | Cycle to next worktree |
| `<C-S-Tab>` | Cycle to previous worktree |
| `<C-1>` .. `<C-9>` | Jump to the N-th worktree |
| `q` | Close vibetree |

### Terminal pane

| Key | Action |
| --- | --- |
| `<C-h>` | Focus sidebar (works in terminal and normal mode) |
| `<C-q>` | Exit terminal mode |
| `<Esc><Esc>` | Exit terminal mode |
| `<C-Tab>` | Cycle to next worktree (stays in terminal, resumes insert) |
| `<C-S-Tab>` | Cycle to previous worktree |
| `<C-1>` .. `<C-9>` | Jump to the N-th worktree |

> After exiting terminal mode with `<C-q>` or `<Esc><Esc>`, press `<Space>`
> (leader) to trigger LazyVim's which-key menu just like on any other buffer.

> `<C-Tab>` and `<C-1..9>` require a terminal emulator that forwards modifier
> keys. [Ghostty](https://ghostty.org), Kitty, WezTerm, and Alacritty (with
> `csi-u`) all work. Gnome Terminal does not forward `<C-Tab>` by default.

## Workflows

### Create a new worktree

Press `c` in the sidebar. Vibetree will:

1. Prompt for a branch name
2. Run `git fetch origin` — **aborts if fetch fails**, so you never branch
   from stale refs
3. Auto-detect the remote's default branch via
   `git symbolic-ref refs/remotes/origin/HEAD` (falls back to `origin/main`
   then `origin/master`)
4. Create the worktree at `<main-worktree-path>-<branch>` with
   `git worktree add -b <branch> <path> <origin/default>`
5. Switch you into the new worktree's terminal

Example: main worktree at `/work/myapp`, new branch `feat/login`, result:
`/work/myapp-feat/login`.

### Delete a worktree

Press `d` on a worktree. A confirmation popup appears:

```
╭────────── Confirm ──────────╮
│                             │
│  Delete worktree 'feat/x'?  │
│                             │
│  [x] Also delete local branch  (b to toggle)
│                             │
│  [y] Yes  [n] No  [f] Force │
│                             │
╰─────────────────────────────╯
```

- `b` toggles whether to also run `git branch -D <branch>` after removing
  the worktree (default **on** if the worktree has a branch)
- `y` / `<CR>` confirms
- `f` adds `--force` to `git worktree remove` (use for dirty or locked)
- `n` / `<Esc>` / `q` cancels
- Clicking outside the popup also cancels

### Per-worktree terminal persistence

Each worktree gets its own terminal buffer the first time you switch to it.
The buffer stays alive in the background when hidden, so:

- Scrollback is preserved
- Running processes (dev servers, `watch`, `tail -f`, REPLs) keep running
- Shell state (cwd, history, environment) is preserved

Closing vibetree with `q` does **not** kill the terminals — reopening
restores them. Only `:qa` or deleting the worktree itself terminates them.

## Configuration

Full default config:

```lua
require("vibetree").setup({
  -- Width of the worktree sidebar in columns.
  sidebar_width = 32,

  -- Auto-open on VimEnter when nvim is started with no file args
  -- inside a git repository.
  auto_open = true,

  -- Shell used for per-worktree terminals. nil = &shell.
  shell = nil,

  -- Sidebar icons. Requires a Nerd Font for the defaults.
  icons = {
    current  = "",
    branch   = "",
    detached = "",
    bare     = "",
  },

  -- Sidebar keymaps. Set any value to false to disable.
  keys = {
    switch     = { "<CR>", "o" },
    create     = "c",
    delete     = "d",
    refresh    = "r",
    focus_term = "<Tab>",
    quit       = "q",
    help       = "?",
  },

  -- Terminal-buffer keymap to jump focus back to the sidebar.
  -- Set to false to disable.
  term_focus_sidebar = "<C-h>",
})
```

### Disable auto-open

If you prefer to trigger vibetree manually (and keep your regular dashboard
on startup):

```lua
opts = { auto_open = false }
```

### Custom icons (no Nerd Font)

```lua
opts = {
  icons = {
    current  = "*",
    branch   = "",
    detached = "~",
    bare     = "#",
  },
}
```

## Troubleshooting

**Vibetree doesn't open on startup.** Make sure:
- `auto_open = true` (default)
- You launched `nvim` with no file arguments
- Your cwd is inside a git repository (`git rev-parse --is-inside-work-tree`)

**Terminal "eats" all keys — can't escape.** Restart Neovim. Changes to
`vibetree` source don't propagate to already-spawned terminal buffers;
lazy.nvim caches Lua modules. From the sidebar, `:VibetreeDiag` will list
the keymaps actually installed on each terminal buffer.

**`<C-Tab>` or `<C-N>` does nothing.** Your terminal emulator isn't
forwarding the key to nvim. Ghostty, Kitty, WezTerm, and Alacritty (with
`csi-u` keyboard mode) support it. Check the terminal's own keybinding
settings in case something else is grabbing `<C-Tab>`.

**Worktree creation fails with "fetch failed".** That's intentional —
vibetree refuses to branch from stale refs. Check your network / SSH auth
and retry.

## License

MIT — see [LICENSE](LICENSE).
