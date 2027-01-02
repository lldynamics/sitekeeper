#!/usr/bin/env python3
"""Check literal localization requests against both app and widget resources."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re

LANGUAGES = ('zh-Hans', 'zh-Hant', 'en')
ROUTER = Path('Sources/Shared/Helpers/AppLanguageAndTheme.swift')
ROUTE_DECLARATION = re.compile(r'\bprivate\s+static\s+let\s+catalogRoutes\s*=\s*\[(.*?)\]', re.DOTALL)
QUOTED = r'"((?:[^"\\]|\\.)*)"'
ROUTE_PAIR = re.compile(QUOTED + r'\s*:\s*' + QUOTED + r'\s*,?')
EXPLICIT_TABLE = re.compile(r'\s*(?:\)\s*)?,\s*table:\s*' + QUOTED)
ENTRY = re.compile(QUOTED + r'\s*=\s*' + QUOTED + r'\s*;', re.DOTALL)
REQUEST = re.compile(
    r'(?<![A-Za-z0-9_.])(?:'
    r'String\(\s*localized:\s*'
    r'|AppLocalization\.string\(\s*(?:String\.LocalizationValue\(\s*(?:stringLiteral:\s*)?)?'
    r'|(?:ReportBuilder\.)?loc(?:Format)?\(\s*'
    r'|calculatorLoc(?:Format)?\(\s*'
    r'|IntentDescription\(\s*'
    r'|LocalizedStringResource\s*=\s*'
    r'|shortTitle:\s*'
    r'|widgetText\(\s*'
    r'|widgetLocalized(?:Count|Update)\(\s*'
    r')' + QUOTED
)
FORMAT = re.compile(r'%(?:(\d+)\$)?[-+#0 ]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(hh|ll|h|l|L|q|z|t|j)?([@diuoxXfFeEgGaAcCsSpDOU])')


def decode_literal(value):
    def decode(match):
        escape = match.group(1)
        if escape.startswith('u{'):
            return chr(int(escape[2:-1], 16))
        if escape.startswith('U') and len(escape) == 5:
            return chr(int(escape[1:], 16))
        return {'n': '\n', 'r': '\r', 't': '\t', '"': '"', '\\': '\\', '0': '\0'}.get(escape, '\\' + escape)
    return re.sub(r'\\(u\{[0-9a-fA-F]+\}|U[0-9a-fA-F]{4}|.)', decode, value)


def without_comments(source):
    # Keep strings and line positions intact; Swift block comments may nest.
    result = list(source)
    index = 0
    while index < len(source):
        if source[index] == '"':
            index += 1
            while index < len(source):
                if source[index] == '\\':
                    index += 2
                elif source[index] == '"':
                    index += 1
                    break
                else:
                    index += 1
        elif source.startswith('//', index):
            end = source.find('\n', index)
            end = len(source) if end < 0 else end
            result[index:end] = ' ' * (end - index)
            index = end
        elif source.startswith('/*', index):
            depth = 1
            end = index + 2
            while end < len(source) and depth:
                if source.startswith('/*', end):
                    depth += 1
                    end += 2
                elif source.startswith('*/', end):
                    depth -= 1
                    end += 2
                else:
                    end += 1
            result[index:end] = ['\n' if c == '\n' else ' ' for c in source[index:end]]
            index = end
        else:
            index += 1
    return ''.join(result)


def requested_translations(source):
    clean = without_comments(source)
    for match in REQUEST.finditer(clean):
        raw = match.group(1)
        if '\\(' not in raw:  # Interpolated keys use a different extraction contract.
            table = EXPLICIT_TABLE.match(clean, match.end())
            routed = match.group(0).startswith(('AppLocalization.string(', 'ReportBuilder.loc', 'loc(', 'locFormat(', 'calculatorLoc'))
            name = decode_literal(table.group(1)) if table else (None if routed else 'Localizable')
            yield decode_literal(raw), source.count('\n', 0, match.start()) + 1, name


def requested_keys(source):
    for key, line, _ in requested_translations(source):
        yield key, line


def resource_values(source):
    values = {}
    clean = without_comments(source)
    if ENTRY.sub('', clean).strip():
        raise ValueError('[localization-syntax] unparsed strings entry')
    for match in ENTRY.finditer(clean):
        key, value = map(decode_literal, match.groups())
        if key in values:
            raise ValueError('duplicate localized key: ' + key)
        values[key] = value
    return values


def catalog_values(source):
    """Read manually maintained, flat catalogs. Never silently skip an unsupported variant."""
    def unique(pairs):
        values = {}
        for key, value in pairs:
            if key in values:
                raise ValueError(f'duplicate catalog field: {key!r}')
            values[key] = value
        return values

    data = json.loads(source, object_pairs_hook=unique)
    if not isinstance(data, dict) or data.get('sourceLanguage') != 'en' or data.get('version') != '1.0':
        raise ValueError('expected a version 1.0 catalog with development language en')
    entries = data.get('strings')
    if not isinstance(entries, dict) or not entries:
        raise ValueError('missing or empty catalog strings')
    tables = {language: {} for language in LANGUAGES}
    for key, entry in entries.items():
        if (not key.strip() or not isinstance(entry, dict) or entry.get('extractionState') != 'manual'
                or entry.get('shouldTranslate', True) is not True):
            raise ValueError(f'{key!r}: expected a manually maintained, translatable entry')
        locales = entry.get('localizations')
        if not isinstance(locales, dict) or locales.keys() != set(LANGUAGES):
            raise ValueError(f'{key!r}: expected exactly {", ".join(LANGUAGES)} localizations')
        for language, localized in locales.items():
            if not isinstance(localized, dict) or localized.keys() != {'stringUnit'}:
                raise ValueError(f'{key!r}/{language}: unsupported catalog structure')
            unit = localized['stringUnit']
            if not isinstance(unit, dict) or unit.get('state') != 'translated':
                raise ValueError(f'{key!r}/{language}: expected a translated stringUnit')
            value = unit.get('value')
            if not isinstance(value, str) or not value.strip() or value == key:
                raise ValueError(f'{key!r}/{language}: missing translation')
            if language == 'en' and re.search(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\U00020000-\U000323af]', value):
                raise ValueError(f'{key!r}/en: Chinese text remains in English resources')
            tables[language][key] = value
    return tables


def catalog_routes(root):
    path = root / ROUTER
    if not path.is_file():
        return {}
    declaration = ROUTE_DECLARATION.search(without_comments(path.read_text(encoding='utf-8')))
    if not declaration:
        return {}
    body = declaration.group(1)
    routes = {}
    if ROUTE_PAIR.sub('', body).strip():
        raise ValueError(f'{ROUTER}: invalid catalog route declaration')
    for pair in ROUTE_PAIR.finditer(body):
        prefix, name = map(decode_literal, pair.groups())
        if not prefix or not name or any(prefix.startswith(other) or other.startswith(prefix) for other in routes):
            raise ValueError(f'{ROUTER}: ambiguous catalog prefix {prefix!r}')
        routes[prefix] = name
    return routes


def table_for_key(routes, key):
    return next((name for prefix, name in routes.items() if key.startswith(prefix)), 'Localizable')


def resource_tables(directory, routes):
    """Preserve table boundaries even when a key exists in a different language or table."""
    tables = {}
    legacy = {'Localizable'}
    for language in LANGUAGES:
        legacy.update(p.stem for p in (directory / (language + '.lproj')).glob('*.strings'))
    for name in sorted(legacy):
        tables[name] = {}
        for language in LANGUAGES:
            path = directory / (language + '.lproj') / (name + '.strings')
            tables[name][language] = resource_values(path.read_text(encoding='utf-8'))
    catalogs = set()
    for path in sorted(directory.rglob('*.xcstrings')):
        if path.stem in tables or any(p.suffix == '.lproj' for p in path.relative_to(directory).parents):
            raise ValueError(f'{path}: duplicate or language-specific catalog table')
        try:
            tables[path.stem] = catalog_values(path.read_text(encoding='utf-8'))
        except ValueError as error:
            raise ValueError(f'{path}: {error}') from error
        catalogs.add(path.stem)
    if set(routes.values()) - catalogs:
        raise ValueError(f'{directory}: missing catalog tables {sorted(set(routes.values()) - catalogs)}')
    for name in sorted(catalogs | {'Localizable'}):
        for key in sorted(set().union(*tables[name].values())):
            routed = table_for_key(routes, key)
            if name != routed:
                raise ValueError(f'{directory}/{name}: {key!r} resolves to {routed} instead')
    return tables


def placeholders(value):
    arguments = Counter()
    next_argument = 1
    matches = []
    cursor = 0
    while (offset := value.find('%', cursor)) >= 0:
        if value.startswith('%%', offset):
            cursor = offset + 2
            continue
        match = FORMAT.match(value, offset)
        if match is None:
            raise ValueError(f'unescaped % at offset {offset}: {value!r}')
        matches.append(match)
        cursor = match.end()
    numbered = [bool(match.group(1)) for match in matches]
    if any(numbered) and not all(numbered):
        raise ValueError('mixed numbered and sequential format arguments: ' + repr(value))
    for match in matches:
        position, length, kind = match.groups()
        for _ in range(match.group(0).count('*')):
            arguments[(next_argument, 'd')] += 1
            next_argument += 1
        argument = int(position) if position else next_argument
        arguments[(argument, (length or '') + kind)] += 1
        if not position:
            next_argument += 1
    return arguments


def shortcut_phrases(source):
    for group in re.finditer(r'\bphrases:\s*\[(.*?)\]', without_comments(source), re.DOTALL):
        for match in re.finditer(QUOTED, group.group(1)):
            yield decode_literal(match.group(1).replace(r'\(.applicationName)', '${applicationName}'))


def shortcut_issues(root):
    phrases = set()
    for path in (root / 'Sources').rglob('*.swift'):
        source = path.read_text(encoding='utf-8')
        if 'AppShortcutsProvider' in source:
            phrases.update(shortcut_phrases(source))
    for language in LANGUAGES:
        path = root / 'Sources/Resources' / (language + '.lproj') / 'AppShortcuts.strings'
        values = resource_values(path.read_text(encoding='utf-8'))
        for key in sorted(phrases - values.keys()):
            yield f'{path}: missing shortcut key {key!r}'
        for key, value in values.items():
            if key.count('${applicationName}') != 1 or value.count('${applicationName}') != 1:
                yield f'{path}: shortcut applicationName placeholder mismatch for {key!r}'


def table_issues(resources, columns):
    for key in sorted(set().union(*columns.values())):
        for language, values in columns.items():
            if key not in values:
                yield f'{resources}/{language}: missing table key {key!r}'
        translations = {lang: values[key] for lang, values in columns.items() if key in values}
        # Plain UI labels like "Tax Rate (%)" never pass through String(format:).
        # Once any translation uses formatting, validate every locale as a format.
        if not key.lower().endswith('format') and not any(
            FORMAT.search(value) or '%%' in value for value in translations.values()
        ):
            continue
        signatures = {}
        for language, value in translations.items():
            try:
                signatures[language] = placeholders(value)
            except ValueError as error:
                yield f'{resources}/{language}: {key!r}: {error}'
        for language, signature in signatures.items():
            if 'zh-Hans' in signatures and signature != signatures['zh-Hans']:
                yield f'{resources}: format placeholders differ between zh-Hans and {language} for {key!r}'


def inspect(root):
    issues, missing = list(shortcut_issues(root)), {}
    for scope, resources in [('Sources', 'Sources/Resources'), ('Widget', 'Widget')]:
        routes = catalog_routes(root) if scope == 'Sources' else {}
        tables = resource_tables(root / resources, routes)
        for name, columns in tables.items():
            issues.extend(table_issues(f'{resources}/{name}', columns))
        for path in sorted((root / scope).rglob('*.swift')):
            source = path.read_text(encoding='utf-8')
            if scope == 'Sources' and path.name != 'AppLanguageAndTheme.swift':
                for match in re.finditer(r'\bString\(\s*localized:', without_comments(source)):
                    line = source.count('\n', 0, match.start()) + 1
                    issues.append(f'{path.relative_to(root)}:{line}: use AppLocalization.string for in-app language changes')
            for key, line, explicit in requested_translations(source):
                table = explicit if explicit is not None else table_for_key(routes, key)
                columns = tables.get(table, {})
                absent = [language for language in LANGUAGES if key not in columns.get(language, {})]
                if absent:
                    location = str(path.relative_to(root)) + ':' + str(line)
                    issues.append(f'{location}: missing {",".join(absent)} {table} key {key!r}')
                    missing.setdefault(scope, {}).setdefault(key, []).append(location)
    return issues, missing


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument('--dump-missing', type=Path)
    args = parser.parse_args()
    try:
        issues, missing = inspect(args.root)
    except (OSError, ValueError) as error:
        raise SystemExit('[localization-source] FAIL: ' + str(error))
    if args.dump_missing:
        args.dump_missing.write_text(json.dumps(missing, ensure_ascii=False, indent=2), encoding='utf-8')
    if issues:
        for issue in issues[:30]:
            print(issue)
        raise SystemExit(f'[localization-source] FAIL: {len(issues)} missing references or format mismatches')
    print('[localization-source] PASS: literal source keys and format placeholders are covered')


if __name__ == '__main__':
    main()
