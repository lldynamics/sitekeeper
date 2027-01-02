import CAcadRustBridge
import Foundation

extension AppCADLoader {
    static func exportDXFWithMarkups(
        sourceURL: URL,
        outputURL: URL,
        markups: [CADMarkupItem],
        layouts: [CADLayoutSnapshot],
        defaultTextHeight: Double = 250.0,
        layerName: String = "SITEKEEPER_MARKUP"
    ) async -> CADMarkupExportOutcome {
        guard !Task.isCancelled else { return .cancelled }
        let cancellation = CADLoadCancellation()
        return await withTaskCancellationHandler {
            let outcome = await Task.detached(priority: .userInitiated) {
                exportDXFWithMarkupsSynchronously(
                    sourceURL: sourceURL,
                    outputURL: outputURL,
                    markups: markups,
                    layouts: layouts,
                    defaultTextHeight: defaultTextHeight,
                    layerName: layerName,
                    cancellation: cancellation
                )
            }.value
            return Task.isCancelled ? .cancelled : outcome
        } onCancel: {
            cancellation.cancel()
        }
    }

    static func exportDXFWithMarkups(
        sourceURL: URL,
        outputURL: URL,
        markups: [CADMarkupItem],
        layouts: [CADLayoutSnapshot],
        defaultTextHeight: Double = 250.0,
        layerName: String = "SITEKEEPER_MARKUP"
    ) -> Bool {
        let outcome = exportDXFWithMarkupsSynchronously(
            sourceURL: sourceURL,
            outputURL: outputURL,
            markups: markups,
            layouts: layouts,
            defaultTextHeight: defaultTextHeight,
            layerName: layerName,
            cancellation: CADLoadCancellation()
        )
        if case .exported = outcome { return true }
        return false
    }

    private static func exportDXFWithMarkupsSynchronously(
        sourceURL: URL,
        outputURL: URL,
        markups: [CADMarkupItem],
        layouts: [CADLayoutSnapshot],
        defaultTextHeight: Double,
        layerName: String,
        cancellation: CADLoadCancellation
    ) -> CADMarkupExportOutcome {
        guard !cancellation.isCancelled else { return .cancelled }
        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        let origins = Dictionary(
            layouts.map { ($0.name.uppercased(), SIMD2<Double>($0.originX, $0.originY)) },
            uniquingKeysWith: { first, _ in first }
        )
        let tsv = buildMarkupsTSV(markups, origins: origins, defaultTextHeight: defaultTextHeight)
        guard !tsv.isEmpty else { return .failed(AppLocalization.string("没有可导出的有效批注")) }
        let rejected = markups.filter { $0.hidden != true }.count - tsv.split(separator: "\n").count
        let resultPtr: OpaquePointer? = sourceURL.path.withCString { srcPtr in
            outputURL.path.withCString { outPtr in
                tsv.withCString { tsvPtr in
                    layerName.withCString { layerPtr in
                        cancellation.withToken { token in
                            sk_cad_export_dxf_with_markups_ex(srcPtr, outPtr, tsvPtr, layerPtr, token)
                        }
                    }
                }
            }
        }
        guard let resultPtr else {
            return .failed(AppLocalization.string("导出带批注 DXF 失败"))
        }
        defer { sk_cad_export_result_free(resultPtr) }

        return exportOutcome(resultPtr, rejected: rejected, cancellation: cancellation)
    }

    private static func exportOutcome(
        _ resultPtr: OpaquePointer, rejected: Int, cancellation: CADLoadCancellation
    ) -> CADMarkupExportOutcome {
        let status = sk_cad_export_result_status(resultPtr)
        guard status != SK_CAD_STATUS_CANCELLED, !cancellation.isCancelled else {
            return .cancelled
        }
        switch status {
        case SK_CAD_STATUS_OK:
            return .exported(
                writtenCount: Int(sk_cad_export_result_written_count(resultPtr)),
                skippedCount: rejected + Int(sk_cad_export_result_failed_count(resultPtr))
            )
        case SK_CAD_STATUS_FILE_MISSING:
            return .failed(AppLocalization.string("图纸文件不存在，可能已被清理。"))
        case SK_CAD_STATUS_PASSWORD_REQUIRED, SK_CAD_STATUS_INVALID_PASSWORD:
            return .failed(
                AppLocalization.string("当前内置引擎暂不支持本地解密密码保护的 DWG 图纸，请使用外部专业看图软件打开。")
            )
        default:
            let rawReason = decodeUTF8(
                bytes: { sk_cad_export_result_error_utf8(resultPtr, $0) },
                fallback: ""
            )
            if !rawReason.isEmpty {
                StorageIssueLog.recordEvent(
                    "cad.markup_export.failed",
                    category: .fileStorage,
                    details: ["reason": rawReason]
                )
            }
            return .failed(AppLocalization.string("导出带批注 DXF 失败"))
        }
    }

