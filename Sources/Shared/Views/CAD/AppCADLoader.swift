import CAcadRustBridge
import Foundation

// Both the worker and its cancellation handler retain this object. Rust shares only atomic state.
final class CADLoadCancellation: @unchecked Sendable {
    private let token = sk_cad_cancellation_create()

    func withToken<T>(_ body: (OpaquePointer?) -> T) -> T {
        withExtendedLifetime(self) { body(token) }
    }

    var isCancelled: Bool { withToken { sk_cad_cancellation_requested($0) } }

    func cancel() { withToken { sk_cad_cancellation_request($0) } }

    func check() throws {
        if isCancelled { throw CancellationError() }
    }

    deinit { sk_cad_cancellation_free(token) }
}

enum AppCADLoader {
    static func load(
        url: URL,
        xrefAliases: [String: URL] = [:]
    ) async -> CADDocumentLoadOutcome {
        guard !Task.isCancelled else { return .cancelled }
        let cancellation = CADLoadCancellation()
        return await withTaskCancellationHandler {
            let outcome = await Task.detached(priority: .userInitiated) {
                loadSynchronously(
                    url: url,
                    xrefAliases: xrefAliases,
                    cancellation: cancellation
                )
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
        xrefAliases: [String: URL],
        cancellation: CADLoadCancellation
    ) -> CADDocumentLoadOutcome {
        guard !cancellation.isCancelled else { return .cancelled }
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let xrefFingerprint = AppCADCache.xrefFingerprint(for: xrefAliases)
        // Keep the identity observed before parsing. A replacement during parsing
        // must never receive the previous drawing's geometry under its new key.
        let cacheEntryURL = AppCADCache.cacheFileURL(for: url, xrefFingerprint: xrefFingerprint)
        if let cacheEntryURL, let cached = AppCADCache.read(at: cacheEntryURL, isCancelled: { cancellation.isCancelled }) {
            return .loaded(cached)
        }
        guard !cancellation.isCancelled else { return .cancelled }

        let aliasesPayload = buildXrefAliasesPayload(xrefAliases)
        let resultPtr: OpaquePointer? = url.path.withCString { pathPtr in
            if let aliasesPayload {
                return aliasesPayload.withCString { aliasPtr in
                    cancellation.withToken { sk_cad_open_file_with_xrefs(pathPtr, nil, aliasPtr, $0) }
                }
            }
            return cancellation.withToken { sk_cad_open_file_with_xrefs(pathPtr, nil, nil, $0) }
        }
        guard let resultPtr else {
            return .failed(AppLocalization.string("cad_preview_load_failed"))
        }
        return decodeOpenResult(resultPtr, cacheEntryURL: cacheEntryURL, cancellation: cancellation)
    }

    static func verifyCBridgeABICompatibility() -> Bool {
        MemoryLayout<SkCadLineInstance>.stride == CADLineLayout.stride
            && MemoryLayout<SkCadLineInstance>.stride == 40
            && MemoryLayout<SkCadTriangleVertex>.stride == 20
    }

    private static func decodeOpenResult(
        _ resultPtr: OpaquePointer, cacheEntryURL: URL?, cancellation: CADLoadCancellation
    ) -> CADDocumentLoadOutcome {
        var ownedResult: OpaquePointer? = resultPtr
        defer {
            if let ptr = ownedResult {
                sk_cad_result_free(ptr)
            }
        }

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
            let outcome: CADDocumentLoadOutcome
            do {
                outcome = try decodeLoadedSnapshot(
                    resultPtr, formatVersion: formatVersion, previewData: previewData, cancellation: cancellation
                )
            } catch is CancellationError {
                return .cancelled
            } catch {
                StorageIssueLog.recordEvent(
                    "cad.decode_snapshot_failed",
                    category: .fileStorage,
                    details: ["format": formatVersion],
                    error: error
                )
                return .failed(AppLocalization.string("cad_preview_unsupported_or_corrupt"))
            }
            guard !cancellation.isCancelled else { return .cancelled }
            // Release Rust result buffers immediately and persist the cache off the critical open path.
            sk_cad_result_free(resultPtr)
            ownedResult = nil
            if case .loaded(let snapshot) = outcome,
               !cancellation.isCancelled,
               let cacheEntryURL {
                Task.detached(priority: .utility) {
                    AppCADCache.write(snapshot, to: cacheEntryURL)
                }
            }
            return outcome
        case SK_CAD_STATUS_FILE_MISSING:
            return .failed(AppLocalization.string("图纸文件不存在，可能已被清理。"))
        case SK_CAD_STATUS_PASSWORD_REQUIRED, SK_CAD_STATUS_INVALID_PASSWORD:
            return .passwordRequired(previewData: previewData, formatInfo: formatVersion)
        default:
            return failedOpenOutcome(resultPtr, formatVersion: formatVersion, previewData: previewData)
        }
    }

    private static func failedOpenOutcome(
        _ resultPtr: OpaquePointer, formatVersion: String, previewData: Data?
    ) -> CADDocumentLoadOutcome {
        let rawReason = decodeUTF8(
            bytes: { sk_cad_result_error_utf8(resultPtr, $0) },
            fallback: ""
        )
        if !rawReason.isEmpty {
            StorageIssueLog.recordEvent(
                "cad.preview.open_failed",
                category: .fileStorage,
                details: ["format": formatVersion, "reason": rawReason]
            )
        }
        let localizedReason = AppLocalization.string("cad_preview_unsupported_or_corrupt")
        if let previewData {
            return .previewImageOnly(previewData, formatInfo: formatVersion, reason: localizedReason)
        }
        return .failed(localizedReason)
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
        let stringData: Data = if let stringPtr, stringLen > 0 {
            Data(bytes: stringPtr, count: stringLen)
        } else {
            Data()
        }

        let layers = try decodeLayers(res, stringData: stringData, cancellation: cancellation)
        let chunks = try decodeChunks(res, cancellation: cancellation)
        let layouts = try decodeLayouts(res, stringData: stringData, allChunks: chunks, cancellation: cancellation)
        let diagnostics = CADDocumentDiagnostics(
            missingXrefCount: Int(sk_cad_result_missing_xref_count(res)),
            resolvedXrefCount: Int(sk_cad_result_resolved_xref_count(res)),
            unsupportedEntityCount: Int(sk_cad_result_unsupported_entity_count(res)),
            compatibility: decodeUTF8(bytes: { sk_cad_result_compatibility_utf8(res, $0) }, fallback: ""),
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
}

extension AppCADLoader {
    private static func buildXrefAliasesPayload(_ aliases: [String: URL]) -> String? {
        guard !aliases.isEmpty else { return nil }
        let lines = aliases
            .sorted { $0.key < $1.key }
            .prefix(256)
            .compactMap { key, targetURL -> String? in
                let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let path = targetURL.path
                let ext = targetURL.pathExtension.lowercased()
                guard !trimmed.isEmpty,
                      !trimmed.contains("\n"),
                      !trimmed.contains("\r"),
                      !trimmed.contains("\t"),
                      !path.isEmpty,
                      !path.contains("\n"),
                      !path.contains("\r"),
                      !path.contains("\t"),
                      ext == "dwg" || ext == "dxf",
                      FileManager.default.fileExists(atPath: path)
                else { return nil }
                return "\(trimmed)\t\(path)"
            }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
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

    static func decodeUTF8(
        bytes reader: (UnsafeMutablePointer<Int>?) -> UnsafePointer<UInt8>?,
        fallback: String
    ) -> String {
        var len = 0
        guard let ptr = reader(&len), len > 0 else { return fallback }
        let data = Data(bytes: ptr, count: len)
        return String(data: data, encoding: .utf8) ?? fallback
    }

    static func sliceString(_ data: Data, offset: UInt32, length: UInt32) -> String {
        let start = Int(offset)
        let end = start + Int(length)
        guard start >= 0, end <= data.count, start < end else { return "" }
        return String(data: data[start..<end], encoding: .utf8) ?? ""
    }
}
