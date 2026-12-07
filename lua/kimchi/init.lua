---@brief kimchi.nvim — Neovim integration for kimchi.
--- Public API: setup().
---@module 'kimchi'
local M = {}

local logger = require("kimchi.logger")

---@class KimchiState
---@field config KimchiConfig|nil Resolved configuration after setup()
---@field initialized boolean Whether setup() has been called

---@type KimchiState
M.state = {
  config = nil,
  initialized = false,
}

--- Build the effective terminal config from M.state.config.
---@param extra_args string[]|nil Additional CLI args to append
---@return table cfg Merged terminal config with binary_path, binary_args, and escape
local function term_cfg(extra_args)
  local c = M.state.config
  local args = vim.deepcopy(c.binary_args or {})
  if extra_args then
    for _, a in ipairs(extra_args) do
      args[#args + 1] = a
    end
  end
  return vim.tbl_extend("force", c.terminal or {}, {
    binary_path = c.binary_path,
    binary_args = args,
    escape = c.keymaps and c.keymaps.escape,
  })
end

local function _create_commands()
  -- force=true: allow setup() to be called multiple times (lazy.nvim reload,
  -- :source, hot-patch) without raising E174 "Command already defined".
  -- Open / focus the kimchi terminal
  vim.api.nvim_create_user_command("KimchiOpen", function()
    require("kimchi.terminal").open(term_cfg())
  end, { desc = "Open kimchi terminal", force = true })

  -- Alias kept for muscle memory
  vim.api.nvim_create_user_command("KimchiStart", function()
    require("kimchi.terminal").open(term_cfg())
  end, { desc = "Open kimchi terminal", force = true })

  -- Close and kill the terminal
  vim.api.nvim_create_user_command("KimchiStop", function()
    require("kimchi.terminal").close()
  end, { desc = "Close kimchi terminal", force = true })

  -- Smart toggle (spawn / show / focus / hide)
  vim.api.nvim_create_user_command("KimchiToggle", function()
    require("kimchi.terminal").toggle(term_cfg())
  end, { desc = "Toggle kimchi terminal", force = true })

  -- Continue last session (kills existing terminal first)
  vim.api.nvim_create_user_command("KimchiContinue", function()
    local terminal = require("kimchi.terminal")
    terminal.close()
    terminal.open(term_cfg({ "--continue" }))
  end, { desc = "Continue last kimchi session", force = true })

  -- Start a fresh session (kills existing terminal first)
  vim.api.nvim_create_user_command("KimchiNew", function()
    local terminal = require("kimchi.terminal")
    terminal.close()
    terminal.open(term_cfg())
  end, { desc = "Start new kimchi session", force = true })
end

local function _create_context_commands()
  -- :KimchiAttachFile
  -- Opens the terminal (if not already open) and sends `@filepath ` to it,
  -- letting the user type a message before hitting Enter.
  vim.api.nvim_create_user_command("KimchiAttachFile", function()
    local integrations = require("kimchi.integrations")
    local terminal = require("kimchi.terminal")

    local files, _ = integrations.get_files_from_explorer()
    local paths = {}

    if files and #files > 0 then
      paths = files
    else
      local path = vim.fn.expand("%:p")
      if path == "" then
        vim.notify("[Kimchi] No file in current buffer", vim.log.levels.WARN)
        return
      end
      paths = { path }
    end

    -- Ensure terminal is open before sending
    if not terminal.is_running() then
      terminal.open(term_cfg())
    end

    for _, p in ipairs(paths) do
      terminal.send("@" .. p .. " ", true)
    end

    -- Focus terminal and enter insert mode so user can type immediately
    terminal.focus(term_cfg())
  end, { desc = "Send current file as @mention to kimchi terminal", force = true })

  -- :KimchiAttachSelection
  -- Sends the last visual selection as `@filepath:startline-endline ` — same
  -- format as file attach but with line range markers.
  vim.api.nvim_create_user_command("KimchiAttachSelection", function()
    local terminal = require("kimchi.terminal")
    local path = vim.fn.expand("%:p")
    if path == "" then
      vim.notify("[Kimchi] No file in current buffer", vim.log.levels.WARN)
      return
    end

    local start_pos = vim.fn.getpos("'<")
    local end_pos = vim.fn.getpos("'>")
    local start_line = start_pos[2]
    local end_line = end_pos[2]

    if start_line == 0 or end_line == 0 then
      vim.notify("[Kimchi] No visual selection found — make a selection first", vim.log.levels.WARN)
      return
    end

    if end_line < start_line then
      start_line, end_line = end_line, start_line
    end

    if not terminal.is_running() then
      terminal.open(term_cfg())
    end

    -- Send `@path:startline-endline ` — same @mention format as file attach
    terminal.send("@" .. path .. ":" .. start_line .. "-" .. end_line .. " ", true)

    -- Focus terminal and enter insert mode so user can type immediately
    terminal.focus(term_cfg())
  end, { desc = "Send visual selection as @mention to kimchi terminal", force = true })
end

local function _create_diagnostic_commands()
  -- :KimchiSendDiagnostics
  -- Sends diagnostics to the kimchi terminal as one multi-line paste.
  -- Default scope: current buffer. With ! : all buffers (workspace).
  -- Pastes and focuses the terminal; does not submit — the user presses Enter.
  vim.api.nvim_create_user_command("KimchiSendDiagnostics", function(opts)
    local scope = opts.bang and "workspace" or "buffer"
    require("kimchi.diagnostics").send(scope, term_cfg())
  end, { desc = "Send diagnostics to kimchi terminal (! = workspace)", bang = true, force = true })

  -- :KimchiPickDiagnostics
  -- Searchable list over diagnostics (vim.ui.select). Each pick is added to
  -- the selection and the list re-opens; Esc sends the accumulated selection.
  -- Default scope: current buffer. With ! : all buffers (workspace).
  vim.api.nvim_create_user_command("KimchiPickDiagnostics", function(opts)
    local scope = opts.bang and "workspace" or "buffer"
    require("kimchi.diagnostics").pick(scope, term_cfg())
  end, { desc = "Pick diagnostics to send to kimchi terminal (! = workspace)", bang = true, force = true })
end

local function _setup_keymaps(config)
  local keymaps = config.keymaps
  if not keymaps then
    return
  end
  if keymaps.toggle and keymaps.toggle ~= false then
    -- Normal mode: toggle directly
    vim.keymap.set("n", keymaps.toggle, "<cmd>KimchiToggle<cr>", {
      desc = "Kimchi: toggle terminal",
      silent = true,
    })
    -- Note: no terminal-mode mapping for toggle — registering a leader-prefixed
    -- keymap in 't' mode causes Neovim to wait `timeoutlen` ms on every Space
    -- (or whatever the leader key is) to check for the sequence, producing
    -- visible input lag. Use the escape key to exit terminal mode first, then
    -- toggle from normal mode.
  end
  if keymaps.new_session and keymaps.new_session ~= false then
    vim.keymap.set("n", keymaps.new_session, "<cmd>KimchiNew<cr>", {
      desc = "Kimchi: new session",
      silent = true,
    })
  end
  if keymaps.continue_session and keymaps.continue_session ~= false then
    vim.keymap.set("n", keymaps.continue_session, "<cmd>KimchiContinue<cr>", {
      desc = "Kimchi: continue last session",
      silent = true,
    })
  end
  if keymaps.attach_file and keymaps.attach_file ~= false then
    vim.keymap.set("n", keymaps.attach_file, "<cmd>KimchiAttachFile<cr>", {
      desc = "Kimchi: attach file to terminal",
      silent = true,
    })
    -- In visual mode, <Esc> exits visual mode first so Neovim commits the
    -- '</'> marks before the command reads them (mirrors KimchiAttachSelection fix)
    vim.keymap.set("v", keymaps.attach_file, "<Esc><cmd>KimchiAttachFile<cr>", {
      desc = "Kimchi: attach file to terminal",
      silent = true,
    })
  end
  if keymaps.attach_selection and keymaps.attach_selection ~= false then
    vim.keymap.set("n", keymaps.attach_selection, "<cmd>KimchiAttachSelection<cr>", {
      desc = "Kimchi: attach selection to terminal",
      silent = true,
    })
    -- In visual mode, <Esc> exits visual mode first so Neovim commits the
    -- '</'> marks before the command reads them via getpos("'<") / getpos("'>")
    vim.keymap.set("v", keymaps.attach_selection, "<Esc><cmd>KimchiAttachSelection<cr>", {
      desc = "Kimchi: attach selection to terminal",
      silent = true,
    })
  end
  if keymaps.send_diagnostics and keymaps.send_diagnostics ~= false then
    vim.keymap.set("n", keymaps.send_diagnostics, "<cmd>KimchiSendDiagnostics<cr>", {
      desc = "Kimchi: send buffer diagnostics to terminal",
      silent = true,
    })
  end
  if keymaps.send_workspace_diagnostics and keymaps.send_workspace_diagnostics ~= false then
    vim.keymap.set("n", keymaps.send_workspace_diagnostics, "<cmd>KimchiSendDiagnostics!<cr>", {
      desc = "Kimchi: send workspace diagnostics to terminal",
      silent = true,
    })
  end
  if keymaps.pick_diagnostics and keymaps.pick_diagnostics ~= false then
    vim.keymap.set("n", keymaps.pick_diagnostics, "<cmd>KimchiPickDiagnostics<cr>", {
      desc = "Kimchi: pick diagnostics to send to terminal",
      silent = true,
    })
  end
end

local function _create_file_commands()
  -- :KimchiOpenAgents
  -- Walk from the current buffer's directory upward to find the nearest
  -- AGENTS.md. Falls back to getcwd() when no file is open (e.g. [No Name]).
  -- If no AGENTS.md is found anywhere, creates one at cwd/AGENTS.md.
  -- Opens the file in a split.
  vim.api.nvim_create_user_command("KimchiOpenAgents", function()
    -- Start the walk from the buffer's own directory so the result is
    -- relative to the file being edited, not the shell CWD (which diverges
    -- when autochdir is on or per-tab CWDs are in use).
    local buf_file = vim.fn.expand("%:p")
    local start_dir = buf_file ~= "" and vim.fn.fnamemodify(buf_file, ":h") or vim.fn.getcwd()
    local cwd = vim.fn.getcwd() -- used as fallback creation target
    local path = nil

    -- Walk up the directory tree looking for AGENTS.md
    local dir = start_dir
    while true do
      local candidate = dir .. "/AGENTS.md"
      if vim.fn.filereadable(candidate) == 1 then
        path = candidate
        break
      end
      local parent = vim.fn.fnamemodify(dir, ":h")
      if parent == dir then
        break -- reached filesystem root
      end
      dir = parent
    end

    if not path then
      -- No AGENTS.md found — create one at cwd
      path = cwd .. "/AGENTS.md"
      local ok, err = pcall(function()
        local f = io.open(path, "w")
        if f then
          f:write("# Project Rules\n\n")
          f:write("Instructions for the Kimchi AI agent in this project.\n")
          f:close()
        else
          error("Could not create " .. path)
        end
      end)
      if not ok then
        vim.notify("[Kimchi] Failed to create AGENTS.md: " .. tostring(err), vim.log.levels.ERROR)
        return
      end
      vim.notify("[Kimchi] Created " .. path, vim.log.levels.INFO)
    end

    vim.cmd("split " .. vim.fn.fnameescape(path))
  end, { desc = "Open or create AGENTS.md for this project", force = true })

  -- :KimchiOpenConfig
  -- Open (or create) .kimchi/config.json in the project cwd.
  vim.api.nvim_create_user_command("KimchiOpenConfig", function()
    local cwd = vim.fn.getcwd()
    local kimchi_dir = cwd .. "/.kimchi"
    local config_path = kimchi_dir .. "/config.json"

    -- Create .kimchi/ dir if it doesn't exist
    if vim.fn.isdirectory(kimchi_dir) == 0 then
      local ok, err = pcall(vim.fn.mkdir, kimchi_dir, "p")
      if not ok then
        vim.notify("[Kimchi] Failed to create .kimchi/: " .. tostring(err), vim.log.levels.ERROR)
        return
      end
    end

    -- Create a stub config.json if it doesn't exist
    if vim.fn.filereadable(config_path) == 0 then
      local ok, err = pcall(function()
        local f = io.open(config_path, "w")
        if f then
          f:write("{\n}\n")
          f:close()
        else
          error("Could not create " .. config_path)
        end
      end)
      if not ok then
        vim.notify("[Kimchi] Failed to create .kimchi/config.json: " .. tostring(err), vim.log.levels.ERROR)
        return
      end
      vim.notify("[Kimchi] Created " .. config_path, vim.log.levels.INFO)
    end

    vim.cmd("split " .. vim.fn.fnameescape(config_path))
  end, { desc = "Open or create .kimchi/config.json for this project", force = true })
end

---Set up the plugin with user configuration.
---@param opts KimchiConfig|nil Optional config overrides (see kimchi.config for keys)
---@return table module The kimchi module
function M.setup(opts)
  opts = opts or {}
  local config = require("kimchi.config")
  M.state.config = config.apply(opts)
  logger.setup(M.state.config)

  _create_commands()
  _create_context_commands()
  _create_diagnostic_commands()
  _create_file_commands()
  _setup_keymaps(M.state.config)

  local augroup = vim.api.nvim_create_augroup("KimchiPlugin", { clear = true })

  -- Auto-enter terminal mode when the kimchi buffer is focused.
  -- Pattern "term://*" limits the autocmd to terminal buffers only, so it
  -- does not fire (and scan) on every buffer switch across the whole session.
  vim.api.nvim_create_autocmd("BufEnter", {
    group = augroup,
    pattern = "term://*",
    callback = function()
      local terminal = require("kimchi.terminal")
      local buf = vim.api.nvim_get_current_buf()
      if terminal.is_running() and buf == terminal.get_bufnr() and vim.fn.mode() ~= "t" then
        -- Pin the normal-mode cursor to the last line before entering terminal
        -- mode so that Neovim starts tailing from the prompt, not from wherever
        -- the cursor was left during scroll/history reading.
        local win = vim.api.nvim_get_current_win()
        local line_count = vim.api.nvim_buf_line_count(buf)
        pcall(vim.api.nvim_win_set_cursor, win, { line_count, 0 })
        vim.cmd("startinsert")
      end
    end,
    desc = "Auto-enter insert mode when focusing the kimchi terminal",
  })

  -- Resize the terminal window when Neovim is resized.
  -- Debounced: rapid VimResized events (e.g. dragging a window border) are
  -- coalesced into one resize call after 150 ms of quiet. Without debouncing,
  -- each intermediate size triggers a full PTY + TUI redraw in kimchi, causing
  -- garbled output and visible flicker during the drag.
  local resize_timer = nil
  vim.api.nvim_create_autocmd("VimResized", {
    group = augroup,
    callback = function()
      if resize_timer then
        resize_timer:stop()
        resize_timer:close()
        resize_timer = nil
      end
      resize_timer = vim.uv.new_timer()
      resize_timer:start(150, 0, vim.schedule_wrap(function()
        resize_timer:close()
        resize_timer = nil
        local terminal = require("kimchi.terminal")
        if terminal.is_visible() then
          terminal.resize(term_cfg())
        end
      end))
    end,
    desc = "Resize kimchi terminal (debounced) to maintain width_ratio on Neovim resize",
  })

  M.state.initialized = true
  return M
end

---Returns the resolved plugin configuration, or nil before setup().
---@return KimchiConfig|nil
function M.get_config()
  return M.state.config
end

---Returns the current kimchi session status.
---Safe to call at any time (before or after setup, with or without a running terminal).
---@return { running: boolean, model: string|nil, phase: string|nil }
function M.get_status()
  -- Avoid pcall + require overhead on every statusline redraw. After setup(),
  -- kimchi.terminal is already cached in package.loaded; before setup() it
  -- will be nil, which is handled safely by the `and` guard.
  local terminal = package.loaded["kimchi.terminal"]
  return {
    running = terminal ~= nil and terminal.is_running() or false,
    model = nil, -- stub: terminal does not publish model state yet
    phase = nil, -- stub: terminal does not publish phase state yet
  }
end

return M
