import Foundation

/// A store listing with the version already installed on the Zero, if any.
public struct StoreApp: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let package: String
    public let title: String
    public let summary: String
    public let description: String
    public let categories: [String]
    public let author: String
    public let version: String
    public let updated: String
    public let license: String
    public let source: String
    public let permissions: [String]
    public let icon: String?
    public let screenshots: [String]
    public let size: Int64
    public let installed: String?
    public let update: Bool

    private enum Key: String, CodingKey {
        case id, package, title, summary, description, categories, author, version, license, permissions, icon, screenshots, size, installed, update
        case updated = "updated_at", source = "source_repo"
    }

    /// Catalog entries come from different authors. Only the id is required.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func text(_ key: Key) -> String { ((try? c.decodeIfPresent(String.self, forKey: key)) ?? nil) ?? "" }
        func list(_ key: Key) -> [String] { ((try? c.decodeIfPresent([String].self, forKey: key)) ?? nil) ?? [] }
        id = try c.decode(String.self, forKey: .id)
        package = text(.package)
        title = text(.title).isEmpty ? text(.package) : text(.title)
        summary = text(.summary)
        description = text(.description)
        categories = list(.categories)
        author = text(.author)
        version = text(.version)
        updated = text(.updated)
        license = text(.license)
        source = text(.source)
        let all = ((try? c.decodeIfPresent([String: Bool].self, forKey: .permissions)) ?? nil) ?? [:]
        permissions = all.filter(\.value).keys.sorted()
        icon = text(.icon).isEmpty ? nil : text(.icon)
        screenshots = list(.screenshots).filter { !$0.isEmpty }
        size = ((try? c.decodeIfPresent(Int64.self, forKey: .size)) ?? nil) ?? 0
        installed = text(.installed).isEmpty ? nil : text(.installed)
        update = ((try? c.decodeIfPresent(Bool.self, forKey: .update)) ?? nil) ?? false
    }

    /// Updating ZeroDesk through itself would restart the service running the install.
    public var isZeroDesk: Bool { package.lowercased().hasPrefix("zerodesk") }

    public func matches(_ search: String) -> Bool {
        [title, summary, author, package].contains { $0.localizedStandardContains(search) }
    }
}

/// Parse progress lines from the Zero using the weights from ZeroDesk’s install_progress.ts.
public struct InstallLog: Equatable, Sendable {
    /// A fraction from 0 to 1, or nil until the first progress report.
    public private(set) var fraction: Double?
    public private(set) var step = ""
    /// Text after [exit]. A value of "0" indicates success.
    public private(set) var exit: String?
    private var problems: [String] = []

    public init() {}

    public var succeeded: Bool { exit == "0" }

    /// Prefer the actual error from the log over a generic exit status.
    public var failure: String {
        problems.isEmpty ? exit ?? "" : problems.suffix(3).joined(separator: "\n")
    }

    public mutating func add(_ line: String) {
        func percent(_ text: Substring) -> Double { min(100, max(0, Double(text) ?? 0)) / 100 }
        func reach(_ value: Double) { fraction = max(fraction ?? 0, value) }
        if line.hasPrefix("[exit] ") {
            exit = String(line.dropFirst(7))
        } else if line.hasPrefix("[download] ") {
            reach(percent(line.dropFirst(11)) * 0.4)
            step = ZeroKitStrings.text("install.downloading")
        } else if line.hasPrefix("dlstatus:") || line.hasPrefix("pmstatus:") {
            let p = line.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
            guard p.count == 4 else { return }
            let download = p[0] == "dlstatus"
            reach(download ? 0.52 + percent(p[2]) * 0.03 : 0.55 + percent(p[2]) * 0.45)
            step = download ? ZeroKitStrings.text("install.dependencies") : ZeroKitStrings.text("install.installing")
        } else if line.hasPrefix("Reading package lists") {
            reach(0.43)
            step = ZeroKitStrings.text("install.checking")
        } else if line.hasPrefix("Building dependency tree") {
            reach(0.48)
        } else if line.hasPrefix("Reading state information") {
            reach(0.52)
        } else if line.hasPrefix("processing: ") {
            reach(line.hasPrefix("processing: configure:") ? 0.88 : 0.6)
            step = ZeroKitStrings.text("install.installing")
        } else if line.hasPrefix("status: ") {
            if line.hasSuffix(": installed") { reach(1) } else if line.hasSuffix(": unpacked") { reach(0.78) }
        } else if line.hasPrefix("E: ") || line.hasPrefix("dpkg: error") {
            problems.append(line)
        }
    }
}

