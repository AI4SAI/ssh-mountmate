#!/usr/bin/env bash
set -euo pipefail

# Runtime compatibility jobs execute the test programs built on the oldest
# userspace. They must never rebuild a different application on the test OS.
target=${1:?test target (lib or packaged_update) required}
shift
case "$target" in
  lib) cargo_target=(--lib) ;;
  packaged_update) cargo_target=(--test packaged_update) ;;
  *) echo "Unsupported test target: $target" >&2; exit 2 ;;
esac
if [[ -n "${SSH_MOUNTMATE_TEST_BIN_DIR:-}" ]]; then
  "${SSH_MOUNTMATE_TEST_BIN_DIR}/${target}" "$@"
else
  cargo test --locked --package mountmate-core "${cargo_target[@]}" --all-features -- "$@"
fi

