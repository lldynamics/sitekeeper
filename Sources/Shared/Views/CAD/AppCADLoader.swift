import CAcadRustBridge
import Foundation

// Both the worker and its cancellation handler retain this object. Rust shares only atomic state.
private final class CADLoadCancellation: @unchecked Sendable {
    let token = sk_cad_cancellation_create()

    var isCancelled: Bool { sk_cad_cancellation_requested(token) }

    func cancel() { sk_cad_cancellation_request(token) }

    func check() throws {
        if isCancelled { throw CancellationError() }
    }

    deinit { sk_cad_cancellation_free(token) }
}

enum AppCADLoader {
    static func load(url: URL, password: String? = nil) async -> CADDocumentLoadOutcome {
        guard !Task.isCancelled else { return .cancelled }
        let cancellation = CADLoadCancellation()
        return await withTaskCancellationHandler {
            let outcome = await Task.detached(priority: .userInitiated) {
                loadSynchronously(url: url, password: password, cancellation: cancellation)
            }.value
            return Task.isCancelled ? .cancelled : outcome
        } onCancel: {
            cancellation.cancel()
        }
    }

    static func writeSampleDWG(to url: URL) -> Bool {
        url.path.withCString { sk_cad_write_sample_dwg($0) }
    }

    static func writeSampleDXF(to url: URL) -> Bool {
        url.path.withCString { sk_cad_write_sample_dxf($0) }
    }

    private static func loadSynchronously(
        url: URL,
        password: String?,
        cancellation: CADLoadCancellation
    ) -> CADDocumentLoadOutcome {
        guard !cancellation.isCancelled else { return .cancelled }
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        if password == nil, let cached = AppCADCache.read(for: url, isCancelled: { cancellation.isCancelled }) {
            return .loaded(cached)
        }
        guard !cancellation.isCancelled else { return .cancelled }

        let resultPtr: OpaquePointer? = url.path.withCString { pathPtr in
            if let password, !password.isEmpty {
                return password.withCString { pwdPtr in
                    sk_cad_open_file_cancellable(pathPtr, pwdPtr, cancellation.token)
                }
            }
            return sk_cad_open_file_cancellable(pathPtr, nil, cancellation.token)
        }
        guard let resultPtr else {
            return .failed(AppLocalization.string("cad_preview_load_failed"))
        }
        defer { sk_cad_result_free(resultPtr) }

        let status = sk_cad_result_status(resultPtr)
        guard status != SK_CAD_STATUS_CANCELLED, !cancellation.isCancelled else { return .cancelled }
        let formatVersion = decodeUTF8(
            bytes: { sk_cad_result_format_version_utf8(resultPtr, $0) },
            fallback: "CAD"
        )
        let canShowPreview = status != SK_CAD_STATUS_PASSWORD_REQUIRED && status != SK_CAD_STATUS_INVALID_PASSWORD
        let previewData = canShowPreview ? extractPreviewData(resultPtr) : nil

        switch status {
        case SK_CAD_STATUS_OK:
            guard let outcome = try? decodeLoadedSnapshot(
                resultPtr, formatVersion: formatVersion, previewData: previewData, cancellation: cancellation
            ), !cancellation.isCancelled else { return .cancelled }
            if password == nil, case .loaded(let snapshot) = outcome {
                AppCADCache.write(snapshot, for: url, isCancelled: { cancellation.isCancelled })
            }
            return outcome
        case SK_CAD_STATUS_FILE_MISSING:
            return .failed(AppLocalization.string("图纸文件不存在，可能已被清理。"))
        case SK_CAD_STATUS_PASSWORD_REQUIRED:
            return .passwordRequired(previewData: previewData, formatInfo: formatVersion)
        case SK_CAD_STATUS_INVALID_PASSWORD:
            return .invalidPassword(previewData: previewData, formatInfo: formatVersion)
        default:
            let reason = decodeUTF8(
                bytes: { sk_cad_result_error_utf8(resultPtr, $0) },
                fallback: AppLocalization.string("cad_preview_unsupported_or_corrupt")
            )
            if let previewData {
                return .previewImageOnly(previewData, formatInfo: formatVersion, reason: reason)
            }
            return .failed(reason)
        }
    }

    private static func decodeLoadedSnapshot(
        _ res: OpaquePointer,
        formatVersion: String,
        previewData: Data?,
        cancellation: CADLoadCancellation
    ) throws -> CADDocumentLoadOutcome {
        try cancellation.check()
        var stringLen = 0
        let stringPtr = sk_cad_result_string_table(res, &stringLen)
        let stringData: Data = (stringPtr != nil && stringLen > 0)
            ? Data(bytes: stringPtr!, count: stringLen)
            : Data()

        let layers = try decodeLayers(res, stringData: stringData, cancellation: cancellation)
        let chunks = try decodeChunks(res, cancellation: cancellation)
        let layouts = try decodeLayouts(res, stringData: stringData, allChunks: chunks, cancellation: cancellation)
        let diagnostics = CADDocumentDiagnostics(
            missingXrefCount: Int(sk_cad_result_missing_xref_count(res)),
            unsupportedEntityCount: Int(sk_cad_result_unsupported_entity_count(res)),
            insunits: sk_cad_result_insunits(res)
        )

        guard !layouts.isEmpty else {
            if let previewData {
                return .previewImageOnly(
                    previewData,
                    formatInfo: formatVersion,
                    reason: AppLocalization.string("cad_preview_no_vector_geometry")
                )
            }
            return .failed(AppLocalization.string("cad_preview_no_vector_geometry"))
        }

        let snapshot = CADDocumentSnapshot(
            formatVersion: formatVersion,
            layers: layers,
            layouts: layouts,
            diagnostics: diagnostics
        )
        return .loaded(snapshot)
    }

