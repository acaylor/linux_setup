#!/usr/bin/env bash
# Bootstrap a Fedora workstation.
#
# This covers only the host layer that needs root and that mise cannot own:
# RPM Fusion, Steam, and on NVIDIA hosts the akmod driver (signed for Secure
# Boot) and the NVIDIA Container Toolkit for Podman. It then hands over to
# workstation-bootstrap.sh, which installs the dnf baseline and every user tool
# from mise/workstation.toml. Every step is safe to rerun.
#
# Usage: ./fedora-dev-bootstrap.sh [--work] [mise bootstrap flags]

set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

if [[ $EUID -eq 0 ]]; then
  printf 'Run this as your own user; it calls sudo where root is needed.\n' >&2
  exit 1
fi
if ! command -v dnf >/dev/null 2>&1 || ! command -v rpm >/dev/null 2>&1; then
  printf 'dnf not found; this script is for Fedora. Use ./workstation-bootstrap.sh.\n' >&2
  exit 1
fi

step() { printf '\n==> %s\n' "$*"; }
notes=()

has_nvidia_gpu() {
  local dev vendor class
  for dev in /sys/bus/pci/devices/*; do
    [[ -r $dev/vendor && -r $dev/class ]] || continue
    read -r vendor <"$dev/vendor"
    read -r class <"$dev/class"
    # Vendor 0x10de is NVIDIA; PCI class 0x03xxxx is a display controller.
    if [[ $vendor == 0x10de && $class == 0x03* ]]; then
      return 0
    fi
  done
  return 1
}

# RPM Fusion free and nonfree: https://rpmfusion.org/Configuration
step 'RPM Fusion'
if rpm -q rpmfusion-free-release rpmfusion-nonfree-release >/dev/null 2>&1; then
  printf 'Already installed.\n'
else
  fedora_release=$(rpm -E %fedora)
  sudo dnf install --assumeyes \
    "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fedora_release}.noarch.rpm" \
    "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fedora_release}.noarch.rpm"
fi

step 'Steam'
sudo dnf install --assumeyes steam

if has_nvidia_gpu; then
  # Secure Boot only loads modules signed by an enrolled key. akmods signs each
  # build with its local key, so create that key once and queue it for MOK
  # enrollment before the first driver build.
  step 'NVIDIA driver (akmod)'
  sudo dnf install --assumeyes akmods mokutil openssl
  if mokutil --sb-state 2>/dev/null | grep -q 'SecureBoot enabled'; then
    akmods_key=/etc/pki/akmods/certs/public_key.der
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
  sudo dnf install --assumeyes akmod-nvidia xorg-x11-drv-nvidia-cuda
  # Build now rather than at the next boot, so a failure shows up here.
  sudo akmods --force --kernels "$(uname -r)"

  # https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html
  step 'NVIDIA Container Toolkit'
  toolkit_repo=/etc/yum.repos.d/nvidia-container-toolkit.repo
  if [[ ! -f $toolkit_repo ]]; then
    curl --proto '=https' --tlsv1.2 -fsSL \
      https://nvidia.github.io/libnvidia-container/stable/rpm/nvidia-container-toolkit.repo \
      | sudo tee "$toolkit_repo" >/dev/null
  fi
  sudo dnf install --assumeyes nvidia-container-toolkit
  # Toolkit 1.18+ regenerates the Podman CDI spec (/var/run/cdi/nvidia.yaml)
  # whenever the driver changes and at every boot.
  sudo systemctl enable nvidia-cdi-refresh.path nvidia-cdi-refresh.service
  if nvidia-smi -L >/dev/null 2>&1; then
    sudo systemctl restart nvidia-cdi-refresh.service
  else
    notes+=('The NVIDIA driver is not loaded yet; the Podman CDI spec is generated at the next boot. Test with: podman run --rm --device nvidia.com/gpu=all --security-opt=label=disable ubuntu nvidia-smi -L')
  fi
  # The legacy OCI hook conflicts with CDI device injection.
  if [[ -e /usr/share/containers/oci/hooks.d/oci-nvidia-hook.json ]]; then
    notes+=('Remove /usr/share/containers/oci/hooks.d/oci-nvidia-hook.json; it conflicts with CDI.')
  fi
else
  step 'No NVIDIA GPU found; skipping the driver and Container Toolkit'
fi

step 'mise workstation bootstrap'
"$script_dir/workstation-bootstrap.sh" "$@"

if ((${#notes[@]})); then
  printf '\nStill to do:\n'
  printf -- '- %s\n' "${notes[@]}"
fi
