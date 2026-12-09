import Compression
import Foundation

/// The opening bytes of a sector of a CD image kept as a CHD (version 5), read without libchdr. Sega CD and Saturn
/// discs both start with a Mode 1 data track, so the track list can't tell them apart; their boot headers can
/// ("SEGADISCSYSTEM" against "SEGA SEGASATURN "). A PC-FX disc is told from a PC Engine CD by the mark at the start of
/// its first data track ("PC-FX:Hu_CD-ROM"), which is further in. Only the hunk holding the wanted frame is decoded, and
/// only as far as that frame. Hunks compressed with zlib (cdzl, zlib), LZMA (cdlz, lzma), zstd (cdzs, zstd), stored as
/// they are, or copied from another hunk of the same file are read; anything else (FLAC, Huffman, a parent CHD) gives
/// nil, and the caller falls back to its guess from the track list.
enum CHDFirstSector {
    private static let frameBytes = 2448, sectorBytes = 2352

    static func bytes(of url: URL, count: Int = 48) -> [UInt8]? { sector(of: url, frame: 0, count: count) }

    /// The first `count` bytes of one frame's 2352-byte sector (frames counted from the start of the CHD, as chdman
    /// stores them: every track padded to a multiple of four frames).
    static func sector(of url: URL, frame: Int, count: Int) -> [UInt8]? {
        guard count > 0, count <= sectorBytes, frame >= 0, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func read(_ offset: UInt64, _ length: Int) -> [UInt8]? {
            guard length >= 0, (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: length) else { return nil }
            return [UInt8](data)
        }
        guard let header = read(0, 124), header.count == 124, header.starts(with: Array("MComprHD".utf8)),
              number(header, 12, 4) == 5 else { return nil }
        let compressors = (0..<4).map { UInt32(number(header, 16 + $0 * 4, 4)) }
        let logicalBytes = number(header, 32, 8), mapOffset = number(header, 40, 8)
        let hunkBytes = Int(number(header, 56, 4)), unitBytes = Int(number(header, 60, 4))
        guard hunkBytes >= frameBytes, hunkBytes <= 1 << 20, unitBytes > 0 else { return nil }
        let framesPerHunk = hunkBytes / frameBytes
        let hunkCount = Int((logicalBytes + UInt64(hunkBytes) - 1) / UInt64(hunkBytes))
        var hunk = frame / framesPerHunk
        let index = frame % framesPerHunk
        guard hunk < hunkCount else { return nil }

        // Where the hunk is, and how it is stored: a codec tag, or 0 for a hunk stored as it is. A hunk that repeats an
        // earlier one names that hunk instead.
        var located: (offset: UInt64, length: Int, codec: UInt32)?
        if compressors[0] == 0 {
            // An uncompressed CHD's map is one big-endian hunk index per hunk.
            guard let entry = read(mapOffset + UInt64(hunk) * 4, 4), entry.count == 4 else { return nil }
            located = (number(entry, 0, 4) * UInt64(hunkBytes), hunkBytes, 0)
        } else {
            guard let mapHeader = read(mapOffset, 16), mapHeader.count == 16 else { return nil }
            let mapBytes = Int(number(mapHeader, 0, 4))
            guard mapBytes > 0, mapBytes <= 16 << 20, let stream = read(mapOffset + 16, mapBytes) else { return nil }
            let map = CompressedMap(stream: stream, firstOffset: number(mapHeader, 4, 6), lengthBits: Int(mapHeader[12]),
                                    selfBits: Int(mapHeader[13]), parentBits: Int(mapHeader[14]), hunkBytes: hunkBytes,
                                    unitBytes: unitBytes, hunkCount: hunkCount)
            resolve: for _ in 0..<8 {
                guard let entry = map?.entry(hunk) else { return nil }
                switch entry.kind {
                case 0...3: located = (entry.offset, entry.length, compressors[entry.kind])
                case 4: located = (entry.offset, hunkBytes, 0)
                case 5:
                    // A copy of an earlier hunk of this file.
                    guard entry.offset < UInt64(hunk) else { return nil }
                    hunk = Int(entry.offset)
                    continue
                default: return nil
                }
                break resolve
            }
        }
        guard let located, located.length > 0, located.length <= hunkBytes * 2,
              let data = read(located.offset, located.length), data.count == located.length else { return nil }

        let sector: [UInt8]
        switch located.codec {
        case 0:
            let start = index * frameBytes
            guard data.count >= start + count else { return nil }
            sector = Array(data[start..<(start + count)])
        case fourCC("cdzl"), fourCC("cdlz"), fourCC("cdzs"):
            // A CD hunk: a bit per frame for regenerated ECC, the length of the compressed sector data, the sector data
            // (every frame's 2352 bytes back to back), then the subcode, compressed apart.
            let eccBytes = (framesPerHunk + 7) / 8, lengthBytes = hunkBytes < 65536 ? 2 : 3
            guard data.count > eccBytes + lengthBytes else { return nil }
            let length = Int(number(data, eccBytes, lengthBytes)), start = eccBytes + lengthBytes
            let packed = Array(data[start..<min(data.count, start + length)])
            let wanted = index * sectorBytes + count
            let plain = decode(packed, codec: located.codec, upTo: wanted)
            guard plain.count >= wanted else { return nil }
            sector = Array(plain[(index * sectorBytes)..<wanted])
        case fourCC("zlib"), fourCC("lzma"), fourCC("zstd"):
            // A plain codec over the whole hunk: frames of 2352 bytes of sector and 96 of subcode, one after another.
            let wanted = index * frameBytes + count
            let plain = decode(data, codec: located.codec, upTo: wanted)
            guard plain.count >= wanted else { return nil }
            sector = Array(plain[(index * frameBytes)..<wanted])
        default:
            return nil
        }
        return sector
    }

