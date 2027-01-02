import Foundation

extension CADCacheBinaryCodec {
    static func decodeLayout(
        _ meta: CADCacheLayoutMeta,
        from data: Data,
        cursor: inout Int,
        isCancelled: () -> Bool
    ) -> CADLayoutSnapshot? {
        guard let ranges = validatedRanges(meta, cursor: cursor, totalBytes: data.count),
              let chunks = decodeChunks(from: data, range: ranges.chunks, meta: meta),
              !isCancelled(),
              let texts = decodeTexts(from: data, entryRange: ranges.textEntries, stringRange: ranges.textStrings, count: meta.textCount, isCancelled: isCancelled)
        else { return nil }

        // Copy into page-aligned Metal-ready buffers so cache hits keep zero-copy GPU uploads
        // and release the mapped archive once decoding completes.
        let (lineData, lineAlloc) = meta.lineByteCount > 0
            ? CADRawAlignedAllocation.copy(from: data, range: ranges.lines)
            : (Data(), nil)
        let lineEntityData = meta.lineEntityByteCount > 0 ? Data(data[ranges.lineEntities]) : Data()
        let (triData, triAlloc) = meta.triByteCount > 0
            ? CADRawAlignedAllocation.copy(from: data, range: ranges.tris)
            : (Data(), nil)
        guard let (entities, blockInserts) = decodeSemantics(
            from: data, ranges: ranges, meta: meta, isCancelled: isCancelled
        ) else { return nil }
        cursor = ranges.semanticStrings.upperBound
        let textGrid = spatialGrid(for: texts, meta: meta)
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
            chunks: chunks,
            lineData: lineData,
            lineCount: meta.lineCount,
            lineEntityData: lineEntityData,
            triData: triData,
            triCount: meta.triCount,
            texts: texts,
            entities: entities,
            blockInserts: blockInserts,
            lineAllocation: lineAlloc,
            triAllocation: triAlloc,
            hasWipeoutTriangles: meta.hasWipeoutTriangles,
            precomputedTextSpatialGrid: textGrid
        )
    }

    private static func spatialGrid(for texts: [CADTextItem], meta: CADCacheLayoutMeta) -> CADTextSpatialGrid? {
        let fallbackBounds = CGRect(
            x: Double(meta.minX),
            y: Double(meta.minY),
            width: max(Double(meta.maxX - meta.minX), 1.0),
            height: max(Double(meta.maxY - meta.minY), 1.0)
        )
        return texts.count >= 64
            ? CADTextSpatialGrid(texts: texts, fallbackBounds: fallbackBounds)
            : nil
    }

    private static func decodeSemantics(
        from data: Data, ranges: LayoutRanges, meta: CADCacheLayoutMeta, isCancelled: () -> Bool
    ) -> (entities: [CADEntityMeta], blocks: [CADBlockInsertItem])? {
        guard let entities = decodeEntities(
                  from: data,
                  entryRange: ranges.entities,
                  stringRange: ranges.semanticStrings,
                  count: meta.entityCount,
                  isCancelled: isCancelled
              ),
              !isCancelled(),
              let blockInserts = decodeBlockInserts(
                  from: data,
                  entryRange: ranges.blockInserts,
                  stringRange: ranges.semanticStrings,
                  count: meta.blockInsertCount,
                  isCancelled: isCancelled
              )
        else { return nil }
        return (entities, blockInserts)
    }

    private struct LayoutRanges {
        let chunks: Range<Int>
        let lines: Range<Int>
        let lineEntities: Range<Int>
        let tris: Range<Int>
        let textEntries: Range<Int>
        let textStrings: Range<Int>
        let entities: Range<Int>
        let blockInserts: Range<Int>
        let semanticStrings: Range<Int>
    }

    private static func validatedRanges(_ meta: CADCacheLayoutMeta, cursor: Int, totalBytes: Int) -> LayoutRanges? {
        guard meta.chunkCount >= 0, meta.lineCount >= 0, meta.triCount >= 0,
              meta.textCount >= 0, meta.textStringByteCount >= 0,
              meta.lineEntityByteCount >= 0,
              meta.entityCount >= 0, meta.blockInsertCount >= 0, meta.semanticStringByteCount >= 0,
              let chunkBytes = checkedMul(meta.chunkCount, chunkStride),
              let expectedLineBytes = checkedMul(meta.lineCount, lineStride),
              meta.lineByteCount == expectedLineBytes,
              meta.lineEntityByteCount == 0 || meta.lineEntityByteCount == meta.lineCount * 4,
              let expectedTriBytes = checkedMul(meta.triCount, triStride),
              meta.triByteCount == expectedTriBytes,
              let textEntryBytes = checkedMul(meta.textCount, textStride),
              let entityBytes = checkedMul(meta.entityCount, entityStride),
              let blockInsertBytes = checkedMul(meta.blockInsertCount, blockInsertStride),
              let chunkEnd = checkedAdd(cursor, chunkBytes),
              let lineEnd = checkedAdd(chunkEnd, meta.lineByteCount),
              let lineEntityEnd = checkedAdd(lineEnd, meta.lineEntityByteCount),
              let triEnd = checkedAdd(lineEntityEnd, meta.triByteCount),
              let textEnd = checkedAdd(triEnd, textEntryBytes),
              let stringEnd = checkedAdd(textEnd, meta.textStringByteCount),
              let entityEnd = checkedAdd(stringEnd, entityBytes),
              let blockEnd = checkedAdd(entityEnd, blockInsertBytes),
              let semanticStringEnd = checkedAdd(blockEnd, meta.semanticStringByteCount),
              semanticStringEnd <= totalBytes
        else { return nil }
        return LayoutRanges(
            chunks: cursor..<chunkEnd,
            lines: chunkEnd..<lineEnd,
            lineEntities: lineEnd..<lineEntityEnd,
            tris: lineEntityEnd..<triEnd,
            textEntries: triEnd..<textEnd,
            textStrings: textEnd..<stringEnd,
            entities: stringEnd..<entityEnd,
            blockInserts: entityEnd..<blockEnd,
            semanticStrings: blockEnd..<semanticStringEnd
        )
    }
}

