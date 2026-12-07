import Foundation

/// Studio-managed Skills: create, edit, assign to specific Claude profiles, delete, and export as `.zip`.
/// Stored in `skills.json` inside Claude Studio's own store; never writes into Claude profile folders.
actor SkillManagementService: SkillStore {
    private let storage: StudioStorage
    private let store: StudioFileStore<SkillsPayload>
    private let clock: any StudioClock
    private let broadcaster: ChangeBroadcaster

    init(storage: StudioStorage, clock: any StudioClock = SystemClock()) {
        self.storage = storage
        self.clock = clock
        self.store = storage.makeStore(
            fileURL: storage.paths.skillsFile,
            schemaVersion: 1,
            defaultPayload: SkillsPayload())
        self.broadcaster = ChangeBroadcaster()
    }

    nonisolated func changes() -> AsyncStream<StoreChange> {
        broadcaster.stream()
    }

    func skills() async throws -> SkillSnapshot {
        let outcome = try await store.load()
        var warnings = outcome.warnings
        if !storage.isWritable { warnings.append(storage.readOnlyWarning) }
        return SkillSnapshot(skills: outcome.payload.skills.map { $0.toSkill() }, warnings: warnings)
    }

    func createSkill(_ draft: SkillDraft) async throws -> Skill {
        let spec = try SkillBundleWriter.validated(SkillSpec(name: draft.name, description: draft.description))
        let body = try normaliseBody(draft.body)
        let id = "sk_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        let now = clock.now()

        let payload = try await store.update { payload in
            if payload.skills.contains(where: { $0.name.caseInsensitiveCompare(spec.name) == .orderedSame }) {
                throw StudioError.nameConflict
            }
            let record = SkillRecord(
                id: id,
                name: spec.name,
                description: spec.description,
                body: body,
                profileIDs: draft.profileIDs.map(\.rawValue).sorted(),
                createdAt: now,
                modifiedAt: now)
            payload.skills.append(record)
        }.payload

        guard let created = payload.skills.first(where: { $0.id == id }) else {
            throw StudioError.notFound
        }
        broadcaster.send(.skillsChanged)
        return created.toSkill()
    }

    func updateSkill(_ id: SkillID, with draft: SkillDraft, expecting revision: Revision) async throws -> Skill {
        let spec = try SkillBundleWriter.validated(SkillSpec(name: draft.name, description: draft.description))
        let body = try normaliseBody(draft.body)
        let now = clock.now()

        let payload = try await store.update { payload in
            guard let index = payload.skills.firstIndex(where: { $0.id == id.rawValue }) else {
                throw StudioError.notFound
            }
            var record = payload.skills[index]
            guard record.revision == revision else {
                throw StudioError.storageUnavailable(underlying: "Skill was modified elsewhere.")
            }
            if payload.skills.enumerated().contains(where: { $0.offset != index && $0.element.name.caseInsensitiveCompare(spec.name) == .orderedSame }) {
                throw StudioError.nameConflict
            }
            record.name = spec.name
            record.description = spec.description
            record.body = body
            record.profileIDs = draft.profileIDs.map(\.rawValue).sorted()
            record.modifiedAt = now
            payload.skills[index] = record
        }.payload

        guard let updated = payload.skills.first(where: { $0.id == id.rawValue }) else {
            throw StudioError.notFound
        }
        broadcaster.send(.skillsChanged)
        return updated.toSkill()
    }

    func setSkillProfiles(_ id: SkillID, profiles: Set<ProfileID>) async throws -> Skill {
        let now = clock.now()
        let payload = try await store.update { payload in
            guard let index = payload.skills.firstIndex(where: { $0.id == id.rawValue }) else {
                throw StudioError.notFound
            }
            var record = payload.skills[index]
            record.profileIDs = profiles.map(\.rawValue).sorted()
            record.modifiedAt = now
            payload.skills[index] = record
        }.payload

        guard let updated = payload.skills.first(where: { $0.id == id.rawValue }) else {
            throw StudioError.notFound
        }
        broadcaster.send(.skillsChanged)
        return updated.toSkill()
    }

    func deleteSkill(_ id: SkillID) async throws {
        _ = try await store.update { payload in
            guard let index = payload.skills.firstIndex(where: { $0.id == id.rawValue }) else {
                throw StudioError.notFound
            }
            payload.skills.remove(at: index)
        }
        broadcaster.send(.skillsChanged)
    }

    func exportSkillZip(_ id: SkillID, to destination: URL) async throws -> SkillExportReport {
        let outcome = try await store.load()
        guard let record = outcome.payload.skills.first(where: { $0.id == id.rawValue }) else {
            throw StudioError.notFound
        }
        let spec = try SkillBundleWriter.validated(SkillSpec(name: record.name, description: record.description))
        let markdown = Self.renderMarkdown(spec: spec, body: record.body)

        let zipBytes = try ZipArchiveWriter.archive([
            .init(path: "\(spec.name)/", data: Data()),
            .init(path: "\(spec.name)/SKILL.md", data: Data(markdown.utf8)),
        ])
        do {
            try AtomicFileWriter.write(zipBytes, to: destination)
        } catch {
            throw StudioError.from(error)
        }
        return SkillExportReport(
            destination: destination,
            skillFolderName: spec.name,
            promptCount: 1,
            byteCount: zipBytes.count)
    }

    func exportSkillMarkdown(_ id: SkillID, to destination: URL) async throws -> SkillExportReport {
        let outcome = try await store.load()
        guard let record = outcome.payload.skills.first(where: { $0.id == id.rawValue }) else {
            throw StudioError.notFound
        }
        let spec = try SkillBundleWriter.validated(SkillSpec(name: record.name, description: record.description))
        let data = Data(Self.renderMarkdown(spec: spec, body: record.body).utf8)
        do {
            try AtomicFileWriter.write(data, to: destination)
        } catch {
            throw StudioError.from(error)
        }
        return SkillExportReport(
            destination: destination,
            skillFolderName: spec.name,
            promptCount: 1,
            byteCount: data.count)
    }

    func importSkill(from source: URL, assignTo profiles: Set<ProfileID>) async throws -> Skill {
        let data: Data
        do {
            data = try Data(contentsOf: source)
        } catch {
            throw StudioError.from(error)
        }
        guard data.count <= StudioLimits.importFileMaxBytes else {
            throw StudioError.unsupportedFormat(reason: "Skill file exceeds the \(StudioLimits.importFileMaxBytes / (1024 * 1024)) MiB limit.")
        }

        let markdown: String
        if source.pathExtension.lowercased() == "zip" {
            markdown = try SkillArchiveReader.extractSkillMarkdown(from: data)
        } else {
            guard let text = String(data: data, encoding: .utf8) else {
                throw StudioError.unsupportedFormat(reason: "Skill markdown file is not valid UTF-8.")
            }
            markdown = text
        }

        let parsed = try Self.parseMarkdown(markdown, fallbackName: source.deletingPathExtension().lastPathComponent)
        let draft = SkillDraft(
            name: parsed.name,
            description: parsed.description,
            body: parsed.body,
            profileIDs: profiles)
        return try await createSkill(draft)
    }

    private static func renderMarkdown(spec: SkillSpec, body: String) -> String {
        [
            "---",
            "name: \(spec.name)",
            "description: \(SkillBundleWriter.yamlQuoted(spec.description))",
            "---",
            "",
            body,
            ""
        ].joined(separator: "\n")
    }

    private static func parseMarkdown(_ raw: String, fallbackName: String) throws -> (name: String, description: String, body: String) {
        let unified = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = unified.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            let cleanFallback = fallbackName.lowercased().replacingOccurrences(of: " ", with: "-")
            return (cleanFallback, "Imported skill.", unified)
        }

        var name = ""
        var description = ""
        for line in lines[1..<endIdx] {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                var val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                        .replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                }
                if key == "name" { name = val }
                if key == "description" { description = val }
            }
        }
        let body = lines[(endIdx + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
        return (name.isEmpty ? fallbackName.lowercased() : name, description, body)
    }

    private func normaliseBody(_ raw: String) throws -> String {
        let unified = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for scalar in unified.unicodeScalars {
            if scalar == "\t" || scalar == "\n" { continue }
            if scalar.value < 0x20 || scalar.value == 0x7F {
                throw StudioError.invalidPrompt(reason: .forbiddenCharacters(field: .body))
            }
        }
        if unified.count > StudioLimits.promptBodyMax {
            throw StudioError.invalidPrompt(reason: .tooLong(field: .body, max: StudioLimits.promptBodyMax))
        }
        return unified
    }
}
