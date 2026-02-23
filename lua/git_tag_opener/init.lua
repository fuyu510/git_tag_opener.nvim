local vim = rawget(_G, "vim")
local M = {}

local defaults = {
  remote_name = "origin",
  commit_path = nil,
  enable_mouse = true,
  notify = true,
  open_cmd = nil,
  open_fn = nil,
  copy_url_on_fail = true,
  copy_url_always = false,
}

local mouse_keys = {
  "<LeftMouse>",
  "<C-LeftMouse>",
  "<2-LeftMouse>",
  "<C-2-LeftMouse>",
}

local HASH_PATTERN = string.rep("%x", 40)
local HASH_TOKEN_PATTERN = "%f[%x]" .. HASH_PATTERN .. "%f[^%x]"

M.options = vim.deepcopy(defaults)
M._mouse_map_installed = false

local function notify(message, level)
  if not M.options.notify then
    return
  end

  vim.notify(message, level or vim.log.levels.INFO, { title = "git_tag_opener" })
end

local function char_col_to_byte_col(line, col)
  local ok, byte_col = pcall(vim.str_byteindex, line, math.max(col - 1, 0))
  if not ok or byte_col < 0 then
    return nil
  end

  return byte_col + 1
end

local function has_content(lines)
  for _, line in ipairs(lines) do
    if type(line) == "string" and line:gsub("^%s+", "") ~= "" then
      return true
    end
  end

  return false
end

local function trim(text)
  if type(text) ~= "string" then
    return nil
  end

  return text:gsub("^%s+", ""):gsub("%s+$", "")
end

local function build_custom_open_command(open_cmd, url)
  if type(open_cmd) == "table" then
    local command = {}
    local has_placeholder = false

    for _, arg in ipairs(open_cmd) do
      if type(arg) ~= "string" then
        return nil
      end

      if arg:find("%%s") then
        local ok, formatted = pcall(string.format, arg, url)
        if not ok then
          return nil
        end

        table.insert(command, formatted)
        has_placeholder = true
      else
        table.insert(command, arg)
      end
    end

    if not has_placeholder then
      table.insert(command, url)
    end

    return command
  end

  if type(open_cmd) == "string" then
    local escaped = vim.fn.shellescape(url)

    if open_cmd:find("%%s") then
      local ok, command = pcall(string.format, open_cmd, escaped)
      if ok then
        return command
      end

      return nil
    end

    return open_cmd .. " " .. escaped
  end

  return nil
end

local function run_open_command(command)
  local job_id = vim.fn.jobstart(command, { detach = false })
  if job_id <= 0 then
    return false
  end

  local wait_result = vim.fn.jobwait({ job_id }, 350)[1]
  return wait_result == -1 or wait_result == 0
end

local function open_with_fn(url)
  if type(M.options.open_fn) ~= "function" then
    return nil
  end

  local ok, result = pcall(M.options.open_fn, url)
  if not ok then
    notify("open_fn failed", vim.log.levels.ERROR)
    return false
  end

  return result ~= false
end

local function open_with_custom_command(url)
  local command = build_custom_open_command(M.options.open_cmd, url)
  if not command then
    return nil
  end

  return run_open_command(command)
end

local function open_with_vim_ui(url)
  if not (vim.ui and vim.ui.open) then
    return nil
  end

  local ok, proc = pcall(vim.ui.open, url)
  if not ok then
    return nil
  end

  if not proc then
    return false
  end

  if type(proc) == "table" and type(proc.wait) == "function" then
    local wait_ok, result = pcall(proc.wait, proc, 350)
    if wait_ok and type(result) == "table" and type(result.code) == "number" then
      return result.code == 0
    end
  end

  return true
end

local function open_with_env_browser(url)
  local browser = vim.env.BROWSER
  if type(browser) ~= "string" or browser == "" then
    return nil
  end

  local first_entry = browser:match("^[^:]+") or browser
  local command = build_custom_open_command(first_entry, url)
  if not command then
    return nil
  end

  return run_open_command(command)
end

local function copy_url(url)
  local copied = false

  for _, reg in ipairs({ "+", "*", '"' }) do
    local ok = pcall(vim.fn.setreg, reg, url)
    copied = copied or ok
  end

  return copied
end

local function hash_at_byte_col(line, byte_col)
  if not line or line == "" or not byte_col then
    return nil
  end

  local search_from = 1
  while true do
    local start_col, end_col = line:find(HASH_TOKEN_PATTERN, search_from)
    if not start_col then
      return nil
    end

    if byte_col >= start_col and byte_col <= end_col then
      return line:sub(start_col, end_col)
    end

    search_from = end_col + 1
  end
end

local function hash_near_byte_col(line, byte_col)
  if type(byte_col) ~= "number" then
    return nil
  end

  for _, offset in ipairs({ 0, -1, 1 }) do
    local probe = byte_col + offset
    if probe > 0 then
      local hash = hash_at_byte_col(line, probe)
      if hash then
        return hash
      end
    end
  end

  return nil
