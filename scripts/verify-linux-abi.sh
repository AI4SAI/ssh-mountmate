#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

# Ubuntu 20.04 userspace: glibc 2.31 and GCC 9's libstdc++ ABI.
# Inspect required versions, not arbitrary strings in the embedded rclone payload.
[[ $# -gt 0 ]] || { echo "usage: verify-linux-abi.sh ELF..." >&2; exit 2; }
for binary in "$@"; do
  test -s "$binary"
  readelf --file-header "$binary" >/dev/null
  versions=$(readelf --version-info --wide "$binary")
  requirements=$(awk '
    /^Version needs section/ { needs = 1; next }
    /^Version .* section/ { needs = 0 }
    needs { for (i = 1; i < NF; i++) if ($i == "Name:") print $(i+1) }
  ' <<< "$versions" | sort -Vu)
  [[ -n "$requirements" ]] || { echo "No dynamic ABI requirements in $binary" >&2; exit 1; }
  printf '%s requires:\n%s\n' "$binary" "$requirements"
  while IFS= read -r requirement; do
    case "$requirement" in
      GLIBC_*) family=GLIBC; ceiling=2.31 ;;
      GLIBCXX_*) family=GLIBCXX; ceiling=3.4.28 ;;
      CXXABI_*) family=CXXABI; ceiling=1.3.12 ;;
      *) continue ;;
    esac
    version=${requirement#*_}
    if [[ ! "$version" =~ ^[0-9]+(\.[0-9]+)+$ ]] || \
       [[ "$(printf '%s\n%s\n' "$ceiling" "$version" | sort -V | tail -n 1)" != "$ceiling" ]]; then
      echo "$binary requires $requirement; supported ceiling is ${family}_${ceiling}" >&2
      exit 1
    fi
  done <<< "$requirements"
done

