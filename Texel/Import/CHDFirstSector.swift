import Compression
import Foundation

/// The opening bytes of the first sector of a CD image kept as a CHD (version 5), read without libchdr. Sega CD and Saturn
/// discs both start with a Mode 1 data track, so the track list can't tell them apart; their boot headers can
/// ("SEGADISCSYSTEM" against "SEGA SEGASATURN "). Only the first hunk is decoded, and only as far as its first sector.
/// Hunks compressed with zlib (cdzl), LZMA (cdlz) or stored as they are are read; anything else (zstd, a parent CHD) gives
/// nil, and the caller falls back to its guess from the track list.
enum CHDFirstSector {
    private static let frameBytes = 2448, sectorBytes = 2352

    static func bytes(of url: URL, count: Int = 48) -> [UInt8]? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func read(_ offset: UInt64, _ length: Int) -> [UInt8]? {
            guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: length) else { return nil }
            return [UInt8](data)
        }
        guard let header = read(0, 124), header.count == 124, header.starts(with: Array("MComprHD".utf8)),
              number(header, 12, 4) == 5 else { return nil }
        let compressors = (0..<4).map { UInt32(number(header, 16 + $0 * 4, 4)) }
        let mapOffset = number(header, 40, 8), hunkBytes = Int(number(header, 56, 4))
        guard hunkBytes >= frameBytes, hunkBytes <= 1 << 20 else { return nil }

        // Where hunk 0 is, and how it is stored: a codec tag, or 0 for a hunk stored as it is.
        let offset: UInt64, codec: UInt32
        if compressors[0] == 0 {
            // An uncompressed CHD's map is one big-endian hunk index per hunk.
            guard let entry = read(mapOffset, 4), entry.count == 4 else { return nil }
            offset = number(entry, 0, 4) * UInt64(hunkBytes)
            codec = 0
        } else {
            // A compressed map: a 16-byte header (map size, offset of the first hunk, ...), then a bit stream that opens
            // with a Huffman table of the 16 hunk types and then the type of every hunk, hunk 0 first.
            guard let mapHeader = read(mapOffset, 16), mapHeader.count == 16,
                  let stream = read(mapOffset + 16, 64), let type = firstHunkType(stream) else { return nil }
            offset = number(mapHeader, 4, 6)
            switch type {
            case 0...3: codec = compressors[type]
            case 4: codec = 0
            default: return nil
            }
        }
        guard let hunk = read(offset, hunkBytes), !hunk.isEmpty else { return nil }

        let sector: [UInt8]
        switch codec {
        case 0:
            sector = Array(hunk.prefix(sectorBytes))
        case fourCC("cdzl"), fourCC("cdlz"):
            // A CD hunk: a bit per frame for regenerated ECC, the length of the compressed sector data, the sector data
            // (every frame's 2352 bytes back to back), then the subcode, compressed apart.
            let frames = hunkBytes / frameBytes
            let eccBytes = (frames + 7) / 8, lengthBytes = hunkBytes < 65536 ? 2 : 3
            guard hunk.count > eccBytes + lengthBytes else { return nil }
            let length = Int(number(hunk, eccBytes, lengthBytes)), start = eccBytes + lengthBytes
            let data = Array(hunk[start..<min(hunk.count, start + length)])
            sector = codec == fourCC("cdzl") ? inflate(data, upTo: sectorBytes) : LZMA.decode(data, upTo: sectorBytes)
        default:
            return nil
        }
        return sector.count >= count ? Array(sector.prefix(count)) : nil
    }

    private static func number(_ bytes: [UInt8], _ at: Int, _ length: Int) -> UInt64 {
        bytes[at..<(at + length)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    private static func fourCC(_ tag: String) -> UInt32 { tag.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } }

    /// libchdr's map decoder: a canonical Huffman code over 16 symbols of up to 8 bits, its code lengths sent 4 bits at a
    /// time with a run-length escape (1, then a length other than 1 and a count less 3).
    private static func firstHunkType(_ stream: [UInt8]) -> Int? {
        var bit = 0
        func take(_ count: Int) -> Int {
            var value = 0
            for _ in 0..<count {
                let byte = bit / 8 < stream.count ? stream[bit / 8] : 0
                value = (value << 1) | Int((byte >> (7 - bit % 8)) & 1)
                bit += 1
            }
            return value
        }
        var lengths: [Int] = []
        while lengths.count < 16 {
            let first = take(4)
            if first != 1 { lengths.append(first); continue }
            let second = take(4)
            if second == 1 { lengths.append(1); continue }
            let repeats = take(4) + 3
            guard lengths.count + repeats <= 16 else { return nil }
            lengths += Array(repeating: second, count: repeats)
        }
        guard lengths.allSatisfy({ $0 <= 8 }) else { return nil }
        // Codes go out longest first, as huffman_assign_canonical_codes does.
        var starts = [Int](repeating: 0, count: 33)
        for length in lengths where length > 0 { starts[length] += 1 }
        var next = 0
        for length in stride(from: 32, through: 1, by: -1) {
            let count = starts[length]
            starts[length] = next
            next = (next + count) >> 1
        }
        var codes = [Int](repeating: -1, count: 16)
        for (symbol, length) in lengths.enumerated() where length > 0 {
            codes[symbol] = starts[length]
            starts[length] += 1
        }
        var code = 0
        for length in 1...8 {
            code = (code << 1) | take(1)
            if let symbol = lengths.indices.first(where: { lengths[$0] == length && codes[$0] == code }) { return symbol }
        }
        return nil
    }

    /// Raw deflate, as libchdr's zlib codec writes it. A short output is fine: only the first sector is wanted.
    private static func inflate(_ data: [UInt8], upTo size: Int) -> [UInt8] {
        guard !data.isEmpty else { return [] }
        var output = [UInt8](repeating: 0, count: size)
        let written = output.withUnsafeMutableBufferPointer { out in
            data.withUnsafeBufferPointer { input in
                compression_decode_buffer(out.baseAddress!, size, input.baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return Array(output.prefix(written))
    }

    /// A raw LZMA stream with the properties chdman always uses (lc 3, lp 0, pb 2), decoded up to `size` bytes. After the
    /// reference decoder in the LZMA SDK's LzmaSpec.cpp. The whole output is the dictionary, so its size doesn't matter.
    enum LZMA {
        // Offsets into one table of probabilities.
        private static let isMatch = 0, isRep = 192, isRepG0 = 204, isRepG1 = 216, isRepG2 = 228, isRep0Long = 240
        private static let posSlot = 432, posDecoders = 688, align = 803, lengths = 819, repLengths = 1333, literals = 1847
        private static let tableSize = literals + 0x300 << 3

        static func decode(_ data: [UInt8], upTo size: Int) -> [UInt8] {
            guard data.count > 5 else { return [] }
            var probs = [UInt16](repeating: 1024, count: tableSize)
            var input = 1 // The first byte of the range coder is always zero.
            var range: UInt32 = 0xFFFF_FFFF, code: UInt32 = 0
            func nextByte() -> UInt32 {
                defer { input += 1 }
                return input < data.count ? UInt32(data[input]) : 0
            }
            for _ in 0..<4 { code = (code << 8) | nextByte() }
            func normalize() {
                if range < 1 << 24 { range <<= 8; code = (code << 8) | nextByte() }
            }
            func bit(_ index: Int) -> Int {
                let p = UInt32(probs[index]), bound = (range >> 11) &* p
                if code < bound {
                    probs[index] = UInt16(p + ((2048 - p) >> 5)); range = bound; normalize(); return 0
                }
                probs[index] = UInt16(p - (p >> 5)); code &-= bound; range &-= bound; normalize(); return 1
            }
            func direct(_ count: Int) -> UInt32 {
                var result: UInt32 = 0
                for _ in 0..<count {
                    range >>= 1
                    code &-= range
                    let t = 0 &- (code >> 31)
                    code &+= range & t
                    normalize()
                    result = (result << 1) &+ (t &+ 1)
                }
                return result
            }
            func tree(_ base: Int, _ bits: Int) -> Int {
                var m = 1
                for _ in 0..<bits { m = (m << 1) + bit(base + m) }
                return m - (1 << bits)
            }
            func reverseTree(_ base: Int, _ bits: Int) -> Int {
                var m = 1, symbol = 0
                for i in 0..<bits {
                    let b = bit(base + m)
                    m = (m << 1) + b
                    symbol |= b << i
                }
                return symbol
            }
            // Choice, second choice, eight 3-bit low trees, eight 3-bit middle trees, one 8-bit high tree.
            func length(_ base: Int, _ posState: Int) -> Int {
                if bit(base) == 0 { return tree(base + 2 + posState * 8, 3) }
                if bit(base + 1) == 0 { return 8 + tree(base + 2 + 128 + posState * 8, 3) }
                return 16 + tree(base + 2 + 256, 8)
            }

            var out: [UInt8] = []
            out.reserveCapacity(size)
            var state = 0, rep0 = 0, rep1 = 0, rep2 = 0, rep3 = 0
            while out.count < size {
                let posState = out.count & 3
                if bit(isMatch + state << 4 + posState) == 0 {
                    let previous = Int(out.last ?? 0)
                    let base = literals + 0x300 * (previous >> 5)
                    var symbol = 1
                    if state >= 7, out.count > rep0 {
                        var matchByte = Int(out[out.count - rep0 - 1])
                        while symbol < 0x100 {
                            let matchBit = (matchByte >> 7) & 1
                            matchByte = (matchByte << 1) & 0xFF
                            let b = bit(base + ((1 + matchBit) << 8) + symbol)
                            symbol = (symbol << 1) | b
                            if matchBit != b { break }
                        }
                    }
                    while symbol < 0x100 { symbol = (symbol << 1) | bit(base + symbol) }
                    out.append(UInt8(symbol - 0x100))
                    state = state < 4 ? 0 : (state < 10 ? state - 3 : state - 6)
                    continue
                }
                var count: Int
                if bit(isRep + state) != 0 {
                    guard !out.isEmpty else { break }
                    if bit(isRepG0 + state) == 0 {
                        if bit(isRep0Long + state << 4 + posState) == 0 {
                            state = state < 7 ? 9 : 11
                            guard out.count > rep0 else { break }
                            out.append(out[out.count - rep0 - 1])
                            continue
                        }
                    } else {
                        let distance: Int
                        if bit(isRepG1 + state) == 0 {
                            distance = rep1
                        } else {
                            if bit(isRepG2 + state) == 0 {
                                distance = rep2
                            } else {
                                distance = rep3
                                rep3 = rep2
                            }
                            rep2 = rep1
                        }
                        rep1 = rep0
                        rep0 = distance
                    }
                    count = length(repLengths, posState)
                    state = state < 7 ? 8 : 11
                } else {
                    rep3 = rep2; rep2 = rep1; rep1 = rep0
                    count = length(lengths, posState)
                    state = state < 7 ? 7 : 10
                    let slot = tree(posSlot + min(count, 3) << 6, 6)
                    var distance: UInt32
                    if slot < 4 {
                        distance = UInt32(slot)
                    } else {
                        let directBits = (slot >> 1) - 1
                        let start = (2 | (slot & 1)) << directBits
                        distance = UInt32(start)
                        if slot < 14 {
                            distance &+= UInt32(reverseTree(posDecoders + start - slot, directBits))
                        } else {
                            distance &+= direct(directBits - 4) << 4
                            distance &+= UInt32(reverseTree(align, 4))
                        }
                    }
                    if distance == 0xFFFF_FFFF { break } // The end marker.
                    rep0 = Int(distance)
                }
                guard out.count > rep0 else { break }
                for _ in 0..<(count + 2) where out.count < size { out.append(out[out.count - rep0 - 1]) }
            }
            return out
        }
    }
}
