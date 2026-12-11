import Foundation

/// One UDP socket for a game with a PC (Kestrel Lab for Windows' Netplay/NetSocket.cs): the players' packets, STUN to
/// learn this phone's internet address, and a TURN relay for when a direct connection can't get through. Packets that
/// come through the relay arrive as STUN Data indications from the TURN server and are handed on as if direct, flagged
/// as relayed.
///
/// A BSD socket with a receive thread: one socket talks to many addresses (the friend's candidates, STUN and TURN), which
/// is awkward with Network.framework's connections.
final class PCNetSocket: @unchecked Sendable {
    /// A packet from another player: where from, whether it came through the relay, and its bytes. Set before `start`.
    var received: ((PCEndpoint, Bool, [UInt8]) -> Void)?

    private(set) var port: UInt16 = 0

    private let lock = NSLock()
    private var fd: Int32 = -1
    private var closed = false
    private var waiting: [String: Waiter] = [:]
    private var mapped: PCEndpoint?
    private var relayed: PCEndpoint?
    private var turn: PCEndpoint?
    private var user = "", realm = "", nonce = ""
    private var key: [UInt8]?
    private var permitted: Set<UInt32> = []
    private var refreshTimer: DispatchSourceTimer?

    private final class Waiter {
        let signal = DispatchSemaphore(value: 0)
        var answer: [UInt8]?
    }

    /// This phone's address as the internet sees it (STUN), and its relay's address (TURN).
    var mappedEndpoint: PCEndpoint? { lock.withLock { mapped } }
    var relayedEndpoint: PCEndpoint? { lock.withLock { relayed } }