end

local function run_git(args, repo_root)
  local command = { "git" }
  if type(repo_root) == "string" and repo_root ~= "" then
    vim.list_extend(command, { "-C", repo_root })
  end

  vim.list_extend(command, args)
  local output = vim.fn.systemlist(command)
  return vim.v.shell_error, output
end

local function get_repo_root()
  local code, output = run_git({ "rev-parse", "--show-toplevel" }, vim.fn.getcwd())
  if code ~= 0 then
    return nil
  end

  return trim(output[1])
end

local function get_remote_url(repo_root, remote_name)
  local code, output = run_git({ "remote", "get-url", remote_name }, repo_root)
  if code ~= 0 then
    return nil
  end

  return trim(output[1])
end

local function resolve_remote(repo_root)
  if type(M.options.remote_name) == "string" and M.options.remote_name ~= "" then
    local url = get_remote_url(repo_root, M.options.remote_name)
    if url then
      return M.options.remote_name, url
    end
  end

  local code, remotes = run_git({ "remote" }, repo_root)
  if code ~= 0 then
    return nil, nil
  end

  for _, remote_name in ipairs(remotes) do
    remote_name = trim(remote_name)
    if remote_name and remote_name ~= "" then
      local url = get_remote_url(repo_root, remote_name)
      if url then
        return remote_name, url
      end
    end
  end

  return nil, nil
end

local function remote_to_web_base_url(remote_url)
  if type(remote_url) ~= "string" or remote_url == "" then
    return nil
  end

  local https = remote_url:match("^https?://.+")
  if https then
    return https:gsub("%.git$", ""):gsub("/+$", "")
  end

  local scp_host, scp_path = remote_url:match("^[^@]+@([^:]+):(.+)$")
  if scp_host and scp_path then
    return ("https://%s/%s"):format(scp_host, scp_path:gsub("%.git$", "")):gsub("/+$", "")
  end

  local ssh_authority, ssh_path = remote_url:match("^ssh://([^/]+)/(.+)$")
  if ssh_authority and ssh_path then
    local host = ssh_authority:gsub("^.-@", "")
    return ("https://%s/%s"):format(host, ssh_path:gsub("%.git$", "")):gsub("/+$", "")
  end

  local git_host, git_path = remote_url:match("^git://([^/]+)/(.+)$")
  if git_host and git_path then
    return ("https://%s/%s"):format(git_host, git_path:gsub("%.git$", "")):gsub("/+$", "")
  end

  return nil
end

local function commit_path_template(base_url)
  if type(M.options.commit_path) == "string" and M.options.commit_path ~= "" then
    return M.options.commit_path
  end

  local lower = base_url:lower()
  if lower:find("gitlab", 1, true) then
    return "/-/commit/%s"
  end

  if lower:find("bitbucket", 1, true) then
    return "/commits/%s"
  end

  return "/commit/%s"
end

local function build_commit_url(base_url, commit_hash)
  local template = commit_path_template(base_url)
  local ok, path = pcall(string.format, template, commit_hash)
  if not ok then
    path = "/commit/" .. commit_hash
  end

  if not path:match("^/") then
    path = "/" .. path
  end

  return base_url .. path
end

local function commit_exists_locally(repo_root, commit_hash)
  local code = run_git({ "cat-file", "-e", commit_hash .. "^{commit}" }, repo_root)
  return code == 0
end

local function has_remote_tracking_refs(repo_root, remote_name)
  local code, output = run_git({
    "for-each-ref",
    "--count=1",
    "--format=%(refname:short)",
    "refs/remotes/" .. remote_name,
  }, repo_root)

  return code == 0 and has_content(output)
end

local function remote_contains_commit(repo_root, remote_name, commit_hash)
  local code, output = run_git({ "branch", "-r", "--contains", commit_hash, "--list", remote_name .. "/*" }, repo_root)
  return code == 0 and has_content(output)
end

local function resolve_commit_url(commit_hash)
  local repo_root = get_repo_root()
  if not repo_root then
    return nil, "Current directory is not a git repository"
  end

  if not commit_exists_locally(repo_root, commit_hash) then
    return nil, "Commit not found in local repository: " .. commit_hash
  end

  local remote_name, remote_url = resolve_remote(repo_root)
  if not remote_name or not remote_url then
    return nil, "No git remote found for current repository"
  end

  if not has_remote_tracking_refs(repo_root, remote_name) then
    return nil, "No remote tracking refs for '" .. remote_name .. "'. Run git fetch first"
  end

  if not remote_contains_commit(repo_root, remote_name, commit_hash) then
    return nil, "Commit not found in remote tracking refs for '" .. remote_name .. "'"
  end

  local base_url = remote_to_web_base_url(remote_url)
  if not base_url then
    return nil, "Unsupported remote URL format: " .. remote_url
  end

  return build_commit_url(base_url, commit_hash), nil
