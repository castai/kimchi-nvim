---@brief Diagnostics context for kimchi.nvim.
--- Collects Neovim (LSP / IDE) diagnostics and builds the payload sent to
--- the kimchi terminal. Also owns the send and pick actions.
---@module 'kimchi.diagnostics'
local M = {}

local logger = require("kimchi.logger")
local terminal = require("kimchi.terminal")

-- Display names indexed by vim.diagnostic.severity number (ERROR = 1 .. HINT = 4).
local SEVERITY_NAMES = {
  [vim.diagnostic.severity.ERROR] = "ERROR",
  [vim.diagnostic.severity.WARN] = "WARN",
  [vim.diagnostic.severity.INFO] = "INFO",
  [vim.diagnostic.severity.HINT] = "HINT",
}

-- =============================================================================
-- Collection
-- =============================================================================

--- Collect diagnostics as records.
---
--- @param scope "buffer" Current buffer, or "workspace" for all buffers.
--- @param min_severity string|nil Minimum severity name
---   ("error"|"warn"|"info"|"hint"). nil = all severities.
--- @return table records Each record:
---   { bufnr, path, lnum, end_lnum, severity, source, message }.
---   Sorted by path, then by line. lnum and end_lnum are 1-based.
function M.collect(scope, min_severity)
  local bufnr = (scope == "workspace") and nil or 0
  local diags = vim.diagnostic.get(bufnr)

  -- Filter in Lua (not via the vim.diagnostic.get severity option) so both
  -- scopes share one code path and no option-form assumptions are needed.
  local max_severity = nil
  if min_severity ~= nil then
    max_severity = vim.diagnostic.severity[string.upper(min_severity)]
  end

  local records = {}
  for _, d in ipairs(diags) do
    local severity = d.severity or vim.diagnostic.severity.ERROR
    if max_severity == nil or severity <= max_severity then
      local lnum = d.lnum + 1 -- vim.diagnostic lnum is 0-based
      local end_lnum = d.end_lnum ~= nil and (d.end_lnum + 1) or lnum
      if end_lnum < lnum then
        end_lnum = lnum
      end
      local path = ""
      if d.bufnr and vim.api.nvim_buf_is_valid(d.bufnr) then
        path = vim.api.nvim_buf_get_name(d.bufnr)
      end
      records[#records + 1] = {
        bufnr = d.bufnr,
        path = path,
        lnum = lnum,
        end_lnum = end_lnum,
        severity = severity,
        source = d.source or "unknown",
        -- Newlines become spaces so each payload entry stays on one line.
        message = string.gsub(d.message or "", "\n", " "),
      }
    end
  end

  -- Deterministic order: by path, then by line.
  table.sort(records, function(a, b)
    if a.path ~= b.path then
      return a.path < b.path
    end
    return a.lnum < b.lnum
  end)

  logger.debug("diagnostics", "collect(" .. tostring(scope) .. "): " .. #records .. " record(s)")
  return records
end

-- =============================================================================
-- Payload building
-- =============================================================================

--- Build the multi-line payload sent to the kimchi terminal.
---
--- Layout (single file):
---   <prompt> in @/abs/path:first-last :
---
---   1. line 10 [ERROR] (lua_ls): Undefined global `foo`
---   2. line 42 [WARN] (lua_ls): Unused local `bar`
---
--- With two or more files, each entry prefixes its own `path:line` instead.
--- Records from unnamed buffers get no @mention; their entries show
--- `(unnamed buffer B)`. The payload never ends with a newline — a trailing
--- newline would submit the message in the kimchi prompt.
---
--- @param records table[] Records from M.collect().
--- @param opts table|nil { prompt = string, max_items = number (0 = unlimited) }.
--- @return string payload
--- @return integer shown Number of records included.
--- @return integer total Number of records before truncation.
function M.build_payload(records, opts)
  opts = opts or {}
  local prompt = opts.prompt or "Fix these diagnostics"
  local max_items = opts.max_items or 0

  local total = #records
  local shown = records
  if max_items > 0 and total > max_items then
    shown = vim.list_slice(records, 1, max_items)
  end

  -- Group records by path, preserving sort order.
  local files = {} -- array of { path, first, last, records }
  local by_path = {}
  for _, r in ipairs(shown) do
    local key = r.path ~= "" and r.path or ("buf:" .. tostring(r.bufnr))
    local group = by_path[key]
    if not group then
      group = { path = r.path, first = r.lnum, last = r.end_lnum, records = {} }
      by_path[key] = group
      files[#files + 1] = group
    end
    if r.lnum < group.first then
      group.first = r.lnum
    end
    if r.end_lnum > group.last then
      group.last = r.end_lnum
    end
    group.records[#group.records + 1] = r
  end

  -- One mention per named file, covering that file's diagnostic range.
  local mentions = {}
  for _, group in ipairs(files) do
    if group.path ~= "" then
      mentions[#mentions + 1] = "@" .. group.path .. ":" .. group.first .. "-" .. group.last
    end
  end

  local lines = {}
  local header = prompt
  if #mentions > 0 then
    header = header .. " in " .. table.concat(mentions, " ") .. " :"
  else
    header = header .. " :"
  end
  lines[#lines + 1] = header
  lines[#lines + 1] = ""

  -- Entries omit the path for a single named file; they include it otherwise.
  local single_named = #files == 1 and files[1].path ~= ""
  local n = 0
  for _, group in ipairs(files) do
    for _, r in ipairs(group.records) do
      n = n + 1
      local where
      if single_named then
        where = "line " .. r.lnum
      else
        local loc = r.path ~= "" and r.path or ("(unnamed buffer " .. tostring(r.bufnr) .. ")")
        where = loc .. ":" .. r.lnum
      end
      lines[#lines + 1] = string.format(
        "%d. %s [%s] (%s): %s",
        n,
        where,
        SEVERITY_NAMES[r.severity] or "?",
        r.source,
        r.message
      )
    end
  end

  if #shown < total then
    lines[#lines + 1] = ""
    lines[#lines + 1] = string.format(
      "(showing %d of %d diagnostics — raise diagnostics.max_items or narrow the scope)",
      #shown,
      total
    )
  end

  return table.concat(lines, "\n"), #shown, total
end

-- =============================================================================
-- Send and pick actions
-- =============================================================================

local pick_state = nil -- guards against a second picker while one is open

--- Build and deliver records to the kimchi terminal (steps 4–7 of M.send).
--- Opens the terminal if needed, pastes the payload, focuses it. Does not
--- submit — the user presses Enter.
local function deliver(records, term_cfg)
  local config = require("kimchi").get_config() or {}
  local dcfg = config.diagnostics or {}

  local payload, shown, total = M.build_payload(records, {
    prompt = dcfg.prompt,
    max_items = dcfg.max_items,
  })
  if shown < total then
    vim.notify(
      string.format(
        "[Kimchi] Sent %d of %d diagnostics (diagnostics.max_items = %s)",
        shown,
        total,
        tostring(dcfg.max_items)
      ),
      vim.log.levels.INFO
    )
  end

  if not terminal.is_running() then
    terminal.open(term_cfg)
  end
  terminal.send(payload, true)
  terminal.focus(term_cfg)
end

--- Send diagnostics to the kimchi terminal.
--- Collects records at or above the configured minimum severity, builds the
--- payload, pastes it, and focuses the terminal. Does not submit.
--- @param scope "buffer" Current buffer, or "workspace" for all buffers.
--- @param term_cfg table Effective terminal config (from init.lua term_cfg()).
function M.send(scope, term_cfg)
  local config = require("kimchi").get_config() or {}
  local dcfg = config.diagnostics or {}

  local records = M.collect(scope, dcfg.severity)
  if #records == 0 then
    vim.notify("[Kimchi] No diagnostics to send", vim.log.levels.WARN)
    return
  end

  deliver(records, term_cfg)
end

--- Pick diagnostics from a searchable list, then send the selection.
--- vim.ui.select is single-select, so the picker loops: each choice moves to
--- the selection and the list re-opens with the remaining records. Esc
--- (cancel) ends the loop and sends the accumulated selection. All
--- severities appear, because picking is itself a narrowing step.
--- @param scope "buffer" Current buffer, or "workspace" for all buffers.
--- @param term_cfg table Effective terminal config (from init.lua term_cfg()).
function M.pick(scope, term_cfg)
  if pick_state then
    vim.notify("[Kimchi] A diagnostics picker is already open", vim.log.levels.WARN)
    return
  end

  local remaining = M.collect(scope, nil)
  if #remaining == 0 then
    vim.notify("[Kimchi] No diagnostics to send", vim.log.levels.WARN)
    return
  end

  pick_state = { selected = {} }

  local function fmt(r)
    local where = r.path ~= "" and r.path or ("(unnamed buffer " .. tostring(r.bufnr) .. ")")
    return string.format(
      "%s:%d [%s] %s (%s)",
      where,
      r.lnum,
      SEVERITY_NAMES[r.severity] or "?",
      r.message,
      r.source
    )
  end

  local function finish()
    local selected = pick_state.selected
    pick_state = nil
    if #selected == 0 then
      vim.notify("[Kimchi] No diagnostics selected", vim.log.levels.INFO)
      return
    end
    deliver(selected, term_cfg)
  end

  local function open_select()
    if #remaining == 0 then
      -- Every record was picked — send the selection.
      finish()
      return
    end
    vim.ui.select(remaining, {
      prompt = "Kimchi diagnostics (Esc sends the selection)",
      format_item = fmt,
      kind = "kimchi-diagnostics",
    }, function(choice)
      if choice == nil then
        finish()
        return
      end
      for i, r in ipairs(remaining) do
        if r == choice then
          table.remove(remaining, i)
          break
        end
      end
      pick_state.selected[#pick_state.selected + 1] = choice
      open_select()
    end)
  end

  open_select()
end

return M
