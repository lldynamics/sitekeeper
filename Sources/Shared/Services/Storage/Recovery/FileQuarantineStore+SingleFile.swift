import Foundation

extension FileQuarantineStore {
    @discardableResult
    static func quarantine(
        fileAt sourceURL: URL,
        category: FileQuarantineCategory,
        originalFileName: String? = nil,
        retentionDays: Int? = nil
    ) throws -> Bool {
        transactionLock.lock()
        defer { transactionLock.unlock() }
        let manager = FileManager.default
        _ = try validatedOriginalURL(path: sourceURL.path,
            fileName: originalFileName ?? sourceURL.lastPathComponent, category: category)
        guard manager.fileExists(atPath: sourceURL.path) else { return false }
        let sourceCanonicalPath = canonicalPath(for: sourceURL)
        if exportProtection.leases.values.contains(where: { $0.contains(sourceCanonicalPath) }) {
            exportProtection.requests[sourceCanonicalPath] = DeferredQuarantine(
                sourceURL: sourceURL, category: category, originalFileName: originalFileName,
                retentionDays: retentionDays, identity: try FileIdentity(url: sourceURL), quarantineRoot: rootURL
            )
            return true
        }
        guard let rootURL else {
            throw FileStorageError.deleteFailed(originalFileName ?? sourceURL.lastPathComponent)
        }

        try AttachmentStoragePath.validateDirectory(rootURL)
        try manager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        _ = purgeExpiredEntries(now: Date())

        let resolvedOriginalFileName = originalFileName ?? sourceURL.lastPathComponent

        let now = Date()
        let effectiveRetentionDays = normalizedRetentionDays(retentionDays ?? configuredRetentionDays())
        let expiresAt = Calendar.current.date(byAdding: .day, value: effectiveRetentionDays, to: now)
            ?? now.addingTimeInterval(TimeInterval(effectiveRetentionDays * 24 * 60 * 60))

        let categoryDirectory = rootURL.appendingPathComponent(category.rawValue, isDirectory: true)
        let trashedFileName = quarantineLeaf(resolvedOriginalFileName)
        let destinationURL = try AttachmentStoragePath.fileURL(for: trashedFileName, in: categoryDirectory)
        let relativePath = category.rawValue + "/" + trashedFileName

        try manager.createDirectory(at: categoryDirectory, withIntermediateDirectories: true)
        try manager.moveItem(at: sourceURL, to: destinationURL)

        let entry = FileQuarantineEntry(
            id: UUID(),
            category: category,
            originalPath: sourceURL.path,
            originalFileName: resolvedOriginalFileName,
            quarantinedRelativePath: relativePath,
            createdAt: now,
            expiresAt: expiresAt
        )

        defer { invalidateCache(for: entry) }
        try recordQuarantinedEntry(entry, sourceURL: sourceURL, destinationURL: destinationURL)

        return true
    }

    private static func recordQuarantinedEntry(_ entry: FileQuarantineEntry, sourceURL: URL, destinationURL: URL) throws {
        let manager = FileManager.default
        do {
            var manifest = try loadManifest()
            manifest.entries.append(entry)
            try saveManifest(manifest)
        } catch {
            // 回滚，避免“文件被移走但清单丢失”的隐性数据风险。
            try? manager.createDirectory(
                at: sourceURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if manager.fileExists(atPath: destinationURL.path) {
                try? manager.moveItem(at: destinationURL, to: sourceURL)
            }
            StorageIssueLog.recordEvent(
                "quarantine.manifest_write_failed",
                category: .fileStorage,
                details: [
                    "category": entry.category.rawValue,
                    "file": entry.originalFileName
                ],
                error: error
            )
            throw FileStorageError.deleteFailed(entry.originalFileName)
        }
    }

    static func quarantineLeaf(_ original: String) -> String {
        let prefix = UUID().uuidString
        return original.utf8.count > 218 ? prefix : "\(prefix)-\(original)"
    }
}
