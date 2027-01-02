import Foundation
import Observation
import SwiftUI
import Testing
@testable import sitekeeper

struct PreferencesObservationTests {
    @Test func reentrantPrivacyWriteCannotBeOverwrittenByAnOlderCacheRefresh() throws {
        let suite = "PreferencesObservationTests.Privacy.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = UserPreferencesStore(defaults: defaults)
        withObservationTracking {
            #expect(!service.isPrivacyMaskEnabled)
        } onChange: {
            service.set(false, for: UserPreferenceKeys.privacyMaskAmountsEnabled)
        }
        service.set(true, for: UserPreferenceKeys.privacyMaskAmountsEnabled)
        #expect(!defaults.bool(forKey: UserPreferenceKeys.privacyMaskAmountsEnabled))
        #expect(!service.isPrivacyMaskEnabled)
    }

    @Test func serviceWritesInvalidateComputedPreferencesAndPersist() throws {
        let suite = "PreferencesObservationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = UserPreferencesStore(defaults: defaults)
        let changes = ChangeCounter()
        withObservationTracking {
            #expect(service.backupReminderDays == 7)
        } onChange: { changes.increment() }
        service.set(14, for: UserPreferenceKeys.backupHealthReminderDays)
        #expect(changes.value == 1)
        #expect(service.backupReminderDays == 14)
        #expect(UserPreferencesStore(defaults: defaults).backupReminderDays == 14)
    }

    @Test func externalDefaultsNotificationsAndRemovalInvalidateReaders() throws {
        let suite = "PreferencesObservationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = UserPreferencesStore(defaults: defaults)
        let changes = ChangeCounter()
        withObservationTracking {
            #expect(service.string("name", default: "Initial") == "Initial")
            #expect(service.data("avatar") == nil)
        } onChange: { changes.increment() }
        // This is the same notification path used by writes outside the service,
        // including @AppStorage; use an isolated suite, never real app preferences.
        defaults.set("Updated", forKey: "name")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        #expect(changes.value == 1)
        #expect(service.string("name") == "Updated")
        withObservationTracking {
            #expect(service.contains("name"))
        } onChange: { changes.increment() }
        service.removeObject(for: "name")
        #expect(changes.value == 2)
        #expect(service.string("name", default: "Initial") == "Initial")
    }

    @Test func unrelatedDefaultsSuiteNotificationsDoNotInvalidateReaders() throws {
        let suiteA = "PreferencesObservationTests.A.\(UUID().uuidString)"
        let suiteB = "PreferencesObservationTests.B.\(UUID().uuidString)"
        let defaultsA = try #require(UserDefaults(suiteName: suiteA))
        let defaultsB = try #require(UserDefaults(suiteName: suiteB))
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }
        let service = UserPreferencesStore(defaults: defaultsA)
        let changes = ChangeCounter()
        withObservationTracking {
            #expect(service.string("name", default: "Initial") == "Initial")
        } onChange: { changes.increment() }
        defaultsB.set("OtherSuiteValue", forKey: "name")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaultsB)
        #expect(changes.value == 0)
    }

    @Test func unrelatedPreferenceWritesDoNotInvalidateScopedThemeOrLanguageReaders() throws {
        let suite = "PreferencesObservationTests.Scoped.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = UserPreferencesStore(defaults: defaults)
        let themeChanges = ChangeCounter()
        let languageChanges = ChangeCounter()

        withObservationTracking {
            #expect(service.currentTheme == .warmAmber)
        } onChange: { themeChanges.increment() }

        withObservationTracking {
            #expect(service.currentLanguage == .chinese)
        } onChange: { languageChanges.increment() }

        service.set("draft", for: UserPreferenceKeys.quickNoteDraftContent)
        service.set("log,todo", for: UserPreferenceKeys.dashboardFavorites)
        defaults.set("external", forKey: "unrelatedKey")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        #expect(themeChanges.value == 0)
        #expect(languageChanges.value == 0)

        service.set(AppTheme.dropboxBlue.rawValue, for: UserPreferenceKeys.appTheme)
        #expect(themeChanges.value == 1)
        #expect(languageChanges.value == 0)
        #expect(service.currentTheme == .dropboxBlue)

        service.set(AppLanguage.english.rawValue, for: UserPreferenceKeys.languageCode)
        #expect(languageChanges.value == 1)
        #expect(service.currentLanguage == .english)
    }

    private final class ChangeCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
        func increment() {
            lock.lock()
            defer { lock.unlock() }
            count += 1
        }
    }
}

extension PreferencesObservationTests {
    @Test func incrementalFailuresBackOffWithoutClaimingSuccessAndResetAfterRetry() throws {
        let suite = "PreferencesObservationTests.Incremental.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = UserPreferencesStore(defaults: defaults)
        typealias Scheduler = IncrementalAutoBackupScheduler
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        Scheduler.record(.failed("offline"), at: now, preferences: prefs)
        #expect(prefs.unixDate(for: UserPreferenceKeys.incrementalBackupLastAutoAt) == nil)
        #expect(Scheduler.isCoolingDown(now: now.addingTimeInterval(899), preferences: prefs))
        #expect(!Scheduler.isCoolingDown(now: now.addingTimeInterval(900), preferences: prefs))
        #expect(!Scheduler.isCoolingDown(now: now.addingTimeInterval(-1), preferences: prefs))
        Scheduler.record(.failed("offline"), at: now, preferences: prefs)
        #expect(Scheduler.isCoolingDown(now: now.addingTimeInterval(901), preferences: prefs))
        for _ in 0..<10 { Scheduler.record(.failed("offline"), at: now, preferences: prefs) }
        #expect(!Scheduler.isCoolingDown(now: now.addingTimeInterval(6 * 3600), preferences: prefs))
        Scheduler.record(.skippedUnchanged, at: now, preferences: prefs)
        #expect(!Scheduler.isCoolingDown(now: now, preferences: prefs))
        #expect(prefs.unixDate(for: UserPreferenceKeys.incrementalBackupLastAutoAt) == now)
        #expect(prefs.string(UserPreferenceKeys.incrementalBackupLastNotice).isEmpty)
    }
}

