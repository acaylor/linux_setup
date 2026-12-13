#!/usr/bin/env bash
# Refresh the published app configs in dotfiles/config from the private repos
# they are maintained in, so the public copies match what is actually in use.
#
#   dotfiles/sync-public.sh           copy, then review with `git diff`
#   dotfiles/sync-public.sh --check   report drift and write nothing
#
# Sources are read from their committed HEAD, never the working tree, so
# uncommitted local edits are not published:
#   DOTFILES_GIT_DIR  bare repo behind the `dot` alias (default ~/.dotfiles)
#   AGENTS_HOME       agent settings repo clone, for opencode
#
# Every file is refused if it contains a private IPv4 address, a private key or
# a token-shaped string. Names that must never be published but are not
# pattern-shaped (internal hostnames, for example) go one per line in
# PUBLISH_DENY_FILE (default ~/.config/linux_setup/publish-deny.txt), which
# stays outside this repository.

set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dest="$script_dir/config"
dotfiles_git_dir=${DOTFILES_GIT_DIR:-$HOME/.dotfiles}
agents_home=${AGENTS_HOME:-$HOME/sourcecode/private/tools/agents-home}
deny_file=${PUBLISH_DENY_FILE:-$HOME/.config/linux_setup/publish-deny.txt}

check=false
case ${1:-} in
  --check) check=true ;;
  "") ;;
  *)
    printf 'usage: %s [--check]\n' "$0" >&2
    exit 2
    ;;
esac

# Published app directories. Files under these in dotfiles/config that no
# source provides are stale and get removed. dotfiles/config/zsh is not listed:
# zsh-setup.sh owns it.
apps=(btop ghostty git kitty nvim opencode zed zellij)

# Paths under ~/.config in the dotfiles repo to publish (a directory publishes
# every tracked file below it).
dot_paths=(
  .config/btop/btop.conf
  .config/ghostty/config.ghostty
  .config/git/ignore
  .config/kitty/kitty.conf
  .config/nvim
  .config/zed/settings.json
  .config/zellij/config.kdl
)
agents_opencode=profiles/home/agents/opencode/opencode.json

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

for repo in "$dotfiles_git_dir" "$agents_home"; do
  if ! git --git-dir="$repo" rev-parse --verify -q HEAD >/dev/null 2>&1 \
    && ! git -C "$repo" rev-parse --verify -q HEAD >/dev/null 2>&1; then
    printf 'source repository not found: %s\n' "$repo" >&2
    exit 1
  fi
done

while IFS= read -r path; do
  out="$stage/${path#.config/}"
  mkdir -p "$(dirname "$out")"
  git --git-dir="$dotfiles_git_dir" show "HEAD:$path" >"$out"
done < <(git --git-dir="$dotfiles_git_dir" ls-tree -r --full-tree --name-only HEAD -- "${dot_paths[@]}")

mkdir -p "$stage/opencode"
git -C "$agents_home" show "HEAD:$agents_opencode" >"$stage/opencode/opencode.json"

for path in "${dot_paths[@]}"; do
  if [[ ! -e "$stage/${path#.config/}" ]]; then
    printf 'not tracked in %s: %s\n' "$dotfiles_git_dir" "$path" >&2
    exit 1
  fi
done

private_ipv4='(^|[^0-9.])(10(\.[0-9]{1,3}){3}|192\.168(\.[0-9]{1,3}){2}|172\.(1[6-9]|2[0-9]|3[01])(\.[0-9]{1,3}){2})([^0-9.]|$)'
secret_shapes='-----BEGIN [A-Z ]*PRIVATE KEY-----|(^|[^A-Za-z0-9])(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{20,}|xox[abpr]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16})'
refused=0
if grep -rlE "$private_ipv4" "$stage" >/dev/null; then
  grep -rlE "$private_ipv4" "$stage" | sed "s|^$stage/|private IPv4 address in: |" >&2
  refused=1
fi
if grep -rlE -- "$secret_shapes" "$stage" >/dev/null; then
  grep -rlE -- "$secret_shapes" "$stage" | sed "s|^$stage/|key or token in: |" >&2
  refused=1
fi
if [[ -s $deny_file ]] && grep -rlFi -f <(grep -v '^[[:space:]]*\(#\|$\)' "$deny_file") "$stage" >/dev/null; then
  grep -rlFi -f <(grep -v '^[[:space:]]*\(#\|$\)' "$deny_file") "$stage" \
    | sed "s|^$stage/|denied name (from $deny_file) in: |" >&2
  refused=1
fi
if ((refused)); then
  printf 'Refusing to publish. Fix the source or stop publishing that file.\n' >&2
  exit 1
fi

drift=0
for app in "${apps[@]}"; do
  if ! diff -rq "$stage/$app" "$dest/$app" >/dev/null 2>&1; then
    drift=1
    if $check; then
      diff -rq "$stage/$app" "$dest/$app" 2>&1 | sed "s|$stage/|source/|g; s|$dest/|published/|g" || true
    fi
  fi
done

if $check; then
  if ((drift)); then
    printf 'dotfiles/config differs from the sources; run %s\n' "$0" >&2
    exit 1
  fi
  printf 'dotfiles/config matches the sources\n'
  exit 0
fi

for app in "${apps[@]}"; do
  rm -rf "${dest:?}/$app"
  cp -R "$stage/$app" "$dest/$app"
done
printf 'Updated dotfiles/config; review with: git diff --stat -- dotfiles/config\n'
