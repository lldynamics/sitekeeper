import CoreGraphics
import Foundation
import simd

enum CADTextDiffKind: String, Equatable, Sendable {
    case added
    case removed
    case modified

    var localizedTitle: String {
        switch self {
        case .added: return AppLocalization.string("cad_compare_layer_added")
        case .removed: return AppLocalization.string("cad_compare_layer_removed")
        case .modified: return AppLocalization.string("cad_compare_text_modified")
        }
    }
}

struct CADTextDiffItem: Identifiable, Equatable, Sendable {
    let id: Int
    let kind: CADTextDiffKind
    let currentText: String
    let baselineText: String?
    let worldCenter: SIMD2<Double>
    let focusRect: CGRect

    var displaySummary: String {
        switch kind {
        case .added:
            return "+ \(currentText)"
        case .removed:
            return "- \(baselineText ?? currentText)"
        case .modified:
            return "\(baselineText ?? "") → \(currentText)"
        }
    }
}

struct CADDiffCluster: Identifiable, Equatable, Sendable {
    let id: Int
    let focusRect: CGRect
    let addedSegments: Int
    let removedSegments: Int
    let textChangeCount: Int

    var totalChanges: Int { addedSegments + removedSegments + textChangeCount }
}

struct CADGeometryDiffResult: Sendable {
    let snapshot: CADDocumentSnapshot
    let addedCount: Int
    let removedCount: Int
    let unchangedCount: Int
    let textDiffs: [CADTextDiffItem]
    let changeClusters: [CADDiffCluster]
    let wasTruncated: Bool
    let layoutName: String
}

enum CADGeometryDiffBuilder {
    static let lineStride = CADLineLayout.stride
    private static let maxSegmentsPerSide = 250_000
    struct DiffSegment {
        let p0: SIMD2<Double>
        let p1: SIMD2<Double>
        let layerIndex: UInt16
        let flags: UInt16
    }

    private struct QuantizedSegKey: Hashable {
        let x0: Int64
        let y0: Int64
        let x1: Int64
        let y1: Int64

        init(p0: SIMD2<Double>, p1: SIMD2<Double>, invTol: Double) {
            let a0 = CADGeometryDiffBuilder.quantize(p0.x * invTol)
            let b0 = CADGeometryDiffBuilder.quantize(p0.y * invTol)
            let a1 = CADGeometryDiffBuilder.quantize(p1.x * invTol)
            let b1 = CADGeometryDiffBuilder.quantize(p1.y * invTol)
            if a0 < a1 || (a0 == a1 && b0 <= b1) {
                x0 = a0
                y0 = b0
                x1 = a1
                y1 = b1
            } else {
                x0 = a1
                y0 = b1
                x1 = a0
                y1 = b0
            }
        }
    }

    private struct QuantizedTextPosKey: Hashable {
        let gx: Int64
        let gy: Int64

        init(point: SIMD2<Double>, invTol: Double) {
            gx = CADGeometryDiffBuilder.quantize(point.x * invTol)
            gy = CADGeometryDiffBuilder.quantize(point.y * invTol)
        }
    }

    private static func quantize(_ value: Double) -> Int64 {
        guard value.isFinite else { return 0 }
        return Int64(min(max(value, -1e15), 1e15).rounded())
    }

    private struct WorldText {
        let item: CADTextItem
        let worldPos: SIMD2<Double>
        let normalized: String
    }

