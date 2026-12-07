---@brief Manages configuration for kimchi.nvim.
---@module 'kimchi.config'
local M = {}

---@class KimchiTerminalConfig
---@field width_ratio? number Fraction of total columns (0..1, default 0.35)
---@field side? "left"|"right" Which side to open the split (default "right")
---@field auto_close? boolean Close the window when kimchi exits (default true)
---@field env? table<string, string> Extra environment variables passed to the process

---@class KimchiDiagnosticsConfig
---@field severity? "error"|"warn"|"info"|"hint" Minimum severity to send (default "error")
---@field prompt? string Instruction line prepended to the payload (default "Fix these diagnostics")
---@field max_items? number Maximum diagnostics per payload; 0 = unlimited (default 50)

---@class KimchiKeymapsConfig
---@field toggle? string|false Toggle terminal keymap (default "<leader>kc")
---@field new_session? string|false New session keymap (default "<leader>kn")
---@field continue_session? string|false Continue session keymap (default "<leader>kr")
---@field attach_file? string|false Attach file keymap (default "<leader>kf")
---@field attach_selection? string|false Attach selection keymap (default "<leader>ks")
---@field send_diagnostics? string|false Send current-buffer diagnostics keymap (default "<leader>kd")
---@field send_workspace_diagnostics? string|false Send workspace diagnostics keymap (default "<leader>kD")
---@field pick_diagnostics? string|false Pick diagnostics to send keymap (default "<leader>kp")
---@field escape? string|false Terminal-mode escape key (default false; set e.g. "<Esc>" to enable)

---@class KimchiConfig
---@field binary_path? string Path to the kimchi binary (default "kimchi")
---@field binary_args? string[] Extra CLI arguments passed on every spawn
---@field log_level? "trace"|"debug"|"info"|"warn"|"error" Log level (default "info")
---@field terminal? KimchiTerminalConfig Terminal window settings
---@field diagnostics? KimchiDiagnosticsConfig Diagnostics send settings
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
	diagnostics = {
		severity = "error", -- minimum severity to send: "error" | "warn" | "info" | "hint"
		prompt = "Fix these diagnostics", -- instruction line prepended to the payload
		max_items = 50, -- max diagnostics per payload; 0 = unlimited
	},
	keymaps = {
		toggle = "<leader>kc",
		new_session = "<leader>kn",
		continue_session = "<leader>kr",
		attach_file = "<leader>kf",
		attach_selection = "<leader>ks",
		send_diagnostics = "<leader>kd",
		send_workspace_diagnostics = "<leader>kD",
		pick_diagnostics = "<leader>kp",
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
		for _, km in ipairs({ "toggle", "new_session", "continue_session", "attach_file", "attach_selection", "send_diagnostics", "send_workspace_diagnostics", "pick_diagnostics", "escape" }) do
			if config.keymaps[km] ~= nil then
				assert(
					type(config.keymaps[km]) == "string" or config.keymaps[km] == false,
					"keymaps." .. km .. " must be a string or false"
				)
			end
		end
	end
	if config.diagnostics ~= nil then
		assert(type(config.diagnostics) == "table", "diagnostics must be a table or nil")
		local valid_severities = { error = true, warn = true, info = true, hint = true }
		if config.diagnostics.severity ~= nil then
			assert(
				valid_severities[config.diagnostics.severity] == true,
				"diagnostics.severity must be one of: error, warn, info, hint"
			)
		end
		if config.diagnostics.prompt ~= nil then
			assert(type(config.diagnostics.prompt) == "string", "diagnostics.prompt must be a string")
		end
		if config.diagnostics.max_items ~= nil then
			assert(
				type(config.diagnostics.max_items) == "number" and config.diagnostics.max_items >= 0,
				"diagnostics.max_items must be a number >= 0"
			)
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
