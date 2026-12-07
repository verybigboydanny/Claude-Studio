import Foundation
import Testing
#if canImport(StudioApp)
@testable import StudioApp
#elseif canImport(Claude_Studio)
@testable import Claude_Studio
#endif

@Suite("ProfileNameValidator")
struct ProfileNameValidatorTests {
    @Test func trimsWhitespaceAndNewlines() throws {
        #expect(try ProfileNameValidator.normalized("  Work \n") == "Work")
    }

    @Test func rejectsEmptyAfterTrimming() {
        for raw in ["", "   ", "\n\t "] {
            #expect(capturedError { _ = try ProfileNameValidator.normalized(raw) } == .invalidName(reason: .empty), "\(raw.debugDescription)")
        }
    }

    @Test func rejectsControlCharactersInsideTheName() {
        for raw in ["a\nb", "a\tb", "a\u{0}b", "a\u{7F}b"] {
            #expect(capturedError { _ = try ProfileNameValidator.normalized(raw) } == .invalidName(reason: .forbiddenCharacters), "\(raw.debugDescription)")
        }
    }

    @Test func enforcesTheLengthLimitInCharacters() throws {
        let exactly = String(repeating: "é", count: StudioLimits.profileNameMax)
        #expect(try ProfileNameValidator.normalized(exactly) == exactly)
        let tooLong = exactly + "x"
        #expect(capturedError { _ = try ProfileNameValidator.normalized(tooLong) } == .invalidName(reason: .tooLong(max: 64)))
        // Emoji sequences count as one Character.
        let family = String(repeating: "👨‍👩‍👧", count: 64)
        #expect(try ProfileNameValidator.normalized(family) == family)
    }

    @Test func comparisonIgnoresCaseDiacriticsAndWidth() {
        #expect(ProfileNameValidator.comparisonKey("Café") == ProfileNameValidator.comparisonKey("cafe"))
        #expect(ProfileNameValidator.comparisonKey("ＡＢＣ") == ProfileNameValidator.comparisonKey("abc"))
        #expect(ProfileNameValidator.comparisonKey("Work") != ProfileNameValidator.comparisonKey("Home"))
    }
}

@Suite("ProfileReconciler")
struct ProfileReconcilerTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func newProfilesGetRecordsAndAreAppendedInDiscoveryOrder() {
        var payload = ProfilesPayload()
        let found = [discovered("default", "Claude (default)", kind: .defaultInstance), discovered("a", "Claude A"), discovered("b", "Claude B")]

        let warnings = ProfileReconciler.apply(to: &payload, discovered: found, now: t0)

        #expect(warnings.isEmpty)
        #expect(payload.order == ["default", "a", "b"])
        #expect(payload.records["a"]?.nativeName == "Claude A")
        #expect(payload.records["a"]?.lastKnownName == "Claude A")
    }

    @Test func existingOrderIsKeptAndNewcomersGoLast() {
        var payload = ProfilesPayload()
        let a = discovered("a", "A"), b = discovered("b", "B"), c = discovered("c", "C")
        ProfileReconciler.apply(to: &payload, discovered: [a, b], now: t0)
        payload.order = ["b", "a"]

        ProfileReconciler.apply(to: &payload, discovered: [a, b, c], now: t0)

        #expect(payload.order == ["b", "a", "c"])
        #expect(ProfileReconciler.orderedIDs(payload: payload, discovered: [a, b, c]).map(\.rawValue) == ["b", "a", "c"])
    }

    @Test func applyIsIdempotent() {
        var payload = ProfilesPayload()
        let found = [discovered("a", "A"), discovered("b", "B")]
        ProfileReconciler.apply(to: &payload, discovered: found, now: t0)
        let once = payload

        let warnings = ProfileReconciler.apply(to: &payload, discovered: found, now: t0)

        #expect(payload == once)
        #expect(warnings.isEmpty)
    }

    @Test func missingProfileIsMarkedThenKeptThenPrunedAfterThirtyDays() {
        var payload = ProfilesPayload()
        let a = discovered("a", "A"), b = discovered("b", "B")
        ProfileReconciler.apply(to: &payload, discovered: [a, b], now: t0)
        payload.records["b"]?.lastKnownName = "My B"

        // b disappears: marked missing, still in storage.
        ProfileReconciler.apply(to: &payload, discovered: [a], now: t0)
        #expect(payload.records["b"]?.missingSince == t0)
        #expect(payload.order == ["a", "b"])
        #expect(ProfileReconciler.orderedIDs(payload: payload, discovered: [a]).map(\.rawValue) == ["a"])

        // Day 29: still kept.
        ProfileReconciler.apply(to: &payload, discovered: [a], now: t0.addingTimeInterval(29 * 86_400))
        #expect(payload.records["b"] != nil)

        // Day 31: pruned, and its last known name is retained.
        ProfileReconciler.apply(to: &payload, discovered: [a], now: t0.addingTimeInterval(31 * 86_400))
        #expect(payload.records["b"] == nil)
        #expect(payload.order == ["a"])
        #expect(payload.retiredProfileNames["b"] == "My B")
    }

    @Test func reappearingWithinGraceKeepsAliasAndPosition() {
        var payload = ProfilesPayload()
        let a = discovered("a", "A"), b = discovered("b", "B")
        ProfileReconciler.apply(to: &payload, discovered: [a, b], now: t0)
        payload.order = ["b", "a"]
        payload.records["b"]?.alias = "Mine"
        ProfileReconciler.apply(to: &payload, discovered: [a], now: t0)

        ProfileReconciler.apply(to: &payload, discovered: [a, b], now: t0.addingTimeInterval(86_400))

        #expect(payload.records["b"]?.missingSince == nil)
        #expect(payload.records["b"]?.alias == "Mine")
        #expect(ProfileReconciler.orderedIDs(payload: payload, discovered: [a, b]).map(\.rawValue) == ["b", "a"])
    }

    @Test func changedFingerprintWarnsOnceAndKeepsTheAlias() {
        var payload = ProfilesPayload()
        ProfileReconciler.apply(to: &payload, discovered: [discovered("a", "A", fingerprint: "old")], now: t0)
        payload.records["a"]?.alias = "Mine"

        let first = ProfileReconciler.apply(to: &payload, discovered: [discovered("a", "A", fingerprint: "new")], now: t0)
        let second = ProfileReconciler.apply(to: &payload, discovered: [discovered("a", "A", fingerprint: "new")], now: t0)

        #expect(first.map(\.kind) == [.profileRecycled])
        #expect(first.first?.subject == ProfileID(rawValue: "a"))
        #expect(second.isEmpty)
        #expect(payload.records["a"]?.alias == "Mine")
    }

    @Test func nativeNameChangesAreTrackedAndLastKnownNameFollowsTheAlias() {
        var payload = ProfilesPayload()
        ProfileReconciler.apply(to: &payload, discovered: [discovered("a", "Old")], now: t0)
        payload.records["a"]?.alias = "Mine"

        ProfileReconciler.apply(to: &payload, discovered: [discovered("a", "New")], now: t0)

        #expect(payload.records["a"]?.nativeName == "New")
        #expect(payload.records["a"]?.lastKnownName == "Mine")
    }

    @Test func orderIsCleanedOfUnknownAndDuplicateEntries() {
        var payload = ProfilesPayload()
        let a = discovered("a", "A")
        ProfileReconciler.apply(to: &payload, discovered: [a], now: t0)
        payload.order = ["ghost", "a", "a"]

        ProfileReconciler.apply(to: &payload, discovered: [a], now: t0)

        #expect(payload.order == ["a"])
    }
}