extension CADCacheBinaryCodec {
    private static func decodeEntities(
        from data: Data,
        entryRange: Range<Int>,
        stringRange: Range<Int>,
        count: Int,
        isCancelled: () -> Bool
    ) -> [CADEntityMeta]? {
        guard count > 0 else { return [] }
        let stringBase = stringRange.lowerBound
        let stringLen = stringRange.count
        var entities: [CADEntityMeta] = []
        entities.reserveCapacity(count)
        let valid = data[entryRange].withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress, raw.count == count * entityStride else { return false }
            for idx in 0..<count {
                if idx.isMultiple(of: 1024), isCancelled() { return false }
                let p = base.advanced(by: idx * entityStride)
                let off = Int(readU32(p, 40)), len = Int(readU32(p, 44))
                guard let end = checkedAdd(off, len), end <= stringLen else { return false }
                let name = len > 0 ? (String(data: data[(stringBase + off)..<(stringBase + end)], encoding: .utf8) ?? "") : ""
                let kindRaw = p.loadUnaligned(fromByteOffset: 50, as: UInt8.self)
                entities.append(CADEntityMeta(
                    id: idx,
                    kind: CADEntityKind(rawValue: kindRaw) ?? .unknown,
                    layerIndex: UInt16(littleEndian: p.loadUnaligned(fromByteOffset: 48, as: UInt16.self)),
                    isClosed: p.loadUnaligned(fromByteOffset: 51, as: UInt8.self) != 0,
                    totalLengthWorld: readF64(p, 0),
                    areaWorld: readF64(p, 8),
                    radiusWorld: readF64(p, 16),
                    minX: readF32(p, 24),
                    minY: readF32(p, 28),
                    maxX: readF32(p, 32),
                    maxY: readF32(p, 36),
                    blockName: name
                ))
            }
            return true
        }
        return valid ? entities : nil
    }

    private static func decodeBlockInserts(
        from data: Data,
        entryRange: Range<Int>,
        stringRange: Range<Int>,
        count: Int,
        isCancelled: () -> Bool
    ) -> [CADBlockInsertItem]? {
        guard count > 0 else { return [] }
        let stringBase = stringRange.lowerBound
        let stringLen = stringRange.count
        var inserts: [CADBlockInsertItem] = []
        inserts.reserveCapacity(count)
        let valid = data[entryRange].withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress, raw.count == count * blockInsertStride else { return false }
            for idx in 0..<count {
                if idx.isMultiple(of: 1024), isCancelled() { return false }
                let p = base.advanced(by: idx * blockInsertStride)
                let off = Int(readU32(p, 24)), len = Int(readU32(p, 28))
                guard let end = checkedAdd(off, len), end <= stringLen else { return false }
                let name = len > 0 ? (String(data: data[(stringBase + off)..<(stringBase + end)], encoding: .utf8) ?? "") : ""
                inserts.append(CADBlockInsertItem(
                    id: idx,
                    name: name,
                    posX: readF32(p, 0),
                    posY: readF32(p, 4),
                    minX: readF32(p, 8),
                    minY: readF32(p, 12),
                    maxX: readF32(p, 16),
                    maxY: readF32(p, 20),
                    layerIndex: UInt16(littleEndian: p.loadUnaligned(fromByteOffset: 32, as: UInt16.self))
                ))
            }
            return true
        }
        return valid ? inserts : nil
    }

    private static func readF64(_ ptr: UnsafeRawPointer, _ offset: Int) -> Double {
        Double(bitPattern: UInt64(littleEndian: ptr.loadUnaligned(fromByteOffset: offset, as: UInt64.self)))
    }

    private static func decodeChunks(from data: Data, range: Range<Int>, meta: CADCacheLayoutMeta) -> [CADTileChunkMeta]? {
        guard meta.chunkCount > 0 else { return [] }
        var chunks: [CADTileChunkMeta] = []
        chunks.reserveCapacity(meta.chunkCount)
        let valid = data[range].withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress, raw.count == meta.chunkCount * chunkStride else { return false }
            for idx in 0..<meta.chunkCount {
                let p = base.advanced(by: idx * chunkStride)
                let lineOffset = readU32(p, 16), lod0 = readU32(p, 20), lod1 = readU32(p, 24), lod2 = readU32(p, 28)
                let triOffset = readU32(p, 32), triCount = readU32(p, 36)
                let (lEnd, lOver) = lineOffset.addingReportingOverflow(lod0)
                let (tEnd, tOver) = triOffset.addingReportingOverflow(triCount)
                guard !lOver, !tOver, lod1 <= lod0, lod2 <= lod0,
                      Int(lEnd) <= meta.lineCount, Int(tEnd) <= meta.triCount
                else { return false }
                chunks.append(CADTileChunkMeta(
                    minX: readF32(p, 0), minY: readF32(p, 4), maxX: readF32(p, 8), maxY: readF32(p, 12),
                    lineOffset: lineOffset, lineCountLOD0: lod0, lineCountLOD1: lod1, lineCountLOD2: lod2,
                    triOffset: triOffset, triCount: triCount
                ))
            }
            return true
        }
        return valid ? chunks : nil
    }

    private static func decodeTexts(
        from data: Data,
        entryRange: Range<Int>,
        stringRange: Range<Int>,
        count: Int,
        isCancelled: () -> Bool
    ) -> [CADTextItem]? {
        guard count > 0 else { return [] }
        let stringBase = stringRange.lowerBound
        let stringLen = stringRange.count
        var texts: [CADTextItem] = []
        texts.reserveCapacity(count)
        let valid = data[entryRange].withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress, raw.count == count * textStride else { return false }
            for idx in 0..<count {
                if idx.isMultiple(of: 512), isCancelled() { return false }
                let p = base.advanced(by: idx * textStride)
                let off = Int(readU32(p, 20)), len = Int(readU32(p, 24))
                guard let end = checkedAdd(off, len), end <= stringLen else { return false }
                let text = len > 0 ? (String(data: data[(stringBase + off)..<(stringBase + end)], encoding: .utf8) ?? "") : ""
                texts.append(CADTextItem(
                    id: idx, posX: readF32(p, 0), posY: readF32(p, 4), height: readF32(p, 8),
                    rotationRad: readF32(p, 12), widthFactor: readF32(p, 16), text: text,
                    colorDarkRGBA: readU32(p, 28), colorLightRGBA: readU32(p, 32),
                    layerIndex: UInt16(littleEndian: p.loadUnaligned(fromByteOffset: 36, as: UInt16.self)),
                    hAlign: p.loadUnaligned(fromByteOffset: 38, as: UInt8.self),
                    vAlign: p.loadUnaligned(fromByteOffset: 39, as: UInt8.self)
                ))
            }
            return true
        }
        return valid ? texts : nil
    }

    static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        var val: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &val) { dest in data.copyBytes(to: dest, from: offset..<(offset + 4)) }
        return UInt32(littleEndian: val)
    }

    private static func readU32(_ ptr: UnsafeRawPointer, _ offset: Int) -> UInt32 {
        UInt32(littleEndian: ptr.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }

    private static func readF32(_ ptr: UnsafeRawPointer, _ offset: Int) -> Float {
        Float(bitPattern: readU32(ptr, offset))
    }

    private static func checkedAdd(_ lhs: Int, _ rhs: Int) -> Int? {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? nil : value
    }

    private static func checkedMul(_ lhs: Int, _ rhs: Int) -> Int? {
        let (value, overflow) = lhs.multipliedReportingOverflow(by: rhs)
        return overflow ? nil : value
    }
}