    private static func decode(_ data: [UInt8], codec: UInt32, upTo size: Int) -> [UInt8] {
        switch codec {
        case fourCC("cdzl"), fourCC("zlib"): inflate(data, upTo: size)
        case fourCC("cdlz"), fourCC("lzma"): LZMA.decode(data, upTo: size)
        case fourCC("cdzs"), fourCC("zstd"): zstd(data, upTo: size)
        default: []
        }
    }

    private static func number(_ bytes: [UInt8], _ at: Int, _ length: Int) -> UInt64 {
        bytes[at..<(at + length)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    private static func fourCC(_ tag: String) -> UInt32 { tag.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } }

    /// libchdr's v5 map (decompress_v5_map): a canonical Huffman code over 16 hunk types of up to 8 bits, its code
    /// lengths sent 4 bits at a time with a run-length escape (1, then a length other than 1 and a count less 3); the
    /// type of every hunk, with runs of the last type; then, in the same bit stream, each hunk's length and CRC (for
    /// compressed and stored hunks) or the hunk it repeats.
    private struct CompressedMap {
        let stream: [UInt8], firstOffset: UInt64, lengthBits: Int, selfBits: Int, parentBits: Int
        let hunkBytes: Int, unitBytes: Int, hunkCount: Int

        init?(stream: [UInt8], firstOffset: UInt64, lengthBits: Int, selfBits: Int, parentBits: Int, hunkBytes: Int,
              unitBytes: Int, hunkCount: Int) {
            guard lengthBits <= 32, selfBits <= 32, parentBits <= 32 else { return nil }
            self.stream = stream; self.firstOffset = firstOffset; self.lengthBits = lengthBits; self.selfBits = selfBits
            self.parentBits = parentBits; self.hunkBytes = hunkBytes; self.unitBytes = unitBytes; self.hunkCount = hunkCount
        }

        /// The hunk's type (0-3 a compressor, 4 stored, 5 a copy of hunk `offset`, 6 from the parent) and where it is.
        func entry(_ wanted: Int) -> (kind: Int, offset: UInt64, length: Int)? {
            var bit = 0
            func take(_ count: Int) -> UInt64 {
                var value: UInt64 = 0
                for _ in 0..<count {
                    let byte = bit / 8 < stream.count ? stream[bit / 8] : 0
                    value = (value << 1) | UInt64((byte >> (7 - bit % 8)) & 1)
                    bit += 1
                }
                return value
            }
            var lengths: [Int] = []
            while lengths.count < 16 {
                let first = Int(take(4))
                if first != 1 { lengths.append(first); continue }
                let second = Int(take(4))
                if second == 1 { lengths.append(1); continue }
                let repeats = Int(take(4)) + 3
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
            // A lookup on the next 8 bits: the symbol and its code length.
            var table = [(symbol: Int, length: Int)](repeating: (-1, 0), count: 256)
            for (symbol, length) in lengths.enumerated() where length > 0 {
                let code = starts[length]
                starts[length] += 1
                let shift = 8 - length
                guard (code << shift) < 256 else { return nil }
                for low in 0..<(1 << shift) { table[(code << shift) | low] = (symbol, length) }
            }
            func symbol() -> Int? {
                var peek = 0
                for i in 0..<8 {
                    let at = bit + i
                    let byte = at / 8 < stream.count ? stream[at / 8] : 0
                    peek = (peek << 1) | Int((byte >> (7 - at % 8)) & 1)
                }
                let found = table[peek]
                guard found.symbol >= 0 else { return nil }
                bit += found.length
                return found.symbol
            }

            // Pass 1: every hunk's type.
            var kinds = [UInt8](repeating: 0, count: hunkCount)
            var repeats = 0, last = 0
            for hunk in 0..<hunkCount {
                if repeats > 0 { kinds[hunk] = UInt8(last); repeats -= 1; continue }
                guard let value = symbol() else { return nil }
                if value == 7 { // RLE small
                    guard let count = symbol() else { return nil }
                    kinds[hunk] = UInt8(last); repeats = 2 + count
                } else if value == 8 { // RLE large
                    guard let high = symbol(), let low = symbol() else { return nil }
                    kinds[hunk] = UInt8(last); repeats = 2 + 16 + (high << 4) + low
                } else {
                    kinds[hunk] = UInt8(value); last = value
                }
            }
            // Pass 2: where each hunk is, up to the wanted one.
            var offset = firstOffset, lastSelf: UInt64 = 0, lastParent: UInt64 = 0
            let unitsPerHunk = UInt64(hunkBytes / unitBytes)
            for hunk in 0...wanted {
                var kind = Int(kinds[hunk]), at = offset, length = 0
                switch kind {
                case 0...3:
                    length = Int(take(lengthBits)); offset += UInt64(length); _ = take(16)
                case 4:
                    length = hunkBytes; offset += UInt64(length); _ = take(16)
                case 5:
                    at = take(selfBits); lastSelf = at
                case 6:
                    at = take(parentBits); lastParent = at
                case 9, 10: // the last copied hunk again, or the one after it
                    if kind == 10 { lastSelf += 1 }
                    kind = 5; at = lastSelf
                case 11: // the parent's hunk at the same place
                    kind = 6; at = UInt64(hunk) * UInt64(hunkBytes) / UInt64(unitBytes); lastParent = at
                case 12, 13:
                    if kind == 13 { lastParent += unitsPerHunk }
                    kind = 6; at = lastParent
                default:
                    return nil
                }
                if hunk == wanted { return (kind, at, length) }
            }
            return nil
        }
    }

    /// Raw deflate, as libchdr's zlib codec writes it. A short output is fine: only the first sector is wanted.
    private static func inflate(_ data: [UInt8], upTo size: Int) -> [UInt8] {
        guard !data.isEmpty, size > 0 else { return [] }
        var output = [UInt8](repeating: 0, count: size)
        let written = output.withUnsafeMutableBufferPointer { out in
            data.withUnsafeBufferPointer { input in
                compression_decode_buffer(out.baseAddress!, size, input.baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return Array(output.prefix(written))
    }

    /// One zstd frame, as libchdr's zstd codecs write it, decoded only as far as `size` (Tools/nsz's zstd decoder).
    private static func zstd(_ data: [UInt8], upTo size: Int) -> [UInt8] {
        guard !data.isEmpty, size > 0 else { return [] }
        var output = [UInt8](repeating: 0, count: size)
        let written = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                nsz_zstd_decode_prefix(input.baseAddress, data.count, out.baseAddress, size)
            }
        }
        return Array(output.prefix(written))
    }

    /// A raw LZMA stream, by default with the properties chdman always uses (lc 3, lp 0, pb 2), decoded up to `size` bytes.
    /// 7z archives give theirs in the coder's properties (SevenZipHeader). After the
    /// reference decoder in the LZMA SDK's LzmaSpec.cpp. The whole output is the dictionary, so its size doesn't matter.
    enum LZMA {
        // Offsets into one table of probabilities.
        private static let isMatch = 0, isRep = 192, isRepG0 = 204, isRepG1 = 216, isRepG2 = 228, isRep0Long = 240
        private static let posSlot = 432, posDecoders = 688, align = 803, lengths = 819, repLengths = 1333, literals = 1847
        static func decode(_ data: [UInt8], upTo size: Int, lc: Int = 3, lp: Int = 0, pb: Int = 2) -> [UInt8] {
            guard data.count > 5, (0...8).contains(lc), (0...4).contains(lp), (0...4).contains(pb) else { return [] }
            var probs = [UInt16](repeating: 1024, count: literals + (0x300 << (lc + lp)))
            let posMask = (1 << pb) - 1, literalPosMask = (1 << lp) - 1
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
                let posState = out.count & posMask
                if bit(isMatch + state << 4 + posState) == 0 {
                    let previous = Int(out.last ?? 0)
                    let base = literals + 0x300 * (((out.count & literalPosMask) << lc) + (previous >> (8 - lc)))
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
