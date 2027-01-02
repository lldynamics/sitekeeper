import CoreFoundation
import Foundation

/// Checks the index and the local headers ZIPFoundation retains before opening the archive.
enum ZipArchiveEnvelope {
    static func withinCompressionBudget(expanded: UInt64, compressed: UInt64) -> Bool {
        expanded <= 64 * 1024 * 1024 || (expanded - 1) / 512 < compressed
    }

    private static let maximumDirectoryBytes: UInt64 = 32 * 1024 * 1024
    private static let maximumLocalHeaderBytes: UInt64 = 32 * 1024 * 1024
    private static let maximum32 = UInt64(UInt32.max)
    private typealias ZIPError = SimpleZipArchiveReader.ZipReadError

    private struct Directory {
        let offset: UInt64
        let size: UInt64
        let end: UInt64
        let count: UInt64
    }

    struct EntryMetadata {
        let checksum: UInt64
        let compressed: UInt64
        let expanded: UInt64
    }

    static func entryCount(
        at url: URL, maximumEntries: Int = BackupArchiveLimits.backup.maximumEntryCount,
        maximumEntryBytes: UInt64 = BackupArchiveLimits.backup.maximumEntryBytes,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> UInt64 {
        let entries = try validatedIndex(at: url, maximumEntries: maximumEntries,
            maximumEntryBytes: maximumEntryBytes, shouldCancel: shouldCancel)
        return UInt64(entries.count)
    }

    static func validatedIndex(
        at url: URL, maximumEntries: Int, maximumEntryBytes: UInt64, shouldCancel: (() -> Bool)?
    ) throws -> [EntryMetadata] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size >= 22 else { throw ZIPError.invalidArchive }

        let tailSize = Int(min(size, 22 + UInt64(UInt16.max)))
        let tail = try read(file, at: size - UInt64(tailSize), length: tailSize)
        // Use the same last end signature as ZIPFoundation and reject ambiguity.
        guard let end = stride(from: tail.count - 22, through: 0, by: -1)
            .first(where: { number(tail, at: $0, bytes: 4) == 0x06054b50 }),
            end + 22 + Int(number(tail, at: end + 20, bytes: 2)) == tail.count,
            number(tail, at: end + 4, bytes: 2) == 0,
            number(tail, at: end + 6, bytes: 2) == 0 else { throw ZIPError.invalidArchive }
        let endOffset = size - UInt64(tail.count - end)
        let count = number(tail, at: end + 10, bytes: 2)
        guard count == number(tail, at: end + 8, bytes: 2) else { throw ZIPError.invalidArchive }

        let ordinary = Directory(offset: number(tail, at: end + 16, bytes: 4),
                                 size: number(tail, at: end + 12, bytes: 4), end: endOffset, count: count)
        let directory = try zip64Directory(file, ordinary: ordinary) ?? ordinary
        guard directory.offset <= directory.end, directory.end - directory.offset == directory.size else {
            throw ZIPError.invalidArchive
        }
        guard directory.size <= maximumDirectoryBytes, directory.count <= UInt64(max(maximumEntries, 0)) else {
            throw limitError
        }
        return try checkHeaders(file, directory: directory, maximumEntryBytes: maximumEntryBytes, shouldCancel: shouldCancel)
    }

    private static func zip64Directory(_ file: FileHandle, ordinary: Directory) throws -> Directory? {
        let endOffset = ordinary.end
        guard endOffset >= 20 else { return nil }
        let locator = try read(file, at: endOffset - 20, length: 20)
        guard number(locator, at: 0, bytes: 4) == 0x07064b50 else { return nil }
        let offset = number(locator, at: 8, bytes: 8)
        guard endOffset >= 76, offset <= endOffset - 76,
              number(locator, at: 4, bytes: 4) == 0, number(locator, at: 16, bytes: 4) == 1 else {
            throw ZIPError.invalidArchive
        }
        let record = try read(file, at: offset, length: 56)
        let length = number(record, at: 4, bytes: 8)
        guard number(record, at: 0, bytes: 4) == 0x06064b50,
              length == endOffset - 32 - offset,
              number(record, at: 16, bytes: 4) == 0, number(record, at: 20, bytes: 4) == 0,
              number(record, at: 24, bytes: 8) == number(record, at: 32, bytes: 8) else {
            throw ZIPError.invalidArchive
        }
        let directory = Directory(offset: number(record, at: 48, bytes: 8), size: number(record, at: 40, bytes: 8),
                                  end: offset, count: number(record, at: 32, bytes: 8))
        if length > 44 {
            // The pinned ZIPFoundation reads ZIP64 only at the fixed position.
            // Its ordinary record fallback must describe this same directory.
            let probe = try read(file, at: endOffset - 76, length: 4)
            guard number(probe, at: 0, bytes: 4) != 0x06064b50,
                  ordinary.offset == directory.offset, ordinary.size == directory.size,
                  ordinary.count == directory.count else { throw ZIPError.invalidArchive }
        }
        return directory
    }

