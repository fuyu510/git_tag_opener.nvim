# git_tag_opener.nvim

Neovim buffer text that looks like a 40-character git commit hash can be clicked and opened in your browser.

The plugin checks the current working directory repository, resolves its remote URL, verifies the commit is in remote-tracking refs, then opens the commit page.

## Features

- Detects 40-character hashes like `f8d1f6f31f13cf4b8a0f2bb05f9d1d8b3f70e1ce`
- Click hash text in normal mode to open the commit URL
- Verifies commit exists in local repo and remote-tracking refs (`origin/*` by default)
- Supports GitHub, GitLab, Bitbucket style URL templates
- Supports custom opener command/function for SSH or remote environments
- Optional URL copy fallback/always-copy behavior

## Requirements

- Neovim 0.8+
- `git` executable available in PATH
- Mouse enabled in Neovim (`set mouse=a`)

## Installation (lazy.nvim)

```lua
{
  "<your-github-id>/git_tag_opener.nvim",
  main = "git_tag_opener",
  opts = {
    remote_name = "origin",
  },
}
```

## Configuration

```lua
require("git_tag_opener").setup({
  remote_name = "origin",
  commit_path = nil,
  enable_mouse = true,
  notify = true,
  open_cmd = nil,
  open_fn = nil,
  copy_url_on_fail = true,
  copy_url_always = false,
})
```

### Options

- `remote_name` (`string`, default `"origin"`): Remote name to check first
- `commit_path` (`string`, default `nil`): Commit path template (`%s` = hash). Example: `"/-/commit/%s"`
- `enable_mouse` (`boolean`, default `true`): Enable left/double/ctrl+left click behavior in normal mode
- `notify` (`boolean`, default `true`): Show info/warn/error notifications
- `open_cmd` (`string|table`, default `nil`): Custom opener command (`%s` = URL)
- `open_fn` (`function`, default `nil`): Custom opener callback `function(url) return true/false end`
- `copy_url_on_fail` (`boolean`, default `true`): Copy URL when browser launch fails
- `copy_url_always` (`boolean`, default `false`): Always copy URL when opening

## Remote Repository Check Behavior

1. Current working directory must be a git repository.
2. Commit hash must exist locally as a commit object.
3. Plugin checks remote-tracking refs for the configured remote (`remote_name/*`).
4. If the commit is found in remote-tracking refs, URL is opened.

If step 3 fails because refs are missing/stale, run:

```bash
git fetch --all --prune
```

## Remote / SSH setup

For SSH or remote RPC, opener commands run on the machine where Neovim runs.
Use a custom opener if you need local browser integration.

```lua
-- Example: custom relay command
require("git_tag_opener").setup({
  open_cmd = "open-url %s",
})

-- Example: remote Linux host with GUI session
require("git_tag_opener").setup({
  open_cmd = { "xdg-open", "%s" },
})

-- Example: WSL -> open Windows browser
require("git_tag_opener").setup({
  open_cmd = { "wslview", "%s" },
})
```

## Usage

1. Open text that contains a 40-character commit hash.
2. Click the hash in normal mode.
3. Browser opens the commit page if verification passes.

Optional command:

```vim
:GitOpenHash
```

Opens commit URL for hash under cursor.

## Publish to GitHub

1. Create a GitHub repository named `git_tag_opener.nvim`.
2. Push this directory.
3. Replace `<your-github-id>` in lazy.nvim spec.
