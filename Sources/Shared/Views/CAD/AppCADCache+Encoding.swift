import Foundation

struct CADCacheLayoutMeta: Codable {
    let id: Int
    let name: String
    let isModelSpace: Bool
    let originX: Double
    let originY: Double
    let minX: Float
    let minY: Float
    let maxX: Float
    let maxY: Float
    let chunkCount: Int
    let lineCount: Int
    let lineByteCount: Int
    let lineEntityByteCount: Int
    let triCount: Int
    let triByteCount: Int
    let textCount: Int
    let textStringByteCount: Int
    let entityCount: Int
    let blockInsertCount: Int
    let semanticStringByteCount: Int
    let hasWipeoutTriangles: Bool
}

struct CADCacheEncodedLayout {
    let meta: CADCacheLayoutMeta
    let chunkBytes: Data
    let textEntryBytes: Data
    let textStringBytes: Data
    let entityBytes: Data
    let blockInsertBytes: Data
    let semanticStringBytes: Data

    func write(_ layout: CADLayoutSnapshot, to handle: FileHandle) throws {
        if !chunkBytes.isEmpty { try handle.write(contentsOf: chunkBytes) }
        if !layout.lineData.isEmpty { try handle.write(contentsOf: layout.lineData) }
        if !layout.lineEntityData.isEmpty { try handle.write(contentsOf: layout.lineEntityData) }
        if !layout.triData.isEmpty { try handle.write(contentsOf: layout.triData) }
        if !textEntryBytes.isEmpty { try handle.write(contentsOf: textEntryBytes) }
        if !textStringBytes.isEmpty { try handle.write(contentsOf: textStringBytes) }
        if !entityBytes.isEmpty { try handle.write(contentsOf: entityBytes) }
        if !blockInsertBytes.isEmpty { try handle.write(contentsOf: blockInsertBytes) }
        if !semanticStringBytes.isEmpty { try handle.write(contentsOf: semanticStringBytes) }
    }
}

enum CADCacheBinaryCodec {
    static let chunkStride = 40
    static let lineStride = CADLineLayout.stride
    static let triStride = 20
    static let textStride = 40
    static let entityStride = 56
    static let blockInsertStride = 36

    private static func encodeChunks(_ layout: CADLayoutSnapshot) -> Data {
        var chunkBytes = Data(capacity: layout.chunks.count * chunkStride)
        for chunk in layout.chunks {
            appendLE(chunk.minX.bitPattern, to: &chunkBytes)
            appendLE(chunk.minY.bitPattern, to: &chunkBytes)
            appendLE(chunk.maxX.bitPattern, to: &chunkBytes)
            appendLE(chunk.maxY.bitPattern, to: &chunkBytes)
            appendLE(chunk.lineOffset, to: &chunkBytes)
            appendLE(chunk.lineCountLOD0, to: &chunkBytes)
            appendLE(chunk.lineCountLOD1, to: &chunkBytes)
            appendLE(chunk.lineCountLOD2, to: &chunkBytes)
            appendLE(chunk.triOffset, to: &chunkBytes)
            appendLE(chunk.triCount, to: &chunkBytes)
        }
        return chunkBytes
    }

    static func encodeLayout(_ layout: CADLayoutSnapshot) -> CADCacheEncodedLayout {
        let chunkBytes = encodeChunks(layout)
        var textEntryBytes = Data(capacity: layout.texts.count * textStride)
        var textStringBytes = Data()
        textStringBytes.reserveCapacity(layout.texts.count * 16)
        for item in layout.texts {
            appendText(item, entries: &textEntryBytes, strings: &textStringBytes)
        }
        var entityBytes = Data(capacity: layout.entities.count * entityStride)
        var blockInsertBytes = Data(capacity: layout.blockInserts.count * blockInsertStride)
        var semanticStringBytes = Data()
        semanticStringBytes.reserveCapacity((layout.entities.count + layout.blockInserts.count) * 8)
        for entity in layout.entities {
            appendEntity(entity, entries: &entityBytes, strings: &semanticStringBytes)
        }
        for insert in layout.blockInserts {
            appendBlockInsert(insert, entries: &blockInsertBytes, strings: &semanticStringBytes)
        }
        let meta = CADCacheLayoutMeta(
            id: layout.id,
            name: layout.name,
            isModelSpace: layout.isModelSpace,
            originX: layout.originX,
            originY: layout.originY,
            minX: layout.minX,
            minY: layout.minY,
            maxX: layout.maxX,
            maxY: layout.maxY,
            chunkCount: layout.chunks.count,
            lineCount: layout.lineCount,
            lineByteCount: layout.lineData.count,
            lineEntityByteCount: layout.lineEntityData.count,
            triCount: layout.triCount,
            triByteCount: layout.triData.count,
            textCount: layout.texts.count,
            textStringByteCount: textStringBytes.count,
            entityCount: layout.entities.count,
            blockInsertCount: layout.blockInserts.count,
            semanticStringByteCount: semanticStringBytes.count,
            hasWipeoutTriangles: layout.hasWipeoutTriangles
        )
        return CADCacheEncodedLayout(
            meta: meta,
            chunkBytes: chunkBytes,
            textEntryBytes: textEntryBytes,
            textStringBytes: textStringBytes,
            entityBytes: entityBytes,
            blockInsertBytes: blockInsertBytes,
            semanticStringBytes: semanticStringBytes
        )
    }

