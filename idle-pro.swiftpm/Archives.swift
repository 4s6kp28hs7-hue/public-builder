import Foundation
import Compression

// MARK: - Archives: list and extract zip (and .jar .apk .ipa .whl…), tar, tar.gz/tgz, gz, tar.xz/txz, xz
//
// Written with Apple's Compression framework (deflate = COMPRESSION_ZLIB, xz = COMPRESSION_LZMA), no other
// library. Not supported: ZIP64 archives, encrypted zips, bzip2, 7z, rar, dmg.

struct ArchiveEntry: Identifiable, Hashable {
    let id: Int
    let path: String
    let size: Int64           // uncompressed
    let isDirectory: Bool
}

enum ArchiveError: LocalizedError {
    case unsupported(String), damaged(String)
    var errorDescription: String? {
        switch self {
        case .unsupported(let s): return s
        case .damaged(let s): return s
        }
    }
}

enum Archive {
    enum Format { case zip, tar, gzipTar, gzip, xzTar, xz }

    static func format(_ name: String) -> Format? {
        let n = name.lowercased()
        if n.hasSuffix(".tar.gz") || n.hasSuffix(".tgz") { return .gzipTar }
        if n.hasSuffix(".tar.xz") || n.hasSuffix(".txz") { return .xzTar }
        switch Workspace.ext(n) {
        case "zip", "jar", "war", "apk", "ipa", "whl", "egg", "nupkg", "xpi", "epub": return .zip
        case "tar": return .tar
        case "gz", "z": return .gzip
        case "xz", "lzma": return .xz
        default: return nil
        }
    }

    static func unsupportedReason(_ name: String) -> String {
        switch Workspace.ext(name.lowercased()) {
        case "7z": return "7-Zip archives can't be opened on the iPad yet."
        case "rar": return "RAR archives can't be opened (the format isn't free to implement)."
        case "bz2", "tbz": return "bzip2 archives can't be opened yet."
        case "dmg", "iso", "pkg", "deb", "rpm": return "Disk images and installers can't be opened on the iPad."
        default: return "This kind of archive can't be opened yet."
        }
    }

    // MARK: Listing

    static func list(_ data: Data, name: String) throws -> [ArchiveEntry] {
        guard let f = format(name) else { throw ArchiveError.unsupported(unsupportedReason(name)) }
        switch f {
        case .zip: return try zipEntries(data).enumerated().map { i, e in
            ArchiveEntry(id: i, path: e.name, size: Int64(e.size), isDirectory: e.name.hasSuffix("/")) }
        case .tar: return tarEntries(data).enumerated().map { i, e in
            ArchiveEntry(id: i, path: e.name, size: Int64(e.data.count), isDirectory: e.isDir) }
        case .gzipTar: return tarEntries(try gunzip(data)).enumerated().map { i, e in
            ArchiveEntry(id: i, path: e.name, size: Int64(e.data.count), isDirectory: e.isDir) }
        case .xzTar: return tarEntries(try unxz(data)).enumerated().map { i, e in
            ArchiveEntry(id: i, path: e.name, size: Int64(e.data.count), isDirectory: e.isDir) }
        case .gzip:
            let d = try gunzip(data)
            return [ArchiveEntry(id: 0, path: innerName(name, ".gz"), size: Int64(d.count), isDirectory: false)]
        case .xz:
            let d = try unxz(data)
            return [ArchiveEntry(id: 0, path: innerName(name, ".xz"), size: Int64(d.count), isDirectory: false)]
        }
    }

    // MARK: Extracting: every file, in a new folder next to the archive

    // returns (relative path, data) of the files; directories are implied by the paths
    static func files(_ data: Data, name: String) throws -> [(String, Data)] {
        guard let f = format(name) else { throw ArchiveError.unsupported(unsupportedReason(name)) }
        switch f {
        case .zip:
            return try zipEntries(data).filter { !$0.name.hasSuffix("/") }.map { ($0.name, try zipData(data, $0)) }
        case .tar: return tarEntries(data).filter { !$0.isDir }.map { ($0.name, $0.data) }
        case .gzipTar: return tarEntries(try gunzip(data)).filter { !$0.isDir }.map { ($0.name, $0.data) }
        case .xzTar: return tarEntries(try unxz(data)).filter { !$0.isDir }.map { ($0.name, $0.data) }
        case .gzip: return [(innerName(name, ".gz"), try gunzip(data))]
        case .xz: return [(innerName(name, ".xz"), try unxz(data))]
        }
    }

