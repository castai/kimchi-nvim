---@brief Health check for kimchi.nvim (:checkhealth kimchi).
---@module 'kimchi.health'
local M = {}

-- Compatibility: vim.health.start was added in Neovim 0.10; earlier versions use report_start.
local health = vim.health or {}
local start = health.start or health.report_start or function() end
local ok = health.ok or health.report_ok or function() end
local warn = health.warn or health.report_warn or function() end
local error_fn = health.error or health.report_error or function() end

--- Run all health checks for kimchi.nvim.
function M.check()
  start("kimchi.nvim")

  -- 1. Neovim version
  if vim.fn.has("nvim-0.8.0") == 1 then
    ok("Neovim >= 0.8.0")
  else
    error_fn("Neovim >= 0.8.0 is required", {
      "Update Neovim to 0.8.0 or later",
    })
  end

  -- 2. Binary on PATH
  local config = require("kimchi").state.config
  local binary = (config and config.binary_path) or "kimchi"

  if vim.fn.executable(binary) == 1 then
    ok(string.format("'%s' found on PATH", binary))
  else
    error_fn(string.format("'%s' not found on PATH", binary), {
      "Install kimchi: https://kimchi.dev",
      string.format("Or set binary_path in your config to the full path of the kimchi binary"),
    })
    return
  end

  -- 3. Binary version
  local result = vim.fn.system({ binary, "--version" })
  local exit_code = vim.v.shell_error

  if exit_code == 0 and result and result ~= "" then
    local version = vim.trim(result)
    ok(string.format("Version: %s", version))
  else
    warn("Could not determine kimchi version", {
      string.format("'%s --version' exited with code %d", binary, exit_code),
    })
  end

  -- 4. Plugin loaded
  if config then
    ok("Plugin loaded and configured")
  else
    warn("Plugin not yet initialized", {
      "Call require('kimchi').setup() in your config",
    })
  end
end

return M
