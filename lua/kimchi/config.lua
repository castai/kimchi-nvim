---@brief Manages configuration for kimchi.nvim.
---@module 'kimchi.config'
local M = {}

---@class KimchiTerminalConfig
---@field width_ratio? number Fraction of total columns (0..1, default 0.35)
---@field side? "left"|"right" Which side to open the split (default "right")
---@field auto_close? boolean Close the window when kimchi exits (default true)
---@field env? table<string, string> Extra environment variables passed to the process

---@class KimchiKeymapsConfig
---@field toggle? string|false Toggle terminal keymap (default "<leader>kc")
---@field new_session? string|false New session keymap (default "<leader>kn")
---@field continue_session? string|false Continue session keymap (default "<leader>kr")
---@field attach_file? string|false Attach file keymap (default "<leader>kf")
---@field attach_selection? string|false Attach selection keymap (default "<leader>ks")
---@field escape? string|false Terminal-mode escape key (default false; set e.g. "<Esc>" to enable)

---@class KimchiConfig
---@field binary_path? string Path to the kimchi binary (default "kimchi")
---@field binary_args? string[] Extra CLI arguments passed on every spawn
---@field log_level? "trace"|"debug"|"info"|"warn"|"error" Log level (default "info")
---@field terminal? KimchiTerminalConfig Terminal window settings
---@field keymaps? KimchiKeymapsConfig Keymap configuration

---@type KimchiConfig
M.defaults = {
	binary_path = "kimchi",
	binary_args = {}, -- extra CLI args, e.g. {"--continue"} to resume last session
	log_level = "info",
	terminal = {
		width_ratio = 0.35, -- fraction of total columns
		side = "right", -- "right" or "left"
		auto_close = true, -- close the window when kimchi exits
		env = {}, -- extra environment variables passed to the process
	},
	keymaps = {
		toggle = "<leader>kc",
		new_session = "<leader>kn",
		continue_session = "<leader>kr",
		attach_file = "<leader>kf",
		attach_selection = "<leader>ks",
		escape = false, -- terminal-mode escape key (string to set, false to disable)
	},
}

---Validates config. Throws via assert on failure.
---@param config table
---@return boolean
function M.validate(config)
	assert(type(config.binary_path) == "string" and config.binary_path ~= "", "binary_path must be a non-empty string")
	assert(type(config.binary_args) == "table", "binary_args must be a table")
	local valid_levels = { trace = true, debug = true, info = true, warn = true, error = true }
	assert(valid_levels[config.log_level], "log_level must be one of: trace, debug, info, warn, error")
	if config.terminal ~= nil then
		assert(type(config.terminal) == "table", "terminal must be a table or nil")
		if config.terminal.width_ratio ~= nil then
			assert(
				type(config.terminal.width_ratio) == "number"
					and config.terminal.width_ratio > 0
					and config.terminal.width_ratio < 1,
				"terminal.width_ratio must be a number between 0 and 1"
			)
		end
		if config.terminal.side ~= nil then
			assert(
				config.terminal.side == "left" or config.terminal.side == "right",
				"terminal.side must be 'left' or 'right'"
			)
		end
	end
	if config.keymaps ~= nil then
		assert(type(config.keymaps) == "table", "keymaps must be a table or nil")
		for _, km in ipairs({ "toggle", "new_session", "continue_session", "attach_file", "attach_selection", "escape" }) do
			if config.keymaps[km] ~= nil then
				assert(
					type(config.keymaps[km]) == "string" or config.keymaps[km] == false,
					"keymaps." .. km .. " must be a string or false"
				)
			end
		end
	end
	return true
end

---Merges user opts on top of defaults and validates.
---@param user_opts table|nil
---@return KimchiConfig
function M.apply(user_opts)
	local config = vim.deepcopy(M.defaults)
	if user_opts then
		config = vim.tbl_deep_extend("force", config, user_opts)
	end
	M.validate(config)
	return config
end

return M