    private static func appendString(_ value: String, to strings: inout Data) -> (UInt32, UInt32) {
        let utf8 = value.utf8
        guard !utf8.isEmpty,
              strings.count <= Int(UInt32.max),
              utf8.count <= Int(UInt32.max) - strings.count
        else { return (0, 0) }
        let start = UInt32(strings.count)
        let len = UInt32(utf8.count)
        strings.append(contentsOf: utf8)
        return (start, len)
    }

    private static func appendEntity(_ item: CADEntityMeta, entries: inout Data, strings: inout Data) {
        let (start, len) = appendString(item.blockName, to: &strings)
        appendLE(item.totalLengthWorld.bitPattern, to: &entries)
        appendLE(item.areaWorld.bitPattern, to: &entries)
        appendLE(item.radiusWorld.bitPattern, to: &entries)
        appendLE(item.minX.bitPattern, to: &entries)
        appendLE(item.minY.bitPattern, to: &entries)
        appendLE(item.maxX.bitPattern, to: &entries)
        appendLE(item.maxY.bitPattern, to: &entries)
        appendLE(start, to: &entries)
        appendLE(len, to: &entries)
        appendLE(item.layerIndex, to: &entries)
        entries.append(item.kind.rawValue)
        entries.append(item.isClosed ? 1 : 0)
        appendLE(UInt32(0), to: &entries)
    }

    private static func appendBlockInsert(_ item: CADBlockInsertItem, entries: inout Data, strings: inout Data) {
        let (start, len) = appendString(item.name, to: &strings)
        appendLE(item.posX.bitPattern, to: &entries)
        appendLE(item.posY.bitPattern, to: &entries)
        appendLE(item.minX.bitPattern, to: &entries)
        appendLE(item.minY.bitPattern, to: &entries)
        appendLE(item.maxX.bitPattern, to: &entries)
        appendLE(item.maxY.bitPattern, to: &entries)
        appendLE(start, to: &entries)
        appendLE(len, to: &entries)
        appendLE(item.layerIndex, to: &entries)
        appendLE(UInt16(0), to: &entries)
    }

    private static func appendText(_ item: CADTextItem, entries: inout Data, strings: inout Data) {
        let utf8 = item.text.utf8
        let fits = strings.count <= Int(UInt32.max) && utf8.count <= Int(UInt32.max) - strings.count
        let start: UInt32 = fits ? UInt32(strings.count) : 0
        let len: UInt32 = fits ? UInt32(utf8.count) : 0
        if fits { strings.append(contentsOf: utf8) }
        appendLE(item.posX.bitPattern, to: &entries)
        appendLE(item.posY.bitPattern, to: &entries)
        appendLE(item.height.bitPattern, to: &entries)
        appendLE(item.rotationRad.bitPattern, to: &entries)
        appendLE(item.widthFactor.bitPattern, to: &entries)
        appendLE(start, to: &entries)
        appendLE(len, to: &entries)
        appendLE(item.colorDarkRGBA, to: &entries)
        appendLE(item.colorLightRGBA, to: &entries)
        appendLE(item.layerIndex, to: &entries)
        entries.append(item.hAlign)
        entries.append(item.vAlign)
    }
}

extension CADCacheBinaryCodec {
    static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
