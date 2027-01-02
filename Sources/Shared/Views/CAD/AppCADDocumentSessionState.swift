import Foundation
import Observation
import simd
import SwiftUI
import UIKit

@MainActor
@Observable
final class CADMarkupSessionState {
    var history = CADInkHistory()
    var ink = CADInkSettings()
    var showInkList = false
    var importInk = false
    var moveInk: UUID?
    var inkOffset: SIMD2<Double>?
    var markups: [CADMarkupItem] = []
    var draftMarkup: CADMarkupItem?
    var showMarkups = true
    var markupTool: CADMarkupTool = .freehand
    var markupColor: CADMarkupColor = .red
    var pendingMarkupTextPoint: SIMD2<Double>?
    var markupTextInput = ""
}

@MainActor
@Observable
final class CADOverlaySessionState {
    var surveyOpen = false
    var measurementNotice: OperationToastNotice?
    var calibration: CADGuidedCalibration?
    var queuedCalculator: CADCalculatorLaunchContext?
    var saveWarning = false
    var importWarningMessage: String?
    var bookmarkName = ""
    var namingBookmark = false
    var showsLayersSheet = false
    var showsBlockCountSheet = false
    var showsTakeoffSheet = false
    var takeoffReport: CADTakeoffReport?
    var showsSearchBar = false
    var showsMinimap = false
    var dismissedDiagnostics = false
    var searchQuery = ""
    var showsCalibrationAlert = false
    var calibrationInput = ""
    var selectedPinSummary: CADIssuePin?
    var dxfSummary: String?
    var exportedSnapshotURL: URL?
    var calcLaunchContext: CADCalculatorLaunchContext?
    var selectedCompareVersion: CADCompareVersionOption?
    var minimapImage: UIImage?
    var precisionLoupe: CADLoupePreviewState?
    var precisionLoupeBackdrop: UIImage?
    var reviewPin: CADIssuePin?
    var showCompatibility = false
    var showFieldSheet = false
    var pendingFieldAction: CADFieldAction?
    var exportProgress = 0.0
}

struct CADCalculatorLaunchContext: Identifiable {
    let id = UUID()
    let destination: CalculatorDestination
    let prefill: CADCalculatorPrefill
}

struct CADCalculatorSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let context: CADCalculatorLaunchContext

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(String(format: AppLocalization.string("cad_measure_prefilled_banner"), context.prefill.sourceSummary))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .foregroundStyle(Color.appPrimaryAction)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.appPrimarySurfaceSubtle)
                context.destination.destination(prefill: context.prefill)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
        }
    }
}
