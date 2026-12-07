import Foundation

// Prompt bundle (JSON) import and export, and skill export. Format: Docs/Contracts/02-prompt-model.md §9.
// The caller (UI) supplies URLs from the system panels; this code owns format, validation, limits and
// atomic writing. Exports are written only to the given destination, never into Claude folders.

struct PromptBundleFile: Codable, Sendable {
    static let formatName = "claude-studio.prompts"
    static let currentVersion = 1

    var format: String
    var version: Int
    var exportedAt: Date
    var prompts: [BundleItem]

    struct BundleItem: Codable, Sendable {
        var title: String
        var summary: String
        var category: String?
        var body: String
        /// Informational only ("global" or "profile"). Profile ids are never embedded.
        var scope: String

        init(title: String, summary: String, category: String?, body: String, scope: String) {
            self.title = title
            self.summary = summary
            self.category = category
            self.body = body
            self.scope = scope
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decode(String.self, forKey: .title)
            body = try container.decode(String.self, forKey: .body)
            summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
            category = try container.decodeIfPresent(String.self, forKey: .category)
            scope = try container.decodeIfPresent(String.self, forKey: .scope) ?? "global"
        }
    }
}

private struct BundleHeader: Decodable {
    let format: String?
    let version: Int?
}

/// Decodes one array element without failing the whole file when it is malformed.
private struct LossyItem: Decodable {
    let item: PromptBundleFile.BundleItem?
    init(from decoder: Decoder) throws { item = try? PromptBundleFile.BundleItem(from: decoder) }
}

private struct LossyBundle: Decodable {
    let prompts: [LossyItem]?
}

extension PromptManagementService {
    // MARK: Export

    func exportPrompts(_ ids: [PromptID], to destination: URL) async throws {
        let prompts = try await selectVisible(ids)
        let bundle = PromptBundleFile(
            format: PromptBundleFile.formatName, version: PromptBundleFile.currentVersion, exportedAt: clock.now(),
            prompts: prompts.map {
                PromptBundleFile.BundleItem(title: $0.title, summary: $0.summary, category: $0.category, body: $0.body,
                                      scope: $0.scope == .global ? "global" : "profile")
            })
        let data: Data
        do {
            data = try StoreCodec.encode(bundle)
        } catch {
            throw StudioError.unknown(message: "Could not encode the export: \(error.localizedDescription)")
        }
        try AtomicFileWriter.write(data, to: destination, permissions: 0o644)
    }

    // MARK: Import

    func importPrompts(from source: URL, into scope: PromptScope) async throws -> ImportReport {
        let directory = try await profiles.directorySnapshot()
        try Self.requireExisting(scope, in: directory)
        let data = try readBundle(at: source)

        // Whole-file checks.
        guard let header = try? JSONDecoder().decode(BundleHeader.self, from: data),
              header.format == PromptBundleFile.formatName, let version = header.version else {
            throw StudioError.unsupportedFormat(reason: "This is not a Claude Studio prompt export.")
        }
        if version > PromptBundleFile.currentVersion {
            throw StudioError.schemaTooNew(found: version, supported: PromptBundleFile.currentVersion)
        }
        if version < 1 { throw StudioError.unsupportedFormat(reason: "Unknown export version \(version).") }
        guard let lossy = try? JSONDecoder().decode(LossyBundle.self, from: data), let items = lossy.prompts else {
            throw StudioError.unsupportedFormat(reason: "The export has no list of prompts.")
        }
        if items.count > StudioLimits.importPromptsMax {
            throw StudioError.unsupportedFormat(reason: "The export has more than \(StudioLimits.importPromptsMax) prompts.")
        }

        // Per-item checks.
        let key = PromptScopeKey.key(for: scope)
        let existing = try await store.load().payload
        var seen = Set(existing.prompts.filter { $0.scopeKey == key }.map(Self.contentKey))
        var accepted: [PromptDraft] = []
        var skipped: [ImportIssue] = []
        var failed: [ImportIssue] = []

        for (index, lossyItem) in items.enumerated() {
            let label = "Item \(index + 1)"
            guard let item = lossyItem.item else {
                failed.append(ImportIssue(itemDescription: label, reason: "A title and a body are required."))
                continue
            }
            let described = "\(label) (\(item.title.prefix(40)))"
            do {
                let clean = try PromptTextRules.normalized(
                    PromptDraft(title: item.title, summary: item.summary, category: item.category, body: item.body))
                guard seen.insert(Self.contentKey(clean)).inserted else {
                    skipped.append(ImportIssue(itemDescription: described, reason: "An identical prompt already exists here."))
                    continue
                }
                accepted.append(clean)
            } catch StudioError.invalidPrompt(let reason) {
                failed.append(ImportIssue(itemDescription: described, reason: Self.describe(reason)))
            }
        }

        guard !accepted.isEmpty else { return ImportReport(added: [], skipped: skipped, failed: failed) }

        try storage.backup.snapshot(reason: .preImport)

        let now = clock.now()
        let newIDs = accepted.map { _ in UUID().uuidString.lowercased() }
        let payload = try await store.update { payload in
            for (clean, id) in zip(accepted, newIDs) {
                payload.prompts.append(StoredPrompt(
                    id: id, scopeKey: key, title: clean.title, summary: clean.summary, category: clean.category,
                    body: clean.body, createdAt: now, modifiedAt: now))
                payload.appendToOrder(id, key: key)
            }
        }.payload
        broadcaster.send(.promptsChanged(scope))
        let added = try newIDs.map { try Self.live(payload, $0) }
        return ImportReport(added: added, skipped: skipped, failed: failed)
    }

