import CommonCrypto
import CryptoKit
import Foundation
import zlib

extension FinderFileTransfer {
    static func output(_ format: FileFormat, urls: [URL]) throws -> String {
        try urls.map { url in
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            if format == .sha256 { return try sha256(url) }
            if !format.isPath { return try digest(format, url) }
            guard let path = format.path(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
            return path
        }.joined(separator: "\n")
    }

    private static func digest(_ format: FileFormat, _ url: URL) throws -> String {
        let file = try regularFile(url)
        defer { try? file.close() }
        switch format {
        case .md5: return try stream(file, Insecure.MD5())
        case .sha1: return try stream(file, Insecure.SHA1())
        case .sha224: return try sha224(file)
        case .sha384: return try stream(file, SHA384())
        case .sha512: return try stream(file, SHA512())
        case .shaThree256: return try stream(file, SHA3_256())
        case .shaThree512: return try stream(file, SHA3_512())
        case .crc32:
            var crc: uLong = 0
            while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
                crc = chunk.withUnsafeBytes {
                    crc32(crc, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))
                }
            }
            return String(format: "%08x", UInt32(truncatingIfNeeded: crc))
        default: throw CocoaError(.featureUnsupported)
        }
    }

    static func stream<H: HashFunction>(_ file: FileHandle, _ initial: H) throws -> String {
        var hash = initial
        while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func sha224(_ file: FileHandle) throws -> String {
        var context = CC_SHA256_CTX()
        CC_SHA224_Init(&context)
        while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
            _ = chunk.withUnsafeBytes {
                CC_SHA224_Update(&context, $0.baseAddress, CC_LONG($0.count))
            }
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
        CC_SHA224_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
