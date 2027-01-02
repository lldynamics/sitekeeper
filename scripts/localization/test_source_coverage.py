import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from check_source_coverage import (
    LANGUAGES, ROUTER, catalog_values, inspect, placeholders, requested_keys, resource_values, shortcut_phrases,
)
from check_unused_keys import extract_swift_literals_and_prefixes, inspect_unused


class SourceCoverageTests(unittest.TestCase):
    def test_intents_and_shortcut_phrases(self):
        source = r"""static let title: LocalizedStringResource = "intent.title"
let description = IntentDescription("intent.description")
AppShortcut(intent: Item(), phrases: ["Add in \(.applicationName)"], shortTitle: "intent.short")"""
        self.assertEqual(list(requested_keys(source)),
                         [('intent.title', 1), ('intent.description', 2), ('intent.short', 3)])
        self.assertEqual(list(shortcut_phrases(source)), ['Add in ${applicationName}'])

    def test_comments_do_not_create_requirements(self):
        source = '''// String(localized: "ignored")
/* outer /* String(localized: "nested") */ end */
let value = String(localized: "https://example.test/key")
'''
        self.assertEqual(list(requested_keys(source)), [('https://example.test/key', 3)])

    def test_escaped_keys_and_interpolation(self):
        source = r'''String(localized: "line\n\"quoted\"")
String(localized: "dynamic \(name)")'''
        self.assertEqual(list(requested_keys(source)), [('line\n"quoted"', 1)])

    def test_missing_on_both_sides_is_still_a_source_requirement(self):
        self.assertEqual(set(key for key, _ in requested_keys('String(localized: "New action")')), {'New action'})
        self.assertNotIn('New action', resource_values('"Old action" = "Old action";'))

    def test_app_localization_helper_is_covered(self):
        source = '\n'.join(['AppLocalization.string("项目")',
                             'AppLocalization.string(\n    "Save")',
                             'calculatorLoc("墙体面积")',
                             'calculatorLocFormat("总长 %@", length)',
                             'ReportBuilder.loc("报表标题")',
                             'loc("材料清单")',
                             'locFormat("共 %lld 项", count)',
                             'widgetText("widget_label_todo")',
                             'widgetLocalizedCount("widget_low_stock_count_format", 2)',
                             'other.loc("ignored_member")',
                             '// AppLocalization.string("ignored")'])
        self.assertEqual(list(requested_keys(source)), [
            ('项目', 1),
            ('Save', 2),
            ('墙体面积', 4),
            ('总长 %@', 5),
            ('报表标题', 6),
            ('材料清单', 7),
            ('共 %lld 项', 8),
            ('widget_label_todo', 9),
            ('widget_low_stock_count_format', 10),
        ])

    def test_unterminated_entry_after_valid_strings_fails(self):
        with self.assertRaisesRegex(ValueError, 'localization-syntax'):
            resource_values('"key" = "value";\n"broken" = "unfinished;')

    def test_duplicate_resources_fail(self):
        with self.assertRaises(ValueError):
            resource_values('"key"="value"; "key"="other";')

    def test_placeholder_reordering_and_width(self):
        self.assertEqual(placeholders('%@ %lld %.2f %%'), placeholders('%3$.2f %2$lld %1$@ %%'))
        self.assertNotEqual(placeholders('%lld'), placeholders('%@'))

    def test_percent_escapes_are_consumed_in_order(self):
        for value in ('100%. Linked %@', '100% 完工 %@', '%@ 50%', '%@ %!', '%%%'):
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, 'unescaped'):
                placeholders(value)
        self.assertEqual(placeholders('100%%. Linked %@ (%@) %@'), placeholders('%@ %@ %@'))
        self.assertEqual(placeholders('%%%d%%%%'), placeholders('%d'))
        self.assertNotEqual(placeholders('%Lf'), placeholders('%f'))
        self.assertNotEqual(placeholders('%Li'), placeholders('%i'))
        self.assertEqual(len(placeholders('%D %O %U')), 3)

    def test_quoted_keys_are_not_truncated(self):
        values = resource_values(r'"a \"b\"" = "A"; "a \"c\"" = "B";')
        self.assertEqual(values, {'a "b"': 'A', 'a "c"': 'B'})

    def test_mixed_numbered_and_sequential_arguments_are_rejected(self):
        for value in ['%1$lld tasks (%@)', '%1$lld lines · %@', '%@ %2$lld']:
            with self.subTest(value=value), self.assertRaises(ValueError):
                placeholders(value)
        self.assertEqual(placeholders('%1$lld tasks (%2$@)'), placeholders('%lld tasks (%@)'))

    def test_unindexed_reordering_and_star_arguments_are_checked(self):
        self.assertNotEqual(placeholders('%@ %lld'), placeholders('%lld %@'))
        self.assertEqual(placeholders('%*.*f'), placeholders('%d %d %f'))
        self.assertNotEqual(placeholders('%*.*f'), placeholders('%f'))

    def test_unused_scanner_preserves_nested_interpolations_and_concat_prefixes(self):
        source = r'''
let label = "\(areaText) · \(AppLocalization.string("cad_measure_perimeter")) \(perimeterText)"
let title = "\(AppLocalization.string("labor.attendance.pdfTitle")) (\(month))"
let key = "cad_trade_" + rawValue
'''
        literals, prefixes = extract_swift_literals_and_prefixes(source)
        self.assertIn('cad_measure_perimeter', literals)
        self.assertIn('labor.attendance.pdfTitle', literals)
        self.assertIn('cad_trade_', prefixes)