    static func build(
        current: CADDocumentSnapshot,
        baseline: CADDocumentSnapshot,
        preferredLayoutName: String? = nil,
        baselineLayoutName: String? = nil,
        options: CADDiffOptions = .init()
    ) -> CADGeometryDiffResult? {
        guard let curLayout = selectLayout(from: current, preferredName: preferredLayoutName),
              let baseLayout = selectLayout(from: baseline, preferredName: baselineLayoutName ?? preferredLayoutName ?? curLayout.name)
        else { return nil }

        if baselineLayoutName == nil {
            guard curLayout.name.caseInsensitiveCompare(baseLayout.name) == .orderedSame else { return nil }
        }
        let span = max(min(curLayout.span, baseLayout.span * options.alignment.scale), 1e-3)
        let curMask = options.mask(current.layers)
        let baseMask = options.mask(baseline.layers)
        let invTol = 1.0 / (span * 1e-4)

        let (curSegs, curTruncated) = extractSegments(from: curLayout, mask: curMask, alignment: .identity, region: options.region)
        guard !Task.isCancelled else { return nil }
        let (baseSegs, baseTruncated) = extractSegments(from: baseLayout, mask: baseMask, alignment: options.alignment, region: options.region)
        guard !Task.isCancelled else { return nil }
        guard let (merged, addedCount, removedCount, unchangedCount) = mergeSegments(
            current: curSegs, baseline: baseSegs, invTol: invTol
        ) else { return nil }

        let (rawTexts, rawTextDiffs) = diffTexts(current: curLayout, baseline: baseLayout, span: span, options: options, currentMask: curMask, baseMask: baseMask)
        guard !merged.isEmpty || !rawTexts.isEmpty else { return nil }

        let (layout, textDiffs, clusters) = packDiffLayout(
            segments: merged,
            diffTexts: rawTexts,
            rawTextDiffs: rawTextDiffs,
            alignment: options.alignment,
            layoutName: curLayout.name,
            contextFillLayout: curLayout,
            contextMask: curMask,
            contextRegion: options.region
        )
        let snapshot = comparisonSnapshot(current: current, baseline: baseline, layout: layout)
        return CADGeometryDiffResult(
            snapshot: snapshot,
            addedCount: addedCount,
            removedCount: removedCount,
            unchangedCount: unchangedCount,
            textDiffs: textDiffs,
            changeClusters: clusters,
            wasTruncated: curTruncated || baseTruncated,
            layoutName: curLayout.name
        )
    }

    private static func comparisonSnapshot(
        current: CADDocumentSnapshot, baseline: CADDocumentSnapshot, layout: CADLayoutSnapshot
    ) -> CADDocumentSnapshot {
        let layers = [
            CADLayerInfo(id: 0, name: AppLocalization.string("cad_compare_layer_unchanged"), colorDarkRGBA: 0x78A8_988C, colorLightRGBA: 0x6E91_8278, defaultVisible: true),
            CADLayerInfo(id: 1, name: AppLocalization.string("cad_compare_layer_added"), colorDarkRGBA: 0xFF99_D334, colorLightRGBA: 0xFF69_9605, defaultVisible: true),
            CADLayerInfo(id: 2, name: AppLocalization.string("cad_compare_layer_removed"), colorDarkRGBA: 0xFF71_71F8, colorLightRGBA: 0xFF26_26DC, defaultVisible: true)
        ]
        return CADDocumentSnapshot(
            formatVersion: current.formatVersion,
            layers: layers,
            layouts: [layout],
            diagnostics: CADDocumentDiagnostics(
                missingXrefCount: current.diagnostics.missingXrefCount + baseline.diagnostics.missingXrefCount,
                unsupportedEntityCount: current.diagnostics.unsupportedEntityCount + baseline.diagnostics.unsupportedEntityCount,
                insunits: current.diagnostics.insunits
            )
        )
    }

    private typealias Segment = (SIMD2<Double>, SIMD2<Double>, UInt16)

    private static func baselineBuckets(_ baseSegs: [Segment], invTol: Double) -> [QuantizedSegKey: Int]? {
        var baseBuckets: [QuantizedSegKey: Int] = [:]
        baseBuckets.reserveCapacity(baseSegs.count)
        for (idx, seg) in baseSegs.enumerated() {
            if idx.isMultiple(of: 4096), Task.isCancelled { return nil }
            baseBuckets[QuantizedSegKey(p0: seg.0, p1: seg.1, invTol: invTol), default: 0] += 1
        }
        return baseBuckets
    }

