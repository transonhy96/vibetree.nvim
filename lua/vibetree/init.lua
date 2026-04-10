local config = require("vibetree.config")

local M = {}

function M.setup(opts)
  config.setup(opts)
end

-- Thin wrappers so users can `require("vibetree").open()` etc.
function M.open() return require("vibetree.ui").open() end
function M.close() return require("vibetree.ui").close() end
function M.toggle() return require("vibetree.ui").toggle() end
function M.refresh() return require("vibetree.ui").refresh() end

return M
