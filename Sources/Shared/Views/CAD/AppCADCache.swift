import CryptoKit
import Foundation

enum AppCADCache {
    private static let magicBytes: [UInt8] = [0x53, 0x4B, 0x43, 0x32] // "SKC2"
    private static let formatVersion = "skcad-cache-v3"
    private static let maxCacheBytes: Int64 = 256 * 1024 * 1024

    private struct LayoutHeaderMetadata: Codable {
        let id: Int
        let name: String
        let isModelSpace: Bool
        let originX: Double
        let originY: Double
        let minX: Float
        let minY: Float
        let maxX: Float
        let maxY: Float
        let chunks: [CADTileChunkMeta]
        let lineCount: Int
        let lineByteCount: Int
        let triCount: Int
        let triByteCount: Int
        let texts: [CADTextItem]
    }

    private struct CacheHeaderMetadata: Codable {
        let formatVersion: String
        let layers: [CADLayerInfo]
        let diagnostics: CADDocumentDiagnostics
        let layouts: [LayoutHeaderMetadata]
    }

    static func cacheDirectory(customRoot: URL? = nil) -> URL? {
        if let customRoot {
            return customRoot
        }
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return caches.appendingPathComponent("CADGeometryCache", isDirectory: true)
    }

    static func clearAll(cacheDirectory customRoot: URL? = nil) {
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
        isCancelled: () -> Bool = { false }
    ) -> CADDocumentSnapshot? {
        guard !isCancelled(),
              let entryURL = cacheFileURL(for: fileURL, cacheDirectory: customRoot),
              let data = try? Data(contentsOf: entryURL, options: [.mappedIfSafe]),
              data.count >= 8,
              Array(data.prefix(4)) == magicBytes
        else {
            return nil
        }
        let headerLen = Int(readUInt32LE(data, offset: 4))
        let payloadStart = 8 + headerLen
        guard !isCancelled(), headerLen > 0, payloadStart <= data.count else {
            return nil
        }
        let headerSlice = data.subdata(in: 8..<payloadStart)
        guard let metadata = try? JSONDecoder().decode(CacheHeaderMetadata.self, from: headerSlice) else {
            return nil
        }

        var cursor = payloadStart
        var layouts: [CADLayoutSnapshot] = []
        layouts.reserveCapacity(metadata.layouts.count)
        for meta in metadata.layouts {
            guard !isCancelled(), let slice = decodeLayout(meta, from: data, cursor: &cursor) else {
                return nil
            }
            layouts.append(slice)
        }
        guard !isCancelled(), !layouts.isEmpty else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: entryURL.path)
        return CADDocumentSnapshot(
            formatVersion: metadata.formatVersion,
            layers: metadata.layers,
            layouts: layouts,
            diagnostics: metadata.diagnostics
        )
    }

    private static func decodeLayout(
        _ meta: LayoutHeaderMetadata,
        from data: Data,
        cursor: inout Int
    ) -> CADLayoutSnapshot? {
        guard meta.lineCount >= 0,
              meta.triCount >= 0,
              let expectedLineBytes = meta.lineCount.multipliedReportingOverflow(by: 32).partialValue as Int?,
              meta.lineCount.multipliedReportingOverflow(by: 32).overflow == false,
              meta.lineByteCount == expectedLineBytes,
              let expectedTriBytes = meta.triCount.multipliedReportingOverflow(by: 20).partialValue as Int?,
              meta.triCount.multipliedReportingOverflow(by: 20).overflow == false,
              meta.triByteCount == expectedTriBytes
        else {
            return nil
        }
        let (lineEnd, lineOverflow) = cursor.addingReportingOverflow(meta.lineByteCount)
        guard !lineOverflow else { return nil }
        let (triEnd, triOverflow) = lineEnd.addingReportingOverflow(meta.triByteCount)
        guard !triOverflow, lineEnd >= cursor, triEnd >= lineEnd, triEnd <= data.count else {
            return nil
        }
        for chunk in meta.chunks {
            let (lEnd, lOver) = chunk.lineOffset.addingReportingOverflow(chunk.lineCountLOD0)
            let (tEnd, tOver) = chunk.triOffset.addingReportingOverflow(chunk.triCount)
            guard !lOver, !tOver,
                  chunk.lineCountLOD1 <= chunk.lineCountLOD0,
                  chunk.lineCountLOD2 <= chunk.lineCountLOD0,
                  Int(lEnd) <= meta.lineCount,
                  Int(tEnd) <= meta.triCount
            else {
                return nil
            }
        }
        let lineData = meta.lineByteCount > 0 ? data.subdata(in: cursor..<lineEnd) : Data()
        let triData = meta.triByteCount > 0 ? data.subdata(in: lineEnd..<triEnd) : Data()
        cursor = triEnd
        return CADLayoutSnapshot(
            id: meta.id,
            name: meta.name,
            isModelSpace: meta.isModelSpace,
            originX: meta.originX,
            originY: meta.originY,
            minX: meta.minX,
            minY: meta.minY,
            maxX: meta.maxX,
            maxY: meta.maxY,
            chunks: meta.chunks,
            lineData: lineData,
            lineCount: meta.lineCount,
            triData: triData,
            triCount: meta.triCount,
            texts: meta.texts
        )
    }

    static func write(
        _ snapshot: CADDocumentSnapshot,
        for fileURL: URL,
        cacheDirectory customRoot: URL? = nil,
        isCancelled: () -> Bool = { false }
    ) {
        guard !isCancelled(),
              let dir = cacheDirectory(customRoot: customRoot),
              let entryURL = cacheFileURL(for: fileURL, cacheDirectory: dir)
        else {
            return
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let layoutMetas = snapshot.layouts.map { layout in
            LayoutHeaderMetadata(
                id: layout.id,
                name: layout.name,
                isModelSpace: layout.isModelSpace,
                originX: layout.originX,
                originY: layout.originY,
                minX: layout.minX,
                minY: layout.minY,
                maxX: layout.maxX,
                maxY: layout.maxY,
                chunks: layout.chunks,
                lineCount: layout.lineCount,
                lineByteCount: layout.lineData.count,
                triCount: layout.triCount,
                triByteCount: layout.triData.count,
                texts: layout.texts
            )
        }
        let header = CacheHeaderMetadata(
            formatVersion: snapshot.formatVersion,
            layers: snapshot.layers,
            diagnostics: snapshot.diagnostics,
            layouts: layoutMetas
        )
        guard !isCancelled(), let headerData = try? JSONEncoder().encode(header), !isCancelled() else { return }

        let payloadBytes = snapshot.layouts.reduce(0) { $0 + $1.lineData.count + $1.triData.count }
        var container = Data(capacity: 8 + headerData.count + payloadBytes)
        container.append(contentsOf: magicBytes)
        var headerLenLE = UInt32(headerData.count).littleEndian
        withUnsafeBytes(of: &headerLenLE) { container.append(contentsOf: $0) }
        container.append(headerData)
        for layout in snapshot.layouts {
            guard !isCancelled() else { return }
            if !layout.lineData.isEmpty { container.append(layout.lineData) }
            if !layout.triData.isEmpty { container.append(layout.triData) }
        }

        guard !isCancelled() else { return }
        try? container.write(to: entryURL, options: .atomic)
        if !isCancelled() { pruneIfNeeded(in: dir) }
    }

    static func cacheFileURL(for fileURL: URL, cacheDirectory customRoot: URL? = nil) -> URL? {
        guard let dir = cacheDirectory(customRoot: customRoot),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attrs[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let keyString = "\(formatVersion)|\(fileURL.standardizedFileURL.path)|\(size)|\(String(format: "%.6f", modified))"
        let digest = SHA256.hash(data: Data(keyString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(hex).skcad")
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        var val: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &val) { dest in
            data.copyBytes(to: dest, from: offset..<(offset + 4))
        }
        return UInt32(littleEndian: val)
    }

    private static func pruneIfNeeded(in dir: URL) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        struct Entry {
            let url: URL
            let size: Int64
            let modified: Date
        }
        var entries: [Entry] = urls.compactMap { url in
            guard url.pathExtension == "skcad",
                  let values = try? url.resourceValues(forKeys: Set(keys))
            else {
                return nil
            }
            return Entry(
                url: url,
                size: Int64(values.fileSize ?? 0),
                modified: values.contentModificationDate ?? .distantPast
            )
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
