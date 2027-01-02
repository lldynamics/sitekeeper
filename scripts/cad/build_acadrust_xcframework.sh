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
mkdir -p "$OUT_DIR"
STAGE_DIR="$(mktemp -d "$OUT_DIR/.acadrust-xcf.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

if ! command -v cargo >/dev/null 2>&1; then
  echo "ERROR: cargo is required to build CAcadRustBridge.xcframework." >&2
  exit 1
fi

export IPHONEOS_DEPLOYMENT_TARGET="17.0"
export MACOSX_DEPLOYMENT_TARGET="14.0"
if [[ -z "${CARGO_ENCODED_RUSTFLAGS:-}" && -n "${RUSTFLAGS:-}" ]]; then
  CARGO_ENCODED_RUSTFLAGS="${RUSTFLAGS// /$'\x1f'}"
fi
export CARGO_ENCODED_RUSTFLAGS="${CARGO_ENCODED_RUSTFLAGS:+$CARGO_ENCODED_RUSTFLAGS$'\x1f'}--remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo"$'\x1f'"--remap-path-prefix=$ROOT_DIR=/workspace"

REQUIRED_TARGETS=(
  "aarch64-apple-ios"
  "aarch64-apple-ios-sim"
  "x86_64-apple-ios"
)
INSTALLED_TARGETS="$(rustup target list --installed)"
MISSING_TARGETS=()
for target in "${REQUIRED_TARGETS[@]}"; do
  if ! printf '%s\n' "$INSTALLED_TARGETS" | grep -qx "$target"; then
    MISSING_TARGETS+=("$target")
  fi
done
if [[ "${#MISSING_TARGETS[@]}" -gt 0 ]]; then
  echo "ERROR: Missing Rust iOS target(s): ${MISSING_TARGETS[*]}" >&2
  echo "Run: rustup target add ${MISSING_TARGETS[*]}" >&2
  exit 1
fi

echo "==> Running host unit tests for acadrust_bridge"
cargo test --manifest-path "$CRATE_DIR/Cargo.toml" --locked

echo "==> Building static library for iOS device (aarch64-apple-ios)"
cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --locked --release --target aarch64-apple-ios

echo "==> Building static library for iOS simulator (aarch64-apple-ios-sim)"
cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --locked --release --target aarch64-apple-ios-sim

echo "==> Building static library for iOS simulator (x86_64-apple-ios)"
cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --locked --release --target x86_64-apple-ios
mkdir -p "$STAGE_DIR/sim" "$STAGE_DIR/device"
# Cargo's strip setting does not strip all object files in a staticlib.
# Keep the originals intact so incremental rebuilds and local debugging still work.
for target in "${REQUIRED_TARGETS[@]}"; do
  xcrun strip -S -o "$STAGE_DIR/$target.a" "$TARGET_DIR/$target/release/libacadrust_bridge.a"
done
mv "$STAGE_DIR/aarch64-apple-ios.a" "$STAGE_DIR/device/libacadrust_bridge.a"
lipo -create \
  "$STAGE_DIR/aarch64-apple-ios-sim.a" \
  "$STAGE_DIR/x86_64-apple-ios.a" \
  -output "$STAGE_DIR/sim/libacadrust_bridge.a"
SIM_LIB="$STAGE_DIR/sim/libacadrust_bridge.a"

candidate="$STAGE_DIR/CAcadRustBridge.xcframework"

echo "==> Packaging CAcadRustBridge.xcframework"
xcodebuild -create-xcframework \
  -library "$STAGE_DIR/device/libacadrust_bridge.a" \
  -headers "$CRATE_DIR/include" \
  -library "$SIM_LIB" \
  -headers "$CRATE_DIR/include" \
  -output "$candidate"

python3 - "$candidate" "$XCFRAMEWORK_PATH" <<'PYTHON'
import ctypes, os, pathlib, sys
src, dst = map(pathlib.Path, sys.argv[1:])
if not (src / "Info.plist").is_file() or len(list(src.glob("*/libacadrust_bridge.a"))) != 2:
    raise SystemExit("Incomplete XCFramework")
if dst.exists():
    # Darwin RENAME_SWAP keeps the previous complete package in staging until success.
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renamex_np(os.fsencode(src), os.fsencode(dst), 2) != 0:
        raise OSError(ctypes.get_errno(), "Cannot exchange XCFrameworks")
else:
    os.rename(src, dst)
PYTHON
python3 "$ROOT_DIR/scripts/cad/verify_bridge.py" --record-build
echo "==> Built $XCFRAMEWORK_PATH"
