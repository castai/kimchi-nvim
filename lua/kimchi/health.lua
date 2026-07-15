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
  -- Use M.get_config() (a public accessor) rather than reaching into
  -- require("kimchi").state directly, which couples health.lua to internal state.
  local config = require("kimchi").get_config()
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

  -- 3. Binary version — use vim.system() if available (Neovim 0.10+) so the
  -- call is non-blocking and can be bounded by a timeout; fall back to the
  -- synchronous vim.fn.system() on older versions.
  local version_ok = false
  local version_str = nil

  if vim.system then
    -- vim.system is available: run with a 5-second timeout and wait for result.
    local result = vim.system({ binary, "--version" }, { timeout = 5000 }):wait()
    if result.code == 0 and result.stdout and result.stdout ~= "" then
      version_ok = true
      version_str = vim.trim(result.stdout)
    end
  else
    -- Fallback for Neovim < 0.10
    local out = vim.fn.system({ binary, "--version" })
    if vim.v.shell_error == 0 and out and out ~= "" then
      version_ok = true
      version_str = vim.trim(out)
    end
  end

  if version_ok and version_str then
    ok(string.format("Version: %s", version_str))
  else
    warn("Could not determine kimchi version", {
      string.format("'%s --version' did not return a version string", binary),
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