extension PreferencesObservationTests {
    @Test func queuedIncrementalBackupRespectsRevokedCloudScopeOrChangedTarget() throws {
        let suite = "PreferencesObservationTests.IncrementalGate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = UserPreferencesStore(defaults: defaults)
        typealias Scheduler = IncrementalAutoBackupScheduler
        prefs.set(true, for: UserPreferenceKeys.incrementalBackupAutoEnabled)
        prefs.set(true, for: UserPreferenceKeys.incrementalBackupUseCloud)
        prefs.set(true, for: UserPreferenceKeys.incrementalCloudFullScopeAccepted)
        #expect(Scheduler.stillEnabled(forCloud: true, preferences: prefs))
        prefs.set(false, for: UserPreferenceKeys.incrementalCloudFullScopeAccepted)
        #expect(!Scheduler.stillEnabled(forCloud: true, preferences: prefs))
        prefs.set(false, for: UserPreferenceKeys.incrementalBackupUseCloud)
        #expect(!Scheduler.stillEnabled(forCloud: true, preferences: prefs))
        #expect(Scheduler.stillEnabled(forCloud: false, preferences: prefs))
        prefs.set(false, for: UserPreferenceKeys.incrementalBackupAutoEnabled)
        #expect(!Scheduler.stillEnabled(forCloud: false, preferences: prefs))
    }
}

extension PreferencesObservationTests {
    @MainActor
    @Test func themeTextAndButtonContrastAcrossAppearances() throws {
        for theme in AppTheme.allCases {
            for style in [UIUserInterfaceStyle.light, .dark] {
                for contrast in [UIAccessibilityContrast.normal, .high] {
                    let traits = UITraitCollection { values in
                        values.userInterfaceStyle = style
                        values.accessibilityContrast = contrast
                    }
                    let minimum = theme == .highContrast || contrast == .high ? 7.0 : 4.5
                    try verifyContrast(theme.palette, traits: traits, minimum: minimum)
                }
            }
        }
        let button = AppProminentButtonStyle()
        #expect(button.foreground == Color.white)
        #expect(button.tint == Color.appPrimaryButtonFill)
        #expect(AppProminentButtonStyle(tint: .appWarning).foreground == Color.appOnPrimaryAction)
    }

    @MainActor
    private func verifyContrast(_ palette: ThemePalette, traits: UITraitCollection, minimum: Double) throws {
        let white = try ThemeSample(.appOnPrimaryButton, traits)
        let button = try ThemeSample(palette.primaryButtonFill, traits)
        #expect(button.opacity == 1 && white.opacity == 1)
        #expect(white.contrast(with: button) >= minimum)
        let pairs: [(Color, Color)] = [
            (palette.primaryText, palette.primarySurface), (palette.primaryText, palette.primarySurfaceSubtle),
            (palette.success, palette.successSurfaceSubtle), (palette.risk, palette.riskSurface),
            (palette.warning, palette.warningSurface), (palette.doc, palette.docSurfaceSubtle),
            (palette.finance, palette.financeSurface), (palette.people, palette.mutedSurface)
        ]
        for color in [palette.canvasBackground, palette.cardBackground, palette.subCardBackground] {
            let background = try ThemeSample(color, traits)
            for (ink, wash) in pairs {
                let foreground = try ThemeSample(ink, traits)
                let tinted = try ThemeSample(wash, traits).over(background)
                #expect(foreground.opacity == 1)
                #expect(foreground.contrast(with: background) >= minimum)
                #expect(foreground.contrast(with: tinted) >= minimum)
            }
        }
        let solidPairs: [(Color, Color)] = [
            (palette.primaryText, .appOnPrimaryAction), (palette.success, palette.onSuccess),
            (palette.risk, palette.onRisk), (palette.warning, palette.onWarning),
            (palette.doc, palette.onDoc), (palette.finance, palette.onFinance)
        ]
        for (fill, text) in solidPairs {
            let background = try ThemeSample(fill, traits)
            let label = try ThemeSample(text, traits)
            #expect(label.opacity == 1 && background.opacity == 1)
            #expect(label.contrast(with: background) >= minimum)
        }
    }

    private struct ThemeSample {
        private var rgb: SIMD3<Double>
        private(set) var opacity: Double

        init(_ color: Color, _ traits: UITraitCollection) throws {
            let resolved = UIColor(color).resolvedColor(with: traits)
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            let converted = resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            try #require(converted)
            rgb = SIMD3(Double(red), Double(green), Double(blue))
            opacity = Double(alpha)
        }

        func over(_ background: Self) -> Self {
            var result = background
            result.rgb = rgb * opacity + background.rgb * (1 - opacity)
            return result
        }

        private var luminance: Double {
            func linear(_ c: Double) -> Double {
                c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.x) + 0.7152 * linear(rgb.y) + 0.0722 * linear(rgb.z)
        }

        func contrast(with other: Self) -> Double {
            let a = luminance, b = other.luminance
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
    }
}
