//
//  PhoneCompanionServer.swift
//  boringNotch
//
//  kxisland: the phone second screen's server. One TCP port (default 52830,
//  IPv4 + IPv6) serves the page and a WebSocket at /ws; everything after the
//  handshake is encrypted (PhoneCompanionProtocol.swift). Listens only while
//  the feature is on. No Bonjour.
//
//  Checks, in order: the peer address must be private / link-local / on one
//  of the Mac's own networks; the Host header must name this Mac (else 421,
//  against DNS rebinding); the WebSocket's Origin must be our own page; a
//  peer address with 5 handshake failures in a row is locked for 5 minutes
//  (its new connections are refused at once). Failures never cancel the
//  pairing code, and a wrong or missing code gets the same replies, so
//  another device on the Wi-Fi can neither end a pairing nor see that one is
//  going on. At most `maxConnections` sockets
//  are open at a time, `maxConnectionsPerPeer` from one address, so a
//  device on the Wi-Fi cannot use up the app's file descriptors.
//
//  All state lives on `queue`; the model talks to it through the methods
//  below and hears back through `events` (called on the main queue).
//

import Darwin
import Foundation
import Network
import os
import SystemConfiguration

final class PhoneCompanionServer: @unchecked Sendable {
    struct PairingRequest {
        let deviceID: String
        let name: String
        let code: String
        let peer: String
    }

    /// Called on the main queue.
    struct Events {
        var listening: (_ port: UInt16?, _ error: String?) -> Void = { _, _ in }
        /// A phone proved the pairing code; ask the user. Call `decide` once.
        var pairingRequest: (_ request: PairingRequest, _ decide: @escaping (Bool) -> Void) -> Void = { _, _ in }
        /// The phone was allowed and its 'paired' message (with its new key)
        /// went out: store the device now, not before.
        var paired: (_ request: PairingRequest, _ deviceKey: Data) -> Void = { _, _ in }
        /// The phone waiting to be allowed went away (or the allowed phone was
        /// gone before 'paired' could go out): nothing was stored.
        var pairingAbandoned: () -> Void = {}
        /// The pairing code was used.
        var pairingUsed: () -> Void = {}
        var deviceConnected: (_ deviceID: String) -> Void = { _ in }
        /// A device not seen for 30 days tried to connect and was refused.
        var deviceExpired: (_ deviceID: String) -> Void = { _ in }
        var command: (_ deviceID: String, _ command: PhoneCompanionCommand) -> Void = { _, _ in }
        var connectionCount: (_ count: Int) -> Void = { _ in }
    }

    struct Resource {
        let data: Data
        let contentType: String
    }

    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kxisland", category: "ClaudeIsland")

    static let requestTimeout: TimeInterval = 10
    static let handshakeTimeout: TimeInterval = 20
    static let confirmTimeout: TimeInterval = 60
    static let pingInterval: TimeInterval = 30
    /// No frame at all (pongs included) for this long: the phone is gone.
    static let idleTimeout: TimeInterval = 75
    /// Open sockets in all, and from one address (a page load opens up to 6
    /// at once in Safari, plus the WebSocket).
    static let maxConnections = 32
    static let maxConnectionsPerPeer = 8

    let queue = DispatchQueue(label: "kxisland.phone-companion", qos: .userInitiated)
    private var events: Events
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var connections: [ObjectIdentifier: Connection] = [:]
    private var resources: [String: Resource] = [:]
    private var deviceKeys: [String: Data] = [:]
    /// Refused from this time on (last seen + 30 days).
    private var deviceExpiry: [String: Date] = [:]
    /// The Keychain could not be read: phones resuming are asked to try
    /// later instead of being told they are unknown (which unpairs them).
    private var keysUnavailable = false
    private var pairing: (secret: Data, expiresAt: Date)?
    private var limiter = PhoneCompanionFailureLimiter()
    private var lastQuotaRefresh: Date?
    private var snapshot: Data?
    private var cover: (id: String, jpeg: Data)?
    private var restartWork: DispatchWorkItem?
    private var wantsRunning = false

    init(events: Events) {
        self.events = events
    }

    // MARK: - Control (any thread)

    func start(port: UInt16, resources: [String: Resource]) {
        queue.async {
            self.wantsRunning = true
            self.resources = resources
            self.port = port
            self.startListener()
        }
    }

