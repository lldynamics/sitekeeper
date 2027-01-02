import SwiftUI
import UIKit
import VisionKit

enum CameraWatermarkTemplate: String, CaseIterable, Codable, Sendable {
    case constructionLog
    case rectification
    case paymentProof
    case receipt

    var displayName: String {
        switch self {
        case .constructionLog: AppLocalization.string("施工日志")
        case .rectification: AppLocalization.string("整改记录")
        case .paymentProof: AppLocalization.string("请款取证")
        case .receipt: AppLocalization.string("票据留存")
        }
    }

    var icon: String {
        switch self {
        case .constructionLog: "book.pages.fill"
        case .rectification: "wrench.adjustable.fill"
        case .paymentProof: "doc.text.magnifyingglass"
        case .receipt: AppSymbol.receiptFilled
        }
    }
}

struct CameraWatermarkContext: Codable, Equatable, Sendable {
    var projectName: String?
    var template: CameraWatermarkTemplate = .constructionLog
    var tag: String = ""
    var photographer: String = ""
    var locationText: String = ""
    var workSection: String = ""
    var floor: String = ""
    var process: String = ""
    var issueNumber: String = ""
    var completedQuantity: String = ""
    var receiptNote: String = ""
    var style: WatermarkCameraStyle = .init()
    var locationSnapshot: WatermarkLocationSnapshot?

    init(
        projectName: String?, template: CameraWatermarkTemplate = .constructionLog,
        tag: String = "", photographer: String = "", locationText: String = "",
        workSection: String = "", floor: String = "", process: String = "",
        issueNumber: String = "", completedQuantity: String = "", receiptNote: String = "",
        style: WatermarkCameraStyle = .init(), locationSnapshot: WatermarkLocationSnapshot? = nil
    ) {
        self.projectName = projectName
        self.template = template
        self.tag = tag
        self.photographer = photographer
        self.locationText = locationText
        self.workSection = workSection
        self.floor = floor
        self.process = process
        self.issueNumber = issueNumber
        self.completedQuantity = completedQuantity
        self.receiptNote = receiptNote
        self.style = style
        self.locationSnapshot = locationSnapshot
    }

    private enum CodingKeys: String, CodingKey {
        case projectName, template, tag, photographer, locationText, workSection, floor, process
        case issueNumber, completedQuantity, receiptNote, style, locationSnapshot
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        projectName = try values.decodeIfPresent(String.self, forKey: .projectName)
        template = try values.decodeIfPresent(CameraWatermarkTemplate.self, forKey: .template) ?? .constructionLog
        tag = try values.decodeIfPresent(String.self, forKey: .tag) ?? ""
        photographer = try values.decodeIfPresent(String.self, forKey: .photographer) ?? ""
        locationText = try values.decodeIfPresent(String.self, forKey: .locationText) ?? ""
        workSection = try values.decodeIfPresent(String.self, forKey: .workSection) ?? ""
        floor = try values.decodeIfPresent(String.self, forKey: .floor) ?? ""
        process = try values.decodeIfPresent(String.self, forKey: .process) ?? ""
        issueNumber = try values.decodeIfPresent(String.self, forKey: .issueNumber) ?? ""
        completedQuantity = try values.decodeIfPresent(String.self, forKey: .completedQuantity) ?? ""
        receiptNote = try values.decodeIfPresent(String.self, forKey: .receiptNote) ?? ""
        style = try values.decodeIfPresent(WatermarkCameraStyle.self, forKey: .style) ?? .init()
        locationSnapshot = try values.decodeIfPresent(WatermarkLocationSnapshot.self, forKey: .locationSnapshot)
    }

