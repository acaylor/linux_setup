#!/usr/bin/env bash
# Install rex on Fedora from its signed dnf repository (stable channel). The
# repo file matches https://pkgs.superlogical.com/rex/rex.repo; it is written
# here rather than downloaded so the URL and key cannot change underneath it.
# $basearch is expanded by dnf, not by the shell.

set -euo pipefail

sudo install -m 0644 /dev/stdin /etc/yum.repos.d/rex.repo <<'REPO'
[rex]
name=Rex (stable)
baseurl=https://pkgs.superlogical.com/rex/rpm/stable/$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=https://pkgs.superlogical.com/rex/keys/rex.asc
REPO
sudo dnf install --assumeyes rex