    func stop() {
        queue.async {
            self.wantsRunning = false
            self.restartWork?.cancel()
            self.listener?.cancel()
            self.listener = nil
            for connection in self.connections.values { connection.close(reason: "server stopped") }
            self.connections.removeAll()
            self.pairing = nil
            self.notifyCount()
        }
    }

    func setDevices(keys: [String: Data], expiry: [String: Date], keysUnavailable: Bool = false) {
        queue.async {
            self.deviceKeys = keys
            self.deviceExpiry = expiry
            self.keysUnavailable = keysUnavailable
        }
    }

    func setPairing(secret: Data?, expiresAt: Date?) {
        queue.async {
            if let secret, let expiresAt {
                self.pairing = (secret, expiresAt)
            } else {
                self.pairing = nil
            }
        }
    }

    /// Closes the connections of a removed device, including one still in
    /// its handshake (proof() also checks the key again). A connected phone is
    /// told first, encrypted: only that makes it forget its key.
    func disconnect(deviceID: String?) {
        queue.async {
            for (key, connection) in self.connections
            where deviceID == nil || connection.deviceID == deviceID || connection.handshake?.deviceID == deviceID {
                if connection.isOpen {
                    connection.sendEncryptedJSON(["t": "removed"])
                    connection.closeSoon(reason: "device removed")
                } else {
                    connection.close(reason: "device removed")
                }
                self.connections[key] = nil
            }
            self.notifyCount()
        }
    }

    func updateSnapshot(_ data: Data) {
        queue.async {
            self.snapshot = data
            for connection in self.connections.values where connection.isOpen {
                connection.sendEncrypted(kind: .json, data)
            }
        }
    }

    func updateCover(id: String, jpeg: Data) {
        queue.async {
            guard self.cover?.id != id else { return }
            self.cover = (id, jpeg)
            for connection in self.connections.values where connection.isOpen {
                connection.sendCover(id: id, jpeg: jpeg)
            }
        }
    }

    // MARK: - Listener

