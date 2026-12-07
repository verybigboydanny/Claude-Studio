import CryptoKit
import Foundation

/// On-disk JSON payload for Studio-managed Skills (`skills.json`).
struct SkillsPayload: Codable, Sendable, Equatable {
    var skills: [SkillRecord]

    init(skills: [SkillRecord] = []) {
        self.skills = skills
    }
}

struct SkillRecord: Codable, Sendable, Equatable {
    let id: String
    var name: String
    var description: String
    var body: String
    var profileIDs: [String]
    let createdAt: Date
    var modifiedAt: Date

    var revision: Revision {
        var data = Data()
        func append(_ string: String) {
            data.append(Data(string.utf8))
            data.append(0)
        }
        append(name)
        append(description)
        append(body)
        append(profileIDs.sorted().joined(separator: ","))
        let digest = SHA256.hash(data: data)
        return Revision(rawValue: digest.map { String(format: "%02x", $0) }.joined())
    }

    func toSkill() -> Skill {
        Skill(
            id: SkillID(rawValue: id),
            name: name,
            description: description,
            body: body,
            profileIDs: Set(profileIDs.map { ProfileID(rawValue: $0) }),
            createdAt: createdAt,
            modifiedAt: modifiedAt,
            revision: revision)
    }
}
