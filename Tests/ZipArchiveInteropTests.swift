import Foundation
import Testing
@testable import sitekeeper

struct ZipArchiveInteropTests {
    @Test func compressionBudgetAppliesToTheWholeArchiveWithoutOverflow() {
        let small: UInt64 = 32 * 1024 * 1024
        #expect(ZipArchiveEnvelope.withinCompressionBudget(expanded: small, compressed: 1))
        #expect(!ZipArchiveEnvelope.withinCompressionBudget(expanded: 3 * small, compressed: 3))
        #expect(ZipArchiveEnvelope.withinCompressionBudget(expanded: 3 * small, compressed: 3 * small / 512))
        #expect(!ZipArchiveEnvelope.withinCompressionBudget(expanded: UInt64.max, compressed: 0))
    }

    @Test(arguments: [false, true], [false, true])
    func streamDescriptorsMustMatchTheCentralDirectory(zip64: Bool, signed: Bool) throws {
        var archive = ZipInteropFixtures.stored
        let central = try #require(archive.range(of: Data([0x50, 0x4B, 0x01, 0x02]))?.lowerBound)
        archive[6] |= 8
        archive[central + 8] |= 8
        if zip64 {
            archive[4] = 45
            archive[central + 6] = 45
        }
        let crc = Data(archive[14..<18])
        let width = zip64 ? 8 : 4
        let size = Data([9]) + Data(repeating: 0, count: width - 1)
        let signature = signed ? Data([0x50, 0x4B, 0x07, 0x08]) : Data()
        let descriptor = signature + crc + size + size
        archive.replaceSubrange(14..<26, with: Data(repeating: 0, count: 12))
        archive.insert(contentsOf: descriptor, at: central)
        archive[archive.count - 6] = UInt8(central + descriptor.count)
        let entries = try SimpleZipArchiveReader.read(archive)
        #expect(entries.map(\.data) == [Data("123456789".utf8)])

        let offset = central + signature.count
        for field in [offset, offset + 4, offset + 4 + width] {
            var inconsistent = archive
            inconsistent[field] ^= 1
            try assertRejectedBeforeReading(inconsistent)
        }
        archive.remove(at: central + descriptor.count - 1)
        archive[archive.count - 6] -= 1
        try assertRejectedBeforeReading(archive)
    }