    private func startListener() {
        restartWork?.cancel()
        listener?.cancel()
        guard wantsRunning, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: nwPort)
        } catch {
            Self.logger.error("phone: listen failed \(error.localizedDescription, privacy: .public)")
            report(port: nil, error: error.localizedDescription)
            scheduleRestart()
            return
        }
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener, listener === self.listener else { return }
            switch state {
            case .ready:
                Self.logger.info("phone: listening on \(self.port, privacy: .public)")
                self.report(port: self.port, error: nil)
            case let .failed(error):
                Self.logger.error("phone: listener failed \(error.localizedDescription, privacy: .public)")
                self.report(port: nil, error: error.localizedDescription)
                listener.cancel()
                self.listener = nil
                self.scheduleRestart()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
    }

    private func scheduleRestart() {
        guard wantsRunning else { return }
        let work = DispatchWorkItem { [weak self] in self?.startListener() }
        restartWork = work
        queue.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func report(port: UInt16?, error: String?) {
        let events = self.events
        DispatchQueue.main.async { events.listening(port, error) }
    }

    private func notifyCount() {
        let count = connections.values.filter(\.isOpen).count
        let events = self.events
        DispatchQueue.main.async { events.connectionCount(count) }
    }

    private func accept(_ nw: NWConnection) {
        guard case let .hostPort(host, _) = nw.endpoint, let raw = Self.rawAddress(host) else {
            nw.cancel()
            return
        }
        let peer = Self.addressText(host)
        guard PhoneCompanionAccess.isAllowedPeer(raw, localNetworks: Self.localNetworks()) else {
            Self.logger.notice("phone: refused peer \(peer, privacy: .public)")
            nw.cancel()
            return
        }
        guard !limiter.isLocked(peer, now: Date()) else {
            nw.cancel()
            return
        }
        guard connections.count < Self.maxConnections,
              connections.values.count(where: { $0.peer == peer }) < Self.maxConnectionsPerPeer else {
            Self.logger.notice("phone: refused \(peer, privacy: .public), too many connections (\(self.connections.count, privacy: .public) open)")
            nw.cancel()
            return
        }
        let connection = Connection(nw: nw, peer: peer, server: self)
        connections[ObjectIdentifier(connection)] = connection
        connection.start()
    }

    fileprivate func remove(_ connection: Connection) {
        guard connections.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
        notifyCount()
    }

    // MARK: - HTTP

    fileprivate func handle(_ request: PhoneCompanionHTTPRequest, on connection: Connection) {
        let allowedHosts = Self.allowedHosts()
        guard PhoneCompanionAccess.isAllowedHost(request.headers["host"], allowedHosts: allowedHosts, port: Int(port)) else {
            Self.logger.notice("phone: refused host \(request.headers["host"] ?? "-", privacy: .public) from \(connection.peer, privacy: .public)")
            connection.sendAndClose(PhoneCompanionHTTPResponse.text(421, "Misdirected Request"))
            return
        }
        guard request.method == "GET" else {
            connection.sendAndClose(PhoneCompanionHTTPResponse.text(405, "Method Not Allowed"))
            return
        }
        let route = request.route
        if route == "/ws" {
            guard request.isWebSocketUpgrade, let key = request.headers["sec-websocket-key"] else {
                connection.sendAndClose(PhoneCompanionHTTPResponse.text(400, "Bad Request"))
                return
            }
            guard PhoneCompanionAccess.isAllowedOrigin(request.headers["origin"], allowedHosts: allowedHosts, port: Int(port)) else {
                Self.logger.notice("phone: refused origin \(request.headers["origin"] ?? "-", privacy: .public)")
                connection.sendAndClose(PhoneCompanionHTTPResponse.text(403, "Forbidden"))
                return
            }
            connection.upgrade(key: key)
            return
        }
        let name = route == "/" ? "/phone-companion.html" : route
        guard let resource = resources[name] else {
            connection.sendAndClose(PhoneCompanionHTTPResponse.text(404, "Not Found"))
            return
        }
        var headers = [("Content-Type", resource.contentType)]
        if resource.contentType.hasPrefix("text/html") {
            let host = request.headers["host"] ?? ""
            headers.append(("Content-Security-Policy",
                            "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob:; connect-src ws://\(host); manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"))
        }
        connection.sendAndClose(PhoneCompanionHTTPResponse.make(status: 200, reason: "OK", headers: headers, body: resource.data))
    }

    // MARK: - Handshake

    fileprivate enum HandshakeReply {
        case send([String: String])
        /// Already sent (the welcome must go out before the first encrypted message).
        case sent
        case fail([String: String], log: String)
    }

    fileprivate func hello(_ message: [String: Any], on connection: Connection) -> HandshakeReply {
        let now = Date()
        guard !limiter.isLocked(connection.peer, now: now) else {
            return .fail(["t": "error", "e": "locked"], log: "locked")
        }
        guard message["v"] as? Int == 1,
              let mode = message["mode"] as? String, mode == "pair" || mode == "resume",
              let deviceID = message["id"] as? String, Self.isValidDeviceID(deviceID),
              let ncText = message["nc"] as? String, let nonceC = PhoneCompanionEncoding.fromBase64url(ncText),
              nonceC.count == PhoneCompanionCrypto.nonceLength else {
            limiter.recordFailure(connection.peer, now: now)
            return .fail(["t": "error", "e": "bad-hello"], log: "bad hello")
        }
        let name = PhoneSnapshot.clean((message["name"] as? String) ?? "Phone", limit: 40)
        let key: Data
        if mode == "pair" {
            // No open code: go on with a random key nobody has, so the answer
            // does not tell whether a code is open. The proof then fails.
            if let pairing, pairing.expiresAt > now {
                key = pairing.secret
            } else {
                key = PhoneCompanionCrypto.randomBytes(PhoneCompanionCrypto.pairingSecretLength)
            }
        } else {
            if keysUnavailable, deviceKeys[deviceID] == nil {
                return .fail(["t": "error", "e": "unavailable"], log: "device keys not readable yet")
            }
            guard let deviceKey = deviceKeys[deviceID] else {
                // Not a failure for the limiter: a removed phone keeps trying
                // (it does not believe this reply), and a lock would stop it
                // from pairing again. Device IDs are 128 random bits.
                return .fail(["t": "error", "e": "unknown-device"], log: "unknown device")
            }
            if let expiry = deviceExpiry[deviceID], expiry <= now {
                deviceKeys[deviceID] = nil
                let events = self.events
                DispatchQueue.main.async { events.deviceExpired(deviceID) }
                return .fail(["t": "error", "e": "unknown-device"], log: "device not used for 30 days")
            }
            key = deviceKey
        }
        let nonceS = PhoneCompanionCrypto.randomBytes(PhoneCompanionCrypto.nonceLength)
        connection.handshake = .init(pairing: mode == "pair", deviceID: deviceID, name: name, key: key, nonceC: nonceC, nonceS: nonceS)
        return .send(["t": "challenge", "ns": PhoneCompanionEncoding.base64url(nonceS)])
    }

    fileprivate func proof(_ message: [String: Any], on connection: Connection) -> HandshakeReply {
        let now = Date()
        guard let handshake = connection.handshake,
              let macText = message["mac"] as? String, let mac = PhoneCompanionEncoding.fromBase64url(macText) else {
            limiter.recordFailure(connection.peer, now: now)
            return .fail(["t": "error", "e": "bad-proof"], log: "bad proof message")
        }
        // The device may have been removed (or expired) since the hello.
        if !handshake.pairing {
            let current = deviceKeys[handshake.deviceID]
            let expired = deviceExpiry[handshake.deviceID].map { $0 <= now } ?? false
            guard let current, PhoneCompanionCrypto.equal(current, handshake.key), !expired else {
                return .fail(["t": "error", "e": "unknown-device"], log: "device removed during the handshake")
            }
        }
        let expected = PhoneCompanionCrypto.clientProof(key: handshake.key, nonceC: handshake.nonceC, nonceS: handshake.nonceS)
        // The pairing code may have been used or cancelled since the hello, or
        // there was none: same reply and same count as a wrong proof.
        let codeOpen = !handshake.pairing || pairing?.secret == handshake.key
        guard PhoneCompanionCrypto.equal(mac, expected), codeOpen else {
            limiter.recordFailure(connection.peer, now: now)
            return .fail(["t": "error", "e": "bad-proof"], log: codeOpen ? "wrong proof" : "no open pairing code")
        }
        limiter.recordSuccess(connection.peer)
        let keys = PhoneCompanionCrypto.sessionKeys(key: handshake.key, nonceC: handshake.nonceC, nonceS: handshake.nonceS)
        connection.rx = PhoneCompanionCipher(key: keys.c2s)
        connection.tx = PhoneCompanionCipher(key: keys.s2c)
        connection.deviceID = handshake.deviceID
        let serverProof = PhoneCompanionCrypto.serverProof(key: handshake.key, nonceC: handshake.nonceC, nonceS: handshake.nonceS)
        connection.sendText(["t": "welcome", "mac": PhoneCompanionEncoding.base64url(serverProof)])

        if handshake.pairing {
            // Single use: nobody else can pair with this code now.
            pairing = nil
            let request = PairingRequest(
                deviceID: handshake.deviceID, name: handshake.name,
                code: PhoneCompanionCrypto.checkCode(key: handshake.key, nonceC: handshake.nonceC, nonceS: handshake.nonceS),
                peer: connection.peer)
            connection.awaitConfirmation { [weak self] in
                // Closed while the Mac still asks: take the question away.
                guard let self else { return }
                Self.logger.info("phone: phone left before it was allowed")
                let events = self.events
                DispatchQueue.main.async { events.pairingAbandoned() }
            }
            Self.logger.info("phone: pairing proof ok from \(connection.peer, privacy: .public), asking the user")
            let events = self.events
            DispatchQueue.main.async {
                events.pairingUsed()
                events.pairingRequest(request) { [weak self, weak connection] allowed in
                    guard let self else { return }
                    self.queue.async {
                        guard let connection else { return }
                        self.confirmed(allowed, request: request, connection: connection)
                    }
                }
            }
        } else {
            open(connection)
        }
        return .sent
    }

    private func confirmed(_ allowed: Bool, request: PairingRequest, connection: Connection) {
        guard connection.isAwaitingConfirmation else { return }
        connection.onAbandon = nil
        if allowed {
            let deviceKey = PhoneCompanionCrypto.newDeviceKey()
            let events = self.events
            // The device is stored only once 'paired' (with its key) went out:
            // a phone gone meanwhile leaves nothing behind.
            connection.sendEncryptedJSON(["t": "paired", "k": PhoneCompanionEncoding.base64url(deviceKey)]) { [weak self, weak connection] sent in
                guard let self, let connection, sent, connection.isAwaitingConfirmation else {
                    Self.logger.info("phone: phone gone before 'paired' went out, nothing stored")
                    DispatchQueue.main.async { events.pairingAbandoned() }
                    return
                }
                self.deviceKeys[request.deviceID] = deviceKey
                Self.logger.info("phone: paired \(request.name, privacy: .public)")
                // Before open(): its deviceConnected must find the device.
                DispatchQueue.main.async { events.paired(request, deviceKey) }
                self.open(connection)
            }
        } else {
            Self.logger.info("phone: pairing denied")
            connection.sendEncryptedJSON(["t": "denied"])
            connection.closeSoon(reason: "denied")
        }
    }

    private func open(_ connection: Connection) {
        connection.markOpen()
        connection.sendTime()
        if let snapshot { connection.sendEncrypted(kind: .json, snapshot) }
        if let cover { connection.sendCover(id: cover.id, jpeg: cover.jpeg) }
        notifyCount()
        if let deviceID = connection.deviceID {
            let events = self.events
            DispatchQueue.main.async { events.deviceConnected(deviceID) }
        }
    }

    // MARK: - Commands

    /// False: close the connection.
    fileprivate func command(_ message: [String: Any], on connection: Connection) -> Bool {
        guard message["t"] as? String == "cmd", let name = message["c"] as? String,
              let command = PhoneCompanionCommand(rawValue: name), let deviceID = connection.deviceID else {
            Self.logger.notice("phone: refused message from \(connection.peer, privacy: .public): \(String(describing: message["t"] ?? "-"), privacy: .public) \(String(describing: message["c"] ?? "-"), privacy: .public)")
            return false
        }
        switch connection.limiter.check(command, now: Date(), lastQuotaRefresh: &lastQuotaRefresh) {
        case .run:
            let events = self.events
            DispatchQueue.main.async { events.command(deviceID, command) }
        case .dropped:
            Self.logger.info("phone: dropped \(command.rawValue, privacy: .public) (rate limit)")
        }
        return true
    }

    // MARK: - Helpers

    static func isValidDeviceID(_ id: String) -> Bool {
        (8...64).contains(id.count) && id.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }
    }

    static func rawAddress(_ host: NWEndpoint.Host) -> [UInt8]? {
        switch host {
        case let .ipv4(address): return [UInt8](address.rawValue)
        case let .ipv6(address): return [UInt8](address.rawValue)
        default: return nil
        }
    }

    static func addressText(_ host: NWEndpoint.Host) -> String {
        switch host {
        case let .ipv4(address): return "\(address)"
        case let .ipv6(address): return "\(address)"
        default: return "\(host)"
        }
    }

    /// `<LocalHostName>.local`, lower case.
    static func localHostName() -> String? {
        guard let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty else { return nil }
        return name.lowercased() + ".local"
    }

    /// Addresses of the Wi-Fi / Ethernet interfaces (en*), with their masks.
    static func interfaceAddresses() -> [(text: String, network: PhoneCompanionAccess.Network)] {
        var result: [(String, PhoneCompanionAccess.Network)] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, let mask = entry.ifa_netmask,
                  entry.ifa_flags & UInt32(IFF_UP) != 0,
                  String(cString: entry.ifa_name).hasPrefix("en") else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                let a = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { [UInt8]($0) } }
                let m = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { [UInt8]($0) } }
                result.append((a.map(String.init).joined(separator: "."), .init(address: a, mask: m)))
            case AF_INET6:
                let a = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { [UInt8]($0) } }
                let m = mask.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { [UInt8]($0) } }
                let text = IPv6Address(Data(a)).map { "\($0)" } ?? ""
                result.append((text, .init(address: a, mask: m)))
            default:
                continue
            }
        }
        return result
    }

    static func localNetworks() -> [PhoneCompanionAccess.Network] {
        interfaceAddresses().map(\.network)
    }

    static func allowedHosts() -> Set<String> {
        var hosts: Set<String> = ["localhost", "127.0.0.1", "::1"]
        if let name = localHostName() { hosts.insert(name) }
        for entry in interfaceAddresses() where !entry.text.isEmpty {
            hosts.insert(entry.text.lowercased())
        }
        return hosts
    }

    /// First IPv4 address of en*, for showing.
    static func primaryIPv4() -> String? {
        interfaceAddresses().first { $0.network.address.count == 4 }?.text
    }
}

