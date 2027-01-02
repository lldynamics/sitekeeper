import CoreGraphics
import CoreText
import Foundation
import Metal

/// Reusable scratch buffers for 2D Felzenszwalb-Huttenlocher EDT to avoid per-glyph heap churn.
struct CADSDFScratchBuffers {
    var rawCoverage: [UInt8] = []
    var fOut: [Float] = []
    var fIn: [Float] = []
    var lineBuf: [Float] = []
    var outLineBuf: [Float] = []
    var vBuf: [Int] = []
    var zBuf: [Float] = []

    mutating func prepare(width: Int, height: Int) {
        let count = width * height
        let maxDim = max(width, height)
        if rawCoverage.count < count { rawCoverage = [UInt8](repeating: 0, count: count) }
        if fOut.count < count { fOut = [Float](repeating: 0, count: count) }
        if fIn.count < count { fIn = [Float](repeating: 0, count: count) }
        if lineBuf.count < maxDim { lineBuf = [Float](repeating: 0, count: maxDim) }
        if outLineBuf.count < maxDim { outLineBuf = [Float](repeating: 0, count: maxDim) }
        if vBuf.count < maxDim { vBuf = [Int](repeating: 0, count: maxDim) }
        if zBuf.count < maxDim + 1 { zBuf = [Float](repeating: 0, count: maxDim + 1) }
    }
}

private final class CADCTFontSendableBox: @unchecked Sendable {
    let font: CTFont
    init(_ font: CTFont) { self.font = font }
}

private struct CADGlyphRasterJob: Sendable {
    let key: CADCachedGlyphSDFKey
    let fontBox: CADCTFontSendableBox
    let glyph: CGGlyph
    let bboxOriginX: Double
    let bboxOriginY: Double
    let boxWidth: Int
    let boxHeight: Int
    let padding: Int
    let spread: Float
}

private final class CADGlyphBatchResultBox: @unchecked Sendable {
    private let lock = NSLock()
    var results: [(CADCachedGlyphSDFKey, CADCachedGlyphSDF)] = []

    func append(_ batch: [(CADCachedGlyphSDFKey, CADCachedGlyphSDF)]) {
        guard !batch.isEmpty else { return }
        lock.withLock {
            results.append(contentsOf: batch)
        }
    }
}

extension AppCADTextAtlasBuilder {
    private static let grayColorSpace = CGColorSpaceCreateDeviceGray()

    /// Converts an 8-bit grayscale glyph bitmap (`0` empty, `255` solid) into a normalized
    /// single-channel signed distance field (`128` on contour edge, `>128` inside, `<128` outside)
    /// using Felzenszwalb-Huttenlocher exact Euclidean distance transforms with sub-pixel edge init.
    static func computeSignedDistanceField(
        coverage: [UInt8],
        width: Int,
        height: Int,
        spread: Float = sdfSpreadPx
    ) -> [UInt8] {
        var scratch = CADSDFScratchBuffers()
        return computeSignedDistanceField(
            coverage: coverage,
            width: width,
            height: height,
            spread: spread,
            scratch: &scratch
        )
    }

