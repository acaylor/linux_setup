#!/usr/bin/env bash
# Install the Nerd Fonts that the terminal and editor configs name, per user,
# on Linux. Neither Ubuntu nor Fedora packages Nerd Fonts (their DejaVu and
# Source Code Pro packages are the unpatched fonts).
#
#   Ghostty: font-family = DejaVuSansM Nerd Font Mono      (DejaVuSansMono)
#   Zed:     buffer_font_family = SauceCodePro Nerd Font Mono (SourceCodePro)
#
# The archives come from the official ryanoasis/nerd-fonts release at a pinned
# version and are checked against the SHA-256 that the release publishes in
# SHA-256.txt. Each font goes to its own directory under
# ~/.local/share/fonts/NerdFonts/, with a stamp file recording the version and
# checksum, so a rerun with nothing to do downloads nothing. No root needed.
#
# macOS gets the same fonts from the Homebrew casks in mise/workstation.toml.
# workstation-bootstrap.sh runs this script on Linux.

set -euo pipefail

# To update: pick a release, then copy the two lines for these archives from
# its SHA-256.txt (https://github.com/ryanoasis/nerd-fonts/releases).
version=v3.5.1
fonts=(
  "DejaVuSansMono 9d3f2d60faa790b101903c2984b89c11397fc63b9ce43f2dcd25ffed4fb44e5f"
  "SourceCodePro 50ead7bb7addce27cf4b55f4fffb669b5f1899fece675fad623a2a75a478c8c7"
)

usage() {
  cat <<EOF
Usage: ./nerd-fonts.sh [--dry-run]

Installs the DejaVuSansMono and SourceCodePro Nerd Fonts ($version) into
\${XDG_DATA_HOME:-~/.local/share}/fonts/NerdFonts/ and refreshes the font cache.
Fonts already at this version are skipped. Linux only; on macOS the fonts come
from the Homebrew casks in mise/workstation.toml.

  -n, --dry-run  Print what would be installed, download nothing.
  -h, --help     Show this help and change nothing.
EOF
}

dry_run=false
while (($#)); do
  case $1 in
    -h | --help)
      usage
      exit 0
      ;;
    -n | --dry-run) dry_run=true ;;
    *)
      printf 'Unknown option: %s\n\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [[ $(uname -s) != Linux ]]; then
  printf 'Linux only. On macOS the Nerd Fonts come from the Homebrew casks in mise/workstation.toml.\n' >&2
  exit 1
fi
if [[ $EUID -eq 0 ]]; then
  printf 'Run this as your own user; it installs into your home directory.\n' >&2
  exit 1
fi

font_root=${XDG_DATA_HOME:-$HOME/.local/share}/fonts/NerdFonts
pending=()
for entry in "${fonts[@]}"; do
  read -r name sha <<<"$entry"
  stamp="$font_root/$name/.nerd-fonts-stamp"
  if [[ -f $stamp && $(<"$stamp") == "$version $sha" ]]; then
    printf '%s Nerd Font %s is already installed.\n' "$name" "$version"
  else
    pending+=("$entry")
  fi
done

if ((${#pending[@]} == 0)); then
  exit 0
fi
if $dry_run; then
  for entry in "${pending[@]}"; do
    read -r name _ <<<"$entry"
    printf 'Would install %s Nerd Font %s into %s/%s\n' "$name" "$version" "$font_root" "$name"
  done
  exit 0
fi

for tool in curl tar xz sha256sum; do
  command -v "$tool" >/dev/null 2>&1 || {
    printf 'Missing required tool: %s\n' "$tool" >&2
    exit 1
  }
done

mkdir -p "$font_root"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for entry in "${pending[@]}"; do
  read -r name sha <<<"$entry"
  archive="$work/$name.tar.xz"
  url="https://github.com/ryanoasis/nerd-fonts/releases/download/$version/$name.tar.xz"
  printf 'Downloading %s Nerd Font %s\n' "$name" "$version"
  curl --proto '=https' --tlsv1.2 -fsSL --retry 3 -o "$archive" "$url"
  printf '%s  %s\n' "$sha" "$archive" | sha256sum --check --strict --quiet -

  # Unpack beside the live directory, then swap, so a failed run never leaves
  # a half-installed font behind.
  staged="$font_root/.$name.new"
  rm -rf "$staged"
  mkdir -p "$staged"
  # The archive holds the font files plus LICENSE.txt and README.md, kept
  # with them as the font license asks.
  tar -xJf "$archive" -C "$staged"
  printf '%s %s\n' "$version" "$sha" >"$staged/.nerd-fonts-stamp"
  rm -rf "${font_root:?}/$name"
  mv "$staged" "$font_root/$name"
  printf 'Installed %s into %s/%s\n' "$name" "$font_root" "$name"
done

if command -v fc-cache >/dev/null 2>&1; then
  fc-cache -f "$font_root"
else
  printf 'fc-cache (fontconfig) is not installed; the fonts are in place but the cache was not refreshed.\n' >&2
fi