    private static func mergeSegments(
        current curSegs: [Segment], baseline baseSegs: [Segment], invTol: Double
    ) -> ([DiffSegment], Int, Int, Int)? {
        guard var baseBuckets = baselineBuckets(baseSegs, invTol: invTol) else { return nil }
        var merged: [DiffSegment] = []
        merged.reserveCapacity(curSegs.count + baseSegs.count / 4)
        var unchangedCount = 0
        var addedCount = 0
        for (idx, seg) in curSegs.enumerated() {
            if idx.isMultiple(of: 4096), Task.isCancelled { return nil }
            let key = QuantizedSegKey(p0: seg.0, p1: seg.1, invTol: invTol)
            if let remaining = baseBuckets[key], remaining > 0 {
                if remaining == 1 { baseBuckets.removeValue(forKey: key) } else { baseBuckets[key] = remaining - 1 }
                merged.append(DiffSegment(p0: seg.0, p1: seg.1, layerIndex: 0, flags: seg.2))
                unchangedCount += 1
            } else {
                merged.append(DiffSegment(p0: seg.0, p1: seg.1, layerIndex: 1, flags: seg.2))
                addedCount += 1
            }
        }
        var removedCount = 0
        for (idx, seg) in baseSegs.enumerated() {
            if idx.isMultiple(of: 4096), Task.isCancelled { return nil }
            let key = QuantizedSegKey(p0: seg.0, p1: seg.1, invTol: invTol)
            if let remaining = baseBuckets[key], remaining > 0 {
                if remaining == 1 { baseBuckets.removeValue(forKey: key) } else { baseBuckets[key] = remaining - 1 }
                merged.append(DiffSegment(p0: seg.0, p1: seg.1, layerIndex: 2, flags: seg.2))
                removedCount += 1
            }
        }
        guard !Task.isCancelled else { return nil }
        return (merged, addedCount, removedCount, unchangedCount)
    }

    private static func selectLayout(from snapshot: CADDocumentSnapshot, preferredName: String?) -> CADLayoutSnapshot? {
        if let preferredName,
           let matched = snapshot.layouts.first(where: {
               $0.name.localizedCaseInsensitiveCompare(preferredName) == .orderedSame
           }) {
            return matched
        }
        return snapshot.layouts.first(where: \.isModelSpace) ?? snapshot.layouts.first
    }
}