    private static func decodeLayers(
        _ res: OpaquePointer,
        stringData: Data,
        cancellation: CADLoadCancellation
    ) throws -> [CADLayerInfo] {
        var count = 0
        guard let ptr = sk_cad_result_layers(res, &count), count > 0 else {
            return [CADLayerInfo(id: 0, name: "0", colorDarkRGBA: 0xFFF7F2ED, colorLightRGBA: 0xFF2C201A, defaultVisible: true)]
        }
        let buffer = UnsafeBufferPointer(start: ptr, count: count)
        return try buffer.enumerated().map { index, entry in
            if index.isMultiple(of: 256) { try cancellation.check() }
            let name = sliceString(stringData, offset: entry.name_utf8_offset, length: entry.name_utf8_len)
            return CADLayerInfo(
                id: entry.layer_index,
                name: name.isEmpty ? "0" : name,
                colorDarkRGBA: entry.color_dark_rgba,
                colorLightRGBA: entry.color_light_rgba,
                defaultVisible: entry.default_visible != 0
            )
        }
    }

    private static func decodeChunks(_ res: OpaquePointer, cancellation: CADLoadCancellation) throws -> [CADTileChunkMeta] {
        var count = 0
        guard let ptr = sk_cad_result_chunks(res, &count), count > 0 else { return [] }
        return try UnsafeBufferPointer(start: ptr, count: count).enumerated().map { index, c in
            if index.isMultiple(of: 256) { try cancellation.check() }
            return CADTileChunkMeta(
                minX: c.min_x,
                minY: c.min_y,
                maxX: c.max_x,
                maxY: c.max_y,
                lineOffset: c.line_offset,
                lineCountLOD0: c.line_count_lod0,
                lineCountLOD1: c.line_count_lod1,
                lineCountLOD2: c.line_count_lod2,
                triOffset: c.tri_offset,
                triCount: c.tri_count
            )
        }
    }

    private static func decodeLayouts(
        _ res: OpaquePointer,
        stringData: Data,
        allChunks: [CADTileChunkMeta],
        cancellation: CADLoadCancellation
    ) throws -> [CADLayoutSnapshot] {
        var layoutCount = 0
        guard let layoutPtr = sk_cad_result_layouts(res, &layoutCount), layoutCount > 0 else { return [] }
        var totalLines = 0
        let linePtr = sk_cad_result_lines(res, &totalLines)
        var totalTris = 0
        let triPtr = sk_cad_result_triangles(res, &totalTris)
        var totalTexts = 0
        let textPtr = sk_cad_result_texts(res, &totalTexts)

        return try UnsafeBufferPointer(start: layoutPtr, count: layoutCount).enumerated().map { index, raw in
            try cancellation.check()
            let chunkStart = Int(raw.chunk_offset)
            let chunkEnd = min(chunkStart + Int(raw.chunk_count), allChunks.count)
            let layoutChunks = chunkStart < chunkEnd ? Array(allChunks[chunkStart..<chunkEnd]) : []
            let name = sliceString(stringData, offset: raw.name_utf8_offset, length: raw.name_utf8_len)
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
                chunks: layoutChunks,
                lineData: copySliceData(
                    base: linePtr,
                    totalCount: totalLines,
                    offset: Int(raw.line_offset),
                    count: Int(raw.line_count)
                ),
                lineCount: Int(raw.line_count),
                triData: copySliceData(
                    base: triPtr,
                    totalCount: totalTris,
                    offset: Int(raw.tri_offset),
                    count: Int(raw.tri_count)
                ),
                triCount: Int(raw.tri_count),
                texts: try decodeTexts(
                    base: textPtr,
                    totalCount: totalTexts,
                    offset: Int(raw.text_offset),
                    count: Int(raw.text_count),
                    stringData: stringData,
                    cancellation: cancellation
                )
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

    private static func extractPreviewData(_ res: OpaquePointer) -> Data? {
        var len = 0
        var format: UInt8 = 0
        guard let ptr = sk_cad_result_preview_image_bytes(res, &len, &format),
              len > 0,
              format != UInt8(SK_CAD_PREVIEW_NONE.rawValue) else {
            return nil
        }
        return Data(bytes: ptr, count: len)
    }

    private static func decodeUTF8(
        bytes reader: (UnsafeMutablePointer<Int>?) -> UnsafePointer<UInt8>?,
        fallback: String
    ) -> String {
        var len = 0
        guard let ptr = reader(&len), len > 0 else { return fallback }
        let data = Data(bytes: ptr, count: len)
        return String(data: data, encoding: .utf8) ?? fallback
    }

    private static func sliceString(_ data: Data, offset: UInt32, length: UInt32) -> String {
        let start = Int(offset)
        let end = start + Int(length)
        guard start >= 0, end <= data.count, start < end else { return "" }
        return String(data: data[start..<end], encoding: .utf8) ?? ""
    }
}
