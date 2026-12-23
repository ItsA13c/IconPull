import Compression
import Foundation

/// Minimal read-only ZIP reader (stored + deflate, ZIP64), enough for .ipa files.
/// The archive is memory-mapped, so multi-gigabyte IPAs don't need multi-gigabyte RAM.
struct ZipArchive {
    struct Entry {
        let path: String
        let method: UInt16
        let flags: UInt16
        let compressedSize: Int
        let size: Int
        let headerOffset: Int
    }

    enum Failure: LocalizedError {
        case notAZip, corrupt, encrypted, unsupported(UInt16)
        var errorDescription: String? {
            switch self {
            case .notAZip: "This file isn't a valid IPA (not a ZIP archive)."
            case .corrupt: "The IPA is damaged or truncated."
            case .encrypted: "The IPA is password-protected."
            case .unsupported(let m): "The IPA uses an unsupported compression method (\(m))."
            }
        }
    }

    private let data: Data
    let entries: [Entry]

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        entries = try Self.readDirectory(data)
    }

    private static func int(_ data: Data, _ offset: Int, _ bytes: Int) throws -> Int {
        guard offset >= 0, offset <= data.count - bytes else { throw Failure.corrupt }
        var value: UInt64 = 0
        for i in 0..<bytes { value |= UInt64(data[offset + i]) << (8 * UInt64(i)) }
        guard let result = Int(exactly: value) else { throw Failure.corrupt }
        return result
    }

    private static func readDirectory(_ data: Data) throws -> [Entry] {
        // End-of-central-directory record: within the last 64K + 22 bytes.
        guard data.count >= 22 else { throw Failure.notAZip }
        var eocd = data.count - 22
        let lowest = max(0, eocd - 0xFFFF)
        while try int(data, eocd, 4) != 0x0605_4b50 {
            eocd -= 1
            if eocd < lowest { throw Failure.notAZip }
        }
        var count = try int(data, eocd + 10, 2)
        var offset = try int(data, eocd + 16, 4)
        if count == 0xFFFF || offset == 0xFFFF_FFFF,
           eocd >= 20, try int(data, eocd - 20, 4) == 0x0706_4b50 {
            let z64 = try int(data, eocd - 12, 8)
            guard try int(data, z64, 4) == 0x0606_4b50 else { throw Failure.corrupt }
            count = try int(data, z64 + 32, 8)
            offset = try int(data, z64 + 48, 8)
        }

        var entries: [Entry] = []
        for _ in 0..<count {
            guard try int(data, offset, 4) == 0x0201_4b50 else { throw Failure.corrupt }
            let nameLength = try int(data, offset + 28, 2)
            let extraLength = try int(data, offset + 30, 2)
            let commentLength = try int(data, offset + 32, 2)
            let extraStart = offset + 46 + nameLength
            let extraEnd = extraStart + extraLength
            guard extraEnd <= data.count else { throw Failure.corrupt }

            var compressed = try int(data, offset + 20, 4)
            var size = try int(data, offset + 24, 4)
            var header = try int(data, offset + 42, 4)
            var p = extraStart
            while p + 4 <= extraEnd {
                let length = try int(data, p + 2, 2)
                if try int(data, p, 2) == 1 {
                    var q = p + 4
                    if size == 0xFFFF_FFFF { size = try int(data, q, 8); q += 8 }
                    if compressed == 0xFFFF_FFFF { compressed = try int(data, q, 8); q += 8 }
                    if header == 0xFFFF_FFFF { header = try int(data, q, 8) }
                }
                p += 4 + length
            }
            entries.append(Entry(
                path: String(decoding: data[(offset + 46)..<extraStart], as: UTF8.self),
                method: UInt16(try int(data, offset + 10, 2)),
                flags: UInt16(try int(data, offset + 8, 2)),
                compressedSize: compressed, size: size, headerOffset: header))
            offset = extraEnd + commentLength
        }
        return entries
    }

    /// Streams the decompressed entry to `sink` in chunks.
    private func stream(_ entry: Entry, to sink: (Data) throws -> Void) throws {
        guard entry.flags & 1 == 0 else { throw Failure.encrypted }
        let h = entry.headerOffset
        guard try Self.int(data, h, 4) == 0x0403_4b50 else { throw Failure.corrupt }
        var position = h + 30 + (try Self.int(data, h + 26, 2)) + (try Self.int(data, h + 28, 2))
        guard position <= data.count, entry.compressedSize <= data.count - position else { throw Failure.corrupt }
        let end = position + entry.compressedSize

        func next(_ n: Int) -> Data {
            let upper = min(end, position + n)
            defer { position = upper }
            return data[position..<upper]
        }

        var written = 0
        func emit(_ chunk: Data) throws {
            written += chunk.count
            guard written <= entry.size else { throw Failure.corrupt }
            try sink(chunk)
        }

        switch entry.method {
        case 0:
            while position < end { try emit(next(1 << 20)) }
        case 8:
            // Apple's COMPRESSION_ZLIB is raw deflate, which is exactly what ZIP stores.
            let filter = try InputFilter<Data>(.decompress, using: .zlib) { n in
                let chunk = next(n)
                return chunk.isEmpty ? nil : chunk
            }
            while let chunk = try filter.readData(ofLength: 1 << 20), !chunk.isEmpty { try emit(chunk) }
        default:
            throw Failure.unsupported(entry.method)
        }
        guard written == entry.size else { throw Failure.corrupt }
    }

    func read(_ entry: Entry) throws -> Data {
        var result = Data()
        try stream(entry) { result.append($0) }
        return result
    }

    func extract(_ entry: Entry, to url: URL) throws {
        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try stream(entry) { try file.write(contentsOf: $0) }
    }
}
