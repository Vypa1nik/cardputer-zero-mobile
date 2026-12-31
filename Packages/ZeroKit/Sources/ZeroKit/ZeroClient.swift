import Foundation

public struct ZeroAddress: Equatable, Sendable {
    public let host: String
    public let port: Int

    // Only the package test target needs an explicit loopback endpoint.
    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    /// Canonical tailnet IPv4, optionally followed by a decimal port. No DNS or URLs.
    public init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let octets = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets[0] == "100",
              octets.allSatisfy({ part in UInt8(part).map { String($0) == part } == true }),
              let second = UInt8(octets[1]), (64...127).contains(second) else { return nil }
        var port = 8686
        if parts.count == 2 {
            guard let p = UInt16(parts[1]), p > 0, String(p) == parts[1] else { return nil }
            port = Int(p)
        }
        self.init(host: String(parts[0]), port: port)
    }

    public var text: String { "\(host):\(port)" }

    public func url(_ scheme: String, _ path: String, query: [String: String] = [:]) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        c.host = host
        c.port = port
        c.path = path
        if !query.isEmpty {
            c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // Go treats "+" as a space and discards parameters containing a raw semicolon.
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
                .replacingOccurrences(of: ";", with: "%3B")
        }
        return c.url!
    }
}

/// Hide the credential from both descriptions and reflection.
public struct ZeroCredential: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    /// The session name is version-specific. Beta also clears obsolete cookies.
    init?(response: HTTPURLResponse) {
        let candidates = Self.cookies(response).filter { $0.path == "/" }
        guard candidates.count == 1, let cookie = candidates.first else { return nil }
        self.init(name: cookie.name, value: cookie.value)
    }

    static func cookies(_ response: HTTPURLResponse) -> [HTTPCookie] {
        guard let url = response.url, let fields = response.allHeaderFields as? [String: String] else { return [] }
        return HTTPCookie.cookies(withResponseHeaderFields: fields, for: url).filter {
            !$0.value.isEmpty && !$0.isSecure && $0.isHTTPOnly && $0.domain == url.host &&
            ($0.expiresDate.map { $0 > Date() } ?? true)
        }
    }

    var header: String { "\(name)=\(value)" }
    public var description: String { "ZeroCredential(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

public enum ZeroError: Error, Equatable {
    case unauthorized
    case unreachable
    case blockedByATS
    case notJSON
    case badResponse
    case server(status: Int, message: String)

    public init(_ error: Error) {
        if let e = error as? ZeroError { self = e; return }
        if let e = error as? URLError, e.code == .appTransportSecurityRequiresSecureConnection {
            self = .blockedByATS
        } else if error is DecodingError {
            self = .badResponse
        } else {
            self = .unreachable
        }
    }

    fileprivate static func message(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: "Network")
    }

    public var text: String {
        switch self {
        case .unauthorized: Self.message("connection.unauthorized")
        case .unreachable: Self.message("connection.unreachable")
        case .blockedByATS: Self.message("connection.ats")
        case .notJSON: Self.message("connection.contentType")
        case .badResponse: Self.message("connection.invalid")
        case .server(let status, let message): String(format: Self.message("connection.server"), status, message)
        }
    }
}

public struct PairStart: Decodable, Equatable, Sendable {
    public let id: String
    public let code: String
    public let expiresIn: Int
    private enum Confirmation: String, Decodable, Sendable { case code, ok }
    private let confirm: Confirmation?
    public var requiresCodeEntry: Bool { confirm == .code }
}

public enum PairState: String, Decodable, Sendable {
    case waiting, approved, denied, expired, unavailable
}

/// Foreground application reported by ZeroDesk.
public struct Foreground: Decodable, Equatable, Sendable {
    public let launcher: Bool
    public let pid: Int?
    public let command: String?

    public var appRunning: Bool { !launcher && (pid ?? 0) > 0 }

    /// Program name without path or arguments.
    public var name: String? {
        command?.split(separator: " ").first?.split(separator: "/").last.map(String.init)
    }
}

