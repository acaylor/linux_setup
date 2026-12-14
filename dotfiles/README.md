# dotfiles

These are config files for applications that I use.

- `zshrc`, `zsh_plugins.txt` and `config/zsh/` are installed by
  `zsh-setup.sh` and `workstation-bootstrap.sh`; this repository is their
  source.
- `my_configs.vim` is my customization for vim.
- `tmux.conf` is my customization for tmux using another library.
- `config/systemd/user/llama-server.service` and
  `config/llama-server/models.ini.example` run `llama-server` on demand; this
  repository is their source. See "Running llama-server on demand" in the
  top-level README.

## Published app configs

The other directories under `config/` are copies of the app configs I actually
run, published for reference. Nothing here installs them. Each one maps to the
same path under `~/.config`:

| Directory | App |
|-----------|-----|
| `config/btop/` | btop |
| `config/ghostty/` | Ghostty (`config.ghostty`, the default name since 1.2) |
| `config/git/` | git's global ignore file |
| `config/kitty/` | kitty |
| `config/nvim/` | Neovim (LazyVim) |
| `config/opencode/` | opencode |
| `config/zed/` | Zed |
| `config/zellij/` | zellij |

They are maintained in private repositories (a bare dotfiles repo used through
a `dot` alias, and an agent settings repo for opencode), alongside files that
are never published, such as `~/.ssh/config`. Do not edit the copies here;
refresh them instead:

```sh
dotfiles/sync-public.sh --check   # report drift, write nothing
dotfiles/sync-public.sh           # copy from the sources, then review git diff
```

The script reads each source at its committed `HEAD`, so uncommitted local
edits are never published. It refuses any file that contains a private IPv4
address, a private key or a token-shaped string, and any name listed in
`~/.config/linux_setup/publish-deny.txt` (one fixed string per line, kept
outside this repository, for internal hostnames and the like). The fonts these
configs name are tracked in [#20](https://github.com/acaylor/linux_setup/issues/20).
