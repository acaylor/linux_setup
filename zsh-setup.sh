#!/usr/bin/env bash
# Opt-in: manage Zsh the same way on every machine, with Antidote.
#
# Installs dotfiles/zshrc as ~/.zshrc and dotfiles/zsh_plugins.txt as
# ~/.zsh_plugins.txt (backing up a differing file first), installs the shared
# fragments into $XDG_CONFIG_HOME/zsh, clones Antidote, and makes zsh the login
# shell. Keep machine-specific settings and credentials in ~/.zshrc.local, which
# the managed ~/.zshrc sources. The Powerlevel10k prompt config (~/.p10k.zsh)
# stays per machine: run `p10k configure` on a host that has none.
#
# Run ./workstation-bootstrap.sh (or fedora-dev-bootstrap.sh) first so zsh, mise,
# and the tools the zshrc integrates with are installed.

set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
zdotdir="${ZDOTDIR:-$HOME}"
config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
stamp=$(date +%Y%m%d%H%M%S)

if ! zsh_path=$(command -v zsh); then
  printf 'zsh is not installed. Run ./workstation-bootstrap.sh first.\n' >&2
  exit 1
fi

install_managed() {
  local source=$1 target=$2
  # A matching file is left alone. This also covers a target that is a symlink
  # into this checkout, which GNU install refuses to copy onto itself.
  if cmp -s "$source" "$target"; then
    return 0
  fi
  if [[ -e $target ]]; then
    cp -p "$target" "$target.before-zsh-setup.$stamp"
    printf 'Backed up %s to %s\n' "$target" "$target.before-zsh-setup.$stamp"
  fi
  # Replace rather than write through a symlink that points somewhere else.
  rm -f "$target"
  install -m 0644 "$source" "$target"
}

install_managed "$script_dir/dotfiles/zshrc" "$zdotdir/.zshrc"
install_managed "$script_dir/dotfiles/zsh_plugins.txt" "$zdotdir/.zsh_plugins.txt"

mkdir -p "$config_home/zsh"
for fragment in "$script_dir"/dotfiles/config/zsh/*.zsh; do
  target="$config_home/zsh/$(basename "$fragment")"
  cmp -s "$fragment" "$target" || install -m 0644 "$fragment" "$target"
done

# workstation-bootstrap.sh also declares this clone in [bootstrap.repos].
if [[ ! -d $HOME/.antidote ]]; then
  git clone https://github.com/mattmc3/antidote.git "$HOME/.antidote"
fi

if [[ $(uname -s) == Darwin ]]; then
  login_shell=$(dscl . -read "/Users/$USER" UserShell | awk '{print $2}')
else
  login_shell=$(getent passwd "$USER" | cut -d: -f7)
fi
if [[ $login_shell != "$zsh_path" ]]; then
  if ! grep -Fqx "$zsh_path" /etc/shells; then
    printf '%s is not listed in /etc/shells; add it, then rerun.\n' "$zsh_path" >&2
    exit 1
  fi
  printf 'Changing the login shell from %s to %s\n' "$login_shell" "$zsh_path"
  chsh -s "$zsh_path"
fi

if [[ ! -f $HOME/.p10k.zsh ]]; then
  # The backticks are documentation, not command substitution.
  # shellcheck disable=SC2016
  printf '\nNo ~/.p10k.zsh on this machine; run `p10k configure` in the new shell.\n'
fi
printf '\nZsh setup complete. Start a new shell (or log in again for the login shell).\n'
