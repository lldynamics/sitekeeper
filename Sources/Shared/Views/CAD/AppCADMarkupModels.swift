import CoreGraphics
import Foundation
import simd
import SwiftUI
import UIKit

enum CADMarkupTool: String, CaseIterable, Codable, Hashable, Sendable {
    case freehand
    case arrow
    case rectangle
    case cloud
    case text

    var localizedTitle: String {
        switch self {
        case .freehand: return AppLocalization.string("cad_markup_freehand")
        case .arrow: return AppLocalization.string("cad_markup_arrow")
        case .rectangle: return AppLocalization.string("cad_markup_rect")
        case .cloud: return AppLocalization.string("cad_markup_cloud")
        case .text: return AppLocalization.string("cad_markup_text")
        }
    }

    var systemImage: String {
        switch self {
        case .freehand: return "scribble.variable"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .cloud: return "cloud"
        case .text: return "textformat"
        }
    }
}

enum CADMarkupColor: String, CaseIterable, Codable, Hashable, Sendable {
    case red
    case orange
    case yellow
    case green
    case blue

    var localizedTitle: String {
        switch self {
        case .red: return AppLocalization.string("cad.markup.color.red")
        case .orange: return AppLocalization.string("cad.markup.color.orange")
        case .yellow: return AppLocalization.string("cad.markup.color.yellow")
        case .green: return AppLocalization.string("cad.markup.color.green")
        case .blue: return AppLocalization.string("cad.markup.color.blue")
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .red: return Color(red: 0.96, green: 0.24, blue: 0.24)
        case .orange: return Color(red: 1.0, green: 0.56, blue: 0.12)
        case .yellow: return Color(red: 0.98, green: 0.84, blue: 0.14)
        case .green: return Color(red: 0.18, green: 0.80, blue: 0.42)
        case .blue: return Color(red: 0.20, green: 0.62, blue: 1.0)
        }
    }

    var uiColor: UIColor {
        switch self {
        case .red: return UIColor(red: 0.96, green: 0.24, blue: 0.24, alpha: 1)
        case .orange: return UIColor(red: 1.0, green: 0.56, blue: 0.12, alpha: 1)
        case .yellow: return UIColor(red: 0.98, green: 0.84, blue: 0.14, alpha: 1)
        case .green: return UIColor(red: 0.18, green: 0.80, blue: 0.42, alpha: 1)
        case .blue: return UIColor(red: 0.20, green: 0.62, blue: 1.0, alpha: 1)
        }
    }
}

struct CADMarkupPoint: Codable, Hashable, Sendable {
    let x: Double
    let y: Double

    init(_ simd: SIMD2<Double>) {
        self.x = simd.x
        self.y = simd.y
    }

    var simd: SIMD2<Double> { SIMD2<Double>(x, y) }
}

// Existing local sidecars used Foundation's numeric reference date.
@propertyWrapper
struct CADCreationDate: Codable, Hashable, Sendable {
    var wrappedValue: Date?

    init(wrappedValue: Date?) { self.wrappedValue = wrappedValue }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            wrappedValue = nil
        } else if let seconds = try? value.decode(Double.self) {
            wrappedValue = Date(timeIntervalSinceReferenceDate: seconds)
        } else if let date = Formatters.parseDateOrDateTime(try value.decode(String.self)) {
            wrappedValue = date
        } else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid CAD creation date")
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        guard let wrappedValue else { return try value.encodeNil() }
        try value.encode(wrappedValue.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}

extension KeyedDecodingContainer {
    func decode(_ type: CADCreationDate.Type, forKey key: Key) throws -> CADCreationDate {
        try decodeIfPresent(type, forKey: key) ?? CADCreationDate(wrappedValue: nil)
    }
}

extension KeyedEncodingContainer {
    mutating func encode(_ value: CADCreationDate, forKey key: Key) throws {
        if value.wrappedValue != nil { try encodeIfPresent(value, forKey: key) }
    }
}

struct CADMarkupItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var layoutName: String
    var tool: CADMarkupTool
    var color: CADMarkupColor
    var points: [CADMarkupPoint]
    var text: String = ""
    var lineWidth: Double = 2.6
    var opacity: Double?
    var author: String?
    @CADCreationDate var created: Date? = nil
    var group: String?
    var hidden: Bool?
    var origin: CADMarkupPoint?

    func rebased(to layoutOrigin: SIMD2<Double>) -> Self {
        var copy = self
        let shift = (origin?.simd ?? layoutOrigin) - layoutOrigin
        copy.points = points.map { CADMarkupPoint($0.simd + shift) }
        copy.origin = CADMarkupPoint(layoutOrigin)
        return copy
    }
}

struct CADMarkupEnvelope: Codable, Sendable {
    var items: [CADMarkupItem]
    var updatedAt: TimeInterval
}

