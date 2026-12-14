#!/usr/bin/env bash
set -euo pipefail

if [[ -f "$HOME/.cargo/env" ]]; then
  # shellcheck disable=SC1091
  source "$HOME/.cargo/env"
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CRATE_DIR="$ROOT_DIR/Native/AcadRustBridge"
OUT_DIR="$ROOT_DIR/Vendor/AcadRustBridge"
XCFRAMEWORK_PATH="$OUT_DIR/CAcadRustBridge.xcframework"
TARGET_DIR="$CRATE_DIR/target"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sitekeeper-acadrust-xcf.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

if ! command -v cargo >/dev/null 2>&1; then
  echo "ERROR: cargo is required to build CAcadRustBridge.xcframework." >&2
  exit 1
fi

export IPHONEOS_DEPLOYMENT_TARGET="17.0"
export MACOSX_DEPLOYMENT_TARGET="14.0"
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo --remap-path-prefix=$ROOT_DIR=/workspace"

echo "==> Running host unit tests for acadrust_bridge"
cargo test --manifest-path "$CRATE_DIR/Cargo.toml"

echo "==> Building static library for iOS device (aarch64-apple-ios)"
cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --release --target aarch64-apple-ios

echo "==> Building static library for iOS simulator (aarch64-apple-ios-sim)"
cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --release --target aarch64-apple-ios-sim

SIM_LIB="$TARGET_DIR/aarch64-apple-ios-sim/release/libacadrust_bridge.a"
if rustup target list --installed | grep -qx "x86_64-apple-ios"; then
  echo "==> Building static library for iOS simulator (x86_64-apple-ios)"
  cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --release --target x86_64-apple-ios
  mkdir -p "$STAGE_DIR/sim"
  lipo -create \
    "$TARGET_DIR/aarch64-apple-ios-sim/release/libacadrust_bridge.a" \
    "$TARGET_DIR/x86_64-apple-ios/release/libacadrust_bridge.a" \
    -output "$STAGE_DIR/sim/libacadrust_bridge.a"
  SIM_LIB="$STAGE_DIR/sim/libacadrust_bridge.a"
fi

mkdir -p "$OUT_DIR"
rm -rf "$XCFRAMEWORK_PATH"

echo "==> Packaging CAcadRustBridge.xcframework"
xcodebuild -create-xcframework \
  -library "$TARGET_DIR/aarch64-apple-ios/release/libacadrust_bridge.a" \
  -headers "$CRATE_DIR/include" \
  -library "$SIM_LIB" \
  -headers "$CRATE_DIR/include" \
  -output "$XCFRAMEWORK_PATH"

# Strip any Finder / AppleDouble metadata files so release preflight passes cleanly
find "$OUT_DIR" -type f \( -name '.DS_Store' -o -name '._*' \) -delete

echo "==> Built $XCFRAMEWORK_PATH"
