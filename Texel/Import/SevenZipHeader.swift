import Foundation

/// The file list of a 7z archive with each file's CRC32, read from the archive's header alone (nothing is unpacked),
/// so arcade sets kept as .7z can be checked by their ROMs' checksums like .zip sets (ArcadeSets). After 7-Zip's
/// 7zFormat.txt. Headers packed with LZMA (7-Zip's default) or stored as they are are read; an encrypted header or another
/// codec gives nil.
enum SevenZipHeader {
    struct File {
        let path: String
        /// Nil for an empty file or a folder, or when the archive keeps no checksum for the file.
        let crc: UInt32?
        let isDirectory: Bool
    }

    private static let signature: [UInt8] = [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]
    /// Headers larger than this aren't read (a ROM set's is a few kilobytes).
    private static let largestHeader = 16 << 20

    static func files(in url: URL) -> [File]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        func read(_ offset: UInt64, _ length: Int) -> [UInt8]? {
            guard length >= 0, (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: length),
                  data.count == length else { return nil }
            return [UInt8](data)
        }
        guard let start = read(0, 32), start.starts(with: signature) else { return nil }
        let nextOffset = little(start, 12, 8), nextSize = little(start, 20, 8), nextCRC = UInt32(little(start, 28, 4))
        guard nextSize > 0, nextSize <= UInt64(largestHeader), nextOffset < UInt64.max - 32 - nextSize,
              var header = read(32 + nextOffset, Int(nextSize)), crc32(header) == nextCRC else { return nil }
        // A packed header: the streams that hold the real one, which may itself be packed again.
        for _ in 0..<4 {
            guard header.first == 0x17 else { break }
            var reader = Reader(bytes: header, at: 1)
            guard let streams = try? reader.streamsInfo(), let folder = streams.folders.first,
                  let packSize = streams.packSizes.first, packSize <= UInt64(largestHeader),
                  let packed = read(32 + streams.packPosition, Int(packSize)),
                  let unpacked = folder.unpack(packed), unpacked.count <= largestHeader else { return nil }
            if let expected = folder.crc, crc32(unpacked) != expected { return nil }
            header = unpacked
        }
        guard header.first == 0x01 else { return nil }
        var reader = Reader(bytes: header, at: 1)
        return try? reader.header()
    }

    // MARK: Reading

    private struct Malformed: Error {}

    fileprivate struct Folder {
        struct Coder {
            let id: [UInt8]
            let properties: [UInt8]
        }
        var coders: [Coder] = []
        var unpackSize: UInt64 = 0
        var crc: UInt32?

        /// The folder's data, when it is one LZMA or copy coder (how 7-Zip packs headers).
        func unpack(_ packed: [UInt8]) -> [UInt8]? {
            guard coders.count == 1, unpackSize <= UInt64(SevenZipHeader.largestHeader) else { return nil }
            let coder = coders[0], size = Int(unpackSize)
            switch coder.id {
            case [0x00]:
                return packed.count >= size ? Array(packed.prefix(size)) : nil
            case [0x03, 0x01, 0x01]:
                guard coder.properties.count >= 5 else { return nil }
                var value = Int(coder.properties[0])
                guard value < 9 * 5 * 5 else { return nil }
                let lc = value % 9; value /= 9
                let lp = value % 5, pb = value / 5
                let out = CHDFirstSector.LZMA.decode(packed, upTo: size, lc: lc, lp: lp, pb: pb)
                return out.count == size ? out : nil
            default:
                return nil
            }
        }
    }

    fileprivate struct StreamsInfo {
        var packPosition: UInt64 = 0
        var packSizes: [UInt64] = []
        var folders: [Folder] = []
        /// Per folder, how many files it holds; then every file's CRC, folder by folder.
        var streamsPerFolder: [Int] = []
        var crcs: [UInt32?] = []
    }

    private struct Reader {
        let bytes: [UInt8]
        var at: Int

        init(bytes: [UInt8], at: Int) {
            self.bytes = bytes
            self.at = at
        }

        mutating func byte() throws -> UInt8 {
            guard at < bytes.count else { throw Malformed() }
            defer { at += 1 }
            return bytes[at]
        }

        mutating func take(_ count: Int) throws -> [UInt8] {
            guard count >= 0, count <= bytes.count - at else { throw Malformed() }
            defer { at += count }
            return Array(bytes[at..<(at + count)])
        }

        /// 7z's variable-length number: the leading 1 bits of the first byte count the bytes that follow (little-endian),
        /// and the rest of the first byte is the top part.
        mutating func number() throws -> UInt64 {
            let first = try byte()
            var mask: UInt8 = 0x80, value: UInt64 = 0
            for i in 0..<8 {
                if first & mask == 0 {
                    return value | (UInt64(first & (mask &- 1)) << (8 * UInt64(i)))
                }
                value |= UInt64(try byte()) << (8 * UInt64(i))
                mask >>= 1
            }
            return value
        }

        mutating func count(_ limit: Int = 1 << 20) throws -> Int {
            let value = try number()
            guard value <= UInt64(limit) else { throw Malformed() }
            return Int(value)
        }

        mutating func bits(_ count: Int) throws -> [Bool] {
            var result: [Bool] = []
            result.reserveCapacity(count)
            var current: UInt8 = 0
            for i in 0..<count {
                if i % 8 == 0 { current = try byte() }
                result.append(current & (0x80 >> UInt8(i % 8)) != 0)
            }
            return result
        }

        /// A digest list: whether every item has a CRC (or a bit per item), then the CRCs of those that do.
        mutating func digests(_ count: Int) throws -> [UInt32?] {
            let allDefined = try byte() != 0
            let defined = try allDefined ? [Bool](repeating: true, count: count) : bits(count)
            var result: [UInt32?] = []
            for has in defined {
                if has { result.append(UInt32(SevenZipHeader.little(try take(4), 0, 4))) } else { result.append(nil) }
            }
            return result
        }

        mutating func skipProperty() throws {
            _ = try take(try count(Int.max >> 1))
        }

        mutating func streamsInfo() throws -> StreamsInfo {
            var info = StreamsInfo()
            var id = try byte()
            if id == 0x06 { // PackInfo
                info.packPosition = try number()
                let streams = try count()
                id = try byte()
                while id != 0x00 {
                    switch id {
                    case 0x09:
                        info.packSizes = []
                        for _ in 0..<streams { info.packSizes.append(try number()) }
                    case 0x0A: _ = try digests(streams)
                    default: try skipProperty()
                    }
                    id = try byte()
                }
                id = try byte()
            }
            if id == 0x07 { // UnPackInfo
                guard try byte() == 0x0B else { throw Malformed() }
                let count = try self.count()
                guard try byte() == 0 else { throw Malformed() } // External
                var outputs: [Int] = []
                var bound: [[Int]] = []
                for _ in 0..<count {
                    var folder = Folder()
                    let coders = try self.count(64)
                    var totalIn = 0, totalOut = 0
                    for _ in 0..<coders {
                        let flags = try byte()
                        let coderID = try take(Int(flags & 0x0F))
                        var ins = 1, outs = 1
                        if flags & 0x10 != 0 { ins = try self.count(64); outs = try self.count(64) }
                        var properties: [UInt8] = []
                        if flags & 0x20 != 0 { properties = try take(try self.count(1 << 16)) }
                        guard flags & 0x80 == 0 else { throw Malformed() } // Alternative methods: never written.
                        folder.coders.append(.init(id: coderID, properties: properties))
                        totalIn += ins; totalOut += outs
                    }
                    guard totalOut >= 1 else { throw Malformed() }
                    var boundOut: [Int] = []
                    for _ in 0..<(totalOut - 1) {
                        _ = try number()
                        boundOut.append(try self.count(64))
                    }
                    let packed = totalIn - (totalOut - 1)
                    guard packed >= 1 else { throw Malformed() }
                    if packed > 1 { for _ in 0..<packed { _ = try number() } }
                    info.folders.append(folder)
                    outputs.append(totalOut)
                    bound.append(boundOut)
                }
                guard try byte() == 0x0C else { throw Malformed() }
                for index in info.folders.indices {
                    var sizes: [UInt64] = []
                    for _ in 0..<outputs[index] { sizes.append(try number()) }
                    // The folder's size is that of its one output no other coder reads.
                    let main = (0..<outputs[index]).first { !bound[index].contains($0) } ?? 0
                    info.folders[index].unpackSize = sizes[main]
                }
                id = try byte()
                while id != 0x00 {
                    switch id {
                    case 0x0A:
                        for (index, crc) in try digests(info.folders.count).enumerated() { info.folders[index].crc = crc }
                    default: try skipProperty()
                    }
                    id = try byte()
                }
                id = try byte()
            }
            info.streamsPerFolder = [Int](repeating: 1, count: info.folders.count)
            info.crcs = info.folders.map(\.crc)
            if id == 0x08 { // SubStreamsInfo
                id = try byte()
                if id == 0x0D {
                    for index in info.folders.indices { info.streamsPerFolder[index] = try count() }
                    id = try byte()
                }
                if id == 0x09 {
                    // Every file's size but the last of each folder; only the CRCs are wanted here.
                    for index in info.folders.indices where info.streamsPerFolder[index] > 1 {
                        for _ in 1..<info.streamsPerFolder[index] { _ = try number() }
                    }
                    id = try byte()
                }
                // CRCs for the streams whose folder doesn't already give one (a folder of one file with a CRC does).
                var crcs: [UInt32?] = []
                var missing = 0
                for (index, folder) in info.folders.enumerated() {
                    let streams = info.streamsPerFolder[index]
                    if !(streams == 1 && folder.crc != nil) { missing += streams }
                }
                var found: [UInt32?] = []
                while id != 0x00 {
                    switch id {
                    case 0x0A: found = try digests(missing)
                    default: try skipProperty()
                    }
                    id = try byte()
                }
                var next = 0
                for (index, folder) in info.folders.enumerated() {
                    let streams = info.streamsPerFolder[index]
                    if streams == 1, let crc = folder.crc {
                        crcs.append(crc)
                    } else {
                        for _ in 0..<streams {
                            crcs.append(next < found.count ? found[next] : nil)
                            next += 1
                        }
                    }
                }
                info.crcs = crcs
                id = try byte()
            }
            guard id == 0x00 else { throw Malformed() }
            return info
        }

        mutating func header() throws -> [File] {
            var id = try byte()
            if id == 0x02 { // ArchiveProperties
                while try byte() != 0x00 { try skipProperty() }
                id = try byte()
            }
            if id == 0x03 { // AdditionalStreamsInfo
                _ = try streamsInfo()
                id = try byte()
            }
            var streams = StreamsInfo()
            if id == 0x04 { // MainStreamsInfo
                streams = try streamsInfo()
                id = try byte()
            }
            guard id == 0x05 else {
                if id == 0x00 { return [] }
                throw Malformed()
            }
            let fileCount = try count()
            var emptyStream = [Bool](repeating: false, count: fileCount)
            var emptyFile: [Bool] = []
            var names: [String] = []
            while true {
                let property = try byte()
                if property == 0x00 { break }
                let size = try count(Int.max >> 1)
                guard size <= bytes.count - at else { throw Malformed() }
                let end = at + size
                switch property {
                case 0x0E: emptyStream = try bits(fileCount)
                case 0x0F: emptyFile = try bits(emptyStream.filter { $0 }.count)
                case 0x11:
                    guard try byte() == 0 else { throw Malformed() } // External
                    var units: [UInt16] = []
                    while at + 1 < end {
                        let unit = UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
                        at += 2
                        if unit == 0 {
                            names.append(String(decoding: units, as: UTF16.self))
                            units = []
                        } else {
                            units.append(unit)
                        }
                    }
                default: break
                }
                at = end
            }
            var files: [File] = []
            var stream = 0, empty = 0
            for index in 0..<fileCount {
                let name = index < names.count ? names[index] : ""
                if emptyStream[index] {
                    let isFile = empty < emptyFile.count && emptyFile[empty]
                    empty += 1
                    files.append(File(path: name, crc: nil, isDirectory: !isFile))
                } else {
                    files.append(File(path: name, crc: stream < streams.crcs.count ? streams.crcs[stream] : nil, isDirectory: false))
                    stream += 1
                }
            }
            return files
        }
    }

    // MARK: Helpers

    fileprivate static func little(_ bytes: [UInt8], _ at: Int, _ length: Int) -> UInt64 {
        (0..<length).reduce(UInt64(0)) { $0 | UInt64(bytes[at + $1]) << (8 * UInt64($1)) }
    }

    private static let crcTable: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}
