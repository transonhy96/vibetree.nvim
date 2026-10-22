# vibetree.nvim

A Neovim dashboard replacement that shows your git worktrees as tabs across
the top, with a persistent terminal per worktree below. Open several
worktrees at once and they tile into a grid automatically. Running shells,
REPLs, watchers and background jobs survive while their pane is closed.

```
┌──────────────────────────────────────────────────────────────┐
│ vibetree   1  ● main ×   2  ● feat/auth ×   3  hotfix    +   │
├──────────────────────────────┬───────────────────────────────┤
│ 1  main                      │ 2  feat/auth                  │
│ $ npm run dev                │ $ claude                      │
│   ready on localhost:3000    │                               │
└──────────────────────────────┴───────────────────────────────┘
```

## Prerequisites

- **Neovim ≥ 0.11** — uses `vim.fs.normalize`, `vim.api.nvim_set_option_value`
  with buf/win scope, modern keymap API. Tested on 0.12.
- **git ≥ 2.5** — for the `git worktree` subcommand
- **[LazyVim](https://www.lazyvim.org/)** — this plugin integrates with
  LazyVim's snacks.nvim dashboard by replacing it on startup. It also works
  with stock Neovim / lazy.nvim, but the auto-replace on `VimEnter` targets
  LazyVim's default setup.
- A **Nerd Font** is recommended for the tab icons (``, ``, ``).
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

### Header (the worktree tabs)

| Key | Action |
| --- | --- |
| `l` / `<Right>` / `w` | Select next tab (wraps) |
| `h` / `<Left>` / `b` | Select previous tab (wraps) |
| `<CR>` / `o` | Open the selected worktree as a new pane, or focus its pane if already open |
| `x` | Close the selected worktree's pane (its terminal keeps running) |
| Left click on a tab | Same as `<CR>` |
| Left click on `×` | Close that pane |
| Left click on `+` | Create a new worktree |
| Middle click on a tab | Close that pane (when the header is focused) |
| `c` | Create a new worktree (single prompt, fetches origin first) |
| `d` | Delete the selected worktree (popup with optional branch delete) |
| `r` | Refresh worktree list |
| `<Tab>` | Focus the active pane |
| `<A-l>` / `<A-h>` | Focus the next / previous open pane after the selected tab |
| `<C-1>` .. `<C-9>` | Open / focus the N-th worktree |
| `q` | Close vibetree |

### Terminal pane

| Key | Action |
| --- | --- |
| `<C-h>` | Focus the header (works in terminal and normal mode) |
| `<C-q>` | Exit terminal mode |
| `<Esc><Esc>` | Exit terminal mode |
| `<C-Tab>` | Swap this pane to the next worktree that isn't already open |
| `<C-S-Tab>` | Swap this pane to the previous worktree |
| `<A-l>` / `<A-h>` | Focus the next / previous open pane, in tab order (wraps) |
| `<C-1>` .. `<C-9>` | Open / focus the N-th worktree |
| `:q` | Close this pane; the rest re-tile (the terminal keeps running) |

You can also move between panes with the normal window commands
(`<C-w>h/j/k/l` from normal mode) or a mouse click.

> After exiting terminal mode with `<C-q>` or `<Esc><Esc>`, press `<Space>`
> (leader) to trigger LazyVim's which-key menu just like on any other buffer.

> `<C-Tab>` and `<C-1..9>` require a terminal emulator that forwards modifier
> keys. [Ghostty](https://ghostty.org), Kitty, WezTerm, and Alacritty (with
> `csi-u`) all work. Gnome Terminal does not forward `<C-Tab>` by default.

## Workflows

### Multiple worktrees side by side

Opening a worktree that isn't shown yet adds a pane, and the panes are
re-tiled into a grid:

```
1 pane      2 panes     3 panes     4 panes     5 panes
┌───────┐   ┌───┬───┐   ┌───┬───┐   ┌───┬───┐   ┌──┬──┬──┐
│   A   │   │ A │ B │   │ A │ B │   │ A │ B │   │A │B │C │
│       │   │   │   │   ├───┴───┤   ├───┼───┤   ├──┴┬─┴──┤
│       │   │   │   │   │   C   │   │ C │ D │   │ D │ E  │
└───────┘   └───┴───┘   └───────┘   └───┴───┘   └───┴────┘
```

On startup, vibetree opens a pane for the worktree Neovim was started in,
unless that's the main worktree; then it starts with no panes and you pick
tabs to open.

Columns are `ceil(sqrt(n))`; the last row takes whatever is left over and
stretches to full width. With more than one pane, each pane gets a winbar
with its number and branch. Open tabs are marked `●` in the header; the
focused pane's tab is highlighted.

Panes are divided by heavy lines (`┃ ━ ╋`) coloured like your theme's
`FloatBorder`, since many themes draw `WinSeparator` close to the
background. Override the colour with the `VibetreeSeparator` highlight:

```lua
vim.api.nvim_set_hl(0, "VibetreeSeparator", { fg = "#ff9e64" })
```

### Create a new worktree

Press `c` in the header (or click `+`). Vibetree will:

1. Prompt for a branch name
2. Run `git fetch origin` — **aborts if fetch fails**, so you never branch
   from stale refs
3. Auto-detect the remote's default branch via
   `git symbolic-ref refs/remotes/origin/HEAD` (falls back to `origin/main`
   then `origin/master`)
4. Create the worktree at `<main-worktree-path>-<branch>` with
   `git worktree add -b <branch> <path> <origin/default>`
5. Open the new worktree as a pane and focus its terminal

Example: main worktree at `/work/myapp`, new branch `feat/login`, result:
`/work/myapp-feat/login`.

### Delete a worktree

Select a tab and press `d`. A confirmation popup appears:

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

Each worktree gets its own terminal buffer the first time you open it.
The buffer stays alive in the background when its pane is closed, so:

- Scrollback is preserved
- Running processes (dev servers, `watch`, `tail -f`, REPLs) keep running
- Shell state (cwd, history, environment) is preserved

Closing vibetree with `q` does **not** kill the terminals — reopening
restores them in the same panes. Only `:qa` or deleting the worktree itself terminates them.

## Configuration

Full default config:

```lua
require("vibetree").setup({
  -- Auto-open on VimEnter when nvim is started with no file args
  -- inside a git repository.
  auto_open = true,

  -- Shell used for per-worktree terminals. nil = &shell.
  shell = nil,

  -- Tab icons. Requires a Nerd Font for the defaults.
  icons = {
    current  = "",
    branch   = "",
    detached = "",
    bare     = "",
  },

  -- Header keymaps. Set any value to false to disable.
  keys = {
    open       = { "<CR>", "o" }, -- open as pane / focus pane
    close_pane = "x",
    create     = "c",
    delete     = "d",
    refresh    = "r",
    focus_term = "<Tab>",
    quit       = "q",
    help       = "?",
  },

  -- Terminal-buffer keymap to jump focus to the header.
  -- Set to false to disable.
  term_focus_header = "<C-h>",

  -- Focus the previous/next open pane in tab order. Set to false to disable.
  pane_keys = { prev = "<A-h>", next = "<A-l>" },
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
lazy.nvim caches Lua modules. From the header, `:VibetreeDiag` will list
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