    func lines(capturedAt: Date) -> [String] {
        let project = cleaned(projectName ?? "")
        var result = [String(format: AppLocalization.string("工程: %@"), project.isEmpty ? AppLocalization.string("未指定项目") : project),
                      String(format: AppLocalization.string("时间: %@"), Formatters.dateTime.string(from: capturedAt))]
        if style.detail == .full { result.append(String(format: AppLocalization.string("模板: %@"), template.displayName)) }
        if style.detail == .full {
            result.append(field(AppLocalization.string("施工段"), workSection))
            if template != .receipt { result.append(field(AppLocalization.string("楼层/部位"), floor)) }
        }
        appendTemplateFields(to: &result)
        if style.detail == .full {
            for (title, value) in [(AppLocalization.string("标签"), tag), (AppLocalization.string("拍摄"), photographer), (AppLocalization.string("位置"), locationText)] {
                if !cleaned(value).isEmpty { result.append(field(title, value)) }
            }
            appendLocation(to: &result, capturedAt: capturedAt)
        }
        return result
    }

    private func cleaned(_ value: String) -> String {
        value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    private func field(_ title: String, _ value: String) -> String {
        let value = cleaned(value)
        return String(format: AppLocalization.string("%@: %@"), title, value.isEmpty ? AppLocalization.string("未填写") : value)
    }

    private func appendTemplateFields(to result: inout [String]) {
        switch template {
        case .constructionLog:
            result.append(field(AppLocalization.string("施工工序"), process))
        case .rectification:
            result.append(field(AppLocalization.string("问题编号"), issueNumber))
            if style.detail == .full { result.append(field(AppLocalization.string("整改工序"), process)) }
        case .paymentProof:
            result.append(field(AppLocalization.string("完成工程量"), completedQuantity))
            if style.detail == .full { result.append(field(AppLocalization.string("施工工序"), process)) }
        case .receipt:
            result.append(field(AppLocalization.string("票据说明"), receiptNote))
        }
    }

    private func appendLocation(to result: inout [String], capturedAt: Date) {
        if let snapshot = locationSnapshot, snapshot.provenance == .device,
           snapshot.text == locationText {
            let provenance: String
            switch snapshot.freshness(at: capturedAt) {
            case .fresh: provenance = AppLocalization.string("设备定位")
            case .stale: provenance = AppLocalization.string("历史定位")
            case .invalid: provenance = AppLocalization.string("无效定位，请核对")
            case .manual: provenance = AppLocalization.string("手动填写")
            }
            let fixTime = snapshot.timestamp.map { Formatters.dateTime.string(from: $0) } ?? AppLocalization.string("未知时间")
            result.append(String(format: AppLocalization.string("定位: %@ · %@"), provenance, fixTime))
        }
    }
}

struct ProjectScanTarget: Identifiable {
    let id = UUID()
    var title: String
    var category: ProjectDocumentCategory
    var amount: MoneyValue
    var linkedFinancialRecordId: UUID?
    var linkedConstructionMethodIDs: [UUID] = []
    var submissionStatus: ProjectDocumentSubmissionStatus = .notSubmitted
    var responsiblePerson: String = ""
    var formedAt: BusinessDateValue = .empty
    var archiveNumber: String = ""
    var workSection: String = ""
    var note: String
}

struct DocumentScannerView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onSave: (Data, Int) -> Void
    var onError: (String) -> Void = { _ in }
    var onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onSave: onSave, onError: onError, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        context.coordinator.dismiss = { dismiss() }
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {
        context.coordinator.dismiss = { dismiss() }
        context.coordinator.onSave = onSave
        context.coordinator.onError = onError
        context.coordinator.onCancel = onCancel
    }

