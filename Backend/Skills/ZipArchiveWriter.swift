import Foundation

/// Minimal ZIP writer using the STORE method (no compression). Entries are written in the order
/// given with fixed timestamps, so the same input always produces the same bytes. No external
/// tools and no processes. Enough for small text bundles such as a Claude skill.
struct ZipArchiveWriter {
    struct ArchiveEntry: Sendable {
        /// Path inside the archive. A trailing "/" makes it a directory entry.
        let path: String
        let data: Data
    }

    enum ZipError: Error, Equatable {
        case tooLarge
    }

    // 1980-01-01 00:00:00 in MS-DOS format.
    private static let dosTime: UInt16 = 0
    private static let dosDate: UInt16 = 0x0021

    static func archive(_ entries: [ArchiveEntry]) throws -> Data {
        guard entries.count < Int(UInt16.max) else { throw ZipError.tooLarge }
        var output = Data()
        var central = Data()

        for entry in entries {
            let name = Data(entry.path.utf8)
            let isDirectory = entry.path.hasSuffix("/")
            let payload = isDirectory ? Data() : entry.data
            guard payload.count < Int(UInt32.max), output.count < Int(UInt32.max), name.count < Int(UInt16.max) else {
                throw ZipError.tooLarge
            }
            let offset = UInt32(output.count)
            let crc = CRC32.checksum(payload)
            let size = UInt32(payload.count)

            // Local file header.
            output.append(le32: 0x0403_4B50)
            output.append(le16: 20)              // version needed
            output.append(le16: 0x0800)          // flags: UTF-8 names
            output.append(le16: 0)               // method: stored
            output.append(le16: dosTime)
            output.append(le16: dosDate)
            output.append(le32: crc)
            output.append(le32: size)            // compressed size
            output.append(le32: size)            // uncompressed size
            output.append(le16: UInt16(name.count))
            output.append(le16: 0)               // extra length
            output.append(name)
            output.append(payload)

            // Central directory header.
            central.append(le32: 0x0201_4B50)
            central.append(le16: 0x031E)         // version made by: Unix, 3.0
            central.append(le16: 20)
            central.append(le16: 0x0800)
            central.append(le16: 0)
            central.append(le16: dosTime)
            central.append(le16: dosDate)
            central.append(le32: crc)
            central.append(le32: size)
            central.append(le32: size)
            central.append(le16: UInt16(name.count))
            central.append(le16: 0)              // extra length
            central.append(le16: 0)              // comment length
            central.append(le16: 0)              // disk number
            central.append(le16: 0)              // internal attributes
            let mode: UInt32 = isDirectory ? 0o040755 : 0o100644
            central.append(le32: (mode << 16) | (isDirectory ? 0x10 : 0))
            central.append(le32: offset)
            central.append(name)
        }

        guard output.count + central.count < Int(UInt32.max) else { throw ZipError.tooLarge }
        let centralOffset = UInt32(output.count)
        output.append(central)

        // End of central directory.
        output.append(le32: 0x0605_4B50)
        output.append(le16: 0)
        output.append(le16: 0)
        output.append(le16: UInt16(entries.count))
        output.append(le16: UInt16(entries.count))
        output.append(le32: UInt32(central.count))
        output.append(le32: centralOffset)
        output.append(le16: 0)                   // comment length
        return output
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 { value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1) }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func append(le16 value: UInt16) {
        append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8)])
    }

    mutating func append(le32 value: UInt32) {
        append(contentsOf: [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)])
    }
}
