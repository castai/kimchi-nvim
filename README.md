# kimchi.nvim

Neovim integration for [kimchi](https://kimchi.dev) — an AI coding assistant.

Spawns `kimchi` in a native terminal split so you get the full interactive TUI
(streaming responses, `/model`, `/clear`, slash commands, tool call indicators) while
staying inside Neovim.

## Requirements

- Neovim >= 0.8.0
- [`kimchi`](https://kimchi.dev) installed and on `$PATH`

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
  -- Path to the kimchi binary
  binary_path = "kimchi",

  -- Extra CLI arguments passed on every spawn.
  -- e.g. {"--continue"} to resume the previous session automatically.
  binary_args = {},

  terminal = {
    width_ratio = 0.35,    -- fraction of total columns (default: 35%)
    side        = "right", -- "right" | "left"
    auto_close  = true,    -- close the window when kimchi exits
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
`kimchi` process keeps running in the background. Press it again to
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

> **Note:** the `@mention` is delivered as a literal paste (bracketed paste),
> so no `@`-completion popup appears in the kimchi prompt — the mention is
> inserted as literal text with the cursor ready to type. This applies to
> both `<leader>kf` and `<leader>ks`, and to the explorer-attach path.

For a specific range, visually select the lines first, then press `<leader>ks`.
This pastes `@/path/to/file:32-43 ` — kimchi reads the file and line range
itself.

#### File explorer integration

When used from a file explorer window, `:KimchiAttachFile` supports:

- **neo-tree** — attaches the file under cursor (or selected files in visual mode)
- **oil.nvim** — attaches the entry under cursor (or selected entries in visual mode)
- **netrw** — attaches marked files, or the file under cursor

If not in a supported explorer, the current buffer's file is attached.

#### Verifying literal-paste delivery (manual)

Terminal mode can't be engaged under `--headless`, so verify by hand:

1. In a normal file buffer, press `<leader>kf` — expect `@/abs/path` inserted
   literally with **no** completion popup; cursor ready to type a message.
2. Visually select lines, then press `<leader>ks` — expect `@/path:start-end`
   inserted literally with **no** popup.
3. From neo-tree (or oil/netrw), press `<leader>kf` — expect the selected file
   attached literally with **no** popup (no regression of the explorer path).

## Tips

- The terminal window respects `terminal.width_ratio` on every open, so
  resizing Neovim and toggling re-sizes the split automatically.
- Pass `--no-extensions` via `binary_args` to inherit Neovim's background color:
  ```lua
  binary_args = { "--no-extensions" },
  ```

## Troubleshooting

### The terminal window jumps to the top when I click another window

**Root cause.** Neovim only tails (follows) terminal output while you are in
Terminal mode *with the cursor on the last line* (`:help terminal`). The
terminal buffer's normal-mode cursor is **not** kept in sync with the
streaming terminal cursor — it stays at its creation position near line 1 (the
top of the buffer). When you leave terminal mode (by clicking another window or
pressing `<Esc>`), tailing stops and the window snaps to that stale
normal-mode cursor, producing the reported upward scroll/jump toward the top.
Before this fix, kimchi.nvim had no pin-to-bottom handling on leave, so the jump
was unprevented.

**The fix.** kimchi.nvim now installs a buffer-local `TermLeave` autocommand
(see `lua/kimchi/terminal.lua`, `setup_leave_autocmds`) that pins the terminal
window to the bottom — the active prompt — whenever you leave terminal mode.
It is deliberately scoped to the *leave-from-terminal-mode* path only: it does
**not** fire on a normal-mode window switch, so you can still scroll up in
normal mode to read terminal history without being yanked back down.

#### Manual repro + verification checklist

Run this in a real (non-headless) Neovim session — terminal mode cannot be
engaged under `nvim --headless`, so the click-away path must be verified
interactively.

**A. Reproduce the original symptom is fixed (click-away no longer jumps):**

1. Open Neovim with at least one editor buffer (e.g. `nvim some_file.txt`).
2. Run `:KimchiToggle` (or your `<leader>kc` keymap) to open the kimchi
   terminal. It enters insert (terminal) mode automatically.
3. Type a message that produces enough output to scroll the terminal — e.g.
   ask it to print a long list — so the active prompt is below the fold.
4. While the terminal is focused and in terminal mode, **click another
   window** with the mouse (or press `<C-w>` to move to another split).
5. **Expected (after fix):** the kimchi terminal window stays pinned at the
   bottom — the active prompt remains visible. There is **no upward jump**
   toward the top of the buffer.
   - (Before the fix, the view would jump to ~line 1, the top of the buffer.)

**B. No-regression walkthrough — each should still land at the bottom:**

6. `:KimchiToggle` to hide the terminal, then `:KimchiToggle` again to show
   it. The cursor/view lands at the active prompt (bottom).
7. `:KimchiOpen` (or `:KimchiStart`) to focus an already-running terminal.
   Lands at the bottom.
8. From terminal mode, press `<Esc>` (exits to normal mode), then re-enter
   the terminal (click it / `:KimchiOpen`). The view is at the bottom, and
   scrolling up to read history is not forcibly reset.
9. Re-enter the terminal and type again — output continues to tail to the
   bottom as before.

**C. If the jump still happens (TermLeave not firing on click):**

This can occur if your mouse config enables terminal mouse passthrough
(`:set mouse=` is empty, or a terminal program captures the click), so the
click is consumed without exiting terminal mode and `TermLeave` never fires.
To confirm `TermLeave` is the active signal:

10. With the kimchi terminal focused in terminal mode, run
    `:au KimchiTermPin` — you should see the buffer-local `TermLeave`
    autocommand listed.
11. Run `:messages` after a click-away; if the jump persists, verify terminal
    mode is actually being exited on click (`:set mouse+=a` is the usual fix
    so Neovim itself handles the window switch and exits terminal mode).

### Quick automated checks

These run headlessly and confirm the plugin loads and the fix is present in
source (they do **not** exercise terminal mode):

```sh
# Plugin loads without error (kimchi is a directory module, hence ?/init.lua):
nvim --headless --clean \
  +'lua package.path="./lua/?.lua;./lua/?/init.lua;"..package.path; require("kimchi").setup{}; print("LOAD_OK")' \
  +qa | grep -q LOAD_OK

# TermLeave handling is present in source:
grep -q TermLeave lua/kimchi/terminal.lua
```
