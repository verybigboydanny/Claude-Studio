import Foundation

// Studio-owned metadata about profiles. Lives in profiles.json inside Studio's own store.
// Nothing here is ever written into Claude or Claude Profiles folders.

struct ProfileRecord: Codable, Sendable, Equatable {
    /// The Studio-only display name; `nil` means "use the native name".
    var alias: String?
    /// The native name last seen in Claude Profiles.
    var nativeName: String
    /// What the user saw last: alias, otherwise native name. Used for prompts of removed profiles.
    var lastKnownName: String
    /// Launcher path plus data-directory creation date at the last sighting.
    var fingerprint: String
    /// When the profile was first seen missing; `nil` while it exists.
    var missingSince: Date?
    /// Optional Studio-chosen SF Symbol icon name.
    var iconName: String? = nil
}

struct ProfilesPayload: Codable, Sendable, Equatable {
    /// Keyed by `ProfileID.rawValue`.
    var records: [String: ProfileRecord] = [:]
    /// User order as `ProfileID.rawValue`s. May still contain missing profiles inside the grace period.
    var order: [String] = []
    /// Last known display names of profiles whose record was pruned after the grace period.
    var retiredProfileNames: [String: String] = [:]
    /// When each pruned profile was first seen missing (optional so older files still decode).
    var retiredMissingSince: [String: Date]? = nil
}

enum ProfileNameValidator {
    /// Trims, then enforces: not empty, single line (no control characters), at most 64 characters.
    static func normalized(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw StudioError.invalidName(reason: .empty) }
        if trimmed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            throw StudioError.invalidName(reason: .forbiddenCharacters)
        }
        if trimmed.count > StudioLimits.profileNameMax {
            throw StudioError.invalidName(reason: .tooLong(max: StudioLimits.profileNameMax))
        }
        return trimmed
    }

    /// Case-, diacritic- and width-insensitive key used to compare display names.
    static func comparisonKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// Pure reconciliation of Studio's metadata with what discovery found. Idempotent: applying the
/// same discovery twice changes nothing the second time.
enum ProfileReconciler {
    static let missingGraceDays = 30

    /// Updates `payload` in place and returns warnings raised by this pass (for example a recycled slug).
    @discardableResult
    static func apply(to payload: inout ProfilesPayload, discovered: [DiscoveredProfile], now: Date) -> [StoreWarning] {
        var warnings: [StoreWarning] = []
        let discoveredIDs = Set(discovered.map(\.id.rawValue))

        for profile in discovered {
            let key = profile.id.rawValue
            var record = payload.records[key] ?? ProfileRecord(
                alias: nil, nativeName: profile.nativeName, lastKnownName: profile.nativeName,
                fingerprint: profile.fingerprint, missingSince: nil)

            if payload.records[key] != nil, record.fingerprint != profile.fingerprint {
                warnings.append(StoreWarning(kind: .profileRecycled, subject: profile.id,
                    detail: "The profile identifier \(key) now points to a launcher or data folder that differs from the one Claude Studio saw before. Its Studio name and position were kept."))
            }
            record.nativeName = profile.nativeName
            record.lastKnownName = record.alias ?? profile.nativeName
            record.fingerprint = profile.fingerprint
            record.missingSince = nil
            payload.records[key] = record

            if !payload.order.contains(key) { payload.order.append(key) }
        }

        let graceSeconds = TimeInterval(missingGraceDays) * 86_400
        for (key, var record) in payload.records where !discoveredIDs.contains(key) {
            if let since = record.missingSince {
                if now.timeIntervalSince(since) > graceSeconds {
                    payload.retiredProfileNames[key] = record.lastKnownName
                    var retired = payload.retiredMissingSince ?? [:]
                    retired[key] = since
                    payload.retiredMissingSince = retired
                    payload.records.removeValue(forKey: key)
                }
            } else {
                record.missingSince = now
                payload.records[key] = record
            }
        }

        // Keep order consistent: only known records, no duplicates.
        var seen: Set<String> = []
        payload.order = payload.order.filter { payload.records[$0] != nil && seen.insert($0).inserted }
        return warnings
    }

    /// The user's order restricted to profiles that currently exist; anything not yet ordered goes last.
    static func orderedIDs(payload: ProfilesPayload, discovered: [DiscoveredProfile]) -> [ProfileID] {
        let existing = Set(discovered.map(\.id.rawValue))
        var result = payload.order.filter { existing.contains($0) }
        let placed = Set(result)
        result.append(contentsOf: discovered.map(\.id.rawValue).filter { !placed.contains($0) })
        return result.map { ProfileID(rawValue: $0) }
    }
}
