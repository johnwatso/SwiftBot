#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

exec env SWIFTBOT_ROOT="$ROOT_DIR" /usr/bin/xcrun swift -swift-version 6 "$ROOT_DIR/Tools/SparklePublisher/main.swift" "$@"
