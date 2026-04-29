# kimchi.nvim

Neovim integration for [kimchi-code](https://kimchi.dev) — an AI coding assistant.

Spawns `kimchi-code` in a native terminal split so you get the full interactive TUI
(streaming responses, `/model`, `/clear`, slash commands, tool call indicators) while
staying inside Neovim.

## Requirements

- Neovim >= 0.8.0
- [`kimchi-code`](https://kimchi.dev) installed and on `$PATH`

## Installation

### lazy.nvim

```lua
{
  "castai/kimchi-nvim",
  name = "kimchi.nvim",
  keys = {
    { "<leader>kc", "<cmd>KimchiToggle<cr>", desc = "Toggle Kimchi terminal" },
    { "<leader>kn", "<cmd>KimchiNew<cr>", desc = "New Kimchi session" },
    { "<leader>kr", "<cmd>KimchiContinue<cr>", desc = "Continue last Kimchi session" },
    { "<leader>kf", "<cmd>KimchiAttachFile<cr>", desc = "Attach file to Kimchi" },
    { "<leader>ks", "<cmd>KimchiAttachSelection<cr>", desc = "Attach selection to Kimchi" },
  },
  config = function()
    require("kimchi").setup({
      -- see Configuration section below
    })
  end,
}
```

## Configuration

```lua
require("kimchi").setup({
  -- Path to the kimchi-code binary
  binary_path = "kimchi-code",

  -- Extra CLI arguments passed on every spawn.
  -- e.g. {"--continue"} to resume the previous session automatically.
  binary_args = {},

  terminal = {
    width_ratio = 0.35,    -- fraction of total columns (default: 35%)
    side        = "right", -- "right" | "left"
    auto_close  = true,    -- close the window when kimchi-code exits
    env         = {},      -- extra environment variables, e.g. { NO_COLOR = "1" }
  },

  keymaps = {
    toggle           = "<leader>kc", -- open / focus / hide the terminal
    new_session      = "<leader>kn", -- start a fresh session
    continue_session = "<leader>kr", -- continue the last session
    attach_file      = "<leader>kf", -- attach current file as @mention
    attach_selection = "<leader>ks", -- attach visual selection as @mention
  },

  log_level = "info", -- "trace" | "debug" | "info" | "warn" | "error"
})
```

To disable a keymap, set it to `false`:

```lua
keymaps = {
  new_session = false, -- disable <leader>kn
}
```

## Commands

| Command | Description |
|---------|-------------|
| `:KimchiToggle` | Smart toggle: spawn → show → focus → hide (process stays alive) |
| `:KimchiOpen` | Open or focus the terminal (alias: `:KimchiStart`) |
| `:KimchiStop` | Close and kill the terminal process |
| `:KimchiNew` | Start a fresh session (kills existing terminal first) |
| `:KimchiContinue` | Continue the last session with `--continue` flag |
| `:KimchiAttachFile` | Send current file (or explorer selection) as `@/path/to/file ` |
| `:KimchiAttachSelection` | Send last visual selection as `@/path/to/file:32-43 ` |

## Usage

### Open the terminal

```
<leader>kc   — toggle open/closed
```

The terminal opens as a vertical split on the right. It enters insert mode
automatically so you can type straight away.

Pressing `<leader>kc` again from inside the terminal hides it — the
`kimchi-code` process keeps running in the background. Press it again to
bring it back.

Press `<Esc>` to leave terminal mode without hiding the window (local to the
kimchi buffer only).

### Session management

```
<leader>kn   — start a new session (kills existing terminal)
<leader>kr   — continue the last session
```

Alternatively, set `binary_args = { "--continue" }` in your config to always
resume the previous session automatically.

### Attach context

While editing a file, press `<leader>kf` to paste `@/abs/path/to/file ` into
the kimchi prompt. The terminal opens and enters insert mode so you can add
a message and hit Enter.

For a specific range, visually select the lines first, then press `<leader>ks`.
This pastes `@/path/to/file:32-43 ` — kimchi reads the file and line range
itself.

#### File explorer integration

When used from a file explorer window, `:KimchiAttachFile` supports:

- **neo-tree** — attaches the file under cursor (or selected files in visual mode)
- **oil.nvim** — attaches the entry under cursor (or selected entries in visual mode)
- **netrw** — attaches marked files, or the file under cursor

If not in a supported explorer, the current buffer's file is attached.

## Tips

- The terminal window respects `terminal.width_ratio` on every open, so
  resizing Neovim and toggling re-sizes the split automatically.
- Pass `--no-extensions` via `binary_args` to inherit Neovim's background color:
  ```lua
  binary_args = { "--no-extensions" },
  ```
