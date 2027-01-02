import CAcadRustBridge
import Foundation

extension AppCADLoader {
    static func decodeLayouts(
        _ res: OpaquePointer,
        stringData: Data,
        allChunks: [CADTileChunkMeta],
        cancellation: CADLoadCancellation
    ) throws -> [CADLayoutSnapshot] {
        var layoutCount = 0
        guard let layoutPtr = sk_cad_result_layouts(res, &layoutCount), layoutCount > 0 else { return [] }
        var totalLines = 0
        let linePtr = sk_cad_result_lines(res, &totalLines)
        var totalLineEntities = 0
        let lineEntityPtr = sk_cad_result_line_entity_indices(res, &totalLineEntities)
        var totalTris = 0
        let triPtr = sk_cad_result_triangles(res, &totalTris)
        var totalTexts = 0
        let textPtr = sk_cad_result_texts(res, &totalTexts)
        var totalEntities = 0
        let entityPtr = sk_cad_result_entities(res, &totalEntities)
        var totalBlockInserts = 0
        let blockInsertPtr = sk_cad_result_block_inserts(res, &totalBlockInserts)

        return try UnsafeBufferPointer(start: layoutPtr, count: layoutCount).enumerated().map { index, raw in
            try cancellation.check()
            let geometry = decodeGeometry(
                raw, linePtr: linePtr, totalLines: totalLines,
                lineEntityPtr: lineEntityPtr, totalLineEntities: totalLineEntities,
                triPtr: triPtr, totalTris: totalTris, allChunks: allChunks
            )
            let name = sliceString(stringData, offset: raw.name_utf8_offset, length: raw.name_utf8_len)
            let decodedTexts = try decodeTexts(
                base: textPtr,
                totalCount: totalTexts,
                offset: Int(raw.text_offset),
                count: Int(raw.text_count),
                stringData: stringData,
                cancellation: cancellation
            )
            let entities = try decodeEntities(
                base: entityPtr,
                totalCount: totalEntities,
                offset: Int(raw.entity_offset),
                count: Int(raw.entity_count),
                stringData: stringData,
                cancellation: cancellation
            )
            let blocks = try decodeBlockInserts(
                base: blockInsertPtr,
                totalCount: totalBlockInserts,
                offset: Int(raw.block_insert_offset),
                count: Int(raw.block_insert_count),
                stringData: stringData,
                cancellation: cancellation
            )
            return makeLayout(raw, index: index, name: name, geometry: geometry,
                              decodedTexts: decodedTexts, entities: entities, blockInserts: blocks)
        }
    }

    private struct LayoutGeometry {
        let lines: Data
        let lineEntities: Data
        let triangles: Data
        let lineAllocation: CADRawAlignedAllocation?
        let triangleAllocation: CADRawAlignedAllocation?
        let chunks: [CADTileChunkMeta]
    }

    private static func decodeGeometry(
        _ raw: SkCadLayoutSlice, linePtr: UnsafePointer<SkCadLineInstance>?, totalLines: Int,
        lineEntityPtr: UnsafePointer<UInt32>?, totalLineEntities: Int,
        triPtr: UnsafePointer<SkCadTriangleVertex>?, totalTris: Int, allChunks: [CADTileChunkMeta]
    ) -> LayoutGeometry {
        let (lineData, lineAlloc) = copyAlignedSliceData(
            base: linePtr,
            totalCount: totalLines,
            offset: Int(raw.line_offset),
            count: Int(raw.line_count)
        )
        let actualLineCount = lineData.count / MemoryLayout<SkCadLineInstance>.stride
        let lineEntityData = copySliceData(
            base: lineEntityPtr,
            totalCount: totalLineEntities,
            offset: Int(raw.line_offset),
            count: actualLineCount
        )
        let (triData, triAlloc) = copyAlignedSliceData(
            base: triPtr,
            totalCount: totalTris,
            offset: Int(raw.tri_offset),
            count: Int(raw.tri_count)
        )
        let actualTriCount = triData.count / MemoryLayout<SkCadTriangleVertex>.stride
        let chunkStart = Int(raw.chunk_offset)
        let chunkEnd = min(chunkStart + Int(raw.chunk_count), allChunks.count)
        let layoutChunks: [CADTileChunkMeta] = chunkStart < chunkEnd
            ? allChunks[chunkStart..<chunkEnd].filter { chunk in
                let lineEnd = Int(chunk.lineOffset) + Int(chunk.lineCountLOD0)
                let triEnd = Int(chunk.triOffset) + Int(chunk.triCount)
                return lineEnd <= actualLineCount
                    && chunk.lineCountLOD1 <= chunk.lineCountLOD0
                    && chunk.lineCountLOD2 <= chunk.lineCountLOD1
                    && triEnd <= actualTriCount
            }
            : []
        return LayoutGeometry(lines: lineData, lineEntities: lineEntityData, triangles: triData,
                              lineAllocation: lineAlloc, triangleAllocation: triAlloc, chunks: layoutChunks)
    }

