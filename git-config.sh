#!/usr/bin/env bash
# Shared global git settings for every workstation. Safe to rerun.
#
# Credential helpers: GitHub goes through gh, and every Gitea server that tea is
# logged in to goes through tea, so run `gh auth login` and `tea login add`
# first. Gitea hosts come from `tea login list`, not from this file, so no
# private hostname lives in this repository.

set -euo pipefail

git config --global user.email "ajcaylor@gmail.com"
git config --global user.name "acaylor"

# delta renders diffs and the interactive (add -p) view.
git config --global core.pager delta
git config --global interactive.diffFilter "delta --color-only"
git config --global delta.navigate true

# Git LFS filters (filter.lfs.*), without touching the current repository.
if command -v git-lfs >/dev/null 2>&1; then
  git lfs install --skip-repo
else
  printf 'git-lfs is not installed; skipping its filters. Run ./workstation-bootstrap.sh first.\n' >&2
fi

# An empty helper first clears helpers inherited from system config, so only the
# named helper answers for that URL.
set_credential_helper() {
  local url=$1 helper=$2
  git config --global --unset-all "credential.$url.helper" || true
  git config --global --add "credential.$url.helper" ""
  git config --global --add "credential.$url.helper" "$helper"
}

if command -v gh >/dev/null 2>&1; then
  set_credential_helper https://github.com '!gh auth git-credential'
  set_credential_helper https://gist.github.com '!gh auth git-credential'
fi

if command -v tea >/dev/null 2>&1; then
  # CSV columns: Name,URL,SSHHost,User,Default.
  while IFS=, read -r _ url _; do
    [[ $url == https://* ]] && set_credential_helper "$url" '!tea login helper'
  done < <(tea login list --output csv 2>/dev/null | tail -n +2)
fi