    // a path inside an archive that is safe to write (no "..", no absolute paths)
    static func safePath(_ p: String) -> String? {
        let parts = p.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
        guard !parts.isEmpty, !parts.contains(".."), !p.hasPrefix("/") else { return nil }
        if parts.first == "__MACOSX" { return nil }
        return parts.joined(separator: "/")
    }

    static func innerName(_ name: String, _ suffix: String) -> String {
        let n = (name as NSString).lastPathComponent
        return n.lowercased().hasSuffix(suffix) ? String(n.dropLast(suffix.count)) : n + ".out"
    }

    // MARK: ZIP

    struct ZipItem {
        let name: String
        let method: Int
        let compressed: Int
        let size: Int
        let offset: Int
        let flags: Int
    }

    private static func u16(_ d: Data, _ i: Int) -> Int {
        Int(d[d.startIndex + i]) | Int(d[d.startIndex + i + 1]) << 8
    }
    private static func u32(_ d: Data, _ i: Int) -> Int {
        u16(d, i) | u16(d, i + 2) << 16
    }

    static func zipEntries(_ d: Data) throws -> [ZipItem] {
        guard d.count >= 22 else { throw ArchiveError.damaged("The zip file is empty or damaged.") }
        // End of central directory: at most 64 KB of comment from the end
        var eocd = -1
        var i = d.count - 22
        let stop = max(0, d.count - 22 - 65_535)
        while i >= stop {
            if u32(d, i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ArchiveError.damaged("This isn't a valid zip file.") }
        let count = u16(d, eocd + 10)
        let cdOffset = u32(d, eocd + 16)
        if count == 0xFFFF || cdOffset == 0xFFFF_FFFF {
            throw ArchiveError.unsupported("This zip is in the ZIP64 format (very large), which can't be opened yet.")
        }
        var out: [ZipItem] = []
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= d.count, u32(d, p) == 0x0201_4B50 else { break }
            let flags = u16(d, p + 8)
            let method = u16(d, p + 10)
            let comp = u32(d, p + 20)
            let size = u32(d, p + 24)
            let nlen = u16(d, p + 28), xlen = u16(d, p + 30), clen = u16(d, p + 32)
            let off = u32(d, p + 42)
            guard p + 46 + nlen <= d.count else { break }
            let nameData = d.subdata(in: (d.startIndex + p + 46)..<(d.startIndex + p + 46 + nlen))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            out.append(ZipItem(name: name, method: method, compressed: comp, size: size, offset: off, flags: flags))
            p += 46 + nlen + xlen + clen
        }
        return out
    }

    static func zipData(_ d: Data, _ e: ZipItem) throws -> Data {
        if e.flags & 1 != 0 { throw ArchiveError.unsupported("\(e.name) is encrypted (password-protected zip).") }
        let h = e.offset
        guard h + 30 <= d.count, u32(d, h) == 0x0403_4B50 else { throw ArchiveError.damaged("The zip file is damaged.") }
        let start = h + 30 + u16(d, h + 26) + u16(d, h + 28)
        guard start + e.compressed <= d.count else { throw ArchiveError.damaged("The zip file is cut short.") }
        let raw = d.subdata(in: (d.startIndex + start)..<(d.startIndex + start + e.compressed))
        switch e.method {
        case 0: return raw
        case 8: return try decode(raw, algorithm: COMPRESSION_ZLIB, expected: e.size)
        default: throw ArchiveError.unsupported("\(e.name) uses a compression method that isn't supported (\(e.method)).")
        }
    }

    // MARK: TAR

    struct TarItem { let name: String; let data: Data; let isDir: Bool }

