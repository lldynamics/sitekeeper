import MetalKit
import os
import UIKit

enum CADInteractionMode: Equatable, Sendable {
    case browse
    case measure
    case pinIssue
    case markup
}

struct CADLoupePreviewState: Equatable, Sendable {
    let screenPoint: CGPoint
    let snapKind: CADSnapKind?
    let readout: String?
    var regionViewport: CADViewportState?
    var regionSize: CGSize?
}

enum CADMarkupDragPhase: Sendable {
    case began
    case changed
    case ended
    case cancelled
}

struct CADControllerUIState: Equatable, Sendable {
    enum LoadPhase: Equatable, Sendable {
        case loading
        case ready
        case previewOnly(previewData: Data, formatInfo: String, reason: String)
        case passwordRequired(previewData: Data?, formatInfo: String)
        case failed(String)
    }

    var phase: LoadPhase = .loading
    var formatVersion: String = ""
    var diagnostics: CADDocumentDiagnostics = .empty
    var layoutNames: [String] = []
    var currentLayoutIndex: Int = 0
    var layers: [CADLayerInfo] = []
    var visibleLayerIndices: Set<UInt16> = []
    var fadedLayerIndices: Set<UInt16> = []
    var searchMatches: [CADSearchMatch] = []
    var selectedMatchIndex: Int = 0
    var interactionMode: CADInteractionMode = .browse
    var measurement = CADMeasurementState()
    var inspectedSegment: CADSegmentHit?
    var blockSummaries: [CADBlockSummaryGroup] = []
    var highlightedBlockName: String?
}

final class AppCADMetalView: MTKView {
    var willResize: (() -> Void)?
    var didLayout: (() -> Void)?

    override var frame: CGRect {
        willSet { if frame.size != newValue.size { willResize?() } }
    }

    override var bounds: CGRect {
        willSet { if bounds.size != newValue.size { willResize?() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?()
    }
}
