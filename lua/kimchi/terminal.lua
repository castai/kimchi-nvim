---@brief Manages the kimchi terminal window.
--- Spawns `kimchi` in a right vertical split.
--- Adapted from claudecode.nvim's native terminal provider.
---@module 'kimchi.terminal'
local M = {}

local logger = require("kimchi.logger")

local state = {
  bufnr = nil, -- terminal buffer (kept alive while process runs)
  winid = nil, -- current window showing the buffer (nil when hidden)
  jobid = nil, -- termopen job id
  spawning = false, -- true while spawn() is in progress (prevents re-entry)
}

-- =============================================================================
-- Internal helpers
-- =============================================================================

-- Augroup handle: created lazily in spawn(), cleared in cleanup().
-- Not created at module load so that reloading the module does not wipe
-- autocmds that belong to a live terminal session.
local augroup = nil

local function ensure_augroup()
  if not augroup then
    augroup = vim.api.nvim_create_augroup("KimchiTerminal", { clear = true })
  end
  return augroup
end

local function cleanup()
  state.bufnr = nil
  state.winid = nil
  state.jobid = nil
  state.spawning = false
  -- Clear the per-session autocmds (WinClosed, TermClose)
  if augroup then
    pcall(vim.api.nvim_clear_autocmds, { group = augroup })
  end
  -- Clear the TermLeave pin group created in setup_leave_autocmds()
  pcall(vim.api.nvim_del_augroup_by_name, "KimchiTermPin")
end

--- Scan windows once and return (valid, visible).
--- - valid:   the terminal buffer is alive (process may still run even when hidden)
--- - visible: the buffer is currently shown in at least one window
--- Also keeps state.winid in sync as a side-effect.
local function get_terminal_state()
  if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
    cleanup()
    return false, false
  end
  -- Single window-list pass: check winid first (fast path), then scan all.
  if state.winid and vim.api.nvim_win_is_valid(state.winid)
      and vim.api.nvim_win_get_buf(state.winid) == state.bufnr then
    return true, true
  end
  -- winid stale or nil — scan all windows
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_buf(win) == state.bufnr then
      state.winid = win
      return true, true
    end
  end
  state.winid = nil -- buffer alive but hidden
  return true, false
end

--- Convenience wrappers used by callers that only need one bit.
local function is_valid()
  local valid, _ = get_terminal_state()
  return valid
end

local function is_visible()
  local _, visible = get_terminal_state()
  return visible
end

--- Apply cosmetic window options (no line numbers, no gutter).
local function apply_win_opts(win)
  vim.api.nvim_set_option_value("number", false, { win = win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = win })
  vim.api.nvim_set_option_value("foldcolumn", "0", { win = win })
  vim.api.nvim_set_option_value("wrap", true, { win = win })
end

--- Pin the terminal window's view to the bottom (the active prompt).
---
--- Root cause of the "terminal jumps to top" bug: Neovim only tails terminal
--- output while in Terminal mode with the cursor on the last line (:help
--- terminal). The normal-mode cursor is NOT kept in sync with the streaming
--- PTY cursor, so it stays near line 1 (creation position). On TermLeave the
--- window snaps to that stale cursor, jumping to the top.
---
--- Fix: move the normal-mode cursor to the last buffer line via
--- nvim_win_set_cursor. This is a direct API call — no :normal!, no cmdline,
--- no keymap side-effects, no mode transitions. Safe to call from autocmds.
local function pin_to_bottom(winid)
  if not winid or not vim.api.nvim_win_is_valid(winid) then
    return
  end
  -- bufnr comes from state; guard in case it is nil during teardown
  local bufnr = state.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  -- nvim_win_set_cursor is 1-indexed; col 0 puts cursor at start of line
  pcall(vim.api.nvim_win_set_cursor, winid, { line_count, 0 })
end