public enum InstallError: Error, Equatable {
    case wrongPassword
    case busy
    /// The log ended without a result. Installation may be incomplete.
    case interrupted
    case failed(String)

    public var text: String {
        switch self {
        case .wrongPassword: ZeroKitStrings.text("install.wrongPassword")
        case .busy: ZeroKitStrings.text("install.busy")
        case .interrupted: ZeroKitStrings.text("install.interrupted")
        case .failed(let text): ZeroKitStrings.text("install.failed", text)
        }
    }
}

extension ZeroClient {
    /// The catalog exceeds 1 MB. The Zero caches it for ten minutes unless `refresh` is true.
    public func store(refresh: Bool = false) async throws -> [StoreApp] {
        struct R: Decodable { let apps: [Lenient]? }
        struct Lenient: Decodable {
            let app: StoreApp?
            init(from decoder: Decoder) throws { app = try? StoreApp(from: decoder) }
        }
        var r = request(address.url("http", "/api/store/catalog", query: refresh ? ["refresh": "1"] : [:]))
        r.timeoutInterval = 95
        let (data, response) = try await Self.read(r, in: Self.transfers)
        _ = try Self.check(data, response)
        return try JSONDecoder().decode(R.self, from: data).apps?.compactMap(\.app) ?? []
    }

    /// The Zero downloads store artwork on demand, so use a separate session and a longer timeout.
    public func storeImage(_ path: String) async throws -> Data { try await image(path, session: Self.pictures, timeout: 35) }

    /// Send the password only in the request body and never store it.
    /// Do not cancel this task: the Zero stops installing when the connection closes.
    public func install(id: String, password: String, progress: @MainActor @Sendable (InstallLog) -> Void) async throws {
        /// Error text comes from the server and can repeat the password. Clean it first so a control character cannot split it.
        func masked(_ text: String) -> String {
            var clean = text
            clean.unicodeScalars.removeAll { $0 != "\n" && $0.properties.generalCategory == .control }
            return clean.replacingOccurrences(of: password, with: "•••")
        }
        var r = request(address.url("http", "/api/store/install"))
        r.httpMethod = "POST"
        r.timeoutInterval = 20 * 60
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(["id": id, "password": password])
        let (bytes, response) = try await Self.installs.bytes(for: r)
        let http = response as? HTTPURLResponse
        guard http?.statusCode == 200, http?.mimeType == "text/plain" else {
            var data = Data()
            for try await b in bytes { data.append(b); if data.count > 65_536 { break } }
            do { _ = try Self.check(data, response) } catch ZeroError.server(403, _) { throw InstallError.wrongPassword
            } catch ZeroError.server(409, _) { throw InstallError.busy
            } catch ZeroError.server(let status, let message) { throw ZeroError.server(status: status, message: masked(message)) }
            throw ZeroError.badResponse
        }
        var log = InstallLog()
        await progress(log)
        do {
            for try await line in bytes.lines {
                let before = log
                log.add(line)
                if log != before { await progress(log) }
            }
        } catch { if log.exit == nil { throw InstallError.interrupted } }
        guard log.exit != nil else { throw InstallError.interrupted }
        guard log.succeeded else { throw InstallError.failed(masked(log.failure)) }
    }
}