    private func assertRejectedBeforeReading(_ data: Data) throws {
        let url = try archiveURL(data)
        defer { try? FileManager.default.removeItem(at: url) }
        var called = false
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try SimpleZipArchiveReader.scan(fileURL: url) { _, _, _ in called = true }
        }
        #expect(!called)
    }

    @Test(arguments: ["manifest.json", "data/backup.json"])
    func rejectsAmbiguousControlPathsBeforeCallbacks(path: String) throws {
        let url = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "control-path")
        defer { try? FileManager.default.removeItem(at: url) }
        var writer = try StreamingZipArchiveWriter(fileURL: url)
        try writer.addFile(path: path, data: Data())
        try writer.addFile(path: path.uppercased(), data: Data())
        _ = try writer.finish()
        var called = false
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try SimpleZipArchiveReader.scan(fileURL: url) { _, _, _ in called = true }
        }
        #expect(!called)
    }

    @Test func pythonStoredDeflatedAndZIP64ArchivesRoundTrip() throws {
        for data in [ZipInteropFixtures.stored, ZipInteropFixtures.zip64] {
            let entries = try SimpleZipArchiveReader.read(data)
            #expect(entries.map(\.path) == ["资料/读我.txt"])
            #expect(entries.map(\.data) == [Data("123456789".utf8)])
        }
        let entries = try SimpleZipArchiveReader.read(ZipInteropFixtures.deflated)
        #expect(entries.first?.data == Data(repeating: 65, count: 1_048_576))
    }

    @Test(arguments: [false, true])
    func zip64WithOrdinaryNonSaturatedEndFieldsIsAccepted(hasExtensibleData: Bool) throws {
        var archive = ZipInteropFixtures.zip64
        // Some compliant writers emit ZIP64 records for small archives without
        // replacing the ordinary end record's representable values with sentinels.
        let end = archive.count - 22
        let zip64 = end - 76
        let count = Data(archive[(zip64 + 32)..<(zip64 + 34)])
        let size = Data(archive[(zip64 + 40)..<(zip64 + 44)])
        let offset = Data(archive[(zip64 + 48)..<(zip64 + 52)])
        archive.replaceSubrange((end + 8)..<(end + 10), with: count)
        archive.replaceSubrange((end + 10)..<(end + 12), with: count)
        archive.replaceSubrange((end + 12)..<(end + 16), with: size)
        archive.replaceSubrange((end + 16)..<(end + 20), with: offset)
        if hasExtensibleData {
            let extensionRecord: [UInt8] = [0xfe, 0xff, 0, 0, 0, 0]
            archive[zip64 + 4] = UInt8(44 + extensionRecord.count)
            archive.insert(contentsOf: extensionRecord, at: zip64 + 56)
        }
        let entries = try SimpleZipArchiveReader.read(archive)
        #expect(entries.map(\.data) == [Data("123456789".utf8)])
    }

    @Test func payloadRangeIsCheckedWithTheCallerBudgetBeforeIteration() throws {
        let url = try archiveURL(ZipInteropFixtures.stored)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try ZipArchiveEnvelope.entryCount(at: url, maximumEntryBytes: 9) == 1)
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try ZipArchiveEnvelope.entryCount(at: url, maximumEntryBytes: 8)
        }
    }

    @Test func fixedHistoricalBackupRetainsMetadataAndOriginalAttachment() throws {
        let data = try #require(Data(
            base64Encoded: LegacyBackupZipFixtureData.fixedLegacyBackupZipFixtureBase64,
            options: .ignoreUnknownCharacters
        ))
        let entries = try SimpleZipArchiveReader.read(data)
        #expect(entries.contains(where: { $0.path == "data/backup.json" }))
        #expect(entries.first(where: { $0.path.hasSuffix("legacy-fixture-note.bin") })?.data == Data("SK-LEGACY".utf8))
    }

    @Test func traversalDuplicatesAndSymlinksAreRejectedBeforeCallbacks() throws {
        for data in [ZipInteropFixtures.traversal, ZipInteropFixtures.duplicate, ZipInteropFixtures.symlink] {
            let url = try archiveURL(data)
            defer { try? FileManager.default.removeItem(at: url) }
            var called = false
            #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
                try SimpleZipArchiveReader.scan(fileURL: url) { _, _, _ in called = true }
            }
            #expect(!called)
        }
    }

    @Test func malformedIndexCannotSilentlyBecomeAPartialRestore() throws {
        var data = ZipInteropFixtures.stored
        // Claim two entries in a central directory that contains one.
        data[data.count - 14] = 2
        data[data.count - 12] = 2
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) { try SimpleZipArchiveReader.read(data) }
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) { try SimpleZipArchiveReader.read(Data(data.dropLast(5))) }
    }

    @Test func compressedPayloadCannotExceedAdvertisedBudget() throws {
        let url = try archiveURL(ZipInteropFixtures.deflated)
        defer { try? FileManager.default.removeItem(at: url) }
        let limits = BackupArchiveLimits(maximumEntryBytes: 1024, maximumTotalBytes: 2048, maximumEntryCount: 10)
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try SimpleZipArchiveReader.scan(fileURL: url, limits: limits) { _, _, _ in Issue.record("Oversized entry reached callback") }
        }
        // Lie about the decoded size in the central header; bound actual consumer output too.
        var forged = ZipInteropFixtures.deflated
        let central = try #require(forged.range(of: Data([0x50, 0x4B, 0x01, 0x02])))
        forged.replaceSubrange((central.lowerBound + 24)..<(central.lowerBound + 28), with: [1, 0, 0, 0])
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) { try SimpleZipArchiveReader.read(forged) }
    }

    @Test func cancellationAndCRCFailureKeepExistingDestination() throws {
        var corrupt = ZipInteropFixtures.stored
        let nameLength = Int(corrupt[26]) | (Int(corrupt[27]) << 8)
        corrupt[30 + nameLength] ^= 0xFF
        let url = try archiveURL(corrupt)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let original = Data("keep destination".utf8)
        try original.write(to: destination)
        defer { try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: destination) }
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try SimpleZipArchiveReader.scan(fileURL: url) { _, _, write in try write(destination) }
        }
        #expect(try Data(contentsOf: destination) == original)
        #expect(throws: SimpleZipArchiveReader.ZipReadError.self) {
            try SimpleZipArchiveReader.scan(fileURL: url, shouldCancel: { true }) { _, _, _ in Issue.record("Cancelled scan reached callback") }
        }
    }

    @Test func streamedFileAndUTF8NameSurviveWriterAndReader() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "interop-write")
        let data = Data(repeating: 0xA5, count: 600_001)
        try data.write(to: source)
        defer { try? FileManager.default.removeItem(at: source)
        try? FileManager.default.removeItem(at: output) }
        var writer = try StreamingZipArchiveWriter(fileURL: output, limits: .backup)
        try writer.addFile(path: "项目/照片.bin", sourceFileURL: source)
        try writer.addFile(path: "empty", data: Data())
        _ = try writer.finish()
        let entries = try SimpleZipArchiveReader.read(Data(contentsOf: output))
        #expect(entries.map(\.path) == ["项目/照片.bin", "empty"])
        #expect(entries.map(\.data) == [data, Data()])
        #expect(throws: StreamingZipArchiveWriterError.self) { try writer.addFile(path: "closed", data: Data()) }
    }

    #if os(macOS)
    @Test func systemUnzipAcceptsLibraryWriterOutput() throws {
        let output = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "system-unzip")
        defer { try? FileManager.default.removeItem(at: output) }
        var writer = try StreamingZipArchiveWriter(fileURL: output)
        try writer.addFile(path: "项目/说明.txt", data: Data("independent ZIP compatibility".utf8))
        try writer.addFile(path: "empty", data: Data())
        _ = try writer.finish()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-t", output.path]
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        try process.run()
        let diagnostic = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "System unzip rejected archive: \(String(decoding: diagnostic, as: UTF8.self))")
    }
    #endif

    private func archiveURL(_ data: Data) throws -> URL {
        let url = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "interop-fixture")
        try data.write(to: url)
        return url
    }
}