public struct SystemInfo: Decodable, Sendable {
    public let hostname: String
    public let uptimeSec: Int
    public let memTotalMB: Int
    public let memAvailMB: Int
    public let diskTotal: Int64
    public let diskFree: Int64
    public let tempC: Double
    public let battery: [String: String]?
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The temporary pairing owner is NOT a session. Never send it outside pairing.
private actor PairOwner {
    private var current: (id: String, credential: ZeroCredential)?
    func update(_ id: String, _ owner: ZeroCredential?) {
        current = owner.map { (id, $0) }
    }
    func credential(for id: String) -> ZeroCredential? { current?.id == id ? current?.credential : nil }
    func clear(_ id: String) { if current?.id == id { current = nil } }
}

public struct ZeroClient: Sendable {
    private let owner = PairOwner()
    public let address: ZeroAddress
    public let credential: ZeroCredential?

    /// Only the app’s credential store may persist the session.
    /// `timeout` limits the silence between packets, `total` the whole exchange.
    private static func makeSession(timeout: TimeInterval, total: TimeInterval? = nil) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.connectionProxyDictionary = [:]
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = timeout
        if let total { c.timeoutIntervalForResource = total }
        c.waitsForConnectivity = false
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }
    private static let http = makeSession(timeout: 10, total: 30)
    static let transfers = makeSession(timeout: 60)
    private static let sockets = makeSession(timeout: 30)
    static let installs = makeSession(timeout: 20 * 60)
    /// Store images use a separate connection pool.
    static let pictures = makeSession(timeout: 35)

    public init(address: ZeroAddress, credential: ZeroCredential?) {
        self.address = address
        self.credential = credential
    }

