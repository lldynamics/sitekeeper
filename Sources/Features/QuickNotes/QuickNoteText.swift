import Foundation

enum QuickNoteText {
    static func displayContent(for note: QuickNote) -> String {
        if !note.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return note.content
        }
        if !note.attachments.isEmpty {
            return attachmentSummary(note.attachments)
        }
        return note.title.isEmpty ? AppLocalization.string("未命名记录") : note.title
    }

    static func attachmentSummary(_ attachments: [QuickNoteAttachment]) -> String {
        guard !attachments.isEmpty else { return "" }
        var mediaCount = 0
        var counts: [QuickNoteAttachmentKind: Int] = [:]
        for attachment in attachments {
            let kind = attachment.attachmentKind
            switch kind {
            case .photo, .video: mediaCount += 1
            case .audio, .drawing, .file: counts[kind, default: 0] += 1
            }
        }
        var parts: [String] = []
        if mediaCount > 0 {
            parts.append(String(format: AppLocalization.string("quick_note_media_count"), Int64(mediaCount)))
        }
        for kind in [QuickNoteAttachmentKind.audio, .drawing, .file] {
            guard let count = counts[kind], count > 0 else { continue }
            parts.append("\(kind.title) \(count)")
        }
        return parts.joined(separator: " · ")
    }

    static func title(from content: String, attachments: [QuickNoteAttachment]) -> String {
        let compact = content.replacingOccurrences(of: "\n", with: " ")
        if !compact.isEmpty { return String(compact.prefix(24)) }
        let summary = attachmentSummary(attachments)
        return summary.isEmpty ? AppLocalization.string("随手记") : summary
    }
}

enum QuickNoteConversionKind: String, CaseIterable, Codable, Sendable {
    case todo
    case log
    case document
    case finance

    var badgeTitle: String {
        switch self {
        case .todo: return AppLocalization.string("quick_note_converted_todo")
        case .log: return AppLocalization.string("quick_note_converted_log")
        case .document: return AppLocalization.string("quick_note_converted_doc")
        case .finance: return AppLocalization.string("quick_note_converted_finance")
        }
    }
}

enum QuickNoteConversionMarkerStore {
    private final class DecodedCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cachedRaw: String?
        private var cachedMap: [String: [String]] = [:]

        func map(for raw: String) -> [String: [String]] {
            lock.lock()
            if cachedRaw == raw {
                let value = cachedMap
                lock.unlock()
                return value
            }
            lock.unlock()

            let decoded: [String: [String]]
            if !raw.isEmpty,
               let data = raw.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([String: [String]].self, from: data) {
                decoded = parsed
            } else {
                decoded = [:]
            }

            lock.lock()
            cachedRaw = raw
            cachedMap = decoded
            lock.unlock()
            return decoded
        }

        func store(raw: String, map: [String: [String]]) {
            lock.lock()
            cachedRaw = raw
            cachedMap = map
            lock.unlock()
        }
    }

    private static let cache = DecodedCache()

    static func markers(for noteID: UUID) -> [QuickNoteConversionKind] {
        let map = loadAll()
        guard let rawList = map[noteID.uuidString], !rawList.isEmpty else { return [] }
        return rawList.compactMap(QuickNoteConversionKind.init(rawValue:))
    }

    static func mark(_ kind: QuickNoteConversionKind, for noteID: UUID, liveIDs: Set<UUID>) {
        guard liveIDs.contains(noteID) else { return }
        var map = loadAll().filter { key, _ in UUID(uuidString: key).map(liveIDs.contains) == true }
        var current = map[noteID.uuidString] ?? []
        if !current.contains(kind.rawValue) {
            current.append(kind.rawValue)
            map[noteID.uuidString] = current
        }
        saveAll(map)
    }

    private static func loadAll() -> [String: [String]] {
        let raw = UserPreferencesStore.shared.quickNoteConvertedMarkersRaw
        return cache.map(for: raw)
    }

    private static func saveAll(_ map: [String: [String]]) {
        guard let data = try? JSONEncoder().encode(map),
              let text = String(data: data, encoding: .utf8) else { return }
        cache.store(raw: text, map: map)
        UserPreferencesStore.shared.set(text, for: UserPreferenceKeys.quickNoteConvertedMarkers)
    }
}