    // MARK: Skill export

    func exportSkillBundle(_ ids: [PromptID], skill: SkillSpec, to destination: URL) async throws -> SkillExportReport {
        let spec = try SkillBundleWriter.validated(skill)
        guard !ids.isEmpty else { throw StudioError.notFound }
        let prompts = try await selectVisible(ids)
        let zip = try SkillBundleWriter.zipData(spec: spec, prompts: prompts)
        try AtomicFileWriter.write(zip, to: destination, permissions: 0o644)
        return SkillExportReport(destination: destination, skillFolderName: spec.name,
                                 promptCount: prompts.count, byteCount: zip.count)
    }

    // MARK: Helpers

    /// The requested prompts, in the requested order, without duplicates. Trashed, orphaned or unknown ids throw `.notFound`.
    private func selectVisible(_ ids: [PromptID]) async throws -> [Prompt] {
        let directory = try await profiles.directorySnapshot()
        let payload = try await store.load().payload
        var seen: Set<String> = []
        var result: [Prompt] = []
        for id in ids where seen.insert(id.rawValue).inserted {
            guard let stored = payload.prompts.first(where: { $0.id == id.rawValue }), Self.isVisible(stored, directory) else {
                throw StudioError.notFound
            }
            result.append(stored.asPrompt)
        }
        return result
    }

    private func readBundle(at source: URL) throws -> Data {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
            if let size = (attributes[.size] as? NSNumber)?.intValue, size > StudioLimits.importFileMaxBytes {
                throw StudioError.unsupportedFormat(reason: "The file is larger than 10 MiB.")
            }
            return try Data(contentsOf: source)
        } catch let error as StudioError {
            throw error
        } catch {
            throw StudioError.from(error, location: source)
        }
    }

    private static func contentKey(_ stored: StoredPrompt) -> String {
        contentKey(PromptDraft(title: stored.title, summary: stored.summary, category: stored.category, body: stored.body))
    }

    private static func contentKey(_ draft: PromptDraft) -> String {
        [draft.title, draft.summary, draft.category ?? "\u{0}", draft.body].joined(separator: "\u{1F}")
    }

    private static func describe(_ reason: PromptRejection) -> String {
        func name(_ field: PromptField) -> String {
            switch field {
            case .title: return "title"
            case .summary: return "description"
            case .category: return "category"
            case .body: return "body"
            }
        }
        switch reason {
        case .emptyTitle: return "The title is empty."
        case .tooLong(let field, let max): return "The \(name(field)) is too long (maximum \(max) characters)."
        case .forbiddenCharacters(let field): return "The \(name(field)) contains characters that are not allowed."
        }
    }
}

extension PromptManagementService: PromptStore {}