@MainActor
enum AppCADMarkupStore {
    private static let ioQueue = DispatchQueue(label: "sitekeeper.cad.markup.io", qos: .utility)
    private static var cachedDefaultDict: [String: CADMarkupEnvelope]?
    private static var pendingDefault: [String: (legacyKey: String, items: [CADMarkupItem])] = [:]
    private static var inFlightDefault: [String: (legacyKey: String, items: [CADMarkupItem])] = [:]
    private static var inFlightObservers: [String: @MainActor () -> Void] = [:]
    private static var flushObservers: [String: @MainActor () -> Void] = [:]
    private static var flushTask: Task<Void, Never>?
    private static var storeGeneration = 0

    nonisolated private static var defaultStoreURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return support.appendingPathComponent("CADMarkups.json")
    }

    static func prepareCache() async {
        guard cachedDefaultDict == nil, let target = defaultStoreURL else { return }
        let generation = storeGeneration
        let values: [String: CADMarkupEnvelope] = await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: Self.loadAll(storeURL: target))
            }
        }
        guard generation == storeGeneration, cachedDefaultDict == nil, !Task.isCancelled else { return }
        cachedDefaultDict = values
    }

    static func flushPendingInBackground() {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingDefault.isEmpty else { return }
        Task { await flushPendingAsync() }
    }

    static func load(for fileURL: URL, storeURL: URL? = nil) -> [CADMarkupItem] {
        let stableKey = key(for: fileURL)
        if storeURL == nil, let pending = pendingDefault[stableKey] ?? inFlightDefault[stableKey] {
            return pending.items
        }
        let dict: [String: CADMarkupEnvelope]
        if storeURL == nil, let cached = cachedDefaultDict {
            dict = cached
        } else {
            dict = loadAll(storeURL: storeURL ?? defaultStoreURL)
            if storeURL == nil { cachedDefaultDict = dict }
        }
        return dict[stableKey]?.items ?? dict[fileURL.standardizedFileURL.path]?.items ?? []
    }

    @discardableResult
    static func save(_ items: [CADMarkupItem], for fileURL: URL, storeURL: URL? = nil) -> Bool {
        guard let target = storeURL ?? defaultStoreURL else { return false }
        let stableKey = key(for: fileURL)
        let legacyKey = fileURL.standardizedFileURL.path
        if storeURL == nil {
            if !inFlightDefault.isEmpty { flushPending() }
            storeGeneration &+= 1
            pendingDefault.removeValue(forKey: stableKey)
            inFlightDefault.removeValue(forKey: stableKey)
            flushObservers.removeValue(forKey: stableKey)
        }
        let writeBlock: () -> [String: CADMarkupEnvelope]? = {
            var dict: [String: CADMarkupEnvelope] = [:]
            if FileManager.default.fileExists(atPath: target.path) {
                do {
                    let data = try Data(contentsOf: target)
                    dict = try JSONDecoder().decode([String: CADMarkupEnvelope].self, from: data)
                } catch {
                    StorageIssueLog.recordEvent(
                        "cad_markup.decode_failed",
                        category: .fileStorage,
                        details: ["file": target.lastPathComponent],
                        error: error
                    )
                    return nil
                }
            }
            if stableKey != legacyKey {
                dict.removeValue(forKey: legacyKey)
            }
            if items.isEmpty {
                dict.removeValue(forKey: stableKey)
            } else {
                dict[stableKey] = CADMarkupEnvelope(
                    items: items,
                    updatedAt: Date().timeIntervalSinceReferenceDate
                )
            }
            guard writeDictionary(dict, to: target) else { return nil }
            return dict
        }
        if storeURL == nil {
            guard let updated = ioQueue.sync(execute: writeBlock) else { return false }
            cachedDefaultDict = updated
            return true
        }
        return writeBlock() != nil
    }

    static func scheduleSave(_ items: [CADMarkupItem], for fileURL: URL, onFailure: (@MainActor () -> Void)? = nil) {
        let stableKey = key(for: fileURL)
        let legacyKey = fileURL.standardizedFileURL.path
        pendingDefault[stableKey] = (legacyKey: legacyKey, items: items)
        if let onFailure { flushObservers[stableKey] = onFailure }
        if var cached = cachedDefaultDict {
            if stableKey != legacyKey { cached.removeValue(forKey: legacyKey) }
            if items.isEmpty {
                cached.removeValue(forKey: stableKey)
            } else {
                cached[stableKey] = CADMarkupEnvelope(items: items, updatedAt: Date().timeIntervalSinceReferenceDate)
            }
            cachedDefaultDict = cached
        }
        flushTask?.cancel()
        flushTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            flushTask = nil
            await flushPendingAsync()
        }
    }

    @discardableResult
    static func flushPending() -> Bool {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingDefault.isEmpty || !inFlightDefault.isEmpty else { return true }
        guard let target = defaultStoreURL else { return false }
        storeGeneration &+= 1
        let batch = inFlightDefault.merging(pendingDefault) { _, latest in latest }
        let observers = inFlightObservers.merging(flushObservers) { _, latest in latest }
        pendingDefault.removeAll()
        inFlightDefault.removeAll()
        inFlightObservers.removeAll()
        flushObservers.removeAll()
        let updated: [String: CADMarkupEnvelope]? = ioQueue.sync {
            Self.mergeAndWrite(batch: batch, to: target)
        }
        if let updated {
            cachedDefaultDict = updated
            return true
        }
        pendingDefault = batch
        for callback in observers.values { callback() }
        return false
    }

    private static func flushPendingAsync() async {
        guard !pendingDefault.isEmpty, let target = defaultStoreURL else { return }
        let batch = inFlightDefault.merging(pendingDefault) { _, latest in latest }
        let observers = inFlightObservers.merging(flushObservers) { _, latest in latest }
        storeGeneration &+= 1
        let gen = storeGeneration
        inFlightDefault = batch
        inFlightObservers = observers
        pendingDefault.removeAll()
        flushObservers.removeAll()
        let updated: [String: CADMarkupEnvelope]? = await withCheckedContinuation { cont in
            ioQueue.async {
                cont.resume(returning: Self.mergeAndWrite(batch: batch, to: target))
            }
        }
        guard gen == storeGeneration else { return }
        inFlightDefault.removeAll()
        inFlightObservers.removeAll()
        if let updated {
            // Keep any edits that arrived while the background write was running.
            var merged = updated
            for (stableKey, entry) in pendingDefault {
                if stableKey != entry.legacyKey { merged.removeValue(forKey: entry.legacyKey) }
                if entry.items.isEmpty {
                    merged.removeValue(forKey: stableKey)
                } else {
                    merged[stableKey] = CADMarkupEnvelope(items: entry.items, updatedAt: Date().timeIntervalSinceReferenceDate)
                }
            }
            cachedDefaultDict = merged
        } else {
            pendingDefault = batch.merging(pendingDefault) { _, latest in latest }
            for callback in observers.values { callback() }
        }
    }

    nonisolated private static func mergeAndWrite(
        batch: [String: (legacyKey: String, items: [CADMarkupItem])],
        to target: URL
    ) -> [String: CADMarkupEnvelope]? {
        var dict: [String: CADMarkupEnvelope] = [:]
        if FileManager.default.fileExists(atPath: target.path) {
            do {
                let data = try Data(contentsOf: target)
                dict = try JSONDecoder().decode([String: CADMarkupEnvelope].self, from: data)
            } catch {
                StorageIssueLog.recordEvent(
                    "cad_markup.decode_failed",
                    category: .fileStorage,
                    details: ["file": target.lastPathComponent],
                    error: error
                )
                return nil
            }
        }
        let now = Date().timeIntervalSinceReferenceDate
        for (stableKey, entry) in batch {
            if stableKey != entry.legacyKey { dict.removeValue(forKey: entry.legacyKey) }
            if entry.items.isEmpty {
                dict.removeValue(forKey: stableKey)
            } else {
                dict[stableKey] = CADMarkupEnvelope(items: entry.items, updatedAt: now)
            }
        }
        guard writeDictionary(dict, to: target) else { return nil }
        return dict
    }

    nonisolated private static func writeDictionary(_ dict: [String: CADMarkupEnvelope], to target: URL) -> Bool {
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            let data = try JSONEncoder().encode(dict)
            try data.write(to: target, options: .atomic)
            _ = BackupArchiveSecurity.applyDataProtection(to: target)
            return true
        } catch {
            StorageIssueLog.recordEvent(
                "cad_markup.save_failed",
                category: .fileStorage,
                details: ["file": target.lastPathComponent],
                error: error
            )
            return false
        }
    }

    static func clearAll(storeURL: URL? = nil) {
        if storeURL == nil {
            storeGeneration &+= 1
            flushTask?.cancel()
            flushTask = nil
            pendingDefault.removeAll()
            inFlightDefault.removeAll()
            flushObservers.removeAll()
            inFlightObservers.removeAll()
            cachedDefaultDict = nil
        }
        guard let target = storeURL ?? defaultStoreURL else { return }
        let remove = {
            _ = try? FileOps.removeIfExists(
                at: target,
                strategy: .permanent,
                context: .init(event: "cad_markup.clear_all", category: .fileStorage, source: "AppCADMarkupStore.clearAll")
            )
        }
        if storeURL == nil {
            ioQueue.sync(execute: remove)
        } else {
            remove()
        }
    }
}
