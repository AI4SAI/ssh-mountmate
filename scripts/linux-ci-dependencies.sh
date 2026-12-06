#!/usr/bin/env bash
set -euo pipefail

# Ubuntu userspace dependencies for the native build or installed-package tests.
# The runtime job deliberately has no compiler, Cargo, Go, or development headers.
mode=${1:?usage: linux-ci-dependencies.sh build|runtime}
case "$mode" in build|runtime) ;; *) exit 2 ;; esac
export DEBIAN_FRONTEND=noninteractive
apt_options=(-o Acquire::ForceIPv4=true -o Acquire::Retries=5)
apt-get "${apt_options[@]}" update
apt-get "${apt_options[@]}" install -y --no-install-recommends \
  ca-certificates sudo binutils unzip zip python3 jq iproute2 kmod \
  libxkbcommon0 libxkbcommon-x11-0 libwayland-client0 libwayland-cursor0 \
  libwayland-egl1 libgl1-mesa-dri libegl1 libgl1 libgtk-3-0 \
  libayatana-appindicator3-1 libfuse2 fuse3 openssh-client \
  xvfb xauth xdotool x11-utils openbox xterm dbus-x11 libglib2.0-bin dunst \
  fonts-dejavu-core xfonts-base \
  haskell-gtk-sni-tray-utils weston
if [[ "$mode" == build ]]; then
  apt-get "${apt_options[@]}" install -y --no-install-recommends \
    build-essential pkg-config curl git patch xz-utils zstd \
    libxkbcommon-dev libxkbcommon-x11-dev libwayland-dev libgtk-3-dev \
    libayatana-appindicator3-dev libfuse-dev libdbus-1-dev
fi
if [[ ! -s /etc/machine-id ]]; then
  dbus-uuidgen > /etc/machine-id
fi
dbus-uuidgen --ensure=/etc/machine-id

