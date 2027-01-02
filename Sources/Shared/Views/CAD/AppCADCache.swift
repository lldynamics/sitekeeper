import CryptoKit
import Darwin
import Foundation

enum AppCADCache {
    // NSCache synchronizes access and can discard the one retained drawing under
    // pressure. Retain only small entries, never the original file mapping.
    private final class DecodedEntry {
        let bytes: Data
        let snapshot: CADDocumentSnapshot

        init(_ data: Data, _ snapshot: CADDocumentSnapshot) {
            bytes = data.withUnsafeBytes { Data($0) }
            self.snapshot = snapshot
        }
    }

    private final class ReopenCache: NSCache<NSURL, DecodedEntry>, @unchecked Sendable {}
    private static let recent: ReopenCache = {
        let cache = ReopenCache()
        cache.countLimit = 1
        return cache
    }()

    private static let magicBytes: [UInt8] = [0x53, 0x4B, 0x43, 0x35] // "SKC5"
    private static let formatVersion = "skcad-cache-v11"
    private static let maxCacheBytes: Int64 = (ProcessInfo.processInfo.physicalMemory < 4_000_000_000 ? 128 : 256) * 1024 * 1024

    static func xrefFingerprint(for aliases: [String: URL]) -> String {
        guard !aliases.isEmpty else { return "" }
        let parts = aliases
            .sorted { $0.key < $1.key }
            .prefix(256)
            .compactMap { key, url -> String? in
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
                    return nil
                }
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
                return "\(key)=\(url.lastPathComponent):\(size):\(String(format: "%.3f", mod))"
            }
        return parts.joined(separator: ";")
    }

    static func cacheDirectory(customRoot: URL? = nil) -> URL? {
        if let customRoot { return customRoot }
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return caches.appendingPathComponent("CADGeometryCache", isDirectory: true)
    }

    static func clearAll(cacheDirectory customRoot: URL? = nil) {
        recent.removeAllObjects()
        guard let dir = cacheDirectory(customRoot: customRoot) else { return }
        _ = try? FileOps.removeIfExists(
            at: dir,
            strategy: .permanent,
            context: .init(event: "cad_cache.clear_all", category: .fileStorage, source: "AppCADCache.clearAll")
        )
    }

    static func read(
        for fileURL: URL,
        cacheDirectory customRoot: URL? = nil,
        xrefFingerprint: String = "",
        isCancelled: () -> Bool = { false }
    ) -> CADDocumentSnapshot? {
        guard !isCancelled(),
              let entryURL = cacheFileURL(
                  for: fileURL,
                  cacheDirectory: customRoot,
                  xrefFingerprint: xrefFingerprint
              )
        else { return nil }
        return read(at: entryURL, isCancelled: isCancelled)
    }

    static func read(at entryURL: URL, isCancelled: () -> Bool) -> CADDocumentSnapshot? {
        guard !isCancelled(),
              let data = try? Data(contentsOf: entryURL, options: [.mappedIfSafe]),
              data.count >= 8,
              data.prefix(4).elementsEqual(magicBytes)
        else { return nil }
        // Require the current bytes even on a hit. Replacing, damaging or deleting
        // a file must invalidate the decoded value even at the same path and size.
        let canReuse = data.count <= 2 * 1024 * 1024
        if canReuse, let hit = recent.object(forKey: entryURL as NSURL), hit.bytes == data {
            guard !isCancelled() else { return nil }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: entryURL.path)
            return hit.snapshot
        }
        let headerLen = Int(CADCacheBinaryCodec.readUInt32LE(data, offset: 4))
        let payloadStart = 8 + headerLen
        guard !isCancelled(), headerLen > 0, payloadStart <= data.count,
              let metadata = try? JSONDecoder().decode(CADCacheHeader.self, from: data[8..<payloadStart]),
              metadata.layers.count <= Int(UInt16.max) + 1,
              Set(metadata.layers.map(\.id)).count == metadata.layers.count
        else { return nil }

        var cursor = payloadStart
        var layouts: [CADLayoutSnapshot] = []
        layouts.reserveCapacity(metadata.layouts.count)
        for meta in metadata.layouts {
            guard !isCancelled(),
                  let slice = CADCacheBinaryCodec.decodeLayout(meta, from: data, cursor: &cursor, isCancelled: isCancelled)
            else { return nil }
            layouts.append(slice)
        }
        guard !isCancelled(), !layouts.isEmpty else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: entryURL.path)
        let snapshot = CADDocumentSnapshot(
            formatVersion: metadata.formatVersion,
            layers: metadata.layers,
            layouts: layouts,
            diagnostics: metadata.diagnostics
        )
        if canReuse { recent.setObject(DecodedEntry(data, snapshot), forKey: entryURL as NSURL) }
        return snapshot
    }

    static func write(
        _ snapshot: CADDocumentSnapshot,
        for fileURL: URL,
        cacheDirectory customRoot: URL? = nil,
        xrefFingerprint: String = "",
        isCancelled: () -> Bool = { false }
    ) {
        guard !isCancelled(),
              let entryURL = cacheFileURL(
                  for: fileURL,
                  cacheDirectory: customRoot,
                  xrefFingerprint: xrefFingerprint
              )
        else { return }
        write(snapshot, to: entryURL, isCancelled: isCancelled)
    }

    static func write(
        _ snapshot: CADDocumentSnapshot,
        to entryURL: URL,
        isCancelled: () -> Bool = { false }
    ) {
        let dir = entryURL.deletingLastPathComponent()
        guard !isCancelled() else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var encodedLayouts: [CADCacheEncodedLayout] = []
        encodedLayouts.reserveCapacity(snapshot.layouts.count)
        for layout in snapshot.layouts {
            guard !isCancelled() else { return }
            encodedLayouts.append(CADCacheBinaryCodec.encodeLayout(layout))
        }
        let header = CADCacheHeader(
            formatVersion: snapshot.formatVersion,
            layers: snapshot.layers,
            diagnostics: snapshot.diagnostics,
            layouts: encodedLayouts.map(\.meta)
        )
        guard !isCancelled(),
              let headerData = try? JSONEncoder().encode(header),
              let headerLen = UInt32(exactly: headerData.count),
              !isCancelled()
        else { return }

        guard writeAtomically(
            entryURL: entryURL,
            headerData: headerData,
            headerLen: headerLen,
            layouts: snapshot.layouts,
            encodedLayouts: encodedLayouts,
            isCancelled: isCancelled
        ) else { return }
        if !isCancelled() { pruneIfNeeded(in: dir) }
    }

    private static func writeAtomically(
        entryURL: URL,
        headerData: Data,
        headerLen: UInt32,
        layouts: [CADLayoutSnapshot],
        encodedLayouts: [CADCacheEncodedLayout],
        isCancelled: () -> Bool
    ) -> Bool {
        let dir = entryURL.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent("\(entryURL.lastPathComponent).\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil) else { return false }
        _ = BackupArchiveSecurity.applyDataProtection(to: tempURL)
        var committed = false
        defer {
            if !committed { try? FileManager.default.removeItem(at: tempURL) }
        }
        do {
            let handle = try FileHandle(forWritingTo: tempURL)
            defer { try? handle.close() }
            var prefix = Data(capacity: 8)
            prefix.append(contentsOf: magicBytes)
            CADCacheBinaryCodec.appendLE(headerLen, to: &prefix)
            try handle.write(contentsOf: prefix)
            try handle.write(contentsOf: headerData)
            for (layout, binary) in zip(layouts, encodedLayouts) {
                guard !isCancelled() else { return false }
                try binary.write(layout, to: handle)
            }
            try handle.synchronize()
        } catch {
            return false
        }
        guard !isCancelled(), rename(tempURL.path, entryURL.path) == 0 else { return false }
        committed = true
        return true
    }

    static func cacheFileURL(
        for fileURL: URL,
        cacheDirectory customRoot: URL? = nil,
        xrefFingerprint: String = ""
    ) -> URL? {
        guard let dir = cacheDirectory(customRoot: customRoot),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        else { return nil }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attrs[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let keyString = "\(formatVersion)|\(fileURL.standardizedFileURL.path)|\(size)|\(String(format: "%.6f", modified))|\(xrefFingerprint)"
        let digits = Array("0123456789abcdef".utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in SHA256.hash(data: Data(keyString.utf8)) {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 15)])
        }
        let hex = String(decoding: bytes, as: UTF8.self)
        return dir.appendingPathComponent("\(hex).skcad")
    }

    private static func pruneIfNeeded(in dir: URL) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return }
        var entries: [(url: URL, size: Int64, modified: Date)] = urls.compactMap { url in
            guard url.pathExtension == "skcad",
                  let values = try? url.resourceValues(forKeys: Set(keys))
            else { return nil }
            return (url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > maxCacheBytes else { return }
        entries.sort { $0.modified < $1.modified }
        for entry in entries where total > maxCacheBytes {
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

private struct CADCacheHeader: Codable {
    let formatVersion: String
    let layers: [CADLayerInfo]
    let diagnostics: CADDocumentDiagnostics
    let layouts: [CADCacheLayoutMeta]
}
