//
//  ZipReader.swift
//  The Vault
//
//  A minimal, read-only ZIP reader for Office files (.xlsx shot lists). It
//  replaces running /usr/bin/unzip, so documents from other people are read
//  in-process, inside the App Sandbox, with no child process.
//
//  Supports what Office writes: stored and deflated members, no encryption,
//  no ZIP64. Every offset is bounds-checked, and a member's size is capped
//  (`maxMemberBytes`) before anything is allocated, so a zip bomb disguised
//  as .xlsx can't exhaust memory.
//

import Foundation
import Compression

struct ZipReader {
    struct Member {
        let name: String
        let method: UInt16
        let flags: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    /// Whole-archive limit (Office files are small; this is far above any real one).
    static let maxArchiveBytes = 64 << 20
    /// Per-member limit after decompression.
    static let maxMemberBytes = 32 << 20

    private let data: Data
    let members: [Member]

    init?(url: URL) {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size <= Self.maxArchiveBytes,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        self.init(data: data)
    }

    init?(data: Data) {
        self.data = data
        guard let members = Self.readDirectory(data) else { return nil }
        self.members = members
    }

    var names: [String] { members.map(\.name) }

    /// The decompressed bytes of one member, or nil if it's missing, encrypted,
    /// too large, or malformed.
    func contents(of name: String) -> Data? {
        guard let m = members.first(where: { $0.name == name }),
              m.flags & 0x1 == 0,                                   // encrypted
              m.uncompressedSize <= Self.maxMemberBytes,
              let lfh = Self.u32(data, m.localHeaderOffset), lfh == 0x04034b50,
              let nameLen = Self.u16(data, m.localHeaderOffset + 26),
              let extraLen = Self.u16(data, m.localHeaderOffset + 28) else { return nil }
        let start = m.localHeaderOffset + 30 + Int(nameLen) + Int(extraLen)
        guard start >= 0, m.compressedSize >= 0, start + m.compressedSize <= data.count else { return nil }
        let raw = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + m.compressedSize))

        switch m.method {
        case 0:                                                     // stored
            return raw.count <= Self.maxMemberBytes ? raw : nil
        case 8:                                                     // deflate
            return Self.inflate(raw, expected: m.uncompressedSize)
        default:
            return nil
        }
    }

    // MARK: Parsing

    private static func readDirectory(_ d: Data) -> [Member]? {
        // End of central directory: 22 bytes + up to 64 KB comment, at the end.
        guard d.count >= 22 else { return nil }
        let lowest = max(0, d.count - 22 - 0xFFFF)
        var eocd: Int?
        var i = d.count - 22
        while i >= lowest {
            if u32(d, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard let e = eocd,
              let count = u16(d, e + 10),
              let cdSize = u32(d, e + 12),
              let cdOffset = u32(d, e + 16),
              Int(cdOffset) + Int(cdSize) <= d.count else { return nil }

        var members: [Member] = []
        var p = Int(cdOffset)
        for _ in 0..<Int(count) {
            guard u32(d, p) == 0x02014b50,
                  let flags = u16(d, p + 8),
                  let method = u16(d, p + 10),
                  let comp = u32(d, p + 20),
                  let uncomp = u32(d, p + 24),
                  let nameLen = u16(d, p + 28),
                  let extraLen = u16(d, p + 30),
                  let commentLen = u16(d, p + 32),
                  let local = u32(d, p + 42),
                  p + 46 + Int(nameLen) <= d.count else { return nil }
            let nameData = d.subdata(in: (d.startIndex + p + 46)..<(d.startIndex + p + 46 + Int(nameLen)))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            members.append(Member(name: name, method: method, flags: flags,
                                  compressedSize: Int(comp), uncompressedSize: Int(uncomp),
                                  localHeaderOffset: Int(local)))
            p += 46 + Int(nameLen) + Int(extraLen) + Int(commentLen)
        }
        return members
    }

    /// Raw DEFLATE (COMPRESSION_ZLIB is raw deflate, as ZIP stores it). The
    /// output buffer is the declared size, so a lying header can only truncate.
    private static func inflate(_ raw: Data, expected: Int) -> Data? {
        guard expected > 0 else { return Data() }
        guard expected <= maxMemberBytes else { return nil }
        var out = Data(count: expected)
        let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            raw.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, expected, s, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        out.count = written
        return out
    }

    private static func u16(_ d: Data, _ at: Int) -> UInt16? {
        guard at >= 0, at + 2 <= d.count else { return nil }
        let b = d.startIndex + at
        return UInt16(d[b]) | UInt16(d[b + 1]) << 8
    }

    private static func u32(_ d: Data, _ at: Int) -> UInt32? {
        guard at >= 0, at + 4 <= d.count else { return nil }
        let b = d.startIndex + at
        return UInt32(d[b]) | UInt32(d[b + 1]) << 8 | UInt32(d[b + 2]) << 16 | UInt32(d[b + 3]) << 24
    }
}
