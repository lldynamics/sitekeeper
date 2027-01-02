import Testing
import Foundation
import UIKit
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct DataStoreDeletionPolicyTests {
    @Test func throwingCleanupDeletesPhotoDrawingAndDocumentFiles() throws {
        let projectId = UUID()
        let photoFileName = "policy-photo-\(UUID().uuidString).png"

        let thumbnail = try PhotoStorage.validatedThumbnailFileURL(for: photoFileName)

        _ = try PhotoStorage.saveOrThrow(original: makePhotoPNG(), fileName: photoFileName)
        defer {
            if PhotoStorage.exists(fileName: photoFileName) || FileManager.default.fileExists(atPath: thumbnail.path) {
                PhotoStorage.delete(fileName: photoFileName)
            }
        }

        let drawing = try DrawingStorage.saveImportedDataOrThrow(
            data: Data([0x11, 0x22, 0x33]),
            sourceFileName: "policy-test.dwg",
            projectId: projectId
        )
        defer {
            if DrawingStorage.exists(fileName: drawing.fileName) {
                DrawingStorage.delete(fileName: drawing.fileName)
            }
        }

        let documentFileName = try ProjectDocumentStorage.saveDataOrThrow(
            data: Data([0x44, 0x55]),
            projectId: projectId,
            fileExtension: "txt"
        )
        defer {
            if ProjectDocumentStorage.exists(fileName: documentFileName) {
                ProjectDocumentStorage.delete(fileName: documentFileName)
            }
        }

        #expect(PhotoStorage.exists(fileName: photoFileName))
        #expect(FileManager.default.fileExists(atPath: thumbnail.path))
        #expect(DrawingStorage.exists(fileName: drawing.fileName))
        #expect(ProjectDocumentStorage.exists(fileName: documentFileName))

        try DataStoreDeferredFileCleanup.deletePhotoFilesOrThrow(
            [photoFileName],
            summary: "dataStoreDeletionPolicyTests.photo"
        )
        try DataStoreDeferredFileCleanup.deleteDrawingFilesOrThrow(
            [drawing.fileName],
            summary: "dataStoreDeletionPolicyTests.drawing"
        )
        try DataStoreDeferredFileCleanup.deleteProjectDocumentFilesOrThrow(
            [documentFileName],
            summary: "dataStoreDeletionPolicyTests.document"
        )

        #expect(!PhotoStorage.exists(fileName: photoFileName))
        #expect(!FileManager.default.fileExists(atPath: thumbnail.path))
        #expect(!DrawingStorage.exists(fileName: drawing.fileName))
        #expect(!ProjectDocumentStorage.exists(fileName: documentFileName))
    }

    private func makePhotoPNG() -> Data {
        let size = CGSize(width: 8, height: 8)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
