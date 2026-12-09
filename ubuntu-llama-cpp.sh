#!/usr/bin/env bash
# Install a prebuilt llama.cpp release (llama-server, llama-bench, ...) on an
# x86_64 Linux host, in the user's home directory. No root, no compiler.
#
# Upstream publishes a CUDA build for Ubuntu with every release. The CUDA
# runtime libraries ship in a second archive that is unpacked into the same
# directory, so the host needs only the NVIDIA driver (no CUDA toolkit).
#
# Each release is kept in its own directory under ~/.local/opt/llama.cpp, and
# `current` points at the active one, so a bad build is a one-line rollback.
# Every step is safe to rerun.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./ubuntu-llama-cpp.sh [--backend NAME] [--tag bNNNNN] [--min-age-hours N] [--dry-run]

Downloads a llama.cpp release for x86_64 Ubuntu, checks it against the SHA-256
that GitHub publishes for the file, and installs it under
${LLAMA_CPP_HOME:-~/.local/opt/llama.cpp}/<tag>-<backend>/. Then it points
`current` at it and links the main tools into ~/.local/bin: llama-server,
llama-cli, llama-bench, llama-quantize, llama-gguf-split, llama-perplexity.

  --backend NAME     cuda-12.8 (default), cuda-13.5, vulkan, or cpu. The
                     cuda-13.5 build needs a driver that supports CUDA 13.5;
                     nvidia-smi shows the highest CUDA version the driver
                     supports.
  --tag bNNNNN       Install that release instead of the newest eligible one.
  --min-age-hours N  Skip releases published less than N hours ago (default
                     24, the same cooldown the mise config uses for llama.cpp
                     on the Mac). Ignored with --tag.
  -n, --dry-run      Resolve and print the release, download nothing.
  -h, --help         Show this help and change nothing.

A CUDA install is about 1.1 GB per release. Old releases stay until you delete
their directories; the `current` link never points at a deleted one unless you
remove the release it names.

Set GITHUB_TOKEN to avoid GitHub's low rate limit for anonymous API calls.
EOF
}

backend=cuda-12.8
tag=
min_age=24
dry_run=false
while (($#)); do
  case $1 in
    -h | --help)
      usage
      exit 0
      ;;
    -n | --dry-run) dry_run=true ;;
    --backend | --tag | --min-age-hours)
      if (($# < 2)); then
        printf '%s needs a value.\n\n' "$1" >&2
        usage >&2
        exit 2
      fi
      case $1 in
        --backend) backend=$2 ;;
        --tag) tag=$2 ;;
        --min-age-hours) min_age=$2 ;;
      esac
      shift
      ;;
    *)
      printf 'Unknown option: %s\n\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

case $backend in
  cuda-12.8 | cuda-13.5 | vulkan | cpu) ;;
  *)
    printf 'Unknown backend: %s (use cuda-12.8, cuda-13.5, vulkan, or cpu)\n' "$backend" >&2
    exit 2
    ;;
esac
if [[ -n $tag && ! $tag =~ ^b[0-9]+$ ]]; then
  printf 'Tag must look like b13082, not: %s\n' "$tag" >&2
  exit 2
fi
if [[ ! $min_age =~ ^[0-9]+$ ]]; then
  printf '--min-age-hours must be a whole number, not: %s\n' "$min_age" >&2
  exit 2
fi
if [[ $EUID -eq 0 ]]; then
  printf 'Run this as your own user; it installs into your home directory.\n' >&2
  exit 1
fi
if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
  printf 'This script installs the x86_64 Linux builds only.\n' >&2
  exit 1
fi
for tool in curl tar python3 sha256sum; do
  command -v "$tool" >/dev/null 2>&1 || {
    printf 'Missing required tool: %s\n' "$tool" >&2
    exit 1
  }
done

step() { printf '\n==> %s\n' "$*"; }

root=${LLAMA_CPP_HOME:-$HOME/.local/opt/llama.cpp}
bin_dir=$HOME/.local/bin

# Pick the release and print one line per field: tag, then URL, SHA-256 and size
# for the main archive, then the same three for the CUDA runtime archive (empty
# for non-CUDA backends). python3 is only used to read the GitHub API reply.
step "Resolving the llama.cpp release (backend: $backend)"
resolved=$(
  python3 -I - "$backend" "$tag" "$min_age" <<'PY'
import json, os, re, sys, urllib.error, urllib.request
from datetime import datetime, timedelta, timezone

backend, want_tag, min_age = sys.argv[1], sys.argv[2], int(sys.argv[3])
api = "https://api.github.com/repos/ggml-org/llama.cpp/releases"
headers = {"Accept": "application/vnd.github+json", "User-Agent": "linux_setup-llama-cpp"}
if os.environ.get("GITHUB_TOKEN"):
    headers["Authorization"] = "Bearer " + os.environ["GITHUB_TOKEN"]

def get(url):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=30) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        hint = " (anonymous rate limit; set GITHUB_TOKEN)" if e.code in (403, 429) else ""
        sys.exit(f"GitHub API {e.code} for {url}{hint}")
    except OSError as e:
        sys.exit(f"Could not reach GitHub: {e}")

