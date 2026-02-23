local vim = rawget(_G, "vim")
local nvim = vim

if nvim.g.loaded_git_tag_opener == 1 then
  return
end

nvim.g.loaded_git_tag_opener = 1

nvim.api.nvim_create_user_command("GitOpenHash", function()
  require("git_tag_opener").open_hash_under_cursor()
end, {
  desc = "Open git commit URL for hash under cursor",
})
