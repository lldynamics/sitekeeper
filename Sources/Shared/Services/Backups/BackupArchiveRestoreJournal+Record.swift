import Foundation
import os

extension BackupArchiveRestoreJournal {
    // A second DataStore can load while an attachment-only session is still
    // active. Recover once per launch, retrying if startup recovery failed.
    final class AttachmentRecovery: Sendable {
        private let startup = OSAllocatedUnfairLock(initialState: false)
        let storeURL: URL

        init(directory: URL) {
            storeURL = directory.appendingPathComponent("sitekeeper.json")
        }

        func recoverAtStartup() throws {
            try startup.withLock { completed in
                guard !completed else { return }
                try BackupArchiveRestoreJournal.recoverPending(storeURL: storeURL)
                completed = true
            }
        }
    }

    static let attachmentRecovery = AttachmentRecovery(
        directory: (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(".backup-attachment-sessions", isDirectory: true)
    )

    enum Family: String, Codable, CaseIterable {
        case photos, drawings, documents, attachments

        var stageDirectory: String {
            switch self {
            case .photos: "photos"
            case .drawings: "drawings"
            case .documents: "project-documents"
            case .attachments: "quick-note-attachments"
            }
        }

        func target(_ name: String) -> URL {
            switch self {
            case .photos: PhotoStorage.fileURL(for: name)
            case .drawings: DrawingStorage.fileURL(for: name)
            case .documents: ProjectDocumentStorage.fileURL(for: name)
            case .attachments: QuickNoteAttachmentStorage.fileURL(for: name)
            }
        }

        func destinations(_ policy: BackupEmbeddedFileRestorePolicy) -> [String: String]? {
            switch self {
            case .photos: policy.photoFileDestinations
            case .drawings: policy.drawingFileDestinations
            case .documents: policy.documentFileDestinations
            case .attachments: policy.quickNoteAttachmentFileDestinations
            }
        }
    }

    enum Phase: String, Codable { case prepared, filesCommitted, rollingBack, finished }
    struct Entry: Codable {
        let family: Family
        let source: String
        let destination: String
        let originalExisted: Bool
    }

    struct Record: Codable {
        let version: Int
        let hasMetadata: Bool
        let originalMetadataExisted: Bool
        var phase: Phase
        let entries: [Entry]
    }

    struct RecoveryPendingError: LocalizedError {
        let directory: URL
        let underlying: Error
        var errorDescription: String? {
            String(format: AppLocalization.string("备份恢复尚未完成，恢复包已保留在 %@。请重试读取。"), directory.path)
                + " " + underlying.localizedDescription
        }
    }

    enum FaultPoint: Equatable { case prepared, beforeReplace(Int), afterReplace(Int), filesCommitted, beforeRollback(Int), beforeFinalize, beforeCleanup, beforeJournal }
    typealias FaultInjector = (FaultPoint) throws -> Void
}
