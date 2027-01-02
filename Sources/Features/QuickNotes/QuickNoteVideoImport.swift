import Foundation
import AVFoundation
import CoreTransferable

struct QuickNoteVideoTransfer: Transferable {
    static let maxVideoBytes = ImportLimitPolicy.maxImportBytes
    static let maxDurationSeconds: Double = 5 * 60

    let fileName: String
    let originalName: String
    let byteSize: Int
    let durationSeconds: Double?

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let source = received.file
            let sourceSize = QuickNoteAttachmentStorage.fileSize(at: source)
            if sourceSize > maxVideoBytes {
                throw QuickNoteVideoTransferError.tooLarge(sourceSize)
            }
            let asset = AVURLAsset(url: source)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            guard duration <= maxDurationSeconds else { throw QuickNoteVideoTransferError.tooLong(duration) }
            try Task.checkCancellation()
            let result = try await QuickNoteAttachmentStorage.importVideoOrThrow(from: source)
            if Task.isCancelled || (result.durationSeconds ?? .infinity) > maxDurationSeconds {
                do {
                    try DataStoreDeferredFileCleanup.deleteQuickNoteAttachmentFilesOrThrow(
                        [result.fileName],
                        summary: "quickNoteVideoImport.durationRollback"
                    )
                } catch {
                    StorageIssueLog.recordEvent(
                        "quick_note.video_duration_rollback_delete_failed",
                        category: .fileStorage,
                        details: [
                            "source": "QuickNoteVideoTransfer.transferRepresentation",
                            "file_name": result.fileName
                        ],
                        error: error
                    )
                }
                try Task.checkCancellation()
                guard let copiedDuration = result.durationSeconds else { throw CocoaError(.fileReadCorruptFile) }
                throw QuickNoteVideoTransferError.tooLong(copiedDuration)
            }
            return QuickNoteVideoTransfer(
                fileName: result.fileName,
                originalName: result.originalName,
                byteSize: result.byteSize,
                durationSeconds: result.durationSeconds
            )
        }
    }
}

enum QuickNoteVideoTransferError: LocalizedError {
    case tooLarge(Int)
    case tooLong(Double)

    var errorDescription: String? { userMessage }

    var userMessage: String {
        switch self {
        case .tooLarge(let size):
            return ImportLimitPolicy.genericTooLargeMessage(
                itemName: AppLocalization.string("quick_note_attachment_kind_video"), size: size, limit: QuickNoteVideoTransfer.maxVideoBytes
            )
        case .tooLong(let seconds):
            let minutes = Int(exactly: ceil(seconds / 60)) ?? Int.max
            return String(
                format: AppLocalization.string("import.videoTooLong"),
                Int64(minutes), Int64(QuickNoteVideoTransfer.maxDurationSeconds / 60)
            )
        }
    }
}