    static func tarEntries(_ d: Data) -> [TarItem] {
        var out: [TarItem] = []
        var p = 0
        var longName: String?
        func field(_ off: Int, _ len: Int) -> String {
            let s = d.startIndex + p + off
            let bytes = d[s..<(s + len)].prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        while p + 512 <= d.count {
            let name = field(0, 100)
            if name.isEmpty { break }
            let sizeText = field(124, 12).trimmingCharacters(in: .whitespaces)
            let size = Int(sizeText, radix: 8) ?? 0
            let type = d[d.startIndex + p + 156]
            let magic = field(257, 6)
            let prefix = magic.hasPrefix("ustar") ? field(345, 155) : ""
            let start = p + 512
            let end = min(d.count, start + size)
            let body = d.subdata(in: (d.startIndex + start)..<(d.startIndex + end))
            var full = prefix.isEmpty ? name : prefix + "/" + name
            if let l = longName { full = l; longName = nil }
            switch type {
            case UInt8(ascii: "L"):     // GNU long name for the next entry
                longName = String(decoding: body.prefix { $0 != 0 }, as: UTF8.self)
            case UInt8(ascii: "x"), UInt8(ascii: "g"):     // pax headers: a "path=" may rename the next entry
                let text = String(decoding: body, as: UTF8.self)
                for line in text.split(separator: "\n") {
                    if let r = line.range(of: " path=") { longName = String(line[r.upperBound...]) }
                }
            case UInt8(ascii: "5"):
                out.append(TarItem(name: full.hasSuffix("/") ? full : full + "/", data: Data(), isDir: true))
            case 0, UInt8(ascii: "0"), UInt8(ascii: "7"):
                out.append(TarItem(name: full, data: body, isDir: false))
            default:
                break          // links, devices: skipped
            }
            p = start + ((size + 511) / 512) * 512
        }
        return out
    }

    // MARK: gzip and xz

    static func gunzip(_ d: Data) throws -> Data {
        guard d.count > 18, d[d.startIndex] == 0x1F, d[d.startIndex + 1] == 0x8B, d[d.startIndex + 2] == 8 else {
            throw ArchiveError.damaged("This isn't a valid gzip file.")
        }
        let flags = d[d.startIndex + 3]
        var p = 10
        if flags & 4 != 0 { p += 2 + u16(d, p) }                                   // FEXTRA
        if flags & 8 != 0 { while p < d.count && d[d.startIndex + p] != 0 { p += 1 }; p += 1 }     // FNAME
        if flags & 16 != 0 { while p < d.count && d[d.startIndex + p] != 0 { p += 1 }; p += 1 }    // FCOMMENT
        if flags & 2 != 0 { p += 2 }                                               // FHCRC
        guard p < d.count - 8 else { throw ArchiveError.damaged("The gzip file is damaged.") }
        let raw = d.subdata(in: (d.startIndex + p)..<(d.startIndex + d.count - 8))
        return try stream(raw, algorithm: COMPRESSION_ZLIB)
    }

    static func unxz(_ d: Data) throws -> Data {
        try stream(d, algorithm: COMPRESSION_LZMA)
    }

    // one block whose size is known (zip)
    private static func decode(_ src: Data, algorithm: compression_algorithm, expected: Int) throws -> Data {
        if expected == 0 { return Data() }
        var dst = Data(count: expected)
        let n = dst.withUnsafeMutableBytes { (o: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (i: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, expected,
                                          i.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, algorithm)
            }
        }
        guard n == expected else { throw ArchiveError.damaged("A file of the archive couldn't be decompressed.") }
        return dst
    }

    // a stream of unknown size (gzip, xz)
    private static func stream(_ src: Data, algorithm: compression_algorithm) throws -> Data {
        var out = Data()
        let bufSize = 1 << 16
        let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { dstBuf.deallocate() }
        var s = compression_stream(dst_ptr: dstBuf, dst_size: bufSize, src_ptr: UnsafePointer(dstBuf), src_size: 0, state: nil)
        guard compression_stream_init(&s, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else {
            throw ArchiveError.damaged("The archive couldn't be read.")
        }
        defer { compression_stream_destroy(&s) }
        try src.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            s.src_ptr = base
            s.src_size = src.count
            while true {
                s.dst_ptr = dstBuf
                s.dst_size = bufSize
                let st = compression_stream_process(&s, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                out.append(dstBuf, count: bufSize - s.dst_size)
                if st == COMPRESSION_STATUS_END { break }
                if st == COMPRESSION_STATUS_ERROR { throw ArchiveError.damaged("The archive is damaged.") }
                if out.count > 1_500_000_000 { throw ArchiveError.unsupported("The archive is too big to open on the iPad.") }
            }
        }
        return out
    }
}
