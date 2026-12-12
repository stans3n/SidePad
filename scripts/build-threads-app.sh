#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
. scripts/toolchain.sh
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-${TMPDIR:-/tmp}/sidepad-threads-clang-cache}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-${TMPDIR:-/tmp}/sidepad-threads-cache}"
case "${1:-}" in
    ""|--verify-only) configuration=release ;;
    --demo|--demo-preview|--demo-v2) configuration=debug ;;
    *) echo "Usage: sh scripts/build-threads-app.sh [--verify-only|--demo|--demo-preview|--demo-v2]" >&2; exit 2 ;;
esac
swift build --disable-sandbox -c "$configuration"
binary_path=$(swift build --disable-sandbox -c "$configuration" --show-bin-path)
exec python3 scripts/package-app.py "$binary_path" "${1:-}"
