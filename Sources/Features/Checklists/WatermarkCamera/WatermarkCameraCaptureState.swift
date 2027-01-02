import Foundation
import ImageIO
import UIKit

struct WatermarkCameraCaptureGenerationGate {
    private(set) var activeGeneration: UUID?

    mutating func begin() -> UUID {
        let generation = UUID()
        activeGeneration = generation
        return generation
    }

    func accepts(_ generation: UUID) -> Bool {
        activeGeneration == generation
    }

    mutating func invalidate() {
        activeGeneration = nil
    }
}

struct WatermarkCaptureBurst {
    enum Step: Equatable {
        case captureNext
        case complete
        case failed(String)
    }

    private let targetCount: Int
    private(set) var photoData: [Data] = []

    init(count: Int) {
        targetCount = min(5, max(1, count))
    }

    mutating func receive(_ data: Data?, error: String?) -> Step {
        if let error { return .failed(error) }
        guard let data, !data.isEmpty else { return .failed(AppLocalization.string("wm_camera_corrupted_photo_data_error")) }
        photoData.append(data)
        return photoData.count < targetCount ? .captureNext : .complete
    }
}

struct WatermarkCaptureLimits {
    private var attempts = 0

    mutating func nextDelay() -> TimeInterval? {
        guard attempts < 3 else { return nil }
        defer { attempts += 1 }
        return [0.5, 1, 2][attempts]
    }

    static func decodeEdge(count: Int) -> Int {
        min(4096, max(1, Int(sqrt(24_000_000 / Double(max(1, count))))))
    }
}

struct WatermarkCameraControls: Sendable {
    var zoom: CGFloat = 1
    var maximumZoom: CGFloat = 1
    var supportsFlash = false
    var supportsTorch = false
    var torchEnabled = false
    var isReady = false
    var message: String?
}

extension WatermarkCaptureLimits {
    static func decodePhotos(_ photoData: [Data]) -> [UIImage] {
        photoData.compactMap { data -> UIImage? in
            autoreleasepool {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: WatermarkCaptureLimits.decodeEdge(count: photoData.count)
                      ] as CFDictionary) else { return nil }
                return UIImage(cgImage: image)
            }
        }
    }
}

/// Reading the clear preview must never promote a staging draft or follow a link.
struct WatermarkDraftInventory: Equatable, Sendable {
    private(set) var entries = Set<String>()
    private(set) var unarchived = Set<String>()

    static func read(beside storeURL: URL) throws -> Self {
        let directory = WatermarkCameraDraftStorage.scopedDirectory(for: storeURL)
        let manager = FileManager.default
        var inventory = Self()
        for folder in [directory.deletingLastPathComponent(), directory] {
            do {
                let attributes = try manager.attributesOfItem(atPath: folder.path)
                guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileReadCorruptFile) }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return inventory
            }
        }
        for item in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where item.lastPathComponent != ".DS_Store" {
            inventory.entries.insert(item.lastPathComponent)
            if !isArchived(item) { inventory.unarchived.insert(item.lastPathComponent) }
        }
        return inventory
    }

    private static func isArchived(_ item: URL) -> Bool {
        let metadata = item.appendingPathComponent("metadata.json")
        guard let id = UUID(uuidString: item.lastPathComponent),
              let folder = try? FileManager.default.attributesOfItem(atPath: item.path),
              folder[.type] as? FileAttributeType == .typeDirectory,
              let attributes = try? FileManager.default.attributesOfItem(atPath: metadata.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue < 1_048_576,
              let data = try? Data(contentsOf: metadata),
              let record = try? JSONDecoder().decode(WatermarkCameraDraftRecord.self, from: data) else { return false }
        return record.version == 1 && record.id == id && record.archiveStatus == .completed
    }

    func verify(beside storeURL: URL) throws {
        guard try Self.read(beside: storeURL) == self else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("wm.clear.changed"))
        }
    }
}