def pick(rel):
    tag = rel["tag_name"]
    if backend == "cpu":
        names = [f"llama-{tag}-bin-ubuntu-x64.tar.gz"]
    elif backend == "vulkan":
        names = [f"llama-{tag}-bin-ubuntu-vulkan-x64.tar.gz"]
    else:
        names = [f"llama-{tag}-bin-ubuntu-{backend}-x64.tar.gz",
                 f"cudart-llama-{tag}-bin-ubuntu-{backend}-x64.tar.gz"]
    assets = {a["name"]: a for a in rel["assets"]}
    if any(n not in assets for n in names):
        return None
    out = [tag]
    for n in names:
        a = assets[n]
        digest = a.get("digest") or ""
        if not digest.startswith("sha256:"):
            sys.exit(f"No SHA-256 digest published for {n}; refusing to install it.")
        out += [a["browser_download_url"], digest[7:], str(a["size"])]
    return out + [""] * (7 - len(out))

if want_tag:
    rels = [get(f"{api}/tags/{want_tag}")]
else:
    rels = get(f"{api}?per_page=30")
cutoff = datetime.now(timezone.utc) - timedelta(hours=min_age)
for rel in rels:
    # Upstream marks every bNNNNN build as a pre-release, so only drafts and
    # tags that are not build numbers (such as v1.1.1) are skipped.
    if rel.get("draft") or not re.fullmatch(r"b\d+", rel["tag_name"]):
        continue
    published = datetime.fromisoformat(rel["published_at"].replace("Z", "+00:00"))
    if not want_tag and published > cutoff:
        continue
    found = pick(rel)
    if found:
        print("\n".join(found))
        sys.exit(0)
sys.exit("No eligible llama.cpp release has the needed files for backend " + backend)
PY
)
mapfile -t fields <<<"$resolved"
rel_tag=${fields[0]}
main_url=${fields[1]}
main_sha=${fields[2]}
main_size=${fields[3]}
rt_url=${fields[4]:-}
rt_sha=${fields[5]:-}
rt_size=${fields[6]:-}

dest=$root/$rel_tag-$backend
printf 'Release:  %s\nInstall:  %s\nArchive:  %s (%d MiB)\n' \
  "$rel_tag" "$dest" "${main_url##*/}" "$((main_size / 1048576))"
if [[ -n $rt_url ]]; then
  printf 'Runtime:  %s (%d MiB)\n' "${rt_url##*/}" "$((rt_size / 1048576))"
fi

if $dry_run; then
  printf '\nDry run: nothing downloaded or installed.\n'
  exit 0
fi

if [[ -x $dest/llama-server ]]; then
  step "Already installed: $dest"
else
  mkdir -p "$root"
  work=$(mktemp -d "$root/.download.XXXXXX")
  trap 'rm -rf "$work"' EXIT

  fetch() { # url sha256 file
    step "Downloading ${1##*/}"
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --progress-bar -o "$work/$3" "$1"
    printf '%s  %s\n' "$2" "$work/$3" | sha256sum --check --status \
      || {
        printf 'SHA-256 mismatch for %s; nothing was installed.\n' "$3" >&2
        exit 1
      }
  }

  fetch "$main_url" "$main_sha" main.tar.gz
  [[ -z $rt_url ]] || fetch "$rt_url" "$rt_sha" runtime.tar.gz

  step "Unpacking"
  mkdir "$work/tree"
  tar -xzf "$work/main.tar.gz" -C "$work/tree" --strip-components=1
  [[ -z $rt_url ]] || tar -xzf "$work/runtime.tar.gz" -C "$work/tree" --strip-components=1
  [[ -x $work/tree/llama-server ]] || {
    printf 'The archive has no llama-server; nothing was installed.\n' >&2
    exit 1
  }
  mv "$work/tree" "$dest"
fi

step "Linking"
ln -sfn "$dest" "$root/current"
mkdir -p "$bin_dir"
for tool in llama-server llama-cli llama-bench llama-quantize llama-gguf-split llama-perplexity; do
  [[ -x $dest/$tool ]] && ln -sfn "$root/current/$tool" "$bin_dir/$tool"
done
printf '%s -> %s\n' "$root/current" "$dest"

step "Check"
# The CUDA build prints the GPU it found, which also proves the runtime libraries
# and the driver line up. A failure here is reported, not fatal: the files are
# in place and the message says what is missing.
if ! "$dest/llama-server" --version 2>&1 | head -n 6; then
  printf 'llama-server did not start; see the message above.\n' >&2
fi
case ":$PATH:" in
  *":$bin_dir:"*) ;;
  *) printf '\nNote: %s is not on PATH in this shell; start a new login shell or add it.\n' "$bin_dir" ;;
esac