    private static func checkHeaders(
        _ file: FileHandle, directory: Directory, maximumEntryBytes: UInt64, shouldCancel: (() -> Bool)?
    ) throws -> [EntryMetadata] {
        var metadata: [EntryMetadata] = []
        var cursor = directory.offset
        var remaining = maximumLocalHeaderBytes
        var localOffsets = Set<UInt64>()
        var occupied: [Range<UInt64>] = []
        var totalCompressed: UInt64 = 0
        var totalExpanded: UInt64 = 0
        for _ in 0..<directory.count {
            if shouldCancel?() == true { throw ZIPError.cancelled }
            guard directory.end - cursor >= 46 else { throw ZIPError.invalidArchive }
            let header = try read(file, at: cursor, length: 46)
            let disk = number(header, at: 34, bytes: 2)
            guard number(header, at: 0, bytes: 4) == 0x02014b50,
                  disk == 0 || disk == UInt64(UInt16.max) else { throw ZIPError.invalidArchive }
            let nameSize = number(header, at: 28, bytes: 2)
            let extraSize = number(header, at: 30, bytes: 2)
            let fullSize = 46 + nameSize + extraSize + number(header, at: 32, bytes: 2)
            guard fullSize <= directory.end - cursor else { throw ZIPError.invalidArchive }

            // Resolve the same three values that the library uses before it yields an Entry.
            var fields = [24, 20, 42].map { number(header, at: $0, bytes: 4) }
            let zip64 = fields.contains(maximum32) || disk == UInt64(UInt16.max)
            if zip64 {
                let extra = try read(file, at: cursor + 46 + nameSize, length: Int(extraSize))
                try resolveZip64Fields(extra, fields: &fields, hasDisk: disk == UInt64(UInt16.max))
            }
            let entry = EntryMetadata(checksum: number(header, at: 16, bytes: 4), compressed: fields[1], expanded: fields[0])
            try validateBudget(file, cursor: cursor, header: header, entry: entry, maximumEntryBytes: maximumEntryBytes)
            let offset = fields[2]
            guard UInt64.max - totalCompressed >= entry.compressed, UInt64.max - totalExpanded >= entry.expanded else {
                throw ZIPError.invalidArchive
            }
            totalCompressed += entry.compressed
            totalExpanded += entry.expanded
            guard offset <= directory.offset, directory.offset - offset >= 30,
                  localOffsets.insert(offset).inserted else { throw ZIPError.invalidArchive }
            var region = try validatedLocalEntry(
                file, directory: directory, cursor: cursor, header: header, fields: fields, remaining: &remaining
            )
            if header[8] & 0x08 != 0 {
                region = try includingDescriptor(file, region: region, limit: directory.offset,
                    zip64: zip64 || header[6] >= 45, expected: entry)
            }
            metadata.append(entry)
            occupied.append(region)
            cursor += fullSize
        }
        try validateRegions(occupied, expanded: totalExpanded, compressed: totalCompressed)
        guard cursor == directory.end else { throw ZIPError.invalidArchive }
        return metadata
    }

