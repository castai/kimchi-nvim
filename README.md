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
    { "<leader>kd", "<cmd>KimchiSendDiagnostics<cr>", desc = "Send diagnostics to Kimchi" },
    { "<leader>kD", "<cmd>KimchiSendDiagnostics!<cr>", desc = "Send workspace diagnostics to Kimchi" },
    { "<leader>kp", "<cmd>KimchiPickDiagnostics<cr>", desc = "Pick diagnostics to send to Kimchi" },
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

  diagnostics = {
    severity  = "error",                 -- minimum severity to send: "error" | "warn" | "info" | "hint"
    prompt    = "Fix these diagnostics", -- instruction line prepended to the payload
    max_items = 50,                      -- max diagnostics per payload; 0 = unlimited
  },

  keymaps = {
    toggle           = "<leader>kc", -- open / focus / hide the terminal
    new_session      = "<leader>kn", -- start a fresh session
    continue_session = "<leader>kr", -- continue the last session
    attach_file      = "<leader>kf", -- attach current file as @mention
    attach_selection = "<leader>ks", -- attach visual selection as @mention
    send_diagnostics           = "<leader>kd", -- send current-buffer diagnostics
    send_workspace_diagnostics = "<leader>kD", -- send workspace diagnostics
    pick_diagnostics           = "<leader>kp", -- pick diagnostics to send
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
| `:KimchiSendDiagnostics` | Send current-buffer diagnostics to the kimchi prompt (`!` = workspace) |
| `:KimchiPickDiagnostics` | Pick diagnostics from a searchable list, then send (`!` = workspace) |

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

### Send diagnostics

```
<leader>kd   — send this file's diagnostics to the kimchi prompt
<leader>kD   — send workspace-wide diagnostics
<leader>kp   — pick diagnostics from a searchable list, then send
```

Both commands use `textDocument/diagnostic` for the current buffer and
`workspace/diagnostic` for the workspace when a client supports these
LSP 3.17 pull requests. Other clients use their own published Neovim
LSP diagnostic namespace. This includes gopls. The commands do not use
diagnostics from unrelated Neovim diagnostic namespaces.

Pull requests return diagnostics reported by the server. Native fallback
results use diagnostics that the server published to Neovim for buffers
that the client serves. They may not include unopened files. Direct LSP request errors are
reported. An unsupported pull request uses the native fallback without an
error notification.

Use the command without `!` for the current buffer. Use `!` for workspace
scope. A real gopls integration check retrieved the actual server error:
`undefined: kimchiMissingFunction`.

The payload is pasted into the kimchi prompt as one multi-line bracketed
paste — it is **not** submitted. Review it, add context if you want, then
press Enter. Example payload:

```
Fix these diagnostics in @/Users/me/proj/lua/foo.lua:10-42 :

1. line 10 [ERROR] (lua_ls): Undefined global `foo`
2. line 42 [WARN] (lua_ls): Unused local `bar`
```

Each file gets one `@/abs/path:first-last` mention covering its diagnostic
range, so kimchi can read the file directly. Only errors are sent by
default — set `diagnostics.severity = "warn"` to include warnings. With more
than `diagnostics.max_items` (default 50) diagnostics, the payload is
truncated and says so.

The picker (`:KimchiPickDiagnostics`, `<leader>kp`) lists diagnostics of all
severities. It uses `vim.ui.select`, so your picker plugin (Telescope,
fzf-lua, dressing.nvim, snacks) styles the list automatically.
`vim.ui.select` is single-select: each pick is added to the selection and
the list re-opens without the picked item. Press `Esc` to end the loop — the
accumulated selection is pasted into the kimchi prompt. Cancelling with zero
picks sends nothing. `!` requests workspace candidates.
`:KimchiPickDiagnostics!` has no default keymap.

#### Verifying diagnostics delivery (manual)

Terminal mode can't be engaged under `--headless`, so verify by hand in a
real session with a running LSP server:

1. Open a file with at least one error, press `<leader>kd`. Expect the
   multi-line payload pasted into the prompt as **one unsubmitted message** —
   no early submit, no mangled lines — with the terminal focused and in
   insert mode.
2. In a file with no diagnostics, run `:KimchiSendDiagnostics`. Expect a
   warn notify and **no** terminal spawn.
3. Press `<leader>kD`. Each entry must have its file path and line number.
   Native fallback results cover the diagnostics that Neovim published.
4. Press `<leader>kp`. Pick one item; the list re-opens without it. Pick a
   second item, then press `Esc`. Expect a payload with exactly those two
   entries.
5. Press `<leader>kp`, then `Esc` immediately. Expect an info notify and no
   payload.
6. Set `diagnostics = { max_items = 2 }`, run `:KimchiSendDiagnostics` in a
   file with 3+ errors. Expect 2 entries plus the `(showing 2 of N …)` line,
   and an info notify with the counts.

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

These run headlessly and confirm the plugin loads, the diagnostics feature
works, and the fix is present in source (they do **not** exercise terminal
mode):

```sh
# Plugin loads without error (kimchi is a directory module, hence ?/init.lua).
# Headless print() goes to stderr, hence the 2>&1 redirect:
nvim --headless --clean \
  +'lua package.path="./lua/?.lua;./lua/?/init.lua;"..package.path; require("kimchi").setup{}; print("LOAD_OK")' \
  +qa 2>&1 | grep -q LOAD_OK

# Diagnostics config validates (valid values merge, invalid severity asserts):
nvim --headless --clean \
  +'lua package.path="./lua/?.lua;./lua/?/init.lua;"..package.path; local ok=require("kimchi.config").apply({diagnostics={severity="warn",max_items=10}}); assert(ok.diagnostics.severity=="warn","MERGE_FAIL"); assert(not pcall(require("kimchi.config").apply,{diagnostics={severity="fatal"}}),"ASSERT_FAIL"); print("DIAG_CONFIG_OK")' \
  +qa 2>&1 | grep -q DIAG_CONFIG_OK

# Diagnostics payload builder: severity filter, exact payload string, and
# max_items truncation (the expected mention path is read from the buffer so
# symlinked /tmp on macOS does not break the comparison):
nvim --headless --clean \
  +'lua package.path="./lua/?.lua;./lua/?/init.lua;"..package.path; vim.cmd("new"); local b=vim.api.nvim_get_current_buf(); vim.api.nvim_buf_set_name(b,"/tmp/kimchi_test.lua"); local name=vim.api.nvim_buf_get_name(b); local client={id=1,name="lua_ls",supports_method=function() return true end,request=function(_,_,_,handler) handler(nil,{kind="full",items={{severity=1,source="lua_ls",message="Undefined global `foo`",range={start={line=9},["end"]={line=9}}},{severity=2,source="lua_ls",message="Unused local `bar`",range={start={line=41},["end"]={line=41}}},{severity=4,source="lua_ls",message="just a hint",range={start={line=60},["end"]={line=60}}}}}) return 1 end}; vim.lsp.get_clients=function() return {client} end; local d=require("kimchi.diagnostics"); d.request("buffer","warn",function(recs,errors) assert(#errors==0,"LSP_FAIL"); assert(#recs==2,"FILTER_FAIL"); local payload=d.build_payload(recs,{prompt="Fix these diagnostics",max_items=0}); local expected="Fix these diagnostics in @"..name..":10-42 :\n\n1. line 10 [ERROR] (lua_ls): Undefined global `foo`\n2. line 42 [WARN] (lua_ls): Unused local `bar`"; assert(payload==expected,"PAYLOAD_FAIL: "..payload); local p2,s2,t2=d.build_payload(recs,{prompt="Fix these diagnostics",max_items=1}); assert(s2==1 and t2==2,"TRUNC_COUNT_FAIL"); assert(p2:find("showing 1 of 2",1,true),"TRUNC_LINE_FAIL"); print("DIAG_PAYLOAD_OK") end)' \
  +qa 2>&1 | grep -q DIAG_PAYLOAD_OK

# Commands register with bang variants, the empty-diagnostics path does not
# spawn the terminal, and setup() creates 8 normal-mode Kimchi keymaps
# (5 existing + 3 new):
nvim --headless --clean \
  +'lua package.path="./lua/?.lua;./lua/?/init.lua;"..package.path; require("kimchi").setup{}; local cmds=vim.api.nvim_get_commands({}); assert(cmds["KimchiSendDiagnostics"] and cmds["KimchiPickDiagnostics"],"CMD_FAIL"); vim.cmd("KimchiSendDiagnostics"); vim.cmd("KimchiSendDiagnostics!"); vim.cmd("KimchiPickDiagnostics!"); assert(not require("kimchi.terminal").is_running(),"SPAWN_FAIL"); local n=0; for _,m in ipairs(vim.api.nvim_get_keymap("n")) do if m.desc and m.desc:sub(1,7)=="Kimchi:" then n=n+1 end end; assert(n==8,"KEYMAP_FAIL: "..n); print("DIAG_WIRING_OK")' \
  +qa 2>&1 | grep -q DIAG_WIRING_OK

# Push-only LSP clients (for example gopls) use native LSP diagnostics.
# Diagnostics from unrelated plugin namespaces must not appear:
nvim --headless --clean \
  +'lua package.path="./lua/?.lua;./lua/?/init.lua;"..package.path; local b=vim.api.nvim_get_current_buf(); local client={id=1,name="gopls",supports_method=function() return false end}; vim.lsp.get_clients=function() return {client} end; vim.lsp.get_client_by_id=function() return client end; local ns=vim.lsp.diagnostic.get_namespace(1,false); vim.diagnostic.set(ns,b,{{lnum=0,col=0,severity=1,source="gopls",message="real gopls error"}}); vim.diagnostic.set(vim.api.nvim_create_namespace("other-plugin"),b,{{lnum=2,col=0,severity=1,source="other",message="DO NOT SEND"}}); require("kimchi.diagnostics").request("buffer","error",function(records) assert(#records==1 and records[1].message=="real gopls error","NATIVE_LSP_FAIL: "..vim.inspect(records)); assert(records[1].source=="gopls","NATIVE_SOURCE_FAIL"); print("NATIVE_LSP_OK") end)' \
  +qa 2>&1 | grep -q NATIVE_LSP_OK

# TermLeave handling is present in source:
grep -q TermLeave lua/kimchi/terminal.lua
```