    private static func makeLayout(
        _ raw: SkCadLayoutSlice, index: Int, name: String, geometry: LayoutGeometry,
        decodedTexts: [CADTextItem], entities: [CADEntityMeta], blockInserts: [CADBlockInsertItem]
    ) -> CADLayoutSnapshot {
        let fallbackBounds = CGRect(
            x: Double(raw.min_x),
            y: Double(raw.min_y),
            width: max(Double(raw.max_x - raw.min_x), 1.0),
            height: max(Double(raw.max_y - raw.min_y), 1.0)
        )
        let precomputedGrid = decodedTexts.count >= 64
            ? CADTextSpatialGrid(texts: decodedTexts, fallbackBounds: fallbackBounds)
            : nil
        let hasWipeouts = CADLayoutSnapshot.detectWipeoutTriangles(in: geometry.triangles)
        return CADLayoutSnapshot(
            id: index,
            name: name.isEmpty ? "Model" : name,
            isModelSpace: raw.is_model_space != 0,
            originX: raw.origin_x,
            originY: raw.origin_y,
            minX: raw.min_x,
            minY: raw.min_y,
            maxX: raw.max_x,
            maxY: raw.max_y,
            chunks: geometry.chunks,
            lineData: geometry.lines,
            lineCount: geometry.lines.count / MemoryLayout<SkCadLineInstance>.stride,
            lineEntityData: geometry.lineEntities,
            triData: geometry.triangles,
            triCount: geometry.triangles.count / MemoryLayout<SkCadTriangleVertex>.stride,
            texts: decodedTexts,
            entities: entities,
            blockInserts: blockInserts,
            lineAllocation: geometry.lineAllocation,
            triAllocation: geometry.triangleAllocation,
            hasWipeoutTriangles: hasWipeouts,
            precomputedTextSpatialGrid: precomputedGrid
        )
    }

    private static func decodeEntities(
        base: UnsafePointer<SkCadEntityMeta>?,
        totalCount: Int,
        offset: Int,
        count: Int,
        stringData: Data,
        cancellation: CADLoadCancellation
    ) throws -> [CADEntityMeta] {
        guard let base, count > 0, offset >= 0, offset + count <= totalCount else { return [] }
        let slice = UnsafeBufferPointer(start: base.advanced(by: offset), count: count)
        return try slice.enumerated().map { idx, raw in
            if idx.isMultiple(of: 512) { try cancellation.check() }
            let blockName = sliceString(
                stringData,
                offset: raw.block_name_utf8_offset,
                length: raw.block_name_utf8_len
            )
            return CADEntityMeta(
                id: idx,
                kind: CADEntityKind(rawValue: raw.kind) ?? .unknown,
                layerIndex: raw.layer_index,
                isClosed: raw.is_closed != 0,
                totalLengthWorld: raw.total_length,
                areaWorld: raw.area,
                radiusWorld: raw.radius,
                minX: raw.min_x,
                minY: raw.min_y,
                maxX: raw.max_x,
                maxY: raw.max_y,
                blockName: blockName
            )
        }
    }

    private static func decodeBlockInserts(
        base: UnsafePointer<SkCadBlockInsertEntry>?,
        totalCount: Int,
        offset: Int,
        count: Int,
        stringData: Data,
        cancellation: CADLoadCancellation
    ) throws -> [CADBlockInsertItem] {
        guard let base, count > 0, offset >= 0, offset + count <= totalCount else { return [] }
        let slice = UnsafeBufferPointer(start: base.advanced(by: offset), count: count)
        return try slice.enumerated().map { idx, raw in
            if idx.isMultiple(of: 512) { try cancellation.check() }
            let name = sliceString(stringData, offset: raw.name_utf8_offset, length: raw.name_utf8_len)
            return CADBlockInsertItem(
                id: idx,
                name: name,
                posX: raw.pos_x,
                posY: raw.pos_y,
                minX: raw.min_x,
                minY: raw.min_y,
                maxX: raw.max_x,
                maxY: raw.max_y,
                layerIndex: raw.layer_index
            )
        }
    }

    private static func decodeTexts(
        base: UnsafePointer<SkCadTextEntry>?,
        totalCount: Int,
        offset: Int,
        count: Int,
        stringData: Data,
        cancellation: CADLoadCancellation
    ) throws -> [CADTextItem] {
        guard let base, count > 0, offset >= 0, offset + count <= totalCount else { return [] }
        let slice = UnsafeBufferPointer(start: base.advanced(by: offset), count: count)
        return try slice.enumerated().map { idx, raw in
            if idx.isMultiple(of: 256) { try cancellation.check() }
            let text = sliceString(stringData, offset: raw.text_utf8_offset, length: raw.text_utf8_len)
            return CADTextItem(
                id: idx,
                posX: raw.pos_x,
                posY: raw.pos_y,
                height: raw.height,
                rotationRad: raw.rotation_rad,
                widthFactor: raw.width_factor,
                text: text,
                colorDarkRGBA: raw.color_dark_rgba,
                colorLightRGBA: raw.color_light_rgba,
                layerIndex: raw.layer_index,
                hAlign: raw.h_align,
                vAlign: raw.v_align
            )
        }
    }

    private static func copySliceData<T>(
        base: UnsafePointer<T>?,
        totalCount: Int,
        offset: Int,
        count: Int
    ) -> Data {
        guard let base, count > 0, offset >= 0, offset + count <= totalCount else { return Data() }
        return Data(bytes: base.advanced(by: offset), count: count * MemoryLayout<T>.stride)
    }

    private static func copyAlignedSliceData<T>(
        base: UnsafePointer<T>?,
        totalCount: Int,
        offset: Int,
        count: Int
    ) -> (Data, CADRawAlignedAllocation?) {
        guard let base, count > 0, offset >= 0, offset + count <= totalCount else { return (Data(), nil) }
        return CADRawAlignedAllocation.copy(
            from: UnsafeRawPointer(base.advanced(by: offset)),
            byteCount: count * MemoryLayout<T>.stride
        )
    }
}
