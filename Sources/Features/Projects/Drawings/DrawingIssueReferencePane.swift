import SwiftUI

struct DrawingIssueReferencePane: View {
    @Environment(DataStore.self) private var store: DataStore?
    let drawing: ProjectDrawing
    var issuePins: [CADIssuePin] = []
    let onReferencePage: (Int) -> Void
    var onPickCADLocation: ((CADPickedLocation) -> Void)?
    var onReferenceMeasurement: ((String) -> Void)?

    @State private var currentPage = 0
    @State private var pinPickRequestID: UUID?

    private var xrefAliases: [String: URL] {
        guard let store else { return [:] }
        return AppCADProjectContext.xrefAliases(for: drawing, in: store)
    }

    var body: some View {
        VStack(spacing: 0) {
            if drawing.fileType.lowercased() == "pdf", drawing.fileAvailabilityStatus != .missing,
               DrawingStorage.exists(fileName: drawing.fileName) {
                AppPDFDocumentView(url: DrawingStorage.fileURL(for: drawing.fileName), onPageChange: { currentPage = $0 })
                Button {
                    onReferencePage(currentPage)
                } label: {
                    Label(AppLocalization.string("引用当前页"), systemImage: "link")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(currentPage == 0)
                .accessibilityIdentifier("drawing-reference-page")
            } else if ProjectDetailDrawingHelper.isCADDrawingFile(drawing.fileType),
                      drawing.fileAvailabilityStatus != .missing,
                      DrawingStorage.exists(fileName: drawing.fileName) {
                AppCADDocumentView(
                    url: DrawingStorage.fileURL(for: drawing.fileName),
                    drawingIdentity: CADPreviewIdentity(drawing),
                    xrefAliases: xrefAliases,
                    defaultProjectID: drawing.projectId,
                    issuePins: issuePins,
                    pinPickRequestID: pinPickRequestID,
                    onPickIssueLocation: onPickCADLocation,
                    onReferenceMeasurement: onReferenceMeasurement
                )
                Button {
                    pinPickRequestID = UUID()
                } label: {
                    Label(AppLocalization.string("cad_pin_issue_button"), systemImage: "mappin.and.ellipse")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("drawing-reference-cad-pin")
            } else {
                ContentUnavailableView(
                    AppLocalization.string("图纸原件"), systemImage: "doc.viewfinder",
                    description: Text(ProjectDetailDrawingHelper.fileAvailabilityLine(for: drawing).text)
                )
            }
        }
        .background(Color(.systemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("drawing-reference-pane")
    }
}
