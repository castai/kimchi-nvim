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
  -- Open / focus the kimchi terminal
  vim.api.nvim_create_user_command("KimchiOpen", function()
    require("kimchi.terminal").open(term_cfg())
  end, { desc = "Open kimchi terminal" })

  -- Alias kept for muscle memory
  vim.api.nvim_create_user_command("KimchiStart", function()
    require("kimchi.terminal").open(term_cfg())
  end, { desc = "Open kimchi terminal" })

  -- Close and kill the terminal
  vim.api.nvim_create_user_command("KimchiStop", function()
    require("kimchi.terminal").close()
  end, { desc = "Close kimchi terminal" })

  -- Smart toggle (spawn / show / focus / hide)
  vim.api.nvim_create_user_command("KimchiToggle", function()
    require("kimchi.terminal").toggle(term_cfg())
  end, { desc = "Toggle kimchi terminal" })

  -- Continue last session (kills existing terminal first)
  vim.api.nvim_create_user_command("KimchiContinue", function()
    local terminal = require("kimchi.terminal")
    terminal.close()
    terminal.open(term_cfg({ "--continue" }))
  end, { desc = "Continue last kimchi session" })

  -- Start a fresh session (kills existing terminal first)
  vim.api.nvim_create_user_command("KimchiNew", function()
    local terminal = require("kimchi.terminal")
    terminal.close()
    terminal.open(term_cfg())
  end, { desc = "Start new kimchi session" })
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
  end, { desc = "Send current file as @mention to kimchi terminal" })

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
  end, { desc = "Send visual selection as @mention to kimchi terminal" })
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
    -- Terminal mode: escape terminal mode first, then toggle
    vim.keymap.set("t", keymaps.toggle, "<C-\\><C-n><cmd>KimchiToggle<cr>", {
      desc = "Kimchi: toggle terminal",
      silent = true,
    })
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
    vim.keymap.set({ "n", "v" }, keymaps.attach_file, "<cmd>KimchiAttachFile<cr>", {
      desc = "Kimchi: attach file to terminal",
      silent = true,
    })
  end
  if keymaps.attach_selection and keymaps.attach_selection ~= false then
    vim.keymap.set({ "n", "v" }, keymaps.attach_selection, "<cmd>KimchiAttachSelection<cr>", {
      desc = "Kimchi: attach selection to terminal",
      silent = true,
    })
  end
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
  _setup_keymaps(M.state.config)

  local augroup = vim.api.nvim_create_augroup("KimchiPlugin", { clear = true })

  -- Auto-enter terminal mode when the kimchi buffer is focused
  vim.api.nvim_create_autocmd("BufEnter", {
    group = augroup,
    callback = function()
      local terminal = require("kimchi.terminal")
      local buf = vim.api.nvim_get_current_buf()
      if terminal.is_running() and buf == terminal.get_bufnr() then
        vim.cmd("startinsert")
      end
    end,
    desc = "Auto-enter insert mode when focusing the kimchi terminal",
  })

  -- Resize the terminal window when Neovim is resized
  vim.api.nvim_create_autocmd("VimResized", {
    group = augroup,
    callback = function()
      local terminal = require("kimchi.terminal")
      if terminal.is_visible() then
        terminal.resize(term_cfg())
      end
    end,
    desc = "Resize kimchi terminal to maintain width_ratio on Neovim resize",
  })

  M.state.initialized = true
  return M
end

return M
