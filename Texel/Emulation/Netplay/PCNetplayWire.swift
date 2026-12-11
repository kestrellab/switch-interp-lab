import Compression
import CryptoKit
import Foundation

// The byte-level pieces of Kestrel Lab for Windows' netplay (its src/Kestrel/Netplay and docs/netplay.md), so a phone
// can play with a PC: IPv4 addresses as the PC writes them, little-endian numbers, STUN and TURN messages, zlib (the
// PC's ZLibStream) and the CRC-32 the PC identifies games by. Everything here must stay byte for byte what the PC sends.

/// An IPv4 address and port. `address` is in host order: 1.2.3.4 is 0x01020304.
struct PCEndpoint: Hashable, CustomStringConvertible {
    var address: UInt32
    var port: UInt16

    init(address: UInt32, port: UInt16) {
        self.address = address
        self.port = port
    }

    init(octets: [UInt8], port: UInt16) {
        address = octets.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        self.port = port
    }

    /// "1.2.3.4:5678", as .NET's IPEndPoint writes and parses an IPv4 endpoint. IPv6 candidates are skipped.
    init?(parsing text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("["), let colon = trimmed.lastIndex(of: ":") else { return nil }
        let host = trimmed[trimmed.startIndex..<colon]
        guard let port = UInt16(trimmed[trimmed.index(after: colon)...]) else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [UInt8] = []
        for part in parts {
            guard let value = UInt8(part) else { return nil }
            octets.append(value)
        }
        self.init(octets: octets, port: port)
    }

    var octets: [UInt8] { [UInt8(address >> 24 & 0xFF), UInt8(address >> 16 & 0xFF), UInt8(address >> 8 & 0xFF), UInt8(address & 0xFF)] }

    var description: String { octets.map { String($0) }.joined(separator: ".") + ":" + String(port) }

    var isLoopback: Bool { address >> 24 == 127 }

    /// An address on the internet (not a home network, loopback, link-local or a carrier's shared range): the same test
    /// as the PC's NetplaySession.IsPublic.
    var isPublic: Bool {
        let b = octets
        if isLoopback { return false }
        return b[0] != 10 && !(b[0] == 172 && b[1] >= 16 && b[1] < 32) && !(b[0] == 192 && b[1] == 168) && !(b[0] == 169 && b[1] == 254)
            && !(b[0] == 100 && b[1] >= 64 && b[1] < 128)
    }

    var sockaddr: sockaddr_in {
        var value = sockaddr_in()
        value.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        value.sin_family = sa_family_t(AF_INET)
        value.sin_port = port.bigEndian
        value.sin_addr = in_addr(s_addr: address.bigEndian)
        return value
    }

    init(_ value: sockaddr_in) {
        address = UInt32(bigEndian: value.sin_addr.s_addr)
        port = UInt16(bigEndian: value.sin_port)
    }
}

/// Little-endian numbers in byte arrays, as the PC's BinaryPrimitives writes them.
enum PCBytes {
    static func int32(_ bytes: [UInt8], _ at: Int) -> Int32 {
        guard at >= 0, at + 4 <= bytes.count else { return 0 }
        let value = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        return Int32(bitPattern: value)
    }

    static func int16(_ bytes: [UInt8], _ at: Int) -> Int16 {
        guard at >= 0, at + 2 <= bytes.count else { return 0 }
        return Int16(bitPattern: UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8)
    }

    static func int64(_ bytes: [UInt8], _ at: Int) -> Int64 {
        guard at >= 0, at + 8 <= bytes.count else { return 0 }
        var value: UInt64 = 0
        for index in (0..<8).reversed() { value = value << 8 | UInt64(bytes[at + index]) }
        return Int64(bitPattern: value)
    }

    static func put(_ value: Int32, into bytes: inout [UInt8], at: Int) {
        let raw = UInt32(bitPattern: value)
        for index in 0..<4 { bytes[at + index] = UInt8(raw >> (8 * UInt32(index)) & 0xFF) }
    }

    static func put(_ value: Int16, into bytes: inout [UInt8], at: Int) {
        let raw = UInt16(bitPattern: value)
        bytes[at] = UInt8(raw & 0xFF)
        bytes[at + 1] = UInt8(raw >> 8)
    }

    static func put(_ value: Int64, into bytes: inout [UInt8], at: Int) {
        let raw = UInt64(bitPattern: value)
        for index in 0..<8 { bytes[at + index] = UInt8(raw >> (8 * UInt64(index)) & 0xFF) }
    }

    static func bigEndian16(_ bytes: [UInt8], _ at: Int) -> UInt16 {
        guard at >= 0, at + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[at]) << 8 | UInt16(bytes[at + 1])
    }

    static func bigEndian32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        guard at >= 0, at + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
    }

    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}

