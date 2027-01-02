import UIKit

extension ProjectFileThumbnailToken {
    func loadImageAsync() async -> UIImage? {
        switch self {
        case .photo(let fileName):
            return await PhotoStorage.thumbnailAsync(for: fileName, maxPixelSize: 256)
        case .quickNote(let kind, let fileName):
            switch kind {
            case .photo, .drawing:
                return await QuickNoteAttachmentStorage.thumbnailAsync(for: fileName, maxPixelSize: 256)
            case .video:
                return await QuickNoteAttachmentStorage.videoThumbnail(for: fileName)
            case .audio, .file:
                return nil
            }
        }
    }
}