    private static func validateBudget(
        _ file: FileHandle, cursor: UInt64, header: Data, entry: EntryMetadata, maximumEntryBytes: UInt64
    ) throws {
        guard entry.compressed <= maximumEntryBytes, entry.expanded <= maximumEntryBytes,
              withinCompressionBudget(expanded: entry.expanded, compressed: entry.compressed) else {
            let name = try read(file, at: cursor + 46, length: Int(number(header, at: 28, bytes: 2)))
            let utf8 = number(header, at: 8, bytes: 2) & 0x0800 != 0
            let encoding = utf8 ? String.Encoding.utf8 : String.Encoding(rawValue:
                CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))
            throw ZIPError.limitExceeded(String(data: name, encoding: encoding) ?? String(decoding: name, as: UTF8.self))
        }
    }

    // ZIPFoundation gives the optional descriptor precedence over the central
    // directory. Reserve its full span and require both sources to agree.
    private static func includingDescriptor(
        _ file: FileHandle, region: Range<UInt64>, limit: UInt64, zip64: Bool, expected: EntryMetadata
    ) throws -> Range<UInt64> {
        let width = zip64 ? 8 : 4
        let size = 4 + 2 * width
        let remaining = limit - region.upperBound
        guard remaining >= UInt64(size) else { throw ZIPError.invalidArchive }
        let data = try read(file, at: region.upperBound, length: Int(min(UInt64(size + 4), remaining)))
        let start = number(data, at: 0, bytes: 4) == 0x08074b50 ? 4 : 0
        guard data.count >= start + size,
              number(data, at: start, bytes: 4) == expected.checksum,
              number(data, at: start + 4, bytes: width) == expected.compressed,
              number(data, at: start + 4 + width, bytes: width) == expected.expanded else {
            throw ZIPError.invalidArchive
        }
        return region.lowerBound..<(region.upperBound + UInt64(start + size))
    }

    private static func validateRegions(
        _ occupied: [Range<UInt64>], expanded totalExpanded: UInt64, compressed totalCompressed: UInt64
    ) throws {
        guard withinCompressionBudget(expanded: totalExpanded, compressed: totalCompressed) else {
            throw ZIPError.limitExceeded("ZIP")
        }
        var previousEnd: UInt64 = 0
        for region in occupied.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard previousEnd <= region.lowerBound else { throw ZIPError.invalidArchive }
            previousEnd = region.upperBound
        }
    }

    private static func validatedLocalEntry(
        _ file: FileHandle, directory: Directory, cursor: UInt64, header: Data, fields: [UInt64], remaining: inout UInt64
    ) throws -> Range<UInt64> {
        let nameSize = number(header, at: 28, bytes: 2)
        let uncompressedSize = fields[0]
        let compressedSize = fields[1]
        let offset = fields[2]
        let local = try read(file, at: offset, length: 30)
        let method = number(header, at: 10, bytes: 2)
        let flags = number(header, at: 8, bytes: 2)
        guard flags & 1 == 0, method == 0 || method == 8,
              method != 0 || compressedSize == uncompressedSize,
              number(local, at: 6, bytes: 2) == flags,
              number(local, at: 26, bytes: 2) == nameSize,
              number(local, at: 0, bytes: 4) == 0x04034b50,
              number(local, at: 8, bytes: 2) == method else { throw ZIPError.invalidArchive }
        let localBytes = 30 + number(local, at: 26, bytes: 2) + number(local, at: 28, bytes: 2)
        guard localBytes <= directory.offset - offset else { throw ZIPError.invalidArchive }
        // ZIPFoundation adds the payload size to this offset while looking up a
        // data descriptor. Bound the range before that iterator performs arithmetic.
        let sizeIndex = method == 0 ? 0 : 1
        let rawSize = number(header, at: method == 0 ? 24 : 20, bytes: 4)
        let payloadSize = fields[sizeIndex] == 0 && rawSize == maximum32 ? rawSize : fields[sizeIndex]
        guard payloadSize <= directory.offset - offset - localBytes else { throw ZIPError.invalidArchive }
        let centralName = try read(file, at: cursor + 46, length: Int(nameSize))
        guard try read(file, at: offset + 30, length: Int(nameSize)) == centralName else { throw ZIPError.invalidArchive }
        let end = offset + localBytes + payloadSize
        guard localBytes <= remaining else { throw limitError }
        remaining -= localBytes
        return offset..<end
    }

    private static func resolveZip64Fields(_ extra: Data, fields: inout [UInt64], hasDisk: Bool) throws {
        var cursor = 0
        while extra.count - cursor >= 4 {
            let field = number(extra, at: cursor, bytes: 2)
            let length = Int(number(extra, at: cursor + 2, bytes: 2))
            cursor += 4
            guard length <= extra.count - cursor else { break }
            if field == 1 {
                let indexes = fields.indices.filter { fields[$0] == maximum32 }
                let diskPosition = indexes.count * 8
                guard length == diskPosition + (hasDisk ? 4 : 0),
                      !hasDisk || number(extra, at: cursor + diskPosition, bytes: 4) == 0 else { break }
                for (position, index) in indexes.enumerated() {
                    let value = number(extra, at: cursor + position * 8, bytes: 8)
                    // Its offset accessor falls back to the ordinary sentinel for zero.
                    guard index != 2 || value > 0 else { throw ZIPError.invalidArchive }
                    fields[index] = value
                }
                return
            }
            cursor += length
        }
        throw ZIPError.invalidArchive
    }

    private static var limitError: ZIPError { .limitExceeded(AppLocalization.string("文件数量过多")) }

    private static func read(_ file: FileHandle, at offset: UInt64, length: Int) throws -> Data {
        try file.seek(toOffset: offset)
        let data = try file.read(upToCount: length) ?? Data()
        guard data.count == length else { throw ZIPError.invalidArchive }
        return data
    }

    private static func number(_ data: Data, at offset: Int, bytes: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<bytes { value |= UInt64(data[offset + index]) << (index * 8) }
        return value
    }
}
