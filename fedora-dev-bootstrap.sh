#!/usr/bin/env bash
# Bootstrap a Fedora workstation.
#
# This covers only the host layer that needs root and that mise cannot own:
# RPM Fusion, Steam, and on hosts with a supported NVIDIA GPU the akmod driver
# (signed for Secure Boot) and the NVIDIA Container Toolkit for Podman. It then
# hands over to workstation-bootstrap.sh, which installs the dnf baseline and
# every user tool from mise/workstation.toml. Every step is safe to rerun.

set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

usage() {
  cat <<'EOF'
Usage: ./fedora-dev-bootstrap.sh [--work] [mise bootstrap flags]

Sets up RPM Fusion, Steam (x86_64), and on NVIDIA hosts the akmod driver and
the NVIDIA Container Toolkit, then runs workstation-bootstrap.sh with the same
arguments.

  -h, --help   Show this help and change nothing.
  --dry-run    Print the Fedora host steps instead of running them, then pass
               --dry-run to workstation-bootstrap.sh (see the README for what
               that still updates).

See `mise bootstrap --help` for the other flags.
EOF
}

# Inspection flags are handled before anything can call sudo.
dry_run=false
for arg in "$@"; do
  case $arg in
    -h | --help)
      usage
      exit 0
      ;;
    -n | --dry-run) dry_run=true ;;
  esac
done

if [[ $EUID -eq 0 ]]; then
  printf 'Run this as your own user; it calls sudo where root is needed.\n' >&2
  exit 1
fi
if ! command -v dnf >/dev/null 2>&1 || ! command -v rpm >/dev/null 2>&1; then
  printf 'dnf not found; this script is for Fedora. Use ./workstation-bootstrap.sh.\n' >&2
  exit 1
fi

step() { printf '\n==> %s\n' "$*"; }
# Run a command that changes the host, or only print it with --dry-run.
run() {
  if $dry_run; then
    printf 'would run: %s\n' "$*"
  else
    "$@"
  fi
}
notes=()

