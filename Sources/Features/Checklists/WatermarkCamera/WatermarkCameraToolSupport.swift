import AVFoundation
import Foundation
import Observation
import Photos
import UIKit

enum WatermarkPhotoLibraryAccessResult: Sendable {
    case granted
    case rejectedRequest
    case denied
    case unknown
}

/// Freeze both the watermark and project before presenting the viewfinder.
/// A late burst callback must not read another session's mutable settings.
struct WatermarkCameraTarget: Sendable {
    let id = UUID()
    let projectID: UUID?
    let context: CameraWatermarkContext

    @MainActor init(request: WatermarkCameraAuthorization.Request, store: DataStore, settings: WatermarkCameraSettingsStore) {
        let context = CameraWatermarkContext(
            projectName: request.projectID.flatMap { store.projectStore.projectsByID[$0]?.name },
            template: settings.template, tag: settings.tag, photographer: settings.photographer, locationText: settings.locationText,
            workSection: settings.workSection, floor: settings.floor, process: settings.process,
            issueNumber: settings.issueNumber, completedQuantity: settings.completedQuantity,
            receiptNote: settings.receiptNote, style: settings.style, locationSnapshot: settings.locationSnapshot
        )
        self.init(projectID: request.projectID, context: context, rectification: request.rectification)
    }

    init(projectID: UUID? = nil, context: CameraWatermarkContext = .init(projectName: nil), rectification: Bool = false) {
        self.projectID = projectID
        var frozen = context
        if rectification {
            frozen.template = .rectification
            frozen.tag = PhotoTag.rectificationAfter.rawValue
        }
        self.context = frozen
    }
}

enum WatermarkCameraAccess {
    static var isAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    static var appSettingsURL: URL? {
        URL(string: UIApplication.openSettingsURLString)
    }

    static var hasBackCamera: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    static func requestCameraAccessIfNeeded() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await PermissionRequestTimeoutSupport.resolve(fallback: false) { resume in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    resume(granted)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    static func requestPhotoLibraryAddAccessIfNeeded() async -> WatermarkPhotoLibraryAccessResult {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch status {
        case .authorized, .limited:
            return .granted
        case .notDetermined:
            return await PermissionRequestTimeoutSupport.resolve(fallback: .unknown) { resume in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
                    switch newStatus {
                    case .authorized, .limited:
                        resume(.granted)
                    case .denied, .restricted:
                        resume(.rejectedRequest)
                    case .notDetermined:
                        resume(.unknown)
                    @unknown default:
                        resume(.unknown)
                    }
                }
            }
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .unknown
        }
    }
}

/// The system permission prompt can briefly make the scene inactive. Hold its
/// result until the same visible workspace is active, unlocked and editable.
@MainActor @Observable
final class WatermarkCameraAuthorization {
    struct Request: Equatable {
        let id = UUID()
        let projectID: UUID?
        let rectification: Bool
        var granted: Bool?
    }

    private(set) var isVisible = false
    private(set) var pending: Request?
    @ObservationIgnored private var task: Task<Void, Never>?

    func appear() { isVisible = true }

    func disappear() {
        isVisible = false
        cancel()
    }

    func cancel() {
        task?.cancel()
        task = nil
        pending = nil
    }

    @discardableResult
    func begin(
        projectID: UUID?, rectification: Bool,
        authorize: @escaping @MainActor () async -> Bool = { await WatermarkCameraAccess.requestCameraAccessIfNeeded() }
    ) -> Task<Void, Never>? {
        guard isVisible, pending == nil else { return nil }
        let request = Request(projectID: projectID, rectification: rectification)
        pending = request
        let worker = Task { @MainActor [weak self] in
            guard !Task.isCancelled, self?.pending?.id == request.id else { return }
            let granted = await authorize()
            guard !Task.isCancelled, self?.pending?.id == request.id else { return }
            self?.pending?.granted = granted
        }
        task = worker
        return worker
    }

    func consume(projectID: UUID?, canEdit: Bool, locked: Bool, ready: Bool) -> Request? {
        guard let request = pending else { return nil }
        guard isVisible, canEdit, !locked, request.projectID == projectID else {
            cancel()
            return nil
        }
        guard ready, request.granted != nil else { return nil }
        pending = nil
        task = nil
        return request
    }
}

enum WatermarkPhotoAlbumWriter {
    struct WriteError: LocalizedError {
        var errorDescription: String? {
            AppLocalization.string("wm_camera_unknown_error")
        }
    }
}

enum WatermarkCameraTextBuilder {
    static func capturedPhotoMetaText(
        capturedAt: Date,
        template: CameraWatermarkTemplate,
        tag: String
    ) -> String {
        let time = Formatters.dateTime.string(from: capturedAt)
        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTag.isEmpty {
            return String(format: AppLocalization.string("wm_camera_capture_meta_without_tag_format"), time, template.displayName)
        }
        return String(format: AppLocalization.string("wm_camera_capture_meta_with_tag_format"), time, template.displayName, trimmedTag)
    }

    static func exportFileName(projectName: String?, capturedAt: Date?) -> String {
        let base = projectName ?? AppLocalization.string("wm_camera_export_default_name")
        let safe = base.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return "\(safe)_\(compactTimestamp(from: capturedAt ?? Date()))"
    }

    static func logDraftContent(tag: String) -> String {
        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTag.isEmpty {
            return AppLocalization.string("wm_camera_log_draft_default_content")
        }
        return String(format: AppLocalization.string("wm_camera_log_draft_with_tag_format"), trimmedTag)
    }

    private static func compactTimestamp(from date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter.string(from: date)
    }
}
