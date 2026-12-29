if vim.g.loaded_ytmusic then
  return
end
vim.g.loaded_ytmusic = true

local SUB = { "pause", "next", "prev", "stop" }
vim.api.nvim_create_user_command("YTMusic", function(cmd)
  local yt = require("ytmusic")
  if #cmd.fargs == 1 and vim.tbl_contains(SUB, cmd.args) then
    return yt[cmd.args]()
  end
  yt.open(cmd.args)
end, {
  nargs = "*",
  desc = "YouTube Music: [arama] | pause | next | prev | stop",
  complete = function(lead, line)
    return line:match("^%S+%s+%S*$") and vim.tbl_filter(function(s) return vim.startswith(s, lead) end, SUB) or {}
  end,
})