// Generated independently with Python zipfile; ZIP64 end records follow PKWARE APPNOTE.
private enum ZipInteropFixtures {
    static let stored = Data(base64Encoded: "UEsDBBQAAAgAAHiVWF0mOfTLCQAAAAkAAAARAAAA6LWE5paZL+ivu+aIkS50eHQxMjM0NTY3ODlQSwECFAMUAAAIAAB4lVhdJjn0ywkAAAAJAAAAEQAAAAAAAAAAAAAAgAEAAAAA6LWE5paZL+ivu+aIkS50eHRQSwUGAAAAAAEAAQA/AAAAOAAAAAAA")!
    static let deflated = Data(base64Encoded: "UEsDBBQAAAgIAHiVWF3JvvaBCgQAAAAAEAARAAAA6LWE5paZL+ivu+aIkS50eHTtwTEBAAAAwqBs61/KEL5AAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB8BlBLAQIUAxQAAAgIAHiVWF3JvvaBCgQAAAAAEAARAAAAAAAAAAAAAACAAQAAAADotYTmlpkv6K+75oiRLnR4dFBLBQYAAAAAAQABAD8AAAA5BAAAAAA=")!
    static let zip64 = Data(base64Encoded: "UEsDBBQAAAgAAHiVWF0mOfTLCQAAAAkAAAARAAAA6LWE5paZL+ivu+aIkS50eHQxMjM0NTY3ODlQSwECFAMUAAAIAAB4lVhdJjn0ywkAAAAJAAAAEQAAAAAAAAAAAAAAgAEAAAAA6LWE5paZL+ivu+aIkS50eHRQSwYGLAAAAAAAAAAtAC0AAAAAAAAAAAABAAAAAAAAAAEAAAAAAAAAPwAAAAAAAAA4AAAAAAAAAFBLBgcAAAAAdwAAAAAAAAABAAAAUEsFBgAAAAD///////////////8AAA==")!
    static let symlink = Data(base64Encoded: "UEsDBBQAAAAAAAAAIQBASv+xDQAAAA0AAAAEAAAAbGluay4uLy4uL291dHNpZGVQSwECFAMUAAAAAAAAACEAQEr/sQ0AAAANAAAABAAAAAAAAAAAAAAA/6EAAAAAbGlua1BLBQYAAAAAAQABADIAAAAvAAAAAAA=")!
    static let traversal = Data(base64Encoded: "UEsDBBQAAAAAAHiVWF0mOfTLCQAAAAkAAAANAAAALi4vZXNjYXBlLnR4dDEyMzQ1Njc4OVBLAQIUAxQAAAAAAHiVWF0mOfTLCQAAAAkAAAANAAAAAAAAAAAAAACAAQAAAAAuLi9lc2NhcGUudHh0UEsFBgAAAAABAAEAOwAAADQAAAAAAA==")!
    static let duplicate = Data(base64Encoded: "UEsDBBQAAAAAAHiVWF1DvrfoAQAAAAEAAAAIAAAAc2FtZS50eHRhUEsDBBQAAAAAAHiVWF35775xAQAAAAEAAAAIAAAAc2FtZS50eHRiUEsBAhQDFAAAAAAAeJVYXUO+t+gBAAAAAQAAAAgAAAAAAAAAAAAAAIABAAAAAHNhbWUudHh0UEsBAhQDFAAAAAAAeJVYXfnvvnEBAAAAAQAAAAgAAAAAAAAAAAAAAIABJwAAAHNhbWUudHh0UEsFBgAAAAACAAIAbAAAAE4AAAAAAA==")!
}
