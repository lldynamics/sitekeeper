#!/usr/bin/env python3
"""Scan strings and catalogs for candidate keys that no longer appear in Swift sources."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re

from check_source_coverage import (
    ENTRY, ROUTER, ROUTE_DECLARATION, catalog_routes, decode_literal, resource_tables, without_comments,
)

CONCAT_PREFIX = re.compile(r'"([A-Za-z0-9_.-]{3,}[._-])"\s*\+')


def extract_swift_literals_and_prefixes(source: str) -> tuple[set[str], set[str]]:
    """Lex Swift string literals including nested \\(...) interpolations and multiline strings."""
    clean = without_comments(source)
    literals: set[str] = set()
    prefixes: set[str] = set()

    for match in CONCAT_PREFIX.finditer(clean):
        prefixes.add(decode_literal(match.group(1)))

    def record_prefix(chunks: list[str]) -> None:
        if not chunks:
            return
        prefix = decode_literal("".join(chunks))
        if len(prefix) >= 3 and any(ch in prefix for ch in (".", "_", "-")):
            prefixes.add(prefix)

    def scan(i: int, end: int, stop_on_close_paren: bool = False) -> int:
        paren_depth = 0
        while i < end:
            ch = clean[i]
            if stop_on_close_paren:
                if ch == "(":
                    paren_depth += 1
                    i += 1
                    continue
                if ch == ")":
                    if paren_depth == 0:
                        return i + 1
                    paren_depth -= 1
                    i += 1
                    continue
            if ch == '"':
                is_multiline = clean.startswith('"""', i)
                delim = '"""' if is_multiline else '"'
                i += len(delim)
                buf: list[str] = []
                has_interp = False
                while i < end and not clean.startswith(delim, i):
                    if clean[i] == "\\":
                        if i + 1 < end and clean[i + 1] == "(":
                            has_interp = True
                            record_prefix(buf)
                            i = scan(i + 2, end, stop_on_close_paren=True)
                        else:
                            buf.append(clean[i : i + 2])
                            i += 2
                    else:
                        buf.append(clean[i])
                        i += 1
                if clean.startswith(delim, i):
                    i += len(delim)
                if not has_interp:
                    literals.add(decode_literal("".join(buf)))
                continue
            i += 1
        return i

    scan(0, len(clean))
    return literals, prefixes


def collect_referenced_literals(root: Path, scope: str) -> set[str]:
    literals: set[str] = set()
    for path in sorted((root / scope).rglob("*.swift")):
        file_literals, _ = extract_swift_literals_and_prefixes(path.read_text(encoding="utf-8"))
        literals |= file_literals
    return literals


def collect_dynamic_prefixes(root: Path, scope: str) -> list[str]:
    prefixes: set[str] = set()
    for path in sorted((root / scope).rglob("*.swift")):
        _, file_prefixes = extract_swift_literals_and_prefixes(path.read_text(encoding="utf-8"))
        prefixes |= file_prefixes
    return sorted(prefixes)


def inspect_unused(root: Path) -> dict[str, list[str]]:
    unused_by_scope: dict[str, list[str]] = {}
    for scope, resources in [("Sources", "Sources/Resources"), ("Widget", "Widget")]:
        routes = catalog_routes(root) if scope == "Sources" else {}
        tables = resource_tables(root / resources, routes)
        keys = set()
        for name, columns in tables.items():
            if name not in {"InfoPlist", "AppShortcuts"}:
                keys.update(set().union(*columns.values()))
        literals: set[str] = set()
        prefixes: set[str] = set()
        for path in sorted((root / scope).rglob("*.swift")):
            source = path.read_text(encoding="utf-8")
            if path == root / ROUTER:
                # A prefix in the route declaration is not a use of the key.
                source = ROUTE_DECLARATION.sub("", source)
            file_literals, file_prefixes = extract_swift_literals_and_prefixes(source)
            literals |= file_literals
            prefixes |= file_prefixes
        # Also include InfoPlist/AppShortcuts references if any key is shared.
        for extra in ("InfoPlist.strings", "AppShortcuts.strings"):
            extra_path = root / resources / "zh-Hans.lproj" / extra
            if extra_path.is_file():
                for match in ENTRY.finditer(without_comments(extra_path.read_text(encoding="utf-8"))):
                    literals.add(decode_literal(match.group(1)))

        candidates = []
        for key in sorted(keys):
            if key in literals:
                continue
            if any(key.startswith(prefix) for prefix in prefixes):
                continue
            candidates.append(key)
        unused_by_scope[scope] = candidates
    return unused_by_scope


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--strict", action="store_true", help="Exit non-zero if unused candidate keys are found.")
    parser.add_argument("--limit", type=int, default=30, help="Max candidate keys to display per scope.")
    parser.add_argument("--json", dest="json_path", type=Path, help="Optional path to write full JSON report.")
    args = parser.parse_args()

    try:
        unused = inspect_unused(args.root)
    except (OSError, ValueError) as error:
        raise SystemExit(f"[localization-unused] FAIL: {error}")
    if args.json_path:
        args.json_path.write_text(json.dumps(unused, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    total = sum(len(v) for v in unused.values())
    for scope, keys in unused.items():
        print(f"[localization-unused] {scope}: {len(keys)} candidate unreferenced key(s)")
        for key in keys[: args.limit]:
            print(f"  - {key}")
        if len(keys) > args.limit:
            print(f"  ... and {len(keys) - args.limit} more")

    if args.strict and total > 0:
        raise SystemExit(f"[localization-unused] FAIL: found {total} candidate unreferenced key(s)")
    print(f"[localization-unused] DONE: {total} candidate unreferenced key(s) reported.")


if __name__ == "__main__":
    main()
