#!/usr/bin/env bash
# Install the packages needed to profile an Ubuntu host: a compiler, disk and
# memory benchmarks, SMART and NVMe readers, and optionally the CUDA toolkit
# for GPU tests and for building CUDA software such as llama.cpp.
#
# This is the small, apt-only alternative to workstation-bootstrap.sh for hosts
# that are not workstations (for example a GPU inference box). The packages
# that overlap with mise/workstation.toml (build-essential, lm-sensors,
# nvme-cli, smartmontools) are the same native packages, so running the full
# bootstrap later conflicts with nothing here. Every step is safe to rerun.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./ubuntu-profiling-tools.sh [--cuda] [--dry-run]

Installs, with apt:
  build-essential  gcc and make, to build membench.c and similar test programs
  fio              storage benchmark
  smartmontools    SMART health and wear (smartctl)
  nvme-cli         NVMe health, firmware and link details
  lm-sensors       CPU, NVMe and DIMM temperatures
  dmidecode        DIMM speed, vendor and part number (run it with sudo)
  numactl          NUMA and memory-policy control for memory tests
  pciutils         lspci, for PCIe link speed and width

  --cuda       Also install Ubuntu's nvidia-cuda-toolkit and cmake, for GPU
               tests and for building CUDA software. Installed without
               recommended packages, so the NVIDIA driver is not touched. The
               distribution's toolkit can be older than the driver's CUDA
               version; it still runs on the newer driver. llama.cpp does not
               need it: ubuntu-llama-cpp.sh installs a prebuilt CUDA release.
  -n, --dry-run  Print what would be installed and change nothing.
  -h, --help     Show this help and change nothing.

Run it from a terminal where sudo can ask for a password. On a host without
this repository, copy it over first:
  scp ubuntu-profiling-tools.sh HOST: && ssh -t HOST './ubuntu-profiling-tools.sh --cuda'
EOF
}

with_cuda=false
dry_run=false
for arg in "$@"; do
  case $arg in
    -h | --help)
      usage
      exit 0
      ;;
    -n | --dry-run) dry_run=true ;;
    --cuda) with_cuda=true ;;
    *)
      printf 'Unknown option: %s\n\n' "$arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ $EUID -eq 0 ]]; then
  printf 'Run this as your own user; it calls sudo where root is needed.\n' >&2
  exit 1
fi
if ! command -v apt-get >/dev/null 2>&1 || ! command -v dpkg-query >/dev/null 2>&1; then
  printf 'apt-get not found; this script is for Ubuntu and Debian.\n' >&2
  exit 1
fi

step() { printf '\n==> %s\n' "$*"; }

packages=(build-essential fio smartmontools nvme-cli lm-sensors dmidecode numactl pciutils)
if $with_cuda; then
  packages+=(nvidia-cuda-toolkit cmake)
fi

# Only the packages that are not installed yet, so a rerun asks for no password.
missing=()
for pkg in "${packages[@]}"; do
  status=$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || true)
  [[ $status == 'install ok installed' ]] || missing+=("$pkg")
done

step "Packages: ${packages[*]}"
if ((${#missing[@]} == 0)); then
  printf 'All of them are already installed.\n'
else
  printf 'To install: %s\n' "${missing[*]}"
  if $dry_run; then
    printf 'would run: sudo apt-get update\n'
    printf 'would run: sudo apt-get install --yes --no-install-recommends %s\n' "${missing[*]}"
  else
    sudo apt-get update
    sudo env DEBIAN_FRONTEND=noninteractive \
      apt-get install --yes --no-install-recommends "${missing[@]}"
  fi
fi

if ! $dry_run; then
  step 'Installed versions'
  gcc --version | head -n 1
  fio --version
  smartctl --version | head -n 1
  nvme version
  if $with_cuda; then
    nvcc --version | tail -n 1
    cmake --version | head -n 1
  fi
fi
