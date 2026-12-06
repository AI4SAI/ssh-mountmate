#!/usr/bin/env bash
set -euo pipefail

archive=$(realpath "${1:?release ZIP required}")
test_tools=$(realpath "${2:?prebuilt test tools directory required}")
test_root=$(mktemp -d "${RUNNER_TEMP:-/tmp}/linux-compatibility-XXXXXX")
trap 'rm -rf "$test_root"' EXIT
for command in gdbus gio gtk-sni-tray-standalone weston openbox xdotool xvfb-run ssh fusermount3; do
  command -v "$command" >/dev/null || { echo "Missing runtime test dependency: $command" >&2; exit 1; }
done
package_root="$test_root/package"
mkdir -p "$package_root"
unzip -q "$archive" -d "$package_root"
test "$(find "$package_root" -type f | wc -l)" -eq 1
binary="$package_root/SSHMountMate"
chmod 755 "$binary"
export SSH_MOUNTMATE_TEST_BIN_DIR="$test_tools"

cat /etc/os-release
getconf GNU_LIBC_VERSION
uname -m
expected_version=$(sed -n 's/^version = "\([^"]*\)"/\1/p' Cargo.toml | head -n 1)
"$binary" --version | grep -Fx "SSH MountMate $expected_version"
rclone=$(XDG_CONFIG_HOME="$test_root/config" XDG_CACHE_HOME="$test_root/cache" \
  XDG_STATE_HOME="$test_root/state" XDG_DATA_HOME="$test_root/data" "$binary" --rclone-path)
test -x "$rclone"
test "$(sha256sum "$rclone" | cut -d' ' -f1)" = "$(cat "$test_tools/rclone.sha256")"
"$rclone" version
bash scripts/verify-linux-abi.sh "$binary" "$rclone"
for executable in "$binary" "$rclone" "$test_tools/lib" "$test_tools/packaged_update"; do
  dependencies=$(ldd "$executable")
  printf '%s\n' "$dependencies"
  if grep -F 'not found' <<< "$dependencies"; then exit 1; fi
done

timeout 180 xvfb-run -a dbus-run-session -- \
  bash tests/rust_single_instance_smoke.sh "$binary"
timeout 180 dbus-run-session -- \
  bash tests/rust_wayland_smoke.sh "$binary" "$test_tools/freedesktop_notification_probe"
timeout 300 xvfb-run -a dbus-run-session -- \
  bash tests/rust_packaged_update_smoke.sh "$package_root"
timeout 300 xvfb-run -a dbus-run-session -- \
  bash tests/rust_linux_mount_smoke.sh "$package_root"
timeout 300 xvfb-run -a dbus-run-session -- \
  bash tests/rust_linux_openssh_startup_smoke.sh "$package_root"
printf 'Linux package compatibility passed: %s on %s\n' "$archive" "$(getconf GNU_LIBC_VERSION)"