end

local function open_external(url)
  local fn_result = open_with_fn(url)
  if fn_result ~= nil then
    return fn_result
  end

  local custom_cmd_result = open_with_custom_command(url)
  if custom_cmd_result ~= nil then
    return custom_cmd_result
  end

  local ui_result = open_with_vim_ui(url)
  if ui_result then
    return true
  end

  local env_result = open_with_env_browser(url)
  if env_result then
    return true
  end

  local open_cmd
  if vim.fn.has("mac") == 1 then
    open_cmd = { "open" }
  elseif vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1 then
    open_cmd = { "cmd", "/c", "start", "" }
  else
    open_cmd = { "xdg-open" }
  end

  local command = vim.list_extend(open_cmd, { url })
  return run_open_command(command)
end

function M.get_hash_at_position(bufnr, line_nr, col)
  local line = vim.api.nvim_buf_get_lines(bufnr, line_nr - 1, line_nr, false)[1]
  if not line then
    return nil
  end

  local hash = hash_near_byte_col(line, col)
  if hash then
    return hash
  end

  local byte_col = char_col_to_byte_col(line, col)
  if not byte_col then
    return nil
  end

  return hash_near_byte_col(line, byte_col)
end

function M.open_hash(commit_hash)
  local url, err = resolve_commit_url(commit_hash)
  if not url then
    notify(err, vim.log.levels.WARN)
    return false
  end

  local copied_always = false
  if M.options.copy_url_always then
    copied_always = copy_url(url)
  end

  local opened = open_external(url)
  if not opened then
    if copied_always or (M.options.copy_url_on_fail and copy_url(url)) then
      notify('URL "' .. url .. '" 가 복사 되었습니다', vim.log.levels.WARN)
    else
      notify("Failed to open URL: " .. url, vim.log.levels.ERROR)
    end

    return false
  end

  if copied_always then
    notify('URL "' .. url .. '" 가 복사 되었습니다', vim.log.levels.INFO)
  end

  return true
end

function M.open_hash_under_cursor()
  local pos = vim.api.nvim_win_get_cursor(0)
  local line = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1]
  if not line then
    return false
  end

  local commit_hash = hash_near_byte_col(line, pos[2] + 1)
  if not commit_hash then
    notify("No 40-char git hash under cursor", vim.log.levels.INFO)
    return false
  end

  return M.open_hash(commit_hash)
end

function M.open_hash_under_mouse()
  local mouse = vim.fn.getmousepos()
  if type(mouse) ~= "table" or mouse.winid == 0 or mouse.line <= 0 or mouse.column <= 0 then
    return false
  end

  local bufnr = vim.api.nvim_win_get_buf(mouse.winid)
  local commit_hash = M.get_hash_at_position(bufnr, mouse.line, mouse.column)
  if not commit_hash then
    return false
  end

  M.open_hash(commit_hash)
  return true
end

local function mouse_expr(key)
  if M.open_hash_under_mouse() then
    return "<Ignore>"
  end

  return key
end

local function install_mouse_mapping()
  if M._mouse_map_installed then
    return
  end

  for _, key in ipairs(mouse_keys) do
    vim.keymap.set("n", key, function()
      return mouse_expr(key)
    end, {
      expr = true,
      noremap = true,
      silent = true,
      desc = "Open git commit URL when clicking a 40-char hash",
    })
  end

  M._mouse_map_installed = true
end

local function uninstall_mouse_mapping()
  if not M._mouse_map_installed then
    return
  end

  for _, key in ipairs(mouse_keys) do
    pcall(vim.keymap.del, "n", key)
  end

  M._mouse_map_installed = false
end

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})

  if M.options.open_cmd ~= nil then
    local open_cmd_type = type(M.options.open_cmd)
    if open_cmd_type ~= "string" and open_cmd_type ~= "table" then
      notify("`open_cmd` must be a string or list", vim.log.levels.WARN)
      M.options.open_cmd = nil
    end
  end

  if M.options.open_fn ~= nil and type(M.options.open_fn) ~= "function" then
    notify("`open_fn` must be a function", vim.log.levels.WARN)
    M.options.open_fn = nil
  end

  if type(M.options.copy_url_on_fail) ~= "boolean" then
    M.options.copy_url_on_fail = defaults.copy_url_on_fail
  end

  if type(M.options.copy_url_always) ~= "boolean" then
    M.options.copy_url_always = defaults.copy_url_always
  end

  if type(M.options.enable_mouse) ~= "boolean" then
    M.options.enable_mouse = defaults.enable_mouse
  end

  if M.options.enable_mouse then
    install_mouse_mapping()
  else
    uninstall_mouse_mapping()
  end
end

return M
