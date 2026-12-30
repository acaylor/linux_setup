#!/usr/bin/env bash
# Build or update llama.cpp's llama-server from source and symlink it into
# ~/.local/bin. Supports macOS (Metal) and Linux (CUDA, HIP, Vulkan, or CPU).

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: update-llama-cpp.sh [REF]

Build or update llama.cpp's llama-server from source and symlink it into
${LLAMA_CPP_PREFIX:-~/.local}/bin/llama-server.

  REF                Git tag, branch, or commit to build (default: master,
                     fast-forwarded from origin).
  -h, --help         Show this help and change nothing.

Environment overrides:
  LLAMA_CPP_DIR      Clone path (default: ~/sourcecode/open-source/llama.cpp
                     if ~/sourcecode/open-source exists, else
                     ~/sourcecode/llama.cpp)
  LLAMA_CPP_PREFIX   Install prefix (default: ~/.local)
  LLAMA_CPP_BACKEND  auto|metal|cuda|vulkan|hip|cpu (default: auto)
  LLAMA_CPP_CLEAN    Set to 1 to wipe build/ before configuring
EOF
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
esac

REPO_URL="https://github.com/ggml-org/llama.cpp.git"
if [ -n "${LLAMA_CPP_DIR:-}" ]; then
  SRC_DIR="$LLAMA_CPP_DIR"
elif [ -d "$HOME/sourcecode/open-source" ]; then
  SRC_DIR="$HOME/sourcecode/open-source/llama.cpp"
else
  SRC_DIR="$HOME/sourcecode/llama.cpp"
fi
PREFIX="${LLAMA_CPP_PREFIX:-$HOME/.local}"
REF="${1:-${LLAMA_CPP_REF:-master}}"
BACKEND="${LLAMA_CPP_BACKEND:-auto}"
BUILD_DIR="$SRC_DIR/build"

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: required command '$1' not found on PATH" >&2
    exit 1
  fi
}

need_cmd git
need_cmd cmake

OS="$(uname -s)"
if [ "$OS" = "Darwin" ]; then
  JOBS="$(sysctl -n hw.ncpu)"
else
  JOBS="$(nproc)"
fi

# 1. Clone or update the source tree
if [ ! -d "$SRC_DIR/.git" ]; then
  mkdir -p "$(dirname "$SRC_DIR")"
  echo "==> Cloning llama.cpp into $SRC_DIR"
  git clone "$REPO_URL" "$SRC_DIR"
else
  echo "==> Fetching latest refs in $SRC_DIR"
  git -C "$SRC_DIR" fetch --tags --prune origin
fi

if [ "$REF" = "master" ]; then
  git -C "$SRC_DIR" checkout master
  git -C "$SRC_DIR" pull --ff-only origin master
else
  git -C "$SRC_DIR" checkout --detach "$REF"
fi

echo "==> Building commit $(git -C "$SRC_DIR" rev-parse --short HEAD) (ref: $REF)"

# 2. Detect GPU backend when set to auto
if [ "$BACKEND" = "auto" ]; then
  if [ "$OS" = "Darwin" ]; then
    BACKEND="metal"
  elif command -v nvcc >/dev/null 2>&1; then
    BACKEND="cuda"
  elif command -v hipcc >/dev/null 2>&1; then
    BACKEND="hip"
  elif command -v glslc >/dev/null 2>&1 || (command -v pkg-config >/dev/null 2>&1 && pkg-config --exists vulkan); then
    BACKEND="vulkan"
  else
    BACKEND="cpu"
  fi
fi

echo "==> Backend: $BACKEND ($OS, $JOBS jobs)"

CMAKE_ARGS=(
  -S "$SRC_DIR"
  -B "$BUILD_DIR"
  -DCMAKE_BUILD_TYPE=Release
  -DLLAMA_OPENSSL=ON
  -DLLAMA_BUILD_SERVER=ON
  -DLLAMA_BUILD_TESTS=OFF
  -DLLAMA_BUILD_EXAMPLES=OFF
  -DGGML_NATIVE=ON
)

case "$BACKEND" in
  metal)
    # Metal and Accelerate are enabled by default on macOS.
    if [ "$OS" = "Darwin" ] && command -v brew >/dev/null 2>&1; then
      OPENSSL_PREFIX="$(brew --prefix openssl@3 2>/dev/null || true)"
      if [ -n "$OPENSSL_PREFIX" ] && [ -d "$OPENSSL_PREFIX" ]; then
        CMAKE_ARGS+=(-DOPENSSL_ROOT_DIR="$OPENSSL_PREFIX")
      fi
    fi
    ;;
  cuda)
    CMAKE_ARGS+=(-DGGML_CUDA=ON)
    ;;
  vulkan)
    CMAKE_ARGS+=(-DGGML_VULKAN=ON)
    ;;
  hip)
    CMAKE_ARGS+=(-DGGML_HIP=ON)
    ;;
  cpu) ;;
  *)
    echo "error: unknown LLAMA_CPP_BACKEND '$BACKEND' (expected auto|metal|cuda|vulkan|hip|cpu)" >&2
    exit 1
    ;;
esac

if [ "${LLAMA_CPP_CLEAN:-0}" = "1" ]; then
  echo "==> Cleaning $BUILD_DIR"
  rm -rf "$BUILD_DIR"
fi

# 3. Configure and build only llama-server
cmake "${CMAKE_ARGS[@]}"
cmake --build "$BUILD_DIR" --config Release --target llama-server -j "$JOBS"

# 4. Symlink into ~/.local/bin (keeps shared libs libllama/libggml beside the binary in build/bin)
mkdir -p "$PREFIX/bin"
ln -sfn "$BUILD_DIR/bin/llama-server" "$PREFIX/bin/llama-server"

echo "==> Installed: $PREFIX/bin/llama-server -> $BUILD_DIR/bin/llama-server"
"$PREFIX/bin/llama-server" --version