extension CADGeometryDiffBuilder {
    private static func baselineTexts(_ baseline: CADLayoutSnapshot, options: CADDiffOptions, baseMask: Set<UInt16>?) -> [WorldText] {
        return baseline.texts.compactMap { item in
            let worldPos = options.alignment.apply(SIMD2<Double>(Double(item.posX) + baseline.originX, Double(item.posY) + baseline.originY))
            guard options.accepts(item, worldPos, baseMask) else { return nil }
            guard worldPos.x.isFinite, worldPos.y.isFinite else { return nil }
            return WorldText(
                item: item,
                worldPos: worldPos,
                normalized: item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    private static func diffTexts(
        current: CADLayoutSnapshot,
        baseline: CADLayoutSnapshot,
        span: Double, options: CADDiffOptions, currentMask: Set<UInt16>?, baseMask: Set<UInt16>?
    ) -> ([(CADTextItem, SIMD2<Double>, UInt16)], [(CADTextDiffKind, String, String?, SIMD2<Double>, Float)]) {
        let invTol = 1.0 / max(span * 0.0025, 1e-4)
        let baseWorld = baselineTexts(baseline, options: options, baseMask: baseMask)
        var baseByPos: [QuantizedTextPosKey: [Int]] = [:]
        for (idx, wt) in baseWorld.enumerated() {
            baseByPos[QuantizedTextPosKey(point: wt.worldPos, invTol: invTol), default: []].append(idx)
        }
        var matchedBaseIndices = Set<Int>()
        var packedTexts: [(CADTextItem, SIMD2<Double>, UInt16)] = []
        var diffs: [(CADTextDiffKind, String, String?, SIMD2<Double>, Float)] = []

        // Pass 1: lock exact text matches first so newly added nearby labels cannot steal
        // an unchanged baseline entry and falsely flag the unchanged label as added.
        let currentWorld: [(item: CADTextItem, wp: SIMD2<Double>, norm: String, safeHeight: Float, key: QuantizedTextPosKey)] =
            current.texts.compactMap { item in
                let wp = SIMD2<Double>(Double(item.posX) + current.originX, Double(item.posY) + current.originY)
                guard options.accepts(item, wp, currentMask), wp.x.isFinite, wp.y.isFinite else { return nil }
                let norm = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let safeHeight: Float = item.height.isFinite ? max(item.height, 1.0) : 1.0
                return (item, wp, norm, safeHeight, QuantizedTextPosKey(point: wp, invTol: invTol))
            }

        var unmatchedCurrentIndices: [Int] = []
        for (curIdx, entry) in currentWorld.enumerated() {
            let candidates = (baseByPos[entry.key] ?? []).filter { !matchedBaseIndices.contains($0) }
            if let exactIdx = candidates.first(where: { baseWorld[$0].normalized == entry.norm }) {
                matchedBaseIndices.insert(exactIdx)
                packedTexts.append((entry.item, entry.wp, 0))
            } else {
                unmatchedCurrentIndices.append(curIdx)
            }
        }

        // Pass 2: match remaining entries in the same position bucket as modified, else added.
        for curIdx in unmatchedCurrentIndices {
            let entry = currentWorld[curIdx]
            let candidates = (baseByPos[entry.key] ?? []).filter { !matchedBaseIndices.contains($0) }
            if let modifiedIdx = candidates.first {
                matchedBaseIndices.insert(modifiedIdx)
                let oldText = baseWorld[modifiedIdx].normalized
                packedTexts.append((entry.item, entry.wp, 1))
                diffs.append((.modified, entry.norm, oldText, entry.wp, entry.safeHeight))
            } else {
                packedTexts.append((entry.item, entry.wp, 1))
                diffs.append((.added, entry.norm, nil, entry.wp, entry.safeHeight))
            }
        }
        for (idx, wt) in baseWorld.enumerated() where !matchedBaseIndices.contains(idx) {
            let scaled = wt.item.height * Float(options.alignment.scale)
            let safeHeight: Float = scaled.isFinite ? max(scaled, 1.0) : 1.0
            packedTexts.append((wt.item, wt.worldPos, 2))
            diffs.append((.removed, wt.normalized, wt.normalized, wt.worldPos, safeHeight))
        }
        return (packedTexts, diffs)
    }

    private static func extractSegments(from layout: CADLayoutSnapshot, mask: Set<UInt16>?, alignment: CADAlignment, region: CGRect?) -> ([Segment], Bool) {
        let total = min(layout.lineCount, layout.lineData.count / lineStride)
        let limit = min(total, maxSegmentsPerSide)
        var out: [Segment] = []
        out.reserveCapacity(limit)
        layout.lineData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for idx in 0..<limit {
                if idx.isMultiple(of: 4096), Task.isCancelled { break }
                let p = base.advanced(by: idx * lineStride)
                if let mask, !mask.contains(p.loadUnaligned(fromByteOffset: 28, as: UInt16.self)) { continue }
                let p0 = SIMD2<Double>(
                    Double(p.loadUnaligned(fromByteOffset: 0, as: Float.self)) + layout.originX,
                    Double(p.loadUnaligned(fromByteOffset: 4, as: Float.self)) + layout.originY
                )
                let p1 = SIMD2<Double>(
                    Double(p.loadUnaligned(fromByteOffset: 8, as: Float.self)) + layout.originX,
                    Double(p.loadUnaligned(fromByteOffset: 12, as: Float.self)) + layout.originY
                )
                let flags = p.loadUnaligned(fromByteOffset: 30, as: UInt16.self)
                if p0.x.isFinite && p0.y.isFinite && p1.x.isFinite && p1.y.isFinite {
                    let a = alignment.apply(p0), b = alignment.apply(p1)
                    if let region, !region.contains(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)) { continue }
                    out.append((a, b, flags))
                }
            }
        }
        return (out, total > maxSegmentsPerSide)
    }
}
