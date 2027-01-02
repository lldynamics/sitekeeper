"""Compare the packaged bridge with the source and binary hashes from its build."""
import argparse
import hashlib
import json
from pathlib import Path


def hashes(root):
    crate = root / "Native/AcadRustBridge"
    bundle = root / "Vendor/AcadRustBridge/CAcadRustBridge.xcframework"
    files = [crate / "Cargo.toml", crate / "Cargo.lock", crate / "include/CAcadRustBridge.h", crate / "include/module.modulemap",
             root / "scripts/cad/build_acadrust_xcframework.sh", bundle / "Info.plist"]
    files.extend(sorted((crate / "src").rglob("*.rs")))
    for arch in ("ios-arm64", "ios-arm64_x86_64-simulator"):
        files.extend([bundle / arch / "libacadrust_bridge.a", bundle / arch / "Headers/CAcadRustBridge.h",
                      bundle / arch / "Headers/module.modulemap"])
    return {p.relative_to(root).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in files}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--record-build", action="store_true")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    manifest = root / "Vendor/AcadRustBridge/build-hashes.json"
    expected = hashes(root)
    if args.record_build:
        import tempfile
        with tempfile.NamedTemporaryFile("w", dir=manifest.parent, delete=False) as out:
            json.dump(expected, out, sort_keys=True, indent=2)
            out.write("\n")
        Path(out.name).replace(manifest)
    elif json.loads(manifest.read_text()) != expected:
        raise SystemExit("CAD bridge source or library changed. Rebuild using scripts/cad/build_acadrust_xcframework.sh")


if __name__ == "__main__":
    main()
