import Foundation

enum MaterialIdentity {
    static func selectionKey(_ item: CommonMaterial) -> String { "preset:\(item.id)" }
    static func selectionKey(_ item: UserMaterial) -> String { "custom:\(item.id)" }

    static func normalizedComponent(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
    }

    static func normalizedCategory(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func key(name: String, specification: String, unit: String) -> String {
        [name, specification, unit].map {
            normalizedComponent($0).replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "|", with: "%7C")
        }.joined(separator: "|")
    }
}

/// Historical provenance only. A draft keeps its own values even after a library
/// entry is edited or deleted. The row ID remains independent of these IDs.
struct MaterialSheetSource: Codable, Equatable, Sendable {
    var presetID: String?
    var customID: UUID?
    var priceEntryID: UUID?
    let category: String

    static func preset(_ item: CommonMaterial, price: MaterialPriceEntry? = nil) -> Self {
        Self(presetID: item.id, priceEntryID: price?.id, category: item.category.rawValue)
    }

    static func custom(_ item: UserMaterial, price: MaterialPriceEntry? = nil) -> Self {
        Self(customID: item.id, priceEntryID: price?.id, category: item.category.isEmpty ? price?.category ?? "" : item.category)
    }
}

extension MaterialSheetDraft {
    func removingPrivateLibraryIDs() -> Self {
        var copy = self
        for index in copy.items.indices {
            copy.items[index].source?.customID = nil
            copy.items[index].source?.priceEntryID = nil
        }
        return copy
    }
}

enum MaterialSheetPhotoBudget {
    static let maximumPhotoBytes = 512 * 1024
    static let maximumTotalBytes = 8 * 1024 * 1024

    private struct PhotoID: Hashable {
        let draft: UUID
        let item: UUID
    }

    static func permits(_ drafts: [MaterialSheetDraft]) -> Bool {
        permits(drafts, total: maximumTotalBytes, perPhoto: maximumPhotoBytes)
    }

    // Count the final rows, including archives. Replacing a photo keeps one row,
    // while copying it to another row stores another copy in the JSON snapshot.
    static func permitsEdit(_ drafts: [MaterialSheetDraft], replacing current: [MaterialSheetDraft]) -> Bool {
        if permits(drafts) { return true }
        var previousTotal = 0
        var oversized: [PhotoID: Data] = [:]
        for draft in current {
            for item in draft.items {
                guard let data = item.attachmentData else { continue }
                previousTotal += data.count
                if data.count > maximumPhotoBytes {
                    oversized[PhotoID(draft: draft.id, item: item.id)] = data
                }
            }
        }
        return permits(drafts, total: max(maximumTotalBytes, previousTotal),
                       perPhoto: maximumPhotoBytes, oversized: oversized)
    }

    static func permitsLegacyRestore(_ drafts: [MaterialSheetDraft], limit: Int) -> Bool {
        permits(drafts, total: limit, perPhoto: limit)
    }

    private static func permits(
        _ drafts: [MaterialSheetDraft], total: Int, perPhoto: Int, oversized: [PhotoID: Data] = [:]
    ) -> Bool {
        var remaining = total
        var legacy = oversized
        for draft in drafts {
            for item in draft.items {
                guard let data = item.attachmentData else { continue }
                guard data.count <= remaining else { return false }
                if data.count > perPhoto {
                    // An older attachment may stay in its original row or shrink.
                    let key = PhotoID(draft: draft.id, item: item.id)
                    guard let old = legacy.removeValue(forKey: key),
                          data.count < old.count || data == old else { return false }
                }
                remaining -= data.count
            }
        }
        return true
    }

    static var limitMessage: String { AppLocalization.string("材料单照片已达到容量上限。") }
}
