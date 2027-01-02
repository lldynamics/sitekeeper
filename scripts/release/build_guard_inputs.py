#!/usr/bin/env python3
"""Declare the individual files read by the sandboxed release guards."""
import argparse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIST = Path(__file__).with_name('ReleaseGuardInputs.xcfilelist')


def inputs():
    # Xcode grants read access to ancestors of each entry, but a directory
    # input alone does not grant access to the files inside that directory.
    for directory in ('Sources', 'Widget', 'Native/AcadRustBridge/src', 'Native/AcadRustBridge/include',
                      'Vendor/AcadRustBridge/CAcadRustBridge.xcframework'):
        for path in (ROOT / directory).rglob('*'):
            name = path.relative_to(ROOT)
            if any(part.startswith('.') for part in name.parts):
                continue
            if path.is_symlink() or '$' in str(name) or '\n' in str(name) or '\r' in str(name):
                raise ValueError(f'Unexpected build guard input: {name}')
            if path.is_file():
                yield name.as_posix()
    yield 'Vendor/AcadRustBridge/build-hashes.json'
    yield 'scripts/cad/verify_bridge.py'
    yield 'scripts/cad/build_acadrust_xcframework.sh'
    yield 'contracts/backup/backup-contract.md'
    yield 'contracts/backup/fixtures/v3-cad.zip'
    yield from ('Tests/' + name for name in (
        'SampleDataFixtureTests.swift', 'BackupContractCompatibilityTests.swift', 'BackupErrorRecoveryTests.swift',
        'BackupRecoveryRehearsalTests.swift', 'DrawingFileAvailabilityTests.swift', 'ReportBuilderTests.swift'
    ))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    text = ''.join(f'$(SRCROOT)/{entry}\n' for entry in sorted(set(inputs())))
    if LIST.exists() and LIST.read_text(encoding='utf-8') == text:
        return
    if args.check:
        raise SystemExit('Release guard input list is stale. Run xcodegen generate.')
    LIST.write_text(text, encoding='utf-8')


if __name__ == '__main__':
    main()
