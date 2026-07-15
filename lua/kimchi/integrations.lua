---@brief File explorer integration for kimchi.nvim context attachment.
---@module 'kimchi.integrations'
local M = {}

local logger = require("kimchi.logger")

--- Get file paths from the current file explorer window.
--- Returns nil + error when not in a supported explorer.
--- Returns string[] (may be empty) + nil on success.
---@return string[]|nil files
---@return string|nil err
function M.get_files_from_explorer()
  local ft = vim.bo.filetype
  if ft == "neo-tree" then
    return M._get_neotree_files()
  elseif ft == "oil" then
    return M._get_oil_files()
  elseif ft == "netrw" then
    return M._get_netrw_files()
  else
    local err = "Not in a supported file explorer (filetype: " .. ft .. ")"
    logger.debug("integrations", err)
    return nil, err
  end
end

--- neo-tree: get node path under cursor (or visual range).
---@return string[]
---@return string|nil
function M._get_neotree_files()
  local ok, manager = pcall(require, "neo-tree.sources.manager")
  if not ok then
    logger.debug("integrations", "neo-tree not available")
    return {}, "neo-tree not available"
  end

  local state = manager.get_state("filesystem")
  if not state or not state.tree then
    return {}, "neo-tree filesystem state not available"
  end

  local files = {}
  local mode = vim.fn.mode()

  if mode == "V" or mode == "v" or mode == "\22" then
    -- Visual mode: collect files in selected line range
    local start_line = vim.fn.getpos("'<")[2]
    local end_line = vim.fn.getpos("'>")[2]
    if start_line == 0 or end_line == 0 then
      -- Fallback to cursor + anchor
      local cursor = vim.api.nvim_win_get_cursor(0)[1]
      local anchor = vim.fn.getpos("v")[2]
      if anchor > 0 then
        start_line = math.min(cursor, anchor)
        end_line = math.max(cursor, anchor)
      else
        start_line = cursor
        end_line = cursor
      end
    end
    if end_line < start_line then
      start_line, end_line = end_line, start_line
    end
    for line = start_line, end_line do
      local node = state.tree:get_node(line)
      if node and node.path and node.path ~= "" and node.type == "file" then
        table.insert(files, node.path)
      end
    end
  else
    -- Normal mode: node under cursor
    local node = state.tree:get_node()
    if node and node.path and node.path ~= "" then
      table.insert(files, node.path)
    end
  end

  if #files == 0 then
    return {}, "No file selected in neo-tree"
  end
  logger.debug("integrations", "neo-tree selected", #files, "file(s)")
  return files, nil
end

--- oil.nvim: get entry under cursor (or visual range).
---@return string[]
---@return string|nil
function M._get_oil_files()
  local ok, oil = pcall(require, "oil")
  if not ok then
    logger.debug("integrations", "oil.nvim not available")
    return {}, "oil.nvim not available"
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local files = {}
  local mode = vim.fn.mode()

  local dir_ok, current_dir = pcall(oil.get_current_dir, bufnr)
  if not dir_ok or not current_dir then
    return {}, "Failed to get oil current directory"
  end

  if mode == "V" or mode == "v" or mode == "\22" then
    local start_line = vim.fn.getpos("'<")[2]
    local end_line = vim.fn.getpos("'>")[2]
    if end_line < start_line then
      start_line, end_line = end_line, start_line
    end
    for line = start_line, end_line do
      local entry_ok, entry = pcall(oil.get_entry_on_line, bufnr, line)
      if entry_ok and entry and entry.type == "file" and entry.name and entry.name ~= ".." and entry.name ~= "." then
        local full_path = current_dir .. entry.name
        table.insert(files, full_path)
      end
    end
  else
    local entry_ok, entry = pcall(oil.get_cursor_entry)
    if entry_ok and entry and entry.type == "file" and entry.name and entry.name ~= ".." and entry.name ~= "." then
      local full_path = current_dir .. entry.name
      table.insert(files, full_path)
    end
  end

  if #files == 0 then
    return {}, "No file selected in oil.nvim"
  end
  logger.debug("integrations", "oil.nvim selected", #files, "file(s)")
  return files, nil
end

--- netrw: get marked files or file under cursor.
---@return string[]
---@return string|nil
function M._get_netrw_files()
  local has_call = vim.fn.exists("*netrw#Call") == 1
  local has_expose = vim.fn.exists("*netrw#Expose") == 1
  if not (has_call and has_expose) then
    return {}, "netrw not available"
  end

  -- Helper: resolve a netrw word to an absolute path
  local function resolve(word)
    if type(word) ~= "string" or word == "" or word == "." or word == ".." or word == "../" then
      return nil
    end
    local curdir = vim.b.netrw_curdir or vim.fn.getcwd()
    return vim.fn.fnamemodify(curdir .. "/" .. word, ":p")
  end

  -- 1. Try marked files first
  local mf_ok, mf = pcall(function()
    return vim.fn.call("netrw#Expose", { "netrwmarkfilelist" })
  end)
  if mf_ok and type(mf) == "table" and #mf > 0 then
    local files = {}
    for _, p in ipairs(mf) do
      if vim.fn.filereadable(p) == 1 or vim.fn.isdirectory(p) == 1 then
        table.insert(files, vim.fn.fnamemodify(p, ":p"))
      end
    end
    if #files > 0 then
      logger.debug("integrations", "netrw marked files:", #files)
      return files, nil
    end
  end

  -- 2. File under cursor
  local word_ok, word = pcall(function()
    return vim.fn.call("netrw#Call", { "NetrwGetWord" })
  end)
  if not word_ok then
    return {}, "Failed to get word from netrw"
  end
  local path = resolve(word)
  if not path then
    return {}, "No file under cursor in netrw"
  end
  logger.debug("integrations", "netrw cursor file:", path)
  return { path }, nil
end

return M