    static func dismantleUIViewController(_ controller: VNDocumentCameraViewController, coordinator: Coordinator) {
        controller.delegate = nil
        coordinator.worker?.cancel()
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
        var onSave: (Data, Int) -> Void
        var onError: (String) -> Void
        var onCancel: () -> Void
        var dismiss: () -> Void = {}
        var worker: Task<Void, Never>?
        private var completed = false

        init(onSave: @escaping (Data, Int) -> Void, onError: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
            self.onSave = onSave
            self.onError = onError
            self.onCancel = onCancel
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            finish(pageCount: scan.pageCount) { index in
                autoreleasepool { scan.imageOfPage(at: index) }
            }
        }

        func finish(pageCount: Int, imageAt: @escaping @MainActor @Sendable (Int) -> UIImage) {
            guard !completed else { return }
            completed = true
            worker = Task { @MainActor [weak self] in
                let result = await ScannedDocumentPDF.make(pageCount: pageCount, imageAt: imageAt)
                guard let self, !Task.isCancelled else { return }
                dismiss()
                guard let result, !result.isEmpty else {
                    onError(AppLocalization.string("导出失败"))
                    return
                }
                onSave(result, pageCount)
            }
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            cancel()
        }

        func cancel() {
            guard !completed else { return }
            completed = true
            dismiss()
            onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            guard !completed else { return }
            completed = true
            dismiss()
            onError(String(format: AppLocalization.string("扫描失败：%@"), error.localizedDescription))
        }
    }
}

struct ImagePickerView: UIViewControllerRepresentable {
    let sourceType: UIImagePickerController.SourceType
    let watermarkContext: CameraWatermarkContext?
    let onPickedWithTimestamp: ((UIImage, Date) -> Void)?
    let onPicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    init(
        sourceType: UIImagePickerController.SourceType,
        watermarkContext: CameraWatermarkContext? = nil,
        onPickedWithTimestamp: ((UIImage, Date) -> Void)? = nil,
        onPicked: @escaping (UIImage) -> Void
    ) {
        self.sourceType = sourceType
        self.watermarkContext = watermarkContext
        self.onPickedWithTimestamp = onPickedWithTimestamp
        self.onPicked = onPicked
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = sourceType
        picker.delegate = context.coordinator
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIViewController(_ picker: UIImagePickerController, coordinator: Coordinator) {
        picker.delegate = nil
        coordinator.worker?.cancel()
    }

    @MainActor
    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        var parent: ImagePickerView
        var worker: Task<Void, Never>?

        init(parent: ImagePickerView) {
            self.parent = parent
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            worker?.cancel()
            parent.dismiss()
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            guard let image = info[.originalImage] as? UIImage else {
                parent.dismiss()
                return
            }
            deliver(image, source: picker.sourceType) { [weak self] in self?.parent.dismiss() }
        }

        func deliver(_ image: UIImage, source: UIImagePickerController.SourceType, completion: @escaping () -> Void = {}) {
            worker?.cancel()
            guard source == .camera else {
                parent.onPicked(image)
                completion()
                return
            }
            let capturedAt = Date()
            guard let context = parent.watermarkContext else {
                deliverCameraImage(image, capturedAt: capturedAt)
                completion()
                return
            }
            worker = Task { @MainActor [weak self] in
                let output = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        image.resizedForDocument(longEdge: 2400)
                            .applyingCameraWatermark(context: context, capturedAt: capturedAt)
                    }
                }.cancellationLinkedValue
                guard let self, !Task.isCancelled else { return }
                deliverCameraImage(output, capturedAt: capturedAt)
                completion()
            }
        }

        private func deliverCameraImage(_ output: UIImage, capturedAt: Date) {
            if let onPickedWithTimestamp = parent.onPickedWithTimestamp {
                onPickedWithTimestamp(output, capturedAt)
            } else {
                parent.onPicked(output)
            }
        }
    }
}

extension UIImage {
    func applyingCameraWatermark(context: CameraWatermarkContext?, capturedAt: Date) -> UIImage {
        let watermarkContext = context ?? CameraWatermarkContext(projectName: nil)
        let baseRect = CGRect(origin: .zero, size: size)
        guard size.width > 0, size.height > 0 else { return self }
        let layout = WatermarkCameraLayout.make(context: watermarkContext, capturedAt: capturedAt, canvasSize: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: baseRect)
            layout.draw()
        }
    }

    func resizedForDocument(longEdge: CGFloat) -> UIImage {
        let currentLongEdge = max(size.width, size.height)
        guard currentLongEdge * scale > longEdge, currentLongEdge > 0 else { return self }
        let ratio = longEdge / currentLongEdge
        let newSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