/// STUN (RFC 5389) and TURN (RFC 5766) messages, as the PC's Netplay/Stun.cs builds and reads them.
enum PCStun {
    static let magic: UInt32 = 0x2112_A442
    static let bindingRequest: UInt16 = 0x0001, allocateRequest: UInt16 = 0x0003, refreshRequest: UInt16 = 0x0004,
        createPermissionRequest: UInt16 = 0x0008, sendIndication: UInt16 = 0x0016, dataIndication: UInt16 = 0x0017
    static let attrMapped: UInt16 = 0x0001, attrUsername: UInt16 = 0x0006, attrIntegrity: UInt16 = 0x0008, attrError: UInt16 = 0x0009,
        attrLifetime: UInt16 = 0x000D, attrPeer: UInt16 = 0x0012, attrData: UInt16 = 0x0013, attrRealm: UInt16 = 0x0014,
        attrNonce: UInt16 = 0x0015, attrRelayed: UInt16 = 0x0016, attrTransport: UInt16 = 0x0019, attrXorMapped: UInt16 = 0x0020

    /// A STUN message: the first two bits are 0 and the magic cookie sits at 4. (Kestrel's own packets start with 0xC5.)
    static func isStun(_ data: [UInt8]) -> Bool {
        data.count >= 20 && data[0] & 0xC0 == 0 && PCBytes.bigEndian32(data, 4) == magic
    }

    static func type(_ data: [UInt8]) -> UInt16 { PCBytes.bigEndian16(data, 0) }

    static func transaction(_ data: [UInt8]) -> String { data.count >= 20 ? PCBytes.hex(Array(data[8..<20])) : "" }

    struct Builder {
        private(set) var bytes: [UInt8]
        let transactionID: [UInt8]

        init(_ type: UInt16) {
            var generator = SystemRandomNumberGenerator()
            transactionID = (0..<12).map { _ in UInt8.random(in: 0...255, using: &generator) }
            bytes = [UInt8(type >> 8), UInt8(type & 0xFF), 0, 0]
            bytes += [UInt8(magic >> 24 & 0xFF), UInt8(magic >> 16 & 0xFF), UInt8(magic >> 8 & 0xFF), UInt8(magic & 0xFF)]
            bytes += transactionID
        }

        var transaction: String { PCBytes.hex(transactionID) }

        @discardableResult
        mutating func add(_ attribute: UInt16, _ value: [UInt8]) -> Builder {
            bytes += [UInt8(attribute >> 8), UInt8(attribute & 0xFF), UInt8(value.count >> 8 & 0xFF), UInt8(value.count & 0xFF)]
            bytes += value
            while bytes.count % 4 != 0 { bytes.append(0) }
            return self
        }

        @discardableResult
        mutating func add(_ attribute: UInt16, _ value: String) -> Builder { add(attribute, Array(value.utf8)) }

        @discardableResult
        mutating func addAddress(_ attribute: UInt16, _ endpoint: PCEndpoint) -> Builder {
            add(attribute, PCStun.xorAddress(endpoint))
        }

        /// The finished message; with a key, MESSAGE-INTEGRITY with TURN's long-term key, MD5(username:realm:password).
        func build(key: [UInt8]? = nil) -> [UInt8] {
            var copy = self
            if let key {
                copy.setLength(copy.bytes.count - 20 + 24)
                let mac = HMAC<Insecure.SHA1>.authenticationCode(for: copy.bytes, using: SymmetricKey(data: key))
                copy.add(attrIntegrity, Array(mac))
            }
            copy.setLength(copy.bytes.count - 20)
            return copy.bytes
        }

        private mutating func setLength(_ length: Int) {
            bytes[2] = UInt8(length >> 8 & 0xFF)
            bytes[3] = UInt8(length & 0xFF)
        }
    }

    static func longTermKey(username: String, realm: String, password: String) -> [UInt8] {
        Array(Insecure.MD5.hash(data: Data("\(username):\(realm):\(password)".utf8)))
    }

    /// The attributes of a message, by type (the first of each).
    static func attributes(_ data: [UInt8]) -> [UInt16: [UInt8]] {
        var found: [UInt16: [UInt8]] = [:]
        guard data.count >= 20 else { return found }
        let length = min(Int(PCBytes.bigEndian16(data, 2)) + 20, data.count)
        var at = 20
        while at + 4 <= length {
            let type = PCBytes.bigEndian16(data, at)
            let size = Int(PCBytes.bigEndian16(data, at + 2))
            if at + 4 + size > length { break }
            if found[type] == nil { found[type] = Array(data[(at + 4)..<(at + 4 + size)]) }
            at += 4 + (size + 3) / 4 * 4
        }
        return found
    }

    static func errorCode(_ attributes: [UInt16: [UInt8]]) -> Int {
        guard let error = attributes[attrError], error.count >= 4 else { return 0 }
        return Int(error[2]) * 100 + Int(error[3])
    }

