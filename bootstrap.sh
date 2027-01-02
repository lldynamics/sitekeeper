#!/usr/bin/env bash
set -euo pipefail

NO_OPEN=0
if [[ "${1:-}" == "--no-open" ]]; then
  NO_OPEN=1
fi

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

# Check xcode-select
XPATH="$(xcode-select -p 2>/dev/null || true)"
if [[ "$XPATH" == *"CommandLineTools"* ]] || [[ -z "$XPATH" ]]; then
  echo ""
  echo "⚠️  Developer directory points to CommandLineTools."
  echo "   Run this ONCE before building:"
  echo ""
  echo "   sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer"
  echo ""
fi

# Use the reviewed release toolchain without changing the user's global tools.
scripts/release/check_xcode_version.sh
tool_dir="$ROOT_DIR/build/bootstrap-tools"
export PATH="$tool_dir:$PATH"
if [[ "$(xcodegen --version 2>/dev/null || true)" != "Version: 2.46.0" ||
      "$(swiftformat --version 2>/dev/null || true)" != "0.61.1" ||
      "$(swiftlint version 2>/dev/null || true)" != "0.63.2" ]]; then
  bash scripts/release/install_ci_tools.sh "$tool_dir"
  hash -r
fi

echo "Generating Xcode project..."
xcodegen generate

if [[ "$NO_OPEN" -eq 1 ]]; then
  echo "Done. Skipping open step (--no-open)."
else
  echo "Done. Opening project..."
  open sitekeeper.xcodeproj
fi
