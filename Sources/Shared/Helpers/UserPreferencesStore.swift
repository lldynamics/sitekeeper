import Darwin
import Foundation
import Observation

// UserDefaults and ObservationRegistrar support concurrent access. The scoped
// preference caches below are protected by cacheLock.
final class UserPreferencesStore: Observable, @unchecked Sendable {
    static let shared = UserPreferencesStore()

    private let defaults: UserDefaults
    private let observation = ObservationRegistrar()
    private let mutationLock = NSLock()
    private let cacheLock = NSLock()
    private var activeMutationCounts: [mach_port_t: Int] = [:]
    private var defaultsObserver: NSObjectProtocol?
    private var changeToken: Bool { false }
    private var themeToken: Bool { false }
    private var languageToken: Bool { false }
    private var privacyMaskToken: Bool { false }
    private var clientSessionToken: Bool { false }
    private var currencyModeToken: Bool { false }
    private var quickNoteMarkersToken: Bool { false }
    private var cachedTheme: AppTheme
    private var cachedLanguage: AppLanguage
    private var cachedPrivacyMask: Bool
    private var cachedClientSessionActive: Bool
    private var cachedCurrencyModeRaw: String
    private var cachedQuickNoteMarkersRaw: String

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        cachedTheme = Self.decodeTheme(from: defaults)
        cachedLanguage = Self.decodeLanguage(from: defaults)
        cachedPrivacyMask = Self.decodePrivacyMask(from: defaults)
        cachedClientSessionActive = !(defaults.string(forKey: UserPreferenceKeys.clientSession) ?? "").isEmpty
        cachedCurrencyModeRaw = Self.decodeCurrencyModeRaw(from: defaults)
        cachedQuickNoteMarkersRaw = Self.decodeQuickNoteMarkersRaw(from: defaults)
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
        ) { [weak self] _ in
            self?.invalidateFromNotification()
        }
    }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    private static func decodeTheme(from defaults: UserDefaults) -> AppTheme {
        let raw = defaults.string(forKey: UserPreferenceKeys.appTheme) ?? ""
        return StringEnumFallback.value(raw, default: .warmAmber)
    }

    private static func decodeLanguage(from defaults: UserDefaults) -> AppLanguage {
        let raw = defaults.string(forKey: UserPreferenceKeys.languageCode) ?? ""
        return StringEnumFallback.value(raw, default: .chinese)
    }

    private static func decodePrivacyMask(from defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: UserPreferenceKeys.privacyMaskAmountsEnabled) != nil else { return false }
        return defaults.bool(forKey: UserPreferenceKeys.privacyMaskAmountsEnabled)
    }

    private static func decodeCurrencyModeRaw(from defaults: UserDefaults) -> String {
        defaults.string(forKey: UserPreferenceKeys.exportCurrencyDisplayMode) ?? ""
    }

    private static func decodeQuickNoteMarkersRaw(from defaults: UserDefaults) -> String {
        (defaults.string(forKey: UserPreferenceKeys.quickNoteConvertedMarkers) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var currentTheme: AppTheme {
        observation.access(self, keyPath: \.themeToken)
        cacheLock.lock()
        let value = cachedTheme
        cacheLock.unlock()
        return value
    }

    var currentLanguage: AppLanguage {
        observation.access(self, keyPath: \.languageToken)
        cacheLock.lock()
        let value = cachedLanguage
        cacheLock.unlock()
        return value
    }

    var isPrivacyMaskEnabled: Bool {
        observation.access(self, keyPath: \.privacyMaskToken)
        cacheLock.lock()
        let value = cachedPrivacyMask
        cacheLock.unlock()
        return value
    }

    // Observing all defaults would revoke backups on unrelated preference writes.
    var isPresentingToClient: Bool {
        observation.access(self, keyPath: \.clientSessionToken)
        return cacheLock.withLock { cachedClientSessionActive }
    }

    var currentCurrencyModeRaw: String {
        observation.access(self, keyPath: \.currencyModeToken)
        cacheLock.lock()
        let value = cachedCurrencyModeRaw
        cacheLock.unlock()
        return value
    }

    var quickNoteConvertedMarkersRaw: String {
        observation.access(self, keyPath: \.quickNoteMarkersToken)
        cacheLock.lock()
        let value = cachedQuickNoteMarkersRaw
        cacheLock.unlock()
        return value
    }

    private func trackAccess() {
        observation.access(self, keyPath: \.changeToken)
    }

    private func invalidateFromNotification() {
        let thread = pthread_mach_thread_np(pthread_self())
        mutationLock.lock()
        let isMutatingOnCurrentThread = (activeMutationCounts[thread] ?? 0) > 0
        mutationLock.unlock()
        guard !isMutatingOnCurrentThread else { return }
        refreshScopedCaches(forKey: nil)
        invalidate()
    }

    private func invalidate() {
        observation.withMutation(of: self, keyPath: \.changeToken) {}
    }

    private func refreshScopedCaches(forKey key: String?) {
        refreshCache(when: key == nil || key == UserPreferenceKeys.appTheme, keyPath: \.themeToken,
                     decode: { Self.decodeTheme(from: self.defaults) },
                     read: { self.cachedTheme }, write: { self.cachedTheme = $0 })
        refreshCache(when: key == nil || key == UserPreferenceKeys.languageCode, keyPath: \.languageToken,
                     decode: { Self.decodeLanguage(from: self.defaults) },
                     read: { self.cachedLanguage }, write: { self.cachedLanguage = $0 })
        refreshCache(when: key == nil || key == UserPreferenceKeys.privacyMaskAmountsEnabled, keyPath: \.privacyMaskToken,
                     decode: { Self.decodePrivacyMask(from: self.defaults) },
                     read: { self.cachedPrivacyMask }, write: { self.cachedPrivacyMask = $0 })
        refreshCache(when: key == nil || key == UserPreferenceKeys.clientSession, keyPath: \.clientSessionToken,
                     decode: { !(self.defaults.string(forKey: UserPreferenceKeys.clientSession) ?? "").isEmpty },
                     read: { self.cachedClientSessionActive }, write: { self.cachedClientSessionActive = $0 })
        refreshCache(when: key == nil || key == UserPreferenceKeys.exportCurrencyDisplayMode, keyPath: \.currencyModeToken,
                     decode: { Self.decodeCurrencyModeRaw(from: self.defaults) },
                     read: { self.cachedCurrencyModeRaw }, write: { self.cachedCurrencyModeRaw = $0 })
        refreshCache(when: key == nil || key == UserPreferenceKeys.quickNoteConvertedMarkers, keyPath: \.quickNoteMarkersToken,
                     decode: { Self.decodeQuickNoteMarkersRaw(from: self.defaults) },
                     read: { self.cachedQuickNoteMarkersRaw }, write: { self.cachedQuickNoteMarkersRaw = $0 })
    }

    private func refreshCache<Value: Equatable>(
        when matches: Bool,
        keyPath: KeyPath<UserPreferencesStore, Bool>,
        decode: () -> Value,
        read: () -> Value,
        write: (Value) -> Void
    ) {
        guard matches else { return }
        guard cacheLock.withLock({ read() != decode() }) else { return }
        observation.withMutation(of: self, keyPath: keyPath) {
            // Observation callbacks may have triggered another preference write.
            // Re-read while publishing so a stale refresh cannot win the race.
            cacheLock.withLock { write(decode()) }
        }
    }

    private func mutate(key: String? = nil, _ operation: () -> Void) {
        let thread = pthread_mach_thread_np(pthread_self())
        mutationLock.lock()
        activeMutationCounts[thread, default: 0] += 1
        mutationLock.unlock()
        defer {
            mutationLock.lock()
            if let count = activeMutationCounts[thread], count > 1 {
                activeMutationCounts[thread] = count - 1
            } else {
                activeMutationCounts.removeValue(forKey: thread)
            }
            mutationLock.unlock()
        }
        observation.withMutation(of: self, keyPath: \.changeToken, operation)
        refreshScopedCaches(forKey: key)
    }
}

extension UserPreferencesStore {
    func contains(_ key: String) -> Bool {
        trackAccess()
        return defaults.object(forKey: key) != nil
    }

    func bool(_ key: String, default defaultValue: Bool) -> Bool {
        guard contains(key) else { return defaultValue }
        return defaults.bool(forKey: key)
    }

    func int(_ key: String, default defaultValue: Int) -> Int {
        guard contains(key) else { return defaultValue }
        return defaults.integer(forKey: key)
    }

    func optionalInt(_ key: String) -> Int? {
        trackAccess()
        return defaults.object(forKey: key) as? Int
    }

    func string(_ key: String, default defaultValue: String = "", trimWhitespace: Bool = true) -> String {
        trackAccess()
        let raw = defaults.string(forKey: key) ?? ""
        let normalized = trimWhitespace ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw
        return normalized.isEmpty ? defaultValue : normalized
    }

    func double(_ key: String, default defaultValue: Double) -> Double {
        guard contains(key) else { return defaultValue }
        return defaults.double(forKey: key)
    }

    func optionalDouble(_ key: String) -> Double? {
        guard contains(key) else { return nil }
        return defaults.double(forKey: key)
    }

    func object(for key: String) -> Any? {
        trackAccess()
        return defaults.object(forKey: key)
    }

    func data(_ key: String) -> Data? {
        trackAccess()
        return defaults.data(forKey: key)
    }

    func stringArray(_ key: String, default defaultValue: [String] = []) -> [String] {
        trackAccess()
        return defaults.stringArray(forKey: key) ?? defaultValue
    }

    func set(_ value: Bool, for key: String) {
        mutate(key: key) { defaults.set(value, forKey: key) }
    }

    func set(_ value: Int, for key: String) {
        mutate(key: key) { defaults.set(value, forKey: key) }
    }

    func set(_ value: Double, for key: String) {
        mutate(key: key) { defaults.set(value, forKey: key) }
    }

    func set(_ value: String, for key: String) {
        mutate(key: key) { defaults.set(value, forKey: key) }
    }

    func set(_ value: [String], for key: String) {
        mutate(key: key) { defaults.set(value, forKey: key) }
    }

    func set(_ value: Data, for key: String) {
        mutate(key: key) { defaults.set(value, forKey: key) }
    }

    func removeObject(for key: String) {
        mutate(key: key) { defaults.removeObject(forKey: key) }
    }

    /// Drops values for settings that no longer exist, so stale choices cannot resurface.
    func removeRetiredKeys() {
        removeObject(for: UserPreferenceKeys.retiredAutoSave)
    }

    func removePersistentDomain(forName name: String) {
        mutate(key: nil) { defaults.removePersistentDomain(forName: name) }
    }

    func synchronize() {
        defaults.synchronize()
    }

    func unixDate(for key: String) -> Date? {
        guard let raw = optionalDouble(key), raw > 0 else { return nil }
        return Date(timeIntervalSince1970: raw)
    }

    func setUnixDate(_ date: Date, for key: String) {
        set(date.timeIntervalSince1970, for: key)
    }

    var backupReminderDays: Int {
        let raw = int(UserPreferenceKeys.backupHealthReminderDays, default: 7)
        return max(1, raw == 0 ? 7 : raw)
    }

    var latestSuccessfulBackupDate: Date? {
        let localDate = unixDate(for: UserPreferenceKeys.localBackupLastSuccessAt)
        let cloudDate = unixDate(for: UserPreferenceKeys.cloudCompleteBackupAt)
        switch (localDate, cloudDate) {
        case let (lhs?, rhs?):
            return max(lhs, rhs)
        case let (lhs?, nil):
            return lhs
        case let (nil, rhs?):
            return rhs
        case (nil, nil):
            return nil
        }
    }
}