    static func xorAddress(_ endpoint: PCEndpoint) -> [UInt8] {
        var value = [UInt8](repeating: 0, count: 8)
        value[1] = 1 // IPv4
        let port = endpoint.port ^ UInt16(magic >> 16)
        value[2] = UInt8(port >> 8)
        value[3] = UInt8(port & 0xFF)
        let address = endpoint.address ^ magic
        value[4] = UInt8(address >> 24 & 0xFF)
        value[5] = UInt8(address >> 16 & 0xFF)
        value[6] = UInt8(address >> 8 & 0xFF)
        value[7] = UInt8(address & 0xFF)
        return value
    }

    static func readXorAddress(_ value: [UInt8]?) -> PCEndpoint? {
        guard let value, value.count >= 8, value[1] == 1 else { return nil }
        let port = PCBytes.bigEndian16(value, 2) ^ UInt16(magic >> 16)
        let address = PCBytes.bigEndian32(value, 4) ^ magic
        return PCEndpoint(address: address, port: port)
    }

    static func readPlainAddress(_ value: [UInt8]?) -> PCEndpoint? {
        guard let value, value.count >= 8, value[1] == 1 else { return nil }
        return PCEndpoint(address: PCBytes.bigEndian32(value, 4), port: PCBytes.bigEndian16(value, 2))
    }

    static let transportUDP: [UInt8] = [17, 0, 0, 0]

    static func lifetime(_ seconds: UInt32) -> [UInt8] {
        [UInt8(seconds >> 24 & 0xFF), UInt8(seconds >> 16 & 0xFF), UInt8(seconds >> 8 & 0xFF), UInt8(seconds & 0xFF)]
    }
}

/// zlib streams (RFC 1950) as .NET's ZLibStream writes and reads them: a two-byte header, raw DEFLATE (which is what
/// Apple's COMPRESSION_ZLIB produces and takes), then the Adler-32 of the data, big-endian.
enum PCZlib {
    static func compress(_ input: [UInt8]) -> [UInt8] {
        var output: [UInt8] = [0x78, 0x01]
        output += deflate(input) ?? stored(input)
        let adler = adler32(input)
        output += [UInt8(adler >> 24 & 0xFF), UInt8(adler >> 16 & 0xFF), UInt8(adler >> 8 & 0xFF), UInt8(adler & 0xFF)]
        return output
    }

    /// The original bytes, which must be exactly `length` long.
    static func decompress(_ input: [UInt8], length: Int) -> [UInt8]? {
        guard length > 0, length <= 256 << 20, input.count > 6, input[0] & 0x0F == 8, input[1] & 0x20 == 0 else { return nil }
        let body = Array(input[2..<(input.count - 4)])
        let capacity = length + 64
        var output = [UInt8](repeating: 0, count: capacity)
        let written = body.withUnsafeBufferPointer { source -> Int in
            output.withUnsafeMutableBufferPointer { target -> Int in
                guard let from = source.baseAddress, let to = target.baseAddress else { return 0 }
                return compression_decode_buffer(to, capacity, from, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == length else { return nil }
        output.removeLast(capacity - length)
        return output
    }

    private static func deflate(_ input: [UInt8]) -> [UInt8]? {
        guard !input.isEmpty else { return nil }
        let capacity = input.count + input.count / 8 + 4096
        var output = [UInt8](repeating: 0, count: capacity)
        let written = input.withUnsafeBufferPointer { source -> Int in
            output.withUnsafeMutableBufferPointer { target -> Int in
                guard let from = source.baseAddress, let to = target.baseAddress else { return 0 }
                return compression_encode_buffer(to, capacity, from, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        output.removeLast(capacity - written)
        return output
    }

    /// DEFLATE's stored blocks: the bytes as they are, for when compressing failed.
    private static func stored(_ input: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        var at = 0
        repeat {
            let count = min(65535, input.count - at)
            let last = at + count >= input.count
            output.append(last ? 1 : 0)
            output += [UInt8(count & 0xFF), UInt8(count >> 8), UInt8(~count & 0xFF), UInt8(~count >> 8 & 0xFF)]
            output += input[at..<(at + count)]
            at += count
        } while at < input.count
        return output
    }

    static func adler32(_ input: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        var index = 0
        while index < input.count {
            let end = min(input.count, index + 5552)
            while index < end {
                a += UInt32(input[index])
                b += a
                index += 1
            }
            a %= 65521
            b %= 65521
        }
        return b << 16 | a
    }
}

/// CRC-32 (the zip one), as the PC's Models/Crc32.cs.
struct PCCrc32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 != 0 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        return value
    }

    private(set) var state: UInt32 = 0xFFFF_FFFF

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        var crc = state
        let table = Self.table
        for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        state = crc
    }

    var value: UInt32 { ~state }
}
