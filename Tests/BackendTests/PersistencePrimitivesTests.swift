import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("AtomicFileWriter")
struct AtomicFileWriterTests {
    @Test func writesNewFileWithPrivatePermissionsAndLeavesNoTempFiles() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let target = dir.path("store.json")

        try AtomicFileWriter.write(Data("hello".utf8), to: target)

        #expect(try Data(contentsOf: target) == Data("hello".utf8))
        let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(fileNames(in: dir.url) == ["store.json"])
    }

    @Test func replacesExistingContent() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let target = dir.path("store.json")

        try AtomicFileWriter.write(Data("first".utf8), to: target)
        try AtomicFileWriter.write(Data("second".utf8), to: target)

        #expect(try Data(contentsOf: target) == Data("second".utf8))
        #expect(fileNames(in: dir.url) == ["store.json"])
    }

    @Test func createsMissingParentDirectories() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let target = dir.path("a", "b", "store.json")

        try AtomicFileWriter.write(Data("x".utf8), to: target)

        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func failureLeavesOriginalUntouchedAndCleansTempFile() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let target = dir.path("store.json")
        try AtomicFileWriter.write(Data("original".utf8), to: target)

        // Make the directory read-only so creating the temp file fails.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.url.path)
        let error = capturedError { try AtomicFileWriter.write(Data("new".utf8), to: target) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.url.path)

        guard case .permissionDenied = error else {
            Issue.record("expected permissionDenied, got \(String(describing: error))")
            return
        }
        #expect(try Data(contentsOf: target) == Data("original".utf8))
        #expect(fileNames(in: dir.url) == ["store.json"])
    }

    @Test func renameFailureCleansTempFileAndKeepsTarget() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let target = dir.path("store.json")
        // A directory sits where the file should go, so rename(2) fails.
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

        let error = capturedError { try AtomicFileWriter.write(Data("x".utf8), to: target) }

        #expect(error != nil)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        #expect(fileNames(in: dir.url) == ["store.json"])
    }

    @Test func cleansOnlyLeftoverTempFiles() throws {
        let dir = try TempDir(); defer { dir.remove() }
        for name in [".store.json.tmp-ABC", ".prompts.json.tmp-123", "store.json", ".hidden"] {
            try Data("x".utf8).write(to: dir.path(name))
        }

        let removed = AtomicFileWriter.cleanLeftoverTempFiles(in: dir.url)

        #expect(removed == 2)
        #expect(fileNames(in: dir.url) == [".hidden", "store.json"])
    }
}

@Suite("StoreLock")
struct StoreLockTests {
    @Test func secondHolderIsRefusedUntilFirstReleases() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let lockURL = dir.path("studio.lock")

        var first = try StoreLock.tryAcquire(at: lockURL)
        #expect(first != nil)
        #expect(try StoreLock.tryAcquire(at: lockURL) == nil)

        first = nil
        let third = try StoreLock.tryAcquire(at: lockURL)
        #expect(third != nil)
    }
}

@Suite("Error mapping")
struct ErrorMappingTests {
    @Test func mapsPermissionErrors() {
        let url = URL(fileURLWithPath: "/tmp/x")
        #expect(StudioError.from(CocoaError(.fileWriteNoPermission), location: url) == .permissionDenied(location: url))
        #expect(StudioError.from(CocoaError(.fileReadNoPermission), location: url) == .permissionDenied(location: url))
        #expect(StudioError.from(POSIXError(.EACCES), location: url) == .permissionDenied(location: url))
    }

    @Test func mapsOtherErrorsToStorageUnavailableAndPassesStudioErrorsThrough() {
        if case .storageUnavailable = StudioError.from(CocoaError(.fileNoSuchFile)) {} else {
            Issue.record("expected storageUnavailable")
        }
        #expect(StudioError.from(StudioError.notFound) == .notFound)
    }
}
