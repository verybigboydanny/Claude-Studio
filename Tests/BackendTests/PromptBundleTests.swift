import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

private func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    var env = ProcessInfo.processInfo.environment
    env["LC_ALL"] = "en_US.UTF-8"
    process.environment = env
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try? process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

@Suite("ZIP and skill writer")
struct SkillWriterTests {
    @Test func crc32MatchesTheStandardCheckValue() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(CRC32.checksum(Data()) == 0)
    }

    @Test func archiveIsAValidZipThatUnzipCanReadBack() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let archive = try ZipArchiveWriter.archive([
            .init(path: "folder/", data: Data()),
            .init(path: "folder/a.txt", data: Data("héllo\nworld".utf8)),
            .init(path: "folder/ünï.md", data: Data("x".utf8)),
        ])
        let zipURL = dir.path("test.zip")
        try archive.write(to: zipURL)

        let test = run("/usr/bin/unzip", ["-t", zipURL.path])
        #expect(test.status == 0, "\(test.output)")
        let content = run("/usr/bin/unzip", ["-p", zipURL.path, "folder/a.txt"])
        #expect(content.output == "héllo\nworld")
        let listing = run("/usr/bin/unzip", ["-Z1", zipURL.path])
        #expect(listing.output.split(separator: "\n").map(String.init) == ["folder/", "folder/a.txt", "folder/ünï.md"])
    }

    @Test func sameInputProducesTheSameBytes() throws {
        let entries: [ZipArchiveWriter.ArchiveEntry] = [.init(path: "a/", data: Data()), .init(path: "a/b.txt", data: Data("x".utf8))]
        #expect(try ZipArchiveWriter.archive(entries) == ZipArchiveWriter.archive(entries))
    }

    @Test func skillSpecValidation() throws {
        func nameError(_ name: String, _ description: String = "Use for notes.") -> StudioError? {
            capturedError { _ = try SkillBundleWriter.validated(SkillSpec(name: name, description: description)) }
        }
        #expect(try SkillBundleWriter.validated(SkillSpec(name: "  my-prompts-2 ", description: " Use when writing. ")) == SkillSpec(name: "my-prompts-2", description: "Use when writing."))
        #expect(nameError("") == .invalidName(reason: .empty))
        #expect(nameError("Upper") == .invalidName(reason: .forbiddenCharacters))
        #expect(nameError("has space") == .invalidName(reason: .forbiddenCharacters))
        #expect(nameError("-lead") == .invalidName(reason: .forbiddenCharacters))
        #expect(nameError("trail-") == .invalidName(reason: .forbiddenCharacters))
        #expect(nameError("dou--ble") == .invalidName(reason: .forbiddenCharacters))
        #expect(nameError("my-claude-notes") == .invalidName(reason: .forbiddenCharacters))
        #expect(nameError("anthropic-tools") == .invalidName(reason: .forbiddenCharacters))
        #expect(nameError(String(repeating: "a", count: 65)) == .invalidName(reason: .tooLong(max: 64)))
        #expect(nameError("ok", "  ") == .invalidName(reason: .empty))
        #expect(nameError("ok", String(repeating: "d", count: 1_025)) == .invalidName(reason: .tooLong(max: 1_024)))
        #expect(nameError("ok", "has <tag>") == .invalidName(reason: .forbiddenCharacters))
        #expect(nameError(String(repeating: "a", count: 64), String(repeating: "d", count: 1_024)) == nil)
    }

    @Test func yamlQuotingEscapesEverythingRisky() {
        #expect(SkillBundleWriter.yamlQuoted("plain") == "\"plain\"")
        #expect(SkillBundleWriter.yamlQuoted("a \"quote\" and \\ slash") == "\"a \\\"quote\\\" and \\\\ slash\"")
        #expect(SkillBundleWriter.yamlQuoted("line1\nline2\ttab") == "\"line1\\nline2\\ttab\"")
        #expect(SkillBundleWriter.yamlQuoted("bell\u{7}") == "\"bell\\u0007\"")
        #expect(SkillBundleWriter.yamlQuoted("colon: #hash - dash") == "\"colon: #hash - dash\"")
    }

    @Test func skillMarkdownHasFrontMatterAndTitledSections() {
        let prompts = [
            Prompt(id: PromptID(rawValue: "1"), scope: .global, title: "First", summary: "About first", category: nil, body: "Body one\nline two",
                   createdAt: Date(), modifiedAt: Date(), revision: Revision(rawValue: "r")),
            Prompt(id: PromptID(rawValue: "2"), scope: .global, title: "Second", summary: "", category: nil, body: "Body two",
                   createdAt: Date(), modifiedAt: Date(), revision: Revision(rawValue: "r")),
        ]

        let text = SkillBundleWriter.skillMarkdown(spec: SkillSpec(name: "my-skill", description: "Use when \"writing\"."), prompts: prompts)

        #expect(text == """
        ---
        name: my-skill
        description: "Use when \\"writing\\"."
        ---

        ## First

        About first

        Body one
        line two

        ## Second

        Body two

        """)
    }
}

@Suite("Prompt bundles and skill export")
struct PromptBundleTests {
    private let alpha = PromptScope.profile(ProfileID(rawValue: "alpha"))

    private func makeService(_ dir: TempDir) throws -> (PromptManagementService, StudioStorage, ManualClock) {
        let clock = ManualClock()
        let storage = try StudioStorage(paths: dir.studioPaths, clock: clock)
        let directory = FakeProfileDirectory(existing: ["alpha"], names: ["alpha": "Work"])
        return (PromptManagementService(storage: storage, profiles: directory, clock: clock), storage, clock)
    }

    private func write(_ json: String, to url: URL) throws { try Data(json.utf8).write(to: url) }

    // MARK: Export and round trip

    @Test func exportWritesTheDocumentedFormatInTheGivenOrderWithoutProfileIds() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)
        let one = try await service.createPrompt(PromptDraft(title: "One", summary: "s", category: "C", body: "b1"), in: .global)
        let two = try await service.createPrompt(PromptDraft(title: "Two", body: "b2"), in: alpha)
        let file = dir.path("out.json")

        try await service.exportPrompts([two.id, one.id, two.id], to: file)

        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(object["format"] as? String == "claude-studio.prompts")
        #expect(object["version"] as? Int == 1)
        #expect(object["exportedAt"] is String)
        let prompts = try #require(object["prompts"] as? [[String: Any]])
        #expect(prompts.map { $0["title"] as? String } == ["Two", "One"])
        #expect(prompts.map { $0["scope"] as? String } == ["profile", "global"])
        #expect(prompts[1]["category"] as? String == "C")
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("alpha"))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o644)
    }

    @Test func exportRejectsUnknownTrashedAndOrphanedPromptsWithoutWritingAnything() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)
        let kept = try await service.createPrompt(PromptDraft(title: "K", body: "b"), in: .global)
        let trashed = try await service.createPrompt(PromptDraft(title: "T", body: "b"), in: .global)
        _ = try await service.deletePrompt(trashed.id)
        let file = dir.path("out.json")

        #expect(await capturedError { try await service.exportPrompts([kept.id, trashed.id], to: file) } == .notFound)
        #expect(await capturedError { try await service.exportPrompts([PromptID(rawValue: "nope")], to: file) } == .notFound)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func exportReplacesAnExistingFileAtomically() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)
        let prompt = try await service.createPrompt(PromptDraft(title: "P", body: "b"), in: .global)
        let file = dir.path("out.json")
        try write("old", to: file)

        try await service.exportPrompts([prompt.id], to: file)

        #expect(try String(contentsOf: file, encoding: .utf8).contains("claude-studio.prompts"))
        #expect(fileNames(in: dir.url).filter { $0.contains(".tmp-") }.isEmpty)
    }

    @Test func exportThenImportRoundTripsIntoAnotherScope() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)
        let a = try await service.createPrompt(PromptDraft(title: "A", summary: "sa", category: "Cat", body: "line1\n\tline2"), in: .global)
        let b = try await service.createPrompt(PromptDraft(title: "B", body: "bb"), in: .global)
        let file = dir.path("out.json")
        try await service.exportPrompts([b.id, a.id], to: file)

        let report = try await service.importPrompts(from: file, into: alpha)

        #expect(report.skipped.isEmpty && report.failed.isEmpty)
        #expect(report.added.map(\.title) == ["B", "A"])
        #expect(report.added.allSatisfy { $0.scope == alpha })
        #expect(Set(report.added.map(\.id)).isDisjoint(with: [a.id, b.id]))
        let imported = try await service.prompts(in: alpha).prompts
        #expect(imported.map(\.title) == ["B", "A"])
        #expect(imported[1].body == "line1\n\tline2")
        #expect(imported[1].category == "Cat")
        #expect(imported[1].summary == "sa")
    }

    // MARK: Import: whole-file problems

    @Test func importRejectsWholeFileProblems() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)
        let file = dir.path("in.json")

        func rejection(_ json: String) async throws -> StudioError? {
            try write(json, to: file)
            return await capturedError { _ = try await service.importPrompts(from: file, into: .global) }
        }

        for bad in ["not json", "[]", "{}", #"{"format":"something-else","version":1,"prompts":[]}"#, #"{"format":"claude-studio.prompts","prompts":[]}"#,
                    #"{"format":"claude-studio.prompts","version":0,"prompts":[]}"#, #"{"format":"claude-studio.prompts","version":1}"#] {
            guard case .unsupportedFormat? = try await rejection(bad) else {
                Issue.record("expected unsupportedFormat for \(bad)")
                continue
            }
        }
        #expect(try await rejection(#"{"format":"claude-studio.prompts","version":2,"prompts":[]}"#) == .schemaTooNew(found: 2, supported: 1))
        #expect(try await service.prompts(in: .global).prompts.isEmpty)
    }

    @Test func importEnforcesFileSizeAndCountLimits() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, storage, _) = try makeService(dir)

        let big = dir.path("big.json")
        try Data(repeating: UInt8(ascii: " "), count: StudioLimits.importFileMaxBytes + 1).write(to: big)
        guard case .unsupportedFormat? = await capturedError({ _ = try await service.importPrompts(from: big, into: .global) }) else {
            Issue.record("expected unsupportedFormat for an oversized file")
            return
        }

        let items = (0...StudioLimits.importPromptsMax).map { #"{"title":"T\#($0)","body":"b"}"# }.joined(separator: ",")
        let many = dir.path("many.json")
        try write(#"{"format":"claude-studio.prompts","version":1,"prompts":[\#(items)]}"#, to: many)
        guard case .unsupportedFormat? = await capturedError({ _ = try await service.importPrompts(from: many, into: .global) }) else {
            Issue.record("expected unsupportedFormat for too many prompts")
            return
        }
        #expect(try await service.prompts(in: .global).prompts.isEmpty)
        #expect(storage.backup.snapshots().isEmpty)
    }

    @Test func importReportsAMissingFileAndAMissingTargetScope() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)

        guard case .storageUnavailable? = await capturedError({ _ = try await service.importPrompts(from: dir.path("missing.json"), into: .global) }) else {
            Issue.record("expected storageUnavailable")
            return
        }
        let file = dir.path("in.json")
        try write(#"{"format":"claude-studio.prompts","version":1,"prompts":[]}"#, to: file)
        #expect(await capturedError { _ = try await service.importPrompts(from: file, into: .profile(ProfileID(rawValue: "ghost"))) } == .notFound)
    }

    // MARK: Import: per item

    @Test func importSortsItemsIntoAddedSkippedAndFailed() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, storage, _) = try makeService(dir)
        _ = try await service.createPrompt(PromptDraft(title: "Existing", body: "same"), in: .global)
        let file = dir.path("in.json")
        try write("""
        {"format":"claude-studio.prompts","version":1,"exportedAt":"2026-01-01T00:00:00Z","prompts":[
          {"title":"New one","summary":"s","category":"C","body":"b1","scope":"global"},
          {"title":"Existing","body":"same"},
          {"title":"New one","summary":"s","category":"C","body":"b1"},
          {"body":"no title field"},
          {"title":"   ","body":"empty title"},
          {"title":"bad\\ncontrol","body":"x"},
          {"title":"bad body","body":"x\\u0000y"},
          {"title":"Last","body":"b3"}
        ]}
        """, to: file)

        let report = try await service.importPrompts(from: file, into: .global)

        #expect(report.added.map(\.title) == ["New one", "Last"])
        #expect(report.skipped.count == 2)
        #expect(report.failed.count == 4)
        #expect(report.failed.map(\.itemDescription).first == "Item 4")
        #expect(report.failed.contains { $0.reason == "The title is empty." })
        #expect(report.failed.contains { $0.reason == "The title contains characters that are not allowed." })
        #expect(report.failed.contains { $0.reason == "The body contains characters that are not allowed." })
        #expect(try await service.prompts(in: .global).prompts.map(\.title) == ["Existing", "New one", "Last"])
        #expect(storage.backup.snapshots().map(\.reason) == ["pre-import"])
    }

    @Test func importingTheSameFileTwiceAddsNothingTheSecondTime() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, storage, _) = try makeService(dir)
        let file = dir.path("in.json")
        try write(#"{"format":"claude-studio.prompts","version":1,"prompts":[{"title":"A","body":"b"}]}"#, to: file)

        _ = try await service.importPrompts(from: file, into: .global)
        let second = try await service.importPrompts(from: file, into: .global)

        #expect(second.added.isEmpty)
        #expect(second.skipped.count == 1)
        #expect(try await service.prompts(in: .global).prompts.count == 1)
        #expect(storage.backup.snapshots().count == 1)
    }

    @Test func importNormalisesTextLikeAnyOtherWrite() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)
        let file = dir.path("in.json")
        try write(#"{"format":"claude-studio.prompts","version":1,"prompts":[{"title":"  T  ","summary":" s ","category":"  ","body":"a\r\nb"}]}"#, to: file)

        let added = try await service.importPrompts(from: file, into: .global).added

        #expect(added.first?.title == "T")
        #expect(added.first?.summary == "s")
        #expect(added.first?.category == nil)
        #expect(added.first?.body == "a\nb")
    }

    @Test func aFailedSafetySnapshotAbortsTheImport() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, storage, _) = try makeService(dir)
        _ = try await service.createPrompt(PromptDraft(title: "Existing", body: "b"), in: .global)
        let backups = storage.paths.backupsDirectory
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: backups.path)
        let file = dir.path("in.json")
        try write(#"{"format":"claude-studio.prompts","version":1,"prompts":[{"title":"New","body":"b"}]}"#, to: file)

        let error = await capturedError { _ = try await service.importPrompts(from: file, into: .global) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path)

        guard case .backupFailed = error else {
            Issue.record("expected backupFailed, got \(String(describing: error))")
            return
        }
        #expect(try await service.prompts(in: .global).prompts.map(\.title) == ["Existing"])
    }

    // MARK: Skill export

    @Test func skillExportWritesAValidZipWithTheSkillFolder() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)
        let one = try await service.createPrompt(PromptDraft(title: "One", summary: "about", body: "body one"), in: .global)
        let two = try await service.createPrompt(PromptDraft(title: "Two", body: "body two"), in: alpha)
        let zipURL = dir.path("my-skill.zip")

        let report = try await service.exportSkillBundle([two.id, one.id], skill: SkillSpec(name: "my-skill", description: "Use when writing."), to: zipURL)

        #expect(report.destination == zipURL)
        #expect(report.skillFolderName == "my-skill")
        #expect(report.promptCount == 2)
        #expect(report.byteCount == (try Data(contentsOf: zipURL)).count)
        #expect(run("/usr/bin/unzip", ["-t", zipURL.path]).status == 0)
        #expect(run("/usr/bin/unzip", ["-Z1", zipURL.path]).output.split(separator: "\n").map(String.init) == ["my-skill/", "my-skill/SKILL.md"])
        let skill = run("/usr/bin/unzip", ["-p", zipURL.path, "my-skill/SKILL.md"]).output
        #expect(skill.hasPrefix("---\nname: my-skill\ndescription: \"Use when writing.\"\n---\n"))
        let twoPosition = try #require(skill.range(of: "## Two"))
        let onePosition = try #require(skill.range(of: "## One"))
        #expect(twoPosition.lowerBound < onePosition.lowerBound)
        #expect(skill.contains("about"))
    }

    @Test func skillExportValidatesBeforeWritingAnything() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, _, _) = try makeService(dir)
        let prompt = try await service.createPrompt(PromptDraft(title: "P", body: "b"), in: .global)
        let zipURL = dir.path("x.zip")

        #expect(await capturedError { _ = try await service.exportSkillBundle([prompt.id], skill: SkillSpec(name: "Bad Name", description: "d"), to: zipURL) } == .invalidName(reason: .forbiddenCharacters))
        #expect(await capturedError { _ = try await service.exportSkillBundle([prompt.id], skill: SkillSpec(name: "ok", description: " "), to: zipURL) } == .invalidName(reason: .empty))
        #expect(await capturedError { _ = try await service.exportSkillBundle([], skill: SkillSpec(name: "ok", description: "d"), to: zipURL) } == .notFound)
        #expect(await capturedError { _ = try await service.exportSkillBundle([PromptID(rawValue: "nope")], skill: SkillSpec(name: "ok", description: "d"), to: zipURL) } == .notFound)
        #expect(!FileManager.default.fileExists(atPath: zipURL.path))
    }

    @Test func exportsOnlyEverWriteToTheChosenDestination() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let (service, storage, _) = try makeService(dir)
        let prompt = try await service.createPrompt(PromptDraft(title: "P", body: "b"), in: .global)
        let exports = dir.path("Exports")
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        let studioBefore = fileNames(in: storage.paths.studioRoot)

        try await service.exportPrompts([prompt.id], to: exports.appendingPathComponent("p.json"))
        _ = try await service.exportSkillBundle([prompt.id], skill: SkillSpec(name: "s", description: "d"), to: exports.appendingPathComponent("s.zip"))

        #expect(fileNames(in: exports) == ["p.json", "s.zip"])
        #expect(fileNames(in: storage.paths.studioRoot) == studioBefore)
    }
}
