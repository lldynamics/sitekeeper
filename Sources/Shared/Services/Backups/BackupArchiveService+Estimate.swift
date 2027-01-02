import Foundation

extension BackupArchiveService {
    static func estimateArchive(from snapshot: BackupSnapshot) -> BackupArchiveEstimate {
        var encodingError: String?
        let metadataBytes: Int
        do {
            metadataBytes = try encodeMetadata(snapshot.withoutEmbeddedFiles()).count
        } catch {
            recordBackupArchiveIssue(
                "backup.archive.estimate_metadata_encode_failed",
                error: error
            )
            encodingError = error.localizedDescription
            metadataBytes = 0
        }
        let (missingFiles, rawFilesBytes) = estimateFileSizes(from: snapshot)
        return BackupArchiveEstimate(
            encodingError: encodingError,
            metadataBytes: metadataBytes,
            rawFilesBytes: rawFilesBytes,
            missingFiles: missingFiles
        )
    }

    private static func estimateFileSizes(from snapshot: BackupSnapshot) -> ([String], Int) {
        var missingFiles: [String] = []
        var rawFilesBytes = 0
        collectFileSizes(
            paths: photoFileNames(from: snapshot),
            displayName: loc("照片"),
            typeKey: "photos",
            exists: PhotoStorage.exists(fileName:),
            size: PhotoStorage.fileSize(for:),
            missingFiles: &missingFiles,
            rawFilesBytes: &rawFilesBytes
        )
        collectFileSizes(
            paths: snapshot.projectDrawings.map(\.fileName),
            displayName: loc("图纸"),
            typeKey: "drawings",
            exists: DrawingStorage.exists(fileName:),
            size: DrawingStorage.fileSize(for:),
            missingFiles: &missingFiles,
            rawFilesBytes: &rawFilesBytes
        )
        collectFileSizes(
            paths: snapshot.projectDocuments.map(\.fileName),
            displayName: loc("项目资料"),
            typeKey: "project-documents",
            exists: ProjectDocumentStorage.exists(fileName:),
            size: ProjectDocumentStorage.fileSize(for:),
            missingFiles: &missingFiles,
            rawFilesBytes: &rawFilesBytes
        )
        collectFileSizes(
            paths: quickNoteAttachmentNames(from: snapshot),
            displayName: loc("随手记/工艺附件"),
            typeKey: "quick-note-attachments",
            exists: QuickNoteAttachmentStorage.exists(fileName:),
            size: QuickNoteAttachmentStorage.fileSize(for:),
            missingFiles: &missingFiles,
            rawFilesBytes: &rawFilesBytes
        )
        return (missingFiles, rawFilesBytes)
    }

    static func collectFileSizes(
        paths: [String],
        displayName: String,
        typeKey: String,
        exists: (String) -> Bool,
        size: (String) -> Int,
        missingFiles: inout [String],
        rawFilesBytes: inout Int
    ) {
        for group in attachmentNameGroups(paths) {
            guard let fileName = group.first(where: exists) else {
                let fileName = group[0]
                missingFiles.append("\(displayName) \(fileName)")
                recordBackupArchiveIssue(
                    "backup.archive.estimate_source_file_missing",
                    fileName: fileName,
                    type: typeKey
                )
                continue
            }
            rawFilesBytes += size(fileName)
        }
    }

    static func estimatedStepCount(from snapshot: BackupSnapshot) -> Int {
        var total = 3 // manifest + metadata + readme
        total += uniqueFileCount(photoFileNames(from: snapshot))
        total += uniqueFileCount(snapshot.projectDrawings.map(\.fileName))
        total += uniqueFileCount(snapshot.projectDocuments.map(\.fileName))
        total += uniqueFileCount(quickNoteAttachmentNames(from: snapshot))
        return max(total, 1)
    }

    static func uniqueFileCount(_ paths: [String]) -> Int {
        attachmentNameGroups(paths).count
    }

    static func attachmentNameGroups(_ paths: [String]) -> [[String]] {
        var groups: [[String]] = []
        var indices: [String: Int] = [:]
        for name in paths where !name.isEmpty {
            let key = AttachmentStoragePath.comparisonKey(name)
            if let index = indices[key] {
                if !groups[index].contains(where: { $0.utf8.elementsEqual(name.utf8) }) {
                    groups[index].append(name)
                }
            } else {
                indices[key] = groups.count
                groups.append([name])
            }
        }
        return groups
    }
}
