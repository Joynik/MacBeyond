import CommonCrypto
import CryptoKit
import Foundation
import zlib

extension FinderFileTransfer {
    static func output(_ format: FileFormat, urls: [URL]) throws -> String {
        var counter = FileCounter()
        return try output(format, urls: urls, counter: &counter)
    }

    static func output(
        _ format: FileFormat, urls: [URL], counter: inout FileCounter
    ) throws -> String {
        var git = GitPathCache()
        return try urls.map { url in
            try Task.checkCancellation()
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            let result: String
            if format.isPath {
                let value = format == .git ? git.path(url) : format.path(url)
                guard let value else { throw CocoaError(.fileReadUnsupportedScheme) }
                result = value
            } else {
                result = try digest(format, url, &counter)
            }
            counter.advance(file: true)
            return result
        }.joined(separator: "\n")
    }

    private static func digest(
        _ format: FileFormat, _ url: URL, _ counter: inout FileCounter
    ) throws -> String {
        let file = try regularFile(url)
        defer { try? file.close() }
        switch format {
        case .sha256: return try stream(file, &counter, SHA256())
        case .md5: return try stream(file, &counter, Insecure.MD5())
        case .sha1: return try stream(file, &counter, Insecure.SHA1())
        case .sha224: return try sha224(file, &counter)
        case .sha384: return try stream(file, &counter, SHA384())
        case .sha512: return try stream(file, &counter, SHA512())
        case .shaThree256: return try stream(file, &counter, SHA3_256())
        case .shaThree512: return try stream(file, &counter, SHA3_512())
        case .crc32:
            var crc: uLong = 0
            try chunks(file, &counter) { chunk in
                crc = chunk.withUnsafeBytes {
                    crc32(crc, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))
                }
            }
            return String(format: "%08x", UInt32(truncatingIfNeeded: crc))
        default: throw CocoaError(.featureUnsupported)
        }
    }

    private static func stream<H: HashFunction>(
        _ file: FileHandle, _ counter: inout FileCounter, _ initial: H
    ) throws -> String {
        var hash = initial
        try chunks(file, &counter) { chunk in
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func sha224(_ file: FileHandle, _ counter: inout FileCounter) throws -> String {
        var context = CC_SHA256_CTX()
        CC_SHA224_Init(&context)
        try chunks(file, &counter) { chunk in
            _ = chunk.withUnsafeBytes {
                CC_SHA224_Update(&context, $0.baseAddress, CC_LONG($0.count))
            }
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
        CC_SHA224_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func chunks(
        _ file: FileHandle, _ counter: inout FileCounter, consume: (Data) -> Void
    ) throws {
        while true {
            try Task.checkCancellation()
            let size = try autoreleasepool { () throws -> Int in
                guard let data = try file.read(upToCount: 1_048_576), !data.isEmpty else {
                    return 0
                }
                consume(data)
                return data.count
            }
            guard size > 0 else { return }
            counter.advance(bytes: Int64(size))
        }
    }
}