// MARK: - Connection

private final class Connection {
    struct Handshake {
        let pairing: Bool
        let deviceID: String
        let name: String
        let key: Data
        let nonceC: Data
        let nonceS: Data
    }

    enum Stage { case http, hello, proof, confirm, open, closed }

    let nw: NWConnection
    let peer: String
    unowned let server: PhoneCompanionServer
    var buffer = Data()
    var stage = Stage.http
    var handshake: Handshake?
    var rx: PhoneCompanionCipher?
    var tx: PhoneCompanionCipher?
    var deviceID: String?
    var limiter = PhoneCompanionCommandLimiter()
    /// Called once if the connection ends while the Mac asks to allow it.
    var onAbandon: (() -> Void)?
    private var timeout: DispatchWorkItem?
    private var pingTimer: DispatchSourceTimer?
    private var lastHeard = Date()

    var isOpen: Bool { stage == .open }
    var isAwaitingConfirmation: Bool { stage == .confirm }

    init(nw: NWConnection, peer: String, server: PhoneCompanionServer) {
        self.nw = nw
        self.peer = peer
        self.server = server
    }

    func start() {
        nw.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed:
                // A failed connection is not cancelled by the system: its socket stays open until it is.
                self.nw.cancel()
                self.finish()
            case .cancelled:
                self.finish()
            default:
                break
            }
        }
        nw.start(queue: server.queue)
        setTimeout(PhoneCompanionServer.requestTimeout)
        receive()
    }

    private func receive() {
        nw.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, self.stage != .closed else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.lastHeard = Date()
                self.process()
            }
            if isComplete || error != nil {
                self.close(reason: error.map { "error \($0)" } ?? "peer closed")
                return
            }
            if self.stage != .closed { self.receive() }
        }
    }

    private func process() {
        while stage != .closed {
            if stage == .http {
                switch PhoneCompanionHTTPRequest.parse(buffer) {
                case .needMore:
                    return
                case .invalid:
                    sendAndClose(PhoneCompanionHTTPResponse.text(400, "Bad Request"))
                    return
                case let .request(request, consumed):
                    buffer = Data(buffer.dropFirst(consumed))
                    server.handle(request, on: self)
                    if stage == .http { return } // answered and closing
                }
                continue
            }
            switch PhoneCompanionWebSocket.parse(buffer) {
            case .needMore:
                return
            case .invalid:
                close(reason: "websocket protocol error")
                return
            case let .frame(frame, consumed):
                buffer = Data(buffer.dropFirst(consumed))
                handle(frame)
            }
        }
    }

    private func handle(_ frame: PhoneCompanionWebSocket.Frame) {
        switch frame.opcode {
        case .ping:
            send(PhoneCompanionWebSocket.encode(.pong, frame.payload))
        case .pong:
            break
        case .close:
            close(reason: "websocket close")
        case .text:
            guard stage == .hello || stage == .proof,
                  let object = try? JSONSerialization.jsonObject(with: frame.payload) as? [String: Any],
                  let type = object["t"] as? String else {
                close(reason: "unexpected text frame")
                return
            }
            let reply: PhoneCompanionServer.HandshakeReply
            if stage == .hello, type == "hello" {
                reply = server.hello(object, on: self)
                if case .send = reply { stage = .proof }
            } else if stage == .proof, type == "proof" {
                reply = server.proof(object, on: self)
            } else {
                close(reason: "unexpected \(type)")
                return
            }
            switch reply {
            case let .send(message):
                sendText(message)
            case .sent:
                break
            case let .fail(message, log):
                PhoneCompanionServer.logger.notice("phone: handshake failed from \(self.peer, privacy: .public): \(log, privacy: .public)")
                sendText(message)
                closeSoon(reason: log)
            }
        case .binary:
            guard stage == .open, var rx, let plaintext = try? rx.open(frame.payload), let first = plaintext.first else {
                close(reason: "bad encrypted message")
                return
            }
            self.rx = rx
            guard first == PhoneCompanionMessageKind.json.rawValue,
                  let object = try? JSONSerialization.jsonObject(with: plaintext.dropFirst()) as? [String: Any],
                  server.command(object, on: self) else {
                close(reason: "refused message")
                return
            }
        case .continuation:
            close(reason: "fragmented message")
        }
    }

    // MARK: Stages

    func upgrade(key: String) {
        stage = .hello
        send(PhoneCompanionHTTPResponse.webSocketUpgrade(key: key))
        setTimeout(PhoneCompanionServer.handshakeTimeout)
    }

    func awaitConfirmation(onAbandon: @escaping () -> Void) {
        stage = .confirm
        self.onAbandon = onAbandon
        setTimeout(PhoneCompanionServer.confirmTimeout + 5)
    }

    func markOpen() {
        stage = .open
        timeout?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: server.queue)
        timer.schedule(deadline: .now() + PhoneCompanionServer.pingInterval, repeating: PhoneCompanionServer.pingInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if Date().timeIntervalSince(self.lastHeard) > PhoneCompanionServer.idleTimeout {
                self.close(reason: "idle")
            } else {
                self.send(PhoneCompanionWebSocket.encode(.ping, Data()))
                // The page cannot see pings: this tells it the Mac is still
                // there (phone-companion.js, SILENCE_LIMIT).
                self.sendTime()
            }
        }
        timer.resume()
        pingTimer = timer
    }

    // MARK: Sending

    func send(_ data: Data, sent: ((Bool) -> Void)? = nil) {
        guard stage != .closed else {
            sent?(false)
            return
        }
        nw.send(content: data, completion: .contentProcessed { error in sent?(error == nil) })
    }

    func sendText(_ object: [String: String]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        send(PhoneCompanionWebSocket.encode(.text, data))
    }

    func sendEncrypted(kind: PhoneCompanionMessageKind, _ payload: Data, sent: ((Bool) -> Void)? = nil) {
        guard var tx else {
            sent?(false)
            return
        }
        var plaintext = Data([kind.rawValue])
        plaintext.append(payload)
        guard let sealed = try? tx.seal(plaintext) else {
            sent?(false)
            return
        }
        self.tx = tx
        send(PhoneCompanionWebSocket.encode(.binary, sealed), sent: sent)
    }

    func sendEncryptedJSON(_ object: [String: String], sent: ((Bool) -> Void)? = nil) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            sent?(false)
            return
        }
        sendEncrypted(kind: .json, data, sent: sent)
    }

    /// The phone's clock can be off by many seconds: it counts music progress
    /// and countdowns against the Mac's time from here.
    func sendTime() {
        sendEncryptedJSON(["t": "time", "now": String(Int64(Date().timeIntervalSince1970 * 1000))])
    }

    func sendCover(id: String, jpeg: Data) {
        var payload = Data(id.utf8.prefix(16))
        guard payload.count == 16 else { return }
        payload.append(jpeg)
        sendEncrypted(kind: .cover, payload)
    }

    func sendAndClose(_ data: Data) {
        guard stage != .closed else { return }
        stage = .closed
        // `nw` held strongly: this object is gone from the server by the time the send completes.
        let nw = self.nw
        nw.send(content: data, isComplete: true, completion: .contentProcessed { _ in nw.cancel() })
        finish()
    }

    /// Lets the last message go out, then closes.
    func closeSoon(reason: String) {
        guard stage != .closed else { return }
        let frame = PhoneCompanionWebSocket.encode(.close, Data([0x03, 0xE8]))
        stage = .closed
        let nw = self.nw
        let queue = server.queue
        nw.send(content: frame, isComplete: true, completion: .contentProcessed { _ in
            queue.asyncAfter(deadline: .now() + 0.5) { nw.cancel() }
        })
        PhoneCompanionServer.logger.info("phone: closing \(self.peer, privacy: .public) (\(reason, privacy: .public))")
        finish()
    }

    func close(reason: String) {
        guard stage != .closed else { return }
        let wasOpen = stage == .open || stage == .confirm
        stage = .closed
        if wasOpen { PhoneCompanionServer.logger.info("phone: closed \(self.peer, privacy: .public) (\(reason, privacy: .public))") }
        nw.cancel()
        finish()
    }

    private func finish() {
        stage = .closed
        timeout?.cancel()
        pingTimer?.cancel()
        pingTimer = nil
        let abandoned = onAbandon
        onAbandon = nil
        abandoned?()
        server.remove(self)
    }

    private func setTimeout(_ seconds: TimeInterval) {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.close(reason: "timeout") }
        timeout = work
        server.queue.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