--- Install buffer-local autocmds that keep the terminal window pinned to the
--- bottom during mode transitions:
---
---   TermLeave: fires when the user exits terminal mode (clicks another window,
---              presses <Esc>/<C-\><C-n>). At this point tailing stops and
---              Neovim would jump to the stale normal-mode cursor. We move it
---              to the last line first, so the jump lands at the prompt.
---
---   TermEnter: fires when re-entering terminal mode (pressing i/a in the
---              terminal window's normal mode). The normal-mode cursor may have
---              been left somewhere in history from a scroll; we move it back
---              to the last line before tailing resumes so the view starts
---              correctly at the prompt rather than mid-scroll.
local function setup_leave_autocmds(bufnr)
  local group = vim.api.nvim_create_augroup("KimchiTermPin", { clear = true })
  local function pin()
    pin_to_bottom(state.winid)
  end
  vim.api.nvim_create_autocmd({ "TermLeave", "TermEnter" }, {
    group = group,
    buffer = bufnr,
    callback = pin,
    desc = "Pin kimchi terminal cursor to last line on mode transition.",
  })
end

--- Open a new vertical split of the configured width.
--- Returns (new_winid, original_winid).
local function open_split(cfg)
  local original = vim.api.nvim_get_current_win()
  local width = math.floor(vim.o.columns * (cfg.width_ratio or 0.35))
  local placement = (cfg.side == "left") and "topleft " or "botright "
  vim.cmd(placement .. width .. "vsplit")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_call(win, function()
    vim.cmd("enew")
  end)
  return win, original
end

--- Spawn a new kimchi process in a new split.
local function spawn(cfg)
  -- Guard against double-spawn (e.g. rapid toggle calls)
  if state.spawning then
    logger.debug("terminal", "spawn already in progress, skipping")
    return false
  end
  state.spawning = true

  -- Check that the binary exists before opening a split
  local binary = cfg.binary_path or "kimchi"
  if vim.fn.executable(binary) ~= 1 then
    vim.notify(
      string.format("[Kimchi] '%s' not found on PATH. Install kimchi and try again.", binary),
      vim.log.levels.ERROR
    )
    state.spawning = false
    return false
  end

  local new_win, original_win = open_split(cfg)

  -- Apply window cosmetics BEFORE termopen so the PTY is sized against the
  -- actual display width (no signcolumn / foldcolumn columns). If these options
  -- are applied after termopen, the PTY receives fewer columns than Neovim
  -- later renders, causing output to wrap short and overlap on subsequent lines.
  apply_win_opts(new_win)

  -- Build argv
  local cmd = { binary }
  for _, arg in ipairs(cfg.binary_args or {}) do
    cmd[#cmd + 1] = arg
  end

  local term_opts = {
    cwd = cfg.cwd, -- nil = inherit Neovim's cwd
    -- on_exit is a safety net only: TermClose owns cleanup when the process
    -- exits normally. on_exit fires after TermClose, at which point state.jobid
    -- has already been zeroed by cleanup(), so the jid guard makes it a no-op
    -- in the normal path. It only does real work if TermClose was suppressed
    -- (e.g. by another plugin's `autocmd! TermClose`).
    on_exit = function(jid, _, _)
      vim.schedule(function()
        if jid ~= state.jobid then
          -- TermClose already ran cleanup(); nothing left to do.
          return
        end
        logger.debug("terminal", "kimchi exited (on_exit fallback — TermClose did not fire)")
        local win = state.winid
        local buf = state.bufnr
        cleanup()
        if cfg.auto_close ~= false then
          if win and vim.api.nvim_win_is_valid(win) then
            pcall(vim.api.nvim_win_close, win, true)
          elseif buf and vim.api.nvim_buf_is_valid(buf) then
            pcall(vim.api.nvim_buf_delete, buf, { force = true })
          end
        end
      end)
    end,
  }
  -- Only pass env when non-empty; an empty table {} is a list, not a dict,
  -- and termopen rejects it with E475.
  if cfg.env and next(cfg.env) then
    term_opts.env = cfg.env
  end

  state.jobid = vim.fn.termopen(cmd, term_opts)

  if not state.jobid or state.jobid <= 0 then
    vim.notify("[Kimchi] Failed to spawn kimchi", vim.log.levels.ERROR)
    pcall(vim.api.nvim_win_close, new_win, true)
    vim.api.nvim_set_current_win(original_win)
    cleanup() -- also resets state.spawning
    return false
  end

  state.spawning = false

  state.winid = new_win
  state.bufnr = vim.api.nvim_get_current_buf()
  -- Keep buffer alive even when the window is closed (hidden terminal pattern)
  vim.bo[state.bufnr].bufhidden = "hide"

  -- Configurable escape key: exits terminal mode to normal mode (buffer-local)
  local escape = cfg.escape
  if escape ~= false and escape ~= nil then
    local key = type(escape) == "string" and escape or "<Esc>"
    vim.keymap.set("t", key, "<C-\\><C-n>", { buffer = state.bufnr, silent = true })
  end

  -- Track external window close (e.g. user :q) — clear winid but keep process alive
  vim.api.nvim_create_autocmd("WinClosed", {
    group = ensure_augroup(),
    pattern = tostring(new_win),
    callback = function()
      if state.winid and tostring(state.winid) == tostring(new_win) then
        state.winid = nil
      end
    end,
    desc = "Clear kimchi winid on external window close",
  })

  -- Track terminal process exit via TermClose — full cleanup
  vim.api.nvim_create_autocmd("TermClose", {
    group = ensure_augroup(),
    buffer = state.bufnr,
    callback = function()
      logger.debug("terminal", "TermClose fired")
      local win = state.winid
      local buf = state.bufnr
      cleanup()
      if cfg.auto_close ~= false then
        if win and vim.api.nvim_win_is_valid(win) then
          pcall(vim.api.nvim_win_close, win, true)
        elseif buf and vim.api.nvim_buf_is_valid(buf) then
          pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
      end
    end,
    desc = "Clean up kimchi state on terminal process exit",
  })

  -- autocmds and pin must be set up after state.bufnr is assigned
  setup_leave_autocmds(state.bufnr)
  -- Pin cursor to last line before entering terminal mode so Neovim starts
  -- tailing from the correct position (the prompt), not from line 1.
  pin_to_bottom(new_win)
  vim.cmd("startinsert")
  return true
end

--- Re-display an existing (hidden) terminal buffer in a new split.
local function show(cfg)
  if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
    return false
  end
  local width = math.floor(vim.o.columns * (cfg.width_ratio or 0.35))
  local placement = (cfg.side == "left") and "topleft " or "botright "
  vim.cmd(placement .. width .. "vsplit")
  local win = vim.api.nvim_get_current_win()
  -- Apply window cosmetics BEFORE setting the buffer so the display width is
  -- correct when Neovim resizes the PTY to the newly-opened window.
  apply_win_opts(win)
  vim.api.nvim_win_set_buf(win, state.bufnr)
  state.winid = win
  -- Pin cursor to last line so we re-enter tailing at the prompt, not mid-scroll.
  pin_to_bottom(win)
  vim.cmd("startinsert")
  return true
end

--- Hide the terminal window while keeping the process running.
local function hide()
  if state.winid and vim.api.nvim_win_is_valid(state.winid) then
    -- close=false so the buffer (and job) stay alive
    pcall(vim.api.nvim_win_close, state.winid, false)
  end
  state.winid = nil
end

-- =============================================================================
-- Public API
-- =============================================================================

--- Open the kimchi terminal, or focus/show it if already running.
---@param cfg table Effective terminal config
function M.open(cfg)
  if is_valid() then
    if is_visible() then
      -- Already on screen — just focus it
      if state.winid and vim.api.nvim_win_is_valid(state.winid) then
        vim.api.nvim_set_current_win(state.winid)
        vim.cmd("startinsert")
      end
    else
      show(cfg)
    end
  else
    spawn(cfg)
  end
end

--- Close and kill the kimchi terminal entirely.
function M.close()
  if is_valid() then
    if state.winid and vim.api.nvim_win_is_valid(state.winid) then
      pcall(vim.api.nvim_win_close, state.winid, true)
    elseif state.bufnr and vim.api.nvim_buf_is_valid(state.bufnr) then
      pcall(vim.api.nvim_buf_delete, state.bufnr, { force = true })
    end
    cleanup()
  end
end

--- Smart toggle:
---   - Not running        → spawn
---   - Running but hidden → show and focus
---   - Visible            → hide (process keeps running)
---@param cfg table Effective terminal config
function M.toggle(cfg)
  if is_valid() then
    if is_visible() then
      hide() -- visible → always hide
    else
      show(cfg) -- hidden → show and focus
    end
  else
    spawn(cfg) -- not running → spawn
  end
end

--- Send raw text to the terminal's stdin (e.g. `@/path/to/file `).
--- Does nothing if no process is running.
---@param text string
--- Send text to the kimchi terminal's PTY.
---
--- @param text string The payload to send.
--- @param paste? boolean When true, wrap `text` in bracketed-paste escape
---   sequences (ESC[200~ … ESC[201~) so the kimchi CLI treats it as pasted/
---   literal text rather than interactive keystrokes. This bypasses the CLI's
---   @-mention file-completion popup, which fires whenever `@` is received as
---   interactive input (confirmed: the CLI honors bracketed paste, so a pasted
---   `@` does NOT open the popup). Default `nil`/`false` = today's behavior
---   (raw chansend), which is backward compatible with existing callers.
function M.send(text, paste)
  if state.jobid and state.jobid > 0 then
    local payload = text
    if paste then
      payload = "\27[200~" .. text .. "\27[201~"
    end
    vim.fn.chansend(state.jobid, payload)
  end
end

--- Focus the terminal window and enter insert (terminal) mode.
--- Opens/shows the terminal first if needed.
---@param cfg table Effective terminal config
function M.focus(cfg)
  if is_valid() then
    if not is_visible() then
      show(cfg)
    end
    if state.winid and vim.api.nvim_win_is_valid(state.winid) then
      vim.api.nvim_set_current_win(state.winid)
      vim.cmd("startinsert")
    end
  else
    spawn(cfg)
  end
end

--- Return true if the terminal process is alive.
---@return boolean
function M.is_running()
  return is_valid()
end

--- Return the terminal buffer handle, or nil if not running.
---@return integer|nil
function M.get_bufnr()
  return is_valid() and state.bufnr or nil
end

--- Return true if the terminal window is currently visible.
---@return boolean
function M.is_visible()
  return is_visible()
end

--- Resize the terminal window to match the configured width_ratio.
--- Does nothing if the terminal is not visible.
---@param cfg table Effective terminal config (needs width_ratio)
function M.resize(cfg)
  if not is_visible() then
    return
  end
  if state.winid and vim.api.nvim_win_is_valid(state.winid) then
    local width = math.floor(vim.o.columns * (cfg.width_ratio or 0.35))
    vim.api.nvim_win_set_width(state.winid, width)
  end
end

return M
