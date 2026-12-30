#!/usr/bin/env zsh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${F1GP65_BUILD_DIR:-$HOME/Developer/Builds/F1_GP_65}"
mkdir -p "$BUILD_DIR"
swift test --package-path "$ROOT" --scratch-path "$BUILD_DIR/.build" -c release
