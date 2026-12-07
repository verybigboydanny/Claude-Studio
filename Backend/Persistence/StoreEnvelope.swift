import Foundation

/// Every Studio-owned JSON file is wrapped in an envelope so the schema can evolve safely.
struct StoreEnvelope<Payload: Codable & Sendable>: Codable, Sendable {
    var schemaVersion: Int
    /// Incremented on every write.
    var revision: Int
    var updatedAt: Date
    var payload: Payload
}

/// Deterministic JSON (sorted keys, ISO 8601 dates) so files diff and hash stably.
enum StoreCodec {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}
