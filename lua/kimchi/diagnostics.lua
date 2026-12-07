---@brief Request LSP diagnostics and send them to the kimchi terminal.
--- The actions request pull diagnostics when an LSP server supports them.
--- Other LSP clients use their published Neovim diagnostics namespaces.
---@module 'kimchi.diagnostics'
local M = {}

local terminal = require("kimchi.terminal")

local SEVERITY_NAMES = {
  [vim.diagnostic.severity.ERROR] = 'ERROR',
  [vim.diagnostic.severity.WARN] = 'WARN',
  [vim.diagnostic.severity.INFO] = 'INFO',
  [vim.diagnostic.severity.HINT] = 'HINT',
}

-- Support two Neovim API forms. The plugin supports Neovim 0.8 and newer.
local function get_clients(bufnr)
  if vim.lsp.get_clients ~= nil then
    return vim.lsp.get_clients(bufnr and { bufnr = bufnr } or nil)
  end
  if bufnr ~= nil then
    return vim.lsp.buf_get_clients(bufnr)
  end
  return vim.lsp.get_active_clients()
end

local function supports(client, method)
  -- Neovim 0.11 expects self as the first argument. Neovim 0.8 expects it
  -- in the second argument. This call shape works for both forms.
  return client.supports_method(client, method)
end

-- LSP results can have kind = "unchanged". Keep full reports so that the
-- next pull still has concrete records to send.
local report_cache = {}

local function update_report(client, uri, report)
  local reports = report_cache[client.id]
  if reports == nil then
    reports = {}
    report_cache[client.id] = reports
  end
  if report.kind == "unchanged" then
    return reports[uri]
  end
  if report.kind == "full" then
    reports[uri] = { resultId = report.resultId, items = report.items or {} }
  end
  return reports[uri]
end

local function make_record(client, uri, d)
  local bufnr = vim.uri_to_bufnr(uri)
  local range = d.range or {}
  local start_pos = range.start or {}
  local end_pos = range["end"] or {}
  local lnum = (start_pos.line or 0) + 1
  local end_lnum = (end_pos.line or 0) + 1
  if end_lnum < lnum then
    end_lnum = lnum
  end
  return {
    bufnr = bufnr,
    path = vim.api.nvim_buf_get_name(bufnr),
    lnum = lnum,
    end_lnum = end_lnum,
    severity = d.severity or vim.diagnostic.severity.ERROR,
    source = d.source or client.name,
    message = string.gsub(d.message or "", "\n", " "),
  }
end

local function sort_and_filter(records, min_severity)
  local max_severity = nil
  if min_severity ~= nil then
    max_severity = vim.diagnostic.severity[string.upper(min_severity)]
  end
  records = vim.tbl_filter(function(record)
    return max_severity == nil or record.severity <= max_severity
  end, records)
  table.sort(records, function(a, b)
    if a.path ~= b.path then
      return a.path < b.path
    end
    return a.lnum < b.lnum
  end)
  return records
end

local function collect_published(client, bufnr)
  if vim.lsp.diagnostic == nil or vim.lsp.diagnostic.get_namespace == nil then
    return {}
  end
  local namespace = vim.lsp.diagnostic.get_namespace(client.id, false)
  local records = {}
  for _, d in ipairs(vim.diagnostic.get(bufnr, { namespace = namespace })) do
    local path = ""
    if d.bufnr ~= nil and vim.api.nvim_buf_is_valid(d.bufnr) then
      path = vim.api.nvim_buf_get_name(d.bufnr)
    end
    local lnum = d.lnum + 1
    local end_lnum = d.end_lnum ~= nil and (d.end_lnum + 1) or lnum
    records[#records + 1] = {
      bufnr = d.bufnr,
      path = path,
      lnum = lnum,
      end_lnum = math.max(end_lnum, lnum),
      severity = d.severity or vim.diagnostic.severity.ERROR,
      source = d.source or client.name,
      message = string.gsub(d.message or "", "\n", " "),
    }
  end
  return records
end

--- Request diagnostics from attached LSP clients.
--- @param scope "buffer" Current buffer, or "workspace" for all buffers.
--- @param min_severity string|nil Severity name, or nil for all records.
--- @param on_done fun(records: table, errors: string[])
---   Receives records at or above the minimum severity and request errors.
---   Supporting clients use pull requests. Other clients use only their own
---   published LSP diagnostic namespace, never arbitrary plugin namespaces.
function M.request(scope, min_severity, on_done)
  local bufnr = (scope == "buffer") and vim.api.nvim_get_current_buf() or nil
  local method = (scope == "buffer") and "textDocument/diagnostic" or "workspace/diagnostic"
  local clients = get_clients(bufnr)
  local records, errors = {}, {}
  local pending = 0
  local completed = false

  for _, client in ipairs(clients) do
    if not supports(client, method) then
      -- Servers such as gopls publish push diagnostics but do not support
      -- pull requests. Restrict each fallback to that client's namespace.
      vim.list_extend(records, collect_published(client, bufnr))
    end
  end

  local function finish_client()
    pending = pending - 1
    if pending == 0 and not completed then
      completed = true
      on_done(sort_and_filter(records, min_severity), errors)
    end
  end

  for _, client in ipairs(clients) do
    if supports(client, method) then
      pending = pending + 1
      local params = { previousResultIds = {} }
      if bufnr ~= nil then
        local uri = vim.uri_from_bufnr(bufnr)
        local previous = report_cache[client.id] and report_cache[client.id][uri]
        params = {
          textDocument = { uri = uri },
          previousResultId = previous and previous.resultId or nil,
        }
      else
        for uri, report in pairs(report_cache[client.id] or {}) do
          if report.resultId ~= nil then
            params.previousResultIds[#params.previousResultIds + 1] = {
              uri = uri,
              value = report.resultId,
            }
          end
        end
      end

      local request_id = client:request(method, params, function(err, result)
        if err ~= nil then
          errors[#errors + 1] = client.name .. ": " .. (err.message or "request failed")
        elseif result == nil then
          errors[#errors + 1] = client.name .. ": empty response"
        elseif scope == "buffer" then
          local uri = params.textDocument.uri
          local report = update_report(client, uri, result)
          for _, item in ipairs((report and report.items) or {}) do
            records[#records + 1] = make_record(client, uri, item)
          end
        else
          for _, report in ipairs(result.items or {}) do
            local cached = update_report(client, report.uri, report)
            for _, item in ipairs((cached and cached.items) or {}) do
              records[#records + 1] = make_record(client, cached.uri or report.uri, item)
            end
          end
        end
        finish_client()
      end, bufnr)
      if not request_id then
        errors[#errors + 1] = client.name .. ": request was rejected"
        finish_client()
      end
    end
  end

  if pending == 0 and not completed then
    completed = true
    on_done(sort_and_filter(records, min_severity), errors)
  end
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
--- @param records table[] Records from M.request().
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

  M.request(scope, dcfg.severity, function(records, errors)
    if #errors > 0 then
      vim.notify("[Kimchi] LSP diagnostic requests failed: " .. table.concat(errors, "; "), vim.log.levels.WARN)
    end
    if #records == 0 then
      vim.notify("[Kimchi] No diagnostics to send", vim.log.levels.WARN)
      return
    end
    deliver(records, term_cfg)
  end)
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
  pick_state = { requested = true }

  M.request(scope, nil, function(records, errors)
    if #errors > 0 then
      vim.notify("[Kimchi] LSP diagnostic requests failed: " .. table.concat(errors, "; "), vim.log.levels.WARN)
    end
    local remaining = records
    if #remaining == 0 then
      pick_state = nil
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
  end)
end

return M