    private static func escapeTSV(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    private static func aciColor(for color: CADMarkupColor) -> Int {
        switch color {
        case .red: return 1
        case .orange: return 30
        case .yellow: return 2
        case .green: return 3
        case .blue: return 5
        }
    }

    private static func buildMarkupsTSV(
        _ markups: [CADMarkupItem],
        origins: [String: SIMD2<Double>],
        defaultTextHeight: Double
    ) -> String {
        let safeHeight = defaultTextHeight.isFinite && defaultTextHeight > 1e-4 ? defaultTextHeight : 250.0
        var rows: [String] = []
        rows.reserveCapacity(markups.count)
        for item in markups where item.hidden != true {
            let layoutKey = item.layoutName.isEmpty ? "Model" : item.layoutName
            let origin = item.origin?.simd ?? origins[layoutKey.uppercased()] ?? .zero
            let aci = aciColor(for: item.color)
            let wcsPoints = item.points.map { $0.simd + origin }
            guard let (kind, rawExportPoints, textField) = markupGeometry(item, wcsPoints: wcsPoints) else { continue }
            let exportPoints = rawExportPoints.count > 512
                ? downsampleMarkupPoints(rawExportPoints, maxCount: 512)
                : rawExportPoints
            let ptsString = exportPoints
                .map { String(format: "%.6f,%.6f", $0.x, $0.y) }
                .joined(separator: ";")
            rows.append("\(kind)\t\(escapeTSV(layoutKey))\t\(aci)\t\(String(format: "%.4f", safeHeight))\t\(textField)\t\(ptsString)")
        }
        return rows.joined(separator: "\n")
    }

    private static func downsampleMarkupPoints(_ points: [SIMD2<Double>], maxCount: Int) -> [SIMD2<Double>] {
        guard points.count > maxCount, maxCount >= 2 else { return points }
        var result: [SIMD2<Double>] = []
        result.reserveCapacity(maxCount)
        let lastIndex = points.count - 1
        for step in 0..<maxCount {
            let idx = (step * lastIndex) / (maxCount - 1)
            result.append(points[idx])
        }
        return result
    }

    private static func markupGeometry(
        _ item: CADMarkupItem, wcsPoints: [SIMD2<Double>]
    ) -> (String, [SIMD2<Double>], String)? {
        guard let first = wcsPoints.first else { return nil }
        let kind: String
        let exportPoints: [SIMD2<Double>]
        let textField: String
        switch item.tool {
        case .freehand:
            guard wcsPoints.count >= 2 else { return nil }
            kind = "POLYLINE"
            exportPoints = wcsPoints
            textField = ""
        case .arrow:
            guard wcsPoints.count >= 2 else { return nil }
            kind = "ARROW"
            exportPoints = [first, wcsPoints[wcsPoints.count - 1]]
            textField = ""
        case .rectangle, .cloud:
            guard wcsPoints.count >= 2 else { return nil }
            let last = wcsPoints[wcsPoints.count - 1]
            let minX = min(first.x, last.x)
            let minY = min(first.y, last.y)
            let maxX = max(first.x, last.x)
            let maxY = max(first.y, last.y)
            kind = "CLOSED_POLYLINE"
            exportPoints = [
                SIMD2(minX, minY),
                SIMD2(maxX, minY),
                SIMD2(maxX, maxY),
                SIMD2(minX, maxY)
            ]
            textField = ""
        case .text:
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            kind = "TEXT"
            exportPoints = [first]
            textField = escapeTSV(trimmed)
        }
        return (kind, exportPoints, textField)
    }
}