class CatalogCoverageTests(unittest.TestCase):
    def setUp(self):
        # The fixture has no Xcode or repository dependency.
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.resources = self.root / 'Sources/Resources'
        for directory in (self.resources, self.root / 'Widget'):
            for language in LANGUAGES:
                localized = directory / (language + '.lproj')
                localized.mkdir(parents=True)
                (localized / 'Localizable.strings').write_text('', encoding='utf-8')
                if directory == self.resources:
                    (localized / 'AppShortcuts.strings').write_text('', encoding='utf-8')
        self.router = self.root / ROUTER
        self.router.parent.mkdir(parents=True)
        self.router.write_text('private static let catalogRoutes = ["report.": "FieldReports"]')
        self.source = self.root / 'Sources/Report.swift'
        self.source.write_text('AppLocalization.string(String.LocalizationValue("report.count"))')
        self.path = self.resources / 'FieldReports.xcstrings'
        self.locales = {
            lang: {'stringUnit': {'state': 'translated', 'value': '%lld photos'}}
            for lang in LANGUAGES
        }
        self.catalog = {
            'sourceLanguage': 'en', 'version': '1.0',
            'strings': {'report.count': {'extractionState': 'manual', 'localizations': self.locales}}
        }
        self.save()

    def save(self):
        self.path.write_text(json.dumps(self.catalog), encoding='utf-8')

    def test_implicit_and_explicit_requests_must_resolve_in_the_right_table(self):
        self.assertEqual(inspect(self.root), ([], {}))
        self.assertFalse(inspect_unused(self.root)['Sources'])
        self.source.write_text('AppLocalization.string("report.count", table: "Localizable")')
        issues, missing = inspect(self.root)
        self.assertIn('Localizable', issues[0])
        self.assertIn('report.count', missing['Sources'])
        self.source.write_text('AppLocalization.string("report.count", table: "FieldReports")')
        self.assertEqual(inspect(self.root), ([], {}))
        (self.root / 'Widget/Example.swift').write_text('widgetText("report.count")')
        self.assertIn('report.count', inspect(self.root)[1]['Widget'])

    def test_missing_language_untranslated_blank_and_unsupported_variants_fail(self):
        for replacement in [
            None, {'stringUnit': {'state': 'needs_review', 'value': '%lld photos'}},
            {'stringUnit': {'state': 'translated', 'value': ' '}},
            {'stringUnit': {'state': 'translated', 'value': '%lld 张照片'}},
            {'variations': {'plural': {}}}
        ]:
            if replacement is None:
                self.locales.pop('en')
            else:
                self.locales['en'] = replacement
            with self.subTest(replacement=replacement), self.assertRaises(ValueError):
                catalog_values(json.dumps(self.catalog))

    def test_placeholder_mismatch_is_checked_in_every_table_even_without_call_sites(self):
        self.source.write_text('')
        self.locales['zh-Hant']['stringUnit']['value'] = '%@ photos'
        self.save()
        for language in LANGUAGES:
            spec = '%d' if language == 'en' else '%lld'
            (self.resources / (language + '.lproj') / 'Localizable.strings').write_text(f'"count" = "{spec}";')
        issues, _ = inspect(self.root)
        self.assertEqual(len(issues), 2)
        for name in ('FieldReports', 'Localizable'):
            self.assertTrue(any(name in issue and 'placeholders differ' in issue for issue in issues))

    def test_catalog_cannot_overlap_legacy_table_or_disappear(self):
        legacy = self.resources / 'en.lproj/Localizable.strings'
        legacy.write_text('"report.count" = "%lld photos";')
        with self.assertRaisesRegex(ValueError, 'resolves to FieldReports'):
            inspect(self.root)
        legacy.write_text('')
        self.path.unlink()
        with self.assertRaisesRegex(ValueError, 'missing catalog'):
            inspect(self.root)

    def test_duplicate_fields_and_conflicting_routes_fail(self):
        with self.assertRaisesRegex(ValueError, 'duplicate catalog field'):
            catalog_values('{"strings": {"duplicate": {}, "duplicate": {}}}')
        self.router.write_text('private static let catalogRoutes = ["report.": "FieldReports", "report.count": "Other"]')
        with self.assertRaisesRegex(ValueError, 'ambiguous catalog prefix'):
            inspect(self.root)

    def test_route_itself_does_not_mark_a_catalog_key_used(self):
        self.source.write_text('// AppLocalization.string("report.count")')
        self.router.write_text('private static let catalogRoutes = ["report.count": "FieldReports"]')
        self.assertEqual(inspect_unused(self.root)['Sources'], ['report.count'])


if __name__ == '__main__':
    unittest.main()