    func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpShouldHandleCookies = false
        r.setValue("http://\(address.text)", forHTTPHeaderField: "Origin")
        if let credential, url.host == address.host, url.port == address.port {
            r.setValue(credential.header, forHTTPHeaderField: "Cookie")
        }
        return r
    }

    /// Stop reading before a faulty or hostile server can fill the memory.
    static func read(_ request: URLRequest, in session: URLSession, limit: Int = 8 << 20) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else {
                bytes.task.cancel()
                throw ZeroError.badResponse
            }
            data.append(byte)
        }
        return (data, response)
    }

    /// An unknown route can return the web UI with status 200.
    static func check(_ data: Data, _ response: URLResponse) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw ZeroError.badResponse }
        guard http.mimeType?.lowercased() == "application/json" else { throw ZeroError.notJSON }
        if http.statusCode == 401 { throw ZeroError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            struct Failure: Decodable { let error: String }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error ?? ZeroError.message("connection.unspecified")
            throw ZeroError.server(status: http.statusCode, message: message)
        }
        return http
    }

    private func send<T: Decodable>(_ request: URLRequest, as: T.Type) async throws -> (T, HTTPURLResponse) {
        let (data, response) = try await Self.read(request, in: Self.http)
        let http = try Self.check(data, response)
        return (try JSONDecoder().decode(T.self, from: data), http)
    }

    public func get<T: Decodable>(_ path: String, query: [String: String] = [:], as type: T.Type = T.self) async throws -> T {
        try await send(request(address.url("http", path, query: query)), as: type).0
    }

    /// Use the image path (including query) returned by the device.
    public func image(_ path: String) async throws -> Data { try await image(path, session: Self.http, timeout: 10) }

    func image(_ path: String, session: URLSession, timeout: TimeInterval) async throws -> Data {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), let url = URL(string: "http://\(address.text)\(path)"),
              url.host == address.host, url.port == address.port else { throw ZeroError.badResponse }
        var r = request(url)
        r.timeoutInterval = timeout
        let (data, response) = try await Self.read(r, in: session, limit: 4 << 20)
        guard let http = response as? HTTPURLResponse else { throw ZeroError.badResponse }
        if http.statusCode == 401 { throw ZeroError.unauthorized }
        guard http.statusCode == 200, http.mimeType?.hasPrefix("image/") == true else { throw ZeroError.badResponse }
        return data
    }

    public func post<T: Decodable>(_ path: String, query: [String: String] = [:], body: [String: String] = [:],
                                   timeout: TimeInterval = 10, as type: T.Type = T.self) async throws -> T {
        var r = request(address.url("http", path, query: query))
        r.httpMethod = "POST"
        r.timeoutInterval = timeout
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(body)
        return try await send(r, as: type).0
    }

    /// Never send a stored session for discovery. A 200 (including HTML) is not a challenge.
    public func verifyServer() async throws {
        let probe = ZeroClient(address: address, credential: nil)
        let (data, response) = try await Self.read(probe.request(address.url("http", "/api/sys")), in: Self.http)
        try Self.verifyChallenge(data, response)
    }

    static func verifyChallenge(_ data: Data, _ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw ZeroError.badResponse }
        guard http.mimeType?.lowercased() == "application/json" else { throw ZeroError.notJSON }
        guard http.statusCode == 401,
              (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw ZeroError.badResponse }
    }

    public func system() async throws -> SystemInfo { try await get("/api/sys") }

    public func foreground() async throws -> Foreground { try await get("/api/apps/foreground") }

    /// True if a foreground application was closed; false if already home.
    public func home() async throws -> Bool {
        struct R: Decodable { let stopped: Bool }
        return try await post("/api/apps/home", timeout: 25, as: R.self).stopped
    }

    // MARK: Sound

    public struct Sound: Decodable, Equatable, Sendable {
        public let volume: Int
        public let muted: Bool
    }

    public func sound() async throws -> Sound {
        struct R: Decodable { let sound: Sound }
        return try await get("/api/settings", as: R.self).sound
    }

    public func mute(_ on: Bool) async throws {
        struct Body: Encodable { let key = "mute"; let value: Bool }
        struct R: Decodable {}
        var r = request(address.url("http", "/api/settings"))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(Body(value: on))
        _ = try await send(r, as: R.self)
    }

    // MARK: Pairing

    public func pairStart() async throws -> PairStart {
        var r = request(address.url("http", "/api/pair/start"))
        r.httpMethod = "POST"
        r.setValue(nil, forHTTPHeaderField: "Cookie")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(["lang": "en"])
        let (start, http) = try await send(r, as: PairStart.self)
        guard !start.id.isEmpty, (1...3600).contains(start.expiresIn),
              start.code.utf8.count == 4, start.code.utf8.allSatisfy({ (48...57).contains($0) })
        else { throw ZeroError.badResponse }
        let pending = ZeroCredential.cookies(http).first { $0.path == "/api/pair/" }
        await owner.update(start.id, pending.map { ZeroCredential(name: $0.name, value: $0.value) })
        return start
    }

    private func pairingRequest(_ path: String, id: String) async -> URLRequest {
        var r = request(address.url("http", path, query: ["id": id]))
        let pending = await owner.credential(for: id)
        r.setValue(pending?.header, forHTTPHeaderField: "Cookie")
        return r
    }

    public func pairStatus(id: String) async throws -> (PairState, ZeroCredential?) {
        struct R: Decodable { let state: PairState }
        let request = await pairingRequest("/api/pair/status", id: id)
        let (r, http) = try await send(request, as: R.self)
        if r.state != .waiting { await owner.clear(id) }
        guard r.state == .approved else { return (r.state, nil) }
        guard let session = ZeroCredential(response: http) else { throw ZeroError.badResponse }
        return (r.state, session)
    }

    public func pairCancel(id: String) async {
        struct R: Decodable {}
        var r = await pairingRequest("/api/pair/cancel", id: id)
        await owner.clear(id)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("{}".utf8)
        _ = try? await send(r, as: R.self)
    }

    public func webSocket(_ path: String) -> URLSessionWebSocketTask {
        let task = Self.sockets.webSocketTask(with: request(address.url("ws", path)))
        task.maximumMessageSize = 1 << 20
        return task
    }

    /// Distinguish a rejected WebSocket handshake from a transient failure.
    public static func socketError(_ error: Error, _ task: URLSessionWebSocketTask) -> ZeroError {
        if (task.response as? HTTPURLResponse)?.statusCode == 401 { return .unauthorized }
        return ZeroError(error)
    }
}
