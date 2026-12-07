import Compression
import Foundation

/// Minimal pure-Swift reader for extracting `SKILL.md` from `.zip` archives (STORE or DEFLATE)
/// without spawning subprocesses.
enum SkillArchiveReader {
    static func extractSkillMarkdown(from zipData: Data) throws -> String {
        let bytes = [UInt8](zipData)
        var offset = 0

        while offset + 30 <= bytes.count {
            // Local file header signature: 0x04034b50
            guard bytes[offset] == 0x50, bytes[offset + 1] == 0x4B,
                  bytes[offset + 2] == 0x03, bytes[offset + 3] == 0x04 else {
                break
            }

            let method = UInt16(bytes[offset + 8]) | (UInt16(bytes[offset + 9]) << 8)
            let compressedSize = Int(UInt32(bytes[offset + 18]) | (UInt32(bytes[offset + 19]) << 8)
                | (UInt32(bytes[offset + 20]) << 16) | (UInt32(bytes[offset + 21]) << 24))
            let uncompressedSize = Int(UInt32(bytes[offset + 22]) | (UInt32(bytes[offset + 23]) << 8)
                | (UInt32(bytes[offset + 24]) << 16) | (UInt32(bytes[offset + 25]) << 24))
            let nameLength = Int(UInt16(bytes[offset + 26]) | (UInt16(bytes[offset + 27]) << 8))
            let extraLength = Int(UInt16(bytes[offset + 28]) | (UInt16(bytes[offset + 29]) << 8))

            let nameStart = offset + 30
            let dataStart = nameStart + nameLength + extraLength
            guard dataStart + compressedSize <= bytes.count else {
                throw StudioError.unsupportedFormat(reason: "Corrupt ZIP archive.")
            }

            let fileName = String(decoding: bytes[nameStart..<(nameStart + nameLength)], as: UTF8.self)
            let entryData = Data(bytes[dataStart..<(dataStart + compressedSize)])

            if fileName == "SKILL.md" || fileName.hasSuffix("/SKILL.md") {
                let rawData: Data
                switch method {
                case 0: // STORE
                    rawData = entryData
                case 8: // DEFLATE
                    rawData = try inflateRaw(entryData, expectedSize: max(uncompressedSize, entryData.count * 4))
                default:
                    throw StudioError.unsupportedFormat(reason: "Unsupported ZIP compression method (\(method)).")
                }
                guard let text = String(data: rawData, encoding: .utf8) else {
                    throw StudioError.unsupportedFormat(reason: "SKILL.md is not valid UTF-8.")
                }
                return text
            }

            offset = dataStart + compressedSize
        }

        throw StudioError.unsupportedFormat(reason: "No SKILL.md file found inside the ZIP archive.")
    }

    private static func inflateRaw(_ compressed: Data, expectedSize: Int) throws -> Data {
        let capacity = max(expectedSize, 65_536)
        var destination = Data(count: capacity)
        let decodedCount = compressed.withUnsafeBytes { srcPtr in
            destination.withUnsafeMutableBytes { dstPtr in
                guard let src = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let dst = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return 0
                }
                return compression_decode_buffer(dst, capacity, src, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard decodedCount > 0 else {
            throw StudioError.unsupportedFormat(reason: "Could not decompress SKILL.md from ZIP archive.")
        }
        destination.count = decodedCount
        return destination
    }
}