# Classify the NVIDIA display controllers. The current driver (595+) supports
# Turing and newer; every device ID in its supported-chips table is 0x1E02 or
# higher. Older GPUs need a legacy branch, which this script does not choose.
nvidia_state=none
for dev in /sys/bus/pci/devices/*; do
  [[ -r $dev/vendor && -r $dev/class && -r $dev/device ]] || continue
  read -r vendor <"$dev/vendor"
  read -r class <"$dev/class"
  read -r device <"$dev/device"
  # Vendor 0x10de is NVIDIA; PCI class 0x03xxxx is a display controller.
  [[ $vendor == 0x10de && $class == 0x03* ]] || continue
  if ((device >= 0x1e00)); then
    [[ $nvidia_state == legacy ]] || nvidia_state=current
  else
    nvidia_state=legacy
    legacy_device=$device
  fi
done

if $dry_run; then
  printf 'Dry run: printing the Fedora host steps without running them.\n'
fi

# RPM Fusion free and nonfree: https://rpmfusion.org/Configuration
step 'RPM Fusion'
if rpm -q rpmfusion-free-release rpmfusion-nonfree-release >/dev/null 2>&1; then
  printf 'Already installed.\n'
else
  fedora_release=$(rpm -E %fedora)
  run sudo dnf install --assumeyes \
    "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fedora_release}.noarch.rpm" \
    "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fedora_release}.noarch.rpm"
fi

step 'Steam'
if [[ $(uname -m) == x86_64 ]]; then
  run sudo dnf install --assumeyes steam
else
  printf 'Skipped: RPM Fusion builds Steam only for x86_64.\n'
fi

case $nvidia_state in
  none)
    step 'No NVIDIA GPU found; skipping the driver and Container Toolkit'
    ;;
  legacy)
    step 'NVIDIA GPU too old for the current driver; leaving the driver alone'
    notes+=("NVIDIA device ${legacy_device} predates Turing, which the current driver requires. For Maxwell or Pascal install the legacy branch by hand (sudo dnf install akmod-nvidia-580xx xorg-x11-drv-nvidia-580xx); see https://rpmfusion.org/Howto/NVIDIA. The Container Toolkit was skipped too.")
    ;;
  current)
    # Secure Boot only loads modules signed by an enrolled key. akmods signs
    # each build with its local key, so create that key once and queue it for
    # MOK enrollment before the first driver build.
    step 'NVIDIA driver (akmod)'
    run sudo dnf install --assumeyes akmods mokutil openssl
    if grep -q 'SecureBoot enabled' < <(mokutil --sb-state 2>/dev/null); then
      akmods_key=/etc/pki/akmods/certs/public_key.der
      if $dry_run; then
        printf 'would create the akmods signing key if missing and queue it for MOK enrollment if not enrolled\n'
      else
        if ! sudo test -f "$akmods_key"; then
          sudo kmodgenca -a
        fi
        key_state=$(sudo mokutil --test-key "$akmods_key" 2>&1 || true)
        if [[ $key_state == *'is not enrolled'* ]]; then
          printf 'Choose a one-time password; the MOK manager asks for it at the next boot.\n'
          sudo mokutil --import "$akmods_key"
          notes+=('Reboot, choose "Enroll MOK" in the blue MOK manager, and enter the one-time password. Without it the NVIDIA module will not load.')
        else
          # Already enrolled, or already queued for enrollment at the next boot.
          printf '%s\n' "$key_state"
        fi
      fi
    fi
    run sudo dnf install --assumeyes akmod-nvidia xorg-x11-drv-nvidia-cuda

    # Build for the running kernel now, so a failure shows up here. That needs
    # its kernel-devel, which may be gone if the host has not rebooted into the
    # newest kernel; akmods then builds for that kernel at the next boot.
    running_kernel=$(uname -r)
    if $dry_run; then
      printf 'would build the NVIDIA module for %s if its kernel-devel is available\n' "$running_kernel"
    elif rpm -q "kernel-devel-$running_kernel" >/dev/null 2>&1 \
      || sudo dnf install --assumeyes "kernel-devel-$running_kernel"; then
      if ! sudo akmods --force --kernels "$running_kernel"; then
        notes+=("The NVIDIA module failed to build for $running_kernel; check /var/cache/akmods/nvidia/*.failed.log.")
      fi
    else
      notes+=("kernel-devel-$running_kernel is not available, so the NVIDIA module was not built now. Reboot into the newest kernel; akmods builds it during boot.")
    fi

    # https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html
    step 'NVIDIA Container Toolkit'
    toolkit_repo=/etc/yum.repos.d/nvidia-container-toolkit.repo
    if [[ -s $toolkit_repo ]]; then
      printf 'Repository already configured.\n'
    elif $dry_run; then
      printf 'would download the repository file to %s\n' "$toolkit_repo"
    else
      # Download to a temporary file first, so a failed download never leaves
      # an empty repository file that a rerun would mistake for a configured one.
      repo_download=$(mktemp)
      trap 'rm -f "$repo_download"' EXIT
      curl --proto '=https' --tlsv1.2 -fsSL -o "$repo_download" \
        https://nvidia.github.io/libnvidia-container/stable/rpm/nvidia-container-toolkit.repo
      sudo install -m 0644 "$repo_download" "$toolkit_repo"
    fi
    run sudo dnf install --assumeyes nvidia-container-toolkit
    # Toolkit 1.18+ regenerates the Podman CDI spec (/var/run/cdi/nvidia.yaml)
    # whenever the driver changes and at every boot.
    run sudo systemctl enable nvidia-cdi-refresh.path nvidia-cdi-refresh.service
    if nvidia-smi -L >/dev/null 2>&1; then
      run sudo systemctl restart nvidia-cdi-refresh.service
    else
      notes+=('The NVIDIA driver is not loaded yet; the Podman CDI spec is generated at the next boot. Test with: podman run --rm --device nvidia.com/gpu=all --security-opt=label=disable ubuntu nvidia-smi -L')
    fi
    # The legacy OCI hook conflicts with CDI device injection.
    if [[ -e /usr/share/containers/oci/hooks.d/oci-nvidia-hook.json ]]; then
      notes+=('Remove /usr/share/containers/oci/hooks.d/oci-nvidia-hook.json; it conflicts with CDI.')
    fi
    ;;
esac

step 'mise workstation bootstrap'
"$script_dir/workstation-bootstrap.sh" "$@"

if ((${#notes[@]})); then
  printf '\nStill to do:\n'
  printf -- '- %s\n' "${notes[@]}"
fi
