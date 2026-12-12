#!/usr/bin/env bash
# Merge the shared Claude Code and codex settings from dotfiles/agents into this
# host's config files. Only the keys in those files change: hooks, status line,
# plugins, codex trusted projects and anything else host-specific stay as they
# are. Safe to rerun; a differing file is backed up first.

set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
stamp=$(date +%Y%m%d%H%M%S)

backup_if_changed() {
  local target=$1 candidate=$2
  if [[ -f $target ]] && cmp -s "$target" "$candidate"; then
    rm -f "$candidate"
    printf 'Unchanged: %s\n' "$target"
    return 0
  fi
  if [[ -f $target ]]; then
    cp -p "$target" "$target.before-agent-config.$stamp"
    printf 'Backed up %s\n' "$target"
  fi
  # Overwrite in place so the file keeps its mode and owner.
  cat "$candidate" >"$target"
  rm -f "$candidate"
  printf 'Updated: %s\n' "$target"
}

# Claude Code: deep-merge the shared JSON over the host's settings.
claude_settings="$HOME/.claude/settings.json"
mkdir -p "$(dirname "$claude_settings")"
[[ -f $claude_settings ]] || printf '{}\n' >"$claude_settings"
merged=$(mktemp)
jq -s '.[0] * .[1]' "$claude_settings" "$script_dir/dotfiles/agents/claude-settings.json" >"$merged"
backup_if_changed "$claude_settings" "$merged"

# codex: replace the shared top-level keys, which TOML requires before the
# first [table].
codex_config="$HOME/.codex/config.toml"
mkdir -p "$(dirname "$codex_config")"
touch "$codex_config"
merged=$(mktemp)
python3 - "$script_dir/dotfiles/agents/codex.toml" "$codex_config" >"$merged" <<'PY'
import re
import sys

shared_path, target_path = sys.argv[1], sys.argv[2]
key_re = re.compile(r"^\s*([A-Za-z0-9_\-\"\.]+)\s*=")
shared = [l.rstrip("\n") for l in open(shared_path) if key_re.match(l)]
shared_keys = {key_re.match(l).group(1) for l in shared}
lines = open(target_path).read().splitlines()
first_table = next((i for i, l in enumerate(lines) if l.lstrip().startswith("[")), len(lines))
head = [l for l in lines[:first_table]
        if not (key_re.match(l) and key_re.match(l).group(1) in shared_keys)]
while head and not head[-1].strip():
    head.pop()
out = shared + head
if first_table < len(lines):
    out += [""] + lines[first_table:]
print("\n".join(out))
PY
backup_if_changed "$codex_config" "$merged"