    static func computeSignedDistanceField(
        coverage: [UInt8],
        width: Int,
        height: Int,
        spread: Float = sdfSpreadPx,
        scratch: inout CADSDFScratchBuffers
    ) -> [UInt8] {
        let count = width * height
        guard width > 0, height > 0, coverage.count >= count, spread > 0 else {
            return Array(coverage.prefix(max(count, 0)))
        }
        scratch.prepare(width: width, height: height)
        let inf: Float = 1e9
        let (anyInside, anyOutside) = seedDistanceFields(coverage: coverage, count: count, inf: inf, scratch: &scratch)
        guard anyInside && anyOutside else {
            return [UInt8](repeating: anyInside ? 255 : 0, count: count)
        }

        edt2D(
            &scratch.fOut,
            width: width,
            height: height,
            inf: inf,
            line: &scratch.lineBuf,
            outLine: &scratch.outLineBuf,
            v: &scratch.vBuf,
            z: &scratch.zBuf
        )
        edt2D(
            &scratch.fIn,
            width: width,
            height: height,
            inf: inf,
            line: &scratch.lineBuf,
            outLine: &scratch.outLineBuf,
            v: &scratch.vBuf,
            z: &scratch.zBuf
        )

        let invTwoSpread = 0.5 / spread
        var result = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            let distOut = scratch.fOut[i] < inf * 0.5 ? sqrt(max(scratch.fOut[i], 0)) : spread
            let distIn = scratch.fIn[i] < inf * 0.5 ? sqrt(max(scratch.fIn[i], 0)) : spread
            let sd = distIn - distOut
            let norm = min(max(0.5 + sd * invTwoSpread, 0.0), 1.0)
            result[i] = UInt8((norm * 255.0).rounded())
        }
        return result
    }

    private static func seedDistanceFields(
        coverage: [UInt8], count: Int, inf: Float, scratch: inout CADSDFScratchBuffers
    ) -> (Bool, Bool) {
        var anyInside = false
        var anyOutside = false
        for i in 0..<count {
            let a = Float(coverage[i]) / 255.0
            if a >= 1.0 {
                scratch.fOut[i] = 0
                scratch.fIn[i] = inf
                anyInside = true
            } else if a <= 0.0 {
                scratch.fOut[i] = inf
                scratch.fIn[i] = 0
                anyOutside = true
            } else {
                let dOut = max(0.5 - a, 0.0)
                let dIn = max(a - 0.5, 0.0)
                scratch.fOut[i] = dOut * dOut
                scratch.fIn[i] = dIn * dIn
                if a >= 0.5 { anyInside = true } else { anyOutside = true }
            }
        }
        return (anyInside, anyOutside)
    }

    static func rasterizeGlyphSDF(
        glyph: CGGlyph,
        font: CTFont,
        bboxOrigin: CGPoint,
        boxWidth: Int,
        boxHeight: Int,
        padding: Int,
        spread: Float = sdfSpreadPx,
        scratch: inout CADSDFScratchBuffers
    ) -> CADCachedGlyphSDF? {
        var g = glyph
        let w = max(boxWidth, 6)
        let h = max(boxHeight, 6)
        let pixelCount = w * h
        scratch.prepare(width: w, height: h)
        scratch.rawCoverage.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return }
            memset(base, 0, pixelCount)
        }
        let drawn = scratch.rawCoverage.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let glyphCtx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w,
                      space: Self.grayColorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  )
            else { return false }
            glyphCtx.setFillColor(gray: 1.0, alpha: 1.0)
            glyphCtx.textMatrix = .identity
            var pos = CGPoint(
                x: CGFloat(padding) - bboxOrigin.x,
                y: CGFloat(padding) - bboxOrigin.y
            )
            CTFontDrawGlyphs(font, &g, &pos, 1, glyphCtx)
            return true
        }
        guard drawn else { return nil }
        let sdf = computeSignedDistanceField(
            coverage: scratch.rawCoverage,
            width: w,
            height: h,
            spread: spread,
            scratch: &scratch
        )
        return CADCachedGlyphSDF(
            width: w,
            height: h,
            offsetX: Float(bboxOrigin.x) - Float(padding),
            offsetY: Float(bboxOrigin.y) - Float(padding),
            pixels: sdf
        )
    }

    static func prewarmGlyphCache(
        for texts: [CADTextItem],
        defaultFont: CTFont,
        padding: Int,
        atlasSize: Int,
        spread: Float = sdfSpreadPx
    ) {
        guard texts.count >= 4, !Task.isCancelled else { return }
        let jobs = collectMissingGlyphJobs(
            for: texts, defaultFont: defaultFont, padding: padding, atlasSize: atlasSize, spread: spread
        )
        guard jobs.count >= 8, !Task.isCancelled else { return }
        let workerCount = min(max(ProcessInfo.processInfo.activeProcessorCount, 2), 4, jobs.count)
        let chunkSize = (jobs.count + workerCount - 1) / workerCount
        let collector = CADGlyphBatchResultBox()
        DispatchQueue.concurrentPerform(iterations: workerCount) { workerIdx in
            let start = workerIdx * chunkSize
            let end = min(start + chunkSize, jobs.count)
            guard start < end else { return }
            var scratch = CADSDFScratchBuffers()
            var local: [(CADCachedGlyphSDFKey, CADCachedGlyphSDF)] = []
            local.reserveCapacity(end - start)
            for idx in start..<end {
                let job = jobs[idx]
                if let sdf = rasterizeGlyphSDF(
                    glyph: job.glyph, font: job.fontBox.font,
                    bboxOrigin: CGPoint(x: job.bboxOriginX, y: job.bboxOriginY),
                    boxWidth: job.boxWidth, boxHeight: job.boxHeight,
                    padding: job.padding, spread: job.spread, scratch: &scratch
                ) {
                    local.append((job.key, sdf))
                }
            }
            collector.append(local)
        }
        CADGlyphSDFCache.shared.storeBatch(collector.results)
    }

    private static func collectMissingGlyphJobs(
        for texts: [CADTextItem],
        defaultFont: CTFont,
        padding: Int,
        atlasSize: Int,
        spread: Float
    ) -> [CADGlyphRasterJob] {
        let defaultAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): defaultFont
        ]
        var fontNames: [ObjectIdentifier: String] = [:]
        var seenKeys = Set<CADCachedGlyphSDFKey>()
        var jobs: [CADGlyphRasterJob] = []
        let spreadTenths = Int((spread * 10.0).rounded())
        let maxPrewarmJobs = 2_048

        for (index, item) in texts.enumerated() {
            if index.isMultiple(of: 64), Task.isCancelled { return [] }
            guard item.height.isFinite, item.height > 0, item.widthFactor.isFinite, item.widthFactor > 0 else {
                continue
            }
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: item.text, attributes: defaultAttrs))
            guard let runs = CTLineGetGlyphRuns(ctLine) as? [CTRun] else { continue }
            for run in runs {
                appendMissingJobs(
                    from: run, defaultFont: defaultFont, padding: padding, atlasSize: atlasSize,
                    spread: spread, spreadTenths: spreadTenths, maxJobs: maxPrewarmJobs,
                    fontNames: &fontNames, seenKeys: &seenKeys, jobs: &jobs
                )
                if jobs.count >= maxPrewarmJobs { return jobs }
            }
        }
        return jobs
    }

    private static func appendMissingJobs(
        from run: CTRun,
        defaultFont: CTFont,
        padding: Int,
        atlasSize: Int,
        spread: Float,
        spreadTenths: Int,
        maxJobs: Int,
        fontNames: inout [ObjectIdentifier: String],
        seenKeys: inout Set<CADCachedGlyphSDFKey>,
        jobs: inout [CADGlyphRasterJob]
    ) {
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { return }
        let attrs = CTRunGetAttributes(run)
        let keyPtr = Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()
        let runFont: CTFont = CFDictionaryGetValue(attrs, keyPtr).map {
            Unmanaged<CTFont>.fromOpaque($0).takeUnretainedValue()
        } ?? defaultFont
        let fontObjID = ObjectIdentifier(runFont)
        let fontName = fontNames[fontObjID] ?? {
            let psName = CTFontCopyPostScriptName(runFont) as String
            fontNames[fontObjID] = psName
            return psName
        }()
        let sizeTenths = Int((CTFontGetSize(runFont) * 10.0).rounded())
        var glyphs = [CGGlyph](repeating: 0, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
        for glyph in glyphs {
            let cacheKey = CADCachedGlyphSDFKey(
                fontName: fontName, fontSizeTenths: sizeTenths, glyph: glyph,
                padding: padding, spreadTenths: spreadTenths
            )
            guard seenKeys.insert(cacheKey).inserted,
                  CADGlyphSDFCache.shared.value(for: cacheKey) == nil else { continue }
            var g = glyph
            var bbox = CGRect.zero
            CTFontGetBoundingRectsForGlyphs(runFont, .default, &g, &bbox, 1)
            guard bbox.origin.x.isFinite, bbox.origin.y.isFinite,
                  bbox.width.isFinite, bbox.height.isFinite,
                  bbox.width > 0.01, bbox.height > 0.01 else { continue }
            let boxW = max(Int(ceil(bbox.width)) + padding * 2, 6)
            let boxH = max(Int(ceil(bbox.height)) + padding * 2, 6)
            guard boxW + padding * 2 <= atlasSize, boxH + padding * 2 <= atlasSize else { continue }
            jobs.append(CADGlyphRasterJob(
                key: cacheKey, fontBox: CADCTFontSendableBox(runFont), glyph: glyph,
                bboxOriginX: Double(bbox.origin.x), bboxOriginY: Double(bbox.origin.y),
                boxWidth: boxW, boxHeight: boxH, padding: padding, spread: spread
            ))
            if jobs.count >= maxJobs { return }
        }
    }

    private static func edt1D(
        _ f: UnsafePointer<Float>,
        out: UnsafeMutablePointer<Float>,
        n: Int,
        inf: Float,
        v: inout [Int],
        z: inout [Float]
    ) {
        var k = -1
        for q in 0..<n {
            let fq = f[q]
            if fq >= inf * 0.5 { continue }
            if k < 0 {
                k = 0
                v[0] = q
                z[0] = -.infinity
                z[1] = .infinity
                continue
            }
            let qf = Float(q)
            let qTerm = fq + qf * qf
            var s: Float = 0
            while k >= 0 {
                let vk = v[k]
                let vkf = Float(vk)
                s = (qTerm - (f[vk] + vkf * vkf)) / (2.0 * (qf - vkf))
                if s <= z[k] {
                    k -= 1
                } else {
                    break
                }
            }
            k += 1
            v[k] = q
            z[k] = k == 0 ? -.infinity : s
            z[k + 1] = .infinity
        }
        guard k >= 0 else {
            for q in 0..<n { out[q] = inf }
            return
        }
        var idx = 0
        for q in 0..<n {
            let qf = Float(q)
            while z[idx + 1] < qf {
                idx += 1
            }
            let vk = v[idx]
            let diff = qf - Float(vk)
            out[q] = diff * diff + f[vk]
        }
    }

    private static func edt2D(
        _ grid: inout [Float],
        width: Int,
        height: Int,
        inf: Float,
        line: inout [Float],
        outLine: inout [Float],
        v: inout [Int],
        z: inout [Float]
    ) {
        // Vertical pass (columns)
        for x in 0..<width {
            for y in 0..<height { line[y] = grid[y * width + x] }
            line.withUnsafeBufferPointer { src in
                outLine.withUnsafeMutableBufferPointer { dst in
                    edt1D(src.baseAddress!, out: dst.baseAddress!, n: height, inf: inf, v: &v, z: &z)
                }
            }
            for y in 0..<height { grid[y * width + x] = outLine[y] }
        }
        // Horizontal pass (rows)
        for y in 0..<height {
            let rowStart = y * width
            for x in 0..<width { line[x] = grid[rowStart + x] }
            line.withUnsafeBufferPointer { src in
                outLine.withUnsafeMutableBufferPointer { dst in
                    edt1D(src.baseAddress!, out: dst.baseAddress!, n: width, inf: inf, v: &v, z: &z)
                }
            }
            for x in 0..<width { grid[rowStart + x] = outLine[x] }
        }
    }
}