    init() throws {
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socket >= 0 else { throw PCNetplayError("Couldn't open a network socket.".localized) }
        var address = PCEndpoint(address: 0, port: 0).sockaddr
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            Darwin.close(socket)
            throw PCNetplayError("Couldn't open a network socket.".localized)
        }
        var size: Int32 = 1 << 20
        setsockopt(socket, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        // The receive thread wakes up every 200 ms to see whether the socket is closing.
        var timeout = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socket, $0, &length) }
        }
        fd = socket
        port = UInt16(bigEndian: local.sin_port)
    }

    func start() {
        let thread = Thread { [weak self] in self?.receiveLoop() }
        thread.name = "kestrel.pcnetplay.socket"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func receiveLoop() {
        let socket = lock.withLock { fd }
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            if lock.withLock({ closed }) { break }
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                withUnsafeMutablePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(socket, raw.baseAddress, raw.count, 0, $0, &length) }
                }
            }
            guard count > 0 else { continue }
            handle(Array(buffer[0..<count]), from: PCEndpoint(from))
        }
        // Closed here, once nothing reads from it any more; sends check `closed` under the lock first.
        lock.withLock {
            if fd >= 0 { Darwin.close(fd) }
            fd = -1
        }
    }

    private func handle(_ data: [UInt8], from: PCEndpoint) {
        if PCStun.isStun(data) {
            let type = PCStun.type(data)
            if type == PCStun.dataIndication {
                guard let server = lock.withLock({ turn }), server == from else { return }
                let attributes = PCStun.attributes(data)
                if let peer = PCStun.readXorAddress(attributes[PCStun.attrPeer]), let inner = attributes[PCStun.attrData] {
                    received?(peer, true, inner)
                }
                return
            }
            if type & 0x0110 != 0 {
                let id = PCStun.transaction(data)
                let waiter: Waiter? = lock.withLock {
                    let found = waiting.removeValue(forKey: id)
                    found?.answer = data
                    return found
                }
                waiter?.signal.signal()
            }
            return
        }
        received?(from, false, data)
    }

    func send(to endpoint: PCEndpoint, viaRelay: Bool, _ data: [UInt8]) {
        if viaRelay {
            guard let server = lock.withLock({ turn }) else { return }
            var builder = PCStun.Builder(PCStun.sendIndication)
            builder.addAddress(PCStun.attrPeer, endpoint)
            builder.add(PCStun.attrData, data)
            sendRaw(builder.build(), to: server)
        } else {
            sendRaw(data, to: endpoint)
        }
    }

    private func sendRaw(_ data: [UInt8], to endpoint: PCEndpoint) {
        var address = endpoint.sockaddr
        lock.lock()
        defer { lock.unlock() }
        guard !closed, fd >= 0 else { return }
        let socket = fd
        _ = data.withUnsafeBytes { raw in
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(socket, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    /// Sends a STUN request and waits for its answer, asking again after 0.5, 1 and 2 seconds. Blocks: never call it on
    /// the main thread.
    private func request(_ id: String, _ message: [UInt8], to server: PCEndpoint) -> [UInt8]? {
        let waiter = Waiter()
        lock.withLock { waiting[id] = waiter }
        defer { _ = lock.withLock { waiting.removeValue(forKey: id) } }
        for wait in [0.5, 1.0, 2.0] {
            if lock.withLock({ closed }) { return nil }
            sendRaw(message, to: server)
            if waiter.signal.wait(timeout: .now() + wait) == .success { return lock.withLock { waiter.answer } }
        }
        return nil
    }

    /// This phone's internet address, from a STUN server.
    @discardableResult
    func map(_ server: PCEndpoint) -> PCEndpoint? {
        let builder = PCStun.Builder(PCStun.bindingRequest)
        guard let answer = request(builder.transaction, builder.build(), to: server) else { return nil }
        let attributes = PCStun.attributes(answer)
        let found = PCStun.readXorAddress(attributes[PCStun.attrXorMapped]) ?? PCStun.readPlainAddress(attributes[PCStun.attrMapped])
        lock.withLock { mapped = found }
        return found
    }

    /// A relay on a TURN server for 10 minutes at a time, refreshed every 4 until the socket closes.
    @discardableResult
    func allocate(_ server: PCEndpoint, username: String, password: String) -> PCEndpoint? {
        lock.withLock { turn = server }
        var first = PCStun.Builder(PCStun.allocateRequest)
        first.add(PCStun.attrTransport, PCStun.transportUDP)
        guard let challenge = request(first.transaction, first.build(), to: server) else { return nil }
        let attributes = PCStun.attributes(challenge)
        guard PCStun.errorCode(attributes) == 401 else { return nil }
        let realmValue = String(decoding: attributes[PCStun.attrRealm] ?? [], as: UTF8.self)
        let nonceValue = String(decoding: attributes[PCStun.attrNonce] ?? [], as: UTF8.self)
        lock.withLock {
            user = username
            realm = realmValue
            nonce = nonceValue
            key = PCStun.longTermKey(username: username, realm: realmValue, password: password)
        }
        let answer = authenticated(PCStun.allocateRequest) { builder in
            builder.add(PCStun.attrTransport, PCStun.transportUDP)
            builder.add(PCStun.attrLifetime, PCStun.lifetime(600))
        }
        guard let answer, PCStun.type(answer) == 0x0103 else { return nil }
        let allocated = PCStun.attributes(answer)
        let relay = PCStun.readXorAddress(allocated[PCStun.attrRelayed])
        let seen = PCStun.readXorAddress(allocated[PCStun.attrXorMapped])
        lock.withLock {
            relayed = relay
            if mapped == nil { mapped = seen }
        }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 240, repeating: 240)
        timer.setEventHandler { [weak self] in self?.refresh() }
        lock.withLock {
            refreshTimer?.cancel()
            refreshTimer = timer
        }
        timer.resume()
        return relay
    }

    /// Lets these addresses send to this phone through its relay (TURN permissions last 5 minutes; refreshed every 4).
    func permit(_ addresses: [PCEndpoint]) {
        let all: [UInt32]? = lock.withLock {
            guard key != nil else { return nil }
            for address in addresses { permitted.insert(address.address) }
            return Array(permitted)
        }
        guard let all, !all.isEmpty else { return }
        _ = authenticated(PCStun.createPermissionRequest) { builder in
            for address in all { builder.addAddress(PCStun.attrPeer, PCEndpoint(address: address, port: 0)) }
        }
    }

    private func refresh() {
        guard lock.withLock({ !closed && key != nil }) else { return }
        _ = authenticated(PCStun.refreshRequest) { builder in _ = builder.add(PCStun.attrLifetime, PCStun.lifetime(600)) }
        permit([])
    }

    /// A request with the long-term credentials; a stale nonce (438) is answered once with the new one.
    private func authenticated(_ type: UInt16, fill: (inout PCStun.Builder) -> Void) -> [UInt8]? {
        for _ in 0..<2 {
            let current = lock.withLock { (user: user, realm: realm, nonce: nonce, key: key, turn: turn) }
            guard let server = current.turn, let secret = current.key else { return nil }
            var builder = PCStun.Builder(type)
            fill(&builder)
            builder.add(PCStun.attrUsername, current.user)
            builder.add(PCStun.attrRealm, current.realm)
            builder.add(PCStun.attrNonce, current.nonce)
            guard let answer = request(builder.transaction, builder.build(key: secret), to: server) else { return nil }
            let attributes = PCStun.attributes(answer)
            if PCStun.errorCode(attributes) == 438, let fresh = attributes[PCStun.attrNonce] {
                let value = String(decoding: fresh, as: UTF8.self)
                lock.withLock { nonce = value }
                continue
            }
            return answer
        }
        return nil
    }

    /// This phone's IPv4 addresses on its own networks (Wi-Fi, a hotspot), for a PC in the same home.
    func localEndpoints() -> [PCEndpoint] {
        var found: [PCEndpoint] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return found }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(truncatingIfNeeded: entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let value = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            let endpoint = PCEndpoint(address: PCEndpoint(value).address, port: port)
            if !found.contains(endpoint) { found.append(endpoint) }
        }
        return found
    }

    /// "turn:host:port" (UDP only) or "stun:host:port" as an address, as the PC's NetSocket.ResolveAsync. Blocks.
    static func resolve(_ url: String) -> PCEndpoint? {
        guard let colon = url.firstIndex(of: ":") else { return nil }
        var text = String(url[url.index(after: colon)...])
        if let query = text.firstIndex(of: "?") {
            guard text[query...].lowercased().contains("transport=udp") else { return nil }
            text = String(text[..<query])
        }
        var host = text
        var port: UInt16 = 3478
        if let portAt = text.lastIndex(of: ":"), portAt > text.startIndex {
            host = String(text[..<portAt])
            port = UInt16(text[text.index(after: portAt)...]) ?? 3478
        }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(result) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            if entry.pointee.ai_family == AF_INET, let address = entry.pointee.ai_addr {
                let value = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                return PCEndpoint(address: PCEndpoint(value).address, port: port)
            }
            cursor = entry.pointee.ai_next
        }
        return nil
    }

    func close() {
        let timer: DispatchSourceTimer? = lock.withLock {
            closed = true
            let old = refreshTimer
            refreshTimer = nil
            return old
        }
        timer?.cancel()
        // Wake anything waiting on a STUN answer.
        let waiters: [Waiter] = lock.withLock {
            let all = Array(waiting.values)
            waiting.removeAll()
            return all
        }
        waiters.forEach { $0.signal.signal() }
    }
}

struct PCNetplayError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
