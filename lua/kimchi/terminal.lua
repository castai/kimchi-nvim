---@brief Manages the kimchi-code terminal window.
--- Spawns `kimchi-code` in a right vertical split.
--- Adapted from claudecode.nvim's native terminal provider.
---@module 'kimchi.terminal'
local M = {}

local logger = require("kimchi.logger")

local state = {
  bufnr = nil, -- terminal buffer (kept alive while process runs)
  winid = nil, -- current window showing the buffer (nil when hidden)
  jobid = nil, -- termopen job id
}

-- =============================================================================
-- Internal helpers
-- =============================================================================

local function cleanup()
  state.bufnr = nil
  state.winid = nil
  state.jobid = nil
end

--- True if the terminal process is running (buffer alive), regardless of visibility.
local function is_valid()
  if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
    cleanup()
    return false
  end
  -- Recover lost window reference
  if not state.winid or not vim.api.nvim_win_is_valid(state.winid) then
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_buf(win) == state.bufnr then
        state.winid = win
        return true
      end
    end
    state.winid = nil -- hidden but buffer (and job) still alive
  end
  return true
end

--- True if the terminal buffer is currently shown in a window.
local function is_visible()
  if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
    return false
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == state.bufnr then
      state.winid = win
      return true
    end
  end
  state.winid = nil
  return false
end

--- Apply cosmetic window options (no line numbers, no gutter).
local function apply_win_opts(win)
  vim.api.nvim_set_option_value("number", false, { win = win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = win })
  vim.api.nvim_set_option_value("foldcolumn", "0", { win = win })
end

--- Pin the terminal window's view to the bottom (the active prompt).
---
--- Root cause of the "terminal jumps to the top on leave" bug: Neovim only
--- tails (follows) terminal output while in Terminal mode with the cursor on
--- the last line (`:help terminal`). The terminal buffer's normal-mode cursor
--- is NOT kept in sync with the streaming terminal cursor — it stays at its
--- creation position near line 1 (the top of the buffer). When the user leaves
--- terminal mode (e.g. by clicking another window or pressing <Esc>), tailing
--- stops and the window snaps to that stale normal-mode cursor, producing the
--- reported upward jump toward the top.
---
--- This helper moves the normal-mode cursor to the last line (`G` also scrolls
--- so that line is visible at the bottom), restoring the pinned-to-prompt view.
--- It is idempotent, so it is safe to call from the TermLeave autocommand below.
local function pin_to_bottom(winid)
  if not winid or not vim.api.nvim_win_is_valid(winid) then
    return
  end
  pcall(vim.api.nvim_win_call, winid, function()
    vim.cmd("normal! G")
  end)
end

--- Install a buffer-local autocommand that keeps the terminal window pinned to
--- the bottom when the user leaves terminal mode — e.g. by clicking another
--- window or pressing <Esc> (mapped to <C-\><C-n>). See `pin_to_bottom` for the
--- root cause. `TermLeave` fires precisely when terminal mode is exited, which
--- is exactly when tailing stops and the view would otherwise jump to the top,
--- so it is the surgical signal for the bug. It is deliberately scoped to the
--- leave-from-terminal-mode path only: it does NOT fire on a normal-mode window
--- switch, so intentional scroll-up reading of terminal history is preserved.
local function setup_leave_autocmds(bufnr)
  local group = vim.api.nvim_create_augroup("KimchiTermPin", { clear = true })
  vim.api.nvim_create_autocmd("TermLeave", {
    group = group,
    buffer = bufnr,
    callback = function()
      pin_to_bottom(state.winid)
    end,
    desc = "Pin kimchi terminal to the bottom when leaving terminal mode.",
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

--- Spawn a new kimchi-code process in a new split.
local function spawn(cfg)
  local new_win, original_win = open_split(cfg)

  -- Build argv
  local cmd = { cfg.binary_path or "kimchi-code" }
  for _, arg in ipairs(cfg.binary_args or {}) do
    cmd[#cmd + 1] = arg
  end

  local term_opts = {
    cwd = cfg.cwd, -- nil = inherit Neovim's cwd
    on_exit = function(jid, _, _)
      vim.schedule(function()
        if jid ~= state.jobid then
          return
        end
        logger.debug("terminal", "kimchi-code exited")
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
    vim.notify("[Kimchi] Failed to spawn kimchi-code", vim.log.levels.ERROR)
    pcall(vim.api.nvim_win_close, new_win, true)
    vim.api.nvim_set_current_win(original_win)
    cleanup()
    return false
  end

  state.winid = new_win
  state.bufnr = vim.api.nvim_get_current_buf()
  -- Keep buffer alive even when the window is closed (hidden terminal pattern)
  vim.bo[state.bufnr].bufhidden = "hide"

  -- <Esc> exits terminal mode to normal mode (buffer-local, won't affect other terminals)
  vim.keymap.set("t", "<Esc>", "<C-\\><C-n>", { buffer = state.bufnr, silent = true })

  apply_win_opts(new_win)
  -- Keep the terminal pinned to the bottom (active prompt) when the user
  -- leaves terminal mode, e.g. by clicking another window. See pin_to_bottom.
  setup_leave_autocmds(state.bufnr)
  vim.cmd("startinsert")
  return true
end

--- Re-display an existing (hidden) terminal buffer in a new split.
local function show(cfg)
  if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
    return false
  end
  local original = vim.api.nvim_get_current_win()
  local width = math.floor(vim.o.columns * (cfg.width_ratio or 0.35))
  local placement = (cfg.side == "left") and "topleft " or "botright "
  vim.cmd(placement .. width .. "vsplit")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, state.bufnr)
  state.winid = win
  apply_win_opts(win)
  vim.cmd("startinsert")
  return true
end

--- Hide the terminal window while keeping the process running.
local function hide()
  if state.winid and vim.api.nvim_win_is_valid(state.winid) then
    -- close=false so the buffer (and job) stay alive
    vim.api.nvim_win_close(state.winid, false)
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

return M
